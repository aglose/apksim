#!/bin/bash
# Rebuilds graphics-fixture.apk with javac, D8 and aapt2; unsigned: apksim does not check. The APK is committed so
# art/test/.../DrawingTest.java needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/classes" "$OUT/dex"
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
"$BT/aapt2" link --min-sdk-version 29 --target-sdk-version 36 -o "$OUT/graphics-fixture.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml" --java "$OUT/gen" "$OUT/res.zip"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" "$OUT/gen" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 29 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
(cd "$OUT/dex" && zip -q -X "$OUT/graphics-fixture.apk" classes.dex)
cp "$OUT/graphics-fixture.apk" "$HERE/graphics-fixture.apk"
echo "wrote graphics-fixture.apk, build-tools $(basename "$BT")"
