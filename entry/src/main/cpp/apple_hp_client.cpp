#include "apple_hp_client.h"
#include "crypto_primitives.h"
#include "debug_log.h"

#include <arpa/inet.h>
#include <chrono>
#include <cstring>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <unistd.h>
#include <zlib.h>

namespace macshare {

namespace {

inline uint16_t read_be16(const uint8_t* p) {
    return static_cast<uint16_t>((static_cast<uint16_t>(p[0]) << 8) | p[1]);
}
inline uint32_t read_be32(const uint8_t* p) {
    return (static_cast<uint32_t>(p[0]) << 24) |
           (static_cast<uint32_t>(p[1]) << 16) |
           (static_cast<uint32_t>(p[2]) << 8) |
           static_cast<uint32_t>(p[3]);
}
inline void push_be16(std::vector<uint8_t>& v, uint16_t x) {
    v.push_back(static_cast<uint8_t>((x >> 8) & 0xFF));
    v.push_back(static_cast<uint8_t>(x & 0xFF));
}
inline void push_be32(std::vector<uint8_t>& v, uint32_t x) {
    v.push_back(static_cast<uint8_t>((x >> 24) & 0xFF));
    v.push_back(static_cast<uint8_t>((x >> 16) & 0xFF));
    v.push_back(static_cast<uint8_t>((x >> 8) & 0xFF));
    v.push_back(static_cast<uint8_t>(x & 0xFF));
}

// Apple ViewerInfo (0x21) + 0x12 follow-up
std::vector<uint8_t> build_viewer_info_and_0x12() {
    std::vector<uint8_t> m;
    m.push_back(0x21); // CLI_VIEWER_INFO
    m.push_back(0x00);
    push_be16(m, 0x003E); // msgSize
    push_be16(m, 0x0001); // msgVersion
    push_be32(m, 2);      // app_id
    push_be32(m, 6); push_be32(m, 1); push_be32(m, 0);   // app_ver 6.1.0
    push_be32(m, 15); push_be32(m, 3); push_be32(m, 0); // os_ver 15.3.0

    uint8_t mask[32]{};
    mask[0] = 0xB0;
    mask[2] = 0x0C;
    mask[3] = 0x03;
    mask[4] = 0x90;
    mask[10] = 0x40;
    m.insert(m.end(), mask, mask + 32);

    // 12-byte 0x12 follow-up
    m.push_back(0x12);
    m.push_back(0x00);
    push_be16(m, 1);
    push_be16(m, 1);
    push_be16(m, 1);
    push_be32(m, 1);
    return m;
}

// 0x1d HandleSetDisplayConfiguration — creates a virtual display matching the
// phone's exact aspect ratio at 1x flat (non-Retina) backing so macOS renders
// directly at our scaled resolution instead of 2x Retina 4K.
std::vector<uint8_t> build_virtual_display_0x1d(uint32_t width, uint32_t height, float hidpi_scale = 1.0f) {
    constexpr uint16_t kModeCount = 5;
    constexpr size_t kDiSize = 0x9C + 28 * kModeCount;
    std::vector<uint8_t> di(kDiSize, 0);

    auto put_be16 = [&](size_t off, uint16_t v) {
        di[off] = static_cast<uint8_t>((v >> 8) & 0xFF);
        di[off + 1] = static_cast<uint8_t>(v & 0xFF);
    };
    auto put_be32 = [&](size_t off, uint32_t v) {
        di[off] = static_cast<uint8_t>((v >> 24) & 0xFF);
        di[off + 1] = static_cast<uint8_t>((v >> 16) & 0xFF);
        di[off + 2] = static_cast<uint8_t>((v >> 8) & 0xFF);
        di[off + 3] = static_cast<uint8_t>(v & 0xFF);
    };
    auto put_be_f32 = [&](size_t off, float f) {
        uint32_t bits = 0;
        std::memcpy(&bits, &f, 4);
        put_be32(off, bits);
    };
    auto put_be_f64 = [&](size_t off, double d) {
        uint64_t bits = 0;
        std::memcpy(&bits, &d, 8);
        put_be32(off, static_cast<uint32_t>(bits >> 32));
        put_be32(off + 4, static_cast<uint32_t>(bits & 0xFFFFFFFFu));
    };

    put_be16(0x00, static_cast<uint16_t>(kDiSize));
    const char* dname = "HarmonyOS Virtual Display";
    std::memcpy(di.data() + 0x02, dname, std::strlen(dname));
    put_be32(0x7A, 1);    // DYNAMIC_RESOLUTION
    put_be32(0x7E, 4);    // virtual display
    put_be_f32(0x82, 369.4545593261719f);
    put_be32(0x86, 0x434FD174u); // 207.818176f
    put_be32(0x8A, 3840); // max_width
    put_be32(0x8E, 2160); // max_height
    put_be16(0x92, 0);    // current_mode_index
    put_be16(0x94, 0);    // preferred_mode_index
    put_be32(0x96, 7);    // reserved (native sends 7)
    put_be16(0x9A, kModeCount);

    static constexpr uint32_t kNativePts[5][2] = {
        {1920, 1080}, {1440, 900}, {1920, 1080}, {1440, 810}, {1312, 848}
    };
    double sx = static_cast<double>(width) / 1920.0;
    double sy = static_cast<double>(height) / 1080.0;
    for (uint16_t i = 0; i < kModeCount; ++i) {
        uint32_t msw = static_cast<uint32_t>(kNativePts[i][0] * sx + 0.5);
        uint32_t msh = static_cast<uint32_t>(kNativePts[i][1] * sy + 0.5);
        if (i == 0) { msw = width; msh = height; }
        uint32_t mw = static_cast<uint32_t>(msw * hidpi_scale + 0.5);
        uint32_t mh = static_cast<uint32_t>(msh * hidpi_scale + 0.5);
        size_t m = 0x9C + 28 * i;
        put_be32(m + 0x00, mw);
        put_be32(m + 0x04, mh);
        put_be32(m + 0x08, msw);
        put_be32(m + 0x0C, msh);
        put_be_f64(m + 0x10, 60.0);
        put_be32(m + 0x18, 0); // SDR
    }

    std::vector<uint8_t> msg;
    msg.reserve(12 + kDiSize);
    msg.push_back(0x1D); // CLI_VIRTUAL_DISPLAY
    msg.push_back(0x00);
    push_be16(msg, static_cast<uint16_t>(8 + kDiSize));
    push_be16(msg, 1);
    push_be16(msg, 1);
    push_be32(msg, 0);
    msg.insert(msg.end(), di.begin(), di.end());
    return msg;
}

std::vector<uint8_t> build_set_encodings_hp() {
    static constexpr int32_t kEncs[] = {
        1010, 1011, 1002, 6, 16, 1104, 1100,
        -223, 1101, 1105, 1107, 1109, 1110
    };
    std::vector<uint8_t> m;
    m.push_back(0x02); // SetEncodings
    m.push_back(0x00);
    push_be16(m, static_cast<uint16_t>(sizeof(kEncs) / sizeof(kEncs[0])));
    for (int32_t e : kEncs) {
        push_be32(m, static_cast<uint32_t>(e));
    }
    return m;
}

std::vector<uint8_t> build_fbu_request(uint16_t w, uint16_t h, bool incremental) {
    std::vector<uint8_t> m;
    m.push_back(0x03);
    m.push_back(incremental ? 1 : 0);
    push_be16(m, 0);
    push_be16(m, 0);
    push_be16(m, w);
    push_be16(m, h);
    return m;
}

int connect_tcp(const std::string& host, uint16_t port) {
    struct addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo* res = nullptr;
    std::string port_s = std::to_string(port);
    if (::getaddrinfo(host.c_str(), port_s.c_str(), &hints, &res) != 0 || !res) {
        return -1;
    }
    int fd = ::socket(res->ai_family, res->ai_socktype, res->ai_protocol);
    if (fd >= 0) {
        int one = 1;
        ::setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
        struct timeval tv{};
        tv.tv_sec = 8;
        ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        ::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        if (::connect(fd, res->ai_addr, res->ai_addrlen) != 0) {
            ::close(fd);
            fd = -1;
        }
    }
    ::freeaddrinfo(res);
    return fd;
}

int connect_udp_bound(const std::string& host, uint16_t local_port, uint16_t remote_port) {
    struct addrinfo hints{};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    struct addrinfo* res = nullptr;
    std::string port_s = std::to_string(remote_port);
    if (::getaddrinfo(host.c_str(), port_s.c_str(), &hints, &res) != 0 || !res) {
        return -1;
    }
    int fd = ::socket(AF_INET, SOCK_DGRAM, 0);
    if (fd >= 0) {
        int one = 1;
        ::setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        int rcvbuf = 8 * 1024 * 1024;
        ::setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &rcvbuf, sizeof(rcvbuf));

        struct sockaddr_in local{};
        local.sin_family = AF_INET;
        local.sin_addr.s_addr = INADDR_ANY;
        local.sin_port = htons(local_port);
        // Bind to 5900/5901 if available; fall back to ephemeral port if occupied
        if (::bind(fd, reinterpret_cast<struct sockaddr*>(&local), sizeof(local)) != 0) {
            local.sin_port = 0;
            ::bind(fd, reinterpret_cast<struct sockaddr*>(&local), sizeof(local));
        }
        struct timeval tv{};
        tv.tv_sec = 0;
        tv.tv_usec = 200000; // 200 ms poll timeout
        ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

        if (::connect(fd, res->ai_addr, res->ai_addrlen) != 0) {
            ::close(fd);
            fd = -1;
        }
    }
    ::freeaddrinfo(res);
    return fd;
}

} // namespace

AppleHpClient::~AppleHpClient() {
    stop();
}

void AppleHpClient::set_state(const std::string& st, const std::string& err) {
    DIAG_LOG("MacShareClient", "state=%s%s%s", st.c_str(), err.empty() ? "" : " err=", err.c_str());
    {
        std::lock_guard<std::mutex> lk(stats_mu_);
        stats_.state = st;
        if (!err.empty()) stats_.last_error = err;
    }
    if (on_status_) {
        on_status_(err.empty() ? st : (st + ": " + err));
    }
}

SessionStats AppleHpClient::stats() const {
    std::lock_guard<std::mutex> lk(stats_mu_);
    SessionStats st = stats_;
    st.running = running_.load();
    return st;
}

bool AppleHpClient::start(const ConnectConfig& cfg, FrameCallback on_frame, StatusCallback on_status) {
    stop();
    cfg_ = cfg;
    on_frame_ = std::move(on_frame);
    on_status_ = std::move(on_status);
    {
        std::lock_guard<std::mutex> lk(stats_mu_);
        stats_ = SessionStats{};
        stats_.state = "Connecting";
        stats_.running = true;
    }
    {
        std::lock_guard<std::mutex> lk(tx_q_mu_);
        tx_queue_.clear();
    }
    depacketizer_.reset(cfg.codec);
    streaming_.store(false);
    ptr_cnt_.store(0);
    running_.store(true);
    main_thread_ = std::thread(&AppleHpClient::run_session, this);
    return true;
}

void AppleHpClient::stop() {
    running_.store(false);
    streaming_.store(false);
    tx_q_cv_.notify_all();
    // Shutdown sockets first to unblock recv/send without closing fd while threads still use it
    if (tcp_fd_ >= 0) ::shutdown(tcp_fd_, SHUT_RDWR);
    if (udp_video_fd_ >= 0) ::shutdown(udp_video_fd_, SHUT_RDWR);
    if (udp_audio_fd_ >= 0) ::shutdown(udp_audio_fd_, SHUT_RDWR);

    if (tx_thread_.joinable()) tx_thread_.join();
    if (udp_rx_thread_.joinable()) udp_rx_thread_.join();
    if (udp_audio_rx_thread_.joinable()) udp_audio_rx_thread_.join();
    if (keepalive_thread_.joinable()) keepalive_thread_.join();
    if (main_thread_.joinable()) main_thread_.join();

    audio_player_.stop();

    if (tcp_fd_ >= 0) { ::close(tcp_fd_); tcp_fd_ = -1; }
    if (udp_video_fd_ >= 0) { ::close(udp_video_fd_); udp_video_fd_ = -1; }
    if (udp_audio_fd_ >= 0) { ::close(udp_audio_fd_); udp_audio_fd_ = -1; }
    {
        std::lock_guard<std::mutex> lk(tx_q_mu_);
        tx_queue_.clear();
    }
}

bool AppleHpClient::tcp_send_all(const uint8_t* data, size_t len) {
    size_t sent = 0;
    while (sent < len && running_.load()) {
        ssize_t n = ::send(tcp_fd_, data + sent, len - sent, 0);
        if (n <= 0) return false;
        sent += static_cast<size_t>(n);
    }
    return sent == len;
}

bool AppleHpClient::tcp_recv_exact(uint8_t* data, size_t len) {
    size_t got = 0;
    while (got < len && running_.load()) {
        ssize_t n = ::recv(tcp_fd_, data + got, len - got, 0);
        if (n <= 0) return false;
        got += static_cast<size_t>(n);
    }
    return got == len;
}

bool AppleHpClient::send_encrypted(const std::vector<uint8_t>& msg) {
    std::lock_guard<std::mutex> lk(tx_mu_);
    if (!cipher_.initialized() || tcp_fd_ < 0) return false;
    constexpr size_t kMaxRecord = 60000;
    size_t off = 0;
    while (off < msg.size()) {
        size_t n = std::min<size_t>(kMaxRecord, msg.size() - off);
        auto frame = cipher_.encrypt_message(msg.data() + off, n);
        if (!tcp_send_all(frame.data(), frame.size())) return false;
        off += n;
    }
    return true;
}

void AppleHpClient::enqueue_tx(TxOp op) {
    if (!running_.load()) return;
    std::lock_guard<std::mutex> lk(tx_q_mu_);
    // Coalesce consecutive hover pointer moves (buttons == 0) to prevent TCP queue lag on 120Hz touchscreens
    if (op.kind == TxOp::Kind::kPointer && op.buttons == 0 &&
        !tx_queue_.empty() &&
        tx_queue_.back().kind == TxOp::Kind::kPointer &&
        tx_queue_.back().buttons == 0) {
        tx_queue_.back().nx = op.nx;
        tx_queue_.back().ny = op.ny;
        return;
    }
    if (tx_queue_.size() >= 256) {
        // Bound queue size under severe network stalls; drop oldest hover move if possible
        for (auto it = tx_queue_.begin(); it != tx_queue_.end(); ++it) {
            if (it->kind == TxOp::Kind::kPointer && it->buttons == 0) {
                tx_queue_.erase(it);
                break;
            }
        }
    }
    tx_queue_.push_back(std::move(op));
    tx_q_cv_.notify_one();
}

void AppleHpClient::send_encrypted_async(std::vector<uint8_t> msg) {
    TxOp op;
    op.kind = TxOp::Kind::kMsg;
    op.msg = std::move(msg);
    enqueue_tx(std::move(op));
}

void AppleHpClient::send_pointer_immediate(float nx, float ny, uint8_t buttons) {
    if (nx < 0.0f) nx = 0.0f;
    if (nx > 1.0f) nx = 1.0f;
    if (ny < 0.0f) ny = 0.0f;
    if (ny > 1.0f) ny = 1.0f;

    uint16_t fw = fb_width_.load();
    uint16_t fh = fb_height_.load();
    uint16_t px = static_cast<uint16_t>(nx * static_cast<float>(fw));
    uint16_t py = static_cast<uint16_t>(ny * static_cast<float>(fh));

    // Apple native 18-byte msg 0x10 HandleEncryptedEventMessage
    // Encrypt inner 0x10 payload + outer enc1103 frame atomically under tx_mu_
    {
        std::lock_guard<std::mutex> lk(tx_mu_);
        if (!cipher_.initialized() || tcp_fd_ < 0) return;
        uint8_t plain[16]{};
        plain[10] = 0xFF;
        plain[11] = buttons;
        plain[12] = static_cast<uint8_t>((px >> 8) & 0xFF);
        plain[13] = static_cast<uint8_t>(px & 0xFF);
        plain[14] = static_cast<uint8_t>((py >> 8) & 0xFF);
        plain[15] = static_cast<uint8_t>(py & 0xFF);

        uint8_t ct[16]{};
        cipher_.cbc_key().encrypt_block(plain, ct);

        uint8_t m[18];
        m[0] = 0x10;
        m[1] = 0x00;
        std::memcpy(m + 2, ct, 16);
        auto frame = cipher_.encrypt_message(m, sizeof(m));
        tcp_send_all(frame.data(), frame.size());
    }

    uint64_t c = ptr_cnt_.fetch_add(1) + 1;
    if (c <= 5 || (buttons != 0 && c <= 20)) {
        DIAG_LOG("MacShareInput", "ptr0x10 #%llu (%u,%u)/(%ux%u) btn=0x%02x",
                 static_cast<unsigned long long>(c), px, py, fw, fh, buttons);
    }
}

void AppleHpClient::run_tx_loop() {
    while (running_.load()) {
        TxOp op;
        {
            std::unique_lock<std::mutex> lk(tx_q_mu_);
            tx_q_cv_.wait(lk, [&]() { return !running_.load() || !tx_queue_.empty(); });
            if (!running_.load()) break;
            op = std::move(tx_queue_.front());
            tx_queue_.pop_front();
        }
        if (op.kind == TxOp::Kind::kPointer) {
            send_pointer_immediate(op.nx, op.ny, op.buttons);
        } else if (op.kind == TxOp::Kind::kMsg) {
            send_encrypted(op.msg);
        } else if (op.kind == TxOp::Kind::kDelayMs) {
            std::unique_lock<std::mutex> lk(tx_q_mu_);
            tx_q_cv_.wait_for(lk, std::chrono::milliseconds(op.delay_ms), [&]() { return !running_.load(); });
        }
    }
}

void AppleHpClient::send_pointer_normalized(float nx, float ny, uint8_t buttons) {
    if (!running_.load()) return;
    TxOp op;
    op.kind = TxOp::Kind::kPointer;
    op.nx = nx;
    op.ny = ny;
    op.buttons = buttons;
    enqueue_tx(std::move(op));
}

void AppleHpClient::send_click_normalized(float nx, float ny, int button) {
    if (!running_.load()) return;
    auto push_delay = [&](uint32_t ms) {
        TxOp d;
        d.kind = TxOp::Kind::kDelayMs;
        d.delay_ms = ms;
        enqueue_tx(std::move(d));
    };
    if (button == 2) {
        send_pointer_normalized(nx, ny, 0x02);
        push_delay(20);
        send_pointer_normalized(nx, ny, 0x00);
    } else if (button == 4) {
        send_pointer_normalized(nx, ny, 0x04);
        push_delay(20);
        send_pointer_normalized(nx, ny, 0x00);
    } else if (button == 3) {
        for (int i = 0; i < 2; ++i) {
            send_pointer_normalized(nx, ny, 0x01);
            push_delay(15);
            send_pointer_normalized(nx, ny, 0x00);
            if (i == 0) push_delay(50);
        }
    } else {
        send_pointer_normalized(nx, ny, 0x01);
        push_delay(20);
        send_pointer_normalized(nx, ny, 0x00);
    }
}

void AppleHpClient::send_scroll_normalized(float nx, float ny, int dx, int dy) {
    if (!running_.load()) return;
    auto emit_ticks = [&](uint8_t btn_mask, int count) {
        for (int i = 0; i < count; ++i) {
            send_pointer_normalized(nx, ny, btn_mask);
            send_pointer_normalized(nx, ny, 0);
        }
    };
    if (dy > 0) emit_ticks(1u << 3, dy);       // BTN_SCROLL_UP
    else if (dy < 0) emit_ticks(1u << 4, -dy); // BTN_SCROLL_DOWN
    if (dx > 0) emit_ticks(1u << 5, dx);       // BTN_SCROLL_LEFT
    else if (dx < 0) emit_ticks(1u << 6, -dx); // BTN_SCROLL_RIGHT
}

void AppleHpClient::send_key_event(uint32_t keysym, bool down) {
    if (!running_.load()) return;
    std::vector<uint8_t> m(8, 0);
    m[0] = 0x04; // RFB KeyEvent
    m[1] = down ? 1 : 0;
    m[4] = static_cast<uint8_t>((keysym >> 24) & 0xFF);
    m[5] = static_cast<uint8_t>((keysym >> 16) & 0xFF);
    m[6] = static_cast<uint8_t>((keysym >> 8) & 0xFF);
    m[7] = static_cast<uint8_t>(keysym & 0xFF);
    send_encrypted_async(std::move(m));
}

void AppleHpClient::send_key_tap(uint32_t keysym, uint32_t mod_mask) {
    if (!running_.load()) return;
    // Apple screensharingd modifier mapping: Cmd=Super_L(0xFFEB), Opt=Meta_L(0xFFE7), Ctrl=0xFFE3, Shift=0xFFE1
    static constexpr uint32_t kMods[4] = {0xFFEB, 0xFFE7, 0xFFE3, 0xFFE1};
    for (int i = 0; i < 4; ++i) {
        if (mod_mask & (1u << i)) send_key_event(kMods[i], true);
    }
    send_key_event(keysym, true);
    TxOp d;
    d.kind = TxOp::Kind::kDelayMs;
    d.delay_ms = 15;
    enqueue_tx(std::move(d));
    send_key_event(keysym, false);
    for (int i = 3; i >= 0; --i) {
        if (mod_mask & (1u << i)) send_key_event(kMods[i], false);
    }
}

bool AppleHpClient::send_clipboard_utf8(const std::string& text) {
    if (!running_.load()) return false;
    const char* uti = "public.utf8-plain-text";
    uint32_t uti_len = static_cast<uint32_t>(std::strlen(uti));

    std::vector<uint8_t> inner;
    inner.reserve(20 + uti_len + text.size());
    push_be32(inner, 1);       // item_count
    push_be32(inner, uti_len);
    inner.insert(inner.end(), uti, uti + uti_len);
    push_be32(inner, 0);       // reserved
    push_be32(inner, 0);       // alias_count
    push_be32(inner, static_cast<uint32_t>(text.size()));
    inner.insert(inner.end(), text.begin(), text.end());

    // Compress with complete zlib stream (Z_FINISH) so macOS screensharingd uncompress() succeeds
    z_stream zs{};
    if (deflateInit(&zs, Z_DEFAULT_COMPRESSION) != Z_OK) return false;
    std::vector<uint8_t> comp(compressBound(static_cast<uLong>(inner.size())) + 64);
    zs.next_in = inner.data();
    zs.avail_in = static_cast<uInt>(inner.size());
    zs.next_out = comp.data();
    zs.avail_out = static_cast<uInt>(comp.size());
    int ret = deflate(&zs, Z_FINISH);
    size_t comp_len = zs.total_out;
    deflateEnd(&zs);
    if (ret != Z_STREAM_END || comp_len > 65400) return false;
    comp.resize(comp_len);

    std::vector<uint8_t> msg;
    msg.reserve(16 + comp.size());
    msg.push_back(0x1F); // Apple HandleViewerClipboardSend
    msg.push_back(0x00);
    msg.push_back(0x00); // promise = 0 (full data)
    msg.push_back(0x00);
    push_be32(msg, 0);   // reserved
    push_be32(msg, static_cast<uint32_t>(inner.size()));
    push_be32(msg, static_cast<uint32_t>(comp.size()));
    msg.insert(msg.end(), comp.begin(), comp.end());
    send_encrypted_async(std::move(msg));
    return true;
}

void AppleHpClient::send_text_utf8(const std::string& text) {
    if (!running_.load() || text.empty()) return;
    size_t i = 0;
    while (i < text.size()) {
        uint8_t c = static_cast<uint8_t>(text[i]);
        uint32_t cp = 0;
        if (c < 0x80) {
            cp = c;
            i += 1;
        } else if ((c & 0xE0) == 0xC0 && i + 1 < text.size()) {
            cp = ((c & 0x1F) << 6) | (static_cast<uint8_t>(text[i + 1]) & 0x3F);
            i += 2;
        } else if ((c & 0xF0) == 0xE0 && i + 2 < text.size()) {
            cp = ((c & 0x0F) << 12) |
                 ((static_cast<uint8_t>(text[i + 1]) & 0x3F) << 6) |
                 (static_cast<uint8_t>(text[i + 2]) & 0x3F);
            i += 3;
        } else if ((c & 0xF8) == 0xF0 && i + 3 < text.size()) {
            cp = ((c & 0x07) << 18) |
                 ((static_cast<uint8_t>(text[i + 1]) & 0x3F) << 12) |
                 ((static_cast<uint8_t>(text[i + 2]) & 0x3F) << 6) |
                 (static_cast<uint8_t>(text[i + 3]) & 0x3F);
            i += 4;
        } else {
            i += 1;
            continue;
        }

        if (cp == '\r') {
            if (i < text.size() && text[i] == '\n') {
                i += 1; // Treat CRLF as a single Return
            }
            send_key_tap(0xFF0D, 0); // Return
        } else if (cp == '\n') {
            send_key_tap(0xFF0D, 0); // Return
        } else if (cp == '\t') {
            send_key_tap(0xFF09, 0); // Tab
        } else if (cp >= 0x20 && cp <= 0x7E) {
            bool need_shift = (cp >= 'A' && cp <= 'Z') ||
                (std::strchr("~!@#$%^&*()_+{}|\":<>?", static_cast<int>(cp)) != nullptr);
            send_key_tap(cp, need_shift ? 0x08u : 0u);
        } else if (cp >= 0x80 && cp <= 0x10FFFF) {
            // Direct X11 Unicode KeySym (0x01000000 | codepoint): types Chinese/Unicode directly
            // without touching Mac NSPasteboard or triggering Cmd+V!
            send_key_tap(0x01000000u | cp, 0);
        }
    }
}

bool AppleHpClient::send_clipboard_image_fd(int local_fd) {
    if (!running_.load() || local_fd < 0) return false;
    constexpr size_t kMaxImageBytes = 12 * 1024 * 1024;
    std::vector<uint8_t> img;
    uint8_t buf[32768];
    while (img.size() < kMaxImageBytes) {
        ssize_t n = ::read(local_fd, buf, std::min<size_t>(sizeof(buf), kMaxImageBytes - img.size()));
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) break;
        img.insert(img.end(), buf, buf + n);
    }
    if (img.size() < 8) return false;

    const char* uti = "public.jpeg";
    if (img[0] == 0x89 && img[1] == 0x50 && img[2] == 0x4E && img[3] == 0x47) {
        uti = "public.png";
    } else if (img[0] == 0xFF && img[1] == 0xD8 && img[2] == 0xFF) {
        uti = "public.jpeg";
    } else if ((img[0] == 'I' && img[1] == 'I' && img[2] == 0x2A && img[3] == 0x00) ||
               (img[0] == 'M' && img[1] == 'M' && img[2] == 0x00 && img[3] == 0x2A)) {
        uti = "public.tiff";
    }
    uint32_t uti_len = static_cast<uint32_t>(std::strlen(uti));

    std::vector<uint8_t> inner;
    inner.reserve(20 + uti_len + img.size());
    push_be32(inner, 1);       // item_count
    push_be32(inner, uti_len);
    inner.insert(inner.end(), uti, uti + uti_len);
    push_be32(inner, 0);       // reserved
    push_be32(inner, 0);       // alias_count
    push_be32(inner, static_cast<uint32_t>(img.size()));
    inner.insert(inner.end(), img.begin(), img.end());

    z_stream zs{};
    if (deflateInit(&zs, Z_BEST_SPEED) != Z_OK) return false;
    std::vector<uint8_t> comp(compressBound(static_cast<uLong>(inner.size())) + 64);
    zs.next_in = inner.data();
    zs.avail_in = static_cast<uInt>(inner.size());
    zs.next_out = comp.data();
    zs.avail_out = static_cast<uInt>(comp.size());
    int ret = deflate(&zs, Z_FINISH);
    size_t comp_len = zs.total_out;
    deflateEnd(&zs);
    if (ret != Z_STREAM_END || comp_len == 0) return false;
    comp.resize(comp_len);

    std::vector<uint8_t> msg;
    msg.reserve(16 + comp.size());
    msg.push_back(0x1F); // Apple HandleViewerClipboardSend
    msg.push_back(0x00);
    msg.push_back(0x00); // promise = 0 (full data)
    msg.push_back(0x00);
    push_be32(msg, 0);
    push_be32(msg, static_cast<uint32_t>(inner.size()));
    push_be32(msg, static_cast<uint32_t>(comp.size()));
    msg.insert(msg.end(), comp.begin(), comp.end());
    DIAG_LOG("MacShareClient", "0x1F image send uti=%s raw=%zu comp=%zu", uti, img.size(), comp.size());
    send_encrypted_async(std::move(msg));
    return true;
}

AppleHpClient::ClipboardImageInfo AppleHpClient::get_server_clipboard_image_info() const {
    std::lock_guard<std::mutex> lk(clip_mu_);
    ClipboardImageInfo info;
    info.size = server_clipboard_image_.size();
    info.ext = server_clipboard_image_ext_;
    info.rev = server_clipboard_image_rev_;
    return info;
}

bool AppleHpClient::save_server_clipboard_image_fd(int local_fd) const {
    if (local_fd < 0) return false;
    std::vector<uint8_t> copy;
    {
        std::lock_guard<std::mutex> lk(clip_mu_);
        copy = server_clipboard_image_;
    }
    if (copy.empty()) return false;
    size_t off = 0;
    while (off < copy.size()) {
        ssize_t w = ::write(local_fd, copy.data() + off, copy.size() - off);
        if (w < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (w == 0) return false;
        off += static_cast<size_t>(w);
    }
    return true;
}

std::string AppleHpClient::get_server_clipboard() const {
    std::lock_guard<std::mutex> lk(clip_mu_);
    return server_clipboard_;
}

void AppleHpClient::send_virtual_display_resize(uint32_t w, uint32_t h) {
    if (!running_.load() || !cfg_.use_virtual_display) return;
    if (w < 640 || h < 480) return;
    DIAG_LOG("MacShareClient", "Dynamic virtual display resize -> %ux%u", w, h);
    auto vd = build_virtual_display_0x1d(w, h, 1.0f);
    send_encrypted_async(std::move(vd));
    fb_width_.store(static_cast<uint16_t>(w));
    fb_height_.store(static_cast<uint16_t>(h));
    {
        std::lock_guard<std::mutex> lk(stats_mu_);
        stats_.canvas_w = w;
        stats_.canvas_h = h;
    }
}

void AppleHpClient::request_keyframe() {
    if (!running_.load()) return;
    // Re-sending 0x1c is the reliable way to force macOS AVConference to emit a fresh IDR keyframe
    if (!last_msg_1c_.empty()) {
        DIAG_LOG("MacShareClient", "Requesting fresh IDR via 0x1c");
        send_encrypted_async(last_msg_1c_);
    } else {
        send_encrypted_async(build_fbu_request(fb_width_.load(), fb_height_.load(), false));
    }
}

bool AppleHpClient::do_ard_type30_auth(uint8_t out_ecb_key[16]) {
    // S1: RFB Version
    uint8_t banner[12]{};
    if (!tcp_recv_exact(banner, 12)) {
        set_state("Error", "Failed to read RFB banner");
        return false;
    }
    const char* cli_ver = "RFB 003.889\n";
    if (!tcp_send_all(reinterpret_cast<const uint8_t*>(cli_ver), 12)) return false;

    // S2: Security types
    uint8_t count = 0;
    if (!tcp_recv_exact(&count, 1) || count == 0) {
        set_state("Error", "Server advertised 0 security types");
        return false;
    }
    std::vector<uint8_t> types(count);
    if (!tcp_recv_exact(types.data(), count)) return false;

    bool has_ard30 = false;
    for (uint8_t t : types) {
        if (t == 30) has_ard30 = true;
    }
    if (!has_ard30) {
        set_state("Error", "Mac did not advertise Apple ARD (type 30)");
        return false;
    }

    // S3: Select Security Type 30 (Apple ARD DH)
    uint8_t sel = 30;
    if (!tcp_send_all(&sel, 1)) return false;

    // Receive DH parameters: u16 BE generator, u16 BE keyLen (up to 512 bytes for 4096-bit!), prime[keyLen], serverPub[keyLen]
    uint8_t dh_hdr[4]{};
    if (!tcp_recv_exact(dh_hdr, 4)) return false;
    uint16_t gen = read_be16(dh_hdr);
    uint16_t key_len = read_be16(dh_hdr + 2);
    if (key_len < 64 || key_len > 1024) {
        set_state("Error", "Unexpected DH key length: " + std::to_string(key_len));
        return false;
    }

    std::vector<uint8_t> prime(key_len);
    std::vector<uint8_t> server_pub(key_len);
    if (!tcp_recv_exact(prime.data(), key_len)) return false;
    if (!tcp_recv_exact(server_pub.data(), key_len)) return false;

    // Generate 128-bit private exponent (fast & plenty for LAN DH)
    set_state("Authenticating (DH keygen)");
    std::vector<uint8_t> priv_exp(16);
    random_bytes(priv_exp.data(), priv_exp.size());
    priv_exp[0] |= 0x80;

    std::vector<uint8_t> gen_be = {
        static_cast<uint8_t>((gen >> 8) & 0xFF),
        static_cast<uint8_t>(gen & 0xFF)
    };
    auto client_pub = bigint_modpow(gen_be, priv_exp, prime);
    auto shared_secret = bigint_modpow(server_pub, priv_exp, prime);

    // Derive 16-byte AES-128-ECB key = MD5(shared_secret)
    md5(shared_secret.data(), shared_secret.size(), out_ecb_key);

    // Pack 128-byte credential block: username[64] (null-terminated) || password[64] (null-terminated)
    uint8_t cred_plain[128];
    random_bytes(cred_plain, sizeof(cred_plain)); // random padding after null terminator
    size_t ulen = std::min<size_t>(cfg_.username.size(), 63);
    size_t plen = std::min<size_t>(cfg_.password.size(), 63);
    std::memcpy(cred_plain, cfg_.username.data(), ulen);
    cred_plain[ulen] = 0;
    std::memcpy(cred_plain + 64, cfg_.password.data(), plen);
    cred_plain[64 + plen] = 0;

    uint8_t cred_ct[128];
    aes_ecb_encrypt(out_ecb_key, 16, cred_plain, 128, cred_ct);

    std::vector<uint8_t> resp;
    resp.reserve(128 + client_pub.size());
    resp.insert(resp.end(), cred_ct, cred_ct + 128);
    resp.insert(resp.end(), client_pub.begin(), client_pub.end());
    set_state("Authenticating (verifying)");
    if (!tcp_send_all(resp.data(), resp.size())) return false;

    // S5: SecurityResult (u32 BE: 0 = OK)
    uint8_t sec_res[4]{};
    if (!tcp_recv_exact(sec_res, 4)) {
        set_state("AuthFailed", "读取认证结果超时");
        return false;
    }
    uint32_t code = read_be32(sec_res);
    if (code != 0) {
        set_state("AuthFailed", "Mac 账号或密码认证失败 (code=" + std::to_string(code) + ")");
        return false;
    }
    return true;
}

bool AppleHpClient::send_plaintext_prelude() {
    // ClientInit (shared = 1)
    uint8_t shared = 1;
    if (!tcp_send_all(&shared, 1)) return false;

    // ServerInit: u16 w, u16 h, 16B pixelFormat, u32 nameLen, name[nameLen]
    uint8_t si[24]{};
    if (!tcp_recv_exact(si, 24)) {
        set_state("Error", "读取 ServerInit 失败");
        return false;
    }
    uint16_t fw = read_be16(si);
    uint16_t fh = read_be16(si + 2);
    fb_width_.store(fw);
    fb_height_.store(fh);
    uint32_t name_len = read_be32(si + 20);
    if (name_len > 0 && name_len < 4096) {
        std::vector<uint8_t> name_buf(name_len);
        if (!tcp_recv_exact(name_buf.data(), name_len)) return false;
    }

    {
        std::lock_guard<std::mutex> lk(stats_mu_);
        stats_.canvas_w = fw;
        stats_.canvas_h = fh;
    }

    // ViewerInfo (0x21) + 0x12 follow-up
    auto vi = build_viewer_info_and_0x12();
    if (!tcp_send_all(vi.data(), vi.size())) return false;
    std::this_thread::sleep_for(std::chrono::milliseconds(150));

    // 0x1d Virtual Display: adapt Mac resolution directly to phone screen aspect & scale (1x flat)
    if (cfg_.use_virtual_display && cfg_.width >= 640 && cfg_.height >= 480) {
        auto vd = build_virtual_display_0x1d(cfg_.width, cfg_.height, 1.0f);
        if (!tcp_send_all(vd.data(), vd.size())) return false;
        fb_width_.store(static_cast<uint16_t>(cfg_.width));
        fb_height_.store(static_cast<uint16_t>(cfg_.height));
    }

    // SetEncodings (HP)
    auto enc = build_set_encodings_hp();
    if (!tcp_send_all(enc.data(), enc.size())) return false;
    return true;
}

bool AppleHpClient::wait_for_enc1103(const uint8_t ecb_key[16]) {
    // Read plaintext burst from server, tolerating 0x14 UserSessionChanged (8 bytes)
    // and 1010/1011 media metadata rects (u16 len + body) until we see encoding 1103 (36 bytes).
    struct timeval tv{};
    tv.tv_sec = 2;
    tv.tv_usec = 0;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    std::vector<uint8_t> init;
    uint8_t tmp[4096];
    auto deadline = std::chrono::steady_clock::now() + std::chrono::seconds(8);
    bool found_cipher = false;

    while (running_.load() && std::chrono::steady_clock::now() < deadline && !found_cipher) {
        ssize_t n = ::recv(tcp_fd_, tmp, sizeof(tmp), 0);
        if (n > 0) {
            init.insert(init.end(), tmp, tmp + n);
        } else if (n == 0) {
            set_state("Error", "等待 enc1103 时 Mac 断开 (已收 " + std::to_string(init.size()) + "B)");
            return false;
        }

        size_t pos = 0;
        size_t enc1103_end = 0;
        while (pos < init.size()) {
            uint8_t b = init[pos];
            if (b == 0x14 && pos + 8 <= init.size()) {
                pos += 8;
                continue;
            }
            if (b == 0x00 && pos + 4 <= init.size()) {
                uint16_t nrects = read_be16(init.data() + pos + 2);
                size_t p = pos + 4;
                for (uint16_t r = 0; r < nrects; ++r) {
                    if (p + 12 > init.size()) break;
                    int32_t enc = static_cast<int32_t>(read_be32(init.data() + p + 8));
                    p += 12;
                    if (enc == 1103 && p + 36 <= init.size()) {
                        if (cipher_.init(init.data() + p, ecb_key)) {
                            found_cipher = true;
                        }
                        p += 36;
                        enc1103_end = p;
                    } else if ((enc == 1010 || enc == 1011) && p + 2 <= init.size()) {
                        uint16_t sz = read_be16(init.data() + p);
                        if (p + 2 + sz > init.size()) break;
                        p += 2 + sz;
                        if (found_cipher) enc1103_end = p;
                    } else {
                        break;
                    }
                }
                if (found_cipher && enc1103_end > 0 && enc1103_end < init.size()) {
                    std::vector<std::vector<uint8_t>> trailing;
                    cipher_.feed_ciphertext(init.data() + enc1103_end, init.size() - enc1103_end, trailing);
                }
                break;
            }
            break;
        }
    }

    tv.tv_sec = 8;
    tv.tv_usec = 0;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    if (!found_cipher) {
        set_state("Error", "未收到 enc1103 密钥块 (已收 " + std::to_string(init.size()) + "B)");
        return false;
    }

    // CRITICAL: Send 8-byte PostEncryptionToggle (0x12) in plaintext to switch
    // screensharingd to encrypted record layer before 0x1c!
    static constexpr uint8_t kPostEncToggle[8] = {0x12, 0x00, 0x00, 0x02, 0x00, 0x01, 0x00, 0x00};
    if (!tcp_send_all(kPostEncToggle, sizeof(kPostEncToggle))) {
        set_state("Error", "发送 PostEncryptionToggle 失败");
        return false;
    }
    std::this_thread::sleep_for(std::chrono::milliseconds(150));

    // Drain any immediate encrypted messages so rx_counter stays synchronized
    tv.tv_sec = 0;
    tv.tv_usec = 300000;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    for (int i = 0; i < 4; ++i) {
        ssize_t n = ::recv(tcp_fd_, tmp, sizeof(tmp), 0);
        if (n <= 0) break;
        std::vector<std::vector<uint8_t>> drained;
        cipher_.feed_ciphertext(tmp, static_cast<size_t>(n), drained);
    }
    tv.tv_sec = 8;
    tv.tv_usec = 0;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    return true;
}

bool AppleHpClient::negotiate_420_media() {
    // 1. Encrypted SetEncodings
    if (!send_encrypted(build_set_encodings_hp())) return false;

    // 2. Build 4:2:0 single-tile offers + SRTP keys
    auto offers = build_420_media_offers(cfg_.codec, cfg_.max_bitrate_bps, cfg_.enable_audio);
    video_ssrc_ = offers.video_ssrc;
    audio_ssrc_ = offers.audio_ssrc;
    auto keys = generate_negotiation_keys();
    srtp_rx_.init(keys.video_key_s);
    if (cfg_.enable_audio) {
        srtp_audio_rx_.init(keys.audio_key_s);
    }

    // 3. Open UDP sockets (5901 video, 5900 audio/keepalive) BEFORE sending 0x1c
    //    so NAT/firewall path is warmed up when Mac begins streaming.
    udp_video_fd_ = connect_udp_bound(cfg_.host, 5901, 5901);
    udp_audio_fd_ = connect_udp_bound(cfg_.host, 5900, 5900);
    if (udp_video_fd_ < 0) {
        set_state("Error", "Failed to open UDP 5901 socket");
        return false;
    }

    // Send 1-byte UDP hole-punch / initial probe
    uint8_t probe = 0;
    ::send(udp_video_fd_, &probe, 1, 0);
    if (udp_audio_fd_ >= 0) ::send(udp_audio_fd_, &probe, 1, 0);

    // 4. Send encrypted 0x1c MediaStreamConfiguration + initial FBU request
    auto msg_1c = build_0x1c_offer_message(offers.audio_offer_bplist, offers.video_offer_bplist, keys, false);
    last_msg_1c_ = msg_1c;
    if (!send_encrypted(msg_1c)) return false;
    if (!send_encrypted(build_fbu_request(fb_width_.load(), fb_height_.load(), false))) return false;

    // 5. Read encrypted messages looking for the server's 0x1c answer (canvas dims).
    //    When 0x1d creates a new virtual display, the first answer can be degenerate (0x0)
    //    while macOS finishes bringing up CGVirtualDisplay — retry 0x1c up to 10 times.
    struct timeval tv{};
    tv.tv_sec = 0;
    tv.tv_usec = 600000;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    uint8_t buf[4096];
    for (int attempt = 0; attempt < 10 && running_.load(); ++attempt) {
        if (attempt > 0) {
            std::this_thread::sleep_for(std::chrono::milliseconds(250));
            if (!send_encrypted(msg_1c)) break;
        }
        for (int reads = 0; reads < 6 && running_.load(); ++reads) {
            ssize_t n = ::recv(tcp_fd_, buf, sizeof(buf), 0);
            if (n < 0) {
                if (errno == EAGAIN || errno == EWOULDBLOCK) break;
                goto done_neg;
            }
            if (n == 0) goto done_neg;
            std::vector<std::vector<uint8_t>> msgs;
            if (!cipher_.feed_ciphertext(buf, static_cast<size_t>(n), msgs)) goto done_neg;
            for (const auto& m : msgs) {
                auto ans = parse_0x1c_answer(m.data(), m.size());
                if (ans.found && ans.canvas_w > 0 && ans.canvas_h > 0) {
                    DIAG_LOG("MacShareClient", "0x1c answer OK attempt=%d canvas=%ux%u tiles=%u pixfmt=0x%x",
                             attempt, ans.canvas_w, ans.canvas_h, ans.tiles, ans.pixel_formats);
                    std::lock_guard<std::mutex> lk(stats_mu_);
                    stats_.canvas_w = ans.canvas_w;
                    stats_.canvas_h = ans.canvas_h;
                    fb_width_.store(static_cast<uint16_t>(ans.canvas_w));
                    fb_height_.store(static_cast<uint16_t>(ans.canvas_h));
                    goto done_neg;
                }
            }
        }
    }
done_neg:
    tv.tv_sec = 8;
    tv.tv_usec = 0;
    ::setsockopt(tcp_fd_, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    return true;
}

void AppleHpClient::run_session() {
    set_state("Connecting TCP 5900");
    tcp_fd_ = connect_tcp(cfg_.host, cfg_.port);
    if (tcp_fd_ < 0) {
        set_state("Error", "无法连接到 " + cfg_.host + ":" + std::to_string(cfg_.port));
        running_.store(false);
        return;
    }

    set_state("Authenticating (ARD Type 30)");
    uint8_t ecb_key[16]{};
    if (!do_ard_type30_auth(ecb_key)) {
        running_.store(false);
        return;
    }

    set_state("Prelude & Rekey (enc1103)");
    if (!send_plaintext_prelude() || !wait_for_enc1103(ecb_key)) {
        set_state("Error", "未能完成 Apple enc1103 加密切换");
        running_.store(false);
        return;
    }

    set_state("Negotiating 4:2:0 Stream");
    if (!negotiate_420_media()) {
        running_.store(false);
        return;
    }

    set_state("Streaming 4:2:0");
    streaming_.store(true);
    tx_thread_ = std::thread(&AppleHpClient::run_tx_loop, this);
    udp_rx_thread_ = std::thread(&AppleHpClient::run_udp_video_loop, this);
    keepalive_thread_ = std::thread(&AppleHpClient::run_udp_keepalive_loop, this);
    if (cfg_.enable_audio && udp_audio_fd_ >= 0) {
        audio_player_.start(48000, 2);
        udp_audio_rx_thread_ = std::thread(&AppleHpClient::run_udp_audio_loop, this);
    }

    // Keep draining TCP encrypted control messages so server doesn't stall
    uint8_t buf[4096];
    std::vector<uint8_t> pending_0x1f;
    size_t expected_0x1f_total = 0;

    auto handle_0x1f_full = [&](const uint8_t* data, size_t len) {
        if (len < 16) return;
        uint32_t uncomp = read_be32(data + 8);
        uint32_t comp_sz = read_be32(data + 12);
        if (uncomp == 0 || uncomp > 20u * 1024u * 1024u || 16u + comp_sz > len) return;
        z_stream zs{};
        if (inflateInit(&zs) != Z_OK) return;
        std::vector<uint8_t> dec(uncomp + 64);
        zs.next_in = const_cast<Bytef*>(data + 16);
        zs.avail_in = static_cast<uInt>(comp_sz);
        zs.next_out = dec.data();
        zs.avail_out = static_cast<uInt>(dec.size());
        inflate(&zs, Z_FINISH);
        size_t got = zs.total_out;
        inflateEnd(&zs);
        if (got < 4) return;

        size_t p = 0;
        uint32_t count = read_be32(dec.data()); p += 4;
        bool got_png = false;
        std::vector<uint8_t> best_img;
        std::string best_ext;

        for (uint32_t i = 0; i < count && p + 4 <= got; ++i) {
            uint32_t nlen = read_be32(dec.data() + p); p += 4;
            if (p + nlen + 12 > got) break;
            std::string uti(reinterpret_cast<const char*>(dec.data() + p), nlen);
            p += nlen;
            p += 4; // reserved
            uint32_t aliases = read_be32(dec.data() + p); p += 4;
            uint32_t dlen = read_be32(dec.data() + p); p += 4;
            if (p + dlen > got) break;
            if (uti == "public.utf8-plain-text" && dlen > 0) {
                std::lock_guard<std::mutex> lk(clip_mu_);
                server_clipboard_.assign(reinterpret_cast<const char*>(dec.data() + p), dlen);
            } else if (uti == "public.png" && dlen > 0) {
                best_img.assign(dec.data() + p, dec.data() + p + dlen);
                best_ext = "png";
                got_png = true;
            } else if (!got_png && uti == "public.jpeg" && dlen > 0) {
                best_img.assign(dec.data() + p, dec.data() + p + dlen);
                best_ext = "jpg";
            } else if (!got_png && best_img.empty() && uti == "public.tiff" && dlen > 0) {
                best_img.assign(dec.data() + p, dec.data() + p + dlen);
                best_ext = "tiff";
            }
            p += dlen;
            for (uint32_t a = 0; a < aliases && p + 4 <= got; ++a) {
                uint32_t alen = read_be32(dec.data() + p); p += 4;
                if (p + alen > got) { p = got; break; }
                p += alen;
            }
        }
        if (!best_img.empty()) {
            std::lock_guard<std::mutex> lk(clip_mu_);
            server_clipboard_image_ = std::move(best_img);
            server_clipboard_image_ext_ = best_ext;
            server_clipboard_image_rev_++;
            DIAG_LOG("MacShareClient", "0x1F image recv ext=%s bytes=%zu rev=%u",
                     server_clipboard_image_ext_.c_str(), server_clipboard_image_.size(),
                     server_clipboard_image_rev_);
        }
    };

    while (running_.load()) {
        ssize_t n = ::recv(tcp_fd_, buf, sizeof(buf), 0);
        if (n < 0) {
            if (errno == EAGAIN || errno == EWOULDBLOCK) continue;
            break;
        }
        if (n == 0) break;
        std::vector<std::vector<uint8_t>> msgs;
        if (!cipher_.feed_ciphertext(buf, static_cast<size_t>(n), msgs)) break;
        for (const auto& m : msgs) {
            if (expected_0x1f_total > 0) {
                pending_0x1f.insert(pending_0x1f.end(), m.begin(), m.end());
                if (pending_0x1f.size() >= expected_0x1f_total) {
                    handle_0x1f_full(pending_0x1f.data(), expected_0x1f_total);
                    pending_0x1f.clear();
                    expected_0x1f_total = 0;
                } else if (pending_0x1f.size() > 20u * 1024u * 1024u) {
                    pending_0x1f.clear();
                    expected_0x1f_total = 0;
                }
                continue;
            }
            if (m.size() >= 8 && m[0] == 0x03) {
                // Standard RFB ServerCutText
                uint32_t clen = read_be32(m.data() + 4);
                if (clen > 0 && clen <= 65536 && 8 + clen <= m.size()) {
                    std::lock_guard<std::mutex> lk(clip_mu_);
                    server_clipboard_.assign(reinterpret_cast<const char*>(m.data() + 8), clen);
                }
            } else if (m.size() >= 16 && m[0] == 0x1F && m[2] == 0) {
                // Apple 0x1f rich clipboard push (text + images, single or multi-record)
                uint32_t uncomp = read_be32(m.data() + 8);
                uint32_t comp_sz = read_be32(m.data() + 12);
                if (uncomp > 0 && uncomp <= 20u * 1024u * 1024u && comp_sz <= 20u * 1024u * 1024u) {
                    if (16u + comp_sz <= m.size()) {
                        handle_0x1f_full(m.data(), m.size());
                    } else {
                        pending_0x1f.assign(m.begin(), m.end());
                        expected_0x1f_total = 16u + comp_sz;
                    }
                }
            }
        }
    }

    if (running_.load()) {
        set_state("Disconnected");
        running_.store(false);
    }
}

void AppleHpClient::run_udp_video_loop() {
    uint8_t pkt[4096];
    std::vector<AccessUnit> units;
    DecryptedRtp rtp;
    rtp.payload.reserve(2048);
    bool logged_udp = false;
    uint32_t logged_au = 0;
    uint64_t last_gaps = 0;
    auto last_kf_req = std::chrono::steady_clock::now() - std::chrono::seconds(5);

    while (running_.load() && udp_video_fd_ >= 0) {
        ssize_t n = ::recv(udp_video_fd_, pkt, sizeof(pkt), 0);
        if (n <= 0) continue;

        if (!logged_udp) {
            logged_udp = true;
            DIAG_LOG("MacShareClient", "First UDP 5901 pkt len=%zd", n);
        }

        {
            std::lock_guard<std::mutex> lk(stats_mu_);
            stats_.udp_packets++;
        }

        if (!srtp_rx_.decrypt(pkt, static_cast<size_t>(n), rtp)) {
            std::lock_guard<std::mutex> lk(stats_mu_);
            stats_.srtp_bad = srtp_rx_.bad_packets();
            continue;
        }

        units.clear();
        depacketizer_.push(rtp, units);

        uint64_t cur_gaps = depacketizer_.packet_gaps();
        if (cur_gaps > last_gaps) {
            last_gaps = cur_gaps;
            auto now = std::chrono::steady_clock::now();
            if (now - last_kf_req >= std::chrono::milliseconds(2500)) {
                last_kf_req = now;
                request_keyframe();
            }
        }

        {
            std::lock_guard<std::mutex> lk(stats_mu_);
            stats_.srtp_ok = srtp_rx_.ok_packets();
            stats_.payload_type = depacketizer_.last_payload_type();
            stats_.packet_gaps = cur_gaps;
        }

        for (const auto& au : units) {
            if (logged_au < 5 || au.is_keyframe || au.is_codec_config) {
                ++logged_au;
                DIAG_LOG("MacShareClient", "AU #%u cfg=%d key=%d len=%zu gaps=%llu",
                         logged_au, au.is_codec_config ? 1 : 0, au.is_keyframe ? 1 : 0,
                         au.annexb_data.size(), static_cast<unsigned long long>(cur_gaps));
            }
            uint64_t vf = 0, kf = 0;
            if (!au.is_codec_config) {
                std::lock_guard<std::mutex> lk(stats_mu_);
                stats_.video_frames++;
                if (au.is_keyframe) stats_.keyframes++;
                vf = stats_.video_frames;
                kf = stats_.keyframes;
            }
            // If first IDR was lost on Wi-Fi, re-send 0x1c so macOS emits a fresh IDR
            if (vf >= 15 && kf == 0 && !last_msg_1c_.empty()) {
                auto now = std::chrono::steady_clock::now();
                if (now - last_kf_req >= std::chrono::milliseconds(2000)) {
                    last_kf_req = now;
                    DIAG_LOG("MacShareClient", "Missed initial IDR (vf=%llu), re-sending 0x1c",
                             static_cast<unsigned long long>(vf));
                    send_encrypted_async(last_msg_1c_);
                }
            }
            if (on_frame_) {
                on_frame_(au);
            }
        }
    }
}

void AppleHpClient::run_udp_audio_loop() {
    uint8_t pkt[4096];
    DecryptedRtp rtp;
    rtp.payload.reserve(2048);
    std::vector<uint8_t> pcm_le;
    pcm_le.reserve(2048);
    uint32_t logged_raw = 0;
    uint32_t logged_audio = 0;
    uint32_t logged_loud = 0;

    while (running_.load() && udp_audio_fd_ >= 0) {
        ssize_t n = ::recv(udp_audio_fd_, pkt, sizeof(pkt), 0);
        if (n <= 0) continue;
        // Skip SRTCP packets (PT 200..207, e.g. 0xc8 SR / 0xc9 RR)
        if (n >= 2 && pkt[1] >= 200 && pkt[1] <= 207) continue;
        bool ok = srtp_audio_rx_.decrypt(pkt, static_cast<size_t>(n), rtp);
        if (logged_raw < 3) {
            ++logged_raw;
            DIAG_LOG("MacShareAudio", "Audio RTP raw #%u len=%zd b0=%02x b1=%02x srtp_ok=%d",
                     logged_raw, n, pkt[0], n > 1 ? pkt[1] : 0, ok ? 1 : 0);
        }
        if (!ok) continue;

        if (logged_audio < 3 || (rtp.payload.size() > 8 && logged_loud < 3)) {
            ++logged_audio;
            if (rtp.payload.size() > 8) ++logged_loud;
            const auto& p = rtp.payload;
            DIAG_LOG("MacShareAudio", "Audio RTP PT=%u seq=%u ts=%u len=%zu head=%02x %02x %02x %02x %02x %02x",
                     rtp.payload_type, rtp.seq, rtp.timestamp, p.size(),
                     p.size() > 0 ? p[0] : 0, p.size() > 1 ? p[1] : 0,
                     p.size() > 2 ? p[2] : 0, p.size() > 3 ? p[3] : 0,
                     p.size() > 4 ? p[4] : 0, p.size() > 5 ? p[5] : 0);
        }
        {
            std::lock_guard<std::mutex> lk(stats_mu_);
            stats_.audio_packets++;
        }
        if (rtp.payload_type == 101 || rtp.payload_type == 104 || rtp.payload_type == 106) {
            // Apple Mode 8 AAC-ELD 48kHz stereo (480 samples/frame, PT=101)
            audio_player_.push_aac_eld(rtp.payload.data(), rtp.payload.size(), rtp.timestamp);
        } else if ((rtp.payload_type == 10 || rtp.payload_type == 11) && (rtp.payload.size() % 2 == 0)) {
            // RFC 3551 L16 big-endian PCM -> S16LE
            pcm_le.resize(rtp.payload.size());
            for (size_t i = 0; i < rtp.payload.size(); i += 2) {
                pcm_le[i] = rtp.payload[i + 1];
                pcm_le[i + 1] = rtp.payload[i];
            }
            audio_player_.push_pcm(pcm_le.data(), pcm_le.size());
        }
    }
}

void AppleHpClient::run_udp_keepalive_loop() {
    // Periodic minimal RTP keepalive packet on UDP 5900 using advertised audio_ssrc
    // to prevent AVConference `noRemotePacketsTimeout` (~30s).
    uint16_t seq = 1;
    uint32_t ts = 0;
    while (running_.load()) {
        if (udp_audio_fd_ >= 0) {
            uint8_t rtp[12]{};
            rtp[0] = 0x80;
            rtp[1] = 101; // PT=101 keepalive
            rtp[2] = static_cast<uint8_t>((seq >> 8) & 0xFF);
            rtp[3] = static_cast<uint8_t>(seq & 0xFF);
            rtp[4] = static_cast<uint8_t>((ts >> 24) & 0xFF);
            rtp[5] = static_cast<uint8_t>((ts >> 16) & 0xFF);
            rtp[6] = static_cast<uint8_t>((ts >> 8) & 0xFF);
            rtp[7] = static_cast<uint8_t>(ts & 0xFF);
            rtp[8] = static_cast<uint8_t>((audio_ssrc_ >> 24) & 0xFF);
            rtp[9] = static_cast<uint8_t>((audio_ssrc_ >> 16) & 0xFF);
            rtp[10] = static_cast<uint8_t>((audio_ssrc_ >> 8) & 0xFF);
            rtp[11] = static_cast<uint8_t>(audio_ssrc_ & 0xFF);
            ::send(udp_audio_fd_, rtp, sizeof(rtp), 0);
            ++seq;
            ts += 960;
        }
        std::this_thread::sleep_for(std::chrono::seconds(1));
    }
}

} // namespace macshare
