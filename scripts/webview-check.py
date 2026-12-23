#!/usr/bin/env python3
"""A WebView's pages on a Mac (dev.apksim.webview, native/webview.m; docs/internals/webview.md), headless:

    scripts/webview-check.py [--only static,cost,tests,offline,clock,broken,slow,screen,input] [--out DIR] [--port N]

static   libwebview.dylib is built and imports nothing that changes the process's locale (native.md's rule)
cost     a launch of the test app's home screen loads no class of dev.apksim.webview, so no library and no WebKit;
         a WebView with about:blank alone (gaps-fixture) does not load the library either
tests    WebViewPageTest: a page from memory with its callbacks in order, its script, evaluateJavascript, a
         @JavascriptInterface that answers, bounds, pixels, loads that fail, are stopped or replaced; a script has no
         touch's rights (the Mac's clipboard); nothing a page tries reaches a TCP and
         a UDP listener on this machine. WebViewInputTest: touches, scrolling, the wheel, keys, an input method, the
         clipboard. WebViewNavigationTest: where a page goes and what the app is asked and hears of it, many loads in a row.
         WebViewProviderTest too: the WebView's package, which apps ask for
offline  the same under --no-network
clock    under --realtime-clock, a page that changes as its last picture but one is let go
slow     WebViewNavigationTest's cases with pages that take their time or never answer (-Dapksim.webview.testPages=true): each is
         stopped or replaced at once. `settle` waits for the page behind a tapped link, or behind one that goes on by itself, and not for one that hangs in a hidden
         view; no address is given to the Mac's Safe Browsing service; an app that throws from shouldOverrideUrlLoading crashes
         as such
broken   a page that cannot be made (WebKit's rules have no folder to go to): an error, and every script gets an answer
screen   apksim://webview in a cold launch and in a warm one (with --no-network): the callbacks on screen, the page's colours in `shot`
         right after `settle`, the memory it adds to the process (budget 40 MB, against another screen of the app), that
         WebKit's processes end with the app; and a web address, which is an error and a line in the log
input    apksim://webview?input by control commands: tap, type, key, swipe and wheel, each in the page and in `shot` once `settle`
         answers; the keyboard comes and goes with the page's field; and the Mac's own
         clipboard, secure keyboard entry and front app are as they were

Apple Silicon Macs only: elsewhere WebView is a stand-in (known-gaps-check.py), and this prints "skipped" and exits 0.
Needs the test app and its test APK (testapks/composeapp: ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest).
Exits 1 if a check fails. Standard library only."""
import argparse, json, os, platform, re, socket, subprocess, sys, time, urllib.parse, zipfile
from pathlib import Path

from png_pixels import read_png

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = ROOT / "testapks/composeapp/app/build/outputs/apk"
APP, TEST = OUTPUTS / "debug/app-debug.apk", OUTPUTS / "androidTest/debug/app-debug-androidTest.apk"
BLANK = ROOT / "testapks/gaps-fixture/gaps-fixture-quiet.apk"
PAGE_TEST = "dev.apksim.composeapp.WebViewPageTest"
INPUT_TEST = "dev.apksim.composeapp.WebViewInputTest"
NAVIGATION_TEST = "dev.apksim.composeapp.WebViewNavigationTest"
TEST_PAGES = ("--jvm", "-Dapksim.webview.testPages=true")
PARTS = ["static", "cost", "tests", "offline", "clock", "broken", "slow", "screen", "input"]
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


def suite(out, name, *options, tests=f"{PAGE_TEST},{INPUT_TEST},{NAVIGATION_TEST},dev.apksim.composeapp.WebViewProviderTest", least=86, skips=9, extras=()):
    r = subprocess.run([str(ROOT / "apksim"), "--headless", *options, "--instrument", str(TEST), "-e", "class",
                        tests, "-e", "webview", "true", *extras, str(APP)],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=900)
    (out / f"{name}.log").write_text(r.stdout)
    ran = re.search(r"^OK \((\d+) tests?\)$", r.stdout, re.M)
    codes = re.findall(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)$", r.stdout, re.M)
    skipped = codes.count("-4")  # aPageThatCannotBeMadeAnswersAll, but in `broken`, and the slow ones
    check(f"{' '.join([name, *options])}: {codes.count('0')} passed", r.returncode == 0 and ran and skipped == skips
          and int(ran[1]) - skipped == codes.count("0") >= least,
          f"exit {r.returncode}\n" + ("\n".join(re.findall(r"^Error in .*\n.*", r.stdout, re.M)) or r.stdout[-800:]))
    # Not counted: WebKit's own answer to a navigation it holds, when the page's next one overtakes it or the page's process ends.
    traces = [t for t in re.findall(r"(?:^\d+\s+0x[0-9a-f]+ .*\n)+", r.stdout, re.M) if not re.search(r"WebFrameProxy::(setUpPolicyListenerProxy|webProcessWillShutDown)", t)]
    check("no backtrace of WebKit's in the output (a refused navigation prints one)", not traces, "".join(traces)[:800])


def tests(out, port):
    suite(out, "tests")


def offline(out, port):
    suite(out, "offline", "--no-network")


def clock(out, port):
    suite(out, "clock", "--realtime-clock", tests=PAGE_TEST + "#aPageThatChangesEverySecondIsDrawn", least=1, skips=0)


def broken(out, port):
    suite(out, "broken", tests=PAGE_TEST + "#aPageThatCannotBeMadeAnswersAll", least=1, skips=0, extras=("-e", "webviewBroken", "true"))


def slow(out, port):
    suite(out, "slow", *TEST_PAGES, tests=NAVIGATION_TEST, least=24, skips=0, extras=("-e", "webviewSlow", "true"))
    log = out / "slow-app.log"
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", *TEST_PAGES, "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT)

    def say(line):
        with socket.create_connection(("127.0.0.1", port), timeout=60) as c:
            c.sendall((line + "\n").encode())
            return c.makefile().readline().strip()

    def middle():
        say(f"shot {out}/slow.png")
        w, h, pixel = read_png(out / "slow.png")
        return pixel(w // 2, h // 2)[:3]

    try:
        end = time.monotonic() + 90
        while time.monotonic() < end:
            try:
                if say("ping"):
                    break
            except OSError:
                time.sleep(0.1)
        say("settle 10000")
        link = urllib.parse.quote("apksim-test://page/next?ms=700", safe="")
        for i in range(3):
            say(f"open apksim://webview?link={link}")
            say("settle 10000")
            before = middle()
            say("tap 400 900")
            settled = say("settle 10000")
            after = middle()
            check(f"settle waits for the page behind a link ({before} to {after})", settled.startswith("settled") and max(abs(a - b) for a, b in zip(before, (0, 204, 0))) <= 16
                  and min(after) > 240, settled)
            say("back")
        # A page that goes on from its onload, with an end of its own 400 ms later; one that is refused an address while it still loads.
        page = urllib.parse.quote("data:text/html,<body onload=\"location.href='apksim-test://page/slow?ms=2500';setTimeout(()=>{for(const t=Date.now();Date.now()<t+400;);},0)\">", safe="")
        at = time.monotonic()
        say(f"open apksim://webview?url={page}")
        settled, took = say("settle 10000"), time.monotonic() - at
        check(f"settle waits for the page behind one that ends meanwhile ({took:.1f} s)", settled.startswith("settled") and took > 2.4, settled)
        say("back")
        page = urllib.parse.quote("data:text/html,<body><img src='apksim-test://page/i?ms=1000'><script>setTimeout(()=>{location.href='https://bank.invalid/'},100)</script>", safe="")
        say(f"open apksim://webview?url={page}")
        settled = say("settle 6000")
        check("and answers after a page that was refused an address while it loaded", settled.startswith("settled") and "error -2" in say("nodes"), settled)
        say("back")
        say("open apksim://webview?url=apksim-test-hang://x")
        seen = say("settle 1500")
        check("settle waits for a page that hangs where it is seen", not seen.startswith("settled") and "WebView page is loading" in seen, seen)
        say("back")
        say("settle 5000")
        say("open apksim://webview?hidden&url=apksim-test-hang://x")
        settled = say("settle 5000")
        check("and not for one in a hidden view", settled.startswith("settled"), settled)
        say(f"open apksim://webview?throws&link={link}")
        say("settle 5000")
        say("tap 400 900")
        code = proc.wait(timeout=30)
        text = log.read_text(errors="replace")
        check("an app that throws from shouldOverrideUrlLoading crashes as such", code == 10 and "FATAL EXCEPTION" in text
              and "IllegalStateException: thrown by shouldOverrideUrlLoading" in text and "NSInternalInconsistencyException" not in text, f"exit {code}\n{text[-1500:]}")
        check("the Mac's Safe Browsing service was given no address", "Safe Browsing is watched" in text and "Safe Browsing was asked" not in text,
              [line for line in text.splitlines() if "Safe Browsing" in line])
    finally:
        if proc.poll() is None:
            proc.terminate()  # this script's own instance


def webkit():
    """WebKit's helper processes on this Mac, every app's."""
    return set(subprocess.run(["pgrep", "-f", "com.apple.WebKit"], capture_output=True, text=True).stdout.split())


def screen(out, port):
    for start in ("cold", "warm"):
        launch(out, port, start)


def mac():
    """What a page could change for the whole Mac: how often its clipboard was written (not what is in it), its front app,
    and whether any app has secure keyboard entry on."""
    script = ('ObjC.import("AppKit"); ObjC.import("Carbon"); ObjC.bindFunction("IsSecureEventInputEnabled", ["bool", []]);'
              '[$.NSPasteboard.generalPasteboard.changeCount, $.NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier,'
              ' $.IsSecureEventInputEnabled()].join(" ")')
    count, front, secure = subprocess.run(["osascript", "-l", "JavaScript", "-e", script], capture_output=True, text=True).stdout.split()
    return int(count), int(front), secure == "true"


def recorded(say, file):
    """The characters a recording has, and how many it says it left out."""
    file.unlink(missing_ok=True)
    say(f"rec save 60 {file}")
    end = time.monotonic() + 10
    while not zipfile.is_zipfile(file) and time.monotonic() < end:  # a worker writes it
        time.sleep(0.05)
    say("rec off")
    with zipfile.ZipFile(file) as z:
        events = [json.loads(line) for line in z.read("input.jsonl").decode().splitlines()]
    typed = [e for e in events if e.get("ev") == "char"]
    return "".join(chr(int(e["v"])) for e in typed if not e.get("redacted")), sum(1 for e in typed if e.get("redacted"))


def input(out, port):
    log = out / "input.log"
    clip_before, _, secure_before = mac()
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT,
                                env=dict(os.environ, APKSIM_STANDBY="0"))

    def say(line):
        with socket.create_connection(("127.0.0.1", port), timeout=60) as c:
            c.sendall((line + "\n").encode())
            return c.makefile().readline().strip()

    slow = []

    def do(*lines):
        """The commands and one `settle`, then what the page says of itself."""
        for line in lines:
            say(line)
        at, settled = time.monotonic(), say("settle 8000")
        slow.append((round(time.monotonic() - at, 1), lines))
        if not settled.startswith("settled"):
            check(f"{lines} settles", False, settled)
        m = re.search(r"bridge: taps (\d+), text (.*?), secret (\d+), at (\d+), list (\d+), code (.*?), pin (\d+)", say("nodes"))
        return (int(m[1]), m[2], int(m[3]), int(m[4]), int(m[5]), m[6], int(m[7])) if m else (0, "", 0, -1, -1, "", 0)

    def shot(name):
        say(f"shot {out}/{name}.png")
        return read_png(out / f"{name}.png")

    try:
        end = time.monotonic() + 90
        while time.monotonic() < end:
            try:
                if say("ping"):
                    break
            except OSError:
                time.sleep(0.1)
        say("settle 10000")
        say("keyboard soft on")
        do("open apksim://webview?input")
        slow.clear()
        w, h, before = shot("input-before")
        top, d = max(int(b) for b in re.findall(r"\[\d+,\d+,\d+,(\d+)\]", say("nodes"))), int(re.search(r"(\d+)\] *\"", say("nodes"))[1])
        x, button, field, secret, items = 170 * d, top + 40 * d, top + 100 * d, top + 160 * d, top + 250 * d  # WebViewActivity.INPUT
        check("tap: the page's button is clicked, with no keyboard", do(f"tap {x} {button}")[0] == 1 and say("keyboard").endswith("hidden"), say("keyboard"))
        do(f"tap {x} {field}")
        check("tap: on a field, the keyboard comes", "showing" in say("keyboard"), say("keyboard"))
        got = do("type Hello, W0rld \u00e9!")
        check("type: the text is in the field", got[1] == "Hello, W0rld \u00e9!", got)
        got = do("key DEL 2", "key MOVE_HOME", "key A 1 shift")
        check("key: DEL, MOVE_HOME and a letter do in the field what they do on a device", got[1] == "AHello, W0rld ", got)
        do("key A 1 ctrl", "key C 1 ctrl")
        copied = say("clipboard")
        check("key: Ctrl+C is the simulated clipboard's", "AHello, W0rld" in copied, copied)
        # At once, as a script does: the recorder has to know the field by its first letter, which waits for the page.
        say("rec on input")
        do(f"tap {x} {field}", "type qwz")
        got = do(f"tap {x} {secret}", "type secr")
        say(f"tap {x} {field}")
        got = do("key TAB", "type et7")
        chars = recorded(say, out / "input.apkrec")
        check("the flight recorder has what was typed in the field and nothing of the password", chars == ("qwz", 7), chars)
        # The page itself goes on to the PIN, 300 ms after the code's fourth letter; that it is a password only its type says.
        say("rec clear")
        say("rec on input")
        do(f"tap {x} {field + 240 * d}")
        do("type wxyzSECRET")
        do(f"tap {x} {field + 300 * d}")
        auto = do("type et")
        chars = recorded(say, out / "input-pin.apkrec")
        check("nor of one the page goes on to by itself, whatever its inputmode", chars == ("wxyz", 8) and auto[5:] == ("wxyz", 8), (chars, auto))
        # Neither is a field the page's own frame can see. Twice: what a frame said before must not count as said again.
        say("rec clear")
        say("rec on input")
        for text, closed, framed in (("jk", "clos", "fram"), ("vw", "edse", "edse")):
            do(f"tap {x} {field}", f"type {text}")
            do(f"tap {365 * d} {field}", f"type {closed}")
            do(f"tap {x} {field}")
            do(f"tap {347 * d} {secret}", f"type {framed}")
            do(f"tap {382 * d} {secret}", "type n")  # the frame's other field
            do(f"tap {365 * d} {button}", f"type {framed}")  # beside it, and with no script of ours: nobody says anything
        chars = recorded(say, out / "input-frames.apkrec")
        check("nor of one in a closed shadow root or a frame of another origin", chars == ("jknvwn", 24), chars)
        clip, front, secure = mac()
        check("a password is typed over the one Tab selected, and turns on no secure keyboard entry for the Mac"
              + (" (not checked: another app has it on)" if secure_before else ""), got[2] == 3 and (secure_before or not secure), (got, secure))
        check("the app is not in front", front != int(re.search(r"pid=(\d+)", say("stats"))[1]), front)
        got = do("back")
        check("back: takes the keyboard away and leaves the page there", got[2] == 3 and say("keyboard").endswith("hidden"), (got, say("keyboard")))
        got = do(f"swipe {x} {items + 40 * d} {x} {items - 40 * d} 400")
        check("swipe: a list in the page scrolls, the page does not", got[4] > 40 and got[3] == 0, got)
        got = do(f"swipe {x} {h - 200} {x} {h - 700} 300")
        at = got[3]
        check("swipe: the page scrolls", at > 200, got)
        _, _, after = shot("input-scrolled")
        y = top + 400 * d  # the page goes from white at its top to black, 2000 CSS pixels below
        want = 255 * (1 - (400 + at) / 2000)
        check(f"and the shot shows it there ({after(w - 10, y)[0]} at {at}, {before(w - 10, y)[0]} before)", abs(after(w - 10, y)[0] - want) <= 4 < before(w - 10, y)[0] - want, want)
        got = do(f"wheel {x} {y} 2")
        check("wheel: up again", 0 <= got[3] < at, got)
        # A finger put down on a page that flings stops it: read before it is lifted.
        up, fling = f"swipe {x} {h - 1200} {x} {h - 200} 80", f"swipe {x} {h - 200} {x} {h - 600} 100"
        do(up)
        free = do(fling)[3]
        do(up)
        say(fling)
        time.sleep(0.25)
        say(f"touch down {x} {y}")
        time.sleep(0.2)
        held = say("nodes")
        time.sleep(0.8)
        still = say("nodes")
        got = do(f"touch up {x} {y}")
        check(f"touch down: a page in a fling stands still (at {got[3]}, of {free})", held == still and 0 < got[3] < free - 20, held)
        check("and that touch is no tap, nor a long press", got[0] == 1, got)
        check(f"settle answers within 3 s of each (the longest: {max(slow)[0]} s)", max(slow)[0] < 3, slow)
        if clip != clip_before:  # someone may have copied something meanwhile: once more
            clip_before = clip
            do(f"tap {x} {field}", "key A 1 ctrl", "key X 1 ctrl")
            clip, _, _ = mac()
        check("the Mac's clipboard was not written", clip == clip_before, (clip_before, clip))
        say("quit")
        proc.wait(timeout=30)
        text = log.read_text(errors="replace")
        check("nothing of it in the log", "Exception" not in text and "known gaps: the app called" not in text, text[-1500:])
    finally:
        if proc.poll() is None:
            proc.terminate()  # this script's own instance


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
