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
"$JDK/bin/javac" --release 11 -cp "$PLATFORM" -d "$OUT/classes" Client.java Ticket.java
"$JDK/bin/jar" cf "$OUT/in.jar" -C "$OUT/classes" .
"$JDK/bin/java" -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$PLATFORM" --output "$OUT" "$OUT/in.jar"
"$BT/aapt2" compile --dir res -o "$OUT/res.zip"
"$BT/aapt2" link -o "$OUT/base.apk" -I "$PLATFORM" --manifest AndroidManifest.xml "$OUT/res.zip"
(cd "$OUT" && zip -q -X base.apk classes.dex)
cp "$OUT/base.apk" "$ROOT/work/result-fixture.apk"
# Committed beside the sources, so scripts/check-activity-results.py runs in CI without an Android SDK.
cp "$OUT/base.apk" "$ROOT/testapks/result-fixture/result-fixture.apk"
# Its test APK, for scripts/service-plugin-check.sh, compiled against the runtime's JUnit (work/lib: scripts/setup.sh).
"$JDK/bin/javac" --release 11 -cp "$PLATFORM:$OUT/classes:$ROOT/work/lib/junit-4.13.2.jar:$ROOT/work/lib/monitor-1.8.0.jar" -d "$OUT/tests" test/OutsideTest.java
"$JDK/bin/jar" cf "$OUT/test.jar" -C "$OUT/tests" .
"$JDK/bin/java" -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$PLATFORM" --classpath "$OUT/in.jar" --output "$OUT" "$OUT/test.jar"
"$BT/aapt2" link -o "$OUT/test.apk" -I "$PLATFORM" --manifest test/AndroidManifest.xml
(cd "$OUT" && zip -q -X test.apk classes.dex)
cp "$OUT/test.apk" "$ROOT/testapks/result-fixture/result-fixture-test.apk"
