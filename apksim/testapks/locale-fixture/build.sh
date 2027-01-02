#!/bin/bash
# Rebuilds locale-fixture.apk from src/, res/ and AndroidManifest.xml (aapt2, D8; unsigned: apksim does not check). The
# APK is committed so scripts/check-launch-locale.sh needs no Android SDK. Same tools as manifest-fixture/build.sh.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/gen" "$OUT/classes" "$OUT/dex"
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml" --java "$OUT/gen" "$OUT/res.zip"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" "$OUT/gen" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
(cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
cp "$OUT/base.apk" "$HERE/locale-fixture.apk"
echo "wrote locale-fixture.apk, build-tools $(basename "$BT")"
