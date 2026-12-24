#!/bin/bash
# End-to-end verification of the #1011 opt-in Fused Location pilot against an
# unmodified play-services-location:21.3.0 client APK (testapks/fusedloc-fixture):
#   0. Pilot code is outside work/apksim.jar (lives in work/experimental/gms-location.jar).
#   1. Adapter disabled (default): ApiException(17) / SERVICE_INVALID (avail=9),
#      and zero FusedLocationPilot classes loaded (-Xlog:class+load).
#   2. Adapter enabled, no fix: FUSED#1 OK null avail=0.
#   3. Synthetic fix via `location 37.7749 -122.4194` (fine+coarse): exact 37.77490,-122.41940 acc=5.0.
#   4. Revoke ACCESS_FINE_LOCATION while fix is present (coarse-only): returns coarsened
#      coordinates (NOT 37.77490,-122.41940) with acc=2000.0, matching Android's LocationFudger,
#      plus date-line boundary checks at (80, +179.999) and (80, -179.999) (FUSED#4, FUSED#5).
#   5. Revoke ACCESS_COARSE_LOCATION too: FUSED#6 ERR SecurityException.
#   6. Re-grant permissions + `location none`: FUSED#7 OK null avail=0.
#   7. Fresh enabled launch: FUSED#1 OK null avail=0 (no leaked fix across launches).
#   8. Location updates: a callback and a listener get the fix there is and each new one until they are removed, a request
#      for two updates gets two, and none come without the permission.
#   9. Instrumentation journey (`--instrument --experimental-gms-location --location ...`):
#      FusedLocationInstrumentTest passes under apksim --instrument.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK"

APK="${1:-$ROOT/testapks/fusedloc-fixture/build/outputs/apk/debug/fusedloc-fixture-debug.apk}"
TEST_APK="${2:-$ROOT/testapks/fusedloc-fixture/build/outputs/apk/androidTest/debug/fusedloc-fixture-debug-androidTest.apk}"
if [[ ! -f "$APK" || ! -f "$TEST_APK" ]]; then
  echo "Building fusedloc-fixture APKs..."
  (cd "$ROOT" && testapks/composeapp/gradlew -p testapks/fusedloc-fixture assembleDebug assembleDebugAndroidTest --no-daemon --console=plain)
fi

echo "=== 0. Verify pilot is outside default runtime JAR ==="
if unzip -Z1 "$ROOT/work/apksim.jar" | grep -q 'FusedLocationPilot'; then
  echo "FAIL: FusedLocationPilot found inside work/apksim.jar" >&2
  exit 1
fi
[[ -f "$ROOT/work/experimental/gms-location.jar" ]] || { echo "FAIL: work/experimental/gms-location.jar missing" >&2; exit 1; }
echo "OK: FusedLocationPilot lives in work/experimental/gms-location.jar, not work/apksim.jar"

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

echo "=== 2-6. Enabled: no fix -> fine fix -> coarse-only -> all revoked -> none ==="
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

echo "--- Revoking ACCESS_FINE_LOCATION (coarse-only while fix is present) ---"
OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" \
  'permission revoke android.permission.ACCESS_FINE_LOCATION' \
  'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -Eq 'FUSED#3 OK [0-9.-]+,[0-9.-]+ acc=2000\.0 avail=0' <<<"$OUT"
if grep -q '37\.77490,-122\.41940' <<<"$OUT"; then
  echo "FAIL: coarse-only returned exact fine coordinates!" >&2
  exit 1
fi
echo "OK: coarse-only returned coarsened coordinates (acc=2000.0) without exposing fine fix"

check_coarse_dateline() {
  local label="$1" lat="$2" lon="$3" seq="$4"
  local out
  out="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" "location $lat $lon" 'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
  echo "$label: $out"
  python3 - "$out" "$lat" "$lon" "$seq" <<'PY'
import math, re, sys
out, orig_lat, orig_lon, seq = sys.argv[1], float(sys.argv[2]), float(sys.argv[3]), sys.argv[4]
m = re.search(rf'FUSED#{seq} OK ([-0-9.]+),([-0-9.]+) acc=([0-9.]+) avail=0', out)
if not m:
    sys.exit(f"FAIL: missing FUSED#{seq} OK line in: {out}")
clat, clon, acc = float(m.group(1)), float(m.group(2)), float(m.group(3))
if not (-90.0 <= clat <= 90.0):
    sys.exit(f"FAIL: latitude out of bounds: {clat}")
if not (-180.0 <= clon <= 180.0):
    sys.exit(f"FAIL: longitude out of bounds: {clon}")
if acc < 2000.0:
    sys.exit(f"FAIL: expected coarse accuracy >= 2000.0, got {acc}")
if abs(clat - orig_lat) < 1e-5 and abs(clon - orig_lon) < 1e-5:
    sys.exit(f"FAIL: coarse coordinates matched exact fine fix ({clat}, {clon})")
# Great-circle haversine distance handles date-line wrapping naturally.
r = 6371000.0
p1, p2 = math.radians(orig_lat), math.radians(clat)
dp = math.radians(clat - orig_lat)
dl = math.radians(clon - orig_lon)
a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
dist_m = 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))
if dist_m > 3000.0:
    sys.exit(f"FAIL: coarsened fix ({clat}, {clon}) too far from ({orig_lat}, {orig_lon}): {dist_m:.1f} m")
print(f"OK: ({orig_lat}, {orig_lon}) -> ({clat}, {clon}) acc={acc} dist={dist_m:.1f} m")
PY
}

echo "--- Coarse-only date-line checks (both sides at lat 80) ---"
check_coarse_dateline "DATELINE +179.999" 80 179.999 4
check_coarse_dateline "DATELINE -179.999" 80 -179.999 5

echo "--- Revoking ACCESS_COARSE_LOCATION too ---"
OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" \
  'permission revoke android.permission.ACCESS_COARSE_LOCATION' \
  'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'FUSED#6 ERR SecurityException:' <<<"$OUT"

OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" \
  'permission grant android.permission.ACCESS_FINE_LOCATION' \
  'permission grant android.permission.ACCESS_COARSE_LOCATION' \
  'location none' 'wait 200' 'tap-text REFRESH' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'FUSED#7 OK null avail=0' <<<"$OUT"
stop_cur

echo "=== 7. Fresh launch: no leaked fix ==="
CUR_PORT=17672
"$ROOT/apksim" --headless --control "$CUR_PORT" --experimental-gms-location --permissions grant "$APK" >"$TMP/enabled2.log" 2>&1 &
CUR_PID=$!
wait_port "$CUR_PORT"
OUT="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'FUSED#1 OK null avail=0' <<<"$OUT"
stop_cur

echo "=== 8. Location updates ==="
CUR_PORT=17673
"$ROOT/apksim" --headless --control "$CUR_PORT" --experimental-gms-location --permissions grant "$APK" >"$TMP/updates.log" 2>&1 &
CUR_PID=$!
wait_port "$CUR_PORT"
updates() {  # updates LAST-LISTENER'S-COUNT LAT,LNG COMMAND...  (the other two get one a second, so their count is not fixed)
  local want="UPDATES callback=[1-9][0-9]* listener=[1-9][0-9]* two=$1 at $2" out
  shift 2
  out="$(python3 "$ROOT/scripts/drive.py" "$CUR_PORT" "$@" 'wait 500' 'nodes')"
  grep -q -- "$want" <<<"$out" || { echo "FAIL: no \"$want\" after $*: $out" >&2; exit 1; }
  echo "OK: $want"
}
updates '[12]' '37.7749,-122.4194' 'wait 800' 'location 37.7749 -122.4194' 'tap-text FOLLOW'
updates 2 '48.8584,2.2945' 'location 48.8584 2.2945'
updates 2 '40.6892,-74.0445' 'location 40.6892 -74.0445'
updates 2 '40.6892,-74.0445' 'permission revoke ACCESS_FINE_LOCATION' 'permission revoke ACCESS_COARSE_LOCATION' \
  'location 51.5007 -0.1246' 'wait 1200'
updates 2 '48.8584,2.2945' 'permission grant ACCESS_FINE_LOCATION' 'location 48.8584 2.2945'
updates 2 '48.8584,2.2945' 'tap-text STOP' 'wait 300' 'location 37.7749 -122.4194' 'wait 1200'
stop_cur

echo "=== 9. Instrumentation journey (--instrument --experimental-gms-location) ==="
"$ROOT/apksim" --instrument "$TEST_APK" \
  --experimental-gms-location \
  --location 37.7749,-122.4194 \
  --permissions grant \
  "$APK" >"$TMP/instrument.log" 2>&1
cat "$TMP/instrument.log"
grep -q 'OK (5 tests)' "$TMP/instrument.log"

echo "fused-location-pilot-check: ALL PASSED"
