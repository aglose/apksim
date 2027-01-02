#!/bin/bash
# Rebuilds nativeactivity-fixture.apk (AndroidManifest.xml and lib/{arm64-v8a,x86_64}/*.so)
# with aapt2 and the NDK's clang. Unsigned: apksim does not check. The APK is committed so
# scripts/nativeactivity-check.py needs no Android SDK or NDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
NDK="${ANDROID_NDK_HOME:-$( (ls -d "$SDK"/ndk/* 2>/dev/null || true) | sort -V | tail -1)}"
[ -d "$NDK" ] || { echo "no Android NDK under $SDK/ndk (install one, or set ANDROID_NDK_HOME)" >&2; exit 1; }
CLANG="$(ls -d "$NDK"/toolchains/llvm/prebuilt/*/bin | head -1)"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/lib/arm64-v8a" "$OUT/lib/x86_64"
for pair in arm64-v8a:aarch64 x86_64:x86_64; do
  abi="${pair%%:*}" arch="${pair##*:}"
  # 16 KB pages and no build paths inside.
  for name in nativeactivityfixture nativewindowfixture; do
    libs=()
    [ "$name" = nativewindowfixture ] && libs=(-landroid -lEGL -lGLESv2)
    "$CLANG/clang" --target="$arch-linux-android29" -O2 -fPIC -shared -Wall -Werror \
      -Wl,-z,max-page-size=16384 -Wl,--build-id=none \
      -o "$OUT/lib/$abi/lib$name.so" "$HERE/native/$name.c" ${libs[@]+"${libs[@]}"}
    "$CLANG/llvm-strip" --strip-unneeded "$OUT/lib/$abi/lib$name.so"
  done
done
"$BT/aapt2" link -o "$OUT/nativeactivity-fixture.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml"
(cd "$OUT" && zip -q -X -r nativeactivity-fixture.apk lib)
cp "$OUT/nativeactivity-fixture.apk" "$HERE/nativeactivity-fixture.apk"
echo "wrote nativeactivity-fixture.apk, build-tools $(basename "$BT"), NDK $(basename "$NDK")"
