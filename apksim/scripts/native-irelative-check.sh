#!/bin/bash
# macOS arm64. Build the fixture on demand when an Android NDK is installed.
set -euo pipefail
cd "$(dirname "$0")/.."
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
ndk="${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -1 || true)}"
if [[ -z "$ndk" ]]; then echo 'Skipping relocation fixtures (no Android NDK)'; exit 0; fi
bin="$(ls -d "$ndk"/toolchains/llvm/prebuilt/*/bin | head -1)"
src=testapks/loader-fixture
out="$(mktemp -d work/irelative.XXXXXX)"
trap 'rm -rf "$out"' EXIT
clang -Inative -dynamiclib "$src/refuseprotect.c" -o "$out/refuse.dylib"
clang -Inative "$src/irelativecheck.c" "$out/refuse.dylib" -o "$out/check"
for mode in indirect packed; do
  flags=(-Wl,--build-id=none)
  if [[ $mode == packed ]]; then flags+=(-Wl,--pack-dyn-relocs=android); fi
  "$bin/aarch64-linux-android29-clang" -O2 -nostdlib -fPIC -shared -Wl,-z,max-page-size=16384 \
    "${flags[@]}" "$src/irelativefixture.c" -o "$out/$mode.so"
  "$out/check" work/runtime/libelfloader.dylib "$out/$mode.so"
  echo "ok: $mode relocations"
done

# A failed protection must leave no published library and allow another load of the same file.
"$out/check" work/runtime/libelfloader.dylib "$out/indirect.so" refuse-read-only
echo "ok: read-only protection failure and retry"

# On a 16 KB Mac, a GOT slot in the code page must be refused before any resolver runs.
# NDK 29 at -O2 folds the constant IFUNC call to "return 23", leaving no relocation to reject.
"$bin/aarch64-linux-android29-clang" -O0 -nostdlib -fPIC -shared -DSHARED_PAGE \
  -Wl,-z,max-page-size=4096 -o "$out/shared.so" "$src/irelativefixture.c"
"$bin/llvm-readelf" -r "$out/shared.so" | grep -q R_AARCH64_IRELATIVE || {
  echo "shared-page fixture has no IRELATIVE relocation" >&2
  exit 1
}
if "$out/check" work/runtime/libelfloader.dylib "$out/shared.so" 2>"$out/error"; then
  echo "expected the shared-page fixture to be refused" >&2
  exit 1
fi
grep 'IRELATIVE target shares a code page' "$out/error"
