#!/bin/bash
# Checks CompatTable (compat changes by the app's targetSdk) on a plain JVM against the committed table
# and the framework jar's *_compat_config.xml files (dev.apksim.CompatTableCheck). Exits 1 if any check fails.
# Needs work/apksim.jar (scripts/build.sh) and work/lib/android-all-instrumented-*.jar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
JAR="$(ls "$ROOT"/work/lib/android-all-instrumented-*.jar 2>/dev/null | sort -V | tail -n 1 || true)"
if [ -z "$JAR" ]; then
  echo "check-compat-table: missing work/lib/android-all-instrumented-*.jar" >&2
  exit 1
fi
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
exec "$JDK/bin/java" -cp "$CP" dev.apksim.CompatTableCheck "$JAR"
