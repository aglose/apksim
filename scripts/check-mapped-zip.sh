#!/bin/bash
# Checks MappedClassPath (multi-release JARs, merged group precedence, non-ASCII percent-encoded URLs, META-INF/services
# scanning, live AppClassLoader install) and ZipArchiveHandle (standard EOCD, large offsets, and ZIP64 EOCD >65,535 entries).
# Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
"$JDK/bin/java" \
  --add-opens=java.base/jdk.internal.loader=ALL-UNNAMED \
  --add-opens=java.base/sun.net.www.protocol.jar=ALL-UNNAMED \
  --add-opens=java.base/java.lang=ALL-UNNAMED \
  -cp "$CP" dev.apksim.MappedZipCheck "$TMP"
