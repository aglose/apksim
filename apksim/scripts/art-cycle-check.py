#!/usr/bin/env python3
"""Sends an activity behind the home screen, brings it back, ends its process and answers it, and compares its log.

usage: art-cycle-check.py COMMAND... (what launches an APK, such as ./apksim --engine art)
The steps and the lifecycle calls that a phone makes for each are below. art-check.py runs it on the ART engine."""
import re
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APK = ROOT / "testapks/platform-fixture/platform-fixture.apk"
LEAVE = "1 leave; 1 pause; 1 stop; 1 save; 1 trim 20"
STEPS = [
    (None, "1 create false 0 null; 1 start; 1 resume"),
    ("tap-text Count", "1 count 1"),
    ("home", LEAVE),
    ("resume", "1 restart; 1 start; 1 resume"),
    ("tap-text Leave", "1 move true true; 1 pause; 1 stop; 1 save; 1 trim 20"),
    ("resume", "1 restart; 1 start; 1 resume"),
    ("tap-text Answer", "1 pause; 1 result 9 7 answer-1; 1 resume"),
    ("recreate", "1 pause; 1 stop; 1 save; 1 destroy false; 2 create true 1 kept by 1; 2 start; 2 restore 1; 2 resume"),
    ("process-death", "2 leave; 2 pause; 2 stop; 2 save; 2 trim 20; 2 destroy false; 3 create true 1 null; 3 start; 3 restore 1; 3 resume"),
    ("tap-text Next", "3 leave; 3 pause; 4 create false 0 null; 4 start; 4 resume; 3 stop; 3 save"),
    ("tap-text Leave", "4 move false false"),
    ("tap-text Return", "4 pause; 3 restart; 3 start; 3 result 3 -1 back0; 3 resume; 4 stop; 4 destroy true"),
]


# A back swipe through an activity's callback and a dialog's: (step, what it logs, what it answers).
SWIPE = [
    (None, ""),
    ("backgesture start 5 900 left", "page started 5.0 900.0 0.0 0", "target=app animated=1"),
    ("backgesture progress 200 910 0.5", "page progressed 200.0 910.0 0.5 0"),
    ("backgesture cancel", "page cancelled"),
    ("backgesture start 5 900 left", "page started 5.0 900.0 0.0 0", "target=app animated=1"),
    ("claim human", "page cancelled", "ok"),
    ("claim release", "", "ok"),
    ("tap-text Ask", ""),
    ("backgesture start 800 900 right", "dialog started 800.0 900.0 0.0 1", "target=app animated=1"),
    ("backgesture commit", "dialog invoked; dismissed"),
    ("back", "page started 0.0 0.0 0.0 2; page invoked"),
    ("backgesture start 5 900 left", "", "target=home animated=0"),
    ("backgesture progress 200 910 0.5", ""),
    ("backgesture commit", "destroy"),
]
# What a ServiceConnection hears of a service that is started, stopped and bound with and without BIND_AUTO_CREATE.
BINDS = [
    (None, ""),
    ("tap-text Wait", "bind a true"),
    ("tap-text Start", "service made; service bind one; service started; a connected one"),
    ("tap-text Again", "bind a true"),
    ("tap-text Other", "bind a true; service bind two; a disconnected; a connected two"),
    ("tap-text Null", "bind b true; service bind null; b null"),
    ("tap-text Stop", "stop true; service unbind one; service unbind two; service unbind null; service gone; a disconnected; a died; a died; a died; b died"),
    ("tap-text Unbind", "unbound; again IllegalArgumentException"),
    ("tap-text Create", "bind a true; service made; service bind one; a connected one"),
    ("tap-text Stop", "stop false"),
    ("tap-text Unbind", "unbound; again IllegalArgumentException; service unbind one; service gone"),
]


def run(command, activity="Cycle", steps=STEPS, *, exits=False):
    wrong = []
    with tempfile.TemporaryDirectory(prefix="apksim-cycle-") as tmp, open(Path(tmp) / "log", "wb") as log:
        p = subprocess.Popen([*command, "--headless", "--no-network", "--activity", "dev.apksim.platformfixture." + activity, "--control", "auto", "--timeout", "90", str(APK)],
                             stdout=log, stderr=subprocess.STDOUT)

        def read():
            return (Path(tmp) / "log").read_text(encoding="utf-8", errors="replace")

        def events():
            return re.findall(r"^I/cycle: (.*?)\r?$", read(), re.M)
        try:
            end = time.monotonic() + 60
            while not (port := re.search(r"control port (\d+)", read())) or "first-frame" not in read():
                assert p.poll() is None and time.monotonic() < end, read()
                time.sleep(0.05)
            with socket.create_connection(("127.0.0.1", int(port[1])), 10) as client, client.makefile("rw", encoding="utf-8") as f:
                def send(line):
                    f.write(line + "\n")
                    try:
                        f.flush()
                        return f.readline().strip()
                    except OSError:
                        sys.exit(f"{line}: {read()[-3000:]}")
                send("logcat on")
                seen = 0
                for line, want, *answer in steps:
                    want = want.split("; ") if want else []
                    reply = send(line) if line else ""
                    if reply.startswith("error") or answer and reply != answer[0]:
                        wrong.append((line, reply))
                    end = time.monotonic() + 5
                    while len(events()) < seen + len(want) and time.monotonic() < end:
                        time.sleep(0.05)
                    time.sleep(0.2)
                    got = events()[seen:]
                    seen += len(got)
                    if got != want:
                        wrong.append((line, "wanted " + "; ".join(want), "got " + "; ".join(got)))
                    if line == "home" and not send("tap-text Count").startswith(("error", "no")):
                        wrong.append("a tap reached an app behind the home screen")
                # Swipe commits Back on the last activity. Its process closes the control socket itself.
                if not exits:
                    send("quit")
            code = p.wait(15)
            if code:
                wrong.append((activity, "exit " + str(code), read()[-1000:]))
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(15)
    return wrong


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    found = run(sys.argv[1:]) + run(sys.argv[1:], "Swipe", SWIPE, exits=True) + run(sys.argv[1:], "Binds", BINDS)
    for each in found:
        print(each)
    total = len(STEPS) + len(SWIPE) + len(BINDS)
    print(f"{total - len(found)} of {total} lifecycle, back and service steps as a phone makes them")
    sys.exit(bool(found))
