#!/usr/bin/env python3
"""Regression check for incremental native builds in scripts/build-native.sh.

Runs Suite A everywhere (including Linux CI quick-checks) with a stand-in clang/xcrun and
synthetic native sources to deterministically verify:
  - clean build vs unchanged rebuild (0 compiler/linker calls)
  - single-source edits (single-file and multi-file targets)
  - shared-header, transitive-header, .m-include, and JDK-header edits
  - flag, compiler-version, SDK-path, SDK-version, and recipe changes
  - missing output file recovery
  - --clean and FORCE=1
  - atomic publication by rename (new inode, open fd on old output unaffected)
  - forced compiler failure (non-zero exit, prior output preserved, no temp files, no fresh stamp)
  - incremental vs clean output equivalence

On macOS with real clang/xcrun/nm, also runs Suite B on a disposable copy of the real native/
sources and checks nm -gU exported symbol equivalence against a clean build.

Usage: python3 scripts/build-native-check.py [--no-real]
"""
from __future__ import annotations
import argparse
import fcntl
import hashlib
import json
import os
import platform
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

ALL_TARGETS = [
    "libsimwindow.dylib",
    "libelfloader.dylib",
    "libartelf.dylib",
    "libgpushader.dylib",
    "libartmetal.dylib",
    "libglcache.dylib",
    "libvtdecoder.dylib",
    "libh264enc.dylib",
    "libsimaudio.dylib",
    "libaudioenc.dylib",
    "libwebview.dylib",
    "libpdf.dylib",
    "apksim-jsengine",
    "libstandby.dylib",
    "apksim-client",
    "libheaptrim.dylib",
    "libsharedsurface.dylib",
    "libthreadqos.dylib",
    "libhwuipatch.dylib",
    "libloopback.dylib",
    "libdevicepaths.dylib",
    "libexpatparser.dylib",
    "apksim-shell",
]

NON_JNI_TARGETS = {"libartmetal.dylib", "libglcache.dylib", "apksim-client", "libloopback.dylib", "apksim-jsengine", "apksim-shell"}

ALL_SOURCES = [
    "simwindow.m", "canvas.m", "agentsession.m",
    "aaudio.c", "elfloader.c", "bionic.c", "bionic_common.c", "bionic_signals.c",
    "bionic_libc.c", "bionic_fts.c", "bionic_sys.c", "bionic_wchar.c", "bionic_net.c",
    "bionic_events.c", "bionic_inotify.c", "jnibridge.c", "jnigraphics.c", "nativegl.c",
    "msaaresolve.c", "externaltex.c", "hwbuffer.c", "assets.c", "aconfig.c", "alooper.c",
    "atrace.c", "sharedmem.c", "crashnotes.c", "rawsyscalls.c", "nativeactivity.c", "artbridge.c",
    "gpushader.m", "artmetal.m", "glcache.m", "videotoolbox.m", "h264enc.m", "audio.m", "opusenc.m",
    "webview.m", "pdf.m", "jsengine.c", "standby.c", "apksim-client.c", "heaptrim.c", "sharedsurface.m",
    "threadqos.c", "hwuipatch.c", "loopback.c", "devicepaths.c", "expatparser.c",
    "shell.m", "surfaceclient.m",
]

FAILS = 0


def check(cond: bool, msg: str) -> None:
    global FAILS
    if cond:
        print(f"ok   {msg}")
    else:
        print(f"FAIL {msg}")
        FAILS += 1


FAKE_XCRUN = """#!/usr/bin/env python3
import os, sys
arg = sys.argv[1] if len(sys.argv) > 1 else ""
if arg == "--show-sdk-path":
    print(os.environ.get("FAKE_SDK_PATH", "/fake/sdk/MacOSX26.1.sdk"))
elif arg == "--show-sdk-version":
    print(os.environ.get("FAKE_SDK_VERSION", "26.1"))
else:
    sys.stderr.write(f"fake xcrun: unexpected args {sys.argv[1:]}\\n")
    sys.exit(2)
"""

FAKE_CLANG = """#!/usr/bin/env python3
import hashlib, json, os, re, sys

args = sys.argv[1:]
if "--version" in args:
    print(os.environ.get("FAKE_CC_VERSION", "Fake clang version 17.0.0\\nInstalledDir: /fake/toolchain/usr/bin"))
    sys.exit(0)

out_path = None
dep_path = None
compile_only = False
include_dirs = []
inputs = []
flags = []
i = 0
while i < len(args):
    a = args[i]
    if a == "-o":
        out_path = args[i + 1]
        i += 2
    elif a == "-MF":
        dep_path = args[i + 1]
        i += 2
    elif a in ("-MD", "-MMD"):
        i += 1
    elif a == "-c":
        compile_only = True
        i += 1
    elif a == "-install_name":
        flags.extend([a, args[i + 1]])
        i += 2
    elif a == "-framework":
        flags.extend([a, args[i + 1]])
        i += 2
    elif a.startswith("-I"):
        inc = a[2:] if len(a) > 2 else args[i + 1]
        include_dirs.append(inc)
        flags.append("-I" + inc)
        i += 1 if len(a) > 2 else 2
    elif a.startswith("-"):
        flags.append(a)
        i += 1
    else:
        inputs.append(a)
        i += 1

log_path = os.environ.get("FAKE_CC_LOG")
mode = "compile" if compile_only else ("link" if inputs and all(p.endswith(".o") for p in inputs) else "single")
if log_path:
    rec = {
        "mode": mode,
        "inputs": [os.path.basename(p) for p in inputs],
        "out": os.path.basename(out_path or ""),
        "flags": flags,
    }
    with open(log_path, "a", encoding="utf-8") as lf:
        lf.write(json.dumps(rec) + "\\n")

fail_on = {x for x in os.environ.get("FAKE_FAIL_SOURCE", "").split(",") if x}
for p in inputs:
    if os.path.basename(p) in fail_on:
        # Write a partial temp file before failing to verify build-native.sh cleans it up.
        if out_path:
            with open(out_path, "wb") as f:
                f.write(b"CORRUPT-PARTIAL")
        sys.stderr.write(f"fake clang: forced failure on {os.path.basename(p)}\\n")
        sys.exit(1)

deps = []
seen = set()

def scan(path):
    norm = os.path.normpath(path)
    if norm in seen:
        return
    seen.add(norm)
    deps.append(norm)
    if norm.endswith(".o"):
        return
    with open(norm, "r", encoding="utf-8") as f:
        text = f.read()
    cur_dir = os.path.dirname(norm)
    for m in re.finditer(r'^\\s*#(?:include|import)\\s+([<"])([^>"]+)[>"]', text, re.M):
        kind, name = m.group(1), m.group(2)
        search = ([cur_dir] if kind == '"' else []) + include_dirs
        for d in search:
            cand = os.path.normpath(os.path.join(d, name))
            if os.path.isfile(cand):
                scan(cand)
                break

for p in inputs:
    scan(p)

if dep_path:
    # Include a fake SDK header as well to exercise SDK-prefix filtering.
    sdk_hdr = os.path.join(os.environ.get("FAKE_SDK_PATH", "/fake/sdk/MacOSX26.1.sdk"), "usr/include/stdio.h")
    def esc(s):
        return s.replace("\\\\", "\\\\\\\\").replace(" ", "\\\\ ").replace("$", "$$")
    entries = [esc(d) for d in deps] + [esc(sdk_hdr)]
    with open(dep_path, "w", encoding="utf-8") as df:
        df.write(f"{esc(out_path)}: \\\\\\n  " + " \\\\\\n  ".join(entries) + "\\n")

h = hashlib.sha256()
h.update(os.environ.get("FAKE_CC_VERSION", "").encode())
h.update(b"\\0")
h.update(os.environ.get("FAKE_SDK_PATH", "").encode())
h.update(b"\\0")
h.update(os.environ.get("FAKE_SDK_VERSION", "").encode())
h.update(b"\\0")
h.update("\\0".join(flags).encode())
h.update(b"\\0")
for d in deps:
    h.update(os.path.basename(d).encode())
    h.update(b":")
    h.update(open(d, "rb").read())
    h.update(b"\\0")

with open(out_path, "wb") as f:
    f.write(f"FAKEBIN:{mode}:{h.hexdigest()}\\n".encode())
os.chmod(out_path, 0o755)

# Optional mid-compile edit hook: mutate a dependency AFTER reading it to simulate an editor save mid-compile.
race_targets = {x for x in os.environ.get("FAKE_EDIT_AFTER_READ", "").split(",") if x}
if race_targets:
    for d in deps:
        if os.path.basename(d) in race_targets:
            with open(d, "a", encoding="utf-8") as rf:
                rf.write("// mid-compile edit\\n")
"""


def write_exec(path: str, text: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(path, 0o755)


def snapshot_inodes(runtime_dir: str) -> dict[str, int]:
    return {t: os.stat(os.path.join(runtime_dir, t)).st_ino for t in ALL_TARGETS}


def snapshot_hashes(runtime_dir: str) -> dict[str, str]:
    out = {}
    for t in ALL_TARGETS:
        p = os.path.join(runtime_dir, t)
        out[t] = hashlib.sha256(open(p, "rb").read()).hexdigest()
    return out


def temp_files_in(runtime_dir: str) -> list[str]:
    return [f for f in os.listdir(runtime_dir) if ".tmp." in f or f.endswith(".new")]


def run_suite_a() -> None:
    with tempfile.TemporaryDirectory(prefix="apksim-native-check-a-") as td:
        repo = os.path.join(td, "repo")
        jdk = os.path.join(td, "jdk")
        fake_bin = os.path.join(td, "bin")
        log_path = os.path.join(td, "cc.log")

        os.makedirs(os.path.join(repo, "scripts"))
        os.makedirs(os.path.join(repo, "native"))
        os.makedirs(os.path.join(jdk, "bin"))
        os.makedirs(os.path.join(jdk, "include", "darwin"))
        shutil.copy2(os.path.join(ROOT, "scripts", "build-native.sh"), os.path.join(repo, "scripts", "build-native.sh"))
        shutil.copy2(os.path.join(ROOT, "scripts", "jdk.sh"), os.path.join(repo, "scripts", "jdk.sh"))
        write_exec(os.path.join(jdk, "bin", "javac"), "#!/bin/sh\nexit 0\n")
        with open(os.path.join(jdk, "release"), "w", encoding="utf-8") as f:
            f.write('JAVA_VERSION="24.0.1"\n')
        with open(os.path.join(jdk, "include", "jni.h"), "w", encoding="utf-8") as f:
            f.write('#include "jni_md.h"\n/* jni v1 */\n')
        with open(os.path.join(jdk, "include", "darwin", "jni_md.h"), "w", encoding="utf-8") as f:
            f.write("/* jni_md v1 */\n")

        write_exec(os.path.join(fake_bin, "xcrun"), FAKE_XCRUN)
        write_exec(os.path.join(fake_bin, "clang"), FAKE_CLANG)
        write_exec(os.path.join(fake_bin, "codesign"), "#!/bin/sh\nexit 0\n")  # the stand-in's output is no program

        # Populate synthetic native sources and headers with realistic dependency shapes.
        nat = os.path.join(repo, "native")
        with open(os.path.join(nat, "transitive_hdr.h"), "w", encoding="utf-8") as f:
            f.write("#define TRANSITIVE_V 1\n")
        with open(os.path.join(nat, "shared_hdr.h"), "w", encoding="utf-8") as f:
            f.write('#include "transitive_hdr.h"\n#define SHARED_V 1\n')
        with open(os.path.join(nat, "elfloader.h"), "w", encoding="utf-8") as f:
            f.write("#define ELFLOADER_H_V 1\n")
        with open(os.path.join(nat, "canvas.h"), "w", encoding="utf-8") as f:
            f.write("#define CANVAS_H_V 1\n")
        with open(os.path.join(nat, "foldanim.m"), "w", encoding="utf-8") as f:
            f.write("// foldanim v1\n")
        with open(os.path.join(nat, "surfaceclient.h"), "w", encoding="utf-8") as f:
            f.write("#define SURFACECLIENT_H_V 1\n")

        includes = {
            "simwindow.m": ['#import "canvas.h"', '#include "foldanim.m"', "#include <jni.h>"],
            "canvas.m": ['#import "canvas.h"', "#include <jni.h>"],
            "agentsession.m": ["#include <jni.h>"],
            "elfloader.c": ['#include "elfloader.h"', "#include <jni.h>"],
            "bionic.c": ['#include "elfloader.h"', '#include "shared_hdr.h"', "#include <jni.h>"],
            "jnibridge.c": ['#include "elfloader.h"', "#include <jni.h>"],
            "standby.c": ['#include "shared_hdr.h"', "#include <jni.h>"],
            "heaptrim.c": ['#include "shared_hdr.h"', "#include <jni.h>"],
            "shell.m": ['#include "surfaceclient.h"'],
            "surfaceclient.m": ['#include "surfaceclient.h"'],
        }
        non_jni_srcs = {"artmetal.m", "glcache.m", "apksim-client.c", "loopback.c", "jsengine.c", "shell.m", "surfaceclient.m"}
        for s in ALL_SOURCES:
            lines = list(includes.get(s, []))
            if s not in includes and s not in non_jni_srcs:
                lines.append("#include <jni.h>")
            lines.append(f"int sym_{s.replace('.', '_').replace('-', '_')}(void) {{ return 1; }}")
            with open(os.path.join(nat, s), "w", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")

        base_env = {
            "PATH": f"{fake_bin}:{os.environ.get('PATH', '/usr/bin:/bin')}",
            "APKSIM_JDK": jdk,
            "FAKE_CC_LOG": log_path,
            "FAKE_SDK_PATH": os.path.join(td, "sdk-26.1"),
            "FAKE_SDK_VERSION": "26.1",
            "FAKE_CC_VERSION": "Fake clang version 17.0.0\nInstalledDir: /fake/toolchain/usr/bin",
        }
        runtime_dir = os.path.join(repo, "work", "runtime")

        def run_build(extra_args=(), extra_env=None):
            if os.path.exists(log_path):
                os.unlink(log_path)
            env = dict(base_env)
            if extra_env:
                env.update(extra_env)
            r = subprocess.run(
                [os.path.join(repo, "scripts", "build-native.sh"), *extra_args],
                cwd=repo,
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            calls = []
            if os.path.exists(log_path):
                with open(log_path, encoding="utf-8") as lf:
                    calls = [json.loads(line) for line in lf if line.strip()]
            return r, calls

        # 1. Clean initial build
        r, calls = run_build()
        check(r.returncode == 0, f"clean build exits 0 (rc={r.returncode}, stderr={r.stderr.strip()})")
        check(all(os.path.isfile(os.path.join(runtime_dir, t)) for t in ALL_TARGETS), "clean build produces all 23 targets")
        check(len(calls) == 68, f"clean build runs 68 compiler/linker invocations (got {len(calls)})")
        check(not temp_files_in(runtime_dir), "clean build leaves no temp files in work/runtime")
        inodes0 = snapshot_inodes(runtime_dir)

        # 2. Unchanged rebuild
        r, calls = run_build()
        check(r.returncode == 0 and len(calls) == 0, f"unchanged rebuild runs 0 invocations (got {len(calls)})")
        check(snapshot_inodes(runtime_dir) == inodes0, "unchanged rebuild preserves all 21 output inodes")

        # 3. Single-source edit (single-file target) + atomic rename check via open fd
        old_threadqos_path = os.path.join(runtime_dir, "libthreadqos.dylib")
        with open(old_threadqos_path, "rb") as held_fd:
            old_bytes = held_fd.read()
            with open(os.path.join(nat, "threadqos.c"), "a", encoding="utf-8") as f:
                f.write("// edit 1\n")
            r, calls = run_build()
            held_fd.seek(0)
            still_old_bytes = held_fd.read()
        inodes1 = snapshot_inodes(runtime_dir)
        new_bytes = open(old_threadqos_path, "rb").read()
        check(r.returncode == 0 and len(calls) == 1 and calls[0]["inputs"] == ["threadqos.c"],
              f"single-source edit (single-file) compiles only threadqos.c (got {calls})")
        changed_targets = {t for t in ALL_TARGETS if inodes1[t] != inodes0[t]}
        check(changed_targets == {"libthreadqos.dylib"}, f"only libthreadqos.dylib inode changed (got {changed_targets})")
        check(still_old_bytes == old_bytes and new_bytes != old_bytes,
              "atomic rename preserves open fd on prior dylib while updating path")

        # 4. Single-source edit inside multi-file target (libelfloader.dylib)
        with open(os.path.join(nat, "bionic_net.c"), "a", encoding="utf-8") as f:
            f.write("// edit 1\n")
        r, calls = run_build()
        inodes2 = snapshot_inodes(runtime_dir)
        modes = sorted(c["mode"] for c in calls)
        check(r.returncode == 0 and modes == ["compile", "compile", "link", "link"]
              and all(c["inputs"] == ["bionic_net.c"] for c in calls if c["mode"] == "compile"),
              f"single-source edit (multi-file) compiles and links it for both loaders (got {calls})")
        changed_targets = {t for t in ALL_TARGETS if inodes2[t] != inodes1[t]}
        check(changed_targets == {"libelfloader.dylib", "libartelf.dylib"}, f"only the two loaders' inodes changed (got {changed_targets})")

        # 5. Shared-header edit (shared_hdr.h -> standby.c, heaptrim.c, bionic.c -> 4 targets)
        with open(os.path.join(nat, "shared_hdr.h"), "a", encoding="utf-8") as f:
            f.write("#define SHARED_V2 2\n")
        r, calls = run_build()
        inodes3 = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes3[t] != inodes2[t]}
        check(r.returncode == 0 and changed_targets == {"libstandby.dylib", "libheaptrim.dylib", "libelfloader.dylib", "libartelf.dylib"},
              f"shared-header edit rebuilds all 4 dependent targets and no others (got {changed_targets})")
        check(len(calls) == 6, f"shared-header edit runs 6 calls (2 single + 2 obj + 2 link, got {len(calls)})")

        # 6. Transitive-header edit (transitive_hdr.h -> shared_hdr.h -> 4 targets)
        with open(os.path.join(nat, "transitive_hdr.h"), "a", encoding="utf-8") as f:
            f.write("#define TRANSITIVE_V2 2\n")
        r, calls = run_build()
        inodes4 = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes4[t] != inodes3[t]}
        check(r.returncode == 0 and changed_targets == {"libstandby.dylib", "libheaptrim.dylib", "libelfloader.dylib", "libartelf.dylib"},
              f"transitive-header edit rebuilds all 4 dependent targets (got {changed_targets})")

        # 6b. .m included by .m (foldanim.m -> simwindow.m -> libsimwindow.dylib)
        with open(os.path.join(nat, "foldanim.m"), "a", encoding="utf-8") as f:
            f.write("// foldanim v2\n")
        r, calls = run_build()
        inodes4b = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes4b[t] != inodes4[t]}
        check(r.returncode == 0 and changed_targets == {"libsimwindow.dylib"} and len(calls) == 2,
              f".m-include edit rebuilds only simwindow.m + libsimwindow.dylib (got {changed_targets}, {len(calls)} calls)")

        # 6c. JDK header edit (jni_md.h -> transitive via jni.h -> all JNI targets, none of non-JNI)
        with open(os.path.join(jdk, "include", "darwin", "jni_md.h"), "a", encoding="utf-8") as f:
            f.write("/* jni_md v2 */\n")
        r, calls = run_build()
        inodes4c = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes4c[t] != inodes4b[t]}
        expected_jni = set(ALL_TARGETS) - NON_JNI_TARGETS
        check(r.returncode == 0 and changed_targets == expected_jni,
              f"JDK transitive header edit rebuilds all JNI targets and skips non-JNI (diff={changed_targets ^ expected_jni})")

        # 7. Flag / SDK / compiler / recipe changes (plus generic CC ignored vs APKSIM_NATIVE_CC honored)
        r, calls = run_build(extra_env={"CC": "nonexistent-cc-must-be-ignored"})
        check(r.returncode == 0 and len(calls) == 0,
              f"generic CC env var is ignored and does not invalidate cache (rc={r.returncode}, calls={len(calls)})")

        r, calls = run_build(extra_env={"APKSIM_NATIVE_CFLAGS": "-DEXTRA_FLAG=1"})
        link_calls = [c for c in calls if c["mode"] == "link"]
        check(r.returncode == 0 and len(calls) == 68, f"APKSIM_NATIVE_CFLAGS change rebuilds all (got {len(calls)})")
        check(bool(link_calls) and all("-DEXTRA_FLAG=1" in c["flags"] for c in link_calls),
              "APKSIM_NATIVE_CFLAGS is also passed to multi-file link steps")
        r, calls = run_build(extra_env={"APKSIM_NATIVE_CFLAGS": "-DEXTRA_FLAG=1"})
        check(r.returncode == 0 and len(calls) == 0, f"repeated build with same flag does 0 work (got {len(calls)})")

        r, calls = run_build(extra_env={"FAKE_SDK_VERSION": "26.2"})
        check(r.returncode == 0 and len(calls) == 68, f"SDK version change rebuilds all (got {len(calls)})")
        r, calls = run_build(extra_env={"FAKE_SDK_PATH": os.path.join(td, "sdk-26.2")})
        check(r.returncode == 0 and len(calls) == 68, f"SDK path change rebuilds all (got {len(calls)})")
        r, calls = run_build(extra_env={"FAKE_CC_VERSION": "Fake clang version 18.0.0\nInstalledDir: /fake/toolchain/usr/bin"})
        check(r.returncode == 0 and len(calls) == 68, f"compiler version change rebuilds all (got {len(calls)})")

        alt_cc = os.path.join(fake_bin, "alt-clang")
        shutil.copy2(os.path.join(fake_bin, "clang"), alt_cc)
        r, calls = run_build(extra_env={"APKSIM_NATIVE_CC": alt_cc})
        check(r.returncode == 0 and len(calls) == 68, f"APKSIM_NATIVE_CC override rebuilds all (got {len(calls)})")

        # Return to base env and test in-script recipe change for one target
        r, _ = run_build()
        check(r.returncode == 0, "restore base env build")
        bn_path = os.path.join(repo, "scripts", "build-native.sh")
        orig_bn = open(bn_path, encoding="utf-8").read()
        edited_bn = orig_bn.replace(
            'Target("libloopback.dylib", ("loopback.c",), ("-O2",), jni=False),',
            'Target("libloopback.dylib", ("loopback.c",), ("-O2", "-DLOCAL_RECIPE=1"), jni=False),',
        )
        assert edited_bn != orig_bn
        with open(bn_path, "w", encoding="utf-8") as f:
            f.write(edited_bn)
        inodes_before_recipe = snapshot_inodes(runtime_dir)
        r, calls = run_build()
        inodes_after_recipe = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes_after_recipe[t] != inodes_before_recipe[t]}
        check(r.returncode == 0 and changed_targets == {"libloopback.dylib"} and len(calls) == 1,
              f"single-target recipe change rebuilds only libloopback.dylib (got {changed_targets}, {len(calls)} calls)")
        with open(bn_path, "w", encoding="utf-8") as f:
            f.write(orig_bn)
        r, _ = run_build()
        check(r.returncode == 0, "restore original recipe")

        # 8. Missing output files (one single-file, one multi-file)
        inodes_before_del = snapshot_inodes(runtime_dir)
        os.unlink(os.path.join(runtime_dir, "libloopback.dylib"))
        os.unlink(os.path.join(runtime_dir, "libelfloader.dylib"))
        r, calls = run_build()
        inodes_after_del = snapshot_inodes(runtime_dir)
        check(r.returncode == 0 and len(calls) == 2 and sorted(c["mode"] for c in calls) == ["link", "single"],
              f"missing outputs rebuild single-file and relink multi-file only (got {calls})")
        untouched = {t for t in ALL_TARGETS if t not in ("libloopback.dylib", "libelfloader.dylib") and inodes_after_del[t] != inodes_before_del[t]}
        check(not untouched, f"missing-output recovery leaves other 20 targets untouched (changed={untouched})")

        # 9. --clean and FORCE=1
        r, calls = run_build(extra_args=("--clean",))
        check(r.returncode == 0 and len(calls) == 68, f"--clean forces all 68 invocations (got {len(calls)})")
        r, calls = run_build(extra_env={"FORCE": "1"})
        check(r.returncode == 0 and len(calls) == 68, f"FORCE=1 forces all 68 invocations (got {len(calls)})")

        # 10. Forced compiler failure (single-file + sibling edit)
        inodes_pre_fail = snapshot_inodes(runtime_dir)
        bytes_pre_fail = {
            t: open(os.path.join(runtime_dir, t), "rb").read()
            for t in ("libstandby.dylib", "libheaptrim.dylib", "libelfloader.dylib")
        }
        stamp_dir = os.path.join(repo, "work", "native-build", "stamps")
        stamps_pre_fail = {
            t: open(os.path.join(stamp_dir, f"{t}.json"), "rb").read()
            for t in ("libstandby.dylib", "libheaptrim.dylib", "libelfloader.dylib")
        }
        with open(os.path.join(nat, "standby.c"), "a", encoding="utf-8") as f:
            f.write("// valid pending edit\n")
        with open(os.path.join(nat, "heaptrim.c"), "a", encoding="utf-8") as f:
            f.write("// will fail\n")
        r, calls = run_build(extra_env={"FAKE_FAIL_SOURCE": "heaptrim.c"})
        check(r.returncode != 0, f"forced compiler failure exits non-zero (rc={r.returncode})")
        check(snapshot_inodes(runtime_dir) == inodes_pre_fail, "forced failure preserves all prior output inodes")
        check(all(open(os.path.join(runtime_dir, t), "rb").read() == b for t, b in bytes_pre_fail.items()),
              "forced failure preserves exact prior output bytes")
        check(not temp_files_in(runtime_dir), f"forced failure leaves no temp files (found {temp_files_in(runtime_dir)})")
        check(all(open(os.path.join(stamp_dir, f"{t}.json"), "rb").read() == b for t, b in stamps_pre_fail.items()),
              "forced failure writes no fresh target stamps")

        # Retry without further edits must rebuild both standby and heaptrim
        r, calls = run_build()
        inodes_post_retry = snapshot_inodes(runtime_dir)
        changed_targets = {t for t in ALL_TARGETS if inodes_post_retry[t] != inodes_pre_fail[t]}
        check(r.returncode == 0 and changed_targets == {"libstandby.dylib", "libheaptrim.dylib"},
              f"retry after failure rebuilds both pending targets (got {changed_targets})")

        # 10b. Forced compiler failure inside multi-file target (bionic.c in libelfloader.dylib)
        elf_ino_pre = os.stat(os.path.join(runtime_dir, "libelfloader.dylib")).st_ino
        elf_bytes_pre = open(os.path.join(runtime_dir, "libelfloader.dylib"), "rb").read()
        elf_stamp_pre = open(os.path.join(stamp_dir, "libelfloader.dylib.json"), "rb").read()
        with open(os.path.join(nat, "bionic.c"), "a", encoding="utf-8") as f:
            f.write("// multi-file fail edit\n")
        r, calls = run_build(extra_env={"FAKE_FAIL_SOURCE": "bionic.c"})
        check(r.returncode != 0, f"multi-file forced failure exits non-zero (rc={r.returncode})")
        check(os.stat(os.path.join(runtime_dir, "libelfloader.dylib")).st_ino == elf_ino_pre
              and open(os.path.join(runtime_dir, "libelfloader.dylib"), "rb").read() == elf_bytes_pre
              and open(os.path.join(stamp_dir, "libelfloader.dylib.json"), "rb").read() == elf_stamp_pre
              and not temp_files_in(runtime_dir),
              "multi-file forced failure preserves output, stamp, and leaves no temp files")
        r, calls = run_build()
        check(r.returncode == 0 and os.stat(os.path.join(runtime_dir, "libelfloader.dylib")).st_ino != elf_ino_pre,
              "retry after multi-file failure rebuilds and publishes libelfloader.dylib")

        # 11. Edit-during-compile race: input edited after compiler reads it must NOT be stamped fresh
        with open(os.path.join(nat, "threadqos.c"), "a", encoding="utf-8") as f:
            f.write("// pre-race edit\n")
        r, calls = run_build(extra_env={"FAKE_EDIT_AFTER_READ": "threadqos.c"})
        check(r.returncode == 0 and len(calls) == 1, f"mid-compile edit (single-file) still succeeds (rc={r.returncode}, calls={len(calls)})")
        r, calls = run_build()
        check(r.returncode == 0 and len(calls) == 1 and calls[0]["inputs"] == ["threadqos.c"],
              f"next build recompiles single-file target after mid-compile edit (got {calls})")
        r, calls = run_build()
        check(r.returncode == 0 and len(calls) == 0, f"subsequent build after race recovery does 0 work (got {len(calls)})")

        with open(os.path.join(nat, "bionic_net.c"), "a", encoding="utf-8") as f:
            f.write("// pre-race multi-file edit\n")
        r, calls = run_build(extra_env={"FAKE_EDIT_AFTER_READ": "bionic_net.c"})
        check(r.returncode == 0 and sorted(c["mode"] for c in calls) == ["compile", "compile", "link", "link"],
              f"mid-compile edit (multi-file) succeeds (rc={r.returncode}, calls={len(calls)})")
        r, calls = run_build()
        check(r.returncode == 0 and sorted(c["mode"] for c in calls) == ["compile", "compile", "link", "link"]
              and all(c["inputs"] == ["bionic_net.c"] for c in calls if c["mode"] == "compile"),
              f"next build recompiles and relinks multi-file target after mid-compile edit (got {calls})")

        # 12. Stale temp file sweep & build lock serialization
        stale_rt_tmp = os.path.join(runtime_dir, ".libstandby.dylib.tmp.999999")
        unrelated_dot = os.path.join(runtime_dir, ".keep")
        stale_obj_tmp = os.path.join(repo, "work", "native-build", "obj", ".libelfloader.dylib__bionic.c.o.tmp.999999")
        for p in (stale_rt_tmp, unrelated_dot, stale_obj_tmp):
            with open(p, "wb") as f:
                f.write(b"stale")
        r, calls = run_build()
        check(r.returncode == 0 and not os.path.exists(stale_rt_tmp) and not os.path.exists(stale_obj_tmp)
              and os.path.exists(unrelated_dot),
              "build sweeps stale .tmp.PID files while leaving unrelated dotfiles intact")
        os.unlink(unrelated_dot)

        lock_path = os.path.join(repo, "work", "native-build", "lock")
        with open(lock_path, "a+") as lf:
            fcntl.flock(lf.fileno(), fcntl.LOCK_EX)
            proc = subprocess.Popen(
                [os.path.join(repo, "scripts", "build-native.sh")],
                cwd=repo,
                env=base_env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )
            time.sleep(0.25)
            still_waiting = proc.poll() is None
            fcntl.flock(lf.fileno(), fcntl.LOCK_UN)
        _, lock_err = proc.communicate(timeout=15)
        check(still_waiting and proc.returncode == 0,
              f"concurrent build waits on work/native-build/lock then succeeds (waited={still_waiting}, rc={proc.returncode}, err={lock_err.strip()})")

        # 13. Incremental vs clean output equivalence
        inc_hashes = snapshot_hashes(runtime_dir)
        shutil.rmtree(os.path.join(repo, "work"))
        r, _ = run_build(extra_args=("--clean",))
        clean_hashes = snapshot_hashes(runtime_dir)
        check(r.returncode == 0 and inc_hashes == clean_hashes,
              "all 21 incremental outputs match a fresh clean build byte-for-byte (stand-in)")


def nm_exports(path: str) -> str:
    return subprocess.check_output(["nm", "-gU", path], text=True)


def run_suite_b_macos() -> None:
    if sys.platform != "darwin" or not (shutil.which("clang") and shutil.which("xcrun") and shutil.which("nm")):
        print("skip macOS real-clang suite (not darwin or clang/xcrun/nm missing)")
        return
    # Verify JDK is available via scripts/jdk.sh before running real clang build.
    probe = subprocess.run(
        ["bash", "-c", 'ROOT="$1"; source "$ROOT/scripts/jdk.sh" && printf "%s" "$JDK"', "_", ROOT],
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    if probe.returncode != 0 or not probe.stdout.strip():
        print("skip macOS real-clang suite (no JDK 24 configured)")
        return

    with tempfile.TemporaryDirectory(prefix="apksim-native-check-mac-") as td:
        repo = os.path.join(td, "repo")
        os.makedirs(os.path.join(repo, "scripts"))
        shutil.copy2(os.path.join(ROOT, "scripts", "build-native.sh"), os.path.join(repo, "scripts", "build-native.sh"))
        shutil.copy2(os.path.join(ROOT, "scripts", "jdk.sh"), os.path.join(repo, "scripts", "jdk.sh"))
        shutil.copytree(
            os.path.join(ROOT, "native"),
            os.path.join(repo, "native"),
            ignore=shutil.ignore_patterns("linux"),
        )
        runtime_dir = os.path.join(repo, "work", "runtime")
        env = dict(os.environ, APKSIM_JDK=probe.stdout.strip())

        def run_real(*extra_args):
            return subprocess.run(
                [os.path.join(repo, "scripts", "build-native.sh"), *extra_args],
                cwd=repo,
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                text=True,
            )

        # 1. Clean real build
        r = run_real("--verbose")
        check(r.returncode == 0, f"macOS real clean build exits 0 (rc={r.returncode})")
        rebuilt_lines = [l for l in r.stdout.splitlines() if l.startswith("rebuilt")]
        check(len(rebuilt_lines) == 23, f"macOS real clean build rebuilds all 23 targets (got {len(rebuilt_lines)})")
        inodes0 = snapshot_inodes(runtime_dir)

        # 2. Unchanged real rebuild
        r = run_real("--verbose")
        rebuilt_lines = [l for l in r.stdout.splitlines() if l.startswith("rebuilt")]
        check(r.returncode == 0 and len(rebuilt_lines) == 0 and snapshot_inodes(runtime_dir) == inodes0,
              f"macOS real unchanged rebuild rebuilds 0 targets (got {len(rebuilt_lines)})")

        # 3. Single-source edit (native/threadqos.c)
        with open(os.path.join(repo, "native", "threadqos.c"), "a", encoding="utf-8") as f:
            f.write("\n/* incremental test comment */\n")
        r = run_real("--verbose")
        inodes1 = snapshot_inodes(runtime_dir)
        rebuilt_names = [l.split()[1] for l in r.stdout.splitlines() if l.startswith("rebuilt")]
        changed = {t for t in ALL_TARGETS if inodes1[t] != inodes0[t]}
        check(r.returncode == 0 and rebuilt_names == ["libthreadqos.dylib"] and changed == {"libthreadqos.dylib"},
              f"macOS real single-source edit rebuilds only libthreadqos.dylib (got {rebuilt_names})")

        # 4. Shared-header edit (native/elfloader.h -> the two loaders only)
        # First a comment-only edit exercises object recompile + early-cutoff link skip;
        # then a code edit verifies libelfloader.dylib relinks and gets a new inode.
        elf_obj_dir = os.path.join(repo, "work", "native-build", "obj")
        elf_c_obj = os.path.join(elf_obj_dir, "libelfloader.dylib__elfloader.c.o")
        aaudio_obj = os.path.join(elf_obj_dir, "libelfloader.dylib__aaudio.c.o")
        elf_c_ino0 = os.stat(elf_c_obj).st_ino
        aaudio_ino0 = os.stat(aaudio_obj).st_ino
        with open(os.path.join(repo, "native", "elfloader.h"), "a", encoding="utf-8") as f:
            f.write("\n/* shared header comment edit */\n")
        r = run_real("--verbose")
        check(r.returncode == 0
              and os.stat(elf_c_obj).st_ino != elf_c_ino0
              and os.stat(aaudio_obj).st_ino == aaudio_ino0,
              "macOS real shared-header comment edit recompiles dependent .o only")

        with open(os.path.join(repo, "native", "elfloader.h"), "a", encoding="utf-8") as f:
            f.write("\nstatic __attribute__((used)) int apksim_hdr_probe(void) { return 42; }\n")
        r = run_real("--verbose")
        inodes2 = snapshot_inodes(runtime_dir)
        rebuilt_names = [l.split()[1] for l in r.stdout.splitlines() if l.startswith("rebuilt")]
        changed = {t for t in ALL_TARGETS if inodes2[t] != inodes1[t]}
        check(r.returncode == 0 and sorted(rebuilt_names) == ["libartelf.dylib", "libelfloader.dylib"] and changed == set(rebuilt_names),
              f"macOS real shared-header edit rebuilds only the two loaders (got {rebuilt_names})")

        # 5. Real forced compiler failure (native/standby.c)
        standby_path = os.path.join(repo, "native", "standby.c")
        orig_standby = open(standby_path, encoding="utf-8").read()
        standby_out = os.path.join(runtime_dir, "libstandby.dylib")
        standby_ino = os.stat(standby_out).st_ino
        standby_bytes = open(standby_out, "rb").read()
        with open(standby_path, "a", encoding="utf-8") as f:
            f.write("\n#error forced incremental build failure\n")
        r = run_real()
        check(r.returncode != 0
              and os.stat(standby_out).st_ino == standby_ino
              and open(standby_out, "rb").read() == standby_bytes
              and not temp_files_in(runtime_dir),
              "macOS real forced compiler failure exits non-zero and preserves prior dylib")
        with open(standby_path, "w", encoding="utf-8") as f:
            f.write(orig_standby + "\n/* recovered */\n")
        r = run_real("--verbose")
        rebuilt_names = [l.split()[1] for l in r.stdout.splitlines() if l.startswith("rebuilt")]
        check(r.returncode == 0 and rebuilt_names == ["libstandby.dylib"] and os.stat(standby_out).st_ino != standby_ino,
              f"macOS real recovery rebuilds libstandby.dylib (got {rebuilt_names})")

        # 6. Real nm -gU exported symbol equivalence against clean build
        inc_symbols = {t: nm_exports(os.path.join(runtime_dir, t)) for t in ALL_TARGETS}
        shutil.rmtree(os.path.join(repo, "work"))
        r = run_real("--clean")
        check(r.returncode == 0, "macOS real clean reference build exits 0")
        clean_symbols = {t: nm_exports(os.path.join(runtime_dir, t)) for t in ALL_TARGETS}
        mismatches = [t for t in ALL_TARGETS if inc_symbols[t] != clean_symbols[t]]
        check(not mismatches, f"macOS real nm -gU exported symbols match clean build for all 23 targets (mismatches={mismatches})")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-real", action="store_true", help="skip the macOS real-clang suite")
    args = ap.parse_args()
    run_suite_a()
    if not args.no_real:
        run_suite_b_macos()
    if FAILS:
        print(f"build-native-check: {FAILS} failed", file=sys.stderr)
        return 1
    print("build-native-check: ok")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
