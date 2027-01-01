#!/bin/bash
# Rebuilds art/res/dev/apksim/art/kit.dex from src/ with D8: platform classes that are plain Java (android.util
# collections, JSON and the like), which the ART engine runs as it runs the app. They are this project's own code,
# written to the documented behaviour. The .dex is committed so that building the engine needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
# The Mac CI runner has no Android SDK. Record both inputs and output when D8 runs so it can
# catch a forgotten rebuild without comparing bytecode produced by different SDK versions.
cd "$HERE"
# The home screen for widgets is one source for both engines.
SHARED="../../runtime/src/main/java/dev/apksim/WidgetScreen.java ../../runtime/src/main/java/dev/apksim/JsonOut.java"
DEX=../res/dev/apksim/art/kit.dex
# The guest half of plugins with art=dex, with the API they implement. Only a launch with such a plugin loads it.
PLUGIN_SRC="plugin ../../runtime/src/main/java/dev/apksim/plugin"
PLUGIN_DEX=../res/dev/apksim/art/plugin.dex
fingerprint() {
  find src $SHARED "$DEX" $PLUGIN_SRC "$PLUGIN_DEX" -type f \( -name '*.java' -o -name '*.dex' \) -print0 |
    xargs -0 shasum -a 256 | LC_ALL=C sort | shasum -a 256
}
if [[ "${1:-}" == --check ]]; then
  [[ "$(fingerprint)" == "$(<kit.sha256)" ]] || { echo "Rebuild kit.dex and plugin.dex with art/kit/build.sh" >&2; exit 1; }
  exit 0
fi
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
# JDK 24 or newer: older compilers lose a source named like a nested class (A$B.java) once they read A from the SDK.
"${APKSIM_JDK:+$APKSIM_JDK/bin/}javac" --release 17 -g:source,lines -nowarn -encoding UTF-8 -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name '*.java') $SHARED
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT" $(find "$OUT/classes" -name '*.class')
# D8's own helper classes, which records bring, would hide an app's copies: R8 merges the app's methods into them.
if LC_ALL=C grep -q "Lcom/android/tools/r8/" "$OUT/classes.dex"; then echo "kit classes must not use records" >&2; exit 1; fi
cp "$OUT/classes.dex" "$DEX"
# Level 36 keeps records as they are, without D8's helper classes.
"${APKSIM_JDK:+$APKSIM_JDK/bin/}javac" --release 17 -g:source,lines -nowarn -encoding UTF-8 -cp "$ANDROID_JAR" -d "$OUT/plugin" $(find $PLUGIN_SRC -name '*.java')
mkdir "$OUT/plugin-dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 36 --lib "$ANDROID_JAR" \
  --output "$OUT/plugin-dex" $(find "$OUT/plugin" -name '*.class')
if LC_ALL=C grep -q "Lcom/android/tools/r8/" "$OUT/plugin-dex/classes.dex"; then echo "plugin classes need no D8 helpers" >&2; exit 1; fi
cp "$OUT/plugin-dex/classes.dex" "$PLUGIN_DEX"
fingerprint > kit.sha256
