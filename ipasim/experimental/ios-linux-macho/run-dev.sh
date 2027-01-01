#!/bin/sh
# Runs the runner built by build.py in the arm64 image (emulated on x86_64), without rebuilding any image:
#   ./run-dev.sh [runner options] APP.ipa          paths below this folder, or absolute ones below the repository
#   ./run-dev.sh --exec COMMAND...                 any command there, such as `python3 tests/run.py`
# The build used is $APKSIM_IOS_BUILD, or ./build. The image is the Dockerfile's `dev` stage:
#   docker buildx build --platform linux/arm64 --load --target dev -t apksim-ios-dev -f experimental/ios-linux-macho/Dockerfile .
set -eu
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
build=${APKSIM_IOS_BUILD:-$here/build}
image=${APKSIM_IOS_IMAGE:-apksim-ios-dev}
if [ "${1:-}" = --exec ]; then shift; else set -- "$build/apksim-ios-linux" "$@"; fi
exec docker run --rm --init --platform linux/arm64 -v "$root:$root" -v "$build:$build" -w "$here" \
  -e APKSIM_IOS_BUILD="$build" -e APKSIM_STATE="${APKSIM_STATE:-/tmp/apksim}" ${DOCKER_ARGS:-} "$image" "$@"
