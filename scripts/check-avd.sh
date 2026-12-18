#!/bin/bash
# apksim avd without Android Studio, an SDK or a JVM (CI quick check; scripts/avd-check.py is the Mac check with
# Studio's own classes): scripts/avd.sh in a scratch HOME and Android folder, with a stand-in launcher that prints the
# arguments it was started with. install's files and refusals, a write that fails before NAME.ini, the device names
# against Device.java and Fold.java, `emulator` (what Studio's Start runs) turning Studio's flag sets into launcher
# arguments, FATAL lines, Wipe Data as Studio does it (sdklib's isFoundationalAvdFile list), list, status, and
# uninstall's refusals (another AVD, a folder not named like an AVD's, a running instance, a stale pid).
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$PWD"
T="$(mktemp -d)"; T="$(cd -P "$T" && pwd)"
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
target=android-36" ]] || fail "NAME.ini: $(cat "$AVD_HOME/apksim_test.ini")"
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
AVD install --name other "$APK" 2> "$T/err" && fail "install over another AVD"
grep -q "not apksim's" "$T/err" || fail "install over another AVD: $(cat "$T/err")"
AVD install "$APK" "$APK" 2> "$T/err" && fail "two APKs"
grep -q "one APK" "$T/err" || fail "two APKs: $(cat "$T/err")"
AVD install --name 'a b' "$APK" 2>/dev/null && fail "a name with a space"
AVD install --name x --device nexus-one "$APK" 2> "$T/err" && fail "an unknown device"
grep -q "is no device" "$T/err" || fail "an unknown device: $(cat "$T/err")"
[[ ! -e "$AVD_HOME/x.ini" && ! -e "$AVD_HOME/x.avd" ]] || fail "a refused install left files"
for d in tablet galaxy-z-fold7 400x800 400x800@2.5 1080x2400px@420dpi; do
  AVD install --name "dev_${d//[^a-z0-9]/_}" --device "$d" "$APK" >/dev/null 2>&1 || fail "--device $d refused"
  AVD uninstall "dev_${d//[^a-z0-9]/_}" >/dev/null || fail "uninstall dev $d"
done
# The names avd.sh takes are the ones the runtime knows.
java_names="$( { sed -n '/PRESETS = {/,/^  };/p' runtime/src/main/java/dev/apksim/Device.java | grep -o 'new Device("[^"]*"' ;
  sed -n '/SPECS = {/,/^  };/p' runtime/src/main/java/dev/apksim/Fold.java | grep -o 'new Spec("[^"]*"'; } | sed 's/.*"\(.*\)"/\1/' | sort | tr '\n' ' ')"
sh_names="$(sed -n 's/^DEVICES="\(.*\)"$/\1/p' scripts/avd.sh | tr ' ' '\n' | grep . | sort | tr '\n' ' ')"
[[ -n "$java_names" && "$java_names" == "$sh_names" ]] || fail "avd.sh's DEVICES ($sh_names) is not Device.java's and Fold.java's ($java_names)"

# A write that fails before NAME.ini (a full disk, an interrupt) leaves no AVD that Studio lists; install again finishes.
mkdir -p "$AVD_HOME/half.ini.tmp"  # NAME.ini's write fails
AVD install --name half "$APK" >/dev/null 2>&1 && fail "install whose NAME.ini write fails"
rmdir "$AVD_HOME/half.ini.tmp"
[[ ! -e "$AVD_HOME/half.ini" && -f "$AVD_HOME/half.avd/environments/apksim-avd.conf" ]] || fail "a failed install wrote NAME.ini, or no marker"
AVD install --name half "$APK" >/dev/null 2>&1 || fail "install after a failed one"
AVD uninstall half >/dev/null || fail "uninstall half"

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
[[ "$(start -avd apksim_test)" == *"ARGV=$base--fresh|$APK|" ]] || fail "the first start after Wipe Data is not --fresh"
[[ -f "$DIR/apksim-app-data" ]] || fail "the start did not write apksim-app-data"
[[ "$(start -avd apksim_test)" == *"ARGV=$base$APK|" ]] || fail "the second start after Wipe Data is --fresh"
# A repair keeps a pending wipe.
rm "$DIR/apksim-app-data"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 || fail "repair"
[[ ! -e "$DIR/apksim-app-data" ]] || fail "a repair dropped a pending Wipe Data"
[[ "$(start -avd apksim_test)" == *"--fresh|"* ]] || fail "the start after a repair is not --fresh"
# --config reaches the launcher.
AVD install --name apksim_test --config ci "$APK" >/dev/null 2>&1 || fail "install --config"
[[ "$(start -avd apksim_test)" == *"ARGV=$base--config|ci|$APK|" ]] || fail "--config"

# --- repair -------------------------------------------------------------------------------------------------------
rm "$DIR/user-settings.ini"
AVD status apksim_test > "$T/out" && fail "status with no user-settings.ini"
grep -q "emulatorBinary" "$T/out" || fail "status with no user-settings.ini: $(cat "$T/out")"
AVD install --name apksim_test "$APK" >/dev/null 2>&1 && AVD status apksim_test >/dev/null || fail "install did not repair"

# --- uninstall ------------------------------------------------------------------------------------------------------
AVD uninstall other 2> "$T/err" && fail "uninstall of another AVD"
grep -q "not an apksim AVD" "$T/err" || fail "uninstall other: $(cat "$T/err")"
# NAME.ini naming a folder that is not an AVD's, holding a marker: refused, nothing removed.
mkdir -p "$T/notavd/environments"; echo "apksim.avd=1" > "$T/notavd/environments/apksim-avd.conf"
printf 'path=%s\n' "$T/notavd" > "$AVD_HOME/odd.ini"
AVD uninstall odd 2> "$T/err" && fail "uninstall of a folder not named like an AVD's"
grep -q "not an AVD folder" "$T/err" && [[ -d "$T/notavd" ]] || fail "uninstall odd: $(cat "$T/err")"
rm "$AVD_HOME/odd.ini"
# A live pid that is not apksim's (the lock outlives the instance; the system reuses pids): not running.
sleep 60 & PIDS+=($!)
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"
AVD status apksim_test | grep -q running && fail "status calls a reused pid running"
# A live apksim process: running, uninstall refused.
bash -c 'exec -a apksim-standin sleep 60' & PIDS+=($!)
sleep 0.2
printf '%s' "$!" > "$DIR/hardware-qemu.ini.lock"
AVD status apksim_test | grep -q "running (pid $!)" || fail "status: $(AVD status apksim_test)"
AVD uninstall apksim_test 2> "$T/err" && fail "uninstall while running"
grep -q "is running" "$T/err" || fail "uninstall while running: $(cat "$T/err")"
kill "$!"; wait "$!" 2>/dev/null || true
AVD uninstall apksim_test >/dev/null || fail "uninstall"
[[ "$(ls "$AVD_HOME" | tr '\n' ' ')" == "other.avd other.ini " ]] || fail "left: $(ls "$AVD_HOME")"
[[ "$(cat "$AVD_HOME/other.ini" "$OTHER/config.ini" | cksum)" == "$OTHER_SUM" && "$(ls "$OTHER")" == config.ini ]] ||
  fail "the other AVD changed"
[[ "$(AVD list)" == "no apksim AVDs in $AVD_HOME"* ]] || fail "list after uninstall: $(AVD list)"
echo "avd: ok"
