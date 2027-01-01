#!/usr/bin/env python3
"""Checks scripts/affected-ci.py on a made-up repository and deps file (no apksim, APK or JVM): a focused source change
selects some tests, a manifest change runs the whole suite and names the file, and a missing, foreign, stale or
unrelated map falls back to the whole suite with its reason. Usage: affected-ci-check.py"""
import gzip, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "affected-ci.py")
failures = []


def sh(cwd, *a):
    return subprocess.run(a, cwd=cwd, capture_output=True, text=True, check=True).stdout.strip()


def write(root, rel, text):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def check(name, cond, detail=""):
    print(("ok   " if cond else "FAIL ") + name + ("" if cond else f": {detail}"))
    if not cond:
        failures.append(name)


with tempfile.TemporaryDirectory() as d, tempfile.TemporaryDirectory() as art:
    sh(d, "git", "init", "-q", "-b", "main")
    sh(d, "git", "config", "user.email", "a@b.c"); sh(d, "git", "config", "user.name", "x")
    write(d, "settings.gradle.kts", "")
    write(d, "app/build.gradle.kts", "")
    write(d, "app/src/main/AndroidManifest.xml", "<manifest/>")
    for n in ("Home", "Trips", "Settings"):
        write(d, f"app/src/main/kotlin/com/example/{n}.kt", f"package com.example\nclass {n}\n")
    sh(d, "git", "add", "-A"); sh(d, "git", "commit", "-qm", "base")
    base = sh(d, "git", "rev-parse", "HEAD")
    classes = ["com/example/Home", "com/example/Trips", "com/example/Settings"]
    doc = {"version": 1, "apks": ["app.apk", "app-test.apk"], "packages": ["com/example"], "named": 1.0, "classes": classes,
           "sources": {"com/example/Home.kt": [0], "com/example/Trips.kt": [1], "com/example/Settings.kt": [2]},
           "tests": {"t.HomeTest#a": [0], "t.HomeTest#b": [0], "t.TripsTest#a": [1], "t.SettingsTest#a": [2]}}
    deps = os.path.join(art, "deps.json.gz")
    with gzip.open(deps, "wt") as f:
        json.dump(doc, f)
    meta = os.path.join(art, "meta.json")

    def plan(diff="HEAD~1..HEAD", deps_path=deps, meta_path=meta, extra=()):
        out = os.path.join(art, "plan.json")
        r = subprocess.run([sys.executable, TOOL, "plan", "--deps", deps_path, "--meta", meta_path,
                            *(["--diff", diff] if diff else []), "--repo", d, "--base", "main", "--out", out, *extra], capture_output=True, text=True)
        return r, (json.load(open(out)) if os.path.exists(out) else None)

    subprocess.run([sys.executable, TOOL, "meta", deps, "--sha", base, "--run-url", "https://example.invalid/run/1",
                    "--out", meta], check=True, capture_output=True)

    # Move main on; each scenario is a commit on top of it, planned against the map from `base`.
    write(d, "app/src/main/kotlin/com/example/Home.kt", "package com.example\nclass Home { val x = 1 }\n")
    sh(d, "git", "commit", "-qam", "focused")
    r, p = plan(extra=["--apk", "app.apk", "--apk", "app-test.apk"])
    check("focused source change selects 2 of 4", p and p["decision"] == "selected" and p["selected"] == 2 and p["total"] == 4, r.stdout + r.stderr)
    check("summary shows counts", "2 of 4 tests selected" in r.stdout, r.stdout)

    write(d, "docs/x.md", "doc\n"); sh(d, "git", "add", "-A"); sh(d, "git", "commit", "-qm", "docs")
    r, p = plan(extra=["--ignore", "docs/*"])
    check("ignored change selects nothing", p and p["decision"] == "none" and p["selected"] == 0, r.stdout)

    write(d, "app/src/main/AndroidManifest.xml", "<manifest a='1'/>"); sh(d, "git", "commit", "-qam", "manifest")
    r, p = plan()
    check("manifest change runs the whole suite and names the file",
          p and p["decision"] == "full" and "AndroidManifest.xml" in p["reason"], r.stdout)

    sh(d, "git", "checkout", "-q", "HEAD~1")
    r, p = plan(meta_path=os.path.join(art, "missing.json"))
    check("missing metadata falls back", p and p["decision"] == "full" and "no dependency map metadata" in p["reason"], r.stdout)
    r, p = plan(deps_path=os.path.join(art, "missing.gz"))
    check("missing map falls back", p and p["decision"] == "full" and "no dependency map" in p["reason"], r.stdout)
    r, p = plan(extra=["--apk", "other.apk"])
    check("map from other APKs falls back", p and p["decision"] == "full" and "recorded from" in p["reason"], r.stdout)
    r, p = plan(extra=["--max-age-days", "-1"])
    check("stale map falls back", p and p["decision"] == "full" and "days old" in p["reason"], r.stdout)
    good = json.load(open(meta))
    m = dict(good, deps_sha256="0" * 64)
    json.dump(m, open(meta, "w"))
    r, p = plan()
    check("checksum mismatch falls back", p and p["decision"] == "full" and "checksum" in p["reason"], r.stdout)
    json.dump(dict(good, sha="1" * 40), open(meta, "w"))
    r, p = plan()
    check("commit not in the checkout falls back", p and p["decision"] == "full" and "not in this checkout" in p["reason"], r.stdout)
    json.dump(good, open(meta, "w"))
    # A commit on a side branch: in the history, but not an ancestor of main.
    sh(d, "git", "checkout", "-q", "-b", "side", base)
    write(d, "side.txt", "x"); sh(d, "git", "add", "-A"); sh(d, "git", "commit", "-qm", "side")
    side = sh(d, "git", "rev-parse", "HEAD")
    sh(d, "git", "checkout", "-q", "main")
    json.dump(dict(good, sha=side), open(meta, "w"))
    r, p = plan()
    check("commit not an ancestor of the base falls back", p and p["decision"] == "full" and "ancestor" in p["reason"], r.stdout)
    json.dump(good, open(meta, "w"))
    # Main moved on from the map's commit: a change there counts, whatever the branch's own diff holds.
    r, p = plan(diff=None)
    check("changes on main since the map count (manifest)", p and p["decision"] == "full" and "AndroidManifest.xml" in p["reason"], r.stdout)
    # A map that cannot be read, with metadata that matches it.
    bad = os.path.join(art, "bad.json.gz")
    open(bad, "wb").write(b"not gzip")
    import hashlib
    json.dump(dict(good, deps_sha256=hashlib.sha256(b"not gzip").hexdigest()), open(os.path.join(art, "bad-meta.json"), "w"))
    r, p = plan(deps_path=bad, meta_path=os.path.join(art, "bad-meta.json"))
    check("unreadable map falls back", p and p["decision"] == "full" and "cannot be read" in p["reason"], r.stdout)

    # The fallback run with no map downloaded: instrument.py must not be handed a --timings file that is not there.
    fake = os.path.join(art, "fake-instrument.py")
    write(art, "fake-instrument.py", "import json, sys\nprint(json.dumps(sys.argv[1:]))\n")
    there = os.path.join(art, "timings-there.xml")
    write(art, "timings-there.xml", "<testsuites/>")
    r, p = plan(deps_path=os.path.join(art, "missing.json.gz"))
    r = subprocess.run([sys.executable, TOOL, "run", "--plan", os.path.join(art, "plan.json"), "--mode", "enforce",
                        "--deps", deps, "--timings", os.path.join(art, "none.xml"), "--", sys.executable, fake,
                        "--timings", os.path.join(art, "none.xml"), "--timings=" + os.path.join(art, "none.xml"),
                        "--timings", there, "--timings", "off", "--timings=off", "--xml", "out.xml"], capture_output=True, text=True)
    passed = next((json.loads(l) for l in r.stdout.splitlines() if l.startswith("[")), None) if r.returncode == 0 else None
    check("a missing --timings file is left out of the fallback run, and no more",
          passed == ["--timings", there, "--timings", "off", "--timings=off", "--xml", "out.xml"], r.stdout + r.stderr)

sys.exit(1 if failures else 0)
