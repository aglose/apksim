#!/bin/bash
# Builds backup-fixture.apk, the app with a backup agent and rules of its own that scripts/saved-data-check.py backs up.
# Committed beside the sources, so that the check needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
jar cf "$OUT/in.jar" -C "$OUT/classes" .
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --output "$OUT" "$OUT/in.jar"
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$HERE/AndroidManifest.xml" "$OUT/res.zip"
touch -d 2026-01-01T00:00:00Z "$OUT/classes.dex"
(cd "$OUT" && zip -q -X base.apk classes.dex)
cp "$OUT/base.apk" "$HERE/backup-fixture.apk"
echo "wrote backup-fixture.apk, build-tools $(basename "$BT")"
