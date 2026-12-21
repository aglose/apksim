#!/bin/bash
# Rebuilds fixture.dex from src/ with R8 (release mode), as a minified app's code is built, and fixture-d8-debug.dex
# with D8 (debug): see src/fixture/Checks.java and scripts/check-translator.sh. The .dex files are committed so the
# check needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 11 -nowarn -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
javac --release 11 -nowarn -d "$OUT/multiclasses" $(find "$HERE/src-multi" -name "*.java")
java -cp "$HERE/../../work/lib/*" "$HERE/RetargetSuper.java" "$OUT/classes"
java -cp "$HERE/../../work/lib/*" "$HERE/RetargetSuper.java" "$OUT/multiclasses"
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
# The multi-DEX fixture: the superclass and its interface in classes2.dex, the class calling through them in classes.dex.
(cd "$OUT/multiclasses" && jar cf "$OUT/lib.jar" fixture/MultiLib*.class && jar cf "$OUT/multi.jar" fixture/MultiImpl*.class)
mkdir -p "$OUT/m1" "$OUT/m2"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --classpath "$OUT/lib.jar" --output "$OUT/m1" "$OUT/multi.jar"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/m2" "$OUT/lib.jar"
cp "$OUT/m1/classes.dex" "$HERE/multidex/classes.dex"
cp "$OUT/m2/classes.dex" "$HERE/multidex/classes2.dex"
mkdir -p "$OUT/dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.R8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --pg-conf "$HERE/rules.pro" --output "$OUT/dex" "$OUT/in.jar"
cp "$OUT/dex/classes.dex" "$HERE/fixture.dex"
# The same code through D8 in debug mode, as a debug app or test APK dexes its libraries: paths share one return inside
# a try range (the shape of AndroidX's LocationManagerCompat), which R8 and D8's release mode duplicate.
mkdir -p "$OUT/d8"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/d8" "$OUT/in.jar"
cp "$OUT/d8/classes.dex" "$HERE/fixture-d8-debug.dex"
echo "wrote fixture.dex (R8) and fixture-d8-debug.dex (D8 debug), build-tools $(basename "$BT")"

mkdir -p "$OUT/stack-trace/classes" "$OUT/stack-trace/dex"
javac --release 11 -d "$OUT/stack-trace/classes" "$HERE/stack-trace/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/stack-trace/dex" "$OUT/stack-trace/classes"/fixture/*.class
cp "$OUT/stack-trace/dex/classes.dex" "$HERE/stack-trace.dex"

# One straight-line block, with invoke/move-result pairs across the chunk boundaries. Generate the
# repetition here so the source stays small. Each increment must see the previous write.
mkdir -p "$OUT/long"
{
  echo 'package fixture; public class Checks {'
  echo '  static int inc(int n) { return n + 1; }'
  echo '  static void update(int[] a) {'
  for ((i=0; i<6000; i++)); do echo '    a[0] = inc(a[0]);'; done
  echo '  }'
  echo '  public static String run() { int[] a = {0}; update(a); return a[0] == 6000 ? "" : "wrong sum: " + a[0]; }'
  echo '}'
} > "$OUT/Checks.java"
javac --release 8 -nowarn -g:none -d "$OUT/long" "$OUT/Checks.java"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --debug --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/long" "$OUT/long/fixture/Checks.class"
cp "$OUT/long/classes.dex" "$HERE/long-block.dex"
