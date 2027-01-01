#!/bin/bash
# One-time setup: fetch dependencies, unpack the runtime, build everything, build the startup cache.
# Needs an Apple Silicon Mac with the Xcode command-line tools. Everything else is found or fetched:
# - a JDK 24 (scripts/jdk.sh); without one, Temurin 24 is downloaded into work/jdk-24
# - Gradle: the test app's wrapper, so no Gradle install is needed
# - the Android SDK, only to build the test app; without it, setup downloads the released test app instead
#   (ANDROID_HOME, ANDROID_SDK_ROOT or ~/Library/Android/sdk)
# --no-train skips the startup cache (scripts/package-release.sh does not ship one: it is trained on the first launch).
set -euo pipefail
TRAIN=1; [[ "${1:-}" == --no-train ]] && TRAIN=""
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
fail() { echo "setup.sh: $*" >&2; exit 1; }
step() { echo "==> $*"; }

[[ "$(uname -s)" == Darwin ]] || fail "this script is for macOS; for Linux see docs/linux-docker.md"
[[ "$(uname -m)" == arm64 ]] || fail "apksim needs an Apple Silicon (arm64) Mac"
xcode-select -p >/dev/null 2>&1 && command -v clang >/dev/null \
  || fail "the Xcode command-line tools are missing: run  xcode-select --install"
[[ "$ROOT" != *" "* ]] || fail "move the folder to a path without spaces (Robolectric breaks on them)"

step "JDK 24"
if ! (source scripts/jdk.sh) >/dev/null 2>&1; then scripts/fetch-jdk.sh; fi
source scripts/jdk.sh
echo "using $JDK"

GRADLEW="$ROOT/testapks/composeapp/gradlew"
step "Dependencies (Robolectric, android-all) into work/lib"
fetch_libs() {
  # Busy hosted runners sometimes hit Maven Central's rate limit. Retry just the download,
  # keeping Gradle's cache. A build error or an exhausted retry budget still fails setup.
  for delay in 20 60 0; do
    if output=$(JAVA_HOME="$JDK" "$GRADLEW" -q -p "$ROOT" deps --console=plain 2>&1); then
      [[ -z "$output" ]] || printf '%s\n' "$output"
      break
    else
      status=$?
      printf '%s\n' "$output" >&2
      [[ "$delay" != 0 && "$output" == *"Received status code 429 "* ]] || exit "$status"
      echo "Dependency download rate limited (HTTP 429), retrying in ${delay}s" >&2
      sleep "$delay"
    fi
  done
  for a in work/lib/*.aar; do if [[ -e "$a" ]]; then unzip -p "$a" classes.jar > "${a%.aar}.jar"; fi; done
}
# CI restores work/lib from its cache, under a hash of the build files that name what is in it.
if [[ "${APKSIM_LIBS_READY:-}" == true ]]; then echo "work/lib is ready"; else fetch_libs; fi

# The native code (unpacked, then compiled) and the runtime jar need nothing of each other: prepare-runtime.sh empties
# work/runtime but for lib/ as it starts, and build.sh writes there only once the runtime is compiled.
step "Native runtime and runtime jar"
scripts/prepare-runtime.sh > /dev/null & native=$!
scripts/build.sh || { wait "$native" || true; exit 1; }
wait "$native"

step "Test app (used to train the startup cache)"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
TESTAPK=""
if [[ -d "$SDK/platforms" ]]; then
  [[ -f testapks/composeapp/local.properties ]] || printf 'sdk.dir=%s\n' "$SDK" > testapks/composeapp/local.properties
  (cd testapks/composeapp && JAVA_HOME="$JDK" ./gradlew -q :app:assembleDebug)
  TESTAPK="$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
else
  echo "no Android SDK found (set ANDROID_HOME to build the test app); downloading the released one"
  scripts/fetch-testapp.sh
  TESTAPK="$ROOT/work/testapp.apk"
fi

if [[ -n "$TRAIN" ]]; then
  step "Startup cache (scripts/train.sh)"
  # 3: only the test app's own cache is missing, which train.sh says. Nothing to stop the setup for.
  scripts/train.sh "$TESTAPK" || { rc=$?; [[ $rc -eq 3 ]] || exit $rc; }
fi

if git rev-parse --git-dir >/dev/null 2>&1; then
  git config core.hooksPath scripts/hooks   # refuses direct pushes to main (pull requests only)
fi
step "Done. Try:  ./apksim $TESTAPK"
