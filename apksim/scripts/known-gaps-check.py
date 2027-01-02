#!/usr/bin/env python3
"""Checks that apksim says what it lacks when an app meets it (dev.apksim.KnownGaps), on testapks/gaps-fixture: an app
whose manifest declares what apksim ignores and that uses, when told to (--feature gapsfixture.NAME), the subsystems
apksim has only a silent stand-in for. An app that declares and uses none of it (gaps-fixture-quiet.apk) says nothing.

    scripts/known-gaps-check.py --static          no launch: `apksim compat`'s words, the keys of KnownGaps.USES
    scripts/known-gaps-check.py                   and the launches, on this checkout
    APKSIM="docker run --init ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/known-gaps-check.py    in the Linux image

The launch line must be word for word what `apksim compat` says of the same APK. Native crashes: the summary names the
missing functions called before one and the library's others; a library's own system call (macOS only: issue 914) ends
with a line naming the library. On a Mac a WebView's pages load (webview-check.py): the stand-in's lines are checked with
-Dapksim.webview=false there, and that a page, from memory or from an
address (example.com, brought to this machine), has none. Exits 1 if any check fails."""
import importlib.util
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "testapks/gaps-fixture"
DECLARED = ("2 components with android:process (:remote) run in the app's one process, 1 content provider with "
            "android:process (:sync) is not created, 1 isolatedProcess service runs in the app's one process, not "
            "isolated, sharedUserId is ignored")
USES = {"webview": "WebView pages do not load", "telephony-sms": "SMS are not sent",
        "microphone": "MediaRecorder records silence"}
PAGES = {"webview-network": "WebView does not call shouldInterceptRequest for localhost with a port or without a network, this Mac's own addresses",
         "webview-input": "WebView pages have no date, time, colour or file picker",
         "webview-dialogs": "WebView does not ask about a page's beforeunload"}  # where pages load (dev.apksim.webview)
failures = 0


def check(what, ok, shown=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures += 1
        if shown:
            print("     " + shown.replace("\n", "\n     "))


def static():
    spec = importlib.util.spec_from_file_location("compat", ROOT / "scripts/compat.py")
    compat = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(compat)
    for apk, want in (("gaps-fixture.apk", DECLARED), ("gaps-fixture-quiet.apk", "")):
        with zipfile.ZipFile(FIXTURE / apk) as z:
            got = compat.declared(z.read("AndroidManifest.xml"))
        check(f"compat's words for {apk}", got == want, got)
    finding = [f["message"] for f in compat.scan(FIXTURE / "gaps-fixture.apk")["findings"] if f["check"] == "manifest"]
    check("compat lists them as a finding", len(finding) == 1 and DECLARED in finding[0], str(finding))
    source = (ROOT / "runtime/src/main/java/dev/apksim/KnownGaps.java").read_text()
    table = dict(re.findall(r'"([a-z-]+)", "([^"]+)"', source[source.index("USES = Map.of("):].split(";", 1)[0]))
    check("KnownGaps.USES is what this script expects", table.keys() == USES.keys() | PAGES.keys()
          and all(table[k].startswith(v) for k, v in (USES | PAGES).items()), str(table))
    for key in USES:
        status, want = compat.audit.STATUS.get(key, ("absent",))[0], "partial" if key in ("webview", "microphone") else "missing"
        check(f"{key} is `{want}` in subsystem-audit.py's table", status == want, status)
    page = (ROOT / "website/pages/limitations.md").read_text()
    for anchor in ("## One process per app", "## WebView pages"):
        check(f"the limitations page has the section a line points to: {anchor[3:]}", f"\n{anchor}\n" in page)


def launches():
    out = Path(os.environ.get("OUTDIR") or ROOT / "work/known-gaps-check")
    out.mkdir(parents=True, exist_ok=True)
    for apk in FIXTURE.glob("*.apk"):
        shutil.copy(apk, out)
    image = os.environ.get("APKSIM")
    mac = sys.platform == "darwin" and platform.machine() == "arm64" and not image

    def launch(name, *features, apk="gaps-fixture.apk", jvm=None, pages=False):
        flags = ([jvm] if jvm else []) + (["-Dapksim.webview=false"] if not pages else [])
        args = ["--exit-after-first-frame"] + (["--network-host", "example.com=127.0.0.1:1"] if pages else []) + [a for f in flags for a in ("--jvm", f)] + [a for f in features for a in ("--feature", "gapsfixture." + f)]
        cmd = [*shlex.split(image), *args, apk] if image else [str(ROOT / "apksim"), "--headless", *args, str(out / apk)]
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
        (out / (name + ".log")).write_text(r.stdout)
        # A signal as a shell says it (a cold launch is the JVM itself, which abort() ends).
        return r.returncode if r.returncode >= 0 else 128 - r.returncode, r.stdout.splitlines()

    def said(lines, start="[apksim] known gaps: "):
        return [l for l in lines if l.startswith(start)]

    code, lines = launch("quiet", "web-blank", apk="gaps-fixture-quiet.apk", pages=True)
    check("an app that meets no known gap says nothing (a WebView warmed up with about:blank)",
          code == 0 and any("did web-blank" in l for l in lines) and not any("known gap" in l for l in lines),
          "\n".join(lines[-15:]))

    code, lines = launch("declared")
    mine = said(lines)
    check("the manifest's line, once, as compat words it", code == 0 and len(mine) == 1 and f"ignores: {DECLARED}. https://" in mine[0]
          and mine[0].endswith("#one-process-per-app"), f"exit {code}\n" + "\n".join(mine or lines[-15:]))
    last = said(lines, "[apksim] known gaps in this run: ")
    check("and after the exit line", last == ["[apksim] known gaps in this run: manifest: " + DECLARED]
          and lines.index(last[0]) > next(i for i, l in enumerate(lines) if l.startswith("[apksim] exit 0")), "\n".join(last))

    for what, call in (("web-url", "loadUrl"), ("web-headers", "loadUrl"), ("web-data", "loadData"),
                       ("web-base", "loadDataWithBaseURL"), ("web-post", "postUrl")):
        code, lines = launch(what, what, apk="gaps-fixture-quiet.apk")
        mine = said(lines)
        check(f"{what}: one line names WebView.{call}", code == 0 and len(mine) == 1
              and f"the app called WebView.{call}. {USES['webview']}" in mine[0] and mine[0].endswith("#webview-pages"),
              f"exit {code}\n" + "\n".join(mine or lines[-15:]))

    if mac or image:
        for what, call in (("web-url", None), ("web-headers", None), ("web-post", None), ("web-file", None), ("web-data", None), ("web-base", None)):
            code, lines = launch("pages-" + what, what, apk="gaps-fixture-quiet.apk", pages=True)
            mine = said(lines)
            check(f"{what} where pages load: " + (f"one line names WebView.{call} and what is missing" if call else "nothing is said"),
                  code == 0 and any("did " + what in l for l in lines) and not any("no INTERNET permission" in l for l in lines) and len(mine) == (1 if call else 0)
                  and all(f"the app called WebView.{call}. {PAGES['webview-network']}" in l and l.endswith("#webview-pages") for l in mine),
                  f"exit {code}\n" + "\n".join(mine or lines[-15:]))

    code, lines = launch("uses", "web-url", "web-post", "sms", "recorder", apk="gaps-fixture-quiet.apk")
    mine, last = said(lines), said(lines, "[apksim] known gaps in this run: ")
    check("three subsystems used: a line each, the second page silent", code == 0 and len(mine) == 3
          and all(sum(v in l for l in mine) == 1 for v in USES.values()), f"exit {code}\n" + "\n".join(mine or lines[-15:]))
    check("the recorder wrote a file and warned about silence", any("recorded " in l and " bytes" in l and "recorded 0 bytes" not in l for l in lines)
          and any("records silence" in l for l in mine), "\n".join(l for l in lines if "recorded" in l or "MediaRecorder" in l))
    check("and all three after the exit line", len(last) == 1 and all(v in last[0] for v in USES.values()), "\n".join(last))

    code, lines = launch("hushed", "web-url", jvm="-Dapksim.quiet=true")
    check("-Dapksim.quiet=true: neither line during the run, both after the exit line", code == 0 and not said(lines)
          and len(said(lines, "[apksim] known gaps in this run: ")) == 1, f"exit {code}\n" + "\n".join(said(lines) or lines[-15:]))

    code, lines = launch("throw", "web-url", "throw")
    last = said(lines, "[apksim] known gaps in this run: ")
    check("a crash's exit line has them", code == 10 and len(last) == 1 and DECLARED in last[0] and USES["webview"] in last[0],
          f"exit {code}\n" + "\n".join(last or lines[-15:]))

    # The other engine (EngineHint) is named where it runs, for an end before the first frame of a kind that is an engine's.
    hint = "[apksim] another engine may run this app: apksim --engine droidsim APP.apk"
    has_one = mac or platform.machine() in ("x86_64", "AMD64") and "arm64" not in (image or "")
    check("the app's own exception names no other engine", not any(hint in l for l in lines))
    code, lines = launch("no-library", "no-library")
    check("a library that does not load does, after the exit line", code == 10 and [hint in l for l in lines].count(True) == has_one
          and (not has_one or hint in lines[-1]), f"exit {code}\n" + "\n".join(lines[-5:]))

    code, lines = launch("crash", "web-url", "crash")
    text = "\n".join(lines)
    at = text.find("[apksim] exit 134: native crash: SIGSEGV in lib/")
    tail = text[at:] if at >= 0 else ""
    for what, want in (
            ("names the missing functions called, the last one first",
             "missing functions native code called before this, the last one first: apksim_fixture_missing_two, apksim_fixture_missing_one\n"),
            ("lists the library's missing imports once",
             "libgapsfixture.so imports 3 functions nothing here implements: apksim_fixture_missing_one, "
             "apksim_fixture_missing_two, apksim_fixture_never_called\n"),
            ("has the known gaps", "[apksim] known gaps in this run: manifest: " + DECLARED + " | WebView.loadUrl: ")):
        check(f"a native crash's summary {what}", code == 134 and tail.count(want) == 1, f"exit {code}\n" + (tail or text[-1500:]))
    check("and names the other engine", tail.count(hint) == has_one, tail)

    if mac:
        code, lines = launch("abort", "abort")
        line = next((i for i, l in enumerate(lines) if l.startswith("[apksim] exit 134: native abort")), -1)
        check("so does the end of a library that aborts", code == 134 and line >= 0 and hint in "\n".join(lines[line + 1:line + 2]),
              f"exit {code}\n" + "\n".join(lines[-5:]))
        code, lines = launch("syscall", "syscall")
        line = next((i for i, l in enumerate(lines) if l.startswith("[apksim] exit 134: native crash: SIGSYS in "
                                                                    "lib/arm64-v8a/libgapsfixture.so+0x")), -1)
        check("a library's own system call: the last lines name the library and the cause", code == 134 and line >= 0
              and "makes Linux system calls itself (svc)" in lines[line] and DECLARED in lines[line + 1],
              f"exit {code}\n" + "\n".join(lines[-5:]))
    else:
        print("skip a library's own system call: only macOS refuses it")


if __name__ == "__main__":
    static()
    if "--static" not in sys.argv[1:]:
        launches()
    print(f"known-gaps-check: {failures} failed" if failures else "known-gaps-check: ok")
    sys.exit(1 if failures else 0)
