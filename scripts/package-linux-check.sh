#!/bin/bash
# The Linux tarball (scripts/package-linux.sh) as another project would use it: unpacked into a folder it must not write
# into, on a host without Docker, a JDK of its own or a network, it runs an APK headless while a client that shares no code with
# apksim waits for it to be ready, captures a frame and shuts it down. Then the same client on the image the tarball
# came from, whose frame must have the same size and the same pixels, with both runs' times printed.
# Usage: scripts/package-linux-check.sh TARBALL APK OUT [IMAGE]
# No network: a network namespace of its own (unshare; with sudo where users may not make one, as on Ubuntu 24.04).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TARBALL="${1:?usage: package-linux-check.sh TARBALL APK OUT [IMAGE]}" APK="$2" IMAGE="${4:-}"
OUT="$(mkdir -p "$3" && cd "$3" && pwd)"
fail() { echo "package-linux-check.sh: $*" >&2; exit 1; }
T="$(mktemp -d)"
cleanup() {
  [[ -z "$IMAGE" ]] || docker rm -f "apksim-package-check-$$" >/dev/null 2>&1 || true
  chmod -R u+w "$T" 2>/dev/null || true
  rm -rf "$T"
}
trap cleanup EXIT
cp "$ROOT/scripts/package-linux-client.py" "$T/client.py"
OFFLINE=(unshare --user --map-root-user --net)
"${OFFLINE[@]}" true 2>/dev/null || OFFLINE=(sudo unshare --net bash -c \
  'python3 -I "$0" --loopback && exec setpriv --reuid "$1" --regid "$2" --clear-groups "${@:3}"' "$T/client.py" "$(id -u)" "$(id -g)")

mkdir "$T/inst" "$T/home" "$T/tmp"
tar -xzf "$TARBALL" -C "$T/inst"
INST="$(echo "$T"/inst/apksim-*)"
[[ -x "$INST/apksim" ]] || fail "no launcher in $TARBALL"
chmod -R a-w "$INST"
APP="$T/Grüße.apk"  # Java opens a name that is not ASCII only where the locale has it, and a bare host's is C
cp "$APK" "$APP"

# Only what a bare host has. JAVA_HOME names no JDK: the tarball's own must be the one that runs.
ENV=(env -i "HOME=$T/home" "TMPDIR=$T/tmp" PATH=/usr/bin:/bin JAVA_HOME=/nonexistent LC_ALL=C)
"${ENV[@]}" "$INST/apksim" --version | tee "$OUT/version.txt" | grep -q "^apksim $(cat "$INST/work/release")$" \
  || fail "wrong version: $(cat "$OUT/version.txt")"

# The client checks that loopback is the only interface, brings it up (it starts down) and starts the launcher.
run() { "${OFFLINE[@]}" "${ENV[@]}" python3 "$T/client.py" "$@"; }
echo "== without a startup cache"
run --offline --out "$OUT/cold" -- "$INST/apksim" "$APP"
echo "== the startup cache built offline, then used"
"${OFFLINE[@]}" "${ENV[@]}" "$INST/apksim" --train --headless "$APP" > "$OUT/train.log" 2>&1 \
  || { tail -20 "$OUT/train.log" >&2; fail "training failed"; }
[[ -s "$T/home/.local/state/apksim/app.aot" ]] || fail "training left no startup cache in the state folder"
run --offline --out "$OUT/trained" -- "$INST/apksim" "$APP"
[[ -z "$(find "$INST" -newer "$APP" -print -quit)" ]] || fail "a launch wrote into its install"

if [[ -n "$IMAGE" ]]; then
  echo "== the image"
  chmod -R a+rX "$APP" "$T/client.py"; chmod a+x "$T"
  docker run --name "apksim-package-check-$$" --network none --entrypoint python3 -v "$APP:/work/app.apk:ro" \
    -v "$T/client.py:/client.py:ro" "$IMAGE" /client.py --out /tmp/image -- apksim /work/app.apk
  docker cp -q "apksim-package-check-$$:/tmp/image/." "$OUT/image"
  for run in cold trained; do
    python3 -I "$T/client.py" --compare "$OUT/image/frame.png" "$OUT/$run/frame.png" || fail "the $run frame differs from the image's"
  done
fi
echo "package-linux-check: passed"
