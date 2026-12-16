#!/bin/bash
# Checks how serve's Opus sound cuts a track into packets (dev.apksim.video.OpusTap, with a stand-in encoder, so no
# Opus library is needed): the resampler to 48 kHz on tones (count, phase, SINAD), a packet per 20 ms frame timed from
# the first chunk less the encoder's lookahead, chunks within 30 ms joined, a jump moving the times without silence put
# in, the end of a sound held while the track writes and sent padded once quiet and late, then a frame of silence when
# the encoder's lookahead still holds its last samples, 48 kHz mono as given. Exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.video.OpusTapCheck
