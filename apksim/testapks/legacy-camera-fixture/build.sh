#!/bin/bash
# Rebuild the unsigned APK used by art-check.py.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
tools="$(ls -d "$sdk"/build-tools/* | sort -V | tail -1)"
android="$sdk/platforms/android-36/android.jar"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
javac --release 11 -cp "$android" -d "$out/classes" Main.java
jar cf "$out/app.jar" -C "$out/classes" .
java -cp "$tools/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$android" --output "$out" "$out/app.jar"
"$tools/aapt2" link -o "$out/app.apk" -I "$android" --manifest AndroidManifest.xml
(cd "$out" && zip -q -X app.apk classes.dex)
cp "$out/app.apk" legacy-camera-fixture.apk
