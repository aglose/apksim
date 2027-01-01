#!/usr/bin/env python3
"""Compile a small host JNI library and call it from APK bytecode. Build the standalone jar first."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
include = art_jdk.home() / "include"
jar = ROOT / "work/art.jar"
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--compose", action="store_true", help="also run the trusted local ComposeApp APK's Android JNI fixtures")
args = parser.parse_args()
system = sys.platform
if args.compose and (system != "linux" or not jar.with_name("art-elf.so").is_file()):
    parser.error("--compose requires Linux and scripts/build-art-elf.sh")
with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="art jni ") as temp:
    lib = Path(temp, "fixture" + {"linux": ".so", "darwin": ".dylib", "win32": ".dll"}[system])
    src = ROOT / "art/test/jni.c"
    if system == "win32" and not os.getenv("CC") and shutil.which("cl"):
        command = ["cl", "/LD", "/I", include, "/I", include / system, src, "/link", "/OUT:" + str(lib)]
    else:
        flags = ["-dynamiclib"] if system == "darwin" else ["-shared"]
        if system != "win32":
            flags.append("-fPIC")
        if system == "linux":
            flags.append("-nostdlib")  # usable as a dependency-free APK ELF as well as a host library
        compiler = os.getenv("CC") or ("gcc" if system == "win32" else "cc")
        command = [compiler, *flags, "-I", include, "-I", include / system, src, "-o", lib]
    subprocess.run(command, check=True, cwd=temp)
    subprocess.run([art_jdk.tool("javac"), "--release", "17", "-cp", jar, "-d", temp,
                    "art/test/dev/apksim/art/NativeTest.java"], check=True)
    subprocess.run([art_jdk.tool("java"), "@art/jvm.options", f"-Djava.io.tmpdir={temp}",
                    "-Xcheck:jni", "-cp", os.pathsep.join([str(jar), temp]),
                    "dev.apksim.art.NativeTest", lib, *(["--compose"] if args.compose else [])], check=True, timeout=90)
