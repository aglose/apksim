#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
source "$ROOT/scripts/jdk.sh"
cd "$ROOT/testapks/result-fixture"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
PLATFORM="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
"$JDK/bin/javac" --release 11 -cp "$PLATFORM" -d "$OUT/classes" Client.java
"$JDK/bin/jar" cf "$OUT/in.jar" -C "$OUT/classes" .
"$JDK/bin/java" -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$PLATFORM" --output "$OUT" "$OUT/in.jar"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$PLATFORM" --manifest AndroidManifest.xml
(cd "$OUT" && zip -q -X base.apk classes.dex)
cp "$OUT/base.apk" "$ROOT/work/result-fixture.apk"
