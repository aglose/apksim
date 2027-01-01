#!/bin/bash
# Where an installed apksim keeps its state, and the one-time move out of ~/.apksim (docs/internals/launch.md "State
# folders"): ~/Library/Application Support/apksim on a Mac (a space in the path), $XDG_STATE_HOME/apksim (else
# ~/.local/state/apksim) on Linux, never ~/.apksim, which the droidsim CLI uses too (its run/ and cache/webview/). Stand-in
# installs in a temporary HOME, launched as far as the point where the launcher has made its folders (APKSIM_SANDBOX_TEST,
# as check-use.sh does: no JVM, no network). Checks:
#   1. an installed release makes its state folder and writes nothing in ~/.apksim (on a Mac, inside the sandbox too);
#   2. the move from ~/.apksim: apksim's files go (a name with a space too), droidsim's run/ and cache/webview/ stay, a
#      live instance's scratch folder stays, a file the new folder has already is not overwritten, and a second launch
#      moves nothing more;
#   3. APKSIM_HOME overrides it, with no move;
#   4. a source checkout (no work/release) keeps using work/;
#   5. with --e2e APK (a Mac with a built checkout): an installed release made of this checkout's own work/ launches that
#      APK through the sandbox, a standby and a crash report with the space in the state folder.
# Usage: scripts/check-state-folders.sh [--e2e APK]
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
REPO="$PWD"
E2E=""
if [[ "${1:-}" == --e2e ]]; then E2E="${2:?--e2e takes an APK}"; E2E="$(cd "$(dirname "$E2E")" && pwd -P)/$(basename "$E2E")"; fi
# Check mktemp separately: cd "" can succeed and make the current directory the cleanup target.
T="$(mktemp -d)"
T="$(cd -P -- "${T:?}" && pwd -P)"
cleanup() {
  [[ -n "$E2E" && -x "${INST_E2E:-/nonexistent}/apksim" ]] && HOME="$T/home-e2e" "$INST_E2E/apksim" --stop-standbys >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap cleanup EXIT
unset APKSIM_HOME APKSIM_NO_PIN APKSIM_SANDBOXED APKSIM_NOCACHE APKSIM_STANDBY XDG_STATE_HOME
fails=0
check() { if [[ "$2" == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3' in: $2"; fails=1; fi; }
checkno() { if [[ "$2" != *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: did not want '$3' in: $2"; fails=1; fi; }
exists() { if [[ -e "$2" ]]; then echo "ok   $1"; else echo "FAIL $1: no $2"; fails=1; fi; }
absent() { if [[ ! -e "$2" ]]; then echo "ok   $1"; else echo "FAIL $1: $2 exists"; fails=1; fi; }
content() { if [[ "$(cat "$2" 2>/dev/null || echo MISSING)" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: $2 is not '$3'"; fails=1; fi; }

MAC=""; [[ "$(uname -s)" == Darwin ]] && MAC=1

# A stand-in install: the launcher and the migration script, a client that starts no background training, a library to
# link, an APK to name. work/release makes it an installed release.
standin() {
  local d="$1"
  mkdir -p "$d/scripts" "$d/work/runtime/lib" "$d/work/lib"
  cp apksim "$d/"; cp scripts/migrate-state.sh scripts/use.sh "$d/scripts/"
  printf '#!/bin/sh\n' > "$d/work/runtime/apksim-client"; chmod +x "$d/work/runtime/apksim-client"
  : > "$d/work/runtime/lib/stand-in.jar"; : > "$d/work/apksim.jar"
  rm -f "${TMPDIR:-/tmp}"/apksim-rt-"$(printf '%s' "$d" | { shasum 2>/dev/null || sha1sum; } | cut -c1-12)"
}
: > "$T/app.apk"
# launch HOME INSTALL SCRIPT: the launcher up to the point it runs SCRIPT (in the sandbox, on a Mac); its output.
launch() {
  local home="$1" inst="$2" script="${3:-:}"
  HOME="$home" APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="$script" "$inst/apksim" "$T/app.apk" 2>&1 || echo "status $?"
}
if [[ -n "$MAC" ]]; then NEWREL="Library/Application Support/apksim"; else NEWREL=".local/state/apksim"; fi

# 1. A fresh install --------------------------------------------------------------------------------------------------
INST="$T/inst"; standin "$INST"; echo 9.9.9 > "$INST/work/release"
H1="$T/home1"; mkdir -p "$H1"
out="$(launch "$H1" "$INST" "if ( : > \"$H1/$NEWREL/probe\" ) 2>/dev/null; then echo state-wrote; else echo state-refused; fi
  if ( mkdir -p \"$H1/.apksim\" && : > \"$H1/.apksim/probe\" ) 2>/dev/null; then echo old-wrote; else echo old-refused; fi")"
exists "a fresh install: makes its state folder ($NEWREL)" "$H1/$NEWREL/tmp"
absent "a fresh install: nothing is kept in work/" "$INST/work/tmp"
check "a fresh install: the app writes the state folder (the sandbox's rule has a space in it on a Mac)" "$out" "state-wrote"
absent "a fresh install: no ~/.apksim made by the launcher" "$H1/.apksim/tmp"
if [[ -n "$MAC" ]]; then
  check "a fresh install: the sandbox refuses ~/.apksim, where droidsim's files may be" "$out" "old-refused"
  absent "a fresh install: and so makes none" "$H1/.apksim"
fi

# The skin store the launcher hands to `apksim skin`, serve and instances: the state folder's for an install, none otherwise.
out="$(launch "$H1" "$INST" 'echo "skins=$APKSIM_SKINS_DIR"')"
check "an install: the skin store is in the state folder" "$out" "skins=$H1/$NEWREL/skins"
out="$(HOME="$H1" APKSIM_SKINS_DIR="$T/mine" APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST='echo "skins=$APKSIM_SKINS_DIR"' "$INST/apksim" "$T/app.apk" 2>&1 || true)"
check "an install: APKSIM_SKINS_DIR still wins" "$out" "skins=$T/mine"

# 2. The move from ~/.apksim ------------------------------------------------------------------------------------------
H2="$T/home2"; O="$H2/.apksim"; N="$H2/$NEWREL"
mkdir -p "$O/cache/classes" "$O/cache/data/dev.x/default" "$O/cache/webview" "$O/cache/shell" "$O/run" "$O/serve" "$O/beam/out" \
  "$O/skins/phone" "$O/screenshots" "$O/autofill" "$O/replays" "$O/tmp/999999" "$O/tmp/$$" "$O/secrets"
echo aot > "$O/app.aot"; echo "$INST" > "$O/app.aot.root"; echo 9.9.9 > "$O/app.aot.release"
echo cls > "$O/cache/classes/a.pack"; echo data > "$O/cache/data/dev.x/default/db"; echo apk > "$O/cache/x.apk-0123456789abcdef"
echo web > "$O/cache/webview/w.bin"; echo plist > "$O/cache/shell/home.plist"
echo droid > "$O/run/droidsim.json"; echo sv > "$O/serve/s"; echo bm > "$O/beam/trust.json"; echo skin > "$O/skins/phone/frame.png"
echo shot > "$O/screenshots/a.png"; echo t > "$O/testapp-9.9.9.apk"; echo l > "$O/train.log"; echo sp > "$O/my file.txt"
echo stale > "$O/tmp/999999/scratch"; echo live > "$O/tmp/$$/scratch"
out="$(launch "$H2" "$INST")"
check "the move: says what it did" "$out" "moved its files from $O to $N"
content "the move: the startup cache" "$N/app.aot" aot
content "the move: its stamp" "$N/app.aot.root" "$INST"
content "the move: the class cache" "$N/cache/classes/a.pack" cls
content "the move: app data" "$N/cache/data/dev.x/default/db" data
content "the move: a per-APK folder in cache/" "$N/cache/x.apk-0123456789abcdef" apk
content "the move: the shell's files" "$N/cache/shell/home.plist" plist
content "the move: serve's files" "$N/serve/s" sv
content "the move: beam's files" "$N/beam/trust.json" bm
content "the move: the skin store" "$N/skins/phone/frame.png" skin
content "the move: screenshots" "$N/screenshots/a.png" shot
content "the move: the test app" "$N/testapp-9.9.9.apk" t
content "the move: a file with a space in its name" "$N/my file.txt" sp
absent "the move: the old startup cache is gone" "$O/app.aot"
absent "the move: the old class cache is gone" "$O/cache/classes"
content "the move leaves droidsim's run/" "$O/run/droidsim.json" droid
content "the move leaves droidsim's cache/webview/" "$O/cache/webview/w.bin" web
content "the move keeps the scratch of a live instance where it is" "$O/tmp/$$/scratch" live
absent "the move drops the scratch of a dead one" "$O/tmp/999999"
absent "the move does not carry the old scratch over" "$N/tmp/$$/scratch"
exists "the move: marks itself done" "$N/.migrated"
absent "the move: no lock left" "$N/.migrating"
absent "the move: the launch made its own scratch folder" "$N/tmp/999999"
# A second launch moves nothing more (a file droidsim or an older release put there since stays).
echo new > "$O/app.aot"; echo new > "$O/cache/again"; echo mark > "$O/serve-again"
out="$(launch "$H2" "$INST")"
content "a second launch: the new startup cache is not replaced" "$N/app.aot" aot
content "a second launch: nothing more is moved" "$O/app.aot" new
absent "a second launch: not even a file in cache/" "$N/cache/again"
checkno "a second launch: says nothing" "$out" "moved its files"

# 2b. Nothing is overwritten, and a folder with only droidsim's files works
H3="$T/home3"; O="$H3/.apksim"; N="$H3/$NEWREL"
mkdir -p "$O/run" "$O/cache/webview" "$N/cache"
echo droid > "$O/run/droidsim.json"; echo web > "$O/cache/webview/w"
echo old > "$O/app.aot"; echo mine > "$N/app.aot"; echo oldc > "$O/cache/c1"; echo oldc2 > "$O/cache/c2"; echo newc2 > "$N/cache/c2"
launch "$H3" "$INST" >/dev/null
content "a file the new folder has already wins" "$N/app.aot" mine
content "and the old one stays beside droidsim's files" "$O/app.aot" old
content "cache/ entries move one by one" "$N/cache/c1" oldc
content "an existing cache/ entry is kept" "$N/cache/c2" newc2
content "and the old one stays" "$O/cache/c2" oldc2
content "droidsim's run/ stays" "$O/run/droidsim.json" droid
content "droidsim's cache/webview/ stays" "$O/cache/webview/w" web
H4="$T/home4"; O="$H4/.apksim"; mkdir -p "$O/run" "$O/cache/webview"; echo droid > "$O/run/droidsim.json"
launch "$H4" "$INST" >/dev/null
content "only droidsim's files: they stay" "$O/run/droidsim.json" droid
exists "only droidsim's files: ~/.apksim stays" "$O/cache/webview"
exists "only droidsim's files: the launch works in the new folder" "$H4/$NEWREL/tmp"
# An apksim-only ~/.apksim is gone once moved (nothing of droidsim's to keep it for).
H5="$T/home5"; mkdir -p "$H5/.apksim/cache"; echo a > "$H5/.apksim/app.aot"
launch "$H5" "$INST" >/dev/null
content "an apksim-only ~/.apksim: moved" "$H5/$NEWREL/app.aot" a
absent "an apksim-only ~/.apksim: and removed" "$H5/.apksim"

# 2c. The move never runs inside a sandbox (an instance started by another), and not for an old folder that is a link
H6="$T/home6"; mkdir -p "$H6/.apksim"; echo a > "$H6/.apksim/app.aot"
(HOME="$H6" APKSIM_SANDBOXED=1 APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST=: "$INST/apksim" "$T/app.apk" >/dev/null 2>&1 || true)
content "inside a sandbox nothing is moved" "$H6/.apksim/app.aot" a
H7="$T/home7"; mkdir -p "$H7" "$T/elsewhere"; echo a > "$T/elsewhere/app.aot"; ln -s "$T/elsewhere" "$H7/.apksim"
launch "$H7" "$INST" >/dev/null
content "a link at ~/.apksim is not followed" "$T/elsewhere/app.aot" a

# 3. APKSIM_HOME ----------------------------------------------------------------------------------------------------
H8="$T/home8"; mkdir -p "$H8/.apksim"; echo a > "$H8/.apksim/app.aot"
CUSTOM="$T/custom state"
out="$(HOME="$H8" APKSIM_HOME="$CUSTOM" APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST='echo ran' "$INST/apksim" "$T/app.apk" 2>&1 || echo "status $?")"
exists "APKSIM_HOME: used (with a space in it)" "$CUSTOM/tmp"
absent "APKSIM_HOME: the install's own folder is not made" "$H8/$NEWREL"
content "APKSIM_HOME: nothing is moved from ~/.apksim" "$H8/.apksim/app.aot" a
check "APKSIM_HOME: the launch runs" "$out" "ran"
if [[ -n "$MAC" ]]; then
  out="$(HOME="$H8" APKSIM_HOME="$CUSTOM" APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="if ( : > \"$CUSTOM/probe\" ) 2>/dev/null; then echo wrote; else echo refused; fi" "$INST/apksim" "$T/app.apk" 2>&1 || true)"
  check "APKSIM_HOME: the sandbox lets the app write it (a space in the path)" "$out" "wrote"
fi
if [[ -z "$MAC" ]]; then
  H9="$T/home9"; mkdir -p "$H9"
  out="$(HOME="$H9" XDG_STATE_HOME="$T/xdg state" APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST=: "$INST/apksim" "$T/app.apk" 2>&1 || true)"
  exists "XDG_STATE_HOME: used on Linux" "$T/xdg state/apksim/tmp"
  absent "XDG_STATE_HOME: not ~/.local/state" "$H9/.local/state/apksim"
fi

# 4. A source checkout ----------------------------------------------------------------------------------------------
CO="$T/checkout"; standin "$CO"
H10="$T/home10"; mkdir -p "$H10/.apksim"; echo a > "$H10/.apksim/app.aot"
out="$(launch "$H10" "$CO" 'echo "skins=[$APKSIM_SKINS_DIR]"')"
check "a checkout: no skin store of its own is set" "$out" "skins=[]"
exists "a checkout: keeps using its work/" "$CO/work/tmp"
absent "a checkout: makes no folder in the home folder" "$H10/$NEWREL"
content "a checkout: moves nothing out of ~/.apksim" "$H10/.apksim/app.aot" a

# 5. A real launch --------------------------------------------------------------------------------------------------
if [[ -n "$E2E" ]]; then
  [[ -n "$MAC" ]] || { echo "check-state-folders: --e2e is for a Mac"; exit 1; }
  for f in work/apksim.jar work/runtime work/lib work/app.aot; do [[ -e "$f" ]] || { echo "check-state-folders: $f missing: scripts/build.sh && scripts/train.sh"; exit 1; }; done
  INST_E2E="$T/e2e/apksim-e2e"; mkdir -p "$INST_E2E/work"
  cp apksim "$INST_E2E/"; ln -s "$REPO/scripts" "$INST_E2E/scripts"
  for f in apksim.jar app.aot app.aot.release app.aot.root jdk.path lib media runtime stubs; do [[ -e "work/$f" ]] && ln -s "$REPO/work/$f" "$INST_E2E/work/$f"; done
  # The stand-in is its own install folder: the startup cache of this checkout names another, so it is not used (a cold
  # launch), and training is kept from starting by a pid that is alive.
  echo 9.9.9 > "$INST_E2E/work/release"
  HE="$T/home-e2e"; O="$HE/.apksim"; N="$HE/Library/Application Support/apksim"
  mkdir -p "$O/run" "$O/cache/webview"
  echo droid > "$O/run/droidsim.json"; echo web > "$O/cache/webview/w"
  echo $$ > "$O/train.pid"; echo from-old > "$O/cache/old-entry"
  # Cold: the sandbox, the class cache, the JVM's flags, all with a space in the state folder.
  out="$(HOME="$HE" APKSIM_STANDBY=0 "$INST_E2E/apksim" --headless --exit-after-first-frame "$E2E" 2>&1)" \
    && echo "ok   e2e: a cold launch of the APK from an installed release exits 0" \
    || { echo "FAIL e2e: a cold launch: $out"; fails=1; }
  check "e2e: the move ran" "$out" "moved its files from $O to $N"
  content "e2e: what was in cache/ came along" "$N/cache/old-entry" from-old
  content "e2e: droidsim's run/ stays" "$O/run/droidsim.json" droid
  content "e2e: droidsim's cache/webview/ stays" "$O/cache/webview/w" web
  exists "e2e: the class cache is in the state folder" "$N/cache/classes"
  exists "e2e: the APK's data is there" "$N/cache/data"
  absent "e2e: nothing new in ~/.apksim" "$O/cache/classes"
  # Warm: a launch leaves a standby behind (its socket and sandbox profile name the state folder), the next takes it.
  HOME="$HE" "$INST_E2E/apksim" --headless --exit-after-first-frame "$E2E" >/dev/null 2>&1 || echo "note: first warm-path launch rc $?"
  sleep 8
  HOME="$HE" "$INST_E2E/apksim" --headless --exit-after-first-frame "$E2E" > "$T/e2e-warm.log" 2>&1 \
    && echo "ok   e2e: a launch with a standby waiting exits 0" || { echo "FAIL e2e: a launch with a standby: $(cat "$T/e2e-warm.log")"; fails=1; }
  sleep 8
  out="$(HOME="$HE" "$INST_E2E/apksim" --stop-standbys 2>&1 || true)"
  check "e2e: a standby ran with the space in the state folder" "$out" "stopped standby"
  # The crash report's hook: its paths are single-quoted for the shell the JVM runs it in, and the hook itself runs.
  PORT=$((20000 + RANDOM % 20000))
  HOME="$HE" APKSIM_STANDBY=0 "$INST_E2E/apksim" --headless --control "$PORT" "$E2E" > "$T/e2e-control.log" 2>&1 &
  CP_PID=$!
  python3 -I scripts/drive.py "$PORT" 'wait 1500' ping > /dev/null 2>&1 || true
  args="$(ps -axww -o args= | grep -F "$HE/Library/Application Support/apksim/tmp/" | grep -F -- '-XX:OnError=' | head -1 || true)"
  check "e2e: the crash hook is set although the state folder has a space" "$args" "-XX:OnError='$INST_E2E/apksim' --crash-summary '$HE/Library/Application Support/apksim/tmp/"
  # A real crash: SIGSEGV from outside reaches HotSpot's handler, which writes its report in the instance's scratch
  # folder (-XX:ErrorFile) and runs the hook, whose summary lands on the launcher's stderr.
  jpid="$(ps -axww -o pid=,args= | grep -F "$HE/Library/Application Support/apksim/tmp/" | grep -F -- '-XX:OnError=' | awk '{print $1; exit}' || true)"
  [[ -n "$jpid" ]] && kill -SEGV "$jpid" 2>/dev/null || true
  wait "$CP_PID" 2>/dev/null || true
  check "e2e: a crash is explained on stderr" "$(cat "$T/e2e-control.log")" "native crash"
  if ls "$N"/tmp/*/hs_err_pid*.log >/dev/null 2>&1; then echo "ok   e2e: the crash report is in the state folder"; else echo "FAIL e2e: no crash report in $N/tmp"; fails=1; fi
  # What the hook runs, as the JVM's `sh -c` would: it writes the marker and words the report.
  mkdir -p "$N/tmp/hook"; printf '#\n# A fatal error has been detected by the Java Runtime Environment:\n#\n#  SIGSEGV (0xb) at pc=0x0000000000000000, pid=1, tid=2\n' > "$N/tmp/hook/hs_err_pid1.log"
  out="$(sh -c "'$INST_E2E/apksim' --crash-summary '$N/tmp/hook/hs_err_pid1.log' 134" 2>&1 || true)"
  check "e2e: the hook words a crash report in a folder with a space" "$out" "native crash"
  exists "e2e: and leaves its marker there" "$N/tmp/hook/crash-reported"
fi

exit "$fails"
