#include "rdp_client.h"
#include "debug_log.h"

#include <freerdp/freerdp.h>
#include <freerdp/addin.h>
#include <freerdp/client/channels.h>
#include <freerdp/client/cmdline.h>
#include <freerdp/gdi/gdi.h>
#include <freerdp/input.h>
#include <freerdp/settings.h>
#include <freerdp/locale/keyboard.h>
#include <winpr/handle.h>
#include <winpr/ssl.h>
#include <winpr/synch.h>
#include <winpr/wlog.h>
#include <sys/stat.h>
#include <sys/statvfs.h>
#include <unistd.h>
#include <openssl/core.h>
#include <openssl/provider.h>

extern "C" int ossl_legacy_provider_init(const OSSL_CORE_HANDLE* handle,
                                         const OSSL_DISPATCH* in,
                                         const OSSL_DISPATCH** out,
                                         void** provctx);
extern "C" BOOL rdpdr_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX pEntryPoints, PVOID pInitHandle);
extern "C" BOOL rdpsnd_VirtualChannelEntryEx(PCHANNEL_ENTRY_POINTS_EX pEntryPoints, PVOID pInitHandle);

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <pthread.h>
#include <sys/mman.h>
#include <unistd.h>
#include <vector>

#ifdef __OHOS__
#include <native_buffer/native_buffer.h>
#include <native_window/buffer_handle.h>
// OpenHarmony musl intentionally omits pthread_cancel (referenced by WinPR TerminateThread)
extern "C" __attribute__((weak)) int pthread_cancel(pthread_t) {
    return ENOSYS;
}
#endif

#define LOGI(...) DIAG_LOG("MacShareRDP", __VA_ARGS__)

namespace macshare {

namespace {

struct MyRdpContext {
    rdpContext context;
    RdpClient* self = nullptr;
};

struct RdpScancode {
    uint16_t code;
    bool extended;
};

void secure_zero_str(std::string& s) {
    if (!s.empty()) {
        volatile char* p = &s[0];
        for (size_t i = 0; i < s.size(); ++i) p[i] = 0;
        s.clear();
    }
}

// Map X11 keysym (from virtual keyboard) to Windows RDP PS/2 Set-1 scancode
RdpScancode keysym_to_rdp_scancode(uint32_t ks) {
    switch (ks) {
        case 0xFF1B: return {0x01, false}; // Esc
        case 0xFF08: return {0x0E, false}; // BackSpace
        case 0xFF09: return {0x0F, false}; // Tab
        case 0xFF0D: return {0x1C, false}; // Return
        case 0xFFE3: return {0x1D, false}; // Left Ctrl
        case 0xFFE4: return {0x1D, true};  // Right Ctrl
        case 0xFFE1: return {0x2A, false}; // Left Shift
        case 0xFFE2: return {0x36, false}; // Right Shift
        case 0xFFE7: case 0xFFE9: return {0x38, false}; // Left Alt / Option
        case 0xFFEA: return {0x38, true};  // Right Alt
        case 0xFFEB: return {0x5B, true};  // Left Win / Command
        case 0xFFEC: return {0x5C, true};  // Right Win
        case 0x0020: return {0x39, false}; // Space
        case 0xFF50: return {0x47, true};  // Home
        case 0xFF52: return {0x48, true};  // Up
        case 0xFF55: return {0x49, true};  // PageUp
        case 0xFF51: return {0x4B, true};  // Left
        case 0xFF53: return {0x4D, true};  // Right
        case 0xFF57: return {0x4F, true};  // End
        case 0xFF54: return {0x50, true};  // Down
        case 0xFF56: return {0x51, true};  // PageDown
        case 0xFF63: return {0x52, true};  // Insert
        case 0xFFFF: return {0x53, true};  // Delete
        case 0xFFBE: return {0x3B, false}; // F1
        case 0xFFBF: return {0x3C, false}; // F2
        case 0xFFC0: return {0x3D, false}; // F3
        case 0xFFC1: return {0x3E, false}; // F4
        case 0xFFC2: return {0x3F, false}; // F5
        case 0xFFC3: return {0x40, false}; // F6
        case 0xFFC4: return {0x41, false}; // F7
        case 0xFFC5: return {0x42, false}; // F8
        case 0xFFC6: return {0x43, false}; // F9
        case 0xFFC7: return {0x44, false}; // F10
        case 0xFFC8: return {0x57, false}; // F11
        case 0xFFC9: return {0x58, false}; // F12
        // Digits & symbols
        case '1': case '!': return {0x02, false};
        case '2': case '@': return {0x03, false};
        case '3': case '#': return {0x04, false};
        case '4': case '$': return {0x05, false};
        case '5': case '%': return {0x06, false};
        case '6': case '^': return {0x07, false};
        case '7': case '&': return {0x08, false};
        case '8': case '*': return {0x09, false};
        case '9': case '(': return {0x0A, false};
        case '0': case ')': return {0x0B, false};
        case '-': case '_': return {0x0C, false};
        case '=': case '+': return {0x0D, false};
        case '[': case '{': return {0x1A, false};
        case ']': case '}': return {0x1B, false};
        case ';': case ':': return {0x27, false};
        case '\'': case '"': return {0x28, false};
        case '`': case '~': return {0x29, false};
        case '\\': case '|': return {0x2B, false};
        case ',': case '<': return {0x33, false};
        case '.': case '>': return {0x34, false};
        case '/': case '?': return {0x35, false};
        // Letters
        case 'q': case 'Q': return {0x10, false};
        case 'w': case 'W': return {0x11, false};
        case 'e': case 'E': return {0x12, false};
        case 'r': case 'R': return {0x13, false};
        case 't': case 'T': return {0x14, false};
        case 'y': case 'Y': return {0x15, false};
        case 'u': case 'U': return {0x16, false};
        case 'i': case 'I': return {0x17, false};
        case 'o': case 'O': return {0x18, false};
        case 'p': case 'P': return {0x19, false};
        case 'a': case 'A': return {0x1E, false};
        case 's': case 'S': return {0x1F, false};
        case 'd': case 'D': return {0x20, false};
        case 'f': case 'F': return {0x21, false};
        case 'g': case 'G': return {0x22, false};
        case 'h': case 'H': return {0x23, false};
        case 'j': case 'J': return {0x24, false};
        case 'k': case 'K': return {0x25, false};
        case 'l': case 'L': return {0x26, false};
        case 'z': case 'Z': return {0x2C, false};
        case 'x': case 'X': return {0x2D, false};
        case 'c': case 'C': return {0x2E, false};
        case 'v': case 'V': return {0x2F, false};
        case 'b': case 'B': return {0x30, false};
        case 'n': case 'N': return {0x31, false};
        case 'm': case 'M': return {0x32, false};
        default: return {0, false};
    }
}

BOOL cb_pre_connect(freerdp* instance) {
    rdpSettings* s = instance->settings;
    s->ColorDepth = 32;
    s->SoftwareGdi = TRUE;
    s->FastPathOutput = TRUE;
    s->FastPathInput = TRUE;
    s->UnicodeInput = TRUE;
    s->CompressionEnabled = TRUE;
    s->RemoteFxCodec = TRUE;
    s->NSCodec = TRUE;
    s->FrameMarkerCommandEnabled = TRUE;

    // Enable RDP Drive Redirection (\\tsclient\MacDeck) for zero-SSH Windows file transfer
    freerdp_register_addin_provider(freerdp_channels_load_static_addin_entry, 0);
    s->DeviceRedirection = TRUE;
    s->RedirectDrives = FALSE;
#ifdef __OHOS__
    std::string share_dir = "/data/storage/el2/base/haps/entry/files/rdp_share";
    auto* my = reinterpret_cast<MyRdpContext*>(instance->context);
    if (my && my->self && !my->self->share_dir().empty()) {
        share_dir = my->self->share_dir();
    }
    ::mkdir(share_dir.c_str(), 0777);
    ::chmod(share_dir.c_str(), 0777);
    struct statvfs sv{};
    int sv_ret = ::statvfs(share_dir.c_str(), &sv);
    int w_ok = ::access(share_dir.c_str(), R_OK | W_OK);
    char* drive_args[3] = {
        const_cast<char*>("drive"),
        const_cast<char*>("MacDeck"),
        const_cast<char*>(share_dir.c_str())
    };
    BOOL add_ok = freerdp_client_add_device_channel(s, 3, drive_args);
    int load_rc = freerdp_channels_client_load_ex(instance->context->channels, instance->settings,
                                                  rdpdr_VirtualChannelEntryEx, instance->settings);
    // Windows RDP Server requires rdpsnd static channel to be present for rdpdr drive redirection to finish handshake
    char* snd_params[2] = {
        const_cast<char*>("rdpsnd"),
        const_cast<char*>("sys:fake")
    };
    freerdp_client_add_static_channel(s, 2, snd_params);
    ADDIN_ARGV* snd_args = freerdp_static_channel_collection_find(s, "rdpsnd");
    int snd_rc = snd_args ? freerdp_channels_client_load_ex(instance->context->channels, instance->settings,
                                                            rdpsnd_VirtualChannelEntryEx, snd_args) : -1;
    LOGI("rdpdr init: dir=%s add_ok=%d load_rc=%d snd_rc=%d w_ok=%d sv_ret=%d bavail=%llu frsize=%lu",
         share_dir.c_str(), add_ok ? 1 : 0, load_rc, snd_rc, w_ok, sv_ret,
         static_cast<unsigned long long>(sv.f_bavail),
         static_cast<unsigned long>(sv.f_frsize));
#endif
    return TRUE;
}

BOOL cb_end_paint(rdpContext* context) {
    if (!context || !context->gdi || !context->gdi->primary) return TRUE;
    rdpGdi* gdi = context->gdi;
    HGDI_RGN invalid = gdi->primary->hdc->hwnd->invalid;
    if (invalid && invalid->null) return TRUE;

    auto* my = reinterpret_cast<MyRdpContext*>(context);
    if (my->self && gdi->primary_buffer) {
        my->self->on_end_paint(
            gdi->primary_buffer,
            static_cast<uint32_t>(gdi->width),
            static_cast<uint32_t>(gdi->height),
            static_cast<uint32_t>(gdi->stride)
        );
    }
    return TRUE;
}

BOOL cb_desktop_resize(rdpContext* context) {
    if (!context || !context->gdi || !context->settings) return TRUE;
    rdpGdi* gdi = context->gdi;
    uint32_t w = context->settings->DesktopWidth;
    uint32_t h = context->settings->DesktopHeight;
    if (gdi_resize(gdi, w, h)) {
        auto* my = reinterpret_cast<MyRdpContext*>(context);
        if (my->self) my->self->on_desktop_resize(w, h);
    }
    return TRUE;
}

BOOL cb_post_connect(freerdp* instance) {
    if (!gdi_init(instance, PIXEL_FORMAT_RGBA32)) {
        LOGI("gdi_init failed");
        return FALSE;
    }
    instance->update->EndPaint = cb_end_paint;
    instance->update->DesktopResize = cb_desktop_resize;
    auto* my = reinterpret_cast<MyRdpContext*>(instance->context);
    if (my && my->self && instance->context && instance->context->gdi) {
        my->self->on_desktop_resize(
            static_cast<uint32_t>(instance->context->gdi->width),
            static_cast<uint32_t>(instance->context->gdi->height)
        );
    }
    return TRUE;
}

void cb_post_disconnect(freerdp* instance) {
    if (instance && instance->context && instance->context->gdi) {
        gdi_free(instance);
    }
}

DWORD cb_verify_cert_ex(freerdp* instance, const char* /*host*/, UINT16 /*port*/,
                        const char* /*common_name*/, const char* /*subject*/,
                        const char* /*issuer*/, const char* fingerprint, DWORD /*flags*/) {
    auto* my = instance && instance->context ? reinterpret_cast<MyRdpContext*>(instance->context) : nullptr;
    if (my && my->self) {
        return my->self->on_verify_certificate(fingerprint) ? 1 : 0;
    }
    return 1;
}

DWORD cb_verify_changed_cert_ex(freerdp* instance, const char* /*host*/, UINT16 /*port*/,
                                const char* /*common_name*/, const char* /*subject*/,
                                const char* /*issuer*/, const char* new_fp,
                                const char* /*old_subject*/, const char* /*old_issuer*/,
                                const char* /*old_fp*/, DWORD /*flags*/) {
    auto* my = instance && instance->context ? reinterpret_cast<MyRdpContext*>(instance->context) : nullptr;
    if (my && my->self) {
        return my->self->on_verify_certificate(new_fp) ? 1 : 0;
    }
    return 1;
}

BOOL cb_authenticate(freerdp* /*instance*/, char** /*username*/, char** /*password*/, char** /*domain*/) {
    return TRUE;
}

std::vector<uint16_t> utf8_to_utf16(const std::string& s) {
    std::vector<uint16_t> out;
    size_t i = 0;
    while (i < s.size()) {
        uint8_t c = static_cast<uint8_t>(s[i]);
        uint32_t cp = 0;
        if (c < 0x80) {
            cp = c;
            i += 1;
        } else if ((c & 0xE0) == 0xC0 && i + 1 < s.size()) {
            cp = ((c & 0x1F) << 6) | (static_cast<uint8_t>(s[i + 1]) & 0x3F);
            i += 2;
        } else if ((c & 0xF0) == 0xE0 && i + 2 < s.size()) {
            cp = ((c & 0x0F) << 12) |
                 ((static_cast<uint8_t>(s[i + 1]) & 0x3F) << 6) |
                 (static_cast<uint8_t>(s[i + 2]) & 0x3F);
            i += 3;
        } else if ((c & 0xF8) == 0xF0 && i + 3 < s.size()) {
            cp = ((c & 0x07) << 18) |
                 ((static_cast<uint8_t>(s[i + 1]) & 0x3F) << 12) |
                 ((static_cast<uint8_t>(s[i + 2]) & 0x3F) << 6) |
                 (static_cast<uint8_t>(s[i + 3]) & 0x3F);
            i += 4;
        } else {
            i += 1;
            continue;
        }
        if (cp <= 0xFFFF) {
            out.push_back(static_cast<uint16_t>(cp));
        } else if (cp <= 0x10FFFF) {
            cp -= 0x10000;
            out.push_back(static_cast<uint16_t>(0xD800 + (cp >> 10)));
            out.push_back(static_cast<uint16_t>(0xDC00 + (cp & 0x3FF)));
        }
    }
    return out;
}

std::mutex g_wlog_mu;
std::string g_last_wlog_err;

BOOL cb_wlog_message(const wLogMessage* msg) {
    if (!msg || !msg->TextString) return TRUE;
#ifdef __OHOS__
    OH_LOG_Print(LOG_APP, LOG_ERROR, 0x0000, "MacShareRDP",
                 "[WLog %u] %{public}s", msg->Level, msg->TextString);
#endif
    if (msg->Level >= WLOG_WARN) {
        DIAG_LOG("MacShareRDP", "[WLog %u] %s", msg->Level, msg->TextString);
    }
    if (msg->Level >= WLOG_ERROR) {
        std::lock_guard<std::mutex> lk(g_wlog_mu);
        g_last_wlog_err = msg->TextString;
    }
    return TRUE;
}

void init_freerdp_logging_and_ssl(int& def_ok, int& leg_ok) {
    // OpenSSL 3.0.15 static build: explicitly register built-in legacy provider for MD4 (NTLMv2)
    OSSL_PROVIDER_add_builtin(nullptr, "legacy", ossl_legacy_provider_init);
    OSSL_PROVIDER* def_p = OSSL_PROVIDER_load(nullptr, "default");
    OSSL_PROVIDER* leg_p = OSSL_PROVIDER_load(nullptr, "legacy");
    def_ok = def_p ? 1 : 0;
    leg_ok = leg_p ? 1 : 0;
    winpr_InitializeSSL(WINPR_SSL_INIT_DEFAULT);

    wLog* root = WLog_GetRoot();
    if (root) {
        WLog_SetLogLevel(root, WLOG_INFO);
        WLog_SetLogAppenderType(root, WLOG_APPENDER_CALLBACK);
        wLogAppender* app = WLog_GetLogAppender(root);
        if (app) {
            static wLogCallbacks cbs{};
            cbs.message = cb_wlog_message;
            WLog_ConfigureAppender(app, "callbacks", &cbs);
        }
    }
}

} // namespace

RdpClient::RdpClient() {
    input_event_ = CreateEvent(nullptr, TRUE, FALSE, nullptr);
}

RdpClient::~RdpClient() {
    stop();
    if (input_event_) {
        CloseHandle(input_event_);
        input_event_ = nullptr;
    }
}

#ifdef __OHOS__
void RdpClient::set_native_window(OHNativeWindow* window) {
    std::lock_guard<std::mutex> lk(win_mu_);
    window_ = window;
    configured_w_ = 0;
    configured_h_ = 0;
    cached_src_w_ = 0;
    cached_dst_w_ = 0;
    cached_x_map_.clear();
}
#endif

void RdpClient::set_state(const std::string& st, const std::string& err) {
    std::lock_guard<std::mutex> lk(state_mu_);
    state_ = st;
    if (!err.empty()) last_error_ = err;
}

void RdpClient::clear_sensitive() {
    secure_zero_str(cfg_.password);
}

RdpSessionStats RdpClient::stats() const {
    RdpSessionStats st;
    st.running = running_.load();
    st.canvas_w = width_.load();
    st.canvas_h = height_.load();
    st.video_frames = frames_.load();
    std::lock_guard<std::mutex> lk(state_mu_);
    st.state = state_;
    st.last_error = last_error_;
    st.cert_fingerprint = cert_fingerprint_;
    return st;
}

bool RdpClient::on_verify_certificate(const char* fingerprint) {
    std::string fp = fingerprint ? std::string(fingerprint) : "";
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        if (!fp.empty()) cert_fingerprint_ = fp;
    }
    if (!cfg_.expected_fingerprint.empty() && !fp.empty() && cfg_.expected_fingerprint != fp) {
        set_state("CertMismatch", "Windows RDP 证书指纹已变更，可能存在安全风险（可在编辑主机中重置指纹）");
        return false;
    }
    return true;
}

bool RdpClient::start(const RdpConnectConfig& cfg) {
    stop();
    cfg_ = cfg;
    if (cfg_.port <= 0 || cfg_.port > 65535) cfg_.port = 3389;
    // Align width/height to multiple of 4 (RDP requirement)
    cfg_.width = std::max<uint32_t>(640, (cfg_.width + 2u) & ~3u);
    cfg_.height = std::max<uint32_t>(480, (cfg_.height + 2u) & ~3u);

    width_.store(cfg_.width);
    height_.store(cfg_.height);
    frames_.store(0);
    last_buttons_ = 0;

    {
        std::lock_guard<std::mutex> lk(input_mu_);
        input_queue_.clear();
        if (input_event_) ResetEvent(input_event_);
    }
    {
        std::lock_guard<std::mutex> lk(state_mu_);
        state_ = "Connecting RDP";
        last_error_.clear();
        cert_fingerprint_.clear();
    }

    stop_req_.store(false);
    connected_.store(false);
    running_.store(true);
    worker_ = std::thread(&RdpClient::worker_loop, this);
    return true;
}

void RdpClient::stop() {
    stop_req_.store(true);
    if (input_event_) SetEvent(input_event_);
    {
        std::lock_guard<std::mutex> lk(inst_mu_);
        if (instance_) {
            freerdp_abort_connect(instance_);
        }
    }
    if (worker_.joinable()) {
        worker_.join();
    }
    {
        std::lock_guard<std::mutex> lk(input_mu_);
        input_queue_.clear();
        if (input_event_) ResetEvent(input_event_);
    }
    connected_.store(false);
    running_.store(false);
    clear_sensitive();
}

void RdpClient::on_desktop_resize(uint32_t w, uint32_t h) {
    width_.store(w);
    height_.store(h);
}

void RdpClient::on_end_paint(const uint8_t* rgba, uint32_t w, uint32_t h, uint32_t stride) {
    if (!rgba || w == 0 || h == 0) return;
    frames_.fetch_add(1);
#ifdef __OHOS__
    std::lock_guard<std::mutex> lk(win_mu_);
    if (!window_) return;

    if (configured_w_ != w || configured_h_ != h) {
        OH_NativeWindow_NativeWindowHandleOpt(window_, SET_BUFFER_GEOMETRY,
                                              static_cast<int>(w), static_cast<int>(h));
        OH_NativeWindow_NativeWindowHandleOpt(window_, SET_FORMAT,
                                              NATIVEBUFFER_PIXEL_FMT_RGBA_8888);
        configured_w_ = w;
        configured_h_ = h;
    }

    OHNativeWindowBuffer* buffer = nullptr;
    int fence_fd = -1;
    int32_t ret = OH_NativeWindow_NativeWindowRequestBuffer(window_, &buffer, &fence_fd);
    if (ret != 0 || !buffer) {
        if (fence_fd >= 0) ::close(fence_fd);
        return;
    }
    if (fence_fd >= 0) ::close(fence_fd);

    BufferHandle* handle = OH_NativeWindow_GetBufferHandleFromNative(buffer);
    if (!handle || handle->fd < 0 || handle->size <= 0) {
        OH_NativeWindow_NativeWindowAbortBuffer(window_, buffer);
        return;
    }

    void* mapped = ::mmap(nullptr, static_cast<size_t>(handle->size),
                          PROT_READ | PROT_WRITE, MAP_SHARED, handle->fd, 0);
    if (mapped == MAP_FAILED) {
        OH_NativeWindow_NativeWindowAbortBuffer(window_, buffer);
        return;
    }

    auto* dst = static_cast<uint8_t*>(mapped);
    uint32_t dst_w = static_cast<uint32_t>(handle->width);
    uint32_t dst_h = static_cast<uint32_t>(handle->height);
    uint32_t dst_stride = static_cast<uint32_t>(handle->stride);

    if (dst_w == w && dst_h == h) {
        uint32_t copy_bytes = std::min<uint32_t>(w * 4u, std::min<uint32_t>(stride, dst_stride));
        for (uint32_t y = 0; y < h; ++y) {
            std::memcpy(dst + static_cast<size_t>(y) * dst_stride,
                        rgba + static_cast<size_t>(y) * stride,
                        copy_bytes);
        }
    } else if (dst_w > 0 && dst_h > 0) {
        // Reuse cached X scale table to avoid per-frame heap allocations
        if (cached_src_w_ != w || cached_dst_w_ != dst_w) {
            cached_x_map_.resize(dst_w);
            for (uint32_t x = 0; x < dst_w; ++x) {
                cached_x_map_[x] = static_cast<uint32_t>((static_cast<uint64_t>(x) * w) / dst_w);
            }
            cached_src_w_ = w;
            cached_dst_w_ = dst_w;
        }
        uint32_t max_dst_px = std::min<uint32_t>(dst_w, dst_stride / 4u);
        for (uint32_t y = 0; y < dst_h; ++y) {
            uint32_t sy = static_cast<uint32_t>((static_cast<uint64_t>(y) * h) / dst_h);
            const auto* src_row = reinterpret_cast<const uint32_t*>(rgba + static_cast<size_t>(sy) * stride);
            auto* dst_row = reinterpret_cast<uint32_t*>(dst + static_cast<size_t>(y) * dst_stride);
            for (uint32_t x = 0; x < max_dst_px; ++x) {
                dst_row[x] = src_row[cached_x_map_[x]];
            }
        }
    }

    ::munmap(mapped, static_cast<size_t>(handle->size));

    Region region{};
    region.rects = nullptr;
    region.rectNumber = 0;
    OH_NativeWindow_NativeWindowFlushBuffer(window_, buffer, -1, region);
#else
    (void)stride;
#endif
}

void RdpClient::enqueue_input(RdpInputOp&& op) {
    if (!connected_.load()) return;
    {
        std::lock_guard<std::mutex> lk(input_mu_);
        // Coalesce consecutive hover-only pointer moves
        if (op.kind == RdpInputOp::Kind::kPointer && op.buttons == 0 &&
            !input_queue_.empty() &&
            input_queue_.back().kind == RdpInputOp::Kind::kPointer &&
            input_queue_.back().buttons == 0) {
            input_queue_.back() = std::move(op);
        } else {
            if (input_queue_.size() > 512) input_queue_.pop_front();
            input_queue_.push_back(std::move(op));
        }
    }
    if (input_event_) SetEvent(input_event_);
}

void RdpClient::apply_key_event_on_worker(rdp_freerdp* inst, uint32_t keysym, bool down) {
    if (!inst || !inst->input) return;
    RdpScancode sc = keysym_to_rdp_scancode(keysym);
    if (sc.code != 0) {
        UINT16 flags = (down ? KBD_FLAGS_DOWN : KBD_FLAGS_RELEASE) | (sc.extended ? KBD_FLAGS_EXTENDED : 0);
        freerdp_input_send_keyboard_event(inst->input, flags, sc.code);
    } else if (keysym >= 0x20 && keysym <= 0xFFFF) {
        UINT16 flags = down ? KBD_FLAGS_DOWN : KBD_FLAGS_RELEASE;
        freerdp_input_send_unicode_keyboard_event(inst->input, flags, static_cast<UINT16>(keysym));
    }
}

void RdpClient::drain_inputs_on_worker(rdp_freerdp* inst) {
    std::deque<RdpInputOp> batch;
    {
        std::lock_guard<std::mutex> lk(input_mu_);
        batch.swap(input_queue_);
        if (input_event_) ResetEvent(input_event_);
    }
    if (!inst || !inst->input) return;

    const uint32_t cur_w = std::max<uint32_t>(1, width_.load() - 1);
    const uint32_t cur_h = std::max<uint32_t>(1, height_.load() - 1);

    for (const auto& op : batch) {
        if (stop_req_.load()) break;
        switch (op.kind) {
            case RdpInputOp::Kind::kPointer: {
                uint16_t x = static_cast<uint16_t>(std::lround(std::clamp(op.nx, 0.0f, 1.0f) * cur_w));
                uint16_t y = static_cast<uint16_t>(std::lround(std::clamp(op.ny, 0.0f, 1.0f) * cur_h));
                uint8_t prev = last_buttons_;
                last_buttons_ = op.buttons;
                if (prev == op.buttons) {
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_MOVE, x, y);
                } else {
                    if ((op.buttons & 1) != (prev & 1)) {
                        UINT16 flags = PTR_FLAGS_BUTTON1 | ((op.buttons & 1) ? PTR_FLAGS_DOWN : 0);
                        freerdp_input_send_mouse_event(inst->input, flags, x, y);
                    }
                    if ((op.buttons & 4) != (prev & 4)) {
                        UINT16 flags = PTR_FLAGS_BUTTON2 | ((op.buttons & 4) ? PTR_FLAGS_DOWN : 0);
                        freerdp_input_send_mouse_event(inst->input, flags, x, y);
                    }
                }
                break;
            }
            case RdpInputOp::Kind::kScroll: {
                uint16_t x = static_cast<uint16_t>(std::lround(std::clamp(op.nx, 0.0f, 1.0f) * cur_w));
                uint16_t y = static_cast<uint16_t>(std::lround(std::clamp(op.ny, 0.0f, 1.0f) * cur_h));
                if (op.dy != 0) {
                    int units = std::clamp(std::abs(op.dy) * 30, 30, 255);
                    UINT16 flags = PTR_FLAGS_WHEEL | (op.dy < 0 ? PTR_FLAGS_WHEEL_NEGATIVE : 0) |
                                   static_cast<UINT16>(units & WheelRotationMask);
                    freerdp_input_send_mouse_event(inst->input, flags, x, y);
                }
                if (op.dx != 0) {
                    int units = std::clamp(std::abs(op.dx) * 30, 30, 255);
                    UINT16 flags = PTR_FLAGS_HWHEEL | (op.dx < 0 ? PTR_FLAGS_WHEEL_NEGATIVE : 0) |
                                   static_cast<UINT16>(units & WheelRotationMask);
                    freerdp_input_send_mouse_event(inst->input, flags, x, y);
                }
                break;
            }
            case RdpInputOp::Kind::kClick: {
                uint16_t x = static_cast<uint16_t>(std::lround(std::clamp(op.nx, 0.0f, 1.0f) * cur_w));
                uint16_t y = static_cast<uint16_t>(std::lround(std::clamp(op.ny, 0.0f, 1.0f) * cur_h));
                if (op.button == 2) {
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON2 | PTR_FLAGS_DOWN, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON2, x, y);
                } else if (op.button == 4) {
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON3 | PTR_FLAGS_DOWN, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON3, x, y);
                } else if (op.button == 3) {
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1 | PTR_FLAGS_DOWN, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1 | PTR_FLAGS_DOWN, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1, x, y);
                } else {
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1 | PTR_FLAGS_DOWN, x, y);
                    freerdp_input_send_mouse_event(inst->input, PTR_FLAGS_BUTTON1, x, y);
                }
                break;
            }
            case RdpInputOp::Kind::kKey: {
                apply_key_event_on_worker(inst, op.keysym, op.down);
                break;
            }
            case RdpInputOp::Kind::kKeyTap: {
                // Map Mac Cmd (bit0) -> Ctrl on Windows so Cmd+C/V/A/Z work naturally
                if (op.mod_mask & 1) apply_key_event_on_worker(inst, 0xFFE3, true);
                if (op.mod_mask & 2) apply_key_event_on_worker(inst, 0xFFE9, true);
                if (op.mod_mask & 4) apply_key_event_on_worker(inst, 0xFFE3, true);
                if (op.mod_mask & 8) apply_key_event_on_worker(inst, 0xFFE1, true);
                apply_key_event_on_worker(inst, op.keysym, true);
                apply_key_event_on_worker(inst, op.keysym, false);
                if (op.mod_mask & 8) apply_key_event_on_worker(inst, 0xFFE1, false);
                if (op.mod_mask & 4) apply_key_event_on_worker(inst, 0xFFE3, false);
                if (op.mod_mask & 2) apply_key_event_on_worker(inst, 0xFFE9, false);
                if (op.mod_mask & 1) apply_key_event_on_worker(inst, 0xFFE3, false);
                break;
            }
            case RdpInputOp::Kind::kText: {
                auto u16 = utf8_to_utf16(op.text);
                for (size_t idx = 0; idx < u16.size(); ++idx) {
                    uint16_t ch = u16[idx];
                    if (ch == '\r') {
                        if (idx + 1 < u16.size() && u16[idx + 1] == '\n') {
                            ++idx; // Treat CRLF as a single Return
                        }
                        freerdp_input_send_keyboard_event(inst->input, KBD_FLAGS_DOWN, 0x1C);
                        freerdp_input_send_keyboard_event(inst->input, KBD_FLAGS_RELEASE, 0x1C);
                    } else if (ch == '\n') {
                        freerdp_input_send_keyboard_event(inst->input, KBD_FLAGS_DOWN, 0x1C);
                        freerdp_input_send_keyboard_event(inst->input, KBD_FLAGS_RELEASE, 0x1C);
                    } else {
                        freerdp_input_send_unicode_keyboard_event(inst->input, KBD_FLAGS_DOWN, ch);
                        freerdp_input_send_unicode_keyboard_event(inst->input, KBD_FLAGS_RELEASE, ch);
                    }
                }
                break;
            }
            case RdpInputOp::Kind::kRefresh: {
                // Immediately blit cached GDI framebuffer for <5ms instant session switch
                if (inst->context && inst->context->gdi && inst->context->gdi->primary_buffer) {
                    rdpGdi* gdi = inst->context->gdi;
                    on_end_paint(
                        gdi->primary_buffer,
                        static_cast<uint32_t>(gdi->width),
                        static_cast<uint32_t>(gdi->height),
                        static_cast<uint32_t>(gdi->stride)
                    );
                }
                if (inst->update && inst->update->RefreshRect) {
                    RECTANGLE_16 rect{};
                    rect.left = 0;
                    rect.top = 0;
                    rect.right = static_cast<UINT16>(width_.load());
                    rect.bottom = static_cast<UINT16>(height_.load());
                    inst->update->RefreshRect(inst->context, 1, &rect);
                }
                break;
            }
        }
    }
}

void RdpClient::worker_loop() {
    static std::once_flag ossl_once;
    static int s_def_ok = 0;
    static int s_leg_ok = 0;
    std::call_once(ossl_once, []() {
        init_freerdp_logging_and_ssl(s_def_ok, s_leg_ok);
    });

    {
        std::lock_guard<std::mutex> lk(g_wlog_mu);
        g_last_wlog_err.clear();
    }

    auto configure_instance = [&](freerdp* inst) {
        rdpSettings* s = inst->settings;
        s->ServerHostname = _strdup(cfg_.host.c_str());
        s->ServerPort = static_cast<UINT32>(cfg_.port);
        s->Username = _strdup(cfg_.username.c_str());
        s->Password = _strdup(cfg_.password.c_str());
        if (!cfg_.domain.empty()) {
            s->Domain = _strdup(cfg_.domain.c_str());
        }
        if (s->ClientHostname) free(s->ClientHostname);
        s->ClientHostname = _strdup("HarmonyOS");
#ifdef __OHOS__
        // Configure writable sandbox paths via FreeRDP settings instead of mutating process HOME
        if (s->HomePath) free(s->HomePath);
        s->HomePath = _strdup("/data/storage/el2/base/cache");
        if (s->ConfigPath) free(s->ConfigPath);
        s->ConfigPath = _strdup("/data/storage/el2/base/cache/freerdp");
#endif
        s->DesktopWidth = cfg_.width;
        s->DesktopHeight = cfg_.height;
        s->ColorDepth = 32;
        s->SoftwareGdi = TRUE;
        s->AutoLogonEnabled = TRUE;
        // Enforce TOFU certificate verification in cb_verify_cert_ex (not blind IgnoreCertificate)
        s->IgnoreCertificate = FALSE;
        s->AutoAcceptCertificate = FALSE;
        s->TlsSecLevel = 1;
        s->NlaSecurity = TRUE;
        s->TlsSecurity = TRUE;
        s->RdpSecurity = TRUE;
        s->NegotiateSecurityLayer = TRUE;
        s->UseRdpSecurityLayer = FALSE;
    };

    freerdp* inst = freerdp_new();
    if (!inst) {
        set_state("Error", "初始化 FreeRDP 实例失败");
        clear_sensitive();
        running_.store(false);
        return;
    }

    inst->ContextSize = sizeof(MyRdpContext);
    inst->PreConnect = cb_pre_connect;
    inst->PostConnect = cb_post_connect;
    inst->PostDisconnect = cb_post_disconnect;
    inst->Authenticate = cb_authenticate;
    inst->VerifyCertificateEx = cb_verify_cert_ex;
    inst->VerifyChangedCertificateEx = cb_verify_changed_cert_ex;

    if (!freerdp_context_new(inst)) {
        freerdp_free(inst);
        set_state("Error", "初始化 FreeRDP 上下文失败");
        clear_sensitive();
        running_.store(false);
        return;
    }
    reinterpret_cast<MyRdpContext*>(inst->context)->self = this;
    configure_instance(inst);

    {
        std::lock_guard<std::mutex> lk(inst_mu_);
        instance_ = inst;
    }

    BOOL ok = freerdp_connect(inst);
    // Clear password from cfg_ and FreeRDP settings right after handshake completes
    clear_sensitive();
    if (inst->settings && inst->settings->Password) {
        size_t plen = std::strlen(inst->settings->Password);
        volatile char* pp = inst->settings->Password;
        for (size_t i = 0; i < plen; ++i) pp[i] = 0;
    }

    if (!ok) {
        UINT32 err = freerdp_get_last_error(inst->context);
        const char* err_name = freerdp_get_last_error_name(err);
        const char* err_str = freerdp_get_last_error_string(err);
        std::string wlog_err;
        {
            std::lock_guard<std::mutex> lk(g_wlog_mu);
            wlog_err = g_last_wlog_err;
        }
        std::string cur_state;
        {
            std::lock_guard<std::mutex> lk(state_mu_);
            cur_state = state_;
        }
        if (cur_state != "CertMismatch") {
            std::string msg = "RDP 连接失败";
            if (err == FREERDP_ERROR_AUTHENTICATION_FAILED) {
                msg = "Windows 用户名或密码错误 (NLA)";
                set_state("AuthFailed", msg);
            } else if (!wlog_err.empty()) {
                msg = "RDP: " + wlog_err;
                set_state("Error", msg);
            } else if (err_str && err_str[0]) {
                msg = std::string("RDP: ") + err_str;
                set_state("Error", msg);
            } else if (err_name && err_name[0]) {
                msg = std::string("RDP: ") + err_name;
                set_state("Error", msg);
            } else {
                set_state("Error", msg);
            }
        }
    } else {
        connected_.store(true);
        set_state("Streaming RDP");

        HANDLE handles[64];
        while (!stop_req_.load() && !freerdp_shall_disconnect(inst)) {
            drain_inputs_on_worker(inst);
            DWORD n = freerdp_get_event_handles(inst->context, handles, 63);
            if (n == 0) break;
            if (input_event_) {
                handles[n++] = input_event_;
            }
            DWORD status = WaitForMultipleObjects(n, handles, FALSE, 100);
            if (status == WAIT_FAILED) break;
            drain_inputs_on_worker(inst);
            if (!freerdp_check_event_handles(inst->context)) {
                break;
            }
        }
        freerdp_disconnect(inst);
    }

    {
        std::lock_guard<std::mutex> lk(inst_mu_);
        instance_ = nullptr;
    }

    freerdp_context_free(inst);
    freerdp_free(inst);

    connected_.store(false);
    running_.store(false);
    if (!stop_req_.load()) {
        std::lock_guard<std::mutex> lk(state_mu_);
        if (state_ == "Streaming RDP") {
            state_ = "Disconnected";
        }
    }
}

void RdpClient::send_pointer_normalized(float nx, float ny, uint8_t buttons) {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kPointer;
    op.nx = nx;
    op.ny = ny;
    op.buttons = buttons;
    enqueue_input(std::move(op));
}

void RdpClient::send_scroll_normalized(float nx, float ny, int dx, int dy) {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kScroll;
    op.nx = nx;
    op.ny = ny;
    op.dx = dx;
    op.dy = dy;
    enqueue_input(std::move(op));
}

void RdpClient::send_click_normalized(float nx, float ny, int button) {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kClick;
    op.nx = nx;
    op.ny = ny;
    op.button = button;
    enqueue_input(std::move(op));
}

void RdpClient::send_key_event(uint32_t keysym, bool down) {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kKey;
    op.keysym = keysym;
    op.down = down;
    enqueue_input(std::move(op));
}

void RdpClient::send_key_tap(uint32_t keysym, uint32_t mod_mask) {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kKeyTap;
    op.keysym = keysym;
    op.mod_mask = mod_mask;
    enqueue_input(std::move(op));
}

void RdpClient::send_text_utf8(const std::string& text) {
    if (text.empty()) return;
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kText;
    op.text = text;
    enqueue_input(std::move(op));
}

void RdpClient::request_refresh() {
    RdpInputOp op;
    op.kind = RdpInputOp::Kind::kRefresh;
    enqueue_input(std::move(op));
}

} // namespace macshare
