#!/usr/bin/env python3
"""`flutter run` on an instance, as a developer uses it: the pinned Flutter SDK builds the fixture app
(testapks/flutter-fixture) in debug mode, installs it over the build that runs, starts it with extras, finds its Dart VM
in the log, and reloads and restarts it (docs/internals/native.md "Flutter", adb.md "Installing another build of the running app").

Usage: flutter-run-check.py [APP.apk] [--port CONTROL] [--launcher PATH] [--out DIR]

  APP.apk  the build the instance starts with (default: a debug build of the fixture with another colour, made first, so
           that the first run replaces another build; one of a higher version code is refused, as on a device)
Twice `flutter run --route /counter`: three taps, a source edit, `r` (the edit shows and the count stays), `R` (the count
is gone), `q`. The second run is of the same build, which must start over too. Then `flutter attach` once.
Needs the SDK in work/flutter-sdk (testapks/flutter-fixture/build.sh; FLUTTER_SDK_ROOT names another folder). Gradle may
add missing parts to the Android SDK in ANDROID_HOME. A private adb server, no analytics. Each run keeps
its project, logs and pictures in a new work/flutter-run-check/run-* folder. Give --out a new or empty folder
outside the fixture, with no symlinks in its path, to put them directly there.
By hand, on a Mac: one to three minutes, most of them Gradle's."""
import argparse, fcntl, importlib.util, os, pty, re, select, shutil, socket, struct, subprocess, sys, tempfile, termios, time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("apk", nargs="?")
ap.add_argument("--port", type=int, default=7641)
ap.add_argument("--launcher", default=str(ROOT / "apksim"))
ap.add_argument("--out", type=Path)
args = ap.parse_args()

fixture = ROOT / "testapks/flutter-fixture"
VERSION = re.search(r"^VERSION=(\S+)", (fixture / "build.sh").read_text(), re.M).group(1)
SDKS = Path(os.environ.get("FLUTTER_SDK_ROOT", ROOT / "work/flutter-sdk")).resolve()
FLUTTER = SDKS / VERSION / "flutter/bin/flutter"


def ignore_generated(directory, names):
    ignored = {"build", ".dart_tool", ".gradle", "build.sh"}
    # A link in the fixture could point back into the output tree.
    for name in set(names) - ignored:
        if (Path(directory) / name).is_symlink():
            ap.error(f"symlink in fixture: {Path(directory) / name}")
    return ignored


if not FLUTTER.exists():
    sys.exit(f"flutter-run-check.py: no {FLUTTER}: testapks/flutter-fixture/build.sh fetches it")
if args.apk and not Path(args.apk).is_file():
    ap.error(f"no such APK: {args.apk}")

requested = args.out or ROOT / "work/flutter-run-check"
out = Path(os.path.abspath(requested))
try:
    # Check the spelling before folding "..". A missing component would hide links after it from lstat.
    for part in (*reversed(requested.parents), requested):
        if part.is_symlink():
            ap.error(f"output path contains a symlink: {part}")
        if part.name == ".." and not part.is_dir():
            ap.error(f"cannot traverse output path: {part}")
    if any(p.exists() and p.samefile(fixture) for p in (out, *out.parents)):
        ap.error(f"output must be outside {fixture}")
    out.mkdir(parents=True, exist_ok=True)
    if args.out is None:
        out = Path(tempfile.mkdtemp(prefix="run-", dir=out))
    elif any(out.iterdir()):
        ap.error(f"output directory is not empty: {out}")
    print(f"logs and pictures in {out}", flush=True)
    project = out / "project"
    source = project / "lib/main.dart"
    # copytree claims the project directory before we open any logs, even if two runs saw an empty --out.
    shutil.copytree(fixture, project, ignore=ignore_generated)
except OSError as e:
    ap.error(f"cannot prepare {out}: {e}")

sys.argv = ["flutter-check.py", "--out", str(out)]
spec = importlib.util.spec_from_file_location("flutter_check", ROOT / "scripts/flutter-check.py")
flutter_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(flutter_check)

ANDROID = Path(os.environ.get("ANDROID_HOME", os.path.expanduser("~/Library/Android/sdk")))
SQUARE, EDITED = 0xFF00AA, 0x00AA44  # the counter's squares, one a tap: as committed, and as the edit makes them


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


env = dict(os.environ, HOME=str(SDKS / "home"), PUB_CACHE=str(SDKS / "pub-cache"), GRADLE_USER_HOME=str(SDKS / "gradle-home"),
           ANDROID_USER_HOME=str(SDKS / "home/.android"), ANDROID_HOME=str(ANDROID), FLUTTER_SUPPRESS_ANALYTICS="true",
           DART_SUPPRESS_ANALYTICS="true", ANDROID_ADB_SERVER_PORT=str(free_port()), PATH=f"{ANDROID}/platform-tools:{os.environ['PATH']}")
env.setdefault("FIXTURE_NDK", max((p.name for p in (ANDROID / "ndk").glob("*")), key=lambda v: [int(n) for n in re.findall(r"\d+", v)], default=""))
if "JAVA_HOME" not in env:
    env["JAVA_HOME"] = subprocess.run(["/usr/libexec/java_home", "-v", "17+"], capture_output=True, text=True).stdout.strip()
app = None


class Failed(Exception):
    pass


def control(command):
    with socket.create_connection(("127.0.0.1", args.port), timeout=30) as s:
        s.sendall((command + "\n").encode())
        return s.makefile().readline().strip()


def squares(name):
    """How many squares of each colour the screen shows."""
    shot = flutter_check.shots / f"{name}.png"  # private temp folder the sandbox can write
    if not control(f"shot {shot}").startswith("ok"):
        raise Failed("no shot")
    shutil.move(shot, out / f"{name}.png")
    p = flutter_check.Picture(out / f"{name}.png")
    return [round(p.count(c) / 6400) for c in (SQUARE, EDITED)]  # 40 dp at density 2


def want(name, expected):
    """The squares on the screen, once they are as expected; what they still are after 5 s fails."""
    deadline = time.time() + 5
    while (got := squares(name)) != expected:
        if time.time() > deadline:
            raise Failed(f"{name}: squares as committed and as edited are {got}, not {expected}")
        time.sleep(0.3)


def drawn():
    """How many first frames the app has drawn, a restart's too (it says so itself; the first waits for the GPU's compiler)."""
    return (out / "app.log").read_text(errors="replace").count("firstFrame=rasterized")


def await_drawn(before):
    deadline = time.time() + 30
    while drawn() <= before:
        if time.time() > deadline:
            raise Failed("no first frame in 30 s")
        time.sleep(0.1)
    time.sleep(0.5)


class Tool:
    """A flutter command on a terminal of its own, as its keys need one."""

    def __init__(self, name, *command):
        self.log = open(out / f"{name}.log", "wb")
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            os.chdir(project)
            os.execve(FLUTTER, [str(FLUTTER), "--suppress-analytics", *command, "-d", device, "--no-version-check"], env)
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 50, 200, 0, 0))
        self.text, self.at, self.started = "", 0, time.time()

    def wait(self, pattern, seconds):
        deadline = time.time() + seconds
        while time.time() < deadline:
            m = re.search(pattern, self.text[self.at:])
            if m:
                self.at += m.end()
                return m
            if select.select([self.fd], [], [], 0.2)[0]:
                try:
                    data = os.read(self.fd, 65536)
                except OSError:
                    data = b""
                if not data:
                    raise Failed(f"flutter ended before {pattern!r}: ...{self.text[-600:]}")
                self.log.write(data); self.log.flush()
                self.text += data.decode(errors="replace").replace("\r", "")
        raise Failed(f"no {pattern!r} in {seconds} s: ...{self.text[-600:]}")

    def key(self, k):
        os.write(self.fd, k.encode())

    def end(self):
        os.close(self.fd)  # its terminal goes away: a hangup for the tool and what it started
        self.log.close()
        for signal in (15, 9):
            for _ in range(50):
                if os.waitpid(self.pid, os.WNOHANG)[0]:
                    return
                time.sleep(0.1)
            os.kill(self.pid, signal)
        os.waitpid(self.pid, 0)


def tap_three():
    deadline = time.time() + 10
    while not (m := re.findall(r"fixture spot add=(\d+),(\d+)", (out / "app.log").read_text(errors="replace"))):
        if time.time() > deadline:
            raise Failed("the counter never said where its button is")
        time.sleep(0.1)
    for _ in range(3):
        control(f"tap {m[-1][0]} {m[-1][1]}")
        time.sleep(0.4)


def session(name, *command, route):
    """One flutter command: its first screen, a reload with an edit, a restart."""
    shutil.copyfile(ROOT / "testapks/flutter-fixture/lib/main.dart", source)
    before = drawn()
    tool = Tool(name, *command)
    try:
        tool.wait("Flutter run key commands", 600)
        ready = time.time() - tool.started
        if route:
            await_drawn(before)
        else:
            control("tap 80 228")  # the first screen's first entry, the counter
            time.sleep(2)
        tap_three()
        want(f"{name}-tapped", [3, 0])
        source.write_text(source.read_text().replace("0xFFFF00AA", "0xFF00AA44"))
        tool.key("r")
        reload = tool.wait(r"Reloaded \d+ of \d+ libraries in \d+ms|Reload(ed 0| rejected).*", 60)[0]
        want(f"{name}-reloaded", [0, 3])
        before = drawn()
        tool.key("R")
        restart = tool.wait(r"Restarted application in [\d,]+ms", 60)[0]
        await_drawn(before)  # (so that the next session does not take this frame for its own)
        want(f"{name}-restarted", [0, 0])
        tool.key("q" if command[0] == "run" else "d")
        if command[0] == "run":
            tool.wait("Application finished", 30)
        print(f"ok    {name}: ready after {ready:.0f} s; {reload}; {restart}", flush=True)
    finally:
        tool.end()


def adb(*command):
    return subprocess.run([ANDROID / "platform-tools/adb", *command], capture_output=True, text=True, env=env, timeout=60).stdout


status = 1
try:
    if not args.apk:
        source.write_text(source.read_text().replace("0xFFFF00AA", "0xFF0000AA"))
        with open(out / "build.log", "w") as f:
            if subprocess.run([FLUTTER, "--suppress-analytics", "build", "apk", "--debug"], cwd=project, env=env, stdout=f, stderr=f).returncode:
                raise Failed(f"the first build failed: {out}/build.log")
        args.apk = str(out / "first.apk")
        shutil.copyfile(project / "build/app/outputs/flutter-apk/app-debug.apk", args.apk)
    with open(out / "app.log", "w") as f:
        app = subprocess.Popen([args.launcher, "--headless", "--control", str(args.port), "--adb", "auto", args.apk], stdout=f, stderr=f)
    deadline = time.time() + 60
    while not (m := re.search(r"adb device on localhost:(\d+)", (out / "app.log").read_text(errors="replace"))):
        if app.poll() is not None or time.time() > deadline:
            raise Failed(f"the app did not start: {out}/app.log")
        time.sleep(0.2)
    await_drawn(0)  # the first build's own first frame, before session() counts
    device = f"localhost:{m[1]}"
    adb("connect", device)
    session("run", "run", "--debug", "--route", "/counter", route=True)
    session("run-again", "run", "--debug", "--route", "/counter", route=True)
    before = drawn()
    control("restart")
    await_drawn(before)
    session("attach", "attach", "--debug", route=False)
    status = 0
except Failed as e:
    print(f"FAIL  {e}\n      (logs and pictures in {out})")
finally:
    if app is not None:
        try:
            if app.poll() is None:
                control("quit")
            app.wait(10)
        except (OSError, subprocess.TimeoutExpired):
            app.kill()
        adb("kill-server")
    try:
        flutter_check.shots.rmdir()
    except OSError:
        pass  # leave a failed shot for inspection
sys.exit(status)
