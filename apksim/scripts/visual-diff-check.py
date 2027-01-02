#!/usr/bin/env python3
"""Checks scripts/visual-diff.py on a stand-in snapshot.py run (no apksim): an unchanged run, a deliberate layout change,
a missing baseline, the failure threshold, the default branch under main and master, and the goldens guard.
Usage: visual-diff-check.py"""
import json, os, subprocess, sys, tempfile
from pathlib import Path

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


def check_output(root):
    def contents():
        return {p: os.readlink(p) if p.is_symlink() else p.read_bytes() if p.is_file() else None
                for p in root.rglob("*")}

    def reject(src, dst, case):
        before = contents()
        code, _, err = run("report", src, "--out", dst)
        expect(contents() == before, f"{case} changed the run or report")
        expect(code == 2 and "--out" in err, f"{case}: {code} {err}")

    out = root / "report"
    changes = out / "changes"
    src = changes / "input"
    row = res("home", "mismatch")
    make_run(src, [row])
    (changes / "stale").write_bytes(b"old picture")
    reject(src, out, "input under changes")
    reject(src, out / "new" / "..", "missing component before ..")
    (root / "alias").symlink_to(out)
    reject(src, root / "alias", "aliased output")
    (root / "run-link").symlink_to(src)
    reject(root / "run-link", out, "aliased input")
    (root / "run-link").unlink()
    if (root / "REPORT").exists():
        reject(src, root / "REPORT", "case alias")

    src = src.rename(root / "report-input")
    reject(src, src, "same directory")
    reject(src, src / "nested", "output under input")
    (changes / "link").symlink_to(src)
    reject(changes / "link", out, "input link under changes")
    (changes / "link").unlink()
    (out / "report.md").symlink_to(src / "results.json")
    reject(src, out, "linked report")
    (out / "report.md").unlink()
    os.link(src / "actual" / row["actual"], out / "summary.json")
    reject(src, out, "hard-linked summary")
    (out / "summary.json").unlink()
    changes.rename(out / "old")
    changes.symlink_to(src / "actual")
    reject(src, out, "linked changes")
    changes.unlink()
    (out / "old").rename(changes)
    index = src / "results.json"
    for path in (index, src / "golden" / row["golden"]):
        path.rename(changes / "source")
        path.symlink_to(changes / "source")
        reject(src, out, f"linked input {path.name}")
        (changes / "source").rename(root / "external")
        (changes / "source").symlink_to(root / "external")
        reject(src, out, f"intermediate link for {path.name}")
        (root / "external").replace(changes / "source")
        (changes / "source").replace(path)
    original = index.read_bytes()
    index.write_text(json.dumps({"results": [dict(row, combo="../../escape")]}))
    reject(src, out, "picture outside changes")
    index.write_bytes(original)

    before = contents()
    code, text, err = run("report", src, "--out", root / "alias")
    expect(code == 0 and (out / "report.md").read_text() + "\n" == text, f"separate report: {code} {err}")
    expect(not (changes / "stale").exists(), "stale picture survived")
    files = json.loads((out / "summary.json").read_text())["changes"][0]["files"]
    for kind, key in (("baseline", "golden"), ("candidate", "actual"), ("diff", "diff")):
        expect((out / files[kind]).read_bytes() == before[src / key / row[key]], f"wrong {kind} bytes")
    after = contents()
    expect(all(after.get(p) == data for p, data in before.items() if src in p.parents), "input changed")


with tempfile.TemporaryDirectory() as t:
    check_output(Path(t))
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
