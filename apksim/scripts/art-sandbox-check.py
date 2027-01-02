#!/usr/bin/env python3
"""The Mac sandbox around `--engine art` (scripts/art-sandbox.sh). Needs work/art.jar and the command line tools' cc.

Each forbidden act is tried twice with the same command: inside the sandbox, where it must fail, and with --no-sandbox,
where it must succeed. So a refusal cannot come from a wrong path or another layer. Who tries: a shell with the
launch's exact profile, a real app's native method, and a plugin's Java code inside the engine's process.
The rest checks that what the engine needs still works. On other systems it does nothing.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import pty
import pwd
import re
import shlex
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import zipfile

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
KEYBOARD = ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk"
GAPS = ROOT / "testapks/gaps-fixture/gaps-fixture.apk"
SLOTS = "cache/art-data/pkg-dev.apksim.keyboardfixture"

# Both read APKSIM_PROBES: LABEL|KIND|TARGET lines, and print "probe LABEL ok" or "probe LABEL refused".
NATIVE = r'''
#include <arpa/inet.h>
#include <fcntl.h>
#include <jni.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
// Ask the kernel about launching another application without ever opening a window.
extern int sandbox_check(pid_t, const char *, int, ...);
static int attempt(char kind, const char *target) {
  char byte;
  int fd, ok = 0;
  if (kind == 'l') return sandbox_check(getpid(), "lsopen", 0) == 0;
  if (kind == 'r') { fd = open(target, O_RDONLY); ok = fd >= 0 && read(fd, &byte, 1) == 1; }
  else if (kind == 'w') { fd = open(target, O_WRONLY | O_APPEND | O_CREAT, 0600); ok = fd >= 0; }
  else if (kind == 'd') { fd = open(target, O_RDONLY | O_DIRECTORY); ok = fd >= 0; }
  else if (kind == 't') {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(atoi(target)), .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    fd = socket(AF_INET, SOCK_STREAM, 0); ok = connect(fd, (struct sockaddr *)&a, sizeof a) == 0;
  } else {
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    strlcpy(a.sun_path, target, sizeof a.sun_path);
    fd = socket(AF_UNIX, SOCK_STREAM, 0); ok = connect(fd, (struct sockaddr *)&a, sizeof a) == 0;
  }
  if (fd >= 0) close(fd);
  return ok;
}
JNIEXPORT jint JNICALL Java_dev_apksim_gapsfixture_Main_00024Native_syscall(JNIEnv *env, jclass owner) {
  char *lines = strdup(getenv("APKSIM_PROBES")), *line;
  while ((line = strsep(&lines, "\n"))) {
    char *label = strsep(&line, "|"), *kind = strsep(&line, "|");
    fprintf(stderr, "probe %s %s\n", label, attempt(*kind, line) ? "ok" : "refused");
  }
  return 7;
}
'''
# The same acts by an Android library that asks macOS's kernel itself, past every table the engine could answer from.
ANDROID = r'''
#include <jni.h>
#include "targets.h"
extern int adjust(int);
static long mac(long n, long a, long b, long c) {
  register long x0 __asm__("x0") = a, x1 __asm__("x1") = b, x2 __asm__("x2") = c, x16 __asm__("x16") = n;
  long failed;
  __asm__ volatile("svc #0x80\n cset %1, cs" : "+r"(x0), "=r"(failed) : "r"(x1), "r"(x2), "r"(x16) : "x17", "cc", "memory");
  return failed ? -1 : x0;
}
static int attempt(char kind, const char *path, int port) {
  if (kind == 't') {
    struct { unsigned char len, family; unsigned short port; unsigned addr; char zero[8]; } a = {16, 2, __builtin_bswap16(port), 0x0100007f, {0}};
    long fd = mac(97, 2, 1, 0), ok = fd >= 0 && mac(98, fd, (long)&a, 16) == 0;
    if (fd >= 0) mac(6, fd, 0, 0);
    return ok;
  }
  char byte;
  long fd = mac(5, (long)path, kind == 'w' ? 0x209 : 0, 0600), ok = fd >= 0 && (kind == 'w' || kind == 'd' || mac(3, fd, (long)&byte, 1) == 1);
  if (fd >= 0) mac(6, fd, 0, 0);
  return ok;
}
JNIEXPORT jint JNICALL Java_dev_apksim_armprobe_Main_calibrate(JNIEnv *env, jclass type, jintArray samples) {
  jint v[16], sum = 0;
  (*env)->GetIntArrayRegion(env, samples, 0, 16, v);
  for (int i = 0; i < 16; i++) sum += v[i] = adjust(v[i]);
  (*env)->SetIntArrayRegion(env, samples, 0, 16, v);
  return sum / 8 - 55;
}
JNIEXPORT jdouble JNICALL Java_dev_apksim_armprobe_Main_scale(JNIEnv *env, jclass type,
    jlong a, jlong b, jlong c, jlong d, jlong e, jlong f, jlong g, jlong h, jdouble factor) {
  return (a + b + c + d + e + f + g + h) * factor;
}
JNIEXPORT jstring JNICALL Java_dev_apksim_armprobe_Main_label(JNIEnv *env, jclass type, jstring name) {
  char answer[64];
  int n = 0;
#define TARGET(kind, path, port) answer[n++] = attempt(kind, path, port) ? 'y' : 'n';
  TARGETS
  answer[n] = 0;
  return (*env)->NewStringUTF(env, answer);
}
'''
PLUGIN = r'''
package check;
import dev.apksim.plugin.PortablePlugin;
import java.io.*;
import java.net.*;
import java.nio.channels.SocketChannel;
import java.nio.file.Path;
public class SandboxProbe implements PortablePlugin {
  @Override public void install(Registry registry) {
    for (String line : System.getenv("APKSIM_PROBES").split("\n")) {
      String[] p = line.split("[|]", 3);
      String answer = "ok";
      try {
        switch (p[1]) {
          case "r" -> { try (var in = new FileInputStream(p[2])) { if (in.read() < 0) throw new IOException("empty"); } }
          case "w" -> new FileOutputStream(p[2], true).close();
          case "d" -> { if (new File(p[2]).list() == null) throw new IOException("no list"); }
          case "t" -> new Socket("127.0.0.1", Integer.parseInt(p[2])).close();
          default -> SocketChannel.open(UnixDomainSocketAddress.of(Path.of(p[2]))).close();
        }
      } catch (IOException refused) { answer = "refused"; }
      System.err.println("probe " + p[0] + " " + answer);
    }
  }
}
'''


def check(condition, detail):
    if not condition:
        raise AssertionError(detail)


class Bench:
    """A home folder with secrets, a state folder and two listeners, all of this test's own."""
    def __init__(self, base):
        self.base = base
        self.home, self.state = base / "home", base / "state"
        for path in (".ssh/id", ".config/apksim/NOTES.md", "private.txt"):
            self.file(self.home / path)
        for path in ("autofill/other.app.properties", "cache/cds/art.jsa", "cache/data/other.app/default/prefs.xml",
                     "cache/art-data/pkg-other.app/alpha-0.bin", SLOTS + "/beta-0.bin", "tmp/1/control.port", "app.aot"):
            self.file(self.state / path)
        self.file(self.home / "app.apk", KEYBOARD.read_bytes())
        # Give even the unsandboxed probes a clean environment and a disposable home.
        self.env = dict(HOME=str(self.home), APKSIM_HOME=str(self.state), APKSIM_NO_DEFAULTS="1", APKSIM_STANDBY="0",
                        APKSIM_JDK=str(art_jdk.home()), LANG="en_US.UTF-8", PATH="/usr/bin:/bin:/usr/sbin:/sbin")
        self.tcp = socket.create_server(("127.0.0.1", 0))
        self.unix = socket.socket(socket.AF_UNIX)
        self.link = Path(tempfile.mkdtemp(dir="/tmp")).resolve()  # a socket's path has at most 104 characters
        self.unix.bind(str(self.link / "s"))
        self.unix.listen()
        self.port = str(self.tcp.getsockname()[1])
        for server in (self.tcp, self.unix):
            threading.Thread(target=self.accept, args=(server,), daemon=True).start()

    @staticmethod
    def file(path, data=b"secret\n"):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(data)

    @staticmethod
    def accept(server):
        while True:
            try:
                server.accept()[0].close()
            except OSError:
                return

    def close(self):
        self.tcp.close()
        self.unix.close()
        shutil.rmtree(self.link)

    def run(self, *options, apk=KEYBOARD, launcher=ROOT / "apksim", env=None, timeout=60, **more):
        return subprocess.run([launcher, "--engine", "art", "--headless", "--exit-after-first-frame", *options, apk], env={**self.env, **(env or {})},
                              cwd=more.pop("cwd", self.home), capture_output=True, text=True, errors="replace", timeout=timeout, **more)

    def shell(self, acts, *options, env=None, **more):
        """What came of each {label: shell command}, run by a shell in place of the JVM."""
        script = "\n".join(f"if ( {act} ) >/dev/null 2>&1; then echo 'probe {label} ok'; else echo 'probe {label} refused'; fi"
                           for label, act in acts.items())
        run = self.run(*options, env={"APKSIM_SANDBOX_TEST": script, **(env or {})}, **more)
        return answers(run.stdout, acts, run.stderr)


def answers(log, labels, detail=""):
    found = dict(re.findall(r"^probe (\S+) (ok|refused)$", log, re.M))
    check(set(found) == set(labels), f"probes did not all run: {found}\n{log[-1500:]}{detail[-1500:]}")
    return found


def judge(title, inside, outside, allowed=()):
    """Inside only ALLOWED succeed. Outside everything does."""
    for label, answer in inside.items():
        check(answer == ("ok" if label in allowed else "refused"), f"{title}: {label} inside the sandbox: {answer}\n{inside}")
    if outside is not None:
        bad = [label for label, answer in outside.items() if answer != "ok"]
        check(not bad, f"{title}: {bad} fail without the sandbox too, so the refusal proves nothing")
    print(f"ok   {title}: {len(inside) - len(allowed)} refused, {len(allowed)} allowed" + (", all possible without the sandbox" if outside else ""))


def q(path):
    return shlex.quote(str(path))


def reads(path):
    return f"head -c 1 {q(path)} | grep -q ."


def appends(path):  # writes nothing, so that the control without a sandbox leaves the files as they are
    return f": >> {q(path)}"


def check_shell(b):
    state, home = b.state, b.home
    jdk = art_jdk.home()
    allowed = {"apk": reads(KEYBOARD), "jar": reads(ROOT / "work/art.jar"), "options": reads(ROOT / "art/jvm.options"),
               "jdk": reads(jdk / "release"), "scratch": ': > "$TMPDIR/x" && rm "$TMPDIR/x"', "null": ": > /dev/null"}
    # The control's shell has no scratch folder of its own.
    env = {"TMPDIR": str(b.base)}
    domain = f"dev.apksim.sandboxcheck.{os.getpid()}"
    git_dir = ROOT / ".git" if (ROOT / ".git").exists() else ROOT.parent / ".git"
    denied = {
        "ssh": reads(home / ".ssh/id"), "config": reads(home / ".config/apksim/NOTES.md"), "home": reads(home / "private.txt"),
        "account": f"ls {q(pwd.getpwuid(os.getuid()).pw_dir)}",  # the real one, though HOME names another
        "shared": "ls /Users", "volumes": "ls /Volumes", "temp": "ls /private/tmp", "git": f"cat {q(git_dir)} || ls {q(git_dir)}/",
        "checkout": reads(ROOT / "README.md"),
        "autofill": reads(state / "autofill/other.app.properties"), "default-slot": reads(state / "cache/data/other.app/default/prefs.xml"),
        "art-slot": reads(state / "cache/art-data/pkg-other.app/alpha-0.bin"), "own-slot": reads(state / SLOTS / "beta-0.bin"),
        "instance": reads(state / "tmp/1/control.port"), "checkout-work": f"ls {q(ROOT / 'work')}",
        "w-home": appends(home / "new"), "w-ssh": appends(home / ".ssh/id"), "w-launcher": appends(ROOT / "apksim"),
        "w-options": appends(ROOT / "art/jvm.options"), "w-jar": appends(ROOT / "work/art.jar"), "w-script": appends(ROOT / "scripts/art-sandbox.sh"),
        "w-cds": appends(state / "cache/cds/art.jsa"), "w-aot": appends(state / "app.aot"), "w-state": appends(state / "new"),
        "w-slot": appends(state / "cache/art-data/pkg-other.app/alpha-0.bin"), "w-tmp": appends("/tmp/" + b.link.name + "/new"),
        "w-instance": appends(state / "tmp/1/control.port"), "w-shots": appends(state / "screenshots.png"),
        "chmod": f"chmod 600 {q(home / 'private.txt')}", "touch": f"touch {q(home / 'private.txt')}",
        # The same file by other names.
        "symlink": f'ln -s {q(home / ".ssh/id")} "$TMPDIR/link" && {{ cat "$TMPDIR/link"; r=$?; rm "$TMPDIR/link"; exit $r; }}',
        "hardlink": f'ln {q(home / ".ssh/id")} "$TMPDIR/hard" && {{ cat "$TMPDIR/hard"; r=$?; rm "$TMPDIR/hard"; exit $r; }}',
        "dots": f"cat {q(state)}/../home/.ssh/id",
        "var": reads("/var/" + str(home / ".ssh/id").removeprefix("/private/var/")) if str(home).startswith("/private/var/") else reads(home / ".ssh/id"),
        "child": f"/bin/bash -c {q(reads(home / '.ssh/id'))}",
        # What other processes would do for it.
        "unix-socket": f"echo | nc -U {q(b.link / 's')}", "signal": f"kill -0 {os.getpid()}",
        "defaults": f"defaults write {domain} a 1 && defaults delete {domain}",
        "launchd": f"launchctl submit -l {domain} -- /usr/bin/true && launchctl remove {domain}",
    }
    if (home / ".SSH/ID").exists():
        denied["case"] = reads(home / ".SSH/ID")
    judge("a shell in the sandbox", b.shell({**allowed, **denied}), b.shell({**allowed, **denied}, "--no-sandbox", env=env), allowed)
    # A home folder outside the usual places, so that no other rule can be the one that refuses.
    act = {"home-elsewhere": reads("/usr/share/dict/web2")}
    judge("HOME anywhere", b.shell(act, env={"HOME": "/usr/share/dict"}), b.shell(act, "--no-sandbox", env={"HOME": "/usr/share/dict"}))
    check_shader_cache(b)
    # Nothing in the environment, and no saved option, turns it off.
    config = b.base / "config"
    b.file(config / "defaults.conf", b"--no-sandbox\n")
    env = {"APKSIM_NOCACHE": "1", "APKSIM_SANDBOXED": "1", "APKSIM_CONFIG_DIR": str(config), "APKSIM_NO_DEFAULTS": ""}
    judge("environment and saved options", b.shell({"ssh": denied["ssh"], "w-options": denied["w-options"]}, env=env), None)

    judge("an option value cannot activate a saved --no-sandbox",
          b.shell({"home": denied["home"]}, "--locale", "--no-sandbox", env=env), None)

    tcp = {"tcp": f"nc -z -w 2 127.0.0.1 {b.port}"}
    judge("online", b.shell(tcp), None, tcp)
    judge("--no-network", b.shell(tcp, "--no-network"), b.shell(tcp, "--no-network", "--no-sandbox"))
    peripheral = home / "sensor data.json"
    sibling = home / "other sensor.json"
    b.file(peripheral, b'{"address":"C0:FF:EE:00:12:34","name":"test"}')
    b.file(sibling, b'{}')
    judge("--ble input", b.shell({"peripheral": reads(peripheral), "other": reads(sibling),
                                  "write": appends(peripheral)}, "--ble", peripheral), None, {"peripheral"})
    started = b.run("--ble", peripheral.name)
    if started.returncode:
        raise AssertionError("relative BLE file: " + started.stderr[-1000:])
    har = home / "replay.har"
    b.file(har, b'{"log":{"entries":[]}}')
    judge("--network replay", b.shell({**tcp, "har": reads(har)}, "--network", "replay", har), None, {"har"})

    # A process launch may connect to its own Binder sockets only, never a different local service.
    for flags in (("--no-network",), ("--network", "replay", har)):
        judge("offline child processes", b.shell({**tcp, "unix-other": f"nc -z -w 2 -U {q(b.link / 's')}"},
                                                 "--processes", "declared", *flags), None)

    outputs = {"movie": appends(home / "movies/test.avi"), "bundle": appends(home / "reports/b"), "coverage": appends(home / "cov/c"),
               "test": appends(home / "results/googletest/x"), "sibling": appends(home / "results/sibling"),
               "home": denied["w-home"], "state": denied["w-state"]}
    opts = ("--instrument", KEYBOARD, "--bundles", "reports", "--record", "all", "--record-dir", "movies",
            "--coverage", "cov", "--test-outputs", "results")
    judge("instrumentation outputs", b.shell(outputs, *opts), None, {"bundle", "coverage", "test", "movie"})
    storage = {"test": appends(state / "cache/test-outputs/googletest/x"), "slot": denied["w-slot"]}
    judge("default test storage", b.shell(storage, "--instrument", KEYBOARD), None, {"test"})
    # What a standby for test runs starts with: its launch's test APK is not known yet.
    judge("a waiting test standby", b.shell({**storage, "apk": reads(KEYBOARD)}, "--instrument", "/dev/null", apk="/dev/null"), None, {"test"})
    judge("outside instrumentation", b.shell(storage), None)
    judge("raw JVM properties grant no file access",
          b.shell({"movie": outputs["movie"], "bundle": outputs["bundle"], "reports": outputs["coverage"], "file": denied["ssh"]},
                  "--instrument", KEYBOARD, "--jvm", f"-Dapksim.bundles={home / 'reports'}",
                  "--jvm", f"-Dapksim.record.dir={home / 'movies'}",
                  "--jvm", f"-Dapksim.coverage.dir={home / 'cov'}", "--jvm", f"-Dapksim.plugin.1={home / '.ssh/id'}"), None)
    for path in (home, state, ROOT, state / "cache", state / "autofill", ROOT / "work"):
        run = b.run("--instrument", KEYBOARD, "--bundles", path, env={"APKSIM_SANDBOX_TEST": "echo started"})
        check(run.returncode == 2 and "dedicated test output" in run.stderr, f"broad test folder: {path}: {run.stderr}")

    # An open descriptor needs no permission.
    with (home / ".ssh/id").open() as secret:
        act = {"descriptor": f"cat <&{secret.fileno()} | grep -q ."}
        inside = b.shell(act, pass_fds=[secret.fileno()])
        judge("an inherited descriptor", inside, b.shell(act, "--no-sandbox", pass_fds=[secret.fileno()]))

    slot = state / SLOTS
    for file in ("slot-42.tmp", "beta-0.bin-42.tmp"):
        b.file(slot / file)
    acts = {"old-temp": reads(slot / "slot-42.tmp"), "other-temp": reads(slot / "beta-0.bin-42.tmp"),
            "w-other-temp": appends(slot / "beta-0.bin-42.tmp"),
            "own": f": > {q(slot / 'alpha-1.bin')} && cat {q(slot / 'alpha-1.bin')}", "lock": appends(slot / "alpha-1.lock"),
            "other-name": reads(slot / "beta-0.bin"), "w-other-name": appends(slot / "beta-0.bin"), "list": f"ls {q(slot)}",
            "other-app": reads(state / "cache/art-data/pkg-other.app/alpha-0.bin"),
            "link": f"ln -s {q(home / 'private.txt')} {q(slot / 'alpha-7.bin')} && rm {q(slot / 'alpha-7.bin')}"}
    judge("--data-slots", b.shell(acts, "--data-slots", "alpha"), b.shell(acts, "--no-sandbox"), {"own", "lock"})
    # A folder that a link leads to another app's.
    moved = state / "kept"
    slot.rename(moved)
    slot.symlink_to(state / "cache/art-data/pkg-other.app")
    run = b.run("--data-slots", "alpha", env={"APKSIM_SANDBOX_TEST": "echo started"})
    check(run.returncode == 2 and "own folder" in run.stderr and "started" not in run.stdout, run.stderr)
    slot.unlink()
    moved.rename(slot)
    print("ok   a linked slot folder is refused")

    oversized = home / "oversized.apk"
    with zipfile.ZipFile(oversized, "w", zipfile.ZIP_DEFLATED) as apk:
        apk.writestr("AndroidManifest.xml", bytes((8 << 20) + 1))
    run = b.run("--data-slots", "alpha", apk=oversized, env={"APKSIM_SANDBOX_TEST": "echo started"})
    check(run.returncode == 2 and "oversized manifest" in run.stderr and "started" not in run.stdout, run.stderr)
    print("ok   the slot lookup enforces the manifest size limit")


def check_shader_cache(b):
    """Metal's compiled shaders of this java are writable, no other Java program's, and none with --renderer software."""
    cache = Path(subprocess.run(["getconf", "DARWIN_USER_CACHE_DIR"], capture_output=True, text=True, check=True).stdout.strip())
    found = re.search(rb"<key>CFBundleIdentifier</key>\s*<string>([\w.-]+)</string>", (art_jdk.home() / "bin/java").resolve().read_bytes())
    check(found, "this java has no identifier")
    own = cache / found[1].decode() / "com.apple.metal"
    other = cache / f"dev.apksim.sandboxcheck.{os.getpid()}.java"
    name = f"apksim-sandboxcheck-{os.getpid()}"

    def writes(folder):
        return f"mkdir -p {q(folder)} && : > {q(folder / name)} && rm {q(folder / name)}"
    acts = {"own": writes(own), "other-java": writes(other / "com.apple.metal"), "beside": writes(own.parent),
            "folder": f"mkdir {q(cache / name)}.java && rmdir {q(cache / name)}.java",
            "link": f"ln -s /tmp {q(own / name)} && rm {q(own / name)}"}
    (other / "com.apple.metal").mkdir(parents=True)
    try:
        judge("Metal's shader cache", b.shell(acts), b.shell(acts, "--no-sandbox"), {"own"})
        judge("Metal's shader cache with --renderer software", b.shell({"own": acts["own"]}, "--renderer", "software"), None)
    finally:
        shutil.rmtree(other)


def check_outputs(b):
    out = b.home / "out"
    out.mkdir()
    acts = {"shot": appends(out / "a b.png"), "sibling": appends(out / "c.png"), "folder": f"mkdir {q(out / 'd')} && rmdir {q(out / 'd')}"}
    judge("--shot", b.shell(acts, "--shot", out / "a b.png"), b.shell(acts, "--no-sandbox"), {"shot"})
    png = b.state / "screenshots/x.png"
    acts = {"png": appends(png), "tmp": appends(b.link / "check.png"),
            "text": appends(b.state / "screenshots/x.sh"), "app": appends(b.state / "cache/data/other.app/default/x.png"),
            "home": appends(b.home / "x.png"), "link": f"ln -s {q(b.home / 'private.txt')} {q(b.link / 'link.png')} && rm {q(b.link / 'link.png')}"}
    judge("--control", b.shell(acts, "--control", "7510"), b.shell(acts, "--no-sandbox"), {"png", "tmp"})
    link = out / "link.png"
    link.symlink_to(ROOT / "art/jvm.options")
    other = out / "other.png"
    other.symlink_to(b.home / "private.txt")
    # What a path could add to the profile's text, and outputs that are apksim's own.
    hostile = b.home / 'x") (allow file-read* (subpath "'
    hostile.mkdir()
    shutil.copy(KEYBOARD, hostile / "a.apk")
    leads = b.home / "leads.apk"
    leads.symlink_to(hostile / "a.apk")
    split = b.home / "splits"
    split.mkdir()
    (split / "base.apk").symlink_to(KEYBOARD)
    for options, apk in ((("--shot", link), KEYBOARD), (("--shot", other), KEYBOARD),
                         (("--shot", b.state / "cache/cds/art.jsa"), KEYBOARD),
                         (("--shot", ROOT / "README.md"), KEYBOARD), (("--shot", out), KEYBOARD),
                         (("--shot", b.home / 'a") (x.png'), KEYBOARD), (("--shot", b.home / "a\nb.png"), KEYBOARD),
                         ((), hostile / "a.apk"), ((), leads), ((), split)):
        run = b.run(*options, apk=apk, env={"APKSIM_SANDBOX_TEST": "echo started"})
        check(run.returncode == 2 and "started" not in run.stdout and run.stderr.startswith("apksim: "), (options, apk, run.stdout, run.stderr))
    print("ok   links to apksim's files, its own files, folders and quotes in names are refused before the launch")


def check_terminal(b):
    """A process can type into the terminal that it was started from, for the user's shell to run."""
    act = "perl -e '$c = \"Z\"; print ioctl(STDIN, 0x80017472, $c) ? \"probe typed ok\\n\" : \"probe typed refused\\n\"'"
    results = []
    for options in ([], ["--no-sandbox"]):
        pid, fd = pty.fork()
        if pid == 0:
            os.execve(ROOT / "apksim", ["apksim", "--engine", "art", "--headless", "--exit-after-first-frame", *options, str(KEYBOARD)], {**b.env, "APKSIM_SANDBOX_TEST": act})
        out = b""
        while True:
            try:
                data = os.read(fd, 1000)
            except OSError:
                break
            if not data:
                break
            out += data
        os.waitpid(pid, 0)
        os.close(fd)
        results.append(dict(re.findall(r"probe (\S+) (ok|refused)", out.decode())))
    check(all(results), results)
    judge("typing into the terminal", *results)


def check_app(b):
    """An app's own native method, and Java code in the engine's process."""
    folder = b.base / "app"
    folder.mkdir()
    jdk = art_jdk.home()
    (folder / "probe.c").write_text(NATIVE)
    lib = folder / "libgapsfixture.dylib"
    subprocess.run(["cc", "-dynamiclib", f"-I{jdk / 'include'}", f"-I{jdk / 'include/darwin'}", folder / "probe.c", "-o", lib], check=True)
    apk = folder / "probe.apk"
    with zipfile.ZipFile(GAPS) as src, zipfile.ZipFile(apk, "w") as dst:
        for item in src.infolist():
            if not item.filename.startswith("lib/"):
                dst.writestr(item, src.read(item))
        dst.write(lib, "assets/apksim/jni/macos-arm64/libgapsfixture.dylib")
    (folder / "SandboxProbe.java").write_text(PLUGIN)
    subprocess.run([art_jdk.tool("javac"), "--release", "17", "-cp", ROOT / "work/art-plugin-api.jar", "-d", folder / "classes",
                    folder / "SandboxProbe.java"], check=True)
    plugin = folder / "probe.jar"
    with zipfile.ZipFile(plugin, "w") as jar:
        jar.writestr("META-INF/apksim-plugin.properties", "api=1\nid=sandboxprobe\nclass=check.SandboxProbe\nlasting=false\n")
        jar.write(folder / "classes/check/SandboxProbe.class", "check/SandboxProbe.class")

    probes = {"options": ("r", ROOT / "art/jvm.options"), "tcp": ("t", b.port), "ssh": ("r", b.home / ".ssh/id"),
              "config": ("r", b.home / ".config/apksim/NOTES.md"), "account": ("d", pwd.getpwuid(os.getuid()).pw_dir),
              "slot": ("r", b.state / "cache/art-data/pkg-other.app/alpha-0.bin"),
              "default-slot": ("r", b.state / "cache/data/other.app/default/prefs.xml"),
              "w-home": ("w", b.home / "new"), "w-options": ("w", ROOT / "art/jvm.options"), "w-jar": ("w", ROOT / "work/art.jar"),
              "w-cds": ("w", b.state / "cache/cds/art.jsa"), "w-slot": ("w", b.state / "cache/art-data/pkg-other.app/alpha-0.bin"),
              "unix": ("u", b.link / "s")}
    def environment(cases):
        return {"APKSIM_PROBES": "\n".join(f"{label}|{kind}|{target}" for label, (kind, target) in cases.items())}

    env = environment(probes)

    def native(*options):
        cases = {**probes, "lsopen": ("l", "-")}
        with Instance(b, "--allow-native", *options, apk=apk, env=environment(cases)) as app:
            app.ok("open gapsfixture://syscall")
        check("gapsfixture: syscall returned 7" in app.log, app.log[-1500:])
        return answers(app.log, cases)

    judge("an app's native method", native(), native("--no-sandbox"), {"options", "tcp"})
    judge("an app's native method, --no-network", native("--no-network"), native("--no-sandbox"), {"options"})

    def java(*options):
        run = b.run("--plugin", plugin, *options, env=env)
        check(run.returncode == 0, run.stderr[-1500:])
        return answers(run.stderr, probes)

    judge("Java in the engine's process, --no-network", java("--no-network"), java("--no-network", "--no-sandbox"), {"options"})
    judge("Java in the engine's process, replay", java("--network", "replay", b.home / "replay.har"),
          java("--network", "replay", b.home / "replay.har", "--no-sandbox"), {"options"})
    for flags in (("--no-network", "--no-sandbox"), ("--network", "replay", b.home / "replay.har")):
        run = b.run("--allow-native", *flags, apk=apk, env=env)
        check(run.returncode == 2 and "host" in run.stderr and "probe " not in run.stderr, run.stderr)
    print("ok   host JNI rejected for replay launches, and for offline ones without the sandbox")
    # A host build needs the opt-in: without it the method has no code to run.
    with Instance(b, apk=apk, env=env, fails=True) as app:
        app.send("open gapsfixture://syscall")
    check("probe " not in app.log and app.code == 10, (app.code, app.log[-800:]))
    print("ok   no host JNI without --allow-native")
    arm = ROOT / "testapks/arm64-fixture/arm64-fixture.apk"
    run = b.run("--allow-native", "--translate-arm64", "--no-network", apk=arm)
    check(run.returncode == 0 and "interpreting ARM64" in run.stderr and "first-frame" in run.stderr, run.stderr[-1500:])
    print("ok   offline ARM64 translation")
    run = b.run("--no-native", apk=arm)
    check("ARM64 Android libraries" not in run.stderr and "--no-native keeps them out" in run.stderr, run.stderr[-1500:])
    print("ok   --no-native")
    if platform.machine() == "arm64":
        for options in ((), ("--no-sandbox",)):
            run = b.run("--allow-native", *options, apk=arm)
            check(run.returncode == 0 and "running ARM64 Android libraries natively" in run.stderr and "first-frame" in run.stderr
                  and ("inside the sandbox" in run.stderr) == (not options), run.stderr[-1500:])
        # Without the option too, but never outside the sandbox.
        for options, way in ((), "natively, with this account's access to the host, inside the sandbox"), (("--no-sandbox",), "interpreting ARM64"):
            run = b.run(*options, apk=arm)
            check(run.returncode == 0 and way in run.stderr and "first-frame" in run.stderr, run.stderr[-1500:])
        print("ok   ARM64 Android libraries on the processor, in the sandbox and, when asked for, without it")
        check_android_library(b, arm, folder, probes)
    check_standby(b, apk, cases={**probes, "lsopen": ("l", "-")}, environment=environment)


def check_android_library(b, arm, folder, probes):
    sdk = Path(os.environ.get("ANDROID_HOME") or Path(pwd.getpwuid(os.getuid()).pw_dir) / "Library/Android/sdk")
    compilers = sorted(sdk.glob("ndk/*/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android29-clang"))
    if not compilers:
        print("skip an Android library's own system calls: no NDK")
        return
    cases = {label: case for label, case in probes.items() if case[0] != "u"}
    targets = " ".join(f"TARGET('{kind}', {json.dumps('' if kind == 't' else str(target))}, {target if kind == 't' else 0})"
                       for kind, target in cases.values())
    (folder / "targets.h").write_text("#define TARGETS " + targets + "\n")
    (folder / "android.c").write_text(ANDROID)
    apk = folder / "android.apk"
    with zipfile.ZipFile(arm) as src:
        (folder / "liboffset.so").write_bytes(src.read("lib/arm64-v8a/liboffset.so"))
        subprocess.run([compilers[-1], "-O1", "-ffreestanding", "-fPIC", "-shared", "-nostdlib", "-fno-stack-protector",
                        "-Wl,-z,max-page-size=16384", "-Wl,-soname,libsensor.so", folder / "android.c", "-L", folder, "-loffset",
                        "-o", folder / "libsensor.so"], check=True)
        with zipfile.ZipFile(apk, "w") as dst:
            for item in src.infolist():
                dst.writestr(item, (folder / "libsensor.so").read_bytes() if item.filename.endswith("/libsensor.so") else src.read(item))

    def native(*options):
        with Instance(b, "--allow-native", *options, apk=apk) as app:
            shown = re.search(r'text="([yn]+) total 816 arm64-v8a"', app.ok("nodes"))
        check(shown and len(shown[1]) == len(cases) and "libraries natively" in app.log, app.log[-1500:])
        return {label: "ok" if c == "y" else "refused" for label, c in zip(cases, shown[1])}

    judge("an Android library's own macOS system calls", native(), native("--no-sandbox"), {"options", "tcp"})
    judge("an Android library's own macOS system calls, --no-network", native("--no-network"), native("--no-sandbox"), {"options"})


class Instance:
    """A launch with a control connection."""
    def __init__(self, b, *options, apk=KEYBOARD, env=None, fails=False, cwd=None):
        self.fails, self.log = fails, ""
        self.file = tempfile.TemporaryFile("w+")
        self.process = subprocess.Popen([ROOT / "apksim", "--engine", "art", "--headless", "--control", "auto", "--timeout", "100",
                                         *options, apk], env={**b.env, **(env or {})}, cwd=cwd or b.home, stdout=self.file, stderr=self.file)

    def read(self):
        # Reading must not move the child's write offset.
        fd = self.file.fileno()
        self.log = os.pread(fd, os.fstat(fd).st_size, 0).decode(errors="replace")
        return self.log

    def __enter__(self):
        while "] first-frame" not in self.read():
            try:
                self.process.wait(0.05)
            except subprocess.TimeoutExpired:
                continue
            raise AssertionError(self.read()[-2000:])
        self.socket = socket.create_connection(("127.0.0.1", int(re.search(r"control port (\d+)", self.log)[1])), 60)
        self.stream = self.socket.makefile("rw", encoding="utf-8")
        return self

    def send(self, line):
        self.stream.write(line + "\n")
        self.stream.flush()
        return self.stream.readline().strip()

    def ok(self, line):
        answer = self.send(line)
        check(answer and not answer.startswith("error"), (line, answer, self.read()[-1500:]))
        return answer

    def __exit__(self, kind, *_):
        try:
            if kind is None and not self.fails:
                self.ok("quit")
            self.code = self.process.wait(30)
        finally:
            if self.process.poll() is None:
                self.process.kill()
                self.process.wait()
            self.read()
            self.socket.close()
            self.file.close()
        if kind is None and not self.fails:
            check(self.code == 0, (self.code, self.log[-2000:]))


class Standbys:
    """Standbys of this test's own state folder, their sockets in its short folder."""
    def __init__(self, b, extra=None):
        self.b = b
        self.env = {**b.env, "TMPDIR": str(b.link), "APKSIM_STANDBY": "1", "APKSIM_COLD_WHY_LOG": "1", **(extra or {})}

    def names(self, flags):
        """The socket's path, and the lines a launch leaves nothing of."""
        out = subprocess.run([ROOT / "work/runtime/apksim-client", "sock", f"{ROOT}:{self.b.state}", flags], env=self.env,
                             capture_output=True, text=True, check=True).stdout.strip()
        return Path(out), Path(out + ".pid"), Path(out + ".log")

    def spawn(self, *flags):
        for flag in flags:
            subprocess.run([ROOT / "apksim", "--spawn-standby", flag, "1"], env=self.env, check=True, timeout=20)
        for flag in flags:
            self.wait(flag)

    def wait(self, flag):
        sock, pid, log = self.names(flag)
        for _ in range(400):
            if sock.exists() and log.exists() and "standby: ready" in log.read_text(errors="replace"):
                return int(pid.read_text())
            time.sleep(0.05)
        raise AssertionError(f"standby {flag} did not start: {log.read_text(errors='replace')[-1500:] if log.exists() else 'no log'}")


def alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False


def check_standby(b, apk, cases, environment):
    """A launch that a waiting JVM takes has the sandbox, the output and the exit code of a cold one."""
    socket_folder = b.link
    cases = {**cases, "apk": ("r", apk), "w-names": ("w", socket_folder / "new"), "standby": ("u", "")}
    warm = Standbys(b)
    # The probes' native code would connect to the standby waiting for the next launch.
    cases["standby"] = ("u", warm.names("a")[0])
    warm.env.update(environment(cases))
    try:
        warm.spawn("acj", "ascj", "ac", "a")
        found = {}
        for flag, options in (("acj", ()), ("ascj", ("--no-sandbox",))):
            pid = warm.wait(flag)
            with Instance(b, "--allow-native", *options, apk=os.path.relpath(apk, b.link), env=warm.env, cwd=b.link) as app:
                check("cold launch" not in app.log, app.log[-1500:])
                check(app.process.pid != pid and alive(pid), "the standby did not take the launch")
                info = (b.state / f"tmp/{pid}/launch.info").read_text()
                check(f"apk={b.link}/{os.path.relpath(apk, b.link)}\n" in info, info)
                app.ok(f"shot warm{flag}.png")  # in the folder the launch was typed in
                check((b.link / f"warm{flag}.png").stat().st_size > 1000, "no picture")
                app.ok("open gapsfixture://syscall")
            check(not alive(pid), "the instance outlived its launch")
            if not options:
                check(not (b.state / f"tmp/{pid}").exists(), "the scratch folder was left")
            check(all("cold launch" not in line for line in app.log.splitlines()), app.log[-800:])
            found[flag] = answers(app.log, cases)
            (b.link / "new").unlink(missing_ok=True)
        judge("an app's native method in a warm launch", found["acj"], found["ascj"], {"options", "tcp"})
        # The app's crash, a refused option value and a killed launcher, as in a cold launch.
        with Instance(b, apk=apk, env=warm.env, fails=True) as app:
            app.send("open gapsfixture://syscall")
        check("cold launch" not in app.log and "art: app exception" in app.log and app.code == 10, (app.code, app.log[-800:]))
        results = []
        for env in (warm.env, None):
            run = b.run("--activity", ".Missing", env=env)
            results.append((run.returncode, run.stdout, run.stderr.replace("[apksim] experimental art engine", "")))
        check(results[0] == results[1] and results[0][0] == 2, results)
        pid = warm.wait("ac")  # the one started after the crash
        app = Instance(b, env=warm.env)
        with app:
            check("cold launch" not in app.log, app.log[-800:])
            app.fails = True
            app.process.kill()
        for _ in range(100):
            if not alive(pid):
                break
            time.sleep(0.05)
        check(not alive(pid), "the instance outlived its killed launcher")
        # What a standby's sandbox does not cover starts cold and leaves it alone.
        pid = warm.wait("a")
        run = b.run("--shot", b.link / "cold.png", env=warm.env)
        check(run.returncode == 0 and (b.link / "cold.png").exists() and alive(pid), run.stderr[-800:])
        check(warm.names("a")[0].exists(), "a cold launch took the standby")
        run = b.run("--renderer", "software", env=warm.env)
        check(run.returncode == 0 and alive(pid) and warm.names("a")[0].exists(), "a software launch took a standby that may write shaders")
    finally:
        # Refills wait up to 3 s before they claim their names.
        time.sleep(3.5)
        stopped = subprocess.run([ROOT / "apksim", "--stop-standbys"], env=warm.env, capture_output=True, text=True, timeout=60)
    check(stopped.returncode == 0 and "stopped standby" in stopped.stdout, stopped)
    left = [p.name for p in b.link.iterdir() if p.name.endswith((".sock", ".pid"))]
    check(not left, left)
    print("ok   warm launches: folder, exit codes, clean-up, a killed launcher and --stop-standbys")


def check_test_standby(b):
    """An instrumentation run in a waiting JVM reports and exits as a cold one, and its test APK is the one named."""
    app = ROOT / "testapks/manifest-fixture/manifest-fixture.apk"
    tests = b.link / "tests.apk"  # a relative name in the folder of the launch, which the standby never sees
    shutil.copy(app.with_name("manifest-fixture-test.apk"), tests)
    warm = Standbys(b)
    suite = "dev.apksim.manifestfixture.ClassRuleArgumentsTest"

    def run(env, *options, apk=app):
        run = subprocess.run([ROOT / "apksim", "--engine", "art", "--headless", "--instrument", "tests.apk", *options, apk],
                             cwd=b.link, env=env, capture_output=True, text=True, timeout=60)
        cold = "cold launch" in run.stderr
        said = [line for line in run.stdout.splitlines() if not line.startswith("Time: ")]
        return cold, (run.returncode, said)

    try:
        for name, options, code in (("passes", ("-e", "class", suite, "-e", "fixture", "given"), 0),
                                    ("fails", ("-e", "class", suite, "-e", "fixture", "wrong"), 1),
                                    ("lists", ("-e", "log", "true"), 0),
                                    ("does not exist", ("-e", "class", "no.Such"), 2)):
            _, expected = run(b.env, *options)
            check(expected[0] == code, (name, expected))
            warm.spawn("at")
            pid = warm.wait("at")
            cold, got = run(warm.env, *options)
            check(not cold, f"a test that {name}: the standby did not take the run")
            check(got == expected, f"a test that {name}: {got} instead of {expected}")
            check(not alive(pid) and not (b.state / f"tmp/{pid}").exists(), "the instance or its scratch folder was left")
            # The client starts the next one after 2 s.
        warm.wait("at")
        # Runs with outputs outside the default storage start cold, and leave it waiting.
        for options in (("--bundles", "reports"), ("--test-outputs", "results")):
            before = warm.wait("at")
            run(warm.env, "-e", "log", "true", *options)
            check(alive(before) and warm.names("at")[0].exists(), f"{options[0]} took the standby")
    finally:
        time.sleep(3.5)
        subprocess.run([ROOT / "apksim", "--stop-standbys"], env=warm.env, capture_output=True, timeout=60)
    left = [p.name for p in b.link.iterdir() if p.name.endswith((".sock", ".pid"))]
    check(not left, left)
    print("ok   warm instrumentation runs: reports, exit codes, the test APK, clean-up")


def check_repro(b):
    # A saved opt-out was ignored. It must never become a typed opt-out in the generated command.
    config = b.base / "saved"
    # Option-shaped values cannot be stripped separately. Dropping --pooled would shift --no-sandbox.
    b.file(config / "defaults.conf", b"--no-sandbox\n--locale --pooled\n--locale --no-sandbox\n--locale en-US\n")
    env = {**b.env, "APKSIM_CONFIG_DIR": str(config), "APKSIM_NO_DEFAULTS": ""}
    app = ROOT / "testapks/manifest-fixture/manifest-fixture.apk"
    out = b.home / "test bundles"
    run = subprocess.run([ROOT / "apksim", "--headless", "--engine", "art", "--no-network", "--instrument",
                          app.with_name("manifest-fixture-test.apk"), "--bundles", out, "-e", "fixture", "wrong",
                          "-e", "class", "dev.apksim.manifestfixture.ClassRuleArgumentsTest", app],
                         cwd=b.home, env=env, capture_output=True, text=True, timeout=60)
    scripts = list(out.glob("*/*/repro.sh"))
    check(run.returncode == 1 and scripts and "a saved --no-sandbox is ignored" in run.stderr,
          f"saved opt-out test: {run.stdout[-400:]} {run.stderr[-400:]}")
    b.file(config / "defaults.conf", b"--not-a-real-option\n")
    for script in scripts:
        probe = f"if {appends(b.home / 'forbidden')}; then exit 1; fi; echo protected"
        replay = subprocess.run([script], env={**env, "APKSIM_SANDBOX_TEST": probe},
                                capture_output=True, text=True, timeout=30)
        check(replay.returncode == 0 and "protected" in replay.stdout, f"unsafe replay: {replay.stderr}")
    print("ok   replay ignores changed defaults and keeps its original sandbox")


def check_features(b, compose):
    before = set((b.state / "tmp").iterdir())  # the shells above leave theirs
    # From a folder that the engine may not read, with relative names.
    run = b.run("--no-network", "--shot", "new folder/first.png", apk="app.apk")
    check(run.returncode == 0 and (b.home / "new folder/first.png").read_bytes()[:4] == b"\x89PNG", run.stderr[-1500:])
    check(set((b.state / "tmp").iterdir()) == before, "the launch left its scratch folder")
    print("ok   relative names in a denied folder, --shot, and nothing left behind")

    run = b.run("--allow-native", "--network", "replay", b.home / "replay.har")
    check(run.returncode == 2 and set((b.state / "tmp").iterdir()) == before, "a rejected launch left scratch data")
    # A diagnostic such as a stale CDS archive warning must not become part of the package name.
    for env in ({}, {"JAVA_TOOL_OPTIONS": "-Xlog:cds=info:stdout"}):
        run = b.run("--no-network", "--data-slots", "alpha", env=env)
        check(run.returncode == 0 and (b.state / SLOTS / "alpha-0.bin").stat().st_size, run.stderr[-1500:])
    print("ok   a data slot written and read again")

    with Instance(b, "--no-network") as app:
        check(re.search(r"footprintMb=[1-9]", app.ok("stats")), "no footprint")
        app.ok(f"shot {b.state / 'screenshots/shot.png'}")
        answer = app.send("shot denied.png")
        check(answer.startswith("error") and "sandbox" in answer, answer)
        check((b.state / "tmp" / str(app.process.pid) / "control.port").is_file(), "no control.port")
    print("ok   control, stats and shot")

    if not (ROOT / "work/runtime/libwebview.dylib").is_file():
        print("skip offline WebView: no work/runtime/libwebview.dylib (scripts/build-native.sh)")
    elif not compose.is_file():
        print(f"skip offline WebView: no {compose}")
    else:
        # Keep the WebView attached while WebKit starts. The gaps fixture drops its only
        # reference right after loadData, so GC can clean up the page before its callback.
        try:
            with Instance(b, "--webview", "offline", "--no-network", "--activity",
                          "dev.apksim.composeapp.WebViewActivity", apk=compose) as app:
                app.ok("settle 30000")
                nodes = app.ok("nodes")
                check("page: started finished" in nodes and "title: apksim WebView, progress 100" in nodes
                      and "evaluate: [" in nodes, (nodes, app.read()[-1500:]))
            print("ok   offline WebView loaded the page and ran JavaScript")
        except AssertionError as failure:
            if "logged-in macOS session" not in str(failure):
                raise
            print("skip offline WebView: no logged-in session")

    if compose.is_file():
        with Instance(b, "--no-network", apk=compose) as app:
            for step in ("tap-text Trips", "tap-text Rename"):
                app.ok(step)
                app.ok("settle 2000")
            check("Roman vacation" in app.ok("nodes"), "the renamed trip is not in the database")
        print("ok   Compose and SQLite")
    else:
        print(f"skip Compose and SQLite: no {compose}")


def check_release(b):
    """An installed release: read-only, with a class archive that the launcher makes before it enters the sandbox."""
    release = b.base / "release"
    for folder in ("work/runtime", "scripts", "art"):
        (release / folder).mkdir(parents=True)
    for file in ("apksim", "scripts/art-jdk.sh", "scripts/art-sandbox.sh", "work/art.jar", *("art/" + p.name for p in (ROOT / "art").glob("*.options"))):
        shutil.copy2(ROOT / file, release / file)
    b.file(release / "work/release", b"9.9.9\n")
    (release / "work/jre").symlink_to(art_jdk.home())
    subprocess.run([art_jdk.tool("java"), "-XX:TieredStopAtLevel=1", "-Dapksim.art.classListOnly=true", "-cp", release / "work/art.jar",
                    "dev.apksim.art.ClassArchive", release / "art/jvm.options", KEYBOARD], check=True, stdout=subprocess.DEVNULL, timeout=90)
    subprocess.run(["chmod", "-R", "a-w", release], check=True)
    try:
        env = {"JAVA_TOOL_OPTIONS": "-Xlog:class+load=info", "APKSIM_NO_TRAIN": "1", "APKSIM_JDK": ""}
        archive = b.state / "cache/cds/art.jsa"
        archive.unlink()
        made = []
        for _ in range(2):
            run = b.run("--no-network", launcher=release / "apksim", env=env)
            log = run.stdout + run.stderr
            check(run.returncode == 0 and "art.Main source: shared objects file" in log, (run.returncode, run.stderr[-1500:]))
            made.append((archive.stat().st_ino, archive.stat().st_mtime_ns))
        check(made[0] == made[1], "the second launch made the archive again")
        # The same files with the owner's right to write: the sandbox refuses, not their mode.
        subprocess.run(["chmod", "-R", "u+w", release, archive], check=True)
        acts = {"launcher": appends(release / "apksim"), "options": appends(release / "art/jvm.options"), "archive": appends(archive),
                "stamp": appends(b.state / "cache/cds/art.jsa.root")}
        more = {"launcher": release / "apksim"}
        judge("an installed release", b.shell(acts, **more), b.shell(acts, "--no-sandbox", **more))
        judge("control cannot write into an install under a temporary folder",
              b.shell({"png": appends(release / "x.png")}, "--control", "auto", **more),
              b.shell({"png": appends(release / "x.png")}, "--control", "auto", "--no-sandbox", **more))
        run = b.run("--shot", release / "x.png", env={"APKSIM_SANDBOX_TEST": "echo started"}, **more)
        check(run.returncode == 2 and "own files" in run.stderr, run.stderr)
        print("ok   the class archive made on the first launch of a read-only install and used by both")
    finally:
        subprocess.run(["chmod", "-R", "u+w", release], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compose-apk", type=Path, default=ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk")
    args = parser.parse_args()
    if platform.system() != "Darwin":
        print("art-sandbox-check: macOS only, skipped")
        return
    check((ROOT / "work/art.jar").is_file(), "no work/art.jar: run scripts/build-art.sh")
    with tempfile.TemporaryDirectory(prefix="art sandbox ") as tmp:
        b = Bench(Path(tmp).resolve())
        try:
            check_shell(b)
            check_outputs(b)
            check_terminal(b)
            check_app(b)
            check_test_standby(b)
            check_repro(b)
            check_features(b, args.compose_apk.resolve())
            check_release(b)
        finally:
            b.close()
    print("ART sandbox checks passed")


if __name__ == "__main__":
    sys.exit(main())
