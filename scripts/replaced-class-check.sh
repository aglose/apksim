#!/bin/bash
# Checks that the framework's own subclasses of the classes apksim replaces the shadow of work in a running instance
# (testapks/replaced-class-fixture; issue 898: each ended the app with ClassCastException): a GLSurfaceView (its renderer
# called on its GL thread, at the display's rate, through a pause and a resume, drawing through its GL10; twice, the second time on a real GLES with
# --gles on where there is one), a VideoView playing a file to its end, an ActivityGroup, and a TabActivity with a tab that
# is an activity; an app's own EGL code on a SurfaceView (EglActivity: what its config says, which swaps wait for the
# display); what a SurfaceView's callbacks hear (SurfaceActivity: surfaceCreated once for a surface, surfaceChanged once
# for a size, in the frame and before its draw) and its holder's Surface (one object, never null, valid while there is a
# surface); and whether views show what EGL drew into their surfaces, on a real GLES
# (EglPictureActivity, issue 900); and whether a movie with a rotation is upright in a SurfaceView and a TextureView
# (TurnedVideoActivity: MediaExtractor and MediaCodec, by its pixels). Each runs as the start activity and finishes by itself (exit 0). Then GLSurfaceView,
# VideoView, TabActivity and a TextureView drawn into all the time in a test run (--instrument
# replaced-class-fixture-test.apk). What VideoView would show is not checked: it has no picture here. scripts/stub-census.sh
# finds the next such class without running it.
#   scripts/replaced-class-check.sh                                                      the Mac (a built checkout)
#   APKSIM="docker run ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/replaced-class-check.sh  the Linux image
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT"
cp "$ROOT/testapks/replaced-class-fixture/"*.apk "$OUT/"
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
its GL10 has GLES20's version true
onSurfaceChanged to the view's size true
60 frames paced by the display true
shows what a real GL drew true
paused
onSurfaceCreated on a GL thread
its GL10 has GLES20's version true
onSurfaceChanged to the view's size true
60 frames paced by the display true
shows what a real GL drew true
removed"
check GLSurfaceView GlActivity "$GL"
check "GLSurfaceView-gles-on" GlActivity "$GL" --gles on
if grep -q "^I/replacedversion: OpenGL ES" "$OUT/replaced-GLSurfaceView-gles-on.log"; then
  echo "     on $(sed -n 's/^I\/replacedversion: //p' "$OUT/replaced-GLSurfaceView-gles-on.log" | head -1)"
else
  echo "     no GLES library here: the second run was the stand-in again"
fi
EGL="config draws into windows true, with ES 2 true, has an id true, its sizes add up true
room for no config: true, 0
ten frames for nobody take most of a second false
ten frames for a view's Surface take most of a second true
ten frames for its SurfaceHolder take most of a second true"
check EGL EglActivity "$EGL" --max-fps 10
check EGL-gles-on EglActivity "$EGL" --max-fps 10 --gles on
# Each callback hears a surface once, however it was added (issue 1079: with the window recorded in its traversal, one added
# before the view was attached heard surfaceCreated in the draw and again from its posted message).
check SurfaceView SurfaceActivity "shown | early: created 400x300 | added twice: created 400x300 | added in surfaceCreated: created 400x300 |
order: created draw message
in addCallback | late: nothing |
added late | late: created 400x300 | early: nothing |
removed and added again | early: nothing | late: nothing |
resized | early: 500x300 | added twice: 500x300 | added in surfaceCreated: 500x300 | late: 500x300 |
fixed size | early: 640x480 | added twice: 640x480 | added in surfaceCreated: 640x480 | late: 640x480 |
left the window and came back | early: destroyed created 640x480 | added twice: destroyed created 640x480 | added in surfaceCreated: created 640x480 | late: destroyed created 640x480 | gone: nothing |
its Surface | made invalid | attaching invalid | shown valid, the same true, shows a drawing true | out of the window invalid | back valid, the same true, shows a drawing true |
hidden | early: nothing |
shown again | early: created 640x480 |
window hidden | early: nothing |
window shown again | early: created 640x480 |
hidden, then removed | early: nothing | added twice: nothing |
added, then shown | early: created 640x480 | added twice: nothing |
laid out in the draw | callback: created 200x100 |
removed in surfaceCreated | callback: created destroyed |
told inside a draw false"
if grep -q "^I/replacedversion: OpenGL ES" "$OUT/replaced-GLSurfaceView-gles-on.log"; then
  check EGL-pictures EglPictureActivity "before it is drawn into the window has the view's size true, and the context's viewport true
TextureView shows its corners true
the window has the view's new size true, is still current true
the resized view shows its corners true
an opaque view leaves out alpha true
a translucent view has premultiplied alpha true
GL state after a swap is the app's true, the picture is the window's true
the last picture outlives its window true
a second window of the surface shows true
the next view shows its own window's true
EGL10 on a SurfaceTexture shows its corners true
an opaque SurfaceView shows its corners true, its alpha true, resized true, at a fixed size true
a translucent SurfaceView shows its corners true, its alpha true, resized true, at a fixed size true" --gles on
else
  echo "skip EGL-pictures: no GLES library here"
fi
check VideoView VideoActivity "VideoView made
prepared, 3000 ms
playing true, position moved true
completed after its length true
playing false"
check turned-video TurnedVideoActivity "turned 0: in a SurfaceView true, in a TextureView true
turned 90: in a SurfaceView true, in a TextureView true
turned 180: in a SurfaceView true, in a TextureView true
turned 270: in a SurfaceView true, in a TextureView true"
check ActivityGroup GroupActivity "ActivityGroup made, its activity manager true, inside it null"
check TabActivity TabsActivity "TabActivity's tabs 3, in the window true, laid out true
tab two shows true
child made, inside another true
child resumed
tab child holds Child"
# 60 frames a second: at 120 a slow machine may not be done with one before the next, and never be idle.
code=0 log="$OUT/replaced-test.log"
if [[ -n "${APKSIM:-}" ]]; then $APKSIM --max-fps 60 --instrument replaced-class-fixture-test.apk replaced-class-fixture.apk > "$log" 2>&1 || code=$?
else "$ROOT/apksim" --headless --max-fps 60 --instrument "$OUT/replaced-class-fixture-test.apk" "$OUT/replaced-class-fixture.apk" > "$log" 2>&1 || code=$?; fi
if [[ "$code" == 0 ]] && grep -q "^OK (5 tests)" "$log"; then echo "ok   in a test run"
else echo "FAIL in a test run (exit $code):"; grep -E "AssertionError|Exception|^Tests run" "$log" | head -8 || tail -5 "$log"; fail=1; fi
exit $fail
