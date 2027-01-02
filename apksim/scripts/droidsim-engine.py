#!/usr/bin/env python3
"""`apksim --engine droidsim APP.apk`: the app run by the user's own Android CLI instead of apksim (docs/droidsim-engine.md).

Usage (from the launcher only): droidsim-engine.py STATE_DIR [OPTIONS...] APP.apk   (the launch's options as typed)

droidsim is the simulator Google's Android CLI has as a preview (`ANDROID_CLI_APKSIM=1 android apksim`). It is Google's,
installed and licensed by the user. This script starts that command and translates options and control commands; it
ships, fetches and changes nothing of it, and opens none of its files. The rules it is written under:
  - Written from the tool's own help (`android --help`, `android apksim -- help COMMAND`, `ctl INSTANCE help`) and what
    its commands print. `DROIDSIM-GPU first frame` is the log line scripts/compare.py reads too.
  - One thing no command tells: whether the CLI was run before and has droidsim already. That is seen from which names
    exist in its state folder (CLI_HOME), never from what is in them. Should those move, a launch is refused, not let through.
  - It never installs or updates the CLI, and never accepts its terms: no sign that the CLI has been run here, no launch.
  - The CLI downloads droidsim at its first use. A launch that would start that asks first on a terminal, and is
    refused where nobody can answer (--headless, or no terminal).
Anything with no equivalent is refused, an option before the launch and a control command with UNSUPPORTED: a run that
ignored `--no-network`, say, would not be the run that was asked for.
"""
import glob, hmac, importlib.util, json, os, re, shutil, signal, socket, subprocess, sys, threading, time, zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
UNSUPPORTED = "not supported by the droidsim engine"
CLI_HOME = os.path.join(os.path.expanduser("~"), ".android", "cli")
BY_HAND = "ANDROID_CLI_APKSIM=1 android apksim -- version"

# apksim's --device names to droidsim's profiles (`droidsim profiles`), whose own names are taken too.
PROFILES = {"phone": "phone", "foldable": "foldable", "tablet": "tablet", "tv": "tv", "watch": "wear", "auto": "auto",
            "wear": "wear", "phone-small": "phone-small"}
# droidsim's exit statuses, from its help.
STATUSES = {0: "the app finished, or was told to quit", 1: "the app crashed", 2: "it could not start (the reason is above)",
            3: "the main thread stopped answering (ANR)", 124: "--timeout reached"}
MODIFIERS = {"ctrl": "CTRL", "shift": "SHIFT", "alt": "ALT", "meta": "META"}
SENSORS = {"accel": ("accelerometer", 3), "gyro": ("gyroscope", 3), "light": ("light", 1)}

LOG_LINE = re.compile(r"^\d\d-\d\d \d\d:\d\d:\d\d\.\d+ +\d+ +\d+ ([VDIWEF]) ([^:]*):")
FIRST_FRAME = "DROIDSIM-GPU first frame"
HTTP_REQUEST = re.compile(r"^\s*\S+\s+\S+\s+HTTP/\d.*")


def say(text):
    print("[apksim] " + text, file=sys.stderr, flush=True)


def stop(text, code=2):
    say(text)
    sys.exit(code)


# ---------------------------------------------------------------- options

class Options:
    def __init__(self):
        self.apk = self.activity = self.profile = self.control = self.token_file = self.debug = None
        self.timeout = self.anr_timeout = None
        self.headless = self.fresh = False


def parse(argv):
    """The launch's options, or an exit with status 2 at the first one droidsim has no equivalent for."""
    o = Options()
    i = 0
    if not argv or argv[-1].startswith("--"):
        stop("usage: apksim --engine droidsim [--headless] [--activity NAME] [--device NAME] [--control PORT|auto] APP.apk")
    while i < len(argv) - 1:
        a = argv[i]
        if a == "--headless":
            o.headless = True
        elif a == "--fresh":
            o.fresh = True
        elif a in ("--engine", "--activity", "--device", "--control", "--control-token-file", "--timeout", "--anr-timeout", "--debug"):
            i += 1
            v = argv[i]
            if a == "--activity":
                o.activity = v
            elif a == "--device":
                if v not in PROFILES:
                    stop("--device %s: %s, which has: %s" % (v, UNSUPPORTED, ", ".join(sorted(PROFILES))))
                o.profile = PROFILES[v]
            elif a == "--control":
                if v != "auto" and not (v.isdigit() and int(v) < 65536):
                    stop("--control takes a port or auto")
                o.control = 0 if v == "auto" else int(v)
            elif a == "--control-token-file":
                o.token_file = v
            elif a == "--timeout":
                o.timeout = v
            elif a == "--anr-timeout":
                o.anr_timeout = v
            elif a == "--debug":
                o.debug = v
        else:
            stop("%s: %s (it takes --headless, --activity, --device, --control, --control-token-file, --fresh, --timeout, "
                 "--anr-timeout and --debug; --no-defaults leaves your saved options out)" % (a, UNSUPPORTED))
        i += 1
    o.apk = argv[-1]
    if re.match(r"^[a-z]+://", o.apk) or not o.apk.lower().endswith(".apk"):
        stop("%s: %s, which takes the path of one .apk" % (o.apk, UNSUPPORTED))
    o.apk = os.path.abspath(o.apk)
    if not os.path.isfile(o.apk):
        stop("no such file: " + o.apk)
    return o


def read_manifest(apk):
    """(package, activity names), from the APK's manifest."""
    spec = importlib.util.spec_from_file_location("subsystem_audit", os.path.join(HERE, "subsystem-audit.py"))
    audit = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(audit)
    package, names = None, []
    try:
        with zipfile.ZipFile(apk) as z:
            for tag, a in audit.parse_axml(z.read("AndroidManifest.xml")):
                if tag == "manifest" and package is None:
                    package = a.get("package")
                elif tag in ("activity", "activity-alias") and isinstance(a.get("name"), str):
                    names.append(a["name"])
    except Exception as e:  # whatever a file that is no APK does to the two parsers
        stop("cannot read %s: %s" % (apk, e))
    if not isinstance(package, str) or not re.match(r"^[A-Za-z0-9_.]+$", package):
        stop("cannot read %s: its manifest names no package" % apk)
    return package, names


def activity_name(asked, names):
    """--activity's simple name (`SecondActivity`), which droidsim does not take, as the one activity that has it."""
    if "." in asked or "/" in asked:
        return asked
    same = sorted({n for n in names if n.rsplit(".", 1)[-1] == asked})
    return same[0] if len(same) == 1 else asked


# ---------------------------------------------------------------- the user's Android CLI

def environment():
    return dict(os.environ, ANDROID_CLI_APKSIM="1")


def pack(version):
    return os.path.isdir(os.path.join(CLI_HOME, "packs", version, "apksim"))


def cli_version(exe):
    """The CLI's version, or None for another program of the name (the old SDK had an `android` too)."""
    try:
        p = subprocess.run([exe, "--version"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                           universal_newlines=True, env=environment(), timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    lines = p.stdout.split()
    return lines[-1] if p.returncode == 0 and lines and re.match(r"^\d+(\.\d+)+$", lines[-1]) else None


def find_cli(headless):
    """(path, version) of a CLI that is installed, has been run by the user, and has (or may download) droidsim."""
    found = []
    for exe in (shutil.which("android"), os.path.join(os.path.expanduser("~"), ".local", "bin", "android")):
        if exe and os.access(exe, os.X_OK) and exe not in found:
            found.append(exe)
    if not found:
        stop("--engine droidsim needs Google's Android CLI, and there is no `android` on PATH or in ~/.local/bin. It is "
             "Google's, not part of apksim, which does not install it: get it and read its terms at "
             "https://developer.android.com/tools/agents/android-cli, then run `%s` once" % BY_HAND)
    # The CLI shows its terms the first time it is run. That has to be the user's own run, not one made from here.
    if not os.path.exists(os.path.join(CLI_HOME, "tos_displayed")) and not glob.glob(os.path.join(CLI_HOME, "packs", "*", "apksim")):
        stop("the Android CLI (%s) has not been run here yet. Run `%s` yourself first: it shows Google's terms, which "
             "apksim does not accept for you, and downloads droidsim" % (found[0], BY_HAND))
    for exe in found:
        version = cli_version(exe)
        if version:
            break
    else:
        stop("%s is not the Android CLI, or does not run (`%s --version`)" % (found[0], found[0]))
    if not pack(version):
        if headless or not (sys.stdin.isatty() and sys.stderr.isatty()):
            stop("droidsim for Android CLI %s is not downloaded yet (about 277 MB, from Google), and nobody can be asked "
                 "here. Download it yourself: %s" % (version, BY_HAND))
        sys.stderr.write("[apksim] droidsim for Android CLI %s is not downloaded yet: this launch makes the CLI download it "
                         "(about 277 MB, from Google, under the terms you accepted there). Go on? [y/N] " % version)
        sys.stderr.flush()
        if sys.stdin.readline().strip().lower() not in ("y", "yes"):
            stop("nothing was downloaded")
    return exe, version


# ---------------------------------------------------------------- control commands

class Refused(Exception):
    """What a control command is answered with instead of `ok`."""


def number(text, what):
    try:
        return "%d" % round(float(text))
    except (ValueError, OverflowError):
        raise Refused("error: %s: not a number" % what)


def one_line(text):
    """As Control.oneLine: every client reads one line per command."""
    return re.sub(r"\s*[\r\n]+\s*", "; ", text.strip())


def quote(v):
    """As Nodes.quote."""
    return v.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n").replace("\r", "\\r")


def nodes(dump, everything=False):
    """droidsim's `dump-views` as `nodes` prints a screen: one entry per node with something to say or do."""
    out = []
    width, height = dump["display"]["width"], dump["display"]["height"]

    def walk(n):
        if n.get("visibility", "VISIBLE") != "VISIBLE" or n.get("shown") is False:
            return
        text, desc = str(n.get("text") or ""), str(n.get("desc") or "")
        role = str(n.get("class") or "").rsplit(".", 1)[-1]
        field, click = "EditText" in role, bool(n.get("clickable"))
        if text or desc or field or click:
            l, t, r, b = n["bounds"]
            s = "[%d,%d,%d,%d] " % (l, t, r, b)
            s += ("field " if field else "") + ("clickable " if click else "")
            s += "offscreen " if r <= 0 or b <= 0 or l >= width or t >= height or r <= l or b <= t else ""
            ident = str(n.get("resourceId") or n.get("id") or "")
            for key, value in (("text", text), ("desc", desc), ("id", ident)):
                s += '%s="%s" ' % (key, quote(value)) if value else ""
            out.append(s + 'role="%s" ; ' % quote(role))
        for c in n.get("children") or []:
            walk(c)

    for w in dump["windows"]:
        if w.get("root") and (everything or w["root"].get("shown", True)):
            walk(w["root"])
    return "".join(out)


class Engine:
    """One app running in droidsim, driven with the CLI's own commands (~0.4 s each: the CLI starts for every one)."""

    def __init__(self, exe, instance):
        self.exe, self.instance = exe, instance
        self.child = None
        self.logcat = os.environ.get("APKSIM_LOGCAT") == "1"
        self.frame = threading.Event()  # the first frame is drawn, or the app ended
        self.quitting = False
        self.location_off = False
        self.lock = threading.Lock()  # one command at a time, in the order they came
        self.started = time.monotonic()

    def launch(self, o):
        cmd = [self.exe, "apksim", "--", o.apk, "--instance", self.instance]
        for flag, value in (("--profile", o.profile), ("--activity", o.activity), ("--timeout", o.timeout),
                            ("--anr-timeout", o.anr_timeout)):
            if value is not None:
                cmd += [flag, value]
        cmd += ["--headless"] if o.headless else []
        cmd += ["--fresh"] if o.fresh else []
        cmd += ["--debug", "--jdwp-port", o.debug] if o.debug is not None else []
        self.child = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                      env=environment())
        if self.quitting:  # a `quit` that came before there was anything to end
            self.end()

    def pump(self):
        """droidsim's output to stderr until it ends. Its log (the app's and its own framework's, hundreds of lines a
        launch, and its DROIDSIM-RUN events) is shown after `logcat on`, as apksim's is; a crash always."""
        for raw in self.child.stdout:
            line = raw.decode("utf-8", "replace").rstrip("\r\n")
            m = LOG_LINE.match(line)
            event = line.startswith("DROIDSIM-RUN ")
            if not m and not event or self.logcat or m and (m.group(1) == "F" or m.group(1) == "E" and m.group(2).strip() == "AndroidRuntime"):
                print(line, file=sys.stderr, flush=True)
            if FIRST_FRAME in line and not self.frame.is_set():
                say("droidsim: first frame after %d ms" % ((time.monotonic() - self.started) * 1000))
                self.frame.set()
        self.frame.set()
        return self.child.wait()

    def cli(self, *args):
        """One `android apksim -- ARGS`: its stdout. Refused with what it said when it fails."""
        try:
            p = subprocess.run([self.exe, "apksim", "--"] + list(args), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                               stderr=subprocess.PIPE, env=environment(), timeout=60)
        except (OSError, subprocess.TimeoutExpired) as e:
            raise Refused("error: " + one_line(str(e)))
        if p.returncode:
            said = (p.stderr or p.stdout).decode("utf-8", "replace")
            raise Refused("error: " + (one_line(said) or "droidsim answered with status %d" % p.returncode))
        return p.stdout.decode("utf-8", "replace")

    def ctl(self, *args):
        return self.cli("ctl", self.instance, *args)

    def json(self, *args):
        out = self.ctl(*args)
        try:
            return json.loads(out[out.index("{"):])
        except ValueError:
            raise Refused("error: droidsim's %s answered something else: %s" % (args[0], one_line(out)[:200]))

    def drawn(self):
        """Waits for the first frame, as a command to a starting apksim instance waits for its loop. A droidsim that
        does not log it (software drawing, another version) is asked for its windows instead."""
        end = time.monotonic() + 120
        if self.frame.wait(15):
            return
        while time.monotonic() < end and not self.frame.wait(2):
            try:
                if any(w.get("drawsFinished") for w in self.json("windows")["windows"]):
                    self.frame.set()
            except (Refused, KeyError, TypeError):
                pass
        if not self.frame.is_set():
            raise Refused("error: the app has drawn nothing yet")

    def run(self, line):
        """The answer to one control command; to `checked COMMAND`, after `ok` or `failed`, as apksim answers it."""
        a = line.split()
        checked = a[:1] == ["checked"]
        try:
            if a == ["checked"]:
                raise Refused("usage: checked COMMAND")
            answer = self.command(a[1:] if checked else a)
        except Refused as e:
            return "failed " * checked + str(e)
        return "ok " * checked + answer

    def command(self, a):
        """What the command answers. Refused when it fails."""
        command = getattr(self, "do_" + a[0], None) if a and re.match(r"^[a-z]+$", a[0]) else None
        if not command:
            raise Refused(UNSUPPORTED)
        try:
            if a[0] == "quit":  # not behind a first frame or a command that may never come to an end
                command(a[1:])
                return "ok"
            self.drawn()
            with self.lock:
                answer = command(a[1:])
            return "ok" if answer is None else one_line(answer)
        except (KeyError, TypeError, ValueError) as e:  # an answer of another shape than the help of this version describes
            raise Refused("error: %s: %s" % (a[0], one_line(repr(e))))

    def do_ping(self, a):
        return self.ctl("ping")

    def do_tap(self, a):
        if len(a) < 2:
            raise Refused("usage: tap x y")
        self.ctl("input", "tap", number(a[0], "tap x y"), number(a[1], "tap x y"))

    def do_swipe(self, a):
        if len(a) < 4:
            raise Refused("usage: swipe x1 y1 x2 y2 [ms]")
        self.ctl("input", "swipe", *[number(v, "swipe x1 y1 x2 y2 [ms]") for v in a[:5]])

    def do_type(self, a):
        # As a JSON string, which droidsim documents: it would read a text that starts with a quote as one.
        self.ctl("input", "text", json.dumps(" ".join(a), ensure_ascii=False))

    def do_key(self, a):
        # key NAME [COUNT] [ctrl|shift|alt|meta ...]
        usage = "usage: key NAME [COUNT] [ctrl|shift|alt|meta]"
        if not a:
            raise Refused(usage)
        name, count, held = a[0].upper(), 1, []
        for w in a[1:]:
            if w in MODIFIERS:
                held.append(MODIFIERS[w])
            else:
                count = int(number(w, "key " + w))
        if not re.match(r"^[A-Z0-9_]+$", name) or not 0 < count <= 1000:
            raise Refused(usage)
        self.ctl("input", "key", *["+".join(held + [name])] * count)

    def do_back(self, a):
        self.ctl("back")

    def do_shot(self, a):
        if not a:
            raise Refused("usage: shot FILE.png")
        if a[0].startswith("--"):
            raise Refused(UNSUPPORTED)
        self.cli("screenshot", "--instance", self.instance, os.path.abspath(a[0]))

    def do_nodes(self, a):
        if a and a != ["all"]:
            raise Refused(UNSUPPORTED)
        return nodes(self.json("dump-views"), bool(a))

    def do_rotate(self, a):
        to = a[0] if a else "right"
        if to in ("portrait", "landscape"):
            d = self.json("display")
            landscape = d["width"] > d["height"]
            if landscape == (to == "landscape"):
                return "unchanged"
            to = "left" if landscape and d.get("rotation") == 90 else "right"
        elif to not in ("left", "right"):
            raise Refused("usage: rotate left|right|portrait|landscape")
        return self.ctl("rotate", to)

    def do_size(self, a):
        d = self.json("display")
        scale = d["densityDpi"] / 160.0
        if not a:
            return "%dx%d dp (%dx%d px)" % (round(d["width"] / scale), round(d["height"] / scale), d["width"], d["height"])
        m = re.match(r"^(\d+)x(\d+)$", a[0])
        if not m:
            raise Refused("usage: size WxH (dp)")
        return self.ctl("resize", *["%d" % round(int(v) * scale) for v in m.groups()])

    def do_appearance(self, a):
        mode = a[0] if a else "toggle"
        if mode not in ("dark", "light", "toggle"):
            raise Refused("usage: appearance dark|light|toggle")
        if mode == "toggle":
            mode = "light" if self.ctl("night").startswith("Night mode: yes") else "dark"
        return self.ctl("night", "yes" if mode == "dark" else "no") + " (%s)" % mode

    def do_location(self, a):
        if not a:
            d = self.json("location")
            p = d.get("position")
            return "%.6f, %.6f" % (p["latitude"], p["longitude"]) if d.get("enabled") and p else "none"
        if a == ["none"]:
            self.ctl("location", "disable")
            self.location_off = True
            return "ok"
        if a[0] in ("run", "bike", "drive", "gpx"):
            raise Refused(UNSUPPORTED)
        at = [v for v in re.split(r"[,\s]+", " ".join(a)) if v]
        try:
            at = [repr(float(v)) for v in at]
        except ValueError:
            at = []
        if len(at) != 2:
            raise Refused("usage: location LAT LNG|none")
        self.ctl("location", "set", *at)
        if self.location_off:
            self.ctl("location", "enable")
            self.location_off = False

    def do_sensor(self, a):
        if not a or a == ["list"]:
            return self.ctl("sensor", "list")
        if a[0] not in SENSORS or (len(a) > 1 and a[1] in ("on", "off")):
            raise Refused(UNSUPPORTED)
        name, count = SENSORS[a[0]]
        try:
            values = [repr(float(v)) for v in a[1:]]
        except ValueError:
            values = []
        if len(values) != count:
            raise Refused("usage: sensor accel X Y Z|gyro X Y Z|light LUX")
        self.ctl("sensor", "set", name, *values)

    def do_logcat(self, a):
        self.logcat = not (a and a[0] == "off")

    def do_quit(self, a):
        self.quitting = True
        try:
            self.ctl("quit")
        except Refused:
            self.end()  # it does not answer: ended as Ctrl-C ends it

    def end(self):
        if self.child and self.child.poll() is None:
            self.child.terminate()


# ---------------------------------------------------------------- the control channel (as Control.java's)

def read_token(path):
    try:
        with open(path, encoding="utf-8") as f:
            token = f.read().strip()
    except (OSError, UnicodeDecodeError) as e:
        stop("--control-token-file: %s" % e)
    if len(token) < 16 or re.search(r"\s", token):
        stop("the control token in %s must be at least 16 characters with no spaces" % path)
    return token


def admit(line, token):
    """A connection's first line, as Control.admit: "refused", "auth" (answered ok) or "command". A page in the user's
    browser can POST to a loopback port, so an HTTP request line is refused whatever the token."""
    if HTTP_REQUEST.match(line):
        return "refused"
    words = line.strip().split(None, 1)
    auth = bool(words) and words[0] == "auth"
    if token is None:
        return "auth" if auth else "command"
    given = words[1] if auth and len(words) > 1 else ""
    return "auth" if auth and hmac.compare_digest(given.encode("utf-8"), token.encode("utf-8")) else "refused"


def serve_connection(s, engine, token):
    with s, s.makefile("rw", encoding="utf-8", errors="replace", newline="\n") as f:
        first = True
        try:
            for line in f:
                answer = None
                if first:
                    first = False
                    gate = admit(line, token)
                    if gate == "refused":
                        if not HTTP_REQUEST.match(line):
                            f.write("error: this control channel wants `auth TOKEN` first (--control-token-file)\n")
                        return
                    answer = "ok" if gate == "auth" else None
                f.write((answer or engine.run(line)) + "\n")
                f.flush()
        except OSError:
            pass  # the client went away


def listen(port, engine, token):
    """Opens the channel (loopback only) and answers connections on threads of their own. Returns the port."""
    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        server.bind(("127.0.0.1", port))
        server.listen(16)
    except OSError as e:
        stop("--control %d: %s" % (port, e))

    def accept():
        while True:
            try:
                s, _ = server.accept()
            except OSError:
                time.sleep(0.1)  # out of descriptors, say: not a loop that spins
                continue
            s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            threading.Thread(target=serve_connection, args=(s, engine, token), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    return server.getsockname()[1]


def publish(state, port, o):
    """This process's scratch folder with what scripts/ctl.py finds instances by. The launcher sweeps a dead one's."""
    folder = os.path.join(state, "tmp", str(os.getpid()))
    os.makedirs(folder, exist_ok=True)
    owner = re.sub(r"[\x00-\x1f]", " ", os.environ.get("APKSIM_OWNER", "") or "Local")[:64]
    with open(os.path.join(folder, "launch.info"), "w", encoding="utf-8") as f:
        f.write("apk=%s\ndevice=%s\nowner=%s\nengine=droidsim\n" % (o.apk, o.profile or "phone", owner))
    with open(os.path.join(folder, "control.port"), "w") as f:
        f.write(str(port))
    return folder


# ---------------------------------------------------------------- the run

def main(argv):
    state, o = argv[0], parse(argv[1:])
    token = read_token(o.token_file) if o.token_file else None
    exe, version = find_cli(o.headless)
    package, names = read_manifest(o.apk)
    if o.activity:
        o.activity = activity_name(o.activity, names)
    say("engine droidsim: Google's Android CLI %s runs the app, with data of its own. apksim's sandbox, network "
        "options and recordings do not apply" % version)
    # Its own instance, not the one `android apksim` chooses by itself (the package's name): --fresh must not erase data
    # the user's own droidsim runs left. The variable is for the checks, which leave these alone in turn.
    instance = os.environ.get("APKSIM_DROIDSIM_INSTANCE") or "apksim-" + package
    if not re.match(r"^[A-Za-z0-9_][A-Za-z0-9_.-]*$", instance):
        stop("APKSIM_DROIDSIM_INSTANCE: letters, digits, '.', '_' and '-'")
    engine = Engine(exe, instance)

    def ended(signum, frame):
        engine.end()
        sys.exit(128 + signum)

    for s in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, ended)
    folder = None
    try:
        if o.control is not None:
            port = listen(o.control, engine, token)
            folder = publish(state, port, o)
            if o.control == 0:
                say("control port %d" % port)
        engine.launch(o)
        code = engine.pump()
    finally:
        if folder:
            shutil.rmtree(folder, ignore_errors=True)
    if code < 0:
        code = 128 - code
    say("exit %d: droidsim: %s" % (code, STATUSES.get(code, "status %d" % code)))
    if engine.quitting:
        time.sleep(0.2)  # the answer to `quit` is on its way to the client
    return code


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1:]))
