#!/usr/bin/env python3
"""App corpus, the run-time half: launch every APK of scripts/corpus.json headless for 15 s and record what happened.
docs/corpus.md.

  scripts/corpus-run.py [--list scripts/corpus.json] [--cache work/corpus] [--only NAME[,NAME]] [--seconds 15]
                        [--apksim "CMD"] [--json OUT] [--markdown OUT] [--fail-on-drop BASELINE]
                        [--update-baseline BASELINE] [--report REPORT.json [--reclassify]]

Each app is fetched as corpus.py does (CACHE/NAME/SHA256.apk, hash-checked) and launched cold (APKSIM_STANDBY=0) with
`--headless --no-network`, its output read for SECONDS seconds. The result per app is one of:
  ok         a first frame was drawn (its time is recorded) and the process was still running at the end;
  frame+exit a first frame, then the process ended inside the window (status and the failure line recorded);
  fail       no first frame: the process ended, or the window ran out, and the failure's first line is recorded
             (the launcher's `exit N: ...` line when there is one, else the first line that names an exception or error);
  skipped    the APK could not be fetched.
Each failure (`fail`, `frame+exit`) also has a `kind`, whose problem it is: `vm` (the translator, a VerifyError or
LinkageError, a class or method the loader cannot find, reflection that differs from a device's), `native` (a signal or
abort, the ELF loader, a missing library or import, EGL and GLES), `framework` (an android.* class, service, provider or
Robolectric shadow) or `other` (a timeout, or a line that says nothing). The table, the JSON and the baseline carry it, and
a line counts the failures by kind: the number the plan for the gaps (pull request 772) waits on to decide whether the VM is ever the problem.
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


# ---- failure kinds: whose problem a failed launch is. Counted per run: the gaps plan (pull request 772) waits on how many are the VM's.
KINDS = ("vm", "framework", "native", "other")
# A process the C library or the kernel ended: native whatever a cause says.
SIGNAL = re.compile(r"killed by SIG(?:SEGV|BUS|ABRT|ILL|FPE|SYS)\b|Segmentation|\bSIG(?:SEGV|BUS|ABRT)\b|native abort|\bexit (?:132|134|135|136|138|139|159)\b")
# Or the native loader's own words.
NATIVE = re.compile(SIGNAL.pattern + r"|UnsatisfiedLinkError|\bdlopen\b|\bdlsym\b|cannot open shared object|have no implementation|missing_stub|unimplemented syscall"
                    r"|Could not find 'lib[^']*\.so'|\bEGL|\bGLES|\begl[A-Z]|\bgl[A-Z][a-z]|\bELF\b|[Bb]ionic|JNI_OnLoad")
# A class, method or field the app asks for and the platform lacks: the framework's when the name is android's, else the loader's.
MISSING = re.compile(r"NoClassDefFoundError|ClassNotFoundException|NoSuchMethodError|NoSuchFieldError|AbstractMethodError|IncompatibleClassChangeError"
                     r"|IllegalAccessError|InstantiationError|NoSuchMethodException|NoSuchFieldException|Didn't find class")
PLATFORM = re.compile(r"(?<![\w./])(?:android|com\.android|libcore|dalvik|org\.robolectric)[./][A-Za-z]")  # slashes too, as a JVM writes a name; com.google.android.* is not the platform's
# The VM's: bytecode the translator wrote or the JVM refuses, a class that cannot be defined or linked, reflection a JVM answers differently.
VM = re.compile(r"VerifyError|ClassFormatError|LinkageError|BootstrapMethodError|UnsupportedClassVersionError|ClassCircularityError|WrongMethodTypeException"
                r"|\bClassTranslator|[Tt]ranslat(?:or|ion) (?:fail|error)|InaccessibleObjectException|IllegalAccessException|InvalidClassException")
FRAMEWORK = re.compile(PLATFORM.pattern + r"|\bShadow[A-Z]|Robolectric|SecurityException|InflateException"
                       r"|Resources\$NotFoundException|Unable to (?:start|instantiate|find|resolve)|ServiceNotFound|No (?:Content )?Provider|WebView|RemoteException"
                       r"|UnsupportedOperationException|[Nn]ot (?:yet )?implemented|unshadowed|ActivityNotFoundException")
CAUSE = re.compile(r"^\s*Caused by: (.*)$")


def kind_of(text):
    """vm, framework, native or other for one line of failure text: the first rule that fits is native signals and
    loader words, a missing class by whose it is, the VM's own errors, then anything naming the framework."""
    if NATIVE.search(text):
        return "native"
    if MISSING.search(text):
        return "framework" if PLATFORM.search(text) else "vm"
    if VM.search(text):
        return "vm"
    return "framework" if FRAMEWORK.search(text) else "other"


def failure_kind(detail, lines=()):
    """The kind of a failed launch from its recorded failure line and the launch's output: the root cause (the last
    "Caused by:" line of the crash's trace, under FATAL EXCEPTION) first, then the ones around it, then the line itself, taking the first that is
    not `other`: a wrapper such as `Unable to start activity` names the framework whatever failed under it. A signal or
    native abort in the line itself decides before any of that."""
    if SIGNAL.search(detail or ""):
        return "native"
    lines = list(lines)
    crash = next((i for i, ln in enumerate(lines) if "FATAL EXCEPTION" in ln), None)  # only the crash's own trace: others in the log are handled ones
    for text in [m[1] for m in map(CAUSE.match, reversed(lines[crash:] if crash is not None else [])) if m] + [detail or ""]:
        k = kind_of(text)
        if k != "other":
            return k
    return "other"


def kind_counts(rows):
    """{kind: apps} over the rows of a run that failed (a launch that ended or never drew); ok and skipped rows are none."""
    n = dict.fromkeys(KINDS, 0)
    for r in rows:
        if r.get("result") in ("fail", "frame+exit"):
            n[r.get("kind") or "other"] += 1
    return n


def kind_summary(rows):
    n = kind_counts(rows)
    return "failures by kind (%d apps; docs/corpus.md \"Failure kinds\"): %s" % (sum(n.values()), ", ".join("%s %d" % (k, n[k]) for k in KINDS))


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
    out = ["| app | stack | result | kind | first frame | what happened |", "|---|---|---|---|---|---|"]
    for r in rows:
        ff = "%d ms" % r["firstFrameMs"] if r.get("firstFrameMs") is not None else ""
        what = (r.get("detail") or "").replace("|", "\\|")
        out.append("| %s | %s | %s | %s | %s | %s |" % (r["name"], r.get("stack", "").split(",")[0], r["result"], r.get("kind") or "", ff, what[:160]))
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
        elif old.get("kind") and old["kind"] != r.get("kind"):
            out.append("ANOTHER KIND %s: %s -> %s (tighten the baseline: --update-baseline)" % (r["name"], old["kind"], r.get("kind") or "none"))
    return out, red


def update_baseline(path, rows, host, listed):
    b = json.load(open(path)) if os.path.exists(path) else {}
    b["about"] = "What scripts/corpus-run.py is known to find of each app (docs/corpus.md). Written by --update-baseline."
    apps = {n: x for n, x in b.get(host, {}).items() if n in listed}
    for r in rows:
        if r["result"] in RANK:
            apps[r["name"]] = {"result": r["result"], "sha256": r["sha256"], **({"detail": r["detail"][:200]} if r.get("detail") else {}),
                               **({"kind": r["kind"]} if r.get("kind") else {})}
    b[host] = apps
    with open(path, "w") as f:
        f.write(json.dumps(b, indent=1, sort_keys=True) + "\n")


def selftest_kinds():
    """Representative failure lines of each kind, the cause that decides, the counts, and the committed baseline's kinds."""
    cases = [
        # vm: the translator's or the JVM's own refusals, a class or method of the app's the loader cannot give
        ("java.lang.VerifyError: Bad type on operand stack in com.example.A.run", "vm"),
        ("java.lang.ClassFormatError: Illegal field name in class a.b", "vm"),
        ("java.lang.IncompatibleClassChangeError: Class a.B does not implement the requested interface c.D", "vm"),
        ("java.lang.NoSuchMethodError: com.google.common.base.Joiner.<init>(Ljava/lang/String;I)V", "vm"),
        ("java.lang.NoClassDefFoundError: org/webrtc/PeerConnection", "vm"),
        ("java.lang.NoClassDefFoundError: com/google/android/gms/common/api/Foo", "vm"),
        ("java.lang.NoClassDefFoundError: com.google.android.gms.common.api.Foo", "vm"),  # a package containing "android" is not the platform
        ("java.lang.NullPointerException: com.example.android.util.Foo.bar", "other"),
        ("exit 137", "other"),  # SIGKILL: the container's OOM kill or the harness's, not native code's
        ("java.lang.ClassNotFoundException: Didn't find class \"x.Y\" on path: DexPathList", "vm"),
        ("java.lang.NoSuchFieldException: mBase", "vm"),
        ("java.lang.reflect.InaccessibleObjectException: Unable to make field private int a.B.c accessible", "vm"),
        ("ClassTranslator failed on a.B.m: unsupported opcode", "vm"),
        # native
        ("killed by SIGSEGV: ", "native"),
        ("[apksim] exit 134: native abort: pipe failed", "native"),
        ("exit 139", "native"),
        ("java.lang.UnsatisfiedLinkError: dlopen failed: library \"libfoo.so\" not found", "native"),
        ("runtime/cgo: inittls: failed to dlopen main program", "native"),
        ("java.lang.RuntimeException: java.util.concurrent.ExecutionException: C2.a: Could not find 'libflutter.so'. Looked for: [armeabi-v7a], but only found: [arm64-v8a]. at A3.f.a(r8-map-id-3f2a", "native"),
        ("[apksim] lib/a.so: 2 imports have no implementation: x", "native"),
        ("eglCreatePbufferSurface: no config", "native"),
        # framework
        ("java.lang.NoClassDefFoundError: android.webkit.WebViewFactory", "framework"),
        ("java.lang.NoClassDefFoundError: android/webkit/WebView", "framework"),
        ("java.lang.NoSuchMethodError: android.provider.MediaStore.restoreFileFromTrash", "framework"),
        ("java.lang.RuntimeException: Unable to start activity ComponentInfo{a/b.Main}: java.lang.NullPointerException", "framework"),
        ("android.view.InflateException: Binary XML file line #3: Error inflating class com.x.Y", "framework"),
        ("java.lang.SecurityException: Permission denied: android.permission.CAMERA", "framework"),
        ("android.content.res.Resources$NotFoundException: String resource ID #0x7f0a0001", "framework"),
        ("java.lang.IllegalStateException: No Content Provider: content://x", "framework"),
        ("java.lang.UnsupportedOperationException: not implemented by ShadowFoo", "framework"),
        # other
        ("no first frame in 15 s", "other"),
        ("exit 10: uncaught exception", "other"),
        ("exit 1 with no output", "other"),
        ("java.lang.NullPointerException: Attempt to read from null array", "other"),
        ("", "other"),
    ]
    for text, want in cases:
        assert failure_kind(text) == want, (text, failure_kind(text), want)
    # The root cause decides over a wrapper; a signal over any cause; a cause that says nothing leaves the line.
    wrap = "java.lang.RuntimeException: Unable to start activity ComponentInfo{a/b.Main}"
    fatal = ["FATAL EXCEPTION: main", "java.lang.RuntimeException: x"]
    assert failure_kind(wrap, fatal + ["Caused by: java.lang.VerifyError: x"]) == "vm"
    assert failure_kind(wrap, fatal + ["Caused by: java.lang.IllegalStateException: x", "Caused by: java.lang.NoSuchMethodError: a.b.C.m()V"]) == "vm"
    assert failure_kind(wrap, fatal + ["Caused by: java.lang.NullPointerException"]) == "framework"
    assert failure_kind("killed by SIGSEGV: x", fatal + ["Caused by: java.lang.VerifyError"]) == "native"
    assert failure_kind("exit 10: uncaught exception", fatal + ["Caused by: java.lang.UnsatisfiedLinkError: dlopen failed"]) == "native"
    # A handled exception logged earlier is not the failure: a timeout stays `other`, whatever the log says before.
    assert failure_kind("no first frame in 15 s", ["Caused by: android.content.pm.PackageManager$NameNotFoundException: x"]) == "other"
    assert failure_kind("no first frame in 15 s", ["Caused by: java.lang.VerifyError"] + fatal) == "other"
    assert failure_kind("exit 10: uncaught exception", ["I/foo: nothing"]) == "other"
    rows = [{"result": "ok"}, {"result": "skipped"}, {"result": "fail", "kind": "native"}, {"result": "fail", "kind": "native"},
            {"result": "frame+exit", "kind": "vm"}, {"result": "fail", "kind": "framework"}, {"result": "fail"}]
    assert kind_counts(rows) == {"vm": 1, "framework": 1, "native": 2, "other": 1}, kind_counts(rows)
    assert kind_summary(rows).endswith("vm 1, framework 1, native 2, other 1"), kind_summary(rows)
    assert "| kind |" in table([{"name": "a", "result": "fail", "kind": "vm", "detail": "x"}]).splitlines()[0]
    # Every failure the committed baseline records has a kind. (Not recomputed from its detail: a run takes the kind from the
    # crash's `Caused by:` lines too, which the baseline does not keep, and its detail is cut at 200 characters.)
    bad = [n for n, x in baseline(os.path.join(ROOT, "scripts/corpus-run-baseline.json"), CI_HOST).items() if x["result"] != "ok" and x.get("kind") not in KINDS]
    assert not bad, "scripts/corpus-run-baseline.json: no kind for %s (--report REPORT --update-baseline)" % ", ".join(bad)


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
    selftest_kinds()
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
    # The kind goes into the baseline with the failure; a changed kind alone is said, and does not turn the run red.
    with tempfile.TemporaryDirectory() as tmp:
        f = os.path.join(tmp, "k.json")
        update_baseline(f, [dict(row("b", "fail", "x"), kind="vm"), row("a", "ok")], "h", set("ab"))
        kb = baseline(f, "h")
        assert kb["b"]["kind"] == "vm" and "kind" not in kb["a"], kb
        assert changes([dict(row("b", "fail", "x"), kind="vm")], kb) == ([], 0)
        out, n = changes([dict(row("b", "fail", "x"), kind="native")], kb)
        assert n == 0 and [x.split()[0] for x in out] == ["ANOTHER"], out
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
    ap.add_argument("--reclassify", action="store_true", help="with --report: take each failure's kind again from its failure line (without the trace's causes)")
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
        for r in rows:  # a report from before the kinds, or one reclassified after a rule changed
            if r["result"] in ("fail", "frame+exit") and (a.reclassify or not r.get("kind")):
                r["kind"] = failure_kind(r.get("detail"))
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
            json.dump({"apksim": sha, "host": host, "generated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "seconds": a.seconds, "kinds": kind_counts(rows), "apps": rows}, f, indent=1)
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
    if result in ("fail", "frame+exit"):
        row["kind"] = failure_kind(detail, lines)
    print("   %s%s%s%s" % (result, (" first frame %d ms" % frame) if frame is not None else "", (" [%s]" % row["kind"]) if row.get("kind") else "",
                          (": " + detail) if detail else ""), flush=True)
    if gaps:
        print("   gaps: " + ", ".join(gaps), flush=True)
    if tmp:
        shutil.rmtree(tmp, ignore_errors=True)
    return row


def finish(a, rows, base, host, listed, sha=""):
    """Prints the table and acts on it (--fail-on-drop, --update-baseline); the exit code."""
    print()
    print(table(rows))
    print("\n" + kind_summary(rows))
    out, red = changes(rows, base) if a.fail_on_drop else ([], 0)
    if a.fail_on_drop:
        print("\n" + "\n".join(out + ["apps below their baseline or not in it (%s): %d" % (host, red)]))
    if a.markdown:
        with open(a.markdown, "w") as f:
            f.write("apksim %s, %s, %s, %d s per app\n\n%s\n\n%s\n" % (sha, host, time.strftime("%Y-%m-%d", time.gmtime()), a.seconds, table(rows), kind_summary(rows)))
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
