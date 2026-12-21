#include "ssh_client.h"

#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sstream>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

namespace macshare {

namespace {

// SSH-2 message type numbers (RFC 4251-4256)
constexpr uint8_t MSG_DISCONNECT = 1;
constexpr uint8_t MSG_IGNORE = 2;
constexpr uint8_t MSG_DEBUG = 4;
constexpr uint8_t MSG_SERVICE_REQUEST = 5;
constexpr uint8_t MSG_SERVICE_ACCEPT = 6;
constexpr uint8_t MSG_EXT_INFO = 7;
constexpr uint8_t MSG_KEXINIT = 20;
constexpr uint8_t MSG_NEWKEYS = 21;
constexpr uint8_t MSG_KEX_ECDH_INIT = 30;
constexpr uint8_t MSG_KEX_ECDH_REPLY = 31;
constexpr uint8_t MSG_USERAUTH_REQUEST = 50;
constexpr uint8_t MSG_USERAUTH_FAILURE = 51;
constexpr uint8_t MSG_USERAUTH_SUCCESS = 52;
constexpr uint8_t MSG_USERAUTH_BANNER = 53;
constexpr uint8_t MSG_USERAUTH_INFO_REQUEST = 60;
constexpr uint8_t MSG_USERAUTH_INFO_RESPONSE = 61;
constexpr uint8_t MSG_GLOBAL_REQUEST = 80;
constexpr uint8_t MSG_REQUEST_FAILURE = 82;
constexpr uint8_t MSG_CHANNEL_OPEN = 90;
constexpr uint8_t MSG_CHANNEL_OPEN_CONFIRMATION = 91;
constexpr uint8_t MSG_CHANNEL_OPEN_FAILURE = 92;
constexpr uint8_t MSG_CHANNEL_WINDOW_ADJUST = 93;
constexpr uint8_t MSG_CHANNEL_DATA = 94;
constexpr uint8_t MSG_CHANNEL_EXTENDED_DATA = 95;
constexpr uint8_t MSG_CHANNEL_EOF = 96;
constexpr uint8_t MSG_CHANNEL_CLOSE = 97;
constexpr uint8_t MSG_CHANNEL_REQUEST = 98;
constexpr uint8_t MSG_CHANNEL_SUCCESS = 99;
constexpr uint8_t MSG_CHANNEL_FAILURE = 100;

constexpr uint32_t kInitialLocalWindow = 1024 * 1024;
constexpr uint32_t kLocalMaxPacket = 32768;
constexpr size_t kMaxOutputBuffer = 256 * 1024;

// Wire encoding helpers
void put_u32(std::vector<uint8_t>& buf, uint32_t v) {
    buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
    buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
    buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    buf.push_back(static_cast<uint8_t>(v & 0xFF));
}

void put_bytes(std::vector<uint8_t>& buf, const uint8_t* p, size_t n) {
    put_u32(buf, static_cast<uint32_t>(n));
    if (n > 0) buf.insert(buf.end(), p, p + n);
}

void put_str(std::vector<uint8_t>& buf, const std::string& s) {
    put_bytes(buf, reinterpret_cast<const uint8_t*>(s.data()), s.size());
}

void put_mpint(std::vector<uint8_t>& buf, const uint8_t* raw, size_t n) {
    size_t i = 0;
    while (i < n && raw[i] == 0) ++i;
    if (i == n) {
        put_u32(buf, 0);
        return;
    }
    bool need_zero = (raw[i] & 0x80) != 0;
    uint32_t out_len = static_cast<uint32_t>((n - i) + (need_zero ? 1 : 0));
    put_u32(buf, out_len);
    if (need_zero) buf.push_back(0);
    buf.insert(buf.end(), raw + i, raw + n);
}

struct Reader {
    const uint8_t* data;
    size_t size;
    size_t pos = 0;

    bool has(size_t n) const { return pos + n <= size; }

    bool u8(uint8_t& out) {
        if (!has(1)) return false;
        out = data[pos++];
        return true;
    }

    bool u32(uint32_t& out) {
        if (!has(4)) return false;
        out = (static_cast<uint32_t>(data[pos]) << 24) |
              (static_cast<uint32_t>(data[pos + 1]) << 16) |
              (static_cast<uint32_t>(data[pos + 2]) << 8) |
              static_cast<uint32_t>(data[pos + 3]);
        pos += 4;
        return true;
    }

    bool str(std::string& out) {
        uint32_t n = 0;
        if (!u32(n) || !has(n)) return false;
        out.assign(reinterpret_cast<const char*>(data + pos), n);
        pos += n;
        return true;
    }

    bool bytes(std::vector<uint8_t>& out) {
        uint32_t n = 0;
        if (!u32(n) || !has(n)) return false;
        out.assign(data + pos, data + pos + n);
        pos += n;
        return true;
    }

    bool skip(size_t n) {
        if (!has(n)) return false;
        pos += n;
        return true;
    }
};

std::string pick_first_match(const std::string& client_list, const std::string& server_list) {
    std::vector<std::string> srv;
    {
        std::stringstream ss(server_list);
        std::string item;
        while (std::getline(ss, item, ',')) {
            if (!item.empty()) srv.push_back(item);
        }
    }
    std::stringstream cs(client_list);
    std::string citem;
    while (std::getline(cs, citem, ',')) {
        for (const auto& s : srv) {
            if (citem == s) return citem;
        }
    }
    return "";
}

bool list_contains(const std::string& csv, const std::string& token) {
    std::stringstream ss(csv);
    std::string item;
    while (std::getline(ss, item, ',')) {
        if (item == token) return true;
    }
    return false;
}

bool ct_equal(const uint8_t* a, const uint8_t* b, size_t n) {
    uint8_t diff = 0;
    for (size_t i = 0; i < n; ++i) diff |= static_cast<uint8_t>(a[i] ^ b[i]);
    return diff == 0;
}

void secure_zero(void* p, size_t n) {
    volatile uint8_t* vp = static_cast<volatile uint8_t*>(p);
    while (n--) *vp++ = 0;
}

std::string sha256_hex_fingerprint(const uint8_t* data, size_t len) {
    uint8_t digest[32];
    sha256(data, len, digest);
    static const char kHex[] = "0123456789abcdef";
    std::string out = "SHA256:";
    out.reserve(7 + 64);
    for (int i = 0; i < 32; ++i) {
        out.push_back(kHex[(digest[i] >> 4) & 0x0F]);
        out.push_back(kHex[digest[i] & 0x0F]);
    }
    return out;
}

} // namespace

SshClient::SshClient() = default;

SshClient::~SshClient() {
    stop();
}

void SshClient::set_state(const std::string& st, const std::string& err) {
    std::lock_guard<std::mutex> lk(state_mu_);
    state_ = st;
    if (!err.empty()) last_error_ = err;
}

void SshClient::append_output(const char* data, size_t len) {
    if (len == 0) return;
    std::lock_guard<std::mutex> lk(rx_mu_);
    rx_output_.append(data, len);
    if (rx_output_.size() > kMaxOutputBuffer) {
        rx_output_.erase(0, rx_output_.size() - kMaxOutputBuffer);
    }
}

SshStatus SshClient::status() const {
    SshStatus st;
    st.running = running_.load();
    st.connected = connected_.load();
    std::lock_guard<std::mutex> lk(state_mu_);
    st.state = state_;
    st.last_error = last_error_;
    st.host_fingerprint = host_fingerprint_;
    return st;
}

void SshClient::clear_sensitive() {
    if (!password_.empty()) {
        secure_zero(&password_[0], password_.size());
        password_.clear();
    }
}

std::string SshClient::drain_output() {
    std::lock_guard<std::mutex> lk(rx_mu_);
    std::string out;
    out.swap(rx_output_);
    return out;
}

bool SshClient::start(const std::string& host, int port,
                      const std::string& username, const std::string& password,
                      int cols, int rows,
                      const std::string& expected_fingerprint) {
    stop();
    host_ = host;
    port_ = (port > 0 && port <= 65535) ? port : 22;
    username_ = username;
    password_ = password;
    expected_fingerprint_ = expected_fingerprint;
    init_cols_ = cols > 10 ? cols : 80;
    init_rows_ = rows > 4 ? rows : 24;

    {
        std::lock_guard<std::mutex> lk(state_mu_);
        state_ = "Connecting";
        last_error_.clear();
        host_fingerprint_.clear();
    }
    {
        std::lock_guard<std::mutex> lk(rx_mu_);
        rx_output_.clear();
    }

    stop_req_.store(false);
    connected_.store(false);
    running_.store(true);

    enc_c2s_ = false;
    enc_s2c_ = false;
    tx_seq_ = 0;
    rx_seq_ = 0;
    session_id_.clear();
    local_chan_ = 0;
    remote_chan_ = 0;
    {
        std::lock_guard<std::mutex> lk(win_mu_);
        remote_window_ = 0;
    }
    local_window_consumed_ = 0;

    worker_ = std::thread(&SshClient::worker_loop, this);
    return true;
}

void SshClient::stop() {
    stop_req_.store(true);
    win_cv_.notify_all();
    int fd = sock_.load();
    if (fd >= 0) {
        ::shutdown(fd, SHUT_RDWR);
    }
    if (worker_.joinable()) {
        worker_.join();
    }
    fd = sock_.exchange(-1);
    if (fd >= 0) {
        ::close(fd);
    }
    connected_.store(false);
    running_.store(false);
    clear_sensitive();
}

bool SshClient::connect_tcp(const std::string& host, int port) {
    struct addrinfo hints{};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    std::string port_str = std::to_string(port);
    struct addrinfo* res = nullptr;
    if (::getaddrinfo(host.c_str(), port_str.c_str(), &hints, &res) != 0 || !res) {
        set_state("Error", "无法解析主机地址: " + host);
        return false;
    }

    int fd = -1;
    for (struct addrinfo* p = res; p != nullptr; p = p->ai_next) {
        fd = ::socket(p->ai_family, p->ai_socktype, p->ai_protocol);
        if (fd < 0) continue;

        struct timeval tv{};
        tv.tv_sec = 10;
        tv.tv_usec = 0;
        ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        ::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
        int one = 1;
        ::setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));

        if (::connect(fd, p->ai_addr, p->ai_addrlen) == 0) {
            break;
        }
        ::close(fd);
        fd = -1;
    }
    ::freeaddrinfo(res);

    if (fd < 0) {
        set_state("Error", "TCP 连接失败 (" + host + ":" + port_str + ")");
        return false;
    }

    // Clear receive timeout after connect so interactive shell can stay idle
    struct timeval zero_tv{};
    ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &zero_tv, sizeof(zero_tv));
    sock_.store(fd);
    return true;
}

bool SshClient::send_all(const uint8_t* data, size_t len) {
    int fd = sock_.load();
    if (fd < 0) return false;
    size_t sent = 0;
    while (sent < len) {
        ssize_t n = ::send(fd, data + sent, len - sent, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        sent += static_cast<size_t>(n);
    }
    return true;
}

bool SshClient::recv_all(uint8_t* data, size_t len) {
    int fd = sock_.load();
    if (fd < 0) return false;
    size_t got = 0;
    while (got < len) {
        if (stop_req_.load()) return false;
        ssize_t n = ::recv(fd, data + got, len - got, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        got += static_cast<size_t>(n);
    }
    return true;
}

bool SshClient::exchange_banners() {
    std::string line = client_banner_ + "\r\n";
    if (!send_all(reinterpret_cast<const uint8_t*>(line.data()), line.size())) {
        set_state("Error", "发送 SSH 版本标识失败");
        return false;
    }

    // Read server lines until one starts with "SSH-"
    for (int attempts = 0; attempts < 32; ++attempts) {
        std::string srv;
        uint8_t ch = 0;
        while (srv.size() < 512) {
            if (!recv_all(&ch, 1)) {
                set_state("Error", "读取服务端 SSH Banner 失败");
                return false;
            }
            if (ch == '\n') break;
            if (ch != '\r') srv.push_back(static_cast<char>(ch));
        }
        if (srv.rfind("SSH-2.", 0) == 0 || srv.rfind("SSH-1.99-", 0) == 0) {
            server_banner_ = srv;
            return true;
        }
    }
    set_state("Error", "服务端不支持 SSH-2.0");
    return false;
}

bool SshClient::send_packet(const std::vector<uint8_t>& payload) {
    std::lock_guard<std::mutex> lk(tx_mu_);
    const size_t block = enc_c2s_ ? 16 : 8;
    size_t unpadded = 4 + 1 + payload.size();
    size_t pad = block - (unpadded % block);
    if (pad < 4) pad += block;

    uint32_t pkt_len = static_cast<uint32_t>(1 + payload.size() + pad);
    std::vector<uint8_t> plain;
    plain.reserve(4 + pkt_len);
    put_u32(plain, pkt_len);
    plain.push_back(static_cast<uint8_t>(pad));
    plain.insert(plain.end(), payload.begin(), payload.end());
    size_t pad_off = plain.size();
    plain.resize(pad_off + pad);
    random_bytes(plain.data() + pad_off, pad);

    uint32_t seq = tx_seq_++;
    if (!enc_c2s_) {
        return send_all(plain.data(), plain.size());
    }

    // Compute HMAC-SHA256(mac_key, uint32(seq) || unencrypted_packet)
    std::vector<uint8_t> mac_in;
    mac_in.reserve(4 + plain.size());
    put_u32(mac_in, seq);
    mac_in.insert(mac_in.end(), plain.begin(), plain.end());
    uint8_t mac[32];
    hmac_sha256(c2s_mac_key_, 32, mac_in.data(), mac_in.size(), mac);

    std::vector<uint8_t> wire(plain.size() + 32);
    aes_ctr_crypt_stream(c2s_aes_, c2s_iv_, plain.data(), plain.size(), wire.data());
    std::memcpy(wire.data() + plain.size(), mac, 32);
    return send_all(wire.data(), wire.size());
}

bool SshClient::recv_packet(std::vector<uint8_t>& payload) {
    uint8_t first_blk[16];
    const size_t first_n = enc_s2c_ ? 16 : 4;
    if (!recv_all(first_blk, first_n)) return false;

    uint8_t dec_first[16];
    if (enc_s2c_) {
        aes_ctr_crypt_stream(s2c_aes_, s2c_iv_, first_blk, 16, dec_first);
    } else {
        std::memcpy(dec_first, first_blk, 4);
    }

    uint32_t pkt_len = (static_cast<uint32_t>(dec_first[0]) << 24) |
                       (static_cast<uint32_t>(dec_first[1]) << 16) |
                       (static_cast<uint32_t>(dec_first[2]) << 8) |
                       static_cast<uint32_t>(dec_first[3]);
    if (pkt_len < 2 || pkt_len > 350000) {
        set_state("Error", "收到非法 SSH 数据包长度");
        return false;
    }

    size_t total_plain = 4 + pkt_len;
    if (total_plain < first_n) return false;
    size_t remain = total_plain - first_n;

    std::vector<uint8_t> plain(total_plain);
    std::memcpy(plain.data(), dec_first, first_n);
    if (remain > 0) {
        std::vector<uint8_t> rest(remain);
        if (!recv_all(rest.data(), remain)) return false;
        if (enc_s2c_) {
            if (remain % 16 != 0) return false;
            aes_ctr_crypt_stream(s2c_aes_, s2c_iv_, rest.data(), remain, plain.data() + first_n);
        } else {
            std::memcpy(plain.data() + first_n, rest.data(), remain);
        }
    }

    uint32_t seq = rx_seq_++;
    if (enc_s2c_) {
        uint8_t rx_mac[32];
        if (!recv_all(rx_mac, 32)) return false;
        std::vector<uint8_t> mac_in;
        mac_in.reserve(4 + plain.size());
        put_u32(mac_in, seq);
        mac_in.insert(mac_in.end(), plain.begin(), plain.end());
        uint8_t expected[32];
        hmac_sha256(s2c_mac_key_, 32, mac_in.data(), mac_in.size(), expected);
        if (!ct_equal(rx_mac, expected, 32)) {
            set_state("Error", "SSH 数据包 MAC 校验失败");
            return false;
        }
    }

    uint8_t pad_len = plain[4];
    if (pkt_len < 1U + pad_len) return false;
    size_t pay_len = pkt_len - 1U - pad_len;
    payload.assign(plain.begin() + 5, plain.begin() + 5 + pay_len);
    return true;
}

std::vector<uint8_t> SshClient::derive_key(const std::vector<uint8_t>& shared_k_mpint,
                                           const uint8_t hash_h[32],
                                           char letter, size_t needed_len) {
    std::vector<uint8_t> out;
    std::vector<uint8_t> k_in;
    k_in.reserve(shared_k_mpint.size() + 32 + 1 + session_id_.size());
    k_in.insert(k_in.end(), shared_k_mpint.begin(), shared_k_mpint.end());
    k_in.insert(k_in.end(), hash_h, hash_h + 32);
    k_in.push_back(static_cast<uint8_t>(letter));
    k_in.insert(k_in.end(), session_id_.begin(), session_id_.end());

    uint8_t digest[32];
    sha256(k_in.data(), k_in.size(), digest);
    out.insert(out.end(), digest, digest + 32);

    while (out.size() < needed_len) {
        std::vector<uint8_t> next_in;
        next_in.reserve(shared_k_mpint.size() + 32 + out.size());
        next_in.insert(next_in.end(), shared_k_mpint.begin(), shared_k_mpint.end());
        next_in.insert(next_in.end(), hash_h, hash_h + 32);
        next_in.insert(next_in.end(), out.begin(), out.end());
        sha256(next_in.data(), next_in.size(), digest);
        out.insert(out.end(), digest, digest + 32);
    }
    out.resize(needed_len);
    return out;
}

bool SshClient::perform_kex(const std::vector<uint8_t>* pre_received_server_kex) {
    bool is_rekey = (pre_received_server_kex != nullptr);
    if (!is_rekey) {
        set_state("KeyExchange");
    }

    const std::string kex_algos = "curve25519-sha256,curve25519-sha256@libssh.org";
    const std::string hostkey_algos = "ssh-ed25519,rsa-sha2-512,rsa-sha2-256,ecdsa-sha2-nistp256,ssh-rsa";
    const std::string enc_algos = "aes256-ctr,aes128-ctr";
    const std::string mac_algos = "hmac-sha2-256";
    const std::string comp_algos = "none";

    // Build client KEXINIT
    std::vector<uint8_t> client_kex;
    client_kex.push_back(MSG_KEXINIT);
    uint8_t cookie[16];
    random_bytes(cookie, 16);
    client_kex.insert(client_kex.end(), cookie, cookie + 16);
    put_str(client_kex, kex_algos);
    put_str(client_kex, hostkey_algos);
    put_str(client_kex, enc_algos);
    put_str(client_kex, enc_algos);
    put_str(client_kex, mac_algos);
    put_str(client_kex, mac_algos);
    put_str(client_kex, comp_algos);
    put_str(client_kex, comp_algos);
    put_str(client_kex, "");
    put_str(client_kex, "");
    client_kex.push_back(0); // first_kex_packet_follows
    put_u32(client_kex, 0);

    if (!send_packet(client_kex)) {
        set_state("Error", "发送 KEXINIT 失败");
        return false;
    }

    // Receive server KEXINIT (or reuse the one already read during rekey)
    std::vector<uint8_t> server_kex;
    if (is_rekey) {
        server_kex = *pre_received_server_kex;
    } else {
        while (true) {
            if (!recv_packet(server_kex)) {
                set_state("Error", "等待服务端 KEXINIT 失败");
                return false;
            }
            if (server_kex.empty()) continue;
            if (server_kex[0] == MSG_KEXINIT) break;
            if (server_kex[0] == MSG_IGNORE || server_kex[0] == MSG_DEBUG) continue;
            set_state("Error", "KEX 阶段收到非预期消息");
            return false;
        }
    }

    Reader sr{server_kex.data(), server_kex.size(), 1};
    std::string s_kex, s_hk, s_enc_c2s, s_enc_s2c, s_mac_c2s, s_mac_s2c;
    if (!sr.skip(16) || !sr.str(s_kex) || !sr.str(s_hk) ||
        !sr.str(s_enc_c2s) || !sr.str(s_enc_s2c) ||
        !sr.str(s_mac_c2s) || !sr.str(s_mac_s2c)) {
        set_state("Error", "解析服务端 KEXINIT 失败");
        return false;
    }

    std::string chosen_kex = pick_first_match(kex_algos, s_kex);
    std::string chosen_enc_c2s = pick_first_match(enc_algos, s_enc_c2s);
    std::string chosen_enc_s2c = pick_first_match(enc_algos, s_enc_s2c);
    std::string chosen_mac_c2s = pick_first_match(mac_algos, s_mac_c2s);
    std::string chosen_mac_s2c = pick_first_match(mac_algos, s_mac_s2c);

    if (chosen_kex.empty() || chosen_enc_c2s.empty() || chosen_enc_s2c.empty() ||
        chosen_mac_c2s.empty() || chosen_mac_s2c.empty()) {
        set_state("Error", "SSH 算法协商失败（需支持 curve25519 + aes-ctr + hmac-sha2-256）");
        return false;
    }

    // Generate ephemeral X25519 keypair
    uint8_t priv[32];
    uint8_t pub[32];
    random_bytes(priv, 32);
    x25519_public_key(pub, priv);

    std::vector<uint8_t> init_pkt;
    init_pkt.push_back(MSG_KEX_ECDH_INIT);
    put_bytes(init_pkt, pub, 32);
    if (!send_packet(init_pkt)) {
        set_state("Error", "发送 X25519 公钥失败");
        return false;
    }

    // Wait for KEX_ECDH_REPLY
    std::vector<uint8_t> reply;
    while (true) {
        if (!recv_packet(reply)) {
            set_state("Error", "等待密钥交换响应失败");
            return false;
        }
        if (reply.empty()) continue;
        if (reply[0] == MSG_KEX_ECDH_REPLY) break;
        if (reply[0] == MSG_IGNORE || reply[0] == MSG_DEBUG) continue;
        set_state("Error", "密钥交换阶段收到非预期消息");
        return false;
    }

    Reader rr{reply.data(), reply.size(), 1};
    std::vector<uint8_t> host_key_blob;
    std::vector<uint8_t> srv_pub;
    std::vector<uint8_t> sig_blob;
    if (!rr.bytes(host_key_blob) || !rr.bytes(srv_pub) || !rr.bytes(sig_blob) || srv_pub.size() != 32 || host_key_blob.empty()) {
        set_state("Error", "解析服务端密钥交换响应失败");
        return false;
    }

    // Compute SHA-256 host key fingerprint and enforce TOFU pinning if provided
    std::string fp = sha256_hex_fingerprint(host_key_blob.data(), host_key_blob.size());
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        host_fingerprint_ = fp;
    }
    if (!expected_fingerprint_.empty() && expected_fingerprint_ != fp) {
        set_state("HostKeyMismatch", "SSH 主机密钥指纹已变更，可能存在中间人风险，已拒绝连接（可在编辑主机中重置指纹）");
        return false;
    }

    // Compute shared secret K = X25519(priv, srv_pub)
    uint8_t shared_raw[32];
    x25519(shared_raw, priv, srv_pub.data());
    secure_zero(priv, sizeof(priv));
    uint8_t zero_chk = 0;
    for (int i = 0; i < 32; ++i) zero_chk |= shared_raw[i];
    if (zero_chk == 0) {
        set_state("Error", "X25519 共享密钥无效");
        return false;
    }

    std::vector<uint8_t> shared_k_mpint;
    put_mpint(shared_k_mpint, shared_raw, 32);

    // Exchange hash H = SHA256(V_C || V_S || I_C || I_S || K_S || Q_C || Q_S || K)
    std::vector<uint8_t> h_in;
    put_str(h_in, client_banner_);
    put_str(h_in, server_banner_);
    put_bytes(h_in, client_kex.data(), client_kex.size());
    put_bytes(h_in, server_kex.data(), server_kex.size());
    put_bytes(h_in, host_key_blob.data(), host_key_blob.size());
    put_bytes(h_in, pub, 32);
    put_bytes(h_in, srv_pub.data(), srv_pub.size());
    h_in.insert(h_in.end(), shared_k_mpint.begin(), shared_k_mpint.end());

    uint8_t hash_h[32];
    sha256(h_in.data(), h_in.size(), hash_h);
    if (session_id_.empty()) {
        session_id_.assign(hash_h, hash_h + 32);
    }

    // Send NEWKEYS
    std::vector<uint8_t> nk = { MSG_NEWKEYS };
    if (!send_packet(nk)) {
        set_state("Error", "发送 NEWKEYS 失败");
        return false;
    }

    // Wait for server NEWKEYS
    std::vector<uint8_t> srv_nk;
    while (true) {
        if (!recv_packet(srv_nk)) {
            set_state("Error", "等待服务端 NEWKEYS 失败");
            return false;
        }
        if (srv_nk.empty()) continue;
        if (srv_nk[0] == MSG_NEWKEYS) break;
        if (srv_nk[0] == MSG_IGNORE || srv_nk[0] == MSG_DEBUG) continue;
        set_state("Error", "NEWKEYS 阶段收到非预期消息");
        return false;
    }

    // Derive transport keys
    size_t c2s_klen = (chosen_enc_c2s == "aes256-ctr") ? 32 : 16;
    size_t s2c_klen = (chosen_enc_s2c == "aes256-ctr") ? 32 : 16;

    auto iv_c2s = derive_key(shared_k_mpint, hash_h, 'A', 16);
    auto iv_s2c = derive_key(shared_k_mpint, hash_h, 'B', 16);
    auto key_c2s = derive_key(shared_k_mpint, hash_h, 'C', c2s_klen);
    auto key_s2c = derive_key(shared_k_mpint, hash_h, 'D', s2c_klen);
    auto mac_c2s = derive_key(shared_k_mpint, hash_h, 'E', 32);
    auto mac_s2c = derive_key(shared_k_mpint, hash_h, 'F', 32);

    {
        std::lock_guard<std::mutex> lk(tx_mu_);
        c2s_aes_.init(key_c2s.data(), key_c2s.size());
        std::memcpy(c2s_iv_, iv_c2s.data(), 16);
        std::memcpy(c2s_mac_key_, mac_c2s.data(), 32);
        enc_c2s_ = true;
    }
    s2c_aes_.init(key_s2c.data(), key_s2c.size());
    std::memcpy(s2c_iv_, iv_s2c.data(), 16);
    std::memcpy(s2c_mac_key_, mac_s2c.data(), 32);
    enc_s2c_ = true;

    return true;
}

bool SshClient::perform_auth() {
    set_state("Authenticating");

    // Request ssh-userauth service
    std::vector<uint8_t> svc_req;
    svc_req.push_back(MSG_SERVICE_REQUEST);
    put_str(svc_req, "ssh-userauth");
    if (!send_packet(svc_req)) {
        set_state("Error", "请求认证服务失败");
        return false;
    }

    std::vector<uint8_t> pkt;
    while (true) {
        if (!recv_packet(pkt)) {
            set_state("Error", "等待认证服务响应失败");
            return false;
        }
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_SERVICE_ACCEPT) break;
        if (pkt[0] == MSG_EXT_INFO || pkt[0] == MSG_IGNORE || pkt[0] == MSG_DEBUG) continue;
        set_state("Error", "服务端拒绝 ssh-userauth");
        return false;
    }

    // Try password authentication first
    std::vector<uint8_t> auth_req;
    auth_req.push_back(MSG_USERAUTH_REQUEST);
    put_str(auth_req, username_);
    put_str(auth_req, "ssh-connection");
    put_str(auth_req, "password");
    auth_req.push_back(0); // FALSE
    put_str(auth_req, password_);
    if (!send_packet(auth_req)) {
        set_state("Error", "发送密码认证失败");
        return false;
    }

    bool tried_kbi = false;
    while (true) {
        if (!recv_packet(pkt)) {
            set_state("AuthFailed", "认证阶段连接中断");
            return false;
        }
        if (pkt.empty()) continue;
        uint8_t type = pkt[0];
        if (type == MSG_USERAUTH_SUCCESS) {
            return true;
        }
        if (type == MSG_USERAUTH_BANNER) {
            Reader br{pkt.data(), pkt.size(), 1};
            std::string banner;
            if (br.str(banner) && !banner.empty()) {
                append_output(banner.data(), banner.size());
            }
            continue;
        }
        if (type == MSG_USERAUTH_INFO_REQUEST) {
            // keyboard-interactive PAM prompt -> reply with password for each prompt
            Reader ir{pkt.data(), pkt.size(), 1};
            std::string name, instr, lang;
            uint32_t num_prompts = 0;
            if (!ir.str(name) || !ir.str(instr) || !ir.str(lang) || !ir.u32(num_prompts)) {
                set_state("AuthFailed", "解析交互式认证请求失败");
                return false;
            }
            std::vector<uint8_t> resp;
            resp.push_back(MSG_USERAUTH_INFO_RESPONSE);
            put_u32(resp, num_prompts);
            for (uint32_t i = 0; i < num_prompts; ++i) {
                put_str(resp, password_);
            }
            if (!send_packet(resp)) {
                set_state("AuthFailed", "发送交互式认证响应失败");
                return false;
            }
            continue;
        }
        if (type == MSG_USERAUTH_FAILURE) {
            Reader fr{pkt.data(), pkt.size(), 1};
            std::string methods;
            fr.str(methods);
            if (!tried_kbi && list_contains(methods, "keyboard-interactive")) {
                tried_kbi = true;
                std::vector<uint8_t> kbi;
                kbi.push_back(MSG_USERAUTH_REQUEST);
                put_str(kbi, username_);
                put_str(kbi, "ssh-connection");
                put_str(kbi, "keyboard-interactive");
                put_str(kbi, "");
                put_str(kbi, "");
                if (!send_packet(kbi)) {
                    set_state("AuthFailed", "发送 keyboard-interactive 请求失败");
                    return false;
                }
                continue;
            }
            set_state("AuthFailed", "用户名或密码错误");
            return false;
        }
        if (type == MSG_DISCONNECT) {
            set_state("AuthFailed", "服务端断开连接");
            return false;
        }
    }
}

bool SshClient::open_shell() {
    set_state("OpeningShell");

    // 1. CHANNEL_OPEN("session")
    std::vector<uint8_t> open_pkt;
    open_pkt.push_back(MSG_CHANNEL_OPEN);
    put_str(open_pkt, "session");
    put_u32(open_pkt, local_chan_);
    put_u32(open_pkt, kInitialLocalWindow);
    put_u32(open_pkt, kLocalMaxPacket);
    if (!send_packet(open_pkt)) {
        set_state("Error", "打开 SSH 会话通道失败");
        return false;
    }

    std::vector<uint8_t> pkt;
    while (true) {
        if (!recv_packet(pkt)) {
            set_state("Error", "等待会话通道确认失败");
            return false;
        }
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_CHANNEL_OPEN_CONFIRMATION) {
            Reader cr{pkt.data(), pkt.size(), 1};
            uint32_t recip = 0, sender = 0, init_win = 0, max_pkt = 0;
            if (!cr.u32(recip) || !cr.u32(sender) || !cr.u32(init_win) || !cr.u32(max_pkt)) {
                set_state("Error", "解析通道确认失败");
                return false;
            }
            remote_chan_ = sender;
            {
                std::lock_guard<std::mutex> lk(win_mu_);
                remote_window_ = init_win;
            }
            win_cv_.notify_all();
            remote_max_pkt_ = max_pkt > 0 ? max_pkt : 32768;
            break;
        }
        if (pkt[0] == MSG_CHANNEL_OPEN_FAILURE) {
            set_state("Error", "服务端拒绝打开会话通道");
            return false;
        }
        if (pkt[0] == MSG_GLOBAL_REQUEST) {
            Reader gr{pkt.data(), pkt.size(), 1};
            std::string req;
            uint8_t want_reply = 0;
            if (gr.str(req) && gr.u8(want_reply) && want_reply) {
                send_packet({ MSG_REQUEST_FAILURE });
            }
        }
    }

    // 2. pty-req
    std::vector<uint8_t> pty_pkt;
    pty_pkt.push_back(MSG_CHANNEL_REQUEST);
    put_u32(pty_pkt, remote_chan_);
    put_str(pty_pkt, "pty-req");
    pty_pkt.push_back(1); // want_reply
    put_str(pty_pkt, "xterm-256color");
    put_u32(pty_pkt, static_cast<uint32_t>(init_cols_));
    put_u32(pty_pkt, static_cast<uint32_t>(init_rows_));
    put_u32(pty_pkt, 0);
    put_u32(pty_pkt, 0);
    std::string term_modes(1, '\0'); // TTY_OP_END
    put_str(pty_pkt, term_modes);
    if (!send_packet(pty_pkt)) return false;

    while (true) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_CHANNEL_SUCCESS) break;
        if (pkt[0] == MSG_CHANNEL_FAILURE) {
            set_state("Error", "服务端拒绝分配 PTY 终端");
            return false;
        }
    }

    // 3. shell
    std::vector<uint8_t> sh_pkt;
    sh_pkt.push_back(MSG_CHANNEL_REQUEST);
    put_u32(sh_pkt, remote_chan_);
    put_str(sh_pkt, "shell");
    sh_pkt.push_back(1); // want_reply
    if (!send_packet(sh_pkt)) return false;

    while (true) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_CHANNEL_SUCCESS) break;
        if (pkt[0] == MSG_CHANNEL_FAILURE) {
            set_state("Error", "服务端拒绝启动 Shell");
            return false;
        }
        if (pkt[0] == MSG_CHANNEL_DATA) {
            Reader dr{pkt.data(), pkt.size(), 1};
            uint32_t ch = 0;
            std::string d;
            if (dr.u32(ch) && dr.str(d)) append_output(d.data(), d.size());
        }
    }

    connected_.store(true);
    set_state("Connected");
    return true;
}

void SshClient::worker_loop() {
    if (connect_tcp(host_, port_) &&
        exchange_banners() &&
        perform_kex() &&
        perform_auth() &&
        open_shell()) {
        // Erase password from RAM immediately once authentication succeeds
        clear_sensitive();
        std::vector<uint8_t> pkt;
        while (!stop_req_.load()) {
            if (!recv_packet(pkt)) break;
            if (pkt.empty()) continue;
            uint8_t type = pkt[0];
            if (type == MSG_KEXINIT) {
                // Support server-initiated mid-session rekey (OpenSSH rekeys every ~1GB / 1h)
                if (!perform_kex(&pkt)) break;
                continue;
            } else if (type == MSG_CHANNEL_DATA) {
                Reader dr{pkt.data(), pkt.size(), 1};
                uint32_t ch = 0;
                std::string d;
                if (dr.u32(ch) && dr.str(d) && !d.empty()) {
                    append_output(d.data(), d.size());
                    local_window_consumed_ += static_cast<uint32_t>(d.size());
                    if (local_window_consumed_ >= kInitialLocalWindow / 2) {
                        std::vector<uint8_t> adj;
                        adj.push_back(MSG_CHANNEL_WINDOW_ADJUST);
                        put_u32(adj, remote_chan_);
                        put_u32(adj, local_window_consumed_);
                        local_window_consumed_ = 0;
                        send_packet(adj);
                    }
                }
            } else if (type == MSG_CHANNEL_EXTENDED_DATA) {
                Reader dr{pkt.data(), pkt.size(), 1};
                uint32_t ch = 0, dtype = 0;
                std::string d;
                if (dr.u32(ch) && dr.u32(dtype) && dr.str(d) && !d.empty()) {
                    append_output(d.data(), d.size());
                }
            } else if (type == MSG_CHANNEL_WINDOW_ADJUST) {
                Reader wr{pkt.data(), pkt.size(), 1};
                uint32_t ch = 0, add = 0;
                if (wr.u32(ch) && wr.u32(add)) {
                    {
                        std::lock_guard<std::mutex> lk(win_mu_);
                        remote_window_ += add;
                    }
                    win_cv_.notify_all();
                }
            } else if (type == MSG_GLOBAL_REQUEST) {
                Reader gr{pkt.data(), pkt.size(), 1};
                std::string req;
                uint8_t want_reply = 0;
                if (gr.str(req) && gr.u8(want_reply) && want_reply) {
                    send_packet({ MSG_REQUEST_FAILURE });
                }
            } else if (type == MSG_CHANNEL_EOF || type == MSG_CHANNEL_CLOSE || type == MSG_DISCONNECT) {
                set_state("Disconnected", "远端会话已关闭");
                break;
            }
        }
    }

    clear_sensitive();
    int fd = sock_.exchange(-1);
    if (fd >= 0) {
        ::close(fd);
    }
    connected_.store(false);
    running_.store(false);
    win_cv_.notify_all();
    if (!stop_req_.load()) {
        std::lock_guard<std::mutex> lk(state_mu_);
        if (state_ == "Connected") {
            state_ = "Disconnected";
        }
    }
}

bool SshClient::send_data(const std::string& data) {
    if (!connected_.load() || data.empty()) return false;
    size_t off = 0;
    size_t max_chunk = remote_max_pkt_ > 64 ? (remote_max_pkt_ - 64) : 16384;
    while (off < data.size()) {
        size_t chunk = 0;
        {
            std::unique_lock<std::mutex> lk(win_mu_);
            if (!win_cv_.wait_for(lk, std::chrono::seconds(5), [&]() {
                return stop_req_.load() || !connected_.load() || remote_window_ > 0;
            })) {
                return false;
            }
            if (stop_req_.load() || !connected_.load()) return false;
            chunk = std::min({ max_chunk, data.size() - off, static_cast<size_t>(remote_window_) });
            remote_window_ -= static_cast<uint32_t>(chunk);
        }
        std::vector<uint8_t> pkt;
        pkt.push_back(MSG_CHANNEL_DATA);
        put_u32(pkt, remote_chan_);
        put_bytes(pkt, reinterpret_cast<const uint8_t*>(data.data() + off), chunk);
        if (!send_packet(pkt)) return false;
        off += chunk;
    }
    return true;
}

bool SshClient::resize(int cols, int rows) {
    if (!connected_.load() || cols <= 0 || rows <= 0) return false;
    std::vector<uint8_t> pkt;
    pkt.push_back(MSG_CHANNEL_REQUEST);
    put_u32(pkt, remote_chan_);
    put_str(pkt, "window-change");
    pkt.push_back(0); // want_reply = false
    put_u32(pkt, static_cast<uint32_t>(cols));
    put_u32(pkt, static_cast<uint32_t>(rows));
    put_u32(pkt, 0);
    put_u32(pkt, 0);
    return send_packet(pkt);
}

} // namespace macshare
