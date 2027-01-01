#!/bin/bash
# Rebuilds keyboard-fixture.apk from src/ and AndroidManifest.xml (javac, aapt2, D8; unsigned: apksim does not check). The
# APK is committed beside the sources. Same tools as locale-fixture/build.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/classes" "$OUT/dex"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 30 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
(cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
cp "$OUT/base.apk" "$HERE/keyboard-fixture.apk"
echo "wrote keyboard-fixture.apk, build-tools $(basename "$BT")"
