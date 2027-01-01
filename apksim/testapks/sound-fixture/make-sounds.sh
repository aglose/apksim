#!/bin/bash
# Makes res/raw: a steady tone in each container and codec, each of its own pitch (scripts/sound-check.py has the list).
# Needs ffmpeg with libvorbis, libopus, libmp3lame and libx264. The files are committed.
set -euo pipefail
cd "$(dirname "$0")/res/raw"
tone() { ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=$1:sample_rate=$2:duration=$3,volume=3" "${@:4}"; }
tone 500 22050 3 -ac 1 -c:a pcm_s16le -bitexact wav.wav
tone 600 44100 3 -ac 2 -c:a libmp3lame -b:a 64k -bitexact mp3.mp3
tone 700 44100 3 -ac 2 -c:a libvorbis -q:a 1 -bitexact vorbis.ogg
tone 800 48000 3 -ac 1 -c:a libopus -b:a 32k -bitexact opus.opus
tone 900 44100 3 -ac 2 -c:a aac -b:a 64k -bitexact aac.m4a
tone 1000 48000 3 -f lavfi -i "color=c=navy:s=64x64:r=10:d=3" -c:v libx264 -preset veryslow -c:a aac -b:a 48k -bitexact movie.mp4
tone 1100 22050 0.5 -ac 1 -c:a pcm_s16le -bitexact short_wav.wav
tone 1200 32000 0.8 -ac 1 -c:a libvorbis -q:a 1 -bitexact effect_ogg.ogg
# A beat of 0.1 s every half a second, for a loop's length, a track that begins 0.6 s into its file, and one with a hole from 0.5 to 1.1 s.
ffmpeg -v error -y -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=0.5" -af "volume=enable='gt(t,0.1)':volume=0" -ac 1 -c:a libmp3lame -b:a 64k beat.mp3
ffmpeg -v error -y -f lavfi -i "sine=frequency=1100:sample_rate=48000:duration=0.5" -af "volume=enable='gt(t,0.1)':volume=0" -ac 1 -c:a libopus -b:a 48k -bitexact beat_opus.opus
ffmpeg -v error -y -f lavfi -i "sine=frequency=1100:sample_rate=44100:duration=0.5" -af "volume=enable='gt(t,0.1)':volume=0" -ac 1 -c:a libmp3lame -b:a 64k -map_metadata -1 -fflags +bitexact beat_mp4.mp4
ffmpeg -v error -y -itsoffset 0.6 -i aac.m4a -t 1.6 -c:a copy -map_metadata -1 -fflags +bitexact late.m4a
ffmpeg -v error -y -f lavfi -i "sine=frequency=1000:sample_rate=48000:duration=2,volume=3" -af "aselect='lt(t,0.5)+gte(t,1.1)'" -c:a aac -b:a 64k -map_metadata -1 -fflags +bitexact hole.m4a
# And one of 1.5 s whose edit list says that 0.6 s are played.
tone 800 48000 1.5 -ac 1 -c:a aac -b:a 32k -bitexact cut.m4a
python3 - <<'PY'
b = bytearray(open("cut.m4a", "rb").read())
at = b.index(b"elst") + 12
assert int.from_bytes(b[at:at + 4], "big") == 1500
b[at:at + 4] = (600).to_bytes(4, "big")
open("cut.m4a", "wb").write(b)
PY
tone 1300 48000 3 -ac 1 -c:a libopus -b:a 32k -bitexact webm.webm
tone 1400 22050 3 -ac 1 -sample_fmt s16 -bitexact flac.flac
ls -l
# For MediaProbeCheck alone: a rising tone at 8 kbit/s, whose frames lean on many before them, and Opus in an MP4.
cd ../../files
ffmpeg -v error -y -f lavfi -i "aevalsrc='0.4*sin(2*PI*(200*t+300*t*t))':s=22050:d=3" -ac 1 -c:a libmp3lame -b:a 8k -map_metadata -1 low.mp3
tone 800 48000 1 -ac 1 -c:a libopus -b:a 24k -bitexact opus.mp4
# Two channels that differ, in frames of several kinds; the same at 24 bits, with
# something in the lowest 8; and each way to keep one of them, or the middle, and the difference.
both="aevalsrc=0.3*sin(2*PI*(200*t+900*t*t))+0.1*random(0)*lt(mod(t\\,0.2)\\,0.05)|0.3*sin(2*PI*(200*t+900*t*t))*lt(t\\,0.3)+0.02*random(1):s=44100:d=0.6"
ffmpeg -v error -y -f lavfi -i "$both" -sample_fmt s16 -bitexact stereo.flac
ffmpeg -v error -y -i stereo.flac -c copy -bitexact flac.mp4
ffmpeg -v error -y -i stereo.flac -t 0.1 -ar 96000 -c:a flac -sample_fmt s16 -bitexact high.mp4
ffmpeg -v error -y -i stereo.flac -f s16le - | python3 -c "
import random, sys
random.seed(1)
b = sys.stdin.buffer.read()
sys.stdout.buffer.write(b''.join(bytes((0, random.randrange(256))) + b[i:i + 2] for i in range(0, len(b), 2)))" |
  ffmpeg -v error -y -f s32le -ar 44100 -ac 2 -i - -sample_fmt s32 -bits_per_raw_sample 24 -bitexact deep.flac
for way in left_side right_side mid_side; do
  ffmpeg -v error -y -i stereo.flac -t 0.1 -sample_fmt s16 -ch_mode $way -bitexact $way.flac
done
