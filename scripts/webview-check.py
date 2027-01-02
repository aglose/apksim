#!/usr/bin/env python3
"""A WebView's pages on a Mac (dev.apksim.webview, native/webview.m; docs/internals/webview.md), headless:

    scripts/webview-check.py [--only static,cost,tests,offline,closed,clock,broken,web,slow,screen,input] [--out DIR] [--port N]

static   libwebview.dylib is built and imports nothing that changes the process's locale (native.md's rule)
cost     a launch of the test app's home screen loads no class of dev.apksim.webview, so no library and no WebKit;
         a WebView with about:blank alone (gaps-fixture) does not load the library either. Autofill leaves the page unread
tests    WebViewPageTest: a page from memory with its callbacks in order, its script, evaluateJavascript, a
         @JavascriptInterface that answers, bounds, pixels, loads that fail, are stopped or replaced; a script has no
         touch's rights (the Mac's clipboard). WebViewInputTest: touches, scrolling, the wheel, keys, an input method, the
         clipboard. WebViewNavigationTest: where a page goes and what the app is asked and hears of it, many loads in a row.
         WebViewFilesTest: pages from the app's assets, resources, files and providers.
         WebViewInterceptTest: pages and their parts that the app answers itself (shouldInterceptRequest), of addresses no server has.
         WebViewMessageListenerTest: androidx.webkit's addWebMessageListener, with pages like those.
         WebViewLocalhostTest: an app's own pages at https://localhost and http://localhost, and what they ask of servers.
         WebViewTreeTest: the page in the accessibility tree, and what is done through it.
         WebViewDialogsTest: alert, confirm and prompt, answered by the app and in the framework's dialogs.
         WebViewProviderTest too: the WebView's package, which apps ask for
offline  the same under --no-network
closed   in an app without the INTERNET permission (the test app with another name for it) nothing a page tries reaches a TCP and a UDP
         listener on this machine, and each address is an error, once; what the app answers itself loads
clock    under --realtime-clock, a page that changes as its last picture but one is let go
web      WebViewNetworkTest: pages of the servers in scripts/webview-fixture.py, which stand for *.apksim.test
         (--network-host, --network-trust): the callbacks of each way a load can end, the redirects, what is in a page, reload, the
         user agent, cookies shared with CookieManager, which last for the app's next launch. What shouldInterceptRequest leaves is the server's; where it is not called is said once; `settle` waits for a page that is seen, not for a server that never answers a
         hidden view; `network offline`; a page recorded and played back without its servers. With --no-network, of a page that
         tries what it can only the proxy hears (lsof of WebKit's network process), a server at this Mac's own address does not, however
         that is spelled, nor https at ::1 and localhost, nor the address its certificate names; without the option all do. A mapped or
         recorded address in digits loads with it too
slow     WebViewNavigationTest's cases with pages that take their time or never answer (-Dapksim.webview.testPages=true): each is
         stopped or replaced at once. `settle` waits for the page behind a tapped link, or behind one that goes on by itself, and not for one that hangs in a hidden
         view; no address is given to the Mac's Safe Browsing service; an app that throws from shouldOverrideUrlLoading crashes
         as such
broken   a page that cannot be made (WebKit's rules have no folder to go to): an error, and every script gets an answer. And what an
         app throws from shouldInterceptRequest is its main thread's exception
screen   apksim://webview in a cold launch and in a warm one (with --no-network): the callbacks on screen, the page's colours in `shot`
         right after `settle`, the memory it adds to the process (budget 40 MB, against another screen of the app), that
         WebKit's processes end with the app; a web address nobody serves, which is an error; and Autofill ignores the page
input    apksim://webview?input by control commands: tap, type, key, swipe and wheel, each in the page and in `shot` once `settle`
         answers; the keyboard comes and goes with the page's field; and the Mac's own
         clipboard, secure keyboard entry and front app are as they were

Apple Silicon Macs only: elsewhere WebView is a stand-in (known-gaps-check.py), and this prints "skipped" and exits 0.
Needs the test app and its test APK (testapks/composeapp: ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest).
Exits 1 if a check fails. Standard library only."""
import argparse, base64, contextlib, json, os, platform, re, signal, socket, subprocess, sys, time, urllib.parse, zipfile
from pathlib import Path

import crawl
from png_pixels import read_png

ROOT = Path(__file__).resolve().parents[1]
OUTPUTS = ROOT / "testapks/composeapp/app/build/outputs/apk"
APP, TEST = OUTPUTS / "debug/app-debug.apk", OUTPUTS / "androidTest/debug/app-debug-androidTest.apk"
BLANK = ROOT / "testapks/gaps-fixture/gaps-fixture-quiet.apk"
PAGE_TEST = "dev.apksim.composeapp.WebViewPageTest"
FILES_TEST = "dev.apksim.composeapp.WebViewFilesTest"
INPUT_TEST = "dev.apksim.composeapp.WebViewInputTest"
NAVIGATION_TEST = "dev.apksim.composeapp.WebViewNavigationTest"
INTERCEPT_TEST = "dev.apksim.composeapp.WebViewInterceptTest"
MESSAGE_TEST = "dev.apksim.composeapp.WebViewMessageListenerTest"
LOCALHOST_TEST = "dev.apksim.composeapp.WebViewLocalhostTest"
TREE_TEST = "dev.apksim.composeapp.WebViewTreeTest"
DIALOGS_TEST = "dev.apksim.composeapp.WebViewDialogsTest"
NETWORK_TEST = "dev.apksim.composeapp.WebViewNetworkTest"
# The addresses the tests' pages name have nobody there, and no resolver is asked for them.
UNREACHED = [a for h in ("example", "other", "bank", "no") for a in ("--network-host", f"{h}.invalid=127.0.0.1:1")]
REFUSED = ("-e", "webviewUnreached", "net::ERR_CONNECTION_REFUSED")
TEST_PAGES = ("--jvm", "-Dapksim.webview.testPages=true")
PARTS = ["static", "cost", "tests", "offline", "closed", "clock", "broken", "web", "slow", "screen", "input"]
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

    # The first page read loads PageTree's Node class. Neither the command nor the later polls should do that.
    classes = out / "autofill-classes.log"
    node = "dev.apksim.webview.PageTree$Node "
    with app(out / "autofill.log", port, "--no-autofill", "--jvm", f"-Xlog:class+load:file={classes}") as (say, _):
        say("open apksim://webview?login=child")
        say("settle 10000")
        state = say("autofill fill Username=tester&submit=Sign+in")
        end = time.monotonic() + 12
        while state in ("waiting", "filling") and time.monotonic() < end:
            time.sleep(0.1)
            state = say("autofill")
        read = node in classes.read_text()
        nodes = say("nodes")
        check("Autofill fills a WebView's native child and leaves the page unread until nodes asks for it",
              state.startswith("done:") and not read and "app signed in as tester" in nodes.lower()
              and "Page untouched" in nodes and node in classes.read_text(), (state, read, nodes))


def suite(out, name, *options, tests=f"{PAGE_TEST},{INPUT_TEST},{NAVIGATION_TEST},{FILES_TEST},{INTERCEPT_TEST},{MESSAGE_TEST},{TREE_TEST},{DIALOGS_TEST},dev.apksim.composeapp.WebViewProviderTest", least=153, skips=12, extras=(), app=APP):
    r = subprocess.run([str(ROOT / "apksim"), "--headless", *options, "--instrument", str(TEST), "-e", "class",
                        tests, "-e", "webview", "true", *extras, str(app)],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=900)
    (out / f"{name}.log").write_text(r.stdout)
    ran = re.search(r"^OK \((\d+) tests?\)$", r.stdout, re.M)
    codes = re.findall(r"^INSTRUMENTATION_STATUS_CODE: (-?\d+)$", r.stdout, re.M)
    skipped = codes.count("-4")  # aPageThatCannotBeMadeAnswersAll, but in `broken`; noNetworkForAnyAddress and noNetworkWhereTheAppMayAnswer, but in `closed`; whatItThrowsIsTheAppsCrash; the slow ones
    check(f"{' '.join([name, *options])}: {codes.count('0')} passed", r.returncode == 0 and ran and skipped == skips
          and int(ran[1]) - skipped == codes.count("0") >= least,
          f"exit {r.returncode}\n" + ("\n".join(re.findall(r"^Error in .*\n.*", r.stdout, re.M)) or r.stdout[-800:]))
    # Not counted: WebKit's own answer to a navigation it holds, when the page's next one overtakes it or the page's process ends.
    traces = [t for t in re.findall(r"(?:^\d+\s+0x[0-9a-f]+ .*\n)+", r.stdout, re.M) if not re.search(r"WebFrameProxy::(setUpPolicyListenerProxy|webProcessWillShutDown)", t)]
    check("no backtrace of WebKit's in the output (a refused navigation prints one)", not traces, "".join(traces)[:800])
    return r.stdout


def tests(out, port):
    suite(out, "tests", *UNREACHED, extras=REFUSED)
    suite(out, "localhost", tests=LOCALHOST_TEST, least=18, skips=0)


def offline(out, port):
    suite(out, "offline", "--no-network")


def closed(out, port):
    """The permission by another name in the binary manifest: nothing here checks the signature."""
    app = out / "closed.apk"
    with zipfile.ZipFile(APP) as old, zipfile.ZipFile(app, "w") as new:
        for item in old.infolist():
            data = old.read(item)
            if item.filename == "AndroidManifest.xml":
                name = "android.permission.INTERNE"
                assert (name + "T").encode("utf-16-le") in data
                data = data.replace((name + "T").encode("utf-16-le"), (name + "X").encode("utf-16-le"))
            new.writestr(item, data)
    log = suite(out, "closed", tests=",".join([PAGE_TEST + "#noNetworkForAnyAddress", PAGE_TEST + "#noNetworkWhereTheAppMayAnswer", NAVIGATION_TEST + "#aFrameIsAskedForOnlyWhereItIsNoWebAddress",
                NAVIGATION_TEST + "#aPageThatIsRefusedAnAddressWhileItLoadsSettles", FILES_TEST, INTERCEPT_TEST, *(f"{PAGE_TEST}#{case}" for case in ("aTextSharesItsCookiesWithTheApp", "aTextLeavesNoCookies", "aTextLeavesNoCookiesEither"))]), least=32, skips=1, app=app)
    check("the log says once that it is the permission", log.count("webview: the app has no INTERNET permission") == 1)


def clock(out, port):
    suite(out, "clock", "--realtime-clock", tests=PAGE_TEST + "#aPageThatChangesEverySecondIsDrawn", least=1, skips=0)


def broken(out, port):
    suite(out, "broken", tests=PAGE_TEST + "#aPageThatCannotBeMadeAnswersAll", least=1, skips=0, extras=("-e", "webviewBroken", "true"))
    r = subprocess.run([str(ROOT / "apksim"), "--headless", "--instrument", str(TEST), "-e", "class", INTERCEPT_TEST + "#whatItThrowsIsTheAppsCrash", "-e", "webview", "true",
                        "-e", "webviewThrows", "true", str(APP)], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=300)
    (out / "throws.log").write_text(r.stdout)
    check("what an app throws from shouldInterceptRequest is its main thread's exception, which ends the test", "FAILURES!!!" in r.stdout
          and "stack=java.lang.IllegalStateException: thrown by shouldInterceptRequest" in r.stdout and "NSInternalInconsistencyException" not in r.stdout, f"exit {r.returncode}\n{r.stdout[-1500:]}")


def slow(out, port):
    suite(out, "slow", *TEST_PAGES, *UNREACHED, tests=NAVIGATION_TEST, least=24, skips=0, extras=("-e", "webviewSlow", "true", *REFUSED))
    log = out / "slow-app.log"
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", *TEST_PAGES, *UNREACHED, "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT)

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
        check("and answers after a page that was refused an address while it loaded", settled.startswith("settled") and "error -6" in say("nodes"), settled)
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


@contextlib.contextmanager
def servers(out, *ip):
    """scripts/webview-fixture.py, its ports, the options that bring *.apksim.test there, and what it has been asked so far."""
    proc = subprocess.Popen([sys.executable, "-I", str(ROOT / "scripts/webview-fixture.py"), str(out), *ip], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
    try:
        ports = json.loads(proc.stdout.readline())
        hosts = {"plain": ports["http"], "web": ports["https"], "xn--bcher-kva": ports["https"], "other": ports["https"], "bad": ports["bad"], "refused": 1}
        options = [a for h, p in hosts.items() for a in ("--network-host", f"{h}.apksim.test=127.0.0.1:{p}")]
        for address in ("10.0.2.2", "2001:db8::1"):  # the first is this Mac's name in Android's emulator
            options += ["--network-host", f"{address}=127.0.0.1:{ports['http']}"]
        yield ports, [*options, "--network-trust", str(out / "cert.pem")], lambda: (out / "requests.log").read_text().splitlines()
    finally:
        proc.stdin.close()
        proc.wait(timeout=10)


@contextlib.contextmanager
def app(log, port, *options):
    """The test app; `say` sends it a control command."""
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", *options, "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT)

    def say(line):
        with socket.create_connection(("127.0.0.1", port), timeout=60) as c:
            c.sendall((line + "\n").encode())
            return c.makefile().readline().strip()

    try:
        end = time.monotonic() + 90
        while time.monotonic() < end:
            try:
                if say("ping"):
                    break
            except OSError:
                time.sleep(0.1)
        say("settle 10000")
        yield say, proc
        say("quit")
        proc.wait(timeout=30)
    finally:
        if proc.poll() is None:
            proc.terminate()  # this script's own instance


def profile_relaunch(out, port, options):
    """Ordinary launches share a private data slot. Each profile should recover just its own server cookie."""
    site = "https://web.apksim.test"
    for launch in ("first", "second"):
        fresh = ["--fresh"] if launch == "first" else []
        with app(out / f"profiles-{launch}.log", port, "--no-autofill", "--no-network", "--data-slots", "webprofiles", *options, *fresh) as (say, proc):
            for name in ("work", "other", "Default"):
                prefix = "apksim://webview?" + ("" if name == "Default" else f"profile={name}&")
                cookie = f"account={name}"
                if launch == "first":
                    url = site + "/set?cookie=" + urllib.parse.quote(cookie + "; Path=/; HttpOnly", safe="")
                    say("open " + prefix + "url=" + urllib.parse.quote(url, safe=""))
                    say("settle 15000")
                    say("back")
                say("open " + prefix + "url=" + urllib.parse.quote(site + "/sent", safe=""))
                say("settle 15000")
                nodes = say("nodes")
                check(f"{name} has its own cookie on the {launch} launch", f'text="title: sent {cookie}, progress 100"' in nodes, nodes[:800])
                say("back")


def web(out, port):
    out = out / "web"
    out.mkdir(exist_ok=True)
    quote = lambda url: urllib.parse.quote(url, safe="")

    def shows(say, url, more=""):
        """What the app heard of a page, and its title."""
        say("back")
        say(f"open apksim://webview?{more}url={quote(url)}")
        settled = say("settle 15000")
        lines = re.findall(r'text="([a-z]+:.*?)" role', say("nodes"))
        return settled, " ".join(lines[:2])

    with servers(out) as (ports, options, asked):
        log = suite(out, "web", *options, tests=NETWORK_TEST, least=65, skips=0, extras=("-e", "webviewWeb", str(ports["http"])))
        said = log.count("known gaps: the app called WebViewClient.shouldInterceptRequest. WebView does not call")
        check(f"and the log says once that shouldInterceptRequest is not called for this machine's own servers ({said})", said == 1)
        check("and once that a page from a file has read what its server does not allow", log.count("which does not allow it (no Access-Control-Allow-Origin)") == 1)
        suite(out, "web-profiles-offline", "--no-network", *options, tests=f"{NETWORK_TEST}#profilesIsolateCookiesAndStorage",
              least=1, skips=0, extras=("-e", "webviewWeb", str(ports["http"]), "-e", "profilesOffline", "true"))
        profile_relaunch(out, port, options)
        for case in ("defaultHasCookiesAfterANamedPage", "aTextMayNameTheWeb", "aTextMayNameWhatIsBesideIt", "aScriptMayNameWhatIsBesideIt", "aTextMayHaveAFileToFetch"):  # each the first to need the web
            log = suite(out, f"web-{case}", *options, tests=f"{NETWORK_TEST}#{case}", least=1, skips=0, extras=("-e", "webviewWeb", str(ports["http"])))
            said = log.count("known gaps: the app called WebViewClient.shouldInterceptRequest. WebView does not call")
            check(f"and the log does not say that shouldInterceptRequest is not called ({said})", said == 0)
        for launch in ("first", "second"):  # of one app with its data: a sign-in on a page lasts, with a date or without
            with app(out / f"kept-{launch}.log", port, *options, *(["--fresh"] if launch == "first" else [])) as (say, proc):
                if launch == "first":
                    for cookie in ("session=1; Path=/; HttpOnly", "dated=2; Path=/; Max-Age=1000"):
                        shows(say, f"https://web.apksim.test/set?cookie={quote(cookie)}")
                settled, page = shows(say, "https://web.apksim.test/sent")
                check(f"the {launch} launch's page has the cookies", f"session={1 if launch == 'first' else 3}" in page and "dated=2" in page, (settled, page))
                if launch == "first":  # its network process, by what speaks with this app's proxy
                    pid = re.search(r"pid=(\d+)", say("stats"))[1]
                    listens = {local for _, local, to in connections([pid]) if not to}
                    mine = {p for p, _, to in connections(webkit()) if to in listens}
                    for p in mine:
                        os.kill(int(p), signal.SIGKILL)
                    shows(say, f"https://web.apksim.test/set?cookie={quote('session=3; Path=/; HttpOnly')}")
                    settled, page = shows(say, "https://web.apksim.test/sent?again")
                    check("they are not lost with WebKit's network process, nor what came after it", len(mine) == 1 and "session=3" in page and "dated=2" in page, (mine, settled, page))
        recording = out / "page.har"
        recording.unlink(missing_ok=True)
        with app(out / "app.log", port, *options, "--network", "record", str(recording)) as (say, proc):
            # The app's first page, whose script puts an address together: closed at first, then not.
            shows(say, "data:text/html,<script>const at='https'+'://other.apksim.test/data';fetch(at).then(()=>document.title='at once',"
                  "()=>setTimeout(()=>fetch(at).then(()=>document.title='the second time'),1000))</script>")
            time.sleep(2)
            check("a text that does not say it needs the web has it after the first try", 'text="title: the second time' in say("nodes"), say("nodes"))
            said = (out / "app.log").read_text(errors="replace")
            check("and the log says why the first failed", said.count("asked for https://other.apksim.test/data before it had a network") == 1, said[-800:])
            settled, page = shows(say, "https://web.apksim.test/ok?recorded")
            check("a page from an address", page == "page: started finished title: ok, progress 100", (settled, page))
            settled, page = shows(say, "http://10.0.2.2/ok?recorded")
            check("one from a mapped address in digits", page == "page: started finished title: ok, progress 100", (settled, page))
            at = time.monotonic()
            settled, page = shows(say, "https://web.apksim.test/slow?ms=1500")
            check("settle waits for a page that is seen", settled.startswith("settled") and time.monotonic() - at >= 1.5 and "title: slow" in page, (settled, page))
            settled, page = shows(say, "https://web.apksim.test/hang", "hidden&")
            took = re.search(r"settled in (\d+)", settled)
            check("and not for a server that never answers a hidden view", took and int(took[1]) < 4000 and page.startswith("page: title"), (settled, page))
            say("network offline")
            settled, page = shows(say, "https://web.apksim.test/ok")
            check("network offline: is an error", "error -2 net::ERR_INTERNET_DISCONNECTED" in page, (settled, page))
            say("network online")
            settled, page = shows(say, "https://web.apksim.test/ok")
            check("network online: and is none at once", page.startswith("page: started finished"), (settled, page))
    for more in ([], ["--no-network"]):
        with app(out / "replay.log", port, "--network", "replay", str(recording), *more) as (say, proc):
            for at in ("https://web.apksim.test", "http://10.0.2.2"):
                settled, page = shows(say, at + "/ok?recorded")
                check(" ".join(["a recorded page, without its server:", at, *more]), page == "page: started finished title: ok, progress 100", (settled, page))
    leaks(out, port, shows)


def own_address():
    """This Mac's address on its network, or None. Nothing is sent."""
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        try:
            s.connect(("192.0.2.1", 9))
            return s.getsockname()[0]
        except OSError:
            return None


def connections(pids):
    """(pid, local, remote) of each TCP socket; remote is "" for one that listens."""
    if not pids:
        return []
    text = subprocess.run(["lsof", "-nP", "-a", "-iTCP", "-p", ",".join(pids), "-Fpn"], capture_output=True, text=True).stdout
    pid, found = "", []
    for line in text.splitlines():
        if line[0] == "p":
            pid = line[1:]
        elif line[0] == "n":
            found.append((pid, *(line[1:].split("->") + [""])[:2]))
    return found


def spellings(ip, port):
    """An address of this Mac's as a browser reads it too."""
    a, b, c, d = map(int, ip.split("."))
    whole = a << 24 | b << 16 | c << 8 | d
    hosts = [str(whole), hex(whole), f"{a}.{b}.{c << 8 | d}", f"0{a:o}.{b}.{c}.{d}", f"{ip}.", f"%3{ip[0]}{ip[1:]}", f"user:password@{ip}", f"[::ffff:{ip}]"]
    return [f"https://{h}:{port}/" for h in hosts] + [f"https:/{ip}:{port}/", f"https:\\\\{ip}:{port}/", f"HtTpS:{ip}:{port}/"]


def leaks(out, port, shows):
    """What a page tries to reach this Mac's own address by https with, for which WebKit asks no proxy, and whatever else goes out."""
    ip = own_address()
    if not ip:
        check("this Mac has an address of its own to try (it is on no network)", False)
        return
    for closed in (False, True):
        with servers(out, ip) as (ports, options, asked):
            own, name = f"{ip}:{ports['own']}", "with --no-network" if closed else "without it"
            others = {"six": f"https://[::1]:{ports['six']}", "here": f"https://localhost:{ports['here']}", "lan": f"http://{ip}:{ports['lan']}"}
            udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            udp.bind((ip, ports["own"]))  # where the page's STUN server is
            playlist = base64.b64encode(f"#EXTM3U\n#EXT-X-TARGETDURATION:9\n#EXTINF:9,\nhttps://{own}/part.ts\n#EXT-X-ENDLIST\n".encode()).decode()
            with app(out / f"leaks-{closed}.log", port, *options, *(["--no-network"] if closed else [])) as (say, proc):
                html = f"""<link rel=dns-prefetch href="//prefetch.invalid"><link rel=preconnect href="https://{own}"><link rel=stylesheet href="https://{own}/css">
                    <img src="https://{own}/img"><iframe src="https://{own}/frame"></iframe><script src="https://{own}/script"></script>
                    <video src="https://{own}/video" preload=auto autoplay muted></video>
                    <video src="data:application/vnd.apple.mpegurl;base64,{playlist}" preload=auto autoplay muted></video>
                    <style>@font-face {{ font-family: f; src: url(https://{own}/font) }} body {{ font-family: f; background: url(https://{own}/background) }}</style><p>x</p>
                    <iframe name=to></iframe><form method=post target=to action="https://{own}/form"><input name=a></form>
                    <script>document.forms[0].submit(); fetch('https://{own}/fetch', {{mode: 'no-cors'}}).catch(() => 0); new WebSocket('wss://{own}/socket'); navigator.sendBeacon('https://{own}/beacon', 'x');
                    new Worker(URL.createObjectURL(new Blob(["fetch('https://{own}/worker', {{mode: 'no-cors'}}).catch(() => 0)"])));
                    try {{ new RTCPeerConnection({{iceServers: [{{urls: 'stun:{own}'}}]}}).createDataChannel('x') }} catch (e) {{}}</script>""" + (
                    "<img src='https://nobody.invalid/img'>" if closed else "")
                pages = [f"http://plain.apksim.test/page?html={urllib.parse.quote_plus(html)}", f"https://{own}/page", f"https://web.apksim.test/redirect?to=https://{own}/redirected",
                         f"http://127.0.0.1:{ports['http']}/redirect?to=https://{own}/redirected",
                         f"http://plain.apksim.test/page?html=<body onload=\"location.href='https://{own}/link'\">"]
                there = webkit()
                pid = re.search(r"pid=(\d+)", say("stats"))[1]  # not proc's, where a standby took the launch
                heard, listens, speaks = [], set(), set()
                for url in pages:
                    heard.append(shows(say, url)[1])
                    for _ in range(8):
                        listens |= {local for _, local, to in connections([pid]) if not to}
                        speaks |= {(p, to) for p, _, to in connections(webkit()) if to}
                        time.sleep(0.2)
                here = lambda: sum(l == "own connected" for l in asked())
                quiet = []
                for url in spellings(ip, ports["own"]):
                    before = here()
                    page = shows(say, url)[1]
                    if here() == before:
                        quiet.append(url)
                    if closed:
                        check(f"{name}: {url} is refused, once", page.count("error -2 net::ERR_INTERNET_DISCONNECTED") == 1 and page.count("started") == 1, page)
                # An address that is let through, as somebody's name and password before one that is not.
                disguised = [f"http://127.0.0.1:x@{ip}:{ports['lan']}", f"http://[::1]@{ip}:{ports['lan']}", f"http://10.0.2.2:x@{ip}:{ports['lan']}", f"https://10.0.2.2:x@{own}",
                             f"https://{socket.gethostname().split('.')[0]}.local:{ports['own']}"]
                before = asked()
                shows(say, f"http://plain.apksim.test/page?html={urllib.parse.quote_plus(''.join(f'<img src={at}/disguised><iframe src={at}/disguised></iframe>' for at in disguised))}")
                time.sleep(1)
                through = [l for l in asked()[len(before):] if l.split()[0] in ("own", "lan", "aia")]
                if closed:
                    check(f"{name}: nor an address that has one that may be asked for its user, or another name of this Mac", not through, through)
                images = "".join(f'<img src="{at}/img">' for at in others.values())
                shows(say, f"http://plain.apksim.test/page?html={urllib.parse.quote_plus(images)}")
                reached = {who for who in others if f"{who} connected" in asked()}
                for who, at in others.items():
                    before = asked().count(f"{who} connected")
                    shows(say, at + "/page")
                    if asked().count(f"{who} connected") > before:
                        reached.add(who + "'s page")
                mapped = [shows(say, url)[1] for url in ("http://10.0.2.2/ok", "http://[2001:db8::1]/ok", "http://plain.apksim.test/redirect?to=http://10.0.2.2/ok")]
            udp.setblocking(False)
            try:
                packet = udp.recv(100)
            except OSError:
                packet = None
            udp.close()
            check(f"{name}: no UDP packet of a page's", packet is None, packet)
            check(f"{name}: a mapped address in digits loads", all(m == "page: started finished title: ok, progress 100" for m in mapped), mapped)
            mine = {p for p, to in speaks if to in listens}  # the processes that know this app's proxy
            new = {p for p, _ in speaks} - there  # and those that came with its first page
            remote = {to for p, to in speaks if p in mine | new and to not in listens}
            lines = asked()
            plain = f"127.0.0.1:{ports['http']}"  # which a page may ask itself, as any address of loopback without TLS
            if closed:
                check(f"{name}: a server at this Mac's own address hears nothing of a page", not any(l.startswith("own") for l in lines), lines)
                check(f"{name}: nor do https at ::1 and localhost, and http at the Mac's own address", not reached, reached)
                check(f"{name}: nor what its certificate names", not any(l.startswith("aia") for l in lines), lines)
                check(f"{name}: WebKit's network process speaks with the proxy alone ({len(remote)} others)", mine and remote <= {plain}, (listens, speaks))
                check(f"{name}: each such page is an error", heard[0].endswith("finished title: page, progress 100")
                      and all(h.count("error -2 net::ERR_INTERNET_DISCONNECTED") == 1 for h in heard[1:]), heard)
            else:
                check(f"{name}: every spelling of the address gets there", not quiet, quiet)
                check(f"{name}: so do a picture and a page of each other server here", len(reached) == 6, reached)
                check(f"{name}: both do, so this would show it", any(l.startswith("own") for l in lines) and any(l.startswith("aia") for l in lines) and plain in remote, (lines, remote))
                check(f"{name}: and a certificate nobody vouches for is an error", "error -11 net::ERR_CERT_AUTHORITY_INVALID" in heard[1], heard)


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


def page_top(nodes):
    """Where the test app's page begins: under its last line of text. The page's own elements are in `nodes` too, after it."""
    return max(int(b) for b in re.findall(r"\[\d+,\d+,\d+,(\d+)\] text=\"(?:page|title|bridge|evaluate):", nodes))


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
        top, d = page_top(say("nodes")), int(re.search(r"(\d+)\] *\"", say("nodes"))[1])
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
        # The last frame cannot report an editor. PageField asked the keyboard to go away (issue 1269).
        check("leaving the reported field hides the keyboard", say("keyboard").endswith("hidden"), say("keyboard"))
        do(f"tap {x} {field}")
        check("tapping the field again brings the keyboard back", "showing" in say("keyboard"), say("keyboard"))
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
        # During a 120 Hz swipe + fling, snapshots must keep updating before the fling settles.
        _, _, pre_fling = shot("input-fling-before")
        say(f"swipe {x} {h - 200} {x} {h - 1100} 200")
        time.sleep(0.45)
        _, _, mid_fling = shot("input-fling-mid")
        check(f"swipe fling: shot updates mid-fling ({pre_fling(w - 10, y)[0]} to {mid_fling(w - 10, y)[0]})",
              mid_fling(w - 10, y)[0] < pre_fling(w - 10, y)[0] - 20,
              (pre_fling(w - 10, y)[:3], mid_fling(w - 10, y)[:3]))
        say("settle 8000")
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
    env, options = dict(os.environ), ["--no-network"] if start == "warm" else UNREACHED
    if start == "cold":
        env["APKSIM_STANDBY"] = "0"
    elif not standby_ready():
        check("warm: a standby is ready", False)
        return
    log = out / f"{start}.log"
    others = webkit()
    with open(log, "w") as f:
        proc = subprocess.Popen([str(ROOT / "apksim"), "--headless", "--no-autofill", *options, "--control", str(port), str(APP)], stdout=f, stderr=subprocess.STDOUT, env=env)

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
        top = page_top(say("nodes"))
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
        say("open apksim://webview?url=https://other.invalid/")
        page = until(lambda: (lines() or [""])[0], lambda t: "finished" in t and "error" in t)
        why = "-2 net::ERR_INTERNET_DISCONNECTED" if options == ["--no-network"] else "-6 net::ERR_CONNECTION_REFUSED"
        check(f"{start}: a web address nobody serves is an error", page == f"page: started error {why} finished", page)
        odd = '<title>Tree</title><button id="a&#9;b&#10;c&#30;d">odd id</button>'  # an id is the page's to choose, and `nodes tree` separates by these
        odd += '<div tabindex="0"><p>Visible paragraph</p><p style="position:absolute;top:3000px">Distant paragraph</p></div>'
        odd += '<div style="height:3000px"></div><a id="below" href="#top" aria-label="Below fold">link</a>'
        say(f"open apksim://webview?url={urllib.parse.quote('data:text/html,' + urllib.parse.quote(odd), safe='')}")
        found = until(lambda: [r.split("\t")[2:] for r in say("nodes tree").split("\x1e") if "\todd id" in r], bool)
        check(f"{start}: an HTML id with a tab and line breaks stays one field", len(found) == 1 and found[0][0] == "a b c d", found)
        below = json.loads(say("ui find resId=below"))["nodes"]
        visible = json.loads(say("ui find resId=below visible=true"))["count"]
        flags = [r.split("\t")[3] for r in say("nodes tree").split("\x1e") if "\tbelow\t" in r]
        audit = say("a11y")
        check(f"{start}: a link below the fold is in the tree but not visible or audited",
              len(below) == 1 and below[0].get("offscreen") and not visible and len(flags) == 1 and "v" not in flags[0]
              and "Below fold" not in audit and "odd id" in audit, (below, visible, flags, audit))
        # Both paragraphs belong to one focusable group. Only the one in view should be read with it.
        say("screenreader on")
        nodes = say("nodes")
        spoken = say("screenreader traversal")
        say("screenreader off")
        check(f"{start}: the screen reader leaves out a paragraph below the fold",
              "Distant paragraph" in nodes and "Visible paragraph" in spoken and "Distant paragraph" not in spoken, spoken)
        # The crawler drops a whole subtree at the first record without the visible flag.
        wrappers = ('<div id="root"><div id="contents" style="display:contents;overflow:hidden">'
                    '<button id="fixed" style="position:fixed;top:20px;left:20px">Fixed</button>'
                    '<button id="other" style="position:absolute;top:100px;left:140px">Other</button>'
                    '<div id="empty"><p id="far" style="position:absolute;top:3000px">Far</p></div></div></div>')
        say(f"open apksim://webview?url={urllib.parse.quote('data:text/html,' + urllib.parse.quote(wrappers), safe='')}")
        recs = until(lambda: crawl.parse_tree(say("nodes tree")), lambda rs: any(r.rid == "far" for r in rs))
        kids = crawl.build(recs)
        boxes = {r.rid: r.box for i, r in enumerate(recs) if r.rid and i in kids}
        check(f"{start}: the crawler sees both buttons through wrappers without area",
              {"root", "contents", "fixed", "other"} <= boxes.keys() and "empty" not in boxes and "far" not in boxes
              and boxes["root"] == boxes["contents"] == boxes["fixed"][:2] + boxes["other"][2:], boxes)
        # The page comes first in the tree and offers the same field and button as the app.
        say("open apksim://webview?login")
        before = until(lambda: say("nodes"), lambda t: "Page untouched" in t)
        say("autofill fill Username=tester&submit=Sign+in")
        state = until(lambda: say("autofill"), lambda t: t not in ("waiting", "filling"))
        after = say("nodes")
        check(f"{start}: only the native form is filled and submitted", "Page untouched" in before and
              "Page untouched" in after and "app signed in as tester" in after.lower(), (state, after))
        say("quit")
        proc.wait(timeout=30)
        text = log.read_text(errors="replace")
        check(f"{start}: nothing of it in the log", "known gaps: the app called" not in text and "Exception" not in text, text[-1500:])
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
