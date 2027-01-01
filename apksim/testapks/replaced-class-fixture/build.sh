#!/bin/bash
# Rebuilds replaced-class-fixture.apk from src/ and AndroidManifest.xml (D8, aapt2; unsigned: apksim does not check). The APK
# is committed so scripts/replaced-class-check.sh needs no Android SDK. So is its test APK, which is compiled against the
# runtime's JUnit (work/lib: scripts/setup.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
ROOT="$(cd "$HERE/../.." && pwd)"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
mkdir -p "$OUT/dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
package() {  # MANIFEST APK
  "$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$1"
  (cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
  cp "$OUT/base.apk" "$HERE/$2"
  echo "wrote $2, build-tools $(basename "$BT")"
}
package "$HERE/AndroidManifest.xml" replaced-class-fixture.apk
# The test APK: its own class only.
javac --release 11 -nowarn -cp "$ANDROID_JAR:$OUT/classes:$ROOT/work/lib/junit-4.13.2.jar:$ROOT/work/lib/monitor-1.8.0.jar" \
  -d "$OUT/testclasses" $(find "$HERE/test/src" -name "*.java")
(cd "$OUT/testclasses" && jar cf "$OUT/test.jar" .)
rm -f "$OUT/dex/classes.dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --classpath "$OUT/in.jar" \
  --output "$OUT/dex" "$OUT/test.jar"
package "$HERE/test/AndroidManifest.xml" replaced-class-fixture-test.apk
