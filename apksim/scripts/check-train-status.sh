#!/bin/bash
# The exit statuses of `apksim --build-apk-aot APK` and `apksim --train` (scripts/train.sh) when the startup cache of the
# app itself is not there at the end (issue 1176): not 0, with a line saying why, while --background, which launches
# use, stays quiet. A stand-in install whose `java` writes a cache, or fails as dev.apksim.ApkAot does; no JVM. About ten
# seconds. Usage: scripts/check-train-status.sh
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
# Check mktemp separately: cd "" can succeed and make the current directory the cleanup target.
T="$(mktemp -d)"
T="$(cd -P -- "${T:?}" && pwd -P)"
OTHER=""
trap '[[ -z "$OTHER" ]] || kill "$OTHER" 2>/dev/null || true; chmod -R u+w "$T"; rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; }
# run WHAT STATUS TEXT COMMAND...: the command's status, and TEXT in its output ("" for: it prints nothing).
run() {
  local what="$1" want="$2" text="$3" rc=0; shift 3
  "$@" > "$T/out" 2>&1 < /dev/null || rc=$?
  if [[ $rc -eq $want ]] && if [[ -n "$text" ]]; then grep -qF -- "$text" "$T/out"; else [[ ! -s "$T/out" ]]; fi; then ok "$what: exit $rc"
  else bad "$what: exit $rc, not $want with '$text': $(cat "$T/out")"; fi
}
export HOME="$T/home" TMPDIR="$T/tmp"
unset APKSIM_HOME APKSIM_NOCACHE APKSIM_APK_AOT APKSIM_FLAT_FRAMEWORK
mkdir -p "$HOME" "$TMPDIR"
echo apk > "$T/app.apk"; echo zip > "$T/app.zip"

# 1. The launcher's --build-apk-aot --------------------------------------------------------------------------------------
I="$T/inst"; S="$I/work"; CDS="$S/cache/cds"
mkdir -p "$S/runtime/lib"
cp apksim "$I/"
for f in apksim.jar runtime/android-all-flat.jar runtime/lib/stand-in.jar app.aot; do echo x > "$S/$f"; done
printf '%s' "$I" > "$S/app.aot.root"
cat > "$T/java" <<'STUB'
#!/bin/bash
# As dev.apksim.ApkAot: APK CDS_DIR KEY ROOT STATE RT_STAT CP after the class; a failed build says why and exits 0.
with=""
while [[ "${1:-dev.apksim.ApkAot}" != dev.apksim.ApkAot ]]; do
  case "$1" in
    -Dapksim.gles=*) with+=" gles ${1#*=}" ;;
    -Dapksim.skipLibraries=*) with+=" skip ${1#*=}" ;;
    -Dapksim.moveSharedData=true) with+=" move" ;;
  esac
  shift
done
[[ $# -gt 0 ]] || exit 0  # (a launch)
echo x >> "${0%/*}/builds"
[[ ! -e "${0%/*}/failing" ]] || { printf '%s\nfailed\n' "$7$with" > "$3/$4.failed"; echo "[apksim] apk-aot: record failed (rc=1)" >&2; exit 0; }
touch "$3/$4.jar" "$3/$4.aot"
printf '%s\n' "$5" "$7" "$8" > "$3/$4.stamp"
STUB
chmod +x "$T/java"
export APKSIM_JAVA="$T/java"
build() { "$I/apksim" --build-apk-aot "$@"; }
builds() { if [[ -e "$T/builds" ]]; then wc -l < "$T/builds" | tr -d ' '; else echo 0; fi; }

run "no such APK" 2 "$T/none.apk" build "$T/none.apk"
run "not an .apk" 2 "$T/app.zip" build "$T/app.zip"
run "no such test APK" 2 "$T/none.apk" build --test "$T/none.apk" "$T/app.apk"
run "no such APK, in the background" 0 "" build --background "$T/none.apk"
mv "$S/app.aot" "$S/app.aot.away"
run "no framework cache yet" 1 "--train" build "$T/app.apk"
run "no framework cache yet, in the background" 0 "" build --background "$T/app.apk"
mv "$S/app.aot.away" "$S/app.aot"
mv "$S/runtime/android-all-flat.jar" "$S/runtime/away"
run "a runtime file missing" 1 "android-all-flat.jar" build "$T/app.apk"
mv "$S/runtime/away" "$S/runtime/android-all-flat.jar"
if [[ "$(id -u)" != 0 ]]; then  # (root writes anywhere)
  mkdir -p "$CDS"; chmod 555 "$CDS"
  run "a cache folder that cannot be written" 1 "cannot write $CDS" build "$T/app.apk"
  run "a cache folder that cannot be written, in the background" 0 "" build --background "$T/app.apk"
  chmod 755 "$CDS"
fi
if [[ "$(builds)" == 0 ]]; then ok "none of these started a build"; else bad "$(builds) of these started a build"; fi

touch "$T/failing"
run "a build that fails" 1 "record failed" build "$T/app.apk"
if [[ ! -e "$CDS/build.pid" ]]; then ok "  and leaves no build.pid"; else bad "  and leaves build.pid"; fi
run "a build that fails, in the background" 0 "record failed" build --background "$T/app.apk"
rm "$T/failing"

# Another build running (as the one after a first launch): waited for, unless in the background.
mkdir -p "$CDS"
sleep 2 & OTHER=$!
echo "$OTHER" > "$CDS/build.pid"
was="$(builds)"
run "another build running, in the background" 0 "" build --background "$T/app.apk"
if [[ "$(builds)" == "$was" ]]; then ok "  and it built nothing"; else bad "  and it built beside it"; fi
run "another build running" 0 "$OTHER" build "$T/app.apk"
if [[ "$(builds)" == $((was + 1)) ]] && ls "$CDS"/*.stamp > /dev/null 2>&1; then ok "  waited for, then built"; else bad "  not built after it: $(ls "$CDS")"; fi
wait "$OTHER" || true
# One that takes 12 minutes, as a pair of APKs may on a busy Mac (ApkAot's own limits add up to that): a `sleep` that
# returns at once counts the seconds and ends that build after 720.
rm "$CDS"/*.stamp
sleep 600 & OTHER=$!; disown
echo "$OTHER" > "$CDS/build.pid"
mkdir "$T/bin"
cat > "$T/bin/sleep" <<STUB
#!/bin/bash
n=0; read -r n < "$T/slept"; echo \$((n + 1)) > "$T/slept"
[[ \$n -lt 719 ]] || rm -f "$CDS/build.pid"
STUB
chmod +x "$T/bin/sleep"; echo 0 > "$T/slept"
run "another build running for 12 minutes" 0 "$OTHER" env PATH="$T/bin:$PATH" "$I/apksim" --build-apk-aot "$T/app.apk"
kill "$OTHER" 2>/dev/null || true
# A cache that is current is all that was asked for, whoever builds another one.
sleep 60 & OTHER=$!; disown
echo "$OTHER" > "$CDS/build.pid"
was="$(builds)"
run "a current cache, another build running" 0 "" build "$T/app.apk"
if [[ "$(builds)" == "$was" ]]; then ok "  and it built nothing"; else bad "  and it was built again"; fi

kill "$OTHER" 2>/dev/null || true
rm -rf "$CDS"

# The build records with the --gles, --skip-library and --move-shared-data of the launch it is for: an app that needs one crashes
# without, and got no cache. The launch's half, with a stand-in client that notes what would run in the background...
cat > "$S/runtime/apksim-client" <<STUB
#!/bin/bash
[[ "\$1" != detach ]] || echo "\$*" >> "$T/asked"
STUB
chmod +x "$S/runtime/apksim-client"
asked() {  # WHAT WANT OPTIONS...: what a launch asks for: the options as handed on, "plain", or "nothing"
  local what="$1" want="$2" got; shift 2
  : > "$T/asked"
  APKSIM_STANDBY=0 "$I/apksim" --no-defaults --headless "$@" "$T/app.apk" > "$T/out" 2>&1 < /dev/null || true
  got="$(sed -nE 's/.*--build-apk-aot --background (--wait-pid [0-9]+|--test [^ ]+) *(.*)\/.*/\2/p' "$T/asked" | sed "s#$T##;s# *\$##")"
  if [[ ! -s "$T/asked" ]]; then got=nothing; elif [[ -z "$got" ]]; then got=plain; fi
  if [[ "$got" == "$want" ]]; then ok "$what: $got"; else bad "$what: $got, not $want: $(cat "$T/out")"; fi
}
asked "a launch asks for its cache" plain
asked "a launch with --gles on" "--gles on" --gles on
asked "a launch with --gles on, then off" "--gles off" --gles on --gles off
asked "a launch that skips two libraries" "--skip-library a,b" --skip-library a --skip-library b
asked "a launch that moves shared data" "--move-shared-data" --move-shared-data
asked "a launch with all three" "--gles on --skip-library a --move-shared-data" --move-shared-data --skip-library a --gles on
touch "$T/failing"
run "a build that fails without --gles" 1 "record failed" build "$T/app.apk"
asked "the next launch" nothing
asked "the next launch with --gles on" "--gles on" --gles on
asked "the next launch with --gles off" "--gles off" --gles off
asked "the next launch that skips a library" "--skip-library a" --skip-library a
asked "the next launch that moves shared data" "--move-shared-data" --move-shared-data
run "a build that fails with --gles on" 1 "record failed" build --gles on "$T/app.apk"
asked "the next launch with --gles on" nothing --gles on
run "a build that fails with --gles off" 1 "record failed" build --gles off "$T/app.apk"
asked "the next launch with --gles off" nothing --gles off
asked "the next launch without --gles" plain
run "a build that fails with all three" 1 "record failed" build --gles on --skip-library a --skip-library b --move-shared-data "$T/app.apk"
asked "the next launch with all three" nothing --gles on --skip-library a,b --move-shared-data
asked "the next launch with one of the libraries" "--gles on --skip-library a --move-shared-data" --gles on --skip-library a --move-shared-data
# A test run has OpenGL ES without the option, so --gles on is no other run than one without; --gles off is.
echo apk > "$T/test.apk"
run "a pair's build that fails" 1 "record failed" build --test "$T/test.apk" "$T/app.apk"
KEY="$(cd "$CDS" && ls ./*-*.failed)"; KEY="${KEY#./}"
mkdir -p "$S/cache/test-classes/${KEY%.failed}"; echo x > "$S/cache/test-classes/${KEY%.failed}/list"
export APKSIM_TEST_AOT=1
asked "the next test run with --gles on" nothing --gles on --instrument "$T/test.apk"
asked "the next test run with --gles off" "--gles off" --gles off --instrument "$T/test.apk"
unset APKSIM_TEST_AOT
rm "$T/failing"
run "--gles with neither on nor off" 2 "on or off" build --gles maybe "$T/app.apk"
# ... and ApkAot's own, with a stand-in launcher that notes its options and fails.
APK=""
for f in testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk work/testapp.apk; do [[ ! -f "$f" ]] || { APK="$PWD/$f"; break; }; done
# (build.sh writes work/jdk.path on a Mac only: elsewhere the JDK it built with, as scripts/jdk.sh, before an older one on the PATH.)
JDK="$(cat work/jdk.path 2>/dev/null || true)"; JDK="${JDK:-${APKSIM_JDK:-${JAVA_HOME:-}}}"
[[ -z "$JDK" || "$JDK" == /* ]] || JDK="$PWD/$JDK"
REAL="$JDK/bin/java"; [[ -x "$REAL" ]] || REAL="$(command -v java || true)"
if [[ -n "$APK" && -x "$REAL" && -f work/apksim.jar ]]; then
  mkdir -p "$T/root" "$T/state"
  printf '#!/bin/bash\necho "$*" > "%s/recorded"; exit 1\n' "$T" > "$T/root/apksim"; chmod +x "$T/root/apksim"
  for on in "" true false; do
    want="--gles on"; [[ "$on" == true ]] || want="--gles off"
    "$REAL" ${on:+-Dapksim.gles=$on -Dapksim.skipLibraries=a,b -Dapksim.moveSharedData=true} -Dapksim.cacheRoot="$T/state/cache" -cp "work/apksim.jar:work/runtime/lib/*" dev.apksim.ApkAot \
      "$APK" "$T/cds" key "$T/root" "$T/state" stat cp > "$T/out" 2>&1 || true
    got="$(grep -oE -- '--gles (on|off) --skip-library a,b --move-shared-data' "$T/recorded" || true)|$(head -1 "$T/cds/key.failed" 2>/dev/null || true)"
    if [[ "$got" == "${on:+$want --skip-library a,b --move-shared-data}|stat${on:+ gles $on skip a,b move}" ]]; then ok "ApkAot's launch${on:+ with all three}: $got"
    else bad "ApkAot's launch${on:+ with all three}: $got: $(cat "$T/out")"; fi
  done
else echo "skip ApkAot's launch: no built apksim, test app or java here"; fi

# 2. scripts/train.sh, with a stand-in launcher whose --build-apk-aot ends with the status in the file `status` ----------------
R="$T/checkout"
mkdir -p "$R/scripts" "$R/work"
cp scripts/train.sh "$R/scripts/"
cat > "$R/apksim" <<'STUB'
#!/bin/bash
[[ "$1" != --build-apk-aot ]] || { echo x > "${0%/*}/asked"; exit "$(cat "${0%/*}/status")"; }
[[ ! -e "${0%/*}/failing" ]] || exit 1
for a; do case "$a" in -XX:AOTCache=*) echo aot > "${a#-XX:AOTCache=}" ;; esac; done
STUB
chmod +x "$R/apksim"
# train WHAT STATUS TEXT ASKED CACHE [ENV...] -- ARG...: also whether the app's cache was asked for, and the framework's is there.
train() {
  local what="$1" want="$2" text="$3" asked="$4" cache="$5" e=(); shift 5
  while [[ "$1" != -- ]]; do e+=("$1"); shift; done
  shift
  rm -f "$R/asked" "$R"/work/app.aot*
  run "$what" "$want" "$text" env ${e[@]+"${e[@]}"} "$R/scripts/train.sh" "$@" "$T/app.apk"
  if [[ "$([[ -e "$R/asked" ]] && echo asked)/$([[ -s "$R/work/app.aot" ]] && echo cache)" == "$asked/$cache" ]]; then ok "  asked for the app's cache: ${asked:-no}; the framework's: ${cache:-none}"
  else bad "  asked for the app's cache, framework's cache there: not '$asked/$cache': $(ls "$R" "$R/work" | tr '\n' ' ')"; fi
}
echo 0 > "$R/status"
train "training" 0 "app.aot" asked cache -- --headless
echo 1 > "$R/status"
train "training, the app's cache failing" 3 "not the one for $T/app.apk" asked cache -- --headless
train "training with APKSIM_APK_AOT=0" 0 "app.aot" "" cache APKSIM_APK_AOT=0 -- --headless
train "training with APKSIM_FLAT_FRAMEWORK=0, which uses no cache per app" 0 "app.aot" "" cache APKSIM_FLAT_FRAMEWORK=0 -- --headless
train "training in the background" 0 "app.aot" "" cache -- --headless --background
touch "$R/failing"
train "training, a stage failing" 1 "stage failed" "" "" -- --headless
exit $fails
