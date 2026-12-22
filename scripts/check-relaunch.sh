#!/bin/bash
# scripts/relaunch.sh against a stub apksim (issue 1175): no JVM, no APK, a few seconds. The stub prints its arguments,
# listens on the control port, prints a first-frame line and quits on `quit`, so the script runs as it does for real.
# Checks: options after PORT APK [LOG] reach apksim before the APK, with and without LOG; an argument starting with `-`
# is never the log; an empty LOG means the default log; no options keep `--window-x 900`; a second run replaces the
# instance on the port; a free port starts at once; usage errors exit 2; an apksim that exits before its first frame
# (a mistyped option) fails at once with its last line, not after 60 s.
#   scripts/check-relaunch.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
T="$(mktemp -d)"
PORT="$(python3 -c 'import socket; s=socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
cleanup() {
  APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
  rm -rf "$T"
}
trap cleanup EXIT
mkdir -p "$T/scripts"
cp "$ROOT/scripts/relaunch.sh" "$ROOT/scripts/drive.py" "$T/scripts/"
cat > "$T/apksim" <<'EOF'
#!/bin/bash
echo "started with: $*"
port=""
for a in "$@"; do [[ "$a" == --headles ]] && { echo "unknown option: --headles"; exit 2; }; done
while [ $# -gt 0 ]; do [ "$1" = --control ] && port="$2"; shift; done
exec python3 -c '
import socket, sys
s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", int(sys.argv[1]))); s.listen()
print("[apksim] first-frame 1 ms", flush=True)
while True:
    c, _ = s.accept(); f = c.makefile("rw")
    for line in f:
        if line.strip() == "quit": f.write("ok\n"); f.flush(); sys.exit(0)
' "$port"
EOF
chmod +x "$T/apksim"
cd "$T"

fails=0
check() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3', got '$2'"; fails=1; fi; }
started() { grep -m1 "started with:" "$1" 2>/dev/null | sed 's/^started with: //'; }
# Runs relaunch.sh, sets RC, OUT (stdout and stderr) and SECS (whole seconds it took).
run() {
  local a=$SECONDS
  RC=0
  OUT="$(scripts/relaunch.sh "$@" 2>&1)" || RC=$?
  SECS=$((SECONDS - a))
}

run "$PORT" app.apk run.log --headless
check "PORT APK LOG --headless: exit" "$RC" 0
check "PORT APK LOG --headless: options before the APK" "$(started run.log)" "--control $PORT --headless app.apk"
check "a free port starts at once" "$((SECS < 5))" 1

run "$PORT" app.apk --headless
check "PORT APK --headless: exit" "$RC" 0
check "PORT APK --headless: options before the APK" "$(started "work/run-$PORT.log")" "--control $PORT --headless app.apk"
check "an option is never taken for the log" "$([[ -e ./--headless ]] && echo yes || echo no)" no

rm -f "work/run-$PORT.log"
run "$PORT" app.apk ""
check "an empty LOG: exit" "$RC" 0
check "an empty LOG means the default log" "$(started "work/run-$PORT.log")" "--control $PORT --window-x 900 app.apk"

run "$PORT" app.apk run2.log --headless --gles on
check "several options, in order" "$(started run2.log)" "--control $PORT --headless --gles on app.apk"
check "a second run replaced the instance on the port" "$RC" 0

APKSIM_DRIVE_TRIES=1 python3 "$ROOT/scripts/drive.py" "$PORT" quit >/dev/null 2>&1 || true
for _ in $(seq 1 20); do nc -z 127.0.0.1 "$PORT" 2>/dev/null || break; sleep 0.1; done

for args in "" "$PORT" "abc app.apk" "$PORT --headless"; do
  # shellcheck disable=SC2086  # each case is a word list
  run $args
  check "usage error ($args): exit" "$RC" 2
done

run "$PORT" app.apk bad.log --headles
check "apksim exiting before its first frame: exit" "$RC" 1
check "and fails at once" "$((SECS < 5))" 1
check "with its last line" "$([[ "$OUT" == *"exited (status 2) before its first frame: unknown option: --headles"* ]] && echo yes || echo "$OUT")" yes

[[ "$fails" == 0 ]] && echo "PASS" || { echo "FAIL"; exit 1; }
