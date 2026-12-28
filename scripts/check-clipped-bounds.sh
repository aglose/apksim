#!/bin/bash
# Checks Nodes.normalizeBounds and Nodes.isBoundsOnScreen on a plain JVM (dev.apksim.ClippedBoundsCheck), and verifies
# that accessibility readers under runtime/src/main/java/dev/apksim/ read screen bounds through Nodes.boundsInScreen
# rather than raw AccessibilityNodeInfo.getBoundsInScreen. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$ROOT/work/runtime/android-all-flat.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
"$JDK/bin/java" -cp "$CP" dev.apksim.ClippedBoundsCheck

# Scan every Java source under runtime/src/main/java/dev/apksim/ so any new accessibility reader must go through
# Nodes.boundsInScreen. Explicit exceptions:
# - Nodes.java: implements boundsInScreen.
# - ShadowSimUiAutomation.java: normalizes AccessibilityInteractionClient results (and reads AccessibilityWindowInfo bounds).
# - UiDump.java: reads AccessibilityWindowInfo.getBoundsInScreen for the <window> element (checked separately below).
# - UiaTree.java: hashes raw bounds for change detection only.
bad=0
while IFS= read -r file; do
  rel="${file#"$ROOT/"}"
  case "$rel" in
    runtime/src/main/java/dev/apksim/Nodes.java|\
    runtime/src/main/java/dev/apksim/ShadowSimUiAutomation.java|\
    runtime/src/main/java/dev/apksim/UiDump.java|\
    runtime/src/main/java/dev/apksim/UiaTree.java)
      continue ;;
  esac
  echo "FAIL $rel: calls getBoundsInScreen directly instead of Nodes.boundsInScreen" >&2
  bad=1
done < <(grep -rl "getBoundsInScreen(" "$ROOT/runtime/src/main/java/dev/apksim")
if grep -qE "(^|[^A-Za-z0-9_])n\.getBoundsInScreen\(" "$ROOT/runtime/src/main/java/dev/apksim/UiDump.java"; then
  echo "FAIL runtime/src/main/java/dev/apksim/UiDump.java: calls n.getBoundsInScreen directly instead of Nodes.boundsInScreen" >&2
  bad=1
fi
exit "$bad"
