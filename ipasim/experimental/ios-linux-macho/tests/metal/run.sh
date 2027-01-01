#!/bin/bash
# The software processor of graphics on this machine, without the runner and without Objective-C: `tests/metal/run.sh`, a few seconds.
set -euo pipefail
cd "$(dirname "$0")/../.."
CLANG=${CLANG:-clang-18} OUT=${OUT:-build/native-metal}
mkdir -p "$OUT"
flags=(-std=gnu11 -fwrapv -D_GNU_SOURCE -g -O2 -Wall -Wextra -Wno-missing-field-initializers -Wno-psabi -iquote frameworks/System/Metal -iquote runtime)
[ -z "${SANITIZE:-}" ] || flags+=(-fsanitize=address,undefined -fno-sanitize=alignment,float-cast-overflow,shift -fno-sanitize-recover=undefined)
for level in O0 O1 O2 Oz; do  # as LLVM's bitcode for a processor of Apple's, whose layout of memory shaders have too
  "$CLANG" -target arm64-apple-ios15.0 -std=gnu11 -"$level" -ffreestanding -fno-stack-protector -Wno-deprecated-non-prototype -emit-llvm -c -o "$OUT/cases-$level.bc" tests/metal/llvm_cases.c
done
"$CLANG" -c -emit-llvm -O0 -Wno-override-module -o "$OUT/wrong.bc" tests/metal/wrong.ll
"$CLANG" "${flags[@]}" -o "$OUT/test" tests/metal/*.c frameworks/System/Metal/gpu_*.c runtime/blocks.c -lm -lpthread
# With SANITIZE=1 also a number of rounds of tests/metal/fuzz.c, which says what else can be set: FUZZ=0 for none.
export FUZZ=${FUZZ-$([ -z "${SANITIZE:-}" ] && echo 0 || echo 600)}
[ -z "${FUZZ_SECONDS:-}" ] || unset FUZZ
# SPEED=1: how long full screens take.
# XCODE_FIXTURES: a folder of the packages that Xcode made of swift/fixtures; their compiled shaders are tested as well.
made=
if [ -n "${XCODE_FIXTURES:-}" ]; then
  made=$OUT/compiled
  rm -rf "$made"
  mkdir -p "$made"
  # A missing unzip used to look like every package had no shaders. Only a missing member
  # is optional. A bad package or an explicitly requested set with no libraries must fail.
  python3 - "$XCODE_FIXTURES" "$made" <<'PYTHON'
import pathlib
import sys
import zipfile

fixtures, out = map(pathlib.Path, sys.argv[1:])
count = 0
for package in sorted(fixtures.glob("*.ipa")):
    with zipfile.ZipFile(package) as archive:
        for lib in ("default", "ios12", "ios13", "ios14"):  # ShaderOld11 includes the older versions
            member = f"Payload/{package.stem.split('-', 1)[0]}.app/{lib}.metallib"
            try:
                data = archive.read(member)
            except KeyError:
                continue
            suffix = "" if lib == "default" else "-" + lib
            (out / f"{package.stem}{suffix}.metallib").write_bytes(data)
            count += 1
if not count:
    sys.exit(f"No compiled Metal libraries found in XCODE_FIXTURES={fixtures}")
print(f"{count} compiled Metal libraries from Xcode")
PYTHON
fi
"$OUT/test" "$OUT" ${made:+"$made"}
