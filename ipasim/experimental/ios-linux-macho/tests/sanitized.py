#!/usr/bin/env python3
"""Runs an app's test with one of the part libraries (build.py's PARTS) built with address and undefined-behaviour sanitizers.

The library's reads and writes ask the address sanitizer of this machine, which the runner gets with LD_PRELOAD, so all memory
that the runner and the library allocate is watched. What is on the stack and in globals is not. Undefined behaviour stops
the app with a trap. It needs clang with its sanitizers' libraries, and what build.py makes of the host, the frameworks and the app.
build.py's own folder stays as it is. CHECK_PART, CHECK_ROUNDS and the like get to the app:

    CHECK_PART=3 CHECK_ROUNDS=20000 CHECK_SEED=1 tests/sanitized.py ModelIO CheckModelIO     the readers of .obj, .mtl, .stl and .ply
"""

import concurrent.futures
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import build  # noqa: E402

FLAGS = ["-O1", "-g", "-w", "-fno-omit-frame-pointer", "-fsanitize=address,undefined", "-fsanitize-trap=undefined",
         *(x for o in ("instrumentation-with-call-threshold=0", "stack=0", "globals=0") for x in ("-mllvm", "-asan-" + o))]
# The compiler has the library call these; they go to the machine's sanitizer by the names that the loader looks up in the host.
IN_LIBRARY = """
typedef unsigned long U;
extern void apx_san_load(U, U), apx_san_store(U, U);
extern void *apx_san_memcpy(void *, const void *, U), *apx_san_memmove(void *, const void *, U), *apx_san_memset(void *, int, U);
#define N(n) void __asan_load##n(U a) { apx_san_load(a, n); } void __asan_store##n(U a) { apx_san_store(a, n); }
N(1) N(2) N(4) N(8) N(16)
void __asan_loadN(U a, U n) { apx_san_load(a, n); }
void __asan_storeN(U a, U n) { apx_san_store(a, n); }
void *__asan_memcpy(void *a, const void *b, U n) { return apx_san_memcpy(a, b, n); }
void *__asan_memmove(void *a, const void *b, U n) { return apx_san_memmove(a, b, n); }
void *__asan_memset(void *a, int c, U n) { return apx_san_memset(a, c, n); }
void __asan_handle_no_return(void) {}
void __asan_init(void) {}
void __asan_version_mismatch_check_v8(void) {}
"""
IN_HOST = """
#include <fcntl.h>
#include <stdlib.h>
#include <unistd.h>
typedef unsigned long U;
extern void __asan_loadN(U, U), __asan_storeN(U, U);
extern void *__asan_memcpy(void *, const void *, U), *__asan_memmove(void *, const void *, U), *__asan_memset(void *, int, U);
void apx_san_load(U a, U n) {
  static int told;
  if (!told) told = 1, close(open(getenv("SANITIZED_MARK"), O_CREAT | O_WRONLY, 0600));  // that the library is the one that was made
  __asan_loadN(a, n);
}
void apx_san_store(U a, U n) { __asan_storeN(a, n); }
void *apx_san_memcpy(void *a, const void *b, U n) { return __asan_memcpy(a, b, n); }
void *apx_san_memmove(void *a, const void *b, U n) { return __asan_memmove(a, b, n); }
void *apx_san_memset(void *a, int c, U n) { return __asan_memset(a, c, n); }
"""
# A file is mapped in whole pages: Model I/O's readers get a copy that ends where the file does.
READERS = re.compile(r"(?m)^(- \(BOOL\)_apx(?:Obj|Stl|Ply):\(NSData \*\)data.*\{|static NSDictionary<NSString \*, MDLMaterial \*> \*materials\(NSData \*data, NSString \*folder\) \{)$")
EXACT = "\n  { NSUInteger n_ = data.length; void *p_ = malloc(n_); memcpy(p_, data.bytes, n_); data = [NSData dataWithBytesNoCopy:p_ length:n_ freeWhenDone:YES]; }"


def must(*command):
    code, text = build.run(command)
    if code:
        sys.exit(f"sanitized.py: {command[0]}\n{text[-3000:]}")
    return text


def library(part, to, folder):
    private = [x for q in sorted({h.parent for h in (build.HERE / "frameworks").rglob("*.h")}) for x in ("-iquote", q)]
    within = [x for d in ("runtime", "webengine", "frameworks") for x in ("-I", build.HERE / d)]
    source = build.HERE / "frameworks/System" / part
    names = sorted([*source.glob("*.m"), *source.glob("*.c")])
    if not names:
        sys.exit(f"sanitized.py: there is no part {part}")

    def one(path):
        if path.name == "MDLFiles.m":
            text, count = READERS.subn(lambda m: m[1] + EXACT, path.read_text())
            assert count == 4, "the readers of MDLFiles.m have other names now"
            path = folder / path.name
            path.write_text(text)
        out = folder / (path.name + ".o")
        must(build.tool("clang"), *build.MACHO, *(["-fobjc-arc"] if path.suffix == ".m" else []), *within, *private, *(FLAGS if path.name != "in_library.c" else []), "-c", path, "-o", out)
        return out
    (folder / "in_library.c").write_text(IN_LIBRARY)
    with concurrent.futures.ThreadPoolExecutor(build.JOBS) as pool:
        objects = list(pool.map(one, [*names, folder / "in_library.c"]))
    must(build.tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0", "-dylib", "-fixup_chains", "-undefined", "dynamic_lookup",
         "-install_name", f"/System/Library/Frameworks/{part}.framework/{part}", "-o", to, *objects,
         *(build.OUT / f"ApksimKit-{n}.tbd" for n in build.NEEDS.get(part, ())))


def main():
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    part, apps = sys.argv[1], sys.argv[2:]
    runtime = pathlib.Path(must(build.tool("clang"), "-print-resource-dir").strip()) / "lib/linux/libclang_rt.asan-aarch64.so"
    if not runtime.exists():
        sys.exit(f"sanitized.py: {runtime} is not there")
    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        out, work = folder / "out", folder / "work"
        out.mkdir(), work.mkdir()
        mine = f"ApksimKit-{part}.dylib"
        for path in build.OUT.iterdir():
            if path.name not in (mine, "apksim-ios-linux", "plugins"):  # the sanitizer ends a program that loads a plugin the way the runner does
                if path.suffix == ".dylib":
                    shutil.copy2(path, out)  # the runner looks beside the kit's real place
                else:
                    (out / path.name).symlink_to(path)
        library(part, out / mine, work)
        (work / "in_host.c").write_text(IN_HOST)
        must("cc", "-O1", "-shared", "-fPIC", "-o", work / "in_host.so", work / "in_host.c")
        shutil.copy2(build.OUT / "apksim-ios-linux", out / "apksim-ios-linux.real")
        host = out / "apksim-ios-linux"
        host.write_text(f"#!/bin/sh\nexport SANITIZED_MARK={work}/mark LD_PRELOAD={runtime}:{work}/in_host.so\n"
                        "export ASAN_OPTIONS=detect_leaks=0:handle_segv=0:handle_sigbus=0:handle_abort=0:use_sigaltstack=0:allocator_may_return_null=1:quarantine_size_mb=32\n"
                        f'exec {out}/apksim-ios-linux.real "$@"\n')
        host.chmod(0o755)
        code = subprocess.run([sys.executable, HERE / "run.py", *apps], env={**os.environ, "APKSIM_IOS_BUILD": str(out)}).returncode
        if not (work / "mark").exists():
            sys.exit(f"sanitized.py: nothing of {part} ran with the sanitizers")
        sys.exit(code)


if __name__ == "__main__":
    main()
