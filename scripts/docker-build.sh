#!/bin/bash
# Builds the apksim image (default tag apksim:latest; release.yml publishes it as ghcr.io/aglose/apksim) for linux/amd64,
# or for linux/arm64 with `--platform linux/arm64` (native on Apple Silicon and arm64 runners, no Rosetta).
# Only the files the image needs go into the build context, not work/cache. Needs a Docker engine (Colima with --vz-rosetta on a Mac) and buildx.
#   scripts/docker-build.sh [TAG] [--save FILE.tar.zst] [--classes FILE.tar.zst APKS] [BUILD OPTION...]
# For CI: --save writes the image to a file (`zstd -dc FILE | docker load`) instead of loading it into this machine's
# Docker; --classes also writes the translated classes of the APKs in the folder APKS (the Dockerfile's ci-classes), at the
# same time: scripts/ci-load-image.sh puts them in the image its checks run in. Both need a builder that is not the plain docker driver (docker/setup-buildx-action),
# or Docker's containerd image store.
#   scripts/docker-build.sh --prefetch [BUILD OPTION...]
# Only pulls and unpacks the cached layers a build needs (all but what comes from work/apksim.jar), which can go on
# while scripts/build.sh compiles that jar. Needs work/runtime/lib.
#   scripts/docker-build.sh --prebuild [BUILD OPTION...]
# Then builds all that needs only the runtime (the Dockerfile's `runtime` stage: the flattened framework jar), which can
# go on while Gradle builds the test app. Both leave the layers in the builder, for a build with the same options.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PREFETCH="" PREBUILD=""
[[ "${1:-}" != --prefetch ]] || PREFETCH=1
[[ "${1:-}" != --prebuild ]] || PREBUILD=1
TAG="${1:-apksim:latest}"
shift || true  # what is not one of the two below goes to the build, e.g. --build-arg TRAIN=0 or --build-arg VERSION=0.3.0
SAVE="" CLASSES="" CLASSES_APKS=""
while :; do
  case "${1:-}" in
    --save) SAVE="$2"; shift 2 ;;
    --classes) CLASSES="$2" CLASSES_APKS="$3"; shift 3 ;;
    *) break ;;
  esac
done
PLATFORM=(--platform linux/amd64)
for a in "$@"; do [[ "$a" == --platform* ]] && PLATFORM=(); done
# Homebrew's buildx works standalone, without registering it in ~/.docker/config.json.
if docker buildx version >/dev/null 2>&1; then
  BUILD=(docker buildx build)
else
  BUILD=(/opt/homebrew/lib/docker/cli-plugins/docker-buildx build)
fi
CTX="$ROOT/work/docker-ctx${PREFETCH:+-prefetch}${PREBUILD:+-prebuild}"
# Nothing from docs/, website/, .claude/ or README.md goes in: a commit that changes only those builds no release
# candidate, and a tag after it promotes the one before (promote-release.py's INERT, release.yml's paths-ignore).
rm -rf "$CTX"
mkdir -p "$CTX/lib"
cp -R "$ROOT/native" "$CTX/native"
# The runtime's class path (build.sh relocates the runtime's own libraries out of the app's way), not work/lib.
[[ -f "$ROOT/work/runtime/lib/.stamp" ]] || { echo "docker-build.sh: work/runtime/lib is missing: run scripts/build.sh" >&2; exit 1; }
ln "$ROOT"/work/runtime/lib/*.jar "$CTX/lib/" 2>/dev/null || cp "$ROOT"/work/runtime/lib/*.jar "$CTX/lib/"
cp "$ROOT/apksim" "$CTX/apksim"
cp "$ROOT/LICENSE" "$ROOT/NOTICE" "$ROOT/THIRD-PARTY-NOTICES.md" "$CTX/"
cp "$ROOT/scripts/train.sh" "$ROOT/scripts/instrument.py" "$ROOT/scripts/throughput.py" "$ROOT/scripts/affected.py" "$ROOT/scripts/accounting.py" "$ROOT/scripts/suitetimes.py" "$ROOT/scripts/suites.py" "$ROOT/scripts/launch-options.tsv" "$ROOT/scripts/capacity.py" "$ROOT/scripts/workers.py" "$ROOT/scripts/coverage.py" "$ROOT/scripts/baseline-profile.py" "$ROOT/scripts/snapshot.py" \
  "$ROOT/scripts/crawl.py" "$ROOT/scripts/crawl-select.py" "$ROOT/scripts/pr-evidence.py" "$ROOT/scripts/subsystem-audit.py" "$ROOT/scripts/drive.py" "$ROOT/scripts/journey.py" "$ROOT/scripts/flake-hunt.py" "$ROOT/scripts/device-profile-args.py" "$ROOT/scripts/droidsim-engine.py" "$ROOT/scripts/launch-config.sh" "$ROOT/scripts/maestro.py" "$ROOT/scripts/mcp.py" "$CTX/"
cp "$ROOT/scripts/compat.py" "$ROOT/scripts/compat-stubs.tsv" "$ROOT/scripts/so-imports.py" "$CTX/"
python3 -I "$ROOT/scripts/so-imports.py" --loader-tables linux > "$CTX/compat-loader.json"
[[ -n "$PREFETCH" ]] || cp "$ROOT/work/apksim.jar" "$CTX/apksim.jar"
# The clips the build stage's decoder checks (native/linux/avdecoder_check.c, avaudio_check.c) decode; they are not shipped.
mkdir -p "$CTX/media"
cp "$ROOT"/testapks/media-fixture/clip.h264 "$ROOT"/testapks/media-fixture/clip.h265 "$ROOT"/testapks/media-fixture/clip.aac "$ROOT"/testapks/media-fixture/clip.mp3 "$CTX/media/"
[[ -n "$PREFETCH$PREBUILD" ]] || cp "$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk" "$CTX/train.apk"
# CI runners: the build's RUN steps use the host's network. In the build's own network apt-get could not resolve
# Ubuntu's package servers ("Could not resolve 'archive.ubuntu.com'") while the runner itself could.
# With a docker-container buildx builder (docker/setup-buildx-action), `--allow network.host` is required alongside `--network host`.
NETWORK=()
for a in "$@"; do [[ "$a" == --network* ]] && NETWORK=(skip); done
if [[ -n "${CI:-}" && ${#NETWORK[@]} -eq 0 ]]; then
  if docker buildx inspect 2>/dev/null | grep -q 'Driver:.*docker-container'; then
    NETWORK=(--network host --allow network.host)
  else
    NETWORK=(--network host)
  fi
else
  NETWORK=()
fi
# In CI, retry transient registry/network failures (e.g. Docker Hub OAuth 401 or mirror hiccups) before failing.
APT_WEEK=()
if [[ " $* " != *"APT_CACHE_WEEK="* ]]; then
  APT_WEEK=(--build-arg "APT_CACHE_WEEK=${APT_CACHE_WEEK:-$(date -u +%G-W%V)}")
fi
OPTIONS=("$@" ${APT_WEEK[@]+"${APT_WEEK[@]}"} ${NETWORK[@]+"${NETWORK[@]}"} ${PLATFORM[@]+"${PLATFORM[@]}"} -f "$ROOT/docker/Dockerfile")
if [[ -n "$PREFETCH" ]]; then
  "${BUILD[@]}" "${OPTIONS[@]}" --target ci-prefetch --build-arg "CI_PREFETCH=$(date +%s)" --output type=cacheonly "$CTX"
  rm -rf "$CTX"
  exit 0
fi
if [[ -n "$PREBUILD" ]]; then
  "${BUILD[@]}" "${OPTIONS[@]}" --target runtime --output type=cacheonly "$CTX"
  rm -rf "$CTX"
  exit 0
fi
image() {
  if [[ -z "$SAVE" ]]; then
    "${BUILD[@]}" "${OPTIONS[@]}" --load -t "$TAG" "$CTX"
  else
    # Uncompressed out of BuildKit (the layers it pulled stay as they were), zstd on every core.
    "${BUILD[@]}" "${OPTIONS[@]}" --output type=docker,dest=-,compression=uncompressed -t "$TAG" "$CTX" \
      | zstd -T0 -1 -q -f -o "$SAVE"
  fi
}
classes() {
  # Without the cache options: what it shares with the image is the image build's to pull and to write.
  local options=() skip=""
  for a in "${OPTIONS[@]}"; do
    if [[ -n "$skip" ]]; then skip=""; continue; fi
    case "$a" in --cache-to) skip=1 ;; --cache-to=*) ;; *) options+=("$a") ;; esac
  done
  "${BUILD[@]}" "${options[@]}" --target ci-classes --build-context "ci-apks=$CLASSES_APKS" \
    --output type=tar,dest=- "$CTX" | zstd -T0 -1 -q -f -o "$CLASSES"
}
build() {
  local rc=0 pid=""
  if [[ -n "$CLASSES" ]]; then classes 2> "$CTX.classes.log" & pid=$!; fi
  image || rc=$?
  if [[ -n "$pid" ]] && ! wait "$pid"; then cat "$CTX.classes.log" >&2; rc=1; fi
  return "$rc"
}
attempts=1
[[ -n "${CI:-}" ]] && attempts=3
for i in $(seq 1 "$attempts"); do
  if build; then
    break
  fi
  if [[ "$i" -eq "$attempts" ]]; then
    rm -rf "$CTX"
    exit 1
  fi
  echo "docker-build.sh: attempt $i failed; retrying in $((i * 10))s..." >&2
  sleep $((i * 10))
done
rm -rf "$CTX" "$CTX.classes.log"
