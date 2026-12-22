#!/bin/bash
# Exercise the macOS AAudio output shim without an APK. Requires a default output device.
set -euo pipefail
if [[ $(uname -s) != Darwin ]]; then
  echo "SKIP: the AAudio output shim uses macOS AudioToolbox"
  exit 0
fi
root="$(cd "$(dirname "$0")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun clang -std=gnu11 -Wall -Werror -O2 -framework AudioToolbox \
  "$root/scripts/aaudio-output-check.c" -o "$tmp/aaudio-output-check"
"$tmp/aaudio-output-check"
