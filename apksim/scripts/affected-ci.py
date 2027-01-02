#!/usr/bin/env python3
"""Pull-request test selection for CI, with a full-suite fallback (docs/affected-tests.md "In CI").

  affected-ci.py meta DEPS --sha SHA [--run-id ID --run-url URL --apk NAME...] --out meta.json
      On the default branch, after a successful full run that recorded DEPS (instrument.py --record-deps): writes the
      file that identifies the build the map came from. Publish DEPS, meta.json and the run's timings.xml together.
  affected-ci.py plan --deps DEPS --meta meta.json [--diff REV] [--ignore GLOB]... [--apk NAME...] [--base REF]
                      [--max-age-days N] --out plan.json [--summary FILE]
      The diff is from the map's own commit to this checkout (so main's commits since the recording count), unless
      --diff says otherwise. Decides, without running a test: "selected" (some tests), "none" (no test is reached) or "full", with the reason
      for a full run. DEPS or meta missing, unreadable, not this instrument.py's version, recorded from other APKs, from
      a commit that is not in this checkout's history or not an ancestor of --base, or older than --max-age-days:
      full. A change the class map cannot see (a manifest, a resource, a build file): full, naming the file.
  affected-ci.py run --plan plan.json --mode report|enforce [--summary FILE] -- INSTRUMENT.PY ARGS...
      report: runs the whole suite and shows what selection would have skipped. enforce: runs what the plan says.
      Writes the counts, reasons and elapsed time to the summary (CI: $GITHUB_STEP_SUMMARY). Exits with
      instrument.py's status.
"""
import argparse, datetime, hashlib, json, os, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import affected  # noqa: E402


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def git(repo, *args):
    return subprocess.run(["git", "-C", repo, *args], capture_output=True, text=True)


def cmd_meta(a):
    doc = affected.read_deps(a.deps)
    meta = {
        "sha": a.sha, "run_id": a.run_id, "run_url": a.run_url,
        "created": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
        "deps_sha256": sha256(a.deps), "deps_version": doc["version"], "apks": a.apk or doc["apks"],
        "tests": len(doc["tests"]), "named": doc.get("named"),
    }
    with open(a.out, "w") as f:
        json.dump(meta, f, indent=1)
    print(f"map of {meta['tests']} tests from {a.sha[:10]} ({a.run_url or 'no run url'}) in {a.out}", file=sys.stderr)


def full(reason, **more):
    return {"decision": "full", "reason": reason, **more}


def decide(a):
    """The plan: a dict with decision, reason, counts and per-file notes. Never raises on a bad map: that is a fallback."""
    try:
        with open(a.meta) as f:
            meta = json.load(f)
    except (OSError, ValueError) as e:
        return full(f"no dependency map metadata ({a.meta}: {e.__class__.__name__}): nothing identifies the build it came from")
    if not os.path.exists(a.deps):
        return full(f"no dependency map ({a.deps}), recorded at {meta.get('sha', '?')[:10]}", meta=meta)
    try:
        if sha256(a.deps) != meta.get("deps_sha256"):
            return full("the dependency map is not the one its metadata describes (checksum differs)", meta=meta)
        doc = affected.read_deps(a.deps)
    except (OSError, ValueError, EOFError, SystemExit) as e:
        return full(f"the dependency map cannot be read ({e})", meta=meta)
    if a.apk and sorted(a.apk) != sorted(doc["apks"]):
        return full(f"the map was recorded from {', '.join(doc['apks'])}, this run tests {', '.join(a.apk)}", meta=meta)
    sha = meta.get("sha", "")
    if git(a.repo, "cat-file", "-e", sha + "^{commit}").returncode:
        return full(f"the map's commit {sha[:10]} is not in this checkout (shallow clone?)", meta=meta)
    if a.base and git(a.repo, "merge-base", "--is-ancestor", sha, a.base).returncode:
        return full(f"the map's commit {sha[:10]} is not an ancestor of {a.base}", meta=meta)
    try:
        created = datetime.datetime.fromisoformat(meta["created"])
        if created.tzinfo is None:
            created = created.replace(tzinfo=datetime.timezone.utc)
        age = (datetime.datetime.now(datetime.timezone.utc) - created).days
    except (KeyError, ValueError, TypeError):
        return full("the map's metadata has no creation time", meta=meta)
    if age > a.max_age_days:
        return full(f"the map is {age} days old (limit {a.max_age_days})", meta=meta)
    # From the map's own commit to this checkout, so main's commits since the recording count too (not only the branch's).
    try:
        changed = affected.changed_files(None, a.diff or sha, a.repo)
        return plan_for(a, doc, meta, changed)
    except (subprocess.CalledProcessError, KeyError, TypeError, ValueError) as e:
        return full(f"the plan could not be made ({e.__class__.__name__}: {e})", meta=meta)


def plan_for(a, doc, meta, changed):
    if not changed:
        return {"decision": "none", "reason": "the diff changes no file", "selected": 0, "total": len(doc["tests"]), "diff": a.diff or meta["sha"], "notes": [], "meta": meta}
    classes, notes = affected.affected_classes(doc, changed, None, a.ignore)
    if classes is None:
        return full(notes, changed=len(changed), meta=meta)
    listing = [tuple(t.split("#", 1)) for t in doc["tests"]]
    chosen, _ = affected.select(doc, listing, classes)
    return {"decision": "selected" if chosen else "none", "reason": f"{len(changed)} changed files", "selected": len(chosen),
            "total": len(listing), "diff": a.diff or meta["sha"], "notes": notes, "tests": [f"{c}#{m}" for c, m in chosen], "meta": meta}


def summary_text(plan, mode, elapsed=None, status=None, timings=None):
    m = plan.get("meta") or {}
    out = ["### Affected tests", ""]
    src = f"map from `{m['sha'][:10]}`" + (f" ([run]({m['run_url']}))" if m.get("run_url") else "") if m.get("sha") else "no map"
    out.append(f"Mode: **{mode}**; {src}.")
    if plan["decision"] == "full":
        out.append(f"\n**Full suite.** Fallback reason: {plan['reason']}")
    else:
        out.append(f"\n**{plan['selected']} of {plan['total']} tests selected** ({plan['reason']}).")
        out += [""] + [f"- {n}" for n in plan.get("notes", [])]
        out.append("- tests added since the recording, and tests of new source files, run as well (not counted here)")
        if timings:
            est = sum(timings.get(tuple(t.split("#", 1)), 0) for t in plan.get("tests", []))
            allt = sum(timings.values())
            out.append(f"\nMeasured time in the map's run: selected {est:.0f} s of {allt:.0f} s.")
        if mode == "report":
            out.append("\nReporting only: the whole suite ran.")
    if elapsed is not None:
        out.append(f"\nElapsed: {elapsed:.0f} s" + (f", exit status {status}" if status else "") + ".")
    return "\n".join(out) + "\n"


def emit(text, path):
    print(text)
    if path:
        with open(path, "a") as f:
            f.write(text)


def cmd_plan(a):
    plan = decide(a)
    with open(a.out, "w") as f:
        json.dump(plan, f, indent=1)
    emit(summary_text(plan, "plan"), a.summary)


def drop_missing_timings(args):
    """instrument.py stops on a --timings file that is not there; with no map downloaded (the first run, an expired
    artifact) there is none, and the whole-suite fallback must still run, so the option is left out."""
    out, i = [], 0
    while i < len(args):
        x = args[i]
        if x == "--timings" and i + 1 < len(args):
            if args[i + 1] == "off" or os.path.exists(args[i + 1]):
                out += [x, args[i + 1]]
            else:
                print(f"run: {args[i + 1]} is not there: instrument.py runs without --timings", file=sys.stderr)
            i += 2
            continue
        if x.startswith("--timings=") and x != "--timings=off" and not os.path.exists(x.split("=", 1)[1]):
            print(f"run: {x.split('=', 1)[1]} is not there: instrument.py runs without --timings", file=sys.stderr)
            i += 1
            continue
        out.append(x)
        i += 1
    return out


def cmd_run(a, rest):
    with open(a.plan) as f:
        plan = json.load(f)
    if not rest:
        sys.exit("run: give instrument.py and its arguments after --")
    args = drop_missing_timings(list(rest))
    if a.mode == "enforce" and plan["decision"] != "full":
        args += ["--affected-by", a.deps, "--diff", plan["diff"]] + [x for g in a.ignore for x in ("--ignore", g)]
    start = time.time()
    status = subprocess.run(args).returncode
    timings = affected.read_timings([a.timings]) if a.timings and os.path.exists(a.timings) else None
    emit(summary_text(plan, a.mode, time.time() - start, status, timings), a.summary)
    sys.exit(status)


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    m = sub.add_parser("meta")
    m.add_argument("deps"); m.add_argument("--sha", required=True); m.add_argument("--run-id", default="")
    m.add_argument("--run-url", default=""); m.add_argument("--apk", action="append"); m.add_argument("--out", required=True)
    pl = sub.add_parser("plan")
    pl.add_argument("--deps", required=True); pl.add_argument("--meta", required=True); pl.add_argument("--diff")
    pl.add_argument("--ignore", action="append", default=[]); pl.add_argument("--apk", action="append")
    pl.add_argument("--base"); pl.add_argument("--repo", default="."); pl.add_argument("--max-age-days", type=int, default=14)
    pl.add_argument("--out", required=True); pl.add_argument("--summary")
    r = sub.add_parser("run")
    r.add_argument("--plan", required=True); r.add_argument("--mode", choices=["report", "enforce"], default="report")
    r.add_argument("--deps"); r.add_argument("--ignore", action="append", default=[])
    r.add_argument("--timings"); r.add_argument("--summary")
    argv = sys.argv[1:]
    rest = []
    if "--" in argv:
        i = argv.index("--")
        argv, rest = argv[:i], argv[i + 1:]
    a = p.parse_args(argv)
    if a.cmd == "meta":
        cmd_meta(a)
    elif a.cmd == "plan":
        cmd_plan(a)
    else:
        if a.mode == "enforce" and not a.deps:
            p.error("--mode enforce needs --deps")
        cmd_run(a, rest)


if __name__ == "__main__":
    main()
