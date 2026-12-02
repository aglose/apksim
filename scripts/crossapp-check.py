#!/usr/bin/env python3
"""Cross-app activities (docs/multi-app.md phase 3): two apps, each in an apksim instance of its own, with this script
as their system process, doing what `apksim os` (native/shell.m) does over the same protocol (dev.apksim.SystemLink):
it tells each instance about the other (`system peer APK`), reads `[apksim] system: start|result ...` lines from
their output, and hands intents and results across (`system deliver`, `system result`).

Checked:
- package visibility: the test app names the peer in <queries> and sees it; the peer, with no <queries>, does not see
  the test app (both in PackageManager, on their screens);
- the test app's startActivityForResult with the peer's implicit ANSWER action goes to the peer, which shows the
  question, and its answer comes back to the test app ("answer: ok, 42 from dev.apksim.peer");
- Decline comes back as cancelled;
- an explicit intent for the peer's activity that is not exported is refused in the test app (cancelled), and never
  reaches the system;
- services across apps (phase 4), each app's binder endpoint closing a connection that does not open with its key; the test app binds the peer's exported PeerService (`bind` to the system, `system
  bind` to the peer, `bound` back, `system bound` to the test app) and calls it through AIDL: a return value, strings,
  a one-way call whose callback (the test app's own binder) the peer calls back on a binder thread, the callback
  handed back as the same object, ParcelFileDescriptors each way (a returned one and an argument, its offset kept), and 10,000 calls (the mean is printed, and must stay under 1 ms); a service that is
  not exported is refused with SecurityException without reaching the system; unbinding reaches the peer; and when
  the peer's app ends, the test app's connection is told (onServiceDisconnected, onBindingDied) and so is its
  linkToDeath.

Usage: crossapp-check.py LAUNCHER APP_APK PEER_APK   (in the Linux image: apksim app.apk peer.apk)
Exit 0 when it passes, 1 otherwise.
"""
import os
import queue
import re
import socket
import subprocess
import sys
import threading
import time

MARK = "[apksim] system: "


class Instance:
    """One app: its launcher process, its output read on a thread, its control port."""

    def __init__(self, launcher, apk, name):
        self.name, self.apk = name, apk
        self.lines = queue.Queue()  # the system lines it printed
        self.log = []
        self.port = None
        self.ready = threading.Event()
        self.proc = subprocess.Popen([launcher, "--headless", "--control", "auto", apk], stdin=subprocess.DEVNULL,
                                     stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, bufsize=1)
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.proc.stdout:
            line = line.rstrip("\n")
            self.log.append(line)
            m = re.search(r"\[apksim\] control port (\d+)", line)
            if m and self.port is None:
                self.port = int(m.group(1))
            if "first-frame" in line or ("[apksim]" in line and "first frame" in line):
                self.ready.set()
            if line.startswith(MARK):  # as the shell reads them: a line of its own
                self.lines.put(line[len(MARK):].split(" "))
        self.ready.set()

    def ctl(self, cmd, timeout=60.0):
        with socket.create_connection(("127.0.0.1", self.port), timeout=timeout) as s:
            s.sendall((cmd + "\n").encode())
            buf = b""
            while not buf.endswith(b"\n"):
                chunk = s.recv(1 << 20)
                if not chunk:
                    raise RuntimeError(f"{self.name}: connection closed before the reply to {cmd.split(' ')[0]!r}")
                buf += chunk
            return buf.decode(errors="replace").strip()

    def next_event(self, timeout):
        try:
            return self.lines.get(timeout=timeout)
        except queue.Empty:
            return None

    def shows(self, text, timeout=20.0):
        """Waits until the screen has a node whose text contains TEXT."""
        end = time.time() + timeout
        while time.time() < end:
            if text in self.ctl("nodes"):
                return True
            time.sleep(0.25)
        return False

    def quit(self):
        try:
            if self.port:
                self.ctl("quit", 5)
        except Exception:
            pass
        try:
            self.proc.wait(10)
        except subprocess.TimeoutExpired:
            self.proc.kill()


def main():
    launcher, app_apk, peer_apk = sys.argv[1:4]
    app = Instance(launcher, os.path.abspath(app_apk), "app")
    peer = Instance(launcher, os.path.abspath(peer_apk), "peer")
    failures = []

    def fail(what):
        failures.append(what)
        print(f"crossapp-check: FAIL {what}", file=sys.stderr)

    def ok(what):
        print(f"crossapp-check: ok {what}")

    try:
        for i in (app, peer):
            if not i.ready.wait(300) or i.port is None:
                raise RuntimeError(f"{i.name} did not start:\n" + "\n".join(i.log[-30:]))
            i.ctl("settle")

        # 1. Each learns about the other; visibility follows <queries>.
        a = app.ctl(f"system peer {peer.apk}")
        b = peer.ctl(f"system peer {app.apk}")
        if a != "ok dev.apksim.peer visible":
            fail(f"the test app's `system peer`: {a!r}, wanted the peer visible")
        if b != "ok dev.apksim.composeapp hidden":
            fail(f"the peer's `system peer`: {b!r}, wanted the test app hidden (no <queries>)")
        app.ctl("open apksim://crossapp")
        app.ctl("settle")
        if not app.shows("peer installed: yes"):
            fail("the test app's PackageManager does not show the peer")
        peer.ctl("home")  # its main screen reads PackageManager when it resumes
        peer.ctl("resume")
        peer.ctl("settle")
        if not peer.shows("sees the test app: no"):
            fail("the peer's PackageManager shows the test app, which is not in its <queries>")
        ok("package visibility by <queries>")

        def ask(button, peer_button):
            """Taps BUTTON in the test app; carries the intent and the result across; returns the answer line."""
            app.ctl(f"tap-text {button}")
            ev = app.next_event(20)
            if not ev or ev[0] != "start" or len(ev) < 4:
                raise RuntimeError(f"no start from the test app after {button!r}: {ev}")
            req, intent, target = ev[1], ev[2], " ".join(ev[3:])
            if target != peer.apk:
                raise RuntimeError(f"the intent went to {target}, not the peer's APK")
            token = "7"
            r = peer.ctl(f"system deliver {token} {intent}")
            if r != "ok":
                raise RuntimeError(f"system deliver: {r}")
            peer.ctl("settle")
            if not peer.shows("question: six times seven?"):
                raise RuntimeError("the peer does not show the question it was asked")
            peer.ctl(f"tap-text {peer_button}")
            ev = peer.next_event(20)
            if not ev or ev[0] != "result" or ev[1] != token:
                raise RuntimeError(f"no result from the peer after {peer_button}: {ev}")
            r = app.ctl(f"system result {req} {ev[2]} {ev[3]}")
            if r != "ok":
                raise RuntimeError(f"system result: {r}")
            app.ctl("settle")

        # 2. An answer.
        ask("Ask the peer", "Answer")
        if app.shows("answer: ok, 42 from dev.apksim.peer"):
            ok("startActivityForResult across apps: the peer's answer came back")
        else:
            fail("the peer's answer did not reach the test app")

        # 3. Declined.
        ask("Ask the peer", "Decline")
        if app.shows("answer: cancelled"):
            ok("a declined request comes back cancelled")
        else:
            fail("the declined request did not come back cancelled")

        # 4. Not exported: refused in the test app, nothing for the system.
        app.ctl("open apksim://crossapp")
        app.ctl("settle")
        app.ctl("tap-text Ask a hidden activity")
        app.ctl("settle")
        ev = app.next_event(2)
        if ev:
            fail(f"an intent for an activity that is not exported reached the system: {ev[:2]}")
        elif not app.shows("answer: cancelled"):
            fail("the intent for an activity that is not exported was not answered cancelled")
        else:
            ok("an activity that is not exported is refused")

        # 5. Services across apps.
        tokens = iter(range(11, 100))

        def bind():
            """Taps Bind; carries the bind to the peer and its binder back; returns (the test app's id, the token)."""
            app.ctl("tap-text Bind the service")
            ev = app.next_event(20)
            if not ev or ev[0] != "bind" or len(ev) < 4:
                raise RuntimeError(f"no bind from the test app: {ev}")
            if " ".join(ev[3:]) != peer.apk:
                raise RuntimeError(f"the bind went to {' '.join(ev[3:])}, not the peer's APK")
            token = next(tokens)
            r = peer.ctl(f"system bind {token} {ev[2]}")
            if r != "ok":
                raise RuntimeError(f"system bind: {r}")
            back = peer.next_event(20)
            if not back or back[0] != "bound" or back[1] != str(token) or len(back) != 4:
                raise RuntimeError(f"no bound from the peer: {back}")
            if back[2] == "0":
                raise RuntimeError("the peer's service returned no binder")
            r = app.ctl(f"system bound {ev[1]} {back[2]} {back[3]}")
            if r != "ok":
                raise RuntimeError(f"system bound: {r}")
            return ev[1], token, back[2]

        app.ctl("open apksim://crossapp")
        app.ctl("settle")
        _, first, endpoint = bind()
        if not app.shows("service: connected to .PeerService"):
            raise RuntimeError("the test app's connection was not told its service connected")
        ok("bindService across apps")

        # The peer's binder endpoint takes only connections that open with its key: a browser's request is closed.
        with socket.create_connection(("127.0.0.1", int(endpoint.split(":")[0])), timeout=10) as s:
            s.sendall(b"GET / HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
            try:
                closed = s.recv(1) == b""
            except (ConnectionResetError, socket.timeout):
                closed = True
        if closed:
            ok("a binder endpoint closes a connection without its key")
        else:
            fail("the binder endpoint answered a connection without its key")

        app.ctl("tap-text Call the service")
        if app.shows("calls: add 13=true, hello test app from dev.apksim.peer, echo same=true", 60):
            ok("AIDL calls across apps: a return value, strings, the caller's own binder handed back as itself")
        else:
            fail("the calls to the peer's service did not all answer: " + re.sub(r".*(calls: [^|\n]*).*", r"\1", app.ctl("nodes"), flags=re.S))
        if app.shows("files: note from dev.apksim.peer, peer read: Hello from the test app", 30):
            ok("ParcelFileDescriptors across apps, each way, the offset with them")
        else:
            fail("a file did not cross between the apps: " + re.sub(r".*(files: [^|\n]*).*", r"\1", app.ctl("nodes"), flags=re.S))
        if app.shows("callback: 2 from dev.apksim.peer on a binder thread"):
            ok("a one-way call whose callback the peer calls back")
        else:
            fail("the peer did not call the test app's callback back")
        if app.shows("latency: 10000 calls", 60):
            m = re.search(r"latency: 10000 calls, ([0-9.]+) us each(, WRONG SUM)?", app.ctl("nodes"))
            if not m or m.group(2):
                fail(f"the 10,000 calls: {m.group(0) if m else 'no latency line'}")
            elif float(m.group(1)) > 1000:
                fail(f"a call across apps takes {m.group(1)} us, over 1 ms")
            else:
                ok(f"10,000 calls across apps, {m.group(1)} us each")
        else:
            fail("the 10,000 calls did not finish")

        app.ctl("tap-text Bind a private one")
        app.ctl("settle")
        ev = app.next_event(2)
        if ev:
            fail(f"a bind to a service that is not exported reached the system: {ev[:2]}")
        elif not app.shows("private service: refused"):
            fail("a bind to a service that is not exported was not refused")
        else:
            ok("a service that is not exported is refused")

        app.ctl("tap-text Unbind")
        ev = app.next_event(20)
        if not ev or ev[0] != "unbind":
            fail(f"no unbind from the test app: {ev}")
        else:
            r = peer.ctl(f"system unbind {first}")
            if r != "ok":
                fail(f"the peer's `system unbind`: {r}")
            elif app.shows("service: unbound"):
                ok("unbindService across apps")
            else:
                fail("the test app did not show the service unbound")

        # Last: the peer's app ends while the test app is bound to its service.
        bind()
        if not app.shows("service: connected to .PeerService"):
            raise RuntimeError("the second bind did not connect")
        peer.quit()
        if app.shows("service: disconnected, binding died") and app.shows("peer died: yes"):
            ok("the peer's app ending: onServiceDisconnected, onBindingDied and linkToDeath")
        else:
            fail("the test app was not told that the peer's app ended: " + ", ".join(
                l for l in re.findall(r"(?:service|peer died): [^|\n\"]*", app.ctl("nodes"))))
    except Exception as e:
        fail(str(e))
    finally:
        app.quit()
        peer.quit()
    if failures:
        for i in (app, peer):
            print(f"== {i.name} log (last 25 lines)", file=sys.stderr)
            print("\n".join(i.log[-25:]), file=sys.stderr)
        return 1
    print("crossapp-check: passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
