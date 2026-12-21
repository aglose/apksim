#!/bin/bash
# End-to-end verification of the #1026 / #1054 opt-in GMS Wearable pilot against
# an unmodified play-services-wearable:18.2.0 client APK (testapks/wearable-fixture):
#   1. Adapter disabled (default): ApiException(17) / SERVICE_INVALID (avail=9),
#      and zero WearablePilot classes loaded (-Xlog:class+load).
#   2. Adapter enabled, unpaired: getConnectedNodes() returns [] (avail=0), and
#      sendMessage() to an absent node fails with ApiException(4000) TARGET_NODE_NOT_CONNECTED.
#   3. Adapter enabled, paired two instances over a Unix domain socket:
#      - phone-1 and watch-1 discover each other via NodeClient.getConnectedNodes()
#      - phone-1 sends /ping=hello-wear -> watch-1 receives it in OnMessageReceivedListener
#      - watch-1 sends /ping=hello-wear -> phone-1 receives it in OnMessageReceivedListener
#   4. Fresh unpaired launch: count=0 and INBOX empty (no leaked peers or messages).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK"

APK="${1:-$ROOT/testapks/wearable-fixture/build/outputs/apk/debug/wearable-fixture-debug.apk}"
if [[ ! -f "$APK" ]]; then
  echo "Building $APK..."
  (cd "$ROOT" && testapks/composeapp/gradlew -p testapks/wearable-fixture assembleDebug --no-daemon --console=plain)
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-wearpilot-check.XXXXXX")"
PORTS=()
PIDS=()
cleanup() {
  for p in "${PORTS[@]}"; do
    python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true
  done
  for pid in "${PIDS[@]}"; do
    wait "$pid" 2>/dev/null || true
  done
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

stop_all() {
  for p in "${PORTS[@]}"; do
    python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true
  done
  for pid in "${PIDS[@]}"; do
    wait "$pid" 2>/dev/null || true
  done
  PORTS=()
  PIDS=()
}

echo "=== 1. Disabled (default) + zero classload check ==="
"$ROOT/apksim" --headless --control 17690 --jvm "-Xlog:class+load" "$APK" >"$TMP/disabled.log" 2>&1 &
PORTS=(17690); PIDS=($!)
wait_port 17690
OUT="$(python3 "$ROOT/scripts/drive.py" 17690 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'NODES#1 ERR ApiException(17)' <<<"$OUT"
grep -q 'avail=9' <<<"$OUT"
stop_all
if grep -q 'dev\.apksim\.WearablePilot' "$TMP/disabled.log"; then
  echo "FAIL: WearablePilot was loaded when --experimental-gms-wearable was disabled" >&2
  exit 1
fi
echo "OK: disabled fails as expected and loads 0 WearablePilot classes"

echo "=== 2. Enabled, unpaired: empty nodes + TARGET_NODE_NOT_CONNECTED ==="
"$ROOT/apksim" --headless --control 17691 --experimental-gms-wearable "$APK" >"$TMP/unpaired.log" 2>&1 &
PORTS=(17691); PIDS=($!)
wait_port 17691
OUT="$(python3 "$ROOT/scripts/drive.py" 17691 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'NODES#1 OK count=0 \[\] avail=0' <<<"$OUT"
OUT="$(python3 "$ROOT/scripts/drive.py" 17691 'tap-text SEND' 'wait 500' 'nodes')"
echo "$OUT"
grep -q 'SEND#1 ERR ApiException(4000)' <<<"$OUT"
stop_all

echo "=== 3. Enabled, paired over Unix socket (phone-1 <-> watch-1) ==="
SOCK="$TMP/wear-pair.sock"
"$ROOT/apksim" --headless --control 17692 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK" "$APK" >"$TMP/phone.log" 2>&1 &
P1=$!
"$ROOT/apksim" --headless --control 17693 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK" "$APK" >"$TMP/watch.log" 2>&1 &
P2=$!
PORTS=(17692 17693); PIDS=($P1 $P2)
wait_port 17692
wait_port 17693

# Give Unix socket HELLO handshake a moment, then refresh nodes on both
OUT_PHONE="$(python3 "$ROOT/scripts/drive.py" 17692 'wait 600' 'tap-text NODES' 'wait 400' 'nodes')"
echo "PHONE: $OUT_PHONE"
grep -q 'OK count=1 \[watch-1\] avail=0' <<<"$OUT_PHONE"

OUT_WATCH="$(python3 "$ROOT/scripts/drive.py" 17693 'tap-text NODES' 'wait 400' 'nodes')"
echo "WATCH: $OUT_WATCH"
grep -q 'OK count=1 \[phone-1\] avail=0' <<<"$OUT_WATCH"

# Phone -> Watch message
OUT_SEND_P="$(python3 "$ROOT/scripts/drive.py" 17692 'tap-text SEND' 'wait 500' 'nodes')"
echo "PHONE SEND: $OUT_SEND_P"
grep -q 'SEND#1 OK req=1 to=watch-1' <<<"$OUT_SEND_P"

OUT_RECV_W="$(python3 "$ROOT/scripts/drive.py" 17693 'wait 300' 'nodes')"
echo "WATCH RECV: $OUT_RECV_W"
grep -q 'INBOX /ping=hello-wear from=phone-1' <<<"$OUT_RECV_W"

# Watch -> Phone message
OUT_SEND_W="$(python3 "$ROOT/scripts/drive.py" 17693 'tap-text SEND' 'wait 500' 'nodes')"
echo "WATCH SEND: $OUT_SEND_W"
grep -Eq 'SEND#1 OK req=[0-9]+ to=phone-1' <<<"$OUT_SEND_W"

OUT_RECV_P="$(python3 "$ROOT/scripts/drive.py" 17692 'wait 300' 'nodes')"
echo "PHONE RECV: $OUT_RECV_P"
grep -q 'INBOX /ping=hello-wear from=watch-1' <<<"$OUT_RECV_P"
stop_all

echo "=== 4. Fresh launch: no leaked peers or messages ==="
"$ROOT/apksim" --headless --control 17694 --experimental-gms-wearable "$APK" >"$TMP/fresh.log" 2>&1 &
PORTS=(17694); PIDS=($!)
wait_port 17694
OUT="$(python3 "$ROOT/scripts/drive.py" 17694 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'NODES#1 OK count=0 \[\] avail=0' <<<"$OUT"
grep -q 'INBOX empty' <<<"$OUT"
stop_all

echo "wearable-pilot-check: ALL PASSED"
