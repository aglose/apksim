#!/bin/bash
# Writes src/main/res/raw/pattern.h264, the clip ClipEncoder sends (committed: rerun only to change it). Needs an ffmpeg
# with libx264. 30 frames at 15 fps, as a camera's live stream: baseline (no B-frames), BT.709 limited range, a key
# frame a second with its parameter sets. Four quarters, red, green, blue and yellow, and a white square that moves
# 20 pixels a frame along the top.
set -euo pipefail
cd "$(dirname "$0")"
q() { echo "drawbox=x=$1:y=$2:w=320:h=180:color=$3:t=fill"; }
ffmpeg -loglevel error -y -f lavfi -i "color=black:s=640x360:r=15:d=2,format=gbrp,$(q 0 0 0xff0000),$(q 320 0 0x00ff00),$(q 0 180 0x0000ff),$(q 320 180 0xffff00)" \
  -f lavfi -i "color=white:s=40x40:r=15:d=2,format=gbrp" \
  -filter_complex "[0][1]overlay=x=20*n:y=0:format=gbrp,scale=out_color_matrix=bt709:out_range=tv,format=yuv420p" \
  -c:v libx264 -profile:v baseline -preset veryslow -crf 23 -x264-params keyint=15:scenecut=0:repeat-headers=1:aud=1 -bsf:v h264_mp4toannexb -f h264 \
  src/main/res/raw/pattern.h264
