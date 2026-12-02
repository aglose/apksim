#!/bin/bash
# The system shell (`apksim os`, native/shell.m, docs/multi-app.md phase 2) end to end on a Mac, driven over its control
# port: two apps (the test app twice: each instance takes its own data slot) opened from the home screen, each in its
# own process; the first on its Shader tab keeps ~120 fps in the window while the second idles in the background;
# switching back is a `resume`, not a launch; the gesture bar's swipe up goes home, up and hold opens recents; the
# apps' icons are cached for the next start; an app closed and opened again shows its new instance's frames; quitting
# the shell ends every app, and so does SIGTERM while an app is still starting; an HTTP request to the control port
# runs nothing. With the peer fixture (testapks/composeapp: ./gradlew :peer:assembleDebug) as a third app, also the
# test app's startActivityForResult answered by the peer across processes (phase 3), and the peer's service bound and
# called through AIDL, its app started in the background, and its death seen by the test app (phase 4). Mac only (shared
# IOSurfaces).
# Needs scripts/build.sh and scripts/build-native.sh. Usage: scripts/multiapp-check.sh [APK] [OUT] [PEER_APK]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="${1:-$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk}"
OUT="${2:-}"; [[ -n "$OUT" ]] || OUT="$(mktemp -d -t multiapp-check)"
OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
[[ "$(uname)" == Darwin ]] || { echo "multiapp-check: Mac only" >&2; exit 2; }
[[ -x "$ROOT/work/runtime/apksim-shell" ]] || { echo "multiapp-check: run scripts/build-native.sh" >&2; exit 2; }
PEER="${3:-$ROOT/testapks/composeapp/peer/build/outputs/apk/debug/peer-debug.apk}"
[[ -f "$PEER" ]] || PEER=""
APP=app-debug
LOG="$OUT/shell.log"
"$ROOT/apksim" os --control auto "$APK" "$APK" ${PEER:+"$PEER"} > "$LOG" 2>&1 &
SHELL_PID=$!
PORT="" P1="" P2=""
fail() {
  echo "multiapp-check: FAIL $1" >&2
  echo "== shell log" >&2; tail -20 "$LOG" >&2
  dir="$(sed -n 's/.*shell logs in //p' "$LOG" | head -1)"
  for f in "$dir"/*.log; do [[ -f "$f" ]] && { echo "== $f" >&2; tail -15 "$f" >&2; }; done
  exit 1
}
cleanup() {
  [[ -n "$PORT" ]] && python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  # The shell's quit asks each app to quit, up to 1.5 s each: give it that before ending it.
  for _ in $(seq 1 20); do kill -0 "$SHELL_PID" 2>/dev/null || break; sleep 0.25; done
  kill "$SHELL_PID" 2>/dev/null || true
  # An app the shell did not end (a failed run) is quit through its own port.
  for p in $P1 $P2; do python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true; done
}
trap cleanup EXIT
ok() { echo "multiapp-check: ok $1"; }
# sh CMD: one shell command, its answer.
sh() { python3 - "$PORT" "$1" <<'EOF'
import socket, sys
s = socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=30)
s.sendall((sys.argv[2] + "\n").encode())
f = s.makefile()
print(f.readline().strip())
EOF
}
# field KEY: the app KEY's "state:port:fps" from `state`.
app() { sh state | tr ' ,' '\n\n' | sed -n "s/^\(apps=\)\{0,1\}$1:\(.*\)/\2/p" | head -1; }
# wait_for WHAT SECONDS CONDITION...
wait_for() {
  local what="$1" secs="$2"; shift 2
  local end=$((SECONDS + secs))
  until "$@"; do ((SECONDS < end)) || fail "$what within $secs s ($(sh state))"; sleep 0.25; done
}

for _ in $(seq 1 80); do
  PORT="$(sed -n 's/.*\[apksim\] shell control port \([0-9]*\).*/\1/p' "$LOG" | head -1)"
  [[ -n "$PORT" ]] && break
  kill -0 "$SHELL_PID" 2>/dev/null || fail "the shell ended"
  sleep 0.25
done
[[ -n "$PORT" ]] || fail "no shell control port"
[[ "$(sh state)" == mode=home* ]] || fail "the shell does not start on its home screen: $(sh state)"
ok "home screen up (control port $PORT)"
sh "shot $OUT/home.png" >/dev/null

# A page in a browser can POST to a loopback port: an HTTP request is closed unanswered, and its body's lines (here a
# `shot`, which writes a file) do not run as commands.
rm -f "$OUT/http.png"
curl -s -m 3 -o /dev/null -X POST -H 'Content-Type: text/plain' --data-binary "shot $OUT/http.png
" "http://127.0.0.1:$PORT/" || true
sleep 1
[[ ! -e "$OUT/http.png" ]] || fail "a command in an HTTP POST's body ran"
[[ "$(sh state)" == mode=home* ]] || fail "the shell does not answer after an HTTP request: $(sh state)"
ok "an HTTP request to the control port runs nothing"

# 1. The first app, from its home icon (the dock's first: the shell taps it as a click would).
running() { [[ "$(app "$1")" == running:* ]]; }
sh "open $APP" >/dev/null
wait_for "the first app running" 120 running "$APP"
P1="$(app "$APP" | cut -d: -f2)"
python3 "$ROOT/scripts/drive.py" "$P1" 'wait 2500' >/dev/null
ok "first app up in its own process (port $P1)"
sh "shot $OUT/app1.png" >/dev/null

# 2. Home, then the second app: the first goes to the background with its state.
sh home >/dev/null
sleep 0.5
[[ "$(app "$APP")" == background:* ]] || fail "the first app is not in the background after home: $(sh state)"
sh "open $APP-2" >/dev/null
wait_for "the second app running" 120 running "$APP-2"
P2="$(app "$APP-2" | cut -d: -f2)"
[[ "$P1" != "$P2" ]] || fail "both apps answered on one port"
ok "second app up in its own process (port $P2) while the first is in the background"

# 3. Back to the first, on its Shader tab: ~120 fps reach the window while the second idles.
sh "open $APP" >/dev/null
sleep 0.5
[[ "$(app "$APP")" == running:* && "$(app "$APP-2")" == background:* ]] || fail "switching back: $(sh state)"
python3 "$ROOT/scripts/drive.py" "$P1" 'tap 720 1690' 'wait 2500' >/dev/null
fps=0
for _ in 1 2 3; do sleep 1.05; f="$(sh "fps $APP")"; ((f > fps)) && fps=$f; done
((fps >= 100)) || fail "the front app's frames reached the shell at $fps fps, wanted ~120"
bg="$(sh "fps $APP-2")"
((bg <= 2)) || fail "the background app still sends $bg frames a second"
ok "front app at $fps fps in the window, background app at $bg"
sh "shot $OUT/shader.png" >/dev/null

# 4. The gesture bar: swipe up from it goes home; up and hold opens recents.
sh "swipe 411 1770 411 1100 250" >/dev/null
sleep 0.5
[[ "$(sh state)" == mode=home* ]] || fail "swipe up from the gesture bar did not go home: $(sh state)"
sh "open $APP" >/dev/null
sleep 0.6
sh "swipe 411 1770 411 1100 250 500" >/dev/null
sleep 0.5
[[ "$(sh state)" == mode=recents* ]] || fail "swipe up and hold did not open recents: $(sh state)"
sh "shot $OUT/recents.png" >/dev/null
ok "gestures: home and recents"

# 5. Icons cached for the next start (the instance draws its own launcher icon), by the APK's path.
STATE="${APKSIM_HOME:-$ROOT/work}"
icon="$(ls "$STATE/cache/shell/$APP"-*.png 2>/dev/null | head -1)"
[[ -s "$icon" ]] || fail "no cached icon in $STATE/cache/shell for $APP"
ok "icon cached"

# 6. Closed, then opened again: the new instance's frames reach the window (its frame numbers start again at 1, below
# the old instance's).
sh "close $APP-2" >/dev/null
stopped() { [[ "$(app "$1")" == stopped:* ]]; }
wait_for "the second app closed" 20 stopped "$APP-2"
sh "open $APP-2" >/dev/null
wait_for "the second app running again" 120 running "$APP-2"
P2="$(app "$APP-2" | cut -d: -f2)"
shown() { (($(sh "shown $1") > 0)); }
wait_for "the reopened app's frames in the window" 15 shown "$APP-2"
ok "an app closed and opened again shows its new instance (port $P2)"

# 6b. Across apps: the test app asks the peer (an implicit intent for its ANSWER activity); the peer opens over it
# with the question, and its answer comes back to the test app, which returns to the front.
if [[ -n "$PEER" ]]; then
  sh "open $APP" >/dev/null
  wait_for "the test app in front" 20 running "$APP"
  P1="$(app "$APP" | cut -d: -f2)"
  python3 "$ROOT/scripts/drive.py" "$P1" 'open apksim://crossapp' settle >/dev/null
  python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "peer installed: yes" || fail "the test app does not see the peer"
  python3 "$ROOT/scripts/drive.py" "$P1" 'tap-text Ask the peer' >/dev/null
  front() { [[ "$(sh state)" == *"front=$1 "* ]]; }
  wait_for "the peer in front" 20 front peer-debug
  wait_for "the peer running" 120 running peer-debug
  PP="$(app peer-debug | cut -d: -f2)"
  asked() { python3 "$ROOT/scripts/drive.py" "$PP" nodes | grep -q "question: six times seven?"; }
  wait_for "the question on the peer's screen" 20 asked
  sh "shot $OUT/crossapp-asked.png" >/dev/null
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Answer' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  answered() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "answer: ok, 42 from dev.apksim.peer"; }
  wait_for "the peer's answer in the test app" 20 answered
  sh "shot $OUT/crossapp-answered.png" >/dev/null
  ok "across apps: the peer answered the test app's request (port $PP)"

  # 6c. A service across apps (phase 4): with the peer closed, the test app binds its service; the shell starts the
  # peer in the background (the test app stays in front, and the peer stays out of recents), the two call each other
  # through AIDL directly, and closing the peer tells the test app its binding died.
  sh "close peer-debug" >/dev/null
  wait_for "the peer closed" 20 stopped peer-debug
  python3 "$ROOT/scripts/drive.py" "$P1" 'open apksim://crossapp' settle 'tap-text Bind the service' >/dev/null
  connected() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "service: connected to .PeerService"; }
  wait_for "the peer's service bound (its app started in the background)" 120 connected
  [[ "$(sh state)" == *"front=$APP "* ]] || fail "binding a service brought its app to the front: $(sh state)"
  python3 "$ROOT/scripts/drive.py" "$P1" 'tap-text Call the service' >/dev/null
  latency() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "latency: 10000 calls"; }
  wait_for "10,000 calls to the peer's service" 60 latency
  nodes="$(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
  grep -q "calls: add 13=true, hello test app from dev.apksim.peer, echo same=true" <<<"$nodes" || fail "the calls to the peer's service"
  grep -q "callback: 2 from dev.apksim.peer on a binder thread" <<<"$nodes" || fail "the peer's callback"
  each="$(grep -o 'latency: 10000 calls, [0-9.]* us each' <<<"$nodes" | head -1)"
  sh "shot $OUT/crossapp-service.png" >/dev/null
  sh "close peer-debug" >/dev/null
  died() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "service: disconnected, binding died"; }
  wait_for "the test app told the peer's app ended" 20 died
  sh "shot $OUT/crossapp-service-died.png" >/dev/null
  ok "a service across apps: bound with its app in the background, AIDL calls and a callback, death ($each)"
fi

# 7. Quitting the shell ends every app's instance.
sh quit >/dev/null || true
PORT=""
sleep 3
for p in "$P1" "$P2"; do
  python3 "$ROOT/scripts/drive.py" "$p" ping >/dev/null 2>&1 && fail "the app on port $p outlived the shell"
done
ok "the shell's quit ended both apps"

# 8. SIGTERM while an app is still starting: it has no control port yet to send `quit` to, so the shell ends its
# launcher's client, and the instance with it. (The shell ignores the signals it watches; its children must not
# inherit that, or the SIGTERM does nothing and the instance stays, holding its port and data slot.)
for _ in $(seq 1 20); do kill -0 "$SHELL_PID" 2>/dev/null || break; sleep 0.25; done
LOG="$OUT/shell-2.log"
"$ROOT/apksim" os --control auto "$APK" > "$LOG" 2>&1 &
SHELL_PID=$!
for _ in $(seq 1 80); do
  PORT="$(sed -n 's/.*\[apksim\] shell control port \([0-9]*\).*/\1/p' "$LOG" | head -1)"
  [[ -n "$PORT" ]] && break
  kill -0 "$SHELL_PID" 2>/dev/null || fail "the second shell ended"
  sleep 0.25
done
[[ -n "$PORT" ]] || fail "no control port from the second shell"
sh "open $APP" >/dev/null
sleep 0.15
kids="$(pgrep -P "$SHELL_PID" || true)"
[[ -n "$kids" ]] || fail "the starting app has no process under the shell"
kill -TERM "$SHELL_PID"
PORT=""
gone() { local k; for k in $kids; do kill -0 "$k" 2>/dev/null && return 1; done; return 0; }
end=$((SECONDS + 8))
until gone; do
  ((SECONDS < end)) || { kill -KILL $kids 2>/dev/null || true; fail "an app that was starting outlived a shell ended by SIGTERM"; }
  sleep 0.25
done
ok "SIGTERM while an app starts ends that app too"
echo "multiapp-check: passed (screenshots in $OUT)"
