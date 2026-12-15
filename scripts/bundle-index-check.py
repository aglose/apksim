#!/usr/bin/env python3
"""Checks the bundle index (docs/ci-bundles.md) without a test run: instrument.py's index.json for two shards, one with an
assertion failure (a full bundle) and one with a process that died (only process.txt and failure.txt), then
bundle-index.py's merge, its links, its summary (and the public one), and a shard that sent no index.
Usage: bundle-index-check.py"""
import importlib.util, json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
spec = importlib.util.spec_from_file_location("instrument", os.path.join(HERE, "instrument.py"))
ins = importlib.util.module_from_spec(spec)
spec.loader.exec_module(ins)
problems = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        problems.append(what)


def bundle(local, c, m, files):
    d = os.path.join(local, ins.bundle_folder(c, m))
    os.makedirs(d)
    for n in files:
        open(os.path.join(d, n), "w").write(f"{n}\n")
    return d


def main():
    root = tempfile.mkdtemp(prefix="bundle-index-")
    # shard 0: an assertion failure with the full bundle, a retried one, and a test that passed
    s0 = os.path.join(root, "bundles-0")
    os.makedirs(s0)
    full = ["failure.txt", "screen.png", "nodes.txt", "windows.txt", "logcat.txt", "threads.txt", "looper.txt", "repro.sh"]
    b1 = bundle(s0, "a.CheckoutTest", "total shows tax", full)
    ins.RETRIED[("a.CheckoutTest", "flaky")] = (1, "first try")
    b2 = bundle(s0, "a.CheckoutTest", "flaky", full)
    results = [("a.CheckoutTest", "total shows tax", "failed", "java.lang.AssertionError: token=SECRET123 not shown\n at x", 1.0),
               ("a.CheckoutTest", "flaky", "failed", "boom", 1.0), ("a.CheckoutTest", "ok", "passed", "", 0.5)]
    redact = ins.redactions(["--bundles-redact", "SECRET[0-9]+"])
    ins.write_index_json(s0, results, {("a.CheckoutTest", "total shows tax"): b1, ("a.CheckoutTest", "flaky"): b2}, {},
                         "shard-0", redact)
    doc0 = json.load(open(os.path.join(s0, "index.json")))
    t = {x["test"]: x for x in doc0["tests"]}
    full_t = t["a.CheckoutTest#total shows tax"]
    check(len(doc0["tests"]) == 2 and "a.CheckoutTest#ok" not in t, "the index lists failures, not passes")
    check(full_t["kind"] == "assertion" and not full_t["partial"] and full_t["attempt"] == 1, "an assertion failure: full evidence")
    check({"screen", "ui_tree", "log", "threads", "repro", "failure"} <= set(full_t["files"]), "screen, tree, log, threads, repro linked")
    check("SECRET123" not in json.dumps(doc0) and "[redacted]" in full_t["message"], "the message is redacted")
    check(t["a.CheckoutTest#flaky"]["attempt"] == 2, "a retried test's index entry is attempt 2")
    # shard 1: the process died: instrument.py wrote process.txt and failure.txt only
    s1 = os.path.join(root, "bundles-1")
    os.makedirs(s1)
    ins.RETRIED.clear()
    r1 = [("b.CrashTest", "kills the process", "failed", "apksim exited with status 134 before the test ended\ntail", None)]
    got = ins.collect_bundles(s1, r1)
    ins.write_index_json(s1, r1, got, {}, "shard-1")
    c = json.load(open(os.path.join(s1, "index.json")))["tests"][0]
    check(c["kind"] == "process-died" and c["partial"], "a process crash: partial evidence")
    check(set(c["files"]) == {"failure", "process"} and set(c["missing"]) == {"screen", "ui_tree", "log", "threads"},
          f"only process.txt and failure.txt exist, the rest named missing ({sorted(c['files'])})")
    # shard 2: nothing uploaded an index
    os.makedirs(os.path.join(root, "bundles-2"))
    r = subprocess.run([sys.executable, os.path.join(HERE, "bundle-index.py"), root, "--base-url", "https://ci.example/a b/run 1",
                        "--expect", "3"], capture_output=True, text=True)
    check(r.returncode == 1 and "bundles-2: no index.json" in r.stderr, "a shard without an index fails the merge and is named")
    m = json.load(open(os.path.join(root, "index.json")))
    ts = {x["test"]: x for x in m["tests"]}
    x = ts["a.CheckoutTest#total shows tax"]
    check(x["files"]["screen"] == "bundles-0/" + ins.bundle_folder("a.CheckoutTest", "total shows tax") + "/screen.png",
          "merged paths start with the shard folder")
    check(x["urls"]["screen"].startswith("https://ci.example/a b/run 1/bundles-0/") and x["urls"]["screen"].endswith("/screen.png"),
          "URLs are the base plus the percent-encoded path")
    check(ts["b.CrashTest#kills the process"]["shard"] == "shard-1" and m["expected_shards"] == 3, "keyed by shard")
    s = open(os.path.join(root, "summary.md")).read()
    check("process-died" in s and "(missing: screen, ui_tree, log, threads)" in s, "the summary shows the partial evidence")
    subprocess.run([sys.executable, os.path.join(HERE, "bundle-index.py"), root, "--public",
                    "--summary", os.path.join(root, "public.md")], capture_output=True)
    pub = open(os.path.join(root, "public.md")).read()
    check("screen" not in pub.replace("process-died", "") and "AssertionError" not in pub and "boom" not in pub,
          "the public summary has no messages and no links")
    print("\n" + ("FAILED: " + "; ".join(problems) if problems else "all ok"))
    sys.exit(1 if problems else 0)


main()
