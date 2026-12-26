#!/bin/bash
# Checks that a network recording's file, which a save makes from the last one's bytes and what is new, is byte for byte
# what encoding all of it gives (dev.apksim.net.HarSaveCheck, docs/internals/network.md "Saving a recording"): random runs
# of exchanges, WebSocket messages and saves, with the file spoiled, replaced or deleted in between and saves that fail.
#   scripts/check-har-save.sh [SEED]    # the seed a failed run printed
# Needs work/apksim.jar (scripts/build.sh). Exits 1 on any failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.net.HarSaveCheck "$@"
