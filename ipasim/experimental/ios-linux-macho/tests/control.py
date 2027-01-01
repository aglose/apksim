#!/usr/bin/env python3
"""`restart`: the runner replaces its process, and what is connected to it must not notice, except for the app's fresh start.
And `import-data`, which must not lose the app's data.
A path in a command is the rest of its line, spaces and all.

  tests/control.py [APP.ipa]        in the arm64 image (../run-dev.sh --exec python3 tests/control.py)
"""
import os
import pathlib
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zipfile

HERE = pathlib.Path(__file__).resolve().parent.parent
RUNNER = pathlib.Path(os.environ.get("APKSIM_IOS_BUILD", HERE / "build")) / "apksim-ios-linux"
IPA = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else HERE / "fixtures/MultiScreenApp.ipa").resolve()
TOKEN = "a-secret-of-this-test"
failed = 0


def check(ok, what, detail=""):
    global failed
    failed += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}{'' if ok else f': {detail}'}", flush=True)


class Channel:
    def __init__(self, port, token=None):
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=60)
        self.file = self.sock.makefile("rwb")
        if token:
            assert self("auth " + token) == "ok"

    def send(self, text):
        self.file.write(text.encode())
        self.file.flush()

    def line(self):
        return self.file.readline().decode().rstrip("\n")

    def __call__(self, command):
        self.send(command + "\n")
        return self.line()

    def frame(self):
        n, w, h, _, _ = struct.unpack(">iiiqi", self.file.read(24))
        data = self.file.read(n - 20)
        return w, h, data[:2] == b"\xff\xd8" and data[-2:] == b"\xff\xd9"


with tempfile.TemporaryDirectory(prefix="apksim-ios-") as tmp:
    tmp = pathlib.Path(tmp)
    (tmp / "token").write_text(TOKEN + "\n")
    log = tmp / "log"
    with log.open("wb") as out:
        proc = subprocess.Popen([RUNNER, "--state", tmp / "state", "--control", "auto", "--control-token-file", tmp / "token", "--fresh",
                                 "--location", "1,2", IPA], stdout=out, stderr=out, env={**os.environ, "HOME": str(tmp), "APX_TEST": "kept"})
    try:
        port, until = None, time.time() + 60
        while not port and time.time() < until and proc.poll() is None:
            port = next((int(s.split()[-1]) for s in log.read_text().splitlines() if "control port" in s), None)
            time.sleep(0.05)
        assert port, "the runner did not start"
        a, b, idle, stream = (Channel(port, TOKEN) for _ in range(4))
        silent = Channel(port)  # has not said its token yet
        a("settle")
        data = pathlib.Path(dict(w.split("=", 1) for w in a("stats").split() if "=" in w)["data"])
        check(b("text-size accessibility-large") == "ok" and b("device 1000x2000@2") == "ok" and b("rotate left") == "ok", "the device's settings")
        check(stream("stream 60") == "ok stream", "a stream")
        size = stream.frame()
        stream.send("viewport 393 852\n")
        while stream.frame() == size:
            pass
        small = stream.frame() if b("redraw") == "ok" else None
        (data / "Documents" / "kept.txt").write_text("kept")
        saved, wrong = tmp / "saved.zip", tmp / "wrong.zip"
        with zipfile.ZipFile(wrong, "w") as z:
            z.writestr("saved/Documents/other.txt", "other")
        check(b(f"export-data {saved}").startswith("ok "), "export-data")
        got = b(f"import-data {wrong}")
        kept = data / "Documents" / "kept.txt"
        check(got.startswith("error: not an app container") and kept.exists(),
              "import-data of another archive changes nothing", got)
        kept.write_text("changed since")
        got = b(f"import-data {saved}")
        check(got == "ok" and kept.read_text() == "kept" and (data / "Library" / "Caches").is_dir() and
              not list(data.glob(".import*")), "import-data brings the data back", got)
        b("appearance dark")
        b("locale de_DE")
        b("location 3,4")
        b("logcat off")
        before = {c: b(c) for c in ("display", "gaps", "text-size", "appearance")}
        check(before["text-size"] == "accessibility-large" and "2000x1000" in before["display"], "the device is as it was asked for", before)
        # A path is the rest of its line: an installed release's state folder has a space in it.
        folder = tmp / "a  folder"
        folder.mkdir()
        for command, start in (("shot", b"\x89PNG"), ("shot --display", b"\x89PNG"), ("viewtree", b"window 0"),
                               ("export-data", b"PK")):
            path = folder / (command + " file")
            reply = b(f"{command} {path}")
            check(reply.startswith("ok") and path.is_file() and path.read_bytes().startswith(start),
                  f"{command} PATH, with spaces", reply)
        beside = sorted(p.name for p in tmp.glob("a*"))
        check(beside == [folder.name], "and nothing was written beside the folder", beside)
        check(b("shot --display").startswith("error: usage"), "shot without a path is refused")

        for turn in (1, 2):
            since = time.time()
            a.send("restart\nactivity\nping\n")  # two lines more, before any answer
            check(a.line() == "ok", f"restart {turn}")
            check(bool(a.line()) and a.line() == "pong", "the lines behind `restart` are answered in order")
            check(b("ping") == "pong" and idle("ping") == "pong", "other connections go on")
            got = stream.frame()
            for _ in range(3):
                b("redraw")
                got = stream.frame()
            check(got == small and got[2], "the stream goes on, at the size its viewer asked for", f"{got}, before {small}")
            check({c: b(c) for c in before} == before, "device and gaps are the same", {c: b(c) for c in before})
            print(f"     {time.time() - since:.2f} s")
        b("open nobody://quiet")
        quiet = "no handler for this URL" in log.read_text()
        b("logcat on")
        b("open nobody://loud")
        check(not quiet and "no handler for this URL" in log.read_text(), "`logcat off` is kept, and undone", quiet)
        check(silent("ping").startswith("error:"), "a connection without a token is still refused", "answered")
        late = Channel(port, TOKEN)
        check(late("ping") == "pong", "new connections are accepted")
        check((data / "Documents" / "kept.txt").read_text() == "kept", "the app's data is kept, even with --fresh")
        check(f"data={data} " in late("stats") + " ", "the data slot is the same", late("stats"))
        check(f"pid={proc.pid} " in late("stats"), "the process is the same", late("stats"))
        image = folder / "first shot.png"
        second = subprocess.run([RUNNER, "--state", tmp / "state", "--exit-after-first-frame", "--shot", image, IPA],
                                capture_output=True, text=True, timeout=90)
        check(f"data slot {data}-2 " in second.stderr, "the slot is still locked against a second instance", second.stderr[:300])
        check(second.returncode == 0 and image.is_file(), "--shot PATH, with spaces", second.stderr[-300:])
        # `serve` and `mcp.py --fresh` give their instances slots, so that they never empty what the owner's own launches keep.
        slots, first = tmp / "state/cache/data" / data.name, None
        for name, want in (("serve", "serve-0"), ("serve", "serve-1"), (f"{tmp}/folder", None)):
            p = subprocess.Popen([RUNNER, "--state", tmp / "state", "--fresh", "--data-slots", name, "--control", "auto", IPA],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
            got = next((s.split("data slot ")[1].rsplit(" pid", 1)[0] for s in p.stderr if "data slot" in s), None)
            check(got == str(slots / want if want else tmp / "folder" / data.name), f"--data-slots {want or 'FOLDER'}", got)
            if first:
                p.kill()
                p.wait()
            else:
                first = p  # holds serve-0 meanwhile
        first.kill()
        first.wait()
        second = subprocess.run([RUNNER, "--state", tmp / "state", "--data-slots", "..", IPA], capture_output=True, text=True, timeout=90)
        check(second.returncode and "--data-slots wants" in second.stderr, "a name that leads out of the folder is refused", second.stderr[:300])
        check((data / "Documents" / "kept.txt").read_text() == "kept", "--fresh in a slot leaves the app's own data alone")
        for path in "", tmp / "no-such-file":
            second = subprocess.run([RUNNER, "--state", tmp / "state", "--data-slots", "refused", "--control", "auto", "--control-token-file", path, "--timeout", "20", IPA],
                                    capture_output=True, text=True, timeout=90)
            check(second.returncode not in (0, 124) and "control port" not in second.stderr, f"no port without its token: --control-token-file {str(path)[-12:]!r}", second.stderr[-300:])
        check(late("restart demo://from/a-link") == "ok", "restart URL")
        check(late("restart " + "x" * 5000).startswith("error:"), "a URL that is too long is refused")
        check(late("quit") == "ok" and proc.wait(20) == 0, "quit after restarts", proc.poll())
        text = log.read_text()
        check(text.count("[apksim] restart") == 3 and text.count("control port") == 1, "the log tells of each restart", text[-500:])
    finally:
        if failed or sys.exc_info()[0]:
            print("\n".join("  " + x[:200] for x in log.read_text().splitlines()[-40:]))
        if proc.poll() is None:
            proc.kill()
print(f"control check: {failed} failed" if failed else "control check: ok")
sys.exit(bool(failed))
