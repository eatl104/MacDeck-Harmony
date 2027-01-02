# MacDeck

面向 **HarmonyOS NEXT（API 19+ / HarmonyOS 5.1.1+）** 的原生 C++ + ArkTS 全能远程桌面与终端客户端，一台手机/折叠屏即可流畅控制 **macOS、Windows 与 Linux** 设备。

## 核心特性

### 1. macOS 高性能 4:2:0 屏幕共享
- **视频硬件直出**：原生实现 Apple High Performance Screen Sharing 协议，协商单画面 8-bit 4:2:0（**HEVC / H.264**），通过鸿蒙 `OH_VideoDecoder` Surface 零拷贝硬解直出到 `<XComponent>`；支持 8 包 RTP 乱序恢复、丢包自动重发 `0x1c` 刷新 IDR，以及丢包低帧率自动降档清晰度。
- **低延迟立体声音频**：协商 Apple Mode 8 **AAC-ELD 48kHz 立体声（PT=101）**，静态集成 **Fraunhofer FDK-AAC** 解码并通过 `OHAudio` 播放；支持连接默认静音与后台自动省电暂停。
- **折叠屏 & 横竖屏自适应**：支持 **Mac 物理屏** 与 **虚拟屏**，横竖屏旋转或折叠屏展开/折叠时无缝动态调整虚拟屏比例（默认 `1.0x 原生` 清晰度）；后台切回前台采用 IDR 关键帧门控，彻底消除切换 App 时的闪屏与花屏。
- **局域网自动发现、实时延迟与 Wake-on-LAN 远程唤醒**：支持 mDNS（`_rfb._tcp`）一键发现局域网 Mac；首页主机卡片实时显示在线绿点与局域网 RTT 延迟（ms），配置 MAC 地址后离线卡片支持一键发送 **Wake-on-LAN 魔术包** 远程唤醒电脑。

### 2. Windows 远程桌面（RDP）
- 静态集成交叉编译的 **FreeRDP 2.11 + OpenSSL 3.0**（`arm64-v8a`），完整支持 **Windows 10 / 11 / Server** 的 TLS + CredSSP (NLA / NTLMv2) 安全认证。
- 自适应当前屏幕比例，全屏高帧率 GDI 渲染，内置零延迟高对比度本地叠加鼠标指针，支持自定义端口（默认 `3389`）与域 `Domain`。

### 3. 原生 SSH-2.0 交互式终端
- 纯 C++ 零第三方库自研 SSH-2.0 协议引擎（Curve25519 + AES-256-CTR / AES-128-CTR + HMAC-SHA256），同时支持 `password` 与 macOS PAM `keyboard-interactive` 自动认证。
- 内置深色等宽字体终端、ANSI 控制序列清洗、字号调节、清屏/复制、常用控制键快捷条与系统剪贴板粘贴。

### 4. 为移动与折叠屏打造的交互体验
- **全套手势体系 &「手势说明」弹窗**：
  - 触控板 & 直接点按双模式，支持 **长按后拖**（拖文件/选文字）、**三指轻点（中键）**、**双指轻点两下（显隐顶栏）**、**连 Mac 三指上滑（调度中心）/ 三指左右滑（切换桌面）**；
  - 放大画面后移动光标到边缘 **自动平移跟随**，拖选到上下边缘 **自动滚屏**。
- **左下角实时帧率波形 HUD**：隐藏顶栏时在左下角显示绿点 + 实时 `帧/秒` + 实时折线波形 + 协议标签；顶栏支持 5 秒自动折叠与一键刷帧。
- **高对比三态浮动虚拟键盘**：
  - **贴边把手**：右边缘高对比深蓝小巧把手，支持上下拖动；
  - **高对比深色磨砂悬浮胶囊**：集成 **CoreSpeechKit 语音识别**（自采 `AudioCapturer` 16kHz PCM 预缓冲防开头吞字 + 内置/会话/自定义热词 + 纠错词典 + 标点指令 + 默认先核对再发送）、快捷打字输入条、连发上下滚轮、退格/回车、右键、平台自适应快捷组合键、自定义快捷片段与 `PasteButton` 免权限粘贴；
  - **完整 3 模式全键盘**：输入 / 大字号全键盘 / F1–F12 功能键，展开时画面自动上浮避让。

### 5. 多会话保活秒切与安全文件传输
- **多会话后台保活**：Mac 屏幕共享、Windows RDP、SSH 可同时在线，点顶部「切换」面板 0 秒瞬切，互不踢下线。
- **Mac & Windows 局域网安全文件服务（免开 SSH / 免连 RDP 离线发送）**：
  - **Mac 端**：[tools/macdeck_fileserver.py](tools/macdeck_fileserver.py) 提供 5 层安全加固（HTTPS TLS 1.2+ 本地 PEM SHA-256 证书固定、32 位 Token 防爆破、白名单目录沙箱、局域网 IP 限制、2GB 上限、LaunchAgent 自启）及访达右键一键推送；
  - **Windows 端**：[tools/win_send_to_macdeck/](tools/win_send_to_macdeck/) 零依赖 PowerShell + .NET HTTPS 后台服务，连 RDP 时走 `\\tsclient\MacDeck` 共享盘秒传，**未连 RDP 时自动入队**，打开手机 MacDeck 首页即自动弹出接收。
  - 支持 **扫码 / `macdeck://pair` DeepLink 二次确认配对**、两步人工指纹对比重信证书、大文件前 64 字节头校验断点续传、20 文件批量上传与失败一键重试。
- **全链路无缝双向剪贴板**：
  - **首页快捷剪贴板卡片**：无需连远程桌面，首页直接 **读文字 / 读图片 / 推送手机剪贴板**，并支持 **最近 10 条剪贴板历史** 一键重复制或重推，多台电脑一键切换；
  - **会话中 1 步粘贴 & 实时同步**：从其他 App 切回前台自动浮出 4.5 秒「📋 粘到电脑」安全 `PasteButton` 胶囊（含回车/多行/浏览器网址均自动整段粘贴）；电脑端复制后每 2 秒增量检测（SHA-256 `rev`）并静默同步到手机（带基线保护，绝不覆盖手机刚复制的内容）。
- **原生 SFTP v3 与系统分享回传**：内置 C++ SFTP 客户端；同时注册为鸿蒙系统分享目标，图库/文件管理/浏览器可直接「分享 → MacDeck」将文件、图片、文字或网址直达电脑。

## 快速构建与运行

1. **环境要求**：DevEco Studio（HarmonyOS NEXT SDK API 19+ / 5.1.1+）与真机设备。
2. **签名与运行**：使用 DevEco Studio 打开本项目，在 `Project Structure -> Signing Configs` 配置自动签名后点击运行，或使用命令行构建：
   ```bash
   hvigorw assembleHap --no-daemon
   hdc install -r entry/build/default/outputs/default/entry-default-signed.hap
   ```
3. **远端开启服务**：
   - **macOS**：系统设置 → 通用 → 共享 → 开启「屏幕共享」（放行 TCP `5900` 与 UDP `5900–5901`）；如需 SSH 可同时开启「远程登录」。
   - **Windows**：系统设置 → 系统 → 远程桌面 → 开启「远程桌面」（默认端口 `3389`）。

## 自动化测试（CI & 本地）

仓库内置 GitHub Actions（[.github/workflows/ci.yml](.github/workflows/ci.yml)），同时可在本地运行 Python 服务端单测与 C++ 核心单测：

```bash
# Python 伴随服务单元测试
python3 -m unittest tools/test_macdeck_fileserver.py -v

# C++ 协议与密码学核心单元测试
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

- **UDP 调试日志接收**：在 App 设置页开启「UDP 调试日志」后，可在 Mac 端运行 `python3 tools/log_receiver.py`（默认端口 `15909`）查看 C++ 内部诊断日志。
- **配置导入导出**：设置页支持一键导出/导入语音、手势、快捷片段与快捷键 JSON 配置（不含主机 IP 与密码）。
- **重新交叉编译 OpenSSL + FreeRDP 静态库**：仓库已内置 `arm64-v8a` 预编译静态库，如需升级可执行 `bash tools/build_rdp_prebuilt.sh`。

## License

本项目采用 **Apache License 2.0** 开源发布（与所有内置第三方库完全兼容）。第三方依赖许可与声明详见 [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md)。
