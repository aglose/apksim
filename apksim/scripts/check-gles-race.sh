#!/bin/bash
# Checks that threads which first use GLES at the same moment do not crash the process (docs/internals/rendering.md "GLES":
# ANGLE's contexts share unlocked maps, so Gl.call makes one call at a time on a Mac). PROCESSES (default 150) JVMs,
# four at once, each run 60 rounds of three threads that clear on a new display. Exits 1 if any of them dies. Without the
# lock 22 of 500 did, so 150 that all end well leave about one chance in a thousand that it is gone. By hand, on a Mac,
# after a change to Gl.java or a new ANGLE. Needs work/apksim.jar (scripts/build.sh), or JAR=FILE for another build's.
#   scripts/check-gles-race.sh [PROCESSES]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname)" == Darwin ]] || { echo "check-gles-race: only a Mac has ANGLE"; exit 0; }
source "$ROOT/scripts/jdk.sh"
JAR="${JAR:-$ROOT/work/apksim.jar}" N="${1:-150}"
OUT="$(mktemp -d "$ROOT/work/gles-race.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
"$JDK/bin/javac" -cp "$JAR" -d "$OUT" "$ROOT/scripts/GlesRace.java"
export JAR OUT JDK ROOT
one() {
  local status=0
  "$JDK/bin/java" -Xmx256m -XX:TieredStopAtLevel=1 -XX:ErrorFile=/dev/null -XX:-CreateCoredumpOnCrash \
    --enable-native-access=ALL-UNNAMED -Dapksim.gles=true -Dapksim.runtime="$ROOT/work/runtime" -cp "$JAR:$OUT" GlesRace 60 \
    > "$OUT/$1.log" 2>&1 || status=$?
  echo "$status" > "$OUT/$1.status"
}
export -f one
seq 1 "$N" | xargs -P 4 -I{} bash -c 'one {}' 2>/dev/null  # (bash's own "Abort trap" lines)
BAD=0
for i in $(seq 1 "$N"); do
  STATUS="$(cat "$OUT/$i.status")"
  [[ "$STATUS" == 0 ]] && continue
  BAD=$((BAD + 1))
  [[ $BAD -gt 1 ]] || { echo "process $i ended with status $STATUS:"; head -20 "$OUT/$i.log"; }
done
echo "check-gles-race: $BAD of $N processes died"
[[ $BAD == 0 ]]
