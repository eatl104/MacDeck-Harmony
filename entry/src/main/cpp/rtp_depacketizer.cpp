#include "rtp_depacketizer.h"

#include <cstring>

namespace macshare {

namespace {
constexpr uint8_t kStartCode[4] = {0x00, 0x00, 0x00, 0x01};

inline uint16_t read_be16(const uint8_t* p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}
} // namespace

RtpVideoDepacketizer::RtpVideoDepacketizer(VideoCodec preferred) : codec_(preferred) {}

void RtpVideoDepacketizer::reset(VideoCodec preferred) {
    codec_ = preferred;
    last_pt_ = 0;
    active_ssrc_ = 0;
    has_ssrc_ = false;
    has_seq_ = false;
    packet_gaps_ = 0;
    cached_vps_.clear();
    cached_sps_.clear();
    cached_pps_.clear();
    sent_config_ = false;
    has_cur_ts_ = false;
    cur_is_idr_ = false;
    cur_frame_.clear();
    in_fu_ = false;
    fu_buf_.clear();
    reorder_buf_.clear();
}

void RtpVideoDepacketizer::append_nal(const uint8_t* data, size_t len) {
    if (len == 0) return;
    cur_frame_.insert(cur_frame_.end(), kStartCode, kStartCode + 4);
    cur_frame_.insert(cur_frame_.end(), data, data + len);
}

void RtpVideoDepacketizer::flush_frame(uint32_t ts, std::vector<AccessUnit>& out_units) {
    if (cur_frame_.empty()) {
        cur_is_idr_ = false;
        return;
    }

    // If we have cached parameter sets and either haven't sent config yet or
    // this frame is an IDR keyframe, prepend parameter sets so OH_VideoDecoder
    // can initialize/recover cleanly.
    if (cur_is_idr_ || !sent_config_) {
        bool have_params = (codec_ == VideoCodec::kHevc)
            ? (!cached_vps_.empty() && !cached_sps_.empty() && !cached_pps_.empty())
            : (!cached_sps_.empty() && !cached_pps_.empty());

        if (have_params && !sent_config_) {
            AccessUnit cfg;
            cfg.codec = codec_;
            cfg.rtp_timestamp = ts;
            cfg.is_codec_config = true;
            if (!cached_vps_.empty()) {
                cfg.annexb_data.insert(cfg.annexb_data.end(), kStartCode, kStartCode + 4);
                cfg.annexb_data.insert(cfg.annexb_data.end(), cached_vps_.begin(), cached_vps_.end());
            }
            cfg.annexb_data.insert(cfg.annexb_data.end(), kStartCode, kStartCode + 4);
            cfg.annexb_data.insert(cfg.annexb_data.end(), cached_sps_.begin(), cached_sps_.end());
            cfg.annexb_data.insert(cfg.annexb_data.end(), kStartCode, kStartCode + 4);
            cfg.annexb_data.insert(cfg.annexb_data.end(), cached_pps_.begin(), cached_pps_.end());
            out_units.push_back(std::move(cfg));
            sent_config_ = true;
        }
    }

    AccessUnit au;
    au.codec = codec_;
    au.rtp_timestamp = ts;
    au.is_keyframe = cur_is_idr_;
    if (cur_is_idr_) {
        // Also inline parameter sets before IDR slice for resilience
        if (!cached_vps_.empty()) {
            au.annexb_data.insert(au.annexb_data.end(), kStartCode, kStartCode + 4);
            au.annexb_data.insert(au.annexb_data.end(), cached_vps_.begin(), cached_vps_.end());
        }
        if (!cached_sps_.empty()) {
            au.annexb_data.insert(au.annexb_data.end(), kStartCode, kStartCode + 4);
            au.annexb_data.insert(au.annexb_data.end(), cached_sps_.begin(), cached_sps_.end());
        }
        if (!cached_pps_.empty()) {
            au.annexb_data.insert(au.annexb_data.end(), kStartCode, kStartCode + 4);
            au.annexb_data.insert(au.annexb_data.end(), cached_pps_.begin(), cached_pps_.end());
        }
    }
    au.annexb_data.insert(au.annexb_data.end(), cur_frame_.begin(), cur_frame_.end());
    out_units.push_back(std::move(au));

    cur_frame_.clear();
    cur_is_idr_ = false;
}

void RtpVideoDepacketizer::push(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units) {
    if (rtp.payload.empty()) return;

    // Auto-detect codec by Apple Screen Sharing RTP payload type:
    // 100 = HEVC, 123 / 126 = H.264 (AVC).
    last_pt_ = rtp.payload_type;
    if (rtp.payload_type == 100) {
        codec_ = VideoCodec::kHevc;
    } else if (rtp.payload_type == 123 || rtp.payload_type == 126) {
        codec_ = VideoCodec::kAvc;
    }

    // Track SSRC generation reset (single-picture 4:2:0 mode)
    if (!has_ssrc_) {
        active_ssrc_ = rtp.ssrc;
        has_ssrc_ = true;
    } else if (rtp.ssrc != active_ssrc_) {
        active_ssrc_ = rtp.ssrc;
        has_seq_ = false;
        in_fu_ = false;
        fu_buf_.clear();
        cur_frame_.clear();
        cur_is_idr_ = false;
        has_cur_ts_ = false;
        sent_config_ = false;
        reorder_buf_.clear();
    }

    if (!has_seq_) {
        last_seq_ = rtp.seq;
        has_seq_ = true;
        deliver_in_order(rtp, out_units);
        return;
    }

    int16_t diff = static_cast<int16_t>(rtp.seq - last_seq_);
    if (diff <= 0) {
        // Duplicate or too-late packet already passed
        return;
    }
    if (diff == 1) {
        last_seq_ = rtp.seq;
        deliver_in_order(rtp, out_units);
        drain_reorder_contiguous(out_units);
        return;
    }

    // Slightly ahead: buffer for lightweight Wi-Fi reorder recovery
    if (static_cast<size_t>(diff) <= kMaxReorderWindow) {
        reorder_buf_[rtp.seq] = rtp;
        while (reorder_buf_.size() > 6) {
            flush_reorder_oldest(out_units);
        }
        return;
    }

    // Large jump: flush any buffered packets, record gap, and accept current packet
    while (!reorder_buf_.empty()) {
        flush_reorder_oldest(out_units);
    }
    ++packet_gaps_;
    in_fu_ = false;
    fu_buf_.clear();
    last_seq_ = rtp.seq;
    deliver_in_order(rtp, out_units);
}

void RtpVideoDepacketizer::drain_reorder_contiguous(std::vector<AccessUnit>& out_units) {
    while (!reorder_buf_.empty()) {
        uint16_t next_seq = static_cast<uint16_t>(last_seq_ + 1);
        auto it = reorder_buf_.find(next_seq);
        if (it == reorder_buf_.end()) break;
        DecryptedRtp pkt = std::move(it->second);
        reorder_buf_.erase(it);
        last_seq_ = pkt.seq;
        deliver_in_order(pkt, out_units);
    }
}

void RtpVideoDepacketizer::flush_reorder_oldest(std::vector<AccessUnit>& out_units) {
    if (reorder_buf_.empty()) return;
    // Find minimum sequence number relative to last_seq_ (wrap-safe)
    auto best = reorder_buf_.begin();
    uint16_t best_dist = static_cast<uint16_t>(best->first - last_seq_);
    for (auto it = std::next(best); it != reorder_buf_.end(); ++it) {
        uint16_t d = static_cast<uint16_t>(it->first - last_seq_);
        if (d < best_dist) {
            best = it;
            best_dist = d;
        }
    }
    DecryptedRtp pkt = std::move(best->second);
    reorder_buf_.erase(best);

    if (static_cast<uint16_t>(pkt.seq - last_seq_) != 1) {
        ++packet_gaps_;
        in_fu_ = false;
        fu_buf_.clear();
    }
    last_seq_ = pkt.seq;
    deliver_in_order(pkt, out_units);
    drain_reorder_contiguous(out_units);
}

void RtpVideoDepacketizer::deliver_in_order(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units) {
    if (has_cur_ts_ && rtp.timestamp != cur_ts_) {
        flush_frame(cur_ts_, out_units);
    }
    cur_ts_ = rtp.timestamp;
    has_cur_ts_ = true;

    if (codec_ == VideoCodec::kHevc) {
        push_hevc(rtp, out_units);
    } else {
        push_avc(rtp, out_units);
    }

    if (rtp.marker) {
        flush_frame(rtp.timestamp, out_units);
    }
}

// ===================== RFC 7798 HEVC (no DONL) =====================
void RtpVideoDepacketizer::push_hevc(const DecryptedRtp& rtp, std::vector<AccessUnit>& /*out_units*/) {
    const uint8_t* p = rtp.payload.data();
    size_t len = rtp.payload.size();
    if (len < 2) return;

    uint8_t nal_type = (p[0] >> 1) & 0x3F;

    auto handle_hevc_nal = [&](const uint8_t* nal, size_t nlen) {
        if (nlen < 2) return;
        uint8_t nt = (nal[0] >> 1) & 0x3F;
        if (nt == 32) { cached_vps_.assign(nal, nal + nlen); return; }
        if (nt == 33) { cached_sps_.assign(nal, nal + nlen); return; }
        if (nt == 34) { cached_pps_.assign(nal, nal + nlen); return; }
        if (nt >= 16 && nt <= 21) cur_is_idr_ = true; // BLA / IDR / CRA
        append_nal(nal, nlen);
    };

    if (nal_type == 48) {
        // Aggregation Packet (AP)
        size_t off = 2;
        while (off + 2 <= len) {
            uint16_t nalu_sz = read_be16(p + off);
            off += 2;
            if (off + nalu_sz > len) break;
            handle_hevc_nal(p + off, nalu_sz);
            off += nalu_sz;
        }
    } else if (nal_type == 49) {
        // Fragmentation Unit (FU)
        if (len < 3) return;
        uint8_t fu_hdr = p[2];
        bool s_bit = ((fu_hdr >> 7) & 1U) != 0;
        bool e_bit = ((fu_hdr >> 6) & 1U) != 0;
        uint8_t fu_type = fu_hdr & 0x3F;

        if (s_bit) {
            fu_buf_.clear();
            uint8_t hdr0 = static_cast<uint8_t>((p[0] & 0x81) | (fu_type << 1));
            uint8_t hdr1 = p[1];
            fu_buf_.push_back(hdr0);
            fu_buf_.push_back(hdr1);
            fu_buf_.insert(fu_buf_.end(), p + 3, p + len);
            in_fu_ = true;
        } else if (in_fu_) {
            fu_buf_.insert(fu_buf_.end(), p + 3, p + len);
        }

        if (e_bit && in_fu_) {
            handle_hevc_nal(fu_buf_.data(), fu_buf_.size());
            fu_buf_.clear();
            in_fu_ = false;
        }
    } else if (nal_type < 48) {
        // Single NAL unit
        handle_hevc_nal(p, len);
    }
}

// ===================== RFC 6184 H.264 (AVC) =====================
void RtpVideoDepacketizer::push_avc(const DecryptedRtp& rtp, std::vector<AccessUnit>& /*out_units*/) {
    const uint8_t* p = rtp.payload.data();
    size_t len = rtp.payload.size();
    if (len < 1) return;

    uint8_t nal_type = p[0] & 0x1F;

    auto handle_avc_nal = [&](const uint8_t* nal, size_t nlen) {
        if (nlen < 1) return;
        uint8_t nt = nal[0] & 0x1F;
        if (nt == 7) { cached_sps_.assign(nal, nal + nlen); return; }
        if (nt == 8) { cached_pps_.assign(nal, nal + nlen); return; }
        if (nt == 5) cur_is_idr_ = true; // IDR slice
        append_nal(nal, nlen);
    };

    if (nal_type == 24) {
        // STAP-A
        size_t off = 1;
        while (off + 2 <= len) {
            uint16_t nalu_sz = read_be16(p + off);
            off += 2;
            if (off + nalu_sz > len) break;
            handle_avc_nal(p + off, nalu_sz);
            off += nalu_sz;
        }
    } else if (nal_type == 28) {
        // FU-A
        if (len < 2) return;
        uint8_t fu_hdr = p[1];
        bool s_bit = ((fu_hdr >> 7) & 1U) != 0;
        bool e_bit = ((fu_hdr >> 6) & 1U) != 0;
        uint8_t orig_type = fu_hdr & 0x1F;

        if (s_bit) {
            fu_buf_.clear();
            uint8_t reconstructed_hdr = static_cast<uint8_t>((p[0] & 0xE0) | orig_type);
            fu_buf_.push_back(reconstructed_hdr);
            fu_buf_.insert(fu_buf_.end(), p + 2, p + len);
            in_fu_ = true;
        } else if (in_fu_) {
            fu_buf_.insert(fu_buf_.end(), p + 2, p + len);
        }

        if (e_bit && in_fu_) {
            handle_avc_nal(fu_buf_.data(), fu_buf_.size());
            fu_buf_.clear();
            in_fu_ = false;
        }
    } else if (nal_type >= 1 && nal_type <= 23) {
        handle_avc_nal(p, len);
    }
}

} // namespace macshare
