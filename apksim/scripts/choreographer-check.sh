#!/bin/bash
# Checks the vsyncs a native thread's AChoreographer runs at (native/alooper.c) on 60 to 240 Hz displays and under a
# cap: at most 120 frames a second, each on a vsync of the display's, and that such a thread is attached to the JVM
# once. On a simulated clock (choreographer-check.c), so in no time and on a busy machine too; how it runs in an
# instance is native-pace-check.py's. Builds what it needs (cc and the JDK's headers). Exits 1 if any check fails.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
OS=linux
[[ "$(uname -s)" == Darwin ]] && OS=darwin
cc -O1 -D_GNU_SOURCE -I"${ALOOPER_DIR:-$ROOT/native}" -I"$ROOT/native" -I"$JDK/include" -I"$JDK/include/$OS" \
  -o "$OUT/check" "$ROOT/scripts/choreographer-check.c" -lpthread
"$OUT/check"
