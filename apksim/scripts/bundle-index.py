#!/usr/bin/env python3
"""Merges the shards' bundle indexes into one that a CI dashboard can link to (docs/ci-bundles.md).

Usage: bundle-index.py ROOT [--base-url URL] [--expect N] [--public] [--summary FILE]

Each shard of a run uploads its `instrument.py --bundles DIR` folder (with index.json) as its own artifact, and a last job
that runs even when a shard's test step failed downloads them all into ROOT, one folder per shard (ROOT/<folder>/index.json).
This writes ROOT/index.json: every shard's tests, keyed by test, shard and attempt, each file's path now relative to ROOT
(and, with --base-url, a `urls` map: URL + "/" + path, each part percent-encoded), plus a `shards` list that names a shard
folder with no index.json (the job died before the index was written: its artifact, if any, is all there is) and, with
--expect N, how many of N shards sent nothing. ROOT/summary.md (or --summary FILE) is a table of the failures with links,
for a job summary or a comment. --public leaves out each failure's message and every link but the index's own: for a place
anyone can read (a public PR comment), where a message may hold a screen's text or a token a redaction missed.
Exit 1 when a shard is missing (--expect) or an index cannot be read: the dashboard must not look complete when it is not.
"""
import argparse, json, os, sys, urllib.parse


def quote_path(path):
    return "/".join(urllib.parse.quote(part) for part in path.split("/"))


def merge(root, base_url=None, expect=None):
    shards, tests, problems = [], [], []
    for name in sorted(os.listdir(root)):
        d = os.path.join(root, name)
        if os.path.islink(d) or not os.path.isdir(d):
            continue
        idx = os.path.join(d, "index.json")
        if not os.path.isfile(idx):
            shards.append({"folder": name, "index": False})
            problems.append(f"{name}: no index.json")
            continue
        try:
            with open(idx) as f:
                doc = json.load(f)
            if doc.get("schema") != "apksim.bundle-index/1":
                raise ValueError(f"schema {doc.get('schema')!r}")
            entries = doc["tests"]
        except (OSError, ValueError, KeyError) as e:
            shards.append({"folder": name, "index": False})
            problems.append(f"{name}: index.json unreadable ({e})")
            continue
        shards.append({"folder": name, "index": True, "shard": doc.get("shard"), "totals": doc.get("totals")})
        for t in entries:
            t = dict(t)
            t["folder"] = name
            t["files"] = {k: f"{name}/{v}" for k, v in t.get("files", {}).items()}
            if t.get("bundle"):
                t["bundle"] = f"{name}/{t['bundle']}"
            if base_url:
                t["urls"] = {k: base_url.rstrip("/") + "/" + quote_path(v) for k, v in t["files"].items()}
            tests.append(t)
    got = sum(1 for s in shards if s["index"])
    if expect is not None and got < expect:
        problems.append(f"{expect - got} of {expect} shards sent no index")
    tests.sort(key=lambda t: (t["test"], str(t.get("shard")), t.get("attempt", 1)))
    return {"schema": "apksim.bundle-index.merged/1", "shards": shards, "expected_shards": expect, "problems": problems,
            "tests": tests}, problems


def summary(doc, public=False, base_url=None):
    failed = [t for t in doc["tests"] if t["status"] == "failed"]
    lines = [f"**{len(failed)} failed tests** in {sum(1 for s in doc['shards'] if s['index'])} shards"]
    for p in doc["problems"]:
        lines.append(f"- incomplete: {p}")
    if failed:
        lines += ["", "| test | shard | attempt | how it ended | evidence |", "|---|---|---|---|---|"]
    for t in failed:
        if public:
            evidence = "partial" if t["partial"] else "complete"
        else:
            urls = t.get("urls") or t["files"]
            evidence = ", ".join(f"[{k}]({urls[k]})" for k in sorted(urls)) or "none"
            evidence += f" (missing: {', '.join(t['missing'])})" if t["partial"] else ""
        msg = "" if public else (" " + t["message"].replace("|", "\\|").replace("\n", " ") if t["message"] else "")
        name = t['test'].replace('|', '\\|')
        lines.append(f"| `{name}` | {t['shard']} | {t['attempt']} | {t['kind']}{msg} | {evidence} |")
    return "\n".join(lines) + "\n"


def main():
    p = argparse.ArgumentParser(usage=__doc__)
    p.add_argument("root")
    p.add_argument("--base-url")
    p.add_argument("--expect", type=int)
    p.add_argument("--public", action="store_true")
    p.add_argument("--summary")
    a = p.parse_args()
    doc, problems = merge(a.root, a.base_url, a.expect)
    with open(os.path.join(a.root, "index.json"), "w") as f:
        json.dump(doc, f, indent=1)
        f.write("\n")
    with open(a.summary or os.path.join(a.root, "summary.md"), "w") as f:
        f.write(summary(doc, a.public, a.base_url))
    print(f"{len(doc['tests'])} tests from {sum(1 for s in doc['shards'] if s['index'])} shards"
          + "".join(f"\n  {x}" for x in problems), file=sys.stderr)
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
