#!/bin/bash
# Checks the code Linux puts before the function of a @CriticalNative method (native/linux/criticalthunk.h): calls it for
# arguments in the registers, on the stack and in neither (critical-thunk-check.c), and registers a method with no memory
# for it, which must fail and leave the function uncalled. On this machine's architecture and,
# with aarch64-linux-gnu-gcc and qemu-aarch64 installed, on arm64's. Nothing to check on a Mac, whose trampolines
# do the same (jnibridge.c; NativeLoaderTest's criticalNativesGetTheirArgumentsAlone and
# aCriticalNativeThatCannotBeCalledIsRefused). Needs the JDK's headers. Exits 1 if a case fails.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Linux ]] || { echo "critical-thunk-check: Linux only"; exit 0; }
source "$ROOT/scripts/jdk.sh"
JNI=(-I"$JDK/include" -I"$JDK/include/linux" -Wno-unused-function)
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
cc -O1 -Wall "${JNI[@]}" -o "$OUT/check" "$ROOT/scripts/critical-thunk-check.c"
"$OUT/check" 2>/dev/null  # what the refusals say in the log
if [[ "$(uname -m)" != aarch64 ]] && command -v aarch64-linux-gnu-gcc > /dev/null && command -v qemu-aarch64 > /dev/null; then
  aarch64-linux-gnu-gcc -static -O1 -Wall "${JNI[@]}" -o "$OUT/check-arm64" "$ROOT/scripts/critical-thunk-check.c"
  printf 'arm64: '
  qemu-aarch64 "$OUT/check-arm64" 2>/dev/null
else
  echo "arm64: skipped (no aarch64-linux-gnu-gcc or qemu-aarch64)"
fi
