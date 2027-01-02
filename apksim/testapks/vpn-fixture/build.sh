#!/bin/bash
# Rebuilds vpn-fixture.apk with javac, D8 and aapt2; unsigned: apksim does not check. The APK is committed so
# scripts/vpn-live-check.sh needs no Android SDK in CI.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT/classes" "$OUT/dex"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 29 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
"$BT/aapt2" link -o "$OUT/vpn-fixture.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml"
python3 -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "a") as z:
    z.write(sys.argv[2], "classes.dex")' "$OUT/vpn-fixture.apk" "$OUT/dex/classes.dex"
cp "$OUT/vpn-fixture.apk" "$HERE/vpn-fixture.apk"
echo "wrote vpn-fixture.apk, build-tools $(basename "$BT")"
