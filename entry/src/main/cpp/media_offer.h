#pragma once

#include "rtp_depacketizer.h"

#include <cstdint>
#include <string>
#include <vector>

namespace macshare {

struct NegotiationKeys {
    uint8_t call_id[16]{};
    uint8_t audio_key_v[46]{}; // viewer -> server
    uint8_t audio_key_s[46]{}; // server -> viewer
    uint8_t video_key_v[46]{}; // viewer -> server
    uint8_t video_key_s[46]{}; // server -> viewer (used by SrtpDecryptor!)
};

struct OfferResult {
    std::vector<uint8_t> video_offer_bplist;
    std::vector<uint8_t> audio_offer_bplist;
    uint32_t video_ssrc = 0;
    uint32_t audio_ssrc = 0;
};

// Build Apple AVCMediaStreamNegotiator binary-plist offers configured strictly
// for phone hardware-decodable 4:2:0 single-tile streaming (tiles_per_frame = 1,
// PixelFormat = YUV420_8_FULL | YUV420_8_VIDEO, SDR).
OfferResult build_420_media_offers(VideoCodec codec, uint32_t max_bitrate_bps = 20000000, bool enable_audio = false);

// Generate random 16-byte CallID + 4 x 46-byte SRTP key blobs.
NegotiationKeys generate_negotiation_keys();

// Build the RFB 0x1c MediaStreamConfiguration message.
std::vector<uint8_t> build_0x1c_offer_message(const std::vector<uint8_t>& audio_offer,
                                              const std::vector<uint8_t>& video_offer,
                                              const NegotiationKeys& keys,
                                              bool hide_host_cursor = false);

// Parse server's 0x1c answer (extract canvas_w, canvas_h, tiles if present).
struct MediaAnswerInfo {
    bool found = false;
    uint32_t canvas_w = 0;
    uint32_t canvas_h = 0;
    uint32_t tiles = 0;
    uint32_t pixel_formats = 0;
};
MediaAnswerInfo parse_0x1c_answer(const uint8_t* data, size_t len);

} // namespace macshare
