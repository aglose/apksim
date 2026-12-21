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
grep -q "ok external-binders merged=200 lazy=1 bind=ok nullFail=ok" <<<"$OUT"
echo "external-binders-check: ALL PASSED"
