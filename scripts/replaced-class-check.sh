#!/bin/bash
# Checks that the framework's own subclasses of the classes apksim replaces the shadow of work in a running instance
# (testapks/replaced-class-fixture; issue 898: each ended the app with ClassCastException): a GLSurfaceView (its renderer
# called on its GL thread, at the display's rate, through a pause and a resume; twice, the second time on a real GLES with
# --gles on where there is one), a VideoView playing a file to its end, an ActivityGroup, and a TabActivity with a tab that
# is an activity. Each runs as the start activity and finishes by itself (exit 0). What GLSurfaceView and VideoView would
# show is not checked: neither has a picture here. scripts/stub-census.sh finds the next such class without running it.
#   scripts/replaced-class-check.sh                                                      the Mac (a built checkout)
#   APKSIM="docker run ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/replaced-class-check.sh  the Linux image
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT"
cp "$ROOT/testapks/replaced-class-fixture/replaced-class-fixture.apk" "$OUT/"
fail=0
check() {  # NAME ACTIVITY EXPECTED [OPTION...]
  local name="$1" activity="$2" expected="$3" code=0 log="$OUT/replaced-$1.log"; shift 3
  if [[ -n "${APKSIM:-}" ]]; then
    APKSIM_LOGCAT=1 $APKSIM --timeout 90 "$@" --activity "dev.apksim.replacedfixture/.$activity" replaced-class-fixture.apk > "$log" 2>&1 || code=$?
  else
    APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --fresh --timeout 90 "$@" --activity "dev.apksim.replacedfixture/.$activity" \
      "$OUT/replaced-class-fixture.apk" > "$log" 2>&1 || code=$?
  fi
  if ! diff <(echo "$expected") <(sed -n 's/^I\/replacedfixture: //p' "$log") > "$OUT/replaced.diff" || [[ "$code" != 0 ]]; then
    echo "FAIL $name (exit $code): < expected, > said:"; grep '^[<>]' "$OUT/replaced.diff" || true
    grep -m 1 -A 8 "FATAL EXCEPTION" "$log" || tail -5 "$log"
    fail=1
  else
    echo "ok   $name"
  fi
}
GL="GLSurfaceView made
onSurfaceCreated on a GL thread
onSurfaceChanged to the view's size true
60 frames paced by the display true
paused and resumed
onSurfaceCreated on a GL thread
onSurfaceChanged to the view's size true
60 frames paced by the display true
removed"
check GLSurfaceView GlActivity "$GL"
check "GLSurfaceView-gles-on" GlActivity "$GL" --gles on
if grep -q "^I/replacedversion: OpenGL ES" "$OUT/replaced-GLSurfaceView-gles-on.log"; then
  echo "     on $(sed -n 's/^I\/replacedversion: //p' "$OUT/replaced-GLSurfaceView-gles-on.log" | head -1)"
else
  echo "     no GLES library here: the second run was the stand-in again"
fi
check VideoView VideoActivity "VideoView made
prepared, 3000 ms
playing true, position moved true
completed after its length true
playing false"
check ActivityGroup GroupActivity "ActivityGroup made, its activity manager true, inside it null"
check TabActivity TabsActivity "TabActivity's tabs 3, in the window true, laid out true
tab two shows true
child made, inside another true
child resumed
tab child holds Child"
exit $fail
