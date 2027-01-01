#!/usr/bin/env python3
"""Checks `apksim avd` (issue 878, docs/internals/adb.md "Android Studio's Device Manager"): an AVD that Android
Studio's Device Manager lists, whose Start runs apksim and whose Stop ends it. Everything runs in a scratch folder:
a scratch HOME, ANDROID_USER_HOME and ANDROID_AVD_HOME, an SDK made of clones (/bin/cp -c) of the real one's emulator/ and
platform-tools/, and a private adb server on port 15037. The real SDK, ~/.android and Android Studio are only read,
and the check fails if anything in the SDK or ~/.android/avd changed.

  scripts/avd-check.py APK        (Mac, by hand: needs an Android SDK with emulator/ and platform-tools/)

1. `avd install`: its files, byte for byte; a second, non-apksim AVD beside it; the refusals (a name taken by
   another AVD, two APKs).
2. With Android Studio installed ($STUDIO, or /Applications or ~/Applications/Android Studio*.app), Studio's own
   classes (scripts/avd-studio-probe.java on its runtime and jars): sdklib's AvdManager lists the AVD with status OK,
   API 37 and the shim as its emulatorBinary, without rewriting config.ini; EmulatorCommandBuilder builds Start's
   command lines (in the Running Devices tool window, quick boot, cold boot, a snapshot), each naming the shim.
3. Each of those command lines, run as Studio runs it (its environment) plus -no-window: emulator-N is listed, `adb
   emu avd name` is the AVD's, adblib's console (authenticated with the token, as the Device Manager's claim) gives
   back an `avd path` equal to the AVD's data folder, dev.bootcomplete is 1, the lock file holds the pid Studio
   started and AvdManager.getPid reads it, no FATAL line. Stopped in turn by `adb emu kill` (exit 0 and its exit
   line) and by ProcessHandle.destroy (Studio's fallback): the process ends, emulator-N goes, the ports close.
4. A second AVD answers its own name; an APK gone and a launcher gone give FATAL lines; `kill -9` leaves a stale
   lock that the next start overwrites; `avd status` names what is broken and `install` repairs it; Wipe Data as
   Studio's AvdManagerConnection.wipeUserData does it (sdklib's isFoundationalAvdFile) keeps environments/ and the
   AVD OK, and the next start writes apksim-app-data back.
5. `avd uninstall`: refused while running and for the other AVD; afterwards only the other AVD is left, unchanged.

Without Studio, steps 2 and 3 use the command lines Studio's code builds (as of Android Studio 2026.2.2), written out
here. Exits non-zero with the reason on the first failure.
"""
import glob
import hashlib
import json
import os
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LAUNCHER = os.path.join(ROOT, "apksim")
ADB_PORT = "15037"
REAL_HOME = os.path.expanduser("~")


def fail(why):
    print("FAILED: " + why)
    cleanup()
    sys.exit(1)


def ok(what):
    print("ok: " + what)


def sha(path):
    with open(path, "rb") as f:
        return hashlib.sha256(f.read()).hexdigest()


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


if len(sys.argv) != 2 or not os.path.isfile(sys.argv[1]):
    print(__doc__)
    sys.exit(2)
if sys.platform != "darwin":
    print("avd-check: Mac only")
    sys.exit(2)

REAL_SDK = os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT") or os.path.join(REAL_HOME, "Library/Android/sdk")
for sub in ("emulator/package.xml", "platform-tools/adb"):
    if not os.path.exists(os.path.join(REAL_SDK, sub)):
        print("avd-check: no %s in %s (ANDROID_HOME)" % (sub, REAL_SDK))
        sys.exit(2)
REAL_EMULATOR_SHA = sha(os.path.join(REAL_SDK, "emulator/emulator"))
REAL_AVD = os.path.join(REAL_HOME, ".android/avd")


def listing(d):
    out = []
    for dirpath, dirs, files in os.walk(d):
        for f in sorted(dirs + files):
            p = os.path.join(dirpath, f)
            st = os.lstat(p)
            out.append((p, st.st_size, st.st_mtime_ns))
    return sorted(out)


REAL_AVD_BEFORE = listing(REAL_AVD) if os.path.isdir(REAL_AVD) else None

T = os.path.realpath(tempfile.mkdtemp(prefix="avd-check-"))
MARKER = os.path.join(T, "marker")
open(MARKER, "w").close()
time.sleep(1.1)  # mtimes after the marker's are changes
HOME = os.path.join(T, "home")
USER_HOME = os.path.join(HOME, ".android")
AVD_HOME = os.path.join(USER_HOME, "avd")
SDK = os.path.join(T, "sdk")
os.makedirs(AVD_HOME)
os.makedirs(SDK)
for sub in ("emulator", "platform-tools"):
    subprocess.run(["/bin/cp", "-Rc", os.path.join(REAL_SDK, sub), os.path.join(SDK, sub)], check=True)
ADB = os.path.join(SDK, "platform-tools/adb")
# The token Studio's claim authenticates with (the emulator writes one at its first start).
with open(os.path.join(HOME, ".emulator_console_auth_token"), "w") as f:
    f.write("avdchecktoken")
APK = os.path.join(T, "app.apk")
shutil.copyfile(sys.argv[1], APK)
ENV = dict(os.environ, HOME=HOME, ANDROID_USER_HOME=USER_HOME, ANDROID_AVD_HOME=AVD_HOME, ANDROID_HOME=SDK,
           ANDROID_ADB_SERVER_PORT=ADB_PORT,
           # State of its own: Wipe Data below erases the app's data, which must not be the developer's (nor their standbys).
           APKSIM_HOME=os.path.join(T, "state"))
ENV.pop("ANDROID_SDK_ROOT", None)
ENV.pop("APKSIM_LAUNCHER_PATH", None)
RUNNING = []


def cleanup():
    for p in RUNNING:
        if p.poll() is None:
            p.kill()
    subprocess.run([ADB, "kill-server"], env=ENV, capture_output=True, timeout=30)
    subprocess.run([LAUNCHER, "--stop-standbys"], env=ENV, capture_output=True, timeout=60)


def run(*args, env=None):
    r = subprocess.run(list(args), capture_output=True, text=True, timeout=120, env=env or ENV)
    return r.returncode, r.stdout, r.stderr


def adb(*args):
    r = subprocess.run([ADB, *args], capture_output=True, text=True, timeout=60, env=ENV)
    return (r.stdout + r.stderr).replace("\r\n", "\n").strip()


def avd(*args):
    return run(LAUNCHER, "avd", *args)


# --- Studio --------------------------------------------------------------------------------------------------------
STUDIO = os.environ.get("STUDIO")
if not STUDIO:
    found = sorted(glob.glob("/Applications/Android Studio*.app") + glob.glob(os.path.join(REAL_HOME, "Applications/Android Studio*.app")))
    STUDIO = found[-1] if found else None
STUDIO_JAVA = STUDIO and os.path.join(STUDIO, "Contents/jbr/Contents/Home/bin/java")
if STUDIO and not os.path.exists(STUDIO_JAVA):
    STUDIO = None
if STUDIO:
    with open(os.path.join(STUDIO, "Contents/Resources/product-info.json")) as f:
        STUDIO_VERSION = json.load(f).get("dataDirectoryName", "?")
    print("Android Studio: %s (%s)" % (STUDIO, STUDIO_VERSION))
else:
    print("no Android Studio found ($STUDIO): its classes are not asked; Start's command lines are the ones written here")
PROBE_DIR = os.path.join(T, "probe")


def probe(*args):
    """scripts/avd-studio-probe.java on Studio's runtime, compiled once."""
    if not os.path.isdir(PROBE_DIR):
        cp = os.path.join(STUDIO, "Contents/lib/*") + ":" + os.path.join(STUDIO, "Contents/plugins/android/lib/*")
        javac = os.path.join(os.path.dirname(STUDIO_JAVA), "javac")
        r = subprocess.run([javac, "-nowarn", "-d", PROBE_DIR, "-cp", cp, os.path.join(ROOT, "scripts/avd-studio-probe.java")],
                           capture_output=True, text=True)
        if r.returncode != 0:
            fail("the Studio probe does not compile against this Studio: " + r.stderr[-2000:])
    cp = PROBE_DIR + ":" + os.path.join(STUDIO, "Contents/lib/*") + ":" + os.path.join(STUDIO, "Contents/plugins/android/lib/*")
    r = subprocess.run([STUDIO_JAVA, "-Duser.home=" + HOME, "-cp", cp, "AvdStudioProbe", *args], capture_output=True,
                       text=True, timeout=120, env=ENV)
    if r.returncode != 0:
        fail("the Studio probe failed (%s): %s" % (" ".join(args[:1]), (r.stdout + r.stderr)[-3000:]))
    return json.loads(r.stdout.strip().splitlines()[-1])


# --- 1. install ----------------------------------------------------------------------------------------------------
code, out, err = avd("install", "--name", "apksim_test", "--device", "phone", APK)
if code != 0:
    fail("avd install: " + out + err)
DIR = os.path.join(AVD_HOME, "apksim_test.avd")
SUBDIR = os.path.join(DIR, "environments")
SHIM = os.path.join(SUBDIR, "apksim-emulator")
want = {
    os.path.join(AVD_HOME, "apksim_test.ini"):
        "avd.ini.encoding=UTF-8\npath=%s\npath.rel=avd/apksim_test.avd\ntarget=android-37\n" % DIR,
    os.path.join(DIR, "config.ini"):
        "# Written by apksim avd install. Android Studio starts apksim for this AVD (user-settings.ini).\n"
        "avd.ini.encoding=UTF-8\nAvdId=apksim_test\navd.ini.displayname=apksim phone\n"
        "image.sysdir.1=%s/apksim-image/\nabi.type=arm64-v8a\nhw.cpu.arch=arm64\nhw.lcd.width=822\nhw.lcd.height=1782\n"
        "hw.lcd.density=320\ntag.id=default\ntarget=android-37\nPlayStore.enabled=false\n" % SUBDIR,
    os.path.join(DIR, "user-settings.ini"): "emulatorBinary=%s\n" % SHIM,
    SHIM:
        "#!/bin/bash\n# Written by `apksim avd install`: Android Studio runs this in place of the emulator for this AVD.\n"
        "L='%s'\n[[ -x \"$L\" ]] || { echo \"FATAL | apksim is not at $L: run apksim avd install again\"; exit 1; }\n"
        "exec \"$L\" emulator \"$@\"\n" % LAUNCHER,
}
for path, text in want.items():
    if not os.path.exists(path) or read(path) != text:
        fail("%s is not as expected:\n%s\nwanted:\n%s" % (path, read(path) if os.path.exists(path) else "(missing)", text))
if not os.access(SHIM, os.X_OK) or not os.path.isdir(os.path.join(SUBDIR, "apksim-image")) \
        or not os.path.isfile(os.path.join(DIR, "apksim-app-data")):
    fail("the shim is not executable, or apksim-image/ or apksim-app-data is missing")
conf = read(os.path.join(SUBDIR, "apksim-avd.conf"))
for line in ("apksim.avd=1", "apk=" + APK, "device=phone", "launcher=" + LAUNCHER):
    if line not in conf.splitlines():
        fail("apksim-avd.conf lacks %r: %s" % (line, conf))
ok("avd install writes NAME.ini, config.ini, user-settings.ini, the shim and the marker")
# Another AVD, not apksim's (written as the emulator's tools would), which nothing may touch.
OTHER = os.path.join(AVD_HOME, "other.avd")
os.makedirs(OTHER)
with open(os.path.join(AVD_HOME, "other.ini"), "w") as f:
    f.write("avd.ini.encoding=UTF-8\npath=%s\npath.rel=avd/other.avd\ntarget=android-35\n" % OTHER)
with open(os.path.join(OTHER, "config.ini"), "w") as f:
    f.write("AvdId=other\nabi.type=arm64-v8a\ntarget=android-35\nimage.sysdir.1=system-images/android-35/google_apis/arm64-v8a/\n")
OTHER_SHAS = {p: sha(p) for p in (os.path.join(AVD_HOME, "other.ini"), os.path.join(OTHER, "config.ini"))}
code, out, err = avd("install", "--name", "other", APK)
if code == 0 or "not apksim's" not in err:
    fail("install over another AVD was not refused: " + out + err)
code, out, err = avd("install", APK, APK)
if code == 0 or "one APK" not in err:
    fail("install with two APKs was not refused: " + out + err)
code, out, err = avd("list")
if "apksim_test\tphone\t" + APK + "\tstopped" not in out or "other" in out:
    fail("avd list: " + out + err)
ok("install refuses another AVD's name and two APKs; list shows only apksim's")

# --- 2. Studio's sdklib --------------------------------------------------------------------------------------------
CONFIG_SHA = sha(os.path.join(DIR, "config.ini"))
if STUDIO:
    avds = {a["name"]: a for a in probe("list", AVD_HOME, SDK)["avds"]}
    a = avds.get("apksim_test")
    if not a or a["status"] != "OK" or a["error"] is not None or a["emulatorBinary"] != SHIM or a["api"] != 37:
        fail("Studio's AvdManager: " + json.dumps(a))
    if a["dataFolder"] != DIR:
        fail("Studio's data folder %s is not %s" % (a["dataFolder"], DIR))
    if sha(os.path.join(DIR, "config.ini")) != CONFIG_SHA:
        fail("listing the AVDs rewrote config.ini")
    ok("Studio's AvdManager lists apksim_test: status OK, API 37, emulatorBinary the shim, config.ini unchanged")
    cmds = probe("cmd", AVD_HOME, SDK, "apksim_test")
    for mode, c in cmds.items():
        if c["exe"] != SHIM:
            fail("Studio's %s command runs %s, not the shim" % (mode, c["exe"]))
    ok("Studio's EmulatorCommandBuilder runs the shim: " + "; ".join("%s: %s" % (m, " ".join(c["args"])) for m, c in cmds.items()))
else:
    base = {"ANDROID_AVD_HOME": AVD_HOME, "ANDROID_HOME": SDK, "RUNFILES_DIR": "", "BUILD_WORKING_DIRECTORY": "", "TEST_BINARY": ""}
    cmds = {
        "toolwindow": {"exe": SHIM, "args": ["-avd", "apksim_test", "-qt-hide-window", "-grpc-use-token", "-idle-grpc-timeout", "300"], "env": base},
        "quickboot": {"exe": SHIM, "args": ["-avd", "apksim_test"], "env": base},
        "coldboot": {"exe": SHIM, "args": ["-no-snapstorage", "-avd", "apksim_test"], "env": base},
        "snapshot": {"exe": SHIM, "args": ["-snapshot", "snap", "-no-snapshot-save", "-avd", "apksim_test"], "env": base},
    }


# --- 3. Start and Stop ---------------------------------------------------------------------------------------------
def port_open(port):
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            return True
    except OSError:
        return False


def start(c, name="apksim_test"):
    """Runs a Start command line as Studio does (plus -no-window); waits for the device to boot."""
    log = os.path.join(T, "%s-%d.log" % (name, len(RUNNING)))
    env = dict(ENV, **c["env"])
    with open(log, "w") as f:
        p = subprocess.Popen([c["exe"], *c["args"], "-no-window"], stdout=f, stderr=subprocess.STDOUT, env=env)
    RUNNING.append(p)
    serial = None
    deadline = time.time() + 120
    while time.time() < deadline:
        m = re.search(r"\(emulator-(\d+):", read(log))
        if m and serial is None:
            serial = "emulator-" + m.group(1)
        if serial and adb("-s", serial, "shell", "getprop", "dev.bootcomplete") == "1":
            break
        if p.poll() is not None:
            fail("the AVD's instance ended (%s): %s" % (p.returncode, read(log)[-2000:]))
        time.sleep(0.3)
    else:
        fail("no booted emulator-N: " + read(log)[-2000:])
    return p, log, serial, int(serial.split("-")[1])


def check_running(p, log, serial, console, name="apksim_test"):
    if serial + "\tdevice" not in adb("devices"):
        fail(serial + " is not in adb devices: " + adb("devices"))
    got = adb("-s", serial, "emu", "avd", "name")
    if got.splitlines()[:1] != [name]:
        fail("adb emu avd name: " + got)
    with open(os.path.join(AVD_HOME, name + ".avd/hardware-qemu.ini.lock")) as f:
        lock = f.read()
    if lock != str(p.pid):
        fail("the lock file holds %r, not the pid Studio started (%d)" % (lock, p.pid))
    if STUDIO:
        con = probe("console", str(console), AVD_HOME, SDK, name)
        if con["auth"] != "ok" or con["avdName"] != name or not con["pathEquals"]:
            fail("Studio's console claim: " + json.dumps(con))
        avds = {a["name"]: a for a in probe("list", AVD_HOME, SDK)["avds"]}
        if avds[name]["pid"] != p.pid:
            fail("Studio's AvdManager.getPid is %s, not %d" % (avds[name]["pid"], p.pid))
    if "FATAL" in read(log):
        fail("a FATAL line: " + read(log)[-2000:])
    kind = run("ps", "-o", "command=", "-p", str(p.pid))[1]
    return "warm (apksim-client)" if "apksim-client" in kind else "cold (JVM)"


def check_stopped(p, serial, console, how, want_exit=None):
    try:
        code = p.wait(timeout=30)
    except subprocess.TimeoutExpired:
        fail(how + " did not end the instance")
    if want_exit is not None and code != want_exit:
        fail("%s: exit %s, not %s" % (how, code, want_exit))
    deadline = time.time() + 15
    while time.time() < deadline and (serial in adb("devices") or port_open(console) or port_open(console + 1)):
        time.sleep(0.3)
    if serial in adb("devices") or port_open(console) or port_open(console + 1):
        fail("after %s, %s is still listed or its ports are open" % (how, serial))


code, out, err = run(ADB, "start-server")
for i, (mode, c) in enumerate(cmds.items()):
    p, log, serial, console = start(c)
    kind = check_running(p, log, serial, console)
    if i % 2 == 0:
        got = adb("-s", serial, "emu", "kill")
        if "OK: killing emulator, bye bye" not in got:
            fail("adb emu kill: " + got)
        check_stopped(p, serial, console, "adb emu kill", 0)
        if "[apksim] exit 0: adb emu kill" not in read(log):
            fail("no exit line after adb emu kill: " + read(log)[-1000:])
        how = "adb emu kill"
    else:
        if STUDIO:
            probe("destroy", str(p.pid))
        else:
            os.kill(p.pid, signal.SIGTERM)
        check_stopped(p, serial, console, "SIGTERM (ProcessHandle.destroy)")
        how = "ProcessHandle.destroy"
    ok("%s start (%s, %s): %s booted, avd name, avd path claim, lock pid; stopped by %s" % (mode, " ".join(c["args"]), kind, serial, how))

# --- 4. a second AVD, errors, a stale lock -------------------------------------------------------------------------
code, out, err = avd("install", "--name", "apksim_two", "--device", "tablet", APK)
if code != 0:
    fail("install apksim_two: " + out + err)
two = dict(cmds["quickboot"], exe=os.path.join(AVD_HOME, "apksim_two.avd/environments/apksim-emulator"), args=["-avd", "apksim_two"])
p, log, serial, console = start(two, "apksim_two")
kind = check_running(p, log, serial, console, "apksim_two")
code, out, err = avd("uninstall", "apksim_two")
if code == 0 or "running" not in err:
    fail("uninstall of a running AVD was not refused: " + out + err)
adb("-s", serial, "emu", "kill")
check_stopped(p, serial, console, "adb emu kill", 0)
ok("a second AVD (%s) answers its own name; uninstall refuses it while it runs" % kind)

code, out, err = run(SHIM, "-version")
if code != 0 or "apksim" not in out:
    fail("-version: " + out + err)
code, out, err = run(SHIM, "-list-avds")
if out.split() != ["apksim_test", "apksim_two"]:
    fail("-list-avds: " + out + err)
os.rename(APK, APK + ".gone")
code, out, err = run(SHIM, "-avd", "apksim_test", "-bogus-flag")
if code != 1 or "WARNING | apksim ignores -bogus-flag" not in out or not re.search(r"^FATAL \| the APK of apksim_test is gone", out, re.M):
    fail("a start with the APK gone: %s %s %s" % (code, out, err))
code, out, err = avd("status", "apksim_test")
if code == 0 or "the APK is gone" not in out:
    fail("avd status with the APK gone: " + out + err)
os.rename(APK + ".gone", APK)
shim = read(SHIM)
with open(SHIM, "w") as f:
    f.write(shim.replace(LAUNCHER, os.path.join(T, "no-such-apksim")))
code, out, err = run(SHIM, "-avd", "apksim_test")
if code != 1 or not out.startswith("FATAL | apksim is not at "):
    fail("a start with the launcher gone: %s %s %s" % (code, out, err))
os.remove(os.path.join(DIR, "user-settings.ini"))  # as Studio's Edit wizard might leave it
code, out, err = avd("status", "apksim_test")
if code == 0 or "emulatorBinary" not in out:
    fail("avd status with no emulatorBinary: " + out + err)
code, out, err = avd("install", "--name", "apksim_test", APK)
if code != 0 or read(SHIM) != shim or avd("status", "apksim_test")[0] != 0:
    fail("install did not repair the AVD: " + out + err + avd("status", "apksim_test")[1])
ok("-version, -list-avds; FATAL lines for an APK gone and a launcher gone; status names them; install repairs")

p, log, serial, console = start(cmds["quickboot"])
check_running(p, log, serial, console)
os.kill(p.pid, signal.SIGKILL)
p.wait()
deadline = time.time() + 30
while time.time() < deadline and (serial in adb("devices") or port_open(console)):
    time.sleep(0.3)  # a warm launch's instance ends once its client is gone
stale = read(os.path.join(DIR, "hardware-qemu.ini.lock"))
if stale != str(p.pid):
    fail("the lock after kill -9 is %r" % stale)
p, log, serial, console = start(cmds["quickboot"])
check_running(p, log, serial, console)  # the lock holds the new pid
adb("-s", serial, "emu", "kill")
check_stopped(p, serial, console, "adb emu kill", 0)
ok("after kill -9 the stale lock is overwritten by the next start")

# Wipe Data, as Studio's AvdManagerConnection.wipeUserData does it (Studio stops the AVD first): everything in the
# folder but sdklib's foundational names goes, apksim's environments/ stays, and the next start erases the app's data.
KEEP = {"config.ini", "sdcard.img", "user-settings.ini", "boot.prop", "environments", "environment.ini", "userdata.img"}
if STUDIO:
    gone = probe("wipe", AVD_HOME, SDK, "apksim_test")["deleted"]
else:
    gone = sorted(e for e in os.listdir(DIR) if e not in KEEP)
    for e in gone:
        p_ = os.path.join(DIR, e)
        shutil.rmtree(p_) if os.path.isdir(p_) and not os.path.islink(p_) else os.remove(p_)
if "apksim-app-data" not in gone or sorted(os.listdir(DIR)) != ["config.ini", "environments", "user-settings.ini"]:
    fail("Wipe Data deleted %s and left %s" % (gone, sorted(os.listdir(DIR))))
code, out, err = avd("status", "apksim_test")
if code != 0:
    fail("avd status after Wipe Data: " + out + err)
if STUDIO:
    a = {a["name"]: a for a in probe("list", AVD_HOME, SDK)["avds"]}["apksim_test"]
    if a["status"] != "OK" or a["emulatorBinary"] != SHIM:
        fail("Studio's AvdManager after Wipe Data: " + json.dumps(a))
# The app's data itself: a start that fails (no APK) before the runtime erases leaves the wipe to the next, which erases
# it, and the one after that does not again.
slots = glob.glob(os.path.join(ENV["APKSIM_HOME"], "cache/data/*/default"))
if len(slots) != 1:
    fail("the app's data slot: %s" % slots)
OLD, NEW = os.path.join(slots[0], "avd-check-old"), os.path.join(slots[0], "avd-check-new")
open(OLD, "w").close()
os.rename(APK, APK + ".gone")
code, out, err = run(*[SHIM, "-avd", "apksim_test"])
os.rename(APK + ".gone", APK)
if code == 0 or not os.path.exists(OLD):
    fail("a start with no APK after Wipe Data: exit %s, %s" % (code, out + err))
for conf in (True, False):  # a start the launcher refuses, after avd.sh took the wipe: then a good one
    avd("install", "--name", "apksim_test", *(["--config", "nosuch"] if conf else []), APK)
    if conf and run(SHIM, "-avd", "apksim_test")[0] == 0:
        fail("a start with a saved configuration that does not exist succeeded")
p, log, serial, console = start(cmds["quickboot"])
check_running(p, log, serial, console)
if os.path.exists(OLD):
    fail("the app's data from before Wipe Data is still there")
open(NEW, "w").close()
adb("-s", serial, "emu", "kill")
check_stopped(p, serial, console, "adb emu kill", 0)
p, log, serial, console = start(cmds["quickboot"])
check_running(p, log, serial, console)
if not os.path.exists(NEW):
    fail("the second start after Wipe Data erased the app's data again")
if not os.path.isfile(os.path.join(DIR, "apksim-app-data")):
    fail("the start after Wipe Data did not write apksim-app-data back")
adb("-s", serial, "emu", "kill")
check_stopped(p, serial, console, "adb emu kill", 0)
ok("Wipe Data (%s) deletes %s, keeps environments/; the AVD stays OK and starts; the app's data is erased once, also after a failed start" %
   ("Studio's wipeUserData" if STUDIO else "its list of kept names", ", ".join(gone)))

# --- 5. uninstall --------------------------------------------------------------------------------------------------
code, out, err = avd("uninstall", "other")
if code == 0 or "not an apksim AVD" not in err:
    fail("uninstall of another AVD was not refused: " + out + err)
for n in ("apksim_test", "apksim_two"):
    code, out, err = avd("uninstall", n)
    if code != 0:
        fail("uninstall %s: %s" % (n, out + err))
left = sorted(os.listdir(AVD_HOME))
if left != ["other.avd", "other.ini"] or any(sha(p) != s for p, s in OTHER_SHAS.items()) or os.listdir(OTHER) != ["config.ini"]:
    fail("after uninstall the AVD folder holds %s" % left)
ok("uninstall refuses another AVD and leaves it unchanged; only other.* is left")

# --- the real environment ------------------------------------------------------------------------------------------
cleanup()
if sha(os.path.join(REAL_SDK, "emulator/emulator")) != REAL_EMULATOR_SHA:
    fail("the real SDK's emulator binary changed")
changed = subprocess.run(["find", os.path.join(REAL_SDK, "emulator"), os.path.join(REAL_SDK, "platform-tools"), "-newer", MARKER],
                         capture_output=True, text=True).stdout.strip()
if changed:
    fail("the real SDK changed: " + changed)
if (listing(REAL_AVD) if os.path.isdir(REAL_AVD) else None) != REAL_AVD_BEFORE:
    fail("the real ~/.android/avd changed")
others = subprocess.run(["find", os.path.join(REAL_HOME, ".android"), "-newer", MARKER], capture_output=True, text=True).stdout.strip()
if others:
    print("note: changed under ~/.android while this ran (not by this check, which used %s): %s" % (HOME, others))
ok("the real SDK's emulator/ and platform-tools/ and ~/.android/avd are unchanged")
shutil.rmtree(T, ignore_errors=True)
print("PASSED")
