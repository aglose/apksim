#!/usr/bin/env python3
"""Checks scripts/coverage-diff.py (docs/coverage.md "Changed lines") on a synthetic example: two shards, a retry, a
diff with covered and uncovered lines, a file with no executable change, an unmapped file, and the data-less cases.
No emulator or APK needed; CI runs it with the other Python checks."""
import json, os, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, "coverage-diff.py")
bad = []


def check(ok, what):
    print(("  ok    " if ok else "  FAIL  ") + what)
    if not ok:
        bad.append(what)


def cov(path, rows):
    """rows: [(class, source, [(method, desc, hits, {line: hits})])] in the .cov format."""
    with open(path, "w") as f:
        for cls, src, methods in rows:
            f.write(f"C\t{cls}\tapp\t{src}\n")
            for m, d, h, lines in methods:
                f.write(f"M\t{m}\t{d}\t{h}\n")
                for ln, lh in sorted(lines.items()):
                    f.write(f"L\t{ln}\t{lh}\n")


def run(args):
    r = subprocess.run([sys.executable, "-I", TOOL] + args, capture_output=True, text=True)
    return r.returncode, r.stdout, r.stderr


tmp = tempfile.mkdtemp(prefix="covdiff-check-")
A, B, C = (os.path.join(tmp, n) for n in "ABC")
for d in (A, B, C):
    os.makedirs(d)
CLS = "com/example/Foo"
# The universe: Foo.kt executable lines 10-14 and 20-21; Bar.kt line 5. Nothing ran in it.
uni = [(CLS, "Foo.kt", [("a", "()V", 0, {10: 0, 11: 0, 12: 0}), ("b", "()V", 0, {13: 0, 14: 0, 20: 0, 21: 0})]),
       ("com/example/Bar", "Bar.kt", [("c", "()V", 0, {5: 0})])]
cov(os.path.join(A, "universe-x.cov"), uni)
cov(os.path.join(B, "universe-x.cov"), uni)
# Shard A ran a() lines 10,11; shard B (and its retry) ran line 12 and b() line 13.
cov(os.path.join(A, "cov-1-0.cov"), [(CLS, "Foo.kt", [("a", "()V", 1, {10: 1, 11: 2})])])
cov(os.path.join(B, "cov-2-0.cov"), [(CLS, "Foo.kt", [("a", "()V", 1, {12: 1}), ("b", "()V", 1, {13: 1})])])
cov(os.path.join(B, "cov-2-1.cov"), [(CLS, "Foo.kt", [("a", "()V", 1, {12: 3})])])

DIFF = """diff --git a/app/src/main/java/com/example/Foo.kt b/app/src/main/java/com/example/Foo.kt
--- a/app/src/main/java/com/example/Foo.kt
+++ b/app/src/main/java/com/example/Foo.kt
@@ -9,0 +10,5 @@
+    val x = 1
+    val y = 2
+    val z = 3
+    foo()
+    bar()
@@ -30 +25,2 @@
-old
+// a comment
+val w = 4
diff --git a/app/src/main/java/com/example/Bar.kt b/app/src/main/java/com/example/Bar.kt
--- a/app/src/main/java/com/example/Bar.kt
+++ b/app/src/main/java/com/example/Bar.kt
@@ -4,0 +6,2 @@
+// only comments
+// here
diff --git a/app/src/main/java/com/example/Baz.kt b/app/src/main/java/com/example/Baz.kt
--- a/app/src/main/java/com/example/Baz.kt
+++ b/app/src/main/java/com/example/Baz.kt
@@ -1,0 +1,3 @@
+class Baz
+fun a() = 1
+fun b() = 2
diff --git a/README.md b/README.md
--- a/README.md
+++ b/README.md
@@ -1,0 +1 @@
+text
"""
diff = os.path.join(tmp, "d.diff")
open(diff, "w").write(DIFF)

print("two shards, a retry, a full diff")
out = os.path.join(tmp, "out")
rc, md, err = run([A, B, "--diff", diff, "--out", out, "--expect-shards", "2", "--source-prefix", "app/src/main/java/",
                   "--link-base", "https://example.test/blob/abc"])
assert rc == 0, err
j = json.load(open(os.path.join(out, "changed.json")))
# Foo.kt added lines 10-14 (all executable; 10,11,12,13 covered, 14 not) and 25,26 (not in the report).
check(rc == 0, "exit status 0")
check(j["summary"]["executable"] == 5 and j["summary"]["covered"] == 4 and j["summary"]["uncovered"] == 1,
      f"totals 4 of 5 executable changed lines covered: {j['summary']}")
check("| `app/src/main/java/com/example/Foo.kt` | 4 | 5 | [14](https://example.test/blob/abc/app/src/main/java/com/example/Foo.kt#L14) |" in md,
      "Foo.kt row names the uncovered line 14 with a link")
check(j["summary"]["no_code"] == 1 and "only comments" not in md and "no executable changed lines" in md,
      "Bar.kt (comments only) is 'no executable lines', not zero coverage")
check(j["summary"]["unmapped"] == 1 and "`app/src/main/java/com/example/Baz.kt` | unmapped" in md,
      "Baz.kt is unmapped, not zero coverage")
check(j["summary"]["not_code"] == 1, "README.md is not source")
check(not j["warnings"], "no warnings when every shard is there")
for f in ("jacoco.xml", "lcov.info", "index.html", "changed.html", "changed.md", "changed.json"):
    check(os.path.exists(os.path.join(out, f)), f"{f} written")
check("<tr class=\"u\"><td class=\"n\">14</td>" in open(os.path.join(out, "changed.html")).read(),
      "changed.html marks line 14 uncovered")

print("a missing shard and a partial suite")
out2 = os.path.join(tmp, "out2")
rc, md, _ = run([A, C, "--diff", diff, "--out", out2, "--expect-shards", "3", "--partial", "only class Foo ran",
                 "--source-prefix", "app/src/main/java/"])
j = json.load(open(os.path.join(out2, "changed.json")))
check(sum("missing shard" in w for w in j["warnings"]) == 2 and any("partial suite: only class Foo ran" in w for w in j["warnings"]),
      "empty COVDIR, a short COVDIR list and --partial are all reported")

print("no data at all")
out3 = os.path.join(tmp, "out3")
rc, md, _ = run([C, "--diff", diff, "--out", out3, "--source-prefix", "app/src/main/java/"])
j = json.load(open(os.path.join(out3, "changed.json")))
check(rc == 0 and j["no_data"] and "No coverage data" in md and "covered (" not in md, "no data is not zero coverage")

print("no universe file")
D = os.path.join(tmp, "D")
os.makedirs(D)
cov(os.path.join(D, "cov-1-0.cov"), [(CLS, "Foo.kt", [("a", "()V", 1, {10: 1})])])
out4 = os.path.join(tmp, "out4")
rc, md, _ = run([D, "--diff", diff, "--out", out4, "--source-prefix", "app/src/main/java/"])
check("no universe file" in md, "a run without a universe file is flagged")

# A shard can leave only its universe, and without any universe an absent line is not known to be non-executable.
empty = os.path.join(tmp, "empty")
os.makedirs(empty)
cov(os.path.join(empty, "universe-x.cov"), uni)
rc, md, _ = run([empty, "--diff", diff, "--out", out3])
check("missing shard" in md and "No coverage data" in md, "universe alone is a missing shard")
missing = os.path.join(tmp, "missing.diff")
with open(missing, "w") as f:
    f.write("--- a/Foo.kt\n+++ b/com/example/Foo.kt\n@@ -13,0 +14 @@\n+bar()\n")
rc, md, _ = run([D, "--diff", missing, "--out", out4])
j = json.load(open(os.path.join(out4, "changed.json")))
check("missing universe" in md and "1 with unknown coverage" in md and j["summary"].get("unknown") == 1
      and j["summary"]["no_code"] == 0, "unknown coverage is counted separately in both summaries")

print("a real git diff")
repo = os.path.join(tmp, "repo")
os.makedirs(os.path.join(repo, "app/src/main/java/com/example"))
env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@e.test", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@e.test")
g = lambda *a: subprocess.run(["git", "-C", repo] + list(a), check=True, capture_output=True, env=env)
g("init", "-q", "-b", "main")
open(os.path.join(repo, "app/src/main/java/com/example/Foo.kt"), "w").write("\n".join(f"l{i}" for i in range(1, 10)) + "\n")
g("add", "."); g("commit", "-qm", "base")
g("checkout", "-qb", "pr")
open(os.path.join(repo, "app/src/main/java/com/example/Foo.kt"), "a").write("\n".join(f"n{i}" for i in range(10, 15)) + "\n")
g("commit", "-qam", "change")
out5 = os.path.join(tmp, "out5")
rc, md, _ = run([A, B, "--base", "main", "--repo", repo, "--out", out5, "--source-prefix", "app/src/main/java/"])
j = json.load(open(os.path.join(out5, "changed.json")))
check(j["summary"]["covered"] == 4 and j["summary"]["executable"] == 5, "--base reads the same totals from git")

# As in the Actions depth-two checkout, use the merge commit's first parent even when main advanced.
g("checkout", "-q", "main")
open(os.path.join(repo, "Other.kt"), "w").write("class Other\n")
g("add", "."); g("commit", "-qm", "unrelated base change")
g("merge", "-q", "--no-ff", "-m", "merge for test", "pr")
shallow = os.path.join(tmp, "shallow")
g("clone", "-q", "--no-local", "--depth", "2", repo, shallow)
rc, md, err = run([A, B, "--base", "HEAD^1", "--repo", shallow, "--out", os.path.join(tmp, "merge")])
check(rc == 0 and "4 of 5" in md and "Other.kt" not in md, "depth-two diff excludes changes on the base branch")

print("an added line that looks like a header")
sys.path.insert(0, HERE)
import importlib.util
sp = importlib.util.spec_from_file_location("cd", TOOL); cd = importlib.util.module_from_spec(sp); sp.loader.exec_module(cd)
d = cd.parse_diff("--- a/x.kt\n+++ b/x.kt\n@@ -1,0 +5,3 @@\n+a\n+++ b\n+c\n")
check(d == {"x.kt": {5: "a", 6: "++ b", 7: "c"}}, f"a '+++ ' content line stays a line: {d}")
rc, md, _ = run([A, "--base", "nothere", "--repo", repo, "--out", os.path.join(tmp, "o6")])
check(rc == 0 and "could not be read" in md, "an unreadable diff exits 0 with a warning")

print("FAILED" if bad else "ok")
sys.exit(1 if bad else 0)
