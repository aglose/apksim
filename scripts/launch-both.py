#!/usr/bin/env python3
"""Launch an Android APK and an iOS bundle (.ipa/.app/.app.zip) together with independent control ports.

Usage:
  python3 scripts/launch-both.py --headless APP.apk APP.ipa

Both instances launch concurrently, announce their independent control ports:
  [apksim] android control=<PORT>
  [apksim] ios control=<PORT>
If either fails to start or exits with a non-zero status, the sibling is torn down cleanly
and this command exits non-zero. SIGINT/SIGTERM shuts both instances down together.
"""
from __future__ import annotations

import errno
import json
import os
import re
import signal
import socket
import subprocess
import sys
import threading
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CONTROL_RE = re.compile(r"\[apksim\]\s+control port (\d+)")

ANDROID_EXTS = (".apk", ".apks", ".xapk", ".apkm")
IOS_EXTS = (".ipa", ".app", ".app.zip")

SHARED_FLAGS = {"--headless", "--fresh", "--no-network", "--exit-after-first-frame"}
SHARED_VALUES = {
    "--appearance",
    "--locale",
    "--timezone",
    "--location",
    "--max-fps",
    "--permissions",
    "--biometrics",
    "--timeout",
    "--window",
    "--control-bind",
    "--control-token-file",
}
IOS_VALUES = {
    "--ios-backend",
    "--ios-profile",
    "--ios-keep",
    "--ios-device",
    "--ios-udid",
    "--ios-device-set",
    "--ios-net-proxy",
    "--ios-ca-cert",
}
ANDROID_FLAGS = {
    "--no-sandbox",
    "--no-autofill",
    "--soft-keyboard",
    "--no-relaunch-on-exit",
    "--no-activity",
    "--float-on-top",
    "--netrc",
    "--move-shared-data",
}
ANDROID_VALUES = {
    "--adb",
    "--device",
    "--activity",
    "--font-scale",
    "--engine",
    "--data-slots",
    "--network-profile",
    "--network-host",
    "--prop",
    "--setting",
    "--build",
    "--feature",
    "--debug",
    "--jvm",
    "--peer",
    "--rec",
    "--ui-inspect",
    "--status-bar",
    "--nav-bar",
    "--bluetooth",
    "--camera",
    "--video",
    "--audio",
    "--clock",
    "--anim-scale",
    "--serial",
    "--wifi",
    "--cellular",
    "--wifi-signal",
    "--sdcard-file",
    "--data-file",
}


def usage() -> str:
    return (
        "Usage: python3 scripts/launch-both.py [options] APP.apk APP.ipa\n"
        "Launches one Android target (.apk/.apks/.xapk/.apkm) and one iOS target (.ipa/.app/.app.zip) together.\n\n"
        "Paired options:\n"
        "  --android-control PORT|auto   Control port for Android (default: auto)\n"
        "  --ios-control PORT|auto       Control port for iOS (default: auto)\n"
        "  --metro [HOST:]PORT           Forward React Native Metro (maps Android 10.0.2.2 to host loopback; default 127.0.0.1:8081)\n"
        "  --android-arg ARG             Pass an extra argument only to Android (repeatable)\n"
        "  --ios-arg ARG                 Pass an extra argument only to iOS (repeatable)\n"
        "  --json                        Emit JSON ready line with both ports and PIDs\n"
        "Shared options (--headless, --fresh, --appearance, --locale, --timezone, --location,\n"
        "--max-fps, --permissions, --biometrics, --timeout, --no-network, --exit-after-first-frame)\n"
        "go to both; --ios-* options go to iOS; Android options go to Android.\n"
    )


def classify_target(path: str) -> str | None:
    low = path.rstrip("/").lower()
    if any(low.endswith(ext) for ext in IOS_EXTS):
        return "ios"
    if any(low.endswith(ext) for ext in ANDROID_EXTS):
        return "android"
    return None


def parse_args(argv: list[str]):
    android_args: list[str] = []
    ios_args: list[str] = []
    android_ctrl = "auto"
    ios_ctrl = "auto"
    android_target = None
    ios_target = None
    exit_after_first_frame = False
    as_json = False
    timeout_sec = 0
    metro = None

    i = 0
    while i < len(argv):
        a = argv[i]
        if a in ("-h", "--help"):
            sys.stdout.write(usage())
            sys.exit(0)
        if a == "--json":
            as_json = True
            i += 1
            continue
        if a == "--metro":
            # Optional [HOST:]PORT; omitted maps Android's 10.0.2.2 -> 127.0.0.1 preserving ports.
            nxt = argv[i + 1] if i + 1 < len(argv) else ""
            if nxt and not nxt.startswith("-") and classify_target(nxt) is None and re.fullmatch(r"(?:[^:\s]+:)?\d{1,5}", nxt):
                metro = nxt if ":" in nxt else f"127.0.0.1:{nxt}"
                i += 2
            else:
                metro = "127.0.0.1"
                i += 1
            continue
        if a == "--android-control":
            if i + 1 >= len(argv):
                raise ValueError("--android-control needs a port or 'auto'")
            android_ctrl = argv[i + 1]
            i += 2
            continue
        if a == "--ios-control":
            if i + 1 >= len(argv):
                raise ValueError("--ios-control needs a port or 'auto'")
            ios_ctrl = argv[i + 1]
            i += 2
            continue
        if a == "--control":
            if i + 1 >= len(argv):
                raise ValueError("--control needs 'auto' (or pass --android-control and --ios-control)")
            val = argv[i + 1]
            if val != "auto":
                raise ValueError(
                    "paired launches need independent ports: use --control auto, or --android-control PORT and --ios-control PORT"
                )
            android_ctrl = "auto"
            ios_ctrl = "auto"
            i += 2
            continue
        if a == "--android-arg":
            if i + 1 >= len(argv):
                raise ValueError("--android-arg needs a value")
            android_args.append(argv[i + 1])
            i += 2
            continue
        if a == "--ios-arg":
            if i + 1 >= len(argv):
                raise ValueError("--ios-arg needs a value")
            ios_args.append(argv[i + 1])
            i += 2
            continue
        if a in SHARED_FLAGS:
            if a == "--exit-after-first-frame":
                exit_after_first_frame = True
            android_args.append(a)
            ios_args.append(a)
            i += 1
            continue
        if a in SHARED_VALUES:
            if i + 1 >= len(argv):
                raise ValueError(f"{a} needs a value")
            if a == "--timeout":
                try:
                    timeout_sec = int(argv[i + 1])
                except ValueError as exc:
                    raise ValueError(f"--timeout takes whole seconds, got {argv[i + 1]!r}") from exc
            android_args += [a, argv[i + 1]]
            ios_args.append(f"{a}={argv[i + 1]}") if argv[i + 1].startswith("-") else ios_args.extend([a, argv[i + 1]])
            i += 2
            continue
        if a in IOS_VALUES:
            if i + 1 >= len(argv):
                raise ValueError(f"{a} needs a value")
            ios_args += [a, argv[i + 1]]
            i += 2
            continue
        if a in ANDROID_FLAGS:
            android_args.append(a)
            i += 1
            continue
        if a in ANDROID_VALUES:
            if i + 1 >= len(argv):
                raise ValueError(f"{a} needs a value")
            android_args += [a, argv[i + 1]]
            i += 2
            continue
        if a.startswith("-"):
            raise ValueError(f"unknown option {a} (use --android-arg or --ios-arg to forward platform-specific flags)")

        kind = classify_target(a)
        if kind == "android":
            if android_target is not None:
                raise ValueError(f"two Android targets given: {android_target} and {a}")
            android_target = a
        elif kind == "ios":
            if ios_target is not None:
                raise ValueError(f"two iOS targets given: {ios_target} and {a}")
            ios_target = a
        else:
            raise ValueError(f"unrecognized target {a!r}: pass one Android (.apk) and one iOS (.ipa/.app/.app.zip) bundle")
        i += 1

    if not android_target or not ios_target:
        missing = "an Android (.apk)" if not android_target else "an iOS (.ipa/.app/.app.zip)"
        raise ValueError(f"apksim both requires both an Android and an iOS target (missing {missing})")
    for port in (android_ctrl, ios_ctrl):
        if port != "auto" and not (port.isascii() and port.isdigit() and 1 <= int(port) <= 65535):
            raise ValueError("control port must be auto or 1 to 65535")
    if android_ctrl != "auto" and ios_ctrl != "auto" and int(android_ctrl) == int(ios_ctrl):
        raise ValueError(f"--android-control and --ios-control must be different ports (both were {android_ctrl})")

    if metro:
        if ":" in metro:
            host, _, port_s = metro.rpartition(":")
            # For default 127.0.0.1:8081 (or host-only 127.0.0.1), preserve the app's port so other
            # dev APIs on 10.0.2.2:<other-port> are not redirected onto Metro.
            if host in ("127.0.0.1", "localhost") and port_s == "8081":
                android_args += ["--network-host", "10.0.2.2=127.0.0.1"]
            else:
                android_args += ["--network-host", f"10.0.2.2={host}:{port_s}"]
                if host not in ("127.0.0.1", "localhost"):
                    android_args += ["--network-host", f"localhost={host}:{port_s}"]
        else:
            android_args += ["--network-host", f"10.0.2.2={metro}"]

    return {
        "android_target": android_target,
        "ios_target": ios_target,
        "android_ctrl": android_ctrl,
        "ios_ctrl": ios_ctrl,
        "android_args": android_args,
        "ios_args": ios_args,
        "exit_after_first_frame": exit_after_first_frame,
        "json": as_json,
        "timeout_sec": timeout_sec,
        "metro": metro,
    }


class Child:
    def __init__(self, name: str, cmd: list[str], fixed_port: int | None = None):
        self.name = name
        self.cmd = cmd
        self.fixed_port = fixed_port
        self.proc: subprocess.Popen | None = None
        self.port: int | None = None
        self.tail: list[str] = []
        self._lock = threading.Lock()
        self.ready_ev = threading.Event()
        self._thread: threading.Thread | None = None

    def command(self, sock, command):
        with sock.makefile("rb") as replies:
            if "--control-token-file" in self.cmd:
                path = self.cmd[self.cmd.index("--control-token-file") + 1]
                with open(path, "rb") as f:
                    token = f.read().strip()
                sock.sendall(b"auth " + token + b"\n")
                if replies.readline(64).strip() != b"ok":
                    return False
            sock.sendall(command + b"\n")
            return command == b"quit" or replies.readline(64).strip() == b"pong"

    def probe_fixed_port(self):
        if self.port is not None or self.fixed_port is None or not self.alive():
            return
        try:
            with socket.create_connection(("127.0.0.1", self.fixed_port), timeout=0.2) as s:
                s.settimeout(0.3)
                if self.command(s, b"ping"):
                    self.port = self.fixed_port
                    self.ready_ev.set()
        except OSError:
            pass

    def start(self):
        self.proc = subprocess.Popen(
            self.cmd,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            bufsize=1,
            start_new_session=True,
        )
        self._thread = threading.Thread(target=self._pump, daemon=True)
        self._thread.start()

    def _pump(self):
        assert self.proc is not None and self.proc.stdout is not None
        for line in self.proc.stdout:
            text = line.rstrip("\n")
            with self._lock:
                self.tail.append(text)
                if len(self.tail) > 25:
                    self.tail = self.tail[-25:]
            m = CONTROL_RE.search(text)
            if m and self.port is None:
                self.port = int(m.group(1))
                self.ready_ev.set()
            sys.stderr.write(f"[{self.name}] {text}\n")
            sys.stderr.flush()
        self.ready_ev.set()

    def alive(self) -> bool:
        return self.proc is not None and self.proc.poll() is None

    def poll(self) -> int | None:
        return None if self.proc is None else self.proc.poll()

    def last_lines(self, n: int = 5) -> str:
        with self._lock:
            return " | ".join(self.tail[-n:])

    def stop(self):
        if self.proc is None or self.proc.poll() is not None:
            return
        if self.port is not None:
            try:
                with socket.create_connection(("127.0.0.1", self.port), timeout=1.0) as s:
                    self.command(s, b"quit")
            except OSError:
                pass
        try:
            self.proc.wait(timeout=3.0)
            return
        except subprocess.TimeoutExpired:
            pass
        for sig, wait in ((signal.SIGTERM, 4.0), (signal.SIGKILL, 2.0)):
            if self.proc.poll() is not None:
                return
            try:
                os.killpg(self.proc.pid, sig)
            except ProcessLookupError:
                return
            try:
                self.proc.wait(timeout=wait)
                return
            except subprocess.TimeoutExpired:
                pass


def main(argv: list[str]) -> int:
    # An explicit override can be a single dispatcher. In a checkout each
    # simulator owns its launcher and runtime.
    launcher = os.environ.get("APKSIM_LAUNCHER")
    android_entry = os.path.join(ROOT, "bin", "apksim")
    if not os.path.isfile(android_entry) and os.path.isfile(os.path.join(ROOT, "apksim")):
        android_entry = os.path.join(ROOT, "apksim")
    apk_launcher = os.environ.get("APKSIM_ANDROID_LAUNCHER") or launcher or os.path.realpath(android_entry)
    ipa_launcher = os.environ.get("APKSIM_IOS_LAUNCHER") or launcher or os.path.realpath(os.path.join(ROOT, "ipasim", "ipasim"))
    try:
        cfg = parse_args(argv)
    except ValueError as e:
        sys.stderr.write(f"[apksim both] error: {e}\n")
        return 2

    for label, path in (("Android", cfg["android_target"]), ("iOS", cfg["ios_target"])):
        if not os.path.exists(path):
            sys.stderr.write(f"[apksim both] error: {label} target does not exist: {path}\n")
            return 2

    for binary in (apk_launcher, ipa_launcher):
        if not os.path.isfile(binary) or not os.access(binary, os.X_OK):
            sys.stderr.write(f"Missing executable launcher: {binary}\n")
            return 2
    android_cmd = [apk_launcher, "--control", cfg["android_ctrl"], *cfg["android_args"], cfg["android_target"]]
    ios_cmd = [ipa_launcher, "--control", cfg["ios_ctrl"], *cfg["ios_args"], cfg["ios_target"]]

    a_fixed = int(cfg["android_ctrl"]) if cfg["android_ctrl"].isdigit() and int(cfg["android_ctrl"]) > 0 else None
    i_fixed = int(cfg["ios_ctrl"]) if cfg["ios_ctrl"].isdigit() and int(cfg["ios_ctrl"]) > 0 else None
    android = Child("android", android_cmd, fixed_port=a_fixed)
    ios = Child("ios", ios_cmd, fixed_port=i_fixed)
    children = (android, ios)
    # Never probe or stop an instance already using one of the requested ports.
    for child in children:
        if child.fixed_port:
            try:
                address = ("127.0.0.1", child.fixed_port)
                # A wildcard listener can coexist with a more specific bind on macOS.
                # Check it without sending any commands, then allow a recently closed port.
                with socket.socket() as listener:
                    listener.settimeout(0.3)
                    if listener.connect_ex(address) != errno.ECONNREFUSED:
                        raise OSError(errno.EADDRINUSE, "port already in use")
                with socket.socket() as probe:
                    probe.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                    probe.bind(address)
            except OSError as exc:
                sys.stderr.write(f"[apksim both] {child.name} port {child.fixed_port} unavailable: {exc}\n")
                return 2

    stopping = threading.Event()
    caught_sig = [0]

    def on_signal(signum, _frame):
        caught_sig[0] = signum
        stopping.set()

    signal.signal(signal.SIGINT, on_signal)
    signal.signal(signal.SIGTERM, on_signal)
    if hasattr(signal, "SIGHUP") and signal.getsignal(signal.SIGHUP) != signal.SIG_IGN:
        signal.signal(signal.SIGHUP, on_signal)

    try:
        android.start()
        ios.start()

        if cfg["exit_after_first_frame"]:
            while not stopping.is_set():
                a_rc, i_rc = android.poll(), ios.poll()
                if a_rc is not None and a_rc != 0:
                    sys.stderr.write(f"[apksim both] Android exited {a_rc}: {android.last_lines()}\n")
                    ios.stop()
                    return a_rc
                if i_rc is not None and i_rc != 0:
                    sys.stderr.write(f"[apksim both] iOS exited {i_rc}: {ios.last_lines()}\n")
                    android.stop()
                    return i_rc
                if a_rc is not None and i_rc is not None:
                    return 0
                time.sleep(0.1)
            return 128 + caught_sig[0] if caught_sig[0] else 0

        startup_limit = cfg["timeout_sec"] if cfg["timeout_sec"] > 0 else 180
        deadline = time.monotonic() + startup_limit
        while not stopping.is_set():
            android.probe_fixed_port()
            ios.probe_fixed_port()
            if android.port is not None and ios.port is not None:
                break
            for c, other in ((android, ios), (ios, android)):
                rc = c.poll()
                if rc is not None:
                    sys.stderr.write(
                        f"[apksim both] partial startup failure: {c.name} exited {rc} before both instances were ready: {c.last_lines()}\n"
                    )
                    other.stop()
                    return rc if rc != 0 else 1
            if time.monotonic() >= deadline:
                missing = [c.name for c in children if c.port is None]
                sys.stderr.write(f"[apksim both] timed out waiting for {', '.join(missing)} control port\n")
                for c in children:
                    c.stop()
                return 124
            time.sleep(0.05)

        if stopping.is_set():
            return 128 + caught_sig[0] if caught_sig[0] else 0

        if cfg["json"]:
            payload = {
                "android": {"control": android.port, "pid": android.proc.pid, "target": cfg["android_target"]},
                "ios": {"control": ios.port, "pid": ios.proc.pid, "target": cfg["ios_target"]},
            }
            sys.stdout.write(json.dumps(payload) + "\n")
            sys.stdout.flush()
        else:
            sys.stdout.write(f"[apksim] android control={android.port}\n")
            sys.stdout.write(f"[apksim] ios control={ios.port}\n")
            sys.stdout.flush()

        # Monitor both instances until both quit cleanly, one crashes, or a signal arrives.
        while not stopping.is_set():
            a_rc, i_rc = android.poll(), ios.poll()
            if a_rc is not None and i_rc is not None:
                return a_rc if a_rc != 0 else i_rc
            if a_rc is not None and a_rc != 0:
                sys.stderr.write(f"[apksim both] android exited {a_rc}: stopping ios\n")
                ios.stop()
                return a_rc
            if i_rc is not None and i_rc != 0:
                sys.stderr.write(f"[apksim both] ios exited {i_rc}: stopping android\n")
                android.stop()
                return i_rc
            time.sleep(0.1)

        return 128 + caught_sig[0] if caught_sig[0] else 0
    finally:
        for c in children:
            c.stop()


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
