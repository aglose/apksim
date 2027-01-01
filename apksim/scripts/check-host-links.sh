#!/bin/bash
# Checks where the links an app opens outside itself go (HostLinks), on a plain JVM with no window: told to the tab, waiting
# for the next one (30 s in apksim serve, as long as the process lives in Beam) or dropped, and what the log says of each.
# And that a beamed instance asks the Mac for no share menu or sign-in session (issue 1640). Needs work/apksim.jar
# (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
"$JDK/bin/java" -cp "$CP" dev.apksim.HostLinksCheck
"$JDK/bin/java" -Dapksim.beamSandbox=true -cp "$CP" dev.apksim.HostLinksCheck
