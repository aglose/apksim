#!/bin/bash
# Builds the apksim image (default tag apksim:latest; release.yml publishes it as ghcr.io/aglose/apksim) for linux/amd64,
# or for linux/arm64 with `--platform linux/arm64` (native on Apple Silicon and arm64 runners, no Rosetta).
# Only the files the image needs go into the build context, not work/cache. Needs a Docker engine (Colima with --vz-rosetta on a Mac) and buildx.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TAG="${1:-apksim:latest}"
shift || true  # anything else goes to the build, e.g. --build-arg TRAIN=0 or --build-arg VERSION=0.3.0
PLATFORM=(--platform linux/amd64)
for a in "$@"; do [[ "$a" == --platform* ]] && PLATFORM=(); done
# Homebrew's buildx works standalone, without registering it in ~/.docker/config.json.
if docker buildx version >/dev/null 2>&1; then
  BUILD=(docker buildx build)
else
  BUILD=(/opt/homebrew/lib/docker/cli-plugins/docker-buildx build)
fi
CTX="$ROOT/work/docker-ctx"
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
cp "$ROOT/scripts/train.sh" "$ROOT/scripts/instrument.py" "$ROOT/scripts/affected.py" "$ROOT/scripts/coverage.py" "$ROOT/scripts/baseline-profile.py" "$ROOT/scripts/snapshot.py" \
  "$ROOT/scripts/crawl.py" "$ROOT/scripts/crawl-select.py" "$ROOT/scripts/pr-evidence.py" "$ROOT/scripts/subsystem-audit.py" "$ROOT/scripts/drive.py" "$ROOT/scripts/journey.py" "$ROOT/scripts/flake-hunt.py" "$ROOT/scripts/device-profile-args.py" "$CTX/"
cp "$ROOT/scripts/compat.py" "$ROOT/scripts/compat-stubs.tsv" "$ROOT/scripts/so-imports.py" "$CTX/"
python3 -I "$ROOT/scripts/so-imports.py" --loader-tables linux > "$CTX/compat-loader.json"
cp "$ROOT/work/apksim.jar" "$CTX/apksim.jar"
# The clips the build stage's decoder checks (native/linux/avdecoder_check.c, avaudio_check.c) decode; they are not shipped.
mkdir -p "$CTX/media"
cp "$ROOT"/testapks/media-fixture/clip.h264 "$ROOT"/testapks/media-fixture/clip.h265 "$ROOT"/testapks/media-fixture/clip.aac "$ROOT"/testapks/media-fixture/clip.mp3 "$CTX/media/"
# arm64: android-all's libandroid_runtime for linux/aarch64 comes from another build of it (build.gradle.kts).
mkdir -p "$CTX/linux-arm64"
if [[ " $* " == *linux/arm64* ]]; then
  if [[ ! -e "$ROOT/work/linux-arm64/libandroid_runtime.so" ]]; then
    if command -v gradle >/dev/null && [[ -n "${CI:-}" ]]; then gradle -q -p "$ROOT" linuxArm64Runtime --console=plain
    else (source "$ROOT/scripts/jdk.sh" && JAVA_HOME="$JDK" "$ROOT/testapks/composeapp/gradlew" -q -p "$ROOT" linuxArm64Runtime --console=plain); fi
  fi
  cp "$ROOT/work/linux-arm64/libandroid_runtime.so" "$CTX/linux-arm64/"
fi
cp "$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk" "$CTX/train.apk"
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
attempts=1
[[ -n "${CI:-}" ]] && attempts=3
for i in $(seq 1 "$attempts"); do
  if "${BUILD[@]}" "$@" ${APT_WEEK[@]+"${APT_WEEK[@]}"} ${NETWORK[@]+"${NETWORK[@]}"} --load ${PLATFORM[@]+"${PLATFORM[@]}"} -t "$TAG" -f "$ROOT/docker/Dockerfile" "$CTX"; then
    break
  fi
  if [[ "$i" -eq "$attempts" ]]; then
    rm -rf "$CTX"
    exit 1
  fi
  echo "docker-build.sh: attempt $i failed; retrying in $((i * 10))s..." >&2
  sleep $((i * 10))
done
rm -rf "$CTX"
