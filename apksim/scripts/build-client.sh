#!/bin/bash
# Builds work/dist/apksim-launcher.jar: the JVM client (client/), which starts the launcher and drives it over the control
# channel. It has no dependencies, needs Java 17, and shares nothing with the runtime: neither is on the other's class path.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
OUT="$ROOT/work/dist"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"
"$JDK/bin/javac" --release 17 -Xlint:all -Werror -d "$TMP/classes" "$ROOT"/client/src/main/java/dev/apksim/client/*.java
printf 'Automatic-Module-Name: dev.apksim.client\n' > "$TMP/manifest"
"$JDK/bin/jar" --create --file "$OUT/apksim-launcher.jar.new" --manifest "$TMP/manifest" -C "$TMP/classes" .
mv -f "$OUT/apksim-launcher.jar.new" "$OUT/apksim-launcher.jar"
echo "built $OUT/apksim-launcher.jar"
