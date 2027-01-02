#!/bin/bash
# What a data slot keeps of the device across launches (SlotDevice.java, issues 82 and 84), against the test app's
# apksim://slot: a first --fresh launch with --setting sees the seeded Settings value and nothing else from
# Application.onCreate on, writes a Settings.Global value and a /sdcard file; the next launch of the slot sees both
# (and the seed) in onCreate, but not a seeded font_scale (fontscale's, applied at its launch only); a --fresh launch
# sees none of them. A --setting of a live key (DeviceSettings.LIVE) holds after the app restarts its process; and
# apksim://uimode: a dark TV is one from onCreate on. Typed values (Global putInt, Secure putLong, System putFloat) read back with the typed getters
# after the relaunch, and, with adb on PATH, `adb shell settings get` shows them as text. Uses its own data slots
# (--data-slots slotcheck), never the app's default one.
#   scripts/slot-check.sh APK OUT [IMAGE]
# Without IMAGE: ./apksim on this Mac (warm launches when a standby is ready). With IMAGE: the Linux image, a container
# per launch, with the app data folder on a volume in OUT, as containers sharing a cache volume have it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APK="$1" OUT="$(mkdir -p "$2" && cd "$2" && pwd)" IMAGE="${3:-}"
[[ -n "$IMAGE" ]] && PLATFORM="linux/$(docker image inspect -f '{{.Architecture}}' "$IMAGE")"
PORT="${SLOTCHECK_PORT:-7480}" NAME="apksim-slotcheck-$$"
ADB_PORT=$((PORT + 1)) ADB="${ADB:-adb}"
ADB_ARGS=() ADB_PUBLISH=()
if command -v "$ADB" >/dev/null; then ADB_ARGS=(--adb "$ADB_PORT"); ADB_PUBLISH=(-p "127.0.0.1:$ADB_PORT:$ADB_PORT"); fi
cp "$APK" "$OUT/app.apk"
mkdir -p "$OUT/data"
DATA="${APKSIM_HOME:-$ROOT/work}/cache/data"
[[ -z "$IMAGE" ]] || DATA="$OUT/data"
SENTINEL="apksim-fileops/keep-$$.txt"
# Read the seed from the slot itself, even when adb isn't installed. The screen must leave it alone.
check_sentinel() {
  printf untouched | cmp - "$DATA"/dev.apksim.composeapp/slotcheck-*.device/sdcard/"$SENTINEL" || {
    echo "FAILED: /sdcard/$SENTINEL missing or changed $1" >&2; exit 1
  }
}
# Check the periodic save before quit gets a chance to flush. An empty expectation means absent.
saved_setting() {
  local file key="$1" expected="$2" end=$((SECONDS + 5))
  for file in "$DATA"/dev.apksim.composeapp/slotcheck-*.device/settings.properties; do
    while ((SECONDS < end)); do
      if [[ -f "$file" && "$(grep "^$key=" "$file" || true)" == "$expected" ]]; then return; fi
      sleep 0.1
    done
  done
  echo "FAILED: periodic save of $key (wanted '$expected')" >&2
  exit 1
}
drive() { python3 "$ROOT/scripts/drive.py" "$PORT" "$@"; }
LAUNCHED=""
cleanup() {
  if [[ -n "$IMAGE" ]]; then docker rm -f "$NAME" >/dev/null 2>&1 || true; fi
  if [[ -n "$LAUNCHED" ]]; then drive quit >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT

# The text of the first node whose text starts with $1 (from `nodes`), once there is one (10 s at most): a screen just
# opened or recreated is drawn frames later, and how long that takes depends on the runner.
text() {
  local got="" until=$((SECONDS + 10))
  while got="$(text_now "$1")"; [[ -z "$got" ]] && (( SECONDS < until )); do sleep 0.2; done
  echo "$got"
}
text_now() {
  drive nodes | python3 -c '
import re, sys
for m in re.finditer(r"\[(\d+),(\d+),(\d+),(\d+)\] text=\"((?:[^\"\\]|\\.)*)\"", sys.stdin.read()):
    if m.group(5).startswith(sys.argv[1]):
        print(m.group(5)); break' "$1"
}
# Taps the node whose text is $1, once there is one (10 s at most, as above).
tap_text() {
  local xy="" until=$((SECONDS + 10))
  while xy="$(centre "$1")"; [[ -z "$xy" ]] && (( SECONDS < until )); do sleep 0.2; done
  [[ -n "$xy" ]] || { echo "no \"$1\" on screen" >&2; exit 1; }
  drive "tap $xy" >/dev/null
}
centre() {
  drive nodes | python3 -c '
import re, sys
for m in re.finditer(r"\[(\d+),(\d+),(\d+),(\d+)\] text=\"((?:[^\"\\]|\\.)*)\"", sys.stdin.read()):
    if m.group(5) == sys.argv[1]:
        x1, y1, x2, y2 = map(int, m.groups()[:4]); print((x1 + x2) // 2, (y1 + y2) // 2); break' "$1"
}
expect() {  # expect WHAT ACTUAL PATTERN
  if [[ "$2" =~ $3 ]]; then echo "ok: $1: $2"; else echo "FAILED: $1: got \"$2\", wanted /$3/" >&2; exit 1; fi
}
# expect_after BUTTON WHAT PREFIX PATTERN: taps BUTTON once, then reads the text starting with PREFIX until it matches (10 s
# at most). The app draws a tap's result frames later: 11-28 ms on a Mac, longer on a busy runner.
expect_after() {
  local got="" until=$((SECONDS + 10))
  tap_text "$1"
  while got="$(text "$3")"; [[ ! "$got" =~ $4 ]] && (( SECONDS < until )); do sleep 0.2; done
  expect "$2" "$got" "$4"
}

# start LOG APKSIM_ARGS...: the app on its slot, then the slot screen.
start() {
  local log="$1"; shift
  if APKSIM_DRIVE_TRIES=1 drive ping 2>/dev/null | grep -q pong; then
    echo "port $PORT already has an apksim instance on it; set SLOTCHECK_PORT to a free one" >&2
    exit 1
  fi
  if [[ -z "$IMAGE" ]]; then
    (cd "$OUT" && env APKSIM_DEVICE_PATHS="${DEVICE_PATHS:-1}" "$ROOT/apksim" --headless --control "$PORT" ${ADB_ARGS[@]+"${ADB_ARGS[@]}"} --data-slots slotcheck "$@" app.apk \
      > "$OUT/$log" 2>&1 &)
  else
    docker rm -f "$NAME" >/dev/null 2>&1 || true
    docker run -d --name "$NAME" --platform "$PLATFORM" -p "127.0.0.1:$PORT:$PORT" ${ADB_PUBLISH[@]+"${ADB_PUBLISH[@]}"} \
      -e APKSIM_DEVICE_PATHS="${DEVICE_PATHS:-1}" -v "$OUT:/work" -v "$OUT/data:/opt/apksim/work/cache/data" "$IMAGE" \
      --control "$PORT" --control-bind 0.0.0.0 ${ADB_ARGS[@]+"${ADB_ARGS[@]}"} --data-slots slotcheck "$@" app.apk >/dev/null
  fi
  LAUNCHED=1
  for _ in $(seq 1 480); do APKSIM_DRIVE_TRIES=1 drive ping 2>/dev/null | grep -q pong && break; sleep 0.25; done
  APKSIM_DRIVE_TRIES=1 drive ping | grep -q pong || { echo "the app never answered on the control channel" >&2; tail -20 "$OUT/$log" >&2; exit 1; }
  drive 'wait 1500' 'open apksim://slot' 'wait 2000' >/dev/null
}
stop() {
  drive quit >/dev/null 2>&1 || true
  LAUNCHED=""
  if [[ -n "$IMAGE" ]]; then docker wait "$NAME" >/dev/null 2>&1 || true; docker logs "$NAME" > "$OUT/container-$1.log" 2>&1 || true; docker rm -f "$NAME" >/dev/null 2>&1 || true
  else for _ in $(seq 1 40); do APKSIM_DRIVE_TRIES=1 drive ping >/dev/null 2>&1 || break; sleep 0.25; done; fi
}

pkg_time() {
  local field="$1"
  "$ADB" connect "localhost:$ADB_PORT" >/dev/null
  local val="$("$ADB" -s "localhost:$ADB_PORT" shell dumpsys package dev.apksim.composeapp | sed -n "s/.*${field}=//p" | head -1 | tr -d '\r')"
  "$ADB" disconnect "localhost:$ADB_PORT" >/dev/null 2>&1 || true
  echo "$val"
}

echo "== a fresh slot, seeded"
start fresh.log --fresh --sdcard-file "$SENTINEL=text:untouched" --setting global:apksim_slot_seed=seeded --setting system:font_scale=1.15 \
  --setting system:font_scale=1.3
expect "onCreate saw" "$(text 'at app start:')" '^at app start: setting=null seed=seeded sdcard=missing$'
expect "attachBaseContext saw fresh slot and identity" "$(text 'at attach:')" '^at attach: id=set saved=missing updated=no createFile=ok$'
fresh_install_time=""
fresh_update_time=""
if [[ ${#ADB_ARGS[@]} -gt 0 ]]; then
  fresh_install_time="$(pkg_time firstInstallTime)"
  fresh_update_time="$(pkg_time lastUpdateTime)"
fi
expect "external storage" "$(text 'storage:')" '^storage: mounted, Download inside /sdcard, app folder mounted emulated, manager false$'
# The app is told a device's path (DevicePaths, native/devicepaths.c), not the host folder of the slot that backs it.
expect "external storage path" "$(text 'paths:')" '^paths: /storage/emulated/0 /storage/emulated/0/Android/data/dev\.apksim\.composeapp/files /storage/emulated/0/Android/data/dev\.apksim\.composeapp/cache$'
expect "file calls in external storage" "$(text 'fileops:')" '^fileops: ok$'
check_sentinel "on first display"
# /proc/self/stat, which startup metrics open before the first frame (issue 1057): a Mac has none, the image's is the JVM's.
expect "/proc/self/stat at app start" "$(text 'proc:')" '^proc: own pid, started with the process$'
# Native libraries give up without these two (issue 1045); restart-check.py reads them again after a restart in place.
expect "the processors' files" "$(text 'processors:')" '^processors: 0(-[0-9]+)?, [1-9][0-9]* in cpuinfo$'
# /proc/self/fd (issue 1095): on a Mac the app's files at the paths it knows; in the image the kernel's, whose /sdcard is the slot's folder.
expect "open files" "$(text 'open files:')" "^open files: own named, sdcard $([[ -z "$IMAGE" ]] && echo named || echo other)\$"
expect "MediaStore before" "$(text 'media:')" '^media: none$'
# A seed of a key a device control owns does what the control does (fontscale; the last one given wins, also after
# Host.run's setQualifiers), and is not kept for the next launch.
expect "seeded font scale" "$(text 'font scale:')" '^font scale: 1.3$'
# "Write" sets the three texts at once, so once the first shows it the others do.
expect_after Write "written" 'now:' '^now: setting=written seed=seeded sdcard=written$'
check_sentinel "after Write redrew the screen"
expect "typed values" "$(text 'typed:')" '^typed: int=42 long=1234567890123 float=1.25 text=1.25$'
saved_setting global/apksim_slot_int global/apksim_slot_int=42
saved_setting secure/apksim_slot_long secure/apksim_slot_long=1234567890123
saved_setting system/apksim_slot_float system/apksim_slot_float=1.25
echo "ok: periodic save of all three settings namespaces"
expect "saved through MediaStore" "$(text 'media:')" '^media: apksim-slot-saved.txt=saved$'
stop fresh

echo "== the same slot again"
# Touching the APK without changing its content must keep the same content key and lastUpdateTime.
touch "$OUT/app.apk"
start again.log
expect "onCreate saw" "$(text 'at app start:')" '^at app start: setting=written seed=seeded sdcard=written$'
expect "attachBaseContext saw persisted file and same identity" "$(text 'at attach:')" '^at attach: id=set saved=same updated=no createFile=ok$'
if [[ -n "$fresh_update_time" ]]; then
  again_update_time="$(pkg_time lastUpdateTime)"
  if [[ "$again_update_time" != "$fresh_update_time" ]]; then
    echo "FAILED: touching unchanged APK moved lastUpdateTime: $fresh_update_time -> $again_update_time" >&2; exit 1
  fi
  echo "ok: unchanged APK kept lastUpdateTime: $again_update_time"
fi
expect "font scale" "$(text 'font scale:')" '^font scale: 1.0$'
# MediaStore's list is the slot's, as a device's outlives the app's process.
expect "the download is still listed" "$(text 'media:')" '^media: apksim-slot-saved.txt=saved$'
# Kept as text, as Android's settings provider keeps them; the typed getters parse them again.
expect "typed values kept" "$(text 'typed:')" '^typed: int=42 long=1234567890123 float=1.25 text=1.25$'
if [[ ${#ADB_ARGS[@]} -gt 0 ]]; then
  "$ADB" connect "localhost:$ADB_PORT" >/dev/null
  shown="$("$ADB" -s "localhost:$ADB_PORT" shell settings get global apksim_slot_int) $("$ADB" -s "localhost:$ADB_PORT" shell settings get secure apksim_slot_long) $("$ADB" -s "localhost:$ADB_PORT" shell settings get system apksim_slot_float)"
  # Same key count and colliding Java String hashes: neither is enough to identify an unchanged table.
  for value in Aa BB; do
    "$ADB" -s "localhost:$ADB_PORT" shell settings put system apksim_slot_probe "$value"
    saved_setting system/apksim_slot_probe "system/apksim_slot_probe=$value"
  done
  "$ADB" -s "localhost:$ADB_PORT" shell settings delete system apksim_slot_probe >/dev/null
  saved_setting system/apksim_slot_probe ""
  echo "ok: periodic save of a replaced and deleted System value"
  # The app's download is a file adb reads, and one adb pushes is not the app's: MediaStore does not list it to it.
  "$ADB" -s "localhost:$ADB_PORT" pull /sdcard/Download/apksim-slot-saved.txt "$OUT/pulled.txt" >/dev/null
  echo pushed > "$OUT/pushed.txt"
  "$ADB" -s "localhost:$ADB_PORT" push "$OUT/pushed.txt" /sdcard/Download/apksim-slot-pushed.txt >/dev/null
  "$ADB" disconnect "localhost:$ADB_PORT" >/dev/null 2>&1 || true
  expect "adb pull of the download" "$(cat "$OUT/pulled.txt")" '^saved$'
  drive 'key BACK' 'wait 500' 'open apksim://slot' 'wait 1500' >/dev/null
  expect "a pushed file is not the app's" "$(text 'media:')" '^media: apksim-slot-saved.txt=saved$'
  expect "adb settings get" "$(tr -d '\r' <<<"$shown")" '^42 1234567890123 1.25$'
fi
stop again

# Replacing/rebuilding the APK in the same slot (changing its content key) keeps firstInstallTime and advances
# lastUpdateTime, and a subsequent launch of the same changed build keeps the exact same lastUpdateTime.
echo "== changed APK in the same slot"
sleep 2
python3 -c 'import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "a") as z:
    z.writestr("assets/apksim-slot-bump.txt", "1")' "$OUT/app.apk"
start updated.log
expect "changed APK advanced lastUpdateTime, kept firstInstallTime" "$(text 'at attach:')" '^at attach: id=set saved=same updated=yes createFile=ok$'
updated_first_time=""
updated_update_time=""
if [[ -n "$fresh_update_time" ]]; then
  updated_first_time="$(pkg_time firstInstallTime)"
  updated_update_time="$(pkg_time lastUpdateTime)"
  if [[ "$updated_first_time" != "$fresh_install_time" ]]; then
    echo "FAILED: changed APK moved firstInstallTime: $fresh_install_time -> $updated_first_time" >&2; exit 1
  fi
  if [[ "$updated_update_time" == "$fresh_update_time" ]]; then
    echo "FAILED: changed APK did not advance lastUpdateTime: $updated_update_time" >&2; exit 1
  fi
  echo "ok: changed APK advanced lastUpdateTime: $fresh_update_time -> $updated_update_time"
fi
stop updated
sleep 2
start updated-again.log
expect "subsequent launch kept updated lastUpdateTime" "$(text 'at attach:')" '^at attach: id=set saved=same updated=yes createFile=ok$'
if [[ -n "$updated_update_time" ]]; then
  kept_update_time="$(pkg_time lastUpdateTime)"
  if [[ "$kept_update_time" != "$updated_update_time" ]]; then
    echo "FAILED: subsequent launch changed lastUpdateTime: $updated_update_time -> $kept_update_time" >&2; exit 1
  fi
  echo "ok: subsequent launch kept exact lastUpdateTime: $kept_update_time"
fi
stop updated-again

# --sdcard-file (SdcardSeeds): a file in /sdcard before onCreate, over what the slot had.
echo "== --sdcard-file over the slot's file"
start seeded.log --sdcard-file apksim-slot-check.txt=text:from-option --sdcard-file seeded/a.txt=text:three
expect "onCreate saw" "$(text 'at app start:')" '^at app start: setting=written seed=seeded sdcard=from-option$'
# MediaStore keeps a file that came from outside from the app; a folder the user chose does not.
drive 'open apksim://documents' 'wait 1500' 'tap-text Pick a folder' 'wait 800' 'pick /sdcard/seeded' 'wait 800' >/dev/null
expect "a chosen folder's files are read" "$(text 'folder:')" '^folder: #1 primary:seeded has \[a.txt 5(, .*)?\], note hi$'
stop seeded

# --data-file (DataSeeds): preferences and a file in the app's own data before onCreate, written again at every launch
# of the option (over what the slot had), and kept by the slot without it.
echo "== --data-file in the app's data"
PREFS="<?xml version='1.0' encoding='utf-8'?><map><string name=\"source\">from-option</string></map>"
start data.log --data-file "shared_prefs/apksim-seed.xml=text:$PREFS" --data-file files/apksim-seed.txt=ZnJvbS1iYXNlNjQ=
expect "onCreate saw" "$(text 'own data at app start:')" '^own data at app start: pref=from-option file=from-base64$'
stop data
start data-kept.log
expect "kept without the option" "$(text 'own data at app start:')" '^own data at app start: pref=from-option file=from-base64$'
stop data-kept
start data-again.log --data-file files/apksim-seed.txt=text:replaced
expect "written over the slot's file" "$(text 'own data at app start:')" '^own data at app start: pref=from-option file=replaced$'
stop data-again
# The app changes both, leaves a .bak that SharedPreferences would restore over the seed, and restarts its own process.
start data-restart.log --data-file "shared_prefs/apksim-seed.xml=text:$PREFS" --data-file files/apksim-seed.txt=text:again \
  --setting global:zen_mode=1 --setting global:airplane_mode_on=1 --wifi-signal level:1
# What stands for the simulated state is not kept in the slot, but the launch's --setting of it holds: networks that
# are published (a signal of one's own does it at launch) do not touch it, and an app that restarts itself finds it.
live_settings() {
  [[ ${#ADB_ARGS[@]} -gt 0 ]] || return 0
  "$ADB" connect "localhost:$ADB_PORT" >/dev/null
  local k got=""
  for k in zen_mode airplane_mode_on; do got+="$("$ADB" -s "localhost:$ADB_PORT" shell settings get global $k | tr -d '\r') "; done
  "$ADB" disconnect "localhost:$ADB_PORT" >/dev/null 2>&1 || true
  expect "$1" "$got" '^1 1 $'
}
live_settings "--setting of live values"
expect_after "Change own data" "changed by the app" 'own data now:' '^own data now: pref=by-app file=by-app$'
drive 'open apksim://exit?kind=restart' >/dev/null
sleep 3
for _ in $(seq 1 240); do APKSIM_DRIVE_TRIES=1 drive ping 2>/dev/null | grep -q pong && break; sleep 0.25; done
drive 'wait 1500' 'open apksim://slot' 'wait 2000' >/dev/null
expect "written again after the app's restart" "$(text 'own data at app start:')" '^own data at app start: pref=from-option file=again$'
live_settings "and after the app's restart"
stop data-restart
if [[ -n "$IMAGE" ]]; then RESTART_LOG="$OUT/container-data-restart.log"; else RESTART_LOG="$OUT/data-restart.log"; fi
grep -q 'restart: the app started' "$RESTART_LOG" || { echo "the app did not restart" >&2; exit 1; }

# Without the mapping (APKSIM_DEVICE_PATHS=0, a cold launch): the host folder, as before, and file calls still work.
echo "== device paths off"
DEVICE_PATHS=0 start nopaths.log
expect "external storage path, host" "$(text 'paths:')" '^paths: /.*/slotcheck-[0-9]+\.device/sdcard /.*/Android/data/dev\.apksim\.composeapp/files /[^ ]*Android/data/dev\.apksim\.composeapp/cache$'
expect "file calls, host path" "$(text 'fileops:')" '^fileops: ok$'
check_sentinel "with device paths off"
# The same files under other paths: listed anew, the pushed one still not the app's.
expect "MediaStore, host path" "$(text 'media:')" '^media: apksim-slot-saved.txt=saved$'
grep -q 'device paths off' "$OUT/nopaths.log" && { echo "an asked-for APKSIM_DEVICE_PATHS=0 printed 'device paths off'" >&2; exit 1; }
stop nopaths

echo "== --fresh"
start erased.log --fresh
expect "onCreate saw" "$(text 'at app start:')" '^at app start: setting=null seed=null sdcard=missing$'
expect "MediaStore is empty again" "$(text 'media:')" '^media: none$'
expect "typed values gone" "$(text 'typed:')" '^typed: int=-1 long=-1 float=-1.0 text=null$'
expect "own data gone" "$(text 'own data at app start:')" '^own data at app start: pref=null file=missing$'
expect "attachBaseContext after --fresh" "$(text 'at attach:')" '^at attach: id=set saved=missing updated=no createFile=ok$'
if [[ -n "$fresh_install_time" ]]; then
  "$ADB" connect "localhost:$ADB_PORT" >/dev/null
  erased_install_time="$("$ADB" -s "localhost:$ADB_PORT" shell dumpsys package dev.apksim.composeapp | sed -n 's/.*firstInstallTime=//p' | head -1 | tr -d '\r')"
  "$ADB" disconnect "localhost:$ADB_PORT" >/dev/null 2>&1 || true
  if [[ "$erased_install_time" == "$fresh_install_time" ]]; then
    echo "FAILED: --fresh kept old firstInstallTime $erased_install_time" >&2; exit 1
  fi
  echo "ok: --fresh reset firstInstallTime: $fresh_install_time -> $erased_install_time"
fi
stop erased

# Application.onCreate is told the device the launch asks for (Device.configuration), and of the app's setNightMode and
# the device's own dark theme the later one counts, for the setting too.
echo "== a dark TV from onCreate on"
start tv.log --fresh --device tv --appearance dark
drive 'open apksim://uimode' 'wait 1500' >/dev/null
expect "attach density" "$(text 'density at attach:')" '^density at attach: 320$'
expect "onCreate saw" "$(text 'ui at app start:')" '^ui at app start: type=4 night=2 touch=1 navigation=2$'
drive 'appearance light' 'wait 500' >/dev/null
expect_after 'Read again' "appearance light" 'ui now:' '^ui now: type=4 night=1 .*setting=1$'
expect_after Night "the app's setNightMode" 'ui now:' '^ui now: type=4 night=2 '
drive 'appearance light' 'wait 500' >/dev/null
expect_after 'Read again' "appearance light after it" 'ui now:' '^ui now: type=4 night=1 .*setting=1$'
stop tv
echo "slot check passed"
