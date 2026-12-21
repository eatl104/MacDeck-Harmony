#include "sftp_client.h"

#include <algorithm>
#include <arpa/inet.h>
#include <cctype>
#include <cerrno>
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

// SSH-2 constants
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

// SFTP v3 constants
constexpr uint8_t SSH_FXP_INIT = 1;
constexpr uint8_t SSH_FXP_VERSION = 2;
constexpr uint8_t SSH_FXP_OPEN = 3;
constexpr uint8_t SSH_FXP_CLOSE = 4;
constexpr uint8_t SSH_FXP_READ = 5;
constexpr uint8_t SSH_FXP_WRITE = 6;
constexpr uint8_t SSH_FXP_OPENDIR = 11;
constexpr uint8_t SSH_FXP_READDIR = 12;
constexpr uint8_t SSH_FXP_REMOVE = 13;
constexpr uint8_t SSH_FXP_MKDIR = 14;
constexpr uint8_t SSH_FXP_RMDIR = 15;
constexpr uint8_t SSH_FXP_REALPATH = 16;
constexpr uint8_t SSH_FXP_STAT = 17;
constexpr uint8_t SSH_FXP_STATUS = 101;
constexpr uint8_t SSH_FXP_HANDLE = 102;
constexpr uint8_t SSH_FXP_DATA = 103;
constexpr uint8_t SSH_FXP_NAME = 104;
constexpr uint8_t SSH_FXP_ATTRS = 105;

constexpr uint32_t SSH_FX_OK = 0;
constexpr uint32_t SSH_FX_EOF = 1;

constexpr uint32_t SSH_FXF_READ = 0x00000001;
constexpr uint32_t SSH_FXF_WRITE = 0x00000002;
constexpr uint32_t SSH_FXF_CREAT = 0x00000008;
constexpr uint32_t SSH_FXF_TRUNC = 0x00000010;

constexpr uint32_t SSH_FILEXFER_ATTR_SIZE = 0x00000001;
constexpr uint32_t SSH_FILEXFER_ATTR_UIDGID = 0x00000002;
constexpr uint32_t SSH_FILEXFER_ATTR_PERMISSIONS = 0x00000004;
constexpr uint32_t SSH_FILEXFER_ATTR_ACMODTIME = 0x00000008;
constexpr uint32_t SSH_FILEXFER_ATTR_EXTENDED = 0x80000000;

constexpr uint32_t kInitialLocalWindow = 2 * 1024 * 1024;
constexpr uint32_t kLocalMaxPacket = 32768;
constexpr uint32_t kChunkSize = 32768;

void put_u32(std::vector<uint8_t>& buf, uint32_t v) {
    buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFF));
    buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFF));
    buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFF));
    buf.push_back(static_cast<uint8_t>(v & 0xFF));
}

void put_u64(std::vector<uint8_t>& buf, uint64_t v) {
    put_u32(buf, static_cast<uint32_t>(v >> 32));
    put_u32(buf, static_cast<uint32_t>(v & 0xFFFFFFFFu));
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
    bool u64(uint64_t& out) {
        uint32_t hi = 0, lo = 0;
        if (!u32(hi) || !u32(lo)) return false;
        out = (static_cast<uint64_t>(hi) << 32) | lo;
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

struct SftpAttrs {
    uint64_t size = 0;
    uint32_t perm = 0;
    uint32_t mtime = 0;
    bool has_perm = false;
};

bool parse_attrs(Reader& r, SftpAttrs& a) {
    uint32_t flags = 0;
    if (!r.u32(flags)) return false;
    if (flags & SSH_FILEXFER_ATTR_SIZE) {
        if (!r.u64(a.size)) return false;
    }
    if (flags & SSH_FILEXFER_ATTR_UIDGID) {
        if (!r.skip(8)) return false;
    }
    if (flags & SSH_FILEXFER_ATTR_PERMISSIONS) {
        if (!r.u32(a.perm)) return false;
        a.has_perm = true;
    }
    if (flags & SSH_FILEXFER_ATTR_ACMODTIME) {
        uint32_t atime = 0;
        if (!r.u32(atime) || !r.u32(a.mtime)) return false;
    }
    if (flags & SSH_FILEXFER_ATTR_EXTENDED) {
        uint32_t cnt = 0;
        if (!r.u32(cnt)) return false;
        for (uint32_t i = 0; i < cnt; ++i) {
            std::string k, v;
            if (!r.str(k) || !r.str(v)) return false;
        }
    }
    return true;
}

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

void secure_zero_str(std::string& s) {
    if (!s.empty()) {
        volatile char* p = const_cast<volatile char*>(s.data());
        for (size_t i = 0; i < s.size(); ++i) p[i] = 0;
    }
    s.clear();
}

std::string to_lower_ascii(const std::string& s) {
    std::string out = s;
    for (char& c : out) {
        c = static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
    }
    return out;
}

} // namespace

SftpClient::SftpClient() = default;

SftpClient::~SftpClient() {
    disconnect();
}

void SftpClient::clear_sensitive() {
    secure_zero_str(password_);
    volatile uint8_t* p1 = c2s_mac_key_;
    volatile uint8_t* p2 = s2c_mac_key_;
    for (size_t i = 0; i < 32; ++i) {
        p1[i] = 0;
        p2[i] = 0;
    }
}

void SftpClient::set_state(const std::string& st, const std::string& err) {
    std::lock_guard<std::mutex> lk(state_mu_);
    state_ = st;
    if (!err.empty()) last_error_ = err;
}

SftpStatus SftpClient::status() const {
    std::lock_guard<std::mutex> lk(state_mu_);
    SftpStatus st;
    st.running = running_.load();
    st.connected = connected_.load();
    st.busy = busy_;
    st.state = state_;
    st.last_error = last_error_;
    st.current_path = current_path_;
    st.home_path = home_path_;
    st.transfer_op = transfer_op_;
    st.transfer_name = transfer_name_;
    st.transferred_bytes = transferred_bytes_;
    st.total_bytes = total_bytes_;
    st.revision = revision_;
    st.entries = entries_;
    return st;
}

bool SftpClient::connect(const std::string& host, int port,
                         const std::string& username, const std::string& password) {
    disconnect();
    host_ = host;
    port_ = port > 0 ? port : 22;
    username_ = username;
    password_ = password;

    stop_req_.store(false);
    cancel_req_.store(false);
    connected_.store(false);
    running_.store(true);

    enc_c2s_ = false;
    enc_s2c_ = false;
    tx_seq_ = 0;
    rx_seq_ = 0;
    session_id_.clear();
    chan_rx_buf_.clear();
    next_req_id_ = 1;
    local_window_consumed_ = 0;

    {
        std::lock_guard<std::mutex> lk(state_mu_);
        busy_ = true;
        state_ = "正在连接 SFTP...";
        last_error_.clear();
        current_path_.clear();
        home_path_.clear();
        transfer_op_.clear();
        transfer_name_.clear();
        transferred_bytes_ = 0;
        total_bytes_ = 0;
        entries_.clear();
        revision_++;
    }

    worker_ = std::thread(&SftpClient::worker_loop, this);
    return true;
}

void SftpClient::disconnect() {
    stop_req_.store(true);
    cancel_req_.store(true);
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        while (!task_queue_.empty()) {
            if (task_queue_.front().fd >= 0) ::close(task_queue_.front().fd);
            task_queue_.pop_front();
        }
    }
    task_cv_.notify_all();

    int s = sock_.exchange(-1);
    if (s >= 0) {
        ::shutdown(s, SHUT_RDWR);
        ::close(s);
    }
    if (worker_.joinable()) {
        worker_.join();
    }
    connected_.store(false);
    running_.store(false);
    clear_sensitive();
}

void SftpClient::cancel_transfer() {
    cancel_req_.store(true);
}

bool SftpClient::list_dir(const std::string& path) {
    if (!connected_.load()) return false;
    Task t;
    t.kind = Task::Kind::kListDir;
    t.path = path;
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        task_queue_.push_back(std::move(t));
    }
    task_cv_.notify_one();
    return true;
}

bool SftpClient::upload_fd(int local_fd, const std::string& remote_path,
                           const std::string& display_name, uint64_t total_size) {
    if (!connected_.load() || local_fd < 0) return false;
    int dup_fd = ::dup(local_fd);
    if (dup_fd < 0) return false;
    cancel_req_.store(false);
    Task t;
    t.kind = Task::Kind::kUpload;
    t.fd = dup_fd;
    t.path = remote_path;
    t.name = display_name;
    t.size = total_size;
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        task_queue_.push_back(std::move(t));
    }
    task_cv_.notify_one();
    return true;
}

bool SftpClient::download_fd(const std::string& remote_path, int local_fd,
                             const std::string& display_name) {
    if (!connected_.load() || local_fd < 0) return false;
    int dup_fd = ::dup(local_fd);
    if (dup_fd < 0) return false;
    cancel_req_.store(false);
    Task t;
    t.kind = Task::Kind::kDownload;
    t.fd = dup_fd;
    t.path = remote_path;
    t.name = display_name;
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        task_queue_.push_back(std::move(t));
    }
    task_cv_.notify_one();
    return true;
}

bool SftpClient::mkdir(const std::string& remote_path) {
    if (!connected_.load()) return false;
    Task t;
    t.kind = Task::Kind::kMkdir;
    t.path = remote_path;
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        task_queue_.push_back(std::move(t));
    }
    task_cv_.notify_one();
    return true;
}

bool SftpClient::remove_entry(const std::string& remote_path, bool is_dir) {
    if (!connected_.load()) return false;
    Task t;
    t.kind = Task::Kind::kRemove;
    t.path = remote_path;
    t.is_dir = is_dir;
    {
        std::lock_guard<std::mutex> lk(task_mu_);
        task_queue_.push_back(std::move(t));
    }
    task_cv_.notify_one();
    return true;
}

bool SftpClient::connect_tcp(const std::string& host, int port) {
    struct addrinfo hints{};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo* res = nullptr;
    std::string port_s = std::to_string(port);
    if (::getaddrinfo(host.c_str(), port_s.c_str(), &hints, &res) != 0 || !res) {
        set_state("错误", "无法解析主机地址 " + host);
        return false;
    }
    int fd = -1;
    for (auto* p = res; p; p = p->ai_next) {
        fd = ::socket(p->ai_family, p->ai_socktype, p->ai_protocol);
        if (fd < 0) continue;
        struct timeval tv{};
        tv.tv_sec = 8;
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
        set_state("错误", "无法连接 SFTP (" + host + ":" + port_s + ")，请确认远端已开启 SSH/远程登录");
        return false;
    }
    struct timeval tv{};
    tv.tv_sec = 15;
    tv.tv_usec = 0;
    ::setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    ::setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    sock_.store(fd);
    return true;
}

bool SftpClient::send_all(const uint8_t* data, size_t len) {
    int fd = sock_.load();
    if (fd < 0) return false;
    size_t sent = 0;
    while (sent < len && !stop_req_.load()) {
        ssize_t n = ::send(fd, data + sent, len - sent, MSG_NOSIGNAL);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        sent += static_cast<size_t>(n);
    }
    return sent == len;
}

bool SftpClient::recv_all(uint8_t* data, size_t len) {
    int fd = sock_.load();
    if (fd < 0) return false;
    size_t got = 0;
    while (got < len && !stop_req_.load()) {
        ssize_t n = ::recv(fd, data + got, len - got, 0);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        if (n == 0) return false;
        got += static_cast<size_t>(n);
    }
    return got == len;
}

bool SftpClient::exchange_banners() {
    std::string out = client_banner_ + "\r\n";
    if (!send_all(reinterpret_cast<const uint8_t*>(out.data()), out.size())) {
        set_state("错误", "发送 SSH 握手失败");
        return false;
    }
    std::string line;
    for (int tries = 0; tries < 20; ++tries) {
        line.clear();
        char ch = 0;
        while (line.size() < 256) {
            if (!recv_all(reinterpret_cast<uint8_t*>(&ch), 1)) {
                set_state("错误", "读取远端 SSH 版本失败");
                return false;
            }
            if (ch == '\n') break;
            if (ch != '\r') line.push_back(ch);
        }
        if (line.rfind("SSH-2.0-", 0) == 0) {
            server_banner_ = line;
            return true;
        }
    }
    set_state("错误", "远端不支持 SSH-2.0");
    return false;
}

bool SftpClient::send_packet(const std::vector<uint8_t>& payload) {
    size_t block = enc_c2s_ ? 16 : 8;
    size_t unpadded = 5 + payload.size();
    size_t pad_len = block - (unpadded % block);
    if (pad_len < 4) pad_len += block;
    uint32_t pkt_len = static_cast<uint32_t>(1 + payload.size() + pad_len);

    std::vector<uint8_t> raw;
    raw.reserve(4 + pkt_len + 32);
    put_u32(raw, pkt_len);
    raw.push_back(static_cast<uint8_t>(pad_len));
    raw.insert(raw.end(), payload.begin(), payload.end());
    size_t pad_off = raw.size();
    raw.resize(pad_off + pad_len);
    random_bytes(raw.data() + pad_off, pad_len);

    uint8_t mac[32]{};
    bool has_mac = enc_c2s_;
    if (has_mac) {
        std::vector<uint8_t> mac_in;
        mac_in.reserve(4 + raw.size());
        put_u32(mac_in, tx_seq_);
        mac_in.insert(mac_in.end(), raw.begin(), raw.end());
        hmac_sha256(c2s_mac_key_, 32, mac_in.data(), mac_in.size(), mac);
        aes_ctr_crypt_stream(c2s_aes_, c2s_iv_, raw.data(), raw.size(), raw.data());
        raw.insert(raw.end(), mac, mac + 32);
    }
    tx_seq_++;
    return send_all(raw.data(), raw.size());
}

bool SftpClient::recv_packet(std::vector<uint8_t>& payload) {
    uint8_t first_block[16]{};
    size_t head_len = enc_s2c_ ? 16 : 8;
    if (!recv_all(first_block, head_len)) return false;

    uint8_t plain_head[16]{};
    if (enc_s2c_) {
        aes_ctr_crypt_stream(s2c_aes_, s2c_iv_, first_block, 16, plain_head);
    } else {
        std::memcpy(plain_head, first_block, head_len);
    }

    uint32_t pkt_len = (static_cast<uint32_t>(plain_head[0]) << 24) |
                       (static_cast<uint32_t>(plain_head[1]) << 16) |
                       (static_cast<uint32_t>(plain_head[2]) << 8) |
                       static_cast<uint32_t>(plain_head[3]);
    if (pkt_len < 2 || pkt_len > 262144) return false;

    size_t total_pkt = 4 + static_cast<size_t>(pkt_len);
    if (total_pkt < head_len) return false;
    size_t remain = total_pkt - head_len;

    std::vector<uint8_t> plain(total_pkt);
    std::memcpy(plain.data(), plain_head, head_len);
    if (remain > 0) {
        std::vector<uint8_t> rest(remain);
        if (!recv_all(rest.data(), remain)) return false;
        if (enc_s2c_) {
            aes_ctr_crypt_stream(s2c_aes_, s2c_iv_, rest.data(), remain, plain.data() + head_len);
        } else {
            std::memcpy(plain.data() + head_len, rest.data(), remain);
        }
    }

    if (enc_s2c_) {
        uint8_t srv_mac[32]{};
        if (!recv_all(srv_mac, 32)) return false;
        std::vector<uint8_t> mac_in;
        mac_in.reserve(4 + plain.size());
        put_u32(mac_in, rx_seq_);
        mac_in.insert(mac_in.end(), plain.begin(), plain.end());
        uint8_t expected_mac[32]{};
        hmac_sha256(s2c_mac_key_, 32, mac_in.data(), mac_in.size(), expected_mac);
        uint8_t diff = 0;
        for (int i = 0; i < 32; ++i) diff |= (srv_mac[i] ^ expected_mac[i]);
        if (diff != 0) return false;
    }
    rx_seq_++;

    uint8_t pad_len = plain[4];
    if (5 + static_cast<size_t>(pad_len) > plain.size()) return false;
    size_t payload_len = plain.size() - 5 - pad_len;
    payload.assign(plain.data() + 5, plain.data() + 5 + payload_len);
    return true;
}

std::vector<uint8_t> SftpClient::derive_key(const std::vector<uint8_t>& shared_k_mpint,
                                            const uint8_t hash_h[32],
                                            char letter, size_t needed_len) {
    std::vector<uint8_t> out;
    std::vector<uint8_t> buf;
    buf.reserve(shared_k_mpint.size() + 32 + 1 + session_id_.size());
    buf.insert(buf.end(), shared_k_mpint.begin(), shared_k_mpint.end());
    buf.insert(buf.end(), hash_h, hash_h + 32);
    buf.push_back(static_cast<uint8_t>(letter));
    buf.insert(buf.end(), session_id_.begin(), session_id_.end());

    uint8_t k[32]{};
    sha256(buf.data(), buf.size(), k);
    out.insert(out.end(), k, k + 32);

    while (out.size() < needed_len) {
        std::vector<uint8_t> b2;
        b2.insert(b2.end(), shared_k_mpint.begin(), shared_k_mpint.end());
        b2.insert(b2.end(), hash_h, hash_h + 32);
        b2.insert(b2.end(), out.begin(), out.end());
        sha256(b2.data(), b2.size(), k);
        out.insert(out.end(), k, k + 32);
    }
    out.resize(needed_len);
    return out;
}

bool SftpClient::perform_kex(const std::vector<uint8_t>* pre_received_server_kex) {
    const std::string c_kex = "curve25519-sha256,curve25519-sha256@libssh.org";
    const std::string c_hostkey = "ssh-ed25519,rsa-sha2-512,rsa-sha2-256,ecdsa-sha2-nistp256,ssh-rsa";
    const std::string c_cipher = "aes128-ctr,aes256-ctr";
    const std::string c_mac = "hmac-sha2-256";
    const std::string c_comp = "none";

    std::vector<uint8_t> c_kexinit;
    c_kexinit.push_back(MSG_KEXINIT);
    uint8_t cookie[16]{};
    random_bytes(cookie, 16);
    c_kexinit.insert(c_kexinit.end(), cookie, cookie + 16);
    put_str(c_kexinit, c_kex);
    put_str(c_kexinit, c_hostkey);
    put_str(c_kexinit, c_cipher);
    put_str(c_kexinit, c_cipher);
    put_str(c_kexinit, c_mac);
    put_str(c_kexinit, c_mac);
    put_str(c_kexinit, c_comp);
    put_str(c_kexinit, c_comp);
    put_str(c_kexinit, "");
    put_str(c_kexinit, "");
    c_kexinit.push_back(0);
    put_u32(c_kexinit, 0);

    if (!send_packet(c_kexinit)) return false;

    std::vector<uint8_t> s_kexinit;
    if (pre_received_server_kex) {
        s_kexinit = *pre_received_server_kex;
    } else {
        while (true) {
            if (!recv_packet(s_kexinit)) return false;
            if (!s_kexinit.empty() && s_kexinit[0] == MSG_KEXINIT) break;
        }
    }

    Reader r{s_kexinit.data(), s_kexinit.size(), 17};
    std::string s_kex, s_hk, s_enc_c2s, s_enc_s2c, s_mac_c2s, s_mac_s2c;
    if (!r.str(s_kex) || !r.str(s_hk) || !r.str(s_enc_c2s) ||
        !r.str(s_enc_s2c) || !r.str(s_mac_c2s) || !r.str(s_mac_s2c)) {
        return false;
    }

    std::string alg_kex = pick_first_match(c_kex, s_kex);
    std::string alg_enc_c2s = pick_first_match(c_cipher, s_enc_c2s);
    std::string alg_enc_s2c = pick_first_match(c_cipher, s_enc_s2c);
    std::string alg_mac_c2s = pick_first_match(c_mac, s_mac_c2s);
    std::string alg_mac_s2c = pick_first_match(c_mac, s_mac_s2c);
    if (alg_kex.empty() || alg_enc_c2s.empty() || alg_enc_s2c.empty() ||
        alg_mac_c2s.empty() || alg_mac_s2c.empty()) {
        set_state("错误", "SSH 加密算法协商失败");
        return false;
    }

    uint8_t priv[32]{};
    uint8_t pub[32]{};
    random_bytes(priv, 32);
    x25519_public_key(pub, priv);

    std::vector<uint8_t> ecdh_init;
    ecdh_init.push_back(MSG_KEX_ECDH_INIT);
    put_bytes(ecdh_init, pub, 32);
    if (!send_packet(ecdh_init)) return false;

    std::vector<uint8_t> reply;
    while (true) {
        if (!recv_packet(reply)) return false;
        if (reply.empty()) continue;
        if (reply[0] == MSG_KEX_ECDH_REPLY) break;
        if (reply[0] == MSG_DISCONNECT) return false;
    }

    Reader rr{reply.data(), reply.size(), 1};
    std::vector<uint8_t> ks_blob, srv_pub, sig_blob;
    if (!rr.bytes(ks_blob) || !rr.bytes(srv_pub) || !rr.bytes(sig_blob) || srv_pub.size() != 32) {
        return false;
    }

    uint8_t shared[32]{};
    x25519(shared, priv, srv_pub.data());
    uint8_t zero_chk = 0;
    for (int i = 0; i < 32; ++i) zero_chk |= shared[i];
    if (zero_chk == 0) return false;
    std::vector<uint8_t> k_mpint;
    put_mpint(k_mpint, shared, 32);

    std::vector<uint8_t> h_in;
    put_str(h_in, client_banner_);
    put_str(h_in, server_banner_);
    put_bytes(h_in, c_kexinit.data(), c_kexinit.size());
    put_bytes(h_in, s_kexinit.data(), s_kexinit.size());
    put_bytes(h_in, ks_blob.data(), ks_blob.size());
    put_bytes(h_in, pub, 32);
    put_bytes(h_in, srv_pub.data(), srv_pub.size());
    h_in.insert(h_in.end(), k_mpint.begin(), k_mpint.end());

    uint8_t hash_h[32]{};
    sha256(h_in.data(), h_in.size(), hash_h);
    if (session_id_.empty()) {
        session_id_.assign(hash_h, hash_h + 32);
    }

    std::vector<uint8_t> nk{MSG_NEWKEYS};
    if (!send_packet(nk)) return false;
    std::vector<uint8_t> srv_nk;
    while (true) {
        if (!recv_packet(srv_nk)) return false;
        if (!srv_nk.empty() && srv_nk[0] == MSG_NEWKEYS) break;
    }

    size_t c2s_klen = (alg_enc_c2s == "aes256-ctr") ? 32 : 16;
    size_t s2c_klen = (alg_enc_s2c == "aes256-ctr") ? 32 : 16;
    auto iv_c2s = derive_key(k_mpint, hash_h, 'A', 16);
    auto iv_s2c = derive_key(k_mpint, hash_h, 'B', 16);
    auto key_c2s = derive_key(k_mpint, hash_h, 'C', c2s_klen);
    auto key_s2c = derive_key(k_mpint, hash_h, 'D', s2c_klen);
    auto mac_c2s = derive_key(k_mpint, hash_h, 'E', 32);
    auto mac_s2c = derive_key(k_mpint, hash_h, 'F', 32);

    std::memcpy(c2s_iv_, iv_c2s.data(), 16);
    std::memcpy(s2c_iv_, iv_s2c.data(), 16);
    c2s_aes_.init(key_c2s.data(), c2s_klen);
    s2c_aes_.init(key_s2c.data(), s2c_klen);
    std::memcpy(c2s_mac_key_, mac_c2s.data(), 32);
    std::memcpy(s2c_mac_key_, mac_s2c.data(), 32);
    enc_c2s_ = true;
    enc_s2c_ = true;
    return true;
}

bool SftpClient::perform_auth() {
    std::vector<uint8_t> svc{MSG_SERVICE_REQUEST};
    put_str(svc, "ssh-userauth");
    if (!send_packet(svc)) return false;

    std::vector<uint8_t> pkt;
    while (true) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_EXT_INFO || pkt[0] == MSG_IGNORE || pkt[0] == MSG_DEBUG) continue;
        if (pkt[0] == MSG_SERVICE_ACCEPT) break;
        return false;
    }

    auto try_password = [&]() -> int {
        std::vector<uint8_t> req{MSG_USERAUTH_REQUEST};
        put_str(req, username_);
        put_str(req, "ssh-connection");
        put_str(req, "password");
        req.push_back(0);
        put_str(req, password_);
        if (!send_packet(req)) return -1;
        while (true) {
            if (!recv_packet(pkt)) return -1;
            if (pkt.empty()) continue;
            if (pkt[0] == MSG_USERAUTH_BANNER || pkt[0] == MSG_IGNORE || pkt[0] == MSG_DEBUG) continue;
            if (pkt[0] == MSG_USERAUTH_SUCCESS) return 1;
            if (pkt[0] == MSG_USERAUTH_FAILURE) return 0;
            return -1;
        }
    };

    int r1 = try_password();
    if (r1 == 1) return true;
    if (r1 < 0) return false;

    // Fallback: keyboard-interactive (macOS PAM default)
    std::vector<uint8_t> ki{MSG_USERAUTH_REQUEST};
    put_str(ki, username_);
    put_str(ki, "ssh-connection");
    put_str(ki, "keyboard-interactive");
    put_str(ki, "");
    put_str(ki, "");
    if (!send_packet(ki)) return false;

    for (int round = 0; round < 5; ++round) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_USERAUTH_BANNER || pkt[0] == MSG_IGNORE || pkt[0] == MSG_DEBUG) continue;
        if (pkt[0] == MSG_USERAUTH_SUCCESS) return true;
        if (pkt[0] == MSG_USERAUTH_FAILURE) {
            set_state("认证失败", "SFTP 用户名或密码错误");
            return false;
        }
        if (pkt[0] == MSG_USERAUTH_INFO_REQUEST) {
            Reader r{pkt.data(), pkt.size(), 1};
            std::string name, instr, lang;
            uint32_t num_prompts = 0;
            if (!r.str(name) || !r.str(instr) || !r.str(lang) || !r.u32(num_prompts)) return false;
            std::vector<uint8_t> resp{MSG_USERAUTH_INFO_RESPONSE};
            put_u32(resp, num_prompts);
            for (uint32_t i = 0; i < num_prompts; ++i) {
                put_str(resp, password_);
            }
            if (!send_packet(resp)) return false;
        }
    }
    set_state("认证失败", "SFTP 认证失败");
    return false;
}

bool SftpClient::open_sftp_subsystem() {
    std::vector<uint8_t> open{MSG_CHANNEL_OPEN};
    put_str(open, "session");
    put_u32(open, local_chan_);
    put_u32(open, kInitialLocalWindow);
    put_u32(open, kLocalMaxPacket);
    if (!send_packet(open)) return false;

    std::vector<uint8_t> pkt;
    while (true) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_GLOBAL_REQUEST) {
            Reader gr{pkt.data(), pkt.size(), 1};
            std::string rname;
            uint8_t want_reply = 0;
            if (gr.str(rname) && gr.u8(want_reply) && want_reply) {
                send_packet({MSG_REQUEST_FAILURE});
            }
            continue;
        }
        if (pkt[0] == MSG_CHANNEL_OPEN_CONFIRMATION) {
            Reader r{pkt.data(), pkt.size(), 1};
            uint32_t recip = 0;
            if (!r.u32(recip) || !r.u32(remote_chan_) || !r.u32(remote_window_) || !r.u32(remote_max_pkt_)) {
                return false;
            }
            break;
        }
        if (pkt[0] == MSG_CHANNEL_OPEN_FAILURE) return false;
    }

    std::vector<uint8_t> sub{MSG_CHANNEL_REQUEST};
    put_u32(sub, remote_chan_);
    put_str(sub, "subsystem");
    sub.push_back(1); // want reply
    put_str(sub, "sftp");
    if (!send_packet(sub)) return false;

    while (true) {
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        if (pkt[0] == MSG_CHANNEL_SUCCESS) return true;
        if (pkt[0] == MSG_CHANNEL_FAILURE) {
            set_state("错误", "远端未启用 SFTP 子系统");
            return false;
        }
        if (pkt[0] == MSG_CHANNEL_WINDOW_ADJUST) {
            Reader r{pkt.data(), pkt.size(), 1};
            uint32_t ch = 0, add = 0;
            if (r.u32(ch) && r.u32(add)) remote_window_ += add;
        }
    }
}

bool SftpClient::channel_write_all(const uint8_t* data, size_t len) {
    size_t off = 0;
    while (off < len && !stop_req_.load()) {
        while (remote_window_ == 0 && !stop_req_.load()) {
            std::vector<uint8_t> pkt;
            if (!recv_packet(pkt)) return false;
            if (pkt.empty()) continue;
            uint8_t m = pkt[0];
            if (m == MSG_CHANNEL_WINDOW_ADJUST) {
                Reader r{pkt.data(), pkt.size(), 1};
                uint32_t ch = 0, add = 0;
                if (r.u32(ch) && r.u32(add)) remote_window_ += add;
            } else if (m == MSG_CHANNEL_DATA) {
                Reader r{pkt.data(), pkt.size(), 1};
                uint32_t ch = 0;
                std::vector<uint8_t> chunk;
                if (r.u32(ch) && r.bytes(chunk)) {
                    chan_rx_buf_.insert(chan_rx_buf_.end(), chunk.begin(), chunk.end());
                    local_window_consumed_ += static_cast<uint32_t>(chunk.size());
                    if (local_window_consumed_ >= kInitialLocalWindow / 2) {
                        std::vector<uint8_t> adj{MSG_CHANNEL_WINDOW_ADJUST};
                        put_u32(adj, remote_chan_);
                        put_u32(adj, local_window_consumed_);
                        local_window_consumed_ = 0;
                        if (!send_packet(adj)) return false;
                    }
                }
            } else if (m == MSG_KEXINIT) {
                if (!perform_kex(&pkt)) return false;
            } else if (m == MSG_CHANNEL_CLOSE || m == MSG_DISCONNECT) {
                return false;
            }
        }
        uint32_t max_chunk = std::min<uint32_t>(remote_max_pkt_, 32768);
        if (max_chunk == 0) max_chunk = 16384;
        uint32_t send_n = static_cast<uint32_t>(
            std::min<size_t>(len - off, std::min<uint32_t>(remote_window_, max_chunk)));
        std::vector<uint8_t> msg{MSG_CHANNEL_DATA};
        msg.reserve(9 + send_n);
        put_u32(msg, remote_chan_);
        put_bytes(msg, data + off, send_n);
        if (!send_packet(msg)) return false;
        remote_window_ -= send_n;
        off += send_n;
    }
    return off == len;
}

bool SftpClient::channel_read_exact(uint8_t* out, size_t len) {
    while (chan_rx_buf_.size() < len && !stop_req_.load()) {
        std::vector<uint8_t> pkt;
        if (!recv_packet(pkt)) return false;
        if (pkt.empty()) continue;
        uint8_t m = pkt[0];
        if (m == MSG_CHANNEL_DATA) {
            Reader r{pkt.data(), pkt.size(), 1};
            uint32_t ch = 0;
            std::vector<uint8_t> chunk;
            if (r.u32(ch) && r.bytes(chunk)) {
                chan_rx_buf_.insert(chan_rx_buf_.end(), chunk.begin(), chunk.end());
                local_window_consumed_ += static_cast<uint32_t>(chunk.size());
                if (local_window_consumed_ >= kInitialLocalWindow / 2) {
                    std::vector<uint8_t> adj{MSG_CHANNEL_WINDOW_ADJUST};
                    put_u32(adj, remote_chan_);
                    put_u32(adj, local_window_consumed_);
                    local_window_consumed_ = 0;
                    if (!send_packet(adj)) return false;
                }
            }
        } else if (m == MSG_CHANNEL_WINDOW_ADJUST) {
            Reader r{pkt.data(), pkt.size(), 1};
            uint32_t ch = 0, add = 0;
            if (r.u32(ch) && r.u32(add)) remote_window_ += add;
        } else if (m == MSG_KEXINIT) {
            if (!perform_kex(&pkt)) return false;
        } else if (m == MSG_GLOBAL_REQUEST) {
            Reader gr{pkt.data(), pkt.size(), 1};
            std::string rname;
            uint8_t want_reply = 0;
            if (gr.str(rname) && gr.u8(want_reply) && want_reply) {
                send_packet({MSG_REQUEST_FAILURE});
            }
        } else if (m == MSG_CHANNEL_EOF || m == MSG_CHANNEL_CLOSE || m == MSG_DISCONNECT) {
            return false;
        }
    }
    if (chan_rx_buf_.size() < len) return false;
    for (size_t i = 0; i < len; ++i) {
        out[i] = chan_rx_buf_.front();
        chan_rx_buf_.pop_front();
    }
    return true;
}

bool SftpClient::send_sftp_packet(uint8_t type, const std::vector<uint8_t>& body) {
    std::vector<uint8_t> frame;
    frame.reserve(5 + body.size());
    put_u32(frame, static_cast<uint32_t>(1 + body.size()));
    frame.push_back(type);
    frame.insert(frame.end(), body.begin(), body.end());
    return channel_write_all(frame.data(), frame.size());
}

bool SftpClient::recv_sftp_packet(uint8_t& out_type, std::vector<uint8_t>& out_body) {
    uint8_t hdr[5]{};
    if (!channel_read_exact(hdr, 5)) return false;
    uint32_t len = (static_cast<uint32_t>(hdr[0]) << 24) |
                   (static_cast<uint32_t>(hdr[1]) << 16) |
                   (static_cast<uint32_t>(hdr[2]) << 8) |
                   static_cast<uint32_t>(hdr[3]);
    if (len < 1 || len > 4 * 1024 * 1024) return false;
    out_type = hdr[4];
    out_body.resize(len - 1);
    if (len > 1) {
        if (!channel_read_exact(out_body.data(), len - 1)) return false;
    }
    return true;
}

bool SftpClient::sftp_init() {
    std::vector<uint8_t> init;
    put_u32(init, 3); // SFTP v3
    if (!send_sftp_packet(SSH_FXP_INIT, init)) return false;
    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body) || t != SSH_FXP_VERSION) return false;
    return true;
}

bool SftpClient::sftp_realpath(const std::string& path, std::string& out_real) {
    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, path);
    if (!send_sftp_packet(SSH_FXP_REALPATH, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t != SSH_FXP_NAME) return false;
    Reader r{body.data(), body.size(), 0};
    uint32_t rrid = 0, cnt = 0;
    if (!r.u32(rrid) || !r.u32(cnt) || cnt < 1) return false;
    if (!r.str(out_real)) return false;
    return true;
}

bool SftpClient::sftp_list_dir_impl(const std::string& path) {
    std::string resolved = path;
    if (resolved.empty()) resolved = ".";
    std::string real_path;
    if (sftp_realpath(resolved, real_path) && !real_path.empty()) {
        resolved = real_path;
    }

    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, resolved);
    if (!send_sftp_packet(SSH_FXP_OPENDIR, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t != SSH_FXP_HANDLE) {
        set_state("已连接", "无法打开目录: " + resolved);
        return true;
    }

    Reader hr{body.data(), body.size(), 0};
    uint32_t rrid = 0;
    std::vector<uint8_t> handle;
    if (!hr.u32(rrid) || !hr.bytes(handle)) return false;

    std::vector<SftpEntry> list;
    while (!stop_req_.load()) {
        uint32_t rd_id = next_req_id_++;
        std::vector<uint8_t> rd;
        put_u32(rd, rd_id);
        put_bytes(rd, handle.data(), handle.size());
        if (!send_sftp_packet(SSH_FXP_READDIR, rd)) return false;

        if (!recv_sftp_packet(t, body)) return false;
        if (t == SSH_FXP_STATUS) {
            break; // EOF or error
        }
        if (t != SSH_FXP_NAME) break;
        Reader nr{body.data(), body.size(), 0};
        uint32_t nrid = 0, cnt = 0;
        if (!nr.u32(nrid) || !nr.u32(cnt)) break;
        for (uint32_t i = 0; i < cnt; ++i) {
            std::string fname, longname;
            SftpAttrs attrs;
            if (!nr.str(fname) || !nr.str(longname) || !parse_attrs(nr, attrs)) break;
            if (fname == "." || fname == "..") continue;
            SftpEntry e;
            e.name = fname;
            if (attrs.has_perm) {
                e.is_dir = ((attrs.perm & 0170000u) == 0040000u);
            } else if (!longname.empty() && longname[0] == 'd') {
                e.is_dir = true;
            }
            e.size = attrs.size;
            e.mtime = attrs.mtime;
            list.push_back(std::move(e));
        }
    }

    // Close dir handle
    uint32_t cl_id = next_req_id_++;
    std::vector<uint8_t> cl;
    put_u32(cl, cl_id);
    put_bytes(cl, handle.data(), handle.size());
    if (send_sftp_packet(SSH_FXP_CLOSE, cl)) {
        recv_sftp_packet(t, body);
    }

    std::sort(list.begin(), list.end(), [](const SftpEntry& a, const SftpEntry& b) {
        if (a.is_dir != b.is_dir) return a.is_dir > b.is_dir;
        return to_lower_ascii(a.name) < to_lower_ascii(b.name);
    });

    {
        std::lock_guard<std::mutex> lk(state_mu_);
        current_path_ = resolved;
        if (home_path_.empty()) home_path_ = resolved;
        entries_ = std::move(list);
        revision_++;
        state_ = "已连接";
        last_error_.clear();
    }
    return true;
}

bool SftpClient::sftp_upload_impl(int local_fd, const std::string& remote_path,
                                  const std::string& display_name, uint64_t total_size) {
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        transfer_op_ = "upload";
        transfer_name_ = display_name;
        transferred_bytes_ = 0;
        total_bytes_ = total_size;
        last_error_.clear();
    }

    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, remote_path);
    put_u32(req, SSH_FXF_WRITE | SSH_FXF_CREAT | SSH_FXF_TRUNC);
    put_u32(req, 0); // empty attrs
    if (!send_sftp_packet(SSH_FXP_OPEN, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t != SSH_FXP_HANDLE) {
        set_state("已连接", "远端创建文件失败（可能无写入权限）");
        return true;
    }
    Reader hr{body.data(), body.size(), 0};
    uint32_t rrid = 0;
    std::vector<uint8_t> handle;
    if (!hr.u32(rrid) || !hr.bytes(handle)) return false;

    std::vector<uint8_t> chunk(kChunkSize);
    uint64_t offset = 0;
    bool ok = true;
    while (!stop_req_.load() && !cancel_req_.load()) {
        ssize_t n = ::read(local_fd, chunk.data(), chunk.size());
        if (n < 0) {
            if (errno == EINTR) continue;
            ok = false;
            set_state("已连接", "读取手机文件失败");
            break;
        }
        if (n == 0) break;

        uint32_t wid = next_req_id_++;
        std::vector<uint8_t> wr;
        wr.reserve(24 + handle.size() + static_cast<size_t>(n));
        put_u32(wr, wid);
        put_bytes(wr, handle.data(), handle.size());
        put_u64(wr, offset);
        put_bytes(wr, chunk.data(), static_cast<size_t>(n));
        if (!send_sftp_packet(SSH_FXP_WRITE, wr)) {
            return false;
        }
        if (!recv_sftp_packet(t, body)) {
            return false;
        }
        if (t == SSH_FXP_STATUS) {
            Reader sr{body.data(), body.size(), 0};
            uint32_t srid = 0, code = 0;
            if (!sr.u32(srid) || !sr.u32(code) || code != SSH_FX_OK) {
                ok = false;
                set_state("已连接", "远端写入失败 (code=" + std::to_string(code) + ")");
                break;
            }
        }
        offset += static_cast<uint64_t>(n);
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            transferred_bytes_ = offset;
            if (total_bytes_ < offset) total_bytes_ = offset;
        }
    }

    uint32_t cid = next_req_id_++;
    std::vector<uint8_t> cl;
    put_u32(cl, cid);
    put_bytes(cl, handle.data(), handle.size());
    if (send_sftp_packet(SSH_FXP_CLOSE, cl)) {
        recv_sftp_packet(t, body);
    }

    if (cancel_req_.load()) {
        set_state("已连接", "已取消上传");
    } else if (ok) {
        std::string cur;
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            cur = current_path_;
        }
        if (!cur.empty()) {
            sftp_list_dir_impl(cur);
        }
    }
    return true;
}

bool SftpClient::sftp_download_impl(const std::string& remote_path, int local_fd,
                                    const std::string& display_name) {
    uint64_t fsize = 0;
    {
        uint32_t sid = next_req_id_++;
        std::vector<uint8_t> sreq;
        put_u32(sreq, sid);
        put_str(sreq, remote_path);
        if (send_sftp_packet(SSH_FXP_STAT, sreq)) {
            uint8_t st = 0;
            std::vector<uint8_t> sbody;
            if (recv_sftp_packet(st, sbody) && st == SSH_FXP_ATTRS) {
                Reader sr{sbody.data(), sbody.size(), 0};
                uint32_t rrid = 0;
                SftpAttrs a;
                if (sr.u32(rrid) && parse_attrs(sr, a)) {
                    fsize = a.size;
                }
            }
        }
    }

    {
        std::lock_guard<std::mutex> lk(state_mu_);
        transfer_op_ = "download";
        transfer_name_ = display_name;
        transferred_bytes_ = 0;
        total_bytes_ = fsize;
        last_error_.clear();
    }

    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, remote_path);
    put_u32(req, SSH_FXF_READ);
    put_u32(req, 0);
    if (!send_sftp_packet(SSH_FXP_OPEN, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t != SSH_FXP_HANDLE) {
        set_state("已连接", "无法读取远端文件");
        return true;
    }
    Reader hr{body.data(), body.size(), 0};
    uint32_t rrid = 0;
    std::vector<uint8_t> handle;
    if (!hr.u32(rrid) || !hr.bytes(handle)) return false;

    uint64_t offset = 0;
    while (!stop_req_.load() && !cancel_req_.load()) {
        uint32_t rdid = next_req_id_++;
        std::vector<uint8_t> rd;
        put_u32(rd, rdid);
        put_bytes(rd, handle.data(), handle.size());
        put_u64(rd, offset);
        put_u32(rd, kChunkSize);
        if (!send_sftp_packet(SSH_FXP_READ, rd)) return false;

        if (!recv_sftp_packet(t, body)) return false;
        if (t == SSH_FXP_STATUS) {
            Reader sr{body.data(), body.size(), 0};
            uint32_t srid = 0, code = 0;
            if (sr.u32(srid) && sr.u32(code) && code != SSH_FX_EOF && code != SSH_FX_OK) {
                set_state("已连接", "远端读取失败 (code=" + std::to_string(code) + ")");
            }
            break;
        }
        if (t != SSH_FXP_DATA) break;

        Reader dr{body.data(), body.size(), 0};
        uint32_t drid = 0;
        std::vector<uint8_t> data;
        if (!dr.u32(drid) || !dr.bytes(data)) break;
        if (data.empty()) break;

        size_t written = 0;
        while (written < data.size()) {
            ssize_t w = ::write(local_fd, data.data() + written, data.size() - written);
            if (w < 0) {
                if (errno == EINTR) continue;
                set_state("已连接", "写入手机文件失败");
                written = 0;
                break;
            }
            written += static_cast<size_t>(w);
        }
        if (written < data.size()) break;

        offset += data.size();
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            transferred_bytes_ = offset;
            if (total_bytes_ < offset) total_bytes_ = offset;
        }
    }

    uint32_t cid = next_req_id_++;
    std::vector<uint8_t> cl;
    put_u32(cl, cid);
    put_bytes(cl, handle.data(), handle.size());
    if (send_sftp_packet(SSH_FXP_CLOSE, cl)) {
        recv_sftp_packet(t, body);
    }

    if (cancel_req_.load()) {
        set_state("已连接", "已取消下载");
    }
    return true;
}

bool SftpClient::sftp_mkdir_impl(const std::string& remote_path) {
    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, remote_path);
    put_u32(req, 0);
    if (!send_sftp_packet(SSH_FXP_MKDIR, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t == SSH_FXP_STATUS) {
        Reader sr{body.data(), body.size(), 0};
        uint32_t srid = 0, code = 0;
        if (sr.u32(srid) && sr.u32(code) && code != SSH_FX_OK) {
            set_state("已连接", "新建文件夹失败 (code=" + std::to_string(code) + ")");
            return true;
        }
    }
    std::string cur;
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        cur = current_path_;
    }
    if (!cur.empty()) sftp_list_dir_impl(cur);
    return true;
}

bool SftpClient::sftp_remove_impl(const std::string& remote_path, bool is_dir) {
    uint32_t rid = next_req_id_++;
    std::vector<uint8_t> req;
    put_u32(req, rid);
    put_str(req, remote_path);
    if (!send_sftp_packet(is_dir ? SSH_FXP_RMDIR : SSH_FXP_REMOVE, req)) return false;

    uint8_t t = 0;
    std::vector<uint8_t> body;
    if (!recv_sftp_packet(t, body)) return false;
    if (t == SSH_FXP_STATUS) {
        Reader sr{body.data(), body.size(), 0};
        uint32_t srid = 0, code = 0;
        if (sr.u32(srid) && sr.u32(code) && code != SSH_FX_OK) {
            set_state("已连接", is_dir ? "删除目录失败（需为空目录）" : "删除文件失败");
            return true;
        }
    }
    std::string cur;
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        cur = current_path_;
    }
    if (!cur.empty()) sftp_list_dir_impl(cur);
    return true;
}

void SftpClient::worker_loop() {
    if (!connect_tcp(host_, port_) ||
        !exchange_banners() ||
        !perform_kex() ||
        !perform_auth() ||
        !open_sftp_subsystem() ||
        !sftp_init()) {
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            busy_ = false;
            if (last_error_.empty()) last_error_ = "SFTP 连接失败";
        }
        running_.store(false);
        clear_sensitive();
        return;
    }

    clear_sensitive();
    connected_.store(true);
    if (!sftp_list_dir_impl(".")) {
        connected_.store(false);
        running_.store(false);
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            busy_ = false;
            last_error_ = "读取主目录失败";
        }
        return;
    }

    {
        std::lock_guard<std::mutex> lk(state_mu_);
        busy_ = false;
    }

    while (!stop_req_.load()) {
        Task task;
        {
            std::unique_lock<std::mutex> lk(task_mu_);
            task_cv_.wait(lk, [this]() {
                return stop_req_.load() || !task_queue_.empty();
            });
            if (stop_req_.load()) break;
            task = std::move(task_queue_.front());
            task_queue_.pop_front();
        }

        {
            std::lock_guard<std::mutex> lk(state_mu_);
            busy_ = true;
        }

        bool alive = true;
        switch (task.kind) {
            case Task::Kind::kListDir:
                alive = sftp_list_dir_impl(task.path);
                break;
            case Task::Kind::kUpload:
                alive = sftp_upload_impl(task.fd, task.path, task.name, task.size);
                if (task.fd >= 0) ::close(task.fd);
                break;
            case Task::Kind::kDownload:
                alive = sftp_download_impl(task.path, task.fd, task.name);
                if (task.fd >= 0) ::close(task.fd);
                break;
            case Task::Kind::kMkdir:
                alive = sftp_mkdir_impl(task.path);
                break;
            case Task::Kind::kRemove:
                alive = sftp_remove_impl(task.path, task.is_dir);
                break;
        }

        {
            std::lock_guard<std::mutex> lk(state_mu_);
            busy_ = false;
            transfer_op_.clear();
            transfer_name_.clear();
            if (!alive && !stop_req_.load()) {
                state_ = "已断开";
                if (last_error_.empty()) last_error_ = "SFTP 连接已断开";
            }
        }
        if (!alive) break;
    }

    connected_.store(false);
    running_.store(false);
    int s = sock_.exchange(-1);
    if (s >= 0) {
        ::shutdown(s, SHUT_RDWR);
        ::close(s);
    }
}

} // namespace macshare
