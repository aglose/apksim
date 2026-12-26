#!/bin/bash
# Serve's handoff fallback on a plain JVM, with an in-memory tab and no launcher or listening port.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
S="$(mktemp -d)"
trap 'rm -rf "$S"' EXIT
CP="$ROOT/work/apksim.jar"
"$JDK/bin/javac" --release 22 -cp "$CP" -d "$S" "$ROOT/scripts/HandoffRestoreCheck.java"
"$JDK/bin/java" -cp "$S:$CP" dev.apksim.serve.HandoffRestoreCheck "$S" "$ROOT/testapks/subsystem-audit-fixture/AndroidManifest.xml"
