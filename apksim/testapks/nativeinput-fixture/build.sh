#!/bin/bash
# ART's ARM64-only NativeActivity input fixture. No Java or signing step.
set -euo pipefail
cd "$(dirname "$0")"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
NDK="${ANDROID_NDK_HOME:-$SDK/ndk/29.0.14206865}"
tools=("$NDK"/toolchains/llvm/prebuilt/*/bin)
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
mkdir -p "$out/lib/arm64-v8a"
so=lib/arm64-v8a/libmain.so
"${tools[0]}/clang" --target=aarch64-linux-android29 -O2 -Wall -Werror -fPIC -shared \
    -Wl,-z,max-page-size=16384 -Wl,--build-id=none -Wl,-s -o "$out/$so" input.c -landroid
"$SDK/build-tools/36.0.0/aapt2" link -o "$out/input.apk" -I "$SDK/platforms/android-36/android.jar" --manifest AndroidManifest.xml
(cd "$out" && TZ=UTC touch -t 200001010000 "$so" && TZ=UTC zip -q -X input.apk "$so")
cp "$out/input.apk" nativeinput-fixture.apk
