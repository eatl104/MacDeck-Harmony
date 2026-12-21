#pragma once

#include <atomic>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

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
    std::string expected_fingerprint;
    std::string share_dir;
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
    std::string cert_fingerprint;
};

struct RdpInputOp {
    enum class Kind {
        kPointer,
        kScroll,
        kClick,
        kKey,
        kKeyTap,
        kText,
        kRefresh
    };
    Kind kind = Kind::kPointer;
    float nx = 0.0f;
    float ny = 0.0f;
    uint8_t buttons = 0;
    int dx = 0;
    int dy = 0;
    int button = 1;
    uint32_t keysym = 0;
    bool down = false;
    uint32_t mod_mask = 0;
    std::string text;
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
    bool is_running() const { return running_.load(); }
    const std::string& share_dir() const { return cfg_.share_dir; }
    uint64_t decoded_frames() const { return frames_.load(); }

    // Called from FreeRDP C callbacks
    void on_end_paint(const uint8_t* rgba, uint32_t w, uint32_t h, uint32_t stride);
    void on_desktop_resize(uint32_t w, uint32_t h);
    bool on_verify_certificate(const char* fingerprint);

private:
    void worker_loop();
    void enqueue_input(RdpInputOp&& op);
    void drain_inputs_on_worker(rdp_freerdp* inst);
    void apply_key_event_on_worker(rdp_freerdp* inst, uint32_t keysym, bool down);
    void set_state(const std::string& st, const std::string& err = "");
    void clear_sensitive();

    RdpConnectConfig cfg_;
    std::atomic<bool> stop_req_{false};
    std::atomic<bool> running_{false};
    std::atomic<bool> connected_{false};
    std::thread worker_;

    mutable std::mutex inst_mu_;
    rdp_freerdp* instance_ = nullptr;
    uint8_t last_buttons_ = 0;

    // Thread-safe input queue consumed exclusively on worker_loop
    std::mutex input_mu_;
    std::deque<RdpInputOp> input_queue_;
    void* input_event_ = nullptr; // WinPR HANDLE

    std::atomic<uint32_t> width_{1280};
    std::atomic<uint32_t> height_{720};
    std::atomic<uint64_t> frames_{0};

    mutable std::mutex state_mu_;
    std::string state_ = "Idle";
    std::string last_error_;
    std::string cert_fingerprint_;

#ifdef __OHOS__
    std::mutex win_mu_;
    OHNativeWindow* window_ = nullptr;
    uint32_t configured_w_ = 0;
    uint32_t configured_h_ = 0;
    uint32_t cached_src_w_ = 0;
    uint32_t cached_dst_w_ = 0;
    std::vector<uint32_t> cached_x_map_;
#endif
};

} // namespace macshare
