#!/bin/bash
# Checks Instrument.runners class-level @Ignore handling on a plain JVM (dev.apksim.InstrumentRunnersCheck):
# @Ignore'd classes with and without @RunWith (including Parameterized) stay on JUnit's IgnoredClassRunner path,
# while non-ignored classes without @RunWith still use SimRunner. Exits 1 if any check fails. Needs work/apksim.jar
# (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
exec "$JDK/bin/java" -cp "$CP" dev.apksim.InstrumentRunnersCheck
