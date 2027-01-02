#!/bin/sh
# Makes the clips in Resources/ with ffmpeg (libx264, libx265 and libvpx in it): pictures and tones that ffmpeg draws itself, so they are ours.
# They are in the repository, because the image that builds this app has no ffmpeg. apps/CheckPlayer/check.py serves them, too.
set -eu
cd "$(dirname "$0")/Resources"
rm -f ./*
make() { ffmpeg -hide_banner -loglevel error -nostdin -fflags +bitexact "$@"; }
exact="-flags:v +bitexact -flags:a +bitexact -map_metadata -1"
picture() { echo "testsrc=size=$1:rate=$2:duration=$3"; }
tone() { echo "sine=frequency=440:sample_rate=44100:duration=$1"; }
h264="-c:v libx264 -preset veryslow -crf 40 -pix_fmt yuv420p"

# Pictures first, sound second, with texts, and the headers behind the samples as cameras write them.
make -f lavfi -i "$(picture 160x90 25 3)" -f lavfi -i "$(tone 3)" $exact $h264 -g 25 -c:a aac -b:a 24k -ac 1 -shortest \
  -metadata title='A Small Film' -metadata artist='Nobody' -metadata:s:a:0 language=deu film.mp4
make -f lavfi -i "$(picture 160x90 25 1)" $exact $h264 -movflags +faststart short.mp4
# As a phone held upright records: 160x90 to be turned by 90 degrees.
make -f lavfi -i "$(picture 160x90 30 1)" $exact $h264 plain.mov
make -display_rotation 270 -i plain.mov -c copy $exact turned.mov
rm plain.mov
make -f lavfi -i "$(tone 2)" $exact -c:a aac -b:a 24k -metadata title='A Tone' sound.m4a
make -f lavfi -i "$(tone 2)" $exact -c:a libmp3lame -b:a 32k -metadata title='Another Tone' -id3v2_version 3 sound.mp3
make -f lavfi -i "$(tone 1)" $exact -map 0:a -map 0:a -c:a aac -b:a 24k -metadata:s:a:0 language=eng -metadata:s:a:1 language=deu languages.mp4
make -f lavfi -i "$(tone 1)" $exact -c:a flac sound.flac
make -f lavfi -i "$(picture 160x90 25 1)" $exact -c:v libx265 -x265-params log-level=none:crf=40 -tag:v hvc1 -pix_fmt yuv420p hevc.mp4
make -f lavfi -i "$(picture 160x90 25 1)" $exact -c:v libvpx-vp9 -crf 60 -b:v 0 -pix_fmt yuv420p unknown.mp4
make -f lavfi -i "$(picture 160x90 25 2)" $exact $h264 -g 25 -movflags +frag_keyframe+empty_moov+default_base_moof pieces.mp4
make -f lavfi -i "$(picture 160x90 25 1)" $exact $h264 -encryption_scheme cenc-aes-ctr \
  -encryption_key 000102030405060708090a0b0c0d0e0f -encryption_kid 0f0e0d0c0b0a09080706050403020100 locked.mp4
ls -l
