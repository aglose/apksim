#!/bin/bash
# Run a Flutter release APK from a source checkout, including one under Desktop or Documents.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
if [[ "$(uname -sm)" != "Darwin arm64" || $# -lt 1 || ! -f "$1" ]]; then
  echo "Usage on Apple Silicon: scripts/flutter-run.sh app-release.apk [apksim options]" >&2
  exit 2
fi
APK="$1"
shift
export APKSIM_FLUTTER_SOFTWARE=1
if [[ ! -f "$ROOT/work/apksim.jar" || ! -f "$ROOT/work/runtime/libelfloader.dylib" ]]; then
  echo "Build the runtime first with scripts/setup.sh --no-train" >&2
  exit 1
fi
# The default sandbox denies reads under Desktop and Documents, even for the JVM itself.
# Stage only the launcher, its runtime and the requested APK. APFS clones share file data.
stage="$(mktemp -d "${TMPDIR:-/tmp}/apksim-flutter.XXXXXXXX")"
stage="$(cd "$stage" && pwd -P)"
trap 'rm -rf -- "$stage"' EXIT
mkdir -p "$stage/work" "$stage/scripts"
cp -c "$ROOT/apksim" "$stage/"
cp -c "$ROOT/scripts/jdk.sh" "$stage/scripts/"
cp -cR "$ROOT/work/runtime" "$ROOT/work/apksim.jar" "$stage/work/"
if [[ -d "$ROOT/work/jdk-24" ]]; then cp -cR "$ROOT/work/jdk-24" "$stage/work/"; fi
cp -c "$APK" "$stage/app.apk"
(cd "$stage" && exec ./apksim "$@" "$stage/app.apk")
