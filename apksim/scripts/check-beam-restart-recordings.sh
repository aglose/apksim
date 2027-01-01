#!/bin/bash
# Beam session restarts preserve undownloaded recordings and refuse symlinks, in a temp folder. Needs scripts/build.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
CP="$ROOT/work/apksim.jar"
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$S" "$ROOT/scripts/BeamRestartRecordingsCheck.java"
"$JDK/bin/java" -cp "$S:$CP" dev.apksim.serve.BeamRestartRecordingsCheck "$S" "$ROOT/testapks/subsystem-audit-fixture/AndroidManifest.xml"
