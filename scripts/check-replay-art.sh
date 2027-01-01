#!/bin/bash
# A flight recording of ART's (`wall` for the wall clock, events by name alone) as `apksim replay` reads it: unpacked by
# ReplayPlan, then loaded by Replay (ReplayArtCheck), on a plain JVM. Needs scripts/build.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$S" "$ROOT/scripts/ReplayArtCheck.java"
"$JDK/bin/java" -cp "$S:$CP" dev.apksim.ReplayArtCheck "$S" "$ROOT/testapks/subsystem-audit-fixture/AndroidManifest.xml"
