#pragma once

#include <atomic>
#include <cstddef>
#include <cstdint>
#include <mutex>
#include <vector>

#ifdef __OHOS__
#include <ohaudio/native_audiorenderer.h>
#include <ohaudio/native_audiostreambuilder.h>
#endif

#ifdef HAVE_FDK_AAC
#include "aacdecoder_lib.h"
#endif

namespace macshare {

// Low-latency FDK-AAC (AAC-ELD 48kHz stereo 480-sample) + OHAudio PCM player
class AudioPlayer {
public:
    AudioPlayer() = default;
    ~AudioPlayer();

    bool start(int32_t sample_rate = 48000, int32_t channels = 2);
    void stop();
    void set_muted(bool muted) { muted_.store(muted); }
    bool is_muted() const { return muted_.load(); }

    // Decode raw AAC-ELD RTP payload (PT=101, 48kHz stereo 480-sample) and enqueue S16LE PCM
    void push_aac_eld(const uint8_t* data, size_t len, uint32_t rtp_ts);

    // Push interleaved S16LE PCM bytes directly into the OHAudio ring buffer
    void push_pcm(const uint8_t* data, size_t len);

#ifdef __OHOS__
    int32_t on_write_data(void* buffer, int32_t length);
#endif

private:
    static constexpr size_t kRingCapacity = 48000 * 2 * 2 / 4; // ~250ms @ 48kHz stereo S16

    std::atomic<bool> started_{false};
    std::atomic<bool> muted_{false};
    std::mutex dec_mu_;
    std::mutex pcm_mu_;
    std::vector<uint8_t> ring_;
    size_t read_pos_ = 0;
    size_t write_pos_ = 0;
    size_t buffered_ = 0;
    std::atomic<uint64_t> decoded_pkts_{0};

#ifdef HAVE_FDK_AAC
    HANDLE_AACDECODER aac_dec_ = nullptr;
    std::vector<INT_PCM> pcm_scratch_;
#endif

#ifdef __OHOS__
    OH_AudioStreamBuilder* builder_ = nullptr;
    OH_AudioRenderer* renderer_ = nullptr;
#endif
};

} // namespace macshare
