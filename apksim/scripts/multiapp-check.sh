#!/bin/bash
# The system shell (`apksim os`, native/shell.m, docs/multi-app.md phase 2) end to end on a Mac, driven over its control
# port: two apps (the test app twice: each instance takes its own data slot) opened from the home screen, each in its
# own process; the first on its Shader tab keeps ~120 fps in the window while the second idles in the background;
# switching back is a `resume`, not a launch; the gesture bar's swipe up goes home, up and hold opens recents, along
# it switches to the previous app and back; Back is a swipe in from a side edge; the drawer opens with a swipe up on
# home and closes pulled down; predictive back (the app's answer, a cancelled swipe, back to home); three-button
# navigation; the notification shade with an app's notification and quick settings; an icon moved on home and saved;
# the weather line; the apps' icons are cached for the next start; an app closed and opened again shows its
# new instance's frames; quitting the shell ends every app, and so does SIGTERM while an app is still starting; an HTTP
# request to the control port runs nothing. With the peer fixture (testapks/composeapp: ./gradlew :peer:assembleDebug) as a third app, also the
# test app's startActivityForResult answered by the peer across processes (phase 3), including a request left pending
# across a task switch that must arrive once (issue 1023), and the peer's service bound and
# called through AIDL, its app started in the background, and its death seen by the test app (phase 4). Mac only (shared
# IOSurfaces).
# Needs scripts/build.sh and scripts/build-native.sh. Usage: scripts/multiapp-check.sh [APK] [OUT] [PEER_APK]
# scripts/multiapp-check.sh --parse-check   (Linux or Mac: the nodes parsers below, against representative dumps)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

# nodes dumps quote each label: text="token: ask-1-123" role="text". The token stops before that closing quote.
parse_peer_token() { sed -n 's/.*token: \([^" |]*\).*/\1/p' | head -1; }
# Exact count: callbacks: 10 must not pass as callbacks: 1.
has_callbacks() { grep -Eq "callbacks: $1([^0-9]|$)"; }

if [[ "${1:-}" == --parse-check ]]; then
  fail_parse() { echo "multiapp-check: FAIL parse $1" >&2; exit 1; }
  token_nodes='[10,20,30,40] text="token: ask-1-123" role="text" ; '
  got="$(printf '%s\n' "$token_nodes" | parse_peer_token)"
  [[ "$got" == "ask-1-123" ]] || fail_parse "token from $token_nodes was '$got', wanted ask-1-123"
  none="$(printf '%s\n' '[0,0,1,1] text="token: (none)" role="text" ; ' | parse_peer_token)"
  [[ "$none" == "(none)" ]] || fail_parse "missing token was '$none', wanted (none)"
  printf '%s\n' '[0,0,1,1] text="callbacks: 1" role="text" ; ' | has_callbacks 1 \
    || fail_parse "callbacks: 1 did not match an exact count of 1"
  if printf '%s\n' '[0,0,1,1] text="callbacks: 10" role="text" ; ' | has_callbacks 1; then
    fail_parse "callbacks: 10 passed as callbacks: 1"
  fi
  if printf '%s\n' '[0,0,1,1] text="callbacks: 20" role="text" ; ' | has_callbacks 2; then
    fail_parse "callbacks: 20 passed as callbacks: 2"
  fi
  printf '%s\n' '[0,0,1,1] text="callbacks: 0" role="text" ; [0,0,1,1] text="answer: asking" role="text" ; ' | has_callbacks 0 \
    || fail_parse "callbacks: 0 did not match an exact count of 0"
  echo "multiapp-check: parse ok"
  exit 0
fi

APK="${1:-$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk}"
OUT="${2:-}"; [[ -n "$OUT" ]] || OUT="$(mktemp -d "${TMPDIR:-/tmp}/multiapp-check.XXXXXX")"
OUT="$(mkdir -p "$OUT" && cd "$OUT" && pwd)"
[[ "$(uname)" == Darwin ]] || { echo "multiapp-check: Mac only" >&2; exit 2; }
[[ -x "$ROOT/work/runtime/apksim-shell" ]] || { echo "multiapp-check: run scripts/build-native.sh" >&2; exit 2; }
PEER="${3:-$ROOT/testapks/composeapp/peer/build/outputs/apk/debug/peer-debug.apk}"
[[ -f "$PEER" ]] || PEER=""
APP=app-debug
LOG="$OUT/shell.log"
# --weather off: the check needs no network (its weather line is set below).
"$ROOT/apksim" os --window background --control auto --weather off "$APK" "$APK" ${PEER:+"$PEER"} > "$LOG" 2>&1 &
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
  for p in $P1 $P2; do APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$p" quit >/dev/null 2>&1 || true; done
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

# Check that an old card can switch back to live frames by gesture too.
parked() { [[ "$(sh "presentation $1")" == 'feed=0 recent=1 '*"frame=1" ]]; }
wait_for "the shader card retained after releasing the feed" 10 parked "$APP"
shader_count="$(sh "shown $APP")"

# 4b. Along the gesture bar: the app before this one in recents slides in, and a swipe back the other way returns
# (recents keeps its order for a moment after a quick switch). Each is a `resume` of a running app, not a launch.
sh "open $APP-2" >/dev/null
sleep 0.8
sh "swipe 250 1770 650 1770 200" >/dev/null
sleep 0.6
[[ "$(sh state)" == "mode=app front=$APP "* ]] || fail "a swipe right along the gesture bar did not bring the previous app: $(sh state)"
[[ "$(app "$APP-2")" == background:* ]] || fail "the app a quick switch left is not in the background: $(sh state)"
(( $(sh "shown $APP") > shader_count )) || fail "quick switch left the shader frozen"
sh "swipe 650 1770 250 1770 200" >/dev/null
sleep 0.6
[[ "$(sh state)" == "mode=app front=$APP-2 "* ]] || fail "a swipe back along the gesture bar did not return: $(sh state)"
# A short drag from the bar settles back, and a drag up along a side edge stays the app's (a scroll, not Back).
sh "swipe 411 1770 411 1700 150" >/dev/null
sh "swipe 6 1300 6 700 200" >/dev/null
sleep 0.4
[[ "$(sh state)" == "mode=app front=$APP-2 "* ]] || fail "a short drag from the bar or a scroll along the edge left the app: $(sh state)"
# Back: in from a side edge. On the app's first screen it leaves the app (its task goes to the back, as on Android 12
# and later), and from the drawer it returns home; a swipe that comes back to the edge does nothing.
sh "swipe 4 900 200 900 150" >/dev/null
wait_for "Back from the edge leaves the app's first screen" 5 eval '[[ "$(sh state)" == mode=home* ]]'
sh "swipe 411 1200 411 500 250" >/dev/null
sleep 0.5
[[ "$(sh state)" == mode=drawer* ]] || fail "a swipe up on home did not open the drawer: $(sh state)"
sh "shot $OUT/drawer.png" >/dev/null
sh "swipe 818 900 600 900 150" >/dev/null
sleep 0.5
[[ "$(sh state)" == mode=home* ]] || fail "Back from the right edge did not close the drawer: $(sh state)"
sh drawer >/dev/null
sleep 0.5
sh "swipe 411 500 411 1300 250" >/dev/null
sleep 0.5
[[ "$(sh state)" == mode=home* ]] || fail "pulling the drawer down did not close it: $(sh state)"
ok "gestures: quick switch, Back from the edges, the drawer"

# 4c. Predictive back: the app says where Back would go (its first screen: home), and a swipe held halfway shows the
# window shrunk over home; let go short of the threshold, it comes back; let go past it, home.
sh "open $APP" >/dev/null
sleep 0.8
back="$(python3 "$ROOT/scripts/drive.py" "$P1" 'backgesture start 10 900 left' 'backgesture cancel' 2>&1 | head -1)"
[[ "$back" == *"target=home"* ]] || fail "the app's first screen does not say Back goes home: $back"
sh "swipe 4 900 40 900 300" >/dev/null
sleep 0.6
[[ "$(sh state)" == "mode=app front=$APP "* ]] || fail "a back swipe let go short of the threshold left the app: $(sh state)"
sh "swipe 4 900 300 900 300" >/dev/null
wait_for "a predictive back to home" 5 eval '[[ "$(sh state)" == mode=home* ]]'
ok "predictive back: the app's answer, cancel, back to home"

# 4d. Three-button navigation: every running app gets the 48 dp bar (`bars nav buttons`), and Back, Home and Recents
# are buttons; then gestures again.
sh "open $APP" >/dev/null
sleep 0.8
sh "nav buttons" >/dev/null
sleep 0.5
bars="$(python3 "$ROOT/scripts/drive.py" "$P1" bars 2>&1)"
[[ "$bars" == *"nav buttons"* ]] || fail "the app did not get three-button navigation: $bars"
sh "tap 575 1734" >/dev/null  # Recents
sleep 0.6
[[ "$(sh state)" == mode=recents* ]] || fail "the Recents button did not open recents: $(sh state)"
sh "tap 411 1734" >/dev/null  # Home
sleep 0.6
[[ "$(sh state)" == mode=home* ]] || fail "the Home button did not go home: $(sh state)"
sh "nav gestures" >/dev/null
sleep 0.3
bars="$(python3 "$ROOT/scripts/drive.py" "$P1" bars 2>&1)"
[[ "$bars" == *"nav gesture"* ]] || fail "the app did not get gesture navigation back: $bars"
ok "three-button navigation: the apps' bar, Recents and Home"

# 4e. The notification shade: an app's urgent notification reaches the shell (status bar, heads-up, shade); a pull from
# the status bar opens the shade, Back closes it; airplane mode turns every app's Wi-Fi off and back on.
python3 "$ROOT/scripts/drive.py" "$P1" 'permission grant android.permission.POST_NOTIFICATIONS' \
  'open apksim://notify?kind=urgent' >/dev/null
wait_for "the app's notification in the shell" 10 eval '[[ "$(sh notes)" == *"Gate change"* ]]'
sh "shot $OUT/headsup.png" >/dev/null
sh "swipe 411 10 411 900 250" >/dev/null
sleep 0.5
[[ "$(sh state)" == *"shade=open"* ]] || fail "a pull from the status bar did not open the shade: $(sh state)"
sh "shot $OUT/shade.png" >/dev/null
sh back >/dev/null
sleep 0.4
[[ "$(sh state)" == *"shade=closed"* ]] || fail "Back did not close the shade: $(sh state)"
sh "qs airplane on" >/dev/null
sleep 0.3
wifi="$(python3 "$ROOT/scripts/drive.py" "$P1" 'network wifi' 2>&1)"
[[ "$wifi" == *"wifi off"* ]] || fail "airplane mode left the app's Wi-Fi on: $wifi"
sh "qs airplane off" >/dev/null
sleep 0.3
wifi="$(python3 "$ROOT/scripts/drive.py" "$P1" 'network wifi' 2>&1)"
[[ "$wifi" == *"wifi on"* ]] || fail "the end of airplane mode left the app's Wi-Fi off: $wifi"
python3 "$ROOT/scripts/drive.py" "$P1" 'notifications clear' >/dev/null
wait_for "the cleared notification gone from the shell" 10 eval '[[ "$(sh notes)" == none ]]'
ok "notifications: the shell's status bar and shade, quick settings"

# 4f. Moving an icon on home: a long press picks the app's icon up, a drag puts it in an empty slot, and it is saved;
# then it goes back where it was. Slots in device pixels, as the shell lays them out at its default size.
slot_xy() { python3 - "$1" <<'PY'
import sys
s = sys.argv[1]
cell = (411 - 28) / 4
dock = 24 + 22 + 50 + 22 + 30
top, bottom = 891 - 24 - 16, dock + 30 + 26
if s.startswith("dock:"):
    x, y = 14 + cell * (int(s[5:]) + 0.5), dock
else:
    c, r = map(int, s[5:].split(","))
    x, y = 14 + cell * (c + 0.5), top - (top - bottom) / 5 * (r + 0.5) + 11
print(round(x * 2), round((891 - y) * 2))
PY
}
sh home >/dev/null
sleep 0.4
was="$(sh slots | tr ' ' '\n' | sed -n "s/^$APP=//p")"
free=""
for s in grid:0,1 grid:1,1 grid:2,1 grid:3,1 grid:0,2 grid:1,2; do
  [[ "$(sh slots)" == *"=$s"* ]] || { free="$s"; break; }
done
if [[ "$was" != - && -n "$free" ]]; then
  read -r fx fy <<<"$(slot_xy "$was")"
  read -r tx ty <<<"$(slot_xy "$free")"
  sh "drag $fx $fy $tx $ty 700 400" >/dev/null
  sleep 0.5
  [[ "$(sh slots)" == *"$APP=$free"* ]] || fail "a dragged icon did not land in $free: $(sh slots)"
  grep -q "$free" "${APKSIM_HOME:-$ROOT/work}/cache/shell/home.plist" || fail "home.plist did not keep the icon's place"
  sh "drag $tx $ty $fx $fy 700 400" >/dev/null
  sleep 0.5
  [[ "$(sh slots)" == *"$APP=$was"* ]] || fail "the icon did not go back to $was: $(sh slots)"
  ok "home: an icon picked up, moved and saved"
else
  echo "multiapp-check: skipped moving an icon ($APP is not on home, or no slot is free)"
fi

# 4g. The weather line under the date: what it shows (set here, so the check does not depend on the network).
sh "weather set 21 rain" >/dev/null
[[ "$(sh weather)" == *"rain"* ]] || fail "the weather line did not take a value: $(sh weather)"
ok "weather line"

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
  peer_cmd() { python3 "$ROOT/scripts/drive.py" "$PP" "$1" | sed 's/^.* -> //'; }
  [[ "$(peer_cmd stack)" == dev.apksim.peer.AnswerActivity=resumed ]] || fail "unexpected task under the question: $(peer_cmd stack)"
  wait_for "the first question drawn in the shell" 10 shown peer-debug
  sh "shot $OUT/crossapp-asked.png" >/dev/null
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Answer' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  answered() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "answer: ok, 42 from dev.apksim.peer"; }
  wait_for "the peer's answer in the test app" 20 answered
  # An unregistered name reaches Mach lookup only once the instance has released its single watch.
  # Checking this too catches a shell that merely dropped its reference to a still-running reader.
  display_released() {
    [[ "$(sh 'presentation peer-debug')" == 'feed=0 recent=0 '* && "$(sh 'snapshot peer-debug')" == none &&
       "$(peer_cmd activity)" == none &&
       "$(peer_cmd "surfacewatch dev.apksim.unregistered.$$")" == *"no Mach service"* ]]
  }
  wait_for "the empty task's feed, watcher and Recents card gone" 10 display_released
  [[ "$(sh 'presentation peer-debug')" == *'frame=0' ]] || fail "empty task retained its last frame"
  sh "shot $OUT/crossapp-answered.png" >/dev/null
  ok "across apps: the peer answered the test app's request (port $PP)"

  # 6b2. A result after a task switch (issue 1023): the caller counts callbacks, a unique token is the answer, and a
  # request left pending while the peer is left and an unrelated app (the second test-app instance) is visited must
  # not arrive early, must arrive once, and must stay once after another switch. Same for cancellation.
  # This is the macOS shell path. scripts/crossapp-check.py covers the same scenarios on the headless protocol path.
  peer_token() { python3 "$ROOT/scripts/drive.py" "$PP" nodes | parse_peer_token; }
  ask_uniquely() {
    sh "open $APP" >/dev/null
    wait_for "the test app in front" 20 running "$APP"
    python3 "$ROOT/scripts/drive.py" "$P1" 'open apksim://crossapp' settle 'tap-text Ask uniquely' >/dev/null
    wait_for "the peer in front" 20 front peer-debug
    PP="$(app peer-debug | cut -d: -f2)"
    asked() { python3 "$ROOT/scripts/drive.py" "$PP" nodes | grep -q "question: six times seven?"; }
    wait_for "the question on the peer's screen" 20 asked
    TOKEN="$(peer_token)"
    [[ -n "$TOKEN" && "$TOKEN" != "(none)" ]] || fail "the peer did not show a unique token: $(python3 "$ROOT/scripts/drive.py" "$PP" nodes)"
  }
  pending_unanswered() {
    local nodes
    nodes="$(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
    has_callbacks 0 <<<"$nodes" && grep -q "answer: asking" <<<"$nodes"
  }
  answered_once() {
    local nodes
    nodes="$(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
    has_callbacks 1 <<<"$nodes" && grep -q "$1" <<<"$nodes"
  }
  switch_through_other() {
    local leave="$1"
    sh home >/dev/null
    sleep 0.4
    sh "open $APP-2" >/dev/null
    wait_for "the unrelated app in front" 20 front "$APP-2"
    sh home >/dev/null
    sleep 0.4
    sh "open $leave" >/dev/null
    wait_for "$leave in front again" 20 front "$leave"
  }
  # nodes lists only VISIBLE windows, and a stopped caller defers a result until it starts again.
  show_caller() {
    sh "open $APP" >/dev/null
    wait_for "the test app in front" 20 front "$APP"
    python3 "$ROOT/scripts/drive.py" "$P1" settle >/dev/null
  }

  # No-switch control: unique answer, then cancellation.
  ask_uniquely
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Answer' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  wait_for "one unique answer with no switch" 20 answered_once "answer: ok, $TOKEN from dev.apksim.peer"
  ok "no-switch control: a unique answer arrives once ($TOKEN)"
  ask_uniquely
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Decline' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  wait_for "one cancelled callback with no switch" 20 answered_once "answer: cancelled"
  ok "no-switch control: a declined request is cancelled once"

  # Leave the peer before it answers, visit the unrelated app, come back: no early result.
  ask_uniquely
  switch_through_other peer-debug
  show_caller
  pending_unanswered || fail "leaving the peer and switching apps delivered a result early: $(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
  ok "a pending request is not answered by leaving the peer and switching apps"
  sh "open peer-debug" >/dev/null
  wait_for "the peer in front to answer" 20 front peer-debug
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Answer' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  wait_for "one unique answer after the pending switch" 20 answered_once "answer: ok, $TOKEN from dev.apksim.peer"
  switch_through_other "$APP"
  python3 "$ROOT/scripts/drive.py" "$P1" settle >/dev/null
  answered_once "answer: ok, $TOKEN from dev.apksim.peer" || fail "another switch delivered the unique answer again: $(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
  ok "after a pending switch, the unique answer arrives once and stays once ($TOKEN)"

  ask_uniquely
  switch_through_other peer-debug
  show_caller
  pending_unanswered || fail "leaving the peer and switching apps cancelled the request early: $(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
  ok "a pending request is not cancelled by leaving the peer and switching apps"
  sh "open peer-debug" >/dev/null
  wait_for "the peer in front to decline" 20 front peer-debug
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Decline' >/dev/null
  wait_for "the test app back in front" 20 front "$APP"
  wait_for "one cancelled callback after the pending switch" 20 answered_once "answer: cancelled"
  switch_through_other "$APP"
  python3 "$ROOT/scripts/drive.py" "$P1" settle >/dev/null
  answered_once "answer: cancelled" || fail "another switch delivered the cancellation again: $(python3 "$ROOT/scripts/drive.py" "$P1" nodes)"
  ok "after a pending switch, cancellation arrives once and stays once"

  # Close a foreground child with a pending request. Only its caller should come back.
  ask_uniquely
  sh "close peer-debug" >/dev/null
  wait_for "the peer closed" 20 stopped peer-debug
  wait_for "the caller resumed after the peer exited" 10 front "$APP"
  wait_for "one cancellation after the peer exited" 10 answered_once "answer: cancelled"
  ok "closing the foreground peer restored its caller and cancelled the pending request once"

  # 6c. A service across apps (phase 4): with the peer closed, the test app binds its service; the shell starts the
  # peer in the background (the test app stays in front, and the peer stays out of recents), the two call each other
  # through AIDL directly, and closing the peer tells the test app its binding died.
  python3 "$ROOT/scripts/drive.py" "$P1" 'open apksim://crossapp' settle 'tap-text Bind the service' >/dev/null
  connected() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "service: connected to .PeerService"; }
  wait_for "the peer's service bound (its app started in the background)" 120 connected
  [[ "$(sh state)" == *"front=$APP "* ]] || fail "binding a service brought its app to the front: $(sh state)"
  PP="$(app peer-debug | cut -d: -f2)"
  peer_pid() { peer_cmd stats | grep -Eo 'pid=[0-9]+'; }
  pid="$(peer_pid)"
  [[ -n "$pid" && "$(peer_cmd activity)" == none && "$(sh 'shown peer-debug')" == 0 ]] || fail "binding started a task"
  peer_cmd stats | grep -Eq 'frames=0([^0-9]|$)' || fail "the bound peer drew a frame"
  [[ "$(sh 'presentation peer-debug')" == 'feed=0 recent=0 visible=1 active=0 frame=0' ]] || fail "unexpected background presentation"
  # Finish the only activity while keeping the binding. A new watch starts its sequence at 1,
  # but the shell's shown count belongs to the process, so it must advance past the previous frame.
  python3 "$ROOT/scripts/drive.py" "$P1" 'tap-text Ask the peer' >/dev/null
  wait_for "a screen over the bound service" 10 shown peer-debug
  wait_for "the question while bound" 10 asked
  python3 "$ROOT/scripts/drive.py" "$PP" 'tap-text Answer' >/dev/null
  wait_for "the answer while bound" 10 answered
  wait_for "display released with the service still bound" 10 display_released
  connected || fail "finishing the peer's task lost the binding"
  before="$(sh 'shown peer-debug')"
  sh 'open peer-debug' >/dev/null
  sh 'open peer-debug' >/dev/null
  fresh_frame() { (($(sh 'shown peer-debug') > before)); }
  wait_for "a new frame from the reattached feed" 15 fresh_frame
  full="$(sh 'snapshot peer-debug')"
  [[ "$full" == 'width=822 height=1782 surfaceBytes='*' compressedBytes=0' ]] || fail "unexpected live frame: $full"
  [[ "$(sh 'presentation peer-debug')" == 'feed=1 recent=1 visible=1 active=0 frame=1' ]] || fail "the peer was not presented"
  sh home >/dev/null
  sh recents >/dev/null
  [[ "$(sh 'presentation peer-debug')" == 'feed=1 recent=1 '* ]] || fail "Home immediately detached the feed"
  # Go back through the card while its feed is still up, then leave the app long enough to shed the ring.
  before="$(sh 'shown peer-debug')"
  sh 'tap 411 800' >/dev/null
  wait_for "a fresh frame after a quick return" 10 fresh_frame
  [[ "$(sh 'snapshot peer-debug')" == "$full" ]] || fail "quick return didn't keep the live frame size"
  # Advance past the first pins. The next watch starts counting at 1 again.
  for _ in 1 2 3; do
    before="$(sh 'shown peer-debug')"
    peer_cmd redraw >/dev/null
    wait_for "the peer redraw" 10 fresh_frame
  done
  sh recents >/dev/null
  retained_card() {
    [[ "$(sh 'presentation peer-debug')" == 'feed=0 recent=1 visible=1 active=0 frame=1' &&
       "$(peer_cmd "surfacewatch dev.apksim.unregistered.$$")" == *"no Mach service"* ]]
  }
  wait_for "one retained frame in Recents without a watcher" 10 retained_card
  # The worker finishes after the watcher stops. Include the lossless Screenshot copy in the budget.
  reduced_card() {
    local snap
    snap="$(sh 'snapshot peer-debug')"
    [[ "$snap" != "$full" && "$snap" != none ]] || return 1
    python3 - "$full" "$snap" <<'PY'
import sys
def parse(line):
    return {k: int(v) for k, v in (item.split("=") for item in line.split())}
full, card = map(parse, sys.argv[1:])
size = card["surfaceBytes"] + card["compressedBytes"]
sys.exit(0 if all(round(full[k] * .5) <= card[k] <= round(full[k] * .7) for k in ("width", "height"))
         and card["compressedBytes"] > 0 and size <= .85 * full["surfaceBytes"] else 1)
PY
  }
  wait_for "the idle peer's smaller Recents preview" 10 reduced_card
  sh "shot $OUT/peer-recents.png" >/dev/null
  before="$(sh 'shown peer-debug')"
  sh 'tap 411 800' >/dev/null
  wait_for "the live screen replacing the retained frame" 10 fresh_frame
  [[ "$(sh 'snapshot peer-debug')" == "$full" ]] || fail "return didn't restore the full frame"
  wait_for "the peer in front from its card" 10 front peer-debug
  resumed_once() { [[ "$(peer_cmd stack)" == dev.apksim.peer.MainActivity=resumed ]]; }
  wait_for "one resumed launcher after repeated taps and Recents" 10 resumed_once
  [[ "$(peer_pid)" == "$pid" ]] || fail "opening the service's app replaced its process"
  show_caller
  ok "empty peer released its display, Recents reduced the frame, both returns restored full size and kept the PID"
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

  # 6d. Cold provider and explicit broadcast. Exercise both paths from a stopped process.
  wait_for "the service process closed" 20 stopped peer-debug
  background_only() {
    PP="$(app peer-debug | cut -d: -f2)"
    front "$APP" && [[ "$(sh 'presentation peer-debug')" == 'feed=0 recent=0 '* ]] &&
      [[ "$(peer_cmd activity)" == none ]] && peer_cmd stats | grep -Eq 'frames=0([^0-9]|$)'
  }
  python3 "$ROOT/scripts/drive.py" "$P1" 'open apksim://crossapp' settle 'drag 411 1500 411 300' settle \
    'drag 411 1500 411 300' settle 'tap-text Use its provider' >/dev/null
  file_read() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "provider file: a file from the peer"; }
  wait_for "the file from the cold provider" 20 file_read
  background_only || fail "provider lookup presented the peer"
  sh "close peer-debug" >/dev/null
  wait_for "the provider process closed" 20 stopped peer-debug
  python3 "$ROOT/scripts/drive.py" "$P1" 'drag 411 1500 411 300' settle 'tap-text Ping the peer' >/dev/null
  pong() { python3 "$ROOT/scripts/drive.py" "$P1" nodes | grep -q "pong 2 from dev.apksim.peer"; }
  wait_for "the explicit broadcast answered" 20 pong
  background_only || fail "broadcast presented the peer"
  ok "cold provider and broadcast each answered without a screen"
fi

# 7. Quitting the shell ends every app's instance.
sh quit >/dev/null || true
PORT=""
sleep 3
for p in "$P1" "$P2"; do
  APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$p" ping >/dev/null 2>&1 && fail "the app on port $p outlived the shell"
done
ok "the shell's quit ended both apps"

# 8. SIGTERM while an app is still starting: it has no control port yet to send `quit` to, so the shell ends its
# launcher's client, and the instance with it. (The shell ignores the signals it watches; its children must not
# inherit that, or the SIGTERM does nothing and the instance stays, holding its port and data slot.)
for _ in $(seq 1 20); do kill -0 "$SHELL_PID" 2>/dev/null || break; sleep 0.25; done
LOG="$OUT/shell-2.log"
"$ROOT/apksim" os --window background --control auto --weather off "$APK" > "$LOG" 2>&1 &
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
