#!/bin/bash
# Linux x64 cross build. Needs MinGW-w64 POSIX, NASM, make, curl and the Windows JDK.
set -euo pipefail
cd "$(dirname "$0")/.."
export X="$PWD/work/windows"
mkdir -p "$X"
fetch() {
  local path="$X/$1"
  if [[ ! -e "$path" ]]; then curl -fLsS --retry 3 "https://deb.debian.org/debian/pool/main/$2" -o "$path"; fi
  echo "$3  $path" | sha256sum -c -
  tar -xf "$path" -C "$X"
}
fetch ffmpeg.tar.xz f/ffmpeg/ffmpeg_7.1.5.orig.tar.xz de668509caf9e35e3cd162473441fdb29538c6d96ed080292b3cf9e6fc5d558f
fetch opus.tar.gz o/opus/opus_1.5.2.orig.tar.gz 65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1
(
  cd "$X/ffmpeg-7.1.5"
  ./configure --prefix="$X/libs" --enable-cross-compile --cross-prefix=x86_64-w64-mingw32- --arch=x86_64 --target-os=mingw32 \
    --disable-everything --disable-autodetect --disable-programs --disable-doc --disable-network --disable-debug \
    --disable-avdevice --disable-avformat --disable-avfilter --disable-swresample --enable-decoder=h264,hevc,vp9,aac,mp3float \
    --enable-encoder=aac --enable-parser=h264,hevc,vp9,aac,aac_latm,mpegaudio --enable-bsf=vp9_superframe_split \
    --enable-swscale --disable-static --enable-shared --extra-ldflags=-static-libgcc
  make -j4 install
  cd "$X/opus-1.5.2"
  ./configure --prefix="$X/libs" --host=x86_64-w64-mingw32 --disable-doc --disable-extra-programs --disable-shared --enable-static
  make -j4 install
)
cp "$X/opus-1.5.2/COPYING" "$X/opus-LICENSE"
cp "${MINGW_COPYRIGHT:-/usr/share/doc/mingw-w64-common/copyright}" "$X/mingw-copyright"
WINDOWS_CODECS="$X/libs" scripts/build-windows-native.sh
