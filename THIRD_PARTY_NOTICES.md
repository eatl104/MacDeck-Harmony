# Third-Party Licenses & Notices

This project incorporates the following third-party open-source components:

## 1. FreeRDP (2.11.7)
- **Website**: https://www.freerdp.com/
- **License**: Apache License 2.0
- **Usage**: Statically linked (`libfreerdp2.a`, `libfreerdp-client2.a`, `libwinpr2.a`) for Windows Remote Desktop Protocol (RDP) connectivity with TLS and CredSSP/NLA authentication.

## 2. OpenSSL (3.0.15)
- **Website**: https://www.openssl.org/
- **License**: Apache License 2.0
- **Usage**: Statically linked (`libssl.a`, `libcrypto.a`) to provide TLS 1.2/1.3 and cryptographic primitives required by FreeRDP.

## 3. Fraunhofer FDK AAC
- **Website**: https://github.com/mstorsjo/fdk-aac
- **License**: Software License for The Fraunhofer FDK AAC Codec Library for Android (see `entry/src/main/cpp/third_party/fdk-aac/NOTICE`)
- **Usage**: Statically linked for decoding Apple Screen Sharing Mode 8 AAC-ELD 48kHz stereo audio.
- **Note**: The Fraunhofer FDK AAC license is a permissive license compatible with Apache-2.0 / MIT, **not** compatible with GPL. Redistributors should retain the `NOTICE` file and review applicable AAC patent licensing requirements for their jurisdiction and use case.
