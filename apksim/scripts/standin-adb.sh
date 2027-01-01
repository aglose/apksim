#!/bin/bash
# A stand-in for `adb` with one device, for checks that have none (scripts/check-device-proxy.sh, issue 707). It keeps
# the "device" in the folder STANDIN_ADB_STATE: its settings (one file each), its reverse and forward lists, and
# `unplugged` (while that file exists the device is gone, as after a pulled cable). `adb shell LINE` runs LINE with
# this machine's bash, with the device's own commands first on its PATH (links to this script in STATE/bin, told apart
# by the name they are run as, so a `sh -c` or `nohup` the line starts finds them too), so the shell lines apksim sends
# are run as they are written:
#   settings get|put|delete global KEY [VALUE]   (fails while STATE/settings-down exists, as right after a boot) and, as Android's ConnectivityService does, a put of http_proxy
#     sets the proxy in force (global_http_proxy_host), a delete does not change it
#   cmd package list packages -U PKG             uid 10123
#   run-as PKG ls DIR                            the files of STATE/cacerts (the user's installed CAs)
#   cat /proc/net/tcp /proc/net/tcp6             STATE/proc-net-tcp, as written by the check
# nc, pkill, sleep and nohup are this Mac's. The device's loopback is this Mac's, so `adb reverse tcp:P tcp:P` needs
# nothing done, and `adb forward tcp:0 tcp:P` answers P.
STATE="${STANDIN_ADB_STATE:?STANDIN_ADB_STATE is not set}"
SERIAL="STANDIN0707"
mkdir -p "$STATE"
# The device's own commands, run from `adb shell` lines through the links in STATE/bin.
case "$(basename "$0")" in
  settings)
    [ -e "$STATE/settings-down" ] && { echo "cmd: Can't find service: settings"; exit 20; }
    f="$STATE/setting-$3"
    case "$1" in
      get) if [ -e "$f" ]; then /bin/cat "$f"; else echo null; fi ;;
      put)
        printf "%s\n" "$4" > "$f"
        if [ "$3" = http_proxy ] && [ -n "$4" ]; then printf "%s\n" "${4%%:*}" > "$STATE/setting-global_http_proxy_host"; fi ;;
      delete) /bin/rm -f "$f"; echo "Deleted 1 rows" ;;
    esac
    exit 0 ;;
  cmd)
    if [ "$1 $2 $3 $4" = "package list packages -U" ]; then echo "package:$5 uid:10123"; fi
    exit 0 ;;
  run-as)
    shift
    if [ "$1" = ls ]; then ls "$STATE/cacerts" 2>/dev/null || echo "ls: $2: No such file or directory"; fi
    exit 0 ;;
  cat)
    if [ "$1" = /proc/net/tcp ]; then /bin/cat "$STATE/proc-net-tcp" 2>/dev/null; exit 0; fi
    exec /bin/cat "$@" ;;
  rm)
    case "$2" in /sdcard/*) exec /bin/rm -f "$STATE/files/$(basename "$2")" ;; esac
    exec /bin/rm "$@" ;;
esac
if [ "$1" = "-s" ]; then
  [ "$2" = "$SERIAL" ] || { echo "adb: device '$2' not found" >&2; exit 1; }
  shift 2
fi
gone() {
  [ -e "$STATE/unplugged" ] || return 1
  echo "adb: device '$SERIAL' not found" >&2
  exit 1
}
case "$1" in
  devices)
    echo "List of devices attached"
    [ -e "$STATE/unplugged" ] || echo "$SERIAL device usb:1-1 product:standin model:Standin_Phone transport_id:1"
    ;;
  get-state)
    gone
    echo device
    ;;
  reverse)
    gone
    if [ "$2" = "--remove" ]; then rm -f "$STATE/reverse-${3#tcp:}"; else : > "$STATE/reverse-${2#tcp:}"; fi
    ;;
  forward)
    gone
    if [ "$2" = "--remove" ]; then rm -f "$STATE/forward-${3#tcp:}"; else : > "$STATE/forward-${3#tcp:}"; echo "${3#tcp:}"; fi
    ;;
  push)
    gone
    mkdir -p "$STATE/files"
    cp "$2" "$STATE/files/$(basename "$3")"
    ;;
  shell)
    gone
    shift
    SELF="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
    [ -L "$0" ] && SELF="$(readlink "$0")"
    if [ ! -e "$STATE/bin/settings" ]; then
      mkdir -p "$STATE/bin"
      for t in settings cmd run-as cat rm; do ln -sf "$SELF" "$STATE/bin/$t"; done
    fi
    export STANDIN_ADB_STATE="$STATE" PATH="$STATE/bin:$PATH"
    exec /bin/bash -c "$*"
    ;;
  *)
    echo "standin adb: $*" >&2
    exit 1
    ;;
esac
