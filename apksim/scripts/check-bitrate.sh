#!/bin/bash
# Checks serve's adaptive H.264 bitrate state machine (dev.apksim.serve.BitrateAdaptor) on a simulated clock:
# ramp-up on a healthy link, step-down on queuing delay or byte-budget pressure before drops, two-rung drop on a
# non-stalled keyframe drop, stall immunity, probe backoff and recovery. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.serve.BitrateAdaptorCheck
