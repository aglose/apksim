#!/bin/bash
# A launch, cold or warm, from a folder the sandbox lets no app read (~/Documents, ~/Desktop): the app's directory is /,
# as on a device, not one where getcwd answers EPERM (a Flutter app that asks for it in main() stayed blank there). From
# any other folder it is the launch's, as before. A command's relative path is always looked up in the launch's folder.
# macOS only: Linux has no sandbox-exec profile.
#   scripts/standby-folder-check.sh APK
# A temporary HOME and state folder: the user's own folders and standbys are never touched. Launches there have no
# startup cache, so they are slower, not wrong.
set -euo pipefail
unset CDPATH
[[ "$(uname -s)" == Darwin ]] || { echo "standby-folder-check: macOS only, skipped"; exit 0; }
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ $# -ge 1 && -f "$1" ]] || { echo "usage: standby-folder-check.sh APK" >&2; exit 2; }
APK="$(cd "$(dirname "$1")" && pwd -P)/$(basename "$1")" APKSIM="$ROOT/apksim"
T="$(mktemp -d)"
T="$(cd -P -- "${T:?}" && pwd -P)"
export HOME="$T/home" APKSIM_HOME="$T/state" APKSIM_NO_PIN=1
unset APKSIM_STANDBY APKSIM_STANDBYS APKSIM_STANDBY_REFILL APKSIM_SANDBOXED APKSIM_BEAM_SANDBOX APKSIM_NOCACHE
PORT="" CLIENT=""
cleanup() {
  [[ -z "$PORT" ]] || python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  [[ -z "$CLIENT" ]] || { kill "$CLIENT" 2>/dev/null; wait "$CLIENT" 2>/dev/null; } || true
  "$APKSIM" --stop-standbys >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap cleanup EXIT
mkdir -p "$HOME/Documents/project" "$HOME/project" "$APKSIM_HOME"
echo '<gpx><trkpt lat="1" lon="2"></trkpt><trkpt lat="1.1" lon="2"></trkpt></gpx>' > "$HOME/project/track.gpx"
fails=0

# listening: whether the state folder's standby waits on its socket (connect only: it goes on waiting).
listening() {
  python3 - "$("$ROOT/work/runtime/apksim-client" sock "$ROOT:$APKSIM_HOME" "" 1)" 2>/dev/null <<'EOF'
import socket, sys
socket.socket(socket.AF_UNIX).connect(sys.argv[1])
EOF
}
# launch NAME FOLDER: the app from FOLDER, until its first frame; its directory in CWD, its log in LOG, and in GPX what
# it answers when told to play a track named by a relative path.
launch() {
  LOG="$T/$1.log"
  (cd "$2" && exec "$APKSIM" --headless --control auto "$APK") > "$LOG" 2>&1 &
  CLIENT=$!
  local deadline=$((SECONDS + 120)) pid
  until grep -q 'first-frame' "$LOG"; do
    ((SECONDS < deadline)) && kill -0 "$CLIENT" 2>/dev/null || {
      tail -20 "$LOG" >&2; echo "standby-folder-check: $1: no first frame" >&2; exit 1
    }
    sleep 0.2
  done
  PORT="$(sed -n 's/.*control port \([0-9]*\).*/\1/p' "$LOG" | head -1)"
  pid="$(lsof -nP -tiTCP:"$PORT" -sTCP:LISTEN)"
  CWD="$(lsof -a -p "$pid" -d cwd -Fn | sed -n 's/^n//p')"
  GPX="$(python3 "$ROOT/scripts/drive.py" "$PORT" 'location gpx track.gpx' 2>&1 || true)"
  # The standby this instance starts, ready, so that the next launch is warm.
  local ready=0
  for _ in $(seq 150); do
    listening && { ready=1; break; }
    sleep 0.2
  done
  ((ready)) || { echo "standby-folder-check: $1: no standby was ready after 30 s" >&2; exit 1; }
  python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  wait "$CLIENT" 2>/dev/null || true
  PORT="" CLIENT=""
}
check() {  # LABEL cold|warm FOLDER WANTED
  local how=cold
  launch "$1" "$3"
  if grep -q handoff "$LOG"; then how=warm; fi
  [[ "$how" == "$2" ]] || { echo "standby-folder-check: $1: launched $how" >&2; exit 1; }
  if [[ "$CWD" == "$4" ]]; then echo "ok   $1: $CWD"; else echo "FAIL $1: the app runs in $CWD, wanted $4"; fails=1; fi
  # The sandbox refuses the track in ~/Documents: there the answer names the file it looked for.
  case "$GPX" in
    *"cannot read"*"$3/track.gpx"*) [[ "$4" == / ]] || { echo "FAIL $1: $GPX"; fails=1; } ;;
    *"cannot read"*) echo "FAIL $1: a relative path is not looked up in $3: $GPX"; fails=1 ;;
    *moving*) ;;
    *) echo "FAIL $1: location gpx answered: $GPX"; fails=1 ;;
  esac
}
check cold-unreadable cold "$HOME/Documents/project" /
check warm-unreadable warm "$HOME/Documents/project" /
check warm-readable warm "$HOME/project" "$HOME/project"
export APKSIM_STANDBY=0
check cold-readable cold "$HOME/project" "$HOME/project"
exit $fails
