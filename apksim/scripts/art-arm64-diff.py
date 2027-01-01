#!/usr/bin/env python3
"""Compare ART's ARM64 interpreter and translator with this Apple silicon Mac's own CPU, one instruction at a time.

Pass APKs with arm64-v8a libraries: every distinct instruction shape in them runs with random and special operands.
Shapes above ARMv8.0 are listed as unsupported. Constants between functions make up most of those.
"""
import argparse
import os
from pathlib import Path
import platform
import subprocess
import sys
import tempfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
os.chdir(ROOT)
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("apk", nargs="+", type=Path)
args = parser.parse_args()
if sys.platform != "darwin" or platform.machine() != "arm64":
    parser.error("needs an Apple silicon Mac")
failed = False
with tempfile.TemporaryDirectory(dir=ROOT / "work", prefix="art-diff-") as tmp:
    subprocess.run(["cc", "-O1", "-o", tmp + "/armdiff", "art/test/armdiff.c"], check=True)
    subprocess.run([art_jdk.tool("javac"), "--release", "17", "-encoding", "UTF-8", "-cp", "work/art.jar", "-d", tmp,
                    "art/test/dev/apksim/art/ArmDiffTest.java"], check=True)
    for hot in 0, 1:
        print("interpreter" if hot == 0 else "translator", flush=True)
        failed |= subprocess.run([art_jdk.tool("java"), "@art/jvm.options", "@art/jvm-native.options", "@art/jvm-c2.options", "-Xmx3g",
                                  f"-Dapksim.art.arm64.translateAfter={hot}", "-cp", "work/art.jar:" + tmp,
                                  "dev.apksim.art.ArmDiffTest", tmp + "/armdiff", *args.apk]).returncode != 0
sys.exit(failed)
