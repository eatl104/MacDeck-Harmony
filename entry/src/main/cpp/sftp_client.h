#pragma once

#include "crypto_primitives.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <deque>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace macshare {

struct SftpEntry {
    std::string name;
    bool is_dir = false;
    uint64_t size = 0;
    uint32_t mtime = 0;
};

struct SftpStatus {
    bool running = false;
    bool connected = false;
    bool busy = false;
    std::string state = "Idle";
    std::string last_error;
    std::string current_path;
    std::string home_path;
    std::string transfer_op;   // "", "upload", "download"
    std::string transfer_name;
    uint64_t transferred_bytes = 0;
    uint64_t total_bytes = 0;
    uint32_t revision = 0;
    std::vector<SftpEntry> entries;
};

class SftpClient {
public:
    SftpClient();
    ~SftpClient();

    bool connect(const std::string& host, int port,
                 const std::string& username, const std::string& password);
    void disconnect();

    bool list_dir(const std::string& path);
    bool upload_fd(int local_fd, const std::string& remote_path,
                   const std::string& display_name, uint64_t total_size);
    bool download_fd(const std::string& remote_path, int local_fd,
                     const std::string& display_name);
    bool mkdir(const std::string& remote_path);
    bool remove_entry(const std::string& remote_path, bool is_dir);
    void cancel_transfer();

    SftpStatus status() const;

private:
    struct Task {
        enum class Kind {
            kListDir,
            kUpload,
            kDownload,
            kMkdir,
            kRemove
        };
        Kind kind = Kind::kListDir;
        std::string path;
        std::string name;
        int fd = -1;
        uint64_t size = 0;
        bool is_dir = false;
    };

    void worker_loop();
    void set_state(const std::string& st, const std::string& err = "");
    void clear_sensitive();

    // Raw TCP & SSH-2.0 transport
    bool connect_tcp(const std::string& host, int port);
    bool send_all(const uint8_t* data, size_t len);
    bool recv_all(uint8_t* data, size_t len);
    bool send_packet(const std::vector<uint8_t>& payload);
    bool recv_packet(std::vector<uint8_t>& payload);
    bool exchange_banners();
    bool perform_kex(const std::vector<uint8_t>* pre_received_server_kex = nullptr);
    bool perform_auth();
    bool open_sftp_subsystem();
    std::vector<uint8_t> derive_key(const std::vector<uint8_t>& shared_k_mpint,
                                    const uint8_t hash_h[32],
                                    char letter, size_t needed_len);

    // SSH channel I/O for SFTP packets
    bool channel_write_all(const uint8_t* data, size_t len);
    bool channel_read_exact(uint8_t* out, size_t len);

    // SFTP v3 framing
    bool send_sftp_packet(uint8_t type, const std::vector<uint8_t>& body);
    bool recv_sftp_packet(uint8_t& out_type, std::vector<uint8_t>& out_body);
    bool sftp_init();
    bool sftp_realpath(const std::string& path, std::string& out_real);
    bool sftp_list_dir_impl(const std::string& path);
    bool sftp_upload_impl(int local_fd, const std::string& remote_path,
                          const std::string& display_name, uint64_t total_size);
    bool sftp_download_impl(const std::string& remote_path, int local_fd,
                            const std::string& display_name);
    bool sftp_mkdir_impl(const std::string& remote_path);
    bool sftp_remove_impl(const std::string& remote_path, bool is_dir);

    std::string host_;
    int port_ = 22;
    std::string username_;
    std::string password_;

    std::atomic<int> sock_{-1};
    std::atomic<bool> stop_req_{false};
    std::atomic<bool> cancel_req_{false};
    std::atomic<bool> running_{false};
    std::atomic<bool> connected_{false};
    std::thread worker_;

    std::string client_banner_ = "SSH-2.0-MacDeck_SFTP_1.0";
    std::string server_banner_;
    std::vector<uint8_t> session_id_;

    bool enc_c2s_ = false;
    bool enc_s2c_ = false;
    AesKey c2s_aes_;
    AesKey s2c_aes_;
    uint8_t c2s_iv_[16]{};
    uint8_t s2c_iv_[16]{};
    uint8_t c2s_mac_key_[32]{};
    uint8_t s2c_mac_key_[32]{};
    uint32_t tx_seq_ = 0;
    uint32_t rx_seq_ = 0;

    uint32_t local_chan_ = 0;
    uint32_t remote_chan_ = 0;
    uint32_t remote_window_ = 0;
    uint32_t remote_max_pkt_ = 32768;
    uint32_t local_window_consumed_ = 0;
    std::deque<uint8_t> chan_rx_buf_;
    uint32_t next_req_id_ = 1;

    std::mutex task_mu_;
    std::condition_variable task_cv_;
    std::deque<Task> task_queue_;

    mutable std::mutex state_mu_;
    bool busy_ = false;
    std::string state_ = "Idle";
    std::string last_error_;
    std::string current_path_;
    std::string home_path_;
    std::string transfer_op_;
    std::string transfer_name_;
    uint64_t transferred_bytes_ = 0;
    uint64_t total_bytes_ = 0;
    uint32_t revision_ = 0;
    std::vector<SftpEntry> entries_;
};

} // namespace macshare
