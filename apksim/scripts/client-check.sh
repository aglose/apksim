#!/bin/bash
# The JVM client (client/, scripts/build-client.sh) as another project would use it: scripts/client-check/ClientCheck.java
# compiled and run with only apksim-launcher.jar on its class path, against a real launcher.
# Usage: scripts/client-check.sh [LAUNCHER [APK]]   (default: this checkout's, and testapks/gaps-fixture, which can be turned)
#        scripts/client-check.sh --image IMAGE      the launcher in the Linux image, on the image's JRE (ci-smoke's app leg)
#        scripts/client-check.sh --art-audio     headless ART on a Mac with the debug composeapp APK
#        scripts/client-check.sh --jar JAR LAUNCHER APK
#                                                   a release's jar, nothing built from client/: a program compiled against
#                                                   it alone launches headless, takes a screenshot and quits (release.yml)
#        scripts/client-check.sh --no-launch        only what needs no app: it compiles, and launchers that cannot start one
#                                                   (the CI quick check: that job has the jars, not the native runtime)
# LAUNCHER may be an unpacked release's.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
if [[ "${1:-}" == --jar ]]; then
  [[ $# == 4 && -f "$2" ]] || { echo "usage: client-check.sh --jar JAR LAUNCHER APK" >&2; exit 2; }
  TMP="$(mktemp -d)"
  trap 'rm -rf "$TMP"' EXIT
  "$JDK/bin/javac" --release 17 -cp "$2" -d "$TMP" "$ROOT/scripts/client-check/ReleaseJarCheck.java"
  "$JDK/bin/java" -cp "$2:$TMP" ReleaseJarCheck "$3" "$4"
  exit
fi
APK="$ROOT/testapks/gaps-fixture/gaps-fixture-quiet.apk"
CLIP="$ROOT/testapks/media-fixture/clip.aac"
"$ROOT/scripts/build-client.sh"
JAR="$ROOT/work/dist/apksim-launcher.jar"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
if [[ "${1:-}" == --art-audio ]]; then
  "$JDK/bin/javac" --release 17 -cp "$JAR" -d "$TMP" "$ROOT/scripts/client-check/ArtAudioCheck.java"
  APKSIM_NO_DEFAULTS=1 "$JDK/bin/java" -cp "$JAR:$TMP" ArtAudioCheck "$ROOT/apksim" \
    "$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
  exit 0
fi
"$JDK/bin/javac" --release 17 -cp "$JAR" -d "$TMP" "$ROOT/scripts/client-check/ClientCheck.java"
# The example in docs/jvm-client.md. It needs a screen, so it is only compiled.
mkdir "$TMP/example"
"$JDK/bin/javac" --release 17 -cp "$JAR" -d "$TMP/example" "$ROOT/client/examples/LiveView.java"
if [[ "${1:-}" == --image ]]; then
  # Copied, for a Docker whose VM shares only some folders. --init reaps what the launcher leaves, as an init does.
  IMAGE="${2:?usage: client-check.sh --image IMAGE}"
  cp "$JAR" "$APK" "$CLIP" "$TMP/"
  chmod -R a+rX "$TMP"
  CID="$(docker create --init --entrypoint java "$IMAGE" -cp /client-check/apksim-launcher.jar:/client-check ClientCheck \
    /opt/apksim/apksim /client-check/gaps-fixture-quiet.apk /client-check/clip.aac)"
  trap 'docker rm -f "$CID" >/dev/null; rm -rf "$TMP"' EXIT
  docker cp -q "$TMP" "$CID:/client-check"
  docker start -a "$CID"
  exit
fi
RUN=("$JDK/bin/java" -Djava.io.tmpdir="$TMP" -cp "$JAR:$TMP" ClientCheck)
if [[ "${1:-}" == --no-launch ]]; then "${RUN[@]}"; exit; fi
[[ "$(uname -s)" == Darwin ]] || export JAVA_HOME="$JDK"  # a checkout's launcher takes its JVM from there on Linux
"${RUN[@]}" "${1:-$ROOT/apksim}" "${2:-$APK}" "$CLIP"
