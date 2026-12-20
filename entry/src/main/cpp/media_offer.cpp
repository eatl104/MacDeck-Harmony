#include "media_offer.h"
#include "crypto_primitives.h"

#include <chrono>
#include <cstdio>
#include <cstring>
#include <zlib.h>

namespace macshare {

namespace {

// ---- Protobuf wire helpers ----
void pb_varint(std::vector<uint8_t>& out, uint64_t v) {
    while (v >= 0x80) {
        out.push_back(static_cast<uint8_t>((v & 0x7F) | 0x80));
        v >>= 7;
    }
    out.push_back(static_cast<uint8_t>(v));
}

void pb_field_varint(std::vector<uint8_t>& out, uint32_t field, uint64_t v) {
    pb_varint(out, (static_cast<uint64_t>(field) << 3) | 0);
    pb_varint(out, v);
}

void pb_field_bytes(std::vector<uint8_t>& out, uint32_t field, const uint8_t* data, size_t len) {
    pb_varint(out, (static_cast<uint64_t>(field) << 3) | 2);
    pb_varint(out, len);
    out.insert(out.end(), data, data + len);
}

void pb_field_bytes(std::vector<uint8_t>& out, uint32_t field, const std::vector<uint8_t>& v) {
    pb_field_bytes(out, field, v.data(), v.size());
}

void pb_field_str(std::vector<uint8_t>& out, uint32_t field, const std::string& s) {
    pb_field_bytes(out, field, reinterpret_cast<const uint8_t*>(s.data()), s.size());
}

bool pb_read_varint(const uint8_t* data, size_t len, size_t& pos, uint64_t& val) {
    val = 0;
    int shift = 0;
    while (pos < len && shift < 64) {
        uint8_t b = data[pos++];
        val |= static_cast<uint64_t>(b & 0x7F) << shift;
        if ((b & 0x80) == 0) return true;
        shift += 7;
    }
    return false;
}

// ---- zlib compress / decompress ----
std::vector<uint8_t> zlib_compress_vec(const std::vector<uint8_t>& in) {
    uLongf dst_len = compressBound(static_cast<uLong>(in.size()));
    std::vector<uint8_t> out(dst_len);
    if (compress2(out.data(), &dst_len, in.data(), static_cast<uLong>(in.size()), Z_DEFAULT_COMPRESSION) != Z_OK) {
        return {};
    }
    out.resize(dst_len);
    return out;
}

bool zlib_decompress_vec(const uint8_t* in, size_t len, std::vector<uint8_t>& out) {
    z_stream zs{};
    if (inflateInit(&zs) != Z_OK) return false;
    zs.next_in = const_cast<Bytef*>(in);
    zs.avail_in = static_cast<uInt>(len);

    uint8_t chunk[4096];
    out.clear();
    int ret = Z_OK;
    while (ret == Z_OK) {
        zs.next_out = chunk;
        zs.avail_out = sizeof(chunk);
        ret = inflate(&zs, 0);
        size_t have = sizeof(chunk) - zs.avail_out;
        if (have > 0) out.insert(out.end(), chunk, chunk + have);
        if (out.size() > 1024 * 1024) { inflateEnd(&zs); return false; }
    }
    inflateEnd(&zs);
    return ret == Z_STREAM_END;
}

// ---- Minimal Apple Binary Plist (bplist00) Writer ----
// Writes a top-level dictionary with 4 entries:
//   "avcMediaStreamOptionRemoteEndpointInfo" -> data
//   "avcMediaStreamNegotiatorMode"           -> int
//   "avcMediaStreamNegotiatorMediaBlob"      -> data
//   "avcMediaStreamOptionCallID"             -> ascii string
void bplist_append_length(std::vector<uint8_t>& buf, uint8_t high_nibble, size_t count) {
    if (count < 15) {
        buf.push_back(static_cast<uint8_t>(high_nibble | count));
    } else {
        buf.push_back(static_cast<uint8_t>(high_nibble | 0x0F));
        if (count <= 0xFF) {
            buf.push_back(0x10);
            buf.push_back(static_cast<uint8_t>(count));
        } else if (count <= 0xFFFF) {
            buf.push_back(0x11);
            buf.push_back(static_cast<uint8_t>((count >> 8) & 0xFF));
            buf.push_back(static_cast<uint8_t>(count & 0xFF));
        } else {
            buf.push_back(0x12);
            buf.push_back(static_cast<uint8_t>((count >> 24) & 0xFF));
            buf.push_back(static_cast<uint8_t>((count >> 16) & 0xFF));
            buf.push_back(static_cast<uint8_t>((count >> 8) & 0xFF));
            buf.push_back(static_cast<uint8_t>(count & 0xFF));
        }
    }
}

void write_be64(std::vector<uint8_t>& buf, uint64_t v) {
    for (int i = 7; i >= 0; --i) {
        buf.push_back(static_cast<uint8_t>((v >> (8 * i)) & 0xFF));
    }
}

std::vector<uint8_t> build_offer_bplist(const std::vector<uint8_t>& remote_ep,
                                        uint8_t mode,
                                        const std::vector<uint8_t>& compressed_blob,
                                        const std::string& call_id_uuid) {
    // Objects (9 total, object_ref_size = 1):
    // 0: dict (4 pairs: keys [1,2,3,4], vals [5,6,7,8])
    // 1..4: ASCII keys
    // 5: data (remote_ep)
    // 6: int (mode)
    // 7: data (compressed_blob)
    // 8: ASCII string (call_id_uuid)
    const char* keys[4] = {
        "avcMediaStreamOptionRemoteEndpointInfo",
        "avcMediaStreamNegotiatorMode",
        "avcMediaStreamNegotiatorMediaBlob",
        "avcMediaStreamOptionCallID"
    };

    std::vector<uint8_t> out;
    const char magic[8] = {'b','p','l','i','s','t','0','0'};
    out.insert(out.end(), magic, magic + 8);

    std::vector<uint32_t> offsets;
    offsets.reserve(9);

    // Obj 0: dict of 4 items
    offsets.push_back(static_cast<uint32_t>(out.size()));
    out.push_back(0xD4);
    out.push_back(1); out.push_back(2); out.push_back(3); out.push_back(4);
    out.push_back(5); out.push_back(6); out.push_back(7); out.push_back(8);

    // Obj 1..4: ASCII keys
    for (int i = 0; i < 4; ++i) {
        offsets.push_back(static_cast<uint32_t>(out.size()));
        size_t slen = std::strlen(keys[i]);
        bplist_append_length(out, 0x50, slen);
        out.insert(out.end(), keys[i], keys[i] + slen);
    }

    // Obj 5: data (remote_ep)
    offsets.push_back(static_cast<uint32_t>(out.size()));
    bplist_append_length(out, 0x40, remote_ep.size());
    out.insert(out.end(), remote_ep.begin(), remote_ep.end());

    // Obj 6: int (1 byte, 0x10)
    offsets.push_back(static_cast<uint32_t>(out.size()));
    out.push_back(0x10);
    out.push_back(mode);

    // Obj 7: data (compressed_blob)
    offsets.push_back(static_cast<uint32_t>(out.size()));
    bplist_append_length(out, 0x40, compressed_blob.size());
    out.insert(out.end(), compressed_blob.begin(), compressed_blob.end());

    // Obj 8: ASCII string (call_id_uuid)
    offsets.push_back(static_cast<uint32_t>(out.size()));
    bplist_append_length(out, 0x50, call_id_uuid.size());
    out.insert(out.end(), call_id_uuid.begin(), call_id_uuid.end());

    // Offset table (4-byte big-endian offsets)
    uint64_t offset_table_offset = out.size();
    for (uint32_t off : offsets) {
        out.push_back(static_cast<uint8_t>((off >> 24) & 0xFF));
        out.push_back(static_cast<uint8_t>((off >> 16) & 0xFF));
        out.push_back(static_cast<uint8_t>((off >> 8) & 0xFF));
        out.push_back(static_cast<uint8_t>(off & 0xFF));
    }

    // 32-byte trailer
    for (int i = 0; i < 6; ++i) out.push_back(0);
    out.push_back(4); // offset_int_size = 4 bytes
    out.push_back(1); // object_ref_size = 1 byte
    write_be64(out, offsets.size()); // num_objects = 9
    write_be64(out, 0);              // top_object = 0
    write_be64(out, offset_table_offset);
    return out;
}

std::string random_uuid_upper() {
    uint8_t b[16]{};
    random_bytes(b, 16);
    b[6] = static_cast<uint8_t>((b[6] & 0x0F) | 0x40);
    b[8] = static_cast<uint8_t>((b[8] & 0x3F) | 0x80);
    char buf[40];
    std::snprintf(buf, sizeof(buf),
                  "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X",
                  b[0],b[1],b[2],b[3],b[4],b[5],b[6],b[7],
                  b[8],b[9],b[10],b[11],b[12],b[13],b[14],b[15]);
    return std::string(buf);
}

std::vector<uint8_t> build_remote_endpoint_info() {
    std::vector<uint8_t> ep;
    pb_field_str(ep, 1, "HarmonyOS");
    pb_field_str(ep, 2, "1.0.0");
    pb_field_str(ep, 3, "5.0");
    return ep;
}

std::vector<uint8_t> build_video_rule(uint32_t transport, uint32_t operation, uint32_t formats) {
    std::vector<uint8_t> r;
    pb_field_varint(r, 1, transport); // 1 = WIFI
    pb_field_varint(r, 2, operation); // 1 = ENCODE, 2 = DECODE
    pb_field_varint(r, 3, formats);   // ScreenFormat bitmap
    pb_field_varint(r, 4, 0x000200);  // preferred: HD1080_60
    return r;
}

std::vector<uint8_t> build_video_payload(VideoCodec codec) {
    // ScreenFormat: XGA + 720p30/60 + 1080p30/60
    constexpr uint32_t kFormats = 0x000001 | 0x000002 | 0x000100 | 0x000200 | 0x004000 | 0x008000;
    std::vector<uint8_t> p;
    if (codec == VideoCodec::kHevc) {
        pb_field_varint(p, 1, 100); // HEVC
        pb_field_bytes(p, 2, build_video_rule(1, 1, kFormats));
        pb_field_bytes(p, 2, build_video_rule(1, 2, kFormats));
        pb_field_str(p, 3, "FLS;LF:-1;POS:5;EOD:1;HTS:2;RR:3;POSE:4;AR:16/9,5/8;XR:16/9,5/8;");
        pb_field_varint(p, 4, 14);
    } else {
        pb_field_varint(p, 1, 123); // AVC (H.264)
        pb_field_bytes(p, 2, build_video_rule(1, 1, kFormats));
        pb_field_bytes(p, 2, build_video_rule(1, 2, kFormats));
        pb_field_str(p, 3, "FLS;MS:-1;LF:-1;CABAC;POS:0;EOD:1;HTS:2;RR:3;AR:16/9,5/8;XR:16/9,5/8;");
        pb_field_varint(p, 4, 1);
    }
    return p;
}

std::vector<uint8_t> build_bandwidth_entry(uint32_t cfg, uint32_t max_bps, uint32_t cfg_ext) {
    std::vector<uint8_t> b;
    if (cfg != 0) pb_field_varint(b, 1, cfg);
    pb_field_varint(b, 2, max_bps);
    if (cfg_ext != 0) pb_field_varint(b, 3, cfg_ext);
    return b;
}

std::vector<uint8_t> build_video_settings_420(VideoCodec codec, uint32_t ssrc) {
    std::vector<uint8_t> v;
    pb_field_varint(v, 1, ssrc);
    pb_field_varint(v, 2, 1); // allow_rtcp_feedback = true
    pb_field_bytes(v, 3, build_video_payload(codec));
    // F6: tiles_per_frame = 1 (single-picture, no cross-tile POC refs -> phone HW decoder compatible!)
    pb_field_varint(v, 6, 1);
    // F7: ltrp_enabled = false
    pb_field_varint(v, 7, 0);
    // F8: pixel_formats = YUV420_8_FULL (0x01) | YUV420_8_VIDEO (0x02) — strictly 8-bit 4:2:0!
    pb_field_varint(v, 8, 0x03);
    // F9: hdr_modes = SDR (0x01)
    pb_field_varint(v, 9, 0x01);
    // F10: fec_enabled = false, F11: rtx_enabled = false, F12: black_frame = true
    pb_field_varint(v, 10, 0);
    pb_field_varint(v, 11, 0);
    pb_field_varint(v, 12, 1);
    return v;
}

std::vector<uint8_t> build_audio_settings(uint32_t ssrc, bool enable_audio) {
    // Verified against macOS AVCMediaStreamNegotiator Mode 8 & Apple Screen Sharing:
    //   payload_flags = 0x1000 (bit 12) -> AAC-ELD 48kHz stereo, 480 samples/frame (10ms), PT=101
    //   payload_flags = 1000            -> audio disabled (video-only)
    std::vector<uint8_t> a;
    pb_field_varint(a, 1, ssrc);
    pb_field_varint(a, 2, 0);                              // audio_unit_model
    pb_field_varint(a, 3, 0);                              // support_flags
    pb_field_varint(a, 4, enable_audio ? 0x1000u : 1000u); // payload_flags
    pb_field_varint(a, 5, 0);                              // secondary_flags
    pb_field_varint(a, 6, 0);                              // use_sbr = false
    return a;
}

std::vector<uint8_t> build_media_blob(uint8_t mode, VideoCodec codec,
                                      uint32_t ssrc, uint64_t ts_ns,
                                      uint32_t max_bitrate_bps,
                                      bool enable_audio) {
    std::vector<uint8_t> blob;
    pb_field_varint(blob, 1, 1); // allow_dynamic_max_bitrate
    pb_field_varint(blob, 2, 1); // allows_contents_change_with_aspect_preservation
    if (mode == 7) {
        pb_field_bytes(blob, 5, build_video_settings_420(codec, ssrc));
    } else {
        pb_field_bytes(blob, 3, build_audio_settings(ssrc, enable_audio));
    }
    pb_field_str(blob, 6, "MacScreenShare420 0.1");
    pb_field_varint(blob, 8, 48000); // baseband_codec_sample_rate
    // Bandwidth entries for Wi-Fi / Low-Latency Screen
    pb_field_bytes(blob, 9, build_bandwidth_entry(0x0010, max_bitrate_bps, 0));      // SCREEN_WIFI
    pb_field_bytes(blob, 9, build_bandwidth_entry(0, max_bitrate_bps, 0x40000));     // LOW_LATENCY_SCREEN_WIRED
    pb_field_varint(blob, 13, ts_ns);
    pb_field_varint(blob, 14, 2); // blob_version
    pb_field_varint(blob, 16, 0); // media_control_info_version
    pb_field_varint(blob, 18, 1); // access_network_type = Wi-Fi
    return blob;
}

} // namespace

OfferResult build_420_media_offers(VideoCodec codec, uint32_t max_bitrate_bps, bool enable_audio) {
    OfferResult res;
    uint8_t rbuf[8]{};
    random_bytes(rbuf, 8);
    res.video_ssrc = (static_cast<uint32_t>(rbuf[0]) << 24) | (static_cast<uint32_t>(rbuf[1]) << 16) |
                     (static_cast<uint32_t>(rbuf[2]) << 8)  | static_cast<uint32_t>(rbuf[3]);
    res.audio_ssrc = (static_cast<uint32_t>(rbuf[4]) << 24) | (static_cast<uint32_t>(rbuf[5]) << 16) |
                     (static_cast<uint32_t>(rbuf[6]) << 8)  | static_cast<uint32_t>(rbuf[7]);

    auto now_ns = static_cast<uint64_t>(
        std::chrono::duration_cast<std::chrono::nanoseconds>(
            std::chrono::system_clock::now().time_since_epoch()).count());

    auto ep = build_remote_endpoint_info();
    auto vblob = zlib_compress_vec(build_media_blob(7, codec, res.video_ssrc, now_ns, max_bitrate_bps, enable_audio));
    auto ablob = zlib_compress_vec(build_media_blob(8, codec, res.audio_ssrc, now_ns, max_bitrate_bps, enable_audio));

    res.video_offer_bplist = build_offer_bplist(ep, 7, vblob, random_uuid_upper());
    res.audio_offer_bplist = build_offer_bplist(ep, 8, ablob, random_uuid_upper());
    return res;
}

NegotiationKeys generate_negotiation_keys() {
    NegotiationKeys k;
    random_bytes(k.call_id, sizeof(k.call_id));
    random_bytes(k.audio_key_v, sizeof(k.audio_key_v));
    random_bytes(k.audio_key_s, sizeof(k.audio_key_s));
    random_bytes(k.video_key_v, sizeof(k.video_key_v));
    random_bytes(k.video_key_s, sizeof(k.video_key_s));
    return k;
}

std::vector<uint8_t> build_0x1c_offer_message(const std::vector<uint8_t>& audio_offer,
                                              const std::vector<uint8_t>& video_offer,
                                              const NegotiationKeys& keys,
                                              bool hide_host_cursor) {
    uint16_t as = static_cast<uint16_t>(audio_offer.size());
    uint16_t vs = static_cast<uint16_t>(video_offer.size());
    uint16_t ms = static_cast<uint16_t>(as + vs + 0xD8);

    std::vector<uint8_t> buf(ms + 4, 0);
    buf[0] = 0x1C;
    buf[2] = static_cast<uint8_t>((ms >> 8) & 0xFF);
    buf[3] = static_cast<uint8_t>(ms & 0xFF);
    buf[4] = 0x00;
    buf[5] = 0x03; // version = 3

    // Config bitmask: bit 0 = 60fps stream 1, bit 1 = 60fps stream 2, bit 2 = hide host cursor
    uint32_t cfg_mask = hide_host_cursor ? 0x07u : 0x03u;
    buf[6] = static_cast<uint8_t>((cfg_mask >> 24) & 0xFF);
    buf[7] = static_cast<uint8_t>((cfg_mask >> 16) & 0xFF);
    buf[8] = static_cast<uint8_t>((cfg_mask >> 8) & 0xFF);
    buf[9] = static_cast<uint8_t>(cfg_mask & 0xFF);

    buf[0x0A] = static_cast<uint8_t>((as >> 8) & 0xFF);
    buf[0x0B] = static_cast<uint8_t>(as & 0xFF);
    buf[0x0C] = static_cast<uint8_t>((vs >> 8) & 0xFF);
    buf[0x0D] = static_cast<uint8_t>(vs & 0xFF);

    std::memcpy(buf.data() + 0x14, keys.call_id, 16);
    std::memcpy(buf.data() + 0x24, keys.audio_key_v, 46);
    std::memcpy(buf.data() + 0x52, keys.audio_key_s, 46);
    std::memcpy(buf.data() + 0x80, audio_offer.data(), as);

    size_t vbase = 0x80 + as;
    std::memcpy(buf.data() + vbase, keys.video_key_v, 46);
    std::memcpy(buf.data() + vbase + 0x2E, keys.video_key_s, 46);
    std::memcpy(buf.data() + vbase + 0x5C, video_offer.data(), vs);
    return buf;
}

MediaAnswerInfo parse_0x1c_answer(const uint8_t* data, size_t len) {
    MediaAnswerInfo info;
    if (!data || len < 16) return info;

    // Scan for zlib streams inside embedded bplist ("78 9c" or "78 da")
    for (size_t i = 0; i + 8 < len; ++i) {
        if (data[i] == 0x78 && (data[i + 1] == 0x9C || data[i + 1] == 0xDA || data[i + 1] == 0x01)) {
            std::vector<uint8_t> dec;
            if (!zlib_decompress_vec(data + i, len - i, dec)) continue;

            // Walk top-level protobuf looking for field 5 (video config)
            size_t pos = 0;
            while (pos < dec.size()) {
                uint64_t tag = 0;
                if (!pb_read_varint(dec.data(), dec.size(), pos, tag)) break;
                uint32_t fn = static_cast<uint32_t>(tag >> 3);
                uint32_t wt = static_cast<uint32_t>(tag & 7);
                if (wt == 0) {
                    uint64_t dummy = 0;
                    if (!pb_read_varint(dec.data(), dec.size(), pos, dummy)) break;
                } else if (wt == 2) {
                    uint64_t slen = 0;
                    if (!pb_read_varint(dec.data(), dec.size(), pos, slen) || pos + slen > dec.size()) break;
                    if (fn == 5) {
                        size_t sp = pos;
                        size_t send = pos + static_cast<size_t>(slen);
                        while (sp < send) {
                            uint64_t st = 0;
                            if (!pb_read_varint(dec.data(), send, sp, st)) break;
                            uint32_t sf = static_cast<uint32_t>(st >> 3);
                            uint32_t sw = static_cast<uint32_t>(st & 7);
                            if (sw == 0) {
                                uint64_t val = 0;
                                if (!pb_read_varint(dec.data(), send, sp, val)) break;
                                if (sf == 4) info.canvas_w = static_cast<uint32_t>(val);
                                else if (sf == 5) info.canvas_h = static_cast<uint32_t>(val);
                                else if (sf == 6) info.tiles = static_cast<uint32_t>(val);
                                else if (sf == 8) info.pixel_formats = static_cast<uint32_t>(val);
                            } else if (sw == 2) {
                                uint64_t subl = 0;
                                if (!pb_read_varint(dec.data(), send, sp, subl) || sp + subl > send) break;
                                sp += static_cast<size_t>(subl);
                            } else if (sw == 1) {
                                sp += 8;
                            } else if (sw == 5) {
                                sp += 4;
                            } else {
                                break;
                            }
                        }
                        if (info.canvas_w > 0 && info.canvas_h > 0) {
                            info.found = true;
                            return info;
                        }
                    }
                    pos += static_cast<size_t>(slen);
                } else if (wt == 1) {
                    pos += 8;
                } else if (wt == 5) {
                    pos += 4;
                } else {
                    break;
                }
            }
        }
    }
    return info;
}

} // namespace macshare
