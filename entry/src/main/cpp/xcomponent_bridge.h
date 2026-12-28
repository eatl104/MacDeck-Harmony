#pragma once

#include "apple_hp_client.h"
#include "hw_decoder.h"
#include "rdp_client.h"

#ifdef __OHOS__
#include <ace/xcomponent/native_interface_xcomponent.h>
#endif

namespace macshare {

enum class ActiveDesktopMode {
    kNone = 0,
    kMac = 1,
    kRdp = 2
};

class AppController {
public:
    static AppController& instance();

    bool connect(const ConnectConfig& cfg);
    bool connect_rdp(const RdpConnectConfig& cfg);
    bool switch_session(ActiveDesktopMode mode);
    void disconnect();
    void disconnect_mode(ActiveDesktopMode mode);
    bool is_mac_running() const { return client_.is_running(); }
    bool is_rdp_running() const { return rdp_client_.is_running(); }
    ActiveDesktopMode active_mode() const { return active_mode_.load(); }
    void send_pointer(float nx, float ny, uint8_t buttons);
    void send_scroll(float nx, float ny, int dx, int dy);
    void click_at_cursor(int button); // 1 = left, 2 = right, 3 = double left
    void send_key_event(uint32_t keysym, bool down);
    void send_key_tap(uint32_t keysym, uint32_t mod_mask);
    void send_text(const std::string& text);
    void send_clipboard(const std::string& text);
    bool send_clipboard_image_fd(int local_fd);
    std::string get_server_clipboard();
    AppleHpClient::ClipboardImageInfo get_server_clipboard_image_info();
    bool save_server_clipboard_image_fd(int local_fd);
    void request_keyframe();
    void set_audio_muted(bool muted);
    void set_background_paused(bool paused);
    SessionStats get_stats();
    uint64_t decoded_frames() const;

#ifdef __OHOS__
    void register_xcomponent(OH_NativeXComponent* xcomp);
    void on_surface_created(OH_NativeXComponent* xcomp, void* window);
    void on_surface_changed(OH_NativeXComponent* xcomp, void* window);
    void on_surface_destroyed();
#endif

private:
    AppController() = default;
    void compute_target_dims(float scale, uint32_t& out_w, uint32_t& out_h) const;

    AppleHpClient client_;
    RdpClient rdp_client_;
    HwVideoDecoder decoder_;
    std::atomic<ActiveDesktopMode> active_mode_{ActiveDesktopMode::kNone};
    std::mutex ctrl_mu_;
#ifdef __OHOS__
    OHNativeWindow* native_window_ = nullptr;
#endif
    uint32_t surf_w_ = 1280;
    uint32_t surf_h_ = 720;
    uint32_t last_vdisp_w_ = 0;
    uint32_t last_vdisp_h_ = 0;
    float active_scale_ = 0.5f;
    bool active_use_vdisp_ = false;
    bool mac_user_muted_ = true;
    VideoCodec active_codec_ = VideoCodec::kHevc;
    std::atomic<bool> background_paused_{false};
    std::atomic<bool> waiting_for_keyframe_{false};

    std::atomic<float> cursor_x_{0.5f};
    std::atomic<float> cursor_y_{0.5f};
};

} // namespace macshare
