#!/bin/bash
# The Wear fixture's complications (docs/internals/wear-complications.md), against the local runtime or a Linux image.
# wear-complication-check.sh WATCHFACE_APK OUTPUT [IMAGE]
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7549}"
cp "$1" "$out/wear.apk"
args=(--headless --device watch --no-activity --control "$port")
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
if [[ -n "${3:-}" ]]; then
  name=apksim-wear-complication-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    "${args[@]}" --control-bind 0.0.0.0 wear.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
else
  "${APKSIM:-$root/apksim}" "${args[@]}" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
answered=
for _ in $(seq 1 480); do
  if APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong; then answered=1; break; fi
  sleep 0.25
done
[[ -n "$answered" ]] || { echo "Wear app never answered on the control channel" >&2; exit 1; }

rm -f "$out/control.log"
# expect WHAT TEXT CMD...: the commands' answers, which must hold TEXT.
expect() {
  local what=$1 text=$2 got
  shift 2
  got="$(drive "$@" | tee -a "$out/control.log")"
  grep -Fq -- "$text" <<<"$got" || { printf 'wear-complication-check: %s: no "%s" in\n%s\n' "$what" "$text" "$got" >&2; exit 1; }
}
# shown WHAT TEXT: what the complication says once the source has answered, or has had its twenty seconds.
shown() {
  local got
  for _ in $(seq 1 120); do
    got="$(drive complication | tee -a "$out/control.log")"
    grep -q ' loading$' <<<"$got" || break
    sleep 0.25
  done
  grep -Fq -- "$2" <<<"$got" || { printf 'wear-complication-check: %s: no "%s" in\n%s\n' "$1" "$2" "$got" >&2; exit 1; }
}

expect 'the sources in the manifest' 'dev.apksim.watchface/.CountComplication "Count" SHORT_TEXT,RANGED_VALUE' 'complication list'
expect 'before any' 'no complication' complication
expect 'a source the app lacks' 'error: no complication NoSuch' 'complication show NoSuch'
expect 'a type it does not declare' 'has no ICON; it declares SHORT_TEXT, RANGED_VALUE' 'complication show CountComplication ICON'
expect 'a source by its simple name' 'ok dev.apksim.watchface/.CountComplication SHORT_TEXT' 'complication show CountComplication'
# Activated before it is asked, and every field in one line.
shown 'its data' 'SHORT_TEXT shown requests=1 answers=1 text="0" title="a" description="The \"count\"\nof taps" icon tap'
expect 'a tap' '-> ok' 'complication tap' 'settle 10000 300'
# The app asks for the update itself, through the Wear SDK: the library asks the source and hands over what it answers.
for _ in $(seq 1 40); do drive complication | grep -q 'answers=2' && break; sleep 0.25; done
shown 'the count its tap raised' 'SHORT_TEXT shown requests=1 answers=2 text="1" title="a" description="The \"count\"\nof taps" icon tap'
expect 'a refresh' '-> ok' 'complication refresh'
shown 'the count again' 'requests=2 answers=3 text="1" title="a"'
# Another type is another slot: the first is deactivated.
expect 'another type' 'ok dev.apksim.watchface/.CountComplication RANGED_VALUE' 'complication show CountComplication ranged_value'
shown 'a value in a range' 'requests=1 answers=1 text="1 of 10" title="ada" description="The \"count\"\nof taps" value=1.0 min=0.0 max=10.0'
expect 'data with no tap' 'error: its data has no tap action' 'complication tap'
# One answer, whose text counts down on the app's clock until the timeline's entry ends.
expect 'the clock' '2027-01-01T10:00' 'clock 2027-01-01T10:00:00Z'
expect 'a timeline' '-> ok' 'complication show ClockComplication'
shown 'a countdown' 'answers=1 text="in 1h 30m" description="Meeting"'
expect 'no tap in the entry, though the default has one' 'error: its data has no tap action' 'complication tap'
drive 'clock 2027-01-01T11:05:30Z' >/dev/null
shown 'an hour later' 'answers=1 text="in 25m" description="Meeting"'
drive 'clock 2027-01-01T11:31:00Z' >/dev/null
shown 'after the entry' 'answers=1 text="now" description="Meeting" tap'
# Its tap asks for an update too, now of this one: a countdown and a timeline as the Wear SDK has them.
expect 'its tap' '-> ok' 'complication tap'
for _ in $(seq 1 40); do drive complication | grep -q 'answers=2' && break; sleep 0.25; done
shown 'a countdown from the app' 'requests=1 answers=2 text="in 1h 30m" description="Meeting"'
drive 'clock 2027-01-01T13:31:00Z' >/dev/null
shown 'after that entry' 'answers=2 text="now" description="Meeting" tap'
drive 'clock real' >/dev/null
# No data, no change, no answer.
expect 'a source without data' '-> ok' 'complication show BrokenComplication'
shown 'no data' 'answers=1 no-data'
expect 'ask again' '-> ok' 'complication refresh'
shown 'nothing new keeps what was there' 'answers=2 no-data'
expect 'ask once more' '-> ok' 'complication refresh'
shown 'a source that does not answer' 'SHORT_TEXT error: no answer in 20 s'
expect 'the data from before is kept for a tap' 'error: its data has no tap action' 'complication tap'
for _ in $(seq 1 60); do drive complication | grep -q 'answers=3' && break; sleep 0.25; done
shown 'an answer that comes late is taken' 'requests=3 answers=3 text="late" description="Late"'
# As it is taken away it asks for an update, and the app did as it started. Nothing is active then, which is no error for the app.
expect 'remove' '-> ok' 'complication remove' 'wait 500'
expect 'nothing is left' 'no complication' complication
expect 'a source without a binder' '-> ok' 'complication show UnboundComplication'
shown 'its error' 'SHORT_TEXT error: its onBind returned null'
expect 'no refresh of it' 'error: its onBind returned null' 'complication refresh'
expect 'remove that' '-> ok' 'complication remove'
expect 'no refresh without one' 'error: no complication is active' 'complication refresh'
drive quit >/dev/null
echo "wear-complication-check: passed"
