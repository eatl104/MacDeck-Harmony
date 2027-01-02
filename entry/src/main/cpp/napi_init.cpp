#include "xcomponent_bridge.h"
#include "debug_log.h"
#include "sftp_client.h"
#include "ssh_client.h"

#include <napi/native_api.h>
#include <ace/xcomponent/native_interface_xcomponent.h>
#include <arpa/inet.h>
#include <cctype>
#include <cstring>
#include <netinet/in.h>
#include <string>
#include <sys/socket.h>
#include <unistd.h>

namespace {

macshare::SshClient& ssh_singleton();

std::string get_utf8(napi_env env, napi_value val) {
    napi_valuetype vt = napi_undefined;
    if (napi_typeof(env, val, &vt) != napi_ok || vt != napi_string) return "";
    size_t len = 0;
    if (napi_get_value_string_utf8(env, val, nullptr, 0, &len) != napi_ok || len == 0) return "";
    std::string s(len + 1, '\0');
    size_t copied = 0;
    if (napi_get_value_string_utf8(env, val, s.data(), s.size(), &copied) != napi_ok) return "";
    s.resize(copied);
    return s;
}

int32_t get_int32(napi_env env, napi_value val, int32_t def) {
    napi_valuetype vt = napi_undefined;
    int32_t out = def;
    if (napi_typeof(env, val, &vt) == napi_ok && vt == napi_number &&
        napi_get_value_int32(env, val, &out) == napi_ok) {
        return out;
    }
    return def;
}

double get_double(napi_env env, napi_value val, double def) {
    napi_valuetype vt = napi_undefined;
    double out = def;
    if (napi_typeof(env, val, &vt) == napi_ok && vt == napi_number &&
        napi_get_value_double(env, val, &out) == napi_ok) {
        return out;
    }
    return def;
}

bool get_bool(napi_env env, napi_value val, bool def) {
    napi_valuetype vt = napi_undefined;
    bool out = def;
    if (napi_typeof(env, val, &vt) == napi_ok && vt == napi_boolean &&
        napi_get_value_bool(env, val, &out) == napi_ok) {
        return out;
    }
    return def;
}

napi_value NapiConnect(napi_env env, napi_callback_info info) {
    size_t argc = 8;
    napi_value args[8]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    macshare::ConnectConfig cfg;
    if (argc >= 1) cfg.host = get_utf8(env, args[0]);
    if (argc >= 2) cfg.username = get_utf8(env, args[1]);
    if (argc >= 3) cfg.password = get_utf8(env, args[2]);
    if (argc >= 4) {
        std::string codec_str = get_utf8(env, args[3]);
        cfg.codec = (codec_str == "avc" || codec_str == "h264")
            ? macshare::VideoCodec::kAvc
            : macshare::VideoCodec::kHevc;
    }
    if (argc >= 5) {
        double sc = get_double(env, args[4], 0.5);
        if (sc >= 0.25 && sc <= 1.0) cfg.scale = static_cast<float>(sc);
    }
    if (argc >= 6) cfg.use_virtual_display = get_bool(env, args[5], false);
    if (argc >= 7) cfg.enable_audio = get_bool(env, args[6], false);
    if (argc >= 8) cfg.enable_udp_log = get_bool(env, args[7], false);

    bool ok = !cfg.host.empty() && macshare::AppController::instance().connect(cfg);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiConnectRdp(napi_env env, napi_callback_info info) {
    size_t argc = 9;
    napi_value args[9]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    macshare::RdpConnectConfig cfg;
    if (argc >= 1) cfg.host = get_utf8(env, args[0]);
    if (argc >= 2) {
        int32_t port = get_int32(env, args[1], 3389);
        cfg.port = (port > 0 && port <= 65535) ? port : 3389;
    }
    if (argc >= 3) cfg.username = get_utf8(env, args[2]);
    if (argc >= 4) cfg.password = get_utf8(env, args[3]);
    if (argc >= 5) cfg.domain = get_utf8(env, args[4]);
    if (argc >= 6) {
        int32_t w = get_int32(env, args[5], 0);
        cfg.width = w > 0 ? static_cast<uint32_t>(w) : 0;
    }
    if (argc >= 7) {
        int32_t h = get_int32(env, args[6], 0);
        cfg.height = h > 0 ? static_cast<uint32_t>(h) : 0;
    }
    if (argc >= 8) cfg.expected_fingerprint = get_utf8(env, args[7]);
    if (argc >= 9) cfg.share_dir = get_utf8(env, args[8]);

    bool ok = !cfg.host.empty() && macshare::AppController::instance().connect_rdp(cfg);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiDisconnect(napi_env env, napi_callback_info /*info*/) {
    macshare::AppController::instance().disconnect();
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiDisconnectMode(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    macshare::ActiveDesktopMode mode = macshare::ActiveDesktopMode::kNone;
    if (argc >= 1) {
        std::string m = get_utf8(env, args[0]);
        if (m == "mac") mode = macshare::ActiveDesktopMode::kMac;
        else if (m == "rdp") mode = macshare::ActiveDesktopMode::kRdp;
    }
    macshare::AppController::instance().disconnect_mode(mode);
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSwitchSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (argc >= 1) {
        std::string m = get_utf8(env, args[0]);
        if (m == "mac") {
            ok = macshare::AppController::instance().switch_session(macshare::ActiveDesktopMode::kMac);
        } else if (m == "rdp") {
            ok = macshare::AppController::instance().switch_session(macshare::ActiveDesktopMode::kRdp);
        }
    }
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiGetAliveSessions(napi_env env, napi_callback_info /*info*/) {
    auto& ctrl = macshare::AppController::instance();
    bool mac_run = ctrl.is_mac_running();
    bool rdp_run = ctrl.is_rdp_running();
    bool ssh_run = ssh_singleton().status().running;
    auto am = ctrl.active_mode();
    const char* active_str = (am == macshare::ActiveDesktopMode::kMac) ? "mac"
        : (am == macshare::ActiveDesktopMode::kRdp) ? "rdp" : "none";

    napi_value obj;
    napi_create_object(env, &obj);
    napi_value nv_mac, nv_rdp, nv_ssh, nv_act;
    napi_get_boolean(env, mac_run, &nv_mac);
    napi_get_boolean(env, rdp_run, &nv_rdp);
    napi_get_boolean(env, ssh_run, &nv_ssh);
    napi_create_string_utf8(env, active_str, NAPI_AUTO_LENGTH, &nv_act);
    napi_set_named_property(env, obj, "mac", nv_mac);
    napi_set_named_property(env, obj, "rdp", nv_rdp);
    napi_set_named_property(env, obj, "ssh", nv_ssh);
    napi_set_named_property(env, obj, "active", nv_act);
    return obj;
}

napi_value NapiSendPointer(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 3) {
        double nx = 0, ny = 0;
        int32_t btn = 0;
        napi_get_value_double(env, args[0], &nx);
        napi_get_value_double(env, args[1], &ny);
        napi_get_value_int32(env, args[2], &btn);
        macshare::AppController::instance().send_pointer(
            static_cast<float>(nx), static_cast<float>(ny), static_cast<uint8_t>(btn));
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSendScroll(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 4) {
        double nx = 0, ny = 0;
        int32_t dx = 0, dy = 0;
        napi_get_value_double(env, args[0], &nx);
        napi_get_value_double(env, args[1], &ny);
        napi_get_value_int32(env, args[2], &dx);
        napi_get_value_int32(env, args[3], &dy);
        macshare::AppController::instance().send_scroll(
            static_cast<float>(nx), static_cast<float>(ny), dx, dy);
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiClickAtCursor(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        int32_t btn = 1;
        napi_get_value_int32(env, args[0], &btn);
        macshare::AppController::instance().click_at_cursor(btn);
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSendKey(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 2) {
        uint32_t keysym = 0;
        bool down = false;
        napi_get_value_uint32(env, args[0], &keysym);
        napi_get_value_bool(env, args[1], &down);
        macshare::AppController::instance().send_key_event(keysym, down);
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSendKeyTap(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        uint32_t keysym = 0;
        uint32_t mod_mask = 0;
        napi_get_value_uint32(env, args[0], &keysym);
        if (argc >= 2) napi_get_value_uint32(env, args[1], &mod_mask);
        macshare::AppController::instance().send_key_tap(keysym, mod_mask);
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSendText(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        macshare::AppController::instance().send_text(get_utf8(env, args[0]));
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSendClipboard(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (argc >= 1) {
        ok = macshare::AppController::instance().send_clipboard(get_utf8(env, args[0]));
    }
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSendClipboardImageFd(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t fd = -1;
    if (argc >= 1) napi_get_value_int32(env, args[0], &fd);
    bool ok = (fd >= 0) && macshare::AppController::instance().send_clipboard_image_fd(fd);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiGetServerClipboardImageInfo(napi_env env, napi_callback_info /*info*/) {
    auto info = macshare::AppController::instance().get_server_clipboard_image_info();
    napi_value obj, nv_sz, nv_ext, nv_rev;
    napi_create_object(env, &obj);
    napi_create_double(env, static_cast<double>(info.size), &nv_sz);
    napi_create_string_utf8(env, info.ext.c_str(), info.ext.size(), &nv_ext);
    napi_create_uint32(env, info.rev, &nv_rev);
    napi_set_named_property(env, obj, "size", nv_sz);
    napi_set_named_property(env, obj, "ext", nv_ext);
    napi_set_named_property(env, obj, "rev", nv_rev);
    return obj;
}

napi_value NapiSaveServerClipboardImageFd(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t fd = -1;
    if (argc >= 1) napi_get_value_int32(env, args[0], &fd);
    bool ok = (fd >= 0) && macshare::AppController::instance().save_server_clipboard_image_fd(fd);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiGetServerClipboard(napi_env env, napi_callback_info /*info*/) {
    std::string text = macshare::AppController::instance().get_server_clipboard();
    napi_value ret;
    napi_create_string_utf8(env, text.c_str(), text.size(), &ret);
    return ret;
}

napi_value NapiGetLogs(napi_env env, napi_callback_info /*info*/) {
    std::string text = macshare::DiagLogger::instance().dump_recent(80);
    napi_value ret;
    napi_create_string_utf8(env, text.c_str(), text.size(), &ret);
    return ret;
}

napi_value NapiRequestKeyframe(napi_env env, napi_callback_info /*info*/) {
    macshare::AppController::instance().request_keyframe();
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSetBackgroundPaused(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool paused = argc >= 1 ? get_bool(env, args[0], false) : false;
    macshare::AppController::instance().set_background_paused(paused);
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSetAudioMuted(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        bool muted = false;
        napi_get_value_bool(env, args[0], &muted);
        macshare::AppController::instance().set_audio_muted(muted);
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiGetStats(napi_env env, napi_callback_info /*info*/) {
    auto st = macshare::AppController::instance().get_stats();
    uint64_t decoded = macshare::AppController::instance().decoded_frames();

    napi_value obj;
    napi_create_object(env, &obj);

    auto set_str = [&](const char* k, const std::string& v) {
        napi_value nv;
        napi_create_string_utf8(env, v.c_str(), v.size(), &nv);
        napi_set_named_property(env, obj, k, nv);
    };
    auto set_num = [&](const char* k, double v) {
        napi_value nv;
        napi_create_double(env, v, &nv);
        napi_set_named_property(env, obj, k, nv);
    };

    auto set_bool = [&](const char* k, bool v) {
        napi_value nv;
        napi_get_boolean(env, v, &nv);
        napi_set_named_property(env, obj, k, nv);
    };

    set_str("state", st.state);
    set_str("lastError", st.last_error);
    set_bool("running", st.running);
    set_num("canvasW", st.canvas_w);
    set_num("canvasH", st.canvas_h);
    set_num("payloadType", st.payload_type);
    set_num("udpPackets", static_cast<double>(st.udp_packets));
    set_num("srtpOk", static_cast<double>(st.srtp_ok));
    set_num("srtpBad", static_cast<double>(st.srtp_bad));
    set_num("videoFrames", static_cast<double>(st.video_frames));
    set_num("keyframes", static_cast<double>(st.keyframes));
    set_num("decodedFrames", static_cast<double>(decoded));
    set_num("packetGaps", static_cast<double>(st.packet_gaps));
    set_num("audioPackets", static_cast<double>(st.audio_packets));
    set_str("certFingerprint", st.cert_fingerprint);
    return obj;
}

macshare::SshClient& ssh_singleton() {
    static macshare::SshClient client;
    return client;
}

napi_value NapiSshConnect(napi_env env, napi_callback_info info) {
    size_t argc = 7;
    napi_value args[7]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    std::string host, user, pass, expected_fp;
    int32_t port = 22;
    int32_t cols = 80;
    int32_t rows = 24;
    if (argc >= 1) host = get_utf8(env, args[0]);
    if (argc >= 2) napi_get_value_int32(env, args[1], &port);
    if (argc >= 3) user = get_utf8(env, args[2]);
    if (argc >= 4) pass = get_utf8(env, args[3]);
    if (argc >= 5) napi_get_value_int32(env, args[4], &cols);
    if (argc >= 6) napi_get_value_int32(env, args[5], &rows);
    if (argc >= 7) expected_fp = get_utf8(env, args[6]);

    bool ok = ssh_singleton().start(host, port, user, pass, cols, rows, expected_fp);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSshDisconnect(napi_env env, napi_callback_info /*info*/) {
    ssh_singleton().stop();
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSshSend(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (argc >= 1) {
        ok = ssh_singleton().send_data(get_utf8(env, args[0]));
    }
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSshResize(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool ok = false;
    if (argc >= 2) {
        int32_t cols = 80, rows = 24;
        napi_get_value_int32(env, args[0], &cols);
        napi_get_value_int32(env, args[1], &rows);
        ok = ssh_singleton().resize(cols, rows);
    }
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSshPollOutput(napi_env env, napi_callback_info /*info*/) {
    std::string out = ssh_singleton().drain_output();
    napi_value ret;
    napi_create_string_utf8(env, out.c_str(), out.size(), &ret);
    return ret;
}

napi_value NapiSshGetStatus(napi_env env, napi_callback_info /*info*/) {
    auto st = ssh_singleton().status();
    napi_value obj;
    napi_create_object(env, &obj);

    napi_value nv_run, nv_conn, nv_state, nv_err, nv_fp;
    napi_get_boolean(env, st.running, &nv_run);
    napi_get_boolean(env, st.connected, &nv_conn);
    napi_create_string_utf8(env, st.state.c_str(), st.state.size(), &nv_state);
    napi_create_string_utf8(env, st.last_error.c_str(), st.last_error.size(), &nv_err);
    napi_create_string_utf8(env, st.host_fingerprint.c_str(), st.host_fingerprint.size(), &nv_fp);
    napi_set_named_property(env, obj, "running", nv_run);
    napi_set_named_property(env, obj, "connected", nv_conn);
    napi_set_named_property(env, obj, "state", nv_state);
    napi_set_named_property(env, obj, "lastError", nv_err);
    napi_set_named_property(env, obj, "hostFingerprint", nv_fp);
    return obj;
}

macshare::SftpClient& sftp_singleton() {
    static macshare::SftpClient inst;
    return inst;
}

napi_value NapiSftpConnect(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string host, user, pass;
    int32_t port = 22;
    if (argc >= 1) host = get_utf8(env, args[0]);
    if (argc >= 2) napi_get_value_int32(env, args[1], &port);
    if (argc >= 3) user = get_utf8(env, args[2]);
    if (argc >= 4) pass = get_utf8(env, args[3]);
    bool ok = sftp_singleton().connect(host, port, user, pass);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpDisconnect(napi_env env, napi_callback_info /*info*/) {
    sftp_singleton().disconnect();
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSftpListDir(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = (argc >= 1) ? get_utf8(env, args[0]) : ".";
    bool ok = sftp_singleton().list_dir(path);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpUploadFd(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    int32_t fd = -1;
    std::string remote_path, display_name;
    double total_size = 0;
    if (argc >= 1) napi_get_value_int32(env, args[0], &fd);
    if (argc >= 2) remote_path = get_utf8(env, args[1]);
    if (argc >= 3) display_name = get_utf8(env, args[2]);
    if (argc >= 4) napi_get_value_double(env, args[3], &total_size);
    bool ok = sftp_singleton().upload_fd(
        fd, remote_path, display_name,
        total_size > 0 ? static_cast<uint64_t>(total_size) : 0);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpDownloadFd(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string remote_path, display_name;
    int32_t fd = -1;
    if (argc >= 1) remote_path = get_utf8(env, args[0]);
    if (argc >= 2) napi_get_value_int32(env, args[1], &fd);
    if (argc >= 3) display_name = get_utf8(env, args[2]);
    bool ok = sftp_singleton().download_fd(remote_path, fd, display_name);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpMkdir(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = (argc >= 1) ? get_utf8(env, args[0]) : "";
    bool ok = !path.empty() && sftp_singleton().mkdir(path);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpRemove(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string path = (argc >= 1) ? get_utf8(env, args[0]) : "";
    bool is_dir = false;
    if (argc >= 2) napi_get_value_bool(env, args[1], &is_dir);
    bool ok = !path.empty() && sftp_singleton().remove_entry(path, is_dir);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiSftpCancel(napi_env env, napi_callback_info /*info*/) {
    sftp_singleton().cancel_transfer();
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
}

napi_value NapiSftpGetStatus(napi_env env, napi_callback_info /*info*/) {
    auto st = sftp_singleton().status();
    napi_value obj;
    napi_create_object(env, &obj);

    napi_value nv_run, nv_conn, nv_busy, nv_state, nv_err, nv_cur, nv_home;
    napi_value nv_op, nv_tname, nv_tx, nv_tot, nv_rev, nv_arr;
    napi_get_boolean(env, st.running, &nv_run);
    napi_get_boolean(env, st.connected, &nv_conn);
    napi_get_boolean(env, st.busy, &nv_busy);
    napi_create_string_utf8(env, st.state.c_str(), st.state.size(), &nv_state);
    napi_create_string_utf8(env, st.last_error.c_str(), st.last_error.size(), &nv_err);
    napi_create_string_utf8(env, st.current_path.c_str(), st.current_path.size(), &nv_cur);
    napi_create_string_utf8(env, st.home_path.c_str(), st.home_path.size(), &nv_home);
    napi_create_string_utf8(env, st.transfer_op.c_str(), st.transfer_op.size(), &nv_op);
    napi_create_string_utf8(env, st.transfer_name.c_str(), st.transfer_name.size(), &nv_tname);
    napi_create_double(env, static_cast<double>(st.transferred_bytes), &nv_tx);
    napi_create_double(env, static_cast<double>(st.total_bytes), &nv_tot);
    napi_create_uint32(env, st.revision, &nv_rev);

    napi_create_array_with_length(env, st.entries.size(), &nv_arr);
    for (size_t i = 0; i < st.entries.size(); ++i) {
        const auto& e = st.entries[i];
        napi_value item, n_name, n_dir, n_size, n_mtime;
        napi_create_object(env, &item);
        napi_create_string_utf8(env, e.name.c_str(), e.name.size(), &n_name);
        napi_get_boolean(env, e.is_dir, &n_dir);
        napi_create_double(env, static_cast<double>(e.size), &n_size);
        napi_create_uint32(env, e.mtime, &n_mtime);
        napi_set_named_property(env, item, "name", n_name);
        napi_set_named_property(env, item, "isDir", n_dir);
        napi_set_named_property(env, item, "size", n_size);
        napi_set_named_property(env, item, "mtime", n_mtime);
        napi_set_element(env, nv_arr, static_cast<uint32_t>(i), item);
    }

    napi_set_named_property(env, obj, "running", nv_run);
    napi_set_named_property(env, obj, "connected", nv_conn);
    napi_set_named_property(env, obj, "busy", nv_busy);
    napi_set_named_property(env, obj, "state", nv_state);
    napi_set_named_property(env, obj, "lastError", nv_err);
    napi_set_named_property(env, obj, "currentPath", nv_cur);
    napi_set_named_property(env, obj, "homePath", nv_home);
    napi_set_named_property(env, obj, "transferOp", nv_op);
    napi_set_named_property(env, obj, "transferName", nv_tname);
    napi_set_named_property(env, obj, "transferredBytes", nv_tx);
    napi_set_named_property(env, obj, "totalBytes", nv_tot);
    napi_set_named_property(env, obj, "revision", nv_rev);
    napi_set_named_property(env, obj, "entries", nv_arr);
    return obj;
}

} // namespace

napi_value NapiSendWolPacket(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string mac_str = argc >= 1 ? get_utf8(env, args[0]) : "";
    std::string host_ip = argc >= 2 ? get_utf8(env, args[1]) : "";

    uint8_t mac[6]{};
    int hex_count = 0;
    int hi = -1;
    for (char ch : mac_str) {
        int v = -1;
        if (ch >= '0' && ch <= '9') v = ch - '0';
        else if (ch >= 'a' && ch <= 'f') v = 10 + (ch - 'a');
        else if (ch >= 'A' && ch <= 'F') v = 10 + (ch - 'A');
        else continue;
        if (hi < 0) {
            hi = v;
        } else {
            if (hex_count < 6) {
                mac[hex_count] = static_cast<uint8_t>((hi << 4) | v);
            }
            hex_count++;
            hi = -1;
        }
    }

    bool sent = false;
    if (hex_count == 6 && hi < 0) {
        uint8_t pkt[102];
        std::memset(pkt, 0xFF, 6);
        for (int i = 0; i < 16; ++i) {
            std::memcpy(pkt + 6 + i * 6, mac, 6);
        }
        int fd = ::socket(AF_INET, SOCK_DGRAM, 0);
        if (fd >= 0) {
            int bcast = 1;
            ::setsockopt(fd, SOL_SOCKET, SO_BROADCAST, &bcast, sizeof(bcast));
            auto send_to_ip = [&](const char* ip_str, uint16_t port) {
                sockaddr_in dst{};
                dst.sin_family = AF_INET;
                dst.sin_port = htons(port);
                if (::inet_pton(AF_INET, ip_str, &dst.sin_addr) == 1) {
                    if (::sendto(fd, pkt, sizeof(pkt), 0, reinterpret_cast<sockaddr*>(&dst), sizeof(dst)) ==
                        static_cast<ssize_t>(sizeof(pkt))) {
                        sent = true;
                    }
                }
            };
            send_to_ip("255.255.255.255", 9);
            send_to_ip("255.255.255.255", 7);
            // Also send directed subnet broadcast (<a.b.c>.255) when hostIp is IPv4
            in_addr addr{};
            if (!host_ip.empty() && ::inet_pton(AF_INET, host_ip.c_str(), &addr) == 1) {
                uint32_t ip_h = ntohl(addr.s_addr);
                uint32_t sub_bcast = htonl((ip_h & 0xFFFFFF00u) | 0x000000FFu);
                char bcast_str[INET_ADDRSTRLEN]{};
                if (::inet_ntop(AF_INET, &sub_bcast, bcast_str, sizeof(bcast_str))) {
                    send_to_ip(bcast_str, 9);
                }
            }
            ::close(fd);
        }
    }

    napi_value ret;
    napi_get_boolean(env, sent, &ret);
    return ret;
}

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"connect", nullptr, NapiConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"connectRdp", nullptr, NapiConnectRdp, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"switchSession", nullptr, NapiSwitchSession, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disconnect", nullptr, NapiDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disconnectMode", nullptr, NapiDisconnectMode, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getAliveSessions", nullptr, NapiGetAliveSessions, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendPointer", nullptr, NapiSendPointer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendScroll", nullptr, NapiSendScroll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clickAtCursor", nullptr, NapiClickAtCursor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKey", nullptr, NapiSendKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKeyTap", nullptr, NapiSendKeyTap, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendText", nullptr, NapiSendText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendClipboard", nullptr, NapiSendClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendClipboardImageFd", nullptr, NapiSendClipboardImageFd, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getServerClipboard", nullptr, NapiGetServerClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getServerClipboardImageInfo", nullptr, NapiGetServerClipboardImageInfo, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"saveServerClipboardImageFd", nullptr, NapiSaveServerClipboardImageFd, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getLogs", nullptr, NapiGetLogs, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestKeyframe", nullptr, NapiRequestKeyframe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setBackgroundPaused", nullptr, NapiSetBackgroundPaused, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setAudioMuted", nullptr, NapiSetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getStats", nullptr, NapiGetStats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshConnect", nullptr, NapiSshConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshDisconnect", nullptr, NapiSshDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshSend", nullptr, NapiSshSend, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshResize", nullptr, NapiSshResize, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshPollOutput", nullptr, NapiSshPollOutput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshGetStatus", nullptr, NapiSshGetStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpConnect", nullptr, NapiSftpConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpDisconnect", nullptr, NapiSftpDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpListDir", nullptr, NapiSftpListDir, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpUploadFd", nullptr, NapiSftpUploadFd, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpDownloadFd", nullptr, NapiSftpDownloadFd, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpMkdir", nullptr, NapiSftpMkdir, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpRemove", nullptr, NapiSftpRemove, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpCancel", nullptr, NapiSftpCancel, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sftpGetStatus", nullptr, NapiSftpGetStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendWolPacket", nullptr, NapiSendWolPacket, nullptr, nullptr, nullptr, napi_default, nullptr},
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);

    // Bind OH_NativeXComponent when loaded by <XComponent libraryname="macshare">
    napi_value export_instance = nullptr;
    if (napi_get_named_property(env, exports, OH_NATIVE_XCOMPONENT_OBJ, &export_instance) == napi_ok &&
        export_instance != nullptr) {
        OH_NativeXComponent* xcomp = nullptr;
        if (napi_unwrap(env, export_instance, reinterpret_cast<void**>(&xcomp)) == napi_ok && xcomp != nullptr) {
            macshare::AppController::instance().register_xcomponent(xcomp);
        }
    }
    return exports;
}
EXTERN_C_END

static napi_module macshareModule = {
    .nm_version = 1,
    .nm_flags = 0,
    .nm_filename = nullptr,
    .nm_register_func = Init,
    .nm_modname = "macshare",
    .nm_priv = nullptr,
    .reserved = {0},
};

extern "C" __attribute__((constructor)) void RegisterMacShareModule(void) {
    napi_module_register(&macshareModule);
}
