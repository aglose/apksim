#!/bin/bash
# Checks AssetManager.list's answers on a plain JVM (dev.apksim.AssetListCheck): the files and directories directly in
# a directory, as a device names them, for an archive without entries for its directories (every APK) and one with
# them, and 200 listings beside the framework jar (~77,000 entries) within a time that walking the archive at each call
# does not meet. Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
ALL="$(ls "$ROOT"/work/runtime/lib/android-all-instrumented-*.jar | sort -V | tail -1)"
TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/cache"
"$JDK/bin/java" -cp "$CP" -Dapksim.cacheRoot="$TMP/cache" -Dapksim.cache="$TMP/cache" dev.apksim.AssetListCheck "$TMP" "time:$ALL"
