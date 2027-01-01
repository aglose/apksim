#!/bin/bash
# Optional Linux Android ABI support for the standalone interpreter. Match docker/Dockerfile's
# loader build, omitting the default framework integration and its process-wide JNI replacements.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $(uname -s) == Linux ]] || { echo "The optional Android ELF bridge needs Linux." >&2; exit 2; }
source scripts/art-jdk.sh
find_art_jdk "$PWD"
jdk="$ART_JDK"
[[ -n "$jdk" ]] || { echo "Set APKSIM_JDK to a JDK 17+ home." >&2; exit 2; }
mkdir -p work
out="$(mktemp work/art-elf.XXXXXXXX)"
trap 'rm -f "$out"' EXIT
"${CC:-cc}" -O2 -shared -fPIC -D_GNU_SOURCE -DAPKSIM_STANDALONE_ART -Wl,-z,defs \
  -I"$jdk/include" -I"$jdk/include/linux" -o "$out" \
  native/elfloader.c native/linux/bionic_linux.c native/bionic_common.c native/bionic_signals.c \
  native/bionic_libc.c native/bionic_fts.c native/bionic_wchar.c native/linux/jnibridge_linux.c \
  native/jnigraphics.c native/nativegl.c native/externaltex.c native/hwbuffer.c native/assets.c native/aconfig.c \
  native/alooper.c native/atrace.c native/sharedmem.c native/crashnotes.c native/rawsyscalls.c \
  native/nativeactivity.c -ldl -lm -lpthread
mv -f "$out" work/art-elf.so
echo "Built work/art-elf.so"
