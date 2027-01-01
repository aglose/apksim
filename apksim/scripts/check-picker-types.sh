#!/bin/bash
# Checks the types a file picker offers (ActivityResults.offered): an app's EXTRA_MIME_TYPES replace the intent's "any
# type", so a request for image/heic and video/x-matroska offers only those. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr "\n" ":")"
"$JDK/bin/java" -cp "$CP" dev.apksim.PickerTypesCheck
