#!/bin/bash
# The JVM client (client/, scripts/build-client.sh) as another project would use it: scripts/client-check/ClientCheck.java
# compiled and run with only apksim-launcher.jar on its class path, against a real launcher.
# Usage: scripts/client-check.sh [LAUNCHER [APK]]   (default: this checkout's, and testapks/library-fixture)
# LAUNCHER may be an unpacked release's.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
LAUNCHER="${1:-$ROOT/apksim}" APK="${2:-$ROOT/testapks/library-fixture/library-fixture.apk}"
"$ROOT/scripts/build-client.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$JDK/bin/javac" --release 17 -cp "$ROOT/work/dist/apksim-launcher.jar" -d "$TMP" "$ROOT/scripts/client-check/ClientCheck.java"
[[ "$(uname -s)" == Darwin ]] || export JAVA_HOME="$JDK"  # a checkout's launcher takes its JVM from there on Linux
"$JDK/bin/java" -Djava.io.tmpdir="$TMP" -cp "$ROOT/work/dist/apksim-launcher.jar:$TMP" ClientCheck "$LAUNCHER" "$APK"
LEFT="$(find "$TMP" -maxdepth 1 -name 'apksim-client-*')"
[[ -z "$LEFT" ]] || { echo "client-check.sh: files left behind: $LEFT" >&2; exit 1; }
