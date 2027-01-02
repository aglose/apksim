#!/bin/bash
# Does a Vulkan library draw on this Mac's GPU without a window? A feasibility check (docs/internals/rendering.md "Vulkan for the ART
# engine"): nothing in apksim uses Vulkan. Needs the command line tools and an Android NDK (its Vulkan headers and glslc).
#   scripts/art-vulkan-probe.sh [LIBRARY...]     default: the Vulkan libraries of the SDK's emulator
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ndk="$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1)"
[[ -n "$ndk" ]] || { echo "art-vulkan-probe.sh: no NDK in $sdk" >&2; exit 2; }
out="$(mktemp -d)"
trap 'rm -r "$out"' EXIT
printf '#version 450\nvoid main() { vec2 p[3] = vec2[](vec2(-1, -1), vec2(-1, 1), vec2(1, 1)); gl_Position = vec4(p[gl_VertexIndex], 0, 1); }\n' > "$out/t.vert"
printf '#version 450\nlayout(location = 0) out vec4 c; void main() { c = vec4(0, 1, 0, 1); }\n' > "$out/t.frag"
glslc=""
for g in "$(command -v glslc || true)" "$sdk"/ndk/*/shader-tools/darwin-x86_64/glslc; do  # NDK 30.0.16248370's crashes
  if [[ -x "$g" ]] && "$g" "$out/t.vert" -o "$out/t.spv" 2>/dev/null; then glslc="$g"; break; fi
done
[[ -n "$glslc" ]] || { echo "art-vulkan-probe.sh: no glslc that works" >&2; exit 2; }
for s in vert frag; do
  { echo "static const uint32_t $s[] ="; "$glslc" -mfmt=c "$out/t.$s" -o -; echo ";"; } > "$out/$s.h"
done
mkdir "$out/include"
for d in vulkan vk_video; do ln -s "$ndk/toolchains/llvm/prebuilt/darwin-x86_64/sysroot/usr/include/$d" "$out/include/$d"; done
clang -O1 -I"$out" -I"$out/include" native/vulkanprobe.c -o "$out/probe"
[[ $# -gt 0 ]] || set -- "$sdk"/emulator/lib64/vulkan/lib{MoltenVK,vulkan_kosmickrisp}.dylib
for lib in "$@"; do
  echo "== ${lib##*/}"
  "$out/probe" "$lib" || echo "(exit $?)"
done
