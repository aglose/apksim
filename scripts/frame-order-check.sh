#!/bin/bash
# A frame's drawing comes before the messages posted while the frame ran (issue 1079), in the running instance of the
# test app at PORT: opens apksim://frame-order and reads the order its buttons print. scripts/ci-smoke.sh runs it in
# the Linux image; FrameOrderTest checks the same in a test run.
# A view that such a message moves, or a Compose layer it releases and makes again, is in every frame shown: at one frame
# a second, shots taken around the move are all the picture from before it.
#   scripts/frame-order-check.sh PORT [DIR]   DIR: where the instance writes its shots (the image: /work)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)" PORT="$1" DIR="${2:-}"
drive() { python3 "$ROOT/scripts/drive.py" "$PORT" "$@"; }
status=0 TMP=""
[[ -n "$DIR" ]] || { TMP="$(mktemp -d)"; DIR="$TMP"; }
trap '[[ -z "$TMP" ]] || rm -rf "$TMP"' EXIT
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
after 'Commit' 'draw, commit, draw, next'
after 'Late' 'draw, message, draw, commit'
after 'OnDraw' 'ondraw, draw, draw, commit'
# The frame that posted the message stays on screen for a second here. moved WHAT QUERY: WHAT is in every shot of it.
moved() {
  local fps shots=0 order='order: none' out ok=1
  fps="$(drive maxfps | tail -1 | grep -oE '[0-9.]+$')"
  drive 'back' "open apksim://frame-order?move=$2" 'wait 1500' 'maxfps 1' 'wait 500' "shot $DIR/frame-order-0.png" >/dev/null
  while (( shots < 100 )); do
    out="$(drive "shot $DIR/frame-order-1.png" nodes "diff $DIR/frame-order-0.png $DIR/frame-order-1.png" 'wait 50')"
    order="$(grep -oE 'order: [a-z, ]*[a-z]' <<<"$out")"
    [[ "$order" == 'order: none' ]] || break  # the label has changed the picture by now
    shots=$((shots + 1))
    grep -qE 'pixels=0 ' <<<"$out" \
      || { echo "frame-order-check: a frame without the moved $1: $(grep 'pixels=' <<<"$out")" >&2; status=1 ok=0; break; }
  done
  drive "maxfps ${fps:-120}" >/dev/null
  echo "Move ($1): $order, $shots shots"
  if (( ok )) && { [[ "$order" != 'order: frame, draw, message'* ]] || (( shots < 5 )); }; then
    echo "frame-order-check: the $1 was not moved after its frame, or too few shots saw it" >&2
    status=1
  fi
}
moved view 1
moved 'Compose layer' layer
exit "$status"
