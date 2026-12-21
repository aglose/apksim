#!/bin/bash
# End-to-end verification of the #1011 opt-in Fused Location pilot against an
# unmodified play-services-location:21.3.0 client APK (testapks/fusedloc-fixture):
#   1. Adapter disabled (default): ApiException(17) / SERVICE_INVALID (avail=9),
#      and zero FusedLocationPilot classes loaded (-Xlog:class+load).
#   2. Adapter enabled, no fix: FUSED#1 OK null avail=0.
#   3. Synthetic fix via `location 37.7749 -122.4194`: FUSED#2 OK 37.77490,-122.41940.
#   4. Cleared fix via `location none`: FUSED#3 OK null avail=0.
#   5. Revoked location permissions: FUSED#4 ERR SecurityException.
#   6. Fresh enabled launch: FUSED#1 OK null avail=0 (no leaked fix across launches).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK"

APK="${1:-$ROOT/testapks/fusedloc-fixture/build/outputs/apk/debug/fusedloc-fixture-debug.apk}"
if [[ ! -f "$APK" ]]; then
  echo "Building $APK..."
  (cd "$ROOT" && testapks/composeapp/gradlew -p testapks/fusedloc-fixture assembleDebug --no-daemon --console=plain)
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-fusedloc-check.XXXXXX")"
CUR_PORT=""
CUR_PID=""
cleanup() {
  if [[ -n "$CUR_PORT" ]]; then
    python3 "$ROOT/scripts/drive.py" "$CUR_PORT" quit >/dev/null 2>&1 || true
  fi
  if [[ -n "$CUR_PID" ]]; then
    wait "$CUR_PID" 2>/dev/null || true
  fi
  rm -rf "$TMP"
}
trap cleanup EXIT

wait_port() {
  local port="$1"
  for _ in $(seq 1 60); do
    if python3 "$ROOT/scripts/ctl.py" "@$port" ping >/dev/null 2>&1; then return 0; fi
    sleep 0.25
  done
  echo "FAIL: timed out waiting for port $port" >&2
  return 1
}

stop_cur() {
  if [[ -n "$CUR_PORT" ]]; then
    python3 "$ROOT/scripts/drive.py" "$CUR_PORT" quit >/dev/null 2>&1 || true
    wait "$CUR_PID" 2>/dev/null || true
    CUR_PORT=""
    CUR_PID=""
  fi
}

echo "=== 1. Disabled (default) + zero classload check ==="
CUR_PORT=17670
"$ROOT/apksim" --headless --control "$CUR_PORT" --jvm "-Xlog:class+load" "$APK" >"$TMP/disabled.log" 2>&1 &
CUR_PID=$!
wait_port "$CUR_PORT"
OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'FUSED#1 ERR ApiException(17)' <<<"$OUT"
grep -q 'avail=9' <<<"$OUT"
stop_cur
if grep -q 'dev\.apksim\.FusedLocationPilot' "$TMP/disabled.log"; then
  echo "FAIL: FusedLocationPilot was loaded when --experimental-gms-location was disabled" >&2
  exit 1
fi
echo "OK: disabled fails as expected and loads 0 FusedLocationPilot classes"

echo "=== 2-5. Enabled: no fix -> synthetic fix -> none -> permission revoked ==="
CUR_PORT=17671
"$ROOT/apksim" --headless --control "$CUR_PORT" --experimental-gms-location --permissions grant "$APK" >"$TMP/enabled1.log" 2>&1 &
CUR_PID=$!
wait_port "$CUR_PORT"

OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'FUSED#1 OK null avail=0' <<<"$OUT"

OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'location 37.7749 -122.4194' 'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'FUSED#2 OK 37.77490,-122.41940 acc=5.0 avail=0' <<<"$OUT"

OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'location none' 'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'FUSED#3 OK null avail=0' <<<"$OUT"

OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" \
  'permission revoke android.permission.ACCESS_FINE_LOCATION' \
  'permission revoke android.permission.ACCESS_COARSE_LOCATION' \
  'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'FUSED#4 ERR SecurityException:' <<<"$OUT"
stop_cur

echo "=== 6. Fresh launch: no leaked fix ==="
CUR_PORT=17672
"$ROOT/apksim" --headless --control "$CUR_PORT" --experimental-gms-location --permissions grant "$APK" >"$TMP/enabled2.log" 2>&1 &
CUR_PID=$!
wait_port "$CUR_PORT"
OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'FUSED#1 OK null avail=0' <<<"$OUT"
stop_cur

echo "fused-location-pilot-check: ALL PASSED"
