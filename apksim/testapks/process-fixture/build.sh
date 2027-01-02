#!/bin/bash
# Rebuilds process-fixture.apk from src/ and AndroidManifest.xml (aidl, D8, aapt2; unsigned: apksim does not check). The
# APK and its instrumentation tests are committed so the checks need no Android SDK. Rebuild after scripts/setup.sh.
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

# As for manifest-fixture, the test APK uses the runtime's JUnit and InstrumentationRegistry.
ROOT="$(cd "$HERE/../.." && pwd)"
javac --release 11 -nowarn -cp "$ANDROID_JAR:$OUT/classes:$ROOT/work/lib/junit-4.13.2.jar:$ROOT/work/lib/monitor-1.8.0.jar" \
  -d "$OUT/testclasses" $(find "$HERE/test/src" -name "*.java")
(cd "$OUT/testclasses" && jar cf "$OUT/test.jar" .)
rm -f "$OUT/dex/classes.dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" \
  --output "$OUT/dex" "$OUT/test.jar"
"$BT/aapt2" link -o "$OUT/test.apk" -I "$ANDROID_JAR" --manifest "$HERE/test/AndroidManifest.xml"
(cd "$OUT/dex" && zip -q -X "$OUT/test.apk" classes.dex)
cp "$OUT/test.apk" "$HERE/process-fixture-test.apk"
echo "wrote process-fixture-test.apk, build-tools $(basename "$BT")"
