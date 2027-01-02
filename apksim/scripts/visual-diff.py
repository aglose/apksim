#!/usr/bin/env python3
"""Visual diffs of a pull request against the default branch (docs/visual-diff.md).

Usage:
  visual-diff.py report RUN_DIR --out DIR [--fail-threshold N] [--fail-on-missing] [--title TEXT]
  visual-diff.py default-branch [--repo DIR]
  visual-diff.py guard --changed FILE --goldens PREFIX [--label NAME] [--labels a,b]

`report`: RUN_DIR is a `snapshot.py` run's output folder (results.json, actual/, golden/, diff/) made by the candidate
build against goldens recorded from the default branch's build with the same spec (scripts/ci-visual-diff.sh, for
ci.yml's `visual-diff` job, does both in the Linux image). Keep DIR and RUN_DIR separate. Writes DIR/report.md (counts,
then one line per changed capture) and DIR/summary.json, and copies, for each capture that differs, the baseline, the
candidate and the difference map into DIR/changes/SCREEN/COMBINATION-{baseline,candidate,diff}.png, so DIR is all a
reviewer downloads. Captures are told apart:
  regression  the candidate drew something else than the baseline (a mismatch beyond the screen's tolerance)
  missing     the baseline has no picture for it (the screen or combination is new in this change, or the default
              branch could not draw it): nothing to compare, never a regression
  error       the candidate could not capture it (a step failed, the screen never settled)
Exit status: 0 unless a failure threshold is given and exceeded: --fail-threshold N fails when more than N captures
regressed or errored (0 fails on any), --fail-on-missing also on a missing baseline. Without them the report only
reports. 2 for a bad argument or an unreadable run.

`default-branch` prints the repository's default branch, `main` or `master` (origin's HEAD, else whichever of
origin/main and origin/master exists), so a workflow does not have to name it.

`guard` is the review gate for goldens: reads the pull request's changed file names (one per line) and exits 1 when any
is under the goldens folder PREFIX and the pull request carries no `--label` (default `goldens-approved`). A baseline
the report compares against is never committed, so goldens only change in a pull request someone approved.
"""
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import sys


def fail(msg, code=2):
    print(f"visual-diff: {msg}", file=sys.stderr)
    sys.exit(code)


def classify(r):
    s = r.get("status")
    if s == "mismatch":
        return "regression"
    if s == "missing":
        return "missing"
    if s == "error":
        return "error"
    if s in ("match", "new", "updated"):
        return "same" if s == "match" else s
    return "error"


def load(run):
    path = os.path.join(run, "results.json")
    try:
        with open(path) as f:
            data = json.load(f)
        return data["results"]
    except (OSError, ValueError, KeyError) as e:
        fail(f"cannot read {path}: {e}")


def copy_in(src, dst):
    if src and os.path.isfile(src):
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
        return True
    return False


def under(path, root):
    # Check both the link and its target. Compare identities for case aliases on a Mac.
    try:
        target = root.stat()
    except FileNotFoundError:
        return False
    for p in {Path(os.path.abspath(path)), path.resolve()}:
        for d in (p, *p.parents):
            try:
                if os.path.samestat(d.stat(), target):
                    return True
            except FileNotFoundError:
                continue
    return False


def check_output(run, out, results):
    """Check all the report's writes before removing even one old picture."""
    if under(out, run) or under(run, out):
        fail(f"--out {out} overlaps the run {run}: use a separate folder")
    # The index or individual pictures can be links into the tree we are about to replace.
    inputs = [run / "results.json"]
    for r in results:
        inputs.extend(run / key / r[key] for key in ("golden", "actual", "diff") if r.get(key))
        if classify(r) in ("regression", "missing"):
            for key in ("screen", "combo"):
                part = Path(r[key])
                if part.anchor or ".." in part.parts:
                    fail(f"unsafe {key} for --out: {r[key]!r}")
    for src in inputs:
        if under(src, out):
            fail(f"--out {out} contains input {src}")
    for name in ("report.md", "summary.json"):
        dst = out / name
        try:
            info = dst.lstat()
        except FileNotFoundError:
            continue
        if not stat.S_ISREG(info.st_mode) or info.st_nlink > 1:
            fail(f"--out cannot overwrite linked or special file {dst}")
    changes = out / "changes"
    # A link here can be an intermediate hop between two paths outside the report.
    # Reports only generate ordinary directories and files.
    if changes.is_symlink() or (changes.exists() and not changes.is_dir()):
        fail(f"--out needs a directory at {changes}, not a file or link")
    if any(p.is_symlink() for p in changes.rglob("*")):
        fail(f"--out contains a symbolic link under {changes}")


def cmd_report(args):
    opts = {"out": None, "threshold": None, "missing": False, "title": "Visual diff"}
    rest = []
    it = iter(args)
    for a in it:
        if a == "--out":
            opts["out"] = next(it, None)
        elif a == "--fail-threshold":
            try:
                opts["threshold"] = int(next(it, ""))
            except ValueError:
                fail("--fail-threshold takes a number of captures, 0 or more")
            if opts["threshold"] < 0:
                fail("--fail-threshold takes a number of captures, 0 or more")
        elif a == "--fail-on-missing":
            opts["missing"] = True
        elif a == "--title":
            opts["title"] = next(it, "")
        else:
            rest.append(a)
    if len(rest) != 1 or not opts["out"]:
        sys.exit(__doc__)
    run = rest[0]
    results = load(run)
    try:
        out = Path(opts["out"])
        # mkdir can make a previously missing path such as DIR/new/.. refer to an existing DIR.
        check_output(Path(run), out.resolve(), results)
        out.mkdir(parents=True, exist_ok=True)
        if (out / "changes").exists():
            shutil.rmtree(out / "changes")
    except (OSError, RuntimeError) as e:
        fail(f"cannot prepare --out: {e}")
    groups = {"regression": [], "missing": [], "error": [], "same": [], "new": [], "updated": []}
    for r in results:
        groups[classify(r)].append(r)
    for r in groups["regression"] + groups["missing"]:
        base = os.path.join("changes", r["screen"], r["combo"])
        r["files"] = {}
        for kind, src_dir, rel_key, name in (("baseline", "golden", "golden", "baseline"),
                                             ("candidate", "actual", "actual", "candidate"),
                                             ("diff", "diff", "diff", "diff")):
            rel = r.get(rel_key)
            if rel and copy_in(os.path.join(run, src_dir, rel), os.path.join(out, f"{base}-{name}.png")):
                r["files"][kind] = f"{base}-{name}.png"
    n = {k: len(v) for k, v in groups.items()}
    failing = n["regression"] + n["error"]
    verdict = "reported"
    status = 0
    if opts["threshold"] is not None and failing > opts["threshold"]:
        verdict, status = f"failed: {failing} regressed or errored captures, threshold {opts['threshold']}", 1
    elif opts["missing"] and n["missing"]:
        verdict, status = f"failed: {n['missing']} captures have no baseline", 1
    elif opts["threshold"] is not None:
        verdict = f"passed: {failing} regressed or errored captures, threshold {opts['threshold']}"
    lines = [f"## {opts['title']}", "",
             f"{len(results)} captures: **{n['regression']} regressed**, {n['missing']} without a baseline, "
             f"{n['error']} could not be captured, {n['same']} unchanged. Result: {verdict}.", ""]
    if not (n["regression"] or n["missing"] or n["error"]):
        lines += ["No visual change against the default branch.", ""]

    def section(title, rows, note):
        if not rows:
            return
        lines.extend([f"### {title} ({len(rows)})", "", note, "",
                      "| screen | combination | detail | baseline | candidate | diff |", "|---|---|---|---|---|---|"])
        for r in rows:
            f = r.get("files", {})
            cell = lambda k: f"[{k}]({f[k]})" if k in f else "-"
            detail = (r.get("detail") or "").replace("|", "\\|")
            lines.append(f"| {r['screen']} | {r['combo']} | {detail} | {cell('baseline')} | {cell('candidate')} | {cell('diff')} |")
        lines.append("")

    section("Regressions", groups["regression"], "The candidate draws something else than the default branch.")
    section("No baseline", groups["missing"],
            "The default branch has no picture for these: new or renamed screens, or ones it could not draw. "
            "Nothing was compared; review the candidate by eye.")
    section("Could not be captured", groups["error"], "The capture itself failed in the candidate.")
    text = "\n".join(lines)
    with open(os.path.join(out, "report.md"), "w") as f:
        f.write(text)
    with open(os.path.join(out, "summary.json"), "w") as f:
        json.dump({"counts": n, "failing": failing, "verdict": verdict, "exit": status,
                   "changes": [{k: r.get(k) for k in ("screen", "combo", "status", "detail", "files")}
                               for g in ("regression", "missing", "error") for r in groups[g]]}, f, indent=1)
    print(text)
    sys.exit(status)


def cmd_default_branch(args):
    repo = "."
    if args[:1] == ["--repo"] and len(args) == 2:
        repo = args[1]
    elif args:
        sys.exit(__doc__)

    def git(*a):
        p = subprocess.run(["git", "-C", repo, *a], capture_output=True, text=True)
        return p.returncode, p.stdout.strip()

    code, ref = git("symbolic-ref", "--quiet", "refs/remotes/origin/HEAD")
    if code == 0 and ref.startswith("refs/remotes/origin/"):
        print(ref[len("refs/remotes/origin/"):])
        return
    for name in ("main", "master"):
        if git("rev-parse", "--verify", "--quiet", f"refs/remotes/origin/{name}")[0] == 0:
            print(name)
            return
    fail("no default branch: origin has neither HEAD, main nor master")


def cmd_guard(args):
    changed = prefix = None
    label = "goldens-approved"
    labels = []
    it = iter(args)
    for a in it:
        if a == "--changed":
            changed = next(it, None)
        elif a == "--goldens":
            prefix = next(it, None)
        elif a == "--label":
            label = next(it, label)
        elif a == "--labels":
            labels = [x.strip() for x in next(it, "").split(",") if x.strip()]
        else:
            sys.exit(__doc__)
    if not changed or not prefix:
        sys.exit(__doc__)
    try:
        with open(changed) as f:
            files = [x.strip() for x in f if x.strip()]
    except OSError as e:
        fail(f"cannot read {changed}: {e}")
    prefix = prefix.rstrip("/") + "/"
    touched = [x for x in files if x.startswith(prefix)]
    if touched and label not in labels:
        print(f"visual-diff: {len(touched)} golden file(s) change under {prefix} without the `{label}` label "
              f"(first: {touched[0]}). Goldens are updated only after a reviewer approved the new pictures.",
              file=sys.stderr)
        sys.exit(1)
    print(f"goldens: {len(touched)} changed" + (f", approved by `{label}`" if touched else ""))


def main():
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        print(__doc__)
        sys.exit(0 if len(sys.argv) > 1 else 2)
    cmd, args = sys.argv[1], sys.argv[2:]
    {"report": cmd_report, "default-branch": cmd_default_branch, "guard": cmd_guard}.get(
        cmd, lambda _: sys.exit(__doc__))(args)


if __name__ == "__main__":
    main()
