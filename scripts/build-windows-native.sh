#!/bin/bash
# Use x64 MinGW-w64 GCC in MSYS2, or cross compile with the Windows JDK headers.
set -euo pipefail
cd "$(dirname "$0")/.."
cc="${WINDOWS_CC:-x86_64-w64-mingw32-gcc}"
jdk="${WINDOWS_JDK:-${JAVA_HOME:?set WINDOWS_JDK to the Windows JDK}}"
r=work/runtime
mkdir -p "$r" work/windows
python3 scripts/windows-jni.py "$jdk/include/jni.h" > work/windows/tables.h
python3 scripts/windows-imports.py > work/windows/imports.h
python3 scripts/windows-gl.py > work/windows/entries.h
common=(-O2 -static-libgcc -I"$jdk/include" -I"$jdk/include/win32" -Iwork/windows)
# GCC 14 cannot generate SEH prologues for functions that cross the calling conventions.
"$cc" "${common[@]}" -fno-asynchronous-unwind-tables -fno-unwind-tables -shared -static \
  native/elfloader.c native/assets.c native/atrace.c native/jnigraphics.c native/nativegl.c native/alooper.c native/windows/graphics.c native/windows/{bionic,bridge}.c native/windows/entries.S -lbcrypt -lws2_32 -liphlpapi -lsynchronization -lwinpthread -o "$r/libelfloader.dll"
if [[ -n "${WINDOWS_CODECS:-}" ]]; then
  lib="$WINDOWS_CODECS"
  shared=("${common[@]}" -shared -I"$lib/include" -L"$lib/lib")
  "$cc" "${shared[@]}" native/linux/avdecoder_linux.c -lswscale -lavcodec -lavutil -o "$r/libvtdecoder.dll"
  "$cc" "${shared[@]}" native/linux/avaudio_linux.c -lavcodec -lavutil -lopus -lwinpthread -o "$r/libsimaudio.dll"
  "$cc" "${shared[@]}" native/linux/opusenc_linux.c -lopus -lwinpthread -o "$r/libaudioenc.dll"
  cp "$lib/bin/"{avcodec-61,avutil-59,swscale-8}.dll "$("$cc" -print-file-name=libwinpthread-1.dll)" "$r/"
fi
