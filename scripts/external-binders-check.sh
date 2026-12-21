#!/bin/bash
# End-to-end verification of ExternalBinders inside a live apksim instance:
#   - idle fast-path on ordinary launch
#   - multi-caller synthetic PackageInfo merging (signatures + higher versionCode)
#   - PackageManager.resolveService / queryIntentServices discovery without eager factory call
#   - Context.bindService / unbindService delivery and null-binder failure handling
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK"

APK="${1:-$ROOT/testapks/library-fixture/library-fixture.apk}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-extbind-check.XXXXXX")"
PORT=17660
"$ROOT/apksim" --headless --control "$PORT" "$APK" >"$TMP/run.log" 2>&1 &
PID=$!
trap 'python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; wait "$PID" 2>/dev/null || true; rm -rf "$TMP"' EXIT

for _ in $(seq 1 60); do
  if python3 "$ROOT/scripts/ctl.py" "@$PORT" ping >/dev/null 2>&1; then break; fi
  sleep 0.5
done

OUT="$(python3 "$ROOT/scripts/drive.py" "$PORT" 'selftest external-binders')"
echo "$OUT"
grep -q "ok external-binders merged=200 lazy=1 bind=ok nullFail=ok rebind=ok" <<<"$OUT"

echo "=== Two-test instrumentation isolation in one JVM ==="
CP="$ROOT/work/apksim.jar:$ROOT/work/runtime/android-all-flat.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | grep -v nativeruntime-dist | grep -v android-all-instrumented- | tr '\n' ':')"
mkdir -p "$TMP/iso"
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$TMP/iso" "$ROOT/scripts/ExternalBindersIsolationTest.java"
ISO_OUT="$("$JDK/bin/java" --enable-native-access=ALL-UNNAMED \
  --add-opens=java.base/java.lang=ALL-UNNAMED --add-opens=java.base/java.lang.reflect=ALL-UNNAMED \
  --add-opens=java.base/java.io=ALL-UNNAMED --add-opens=java.base/java.net=ALL-UNNAMED \
  --add-opens=java.base/java.util=ALL-UNNAMED --add-opens=java.base/java.nio=ALL-UNNAMED \
  --add-exports=java.base/jdk.internal.access=ALL-UNNAMED --add-opens=java.base/jdk.internal.access=ALL-UNNAMED \
  --add-exports=java.base/sun.net.www.protocol.jar=ALL-UNNAMED --add-opens=java.base/sun.net.www.protocol.jar=ALL-UNNAMED \
  --add-opens=java.base/jdk.internal.loader=ALL-UNNAMED --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
  -Dapksim.root="$ROOT" -Dapksim.runtime="$ROOT/work/runtime" \
  -Dapksim.qualifiers="w411dp-h891dp-xhdpi" \
  -Dapksim.cacheRoot="$TMP/cache" -Dapksim.dataRoot="$TMP/data" \
  -Djava.awt.headless=true \
  -cp "$TMP/iso:$CP" ExternalBindersIsolationTest "$APK")"
echo "$ISO_OUT"
grep -q "ok external-binders-isolation tests=2" <<<"$ISO_OUT"
echo "external-binders-check: ALL PASSED"
