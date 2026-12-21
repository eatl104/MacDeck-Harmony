#include "xcomponent_bridge.h"
#include "debug_log.h"
#include "ssh_client.h"

#include <napi/native_api.h>
#include <ace/xcomponent/native_interface_xcomponent.h>
#include <string>

namespace {

std::string get_utf8(napi_env env, napi_value val) {
    size_t len = 0;
    napi_get_value_string_utf8(env, val, nullptr, 0, &len);
    std::string s(len, '\0');
    napi_get_value_string_utf8(env, val, s.data(), len + 1, &len);
    return s;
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
        double sc = 0.5;
        napi_get_value_double(env, args[4], &sc);
        if (sc >= 0.25 && sc <= 1.0) cfg.scale = static_cast<float>(sc);
    }
    if (argc >= 6) {
        bool vdisp = false;
        napi_get_value_bool(env, args[5], &vdisp);
        cfg.use_virtual_display = vdisp;
    }
    if (argc >= 7) {
        bool audio = false;
        napi_get_value_bool(env, args[6], &audio);
        cfg.enable_audio = audio;
    }
    if (argc >= 8) {
        bool udp_log = false;
        napi_get_value_bool(env, args[7], &udp_log);
        cfg.enable_udp_log = udp_log;
    }

    bool ok = macshare::AppController::instance().connect(cfg);
    napi_value ret;
    napi_get_boolean(env, ok, &ret);
    return ret;
}

napi_value NapiConnectRdp(napi_env env, napi_callback_info info) {
    size_t argc = 8;
    napi_value args[8]{};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    macshare::RdpConnectConfig cfg;
    if (argc >= 1) cfg.host = get_utf8(env, args[0]);
    if (argc >= 2) {
        int32_t port = 3389;
        napi_get_value_int32(env, args[1], &port);
        cfg.port = port;
    }
    if (argc >= 3) cfg.username = get_utf8(env, args[2]);
    if (argc >= 4) cfg.password = get_utf8(env, args[3]);
    if (argc >= 5) cfg.domain = get_utf8(env, args[4]);
    if (argc >= 6) {
        int32_t w = 0;
        napi_get_value_int32(env, args[5], &w);
        cfg.width = w > 0 ? static_cast<uint32_t>(w) : 0;
    }
    if (argc >= 7) {
        int32_t h = 0;
        napi_get_value_int32(env, args[6], &h);
        cfg.height = h > 0 ? static_cast<uint32_t>(h) : 0;
    }
    if (argc >= 8) {
        cfg.expected_fingerprint = get_utf8(env, args[7]);
    }

    bool ok = macshare::AppController::instance().connect_rdp(cfg);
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
    if (argc >= 1) {
        macshare::AppController::instance().send_clipboard(get_utf8(env, args[0]));
    }
    napi_value undef;
    napi_get_undefined(env, &undef);
    return undef;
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

} // namespace

EXTERN_C_START
static napi_value Init(napi_env env, napi_value exports) {
    napi_property_descriptor desc[] = {
        {"connect", nullptr, NapiConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"connectRdp", nullptr, NapiConnectRdp, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"disconnect", nullptr, NapiDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendPointer", nullptr, NapiSendPointer, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendScroll", nullptr, NapiSendScroll, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"clickAtCursor", nullptr, NapiClickAtCursor, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKey", nullptr, NapiSendKey, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendKeyTap", nullptr, NapiSendKeyTap, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendText", nullptr, NapiSendText, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sendClipboard", nullptr, NapiSendClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getServerClipboard", nullptr, NapiGetServerClipboard, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getLogs", nullptr, NapiGetLogs, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"requestKeyframe", nullptr, NapiRequestKeyframe, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"setAudioMuted", nullptr, NapiSetAudioMuted, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"getStats", nullptr, NapiGetStats, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshConnect", nullptr, NapiSshConnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshDisconnect", nullptr, NapiSshDisconnect, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshSend", nullptr, NapiSshSend, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshResize", nullptr, NapiSshResize, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshPollOutput", nullptr, NapiSshPollOutput, nullptr, nullptr, nullptr, napi_default, nullptr},
        {"sshGetStatus", nullptr, NapiSshGetStatus, nullptr, nullptr, nullptr, napi_default, nullptr},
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
