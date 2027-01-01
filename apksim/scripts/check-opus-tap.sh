#!/bin/bash
# Checks how serve's Opus sound cuts a track into packets (dev.apksim.video.OpusTap, with a stand-in encoder, so no
# Opus library is needed): the resampler to 48 kHz on tones (count, phase, SINAD), a packet per 20 ms frame timed from
# the first chunk less the encoder's lookahead, chunks within 30 ms joined, a jump moving the times without silence put
# in, the end of a sound held while the track writes and sent padded once quiet and played (at most 66.5 ms after its
# time), then a frame of silence when the encoder's lookahead still holds its last samples, 48 kHz mono as given. On
# its thread: an encoder's error closes the stream and the track goes on with a new one, a write queued after its
# track's release opens no encoder, and a release behind a full queue is not dropped; behind another track's slow encoder,
# a stream whose next write is queued goes on, and one with nothing queued ends. Where work/runtime has the
# encoder (libaudioenc), OpusEncoder itself: mono and stereo, closed twice, used after closing. Exits 1 if any check
# fails. Needs work/apksim.jar (scripts/build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" --enable-native-access=ALL-UNNAMED -Dapksim.runtime="$ROOT/work/runtime" -cp "$ROOT/work/apksim.jar" dev.apksim.video.OpusTapCheck
