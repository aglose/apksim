#!/bin/bash
# A frame's drawing comes before the messages posted while the frame ran (issue 1079), in the running instance of the
# test app at PORT: opens apksim://frame-order and reads the order its buttons print. scripts/ci-smoke.sh runs it in
# the Linux image; FrameOrderTest checks the same in a test run.
#   scripts/frame-order-check.sh PORT
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)" PORT="$1"
drive() { python3 "$ROOT/scripts/drive.py" "$PORT" "$@"; }
status=0
# after BUTTON WANTED: a tap on BUTTON prints "order: WANTED".
after() {
  local got
  got="$(drive "tap-text $1" 'wait 2000' nodes | tail -1 | grep -oE 'order: [a-z0-9/, ]*[a-z0-9]')"
  echo "$1: $got"
  [[ "$got" == "order: $2" ]] || { echo "frame-order-check: after \"$1\", want \"order: $2\"" >&2; status=1; }
}
drive 'open apksim://frame-order' 'wait 1500' 'settle 5000 300' | tail -1 | grep -q 'settled in' \
  || { echo "frame-order-check: apksim://frame-order never settled" >&2; exit 1; }
after 'Set text' 'layout 30, effect 30/30, effect 30/30'
after 'Draw' 'frame, draw, message'
# A view that asks for its next draw while it is drawn, or from a message it posts then, is drawn once a frame.
after 'Animate' 'frame, draw, frame, draw, frame, draw, frame'
after 'Step' 'frame, draw, message, frame, draw, message, frame, draw, frame'
exit "$status"
