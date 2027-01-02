#!/usr/bin/env python3
"""Checks scripts/pr-evidence.py (docs/bug-to-pr.md) with one offline recording and two separately built APKs (issue 1025).

Usage: pr-evidence-two-apks-check.py [BASE.apk FIXED.apk [OUT]] [--image IMAGE]

Defaults to testapks/replay-fix-fixture/replay-fix-base.apk and replay-fix-fixed.apk (rebuilt from source with
testapks/replay-fix-fixture/build.sh, same signing key, distinct SHA-256).

1. Confirms BASE.apk and FIXED.apk have distinct SHA-256 digests.
2. Records an offline task on BASE.apk (`--rec all --rec-checkpoint 0 --no-network`):
   Home ("Step 1: Home") -> checkpoint -> tap "Open Calculator" -> CalcActivity ("Order Summary") -> tap "Calculate"
   -> ResultActivity ("Total: 1.0"), capturing the "Total: 1.0" TextView's bounds.
3. Runs `pr-evidence.py verify` twice (initial + repeat) against BASE.apk and FIXED.apk:
   - Both runs exit 0 (**PASS**);
   - BASE.apk matches at every point with 0 differing pixels (no unrelated differences);
   - FIXED.apk matches all earlier points and first differs at the end (right after "Calculate"), with the largest diff
     region landing inside the "Total: 1.0" TextView's bounds;
   - Both runs report the same divergence point and pixel count.
4. Confirms `verify --expect same` on BASE.apk vs BASE.apk exits 0, and `verify` (expecting fix) on BASE.apk vs BASE.apk
   exits 1.
5. Runs `pr-evidence.py run` with a temporary git repo whose commit edits ResultActivity.java ("Total: 1.0" -> "Total: 8.0")
   and checks baseline, verify, diff (ResultActivity selected, text change reported), and comment (PASS + all 6 images).

--image IMAGE runs inside the Linux image. Each run writes into a fresh `run-*` subdirectory under OUT (default
work/pr-evidence-two-apks-check), leaving any existing files in OUT untouched.
"""
import argparse, hashlib, json, os, re, shutil, socket, subprocess, sys, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
FIXTURE = os.path.join(ROOT, "testapks/replay-fix-fixture")
problems = []
BUG, FIXED = "Total: 1.0", "Total: 8.0"


def read(path):
    try:
        with open(path, errors="replace") as f:
            return f.read()
    except OSError:
        return ""


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def check(ok, what, detail=""):
    print(("  ok    " if ok else "  FAIL  ") + what + (f": {detail}" if detail and not ok else ""), flush=True)
    if not ok:
        problems.append(what)
    return ok


class Drive:
    def __init__(self, port, log):
        self.s = None
        self.f = None
        for _ in range(900):
            s = None
            f = None
            try:
                s = socket.create_connection(("127.0.0.1", port), timeout=1)
                s.settimeout(60)
                f = s.makefile("rw")
                self.s, self.f = s, f
                if self("ping") == "pong":
                    return
                self.close()
            except OSError:
                if f is not None:
                    try:
                        f.close()
                    except OSError:
                        pass
                if s is not None:
                    try:
                        s.close()
                    except OSError:
                        pass
                self.s = None
                self.f = None
            time.sleep(0.2)
        raise SystemExit("the app never answered on its control port: " + read(log)[-3000:])

    def close(self):
        for h in (self.f, self.s):
            if h is not None:
                try:
                    h.close()
                except OSError:
                    pass
        self.f = None
        self.s = None

    def __call__(self, cmd):
        self.f.write(cmd + "\n")
        self.f.flush()
        return self.f.readline().strip()

    def nodes(self):
        return [(tuple(map(int, m.groups()[:4])), m.group(5))
                for m in re.finditer(r'\[(\d+),(\d+),(\d+),(\d+)\][^;]*?\stext="((?:[^"\\]|\\.)*)"', self("nodes"))]

    def screen_size(self):
        for rec in self("nodes tree").split("\x1e"):
            cols = rec.split("\t")
            if len(cols) >= 5 and cols[0] == "0":
                m = re.fullmatch(r"0,0,(\d+),(\d+)", cols[4])
                if m:
                    return int(m.group(1)), int(m.group(2))
        return (822, 1782)

    def texts(self):
        return [t for _, t in self.nodes()]

    def find_bounds(self, text, seconds=20):
        for _ in range(seconds * 4):
            for box, t in self.nodes():
                if t == text:
                    return box
            time.sleep(0.25)
        return None

    def tap_text(self, text, seconds=20):
        box = self.find_bounds(text, seconds)
        if not box:
            raise SystemExit(f'no "{text}" on screen: {self.texts()}')
        x1, y1, x2, y2 = box
        return self(f"tap {(x1 + x2) // 2} {(y1 + y2) // 2}")


def apksim():
    beside = os.path.join(ROOT, "apksim")
    return beside if os.path.isfile(beside) else "apksim"


def evidence():
    beside = os.path.join(HERE, "pr-evidence.py")
    if os.path.isfile(os.path.join(ROOT, "apksim")) and os.path.isfile(beside):
        return beside
    return shutil.which("pr-evidence.py") or beside


def record(out, base_apk):
    print("== record the bug on base APK")
    log = os.path.join(out, "record.log")
    result_box = None
    screen_size = (822, 1782)
    with open(log, "w") as lf:
        p = subprocess.Popen(
            [apksim(), "--control", "auto", "--headless", "--fresh", "--data-slots", "twoapkcheck",
             "--rec", "all", "--rec-checkpoint", "0", "--no-network", base_apk],
            stdout=lf, stderr=subprocess.STDOUT, cwd=out, env=dict(os.environ, APKSIM_STANDBY="0"))
        d = None
        try:
            port = None
            for _ in range(1200):
                m = re.search(r"\[apksim\] control port (\d+)", read(log))
                if m:
                    port = int(m.group(1))
                    break
                if p.poll() is not None:
                    break
                time.sleep(0.1)
            if port is None:
                raise SystemExit("record: no control port: " + read(log)[-3000:])
            d = Drive(port, log)
            d("settle 20000")
            screen_size = d.screen_size()
            check(d.find_bounds("Step 1: Home", 20) is not None, "home screen visible before checkpoint", str(d.texts()))
            cp = ""
            for _ in range(20):
                cp = d("rec checkpoint now")
                if cp.startswith("checkpoint #"):
                    break
                time.sleep(0.5)
            check(cp.startswith("checkpoint #"), f"checkpoint taken: {cp}")
            time.sleep(1.0)
            d.tap_text("Open Calculator")
            d("settle 10000")
            check(d.find_bounds("Order Summary", 20) is not None, "CalcActivity shows 'Order Summary' before Calculate", str(d.texts()))
            time.sleep(1.0)
            d.tap_text("Calculate")
            d("settle 10000")
            result_box = d.find_bounds(BUG, 20)
            check(result_box is not None, f"ResultActivity shows bug '{BUG}' at {result_box}", str(d.texts()))
            time.sleep(1.0)
            bundle = os.path.join(out, "bug.apkrec")
            s = d("rec save 60 " + bundle)
            check(s.startswith("saving"), f"saved recording: {s}")
            for _ in range(100):
                if "KB in" in d("rec"):
                    break
                time.sleep(0.2)
            d("quit")
            try:
                p.wait(timeout=60)
            except subprocess.TimeoutExpired:
                pass
        finally:
            if d is not None:
                d.close()
            if p.poll() is None:
                p.kill()
                try:
                    p.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    pass
    return bundle, result_box, screen_size


def make_repo(out):
    repo = os.path.join(out, "repo")
    src = os.path.join(repo, "src/dev/apksim/replayfixfixture/ResultActivity.java")
    os.makedirs(os.path.dirname(src))
    with open(src, "w") as f:
        f.write('package dev.apksim.replayfixfixture;\nclass ResultActivity {\n  static final String CALCULATED_TOTAL = "Total: 1.0";\n}\n')

    def git(*args):
        return subprocess.run(
            ["git", "-C", repo, "-c", "user.name=check", "-c", "user.email=check@example.invalid",
             "-c", "commit.gpgsign=false", *args], capture_output=True, text=True)

    use_git = shutil.which("git") is not None and git("init", "-q").returncode == 0
    if use_git:
        git("add", "-A")
        use_git = git("commit", "-q", "-m", "base").returncode == 0
    with open(src, "w") as f:
        f.write('package dev.apksim.replayfixfixture;\nclass ResultActivity {\n  static final String CALCULATED_TOTAL = "Total: 8.0";\n}\n')
    if use_git:
        git("add", "-A")
        use_git = git("commit", "-q", "-m", "fix total").returncode == 0
    if use_git:
        return repo, ["--diff", "HEAD~1"]
    return repo, ["--changed", "src/dev/apksim/replayfixfixture/ResultActivity.java"]


def run_evidence(out, name, args, want):
    log = os.path.join(out, name + ".log")
    t0 = time.time()
    p = subprocess.run([sys.executable, evidence()] + args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, cwd=out)
    with open(log, "w") as f:
        f.write(p.stdout)
    check(p.returncode == want, f"pr-evidence.py {name}: exit {p.returncode} (want {want}) in {time.time() - t0:.0f} s", p.stdout[-2500:])
    return p.stdout


def region_matches_box(region, frame_size, element_box, screen_size):
    """True when the replay diff region (in replay frame coordinates) overlaps the intentionally changed UI element."""
    if not region or not frame_size or not element_box:
        return False
    fw, fh = frame_size
    sw, sh = screen_size
    if fw <= 0 or fh <= 0 or sw <= 0 or sh <= 0:
        return False
    rx1, ry1, rx2, ry2 = region
    # Map the element's screen bounds into replay frame coordinates with a small margin for font antialiasing/padding.
    ex1 = element_box[0] * fw / sw - 12
    ey1 = element_box[1] * fh / sh - 12
    ex2 = element_box[2] * fw / sw + 12
    ey2 = element_box[3] * fh / sh + 12
    return rx1 >= ex1 and ry1 >= ey1 and rx2 <= ex2 and ry2 <= ey2


def inside(base_apk, fixed_apk, out):
    base_sha, fixed_sha = sha256(base_apk), sha256(fixed_apk)
    check(base_sha != fixed_sha, f"two distinct APK builds ({base_sha[:12]} vs {fixed_sha[:12]})")

    bundle, result_box, screen_size = record(out, base_apk)

    verify_results = []
    for attempt in (1, 2):
        print(f"== verify attempt {attempt} (base vs fixed)")
        vdir = os.path.join(out, f"verify-{attempt}")
        text = run_evidence(out, f"verify-{attempt}",
                            ["verify", bundle, "--base", base_apk, "--new", fixed_apk, "--out", vdir, "--", "--no-network"], 0)
        v = json.load(open(os.path.join(vdir, "pr-evidence.json"))) if os.path.exists(os.path.join(vdir, "pr-evidence.json")) else {}
        b, n = v.get("base", {}), v.get("new", {})
        check(v.get("ok") is True and "**PASS**" in text, f"attempt {attempt}: verify PASS", str(v.get("lines")))
        check(b.get("result") == "matched" and b.get("points", 0) >= 3 and b.get("max_pixels") == 0,
              f"attempt {attempt}: base matched all {b.get('points')} points with 0 differing pixels", str(b))
        first = n.get("first") or {}
        check(n.get("result") == "diverged" and first.get("label") == "end" and first.get("n") == n.get("points"),
              f"attempt {attempt}: fixed first differs at point {first.get('n')}/{n.get('points')} ({first.get('label')}, {first.get('pixels')} px)", str(n))
        regions = first.get("regions") or []
        check(len(regions) == 1 and first.get("regions_more", 0) == 0,
              f"attempt {attempt}: exactly 1 diff region (no unrelated differences): {regions}", str(first))
        if regions and result_box:
            check(region_matches_box(regions[0], first.get("size"), result_box, screen_size),
                  f"attempt {attempt}: diff region {regions[0]} of {first.get('size')} lies inside '{BUG}' bounds {result_box} of {screen_size}")
        verify_results.append((first.get("n"), first.get("label"), first.get("pixels"), regions[:1]))

    check(verify_results[0] == verify_results[1],
          f"repeats agree identically: {verify_results[0]} == {verify_results[1]}")

    print("== control checks: base vs base")
    run_evidence(out, "verify-same",
                 ["verify", bundle, "--base", base_apk, "--new", base_apk, "--out", os.path.join(out, "same"),
                  "--expect", "same", "--", "--no-network"], 0)
    t_fail = run_evidence(out, "verify-unchanged",
                          ["verify", bundle, "--base", base_apk, "--new", base_apk, "--out", os.path.join(out, "unchanged"),
                           "--", "--no-network"], 1)
    check("**FAIL**" in t_fail and "nothing visible changed" in t_fail, "unchanged APK fails as a fix", t_fail[-600:])

    print("== pr-evidence.py run (baseline + verify + diff + comment)")
    repo, change = make_repo(out)
    work = os.path.join(out, "work")
    text = run_evidence(out, "run",
                        ["run", bundle, "--base", base_apk, "--new", fixed_apk, "--work", work,
                         "--repo", repo, *change, "--depth", "3", "--", "--no-network"], 0)
    sel = json.load(open(os.path.join(work, "diff/select.json"))) if os.path.exists(os.path.join(work, "diff/select.json")) else {}
    walk = json.load(open(os.path.join(work, "diff/crawl.json"))) if os.path.exists(os.path.join(work, "diff/crawl.json")) else {}
    changed = [p for p in walk.get("compare", []) if p.get("status") == "changed"]
    check(len(sel.get("selected") or []) == 1 and "ResultActivity.java (source)" in text,
          "diff selects ResultActivity from ResultActivity.java", str(sel))
    check(len(changed) == 1, f"diff reports exactly 1 changed screen", str([(p.get("id"), p.get("status")) for p in walk.get("compare", [])]))
    replaced = (((changed[0].get("ui_diff") or {}).get("texts") or {}).get("replaced") or []) if changed else []
    check(any(a == BUG and b_ == FIXED for a, b_ in replaced), f"diff text replaced '{BUG}' -> '{FIXED}'", str(replaced))
    md = read(os.path.join(work, "comment.md"))
    imgs = os.path.join(work, "comment-images")
    names = sorted(os.listdir(imgs)) if os.path.isdir(imgs) else []
    check("**PASS**" in md and FIXED in md and "→" in md, "comment has PASS verdict and text diff", md[:800])
    check({"replay-recorded.jpg", "replay-new.jpg", "replay-diff.png"} <= set(names),
          f"comment copied replay pictures: {names}")
    stems = [x for x in names if x.startswith("screen-")]
    check(len(stems) == 3 and all(any(x.endswith(e) for x in stems) for e in ("-before.png", "-after.png", "-diff.png")),
          f"comment copied screen before/after/diff pictures: {stems}")

    print()
    if problems:
        print(f"pr-evidence-two-apks-check: {len(problems)} problem(s):")
        for p_ in problems:
            print("  - " + p_)
        return 1
    print("pr-evidence-two-apks-check: all good")
    return 0


def main():
    import tempfile
    ap = argparse.ArgumentParser(usage=__doc__)
    ap.add_argument("base_apk", nargs="?", default=os.path.join(FIXTURE, "replay-fix-base.apk"))
    ap.add_argument("fixed_apk", nargs="?", default=os.path.join(FIXTURE, "replay-fix-fixed.apk"))
    ap.add_argument("out", nargs="?", default=os.path.join(ROOT, "work/pr-evidence-two-apks-check"))
    ap.add_argument("--image")
    ap.add_argument("--inside", action="store_true", help=argparse.SUPPRESS)
    a = ap.parse_args()
    out = os.path.abspath(a.out)
    if a.inside:
        return inside(os.path.abspath(a.base_apk), os.path.abspath(a.fixed_apk), out)
    for apk in (a.base_apk, a.fixed_apk):
        if not os.path.isfile(apk):
            sys.exit(f"pr-evidence-two-apks-check: missing APK: {apk}")
    os.makedirs(out, exist_ok=True)
    run_dir = tempfile.mkdtemp(prefix="run-", dir=out)
    base_copy = os.path.join(run_dir, "replay-fix-base.apk")
    fixed_copy = os.path.join(run_dir, "replay-fix-fixed.apk")
    shutil.copy(a.base_apk, base_copy)
    shutil.copy(a.fixed_apk, fixed_copy)
    if not a.image:
        return inside(base_copy, fixed_copy, run_dir)
    arch = subprocess.run(["docker", "image", "inspect", "-f", "{{.Architecture}}", a.image],
                          capture_output=True, text=True, check=True).stdout.strip()
    shutil.copy(os.path.abspath(__file__), os.path.join(run_dir, "pr-evidence-two-apks-check.py"))
    return subprocess.run(
        ["docker", "run", "--rm", "--init", "--platform", "linux/" + arch,
         "-v", f"{run_dir}:/work", "--entrypoint", "python3", a.image,
         "/work/pr-evidence-two-apks-check.py", "/work/replay-fix-base.apk", "/work/replay-fix-fixed.apk",
         "/work", "--inside"]).returncode


if __name__ == "__main__":
    sys.exit(main())
