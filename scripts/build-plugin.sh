#!/bin/bash
# Compiles an opt-in plugin under plugins/<id>/ into work/plugins/<id>/<id>.jar (outside work/lib/).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
ID="${1:?usage: build-plugin.sh <plugin-id>}"
SRC_DIR="$ROOT/plugins/$ID"
[[ -d "$SRC_DIR/src/main/java" ]] || { echo "build-plugin.sh: no plugin source at $SRC_DIR" >&2; exit 2; }
[[ -f "$SRC_DIR/META-INF/apksim-plugin.properties" ]] || { echo "build-plugin.sh: missing META-INF/apksim-plugin.properties" >&2; exit 2; }
[[ -f "$ROOT/work/apksim.jar" ]] || { echo "build-plugin.sh: run scripts/build.sh first" >&2; exit 2; }

CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
OUT_DIR="$ROOT/work/plugins/$ID"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-plugin-build.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT

mkdir -p "$TMP/classes/META-INF" "$OUT_DIR"
find "$SRC_DIR/src/main/java" -name "*.java" > "$TMP/sources.txt"
"$JDK/bin/javac" -nowarn -Xlint:none --release 22 -cp "$CP" -d "$TMP/classes" @"$TMP/sources.txt"
cp "$SRC_DIR/META-INF/apksim-plugin.properties" "$TMP/classes/META-INF/"
"$JDK/bin/jar" cf "$OUT_DIR/$ID.jar.new" -C "$TMP/classes" .
mv -f "$OUT_DIR/$ID.jar.new" "$OUT_DIR/$ID.jar"
echo "built $OUT_DIR/$ID.jar"
