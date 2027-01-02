#!/usr/bin/env python3
"""Checks `apksim --engine droidsim` (scripts/droidsim-engine.py, docs/droidsim-engine.md). Usage:
droidsim-engine-check.py [--offline] [APP.apk]     (default: the test app's debug build)

--offline (CI's quick checks): everything that needs no Android CLI, with a stand-in `android` in a temporary home that
notes how it was called: the option, what is refused and that the CLI is not touched then, a missing CLI, one never run,
droidsim not downloaded (with and without a terminal), each control command's translation, exit statuses, and the line
that names the engine after a failed start (EngineHint).

Without it: the test app in the real droidsim of the user's Android CLI, headless, in an instance of its own that is
reset at the end. Skipped (status 0) when the CLI, or its droidsim download, is not there: nothing is installed,
downloaded or accepted here. Not in CI."""
import glob, importlib.util, json, os, pty, re, select, shutil, signal, socket, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LAUNCHER = os.path.join(ROOT, "apksim")
NOT = "not supported by the droidsim engine"
INSTANCE = "apksim-engine-check"
args = [a for a in sys.argv[1:] if a != "--offline"]
offline = len(args) != len(sys.argv) - 1
APK = os.path.abspath(args[0] if args else os.path.join(ROOT, "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
failures = 0


def check(what, ok, got=""):
    global failures
    print(("ok   " if ok else "FAIL ") + what + ("" if ok or got == "" else ": " + repr(got)[:1500]))
    failures += not ok


def launch(*options, env=None, **more):
    """A launch that ends by itself: (status, output)."""
    p = subprocess.run([LAUNCHER, *options], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       env=env, universal_newlines=True, timeout=120, **more)
    return p.returncode, p.stdout


class Running:
    """A launch with a control port, and one connection to it."""

    def __init__(self, options, env):
        self.p = subprocess.Popen([LAUNCHER, "--engine", "droidsim", "--headless", "--control", "auto", *options, APK],
                                  stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env,
                                  universal_newlines=True)
        self.out, self.port = "", None
        for line in self.p.stdout:
            self.out += line
            m = re.search(r"control port (\d+)", line)
            if m:
                self.port = int(m[1])
                break
        self.f = self.connect() if self.port else None

    def connect(self):
        s = socket.create_connection(("127.0.0.1", self.port), timeout=180)
        return s.makefile("rw", encoding="utf-8")

    def ask(self, line, f=None):
        f = f or self.f
        f.write(line + "\n")
        f.flush()
        return f.readline().rstrip("\n")

    def end(self):
        self.out += self.p.communicate(timeout=60)[0]
        return self.p.returncode, self.out


# ---------------------------------------------------------------- without the Android CLI

FAKE = r'''#!%s
import json, os, sys, time
a, home = sys.argv[1:], os.environ["HOME"]
with open(home + "/calls", "a") as f:
    f.write(json.dumps([os.environ.get("ANDROID_CLI_APKSIM")] + a) + "\n")
if a == ["--version"]:
    print("9.8.7")
    sys.exit()
assert a[:2] == ["apksim", "--"], a
a = a[2:]
if a[0] == "ctl":
    said = {"ping": "pong", "quit": "bye", "night": "Night mode: yes\nmore", "rotate": "display a -> b",
            "display": json.dumps({"width": 2400, "height": 1080, "rotation": 90, "densityDpi": 320}),
            "location": json.dumps({"enabled": True, "position": {"latitude": 1, "longitude": -2.5}}),
            "dump-views": open(home + "/views").read()}
    if a[2:4] == ["input", "key"] and "NOPE" in a:
        sys.exit("droidsim ctl: unknown key:\nNOPE")
    print(said.get(a[2], "done"))
    if a[2] == "quit":
        open(home + "/quit", "w").close()
elif a[0] != "screenshot":
    print("droidsim: hello")
    print("DROIDSIM-RUN event")
    print("12-20 08:01:49.304   988  2163 I SomeTag: the app's log")
    print("12-20 08:01:49.669   988  2163 I droidsim: DROIDSIM-GPU first frame 1 ms")
    print("12-20 08:01:49.700   988  2163 E AndroidRuntime: FATAL EXCEPTION: main", flush=True)
    status = os.environ.get("FAKE_STATUS")
    while not status and not os.path.exists(home + "/quit"):
        time.sleep(0.05)
    sys.exit(int(status or 0))
'''


def view(cls, bounds, children=(), **more):
    return dict({"class": cls, "bounds": bounds, "visibility": "VISIBLE", "shown": True, "children": list(children)}, **more)


VIEWS = {"display": {"width": 100, "height": 200}, "windows": [
    {"root": view("a.Hidden", [0, 0, 100, 200], [view("a.TextView", [0, 0, 9, 9], text="covered")], shown=False)},
    {"root": view("a.Decor", [0, 0, 100, 200], [
        view("android.widget.TextView", [1, 2, 3, 4], text='say "hi"\nthere', id="title", resourceId="p:id/title"),
        view("android.widget.EditText", [5, 6, 7, 8], clickable=True, text=""),
        view("android.view.View", [0, 300, 10, 310], desc="Below", id="tag"),
        view("android.view.View", [0, 0, 10, 10], desc="Gone", visibility="GONE")])}]}


class Home:
    """A temporary home folder with the stand-in CLI, as the user's would be: terms seen, droidsim downloaded."""

    def __init__(self, installed=True, seen=True, downloaded=True):
        self.dir = tempfile.mkdtemp(prefix="apksim-engine-")
        self.env = {"HOME": self.dir, "PATH": "/usr/bin:/bin:" + os.path.dirname(sys.executable),
                    "APKSIM_HOME": os.path.join(self.dir, "state"), "APKSIM_NO_PIN": "1"}
        if "APKSIM_JAVA" in os.environ:
            self.env["APKSIM_JAVA"] = os.environ["APKSIM_JAVA"]
        cli = os.path.join(self.dir, ".android", "cli")
        os.makedirs(cli)
        with open(os.path.join(self.dir, "views"), "w") as f:
            json.dump(VIEWS, f)
        if installed:
            exe = os.path.join(self.dir, ".local", "bin", "android")
            os.makedirs(os.path.dirname(exe))
            with open(exe, "w") as f:
                f.write(FAKE % sys.executable)
            os.chmod(exe, 0o755)
        if seen:
            open(os.path.join(cli, "tos_displayed"), "w").close()
        if downloaded:
            os.makedirs(os.path.join(cli, "packs", "9.8.7", "apksim"))

    def calls(self):
        """How the CLI was called since the last look, without `--version`; each begins with ANDROID_CLI_APKSIM."""
        path = os.path.join(self.dir, "calls")
        if not os.path.exists(path):
            return []
        with open(path) as f:
            calls = [json.loads(line) for line in f]
        os.remove(path)
        return [c for c in calls if c[1:] != ["--version"]]

    def close(self):
        shutil.rmtree(self.dir, ignore_errors=True)


def on_terminal(home, answer):
    """A launch with a terminal, which answers its question: (status, output)."""
    pid, fd = pty.fork()
    if pid == 0:
        os.execve(LAUNCHER, [LAUNCHER, "--engine", "droidsim", APK], dict(home.env, FAKE_STATUS="0"))
    out, told = b"", False
    end = time.time() + 60
    while time.time() < end:
        if select.select([fd], [], [], 0.2)[0]:
            try:
                data = os.read(fd, 4096)
            except OSError:
                break
            if not data:
                break
            out += data
        if not told and b"[y/N]" in out:
            os.write(fd, (answer + "\n").encode())
            told = True
    os.close(fd)
    return os.waitpid(pid, 0)[1] >> 8, out.decode("utf-8", "replace")


def check_option(home):
    code, out = launch("--engine", "vmware", APK, env=home.env)
    check("--engine takes three names", code == 2 and "--engine takes apksim, art or droidsim" in out, out)
    code, out = launch("--engine", "apksim", "--nonesuch", APK, env=home.env)
    check("--engine apksim is the launch there always was", code == 2 and "unknown option --nonesuch" in out, out)
    # --profile-hot alone is refused just after the launcher's hand-over to the engine: no JVM starts here.
    code, out = launch("--profile-hot", "5", APK, env=dict(home.env, ENGINE="droidsim"))
    check("an ENGINE in the environment chooses nothing", code == 2 and "go with --record-profile" in out, out)
    code, out = launch("--engine", "droidsim", "--engine", "apksim", "--nonesuch", APK, env=home.env)
    check("the last --engine counts", "unknown option --nonesuch" in out, out)
    for options in (["--instrument", APK], ["--no-network"], ["--window", "front"], ["--network-profile", "3g"], ["--no-sandbox"]):
        code, out = launch("--engine", "droidsim", *options, APK, env=home.env)
        check("%s is refused" % options[0], code == 2 and "%s: %s" % (options[0], NOT) in out, out)
        code, out = launch(*options, "--engine", "droidsim", APK, env=home.env)
        check("and before --engine", code == 2 and "%s: %s" % (options[0], NOT) in out, out)
    code, out = launch("--engine", "droidsim", "--device", "desktop", APK, env=home.env)
    check("a device without a profile", code == 2 and "--device desktop: " + NOT in out and "tablet" in out, out)
    for word in ("serve", "beam", "mcp", "os"):
        for line in ([word, "--engine", "droidsim", APK], ["--engine", "droidsim", word, APK], ["--engine", "droidsim", word]):
            code, out = launch(*line, env=home.env)
            # MCP now parses --engine itself, and lists apksim and art as its supported choices.
            refusal = "invalid choice: 'droidsim'" if line[0] == "mcp" else NOT
            check("apksim " + " ".join(os.path.basename(w) for w in line), code == 2 and refusal in out, out)
    code, out = launch("--engine", "droidsim", "https://example.invalid/a.apk", env=home.env)
    check("a URL", code == 2 and NOT in out, out)
    code, out = launch("--engine", "droidsim", os.path.join(home.dir, "none.apk"), env=home.env)
    check("a file that is not there", code == 2 and "no such file" in out, out)
    check("the CLI was not started for any of them", not os.path.exists(os.path.join(home.dir, "calls")))
    code, out = launch("config", "set", "--engine", "droidsim", env=home.env)
    check("not saved as a default", code == 2 and "under a name" in out, out)
    conf = os.path.join(home.dir, ".config", "apksim")
    os.makedirs(conf)
    with open(os.path.join(conf, "defaults.conf"), "w") as f:
        f.write("--engine droidsim\n")
    code, out = launch("--headless", APK, env=home.env)
    check("nor read from there", code == 2 and "not allowed in the defaults" in out, out)
    os.remove(os.path.join(conf, "defaults.conf"))
    code, out = launch("config", "set", "ds", "--engine", "droidsim", "--headless", env=home.env)
    code, out = launch("--config", "ds", APK, env=dict(home.env, FAKE_STATUS="0"))
    calls = home.calls()
    check("under a name it is", code == 0 and len(calls) == 1 and "--headless" in calls[0], (out, calls))
    profile = os.path.join(conf, "device.json")
    with open(profile, "w") as f:
        f.write("{}")
    code, out = launch("--engine", "droidsim", APK, env=dict(home.env, FAKE_STATUS="0"))
    check("the default device profile is left out, and that is said", code == 0 and "default device profile (%s)" % profile in out, out)
    os.remove(profile)
    home.calls()


def check_cli():
    home = Home(installed=False)
    code, out = launch("--engine", "droidsim", "--headless", APK, env=home.env)
    check("no Android CLI: says whose it is and where it comes from",
          code == 2 and "Google's Android CLI" in out and "does not install it" in out and "developer.android.com" in out, out)
    home.close()
    home = Home(seen=False, downloaded=False)
    code, out = launch("--engine", "droidsim", "--headless", APK, env=home.env)
    check("a CLI never run here: the terms are the user's to read", code == 2 and "does not accept for you" in out, out)
    check("and it was not started", not os.path.exists(os.path.join(home.dir, "calls")))
    home.close()
    home = Home(downloaded=False)
    for options in ([], ["--headless"]):
        code, out = launch("--engine", "droidsim", *options, APK, env=home.env)
        check("droidsim not downloaded, nobody to ask", code == 2 and "Download it yourself" in out and not home.calls(), out)
    code, out = on_terminal(home, "")
    check("on a terminal it asks; Enter is no", code == 2 and "277 MB" in out and "nothing was downloaded" in out and not home.calls(), out)
    code, out = on_terminal(home, "y")
    calls = home.calls()
    check("y starts it", code == 0 and len(calls) == 1 and APK in calls[0], (out, calls))
    home.close()


def check_run(home):
    code, out = launch("--engine", "droidsim", "--headless", "--activity", "SecondActivity", "--device", "watch", "--fresh",
                       "--timeout", "9", "--anr-timeout", "0", "--debug", "8701", APK, env=dict(home.env, FAKE_STATUS="1"))
    calls = home.calls()
    check("the options droidsim has", calls == [["1", "apksim", "--", APK, "--instance", "apksim-dev.apksim.composeapp", "--profile",
          "wear", "--activity", "dev.apksim.composeapp.SecondActivity", "--timeout", "9", "--anr-timeout", "0", "--headless", "--fresh",
          "--debug", "--jdwp-port", "8701"]], calls)
    check("a crash: its status, and what it means", code == 1 and "[apksim] exit 1: droidsim: the app crashed" in out, (code, out))
    check("its own lines and a crash are shown", "droidsim: hello" in out and "FATAL EXCEPTION" in out, out)
    check("the log is not, without logcat on", "the app's log" not in out and "DROIDSIM-RUN" not in out, out)
    check("the first frame", re.search(r"\[apksim\] droidsim: first frame after \d+ ms", out), out)
    code, out = launch("--engine", "droidsim", APK, env=dict(home.env, FAKE_STATUS="0", APKSIM_LOGCAT="1"))
    check("APKSIM_LOGCAT=1 shows it", code == 0 and "the app's log" in out and "DROIDSIM-RUN" in out, out)
    home.calls()

    token = os.path.join(home.dir, "token")
    with open(token, "w") as f:
        f.write("0123456789abcdef\n")
    r = Running(["--control-token-file", token], home.env)
    check("a connection without the token", r.ask("ping").startswith("error: this control channel wants `auth TOKEN`"))
    check("with it", r.ask("auth 0123456789abcdef", f := r.connect()) == "ok")
    check("an HTTP request is closed on", r.ask("POST / HTTP/1.1", r.connect()) == "")
    r.ask("ping", f)  # answered once the app has drawn: the launch's own call is noted by then
    check("ctl.py's files", glob.glob(os.path.join(home.dir, "state", "tmp", "*", "control.port")))
    home.calls()
    shot = os.path.join(home.dir, "a.png")
    for line, answer, want in (
            ("ping", "pong", [["ctl", "ping"]]),
            ("tap 10 20.6", "ok", [["ctl", "input", "tap", "10", "21"]]),
            ("swipe 1 2 3 4", "ok", [["ctl", "input", "swipe", "1", "2", "3", "4"]]),
            ("swipe 1 2 3 4 500", "ok", [["ctl", "input", "swipe", "1", "2", "3", "4", "500"]]),
            ('type "é" -x', "ok", [["ctl", "input", "text", '"\\"é\\" -x"']]),
            ("key del 2", "ok", [["ctl", "input", "key", "DEL", "DEL"]]),
            ("key A 1 ctrl shift", "ok", [["ctl", "input", "key", "CTRL+SHIFT+A"]]),
            ("key NOPE", "error: droidsim ctl: unknown key:; NOPE", [["ctl", "input", "key", "NOPE"]]),
            ("back", "ok", [["ctl", "back"]]),
            ("shot " + shot, "ok", [["screenshot", shot]]),
            ("rotate left", "display a -> b", [["ctl", "rotate", "left"]]),
            ("rotate landscape", "unchanged", [["ctl", "display"]]),
            ("rotate portrait", "display a -> b", [["ctl", "display"], ["ctl", "rotate", "left"]]),
            ("size 300x600", "done", [["ctl", "display"], ["ctl", "resize", "600", "1200"]]),
            ("size", "1200x540 dp (2400x1080 px)", [["ctl", "display"]]),
            ("appearance dark", "Night mode: yes; more; (dark)", [["ctl", "night", "yes"]]),
            ("appearance", "Night mode: yes; more; (light)", [["ctl", "night"], ["ctl", "night", "no"]]),
            ("location 51.5 -0.12", "ok", [["ctl", "location", "set", "51.5", "-0.12"]]),
            ("location", "1.000000, -2.500000", [["ctl", "location"]]),
            ("location none", "ok", [["ctl", "location", "disable"]]),
            ("location 1 2", "ok", [["ctl", "location", "set", "1.0", "2.0"], ["ctl", "location", "enable"]]),
            ("sensor accel 0 9.8 0", "ok", [["ctl", "sensor", "set", "accelerometer", "0.0", "9.8", "0.0"]]),
            ("sensor light 300", "ok", [["ctl", "sensor", "set", "light", "300.0"]]),
            ("logcat on", "ok", []), ("logcat off", "ok", []),
            ("nodes", '[1,2,3,4] text="say \\"hi\\"\\nthere" id="p:id/title" role="TextView" ; [5,6,7,8] field clickable '
             'role="EditText" ; [0,300,10,310] offscreen desc="Below" id="tag" role="View" ;', [["ctl", "dump-views"]]),
            ("checked ping", "ok pong", [["ctl", "ping"]]), ("checked tap 1", "failed usage: tap x y", []), ("checked nodez", "failed " + NOT, []),
            ("tap 1", "usage: tap x y", []), ("tap a b", "error: tap x y: not a number", []), ("swipe 1 2", "usage: swipe x1 y1 x2 y2 [ms]", []),
            ("key", "usage: key NAME [COUNT] [ctrl|shift|alt|meta]", []), ("shot", "usage: shot FILE.png", []),
            ("sensor accel 1", "usage: sensor accel X Y Z|gyro X Y Z|light LUX", []), ("location x", "usage: location LAT LNG|none", [])):
        got = r.ask(line, f)
        calls = [[w for w in c[3:] if w not in ("apksim-dev.apksim.composeapp", "--instance")] for c in home.calls()]
        check(line, got == answer and calls == want, (got, calls))
    for line in ("frames", "settle", "claim", "nodes tree", "location gpx a.gpx", "location drive", "sensor tilt 1 2", "sensor light off",
                 "shot --skin a.png", "stream 80", "run", "__init__", "Tap 1 2", "", "record start"):
        got = r.ask(line, f)
        check("%r has no equivalent" % line, got == NOT and not home.calls(), got)
    nodes = r.ask("nodes all", f)
    check("nodes all: a covered window's own hidden views stay out", "Below" in nodes and "covered" not in nodes, nodes)
    check("quit", r.ask("quit", f) == "ok")
    code, out = r.end()
    check("and the launch ends 0", code == 0 and "[apksim] exit 0: droidsim: " in out, (code, out))
    check("ctl.py's files are gone", not glob.glob(os.path.join(home.dir, "state", "tmp", "*", "control.port")))
    os.remove(os.path.join(home.dir, "quit"))

    r = Running([], home.env)
    r.ask("ping")
    r.p.send_signal(signal.SIGTERM)
    code, out = r.end()  # returns once every writer to the pipe is gone: the CLI too
    check("SIGTERM ends both", code == 143, code)


def check_hint():
    with open(os.path.join(ROOT, "runtime/src/main/java/dev/apksim/EngineHint.java")) as f:
        line = "".join(re.findall(r'"([^"]*)"', f.read().split("String LINE =", 1)[1].split('";', 1)[0] + '"'))
    with open(os.path.join(ROOT, "native/crashnotes.c")) as f:
        native = "".join(re.findall(r'"([^"]*)"', f.read().split("char hint[] =", 1)[1].split("\n  if", 1)[0])).replace("\\n", "")
    with open(LAUNCHER) as f:
        launcher = re.search(r'^ *HINT="(\[apksim\][^"]*)"', f.read(), re.M)[1]
    check("the line is the same in Java, C and the launcher", line == native == launcher and "--engine droidsim" in line, (line, native, launcher))
    jdk = subprocess.run(["bash", "-c", 'ROOT="$1"; source "$ROOT/scripts/jdk.sh"; echo "$JDK"', "-", ROOT], stdout=subprocess.PIPE,
                         universal_newlines=True).stdout.strip()
    p = subprocess.run([jdk + "/bin/java", "-cp", os.path.join(ROOT, "work/apksim.jar"), "dev.apksim.EngineHintCheck"],
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, universal_newlines=True)
    print(p.stdout, end="")
    check("which failures name the engine", p.returncode == 0)


# ---------------------------------------------------------------- with the real one

def check_real():
    spec = importlib.util.spec_from_file_location("engine", os.path.join(ROOT, "scripts/droidsim-engine.py"))
    engine = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(engine)
    exe = shutil.which("android") or os.path.expanduser("~/.local/bin/android")
    if not os.access(exe, os.X_OK) or not glob.glob(os.path.join(engine.CLI_HOME, "packs", "*", "apksim")):
        print("skipped: no Android CLI with droidsim downloaded on this machine")
        return
    version = engine.cli_version(exe)
    if not version or not engine.pack(version):
        print("skipped: droidsim is not downloaded for Android CLI %s" % version)
        return
    env = dict(os.environ, APKSIM_DROIDSIM_INSTANCE=INSTANCE, APKSIM_NO_DEFAULTS="1")
    tmp = tempfile.mkdtemp(prefix="apksim-engine-")
    cli = [exe, "apksim", "--"]
    cli_env = dict(os.environ, ANDROID_CLI_APKSIM="1")

    def labels(text):
        return {m[5]: tuple(map(int, m.group(1, 2, 3, 4))) for m in re.finditer(r'\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\][^;]*? (?:text|desc)="([^"]*)"', text)}

    def tap(r, label):
        l, t, b, d = labels(r.ask("nodes"))[label]
        return r.ask("tap %d %d" % ((l + b) // 2, (t + d) // 2))

    try:
        r = Running(["--fresh"], env)
        check("ping", r.ask("ping") == "pong")
        first = r.ask("nodes")
        check("nodes shows the test app", "FAB clicks: 0" in labels(first), first)
        check("tap", tap(r, "Add") == "ok" and "FAB clicks: 1" in labels(r.ask("nodes")))
        check("type", tap(r, "Search places") == "ok" and r.ask('type "To') == "ok" and 'text="\\"To"' in r.ask("nodes"), r.ask("nodes"))
        check("key", r.ask("key DEL 3") == "ok" and 'text="\\"To"' not in r.ask("nodes"))
        shot = os.path.join(tmp, "a.png")
        check("shot", r.ask("shot " + shot) == "ok" and open(shot, "rb").read(8) == b"\x89PNG\r\n\x1a\n")
        before = r.ask("nodes")
        check("swipe", r.ask("swipe 500 1800 500 900 300") == "ok" and (time.sleep(1) or r.ask("nodes")) != before)
        check("appearance", "(dark)" in r.ask("appearance dark") and "(light)" in r.ask("appearance"))
        check("rotate", r.ask("rotate landscape") != "unchanged" and r.ask("rotate landscape") == "unchanged" and r.ask("rotate portrait") != "unchanged")
        check("size", r.ask("size 360x640") and r.ask("size").startswith("360x640 dp"), r.ask("size"))
        check("location", r.ask("location 51.5 -0.12") == "ok" and r.ask("location") == "51.500000, -0.120000")
        check("location none", r.ask("location none") == "ok" and r.ask("location") == "none")
        check("sensor", r.ask("sensor light 12") == "ok" and "values=12" in r.ask("sensor list"), r.ask("sensor list"))
        check("an unknown key", r.ask("key NOPE").startswith("error: "))
        check("anything else", r.ask("frames") == NOT)
        check("logcat on", r.ask("logcat on") == "ok" and r.ask("back") == "ok")  # Back on the only activity ends the app
        code, out = r.end()
        check("back ends the app", code == 0 and "exit 0: droidsim" in out, (code, out[-600:]))
        check("its log after logcat on", re.search(r"^\d\d-\d\d .* I ", out, re.M))
        r = Running(["--activity", "SecondActivity", "--device", "tablet"], env)
        size = r.ask("size")
        check("--device tablet", size == "1280x800 dp (2560x1600 px)", size)
        check("quit", r.ask("quit") == "ok" and r.end()[0] == 0)
        code, out = launch("--engine", "droidsim", "--headless", "--activity", ".NoSuchActivity", APK, env=env)
        check("an activity that is not there", code == 2 and "exit 2: droidsim: it could not start" in out, (code, out[-600:]))
    finally:
        subprocess.run(cli + ["ctl", INSTANCE, "quit"], env=cli_env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        subprocess.run(cli + ["reset", INSTANCE], env=cli_env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.rmtree(tmp, ignore_errors=True)


if not os.path.isfile(APK):
    sys.exit("no test app at %s: build testapks/composeapp, or name an APK" % APK)
if offline:
    home = Home()
    try:
        check_option(home)
        check_cli()
        check_run(home)
    finally:
        home.close()
    check_hint()
else:
    check_real()
print("droidsim engine check: " + ("%d failed" % failures if failures else "ok"))
sys.exit(1 if failures else 0)
