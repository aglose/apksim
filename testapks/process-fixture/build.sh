#!/bin/bash
# Rebuilds process-fixture.apk from src/ and AndroidManifest.xml (aidl, D8, aapt2; unsigned: apksim does not check). The
# APK is committed so scripts/app-processes-check.sh needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/gen" "$OUT/dex"
for f in "$HERE"/src/dev/apksim/processes/*.aidl; do  # one at a time: a second file would be the first one's output
  "$BT/aidl" -I"$HERE/src" -p"$SDK/platforms/android-36/framework.aidl" -o"$OUT/gen" "$f"
done
javac --release 17 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" "$OUT/gen" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml"
(cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
cp "$OUT/base.apk" "$HERE/process-fixture.apk"
echo "wrote process-fixture.apk, build-tools $(basename "$BT")"
