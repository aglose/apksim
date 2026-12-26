#!/bin/bash
# Live Linux TUN VpnService end-to-end check inside a container started with --cap-add=NET_ADMIN --device /dev/net/tun.
# Verifies:
#   1. VpnService.Builder real framework validation (host bits rejected on addRoute) and establish() on Linux TUN.
#   2. Real packet flow through tun0 -> Java ToyVpn FileInputStream/FileOutputStream loop -> protect(DatagramSocket)
#      upstream relay on eth0 -> tun0 -> client UDP socket.
#   3. Refusal when a second apksim instance tries to establish() while tun0 / policy rules already exist, without
#      disturbing the active tunnel or /etc/resolv.conf.
#   4. Process restart (kill-restore via Standby.relaunch) runs Standby.onHalt cleanup: rules, table 200, tun0, and
#      /etc/resolv.conf are restored before the new instance starts, and a fresh establish() works afterward.
#   5. Normal quit (Standby.halt) restores rules, table 200, tun0, and /etc/resolv.conf cleanly.
#   6. addDisallowedApplication(ownPackage) installs the uidrange bypass rule (pref 105) so own sockets bypass tun0,
#      and cleans it up on quit.
#   7. Default non-blocking (setBlocking(false)) descriptor throws EAGAIN on OpenJDK FileInputStream.read as documented.
#
# Usage (inside container): /checks/vpn-live-check.sh /work/vpn-fixture.apk [apksim]
set -euo pipefail

APK="${1:?usage: vpn-live-check.sh APK [APKSIM]}"
APKSIM="${2:-apksim}"
PORT=7480
PORT2=7481
ECHO_PORT=15353
WORK="$(mktemp -d /tmp/apksim-vpn-live.XXXXXX)"
LOG1="$WORK/apksim1.log"
LOG2="$WORK/apksim2.log"
LOG3="$WORK/apksim3.log"
LOG4="$WORK/apksim4.log"
ORIG_RESOLV="$WORK/resolv.orig"
cp /etc/resolv.conf "$ORIG_RESOLV"

PIDS=()
cleanup() {
  for p in "${PIDS[@]}"; do
    kill "$p" 2>/dev/null || true
  done
  rm -rf "$WORK"
}
trap cleanup EXIT

fail() {
  echo "vpn-live-check: FAIL: $1" >&2
  for f in "$LOG1" "$LOG2" "$LOG3" "$LOG4"; do
    if [[ -s "$f" ]]; then
      echo "--- tail $f ---" >&2
      tail -25 "$f" >&2
    fi
  done
  echo "--- ip -4 rule ---" >&2
  ip -4 rule show >&2 || true
  echo "--- ip -4 route table 200 ---" >&2
  ip -4 route show table 200 >&2 || true
  echo "--- /etc/resolv.conf ---" >&2
  cat /etc/resolv.conf >&2 || true
  exit 1
}

ctl() {
  local port="$1" cmd="$2"
  python3 - "$port" "$cmd" <<'PY'
import socket, sys
try:
    with socket.create_connection(("127.0.0.1", int(sys.argv[1])), timeout=5) as s:
        s.sendall((sys.argv[2] + "\n").encode())
        print(s.makefile().readline().strip())
except OSError:
    sys.exit(1)
PY
}

wait_ctl() {
  local port="$1" secs="${2:-25}" i
  for ((i = 0; i < secs * 10; i++)); do
    if [[ "$(ctl "$port" ping 2>/dev/null || true)" == "pong" ]]; then
      return 0
    fi
    sleep 0.1
  done
  return 1
}

wait_log() {
  local file="$1" pat="$2" secs="${3:-15}" i
  for ((i = 0; i < secs * 10; i++)); do
    grep -q "$pat" "$file" 2>/dev/null && return 0
    sleep 0.1
  done
  return 1
}

wait_pid_exit() {
  local pid="$1" secs="${2:-15}" i
  for ((i = 0; i < secs * 10; i++)); do
    kill -0 "$pid" 2>/dev/null || { wait "$pid" 2>/dev/null || true; return 0; }
    sleep 0.1
  done
  return 1
}

assert_clean_netns() {
  local label="$1"
  if compgen -G "/sys/class/net/*/tun_flags" >/dev/null 2>&1; then
    fail "$label: TUN interface still exists: $(ls /sys/class/net/*/tun_flags)"
  fi
  local rules
  rules="$(ip -4 rule show)"
  if grep -Eq '^(100|105|110|120|200):' <<<"$rules"; then
    fail "$label: VPN policy rules still present: $rules"
  fi
  local t200
  t200="$(ip -4 route show table 200 2>&1 || true)"
  if [[ -n "$t200" && "$t200" != *"FIB table does not exist"* ]]; then
    fail "$label: table 200 not empty: $t200"
  fi
  if ! cmp -s "$ORIG_RESOLV" /etc/resolv.conf; then
    fail "$label: /etc/resolv.conf not restored (expected '$(cat "$ORIG_RESOLV")', got '$(cat /etc/resolv.conf)')"
  fi
  echo "ok   clean netns verified ($label)"
}

udp_exchange() {
  local host="$1" port="$2" msg="$3"
  python3 - "$host" "$port" "$msg" <<'PY'
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(4.0)
s.sendto(sys.argv[3].encode(), (sys.argv[1], int(sys.argv[2])))
data, _ = s.recvfrom(2048)
print(data.decode())
PY
}

# Precondition check: container starts with a clean network namespace.
assert_clean_netns "initial"

# Find the container's eth0 IPv4 address for the upstream UDP echo server.
ETH0_IP="$(ip -4 -o addr show dev eth0 | awk '{print $4}' | cut -d/ -f1 | head -n 1)"
[[ -n "$ETH0_IP" ]] || fail "could not determine eth0 IPv4 address"

python3 - "$ETH0_IP" "$ECHO_PORT" <<'PY' &
import socket, sys
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.bind((sys.argv[1], int(sys.argv[2])))
while True:
    data, addr = s.recvfrom(2048)
    s.sendto(b"UPSTREAM:" + data, addr)
PY
ECHO_PID=$!
PIDS+=("$ECHO_PID")
sleep 0.2

# 1. Start apksim with vpn-fixture.apk and establish VPN.
"$APKSIM" --headless --control "$PORT" "$APK" >"$LOG1" 2>&1 &
PID1=$!
PIDS+=("$PID1")
wait_ctl "$PORT" 30 || fail "apksim1 control port $PORT did not become ready"

ctl "$PORT" "open vpnfixture://start?upstream=${ETH0_IP}:${ECHO_PORT}" >/dev/null || fail "open start failed"
wait_log "$LOG1" '\[vpn-fixture\] established fd=' 15 || fail "VPN did not establish"
grep -q '\[vpn-fixture\] hostbits-rejected=true' "$LOG1" || fail "real Builder.addRoute did not reject host bits"
echo "ok   real VpnService.Builder rejected host bits and established tun0"

# Verify kernel TUN, rules, route table, policy routing, and /etc/resolv.conf.
[[ -e /sys/class/net/tun0/tun_flags ]] || fail "tun0 not found in /sys/class/net"
ip -4 rule show | grep -q '^100:.*fwmark 0x20000 lookup main' || fail "missing pref 100 fwmark rule"
ip -4 rule show | grep -q '^110:.*to 127\.0\.0\.0/8 lookup main' || fail "missing pref 110 loopback rule"
ip -4 rule show | grep -q '^120:.*lookup main suppress_prefixlength 0' || fail "missing pref 120 suppress_prefixlength rule"
ip -4 rule show | grep -q '^200:.*lookup 200' || fail "missing pref 200 table 200 rule"
ip -4 route show table 200 | grep -q 'default dev tun0' || fail "missing default route in table 200"
ip -4 route get 198.51.100.1 | grep -q 'dev tun0' || fail "unmarked traffic to 198.51.100.1 did not route to tun0"
ip -4 route get 198.51.100.1 mark 0x20000 | grep -q 'dev eth0' || fail "fwmark traffic did not bypass tun0 via eth0"
grep -qx 'nameserver 10.200.0.2' /etc/resolv.conf || fail "/etc/resolv.conf did not switch to VPN DNS"
echo "ok   kernel TUN, policy routing, fwmark bypass, and resolv.conf verified"

# 2. Pass real UDP traffic through tun0 -> Java ToyVpn loop -> protect(DatagramSocket) -> eth0 echo server -> tun0.
REPLY1="$(udp_exchange 198.51.100.1 5353 "hello-vpn-1")" || fail "UDP exchange 1 failed"
[[ "$REPLY1" == "UPSTREAM:hello-vpn-1" ]] || fail "unexpected UDP reply 1: $REPLY1"
echo "ok   live UDP packet traversed tun0 and protected upstream socket ($REPLY1)"

# 3. Conflict refusal: a second apksim instance in the same netns must refuse establish() without disturbing instance 1.
"$APKSIM" --headless --control "$PORT2" "$APK" >"$LOG2" 2>&1 &
PID2=$!
PIDS+=("$PID2")
wait_ctl "$PORT2" 30 || fail "apksim2 control port $PORT2 did not become ready"
ctl "$PORT2" "open vpnfixture://start?upstream=${ETH0_IP}:${ECHO_PORT}" >/dev/null || fail "open start on apksim2 failed"
wait_log "$LOG2" '\[apksim\] vpn establish refused' 15 || fail "apksim2 did not refuse foreign tunnel/rules"
wait_log "$LOG2" '\[vpn-fixture\] establish returned null' 10 || fail "apksim2 establish did not return null"
ctl "$PORT2" quit >/dev/null || true
wait_pid_exit "$PID2" 15 || fail "apksim2 did not exit after quit"
# Instance 1's tunnel and resolv.conf must still work untouched.
grep -qx 'nameserver 10.200.0.2' /etc/resolv.conf || fail "apksim2 disturbed /etc/resolv.conf"
REPLY_STILL="$(udp_exchange 198.51.100.1 5353 "still-alive")" || fail "instance 1 tunnel broke after apksim2 refusal"
[[ "$REPLY_STILL" == "UPSTREAM:still-alive" ]] || fail "unexpected reply after conflict refusal: $REPLY_STILL"
echo "ok   second apksim instance refused without disturbing active tunnel"

# 4. Process restart (kill-restore -> Standby.relaunch): Standby.onHalt must clean up tun0, rules, and /etc/resolv.conf
#    before the new JVM launches, and re-establishing afterward must still work.
TASK_ID="0123456789abcdef0123456789abcdef"
ctl "$PORT" "kill-restore $TASK_ID" >/dev/null 2>&1 || true
# Wait briefly for old JVM to halt and new JVM to rebind the control port.
sleep 0.5
wait_ctl "$PORT" 30 || fail "apksim1 did not come back on $PORT after kill-restore"
assert_clean_netns "after kill-restore restart"

# Re-establish after restart and verify traffic + DNS work again.
ctl "$PORT" "open vpnfixture://start?upstream=${ETH0_IP}:${ECHO_PORT}" >/dev/null || fail "re-establish after restart failed"
wait_log "$LOG1" '\[apksim\] vpn established tun0' 15 || fail "re-establish did not log after restart"
sleep 0.3
grep -qx 'nameserver 10.200.0.2' /etc/resolv.conf || fail "/etc/resolv.conf not set on post-restart establish"
REPLY2="$(udp_exchange 198.51.100.1 5353 "hello-after-restart")" || fail "UDP exchange after restart failed"
[[ "$REPLY2" == "UPSTREAM:hello-after-restart" ]] || fail "unexpected post-restart reply: $REPLY2"
echo "ok   re-established and passed traffic after restart ($REPLY2)"

# 5. Normal quit (Standby.halt): must clean up tun0, rules, table 200, and restore original /etc/resolv.conf.
ctl "$PORT" quit >/dev/null || fail "quit failed"
wait_pid_exit "$PID1" 15 || fail "apksim1 did not exit after quit"
assert_clean_netns "after quit"

# 6. addDisallowedApplication(ownPackage): pref 105 uidrange rule keeps own kernel UID out of tun0 while other UIDs
#    route in, so the engine can forward upstream traffic without calling protect().
"$APKSIM" --headless --control "$PORT" "$APK" >"$LOG3" 2>&1 &
PID3=$!
PIDS+=("$PID3")
wait_ctl "$PORT" 30 || fail "apksim3 control port did not become ready"
ctl "$PORT" "open vpnfixture://start?excludeSelf=1&upstream=${ETH0_IP}:${ECHO_PORT}" >/dev/null || fail "excludeSelf start failed"
wait_log "$LOG3" '\[vpn-fixture\] established fd=.*excludeSelf=true' 15 || fail "excludeSelf VPN did not establish"
MY_UID="$(id -u)"
ip -4 rule show | grep -q "^105:.*uidrange ${MY_UID}-${MY_UID} lookup main" || fail "missing pref 105 uidrange rule for real kernel uid $MY_UID"
ip -4 route get 198.51.100.1 uid "$MY_UID" | grep -q 'dev eth0' || fail "excluded own UID ($MY_UID) still routed to tun0"
ip -4 route get 198.51.100.1 uid 65534 | grep -q 'dev tun0' || fail "other UID (65534) did not route to tun0"
# Send UDP as uid 65534 (enters tun0) -> relayed by FixtureVpnService (uid 0, unprotected!) -> eth0 echo server -> tun0.
if [[ "$MY_UID" == "0" ]]; then
  REPLY_EXCL="$(python3 - 198.51.100.1 5353 "hello-exclude-self" <<'PY'
import os, socket, sys
os.setuid(65534)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.settimeout(4.0)
s.sendto(sys.argv[3].encode(), (sys.argv[1], int(sys.argv[2])))
data, _ = s.recvfrom(2048)
print(data.decode())
PY
)" || fail "UDP exchange under excludeSelf (as uid 65534) failed"
  [[ "$REPLY_EXCL" == "UPSTREAM:hello-exclude-self" ]] || fail "unexpected excludeSelf reply: $REPLY_EXCL"
fi
ctl "$PORT" quit >/dev/null || fail "apksim3 quit failed"
wait_pid_exit "$PID3" 15 || fail "apksim3 did not exit after quit"
assert_clean_netns "after excludeSelf quit"
echo "ok   addDisallowedApplication(ownPackage) uidrange bypass (real uid=$MY_UID) + unprotected upstream relay + cleanup verified"

# 7. Default non-blocking descriptor (setBlocking(false)): verify OpenJDK FileInputStream.read throws EAGAIN as documented.
"$APKSIM" --headless --control "$PORT" "$APK" >"$LOG4" 2>&1 &
PID4=$!
PIDS+=("$PID4")
wait_ctl "$PORT" 30 || fail "apksim4 control port did not become ready"
ctl "$PORT" "open vpnfixture://start?blocking=0" >/dev/null || fail "non-blocking start failed"
wait_log "$LOG4" '\[vpn-fixture\] loop-io-error=Resource temporarily unavailable' 15 || fail "expected EAGAIN on non-blocking FileInputStream.read"
ctl "$PORT" quit >/dev/null || fail "apksim4 quit failed"
wait_pid_exit "$PID4" 15 || fail "apksim4 did not exit after quit"
assert_clean_netns "after non-blocking quit"
echo "ok   non-blocking FileInputStream EAGAIN behavior confirmed and cleaned up"

echo "vpn-live-check: all checks pass"
