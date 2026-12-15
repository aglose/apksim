#!/usr/bin/env python3
"""Checks scripts/visual-diff.py on a stand-in snapshot.py run (no apksim): an unchanged run, a deliberate layout change,
a missing baseline, the failure threshold, the default branch under main and master, and the goldens guard.
Usage: visual-diff-check.py"""
import json, os, subprocess, sys, tempfile

TOOL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "visual-diff.py")


def run(*a):
    p = subprocess.run([sys.executable, "-I", TOOL, *a], capture_output=True, text=True)
    return p.returncode, p.stdout, p.stderr


def make_run(d, results):
    for r in results:
        for k in ("golden", "actual", "diff"):
            if r.get(k):
                p = os.path.join(d, {"golden": "golden", "actual": "actual", "diff": "diff"}[k], r[k])
                os.makedirs(os.path.dirname(p), exist_ok=True)
                open(p, "wb").write(k.encode())
    json.dump({"results": results}, open(os.path.join(d, "results.json"), "w"))


def res(screen, status, **kw):
    rel = f"{screen}/phone-light-en-US-1.png"
    r = {"screen": screen, "combo": "phone-light-en-US-1", "status": status, "detail": status}
    if status != "error":
        r["actual"] = rel
    if status in ("match", "mismatch"):
        r["golden"] = rel
    if status == "mismatch":
        r["diff"] = rel
    r.update(kw)
    return r


def expect(cond, msg):
    if not cond:
        sys.exit(f"visual-diff-check: {msg}")


with tempfile.TemporaryDirectory() as t:
    same = os.path.join(t, "same"); make_run(same, [res("home", "match"), res("settings", "match")])
    code, out, _ = run("report", same, "--out", os.path.join(t, "o1"), "--fail-threshold", "0")
    expect(code == 0 and "0 regressed" in out and "No visual change" in out, f"unchanged run: {code} {out}")
    expect(not os.path.exists(os.path.join(t, "o1", "changes")) or not os.listdir(os.path.join(t, "o1", "changes")),
           "an unchanged run copies no pictures")

    chg = os.path.join(t, "chg")
    make_run(chg, [res("home", "mismatch"), res("settings", "match"), res("trips", "missing"), res("dlg", "error")])
    o = os.path.join(t, "o2")
    code, out, _ = run("report", chg, "--out", o)
    expect(code == 0, f"report-only never fails: {code}")
    s = json.load(open(os.path.join(o, "summary.json")))["counts"]
    expect((s["regression"], s["missing"], s["error"], s["same"]) == (1, 1, 1, 1), f"counts {s}")
    for k in ("baseline", "candidate", "diff"):
        expect(os.path.isfile(os.path.join(o, "changes", "home", f"phone-light-en-US-1-{k}.png")), f"home {k} copied")
    expect(os.path.isfile(os.path.join(o, "changes", "trips", "phone-light-en-US-1-candidate.png")), "missing: candidate copied")
    expect(not os.path.exists(os.path.join(o, "changes", "trips", "phone-light-en-US-1-baseline.png")), "missing: no baseline")
    expect(run("report", chg, "--out", o, "--fail-threshold", "1")[0] == 1, "2 failing exceed threshold 1")
    expect(run("report", chg, "--out", o, "--fail-threshold", "2")[0] == 0, "threshold 2 passes")

    only_missing = os.path.join(t, "miss"); make_run(only_missing, [res("trips", "missing"), res("home", "match")])
    expect(run("report", only_missing, "--out", o, "--fail-threshold", "0")[0] == 0, "a missing baseline is no regression")
    expect(run("report", only_missing, "--out", o, "--fail-on-missing")[0] == 1, "--fail-on-missing")
    expect(run("report", os.path.join(t, "nope"), "--out", o)[0] == 2, "unreadable run exits 2")

    for name in ("main", "master"):
        repo = os.path.join(t, "repo-" + name)
        subprocess.run(["git", "init", "-q", repo], check=True)
        subprocess.run(["git", "-C", repo, "update-ref", f"refs/remotes/origin/{name}", "HEAD"], capture_output=True)
        subprocess.run(["git", "-C", repo, "-c", "user.name=t", "-c", "user.email=t@e", "commit", "-q", "--allow-empty", "-m", "x"], check=True)
        subprocess.run(["git", "-C", repo, "update-ref", f"refs/remotes/origin/{name}", "HEAD"], check=True)
        code, out, err = run("default-branch", "--repo", repo)
        expect(code == 0 and out.strip() == name, f"default branch {name}: {code} {out} {err}")
    sym = os.path.join(t, "repo-main")
    subprocess.run(["git", "-C", sym, "update-ref", "refs/remotes/origin/trunk", "HEAD"], check=True)
    subprocess.run(["git", "-C", sym, "symbolic-ref", "refs/remotes/origin/HEAD", "refs/remotes/origin/trunk"], check=True)
    expect(run("default-branch", "--repo", sym)[1].strip() == "trunk", "origin/HEAD wins")

    ch = os.path.join(t, "changed.txt")
    open(ch, "w").write("scripts/x.py\ntestapks/app/snapshots/goldens/home/a.png\n")
    expect(run("guard", "--changed", ch, "--goldens", "testapks/app/snapshots/goldens")[0] == 1, "goldens without label")
    expect(run("guard", "--changed", ch, "--goldens", "testapks/app/snapshots/goldens", "--labels", "x,goldens-approved")[0] == 0, "approved")
    expect(run("guard", "--changed", ch, "--goldens", "other/goldens")[0] == 0, "other folder untouched")
print("visual-diff-check: ok")
