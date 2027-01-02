#!/bin/bash
# Checks the launcher's own exit statuses (docs/exit-statuses.md): --timeout (124), the ANR watchdog (11, every thread's
# stack in the exit line), what must not trip it (a stall below the limit, an idle app, --anr-timeout 0), and the reason a
# library did not load in the exit line of a crash over it. Uses the
# test app's apksim://anr screen and runs headless. Exits 1 if any check fails.
#   scripts/check-exit-statuses.sh [APP.apk]     (default: the test app's debug build)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="${1:-$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk}"
PORT="${CHECK_PORT:-7461}"
OUT="$(mktemp -d "${TMPDIR:-/tmp}/exit-statuses.XXXXXX")"
trap 'python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true; rm -rf "$OUT"' EXIT
fail=0
bad() { echo "FAIL: $1" >&2; [[ -n "${2:-}" ]] && tail -30 "$OUT/$2" >&2; fail=1; }

run() {  # run LOG APKSIM_ARGS...: the status in $code
  local log="$1"; shift
  code=0
  "$ROOT/apksim" --headless "$@" "$APK" > "$OUT/$log" 2>&1 || code=$?
}

# 1. --timeout: the whole run, however quiet the app. 124, as timeout(1).
run timeout.log --timeout 4
echo "--timeout 4: exit $code"
[[ "$code" == 124 ]] && grep -qF '[apksim] exit 124: --timeout 4 reached' "$OUT/timeout.log" || bad "--timeout did not end the run with 124" timeout.log

# 2. A main thread stuck in Thread.sleep for a minute: ANR after --anr-timeout seconds, with the main thread's stack
#    and the other threads' in the line, 11. The screen is up 600 ms before it blocks, so this is not the floor before
#    the first frame.
SECONDS=0
run anr.log --activity .AnrActivity --anr-timeout 2
echo "ANR (--anr-timeout 2): exit $code after ${SECONDS}s"
[[ "$code" == 11 ]] && grep -q '^\[apksim\] exit 11: the main thread did not answer for [0-9]* ms (--anr-timeout 2)' "$OUT/anr.log" \
  && grep -q 'Thread.sleep' "$OUT/anr.log" && grep -q 'dev.apksim.composeapp.AnrActivity' "$OUT/anr.log" \
  && grep -q '^  "apksim-' "$OUT/anr.log" || bad "a blocked main thread did not end with 11 and its stacks" anr.log
((SECONDS < 30)) || bad "the ANR took ${SECONDS}s for a 2 s limit"

# 3. Off: --anr-timeout 0 leaves a blocked main thread to --timeout.
run anr-off.log --activity .AnrActivity --anr-timeout 0 --timeout 6
echo "ANR off, --timeout 6: exit $code"
[[ "$code" == 124 ]] && grep -q 'dev.apksim.composeapp.AnrActivity' "$OUT/anr-off.log" || bad "--anr-timeout 0 still ended (or --timeout printed no stack) a blocked main thread" anr-off.log

# 4. A debugger (--jvm with jdwp, as --debug): off, as a breakpoint is not an ANR.
run anr-debug.log --activity .AnrActivity --anr-timeout 2 --timeout 8 --jvm "-agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=127.0.0.1:0"
echo "ANR under a debugger: exit $code"
[[ "$code" == 124 ]] || bad "the watchdog fired under a debugger" anr-debug.log

# 5. Default limit (5 s): a 3 s stall is not an ANR, an idle app is not one either, and the run ends 0 on quit.
"$ROOT/apksim" --headless --control "$PORT" "$APK" > "$OUT/ok.log" 2>&1 &
pid=$!
python3 "$ROOT/scripts/drive.py" "$PORT" 'wait 1500' 'open apksim://anr?kind=sleep&ms=3000' 'wait 7000' 'settle' 'wait 7000' 'activity' > "$OUT/ok.drive" 2>&1
python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1
code=0; wait "$pid" || code=$?
echo "a 3 s stall and an idle app, default limit: exit $code"
[[ "$code" == 0 ]] && grep -q 'AnrActivity' "$OUT/ok.drive" && grep -q '^\[apksim\] exit 0: quit command' "$OUT/ok.log" && ! grep -q 'exit 11' "$OUT/ok.log" \
  || bad "a stall below the limit (or an idle app) was ended" ok.log

# 6. A spin (CPU, not a sleep) is an ANR too.
"$ROOT/apksim" --headless --control "$PORT" --anr-timeout 2 "$APK" > "$OUT/spin.log" 2>&1 &
pid=$!
python3 "$ROOT/scripts/drive.py" "$PORT" 'wait 1500' 'open apksim://anr?kind=spin' 'wait 5000' > /dev/null 2>&1
code=0; wait "$pid" || code=$?
echo "spinning main thread: exit $code"
[[ "$code" == 11 ]] || bad "a spinning main thread did not end with 11" spin.log

# 7. Block the first frame's screenshot at open(2) for longer than the normal ANR limit.
# The turn that drew it must keep the launch allowance until it finishes (#952).
mkfifo "$OUT/shot.png"
"$ROOT/apksim" --headless --anr-timeout 1 --timeout 25 --exit-after-first-frame --shot "$OUT/shot.png" "$APK" > "$OUT/first.log" 2>&1 &
pid=$!
while kill -0 "$pid" 2>/dev/null && ! grep -q 'first-frame ' "$OUT/first.log"; do sleep 0.1; done
sleep 2
cat "$OUT/shot.png" > "$OUT/read.png" &
reader=$!
code=0; wait "$pid" || code=$?
# If the launch failed before opening the pipe the reader is still waiting for a writer.
if [[ "$code" != 0 ]]; then kill "$reader" 2>/dev/null || true; fi
wait "$reader" || true
echo "slow first screenshot: exit $code"
[[ "$code" == 0 && -s "$OUT/read.png" ]] || bad "the first frame lost its launch allowance" first.log

# 8. A library that did not load, a crash later that guesses at another reason (as loader helpers' do): the exit line ends
#    with the real one. A crash about something else says nothing of it.
lib() { run "$1.log" --activity .CrashActivity --skip-library loaderfixture --jvm "-Ddev.apksim.testapp.crash_kind=$1"; }
lib library
line="$(grep '^\[apksim\] exit ' "$OUT/library.log")"
echo "a crash over a library that did not load: $line"
[[ "$code" == 10 && "$line" == *"FATAL EXCEPTION above); earlier, lib/"*"/libloaderfixture.so is skipped (--skip-library)" ]] \
  || bad "the exit line does not say why the library did not load" library.log
lib library-unrelated
line="$(grep '^\[apksim\] exit ' "$OUT/library-unrelated.log")"
[[ "$code" == 10 && "$line" == *"(FATAL EXCEPTION above)" ]] || bad "a crash about something else blames the library: $line" library-unrelated.log

# 9. An APK with libraries for another CPU only: the exit line says which it has and what to do, for a helper's guess, a native
#    method left without its library and a loader that found no file; the other engine is not suggested. A
#    crash about something else is not blamed on it, but the log has said it. A library
#    refused for another reason keeps its own, whatever is missing after it. The launches run at once.
python3 -I - "$APK" "$OUT/other-abi.apk" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1]) as a, zipfile.ZipFile(sys.argv[2], "w") as b:
    for i in a.infolist():
        if not i.filename.startswith("lib/") or i.filename.startswith("lib/x86_64/"):
            b.writestr(i, a.read(i), compress_type=i.compress_type)
PY
reason="libloaderfixture.so is not in the APK, which has it for x86_64 only: this computer runs arm64-v8a native code. If the app needs it, use a build with arm64-v8a libraries, or an x86_64 Linux computer"
kinds="library library-native library-unasked library-unrelated library-other library-framework library-first"
for kind in $kinds; do
  { code=0
    skip=""; [[ "$kind" != library-first ]] || skip="--skip-library loaderfixture"
    "$ROOT/apksim" --headless --activity .CrashActivity $skip --jvm "-Ddev.apksim.testapp.crash_kind=$kind" "$OUT/other-abi.apk" \
      > "$OUT/abi-$kind.log" 2>&1 || code=$?
    echo "$code" > "$OUT/abi-$kind.code"; } &
  abi_pids="${abi_pids:-} $!"
done
wait $abi_pids
for kind in $kinds; do
  log="abi-$kind.log"
  line="$(grep '^\[apksim\] exit ' "$OUT/$log")"
  echo "libraries for another CPU only, $kind: ${line:0:150}..."
  [[ "$(cat "$OUT/abi-$kind.code")" == 10 ]] || bad "$kind did not end with 10" "$log"
  [[ "$kind" == library-other || "$kind" == library-framework ]] || ! grep -q 'another engine may run this app' "$OUT/$log" || bad "$kind suggests another engine" "$log"
  if [[ "$kind" == library-first ]]; then
    [[ "$line" == *"); earlier, lib/arm64-v8a/libloaderfixture.so is skipped (--skip-library)" ]] || bad "a later missing library hides the reason" "$log"
    continue
  fi
  if [[ "$kind" == library-unrelated || "$kind" == library-other || "$kind" == library-framework ]]; then
    [[ "$line" == *"(FATAL EXCEPTION above)" ]] || bad "a crash about something else blames the ABI" "$log"
  else
    [[ "$line" == *"FATAL EXCEPTION above); earlier, lib/arm64-v8a/$reason" ]] || bad "the exit line does not name the ABI" "$log"
  fi
  [[ "$kind" == library-unasked ]] || grep -q "^\[apksim\] known gaps: lib/arm64-v8a/$reason" "$OUT/$log" || bad "$kind: not said when it happened" "$log"
done

[[ "$fail" == 0 ]] && echo "exit statuses OK"
exit "$fail"
