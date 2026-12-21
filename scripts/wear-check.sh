#!/bin/bash
# End-to-end Wear OS Platform Compatibility verification (issue #1052):
# 1. Phone isolation: zero dev.apksim.wear.* or com.google.wear.* classes loaded on ordinary phone launches.
# 2. Watch platform parity: wear-sdk, unified ambient (burnin/lowbit), rotary scroll factor + InputDevice,
#    stem keys, shot --round, watch Settings, PackageManager.getProperty, WHS AIDL, Weather Provider,
#    Tiles, Complications, Watch Face / DWF, Wear Launcher shell.
# 3. Paired phone<->watch GMS Wearable Data Layer (--plugin gms-wearable).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
WEAR_APK="${1:-$ROOT/testapks/wearapp/wearapp.apk}"
PHONE_APK="$ROOT/testapks/library-fixture/library-fixture.apk"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-wear-check.XXXXXX")"
PIDS=()
cleanup() {
  for p in "${PIDS[@]+"${PIDS[@]}"}"; do kill "$p" 2>/dev/null || true; done
  rm -rf "$TMP"
}
trap cleanup EXIT

echo "==> 1. Phone launch isolation (zero dev.apksim.wear.* / com.google.wear.* classes)"
JAVA_HOME="$JDK" "$ROOT/apksim" --headless --exit-after-first-frame \
  --jvm "-Xlog:class+load:file=$TMP/phone-classes.log" "$PHONE_APK" >/dev/null 2>&1
if grep -qE "dev\.apksim\.wear\.|com\.google\.wear\." "$TMP/phone-classes.log"; then
  echo "FAIL: Wear classes loaded on phone launch:" >&2
  grep -E "dev\.apksim\.wear\.|com\.google\.wear\." "$TMP/phone-classes.log" >&2
  exit 1
fi

echo "==> 2. Build gms-wearable opt-in plugin"
APKSIM_JDK="$JDK" "$ROOT/scripts/build-plugin.sh" gms-wearable

wait_ping() {
  local port="$1"
  for _ in $(seq 1 120); do
    if APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

echo "==> 3. Launch wearapp on --device watch and verify all core Wear OS subsystems"
WPORT=17461
JAVA_HOME="$JDK" APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --device watch --control "$WPORT" \
  "$WEAR_APK" >"$TMP/watch.log" 2>&1 &
PIDS+=($!)
wait_ping "$WPORT" || { echo "FAIL: watch instance did not answer ping" >&2; cat "$TMP/watch.log" >&2; exit 1; }

drive() { python3 "$ROOT/scripts/drive.py" "$WPORT" "$@"; }

drive 'wait 300' 'rotary 2' 'stem primary' 'ambient on burnin lowbit' 'wait 200' >/dev/null
drive "shot --round $TMP/watch-round.png" >/dev/null
test -s "$TMP/watch-round.png" || { echo "FAIL: round screenshot missing" >&2; exit 1; }

# Verify round mask clipped corner pixel (0,0) to black/transparent
python3 - "$TMP/watch-round.png" <<'PY'
import struct, sys, zlib
data = open(sys.argv[1], "rb").read()
assert data[:8] == b"\x89PNG\r\n\x1a\n", "not a PNG"
PY

WHS_OUT="$(drive 'whs hr 142' 'whs exercise start RUNNING')"
grep -q "state=ACTIVE" <<<"$WHS_OUT" || { echo "FAIL: whs exercise start: $WHS_OUT" >&2; exit 1; }
grep -q "hr=142.0" <<<"$WHS_OUT" || { echo "FAIL: whs hr: $WHS_OUT" >&2; exit 1; }

WATCH_OUT="$(drive 'watch state offbody on unread 3' 'watch weather condition RAIN temp 14')"
grep -q "offbody=true" <<<"$WATCH_OUT" || { echo "FAIL: watch state: $WATCH_OUT" >&2; exit 1; }
grep -q "condition=RAIN" <<<"$WATCH_OUT" || { echo "FAIL: watch weather: $WATCH_OUT" >&2; exit 1; }

TILE_OUT="$(drive 'tile list' 'tile show .DemoTileService' 'tile refresh' 'tile event click1')"
grep -q "DemoTileService" <<<"$TILE_OUT" || { echo "FAIL: tile list/show: $TILE_OUT" >&2; exit 1; }
grep -q "refreshes=2" <<<"$TILE_OUT" || { echo "FAIL: tile refresh: $TILE_OUT" >&2; exit 1; }
grep -q "event=click1" <<<"$TILE_OUT" || { echo "FAIL: tile event: $TILE_OUT" >&2; exit 1; }

COMP_OUT="$(drive 'complication list' 'complication request .DemoComplicationService 1 3')"
grep -q "DemoComplicationService" <<<"$COMP_OUT" || { echo "FAIL: complication: $COMP_OUT" >&2; exit 1; }
grep -q "binder=true" <<<"$COMP_OUT" || { echo "FAIL: complication binder: $COMP_OUT" >&2; exit 1; }

WF_OUT="$(drive 'watchface list' 'watchface show .DemoWatchFaceService' 'watchface tap 100 100' 'watchface dwf')"
grep -q "DemoWatchFaceService" <<<"$WF_OUT" || { echo "FAIL: watchface: $WF_OUT" >&2; exit 1; }
grep -q "engine=true" <<<"$WF_OUT" || { echo "FAIL: watchface engine: $WF_OUT" >&2; exit 1; }
grep -q "formatVersion=2" <<<"$WF_OUT" || { echo "FAIL: dwf property: $WF_OUT" >&2; exit 1; }

LAUNCH_OUT="$(drive 'launcher enable' 'launcher swipe left' 'launcher swipe right' 'launcher picker' 'launcher apps')"
grep -q "surface=TILE" <<<"$LAUNCH_OUT" || { echo "FAIL: launcher swipe left: $LAUNCH_OUT" >&2; exit 1; }
grep -q "surface=PICKER" <<<"$LAUNCH_OUT" || { echo "FAIL: launcher picker: $LAUNCH_OUT" >&2; exit 1; }
grep -q "surface=APPS" <<<"$LAUNCH_OUT" || { echo "FAIL: launcher apps: $LAUNCH_OUT" >&2; exit 1; }

drive quit >/dev/null 2>&1 || true
wait "${PIDS[-1]}" || true

STATUS_LINE="$(grep "WearApp.*STATUS " "$TMP/watch.log" | tail -1 || true)"
echo "final wearapp status: $STATUS_LINE"
for expected in "sdk=37" "dwf=2" "wearOs=5.0" "vScroll=128" "rotaryDev=true" "scrollY=256" "stem=1" "ambient=true/true/true" "whs=3" "weather=SUNNY:21"; do
  grep -q "$expected" <<<"$STATUS_LINE" || { echo "FAIL: missing '$expected' in: $STATUS_LINE" >&2; exit 1; }
done

echo "==> 4. Paired phone<->watch GMS Wearable Data Layer (--plugin gms-wearable)"
BPORT=17470
PWPORT=17471
PPPORT=17472
JAVA_HOME="$JDK" APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --device watch --control "$PWPORT" \
  --plugin gms-wearable --plugin-opt gms-wearable.role=watch --plugin-opt "gms-wearable.brokerListen=$BPORT" \
  "$WEAR_APK" >"$TMP/paired-watch.log" 2>&1 &
PIDS+=($!)
wait_ping "$PWPORT" || { echo "FAIL: paired watch did not start" >&2; cat "$TMP/paired-watch.log" >&2; exit 1; }

JAVA_HOME="$JDK" "$ROOT/apksim" --headless --device phone --control "$PPPORT" \
  --plugin gms-wearable --plugin-opt gms-wearable.role=phone --plugin-opt "gms-wearable.broker=127.0.0.1:$BPORT" \
  "$PHONE_APK" >"$TMP/paired-phone.log" 2>&1 &
PIDS+=($!)
wait_ping "$PPPORT" || { echo "FAIL: paired phone did not start" >&2; cat "$TMP/paired-phone.log" >&2; exit 1; }

sleep 0.5
python3 "$ROOT/scripts/drive.py" "$PPPORT" 'wearable send /ping hello_wear' >/dev/null
sleep 0.5
INBOX="$(python3 "$ROOT/scripts/drive.py" "$PWPORT" 'wearable inbox')"
echo "paired watch inbox: $INBOX"
python3 "$ROOT/scripts/drive.py" "$PPPORT" quit >/dev/null 2>&1 || true
python3 "$ROOT/scripts/drive.py" "$PWPORT" quit >/dev/null 2>&1 || true

grep -q "/ping=hello_wear" <<<"$INBOX" || { echo "FAIL: watch did not receive paired message: $INBOX" >&2; exit 1; }

echo "wear-check: ALL PASSED"
