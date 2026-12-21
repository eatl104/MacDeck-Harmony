#pragma once

#include "audio_player.h"
#include "media_offer.h"
#include "rtp_depacketizer.h"
#include "srtp_enc1103.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <functional>
#include <mutex>
#include <string>
#include <thread>

namespace macshare {

struct ConnectConfig {
    std::string host;
    uint16_t port = 5900;
    std::string username;
    std::string password;
    VideoCodec codec = VideoCodec::kHevc; // HEVC 4:2:0 or H.264 4:2:0
    uint32_t width = 1280;
    uint32_t height = 720;
    float scale = 0.5f;             // 0.5x / 0.75x / 1.0x relative to phone XComponent surface
    bool use_virtual_display = true; // Send 0x1d SetDisplayConfiguration to match phone aspect & scale
    bool enable_audio = false;       // Optional audio stream (UDP 5900 + OHAudio)
    bool enable_udp_log = false;     // Optional diagnostic UDP log to host:15909
    uint32_t max_bitrate_bps = 60000000;
};

struct SessionStats {
    std::string state = "Idle";
    std::string last_error;
    bool running = false;
    uint32_t canvas_w = 0;
    uint32_t canvas_h = 0;
    uint8_t payload_type = 0;
    uint64_t udp_packets = 0;
    uint64_t srtp_ok = 0;
    uint64_t srtp_bad = 0;
    uint64_t video_frames = 0;
    uint64_t keyframes = 0;
    uint64_t packet_gaps = 0;
    uint64_t audio_packets = 0;
    std::string cert_fingerprint;
};

class AppleHpClient {
public:
    using FrameCallback = std::function<void(const AccessUnit&)>;
    using StatusCallback = std::function<void(const std::string&)>;

    AppleHpClient() = default;
    ~AppleHpClient();

    bool start(const ConnectConfig& cfg, FrameCallback on_frame, StatusCallback on_status = nullptr);
    void stop();

    // Send Apple RFB PointerEvent over encrypted control channel.
    // x, y are normalized [0..1] screen coordinates; buttons: bit0=left, bit1=right, bit2=middle.
    void send_pointer_normalized(float nx, float ny, uint8_t buttons);

    // Send scroll wheel ticks at normalized position (dx/dy: positive = up/left, negative = down/right)
    void send_scroll_normalized(float nx, float ny, int dx, int dy);

    // Send RFB KeyEvent (0x04) using X11 keysym (Cmd=0xFFEB, Opt=0xFFE7, Ctrl=0xFFE3, Shift=0xFFE1)
    void send_key_event(uint32_t keysym, bool down);

    // Tap a key with optional modifier bitmask: bit0=Cmd, bit1=Opt, bit2=Ctrl, bit3=Shift
    void send_key_tap(uint32_t keysym, uint32_t mod_mask = 0);

    // Type UTF-8 text (ASCII via KeyEvents; non-ASCII/Chinese via 0x1f NSPasteboard + Cmd+V)
    void send_text_utf8(const std::string& text);

    // Push UTF-8 text to Mac NSPasteboard via Apple 0x1f HandleViewerClipboardSend
    bool send_clipboard_utf8(const std::string& text);

    // Push image bytes from local fd to Mac NSPasteboard via Apple 0x1f (PNG/JPEG/TIFF)
    bool send_clipboard_image_fd(int local_fd);

    // Latest clipboard text pushed by Mac (via 0x1f or 0x03 ServerCutText)
    std::string get_server_clipboard() const;

    // Latest clipboard image pushed by Mac (via 0x1f)
    struct ClipboardImageInfo {
        size_t size = 0;
        std::string ext;
        uint32_t rev = 0;
    };
    ClipboardImageInfo get_server_clipboard_image_info() const;
    bool save_server_clipboard_image_fd(int local_fd) const;

    // Async click helper (left=1, right=2, double-left=3) — non-blocking on caller thread
    void send_click_normalized(float nx, float ny, int button);

    // Mid-session dynamic resize (e.g. when folding/unfolding Mate X7)
    void send_virtual_display_resize(uint32_t w, uint32_t h);

    // Request keyframe refresh (re-send 0x1c)
    void request_keyframe();

    // Instant local audio mute/unmute without reconnecting
    void set_audio_muted(bool muted) { audio_player_.set_muted(muted); }

    SessionStats stats() const;
    bool is_running() const { return running_.load(); }
    bool is_streaming() const { return streaming_.load(); }

private:
    struct TxOp {
        enum class Kind { kMsg, kPointer, kDelayMs };
        Kind kind = Kind::kMsg;
        std::vector<uint8_t> msg;
        float nx = 0.0f;
        float ny = 0.0f;
        uint8_t buttons = 0;
        uint32_t delay_ms = 0;
    };

    void run_session();
    void run_tx_loop();
    void run_udp_video_loop();
    void run_udp_audio_loop();
    void run_udp_keepalive_loop();

    void enqueue_tx(TxOp op);
    void send_pointer_immediate(float nx, float ny, uint8_t buttons);
    bool tcp_send_all(const uint8_t* data, size_t len);
    bool tcp_recv_exact(uint8_t* data, size_t len);
    bool send_encrypted(const std::vector<uint8_t>& msg);
    void send_encrypted_async(std::vector<uint8_t> msg);

    bool do_ard_type30_auth(uint8_t out_ecb_key[16]);
    bool wait_for_enc1103(const uint8_t ecb_key[16]);
    bool send_plaintext_prelude();
    bool negotiate_420_media();

    void set_state(const std::string& st, const std::string& err = "");

    ConnectConfig cfg_;
    FrameCallback on_frame_;
    StatusCallback on_status_;

    std::atomic<bool> running_{false};
    std::atomic<bool> streaming_{false};
    std::atomic<uint64_t> ptr_cnt_{0};
    int tcp_fd_ = -1;
    int udp_video_fd_ = -1;
    int udp_audio_fd_ = -1;

    std::mutex tx_mu_;
    Enc1103Cipher cipher_;
    SrtpDecryptor srtp_rx_;
    SrtpDecryptor srtp_audio_rx_;
    AudioPlayer audio_player_;
    RtpVideoDepacketizer depacketizer_;

    std::mutex tx_q_mu_;
    std::condition_variable tx_q_cv_;
    std::deque<TxOp> tx_queue_;
    std::vector<uint8_t> last_msg_1c_;

    uint32_t audio_ssrc_ = 0;
    uint32_t video_ssrc_ = 0;
    std::atomic<uint16_t> fb_width_{1280};
    std::atomic<uint16_t> fb_height_{720};

    mutable std::mutex stats_mu_;
    SessionStats stats_;

    mutable std::mutex clip_mu_;
    std::string server_clipboard_;
    std::vector<uint8_t> server_clipboard_image_;
    std::string server_clipboard_image_ext_;
    uint32_t server_clipboard_image_rev_ = 0;

    std::thread main_thread_;
    std::thread tx_thread_;
    std::thread udp_rx_thread_;
    std::thread udp_audio_rx_thread_;
    std::thread keepalive_thread_;
};

} // namespace macshare
