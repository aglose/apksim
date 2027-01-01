#!/bin/bash
# Rebuild the unsigned APK with Android SDK 36. Tests use the checked-in copy.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
bt="${BUILD_TOOLS:-$(ls -d "$sdk"/build-tools/* | sort -V | tail -1)}"
platform="${ANDROID_JAR:-$sdk/platforms/android-36/android.jar}"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
mkdir "$out/classes" "$out/dex"
javac --release 11 -nowarn -cp "$platform" -d "$out/classes" ./*.java
jar cf "$out/app.jar" -C "$out/classes" .
java -cp "${D8_JAR:-$bt/lib/d8.jar}" com.android.tools.r8.D8 --release --min-api 26 --lib "$platform" --output "$out/dex" "$out/app.jar"
"$bt/aapt2" link -o "$out/issues-fixture.apk" -I "$platform" --manifest AndroidManifest.xml
(cd "$out/dex" && zip -q -X "$out/issues-fixture.apk" classes.dex)
cp "$out/issues-fixture.apk" .
