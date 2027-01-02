#!/bin/bash
# Checks the app times of the window's touches (dev.apksim.WindowTimes) on a simulated clock: a gesture keeps the time
# between its events through a stall, a click the window kept for itself changes nothing later, taps keep their distance,
# and a merged move's history is thinned (dev.apksim.WindowTimesCheck). Exits 1 if any check fails. Needs work/apksim.jar
# (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.WindowTimesCheck
