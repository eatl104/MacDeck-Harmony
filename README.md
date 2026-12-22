# MacDeck

面向 **HarmonyOS NEXT（API 19+ / HarmonyOS 5.1.1+）** 的原生 C++ + ArkTS 全能远程桌面与终端客户端，一台手机/折叠屏即可流畅控制 **macOS、Windows 与 Linux** 设备。

## 核心特性

### 1. macOS 高性能 4:2:0 屏幕共享
- **视频硬件直出**：原生实现 Apple High Performance Screen Sharing 协议，协商单画面 8-bit 4:2:0（**HEVC / H.264**），通过鸿蒙 `OH_VideoDecoder` Surface 零拷贝硬解直出到 `<XComponent>`；支持 8 包 RTP 乱序恢复与丢包自动重发 `0x1c` 刷新 IDR。
- **低延迟立体声音频**：协商 Apple Mode 8 **AAC-ELD 48kHz 立体声（PT=101）**，静态集成 **Fraunhofer FDK-AAC** 解码并通过 `OHAudio` 播放；支持连接默认静音与一键切换。
- **折叠屏自适应**：支持 **Mac 物理屏** 与 **虚拟屏**（自动适配折叠屏展开/折叠分辨率，默认 `1.0x 原生` 清晰度）。
- **局域网自动发现**：支持 mDNS（`_rfb._tcp`）一键发现局域网 Mac。

### 2. Windows 远程桌面（RDP）
- 静态集成交叉编译的 **FreeRDP 2.11 + OpenSSL 3.0**（`arm64-v8a`），完整支持 **Windows 10 / 11 / Server** 的 TLS + CredSSP (NLA / NTLMv2) 安全认证。
- 自适应当前屏幕比例，全屏高帧率 GDI 渲染，内置零延迟高对比度本地叠加鼠标指针，支持自定义端口（默认 `3389`）与域 `Domain`。

### 3. 原生 SSH-2.0 交互式终端
- 纯 C++ 零第三方库自研 SSH-2.0 协议引擎（Curve25519 + AES-256-CTR / AES-128-CTR + HMAC-SHA256），同时支持 `password` 与 macOS PAM `keyboard-interactive` 自动认证。
- 内置深色等宽字体终端、ANSI 控制序列清洗、字号调节、清屏/复制、常用控制键快捷条（`Esc / Tab / ^C / ^D / ^Z / ^L / 方向键`）与系统剪贴板粘贴。

### 4. 为移动与折叠屏打造的交互体验
- **简洁卡片式首页**：按 **Mac 屏幕共享 / RDP / SSH** 分组管理多主机，支持搜索、一键 ⚡ 直连与 `@kit.AssetStoreKit` 加密密码保存；全部高级选项收纳于独立「设置」页。
- **双触控模式**：支持模拟触控板（灵敏度 50%–300%、双指滚轮 50%–2000% 默认 1000%、反转滚轮）与直接触控（长按右键），以及双指捏合缩放与防误触只读模式。
- **三态浮动虚拟键盘**：
  - **贴边把手**：右边缘低透明度小巧把手，支持上下拖动，完全不遮挡画面；
  - **底部磨砂悬浮胶囊**：集成 **HarmonyOS 原生实时语音直输**（`@kit.CoreSpeechKit` 长语音识别，不弹键盘说完自动发送，录音时自动静音远端音频防回声）、**快捷打字输入条**、**高速连发上下滚轮**、**退格/回车**、**鼠标右键**、**远端粘贴快捷键（`⌘V` / `Ctrl+V`）** 与 **`PasteButton` 剪贴板直传**；
  - **完整 3 模式全键盘**：输入 / 大字号全键盘 / F1–F12 功能键，展开时画面自动上浮避让。

### 5. 多会话保活秒切与双向文件传输
- **多会话后台保活**：Mac 屏幕共享、Windows RDP、SSH 可同时在线，点顶部「切换」面板 0 秒瞬切，互不踢下线。
- **Mac 安全文件服务（免开 SSH）**：`tools/macdeck_fileserver.py` 提供 5 层安全加固（HTTPS TLS 1.2+ 证书固定 TOFU、32 位 Token + 防爆破限流、白名单目录沙箱、局域网 IP 限制、2GB 上传上限与 LaunchAgent 自启），配套访达右键快速操作一键推送到手机，支持大文件流式传输与批量保存。
- **Windows RDP 共享盘与右键插件**：内置 FreeRDP `rdpdr` 驱动器映射（`\\tsclient\MacDeck`）及 [tools/win_send_to_macdeck/](tools/win_send_to_macdeck/) 资源管理器右键插件，免开 SSH 双向互传。
- **原生 SFTP v3 与系统分享回传**：内置 C++ SFTP 客户端；同时注册为鸿蒙系统分享目标，图库/文件管理选中图片或文件可直接「分享 → MacDeck」流式回传电脑。

## 快速构建与运行

1. **环境要求**：DevEco Studio（HarmonyOS NEXT SDK API 19+ / 5.1.1+）与真机设备。
2. **签名与运行**：使用 DevEco Studio 打开本项目，在 `Project Structure -> Signing Configs` 配置自动签名后点击运行，或使用命令行构建：
   ```bash
   hvigorw assembleHap --no-daemon
   hdc install entry/build/default/outputs/default/entry-default-signed.hap
   ```
3. **远端开启服务**：
   - **macOS**：系统设置 → 通用 → 共享 → 开启「屏幕共享」（放行 TCP `5900` 与 UDP `5900–5901`）；如需 SSH 可同时开启「远程登录」。
   - **Windows**：系统设置 → 系统 → 远程桌面 → 开启「远程桌面」（默认端口 `3389`）。

## 本地 C++ 核心单元测试

```bash
clang++ -std=c++17 -O2 -Ientry/src/main/cpp \
  entry/src/main/cpp/crypto_primitives.cpp \
  entry/src/main/cpp/srtp_enc1103.cpp \
  entry/src/main/cpp/rtp_depacketizer.cpp \
  entry/src/main/cpp/media_offer.cpp \
  entry/src/main/cpp/audio_player.cpp \
  entry/src/main/cpp/apple_hp_client.cpp \
  entry/src/main/cpp/ssh_client.cpp \
  tests/test_core.cpp -lz -o /tmp/test_macshare && /tmp/test_macshare
```

## 调试与重编第三方库

- **UDP 调试日志接收**：在 App 设置页开启「UDP 调试日志」后，可在 Mac 端运行以下命令实时查看 C++ 内部诊断日志（默认端口 `15909`）：
  ```bash
  python3 tools/log_receiver.py
  ```
- **重新交叉编译 OpenSSL + FreeRDP 静态库**：仓库已内置 `arm64-v8a` 预编译静态库，如需升级或自行重新编译，可执行：
  ```bash
  bash tools/build_rdp_prebuilt.sh
  ```

## License

本项目建议采用 **Apache License 2.0** 开源发布（与所有内置第三方库完全兼容）。第三方依赖许可与声明详见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
