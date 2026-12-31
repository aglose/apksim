#!/usr/bin/env python3
"""Test pinned public APKs on ART. Only run if you trust these releases with --allow-native.

Run scripts/build-art.sh or scripts/build-art.ps1 first. Downloads require --fetch.
Checks loading, actual native execution and app startup separately.
"""
import argparse
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
APKS = {
    "Gallery": ("FossifyOrg/Gallery/releases/download/1.14.3/gallery-52-foss-arm64-v8a-release.apk",
                "9fd3e3ba6843825728872cc9e7ca236450fb207c69fe7423b7aeb83dca42da67"),
    "Clock": ("FossifyOrg/Clock/releases/download/1.6.0/clock-10-foss-release.apk",
              "43cf9f0ec45f1f1ff2df47286622e5b8f3acedaeb07b7f7641b5243dbedca079"),
    "localsend": ("localsend/localsend/releases/download/v1.19.1/LocalSend-1.19.1-android-arm64v8.apk",
                  "9e392521bab55d38a893b506da66700a5712b874fea63182932ed0b8aa8ccf2d"),
}


def verify(path, expected):
    digest = hashlib.sha256()
    with path.open("rb") as apk:
        for chunk in iter(lambda: apk.read(1 << 20), b""):
            digest.update(chunk)
    if digest.hexdigest() != expected:
        raise SystemExit(f"SHA-256 mismatch for {path}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="download missing pinned releases from GitHub")
    parser.add_argument("--rounds", default=1000, type=int)
    parser.add_argument("--launch-rounds", default=1, type=int, help="fresh JVM launches per APK")
    parser.add_argument("--require-start", action="store_true", help="also require first frames from all three apps")
    args = parser.parse_args()
    if min(args.rounds, args.launch_rounds) < 1:
        parser.error("round counts must be positive")
    os.chdir(ROOT)
    corpus = ROOT / "work/arm-corpus"
    corpus.mkdir(exist_ok=True, parents=True)
    java, javac = art_jdk.tool("java"), art_jdk.tool("javac")
    jar = ROOT / "work/art.jar"
    if not jar.is_file():
        parser.error("build the ART jar first")
    paths = {}
    with tempfile.TemporaryDirectory(dir=corpus) as tmp:
        for name, (source, sha) in APKS.items():
            path = corpus / (name + ".apk")
            if not path.exists():
                if not args.fetch:
                    parser.error(f"missing {path}, pass --fetch to download")
                download = Path(tmp) / path.name
                subprocess.run(["curl", "-fsSL", "--proto", "=https", "--retry", "2", "-o", download,
                                "https://github.com/" + source], check=True, timeout=300)
                verify(download, sha)
                download.replace(path)
            verify(path, sha)
            paths[name] = path
        tests = Path("art/test/dev/apksim/art")
        subprocess.run([javac, "--release", "17", "-encoding", "UTF-8", "-cp", jar, "-d", tmp,
                        tests / "ArmApkTest.java", tests / "ArmElfTest.java", tests / "ReleaseViewsTest.java",
                        tests / "ReleaseInteractionTest.java", tests / "NativeWay.java"], check=True)
        base = [java, "@art/jvm.options", "@art/jvm-native.options", "@art/jvm-c2.options", "-Djava.awt.headless=true"]
        probe = [*base, "-cp", os.pathsep.join([str(jar), tmp])]
        subprocess.run([*probe, "dev.apksim.art.ArmElfTest", *paths.values()], check=True, timeout=120)
        subprocess.run([*probe, "dev.apksim.art.ReleaseViewsTest", paths["Gallery"], paths["Clock"]],
                       check=True, timeout=90)
        blocked = []
        unexpected = []
        for name, path in paths.items():
            subprocess.run([*probe, "dev.apksim.art.ArmApkTest", name, path, str(args.rounds)], check=True, timeout=180)
            vm_options = ["-Dapksim.art.exitStats=true"]
            passed = 0
            for attempt in range(1, args.launch_rounds + 1):
                shot = Path(tmp) / f"{name}-{attempt}.png"
                label = f"{name} launch {attempt}"
                try:
                    result = subprocess.run([*base, *vm_options, "-jar", jar, "--engine", "art", "--allow-native",
                                             "--translate-arm64", "--no-network", "--headless", "--timeout", "100",
                                             "--exit-after-first-frame", "--shot", shot, path],
                                            capture_output=True, timeout=130)
                except subprocess.TimeoutExpired:
                    print(label, "process timeout", flush=True)
                    unexpected.append(label)
                    continue
                lines = result.stderr.decode(errors="replace").splitlines()
                for line in lines:
                    if line.startswith("[apksim] exit-stats "):
                        print(label, line, flush=True)
                if result.returncode == 0 and any(line.startswith("[apksim] first-frame ") for line in lines) and shot.is_file():
                    frame = subprocess.run([*probe, "dev.apksim.art.ReleaseViewsTest", "--check-frame", shot],
                                           capture_output=True, timeout=30)
                    if frame.returncode == 0:
                        passed += 1
                        print(label, "first frame passed", flush=True)
                        continue
                    print(label, "frame check failed", frame.stderr.decode(errors="replace")[-500:], flush=True)
                    unexpected.append(label)
                    continue
                errors = [line[:300] for line in lines if line.startswith("[apksim] art:")]
                print(label, "exit", result.returncode, *(errors[-1:] or lines[-2:]), flush=True)
                if result.returncode not in (2, 10):
                    unexpected.append(label)
            if name in ("Gallery", "Clock") and passed and args.require_start:
                interaction = subprocess.run([*probe, "dev.apksim.art.ReleaseInteractionTest", path], timeout=120)
                if interaction.returncode:
                    unexpected.append(name + " interaction")
            if passed < args.launch_rounds:
                blocked.append(name)
            print(name, f"first frames {passed}/{args.launch_rounds}", flush=True)
        print(f"Native probes passed on {len(paths)} APKs. All launches passed for {len(paths)-len(blocked)}/{len(paths)}.")
        if unexpected:
            raise SystemExit("Unexpected launch result for " + ", ".join(unexpected))
        if blocked and args.require_start:
            raise SystemExit("Missing first frames for " + ", ".join(blocked))


if __name__ == "__main__":
    main()
