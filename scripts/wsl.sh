#!/bin/bash
# Build the Linux host in the distribution's own filesystem. The archive supplies the
# same relocated framework and the Linux/x86_64 Robolectric binaries. No Docker daemon.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
dest="${APKSIM_WSL_ROOT:-$HOME/.local/share/apksim-wsl}"
[[ "$(uname -sm)" == "Linux x86_64" ]] || { echo 'This distribution needs x86_64 Linux.' >&2; exit 2; }
if [[ "${1:-}" == setup ]]; then
  cd "$root"
  [[ -f work/apksim.jar ]] || { echo 'Build apksim first or use the Windows zip.' >&2; exit 2; }
  if [[ -n "${2:-}" ]]; then JAVA_HOME="$(realpath -- "$2")"; fi
  if [[ -z "${JAVA_HOME:-}" ]]; then JAVA_HOME="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"; fi
  [[ -x "$JAVA_HOME/bin/javac" ]] && grep -Eq '^JAVA_VERSION="24([.]|")' "$JAVA_HOME/release" || { echo 'Use wsl setup /path/to/linux-jdk-24 or set JAVA_HOME inside WSL.' >&2; exit 2; }
  r="$dest/work/runtime"
  mkdir -p "$r/lib" "$dest/scripts" "$dest/work/experimental"
  cp apksim "$dest/apksim"
  chmod +x "$dest/apksim"
  cp work/apksim.jar "$dest/work/"
  cp work/experimental/*.jar "$dest/work/experimental/"
  cp -R work/runtime/{android-all-flat.jar,fonts,hyphen-data,icu} "$r/"
  temp="$(mktemp -d "$r/libs.XXXXXXXX")"
  trap 'rm -rf "$temp"' EXIT
  for jar in work/runtime/lib/*.jar; do
    [[ "$jar" == */nativeruntime-dist-* ]] || cp "$jar" "$temp/"
  done
  # Replace only this installation's dependencies, leaving APKs, state and caches alone.
  mv "$r/lib" "$temp/old"
  mkdir "$r/lib"
  mv "$temp"/*.jar "$r/lib/"
  if [[ -f work/wsl/libandroid_runtime.so ]]; then
    cp work/wsl/*.so "$r/"
  else
    for jar in work/runtime/lib/{android-all-instrumented-*,nativeruntime-dist-compat-*}.jar; do
      unzip -qoj "$jar" 'native/linux/x86_64/*.so' -d "$r"
    done
  fi
  while read -r f; do
    if [[ -f scripts/$f ]]; then cp "scripts/$f" "$dest/scripts/"; fi
  done < <(grep -v '^#' docker/scripts.list)
  chmod +x "$dest/scripts/"*.sh "$dest/scripts/"*.py
  cc=(gcc -O2 -shared -fPIC -D_GNU_SOURCE -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux" -Wl,-z,defs)
  "${cc[@]}" -o "$r/libelfloader.so" native/elfloader.c native/linux/bionic_linux.c native/bionic_{common,signals,libc,fts,wchar}.c \
    native/linux/jnibridge_linux.c native/{jnigraphics,nativegl,externaltex,hwbuffer,assets,alooper,atrace,sharedmem,crashnotes,rawsyscalls,nativeactivity}.c -ldl -lm -lpthread
  "${cc[@]}" -o "$r/librawslot.so" native/linux/rawslot.c
  "${cc[@]}" -o "$r/libheaptrim.so" native/heaptrim.c -ldl
  "${cc[@]}" -U_FORTIFY_SOURCE -D_FORTIFY_SOURCE=0 -fno-delete-null-pointer-checks -o "$r/libdevicepaths.so" native/devicepaths.c -ldl
  "${cc[@]}" -o "$r/libexpatparser.so" native/expatparser.c -lexpat
  "${cc[@]}" -o "$r/libstandby.so" native/standby.c
  gcc -O2 -D_GNU_SOURCE -o "$r/apksim-client" native/apksim-client.c
  "${cc[@]}" -o "$r/libaudioenc.so" native/linux/opusenc_linux.c -ldl
  if pkg-config --exists libavcodec libswscale libavutil; then
    "${cc[@]}" -o "$r/libvtdecoder.so" native/linux/avdecoder_linux.c $(pkg-config --cflags --libs libavcodec libswscale libavutil) -lm
    "${cc[@]}" -o "$r/libsimaudio.so" native/linux/avaudio_linux.c $(pkg-config --cflags --libs libavcodec libavutil) -lm -ldl
  fi
  if pkg-config --exists openh264; then "${cc[@]}" -o "$r/libh264enc.so" native/linux/h264enc_linux.c -ldl; fi
  if pkg-config --exists vpx; then "${cc[@]}" -o "$r/libvp9enc.so" native/linux/vp9enc_linux.c -ldl; fi
  printf '%s\n' "$JAVA_HOME" > "$dest/work/linux-jdk"
  echo "WSL runtime built at $dest"
  exit 0
fi
[[ -x "$dest/apksim" && -s "$dest/work/linux-jdk" ]] || { echo 'Run apksim.ps1 wsl setup first.' >&2; exit 2; }
read -r JAVA_HOME < "$dest/work/linux-jdk"
export JAVA_HOME EGL_PLATFORM="${EGL_PLATFORM:-surfaceless}" APKSIM_STANDBY=0
export PATH="$JAVA_HOME/bin:$dest/scripts:$PATH"
# The shell receives argv directly. Translate drive paths, including future output
# files. WSL inherits the PowerShell working directory for relative arguments.
args=()
literal=0
for a in "$@"; do
  if ((literal)); then literal=$((literal - 1))
  elif [[ "$a" == -e ]]; then literal=2
  elif [[ "$a" == --jvm || "$a" == --network-redact || "$a" == --bundles-redact ]]; then literal=1
  elif [[ "$a" =~ ^[A-Za-z]:[\\/] ]]; then a="$(wslpath -u "$a")"
  elif [[ "$a" == *\\* && "$a" != -* ]]; then a="${a//\\//}"
  fi
  args+=("$a")
done
if [[ "${args[0]:-}" == sandbox ]]; then exec /bin/bash "$root/scripts/wsl-sandbox.sh" "$dest" "${args[@]:1}"; fi
exec "$dest/apksim" "${args[@]}"
