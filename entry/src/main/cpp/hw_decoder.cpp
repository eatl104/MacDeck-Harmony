#include "hw_decoder.h"
#include "debug_log.h"

#include <cstring>

#ifdef __OHOS__
#include <multimedia/player_framework/native_avcapability.h>
#include <multimedia/player_framework/native_avcodec_base.h>
#endif
#define LOGI(...) DIAG_LOG("MacShareHWDec", __VA_ARGS__)
#define LOGE(...) DIAG_LOG("MacShareHWDec", __VA_ARGS__)

namespace macshare {

#ifdef __OHOS__
namespace {
void cb_on_error(OH_AVCodec* /*codec*/, int32_t errorCode, void* userData) {
    if (userData) static_cast<HwVideoDecoder*>(userData)->on_error(errorCode);
}
void cb_on_stream_changed(OH_AVCodec* /*codec*/, OH_AVFormat* format, void* userData) {
    if (userData) static_cast<HwVideoDecoder*>(userData)->on_stream_changed(format);
}
void cb_on_need_input_buffer(OH_AVCodec* /*codec*/, uint32_t index, OH_AVBuffer* buffer, void* userData) {
    if (userData) static_cast<HwVideoDecoder*>(userData)->on_need_input_buffer(index, buffer);
}
void cb_on_new_output_buffer(OH_AVCodec* /*codec*/, uint32_t index, OH_AVBuffer* buffer, void* userData) {
    if (userData) static_cast<HwVideoDecoder*>(userData)->on_new_output_buffer(index, buffer);
}
} // namespace
#endif

HwVideoDecoder::~HwVideoDecoder() {
    stop();
}

void HwVideoDecoder::set_surface(OHNativeWindow* window, uint32_t width, uint32_t height) {
    std::lock_guard<std::mutex> lk(surface_mu_);
    window_ = window;
    if (width > 0) width_ = width;
    if (height > 0) height_ = height;
}

bool HwVideoDecoder::start(VideoCodec codec, uint32_t width, uint32_t height) {
    stop();
    codec_ = codec;
    if (width > 0) width_ = width;
    if (height > 0) height_ = height;

#ifdef __OHOS__
    OHNativeWindow* win = nullptr;
    {
        std::lock_guard<std::mutex> lk(surface_mu_);
        win = window_;
    }
    if (!win) {
        LOGE("Cannot start OH_VideoDecoder: XComponent OHNativeWindow is null");
        return false;
    }

    const char* mime = (codec == VideoCodec::kHevc)
        ? OH_AVCODEC_MIMETYPE_VIDEO_HEVC
        : OH_AVCODEC_MIMETYPE_VIDEO_AVC;

    // Prefer hardware decoder capability explicitly
    OH_AVCapability* cap = OH_AVCodec_GetCapabilityByCategory(mime, false, HARDWARE);
    if (cap) {
        const char* name = OH_AVCapability_GetName(cap);
        decoder_ = OH_VideoDecoder_CreateByName(name);
        LOGI("Created hardware decoder by name: %s (mime=%s)", name ? name : "null", mime);
    }
    if (!decoder_) {
        decoder_ = OH_VideoDecoder_CreateByMime(mime);
        LOGI("Fallback OH_VideoDecoder_CreateByMime: %s", mime);
    }
    if (!decoder_) {
        LOGE("Failed to create OH_VideoDecoder for %s", mime);
        return false;
    }

    OH_AVCodecCallback cb{};
    cb.onError = cb_on_error;
    cb.onStreamChanged = cb_on_stream_changed;
    cb.onNeedInputBuffer = cb_on_need_input_buffer;
    cb.onNewOutputBuffer = cb_on_new_output_buffer;
    if (OH_VideoDecoder_RegisterCallback(decoder_, cb, this) != AV_ERR_OK) {
        LOGE("OH_VideoDecoder_RegisterCallback failed");
        stop();
        return false;
    }

    OH_AVFormat* fmt = OH_AVFormat_Create();
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_WIDTH, static_cast<int32_t>(width_));
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_HEIGHT, static_cast<int32_t>(height_));
    OH_AVFormat_SetDoubleValue(fmt, OH_MD_KEY_FRAME_RATE, 60.0);
    // Low-latency mode hint for real-time screen sharing
    OH_AVFormat_SetIntValue(fmt, OH_MD_KEY_VIDEO_ENABLE_LOW_LATENCY, 1);
    int32_t cfg_ret = OH_VideoDecoder_Configure(decoder_, fmt);
    OH_AVFormat_Destroy(fmt);
    if (cfg_ret != AV_ERR_OK) {
        LOGE("OH_VideoDecoder_Configure failed: %d", cfg_ret);
        stop();
        return false;
    }

    // Bind directly to XComponent Surface for zero-copy hardware rendering
    if (OH_VideoDecoder_SetSurface(decoder_, win) != AV_ERR_OK) {
        LOGE("OH_VideoDecoder_SetSurface failed");
        stop();
        return false;
    }

    if (OH_VideoDecoder_Prepare(decoder_) != AV_ERR_OK) {
        LOGE("OH_VideoDecoder_Prepare failed");
        stop();
        return false;
    }

    started_.store(true);
    decoded_frames_.store(0);
    pushed_frames_.store(0);
    feed_thread_ = std::thread(&HwVideoDecoder::feed_loop, this);

    if (OH_VideoDecoder_Start(decoder_) != AV_ERR_OK) {
        LOGE("OH_VideoDecoder_Start failed");
        stop();
        return false;
    }
    LOGI("OH_VideoDecoder started (%s, %ux%u)", mime, width_, height_);
    return true;
#else
    started_.store(true);
    return true;
#endif
}

void HwVideoDecoder::stop() {
    started_.store(false);
    queue_cv_.notify_all();
    if (feed_thread_.joinable()) {
        feed_thread_.join();
    }
#ifdef __OHOS__
    if (decoder_) {
        // Stop first so all async codec callbacks drain before destroying and clearing queues
        OH_VideoDecoder_Stop(decoder_);
        OH_VideoDecoder_Destroy(decoder_);
        decoder_ = nullptr;
    }
#endif
    {
        std::lock_guard<std::mutex> lk(queue_mu_);
        free_inputs_.clear();
        pending_aus_.clear();
    }
}

void HwVideoDecoder::push_access_unit(const AccessUnit& au) {
    if (!started_.load()) return;
    std::lock_guard<std::mutex> lk(queue_mu_);
    // NEVER drop mid-GOP P-frames in an infinite-GOP stream, or DPB reference
    // pictures will smear/ghost permanently. Only fast-forward on a fresh IDR keyframe.
    if (au.is_keyframe && pending_aus_.size() > 4) {
        while (!pending_aus_.empty() && !pending_aus_.front().is_codec_config) {
            pending_aus_.pop_front();
        }
    }
    pending_aus_.push_back(au);
    queue_cv_.notify_one();
}

#ifdef __OHOS__
void HwVideoDecoder::on_need_input_buffer(uint32_t index, OH_AVBuffer* buffer) {
    if (!started_.load()) return;
    std::lock_guard<std::mutex> lk(queue_mu_);
    free_inputs_.push_back({index, buffer});
    queue_cv_.notify_one();
}

void HwVideoDecoder::on_new_output_buffer(uint32_t index, OH_AVBuffer* /*buffer*/) {
    if (!started_.load() || !decoder_) return;
    // Immediately render decoded 4:2:0 frame directly onto XComponent Surface
    int32_t ret = OH_VideoDecoder_RenderOutputBuffer(decoder_, index);
    uint64_t cnt = decoded_frames_.fetch_add(1) + 1;
    if (cnt <= 3 || ret != AV_ERR_OK) {
        LOGI("RenderOutputBuffer #%llu ret=%d", static_cast<unsigned long long>(cnt), ret);
    }
}

void HwVideoDecoder::on_stream_changed(OH_AVFormat* format) {
    int32_t w = 0, h = 0;
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_WIDTH, &w);
    OH_AVFormat_GetIntValue(format, OH_MD_KEY_VIDEO_PIC_HEIGHT, &h);
    LOGI("Hardware decoder stream changed: %dx%d", w, h);
}

void HwVideoDecoder::on_error(int32_t error_code) {
    LOGE("OH_VideoDecoder async error: %d", error_code);
}
#endif

void HwVideoDecoder::feed_loop() {
#ifdef __OHOS__
    while (started_.load()) {
        InputSlot slot;
        AccessUnit au;
        {
            std::unique_lock<std::mutex> lk(queue_mu_);
            queue_cv_.wait(lk, [&]() {
                return !started_.load() || (!free_inputs_.empty() && !pending_aus_.empty());
            });
            if (!started_.load()) break;
            slot = free_inputs_.front();
            free_inputs_.pop_front();
            au = std::move(pending_aus_.front());
            pending_aus_.pop_front();
        }

        if (!slot.buffer || !decoder_) continue;
        uint8_t* dst = OH_AVBuffer_GetAddr(slot.buffer);
        int32_t cap = OH_AVBuffer_GetCapacity(slot.buffer);
        if (!dst || cap <= 0) continue;

        size_t copy_len = au.annexb_data.size();
        if (copy_len > static_cast<size_t>(cap)) {
            LOGE("Frame truncated! au=%zu > cap=%d", copy_len, cap);
            copy_len = static_cast<size_t>(cap);
        }
        std::memcpy(dst, au.annexb_data.data(), copy_len);

        OH_AVCodecBufferAttr attr{};
        attr.pts = static_cast<int64_t>(au.rtp_timestamp) * 1000 / 90; // 90kHz -> us
        attr.size = static_cast<int32_t>(copy_len);
        attr.offset = 0;
        attr.flags = au.is_codec_config ? AVCODEC_BUFFER_FLAGS_CODEC_DATA
                   : (au.is_keyframe ? AVCODEC_BUFFER_FLAGS_SYNC_FRAME : AVCODEC_BUFFER_FLAGS_NONE);

        OH_AVBuffer_SetBufferAttr(slot.buffer, &attr);
        int32_t push_ret = OH_VideoDecoder_PushInputBuffer(decoder_, slot.index);
        uint64_t pc = pushed_frames_.fetch_add(1) + 1;
        if (pc <= 8 || au.is_keyframe || au.is_codec_config || push_ret != AV_ERR_OK) {
            LOGI("PushInputBuffer #%llu len=%zu cap=%d flags=%u ret=%d",
                 static_cast<unsigned long long>(pc), copy_len, cap, attr.flags, push_ret);
        }
    }
#endif
}

} // namespace macshare
