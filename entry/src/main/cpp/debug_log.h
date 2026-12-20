#pragma once

#include <arpa/inet.h>
#include <chrono>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <deque>
#include <mutex>
#include <netinet/in.h>
#include <string>
#include <sys/socket.h>
#include <unistd.h>

#ifdef __OHOS__
#include <hilog/log.h>
#endif

namespace macshare {

class DiagLogger {
public:
    static DiagLogger& instance() {
        static DiagLogger inst;
        return inst;
    }

    void set_udp_target(const std::string& host, uint16_t port = 15909) {
        std::lock_guard<std::mutex> lk(mu_);
        if (udp_fd_ >= 0) {
            ::close(udp_fd_);
            udp_fd_ = -1;
        }
        has_target_ = false;
        if (host.empty()) return;
        std::memset(&target_addr_, 0, sizeof(target_addr_));
        target_addr_.sin_family = AF_INET;
        target_addr_.sin_port = htons(port);
        if (::inet_pton(AF_INET, host.c_str(), &target_addr_.sin_addr) == 1) {
            udp_fd_ = ::socket(AF_INET, SOCK_DGRAM, 0);
            if (udp_fd_ >= 0) {
                has_target_ = true;
            }
        }
    }

    void logf(const char* tag, const char* fmt, ...) {
        char body[768];
        va_list ap;
        va_start(ap, fmt);
        std::vsnprintf(body, sizeof(body), fmt, ap);
        va_end(ap);

#ifdef __OHOS__
        OH_LOG_Print(LOG_APP, LOG_INFO, 0xFF00, tag, "%{public}s", body);
#endif

        auto now_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now().time_since_epoch()).count() % 1000000;
        char line[900];
        int n = std::snprintf(line, sizeof(line), "[%06lld][%s] %s",
                              static_cast<long long>(now_ms), tag, body);
        if (n <= 0) return;

        std::lock_guard<std::mutex> lk(mu_);
        lines_.emplace_back(line, static_cast<size_t>(n));
        if (lines_.size() > 160) lines_.pop_front();
        if (has_target_ && udp_fd_ >= 0) {
            ::sendto(udp_fd_, line, static_cast<size_t>(n), MSG_DONTWAIT,
                     reinterpret_cast<const struct sockaddr*>(&target_addr_), sizeof(target_addr_));
        }
    }

    std::string dump_recent(size_t max_lines = 80) const {
        std::lock_guard<std::mutex> lk(mu_);
        std::string out;
        size_t start = lines_.size() > max_lines ? (lines_.size() - max_lines) : 0;
        for (size_t i = start; i < lines_.size(); ++i) {
            out += lines_[i];
            out += '\n';
        }
        return out;
    }

    void clear() {
        std::lock_guard<std::mutex> lk(mu_);
        lines_.clear();
    }

private:
    DiagLogger() = default;
    ~DiagLogger() {
        if (udp_fd_ >= 0) ::close(udp_fd_);
    }

    mutable std::mutex mu_;
    std::deque<std::string> lines_;
    int udp_fd_ = -1;
    bool has_target_ = false;
    struct sockaddr_in target_addr_{};
};

} // namespace macshare

#define DIAG_LOG(tag, ...) ::macshare::DiagLogger::instance().logf(tag, __VA_ARGS__)
