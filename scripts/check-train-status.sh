#!/bin/bash
# The exit statuses of `apksim --build-apk-aot APK` and `apksim --train` (scripts/train.sh) when the startup cache of the
# app itself is not there at the end (issue 1176): not 0, with a line saying why, while --background, which launches
# use, stays quiet. A stand-in install whose `java` writes a cache, or fails as dev.apksim.ApkAot does; no JVM. About ten
# seconds. Usage: scripts/check-train-status.sh
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(cd "$(mktemp -d)" && pwd -P)"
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
while [[ "$1" != dev.apksim.ApkAot ]]; do shift; done
echo x >> "${0%/*}/builds"
[[ ! -e "${0%/*}/failing" ]] || { echo "[apksim] apk-aot: record failed (rc=1)" >&2; exit 0; }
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
