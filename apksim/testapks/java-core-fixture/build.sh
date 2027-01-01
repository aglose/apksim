#!/bin/bash
# Rebuilds java-core.dex from src/ with D8 (debug, so that stack traces have lines), for art/test's JavaCoreTest.
# The .dex is committed so the test needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 11 -g -nowarn -encoding UTF-8 -cp "$ANDROID_JAR" -d "$OUT/classes" "$HERE"/src/fixture/*.java
# What the plain Java part expects is what a JVM does.
java -cp "$OUT/classes" fixture.Lang
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT" "$OUT"/classes/fixture/*.class
cp "$OUT/classes.dex" "$HERE/java-core.dex"
