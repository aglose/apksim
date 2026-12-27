#!/bin/bash
# Checks Nodes.normalizeBounds and Nodes.isBoundsOnScreen on a plain JVM (dev.apksim.ClippedBoundsCheck), and verifies
# that accessibility readers under runtime/src/main/java/dev/apksim/ read screen bounds through Nodes.boundsInScreen
# rather than raw AccessibilityNodeInfo.getBoundsInScreen. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$ROOT/work/runtime/android-all-flat.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
"$JDK/bin/java" -cp "$CP" dev.apksim.ClippedBoundsCheck

# Nodes.java itself calls info.getBoundsInScreen inside boundsInScreen; UiaTree.java hashes raw bounds for change
# detection; ShadowSimUiAutomation.java normalizes AccessibilityInteractionClient's own results (and reads window
# bounds); UiDump.java reads AccessibilityWindowInfo.getBoundsInScreen for the window element.
bad=0
for f in A11yAudit.java Autofill.java InspectCompose.java Journey.java ScreenReader.java ScreenReaderTree.java Selector.java; do
  if grep -q "getBoundsInScreen(" "$ROOT/runtime/src/main/java/dev/apksim/$f"; then
    echo "FAIL runtime/src/main/java/dev/apksim/$f: calls getBoundsInScreen directly instead of Nodes.boundsInScreen" >&2
    bad=1
  fi
done
if grep -qE "(^|[^A-Za-z0-9_])n\.getBoundsInScreen\(" "$ROOT/runtime/src/main/java/dev/apksim/UiDump.java"; then
  echo "FAIL runtime/src/main/java/dev/apksim/UiDump.java: calls n.getBoundsInScreen directly instead of Nodes.boundsInScreen" >&2
  bad=1
fi
exit "$bad"
