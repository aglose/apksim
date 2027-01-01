#!/usr/bin/env python3
"""Cold-launch trusted APKs on the optional interpreter. Each launch is a new JVM.

With no paths, exercise the repository's tracked non-test APKs. --sample-activities also
tries every enabled activity from the compiled Compose sample. A frame is a smoke test only.
"""
import argparse
import collections
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import re
import runpy
import socket
import subprocess
import tempfile
import time
import zipfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
SAMPLE = ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
JAR = ROOT / "work/art.jar"
PHOENIX = "com.jakewharton.processphoenix.PhoenixActivity"
ARM64 = {(ROOT / "testapks" / name / (name + ".apk"), None)
         for name in ("arm64-fixture", "nativeactivity-fixture", "nativeinput-fixture")}
ARM64.add((SAMPLE, "dev.apksim.composeapp.NativeSurfaceActivity"))


def activities():
    with tempfile.TemporaryDirectory(dir=ROOT / "work") as tmp:
        subprocess.run([art_jdk.tool("javac"), "--release", "17", "-cp", JAR, "-d", tmp,
                        "art/test/dev/apksim/art/CorpusActivities.java"], check=True)
        return subprocess.check_output([art_jdk.tool("java"), "@art/jvm.options", "-cp", os.pathsep.join([str(JAR), tmp]),
                                        "dev.apksim.art.CorpusActivities", SAMPLE], text=True).splitlines()


def phoenix(java):
    # The helper needs the caller PID and a list of intents. Run the library's public
    # entry point via ExitActivity, not a bare start of the helper with empty extras.
    args = [java, "@art/jvm.options", "-jar", JAR, "--engine", "art", "--headless", "--no-network",
            "--no-native", "--no-activity", "--control", "auto", "--timeout", "25", SAMPLE]
    with tempfile.TemporaryDirectory() as folder:
        log = Path(folder) / "restart.log"
        with log.open("wb") as out:
            app = subprocess.Popen(args, stdout=out, stderr=subprocess.STDOUT)
        try:
            end = time.monotonic() + 30

            def wait(pattern):
                while time.monotonic() < end:
                    lines = log.read_text(errors="replace")
                    found = re.search(pattern, lines, re.M)
                    if found:
                        return found
                    if app.poll() is not None:
                        raise RuntimeError(lines[-400:])
                    time.sleep(0.05)
                raise TimeoutError()

            port = int(wait(r"^\[apksim\] control port (\d+)$")[1])
            with socket.create_connection(("127.0.0.1", port), 10) as sock, sock.makefile("rw", encoding="utf8") as stream:
                def expect(command, answer):
                    stream.write(command + "\n")
                    stream.flush()
                    line = stream.readline().strip()
                    if line != answer:
                        raise RuntimeError(f"{command}: {line!r}, expected {answer!r}")

                expect("open apksim://exit?kind=phoenix", "ok")
                wait(r"^\[apksim\] restart: launching the app again in a fresh ART guest$")
                frame = wait(r"^\[apksim\] first-frame (\d+) ms$")
                expect("activity", "dev.apksim.composeapp.MainActivity")
                expect("quit", "ok")
            if app.wait(10) != 0:
                raise RuntimeError(log.read_text(errors="replace")[-400:])
            return {"status": "frame", "ms": int(frame[1]), "via": "apksim://exit?kind=phoenix"}
        except (TimeoutError, subprocess.TimeoutExpired):
            return {"status": "timeout"}
        except (OSError, RuntimeError) as error:
            return {"status": "engine error", "detail": str(error), "exit": app.poll()}
        finally:
            if app.poll() is None:
                app.kill()
                app.wait()


def launch(java, apk, name, arm64=False):
    args = [java, "@art/jvm.options", "-jar", JAR, "--engine", "art", "--headless", "--no-network",
            "--exit-after-first-frame", "--timeout", "25"]
    args.append("--translate-arm64" if arm64 else "--no-native")
    if name:
        args.extend(["--activity", name])
    try:
        result = subprocess.run([*args, apk], stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                                timeout=30, text=True, errors="replace")
    except subprocess.TimeoutExpired:
        return {"status": "timeout"}
    frame = re.search(r"^\[apksim\] first-frame (\d+) ms$", result.stderr, re.M)
    if result.returncode == 0:
        return {"status": "frame", "ms": int(frame[1])} if frame else {"status": "finished"}
    status = {2: "unsupported", 10: "guest exception", 124: "timeout"}.get(result.returncode, "engine error")
    detail = next((s for s in result.stderr.splitlines() if s.startswith("[apksim] art:")), result.stderr[-400:])
    if result.returncode == 2 and detail.startswith("[apksim] art: no classes.dex in "):
        status = "no DEX"
    return {"status": status, "exit": result.returncode, "detail": detail.strip()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apks", type=Path, nargs="*", help="trusted local APKs to use instead of the tracked fixtures")
    parser.add_argument("--pinned", metavar="NAME[,NAME]", help="fetch and run named, hash-checked apps from scripts/corpus.json")
    parser.add_argument("--jobs", type=int, default=1, help="maximum simultaneous target JVMs")
    parser.add_argument("--rounds", type=int, default=1)
    parser.add_argument("--sample-activities", action="store_true")
    parser.add_argument("--direct-activities", action="store_true", help="launch the ProcessPhoenix helper directly with empty extras")
    parser.add_argument("--trusted-arm64", action="store_true", help="allow offline ARM64 translation only for the three native fixtures and sample NativeSurfaceActivity")
    parser.add_argument("--require-all", action="store_true", help="fail even on an unsupported API or guest exception")
    parser.add_argument("--report", type=Path)
    args = parser.parse_args()
    if args.jobs < 1 or args.rounds < 1 or not JAR.exists():
        parser.error("build work/art.jar and specify positive job and round counts")
    apks = [p.resolve() for p in args.apks]
    report = args.report.resolve() if args.report else None
    os.chdir(ROOT)
    if args.pinned is not None:
        corpus = runpy.run_path("scripts/corpus.py")
        names = set(args.pinned.split(","))
        apps = json.loads(Path("scripts/corpus.json").read_text(encoding="utf-8"))["apps"]
        missing = names.difference(app["name"] for app in apps)
        if missing:
            parser.error(f"unknown pinned apps {sorted(missing)}")
        for app in apps:
            if app["name"] not in names:
                continue
            path, error = corpus["fetch"](app, "work/corpus")
            if error:
                parser.error(f"{app['name']} unavailable: {error}")
            apks.append(Path(path))
    if not apks:
        files = subprocess.check_output(["git", "ls-files", "-z", "testapks/*/*.apk"]).decode().split("\0")
        apks = [Path(f) for f in files if f and not f.endswith("-test.apk") and len(Path(f).parts) == 3]
    for apk in apks:
        if not zipfile.is_zipfile(apk):
            parser.error(f"missing or invalid APK {apk}")
    cases = [(p, None) for p in apks]
    if args.sample_activities:
        if not SAMPLE.exists():
            parser.error("build the Compose debug APK before using --sample-activities")
        cases.extend((SAMPLE, name) for name in activities())
    if not cases:
        parser.error("no APKs found")
    rows = []
    failed = False
    counts = collections.Counter()

    # Keep all rounds for a given target together and report in a stable order.
    def repeat(case):
        apk, name = case
        java = art_jdk.tool("java")
        if apk == SAMPLE and name == PHOENIX and not args.direct_activities:
            return [phoenix(java) for _ in range(args.rounds)]
        arm64 = args.trusted_arm64 and (apk.absolute(), name) in ARM64 and apk.resolve() == apk.absolute()
        runs = [launch(java, apk, name, arm64) for _ in range(args.rounds)]
        if arm64:
            for run in runs:
                run["translateArm64"] = True
        return runs

    with ThreadPoolExecutor(max_workers=args.jobs) as pool:
        for (apk, name), runs in zip(cases, pool.map(repeat, cases)):
            states = {r["status"] for r in runs}
            status = next(iter(states)) if len(states) == 1 else "inconsistent"
            counts[status] += 1
            failed |= status in ("engine error", "timeout", "inconsistent")
            failed |= args.require_all and status not in ("frame", "finished")
            rows.append({"apk": str(apk), "activity": name, "runs": runs})
            detail = sorted(states) if status == "inconsistent" else runs[0].get("detail", "")
            print(name or apk.name, status, detail, flush=True)
    print(len(cases), "targets,", args.rounds * len(cases), "launches,", dict(counts))
    if report:
        report.write_text(json.dumps(rows, indent=2) + "\n", encoding="utf-8")
    return int(failed)


if __name__ == "__main__":
    raise SystemExit(main())
