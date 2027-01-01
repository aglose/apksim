#!/bin/bash
# What scripts/check-device-proxy.sh does with the stand-in device's watchdogs (issue 1177), about 10 s: it ends no other
# run's (a stand-in for one outlives two runs), it says so when its own was ended from outside, and none is left once it
# is interrupted. Needs work/apksim.jar (scripts/build.sh). Exits 1 on any failure.
set -euo pipefail
set -m  # each run a process group of its own, to end as a whole below
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
T="$(mktemp -d)"
OTHER="" A="" B=""
trap 'for p in $OTHER $A $B; do kill -- "-$p" 2>/dev/null || true; done; rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; }
watchdog() { pgrep -f "apksim-proxy-watch[-]$1\$" >/dev/null; }

# The check without its first part (the proxy itself), which has no watchdog.
mkdir -p "$T/jdk/bin"
cp "$JDK/release" "$T/jdk/release"
ln -s "$JDK/bin/javac" "$T/jdk/bin/javac"
cat > "$T/jdk/bin/java" <<STUB
#!/bin/bash
case "\$*" in *DeviceProxyCheck*) exit 0 ;; esac
echo "\$STANDIN_ADB_STATE" > "$T/state-\$PPID"  # the stand-in device's folder of the run that starts this
exec "$JDK/bin/java" "\$@"
STUB
chmod +x "$T/jdk/bin/java"

# Another run's watchdog, on a port of its own.
bash -c 'while sleep 1; do :; done' apksim-proxy-watch-1 > /dev/null 2>&1 & OTHER=$!; disown
APKSIM_JDK="$T/jdk" "$ROOT/scripts/check-device-proxy.sh" > "$T/a" 2>&1 & A=$!
APKSIM_JDK="$T/jdk" "$ROOT/scripts/check-device-proxy.sh" > "$T/b" 2>&1 & B=$!

# port FILE: the port of that run's last watchdog, once it waits for it to put the setting back.
port() {
  local p=""
  for _ in $(seq 1 300); do
    p="$(sed -n 's/^ok .*the watchdog again, for port \([0-9]*\)$/\1/p' "$1")"
    [[ -z "$p" ]] || break
    sleep 0.1
  done
  echo "${p:-none}"
}
PA="$(port "$T/a")"
if [[ "$PA" != none ]] && watchdog "$PA"; then pkill -f "apksim-proxy-watch[-]$PA\$"; else bad "the first run has no watchdog: $(tail -3 "$T/a")"; fi
PB="$(port "$T/b")"
STATE_B="$(cat "$T/state-$B" 2>/dev/null || true)"
if [[ -z "$STATE_B" || ! -L "${STATE_B%/*}/bin/adb" ]]; then bad "the second run's folder is not known: '$STATE_B'"; fi
# (Its JVM ended, which ends the script; its watchdog is only ended by itself.)
if [[ "$PB" != none ]] && watchdog "$PB"; then pkill -P "$B"; else bad "the second run has no watchdog: $(tail -3 "$T/b")"; fi

t0=$SECONDS rc=0
wait "$A" || rc=$?
A=""
if [[ $rc -eq 1 && $((SECONDS - t0)) -lt 10 ]] && grep -q "^FAIL .*watchdog ended without putting the setting back" "$T/a"; then ok "its watchdog ended from outside: it says so"
else bad "its watchdog ended from outside: exit $rc after $((SECONDS - t0)) s, $(grep '^FAIL' "$T/a" || echo 'nothing said')"; fi
rc=0; wait "$B" 2>/dev/null || rc=$?
B=""
if [[ $rc -ne 0 ]] && ! grep -q "by itself" "$T/b"; then ok "the second run was interrupted"; else bad "the second run was not interrupted: exit $rc"; fi
# With the folder there it would put the setting back after three misses and end too, 9 s later: only this tells.
if [[ ! -e "${STATE_B%/*}/bin/adb" ]]; then ok "interrupted: its folder is gone"; else bad "interrupted: its folder is still there"; fi
for _ in $(seq 1 100); do watchdog "$PB" || break; sleep 0.1; done
if ! watchdog "$PB"; then ok "interrupted: its watchdog is gone"; else bad "interrupted: its watchdog still runs after 10 s"; fi
if kill -0 "$OTHER" 2>/dev/null; then ok "another run's watchdog still runs"; else bad "another run's watchdog was ended"; fi
exit $fails
