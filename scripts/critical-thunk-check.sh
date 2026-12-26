#!/bin/bash
# Checks the code Linux puts before the function of a @CriticalNative method (native/linux/criticalthunk.h): calls it for
# arguments in the registers, on the stack and in neither (critical-thunk-check.c), on this machine's architecture and,
# with aarch64-linux-gnu-gcc and qemu-aarch64 installed, on arm64's. Nothing to check on a Mac, whose trampolines
# do the same (jnibridge.c; NativeLoaderTest.criticalNativesGetTheirArgumentsAlone). Exits 1 if a case fails.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Linux ]] || { echo "critical-thunk-check: Linux only"; exit 0; }
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
cc -O1 -Wall -o "$OUT/check" "$ROOT/scripts/critical-thunk-check.c"
"$OUT/check"
if [[ "$(uname -m)" != aarch64 ]] && command -v aarch64-linux-gnu-gcc > /dev/null && command -v qemu-aarch64 > /dev/null; then
  aarch64-linux-gnu-gcc -static -O1 -Wall -o "$OUT/check-arm64" "$ROOT/scripts/critical-thunk-check.c"
  printf 'arm64: '
  qemu-aarch64 "$OUT/check-arm64"
else
  echo "arm64: skipped (no aarch64-linux-gnu-gcc or qemu-aarch64)"
fi
