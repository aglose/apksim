#!/bin/bash
# End-to-end verification of the #1026 / #1054 opt-in GMS Wearable pilot against
# an unmodified play-services-wearable:18.2.0 client APK (testapks/wearable-fixture), and 2, 6 and 7 with 20.0.1's too.
# Arguments, all optional: APK TEST_APK, and the same two of the newer client.
#   0. Pilot code is outside work/apksim.jar (lives in work/experimental/gms-wearable.jar).
#   1. Adapter disabled (default): ApiException(17) / SERVICE_INVALID (avail=9),
#      and zero WearablePilot classes loaded (-Xlog:class+load).
#   2. Adapter enabled, unpaired: getConnectedNodes() returns [] (avail=0), and
#      sendMessage() to an absent node fails with ApiException(4000) TARGET_NODE_NOT_CONNECTED.
#   3. Adapter enabled, 3-node targeted routing (phone-1 with watch-1 and watch-2):
#      - phone-1 discovers both watch-1 and watch-2
#      - phone-1 sends /ping=hello-wear to watch-1 -> watch-1 receives it; watch-2 stays INBOX empty
#      - watch-1 sends /ping=hello-wear to phone-1 -> phone-1 receives it; watch-2 stays INBOX empty
#   4. Parallel CI isolation + existing-socket protection:
#      - two simultaneous pairs (pair-a and pair-b on distinct sockets) exchange messages without cross-talk
#      - a conflicting listener targeting pair-a's live socket refuses to delete/overwrite it and pair-a still works
#   5. Fresh unpaired launch: count=0 and INBOX empty (no leaked peers or messages).
#   6. The same clients under --instrument.
#   7. Data between a phone instance and a watch under --instrument, in two watch runs (PairedTest).
#   8. Two connections with one node id: the second is turned away and its lines are dropped.
# Sections 1, 2 and 6 also cover a client called from Application.onCreate.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK"

FIXTURE="$ROOT/testapks/wearable-fixture"
APK="${1:-$FIXTURE/build/outputs/apk/debug/wearable-fixture-debug.apk}"
TEST_APK="${2:-$FIXTURE/build/outputs/apk/androidTest/debug/wearable-fixture-debug-androidTest.apk}"
# The same fixture with a newer client, which makes no call whose feature the pilot does not list.
NEWER=20.0.1
NEWER_APK="${3:-$FIXTURE/build/client-$NEWER/wearable-fixture-debug.apk}"
NEWER_TEST_APK="${4:-$FIXTURE/build/client-$NEWER/wearable-fixture-debug-androidTest.apk}"
build() {
  echo "Building wearable-fixture APKs $*..."
  (cd "$ROOT" && testapks/composeapp/gradlew -p "$FIXTURE" "$@" assembleDebug assembleDebugAndroidTest --no-daemon --console=plain)
}
# Missing, or built here before a change of the fixture.
stale() {
  [[ -f "$1" && -f "$2" ]] || return 0
  [[ "$1" == "$FIXTURE/build/"* && -n "$(find "$FIXTURE/src" "$FIXTURE/build.gradle.kts" -newer "$1" | head -1)" ]]
}
if stale "$NEWER_APK" "$NEWER_TEST_APK"; then
  build "-PwearableClient=$NEWER"
  mkdir -p "$FIXTURE/build/client-$NEWER"
  mv "$FIXTURE"/build/outputs/apk/debug/*.apk "$FIXTURE"/build/outputs/apk/androidTest/debug/*.apk "$FIXTURE/build/client-$NEWER/"
  touch "$FIXTURE/build/client-$NEWER"/*.apk
fi
if stale "$APK" "$TEST_APK"; then build; fi

echo "=== 0. Verify pilot is outside default runtime JAR ==="
if unzip -Z1 "$ROOT/work/apksim.jar" | grep -q 'WearablePilot'; then
  echo "FAIL: WearablePilot found inside work/apksim.jar" >&2
  exit 1
fi
[[ -f "$ROOT/work/experimental/gms-wearable.jar" ]] || { echo "FAIL: work/experimental/gms-wearable.jar missing" >&2; exit 1; }
echo "OK: WearablePilot lives in work/experimental/gms-wearable.jar, not work/apksim.jar"

TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-wearpilot-check.XXXXXX")"
PORTS=()
PIDS=()
cleanup() {
  for p in ${PORTS[@]+"${PORTS[@]}"}; do
    python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true
  done
  for pid in ${PIDS[@]+"${PIDS[@]}"}; do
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
  for p in ${PORTS[@]+"${PORTS[@]}"}; do
    python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true
  done
  for pid in ${PIDS[@]+"${PIDS[@]}"}; do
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
grep -q 'START ERR ApiException(17)' <<<"$OUT"
grep -q 'avail=9' <<<"$OUT"
stop_all
if grep -q 'dev\.apksim\.WearablePilot' "$TMP/disabled.log"; then
  echo "FAIL: WearablePilot was loaded when --experimental-gms-wearable was disabled" >&2
  exit 1
fi
echo "OK: disabled fails as expected and loads 0 WearablePilot classes"

echo "=== 2. Enabled, unpaired: empty nodes + TARGET_NODE_NOT_CONNECTED, with both clients ==="
for apk in "$APK" "$NEWER_APK"; do
  "$ROOT/apksim" --headless --control 17691 --experimental-gms-wearable "$apk" >"$TMP/unpaired.log" 2>&1 &
  PORTS=(17691); PIDS=($!)
  wait_port 17691
  OUT="$(python3 "$ROOT/scripts/drive.py" 17691 'wait 800' 'nodes')"
  echo "$OUT"
  grep -q 'NODES#1 OK count=0 \[\] avail=0' <<<"$OUT"
  grep -q 'START OK local=local-1' <<<"$OUT"
  OUT="$(python3 "$ROOT/scripts/drive.py" 17691 'tap-text SEND' 'wait 500' 'nodes')"
  echo "$OUT"
  grep -q 'SEND#1 ERR ApiException(4000)' <<<"$OUT"
  stop_all
done

echo "=== 3. Targeted routing: phone-1 -> watch-1 must NOT reach watch-2 ==="
SOCK="$TMP/wear-routing.sock"
"$ROOT/apksim" --headless --control 17692 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK" \
  --jvm "-Dapksim.experimental.wearableNodeId=phone-1" "$APK" >"$TMP/phone.log" 2>&1 &
P1=$!
PORTS=(17692); PIDS=($P1)
wait_port 17692

# Connect watch-1 first so it is the first peer in phone-1's connectedPeers list
"$ROOT/apksim" --headless --control 17693 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK" \
  --jvm "-Dapksim.experimental.wearableNodeId=watch-1" "$APK" >"$TMP/watch1.log" 2>&1 &
P2=$!
PORTS+=(17693); PIDS+=($P2)
wait_port 17693
# Wait until phone-1 sees watch-1 before connecting watch-2
python3 "$ROOT/scripts/drive.py" 17692 'wait 500' 'tap-text NODES' 'wait 300' 'nodes' >/dev/null

"$ROOT/apksim" --headless --control 17694 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK" \
  --jvm "-Dapksim.experimental.wearableNodeId=watch-2" "$APK" >"$TMP/watch2.log" 2>&1 &
P3=$!
PORTS+=(17694); PIDS+=($P3)
wait_port 17694

OUT_PHONE="$(python3 "$ROOT/scripts/drive.py" 17692 'wait 600' 'tap-text NODES' 'wait 400' 'nodes')"
echo "PHONE: $OUT_PHONE"
grep -q 'OK count=2 \[watch-1,watch-2\] avail=0' <<<"$OUT_PHONE"

OUT_WATCH1="$(python3 "$ROOT/scripts/drive.py" 17693 'tap-text NODES' 'wait 400' 'nodes')"
echo "WATCH1: $OUT_WATCH1"
grep -q 'phone-1' <<<"$OUT_WATCH1"

# Phone -> watch-1 with space-containing path (/sync today): watch-1 receives exact path+payload, watch-2 stays empty
OUT_SYNC_P="$(python3 "$ROOT/scripts/drive.py" 17692 'tap-text SYNC' 'wait 500' 'nodes')"
echo "PHONE SYNC: $OUT_SYNC_P"
grep -q 'SEND#1 OK req=1 to=watch-1' <<<"$OUT_SYNC_P"

OUT_RECV_W1_SYNC="$(python3 "$ROOT/scripts/drive.py" 17693 'wait 300' 'nodes')"
echo "WATCH1 RECV SYNC: $OUT_RECV_W1_SYNC"
grep -q 'INBOX /sync today=payload with spaces from=phone-1' <<<"$OUT_RECV_W1_SYNC"

OUT_RECV_W2_SYNC="$(python3 "$ROOT/scripts/drive.py" 17694 'wait 300' 'nodes')"
grep -q 'INBOX empty' <<<"$OUT_RECV_W2_SYNC"

# Follow-up message over the SAME connection (/ping=hello-wear): proves connection stayed open
OUT_SEND_P="$(python3 "$ROOT/scripts/drive.py" 17692 'tap-text SEND' 'wait 500' 'nodes')"
echo "PHONE SEND: $OUT_SEND_P"
grep -q 'SEND#2 OK req=2 to=watch-1' <<<"$OUT_SEND_P"

OUT_RECV_W1="$(python3 "$ROOT/scripts/drive.py" 17693 'wait 300' 'nodes')"
echo "WATCH1 RECV: $OUT_RECV_W1"
grep -q 'INBOX /ping=hello-wear from=phone-1' <<<"$OUT_RECV_W1"

OUT_RECV_W2="$(python3 "$ROOT/scripts/drive.py" 17694 'wait 300' 'nodes')"
echo "WATCH2 RECV: $OUT_RECV_W2"
grep -q 'INBOX empty' <<<"$OUT_RECV_W2"

# Watch-1 -> phone-1: phone-1 receives, watch-2 STILL stays empty
OUT_SEND_W1="$(python3 "$ROOT/scripts/drive.py" 17693 'tap-text SEND' 'wait 500' 'nodes')"
echo "WATCH1 SEND: $OUT_SEND_W1"
grep -Eq 'SEND#1 OK req=[0-9]+ to=phone-1' <<<"$OUT_SEND_W1"

OUT_RECV_P="$(python3 "$ROOT/scripts/drive.py" 17692 'wait 300' 'nodes')"
echo "PHONE RECV: $OUT_RECV_P"
grep -q 'INBOX /ping=hello-wear from=watch-1' <<<"$OUT_RECV_P"

OUT_RECV_W2_AGAIN="$(python3 "$ROOT/scripts/drive.py" 17694 'wait 300' 'nodes')"
grep -q 'INBOX empty' <<<"$OUT_RECV_W2_AGAIN"
echo "OK: second peer (watch-2) never received messages intended for watch-1 or phone-1"

# Broker quit: socket file must be unlinked via Standby.onHalt, watch-1 must clear stale peers,
# and a new listener must be able to rebind the same socket path cleanly.
python3 "$ROOT/scripts/drive.py" 17692 quit >/dev/null 2>&1 || true
wait "$P1" 2>/dev/null || true
[[ ! -e "$SOCK" ]] || { echo "FAIL: Unix socket $SOCK still exists after broker quit" >&2; exit 1; }
OUT_WATCH1_AFTER="$(python3 "$ROOT/scripts/drive.py" 17693 'wait 400' 'tap-text NODES' 'wait 400' 'nodes')"
echo "WATCH1 AFTER BROKER QUIT: $OUT_WATCH1_AFTER"
grep -q 'OK count=0 \[\] avail=0' <<<"$OUT_WATCH1_AFTER"
echo "OK: broker quit unlinked socket and watch-1 cleared stale peers"
stop_all

# Rebind the exact same socket path after normal quit
"$ROOT/apksim" --headless --control 17692 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK" \
  --jvm "-Dapksim.experimental.wearableNodeId=phone-rebind" "$APK" >"$TMP/rebind.log" 2>&1 &
PORTS=(17692); PIDS=($!)
wait_port 17692
if grep -q 'socket already exists:' "$TMP/rebind.log"; then
  echo "FAIL: second listener could not rebind $SOCK after clean quit" >&2
  exit 1
fi
[[ -S "$SOCK" ]] || { echo "FAIL: rebound socket $SOCK missing" >&2; exit 1; }
stop_all
[[ ! -e "$SOCK" ]] || { echo "FAIL: rebound socket $SOCK not unlinked on quit" >&2; exit 1; }
echo "OK: second listener cleanly rebound and unlinked $SOCK"

echo "=== 4. Parallel CI: two simultaneous pairs + existing-socket protection ==="
SOCK_A="$TMP/pair-a.sock"
SOCK_B="$TMP/pair-b.sock"
"$ROOT/apksim" --headless --control 17695 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK_A" \
  --jvm "-Dapksim.experimental.wearableNodeId=phone-a" "$APK" >"$TMP/phone-a.log" 2>&1 &
PA1=$!
"$ROOT/apksim" --headless --control 17696 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK_A" \
  --jvm "-Dapksim.experimental.wearableNodeId=watch-a" "$APK" >"$TMP/watch-a.log" 2>&1 &
PA2=$!
"$ROOT/apksim" --headless --control 17697 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK_B" \
  --jvm "-Dapksim.experimental.wearableNodeId=phone-b" "$APK" >"$TMP/phone-b.log" 2>&1 &
PB1=$!
"$ROOT/apksim" --headless --control 17698 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK_B" \
  --jvm "-Dapksim.experimental.wearableNodeId=watch-b" "$APK" >"$TMP/watch-b.log" 2>&1 &
PB2=$!
PORTS=(17695 17696 17697 17698); PIDS=($PA1 $PA2 $PB1 $PB2)
wait_port 17695
wait_port 17696
wait_port 17697
wait_port 17698

# Conflicting listener on already-existing SOCK_A must refuse to overwrite it and leave pair-a intact
"$ROOT/apksim" --headless --control 17699 --experimental-gms-wearable \
  --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK_A" \
  --jvm "-Dapksim.experimental.wearableNodeId=conflict-1" "$APK" >"$TMP/conflict.log" 2>&1 &
PC=$!
PORTS+=(17699); PIDS+=($PC)
wait_port 17699
grep -q 'socket already exists:' "$TMP/conflict.log"
# Stop conflicting instance: its shutdown must NOT delete SOCK_A
python3 "$ROOT/scripts/drive.py" 17699 quit >/dev/null 2>&1 || true
wait "$PC" 2>/dev/null || true
[[ -S "$SOCK_A" ]] || { echo "FAIL: conflicting listener deleted existing socket $SOCK_A" >&2; exit 1; }
echo "OK: conflicting listener refused to overwrite or delete existing socket"

OUT_PA="$(python3 "$ROOT/scripts/drive.py" 17695 'wait 600' 'tap-text NODES' 'wait 400' 'nodes')"
OUT_PB="$(python3 "$ROOT/scripts/drive.py" 17697 'wait 200' 'tap-text NODES' 'wait 400' 'nodes')"
echo "PAIR-A PHONE: $OUT_PA"
echo "PAIR-B PHONE: $OUT_PB"
grep -q 'OK count=1 \[watch-a\] avail=0' <<<"$OUT_PA"
grep -q 'OK count=1 \[watch-b\] avail=0' <<<"$OUT_PB"

# Send on pair-a ONLY: watch-a receives, watch-b stays empty
python3 "$ROOT/scripts/drive.py" 17695 'tap-text SEND' 'wait 500' >/dev/null
OUT_WA="$(python3 "$ROOT/scripts/drive.py" 17696 'wait 300' 'nodes')"
OUT_WB="$(python3 "$ROOT/scripts/drive.py" 17698 'wait 300' 'nodes')"
grep -q 'INBOX /ping=hello-wear from=phone-a' <<<"$OUT_WA"
grep -q 'INBOX empty' <<<"$OUT_WB"

# Now send on pair-b: watch-b receives from phone-b, phone-a stays empty
python3 "$ROOT/scripts/drive.py" 17697 'tap-text SEND' 'wait 500' >/dev/null
OUT_WB2="$(python3 "$ROOT/scripts/drive.py" 17698 'wait 300' 'nodes')"
OUT_PA2="$(python3 "$ROOT/scripts/drive.py" 17695 'wait 300' 'nodes')"
grep -q 'INBOX /ping=hello-wear from=phone-b' <<<"$OUT_WB2"
grep -q 'INBOX empty' <<<"$OUT_PA2"
echo "OK: two simultaneous pairs stayed completely isolated"
stop_all

echo "=== 5. Fresh launch: no leaked peers or messages ==="
"$ROOT/apksim" --headless --control 17694 --experimental-gms-wearable "$APK" >"$TMP/fresh.log" 2>&1 &
PORTS=(17694); PIDS=($!)
wait_port 17694
OUT="$(python3 "$ROOT/scripts/drive.py" 17694 'wait 800' 'nodes')"
echo "$OUT"
grep -q 'NODES#1 OK count=0 \[\] avail=0' <<<"$OUT"
grep -q 'INBOX empty' <<<"$OUT"
stop_all

echo "=== 6. Instrumentation (--instrument --experimental-gms-wearable), with both clients ==="
# EndsAtOnceTest first: it leaves the client in the middle of connecting. Every test is to have run, but for the one
# that needs a class the newer client no longer has.
TESTS="$ROOT/testapks/wearable-fixture/src/androidTest/java/dev/apksim/wearablefixture"
COUNT="$(cat "$TESTS/EndsAtOnceTest.java" "$TESTS/WearableInstrumentTest.java" | grep -c '^ *@Test')"
# instrumented CLIENT APK TEST_APK SKIPPED
instrumented() {
  "$ROOT/apksim" --instrument "$3" \
    -e class dev.apksim.wearablefixture.EndsAtOnceTest,dev.apksim.wearablefixture.WearableInstrumentTest \
    --experimental-gms-wearable "$2" >"$TMP/instrument.log" 2>&1 || true
  local skipped
  skipped="$(grep -cE '^INSTRUMENTATION_STATUS_CODE: -[34]' "$TMP/instrument.log" || true)"
  grep -qE "^OK \($COUNT tests\)" "$TMP/instrument.log" && [[ "$skipped" == "$4" ]] \
    || { cat "$TMP/instrument.log"; echo "FAIL: $1: expected $COUNT tests, $4 skipped; $skipped were" >&2; exit 1; }
  echo "OK: $1: $COUNT tests, $skipped skipped"
}
instrumented "$NEWER" "$NEWER_APK" "$NEWER_TEST_APK" 1
instrumented 18.2.0 "$APK" "$TEST_APK" 0

echo "=== 7. A phone and a watch exchange data, with both clients ==="
# paired CLIENT APK TEST_APK: starts the phone, and leaves it running.
paired() {
  SOCK_P="$TMP/paired-$1.sock"
  "$ROOT/apksim" --headless --control 17692 --experimental-gms-wearable \
    --jvm "-Dapksim.experimental.wearablePeer=listen:$SOCK_P" "$2" >"$TMP/paired-phone.log" 2>&1 &
  PORTS=(17692); PIDS=($!)
  wait_port 17692
  local run tests
  # Tests of one run share the service and its connection to the phone.
  for run in servicesAreWoken "channelsToThePeer dataItemsGoBothWays capabilitiesOfThePeer" again; do
    tests="$(printf ',dev.apksim.wearablefixture.PairedTest#%s' $run)"
    "$ROOT/apksim" --instrument "$3" -e class "${tests#,}" -e peer phone-1 \
      --experimental-gms-wearable --jvm "-Dapksim.experimental.wearablePeer=connect:$SOCK_P" "$2" >"$TMP/paired.log" 2>&1 || true
    grep -qE "^OK \($(wc -w <<<"$run" | tr -d ' ') tests?\)" "$TMP/paired.log" || { cat "$TMP/paired.log" "$TMP/paired-phone.log"; exit 1; }
    echo "OK: $1: $run"
  done
}
paired "$NEWER" "$NEWER_APK" "$NEWER_TEST_APK"
stop_all
paired 18.2.0 "$APK" "$TEST_APK"

echo "=== 8. A second node with an id that is taken changes nothing of the first's ==="
python3 "$ROOT/scripts/wearable-duplicate-node.py" "$SOCK_P"
grep -q 'ignoring duplicate node id: watch-1' "$TMP/paired-phone.log"
stop_all

echo "wearable-pilot-check: ALL PASSED"
