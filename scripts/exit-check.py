#!/usr/bin/env python3
"""Checks how a test run's process ends (Standby.leave, docs/perf-plan.md "Test processes") against the real runtime.

Usage: exit-check.py APP.apk TEST.apk [--apksim CMD]

A run must end with _exit, with its exit status kept for a passing and a failing test, and must not fall back to the
JVM's slower exit unnoticed (a libstandby without nativeLeave, one that does not load). Runs with an option that prints
as the JVM ends (--jvm -Xlog:gc+heap+exit) or a debugger (--debug) must end through the JVM's exit, the first with its
output. With --apksim (the Linux image), APP and TEST are paths that apksim sees. Exits 1 on any problem.
"""
import argparse, os, shlex, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PKG = "dev.apksim.composeapp."
PASSES = ["-e", "class", PKG + "FailureBundleTest#a_passes"]
FAILS = ["-e", "class", PKG + "FailureBundleTest#b_composeAssertionFails", "-e", "failOnPurpose", "true"]
QUICK, SLOW = "[apksim] leaving with _exit", "[apksim] leaving with the JVM's exit (apksim.quickExit=false)"
# name, apksim's options, the tests, the exit status, the exit's line, what else must be printed
RUNS = [("a passing test", [], PASSES, 0, QUICK, None),
        ("a failing test", [], FAILS, 1, QUICK, None),
        ("--jvm -Xlog:gc+heap+exit", ["--jvm", "-Xlog:gc+heap+exit"], PASSES, 0, SLOW, "[gc,heap,exit"),
        ("--debug", ["--debug", "127.0.0.1:0"], PASSES, 0, SLOW, None)]


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("app")
    p.add_argument("test")
    p.add_argument("--apksim")
    a = p.parse_args()
    apksim = shlex.split(a.apksim) if a.apksim else [os.path.join(os.path.dirname(HERE), "apksim")]
    bad = 0
    for name, options, tests, status, line, printed in RUNS:
        cmd = apksim + ["--headless", "--jvm", "-Dapksim.exitMarks=true"] + options + ["--instrument", a.test] + tests + [a.app]
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
        left = [l for l in r.stdout.splitlines() if l.startswith("[apksim] leaving with ")]
        problems = []
        if r.returncode != status:
            problems.append(f"exit status {r.returncode}, not {status}")
        if left != [line]:
            problems.append(f"expected {line!r}, got {left}")
        if printed and printed not in r.stdout:
            problems.append(f"no {printed!r} in the output")
        if problems:
            bad += 1
            print(r.stdout[-4000:])
        print(f"exit-check: {name}: {'; '.join(problems) or 'ok'}", flush=True)
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
