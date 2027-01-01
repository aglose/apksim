#!/usr/bin/env python3
"""The same control commands, sent to the test app on both engines, get the same answers.

Usage: engine-answers-check.py APP.apk      (starts two headless instances of its own, about 20 s)
"""
import os
from pathlib import Path
import re
import socket
import subprocess
import sys
import tempfile
import time
import zipfile

ROOT = Path(__file__).resolve().parent.parent
COMMANDS = [
    "clipboard", "clipboard set hello there", "clipboard", "windows", "tasks", "tasks", "tasks another.app", "alarms", "jobs", "services",
    "memory", "memory low", "memory none", "a11y", "clear-text",
    # The Trips tab, and its text field.
    "tap 300 1690", "settle", "a11y", "tap 300 1520", "settle", "type first words", "settle", "nodes", "clipboard set zebras", "paste", "settle",
    "clear-text", "settle", "nodes", "clear-text", "home", "clipboard", "tasks", "resume",
]
# What may differ: how much is in the tree, the caret's own node, and an activity's short name.
SAME = [(r" in \d+ nodes", " in N nodes"), (r"dev\.apksim\.composeapp\.(?=MainActivity\{)", "."), (r"^(error: )?usage: ", "usage: ")]

# ART's sandbox keeps the Mac's clipboard from it: it pastes the app's own.
ART_SAYS = {"paste": "pasted 6 characters"}


def answers(engine, app, folder):
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        port = str(s.getsockname()[1])
    log = open(folder / engine, "w+")
    proc = subprocess.Popen(["./apksim", "--engine", engine, "--headless", "--no-network", "--fresh", "--control", port, app],
                            cwd=ROOT, stdout=log, stderr=subprocess.STDOUT, env=dict(os.environ, APKSIM_STANDBY="0"))
    try:
        drive = lambda *c: subprocess.run([sys.executable, "scripts/drive.py", port, *c], cwd=ROOT, capture_output=True, text=True, timeout=120)
        for _ in range(60):  # until its first screen is there
            if "Home" in drive("nodes").stdout:
                break
            if proc.poll() is not None:
                break
        if engine == "art":
            drive("rec on")
        done = drive(*COMMANDS)
        lines = done.stdout.splitlines()
        if len(lines) != len(COMMANDS):
            log.seek(0)
            raise SystemExit(f"{engine}: {len(lines)} answers to {len(COMMANDS)} commands\n{done.stdout}{done.stderr}{log.read()[-3000:]}")
        if engine == "art":
            keeps_quiet(drive)
        drive("quit")
        proc.wait(30)
        return [line.split(" -> ", 1)[1] for line in lines]
    finally:
        if proc.poll() is None:
            proc.kill()
        log.close()


def keeps_quiet(drive):
    """What was typed is in the recording, what was pasted is not: it may be a password."""
    drive("rec save 60")
    for _ in range(50):
        saved = re.search(r"last save: (/.*?\.apkrec) \(", drive("rec").stdout)
        if saved:
            break
        time.sleep(0.1)
    with zipfile.ZipFile(saved[1]) as z:
        text = z.read("input.jsonl").decode()
    os.remove(saved[1])
    chars = lambda word: all(f'"v":{ord(c)}}}' in text for c in word)
    if not chars("first") or chars("z") or text.count('"pasted":true,"redacted":true') != 6 or "zebras" in text:
        raise SystemExit("art: a recording must have what is typed and only the length of what is pasted:\n" + text[-3000:])


def told(command, answer):
    if command == "nodes":  # the field and what is in it
        return re.findall(r'field[^;]*?text="([^"]*)"', answer) or "empty"
    if command == "settle":
        return "settled"
    for old, new in SAME:
        answer = re.sub(old, new, answer)
    return answer.strip()


with tempfile.TemporaryDirectory(prefix="apksim-answers-") as tmp:
    app = str(Path(sys.argv[1]).resolve())
    art, default = (answers(e, app, Path(tmp)) for e in ("art", "apksim"))
failed = 0
for command, a, b in zip(COMMANDS, art, default):
    same = a == ART_SAYS[command] if command in ART_SAYS else told(command, a) == told(command, b)
    failed += not same
    print(f"{'ok' if same else 'DIFFERENT'}: {command}: {told(command, b)}"[:200] + ("" if same else f"\n    art: {told(command, a)}"[:1000]))
sys.exit(f"{failed} answers differ" if failed else None)
