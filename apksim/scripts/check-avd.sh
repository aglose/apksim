#!/bin/bash
# apksim avd without Android Studio, an SDK or a JVM (CI quick check; scripts/avd-check.py is the Mac check with
# Studio's own classes): scripts/avd.sh in a scratch HOME and Android folder, with a stand-in launcher that prints the
# arguments it was started with. install's files and refusals, retries across interrupted writes, the device names
# against DeviceProfile.java and Fold.java, `emulator` (what Studio's Start runs) turning Studio's flag sets into launcher
# arguments, FATAL lines, Wipe Data as Studio does it (sdklib's isFoundationalAvdFile list), list, status, and
# uninstall's refusals (another AVD, a folder not named like an AVD's, a running instance, a stale pid).
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
REPO="$PWD"
T="$(mktemp -d)"
T="$(cd -P -- "${T:?}" && pwd -P)"
PIDS=()
# `|| true`: under set -e a pid that is already gone would end the trap, and the check, with exit 1.
trap 'for p in "${PIDS[@]:-}"; do [[ -n "$p" ]] && kill "$p" 2>/dev/null || true; done; rm -rf "$T"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
export HOME="$T/h" ANDROID_USER_HOME="$T/h/.android" ANDROID_HOME="$T/sdk"
unset ANDROID_AVD_HOME ANDROID_SDK_ROOT APKSIM_LAUNCHER_PATH
mkdir -p "$HOME" "$T/bin" "$ANDROID_HOME/emulator"
AVD_HOME="$ANDROID_USER_HOME/avd"
# An emulator package new enough for Studio, so status has nothing to say about the SDK.
cat > "$ANDROID_HOME/emulator/package.xml" <<'EOF'
<ns2:repository xmlns:ns2="x"><localPackage path="emulator" obsolete="false">
<revision><major>37</major><minor>1</minor><micro>11</micro></revision></localPackage></ns2:repository>
EOF
L="$T/bin/apksim"
cat > "$L" <<'EOF'
#!/bin/bash
printf 'PID=%s ARGV=' "$$"; printf '%s|' "$@"; echo
EOF
chmod 755 "$L"
APK="$T/app.apk"; : > "$APK"
AVD() { bash scripts/avd.sh "$L" "$@"; }
DIR="$AVD_HOME/apksim_test.avd"
SUBDIR="$DIR/environments"
SHIM="$SUBDIR/apksim-emulator"

# --- install --------------------------------------------------------------------------------------------------------
AVD install --name apksim_test "$APK" > "$T/out" 2>&1 || fail "install: $(cat "$T/out")"
grep -q "warning" "$T/out" && fail "install warned: $(cat "$T/out")"
[[ "$(cat "$AVD_HOME/apksim_test.ini")" == "avd.ini.encoding=UTF-8
path=$DIR
path.rel=avd/apksim_test.avd
target=android-37" ]] || fail "NAME.ini: $(cat "$AVD_HOME/apksim_test.ini")"
[[ "$(cat "$DIR/user-settings.ini")" == "emulatorBinary=$SHIM" ]] || fail "user-settings.ini: $(cat "$DIR/user-settings.ini")"
grep -qx "image.sysdir.1=$SUBDIR/apksim-image/" "$DIR/config.ini" || fail "config.ini's image.sysdir.1"
grep -qx "hw.lcd.width=822" "$DIR/config.ini" || fail "config.ini's hw.lcd.width"
[[ "$(cat "$SUBDIR/apksim-avd.conf")" == "apksim.avd=1
apk=$APK
device=phone
launcher=$L
version=source" ]] || fail "apksim-avd.conf: $(cat "$SUBDIR/apksim-avd.conf")"
[[ -x "$SHIM" && -d "$SUBDIR/apksim-image" && -f "$DIR/apksim-app-data" ]] || fail "the shim, apksim-image/ or apksim-app-data"
[[ -z "$(find "$T/h" -name '*.tmp')" ]] || fail ".tmp files left: $(find "$T/h" -name '*.tmp')"
grep -qx "L='$L'" "$SHIM" || fail "the shim does not name the launcher: $(cat "$SHIM")"
# The shim runs the launcher's emulator word.
[[ "$("$SHIM" -version)" == "PID="*" ARGV=emulator|-version|" ]] || fail "the shim: $("$SHIM" -version)"

# Studio's own AVD beside it, which nothing may touch.
OTHER="$AVD_HOME/other.avd"
mkdir -p "$OTHER"
printf 'avd.ini.encoding=UTF-8\npath=%s\ntarget=android-35\n' "$OTHER" > "$AVD_HOME/other.ini"
printf 'AvdId=other\n' > "$OTHER/config.ini"
OTHER_SUM="$(cat "$AVD_HOME/other.ini" "$OTHER/config.ini" | cksum)"

# Hold the registration directory through a different path. Even a refusal based on ownership
# would mean we looked up the name too early. No command here needs to remove anything.
ln -s "$AVD_HOME" "$T/alias home"
exec 5< "$AVD_HOME"
perl -e 'use Fcntl ":flock"; open(F, "<&=5") && flock(F, LOCK_EX | LOCK_NB) or die $!'
busy_home() {
  ANDROID_AVD_HOME="$T/alias home" AVD "$@" 5<&- > "$T/out" 2>&1 && fail "ran while locked: $*"
  grep -q "AVD home is busy" "$T/out" || fail "$*: $(cat "$T/out")"
}
busy_home install --name other "$APK"
busy_home install --name fresh "$APK"
busy_home install --name apksim_test --device tablet "$APK"
busy_home uninstall other
busy_home remove other
[[ ! -e "$AVD_HOME/fresh.ini" && ! -e "$AVD_HOME/fresh.avd" ]] || fail "created an AVD while locked"
grep -qx device=phone "$SUBDIR/apksim-avd.conf" || fail "repair changed the device while locked"
[[ "$(cat "$AVD_HOME/other.ini" "$OTHER/config.ini" | cksum)" == "$OTHER_SUM" ]] || fail "changed other while locked"
AVD status apksim_test >/dev/null || fail "status blocked by the home lock"
exec 5<&-

AVD install --name other "$APK" 2> "$T/err" && fail "install over another AVD"
grep -q "not apksim's" "$T/err" || fail "install over another AVD: $(cat "$T/err")"
AVD install "$APK" "$APK" 2> "$T/err" && fail "two APKs"
grep -q "one APK" "$T/err" || fail "two APKs: $(cat "$T/err")"
AVD install --name 'a b' "$APK" 2>/dev/null && fail "a name with a space"
AVD install --name x --device nexus-one "$APK" 2> "$T/err" && fail "an unknown device"
grep -q "is no device" "$T/err" || fail "an unknown device: $(cat "$T/err")"
for d in "phone foldable" "" 1x1 159x800 400x800@2..5 400x800@240 400x800@ 1080x2400px@2000dpi 1080x2400px@.dpi 400x800x; do
  AVD install --name x --device "$d" "$APK" 2>/dev/null && fail "--device '$d' accepted, which the runtime refuses"
done
for n in .x -x . ..; do AVD install --name "$n" "$APK" 2>/dev/null && fail "the name $n"; done
[[ ! -e "$AVD_HOME/x.ini" && ! -e "$AVD_HOME/x.avd" ]] || fail "a refused install left files"
for d in tablet galaxy-z-fold7 400x800 0800x0900 0800x0900px@0160dpi 400x800@2.5 1080x2400px@420dpi; do
  AVD install --name "dev_${d//[^a-z0-9]/_}" --device "$d" "$APK" >/dev/null 2>&1 || fail "--device $d refused"
  AVD uninstall "dev_${d//[^a-z0-9]/_}" >/dev/null || fail "uninstall dev $d"
done
# The names avd.sh takes are the ones the runtime knows.
java_names="$( { sed -n '/PRESETS = java.util.List.of(/,/^  );/p' runtime/src/main/java/dev/apksim/DeviceProfile.java | grep -o 'new DeviceProfile("[^"]*"' ;
  sed -n '/SPECS = {/,/^  };/p' runtime/src/main/java/dev/apksim/Fold.java | grep -o 'new Spec("[^"]*"'; } | sed 's/.*"\(.*\)"/\1/' | sort | tr '\n' ' ')"
sh_names="$(sed -n 's/^DEVICES="\(.*\)"$/\1/p' scripts/avd.sh | tr ' ' '\n' | grep . | sort | tr '\n' ' ')"
[[ -n "$java_names" && "$java_names" == "$sh_names" ]] || fail "avd.sh's DEVICES ($sh_names) is not DeviceProfile.java's and Fold.java's ($java_names)"

# A write that fails before NAME.ini (a full disk, an interrupt) leaves no AVD that Studio lists; install again finishes.
mkdir -p "$AVD_HOME/half.ini.tmp"  # NAME.ini's write fails
AVD install --name half "$APK" >/dev/null 2>&1 && fail "install whose NAME.ini write fails"
rmdir "$AVD_HOME/half.ini.tmp"
[[ ! -e "$AVD_HOME/half.ini" && -f "$AVD_HOME/half.avd/environments/apksim-avd.conf" ]] || fail "a failed install wrote NAME.ini, or no marker"
AVD install --name half "$APK" >/dev/null 2>&1 || fail "install after a failed one"
AVD uninstall half >/dev/null || fail "uninstall half"

# Stop on either side of each rename (mv for files, perl for the folder). A retry must never ask to erase the slot.
mkdir "$T/interrupt"
cat > "$T/interrupt/mv" <<'EOF'
#!/bin/bash
set -e
PATH="${PATH#*:}"
tool="${0##*/}"
dest="${!#}"
if [[ "${dest##*/}" == "$STOP_AT" ]]; then
  [[ "$STOP_WHEN" != after ]] || "$tool" "$@"
  touch "$HOME/interrupted"
  exit 1
fi
exec "$tool" "$@"
EOF
chmod 755 "$T/interrupt/mv"
ln -s mv "$T/interrupt/perl"
retry_install() {
  AVD install --name retry "$APK" >/dev/null 2>&1 || fail "install after $1"
  local out
  out="$(AVD emulator -no-window -avd retry)" || fail "start after $1"
  [[ "$out" == *"ARGV=--avd|retry|--avd-path|$AVD_HOME/retry.avd|--device|phone|--headless|$APK|" ]] ||
    fail "start after $1: $out"
  AVD uninstall retry >/dev/null || fail "uninstall after $1"
}
# A hard kill can leave a private staging folder. Handled failures must clean up only their own.
leftover="$AVD_HOME/.apksim-avd.abcdef"
mkdir -p "$leftover/retry.avd"
echo untouched > "$leftover/retry.avd/apksim-app-data"
for file in apksim-emulator apksim-app-data apksim-avd.conf retry.avd config.ini user-settings.ini retry.ini; do
  for when in before after; do
    PATH="$T/interrupt:$PATH" STOP_AT="$file" STOP_WHEN="$when" AVD install --name retry "$APK" >/dev/null 2>&1 &&
      fail "install succeeded despite interruption $when $file"
    [[ -f "$HOME/interrupted" ]] || fail "did not interrupt $when $file"
    rm "$HOME/interrupted"
    stages=("$AVD_HOME"/.apksim-avd.*)
    [[ ${#stages[@]} == 1 && "${stages[0]}" == "$leftover" ]] || fail "wrong staging folders $when $file"
    if [[ -e "$AVD_HOME/retry.avd" ]]; then
      [[ -f "$AVD_HOME/retry.avd/environments/apksim-avd.conf" && -f "$AVD_HOME/retry.avd/apksim-app-data" ]] ||
        fail "partly initialized folder $when $file"
    fi
    retry_install "$when $file"
    grep -qx untouched "$leftover/retry.avd/apksim-app-data" || fail "changed a previous stage $when $file"
  done
done
# Older installers could leave just the ownership file before writing apksim-app-data.
mkdir -p "$AVD_HOME/retry.avd/environments"
cp "$SUBDIR/apksim-avd.conf" "$AVD_HOME/retry.avd/environments/"
retry_install "an interrupted older install"

# --- list and status ------------------------------------------------------------------------------------------------
[[ "$(AVD list)" == "apksim_test	phone	$APK	stopped" ]] || fail "list: $(AVD list)"
AVD status apksim_test > "$T/out" || fail "status: $(cat "$T/out")"
grep -q "^apksim_test: ok (" "$T/out" || fail "status: $(cat "$T/out")"
AVD status other > "$T/out" && fail "status of another AVD"

# --- emulator: Studio's flag sets ------------------------------------------------------------------------------------
start() {  # ARGS... -> the stand-in launcher's line; checks the lock file holds its pid
  local out
  out="$(AVD emulator "$@")"
  [[ "$out" == *"PID="* ]] || fail "emulator $*: $out"
  local pid="${out##*PID=}"; pid="${pid%% *}"
  [[ "$(cat "$DIR/hardware-qemu.ini.lock")" == "$pid" ]] || fail "the lock is not the launcher's pid $pid"
  printf '%s\n' "$out"
}
base="--avd|apksim_test|--avd-path|$DIR|--device|phone|"
[[ "$(start -netdelay none -netspeed full -avd apksim_test -qt-hide-window -grpc-use-token -idle-grpc-timeout 300)" == *"ARGV=$base$APK|" ]] ||
  fail "the tool window's command line"
[[ "$(start -no-snapstorage -avd apksim_test -no-window)" == *"ARGV=$base--headless|$APK|" ]] || fail "cold boot, -no-window"
[[ "$(start -snapshot snap -no-snapshot-save -feature -Vulkan -gpu host -port 5580 -no-boot-anim -avd apksim_test)" == *"ARGV=$base$APK|" ]] ||
  fail "a snapshot and options with values"
[[ "$(start @apksim_test -wipe-data)" == *"ARGV=$base--fresh|$APK|" ]] || fail "-wipe-data"
out="$(start -avd apksim_test -bogus x)"
[[ "$out" == "WARNING | apksim ignores -bogus"*"ARGV=$base$APK|" ]] || fail "an unknown option: $out"
[[ "$(AVD emulator -version)" == "apksim source: "* ]] || fail "-version"
[[ "$(AVD emulator -list-avds)" == "apksim_test" ]] || fail "-list-avds: $(AVD emulator -list-avds)"
fatal() {  # WANT ARGS...
  local want="$1"; shift
  local out; out="$(AVD emulator "$@")" && fail "emulator $* succeeded"
  [[ "$out" == *"FATAL | $want"* && "$out" != *ARGV* ]] || fail "emulator $*: $out"
}
fatal "no AVD named:"
fatal "-avd takes a name" -avd
fatal "no AVD named nope in" -avd nope
fatal "no AVD named" -avd '../x'
fatal "other is not an apksim AVD" -avd other
mv "$APK" "$APK.gone"; fatal "the APK of apksim_test is gone" -avd apksim_test; mv "$APK.gone" "$APK"

# --- Wipe Data as Studio does it: everything in the folder but isFoundationalAvdFile's names goes ---------------------
touch "$DIR/userdata-qemu.img" "$DIR/sdcard.img"; mkdir -p "$DIR/snapshots/default_boot"
for e in "$DIR"/* "$DIR"/.[!.]*; do
  [[ -e "$e" ]] || continue
  case "${e##*/}" in config.ini|sdcard.img|user-settings.ini|boot.prop|environments|environment.ini|userdata.img) ;; *) rm -rf "$e" ;; esac
done
[[ ! -e "$DIR/apksim-app-data" ]] || fail "the wipe kept apksim-app-data"
AVD status apksim_test >/dev/null || fail "status after Wipe Data: $(AVD status apksim_test)"
# Every start after it passes the wipe's id, the same one, until the next wipe: the runtime erases once per id, so one
# that fails before it got that far does not lose the wipe.
one="$(start -avd apksim_test)"
[[ "$one" =~ ARGV=.*\|--avd-wipe\|([0-9]+-[0-9]+)\| ]] || fail "the first start after Wipe Data has no --avd-wipe: $one"
id="${BASH_REMATCH[1]}"
[[ "$one" == *"ARGV=$base--avd-wipe|$id|$APK|" ]] || fail "the first start after Wipe Data: $one"
[[ -f "$DIR/apksim-app-data" ]] || fail "the start did not write apksim-app-data"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 || fail "repair after Wipe Data"
[[ "$(start -avd apksim_test)" == *"ARGV=$base--avd-wipe|$id|$APK|" ]] || fail "the second start after Wipe Data does not pass its id"
# A repair keeps a pending wipe.
rm "$DIR/apksim-app-data"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 || fail "repair"
[[ ! -e "$DIR/apksim-app-data" ]] || fail "a repair dropped a pending Wipe Data"
rm "$AVD_HOME/apksim_test.ini"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 || fail "repair missing registration"
[[ ! -e "$DIR/apksim-app-data" ]] || fail "repairing NAME.ini dropped a pending Wipe Data"
one="$(start -avd apksim_test)"
[[ "$one" == *"|--avd-wipe|"* && "$one" != *"|$id|"* ]] || fail "the start after a second wipe and a repair has no new id: $one"
# --config reaches the launcher.
AVD install --name apksim_test --config ci "$APK" >/dev/null 2>&1 || fail "install --config"
[[ "$(start -avd apksim_test)" == *"ARGV=$base--config|ci|--avd-wipe|"*"|$APK|" ]] || fail "--config"

# --- repair -------------------------------------------------------------------------------------------------------
rm "$DIR/user-settings.ini"
AVD status apksim_test > "$T/out" && fail "status with no user-settings.ini"
grep -q "emulatorBinary" "$T/out" || fail "status with no user-settings.ini: $(cat "$T/out")"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 && AVD status apksim_test >/dev/null || fail "install did not repair"

# --- uninstall ------------------------------------------------------------------------------------------------------
# Stop recursive cleanup after it has removed only the data marker. In place this looked exactly like Wipe Data.
mkdir "$T/cleanup"
cat > "$T/cleanup/rm" <<'EOF'
#!/bin/bash
set -eu
home="$HOME/.android/avd"
[[ "$1" == -rf && $# == 2 && ! -e "$home/remove.ini" ]] || exit 1
[[ "$2" == "$home/remove.avd" || "$2" == "$home"/.apksim-uninstall.*/avd ]] || exit 1
perl -e 'open(F, ">>&=9") or exit 1; my @a = stat(F); my @b = stat($ARGV[0]);
  exit(@b && $a[0] == $b[0] && $a[1] == $b[1] ? 0 : 1)' "$2/apksim-start.lock"
if [[ -n "${REPLACE:-}" ]]; then
  mkdir "$home/remove.avd"
  echo replacement > "$home/remove.avd/sentinel"
  echo replacement > "$home/remove.ini"
  exec /bin/rm "$@"
fi
/bin/rm "$2/apksim-app-data"
echo "$2" > "$HOME/partial"
exit 77
EOF
chmod 755 "$T/cleanup/rm"
public="$AVD_HOME/remove.avd"
ini="$AVD_HOME/remove.ini"
reinstall() {
  local out
  AVD install --name remove "$APK" >/dev/null || fail "reinstall after $1"
  out="$(AVD emulator -no-window -avd remove)" || fail "start after $1"
  [[ "$out" == *"ARGV=--avd|remove|--avd-path|$public|--device|phone|--headless|$APK|" ]] ||
    fail "start after $1: $out"
  rm "$public/hardware-qemu.ini.lock"
}
AVD install --name remove "$APK" >/dev/null
PATH="$T/cleanup:$PATH" AVD uninstall remove 2> "$T/err" && fail "partial cleanup succeeded"
partial="$(cat "$HOME/partial")" || fail "did not interrupt cleanup"
[[ ! -e "$ini" && -f "$partial/config.ini" && -f "$partial/environments/apksim-avd.conf" &&
   ! -e "$partial/apksim-app-data" ]] || fail "wrong partial cleanup"
reinstall "partial cleanup"
[[ "$partial" != "$public" && -f "$partial/config.ini" ]] || fail "partial cleanup in place"
grep -Fq "$partial" "$T/err" || fail "did not report the detached folder: $(cat "$T/err")"
AVD uninstall remove >/dev/null
reinstall "complete uninstall"
PATH="$T/cleanup:$PATH" REPLACE=1 AVD uninstall remove >/dev/null || fail "cleanup beside a replacement"
[[ "$(cat "$public/sentinel")" == replacement && "$(cat "$ini")" == replacement ]] || fail "replacement removed"
rm "$public/sentinel" "$ini"; rmdir "$public"
[[ -f "$partial/config.ini" ]] || fail "another uninstall swept up an earlier folder"

# Replace a file or folder just before detach, or give rename a nonexistent destination parent.
mkdir "$T/rename"
cat > "$T/rename/perl" <<'EOF'
#!/bin/bash
set -eu
PATH="${PATH#*:}"
if [[ "${!#}" == */.apksim-uninstall.*/avd ]]; then
  if [[ -n "${SWAP:-}" ]]; then
    home="$HOME/.android/avd"
    [[ "$SWAP" == "$home/remove.ini" || "$SWAP" == "$home/remove.avd" || "$SWAP" == "$home/remove.avd/apksim-start.lock" ]] || exit 1
    mv "$SWAP" "$HOME/original"
    cp -R "$HOME/original" "$SWAP"
    if [[ -d "$SWAP" ]]; then
      # Keep the lock inode, so only the directory identity check can catch this swap.
      ln -f "$HOME/original/apksim-start.lock" "$SWAP/apksim-start.lock"
    fi
    exec perl "$@"
  fi
  args=("$@")
  args[$#-1]="${!#}/missing"
  exec perl "${args[@]}"
fi
exec perl "$@"
EOF
chmod 755 "$T/rename/perl"
AVD install --name remove "$APK" >/dev/null
for entry in "$ini" "$public" "$public/apksim-start.lock"; do
  PATH="$T/rename:$PATH" SWAP="$entry" AVD uninstall remove 2> "$T/err" && fail "removed a replacement $entry"
  [[ -e "$HOME/original" && -e "$entry" && ! "$HOME/original" -ef "$entry" && -f "$ini" &&
     -f "$public/apksim-app-data" ]] || fail "changed a replacement or lost registration: $entry"
  grep -q "changed" "$T/err" || fail "wrong refusal for $entry: $(cat "$T/err")"
  if grep -q "removed registration" "$T/err"; then fail "reported removing a retained registration"; fi
  rm -rf "$HOME/original"
done

# A failed rename preserves kept, a pending Wipe Data, or an already issued wipe id.
rename_fails() {
  local state="no registration at $ini"
  [[ ! -f "$ini" ]] || state="removed registration $ini"
  PATH="$T/rename:$PATH" SWAP="" AVD uninstall remove 2> "$T/err" && fail "rename succeeded"
  [[ ! -e "$ini" && -f "$1/config.ini" && -f "$1/environments/apksim-avd.conf" ]] || fail "failed detach of $1"
  grep -Fq "cannot rename $1" "$T/err" || fail "missing rename error: $(cat "$T/err")"
  grep -Fq "$state" "$T/err" || fail "wrong registration state: $(cat "$T/err")"
  grep -Fq "folder remains at $1" "$T/err" || fail "missing path after rename failure: $(cat "$T/err")"
}
rename_fails "$public"
rename_fails "$public"  # already unregistered
grep -qx kept "$public/apksim-app-data" || fail "failed rename lost kept"
reinstall "failed rename"
rm "$public/apksim-app-data"
rename_fails "$public"
for phase in pending issued; do
  AVD install --name remove "$APK" >/dev/null
  out="$(AVD emulator -no-window -avd remove)"
  if [[ "$phase" == pending ]]; then
    wipe="$(head -1 "$public/apksim-app-data")"
    [[ "$wipe" =~ ^[0-9]+-[0-9]+$ ]] || fail "lost a pending wipe"
  fi
  [[ "$out" == *"ARGV=--avd|remove|--avd-path|$public|--device|phone|--headless|--avd-wipe|$wipe|$APK|" ]] ||
    fail "$phase wipe after failed rename: $out"
  rm "$public/hardware-qemu.ini.lock"
  rename_fails "$public"
done
AVD uninstall remove >/dev/null || fail "retry uninstall without registration"

# A moved AVD, a symlinked parent and a distinct folder at the default name.
AVD install --name remove "$APK" >/dev/null
mkdir "$T/elsewhere"; ln -s "$T/elsewhere" "$T/other location"
moved="$T/other location/different name.avd"
mv "$public" "$moved"; mkdir "$public"; touch "$public/sentinel"
echo "path=$moved/" > "$ini"
echo "path=$T/elsewhere/different name.avd" > "$AVD_HOME/duplicate.ini"
AVD uninstall remove 2>/dev/null && fail "uninstall through another registration's alias"
rm "$AVD_HOME/duplicate.ini"
[[ -f "$ini" && -f "$moved/apksim-app-data" ]] || fail "refusal changed a moved AVD"
ln -s "$moved" "$T/link.avd"
for suffix in '' / //; do
  echo "path=$T/link.avd$suffix" > "$ini"
  AVD uninstall remove 2> "$T/err" && fail "uninstall through a final symlink"
  grep -Fq "leave the link and its target intact" "$T/err" || fail "missing symlink warning: $(cat "$T/err")"
  grep -Fq "only $ini by hand" "$T/err" || fail "missing registration path: $(cat "$T/err")"
  [[ -f "$ini" && -L "$T/link.avd" && -f "$moved/apksim-app-data" ]] || fail "changed a symlink or its target"
done
mkdir "$moved/registrations"
echo "path=$moved" > "$moved/registrations/nested.ini"
ANDROID_AVD_HOME="$moved/registrations" AVD uninstall nested 2>/dev/null && fail "removed registration folder"
[[ -f "$moved/registrations/nested.ini" ]] || fail "removed nested registration"
echo "path=$moved/" > "$ini"
rename_fails "$moved"
grep -Fq "recover it manually" "$T/err" || fail "missing moved AVD guidance: $(cat "$T/err")"
grep -Fq "$public" "$T/err" || fail "missing retry path: $(cat "$T/err")"
echo "path=$moved/" > "$ini"
AVD uninstall remove >/dev/null || fail "uninstall of a moved AVD"
[[ ! -e "$moved" && ! -e "$ini" && -f "$public/sentinel" ]] || fail "wrong folder removed"
rm "$public/sentinel"; rmdir "$public"

AVD uninstall other 2> "$T/err" && fail "uninstall of another AVD"
grep -q "not an apksim AVD" "$T/err" || fail "uninstall other: $(cat "$T/err")"
# NAME.ini naming a folder that is not an AVD's, holding a marker: refused, nothing removed.
mkdir -p "$T/notavd/environments"; echo "apksim.avd=1" > "$T/notavd/environments/apksim-avd.conf"
printf 'path=%s\n' "$T/notavd" > "$AVD_HOME/odd.ini"
AVD uninstall odd 2> "$T/err" && fail "uninstall of a folder not named like an AVD's"
grep -q "not an AVD folder" "$T/err" && [[ -d "$T/notavd" ]] || fail "uninstall odd: $(cat "$T/err")"
rm "$AVD_HOME/odd.ini"
# A second NAME.ini naming apksim_test's folder: neither goes, and install does not write over it.
printf 'path=%s\n' "$DIR" > "$AVD_HOME/alias.ini"
for n in alias apksim_test; do
  AVD uninstall "$n" 2> "$T/err" && fail "uninstall $n, whose folder is another AVD's too"
  grep -q "too" "$T/err" || fail "uninstall $n: $(cat "$T/err")"
done
AVD install --name alias "$APK" 2>/dev/null && fail "install over another name's folder"
[[ -d "$DIR" && -f "$AVD_HOME/apksim_test.ini" && -f "$AVD_HOME/alias.ini" ]] || fail "a refused uninstall removed something"
# The same by path.rel alone.
echo "path.rel=avd/apksim_test.avd" > "$AVD_HOME/alias.ini"
AVD uninstall apksim_test 2>/dev/null && fail "uninstall of a folder that another AVD names by path.rel"
[[ -d "$DIR" && -f "$AVD_HOME/apksim_test.ini" ]] || fail "a refused uninstall removed something (path.rel)"
rm "$AVD_HOME/alias.ini"
# A NAME.ini with no path=, beside a folder of that name with apksim's marker: not known to be its folder.
mkdir -p "$AVD_HOME/rel.avd/environments"; echo "apksim.avd=1" > "$AVD_HOME/rel.avd/environments/apksim-avd.conf"
echo "path.rel=avd/rel.avd" > "$AVD_HOME/rel.ini"
AVD uninstall rel 2>/dev/null && fail "uninstall of a NAME.ini with no path="
[[ -f "$AVD_HOME/rel.ini" && -d "$AVD_HOME/rel.avd" ]] || fail "a refused uninstall removed rel"
# With no NAME.ini the folder is an interrupted install's: removed.
rm "$AVD_HOME/rel.ini"; AVD uninstall rel >/dev/null || fail "uninstall of an interrupted install"
[[ ! -e "$AVD_HOME/rel.avd" ]] || fail "uninstall left rel.avd"
# A live pid that is not apksim's (the lock outlives the instance; the system reuses pids): not running.
sleep 60 & PIDS+=($!)
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"
AVD status apksim_test | grep -q running && fail "status calls a reused pid running"
# Another apksim instance's pid, likewise.
bash -c 'exec -a "apksim --avd apksim_test2 --avd-path x" sleep 60' & PIDS+=($!)
sleep 0.2
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"
AVD status apksim_test | grep -q running && fail "status calls another AVD's pid running"
# This AVD's live process: running, uninstall refused, and so is a second Start, which leaves the lock alone.
bash -c 'exec -a "apksim --avd apksim_test --avd-path x" sleep 60' & PIDS+=($!)
sleep 0.2
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"
AVD status apksim_test | grep -q "running (pid $!)" || fail "status: $(AVD status apksim_test)"
AVD uninstall apksim_test 2> "$T/err" && fail "uninstall while running"
grep -q "is running" "$T/err" || fail "uninstall while running: $(cat "$T/err")"
fatal "apksim_test is already running (pid $!)" -avd apksim_test
[[ "$(cat "$DIR/hardware-qemu.ini.lock")" == "$!" ]] || fail "a refused start changed the lock"
kill "$!"; wait "$!" 2>/dev/null || true
# Two at once, again and again: one starts. (The stand-in stays for a while, under the name ps shows for the launcher.)
cat > "$T/bin/stay" <<'EOF'
#!/bin/bash
echo "PID=$$"; sleep 1.5
EOF
chmod 755 "$T/bin/stay"; mkdir -p "$T/apksim"; cp "$T/bin/stay" "$T/apksim/apksim"
for i in 1 2 3; do
  for j in a b c d; do bash scripts/avd.sh "$T/apksim/apksim" emulator -avd apksim_test > "$T/race.$j" 2>&1 & done
  wait $(jobs -p | while read -r p; do [[ " ${PIDS[*]} " == *" $p "* ]] || echo "$p"; done) 2>/dev/null || true
  [[ "$(cat "$T"/race.? | grep -c PID=)" == 1 && "$(cat "$T"/race.? | grep -c "already running")" == 3 ]] || fail "four starts at once: $(cat "$T"/race.?)"
done
# A slow look at the pid (ps) does not let another start in: one that has the lock keeps it, however long it takes.
mkdir "$T/slow"; printf '#!/bin/bash\nsleep 3\nexec %s "$@"\n' "$(command -v ps)" > "$T/slow/ps"; chmod 755 "$T/slow/ps"
sleep 60 & PIDS+=($!)
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"  # alive, so ps is asked
PATH="$T/slow:$PATH" bash scripts/avd.sh "$T/apksim/apksim" emulator -avd apksim_test > "$T/race.a" 2>&1 & a=$!
sleep 0.5
bash scripts/avd.sh "$T/apksim/apksim" emulator -avd apksim_test > "$T/race.b" 2>&1 & b=$!
wait "$a" || true; wait "$b" || true
[[ "$(cat "$T/race.a")" == PID=* && "$(cat "$T/race.b")" == *"already running"* ]] || fail "a start beside a slow one: $(cat "$T/race.a" "$T/race.b")"
AVD uninstall apksim_test >/dev/null || fail "uninstall"
# A start that waited for the lock while the AVD was removed and installed again with another APK does not run the old one.
AVD install --name again "$APK" >/dev/null 2>&1 || fail "install again"
A="$AVD_HOME/again.avd"
exec 8>> "$A/apksim-start.lock"
perl -e 'use Fcntl ":flock"; open(F, ">>&=8") or exit 1; exit(flock(F, LOCK_EX) ? 0 : 1)' || fail "lock again"
AVD emulator -avd again > "$T/race.a" 2>&1 8>&- & a=$!
sleep 0.7
rm -rf "$A" "$AVD_HOME/again.ini"; : > "$T/new.apk"
AVD install --name again "$T/new.apk" >/dev/null 2>&1 8>&- || fail "install again with another APK"
exec 8>&-
wait "$a" && fail "a start across a reinstall ran: $(cat "$T/race.a")"
grep -q "FATAL | cannot lock again" "$T/race.a" && [[ ! -e "$A/hardware-qemu.ini.lock" ]] || fail "a start across a reinstall: $(cat "$T/race.a")"
AVD uninstall again >/dev/null || fail "uninstall again"
[[ "$(ls "$AVD_HOME" | tr '\n' ' ')" == "other.avd other.ini " ]] || fail "left: $(ls "$AVD_HOME")"
[[ "$(cat "$AVD_HOME/other.ini" "$OTHER/config.ini" | cksum)" == "$OTHER_SUM" && "$(ls "$OTHER")" == config.ini ]] ||
  fail "the other AVD changed"
[[ "$(AVD list)" == "no apksim AVDs in $AVD_HOME"* ]] || fail "list after uninstall: $(AVD list)"
echo "avd: ok"
