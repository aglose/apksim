#!/usr/bin/env python3
"""Checks the bundle index (docs/ci-bundles.md) without a test run: instrument.py's index.json for two shards, one with an
assertion failure (a full bundle) and one with a process that died (only process.txt and failure.txt), then
bundle-index.py's merge, its links, its summary (and the public one), and a shard that sent no index.
Also checks output reuse and refusal with a stand-in launcher.
Usage: bundle-index-check.py"""
import fcntl, importlib.util, json, os, shlex, subprocess, sys, tempfile
from pathlib import Path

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


def output_checks(root):
    """Run the real CLI against a stand-in, including remote names for the same mounted output."""
    root = Path(root)
    runner = root / "runner.py"
    stem = ins.bundle_folder("p.C", "sample")
    runner.write_text(f"""
import os, signal, sys
from pathlib import Path
Path("launched").touch()
def output(option):
    return Path("mount") / sys.argv[sys.argv.index(option) + 1]
failed = sys.argv[1] not in ("pass", "other")
if failed:
    case = output("--bundles") / {stem!r}
    case.mkdir(parents=True)
    (case / "failure.txt").write_text("failure")
    movie = output("--record-dir") / {stem!r}
    Path(str(movie) + ".mp4").write_text("movie")
    Path(str(movie) + ".mp4.part").write_text("partial")
    Path(str(movie) + ".json").write_text('{{"start_epoch_ms":123}}')
    (output("--coverage") / "cov-1-abc.cov").write_text("C\\tp/C\\tapp\\tC.kt\\nM\\tf\\t()V\\t1\\nL\\t2\\t1\\n")
    (output("--coverage") / "universe-0123456789abcdef.cov").write_text("V\\t1\\n")
    if sys.argv[1] == "partial":
        (output("--coverage") / "cov-1-abc.cov.1-def.tmp").write_text("partial")
    if sys.argv[1] == "interrupt":
        os.kill(os.getppid(), signal.SIGTERM)
print("INSTRUMENTATION_STATUS: class=p.Other" if sys.argv[1] == "other" else "INSTRUMENTATION_STATUS: class=p.C")
print("INSTRUMENTATION_STATUS: test=sample")
print("INSTRUMENTATION_STATUS_CODE:", -2 if failed else 0)
print("INSTRUMENTATION_CODE: -1")
sys.exit(int(failed))
""")
    launched = root / "launched"
    out = root / "mount" / "artifacts"
    cov = root / "mount" / "cov[1]"
    xml = root / "results.xml"
    env = dict(os.environ, HOME=str(root), APKSIM_HOME=str(root / "state"), APKSIM_TIMINGS="off")
    env.pop("APKSIM_JOBS", None)

    def run(mode, *args):
        if launched.exists():
            launched.unlink()
        return subprocess.run([sys.executable, os.path.join(HERE, "instrument.py"), "app", "test", "--xml", xml,
                               "--apksim", shlex.join([sys.executable, str(runner), mode]), *args],
                              cwd=root, env=env, capture_output=True, text=True, timeout=15).returncode

    coverage = ["--coverage", cov.name, "--coverage-local", cov]
    artifacts = ["--bundles", out.name, "--bundles-local", out, "--record", "all", "--record-dir", out.name,
                 "--record-local", out]
    options = artifacts + coverage
    case = out / stem
    sibling = cov.with_name("cov1") / "cov-2-abc.cov"
    sibling.parent.mkdir(parents=True)
    sibling.write_text("C\tp/Old\tapp\tOld.kt\nM\tg\t()V\t5\n")
    check(run("fail", *options) == 1 and (case / "failure.txt").exists() and "123" in xml.read_text()
          and "p/C" in (cov / "coverage.json").read_text() and "p/Old" not in (cov / "coverage.json").read_text()
          and sibling.exists(), "mounted outputs, shared movies, and only this coverage directory")
    check(run("pass", *options) == 0 and not case.parent.exists()
          and "apksim.recording" not in xml.read_text() and not json.loads((out / "index.json").read_text())["tests"]
          and not list(cov.iterdir()), "a pass clears verified artifacts, links and coverage from the failed run")
    check(run("pass", *options) == 0, "an unchanged passing run can also be reused")
    check(run("fail", *options) == 1 and (case / "failure.txt").exists(), "fresh failure after two passes")

    def refused(*args):
        return run("pass", *args) == 2 and not launched.exists()

    lock = os.open(cov, os.O_RDONLY | os.O_DIRECTORY)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX)
        check(refused(*options) and (case / "failure.txt").exists(),
              "a busy second output prevents cleanup of the first")
    finally:
        os.close(lock)
    (cov / "cov-1-abc.cov").write_text("changed")
    check(refused(*options) and (cov / "cov-1-abc.cov").read_text() == "changed" and (case / "failure.txt").exists(),
          "editing one coverage fragment protects both outputs")
    check(refused("--bundles-local", out), "a local bundle path alone cannot direct retry cleanup")
    if not case.is_dir():
        return  # a failed check above already lost the fixture
    notes = case / "notes"
    notes.write_text("keep")
    check(refused(*artifacts) and notes.read_text() == "keep" and (case / "failure.txt").exists(),
          "extra files in a previous bundle stop cleanup before launch")
    cov.rename(root / "changed-cov")
    out.rename(root / "with-notes")
    check(run("fail", *options) == 1 and (case / "failure.txt").exists(), "start in fresh directories after refusal")
    (case / "failure.txt").write_text("changed")
    check(refused(*artifacts) and (case / "failure.txt").read_text() == "changed", "same-size edits survive")
    target = root / "outside"
    target.mkdir()
    link = root / "link"
    link.symlink_to(target)
    check(refused("--bundles", link) and link.is_symlink() and not list(target.iterdir()), "a linked root is refused")
    receipt = cov / ins.OUTPUT_RECEIPT
    receipt.unlink()
    notes = root / "with-notes" / stem / "notes"
    receipt.symlink_to(notes)
    check(refused(*coverage) and notes.read_text() == "keep" and receipt.is_symlink(), "a linked receipt is refused")
    receipt.unlink()
    receipt.write_text('{"paths":["../outside"]}')
    check(refused(*coverage) and (cov / "coverage.json").exists(), "malformed metadata cannot select files")
    for i, (flags, names) in enumerate([
            (["--bundles"], ["index.html", "index.json", "x/y/process.txt", "x/y/notes", "x/z/failure.txt"]),
            (["--record", "all", "--record-dir"], ["x/y-deadbeef." + ext for ext in ("mp4", "avi", "json", "mp4.tmp", "mp4.part")]),
            (["--coverage"], ["cov-old.cov", "universe-old.cov", "jacoco.xml", "lcov.info", "coverage.json", "index.html"])]):
        d = root / str(i)
        for name in names:
            (d / name).parent.mkdir(parents=True, exist_ok=True)
            (d / name).write_text("keep")
        (d / "empty").mkdir()
        check(refused(*flags, d) and (d / "empty").is_dir() and all((d / n).read_text() == "keep" for n in names),
              f"{flags[-1]} refuses unowned files and empty subdirectories")
    out.rename(root / "saved")
    cov.rename(root / "saved-cov")
    check(run("interrupt", *options) == 143 and refused(*options) and (case / "failure.txt").exists(),
          "a stopped runner leaves partial evidence and no permission to clear it")

    # Finder can leave a file at the root or in a class after the previous receipt was written.
    out.rename(root / "interrupted")
    cov.rename(root / "interrupted-cov")
    out.mkdir()
    finder = out / ".DS_Store"
    finder.write_text("root")
    cov.mkdir()
    (cov / ".DS_Store").write_text("coverage")
    check(run("pass", *options) == 0 and finder.read_text() == "root" and (out / ins.OUTPUT_RECEIPT).is_file()
          and (cov / ins.OUTPUT_RECEIPT).is_file() and (cov / ".DS_Store").read_text() == "coverage",
          "Finder-seeded outputs get receipts even when no coverage was written")
    check(run("fail", *options) == 1, "create a failure for Finder checks")
    finder.write_text("root")
    class_info = case.parent / ".DS_Store"
    class_info.write_text("class")
    check(run("other", *options) == 0 and not case.exists() and finder.read_text() == "root"
          and class_info.read_text() == "class" and "apksim.bundle" not in xml.read_text(),
          "preserve Finder files and clear stale bundles even when the next run skips that class")
    check(run("fail", *options) == 1 and class_info.read_text() == "class" and (case / "failure.txt").exists(),
          "the same class can fail again without losing its Finder file")
    nested = case / ".DS_Store"
    nested.write_text("bundle")
    check(refused(*options) and nested.read_text() == "bundle" and (case / "failure.txt").exists(),
          "refuse metadata inside the folder the JVM empties on capture")
    nested.unlink()
    for level, location in (("root", finder), ("class", class_info), ("bundle", nested)):
        if location.exists():
            location.unlink()
        location.symlink_to(notes)
        check(refused(*options) and location.is_symlink() and notes.read_text() == "keep", f"{level}: reject a linked Finder file")
        location.unlink()
        os.link(notes, location)
        check(refused(*options) and location.samefile(notes), f"{level}: reject a hard-linked Finder file")
        location.unlink()
        location.mkdir()
        check(refused(*options) and location.is_dir(), f"{level}: reject a directory named .DS_Store")
        location.rmdir()
    check(run("pass", *options) == 0, "removing only the Finder entries restores reuse")

    # A killed coverage writer can leave a partial file even though the runner completes.
    out.rename(root / "finder")
    cov.rename(root / "finder-cov")
    tmp = cov / "cov-1-abc.cov.1-def.tmp"
    check(run("partial", *options) == 1 and (cov / ins.OUTPUT_RECEIPT).is_file() and tmp.is_file(),
          "a coverage temporary file does not prevent a completed run from marking its results")
    extra = cov / "universe-0123456789abcdef.cov.1-abc.tmp"
    extra.write_text("unowned")
    check(run("pass", *options) == 0 and tmp.read_text() == "partial" and extra.read_text() == "unowned"
          and not (cov / "coverage.json").exists() and run("pass", *options) == 0,
          "temporary files survive repeated reuse without contributing coverage")
    extra.unlink()
    extra.symlink_to(notes)
    check(refused(*options) and extra.is_symlink() and notes.read_text() == "keep", "refuse a linked coverage temporary")
    extra.unlink()
    (cov / ins.OUTPUT_RECEIPT).unlink()
    check(refused(*coverage) and tmp.read_text() == "partial", "a temporary alone never proves ownership")


def art_paths(root):
    """A guest runner may supply the name in the last status before its process dies."""
    local = root / "bundles"
    local.mkdir()
    (local / "linked").symlink_to(root)
    case = local / ins.bundle_folder("p.C", "sample")
    case.mkdir(parents=True)
    target = root / "keep"
    target.write_text("original")
    (case / "process.txt").symlink_to(target)
    saved = ins.ENGINE
    try:
        ins.ENGINE = "art"
        names = ("../other", str(root / "absolute"), "..", "nested/child", "linked", "p.C")
        found = ins.collect_bundles(local, [(name, "sample", "failed", "apksim died", 0) for name in names])
        check(not found and target.read_text() == "original" and not list(root.rglob("failure.txt")),
              "ART crash recovery ignores unsafe class names and links in bundle paths")
    finally:
        ins.ENGINE = saved


def main():
    with tempfile.TemporaryDirectory() as d:
        art_paths(Path(d))
        output_checks(d)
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
