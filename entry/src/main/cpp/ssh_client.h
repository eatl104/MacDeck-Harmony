#pragma once

#include "crypto_primitives.h"

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace macshare {

struct SshStatus {
    bool running = false;
    bool connected = false;
    std::string state = "Idle";
    std::string last_error;
    std::string host_fingerprint;
};

class SshClient {
public:
    SshClient();
    ~SshClient();

    bool start(const std::string& host, int port,
               const std::string& username, const std::string& password,
               int cols = 80, int rows = 24,
               const std::string& expected_fingerprint = "");
    void stop();

    bool send_data(const std::string& data);
    bool resize(int cols, int rows);
    std::string drain_output();
    SshStatus status() const;

private:
    void worker_loop();
    void set_state(const std::string& st, const std::string& err = "");
    void append_output(const char* data, size_t len);

    // Raw TCP helpers
    bool connect_tcp(const std::string& host, int port);
    bool send_all(const uint8_t* data, size_t len);
    bool recv_all(uint8_t* data, size_t len);

    // SSH binary packet layer (RFC 4253)
    bool send_packet(const std::vector<uint8_t>& payload);
    bool recv_packet(std::vector<uint8_t>& payload);

    // Handshake & Auth
    bool exchange_banners();
    bool perform_kex(const std::vector<uint8_t>* pre_received_server_kex = nullptr);
    bool perform_auth();
    bool open_shell();
    void clear_sensitive();

    std::vector<uint8_t> derive_key(const std::vector<uint8_t>& shared_k_mpint,
                                    const uint8_t hash_h[32],
                                    char letter, size_t needed_len);

    // Config
    std::string host_;
    int port_ = 22;
    std::string username_;
    std::string password_;
    std::string expected_fingerprint_;
    int init_cols_ = 80;
    int init_rows_ = 24;

    // Socket & thread
    std::atomic<int> sock_{-1};
    std::atomic<bool> stop_req_{false};
    std::atomic<bool> running_{false};
    std::atomic<bool> connected_{false};
    std::thread worker_;

    // Banners & session
    std::string client_banner_ = "SSH-2.0-MacScreenShare420_1.0";
    std::string server_banner_;
    std::vector<uint8_t> session_id_;

    // Transport crypto state (c2s guarded by tx_mu_, s2c used only on worker thread)
    std::mutex tx_mu_;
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

    // Channel state
    uint32_t local_chan_ = 0;
    uint32_t remote_chan_ = 0;
    std::mutex win_mu_;
    std::condition_variable win_cv_;
    uint32_t remote_window_ = 0;
    uint32_t remote_max_pkt_ = 32768;
    uint32_t local_window_consumed_ = 0;

    // Output & status
    mutable std::mutex state_mu_;
    std::string state_ = "Idle";
    std::string last_error_;
    std::string host_fingerprint_;

    std::mutex rx_mu_;
    std::string rx_output_;
};

} // namespace macshare
