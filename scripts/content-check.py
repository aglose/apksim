#!/usr/bin/env python3
"""`adb shell content` (ContentCommand.java) on the test app's peer, whose provider keeps a list of notes:
scripts/content-check.py [--engine art] [PEER_APK]

The rows, an insert, an update and a delete, a provider that is not exported, and what is refused."""
import base64
import pathlib
import socket
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
ART = sys.argv[1:3] == ["--engine", "art"]
ARGS = sys.argv[3 if ART else 1:]
APK = ARGS[0] if ARGS else str(ROOT / "testapks/composeapp/peer/build/outputs/apk/debug/peer-debug.apk")
NOTES = "content://dev.apksim.peer.notes/notes"
SECRET = "content://dev.apksim.peer.secret/a"
failed = 0


def check(what, right, got=""):
    global failed
    failed += not right
    print(("ok   " if right else "FAIL ") + what + ("" if right else f": {got}"), flush=True)


def main():
    log = pathlib.Path(tempfile.mkdtemp(prefix="content-")) / "log"
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = s.getsockname()[1]
    app = subprocess.Popen([str(ROOT / "apksim"), *(["--engine", "art"] if ART else []), "--headless", "--fresh", "--data-slots", "content", "--control", str(port), APK],
                           stdout=open(log, "w"), stderr=subprocess.STDOUT)
    try:
        for _ in range(300):
            try:
                control = socket.create_connection(("127.0.0.1", port), 1)
                break
            except OSError:
                if app.poll() is not None:
                    raise AssertionError(f"the launch ended: {log.read_text()[-2000:]}")
                time.sleep(0.2)
        control.settimeout(30)
        lines = control.makefile("rw", encoding="utf-8", newline="\n")

        def send(command):
            lines.write(f"checked {command}\n")
            lines.flush()
            how, _, answer = lines.readline().rstrip("\n").partition(" ")
            return how == "ok", answer

        def shell(line):
            right, answer = send("tabshell full " + base64.b64encode(line.encode()).decode())
            words = answer.split(" ")
            return int(words[1]), base64.b64decode(words[2] if len(words) > 2 else "").decode()

        def prints(line, expected, status=0):
            # The ART engine's shell takes one command at a time.
            lines = line.split("; ") if ART else [line]
            got = [shell(one) for one in lines]
            check(f"shell: {line[:90]}", got == [(0, "")] * (len(lines) - 1) + [(status, expected)], got)

        prints(f"content query --uri {NOTES}", "Row: 0 _id=1, text=first note, weight=0.5\n")
        prints(f"content insert --uri {NOTES} --bind text:s:'two  words'; content delete --uri {NOTES}/1", "")
        prints(f"content query --uri {NOTES}", "Row: 0 _id=2, text=two  words, weight=1.0\n")
        prints(f"content insert --user 0 --uri {NOTES} --bind text:s:'a: b'", "")
        prints(f"content update --uri {NOTES}/2 --bind text:s:second --where \"_id=2\"", "")
        prints(f"content query --uri {NOTES} --projection _id:text", "Row: 0 _id=2, text=second, weight=1.0\nRow: 1 _id=3, text=a: b, weight=1.5\n")
        prints(f"content delete --uri {NOTES}/2; content delete --uri {NOTES}/3", "")
        prints(f"content query --uri {NOTES}", "No result found.\n")
        prints(f"content gettype --uri {NOTES}", "Result: vnd.android.cursor.dir/vnd.dev.apksim.note\n")
        prints("content read --uri content://dev.apksim.peer.notes/file", "a file from the peer's provider")
        status, out = shell(f"content call --uri {NOTES} --method nothing --arg a --extra n:i:3")
        check("shell: content call", status == 0 and out == "Result: Bundle[{}]\n", out)
        status, out = shell(f"content call --uri {NOTES} --method whoami")
        check("shell: the provider sees another caller than the app", status == 0 and "other=true" in out, out)
        status, out = shell(f"content query --uri {SECRET}")
        check("shell: a provider that is not exported refuses it", status == 1 and "SecurityException" in out and "not exported" in out, out)
        for line, why in (("content", "Unsupported operation"), ("content query", "--uri"), (f"content insert --uri {NOTES}", "--bind"), (f"content insert --uri {NOTES} --bind a:q:1", "well formed"),
                          (f"content query --uri {NOTES} --bind a:s:1", "Unsupported argument"), ("content query --uri content://nobody.at.all/x", "Could not find provider"),
                          ("content delete --uri content://nobody.at.all/x", "Could not find provider"), ("content gettype --uri content://nobody.at.all/x", "Could not find provider"),
                          ("content read --uri file:///etc/hostname", "Could not find provider")):
            status, out = shell(line)
            check(f"shell refused: {line}", status == 1 and why in out, out)
        send("quit")
        app.wait(20)
    finally:
        app.kill() if app.poll() is None else None
    print("content-check:", "ok" if not failed else f"{failed} failed (log: {log})")
    return failed != 0


sys.exit(main())
