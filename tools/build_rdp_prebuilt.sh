#!/usr/bin/env bash
# Reproducible cross-compilation script for OpenSSL 3.0.15 + FreeRDP 2.11.7 (HarmonyOS arm64-v8a)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
OHOS_NATIVE="${OHOS_NATIVE:-/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/native}"
OUT_DIR="$REPO_ROOT/entry/src/main/cpp/third_party/rdp_prebuilt"
WORK_DIR="${WORK_DIR:-/tmp/macdeck_rdp_build}"

OPENSSL_TAG="openssl-3.0.15"
FREERDP_TAG="2.11.7"
JOBS="$(sysctl -n hw.ncpu 2>/dev/null || nproc || echo 4)"

mkdir -p "$WORK_DIR" "$OUT_DIR"

if [ ! -d "$WORK_DIR/openssl" ]; then
  git clone --depth 1 --branch "$OPENSSL_TAG" https://github.com/openssl/openssl.git "$WORK_DIR/openssl"
fi
if [ ! -d "$WORK_DIR/freerdp" ]; then
  git clone --depth 1 --branch "$FREERDP_TAG" https://github.com/FreeRDP/FreeRDP.git "$WORK_DIR/freerdp"
fi

echo "==> Building OpenSSL ($OPENSSL_TAG) for arm64-v8a..."
cd "$WORK_DIR/openssl"
export CC="$OHOS_NATIVE/llvm/bin/clang --target=aarch64-linux-ohos --sysroot=$OHOS_NATIVE/sysroot"
export AR="$OHOS_NATIVE/llvm/bin/llvm-ar"
export RANLIB="$OHOS_NATIVE/llvm/bin/llvm-ranlib"
./Configure linux-aarch64 no-shared no-tests no-ui-console no-async no-dso enable-legacy -fPIC \
  --prefix="$OUT_DIR" --openssldir="$OUT_DIR/ssl"
make -j"$JOBS" build_libs
make install_dev

echo "==> Building FreeRDP ($FREERDP_TAG) for arm64-v8a..."
rm -rf "$WORK_DIR/freerdp_build"
mkdir -p "$WORK_DIR/freerdp_build"
cd "$WORK_DIR/freerdp_build"
"$OHOS_NATIVE/build-tools/cmake/bin/cmake" "$WORK_DIR/freerdp" \
  -G Ninja \
  -DCMAKE_MAKE_PROGRAM="$OHOS_NATIVE/build-tools/cmake/bin/ninja" \
  -DCMAKE_TOOLCHAIN_FILE="$OHOS_NATIVE/build/cmake/ohos.toolchain.cmake" \
  -DOHOS_ARCH=arm64-v8a \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_INSTALL_PREFIX="$OUT_DIR" \
  -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
  -DOPENSSL_ROOT_DIR="$OUT_DIR" \
  -DOPENSSL_INCLUDE_DIR="$OUT_DIR/include" \
  -DOPENSSL_CRYPTO_LIBRARY="$OUT_DIR/lib/libcrypto.a" \
  -DOPENSSL_SSL_LIBRARY="$OUT_DIR/lib/libssl.a" \
  -DWITH_CLIENT=ON -DWITH_CLIENT_COMMON=ON -DWITH_CLIENT_SDL=OFF \
  -DWITH_SERVER=OFF -DWITH_SAMPLE=OFF -DWITH_MANPAGES=OFF \
  -DWITH_X11=OFF -DWITH_WAYLAND=OFF -DWITH_ALSA=OFF -DWITH_PULSE=OFF \
  -DWITH_OSS=OFF -DWITH_CUPS=OFF -DWITH_PCSC=OFF -DWITH_FFMPEG=OFF \
  -DWITH_SWSCALE=OFF -DWITH_CAIRO=OFF -DWITH_JPEG=OFF -DWITH_GSM=OFF \
  -DWITH_LAME=OFF -DWITH_FAAD2=OFF -DWITH_FAAC=OFF -DWITH_SOXR=OFF \
  -DWITH_OPENH264=OFF -DWITH_LIBSYSTEMD=OFF -DWITH_KRB5=OFF -DWITH_FUSE=OFF \
  -DWITH_GSTREAMER_1_0=OFF -DWITH_GSTREAMER_0_10=OFF -DWITH_DSP_FFMPEG=OFF \
  -DWITH_CHANNELS=ON -DBUILTIN_CHANNELS=ON \
  -DCHANNEL_URBDRC=OFF -DCHANNEL_TSMF=OFF -DCHANNEL_RDPSND=OFF -DCHANNEL_AUDIN=OFF \
  -DCHANNEL_PRINTER=OFF -DCHANNEL_SERIAL=OFF -DCHANNEL_PARALLEL=OFF \
  -DCHANNEL_SMARTCARD=OFF -DCHANNEL_DRIVE=OFF -DCHANNEL_VIDEO=OFF \
  -DWITH_NEON=ON \
  -DCMAKE_C_FLAGS="-fPIC -Wno-deprecated-declarations -Wno-unused-command-line-argument"
"$OHOS_NATIVE/build-tools/cmake/bin/ninja" -j"$JOBS" freerdp-client freerdp winpr
"$OHOS_NATIVE/build-tools/cmake/bin/ninja" install

# Remove host-specific pkgconfig/cmake files containing absolute paths
rm -rf "$OUT_DIR/lib/pkgconfig" "$OUT_DIR/lib/cmake"
echo "==> Done! Prebuilt libraries installed to $OUT_DIR/lib"
