#!/bin/bash
# The shaders ANGLE compiles, kept between launches (native/glcache.m, native.md "Native EGL"): what is found again and
# what is not, damaged and full packs, launches that save at once, on sources of ANGLE's shape (gl-cache-check.m). It
# needs Metal and libglcache (build-native.sh), no ANGLE and no app. About 30 s; part of native-loader-check.sh.
#   scripts/gl-cache-check.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "gl-cache-check.sh: Metal's libraries, on a Mac only" >&2; exit 1; }
DIR="$(mktemp -d "${TMPDIR:-/tmp}/gl-cache-check.XXXXXX")"
trap 'rm -rf "$DIR"' EXIT
clang -O1 -fobjc-arc -framework Metal -framework Foundation -lz -o "$DIR/check" "$ROOT/scripts/gl-cache-check.m"
"$DIR/check" "$ROOT/work/runtime/libglcache.dylib" "$DIR/shaders"
