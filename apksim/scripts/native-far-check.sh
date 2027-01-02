#!/bin/bash
# macOS arm64. Build the fixture on demand when an Android NDK is installed.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ndk="${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1 || true)}"
if [[ -z "$ndk" ]]; then echo 'Skipping relocation fixtures (no Android NDK)'; exit 0; fi
bin="$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)"
src=testapks/loader-fixture
out="$(mktemp -d work/far.XXXXXX)"
trap 'rm -rf "$out"' EXIT
clang -Inative "$src/farcheck.c" -o "$out/check"
"$bin/aarch64-linux-android29-clang" -O2 -nostdlib -fPIC -shared -Wl,-z,max-page-size=16384 \
  -Wl,--section-start=.early=0x4000,--section-start=.late=0x9000000 -o "$out/far.so" "$src/farfixture.c"
"$out/check" work/runtime/libelfloader.dylib "$out/far.so"
echo "ok: far ARM64 sites"

# With 288 MiB between the banks, an interior site can reach neither.
"$bin/aarch64-linux-android29-clang" -O2 -nostdlib -fPIC -shared -Wl,-z,max-page-size=16384 \
  -Wl,--section-start=.early=0x8500000,--section-start=.late=0x12000000 -o "$out/outside.so" "$src/farfixture.c"
if "$out/check" work/runtime/libelfloader.dylib "$out/outside.so" 2>"$out/error"; then
  echo "expected out-of-range site to be rejected" >&2
  exit 1
fi
grep 'out of branch range' "$out/error"
