#!/bin/bash
# Rebuilds gaps-fixture.apk (AndroidManifest.xml) and gaps-fixture-quiet.apk (quiet/AndroidManifest.xml, the same code
# and library) with javac, D8, aapt2 and the NDK's clang; unsigned: apksim does not check. The APKs are committed so
# scripts/known-gaps-check.py needs no Android SDK or NDK.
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
mkdir -p "$OUT/classes" "$OUT/dex"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
for pair in arm64-v8a:aarch64 x86_64:x86_64; do
  abi="${pair%%:*}" arch="${pair##*:}"
  mkdir -p "$OUT/dex/lib/$abi"
  # Undefined symbols are the point (no -Wl,-z,defs). 16 KB pages, and no build paths inside.
  "$CLANG/clang" --target="$arch-linux-android29" -O2 -fPIC -shared -Wall -Werror -Wl,-z,max-page-size=16384 \
    -Wl,--build-id=none -o "$OUT/dex/lib/$abi/libgapsfixture.so" "$HERE/native/gapsfixture.c" -ldl
  "$CLANG/clang" --target="$arch-linux-android29" -O2 -fPIC -shared -Wall -Werror -Wl,-z,max-page-size=16384 \
    -Wl,--build-id=none -o "$OUT/dex/lib/$abi/libgapsgles.so" "$HERE/native/gapsgles.c" -lEGL -lGLESv3
  "$CLANG/llvm-strip" --strip-unneeded "$OUT/dex/lib/$abi"/*.so
done
for v in gaps-fixture:AndroidManifest.xml gaps-fixture-quiet:quiet/AndroidManifest.xml; do
  apk="${v%%:*}.apk"
  "$BT/aapt2" link -o "$OUT/$apk" -I "$ANDROID_JAR" --manifest "$HERE/${v#*:}"
  (cd "$OUT/dex" && zip -q -X -r "$OUT/$apk" classes.dex lib)
  cp "$OUT/$apk" "$HERE/$apk"
done
echo "wrote gaps-fixture.apk and gaps-fixture-quiet.apk, build-tools $(basename "$BT"), NDK $(basename "$NDK")"
