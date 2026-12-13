#!/usr/bin/env python3
"""App corpus, the run-time half: launch every APK of scripts/corpus.json headless for 15 s and record what happened.
docs/corpus.md.

  scripts/corpus-run.py [--list scripts/corpus.json] [--cache work/corpus] [--only NAME[,NAME]] [--seconds 15]
                        [--apksim "CMD"] [--json OUT] [--markdown OUT]

Each app is fetched as corpus.py does (CACHE/NAME/SHA256.apk, hash-checked) and launched cold (APKSIM_STANDBY=0) with
`--headless --no-network`, its output read for SECONDS seconds. The result per app is one of:
  ok         a first frame was drawn (its time is recorded) and the process was still running at the end;
  frame+exit a first frame, then the process ended inside the window (status and the failure line recorded);
  fail       no first frame: the process ended, or the window ran out, and the failure's first line is recorded
             (the launcher's `exit N: ...` line when there is one, else the first line that names an exception or error);
  skipped    the APK could not be fetched.
Exit 0 whatever happened (findings are the product), 1 when the tool itself failed (no launcher, no APK list).
--apksim is the command that runs apksim: by default this checkout's ./apksim. For the Linux image give a command with
`{dir}` in it, e.g. "docker run --rm -v {dir}:/work apksim:ci": each APK is then linked into a folder of its own,
mounted there, and launched as /work/app.apk.
"""
import argparse, json, os, re, shlex, shutil, signal, subprocess, sys, threading, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
FIRST_FRAME = re.compile(r"first-frame\s+(\d+) ms")
EXIT_LINE = re.compile(r"^\[apksim\] exit (\d+)(?:: (.*))?$")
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


def launch(cmd, apk, seconds, name=None):
    env = dict(os.environ, APKSIM_STANDBY="0")
    argv = cmd + ["--headless", "--no-network", apk]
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
    if seen is not None:
        lines = lines[:seen]
    return lines, ended, (p.returncode if ended else None), round(time.time() - t0, 1)


def table(rows):
    out = ["| app | stack | result | first frame | what happened |", "|---|---|---|---|---|"]
    for r in rows:
        ff = "%d ms" % r["firstFrameMs"] if r.get("firstFrameMs") is not None else ""
        what = (r.get("detail") or "").replace("|", "\\|")
        out.append("| %s | %s | %s | %s | %s |" % (r["name"], r.get("stack", "").split(",")[0], r["result"], ff, what[:160]))
    return "\n".join(out)


def selftest():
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
    print("corpus-run selftest ok")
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
    ap.add_argument("--selftest", action="store_true")
    a = ap.parse_args()
    if a.selftest:
        return selftest()
    corpus = load_corpus()
    apps = json.load(open(a.list))["apps"]
    if a.only:
        want = set(a.only.split(","))
        apps = [x for x in apps if x["name"] in want] or sys.exit("corpus-run: --only matches nothing")
    cmd = shlex.split(a.apksim)
    rows = []
    for app in apps:
        print("== %s" % app["name"], flush=True)
        path, err = corpus.fetch(app, a.cache)
        row = {"name": app["name"], "stack": app.get("stack", ""), "sha256": app["sha256"]}
        if err:
            row.update(result="skipped", detail=err)
            print("   " + err, flush=True)
            rows.append(row)
            continue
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
        lines, ended, status, secs = launch(c, apk, a.seconds, name)
        result, frame, detail = classify(lines, ended, status, a.seconds)
        row.update(result=result, firstFrameMs=frame, detail=detail, status=status, seconds=secs, lines=len(lines))
        print("   %s%s%s" % (result, (" first frame %d ms" % frame) if frame is not None else "", (": " + detail) if detail else ""), flush=True)
        if tmp:
            shutil.rmtree(tmp, ignore_errors=True)
        rows.append(row)
    print()
    print(table(rows))
    sha = subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"apksim": sha, "generated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "seconds": a.seconds, "apps": rows}, f, indent=1)
    if a.markdown:
        with open(a.markdown, "w") as f:
            f.write("apksim %s, %s, %d s per app\n\n%s\n" % (sha, time.strftime("%Y-%m-%d", time.gmtime()), a.seconds, table(rows)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
