#!/bin/bash
# Rebuilds view-fixture.apk from src/ and AndroidManifest.xml (D8, aapt2; unsigned: apksim does not check). The APK
# is committed so the checks need no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/gen"
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml" --java "$OUT/gen" --auto-add-overlay "$OUT/res.zip"
javac --release 11 -XDstringConcat=inline -nowarn -Xlint:none -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" "$OUT/gen" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
mkdir -p "$OUT/dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
(cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
cp "$OUT/base.apk" "$HERE/view-fixture.apk"
echo "wrote view-fixture.apk, build-tools $(basename "$BT")"
