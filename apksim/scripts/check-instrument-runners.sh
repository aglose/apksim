#!/bin/bash
# Checks which runner Instrument.runners gives a test class, on a plain JVM (dev.apksim.InstrumentRunnersCheck):
# @Ignore'd classes with and without @RunWith (including Parameterized) stay on JUnit's IgnoredClassRunner path,
# non-ignored classes without @RunWith and those naming JUnit's plain runners use SimRunner, and any other runner
# (a suite's own, JUnit 3 in a Suite) gets a test environment around it. Also which tests -e annotation and
# notAnnotation keep, and that the other selection arguments are named as not supported. Exits 1 if any check fails.
# Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
exec "$JDK/bin/java" -cp "$CP" dev.apksim.InstrumentRunnersCheck
