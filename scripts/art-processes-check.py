#!/usr/bin/env python3
"""An app's other processes on the ART engine (docs/internals/app-processes.md, "The ART engine").

Runs scripts/app-processes-check.sh, which the default engine must pass too, on ART. Then the fixture's Deep,
DeepBinder, DeepWork and DeepNotifications screens, that no process is left however the app ends, that the endpoint answers nobody without its key, and
that an app without android:process gets none of it.
Usage (JDK 22+): art-processes-check.py [quick]     (quick: without app-processes-check.sh, about a minute less)
Use art-processes-check.py watchdog for the slow-start and child ANR regression (Android SDK 36).
"""

from contextlib import ExitStack
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent.parent
FIXTURE = ROOT / "testapks/process-fixture/process-fixture.apk"
PLAIN = ROOT / "testapks/focus-fixture/focus-fixture.apk"
CMD = [str(ROOT / "apksim"), "--engine", "art", "--headless", "--no-defaults"]
STARTED = re.compile(r"process (\S+) started, pid (\d+),")
SLOT = "artprocesscheck"
failures = 0


def report(name, ok, detail=""):
    global failures
    failures += not ok
    print(("PASS " if ok else "FAIL ") + name + ("" if ok else f": {detail}"), flush=True)


def alive(pid):
    state = subprocess.run(["ps", "-o", "stat=", "-p", str(pid)], capture_output=True, text=True).stdout.strip()
    return bool(state) and not state.startswith("Z")


def until(condition, seconds):
    end = time.monotonic() + seconds
    while not condition():
        if time.monotonic() > end:
            return False
        time.sleep(0.05)
    return True


class App:
    def __init__(self, tmp, *options, apk=FIXTURE, env=None):
        self.path = tmp / f"{time.monotonic_ns()}.log"
        # Check for stray launch files only in this test's scratch folder.
        env = dict(os.environ, APKSIM_LOGCAT="1", **(env or {}))
        env["JAVA_TOOL_OPTIONS"] = env.get("JAVA_TOOL_OPTIONS", "") + f' "-Djava.io.tmpdir={tmp}"'
        with self.path.open("wb") as out:
            self.process = subprocess.Popen([*CMD, *map(str, options), str(apk)], stdout=out, stderr=subprocess.STDOUT,
                                            env=env)
        cleanup.callback(self.end)

    def log(self):
        return self.path.read_text(errors="replace")

    def says(self, text, seconds=60):
        return until(lambda: text in self.log() or self.process.poll() is not None, seconds) and text in self.log()

    def others(self):
        return [int(pid) for _, pid in STARTED.findall(self.log())]

    def jvm(self):
        """The launcher execs the JVM: its pid is the launcher's."""
        return self.process.pid

    def quit(self):
        port = re.search(r"control port (\d+)", self.log()).group(1)
        subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, "quit"], stdout=subprocess.DEVNULL, check=True)
        self.process.wait(30)

    def end(self, how=signal.SIGTERM):
        if self.process.poll() is None:
            self.process.send_signal(how)
        try:
            self.process.wait(20)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()


def children(pid):
    """The app's other processes: not what the launcher itself runs before it becomes the JVM."""
    out = subprocess.run(["ps", "-ax", "-o", "pid=,ppid=,comm="], capture_output=True, text=True).stdout
    rows = (line.split(None, 2) for line in out.splitlines())
    return [int(row[0]) for row in rows if len(row) == 3 and int(row[1]) == pid and Path(row[2]).name == "java"]


def listening(pid):
    """The TCP ports PID listens on, with their addresses."""
    out = subprocess.run(["lsof", "-nP", "-a", "-p", str(pid), "-iTCP", "-sTCP:LISTEN"], capture_output=True, text=True).stdout
    return re.findall(r"TCP (\S+):(\d+) \(LISTEN\)", out)


def adb_shell(port, command):
    """A single shell command without an SDK or a shared adb server."""
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        def send(tag, a, b, data):
            header = struct.pack("<4s5I", tag, a, b, len(data), sum(data), int.from_bytes(tag, "little") ^ 0xffffffff)
            sock.sendall(header + data)
        send(b"CNXN", 0x01000001, 65536, b"host::\0")
        send(b"OPEN", 1, 0, f"shell:{command}\0".encode())
        result = b""
        while True:
            tag, remote, _, size, _, _ = struct.unpack("<4s5I", f.read(24))
            data = f.read(size)
            if tag == b"CLSE":
                return result.decode().strip()
            if tag == b"WRTE":
                result += data
                send(b"OKAY", 1, remote, b"")


def instrumentation(tmp):
    test = FIXTURE.with_name("process-fixture-test.apk")
    launch = [*CMD, "--processes", "declared", "--instrument", test, "--timeout", "60"]
    offline = [*launch, "--no-network"]
    listing = subprocess.run([*offline, "-e", "log", "true", FIXTURE], capture_output=True, text=True, timeout=70)
    report("discovery lists the tests without starting a child",
           listing.returncode == 0 and listing.stdout.count("INSTRUMENTATION_STATUS_CODE: 1") == 3
           and not STARTED.search(listing.stderr), listing.stderr[-500:])
    run = subprocess.run([*offline, FIXTURE], capture_output=True, text=True, timeout=70)
    pids = {int(pid) for _, pid in STARTED.findall(run.stderr)}
    report("isolated guests: two use a remote provider and bound service, one has a command too long for its remote activity",
           run.returncode == 0 and "OK (3 tests)" in run.stdout and len(pids) == 4 and not any(map(alive, pids)),
           (run.stderr + run.stdout)[-1500:])

    # The worker can stay up for hours. Check its children before closing its input or exiting the JVM.
    log = tmp / "worker.log"
    with log.open("wb") as out, subprocess.Popen([*offline, "--test-worker", FIXTURE], stdin=subprocess.PIPE,
                                                 stdout=out, stderr=subprocess.STDOUT) as worker:
        for number in (1, 2):
            worker.stdin.write(f"UNIT check {number} 0\n".encode())
            worker.stdin.flush()
            marker = f"APKSIM_UNIT: check {number} "
            until(lambda: marker in log.read_text() or worker.poll() is not None, 65)
            output = log.read_text()
            report(f"worker unit {number} ends with no child alive",
                   marker in output and output.count("INSTRUMENTATION_STATUS_CODE: 0") == 3 * number
                   and len(STARTED.findall(output)) == 4 * number and not children(worker.pid), output[-1200:])
            if marker not in output:
                break
        worker.stdin.close()
        report("multi-process worker exits cleanly", worker.wait(15) == 0, log.read_text()[-500:])

    har = tmp / "instrument.har"
    har.write_text('{"log":{"entries":[]}}')
    for options in (["--coverage", tmp / "coverage"], ["--network", "replay", har]):
        refused = subprocess.run([*launch, "--no-network", *options, FIXTURE], capture_output=True, text=True, timeout=30)
        report("refuse incomplete multi-process test results with " + options[0],
               refused.returncode == 2 and "multi-process instrumentation" in refused.stderr
               and not STARTED.search(refused.stderr), refused.stderr[-500:])


def no_activity(tmp):
    for args in (["--activity", ".Deep"], ["--ez", "key", "true"], ["--shot", tmp / "no.png"],
                 ["--exit-after-first-frame"], ["--instrument", FIXTURE]):
        run = subprocess.run([*CMD, "--no-activity", *args, FIXTURE], capture_output=True, timeout=30)
        report(f"--no-activity rejects {args[0]}", run.returncode == 2 and b"--no-activity" in run.stderr, run.stderr[-500:])
    app = App(tmp, "--no-activity", "--processes", "declared", "--control", "auto", "--adb", "auto", "--no-network")
    ready = app.says("adb device on localhost:")
    report("adb and control start without an activity", ready and bool(app.others()), app.log()[-1000:])
    if not ready:
        app.end()
        return
    port = int(re.search(r"adb device on localhost:(\d+)", app.log())[1])
    for command, expected in (("activity", "none"), ("back", "error: no activity"), ("key BACK", "error: no activity"),
                              ("tap 5 5", "error: no activity"), ("ping", "pong")):
        got = adb_shell(port, "apksim " + command)
        report("adb without an activity: " + command, got == expected, got)
    for command in "pick /etc/hosts", "pick /sdcard/../../etc/hosts":
        got = adb_shell(port, "apksim " + command)
        report("adb gives the app no file of the Mac: " + command, "only /sdcard paths" in got, got)
    port = int(re.search(r"control port (\d+)", app.log())[1])
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        for command, expected in (("back", "error: no activity"), ("ping", "pong")):
            sock.sendall((command + "\n").encode())
            got = f.readline().decode().strip()
            report("control without an activity: " + command, got == expected, got)
    app.quit()
    report("no child left after quitting without an activity", until(lambda: not any(map(alive, app.others())), 10))


def remote_launcher(tmp):
    app = App(tmp, "--launcher", "--processes", "declared", "--control", "auto",
              "--activity", ".WebActivity", "--no-network")
    if not app.says("first-frame"):
        report("remote launcher startup", False, app.log()[-1200:])
        app.end()
        return
    port = int(re.search(r"control port (\d+)", app.log())[1])
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        def ask(command):
            sock.sendall((command + "\n").encode())
            return f.readline().decode().strip()

        for command, expected in (("nodes", "EditText"), ("key HOME", "ok"), ("launcher", "home"),
                                  ("nodes", "clickable"), ("resume", "ok"), ("nodes", "EditText"),
                                  ("back", "ok"), ("launcher", "home"), ("nodes", "clickable")):
            got = ask(command)
            if command == "launcher" and expected not in got:
                # Back is answered before the activity's process tells the hub that it ended (ArtProcesses.event).
                until(lambda: expected in ask(command), 10)
                got = ask(command)
            report("remote launcher " + command, expected in got and
                   (expected != "clickable" or "EditText" not in got), got)
    app.quit()


def remote_activity(tmp):
    from png_pixels import read_png
    crash = subprocess.run([*CMD, "--processes", "declared", "--activity", ".CrashActivity",
                            "--exit-after-first-frame", FIXTURE], capture_output=True, text=True, timeout=45)
    report("crash of the only activity names the remote process", crash.returncode == 10 and
           "dev.apksim.processes:web crashed" in crash.stderr, crash.stderr[-1000:])
    shot = tmp / "remote.png"
    app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".WebActivity",
              "--no-network", "--shot", shot)
    ready = app.says("first-frame")
    report("declared activity created in :web", ready and "WebActivity created in dev.apksim.processes:web" in app.log(),
           app.log()[-1200:])
    if not ready:
        app.end()
        return
    report("first frame includes child pixels", read_png(shot)[2](400, 900)[:3] == (51, 102, 204))
    port = int(re.search(r"control port (\d+)", app.log())[1])
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        for command, expected in (("nodes", "EditText"), ("tap 300 900", "ok"), ("type hello", "ok"),
                                  ("clipboard set here", "ok"), ("paste", "pasted 4 characters"),
                                  ("type large", "ok"), ("nodes", "x" * (6 << 20)),  # what a frame holds comes over
                                  ("type long", "ok"), ("nodes", "is too long: "),  # and more does not end the activity
                                  ("clear-text", "ok"), ("type copy", "ok"), ("clipboard", "from :web"), ("memory low", "ok"),
                                  ("clear-text", "ok"), ("type much", "ok"), ("clipboard", "from :web"),
                                  ("bars nav off", "nav off"), ("bars", "nav off"), ("rotate right", "ok"),
                                  ("display", "width=1782 height=822"), ("rotate left", "ok"),
                                  ("device galaxy-z-flip7", "ok"), ("fold closed", "ok"),
                                  ("display", "width=947 height=1047"), ("permission grant CAMERA", "ok"),
                                  ("permission", "CAMERA"), ("home", "ok"), ("resume", "ok"), ("back", "ok")):
            sock.sendall((command + "\n").encode())
            got = f.readline().decode().strip()
            report("remote activity " + command, expected in got, got[:500])
    report("remote activity handles input", "WebActivity touch ACTION_UP 1 at 300,900" in app.log()
           and "WebActivity text hello" in app.log(), app.log()[-1200:])
    report("the app's processes have one clipboard", "WebActivity starts with nothing copied" in app.log()
           and "WebActivity hears of copied here" in app.log() and "WebActivity text hellohere" in app.log(), app.log()[-2000:])
    report("Back ends the last remote activity and its children", until(lambda: app.process.poll() is not None, 10)
           and app.process.returncode == 0 and until(lambda: not any(map(alive, app.others())), 10), app.log()[-1200:])
    app.end()


def permission_policy(tmp):
    """`permission policy` is kept by the default process, whichever one's activity is in front, and the others follow."""
    app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".WebActivity", "--no-network", "--permissions", "deny")
    if not app.says("first-frame"):
        report("permission policy startup", False, app.log()[-1200:])
        app.end()
        return
    port = int(re.search(r"control port (\d+)", app.log())[1])
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        def ask(command):
            sock.sendall((command + "\n").encode())
            return f.readline().decode().strip()

        def answered(what, result, times):
            line = f"WebActivity asked 7 android.permission.CAMERA {result} {result}"
            report(what, until(lambda: app.log().count(line) == times, 10), app.log()[-1200:])

        report("the policy of a launch", ask("permission policy") == "deny")
        ask("tap-text Camera")
        answered("is that of a process that it starts", -1, 1)
        report("and can be changed", ask("permission policy ask") == "ask")
        ask("tap-text Camera")
        report("a run without a window only waits", until(lambda: "waiting: CAMERA" in ask("permission"), 10) and "Allow" not in ask("nodes"), ask("nodes")[:300])
        report("`screen` needs no window", ask("permission policy screen") == "screen")
        report("and the waiting request has a dialog", until(lambda: "Allow" in ask("nodes"), 10), ask("nodes")[:300])
        report("which `ask` takes away", ask("permission policy ask") == "ask" and until(lambda: "Allow" not in ask("nodes"), 10), ask("nodes")[:300])
        ask("permission policy grant")
        answered("a policy that grants answers it", 0, 1)
        ask("tap-text Elsewhere")  # an activity of the default process
        report("and the default process holds it too", until(lambda: "AnswerActivity" in ask("activity"), 10)
               and until(lambda: ask("permission") == "waiting: none; granted: CAMERA", 5), ask("permission"))
    app.quit()


def going_up(tmp):
    """navigateUpTo of an activity in :web finds its parent in the default process, and the other way round."""
    # WebActivity finishes on the result and intent. Keep the hub alive until it has forwarded both
    # lines from :web, even if the output reader is still catching up when the last activity ends.
    app = App(tmp, "--launcher", "--processes", "declared", "--control", "auto", "--activity", ".WebActivity", "--no-network")
    if not app.says("first-frame"):
        report("an activity in :web to go up from", False, app.log()[-1200:])
        app.end()
        return
    port = re.search(r"control port (\d+)", app.log())[1]

    def send(*commands):
        return subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, *commands], capture_output=True, text=True).stdout

    def stack(*names):
        return lambda: [n.split("=")[0].rsplit(".", 1)[-1] for n in send("stack").split("-> ", 1)[-1].strip().split("; ")] == list(names)

    send("type stairs")
    report("one of the default process, a dialog of it and another in :web over the one there",
           until(stack("WebActivity", "HereDialog", "AnswerActivity", "WebActivity"), 20), send("stack"))
    send("wait 1000", "type upwards")
    report("navigateUpTo there ends those down to the parent in the default process", until(stack("AnswerActivity", "WebActivity"), 20)
           and app.says("WEB up true", 10), send("stack") + app.log()[-1200:])
    send("back")
    until(stack("WebActivity"), 20)
    send("wait 1000", "tap 400 1700", "type climb")
    report("one of the default process goes up to one in :web, which gets the intent", app.says("WebActivity new intent from above", 20)
           and app.log().count("WEB up true") == 2, app.log()[-1200:])
    log = app.log()
    report("and hears the cancelled result for the request 0 before the intent, as in one process",
           0 < log.find("WebActivity result 0 0") < log.find("WebActivity new intent from above"), log[-1200:])
    if app.process.poll() is None:
        app.quit()

    app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".WebActivity", "--no-network")
    app.says("first-frame")
    port = re.search(r"control port (\d+)", app.log())[1]
    send("tap 300 900", "type nowhere")
    report("without the parent navigateUpTo ends only the caller", app.says("WEB up false", 20)
           and until(lambda: app.process.poll() is not None, 10) and app.process.returncode == 0, app.log()[-1200:])
    app.end()


def remote_intent(tmp):
    """One in another process that starts itself 1.5 s after the phone is locked, or after Home, has the intent once: stopped, or as it comes back."""
    for command, expected in (("lock", ["new intent"]), ("home", ["restarts", "new intent", "resumed"])):
        app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".WebActivity")
        if not app.says("first-frame"):
            report("an intent after " + command, False, app.log()[-1200:])
            app.end()
            continue
        port = re.search(r"control port (\d+)", app.log())[1]
        subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, "tap 300 900", "type later", command], capture_output=True, timeout=60)
        # A second after the intent it finishes.
        until(lambda: "WebActivity destroyed" in app.log(), 20)
        had = re.findall(r"WebActivity (restarts|new intent|resumed)", app.log().partition("WebActivity stopped")[2])
        report("an intent after " + command, had == expected, f"{had}, not {expected}")
        app.end()


def watchdog(tmp):
    """A healthy child can start more slowly than the hub's ANR timeout. A stuck child still times out."""
    from art_jdk import tool
    sdk = Path(os.environ.get("ANDROID_HOME", Path.home() / "Library/Android/sdk"))
    android = sdk / "platforms/android-36/android.jar"
    tools = sdk / "build-tools/36.0.0"
    source = tmp / "SlowApp.java"
    source.write_text("""package dev.apksim.slow;
import android.app.*;
import android.os.*;
import android.content.*;
import android.view.*;
public class SlowApp extends Application {
  public void onCreate() {
    super.onCreate();
    if (getProcessName().endsWith(":child")) SystemClock.sleep(2600);
  }
  public static class Hub extends Activity {
    public boolean dispatchTouchEvent(MotionEvent event) {
      if (event.getAction() == 1) startActivity(new Intent(this, Child.class));
      return true;
    }
  }
  public static class Child extends Activity {
    public boolean dispatchTouchEvent(MotionEvent event) {
      if (event.getAction() == 1) SystemClock.sleep(5500);
      return true;
    }
  }
}
""")
    manifest = tmp / "AndroidManifest.xml"
    manifest.write_text('''<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="dev.apksim.slow">
 <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35" />
 <application android:name=".SlowApp" android:theme="@android:style/Theme.Material.Light.NoActionBar">
  <activity android:name=".SlowApp$Hub" android:exported="true" />
  <activity android:name=".SlowApp$Child" android:process=":child" android:exported="true" />
 </application>
</manifest>
''')
    apk = tmp / "watchdog.apk"
    subprocess.run([tool("javac"), "--release", "11", "-cp", android, "-d", tmp, source], check=True)
    subprocess.run([tool("java"), "-cp", tools / "lib/d8.jar", "com.android.tools.r8.D8", "--release",
                    "--min-api", "26", "--lib", android, "--output", tmp, *tmp.rglob("*.class")], check=True)
    subprocess.run([tools / "aapt2", "link", "-o", apk, "-I", android, "--manifest", manifest], check=True)
    import zipfile
    with zipfile.ZipFile(apk, "a") as out:
        out.write(tmp / "classes.dex", "classes.dex")

    app = App(tmp, "--processes", "declared", "--activity", ".SlowApp$Hub", "--control", "auto",
              "--anr-timeout", "2", apk=apk)
    assert app.says("first-frame"), app.log()[-1000:]
    port = int(re.search(r"control port (\d+)", app.log())[1])
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=45) as sock, sock.makefile("rb") as f:
            def command(line):
                sock.sendall((line + "\n").encode())
                return f.readline().decode().strip()

            start = time.monotonic()
            command("tap 400 900")
            report("hub survives child startup beyond two seconds",
                   "Child" in command("activity") and time.monotonic() - start > 2, app.log()[:1200])
            command("tap 400 900")
            report("child watchdog catches stalled input", app.says("[:child] [apksim] exit 11", 12), app.log()[:1200])
            report("hub resumes after child ANR", until(lambda: "Hub" in command("activity"), 10), app.log()[:1200])
    finally:
        if app.process.poll() is None:
            app.quit()


def remote_dialog(tmp):
    from png_pixels import read_png
    # HereDialog launches two child activities. Back reveals the non-modal one over the parent.
    app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".HereDialog", "--es", "two", "dialogs turned")
    if not app.says("first-frame"):
        report("child dialogs started", False, app.log()[-1200:])
        return
    port = int(re.search(r"control port (\d+)", app.log())[1])
    with tempfile.TemporaryDirectory(dir="/tmp") as folder:
        shot = Path(folder) / "overlay.png"
        with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
            for command, expected in (("settle", "settled"), ("back", "ok"), ("settle 10000 200 1000 tree", "settled"),
                                      ("stack", "WebDialog=resumed; dev.apksim.processes.HereDialog=paused"),
                                      ("tap 20 30", "ok"), ("wheel 20 30 2", "ok"), ("tap 400 700", "ok"),
                                      ("permission grant CAMERA", "ok"), (f"shot {shot}", "ok"),
                                      ("back", "ok"), ("settle", "settled"), ("permission", "CAMERA")):
                sock.sendall((command + "\n").encode())
                answer = f.readline().decode().strip()
                report("overlay " + command.split()[0], expected in answer, answer)
        if shot.exists():
            pixel = read_png(shot)[2]
            report("child dialog over dimmed parent", pixel(400, 700)[:3] == (51, 102, 204)
                   and pixel(10, 10)[:3] == (41, 41, 41))
    log = app.log()
    report("one outside event and both gesture owners", log.count("WebDialog touch ACTION_OUTSIDE") == 1
           and "HereDialog touch ACTION_UP" in log and "HereDialog wheel 2.0" in log
           and "WebDialog touch ACTION_UP 1 at 400,700" in log, log[-1400:])
    app.quit()


def covered_activity(tmp):
    """One of another process that shows through a dialog is started again after Home, and over the lock screen."""
    app = App(tmp, "--processes", "declared", "--control", "auto", "--activity", ".HereDialog", "--es", "two", "dialogs locked")
    if not app.says("first-frame"):
        report("child activities started", False, app.log()[-1200:])
        return
    port = int(re.search(r"control port (\d+)", app.log())[1])
    both = "WebDialog=resumed; dev.apksim.processes.LockedActivity=paused"
    with socket.create_connection(("127.0.0.1", port), timeout=30) as sock, sock.makefile("rb") as f:
        for command, expected in (("settle", "settled"), ("stack", both), ("home", "ok"), ("stack", "LockedActivity=stopped"), ("resume", "ok"), ("stack", both),
                                  ("lock", "ok"), ("settle", "settled"), ("sysbars", "hidden=none"), ("stack", both)):
            sock.sendall((command + "\n").encode())
            answer = f.readline().decode().strip()
            report("covered " + command.split()[0], expected in answer, answer)
    app.quit()


def screens(tmp):
    for screen, launches in ("Deep", 2), ("DeepBinder", 1), ("DeepWork", 1), ("DeepNotifications", 1):
        for launch in range(launches):
            permissions = ["--permissions", "grant"] if screen in ("DeepWork", "DeepNotifications") else []
            app = App(tmp, "--processes", "declared", "--control", "auto", "--data-slots", SLOT, *permissions,
                      *(["--fresh"] if launch == 0 else []), "--activity", "." + screen)
            if screen == "DeepWork":
                for marker, command in (("network job ready for disconnect", "network offline"),
                                        ("the service requested a retry when disconnected", "network online")):
                    ready = "Processes: PASS " + marker
                    until(lambda: ready in app.log() or "Processes: DONE" in app.log() or app.process.poll() is not None, 120)
                    if ready not in app.log():
                        break
                    port = re.search(r"control port (\d+)", app.log()).group(1)
                    subprocess.run([sys.executable, ROOT / "scripts/drive.py", port, command], check=True)
            app.says("Processes: DONE", 200)
            log = app.log()
            done = re.search(r"Processes: DONE (\d+)/(\d+)", log)
            bad = re.findall(r"Processes: (FAIL.*)", log)
            report(f"{screen}, launch {launch + 1}: {done.group(0)[11:] if done else 'not done'}",
                   done and done.group(1) == done.group(2) and int(done.group(1)) > 0, bad or log[-3000:])
            if launch:
                report("rows both processes wrote are kept for the next launch", "KEPT here there" in log, re.findall("KEPT.*", log))
            app.quit()
            app.end()


def ends(tmp):
    """However the app's default process ends, its others do."""
    # Observe only this launch's private directory, even if several suites are running.
    env = {"JAVA_TOOL_OPTIONS": "-Xlog:arguments"} if sys.platform == "darwin" else {}

    def binder_closed(app, name):
        if sys.platform == "darwin":
            directory = re.search(r"-Dapksim\.art\.binderDir=(\S+)", app.log())
            report(f"Binder directory removed after {name}", directory and not os.path.lexists(directory[1]),
                   directory[1] if directory else "no Binder directory")

    if sys.platform == "darwin":
        app = App(tmp, "--processes", "declared", "--no-network", "--no-activity", "--activity", ".Deep", env=env)
        report("offline launch rejects incompatible options",
               app.process.wait(30) == 2 and "--no-activity cannot" in app.log(), app.log()[-500:])
        binder_closed(app, "rejected options")

    def check(name, end, *options):
        app = App(tmp, "--processes", "declared", "--no-network", *options, "--activity", ".Deep", env=env)
        app.says("PASS and the process goes on")
        others = app.others()
        end(app)
        app.process.wait(60)
        ok = until(lambda: not any(map(alive, others)), 10)
        report(f"no process is left after {name}", others and ok, f"{others}, {app.log()[-1500:]}")
        binder_closed(app, name)

    check("quit", App.quit, "--control", "auto")
    check("SIGTERM", lambda app: app.process.terminate())
    check("kill -9 of the default process", lambda app: app.process.kill())
    check("the app's crash", lambda app: None, "--ez", "crash", "true")
    check("--timeout", lambda app: None, "--timeout", "8")
    # While the other JVM starts, before it has connected: at different points of that.
    for delay in 0, 0.03, 0.08:
        app = App(tmp, "--processes", "declared", "--no-network", "--activity", ".Deep", env=env)
        started = until(lambda: children(app.jvm()), 40)
        time.sleep(delay)
        pids = children(app.jvm())
        app.process.kill()
        app.process.wait()
        report(f"nor after kill -9 {int(delay * 1000)} ms into another's start", started and pids and until(lambda: not any(map(alive, pids)), 15), pids)
        binder_closed(app, f"kill -9 at {int(delay * 1000)} ms")
    secrets = list(tmp.glob("apksim-art-proc-*"))
    report("no launch files left after killing the parent", not secrets, secrets)


def offline(tmp):
    har = tmp / "empty.har"
    har.write_text('{"log":{"entries":[]}}')
    for options in (["--no-network"], ["--network", "replay", har]):
        app = App(tmp, "--processes", "declared", *options, "--activity", ".DeepBinder")
        app.says("Processes: DONE", 120)
        done = re.search(r"Processes: DONE (\d+)/(\d+)", app.log())
        report(f"{options[0]}: nested Binder calls and pipes", done and done[1] == done[2] and int(done[1]), app.log()[-1500:])
        if sys.platform == "darwin" and shutil.which("lsof"):
            ports = [port for pid in [app.jvm(), *app.others()] if alive(pid) for port in listening(pid)]
            report("no TCP listeners for offline Binder", not ports, ports)
        app.end()


def endpoint(tmp):
    if not shutil.which("lsof"):
        print("NOT RUN the endpoint's checks: no lsof")
        return
    # Exercise the ordinary TCP endpoint too. The offline Mac sandbox uses no TCP endpoint.
    app = App(tmp, "--processes", "declared", "--activity", ".DeepBinder")
    app.says("Processes: DONE", 200)
    ports = listening(app.jvm())
    for pid in app.others():
        if alive(pid):
            ports += listening(pid)
    report("the endpoints listen on the loopback address only",
           len(ports) >= 2 and all(address in ("127.0.0.1", "[::1]", "[::ffff:127.0.0.1]") for address, _ in ports), ports)
    refused = True
    for _, port in ports:
        for sent in b"", bytes(8) + b"\0\0\0\1" * 16, b"GET / HTTP/1.1\r\nHost: localhost\r\n\r\n" * 4:
            with socket.create_connection(("127.0.0.1", int(port)), timeout=15) as s:
                s.sendall(sent)
                if not sent:
                    s.shutdown(socket.SHUT_WR)
                try:
                    refused &= s.recv(64) == b""
                except ConnectionError:
                    pass
                except socket.timeout:
                    refused = False
    report("and close on whoever does not send the key first", refused)
    files = list(tmp.glob("apksim-art-proc-*"))
    report("no start file of a running process is still there", not files, files)
    app.end()


def costs_nothing(tmp):
    """An app that declares no other process, and one that does when nobody asked for them."""
    for name, apk, options in ("an app without android:process", PLAIN, ["--processes", "declared"]), ("a launch without the option", FIXTURE, []):
        app = App(tmp, "--no-network", *options, apk=apk, env={"JAVA_TOOL_OPTIONS": "-Xlog:class+load"})
        report(f"{name} starts", app.says("first-frame"), app.log()[-1500:])
        time.sleep(1)
        classes = re.findall(r"dev\.apksim\.(?:art\.)?(?:BinderLink|ArtBinders|ArtProcesses|ProcessFiles)\S*", app.log())
        report(f"{name} loads no class for them", "[class,load]" in app.log() and not classes, sorted(set(classes)))
        # The sandbox denies attaching a debugger and writing a log outside the scratch folder.
        app.process.send_signal(signal.SIGQUIT)
        app.says("JNI global refs", 8)
        jstack = app.log()
        threads = re.findall(r'^"([^"]+)"', jstack, re.M)
        report("has no thread", len(threads) > 5 and not [t for t in threads if re.match("apksim-(binder|to-|process|calls)", t)], threads)
        report("and no port", not shutil.which("lsof") or not listening(app.jvm()), listening(app.jvm()))
        report("nor another process", not children(app.jvm()), children(app.jvm()))
        app.end()


if __name__ == "__main__":
    os.environ["APKSIM_NO_PIN"] = "1"
    (ROOT / "work/tmp").mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT / "work/tmp", prefix="art-processes-") as folder, ExitStack() as cleanup:
        tmp = Path(folder)
        if sys.argv[1:] == ["watchdog"]:
            watchdog(tmp)
            sys.exit(bool(failures))
        if sys.argv[1:] != ["quick"]:
            launcher = tmp / "art"
            launcher.write_text(f'#!/bin/bash\nexec "{ROOT}/apksim" --engine art "$@"\n')
            launcher.chmod(0o755)
            same = subprocess.run([ROOT / "scripts/app-processes-check.sh"], env=dict(os.environ, APKSIM=str(launcher), ART_ENGINE="1"))
            report("app-processes-check.sh", same.returncode == 0, "see above")
        instrumentation(tmp)
        no_activity(tmp)
        remote_activity(tmp)
        permission_policy(tmp)
        going_up(tmp)
        remote_intent(tmp)
        remote_launcher(tmp)
        remote_dialog(tmp)
        covered_activity(tmp)
        screens(tmp)
        ends(tmp)
        offline(tmp)
        endpoint(tmp)
        costs_nothing(tmp)
    print("art-processes-check: " + ("FAILED" if failures else "ALL PASSED"))
    sys.exit(failures != 0)
