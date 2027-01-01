#!/bin/bash
# Rebuilds vm.dex from src/ with D8 (release), for art/test's VmTest and scripts/art-bench.py. The .dex is
# committed so neither needs an Android SDK. No debug info: the interpreter does not read it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 11 -nowarn -g:none -encoding UTF-8 -d "$OUT/classes" "$HERE"/src/fixture/*.java "$HERE"/src/fixture/other/*.java
# What the fixture prints on a JVM is what the engine must answer.
java -cp "$OUT/classes" fixture.Semantics > "$HERE/expected.txt"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT" "$OUT"/classes/fixture/*.class "$OUT"/classes/fixture/other/*.class
cp "$OUT/classes.dex" "$HERE/vm.dex"
# The same code with its lambdas and string templates left as call sites (invoke-custom).
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --no-desugaring --lib "$ANDROID_JAR" \
  --output "$OUT" "$OUT"/classes/fixture/Semantics*.class "$OUT"/classes/fixture/other/*.class
cp "$OUT/classes.dex" "$HERE/dynamic.dex"
# Faults has classes whose parents are left out, so that it says what an app does without an optional library.
javac --release 11 -nowarn -g:none -encoding UTF-8 -d "$OUT/faults" "$HERE"/src/faults/*.java
rm "$OUT"/faults/faults/Missing*.class
java -cp "$OUT/faults" faults.Faults > "$HERE/faults.txt"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT" "$OUT"/faults/faults/*.class
cp "$OUT/classes.dex" "$HERE/faults.dex"
