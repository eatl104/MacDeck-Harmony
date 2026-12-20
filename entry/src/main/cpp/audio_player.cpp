#include "audio_player.h"
#include "debug_log.h"

#include <algorithm>
#include <cstring>

namespace macshare {

#ifdef __OHOS__
namespace {
int32_t oh_audio_on_write(OH_AudioRenderer* /*renderer*/, void* userData, void* buffer, int32_t length) {
    if (!userData) return 0;
    return static_cast<AudioPlayer*>(userData)->on_write_data(buffer, length);
}
} // namespace
#endif

AudioPlayer::~AudioPlayer() {
    stop();
}

bool AudioPlayer::start(int32_t sample_rate, int32_t channels) {
    stop();
    {
        std::lock_guard<std::mutex> lk(pcm_mu_);
        ring_.assign(kRingCapacity, 0);
        read_pos_ = 0;
        write_pos_ = 0;
        buffered_ = 0;
    }
    decoded_pkts_.store(0);

#ifdef HAVE_FDK_AAC
    {
        std::lock_guard<std::mutex> lk(dec_mu_);
        aac_dec_ = aacDecoder_Open(TT_MP4_RAW, 1);
        if (aac_dec_) {
            // Apple Screen Sharing AAC-ELD: AOT=39 (31+7), 48kHz (idx=3), stereo (ch=2), 480 samples (flag=1), no SBR
            UCHAR conf_buf[4] = {0xF8, 0xE6, 0x50, 0x00};
            UCHAR* conf_ptr = conf_buf;
            UINT conf_len = sizeof(conf_buf);
            AAC_DECODER_ERROR err = aacDecoder_ConfigRaw(aac_dec_, &conf_ptr, &conf_len);
            if (err != AAC_DEC_OK) {
                DIAG_LOG("MacShareAudio", "fdk-aac ConfigRaw failed: 0x%x", static_cast<unsigned>(err));
                aacDecoder_Close(aac_dec_);
                aac_dec_ = nullptr;
            } else {
                pcm_scratch_.resize(2048 * 2);
                DIAG_LOG("MacShareAudio", "fdk-aac AAC-ELD decoder ready (48kHz stereo 480-sample)");
            }
        }
    }
#endif

#ifdef __OHOS__
    if (OH_AudioStreamBuilder_Create(&builder_, AUDIOSTREAM_TYPE_RENDERER) != AUDIOSTREAM_SUCCESS) {
        builder_ = nullptr;
        return false;
    }
    OH_AudioStreamBuilder_SetSamplingRate(builder_, sample_rate);
    OH_AudioStreamBuilder_SetChannelCount(builder_, channels);
    OH_AudioStreamBuilder_SetSampleFormat(builder_, AUDIOSTREAM_SAMPLE_S16LE);
    OH_AudioStreamBuilder_SetEncodingType(builder_, AUDIOSTREAM_ENCODING_TYPE_RAW);
    OH_AudioStreamBuilder_SetRendererInfo(builder_, AUDIOSTREAM_USAGE_MUSIC);
    OH_AudioStreamBuilder_SetLatencyMode(builder_, AUDIOSTREAM_LATENCY_MODE_FAST);

    OH_AudioRenderer_Callbacks cb{};
    cb.OH_AudioRenderer_OnWriteData = oh_audio_on_write;
    OH_AudioStreamBuilder_SetRendererCallback(builder_, cb, this);

    if (OH_AudioStreamBuilder_GenerateRenderer(builder_, &renderer_) != AUDIOSTREAM_SUCCESS || !renderer_) {
        OH_AudioStreamBuilder_Destroy(builder_);
        builder_ = nullptr;
        renderer_ = nullptr;
        return false;
    }

    started_.store(true);
    if (OH_AudioRenderer_Start(renderer_) != AUDIOSTREAM_SUCCESS) {
        stop();
        return false;
    }
    DIAG_LOG("MacShareAudio", "OHAudio started (%dHz, %dch)", sample_rate, channels);
    return true;
#else
    (void)sample_rate;
    (void)channels;
    started_.store(true);
    return true;
#endif
}

void AudioPlayer::stop() {
    started_.store(false);
#ifdef __OHOS__
    if (renderer_) {
        OH_AudioRenderer_Stop(renderer_);
        OH_AudioRenderer_Release(renderer_);
        renderer_ = nullptr;
    }
    if (builder_) {
        OH_AudioStreamBuilder_Destroy(builder_);
        builder_ = nullptr;
    }
#endif
#ifdef HAVE_FDK_AAC
    {
        std::lock_guard<std::mutex> lk(dec_mu_);
        if (aac_dec_) {
            aacDecoder_Close(aac_dec_);
            aac_dec_ = nullptr;
        }
    }
#endif
    std::lock_guard<std::mutex> lk(pcm_mu_);
    read_pos_ = 0;
    write_pos_ = 0;
    buffered_ = 0;
}

void AudioPlayer::push_aac_eld(const uint8_t* data, size_t len, uint32_t /*rtp_ts*/) {
#ifdef HAVE_FDK_AAC
    if (!started_.load() || !data || len == 0) return;

    std::lock_guard<std::mutex> lk(dec_mu_);
    if (!aac_dec_) return;

    UCHAR* in_ptr = const_cast<UCHAR*>(data);
    UINT in_len = static_cast<UINT>(len);
    UINT valid = in_len;
    AAC_DECODER_ERROR err = aacDecoder_Fill(aac_dec_, &in_ptr, &in_len, &valid);
    if (err != AAC_DEC_OK) return;

    err = aacDecoder_DecodeFrame(aac_dec_, pcm_scratch_.data(),
                                 static_cast<INT>(pcm_scratch_.size()), 0);
    if (err == AAC_DEC_OK) {
        CStreamInfo* info = aacDecoder_GetStreamInfo(aac_dec_);
        if (info && info->frameSize > 0 && info->numChannels > 0) {
            size_t bytes = static_cast<size_t>(info->frameSize) *
                           static_cast<size_t>(info->numChannels) * sizeof(INT_PCM);
            push_pcm(reinterpret_cast<const uint8_t*>(pcm_scratch_.data()), bytes);
            uint64_t cnt = decoded_pkts_.fetch_add(1) + 1;
            if (cnt <= 3) {
                DIAG_LOG("MacShareAudio", "FDK-AAC decoded #%llu sr=%d ch=%d samples=%d bytes=%zu",
                         static_cast<unsigned long long>(cnt), info->sampleRate, info->numChannels,
                         info->frameSize, bytes);
            }
        }
    } else {
        static std::atomic<uint32_t> err_cnt{0};
        if (err_cnt.fetch_add(1) < 5) {
            DIAG_LOG("MacShareAudio", "FDK-AAC DecodeFrame err=0x%x len=%zu",
                     static_cast<unsigned>(err), len);
        }
    }
#else
    (void)data; (void)len;
#endif
}

void AudioPlayer::push_pcm(const uint8_t* data, size_t len) {
    if (!started_.load() || !data || len == 0) return;
    std::lock_guard<std::mutex> lk(pcm_mu_);
    if (ring_.empty()) return;
    if (len >= kRingCapacity) {
        data += (len - kRingCapacity);
        len = kRingCapacity;
        read_pos_ = 0;
        write_pos_ = 0;
        buffered_ = 0;
    } else if (buffered_ + len > kRingCapacity) {
        size_t drop = (buffered_ + len) - kRingCapacity;
        read_pos_ = (read_pos_ + drop) % kRingCapacity;
        buffered_ -= drop;
    }
    size_t first = std::min(len, kRingCapacity - write_pos_);
    std::memcpy(ring_.data() + write_pos_, data, first);
    if (len > first) {
        std::memcpy(ring_.data(), data + first, len - first);
    }
    write_pos_ = (write_pos_ + len) % kRingCapacity;
    buffered_ += len;
}

#ifdef __OHOS__
int32_t AudioPlayer::on_write_data(void* buffer, int32_t length) {
    if (!buffer || length <= 0) return 0;
    auto* dst = static_cast<uint8_t*>(buffer);
    size_t req = static_cast<size_t>(length);
    std::lock_guard<std::mutex> lk(pcm_mu_);
    size_t avail = std::min(req, buffered_);
    if (avail > 0 && !ring_.empty()) {
        size_t first = std::min(avail, kRingCapacity - read_pos_);
        std::memcpy(dst, ring_.data() + read_pos_, first);
        if (avail > first) {
            std::memcpy(dst + first, ring_.data(), avail - first);
        }
        read_pos_ = (read_pos_ + avail) % kRingCapacity;
        buffered_ -= avail;
    }
    if (avail < req) {
        std::memset(dst + avail, 0, req - avail);
    }
    if (muted_.load()) {
        std::memset(dst, 0, req);
    }
    return 0;
}
#endif

} // namespace macshare
