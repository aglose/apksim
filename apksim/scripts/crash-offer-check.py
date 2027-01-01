#!/usr/bin/env python3
"""Checks what follows a crash that is likely apksim's (docs/crash-reports.md): what a report leaves out, who is asked, and
what the answers do. A pseudo-terminal plays the person and a stub the browser, so nothing is opened or sent.

Usage: crash-offer-check.py              CI quick check: a compiled apksim-client, the launcher's own steps and stand-ins for the apps
       crash-offer-check.py --apk APK    also an app that crashes on the default engine and runs on ART (a Mac, a local file)
"""
import argparse, os, pty, re, select, shutil, signal, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LAUNCHER = os.path.join(ROOT, "apksim")
failed = False


def check(what, ok, got=""):
    global failed
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"\n{got}"), flush=True)
    failed |= not ok


class Terminal:
    """A command on a terminal of its own."""

    def __init__(self, cmd, env):
        self.out = ""
        self.pid, self.fd = pty.fork()
        if self.pid == 0:
            signal.signal(signal.SIGINT, signal.SIG_DFL)  # a shell's background job starts with it ignored
            os.chdir(ROOT)
            os.execve(cmd[0], cmd, env)

    def read(self, wait):
        if not select.select([self.fd], [], [], wait)[0]:
            return True
        try:
            data = os.read(self.fd, 65536)
        except OSError:  # Linux: the other end has closed
            data = b""
        self.out += data.decode(errors="replace").replace("\r", "")
        return bool(data)

    def until(self, text, seconds):
        end = time.time() + seconds
        while text not in self.out and time.time() < end and self.read(0.2):
            pass
        return text in self.out

    def answer(self, question, answer, seconds=60):
        ok = self.until(question, seconds)
        if ok:
            self.out = self.out.replace(question, "(asked)", 1)
            time.sleep(0.2)
            os.write(self.fd, (answer + "\n").encode())
        return ok

    def end(self, seconds=60):
        """The exit status, negative for a signal; None if it still runs (it is killed then)."""
        end = time.time() + seconds
        while time.time() < end and self.read(0.2):
            pass
        while time.time() < end:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
            if pid:
                os.close(self.fd)
                return os.waitstatus_to_exitcode(status)
            time.sleep(0.05)
        os.kill(self.pid, signal.SIGKILL)
        os.waitpid(self.pid, 0)
        os.close(self.fd)
        return None


def environment(tmp, **more):
    env = {k: v for k, v in os.environ.items() if k != "CI" and not k.startswith("APKSIM_")}
    env.update(APKSIM_HOME=os.path.join(tmp, "state"), APKSIM_CONFIG_DIR=os.path.join(tmp, "config"), APKSIM_DEVICE_PROFILE="",
               BROWSER=os.path.join(tmp, "browser"), **more)
    return env


def record(tmp, name="default", likely="apksim", other="art", code=10):
    return (f"mkdir -p {tmp}/state/cache/crashes; printf 'engine: {name}\\nexit: {code}\\npackage: com.secret.app\\nlikely: {likely}\\nother: {other}\\n\\n"
            f"java.lang.NoSuchMethodError: com.secret.app.X.y\\n\\tat android.view.View.draw(View.java:1)\\n' > {tmp}/state/cache/crashes/{name}.txt; ")


REPORT, OPEN, ART, DEFAULT = "You see all of it first. [y/N/never] ", "until you submit it there. [y/N] ", "with apksim's other engine, ART, now?", "with apksim's default engine now?"


def static(tmp):
    java = subprocess.run(["bash", "-c", 'ROOT="$1"; source "$ROOT/scripts/jdk.sh"; echo "$JDK"', "-", ROOT], stdout=subprocess.PIPE,
                          text=True).stdout.strip() + "/bin/java"
    p = subprocess.run([java, "-cp", os.path.join(ROOT, "work/apksim.jar"), "dev.apksim.CrashReportCheck"], stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, text=True)
    print(p.stdout, end="")
    check("what a report leaves out", p.returncode == 0)

    # The client from this source, and a copy of the launcher that has it: the runtime is not built in CI's quick checks.
    root = os.path.join(tmp, "root")
    os.makedirs(root + "/work/runtime")
    client = root + "/work/runtime/apksim-client"
    subprocess.run(["cc", "-O2", "-Wall", "-D_GNU_SOURCE", "-o", client, os.path.join(ROOT, "native/apksim-client.c")], check=True)
    os.symlink(os.path.join(ROOT, "work/apksim.jar"), root + "/work/apksim.jar")
    os.symlink(os.path.join(ROOT, "scripts"), root + "/scripts")
    # What stands for a launch: every start of the launcher that would run an app runs $APP with the launch's arguments.
    with open(LAUNCHER) as f:
        text = f.read()
    mark = "# A team's default device: the profile in $APKSIM_DEVICE_PROFILE"
    check("the launcher has the place where a launch begins", text.count(mark) == 1)
    with open(root + "/apksim", "w") as f:
        f.write(text.replace(mark, 'if [[ -n "${APKSIM_OFFERED:-}" || -n "${PLAIN:-}" ]]; then exec /bin/sh -c "$APP" app "$@"; fi\n' + mark))
    # The questions come first in the file's order, so the stand-in has to be behind them for a launch nobody wraps.
    os.chmod(root + "/apksim", 0o755)
    launcher = root + "/apksim"

    def run(app, *args, **more):
        shutil.rmtree(os.path.join(tmp, "state"), ignore_errors=True)
        os.makedirs(os.path.join(tmp, "state"))
        return Terminal([launcher, *(args or ("my app.apk",))], environment(tmp, APP=app, APKSIM_JAVA=java, **more))

    log = os.path.join(tmp, "opened")
    crash = 'echo "ran: $*"; ' + record(tmp) + "case \"$*\" in *'--engine art'*) exit 0;; esac; exit 10"
    t = run(crash, "--activity", ".My Activity", "my app.apk")
    check("the report is offered", t.answer(REPORT, "y"), t.out)
    check("then shown", t.answer(OPEN, "y"), t.out)
    check("and the other engine", t.answer(ART, "y"), t.out)
    check("which gets the same launch", t.end() == 0 and "ran: --engine art --activity .My Activity my app.apk" in t.out, t.out)
    opened = open(log).read() if os.path.exists(log) else ""
    check("the browser got the form, without the app's names", opened.startswith("https://github.com/aglose/apksim/issues/new?template=bug.yml&title=Crash+")
          and "secret" not in opened and "secret" not in t.out, opened + t.out)

    if os.path.exists(log):
        os.remove(log)
    t = run(crash)
    check("no to the report", t.answer(REPORT, ""), t.out)
    check("no to the engine", t.answer(ART, ""), t.out)
    check("ends as the launch did, with nothing opened", t.end() == 10 and not os.path.exists(log), t.out)
    t = run(crash)
    t.answer(REPORT, "never")
    check("never ends the questions", t.end() == 10 and os.path.exists(os.path.join(tmp, "state/crash-questions-off")) and ART not in t.out, t.out)

    # Both engines crash: each is offered once.
    t = run('case "$*" in *"--engine art"*) ' + record(tmp, "art", other="default") + ";; *) " + record(tmp) + ";; esac; exit 10")
    t.answer(REPORT, ""), t.answer(ART, "y"), t.until(REPORT, 60)
    asked = t.answer(REPORT, "")
    check("an engine that has crashed is not offered again", asked and t.end() == 10 and DEFAULT not in t.out, t.out)
    t = run(record(tmp, "art", likely="app", other="default") + "exit 10", "--engine", "art", "a.apk")
    check("from ART only the default engine is offered when the crash is the app's own", t.answer(DEFAULT, "") and t.end() == 10 and REPORT not in t.out, t.out)

    os.makedirs(tmp + "/config/configs", exist_ok=True)
    for name, text in (("quiet", "--headless\n"), ("art", "--engine art\n"), ("native", "--engine art\n--renderer software\n")):
        with open(f"{tmp}/config/configs/{name}.conf", "w") as f:
            f.write(text)
    art_only = 'echo "ran: $*"; case "$*" in *"--engine art"*"--engine apksim"*|*"--engine apksim"*) exit 0;; esac; ' + record(tmp, "art", likely="app", other="default") + "exit 10"
    t = run(art_only, "--config", "art", "a.apk")
    check("the default engine is tried although a saved file names ART", t.answer(DEFAULT, "y") and t.end() == 0 and "--engine apksim" in t.out, t.out)
    for args in (("--config", "native", "a.apk"), ("--engine", "art", "--allow-native", "a.apk")):
        t = run(art_only, *args)
        check(f"it is not offered with {args[-2]}, which it lacks", t.end() == 10 and DEFAULT not in t.out, t.out)

    quiet = {"the app's own crash": record(tmp, likely="app", other="none") + "exit 10",
             "a record of another status": record(tmp, code=134) + "exit 10",
             "an old record": record(tmp) + f"touch -t 202001010000 {tmp}/state/cache/crashes/default.txt; exit 10",
             "no record": "exit 10",
             "a record that is a link": record(tmp) + f"mv {tmp}/state/cache/crashes/default.txt {tmp}/x; ln -s {tmp}/x {tmp}/state/cache/crashes/default.txt; exit 10"}
    for what, app in quiet.items():
        t = run(app)
        check(f"nothing is asked after {what}", t.end() == 10 and "[apksim]" not in t.out, t.out)
    for what, args, more in (("--headless", ("--headless", "a.apk"), {}), ("a saved --headless", ("--config", "quiet", "a.apk"), {}),
                             ("--header, a secret", ("--header", "Authorization: x", "a.apk"), {}), ("--instrument", ("--instrument", "t.apk", "a.apk"), {}),
                             ("CI", ("a.apk",), {"CI": "true"}), ("APKSIM_ASK=0", ("a.apk",), {"APKSIM_ASK": "0"})):
        t = run('[ -z "$APKSIM_OFFERED" ] || echo wrapped; ' + crash, *args, PLAIN="1", **more)
        check(f"nor with {what}", t.end() == 10 and "wrapped" not in t.out and "[apksim]" not in t.out, t.out)
    os.makedirs(os.path.join(tmp, "state"), exist_ok=True)
    p = subprocess.run([launcher, "a.apk"], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
                       env=environment(tmp, APP='[ -z "$APKSIM_OFFERED" ] || echo wrapped; ' + crash, PLAIN="1", APKSIM_JAVA=java))
    check("nor without a terminal", p.returncode == 10 and "wrapped" not in p.stdout and "[apksim]" not in p.stdout, p.stdout)

    # The process in front of the launch behaves as the launch: statuses and signals.
    t = run("exit 7")
    check("a status is passed on", t.end() == 7, t.out)
    t = run("kill -KILL $$")
    check("so is a signal's death", t.end() == -signal.SIGKILL, t.out)
    for sig in (signal.SIGTERM, signal.SIGHUP):
        t = run("trap 'echo got it; exit 5' TERM HUP; echo ready; while :; do sleep 0.1; done")
        t.until("ready", 20)
        os.kill(t.pid, sig)
        check(f"{sig.name} reaches the launch", t.end(20) == 5 and "got it" in t.out, t.out)
    t = run("trap 'echo got it; exit 6' INT; echo ready; while :; do sleep 0.1; done")
    t.until("ready", 20)
    os.kill(t.pid, signal.SIGINT)
    check("SIGINT from a program reaches the launch", t.end(20) == 6 and "got it" in t.out, t.out)
    t = run("trap 'echo got it; exit 6' INT; echo ready; while :; do sleep 0.1; done")
    t.until("ready", 20)
    os.write(t.fd, b"\x03")
    check("Ctrl-C reaches it once and its status counts", t.end(20) == 6 and t.out.count("got it") == 1, t.out)
    t = run(f"echo $$ > {tmp}/pid; echo ready; exec sleep 60")
    t.until("ready", 20)
    os.kill(t.pid, signal.SIGKILL)
    os.waitpid(t.pid, 0)
    pid, gone = int(open(f"{tmp}/pid").read()), False
    for _ in range(100):
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            gone = True
            break
        time.sleep(0.1)
    check("SIGKILL of the one in front ends the launch", gone)
    os.close(t.fd)

    # apksim report, with nobody to ask, and the native summary's record.
    env = environment(tmp, APKSIM_JAVA=java)
    p = subprocess.run([launcher, "report", "--print"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    shutil.rmtree(os.path.join(tmp, "state"))
    none = subprocess.run([launcher, "report"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    check("apksim report says when there is no crash", none.returncode == 1 and "no crash is recorded" in none.stdout, none.stdout)
    scratch = os.path.join(tmp, "state/tmp/1")
    os.makedirs(scratch)
    with open(scratch + "/hs.log", "w") as f:
        f.write("#  SIGSEGV (0xb) at pc=0x0000000100001010, pid=1, tid=2\n# Problematic frame:\n# C  0x0000000100001010\n\nsiginfo: si_signo: 11 (SIGSEGV), si_addr: 0x0000000000000000\n\n")
    with open(scratch + "/elf-modules", "w") as f:
        f.write("0x100001000 0x1000 lib/arm64-v8a/libsecret.so\n")
    with open(scratch + "/elf-called", "w") as f:
        f.write("getrandom\n")
    p = subprocess.run([launcher, "--crash-summary", scratch + "/hs.log", "134"], env=env, stderr=subprocess.PIPE, text=True)
    check("a native crash says so on stderr", "[apksim] exit 134: native crash: SIGSEGV in lib/arm64-v8a/libsecret.so" in p.stderr, p.stderr)
    p = subprocess.run([launcher, "report", "--print"], env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    check("and its report leaves out the library's name", p.returncode == 0 and "native crash: SIGSEGV in ?" in p.stdout
          and "getrandom" in p.stdout and "secret" not in p.stdout and os.listdir(os.path.join(tmp, "state/cache/crashes")) == ["native.txt"], p.stdout)


def real(tmp, apk):
    env = environment(tmp, APKSIM_STANDBY="0")
    os.makedirs(env["APKSIM_HOME"], exist_ok=True)
    # No window for a person who is not there: hidden is still a windowed launch, which asks.
    p = subprocess.run([LAUNCHER, "--headless", "--timeout", "120", apk], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    check("headless: the lines, and no question", p.returncode == 10 and "apksim --engine art APP.apk" in p.stdout and "apksim report" in p.stdout
          and "[y/N" not in p.stdout, p.stdout[-3000:])
    t = Terminal([LAUNCHER, "--window", "hidden", apk], env)
    check("on a terminal the report is offered", t.answer(REPORT, "y", 150), t.out[-3000:])
    check("and shown", t.answer(OPEN, "y"), t.out[-3000:])
    print(re.sub(r"(?s).*(-{16} the report.*?-{44}).*", r"\1", t.out))
    check("and ART", t.answer(ART, "y"), t.out[-3000:])
    t.out = t.out[t.out.rfind("(asked)"):]  # the first engine's window had such a line too
    running = t.until("[apksim] window-open", 150)
    check("where the app draws", running, t.out[-3000:])
    os.write(t.fd, b"\x03")
    code = t.end(30)
    check("Ctrl-C ends it", code in (130, -signal.SIGINT), (code, t.out[-500:]))


def main():
    a = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    a.add_argument("--apk")
    args = a.parse_args()
    with tempfile.TemporaryDirectory(prefix="crash-offer-") as tmp:
        tmp = os.path.realpath(tmp)
        with open(tmp + "/browser", "w") as f:
            f.write(f'#!/bin/sh\nprintf "%s" "$1" > "{tmp}/opened"\n')
        os.chmod(tmp + "/browser", 0o755)
        if args.apk:
            real(tmp, os.path.abspath(args.apk))
        else:
            static(tmp)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
