#!/usr/bin/env python3
"""A WebView's pages on a Mac (dev.apksim.webview, native/webview.m; docs/internals/webview.md), headless:

    scripts/webview-check.py [--only static,cost,tests,offline,clock,broken,screen] [--out DIR] [--port N]

static   libwebview.dylib is built and imports nothing that changes the process's locale (native.md's rule)
cost     a launch of the test app's home screen loads no class of dev.apksim.webview, so no library and no WebKit;
         a WebView with about:blank alone (gaps-fixture) does not load the library either
tests    WebViewPageTest: a page from memory with its callbacks in order, its script, evaluateJavascript, a
         @JavascriptInterface that answers, bounds, pixels, loads that fail, are stopped or replaced; a script has no
         touch's rights (the Mac's clipboard); nothing a page tries reaches a TCP and
         a UDP listener on this machine. WebViewProviderTest too: the WebView's package, which apps ask for
offline  the same under --no-network
clock    under --realtime-clock, a page that changes as its last picture but one is let go
broken   a page that cannot be made (WebKit's rules have no folder to go to): an error, and every script gets an answer
screen   apksim://webview in a cold launch and in a warm one (with --no-network): the callbacks on screen, the page's colours in `shot`
         right after `settle`, the memory it adds to the process (budget 40 MB, against another screen of the app), that
         WebKit's processes end with the app; and a web address, which is an error and a line in the log

Apple Silicon Macs only: elsewhere WebView is a stand-in (known-gaps-check.py), and this prints "skipped" and exits 0.
Needs the test app and its test APK (testapks/composeapp: ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest).
Exits 1 if a check fails. Standard library only."""
import argparse, os, platform, re, socket, subprocess, sys, time
from pathlib import Path

from png_pixels import read_png

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = ROOT / "testapks/composeapp/app/build/outputs/apk"
APP, TEST = OUTPUTS / "debug/app-debug.apk", OUTPUTS / "androidTest/debug/app-debug-androidTest.apk"
BLANK = ROOT / "testapks/gaps-fixture/gaps-fixture-quiet.apk"
PAGE_TEST = "dev.apksim.composeapp.WebViewPageTest"
PARTS = ["static", "cost", "tests", "offline", "clock", "broken", "screen"]
failures = 0


def check(what, ok, shown=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what, flush=True)
    if not ok:
        failures += 1
        if shown:
            print("     " + str(shown).replace("\n", "\n     "), flush=True)


def static(out, port):
    lib = ROOT / "work/runtime/libwebview.dylib"
    imports = subprocess.run(["nm", "-u", str(lib)], capture_output=True, text=True)
    bad = [s for s in imports.stdout.split() if "setlocale" in s]
    check("libwebview.dylib is built and does not change the locale", imports.returncode == 0 and not bad, imports.stderr or bad)


def cost(out, port):
    def launch(what, log, *args):
        log.unlink(missing_ok=True)
        r = subprocess.run([str(ROOT / "apksim"), "--headless", "--exit-after-first-frame", "--jvm", f"-Xlog:{what}:file={log}", *map(str, args)],
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
        return r, log.read_text(errors="replace") if log.is_file() else ""

    r, text = launch("class+load", out / "classes.log", APP)
    loaded = sorted(set(re.findall(r"\bdev\.apksim\.webview\.[\w$]+", text)))
    check("a launch that makes no WebView loads none of dev.apksim.webview", r.returncode == 0 and "dev.apksim.Host " in text and not loaded,
          f"exit {r.returncode}, loaded {loaded}\n{r.stdout[-600:]}")
    for case, want in (("web-blank", False), ("web-data", True)):  # the second: that the log would say it
        r, text = launch("library=info", out / f"{case}.log", "--feature", "gapsfixture." + case, BLANK)
        check(f"{case}: {'the' if want else 'no'} WebKit library is loaded", r.returncode == 0 and f"did {case}" in r.stdout
              and "Loaded library" in text and ("libwebview.dylib" in text) == want, f"exit {r.returncode}\n{r.stdout[-600:]}")


def suite(out, name, *options, tests=f"{PAGE_TEST},dev.apksim.composeapp.WebViewProviderTest", least=24, extras=()):
    r = subprocess.run([str(ROOT / "apksim"), "--headless", *options, "--instrument", str(TEST), "-e", "class",
                        tests, "-e", "webview", "true", *extras, str(APP)],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=900)
    (out / f"{name}.log").write_text(r.stdout)
    ran = re.search(r"^OK \((\d+) tests?\)$", r.stdout, re.M)
    codes = re.findall(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)$", r.stdout, re.M)
    skipped = codes.count("-4")  # aPageThatCannotBeMadeAnswersAll, but in `broken`
    check(f"{' '.join([name, *options])}: {codes.count('0')} passed", r.returncode == 0 and ran and skipped == (least > 1)
          and int(ran[1]) - skipped == codes.count("0") >= least,
          f"exit {r.returncode}\n" + ("\n".join(re.findall(r"^Error in .*\n.*", r.stdout, re.M)) or r.stdout[-800:]))
    check("no backtrace of WebKit's in the output (a refused navigation prints one)", not re.search(r"^\d+\s+0x[0-9a-f]+ ", r.stdout, re.M))


def tests(out, port):
    suite(out, "tests")


def offline(out, port):
    suite(out, "offline", "--no-network")


def clock(out, port):
    suite(out, "clock", "--realtime-clock", tests=PAGE_TEST + "#aPageThatChangesEverySecondIsDrawn", least=1)


def broken(out, port):
    suite(out, "broken", tests=PAGE_TEST + "#aPageThatCannotBeMadeAnswersAll", least=1, extras=("-e", "webviewBroken", "true"))


def webkit():
    """WebKit's helper processes on this Mac, every app's."""
    return set(subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True).stdout.split())


def screen(out, port):
    for start in ("cold", "warm"):
        launch(out, port, start)


def standby_ready():
    """Waits until this folder's standby for --no-network launches ("n") can take one, as bench.py does."""
    client = str(ROOT / "work/runtime/apksim-client")
    sock = subprocess.run([client, "sock", str(ROOT), "n"], capture_output=True, text=True).stdout.strip()
    if not os.path.exists(sock):
        subprocess.run([str(ROOT / "apksim"), "--spawn-standby", "n"])
    end = time.monotonic() + 30
    while time.monotonic() < end and not os.path.exists(sock):
        time.sleep(0.05)
    time.sleep(0.3)
    return os.path.exists(sock)


def launch(out, port, start, tries=4):
    env, options = dict(os.environ), ["--no-network"] if start == "warm" else []
    if start == "cold":
        env["APKSIM_STANDBY"] = "0"
    elif not standby_ready():
        check("warm: a standby is ready", False)
        return
    log = out / f"{start}.log"
    others = webkit()
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", *options, "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT, env=env)

    def say(line, timeout=60):
        with socket.create_connection(("127.0.0.1", port), timeout=timeout) as c:
            c.sendall((line + "\n").encode())
            return c.makefile().readline().strip()

    def until(read, accept, seconds=20):
        end = time.monotonic() + seconds
        while True:
            v = read()
            if accept(v) or time.monotonic() > end:
                return v
            time.sleep(0.05)

    def lines():
        return re.findall(r'text="([a-z]+:.*?)" role', say("nodes"))

    def footprint():
        time.sleep(5)  # past the idle trim (launch.md "Rules")
        return int(re.search(r"footprintMb=(\d+)", say("stats"))[1])

    try:
        def up():
            try:
                return say("ping")
            except OSError:
                return ""
        if not until(up, bool, 90):
            check(f"{start}: the test app started", False, log.read_text()[-600:])
            return
        warm = "] handoff" in log.read_text()
        if start == "warm" and not warm and tries > 1:  # on a Mac short of memory a standby waits 2 s, then quits
            say("quit")
            proc.wait(timeout=30)
            return launch(out, port, start, tries - 1)
        check(f"{start}: the launch {'was handed to a standby' if start == 'warm' else 'started a JVM'}", warm == (start == "warm"),
              log.read_text()[:600])
        say("settle 10000")
        say("open apksim://labels")  # another screen of Views first: its classes are not the page's cost
        before = footprint()
        say("back")
        say("settle 5000")
        at = time.monotonic()
        say("open apksim://webview")
        settled = say("settle 20000")
        took = time.monotonic() - at
        say(f"shot {out}/{start}.png")
        got = lines()
        want = ["page: started finished", "title: apksim WebView, progress 100", 'bridge: \\"answered 3\\"']
        check(f"{start}: the app heard the page start, finish and give its title, and its script got an answer", got[:3] == want, got)
        w, h, pixel = read_png(out / f"{start}.png")
        size = re.search(r"evaluate: \[(\d+),(\d+),(\d+)", got[3] if len(got) > 3 else "")
        if not size:
            check(f"{start}: evaluateJavascript gave the page's size", False, got)
            return
        pw, ph, density = map(int, size.groups())
        # The last line of text ends where the page begins, and its height is the page's.
        top = max(int(b) for b, t in re.findall(r"\[\d+,\d+,\d+,(\d+)\][^;]*?text=\"([a-z]+):", say("nodes")))
        inset, bottom = 20 * density, top + ph * density
        points = {"top left": (inset, top + inset), "top right": (w - inset, top + inset), "bottom left": (inset, bottom - inset),
                  "bottom right": (w - inset, bottom - inset), "middle": (w // 2, (top + bottom) // 2)}
        colours = {"top left": (255, 0, 0), "top right": (0, 0, 255), "bottom left": (255, 255, 0), "bottom right": (255, 0, 255), "middle": (0, 204, 0)}
        seen = {k: pixel(*p)[:3] for k, p in points.items()} if bottom <= h else {}
        check(f"{start}: {settled}; the page ({pw}x{ph} CSS px, {took:.1f} s after it was opened) is in the shot, each corner where it belongs",
              settled.startswith("settled") and abs(pw * density - w) <= density
              and all(k in seen and max(abs(a - b) for a, b in zip(seen[k], c)) <= 16 for k, c in colours.items()), seen or (top, bottom, h))
        after = footprint()
        mine = webkit() - others
        check(f"{start}: the page added {after - before} MB to the process ({before} to {after}; budget 40)", after - before < 40)
        say("open apksim://webview?url=https://example.com/")
        page = until(lambda: (lines() or [""])[0], lambda t: "finished" in t and "error" in t)
        check(f"{start}: a web address is an error, not a page", page == "page: started error -2 net::ERR_INTERNET_DISCONNECTED finished", page)
        say("quit")
        proc.wait(timeout=30)
        text = log.read_text(errors="replace")
        check(f"{start}: and the log says why, once", text.count("known gaps: the app called WebView.loadUrl. WebView pages have no network") == 1
              and "Exception" not in text, text[-1500:])
        left = until(lambda: webkit() & mine, lambda p: not p, 10)
        check(f"{start}: WebKit's {len(mine)} processes ended with the app", mine and not left, left)
    finally:
        if proc.poll() is None:
            proc.terminate()  # this script's own instance


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--only", default=",".join(PARTS))
    ap.add_argument("--out", default=str(ROOT / "work/webview-check"))
    ap.add_argument("--port", type=int, default=7467)
    a = ap.parse_args()
    if sys.platform != "darwin" or platform.machine() != "arm64":
        print("webview-check: skipped (WebView pages need an Apple Silicon Mac)")
        return
    only = a.only.split(",")
    if set(only) - set(PARTS):
        sys.exit(f"webview-check: the parts are {', '.join(PARTS)}")
    for apk in (APP, TEST):
        if not apk.is_file():
            sys.exit(f"webview-check: no {apk} (cd testapks/composeapp && ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest)")
    out = Path(a.out).resolve()
    out.mkdir(parents=True, exist_ok=True)
    for part in PARTS:
        if part in only:
            globals()[part](out, a.port)
    print(f"webview-check: {failures} failed" if failures else "webview-check: ok")
    sys.exit(1 if failures else 0)


if __name__ == "__main__":
    main()
