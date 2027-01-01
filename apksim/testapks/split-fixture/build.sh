#!/bin/bash
# Rebuilds split-fixture.apks: an app as bundletool delivers it (splits/base-master.apk and its config splits, plus a
# feature split), from base/, feature/ and native/ (javac, D8, aapt2 and the NDK's clang; unsigned: apksim does not
# check). The archive is committed so scripts/split-fixture-check.sh needs no Android SDK or NDK.
#   base-master.apk     the app: manifest, code, default strings
#   base-de.apk         config.de: the German greeting          (aapt2 --split)
#   base-xhdpi.apk      config.xhdpi: the xhdpi density value   (aapt2 --split)
#   base-arm64_v8a.apk  config.arm64_v8a: lib/arm64-v8a/libsplitfixture.so
#   base-x86_64.apk     config.x86_64: lib/x86_64/libsplitfixture.so
#   feature-master.apk  feature: the Feature class's DEX and a sample asset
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
mkdir -p "$OUT/splits" "$OUT/res" "$OUT/gen" "$OUT/classes" "$OUT/fclasses" "$OUT/dex" "$OUT/fdex"
# Base: resources first (R.java), with the language and density values split off.
"$BT/aapt2" compile --dir "$HERE/base/res" -o "$OUT/res/res.zip"
"$BT/aapt2" link -o "$OUT/splits/base-master.apk" -I "$ANDROID_JAR" --manifest "$HERE/base/AndroidManifest.xml" \
  --java "$OUT/gen" --split "$OUT/splits/base-de.apk:de" --split "$OUT/splits/base-xhdpi.apk:xhdpi" "$OUT/res/res.zip"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/base/src" "$OUT/gen" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/base.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/base.jar"
mkdir -p "$OUT/dex/assets/sample"
printf B > "$OUT/dex/assets/sample/base"
(cd "$OUT/dex" && zip -q -X "$OUT/splits/base-master.apk" classes.dex assets/sample/base)
# Feature: its own DEX, in an APK whose manifest names the split.
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/fclasses" $(find "$HERE/feature/src" -name "*.java")
(cd "$OUT/fclasses" && jar cf "$OUT/feature.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/fdex" "$OUT/feature.jar"
"$BT/aapt2" link -o "$OUT/splits/feature-master.apk" -I "$ANDROID_JAR" --manifest "$HERE/feature/AndroidManifest.xml"
# AssetManager must list entries from both APKs and open the feature's file.
mkdir -p "$OUT/fdex/assets/sample"
printf F > "$OUT/fdex/assets/sample/feature"
(cd "$OUT/fdex" && zip -q -X "$OUT/splits/feature-master.apk" classes.dex assets/sample/feature)
# ABI splits: the library for each ABI apksim runs (arm64-v8a on a Mac, x86_64 in the Linux image), 16 KB pages.
for pair in arm64-v8a:aarch64 x86_64:x86_64; do
  abi="${pair%%:*}" arch="${pair##*:}" name="${abi//-/_}"
  mkdir -p "$OUT/abi-$name/lib/$abi"
  "$CLANG/clang" --target="$arch-linux-android29" -O2 -fPIC -shared -Wall -Werror -Wl,-z,max-page-size=16384 \
    -Wl,--build-id=none -o "$OUT/abi-$name/lib/$abi/libsplitfixture.so" "$HERE/native/splitfixture.c"
  "$CLANG/llvm-strip" --strip-unneeded "$OUT/abi-$name/lib/$abi/libsplitfixture.so"
  cat > "$OUT/abi-$name/AndroidManifest.xml" <<XML
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="dev.apksim.splitfixture"
    split="config.$name" android:isFeatureSplit="false">
    <application android:hasCode="false" />
</manifest>
XML
  "$BT/aapt2" link -o "$OUT/splits/base-$name.apk" -I "$ANDROID_JAR" --manifest "$OUT/abi-$name/AndroidManifest.xml"
  (cd "$OUT/abi-$name" && zip -q -X -r "$OUT/splits/base-$name.apk" lib)
done
rm -f "$HERE/split-fixture.apks"
(cd "$OUT" && zip -q -X -r "$HERE/split-fixture.apks" splits)
echo "wrote split-fixture.apks ($(cd "$OUT/splits" && ls | tr '\n' ' ')), build-tools $(basename "$BT")"
