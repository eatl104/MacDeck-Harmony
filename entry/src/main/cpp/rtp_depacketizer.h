#pragma once

#include "srtp_enc1103.h"

#include <cstdint>
#include <map>
#include <vector>

namespace macshare {

enum class VideoCodec {
    kHevc = 0, // PT=100, RFC 7798 (single-picture 4:2:0, no DONL)
    kAvc  = 1, // PT=123 / 126, RFC 6184 (H.264 4:2:0)
};

struct AccessUnit {
    VideoCodec codec = VideoCodec::kHevc;
    uint32_t rtp_timestamp = 0;
    bool is_keyframe = false;
    bool is_codec_config = false;
    std::vector<uint8_t> annexb_data;
};

// Reassembles decrypted RTP packets into Annex-B access units ready for
// HarmonyOS OH_VideoDecoder (hardware 4:2:0).
class RtpVideoDepacketizer {
public:
    explicit RtpVideoDepacketizer(VideoCodec preferred = VideoCodec::kHevc);

    void reset(VideoCodec preferred);

    // Push one decrypted RTP packet; appends 0 or more complete Annex-B units
    // (including early VPS/SPS/PPS config units) to `out_units`.
    void push(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units);

    VideoCodec detected_codec() const { return codec_; }
    uint8_t last_payload_type() const { return last_pt_; }
    uint64_t packet_gaps() const { return packet_gaps_; }

private:
    void deliver_in_order(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units);
    void drain_reorder_contiguous(std::vector<AccessUnit>& out_units);
    void flush_reorder_oldest(std::vector<AccessUnit>& out_units);
    void push_hevc(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units);
    void push_avc(const DecryptedRtp& rtp, std::vector<AccessUnit>& out_units);
    void append_nal(const uint8_t* data, size_t len);
    void flush_frame(uint32_t ts, std::vector<AccessUnit>& out_units);

    static constexpr size_t kMaxReorderWindow = 8;

    VideoCodec codec_;
    uint8_t last_pt_ = 0;
    uint32_t active_ssrc_ = 0;
    bool has_ssrc_ = false;
    uint16_t last_seq_ = 0;
    bool has_seq_ = false;
    uint64_t packet_gaps_ = 0;
    std::map<uint16_t, DecryptedRtp> reorder_buf_;

    // Parameter set cache (prepended before IDR keyframes for instant recovery)
    std::vector<uint8_t> cached_vps_;
    std::vector<uint8_t> cached_sps_;
    std::vector<uint8_t> cached_pps_;
    bool sent_config_ = false;

    // Current frame assembly
    uint32_t cur_ts_ = 0;
    bool has_cur_ts_ = false;
    bool cur_is_idr_ = false;
    std::vector<uint8_t> cur_frame_;

    // Fragmentation Unit (FU / FU-A) buffer
    bool in_fu_ = false;
    std::vector<uint8_t> fu_buf_;
};

} // namespace macshare
