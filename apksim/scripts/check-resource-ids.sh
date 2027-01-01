#!/bin/bash
# Checks Nodes.isResourceId and InspectTree.isId on a plain JVM (dev.apksim.ResourceIdCheck), and verifies that every
# runtime source file calling Resources.getResource*Name guards lookups with isResourceId so dynamic non-resource view
# ids never reach AssetManager and spam stderr with "Invalid ID 0x...". Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
"$JDK/bin/java" -cp "$CP" dev.apksim.ResourceIdCheck

unguarded=0
while IFS= read -r file; do
  [[ "$file" == *Check.java ]] && continue
  if ! grep -q "isResourceId(" "$file"; then
    echo "FAIL ${file#"$ROOT/"}: calls getResource*Name without an isResourceId(...) guard" >&2
    unguarded=1
  fi
done < <(grep -rlE "getResource(Name|EntryName|TypeName|PackageName)\(" "$ROOT/runtime/src/main/java/dev/apksim")
exit "$unguarded"
