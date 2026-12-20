#!/bin/bash
# 编译 Go 核心（gomobile）和 APK。
#   ./build.sh            调试版
#   ./build.sh install    调试版并装到连着的设备上
set -euo pipefail
cd "$(dirname "$0")"
[ -f env.sh ] && source env.sh # 本机的 JAVA_HOME、ANDROID_HOME、PATH
fail() { echo "$1" >&2; exit 1; }
command -v go >/dev/null || fail "找不到 go"
[ -n "${ANDROID_HOME:-}" ] || fail "没有设 ANDROID_HOME"
if [ -z "${ANDROID_NDK_HOME:-}" ]; then
  ANDROID_NDK_HOME=$(ls -d "$ANDROID_HOME"/ndk/* 2>/dev/null | sort -V | tail -1)
fi
export ANDROID_NDK_HOME

mkdir -p app/libs build/bin
(cd core && GOBIN="$PWD/../build/bin" go install golang.org/x/mobile/cmd/gomobile golang.org/x/mobile/cmd/gobind)
export PATH="$PWD/build/bin:$PATH"
(cd core && gomobile bind -target=android/arm64 -androidapi 29 -javapkg=io.github.zyang2688.tailsend -trimpath -ldflags="-s -w" -o ../app/libs/core.aar .)
./gradlew --console=plain assembleDebug
apk=app/build/outputs/apk/debug/app-debug.apk
ls -la "$apk"
if [ "${1:-}" = install ]; then
  adb install -r "$apk"
fi
