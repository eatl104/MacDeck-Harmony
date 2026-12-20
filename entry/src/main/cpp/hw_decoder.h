#pragma once

#include "rtp_depacketizer.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <thread>

#ifdef __OHOS__
#include <multimedia/player_framework/native_avcodec_videodecoder.h>
#include <multimedia/player_framework/native_avformat.h>
#include <multimedia/player_framework/native_avbuffer.h>
#include <native_window/external_window.h>
#else
struct OHNativeWindow;
struct OH_AVCodec;
struct OH_AVBuffer;
#endif

namespace macshare {

// HarmonyOS NEXT Hardware Video Decoder (OH_VideoDecoder Surface Mode)
// Decodes HEVC Main 4:2:0 or H.264 4:2:0 directly onto an XComponent's OHNativeWindow
// with zero CPU pixel copy.
class HwVideoDecoder {
public:
    HwVideoDecoder() = default;
    ~HwVideoDecoder();

    void set_surface(OHNativeWindow* window, uint32_t width, uint32_t height);
    bool start(VideoCodec codec, uint32_t width, uint32_t height);
    void stop();
    void push_access_unit(const AccessUnit& au);

    uint64_t decoded_frames() const { return decoded_frames_.load(); }
    bool is_started() const { return started_.load(); }

#ifdef __OHOS__
    void on_need_input_buffer(uint32_t index, OH_AVBuffer* buffer);
    void on_new_output_buffer(uint32_t index, OH_AVBuffer* buffer);
    void on_stream_changed(OH_AVFormat* format);
    void on_error(int32_t error_code);
#endif

private:
    void feed_loop();

    struct InputSlot {
        uint32_t index = 0;
        OH_AVBuffer* buffer = nullptr;
    };

    std::mutex surface_mu_;
    OHNativeWindow* window_ = nullptr;
    uint32_t width_ = 1280;
    uint32_t height_ = 720;
    VideoCodec codec_ = VideoCodec::kHevc;

    OH_AVCodec* decoder_ = nullptr;
    std::atomic<bool> started_{false};
    std::atomic<uint64_t> decoded_frames_{0};
    std::atomic<uint64_t> pushed_frames_{0};

    std::mutex queue_mu_;
    std::condition_variable queue_cv_;
    std::deque<InputSlot> free_inputs_;
    std::deque<AccessUnit> pending_aus_;
    std::thread feed_thread_;
};

} // namespace macshare
