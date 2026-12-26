#!/bin/bash
# Run a Wear Compose activity against the local runtime or a Linux image. No companion or plugins.
# wear-check.sh APK OUTPUT [IMAGE]   WEAR_MODERN=1 selects the wear-sdk activity,
#   WEAR_BUTTONS=1 the hardware buttons (checked on their own).
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$(mkdir -p "$2" && cd "$2" && pwd)"
port="${WEAR_PORT:-7549}"
cp "$1" "$out/wear.apk"
args=(--headless --device watch --control "$port")
if [[ "${WEAR_MODERN:-0}" == 1 ]]; then args+=(--activity .ModernActivity); fi
if [[ "${WEAR_BUTTONS:-0}" == 1 ]]; then args+=(--activity .ButtonsActivity); fi
drive() { APKSIM_DRIVE_TRIES=900 python3 "$root/scripts/drive.py" "$port" "$@"; }
wait_ping() {
  local max="${1:-480}"
  for _ in $(seq 1 "$max"); do
    APKSIM_DRIVE_TRIES=1 python3 "$root/scripts/drive.py" "$port" ping 2>/dev/null | grep -q pong && return 0
    sleep 0.25
  done
  return 1
}
if [[ -n "${3:-}" ]]; then
  name=apksim-wear-$$
  platform="linux/$(docker image inspect -f '{{.Architecture}}' "$3")"
  docker run -d --name "$name" --platform "$platform" -p "127.0.0.1:$port:$port" -v "$out:/work" "$3" \
    "${args[@]}" --control-bind 0.0.0.0 wear.apk >/dev/null
  trap 'docker logs "$name" >"$out/runtime.log" 2>&1 || true; docker rm -f "$name" >/dev/null || true' EXIT
  shots=/work
else
  "${APKSIM:-$root/apksim}" "${args[@]}" "$out/wear.apk" >"$out/runtime.log" 2>&1 &
  pid=$!
  trap 'if kill -0 "$pid" 2>/dev/null; then kill "$pid" || true; fi' EXIT
  shots=$out
fi
# Docker's port proxy accepts before the app listens, so wait for an answer rather than a connection.
wait_ping || { echo "Wear app never answered on the control channel" >&2; exit 1; }

# Wait for the animation to settle before comparing visible content and pixels.
capture() {
  local name=$1 expected=$2
  drive "wait until textContains=$expected present 10000" 'settle 10000 300' nodes "shot $shots/$name.png" \
    | tee "$out/$name.log"
  grep -q '^wait until .* -> ok ' "$out/$name.log"
  grep -q '^settle .* -> settled in' "$out/$name.log"
  grep '^nodes ' "$out/$name.log" | grep -Fq "$expected"
  grep -q '^shot .* -> ok' "$out/$name.log"
  test -s "$out/$name.png"
}
if [[ "${WEAR_BUTTONS:-0}" == 1 ]]; then
  # says NAME LINE...: each line is a whole text on the screen NAME captured.
  says() {
    local name=$1 line
    shift
    for line in "$@"; do
      grep '^nodes ' "$out/$name.log" | grep -Fq "text=\"$line\"" || { echo "$name: no \"$line\"" >&2; exit 1; }
    done
  }
  # What androidx.wear.input.WearableButtons says of the watch, then a press of each button it names.
  upright=('rotation 0' 'STEM_PRIMARY east, Center right' 'STEM_1 east-south-east, Bottom right' 'STEM_2 absent')
  capture buttons 'pressed none'
  says buttons 'count 2' 'older label Bottom right' "${upright[@]}"
  for key in STEM_PRIMARY STEM_1; do
    drive "key $key"
    capture "$key" "pressed $key"
  done
  # The crown, read as an app built with com.google.android.support:wearable reads it.
  drive 'rotary 2'
  capture rotary 'turned -2.0'
  says rotary 'turned -2.0, factor true'
  # A complication of that library, whose data has other methods than androidx's, and only a title.
  old() {
    local got
    for _ in $(seq 1 80); do
      got="$(drive complication | tee -a "$out/old-complication.log")"
      grep -q ' loading$' <<<"$got" || break
      sleep 0.25
    done
    grep -Fq -- "$1" <<<"$got" || { printf 'the older complication: no "%s" in\n%s\n' "$1" "$got" >&2; exit 1; }
  }
  drive 'clock 2027-01-01T10:00:00Z' 'complication show OldComplication'
  old 'answers=1 title="in 1h 30m" description="Old" value=3.0 min=1.0 max=5.0 tap'
  # Its tap opens an activity, though the user had left the app.
  drive home 'complication tap'
  capture tapped 'pressed none'
  # That activity asked for an update, twice at once, which is one request; as the one at launch did before the complication was shown.
  for _ in $(seq 1 40); do drive complication | grep -q 'answers=2' && break; sleep 0.25; done
  drive 'wait 2500'
  old 'requests=2 answers=2 title="in 1h 30m"'
  drive 'clock 2027-01-01T10:31:00Z'
  old 'answers=2 not-valid-now'
  drive back 'clock real'
  # Another square size is not a turn, and a turn is kept through one.
  drive 'size 240x240'
  capture resized 'rotation 0'
  says resized "${upright[@]}"
  # Left, as 90 is also what Robolectric calls a square display by default.
  drive 'rotate left' 'size 227x227'
  capture rotated 'rotation 270'
  says rotated 'STEM_PRIMARY zone 12, Bottom'
  # A phone has none, and the older library, which takes no null for them, does not crash.
  drive 'device phone'
  capture phone 'STEM_PRIMARY absent'
  says phone 'STEM_1 absent' 'older label null'
  drive quit >/dev/null
  echo "The watch's two buttons are described and pressed, and the crown read through the older library"
  exit
fi
capture start 'Round row 0'
drive 'rotary 3'
capture scrolled 'Round row 4'
if grep -q '^nodes .*text="Round row 0"' "$out/scrolled.log"; then
  echo "First row is still visible after turning the crown" >&2
  exit 1
fi
drive 'ambient on'
capture ambient 'Ambient'
drive 'ambient off'
capture restored 'Round row 4'
if cmp -s "$out/start.png" "$out/scrolled.png" || cmp -s "$out/scrolled.png" "$out/ambient.png"; then
  echo "Expected a visible change after scrolling and entering ambient" >&2
  exit 1
fi
cmp "$out/scrolled.png" "$out/restored.png"
# The display's flags reach the activity as it enters ambient, each its own, and a plain ambient after them has neither.
flagged() {
  drive "ambient $1" ambient | tee "$out/$2.flags.log"
  grep -q '^ambient on.* -> ok$' "$out/$2.flags.log"
  grep -Fxq "ambient -> ambient $1" "$out/$2.flags.log"
  capture "$2" Ambient
  grep '^nodes ' "$out/$2.log" | grep -Eq "text=\"Ambient [0-9]+$3\""
  drive 'ambient off'
}
flagged 'on burnin' burnin ' burn-in'
flagged 'on lowbit' lowbit ' low-bit'
flagged 'on burnin lowbit' both ' burn-in low-bit'
flagged on plain ''
# Ambient that ended and began again, with other flags, behind the home screen: the activity is told as it comes back.
drive 'ambient on burnin' >/dev/null
capture before-home burn-in
drive home 'wait 500' 'ambient off' 'ambient on lowbit' resume | tee "$out/behind-home.log"
capture after-home low-bit
if grep '^nodes ' "$out/after-home.log" | grep -Fq 'burn-in'; then
  echo "The activity kept the flags of the ambient it had left" >&2
  exit 1
fi
drive 'ambient off'
capture awake 'Round row 4'
drive 'rotary -3'
capture reversed 'Round row 0'
drive quit >/dev/null
echo "Wear Compose scrolled both ways and restored the same frame after ambient, which had its display's flags"
