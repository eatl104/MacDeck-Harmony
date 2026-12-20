#pragma once

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>

#ifdef __OHOS__
#include <native_window/external_window.h>
#endif

struct rdp_freerdp;

namespace macshare {

struct RdpConnectConfig {
    std::string host;
    int port = 3389;
    std::string username;
    std::string password;
    std::string domain;
    uint32_t width = 1280;
    uint32_t height = 720;
};

struct RdpSessionStats {
    bool running = false;
    uint32_t canvas_w = 0;
    uint32_t canvas_h = 0;
    uint64_t video_frames = 0;
    std::string state = "Idle";
    std::string last_error;
};

class RdpClient {
public:
    RdpClient();
    ~RdpClient();

#ifdef __OHOS__
    void set_native_window(OHNativeWindow* window);
#endif

    bool start(const RdpConnectConfig& cfg);
    void stop();

    void send_pointer_normalized(float nx, float ny, uint8_t buttons);
    void send_scroll_normalized(float nx, float ny, int dx, int dy);
    void send_click_normalized(float nx, float ny, int button);
    void send_key_event(uint32_t keysym, bool down);
    void send_key_tap(uint32_t keysym, uint32_t mod_mask);
    void send_text_utf8(const std::string& text);
    void request_refresh();

    RdpSessionStats stats() const;
    uint64_t decoded_frames() const { return frames_.load(); }

    // Called from FreeRDP C callbacks
    void on_end_paint(const uint8_t* rgba, uint32_t w, uint32_t h, uint32_t stride);
    void on_desktop_resize(uint32_t w, uint32_t h);

private:
    void worker_loop();
    void set_state(const std::string& st, const std::string& err = "");

    RdpConnectConfig cfg_;
    std::atomic<bool> stop_req_{false};
    std::atomic<bool> running_{false};
    std::atomic<bool> connected_{false};
    std::thread worker_;

    mutable std::mutex inst_mu_;
    rdp_freerdp* instance_ = nullptr;
    uint8_t last_buttons_ = 0;

    std::atomic<uint32_t> width_{1280};
    std::atomic<uint32_t> height_{720};
    std::atomic<uint64_t> frames_{0};

    mutable std::mutex state_mu_;
    std::string state_ = "Idle";
    std::string last_error_;

#ifdef __OHOS__
    std::mutex win_mu_;
    OHNativeWindow* window_ = nullptr;
    uint32_t configured_w_ = 0;
    uint32_t configured_h_ = 0;
#endif
};

} // namespace macshare
