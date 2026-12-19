#!/usr/bin/env python3
"""App corpus, the run-time half: launch every APK of scripts/corpus.json headless for 15 s and record what happened.
docs/corpus.md.

  scripts/corpus-run.py [--list scripts/corpus.json] [--cache work/corpus] [--only NAME[,NAME]] [--seconds 15]
                        [--apksim "CMD"] [--json OUT] [--markdown OUT] [--fail-on-drop BASELINE]
                        [--update-baseline BASELINE] [--report REPORT.json]

Each app is fetched as corpus.py does (CACHE/NAME/SHA256.apk, hash-checked) and launched cold (APKSIM_STANDBY=0) with
`--headless --no-network`, its output read for SECONDS seconds. The result per app is one of:
  ok         a first frame was drawn (its time is recorded) and the process was still running at the end;
  frame+exit a first frame, then the process ended inside the window (status and the failure line recorded);
  fail       no first frame: the process ended, or the window ran out, and the failure's first line is recorded
             (the launcher's `exit N: ...` line when there is one, else the first line that names an exception or error);
  skipped    the APK could not be fetched.
Each row also has the framework natives nobody answers that the app called (the `[apksim] gaps:` line).
--fail-on-drop compares each result with the baseline's (scripts/corpus-run-baseline.json, per host): fail < frame+exit
< ok. An app below its baseline is launched once more, and only if that run is below it too is it a drop: exit 3. An
app the baseline does not have, or has by another hash of its APK, is exit 3 too. One above it is listed as UP.
--update-baseline writes the results into the baseline for the apps that ran; --report takes a finished run's --json
file (CI's artifact) instead of launching. Otherwise exit 0 whatever happened, and 1 when the tool itself failed (no
launcher, no APK list, an APK that could not be fetched).
--apksim is the command that runs apksim: by default this checkout's ./apksim. For the Linux image give a command with
`{dir}` in it, e.g. "docker run --rm -v {dir}:/work apksim:ci": each APK is then linked into a folder of its own,
mounted there, and launched as /work/app.apk.
"""
import argparse, json, os, platform, re, shlex, shutil, signal, subprocess, sys, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
FIRST_FRAME = re.compile(r"first-frame\s+(\d+) ms")
EXIT_LINE = re.compile(r"^\[apksim\] exit (\d+)(?:: (.*))?$")
GAPS_LINE = re.compile(r"^\[apksim\] gaps: \d+ unshadowed framework natives called: (.*?)(?: \(apksim gaps\))?$")
CI_HOST = "linux-arm64"  # the weekly job's section of the committed baseline
RANK = {"fail": 0, "frame+exit": 1, "ok": 2}
FAILURE = re.compile(r"(FATAL EXCEPTION|Exception|Error\b|UnsatisfiedLink|Abort|abort|Segmentation|SIGSEGV|failed to|cannot|Cannot)")


def load_corpus():
    import importlib.util
    spec = importlib.util.spec_from_file_location("corpus", os.path.join(ROOT, "scripts/corpus.py"))
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    return m


def classify(lines, ended, status, seconds):
    """(result, first frame ms or None, failure line or '') from the output lines and how the process ended."""
    frame = None
    exit_line = None
    first_failure = None
    for ln in lines:
        m = FIRST_FRAME.search(ln)
        if m and frame is None:
            frame = int(m.group(1))
        m = EXIT_LINE.match(ln.strip())
        if m:
            exit_line = ln.strip()
        if first_failure is None and FAILURE.search(ln) and "could not be opened" not in ln:
            first_failure = ln.strip()
    for i, ln in enumerate(lines):  # a crash: the exception under FATAL EXCEPTION, with the app's first frame of it
        if "FATAL EXCEPTION" in ln:
            rest = [l.strip() for l in lines[i + 1:i + 8] if l.strip() and not l.startswith("Process:")]
            if rest:
                first_failure = " ".join(rest[:2])
            break
    # The launcher's own line says "FATAL EXCEPTION above" for a crash: the exception is the better first line.
    detail = first_failure if exit_line and "FATAL EXCEPTION" in exit_line and first_failure else (exit_line or first_failure or "")
    if ended and status and status < 0:  # no `exit N` line of the launcher's own: the process was killed by a signal
        try:
            name = signal.Signals(-status).name
        except ValueError:
            name = "signal %d" % -status
        detail = ("killed by %s: %s" % (name, detail)) if detail else "killed by " + name
    if not detail and ended and status is not None:
        tail = [l.strip() for l in lines if l.strip()]
        detail = tail[-1] if tail else "exit %s with no output" % status
    if frame is not None and not ended:
        return "ok", frame, ""
    if frame is not None:
        return "frame+exit", frame, detail if detail.startswith(("[apksim] exit", "killed by")) else (("exit %s: %s" % (status, detail)) if detail else "exit %s" % status)
    if not ended:
        return "fail", None, "no first frame in %d s%s" % (seconds, (": " + detail) if detail else "")
    return "fail", None, detail or "exit %s with no output" % status


def gaps_of(lines):
    """The framework natives nobody answers, from the launch's gaps line: ["android.os.X.y x3", ...]."""
    m = next((m for m in map(GAPS_LINE.match, map(str.strip, reversed(lines))) if m), None)
    return [g for g in m[1].split(", ") if g != "..."] if m else []  # "...": a list an older build cut short


def launch(cmd, apk, seconds, name=None):
    env = dict(os.environ, APKSIM_STANDBY="0")
    # The gaps line for an app still running at the end too, which a SIGTERM stops without an exit line.
    argv = cmd + ["--headless", "--no-network", "--jvm", "-Dapksim.gapsAtExit=true", apk]
    t0 = time.time()
    p = subprocess.Popen(argv, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env=env,
                         start_new_session=True, cwd=ROOT)
    lines = []
    t = threading.Thread(target=lambda: [lines.append(l.rstrip("\n")) for l in p.stdout], daemon=True)
    t.start()
    seen = None
    try:
        p.wait(timeout=seconds)
        ended = True
    except subprocess.TimeoutExpired:
        ended = False
        seen = len(lines)  # what the app printed in its window: not what its shutdown prints
        # Our own process group only (never pkill by name: other apksim instances may be running).
        try:
            os.killpg(p.pid, signal.SIGTERM)
            p.wait(timeout=10)
        except Exception:
            try:
                os.killpg(p.pid, signal.SIGKILL)
            except Exception:
                pass
            if name:  # the docker client's death does not stop its container
                subprocess.run(["docker", "kill", name], capture_output=True)
            try:
                p.wait(timeout=10)
            except Exception:
                pass
    t.join(5)
    gaps = gaps_of(lines)
    if seen is not None:
        lines = lines[:seen]
    return lines, ended, (p.returncode if ended else None), round(time.time() - t0, 1), gaps


def table(rows):
    out = ["| app | stack | result | first frame | what happened |", "|---|---|---|---|---|"]
    for r in rows:
        ff = "%d ms" % r["firstFrameMs"] if r.get("firstFrameMs") is not None else ""
        what = (r.get("detail") or "").replace("|", "\\|")
        out.append("| %s | %s | %s | %s | %s |" % (r["name"], r.get("stack", "").split(",")[0], r["result"], ff, what[:160]))
    return "\n".join(out)


def gaps_table(rows):
    out = ["Framework natives nobody answers that each app called (docs/internals/robolectric-overrides.md):", ""]
    return "\n".join(out + ["- %s: %s" % (r["name"], ", ".join("`%s`" % g for g in r["gaps"])) for r in rows if r.get("gaps")])


# ---- the baseline: each app's known state, per host (the image on arm64 Linux, or this Mac)

def host_of(cmd):
    return ("linux" if os.path.basename(cmd[0]) == "docker" else sys.platform) + "-" + platform.machine().replace("aarch64", "arm64")


def baseline(path, host):
    return json.load(open(path)).get(host, {}) if os.path.exists(path) else {}


def known(row, base):
    """The app's baseline entry, if it was made for this build of its APK."""
    old = base.get(row["name"])
    return old if old and old["sha256"] == row["sha256"] else None


def dropped(row, base):
    """Whether the app is in a lower state than its baseline's."""
    old = known(row, base)
    return bool(old) and row["result"] in RANK and RANK[row["result"]] < RANK[old["result"]]


def changes(rows, base):
    """The lines to print about the rows against the baseline, and how many turn the run red: drops, and unknown apps."""
    out, red = [], 0
    for r in rows:
        old = known(r, base)
        if r["result"] not in RANK:
            continue
        what = ": " + r["detail"] if r.get("detail") else ""
        if not old:
            red += 1
            out.append("NOT IN THE BASELINE %s%s: %s%s" % (r["name"], " (another build of its APK is)" if r["name"] in base else "", r["result"], what))
        elif dropped(r, base):
            red += 1
            out.append("DROPPED %s: %s -> %s, twice%s" % (r["name"], old["result"], r["result"], what))
        elif RANK[r["result"]] > RANK[old["result"]]:
            out.append("UP %s: %s -> %s (tighten the baseline: --update-baseline)" % (r["name"], old["result"], r["result"]))
        elif r.get("rerun"):
            out.append("FLAKY %s: %s, then %s" % (r["name"], r["rerun"], r["result"]))
        elif old.get("detail", "") != (r.get("detail") or "")[:200]:
            out.append("SAME STATE, ANOTHER REASON %s: %s%s" % (r["name"], r["result"], what))
    return out, red


def update_baseline(path, rows, host, listed):
    b = json.load(open(path)) if os.path.exists(path) else {}
    b["about"] = "What scripts/corpus-run.py is known to find of each app (docs/corpus.md). Written by --update-baseline."
    apps = {n: x for n, x in b.get(host, {}).items() if n in listed}
    for r in rows:
        if r["result"] in RANK:
            apps[r["name"]] = {"result": r["result"], "sha256": r["sha256"], **({"detail": r["detail"][:200]} if r.get("detail") else {})}
    b[host] = apps
    with open(path, "w") as f:
        f.write(json.dumps(b, indent=1, sort_keys=True) + "\n")


def selftest(stale_ok=False):
    cases = [
        (["[apksim] first-frame 410 ms"], False, None, "ok", 410),
        (["[apksim] first-frame 410 ms", "[apksim] exit 10: uncaught exception"], True, 10, "frame+exit", 410),
        (["x", "[apksim] exit 134: native abort: pipe failed"], True, 134, "fail", None),
        (["noise", "java.lang.NoSuchMethodError: a.b"], False, None, "fail", None),
        (["[apksim] lib/a.so: 2 imports have no implementation: x"], True, -12, "fail", None),
        ([], True, 1, "fail", None),
    ]
    for lines, ended, status, want, ff in cases:
        got = classify(lines, ended, status, 15)
        assert got[0] == want and got[1] == ff, (lines, got)
    got = classify(["x", "[apksim] exit 134: native abort: pipe failed"], True, 134, 15)
    assert got[2] == "[apksim] exit 134: native abort: pipe failed", got
    assert classify(["a"], True, -11, 15)[2].startswith("killed by SIGSEGV"), classify(["a"], True, -11, 15)
    line = "[apksim] gaps: 2 unshadowed framework natives called: android.os.A.b x3, libcore.io.Linux.chown x1 (apksim gaps)"
    assert gaps_of(["x", line, "y"]) == ["android.os.A.b x3", "libcore.io.Linux.chown x1"] and gaps_of(["x"]) == [], gaps_of([line])
    assert gaps_of([line.replace(" (apksim gaps)", ", ... (apksim gaps)")]) == gaps_of([line]), "a cut-short list"
    row = lambda name, result, detail="": {"name": name, "result": result, "detail": detail, "sha256": "0"}
    import tempfile
    with tempfile.TemporaryDirectory() as tmp:
        f = os.path.join(tmp, "b.json")
        update_baseline(f, [row("a", "ok"), row("b", "fail", "x"), row("c", "frame+exit", "exit 1"), row("s", "skipped")], "linux-arm64", set("abcs"))
        base = baseline(f, "linux-arm64")
        assert set(base) == set("abc") and baseline(f, "darwin-arm64") == {}, base
    same = [row("a", "ok"), row("b", "fail", "x"), row("c", "frame+exit", "exit 1"), row("s", "skipped")]
    assert changes(same, base) == ([], 0), changes(same, base)
    assert [dropped(row(*x), base) for x in (("a", "frame+exit"), ("a", "fail"), ("b", "fail"), ("b", "ok"), ("c", "fail"), ("c", "ok"), ("new", "fail"), ("a", "skipped"))] \
        == [True, True, False, False, True, False, False, False]
    out, n = changes([row("a", "fail", "y"), row("b", "fail", "z"), row("c", "ok")], base)
    assert n == 1 and [x.split()[0] for x in out] == ["DROPPED", "SAME", "UP"], out
    # An app the baseline does not know, or knows by another build of its APK, has nothing to drop from: red too.
    other = dict(row("a", "ok"), sha256="1")
    assert not dropped(dict(other, result="fail"), base)
    out, n = changes([row("new", "ok"), other, dict(row("s", "skipped"), sha256="1")], base)
    assert n == 2 and [x.split()[0] for x in out] == ["NOT", "NOT"], out
    # The committed baseline knows every listed APK, by the hash it was made for (CI's host; corpus.py does its own).
    apps = {x["name"]: x["sha256"] for x in json.load(open(os.path.join(ROOT, "scripts/corpus.json")))["apps"]}
    committed = {n: x["sha256"] for n, x in baseline(os.path.join(ROOT, "scripts/corpus-run-baseline.json"), CI_HOST).items()}
    stale = sorted(n for n in apps.keys() | committed.keys() if apps.get(n) != committed.get(n))
    note = "scripts/corpus-run-baseline.json is stale for %s (docs/corpus.md \"The baseline\")" % ", ".join(stale)
    assert not stale or stale_ok, note
    print("corpus-run selftest ok" + (": " + note if stale else ""))
    return 0


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--list", default=os.path.join(ROOT, "scripts/corpus.json"))
    ap.add_argument("--cache", default=os.path.join(ROOT, "work/corpus"))
    ap.add_argument("--only")
    ap.add_argument("--seconds", type=int, default=15)
    ap.add_argument("--apksim", default=os.path.join(ROOT, "apksim"))
    ap.add_argument("--json")
    ap.add_argument("--markdown")
    ap.add_argument("--fail-on-drop", metavar="BASELINE", help="exit 3 when an app's state is below this baseline's, twice, or not in it")
    ap.add_argument("--update-baseline", metavar="BASELINE", help="write each app's state into the baseline")
    ap.add_argument("--report", metavar="REPORT", help="take an earlier run's --json file instead of launching")
    ap.add_argument("--host", help="the baseline's section (default: from --apksim and this machine; needed with --report)")
    ap.add_argument("--selftest", action="store_true")
    ap.add_argument("--stale-ok", action="store_true", help="for a --selftest: a baseline behind corpus.json is said, not failed (corpus.yml, whose report updates it)")
    a = ap.parse_args()
    if a.selftest:
        return selftest(a.stale_ok)
    corpus = load_corpus()
    apps = json.load(open(a.list))["apps"]
    listed = {x["name"] for x in apps}
    if a.only:
        want = set(a.only.split(","))
        apps = [x for x in apps if x["name"] in want] or sys.exit("corpus-run: --only matches nothing")
    cmd = shlex.split(a.apksim)
    host = a.host or host_of(cmd)
    base = baseline(a.fail_on_drop, host) if a.fail_on_drop else {}
    if a.report:
        rep = json.load(open(a.report))
        host = a.host or rep.get("host") or sys.exit("corpus-run: %s does not say its host; give --host" % a.report)
        base = baseline(a.fail_on_drop, host) if a.fail_on_drop else {}
        rows = [r for r in rep["apps"] if not a.only or r["name"] in a.only.split(",")]
        return finish(a, rows, base, host, listed)
    rows = []
    for app in apps:
        print("== %s" % app["name"], flush=True)
        row = run_app(app, a, cmd, corpus)
        if dropped(row, base):
            print("   below its baseline (%s): once more" % base[app["name"]]["result"], flush=True)
            again = run_app(app, a, cmd, corpus)
            # The better of the two, so that only a state seen twice counts.
            if RANK.get(again["result"], -1) >= RANK[row["result"]]:
                row, again = again, row
            row["rerun"] = again["result"]
        rows.append(row)
    sha = subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"apksim": sha, "host": host, "generated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "seconds": a.seconds, "apps": rows}, f, indent=1)
    return finish(a, rows, base, host, listed, sha)


def run_app(app, a, cmd, corpus):
    path, err = corpus.fetch(app, a.cache)
    row = {"name": app["name"], "stack": app.get("stack", ""), "sha256": app["sha256"]}
    if err:
        row.update(result="skipped", detail=err)
        print("   " + err, flush=True)
        return row
    c, apk, tmp, name = cmd, path, None, None
    if any("{dir}" in x for x in cmd):  # a container: the APK is /work/app.apk in a folder of its own
        tmp = os.path.join(a.cache, app["name"], "run")
        shutil.rmtree(tmp, ignore_errors=True)
        os.makedirs(tmp)
        try:
            os.link(path, os.path.join(tmp, "app.apk"))
        except OSError:
            shutil.copy(path, os.path.join(tmp, "app.apk"))
        c, apk = [x.replace("{dir}", os.path.abspath(tmp)) for x in cmd], "app.apk"
        if c[:2] == ["docker", "run"]:
            name = "corpus-run-%d-%s" % (os.getpid(), app["name"])
            c = c[:2] + ["--name", name] + c[2:]
    lines, ended, status, secs, gaps = launch(c, apk, a.seconds, name)
    result, frame, detail = classify(lines, ended, status, a.seconds)
    row.update(result=result, firstFrameMs=frame, detail=detail, status=status, seconds=secs, lines=len(lines), gaps=gaps)
    print("   %s%s%s" % (result, (" first frame %d ms" % frame) if frame is not None else "", (": " + detail) if detail else ""), flush=True)
    if gaps:
        print("   gaps: " + ", ".join(gaps), flush=True)
    if tmp:
        shutil.rmtree(tmp, ignore_errors=True)
    return row


def finish(a, rows, base, host, listed, sha=""):
    """Prints the table and acts on it (--fail-on-drop, --update-baseline); the exit code."""
    print()
    print(table(rows))
    out, red = changes(rows, base) if a.fail_on_drop else ([], 0)
    if a.fail_on_drop:
        print("\n" + "\n".join(out + ["apps below their baseline or not in it (%s): %d" % (host, red)]))
    if a.markdown:
        with open(a.markdown, "w") as f:
            f.write("apksim %s, %s, %s, %d s per app\n\n%s\n" % (sha, host, time.strftime("%Y-%m-%d", time.gmtime()), a.seconds, table(rows)))
            if out:
                f.write("\n" + "\n".join("- " + x for x in out) + "\n")
            f.write("\n" + gaps_table(rows) + "\n")
    if a.update_baseline:
        update_baseline(a.update_baseline, rows, host, listed)
        print("baseline written: %s (%s)" % (a.update_baseline, host))
    if any(r["result"] == "skipped" for r in rows):
        return 1  # an APK that could not be fetched says nothing about apksim, and must not pass for "no drop"
    return 3 if red else 0


if __name__ == "__main__":
    sys.exit(main())
