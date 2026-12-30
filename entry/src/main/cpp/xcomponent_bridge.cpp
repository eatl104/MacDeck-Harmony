#include "xcomponent_bridge.h"
#include "debug_log.h"

#include <algorithm>
#include <cmath>

#define LOGI(...) DIAG_LOG("MacShareBridge", __VA_ARGS__)

namespace macshare {

namespace {
uint32_t align16(uint32_t v) {
    return (v + 8u) & ~15u;
}
} // namespace

AppController& AppController::instance() {
    static AppController inst;
    return inst;
}

void AppController::compute_target_dims(float scale, uint32_t& out_w, uint32_t& out_h) const {
    if (scale < 0.25f) scale = 0.25f;
    if (scale > 1.0f) scale = 1.0f;

    uint32_t sw = surf_w_ > 0 ? surf_w_ : 2416;
    uint32_t sh = surf_h_ > 0 ? surf_h_ : 2210;

    // Fit within macOS VirtualDisplay max bounds (3840x2160) while preserving exact aspect ratio
    double target_w = static_cast<double>(sw) * static_cast<double>(scale);
    double target_h = static_cast<double>(sh) * static_cast<double>(scale);
    if (target_w > 3840.0) {
        double r = 3840.0 / target_w;
        target_w *= r;
        target_h *= r;
    }
    if (target_h > 2160.0) {
        double r = 2160.0 / target_h;
        target_w *= r;
        target_h *= r;
    }

    out_w = std::max<uint32_t>(640, align16(static_cast<uint32_t>(std::lround(target_w))));
    out_h = std::max<uint32_t>(480, align16(static_cast<uint32_t>(std::lround(target_h))));
}

bool AppController::connect(const ConnectConfig& in_cfg) {
    std::lock_guard<std::mutex> lk(ctrl_mu_);
    bool was_rdp = (active_mode_.load() == ActiveDesktopMode::kRdp);
#ifdef __OHOS__
    // Keep RDP session alive in background if running; just detach its surface
    rdp_client_.set_native_window(nullptr);
#endif
    active_mode_.store(ActiveDesktopMode::kMac);
    background_paused_.store(false);
    waiting_for_keyframe_.store(false);
#ifdef __OHOS__
    if (native_window_) {
        // Re-bind surface so OH_VideoDecoder cleanly reclaims buffer geometry after RDP RGBA_8888
        if (was_rdp) {
            decoder_.stop();
        }
        decoder_.set_surface(native_window_, surf_w_, surf_h_);
    }
#endif
    ConnectConfig cfg = in_cfg;
    active_codec_ = cfg.codec;
    active_scale_ = cfg.scale;
    active_use_vdisp_ = cfg.use_virtual_display;

    DiagLogger::instance().set_udp_target(cfg.enable_udp_log ? cfg.host : "", 15909);
    uint32_t target_w = cfg.width;
    uint32_t target_h = cfg.height;
    compute_target_dims(cfg.scale, target_w, target_h);
    cfg.width = target_w;
    cfg.height = target_h;
    last_vdisp_w_ = target_w;
    last_vdisp_h_ = target_h;

    bool dec_ok = decoder_.start(cfg.codec, cfg.width, cfg.height);
    LOGI("connect host=%s codec=%d scale=%.2f vdisp=%d audio=%d surf=%ux%u target=%ux%u dec_ok=%d rdp_bg=%d",
         cfg.host.c_str(), static_cast<int>(cfg.codec), cfg.scale,
         cfg.use_virtual_display ? 1 : 0, cfg.enable_audio ? 1 : 0,
         surf_w_, surf_h_, cfg.width, cfg.height, dec_ok ? 1 : 0,
         rdp_client_.is_running() ? 1 : 0);

    client_.set_audio_muted(mac_user_muted_);
    return client_.start(
        cfg,
        [this](const AccessUnit& au) {
            if (active_mode_.load() != ActiveDesktopMode::kMac) {
                return;
            }
            if (background_paused_.load()) {
                waiting_for_keyframe_.store(true);
                return;
            }
            if (au.codec != active_codec_) {
                active_codec_ = au.codec;
                auto st = client_.stats();
                uint32_t w = st.canvas_w > 0 ? st.canvas_w : surf_w_;
                uint32_t h = st.canvas_h > 0 ? st.canvas_h : surf_h_;
                decoder_.start(au.codec, w, h);
                waiting_for_keyframe_.store(true);
            }
            if (waiting_for_keyframe_.load()) {
                if (au.is_codec_config) {
                    decoder_.push_access_unit(au);
                    return;
                }
                if (!au.is_keyframe) {
                    return;
                }
                waiting_for_keyframe_.store(false);
            }
            decoder_.push_access_unit(au);
        },
        nullptr
    );
}

bool AppController::connect_rdp(const RdpConnectConfig& in_cfg) {
    std::lock_guard<std::mutex> lk(ctrl_mu_);
    // Keep Mac session alive in background if running; stop decoder & mute background audio
    active_mode_.store(ActiveDesktopMode::kRdp);
    decoder_.stop();
    if (client_.is_running()) {
        client_.set_audio_muted(true);
    }
#ifdef __OHOS__
    if (native_window_) {
        rdp_client_.set_native_window(native_window_);
    }
#endif

    RdpConnectConfig cfg = in_cfg;
    if (cfg.width == 0 || cfg.height == 0) {
        // Match current screen aspect ratio cleanly (up to 1920px on longest side)
        uint32_t sw = surf_w_ > 0 ? surf_w_ : 1600;
        uint32_t sh = surf_h_ > 0 ? surf_h_ : 1200;
        double tw = static_cast<double>(sw);
        double th = static_cast<double>(sh);
        double max_side = std::max(tw, th);
        if (max_side > 1920.0) {
            double r = 1920.0 / max_side;
            tw *= r;
            th *= r;
        }
        cfg.width = std::max<uint32_t>(800, (static_cast<uint32_t>(std::lround(tw)) + 2u) & ~3u);
        cfg.height = std::max<uint32_t>(600, (static_cast<uint32_t>(std::lround(th)) + 2u) & ~3u);
    }
    LOGI("connect_rdp host=%s:%d mac_bg=%d", cfg.host.c_str(), cfg.port, client_.is_running() ? 1 : 0);
    return rdp_client_.start(cfg);
}

bool AppController::switch_session(ActiveDesktopMode mode) {
    std::lock_guard<std::mutex> lk(ctrl_mu_);
    if (mode == ActiveDesktopMode::kMac) {
        if (!client_.is_running()) return false;
        if (active_mode_.load() == ActiveDesktopMode::kMac) return true;
#ifdef __OHOS__
        rdp_client_.set_native_window(nullptr);
#endif
        active_mode_.store(ActiveDesktopMode::kMac);
        background_paused_.store(false);
        waiting_for_keyframe_.store(true);
#ifdef __OHOS__
        if (native_window_) {
            decoder_.stop();
            decoder_.set_surface(native_window_, surf_w_, surf_h_);
            auto st = client_.stats();
            uint32_t w = st.canvas_w > 0 ? st.canvas_w : surf_w_;
            uint32_t h = st.canvas_h > 0 ? st.canvas_h : surf_h_;
            decoder_.start(active_codec_, w, h);
        }
#endif
        client_.set_audio_muted(mac_user_muted_);
        client_.request_keyframe();
        LOGI("switch_session -> Mac (instant)");
        return true;
    }
    if (mode == ActiveDesktopMode::kRdp) {
        if (!rdp_client_.is_running()) return false;
        if (active_mode_.load() == ActiveDesktopMode::kRdp) return true;
        active_mode_.store(ActiveDesktopMode::kRdp);
        decoder_.stop();
        if (client_.is_running()) {
            client_.set_audio_muted(true);
        }
#ifdef __OHOS__
        if (native_window_) {
            rdp_client_.set_native_window(native_window_);
        }
#endif
        rdp_client_.request_refresh();
        LOGI("switch_session -> RDP (instant)");
        return true;
    }
    return false;
}

void AppController::disconnect() {
    disconnect_mode(ActiveDesktopMode::kNone);
}

void AppController::disconnect_mode(ActiveDesktopMode mode) {
    std::lock_guard<std::mutex> lk(ctrl_mu_);
    if (mode == ActiveDesktopMode::kNone) {
        client_.stop();
        rdp_client_.stop();
        decoder_.stop();
        active_mode_.store(ActiveDesktopMode::kNone);
        return;
    }
    if (mode == ActiveDesktopMode::kMac) {
        client_.stop();
        if (active_mode_.load() == ActiveDesktopMode::kMac) {
            decoder_.stop();
            active_mode_.store(ActiveDesktopMode::kNone);
        }
        return;
    }
    if (mode == ActiveDesktopMode::kRdp) {
        rdp_client_.stop();
        if (active_mode_.load() == ActiveDesktopMode::kRdp) {
            active_mode_.store(ActiveDesktopMode::kNone);
        }
    }
}

void AppController::send_pointer(float nx, float ny, uint8_t buttons) {
    float cx = std::clamp(nx, 0.0f, 1.0f);
    float cy = std::clamp(ny, 0.0f, 1.0f);
    cursor_x_.store(cx);
    cursor_y_.store(cy);
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_pointer_normalized(cx, cy, buttons);
    } else {
        client_.send_pointer_normalized(cx, cy, buttons);
    }
}

void AppController::send_scroll(float nx, float ny, int dx, int dy) {
    float cx = std::clamp(nx, 0.0f, 1.0f);
    float cy = std::clamp(ny, 0.0f, 1.0f);
    cursor_x_.store(cx);
    cursor_y_.store(cy);
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_scroll_normalized(cx, cy, dx, dy);
    } else {
        client_.send_scroll_normalized(cx, cy, dx, dy);
    }
}

void AppController::click_at_cursor(int button) {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_click_normalized(cursor_x_.load(), cursor_y_.load(), button);
    } else {
        client_.send_click_normalized(cursor_x_.load(), cursor_y_.load(), button);
    }
}

void AppController::send_key_event(uint32_t keysym, bool down) {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_key_event(keysym, down);
    } else {
        client_.send_key_event(keysym, down);
    }
}

void AppController::send_key_tap(uint32_t keysym, uint32_t mod_mask) {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_key_tap(keysym, mod_mask);
    } else {
        client_.send_key_tap(keysym, mod_mask);
    }
}

void AppController::send_text(const std::string& text) {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.send_text_utf8(text);
    } else {
        client_.send_text_utf8(text);
    }
}

bool AppController::send_clipboard(const std::string& text) {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        if (!rdp_client_.is_running()) return false;
        rdp_client_.send_text_utf8(text);
        return true;
    }
    return client_.send_clipboard_utf8(text);
}

bool AppController::send_clipboard_image_fd(int local_fd) {
    return client_.send_clipboard_image_fd(local_fd);
}

std::string AppController::get_server_clipboard() {
    return client_.get_server_clipboard();
}

AppleHpClient::ClipboardImageInfo AppController::get_server_clipboard_image_info() {
    return client_.get_server_clipboard_image_info();
}

bool AppController::save_server_clipboard_image_fd(int local_fd) {
    return client_.save_server_clipboard_image_fd(local_fd);
}

void AppController::request_keyframe() {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        rdp_client_.request_refresh();
    } else {
        client_.request_keyframe();
    }
}

void AppController::set_background_paused(bool paused) {
    std::lock_guard<std::mutex> lk(ctrl_mu_);
    bool was_paused = background_paused_.exchange(paused);
    if (paused) {
        // Keep network sessions alive but stop decoding/rendering and mute audio to save battery/CPU
#ifdef __OHOS__
        if (active_mode_.load() == ActiveDesktopMode::kRdp) {
            rdp_client_.set_native_window(nullptr);
        }
#endif
        if (client_.is_running()) {
            client_.set_audio_muted(true);
        }
        LOGI("set_background_paused -> true");
    } else {
#ifdef __OHOS__
        if (active_mode_.load() == ActiveDesktopMode::kRdp && native_window_) {
            rdp_client_.set_native_window(native_window_);
            if (was_paused) {
                rdp_client_.request_refresh();
            }
        }
#endif
        if (active_mode_.load() == ActiveDesktopMode::kMac && client_.is_running()) {
            client_.set_audio_muted(mac_user_muted_);
            if (was_paused) {
                // Gate on a fresh IDR keyframe only when actually resuming from background pause
                waiting_for_keyframe_.store(true);
                client_.request_keyframe();
            }
        }
        LOGI("set_background_paused -> false (was_paused=%d)", was_paused ? 1 : 0);
    }
}

void AppController::set_audio_muted(bool muted) {
    mac_user_muted_ = muted;
    if (active_mode_.load() == ActiveDesktopMode::kMac) {
        client_.set_audio_muted(muted);
    }
}

SessionStats AppController::get_stats() {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        auto r = rdp_client_.stats();
        SessionStats st;
        st.running = r.running;
        st.canvas_w = r.canvas_w;
        st.canvas_h = r.canvas_h;
        st.video_frames = r.video_frames;
        st.payload_type = 200;
        st.state = r.state;
        st.last_error = r.last_error;
        st.cert_fingerprint = r.cert_fingerprint;
        return st;
    }
    return client_.stats();
}

uint64_t AppController::decoded_frames() const {
    if (active_mode_.load() == ActiveDesktopMode::kRdp) {
        return rdp_client_.decoded_frames();
    }
    return decoder_.decoded_frames();
}

#ifdef __OHOS__
namespace {
void xc_on_surface_created(OH_NativeXComponent* comp, void* window) {
    AppController::instance().on_surface_created(comp, window);
}
void xc_on_surface_changed(OH_NativeXComponent* comp, void* window) {
    AppController::instance().on_surface_changed(comp, window);
}
void xc_on_surface_destroyed(OH_NativeXComponent* /*comp*/, void* /*window*/) {
    AppController::instance().on_surface_destroyed();
}
} // namespace

void AppController::register_xcomponent(OH_NativeXComponent* xcomp) {
    if (!xcomp) return;
    static OH_NativeXComponent_Callback cb{};
    cb.OnSurfaceCreated = xc_on_surface_created;
    cb.OnSurfaceChanged = xc_on_surface_changed;
    cb.OnSurfaceDestroyed = xc_on_surface_destroyed;
    cb.DispatchTouchEvent = nullptr;
    OH_NativeXComponent_RegisterCallback(xcomp, &cb);
    LOGI("Registered OH_NativeXComponent callbacks");
}

void AppController::on_surface_created(OH_NativeXComponent* xcomp, void* window) {
    uint64_t w = 1280, h = 720;
    OH_NativeXComponent_GetXComponentSize(xcomp, window, &w, &h);
    surf_w_ = static_cast<uint32_t>(w);
    surf_h_ = static_cast<uint32_t>(h);
    native_window_ = static_cast<OHNativeWindow*>(window);
    auto mode = active_mode_.load();
    if (mode == ActiveDesktopMode::kRdp) {
        rdp_client_.set_native_window(native_window_);
        rdp_client_.request_refresh();
    } else if (mode == ActiveDesktopMode::kMac) {
        decoder_.set_surface(native_window_, surf_w_, surf_h_);
    } else {
        decoder_.set_surface(native_window_, surf_w_, surf_h_);
        rdp_client_.set_native_window(native_window_);
    }
    LOGI("XComponent Surface created: %ux%u", surf_w_, surf_h_);
}

void AppController::on_surface_changed(OH_NativeXComponent* xcomp, void* window) {
    uint64_t w = 1280, h = 720;
    OH_NativeXComponent_GetXComponentSize(xcomp, window, &w, &h);
    uint32_t nw = static_cast<uint32_t>(w);
    uint32_t nh = static_cast<uint32_t>(h);
    if (nw == surf_w_ && nh == surf_h_) return;
    double old_ar = (surf_h_ > 0) ? (static_cast<double>(surf_w_) / static_cast<double>(surf_h_)) : 1.0;
    double new_ar = (nh > 0) ? (static_cast<double>(nw) / static_cast<double>(nh)) : 1.0;
    bool width_changed = (std::abs(static_cast<int>(nw) - static_cast<int>(surf_w_)) >= 64);
    bool aspect_changed = (std::fabs(new_ar - old_ar) > 0.18);
    surf_w_ = nw;
    surf_h_ = nh;
    LOGI("XComponent Surface changed: %ux%u", surf_w_, surf_h_);
    if (!client_.is_running()) {
        decoder_.set_surface(static_cast<OHNativeWindow*>(window), surf_w_, surf_h_);
    } else if (active_use_vdisp_ && client_.is_streaming() && width_changed && aspect_changed) {
        // Only send dynamic 0x1d resize on actual screen fold/unfold/rotation,
        // never when keyboard opens/closes (which preserves video aspect ratio).
        uint32_t tw = 0, th = 0;
        compute_target_dims(active_scale_, tw, th);
        if (std::abs(static_cast<int>(tw) - static_cast<int>(last_vdisp_w_)) >= 32 ||
            std::abs(static_cast<int>(th) - static_cast<int>(last_vdisp_h_)) >= 32) {
            last_vdisp_w_ = tw;
            last_vdisp_h_ = th;
            client_.send_virtual_display_resize(tw, th);
        }
    }
}

void AppController::on_surface_destroyed() {
    native_window_ = nullptr;
    rdp_client_.set_native_window(nullptr);
    decoder_.stop();
    decoder_.set_surface(nullptr, 0, 0);
}
#endif

} // namespace macshare
