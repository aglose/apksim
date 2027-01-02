#!/usr/bin/env python3
"""`data save` and `--data-from` (SavedData.java) on the test app: scripts/saved-data-check.py [--engine art] [APK]

An app is given preferences, a row in a database it has open, a file on /sdcard, a Settings value and a permission, and saved.
Another launch starts from that, one that is stopped or restarts itself goes on with its own changes, and what may not be saved or used is refused."""
import base64
import contextlib
import json
import os
import pathlib
import re
import shutil
import socket
import sqlite3
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
ART = sys.argv[1:3] == ["--engine", "art"]
ARGS = sys.argv[3 if ART else 1:]
APK = os.path.abspath(ARGS[0]) if ARGS else str(ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk")
PACKAGE = "dev.apksim.composeapp"
BACKUP_APK = str(ROOT / "testapks/backup-fixture/backup-fixture.apk")
BACKUP_PACKAGE = "dev.apksim.backupfixture"
LAUNCHER = os.environ.get("APKSIM", str(ROOT / "apksim"))
CAMERA = "android.permission.CAMERA"
failed = 0


def check(what, right, got=""):
    global failed
    failed += not right
    print(("ok   " if right else "FAIL ") + what + ("" if right else f": {got}"), flush=True)


class App:
    def __init__(self, tmp, name, *options, env=None, apk=None):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            self.port = s.getsockname()[1]
        self.log = tmp / f"{name}.log"
        self.process = subprocess.Popen([LAUNCHER, *(["--engine", "art"] if ART else []), "--headless", "--control", str(self.port),
                                         *options, apk or APK], env=env,
                                        stdout=open(self.log, "w"), stderr=subprocess.STDOUT)
        self.connect()

    def connect(self):
        for _ in range(300):
            try:
                control = socket.create_connection(("127.0.0.1", self.port), 1)
                break
            except OSError:
                if self.process.poll() is not None:
                    raise AssertionError(f"the launch ended: {self.log.read_text()[-2000:]}")
                time.sleep(0.2)
        control.settimeout(60)
        self.lines = control.makefile("rw", encoding="utf-8", newline="\n")

    def send(self, command):
        self.lines.write(f"checked {command}\n")
        self.lines.flush()
        how, _, answer = self.lines.readline().rstrip("\n").partition(" ")
        return how == "ok", answer

    def said(self, command):
        right, answer = self.send(command)
        if not right:
            raise AssertionError(f"{command}: {answer}")
        return answer

    def shell(self, command):
        answer = self.said("tabshell full " + base64.b64encode(command.encode()).decode()).split(" ")
        return base64.b64decode(answer[2]).decode() if len(answer) > 2 else ""

    def slot(self):
        return pathlib.Path(re.search(r"data=(\S+)", self.said("stats"))[1])

    def prefs(self, name, value=None):
        """The number that the app's preferences NAME keep, written first when there is a VALUE: the app doesn't open these itself."""
        file = self.slot() / f"shared_prefs/{name}.xml"
        if value is not None:
            file.parent.mkdir(exist_ok=True)
            file.write_text(f"<?xml version='1.0' encoding='utf-8' standalone='yes' ?>\n<map>\n    <int name=\"n\" value=\"{value}\" />\n</map>\n")
        found = re.search(r'value="(\d+)"', file.read_text()) if file.exists() else None
        return int(found[1]) if found else None

    def work(self, sql):
        """SQL on WorkManager's database, which the app has open."""
        with contextlib.closing(sqlite3.connect(self.slot() / "no_backup/androidx.work.workdb", timeout=10)) as db, db:
            return db.execute(sql).fetchall()

    def state(self):
        rows = self.work("SELECT long_value FROM Preference WHERE `key` = 'saved'")
        return {
            "prefs": self.prefs("mine"),
            "db": rows[0][0] if rows else None,
            "sdcard": self.shell("cat /sdcard/Download/note.txt").strip(),
            "setting": self.shell("settings get secure saved_check").strip(),
            "camera": f"{CAMERA}: granted=true" in self.shell("dumpsys package dev.apksim.composeapp"),
        }

    def quit(self):
        self.send("quit")
        self.process.wait(20)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        if self.process.poll() is None:
            self.process.kill()


def backups(tmp):
    """`data backup`: what Android's auto backup takes by the rules and the agent of testapks/backup-fixture, and a new phone started from it."""
    cloud, transfer = tmp / "cloud", tmp / "transfer"
    with App(tmp, "phone", "--fresh", "--data-slots", "savea", "--sdcard-file", "Download/note.txt=text:hello",
             "--data-file", "files/this-phone.txt=text:here", "--data-file", "cache/c.txt=text:c",
             "--sdcard-file", f"Android/data/{BACKUP_PACKAGE}/files/doc.txt=text:doc", apk=BACKUP_APK) as app:
        app.said("settle 30000")
        shown = app.said("nodes")  # the other resource that the manifest's application names and Robolectric's parser doesn't read
        check("the app reads its localeConfig", re.search(r"languages \[(en,fi|fi,en)\]", shown), shown[:600])
        slot = app.slot()
        app.prefs("mine", 5)
        about = json.loads(app.said(f"data backup {cloud}"))
        kept = {str(p.relative_to(cloud)) for p in cloud.rglob("*") if p.is_file()}
        check("data backup: by the app's rules", about["rules"] == "dataExtractionRules" and about["backup"] == "cloud" and about["notTaken"] > 2
              and "permissions" not in about, about)
        check("data backup: preferences, external files and what the agent adds, but no database, cache, Settings or excluded file",
              {"data/shared_prefs/mine.xml", "data/files/from-the-agent.txt", f"device/sdcard/Android/data/{BACKUP_PACKAGE}/files/doc.txt"} <= kept
              and not any("this-phone" in k or "cache/" in k or "databases" in k or "no_backup" in k or "settings" in k or "Download" in k for k in kept), kept)
        check("data backup: the agent's quota and flags", (cloud / "data/files/from-the-agent.txt").read_text() == f"quota {25 << 20}, flags 0")
        check("data backup: a file the agent deletes after adding it", (cloud / "data/files/export.txt").read_text() == "exported")
        (slot / "apksim-keystore.properties").touch()
        beside = slot.with_name("savea-0.device") / "user_de/files"
        beside.mkdir(parents=True, exist_ok=True)
        (beside / "alarm.txt").write_text("7:00")
        # A database with a row that is only in its log, as one that is open has.
        with contextlib.closing(sqlite3.connect(tmp / "agent.db")) as db:
            db.execute("PRAGMA journal_mode=WAL")
            db.execute("PRAGMA wal_autocheckpoint=0")
            db.execute("CREATE TABLE t (n)")
            db.execute("INSERT INTO t VALUES (7)")
            db.commit()
            for name in ("agent.db", "agent.db-wal"):
                shutil.copy(tmp / name, slot / "databases" / name)
        app.said(f"data backup {transfer} d2d")
        with contextlib.closing(sqlite3.connect(transfer / "data/databases/agent.db")) as db:
            check("data backup d2d: a database that the agent closes, with its log", db.execute("SELECT n FROM t").fetchall() == [(7,)]
                  and not (slot / "databases/agent.db-wal").exists())
        kept = {str(p.relative_to(transfer)) for p in transfer.rglob("*") if p.is_file()}
        check("data backup d2d: with no rules for it, all but caches and keys", {"data/files/this-phone.txt", "data/shared_prefs/mine.xml", "data/databases/open.db"} <= kept
              and not any("cache/" in k or "no_backup" in k or "keystore" in k or ".lock" in k for k in kept), kept)
        check("data backup d2d: device protected storage", "device/user_de/files/alarm.txt" in kept, kept)
        for backup in (cloud, transfer):
            with contextlib.closing(sqlite3.connect(backup / "data/files/export.db")) as db:
                rows = [n for n, in db.execute("SELECT n FROM t")]
            check(f"data backup {backup.name}: a database that the agent has just made and keeps open", rows == ([9] if backup == cloud else [9, 10]), rows)
            with contextlib.closing(sqlite3.connect(backup / "data/files/rebuilt.db")) as db:
                rows = db.execute("SELECT n FROM t").fetchall()
            check(f"data backup {backup.name}: a database that was there and that the agent makes again", rows == [(2,)], rows)
        check("data backup d2d: what the agent writes now, not at the last backup", "flags 2" in (transfer / "data/files/from-the-agent.txt").read_text())
        locks = subprocess.run([sys.executable, "-c", "import fcntl,sys; fcntl.lockf(open(sys.argv[1], 'r+'), fcntl.LOCK_EX | fcntl.LOCK_NB)", f"{slot}/.lock"],
                               capture_output=True, text=True)
        check("the app still holds its slot", locks.returncode != 0 and "BlockingIOError" in locks.stderr, locks)
        old_id = app.shell("settings get secure android_id").strip()
        right, answer = app.send(f"data backup {tmp}/x wifi")
        check("refused: another transport", not right and "usage" in answer, answer)
        app.quit()
    with App(tmp, "new-phone", "--data-from", str(cloud), "--data-slots", "savea", apk=BACKUP_APK) as app:
        restored = app.shell(f"run-as {BACKUP_PACKAGE} cat files/restored.txt")
        new_id = app.shell("settings get secure android_id").strip()
        check("a new phone: the agent hears of it before the app starts, with a plain Application and the ANDROID_ID",
              restored == f"id={new_id} android.app.Application started=false", restored)
        check("a new phone: another ANDROID_ID", len(new_id) == 16 and new_id != old_id, (old_id, new_id))
        check("device protected storage is kept beside the slot", slot.with_name("savea-0.device").joinpath("user_de/files/unlocked.txt").exists())
        check("a new phone: preferences are back, and nothing of the old phone's", app.prefs("mine") == 5 and not (app.slot() / "databases/agent.db").exists()
              and "hello" not in app.shell("cat /sdcard/Download/note.txt"), list(app.slot().rglob("*")))
        app.shell(f"am force-stop {BACKUP_PACKAGE}")
        time.sleep(3)
        app.connect()
        check("a new phone: its ANDROID_ID stays", app.shell("settings get secure android_id").strip() == new_id)
        app.quit()
    for file, where in (("hang", "onFullBackup"), ("hang-create", "onCreate")):
        with App(tmp, file, "--fresh", "--data-slots", "savea", "--anr-timeout", "2", "--data-file", f"files/{file}=text:", apk=BACKUP_APK) as app:
            app.said("settle 30000")  # a launch has longer to answer
            with contextlib.suppress(OSError):
                app.send(f"data backup {tmp}/none")
            code = app.process.wait(15)
            check(f"an agent that hangs in {where} is an app that does not answer", code == 11 and f"Agent.{where}" in app.log.read_text(), (code, app.log.read_text()[-800:]))


def refused(what, why, slot, *options):
    slots = ["--data-slots", slot] if slot else []
    r = subprocess.run([LAUNCHER, *(["--engine", "art"] if ART else []), "--headless", *slots, *options, APK],
                       capture_output=True, text=True, timeout=60)
    check(what, r.returncode != 0 and why in r.stdout + r.stderr, (r.returncode, (r.stdout + r.stderr)[-600:]))


def art():
    """The ART engine keeps an app's files in its own memory, so what is there is read from the app's own screen (apksim://slot)."""
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="saved-data-")).resolve()
    saved = tmp / "saved data"
    typed = str(saved).replace(" ", "%20")
    screen = ("--activity", f"{PACKAGE}.SlotStateActivity")

    def has(app, *texts):
        app.said("settle 30000")
        shown = app.said("nodes")
        return all(f"{text}\"" in shown for text in texts), shown

    with App(tmp, "first", "--fresh", "--data-slots", "savea", *screen) as app:
        app.said("settle 30000")
        app.said("tap-text Write")
        app.said("tap-text Change own data")
        app.said("settle 5000")
        app.shell("settings put secure saved_check yes")
        app.shell(f"pm grant {PACKAGE} {CAMERA}")
        about = json.loads(app.said(f"data save {typed}"))
        check("data save: what it says", about["package"] == PACKAGE and about["path"] == str(saved) and about["engine"] == "art"
              and about["permissions"] == [CAMERA], about)
        check("data save: its owner's alone", saved.stat().st_mode & 0o777 == 0o700, oct(saved.stat().st_mode))
        for command, why in ((f"data save {typed}", "exists"), (f"data save {tmp} replace", "is not saved data"),  ("data", "usage"),
                             (f"data save {typed} over", "usage"), (f"data backup {tmp}/x", "not supported")):
            right, answer = app.send(command)
            check(f"refused: {command.split()[-1]}", not right and why in answer, answer)
        app.said(f"data save {tmp}/new/folder/save")
        check("data save: makes the folders above", (tmp / "new/folder/save/apksim-data.json").exists())
        shutil.rmtree(tmp / "new")
        app.said("home")  # also with the home screen over the app
        (saved / "other.txt").write_text("mine")
        app.said(f"data save {typed} replace")
        app.said("resume")
        check("data save replace: writes its two files and leaves another", (saved / "other.txt").read_text() == "mine")
        (saved / "other.txt").unlink()
        check("nothing is left beside or in it", sorted(p.name for p in tmp.iterdir()) == ["first.log", "saved data"]
              and sorted(p.name for p in saved.iterdir()) == ["apksim-data.bin", "apksim-data.json"], [*tmp.iterdir(), *saved.iterdir()])
        check("the app goes on", *has(app, "own data now: pref=by-app file=by-app"))
        app.quit()
    before = (saved / "apksim-data.bin").read_bytes()
    with App(tmp, "other", "--fresh", "--data-slots", "saveb", "--data-file", "files/other.txt=text:x") as app:
        app.quit()
    with App(tmp, "second", "--data-from", str(saved), "--data-slots", "saveb", *screen) as app:
        check("--data-from: all of it is there", *has(app, "own data at app start: pref=by-app file=by-app", "sdcard=written",
                                                      "media: apksim-slot-saved.txt=saved"))
        setting = app.shell("settings get secure saved_check").strip()
        again = json.loads(app.said(f"data save {tmp}/again"))
        check("--data-from: Settings and the permission too", setting == "yes" and again["permissions"] == [CAMERA], (setting, again))
        app.said("tap-text Change own data")
        app.said("settle 5000")
        app.said("open apksim://exit?kind=restart")
        time.sleep(3)
        app.connect()
        check("an app that restarts itself goes on with its own data", " restart" in app.log.read_text(), app.log.read_text()[-800:])
        check("and has the saved permission", json.loads(app.said(f"data save {tmp}/again replace"))["permissions"] == [CAMERA])
        app.quit()
    check("the saved data is unchanged", (saved / "apksim-data.bin").read_bytes() == before)
    refused("refused: a test run", "not --instrument", None, "--data-from", str(saved), "--instrument", APK)
    refused("refused: a folder that is none", "not a folder that", "saveb", "--data-from", str(tmp))
    about = json.loads((saved / "apksim-data.json").read_text())
    for key, value, why in (("package", "com.example.other", "is the data of com.example.other"), ("engine", None, "default engine")):
        (saved / "apksim-data.json").write_text(json.dumps(about | {key: value}))
        refused(f"refused: another {key}'s", why, "saveb", "--data-from", str(saved))
    with App(tmp, "third", "--data-slots", "saveb", *screen) as app:
        check("without the option, the slot is as it was left", *has(app, "sdcard=written"))
        app.quit()
    return finish(tmp)


def finish(tmp):
    print("saved-data-check:", "ok" if not failed else f"{failed} failed (logs: {tmp})")
    return failed != 0


def main():
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="saved-data-")).resolve()
    saved = tmp / "saved data"
    typed = str(saved).replace(" ", "%20")
    then = {"prefs": 5, "db": 41, "sdcard": "hello", "setting": "yes", "camera": True}
    with App(tmp, "first", "--fresh", "--data-slots", "savea", "--sdcard-file", "Download/note.txt=text:hello") as app:
        app.prefs("mine", 5)
        app.work("INSERT INTO Preference (`key`, long_value) VALUES ('saved', 41)")
        app.shell("settings put secure saved_check yes")
        app.shell(f"pm grant dev.apksim.composeapp {CAMERA}")
        check("before", app.state() == then, app.state())
        about = json.loads(app.said(f"data save {typed}"))
        check("data save: what it says", about["package"] == "dev.apksim.composeapp" and about["path"] == str(saved) and about["files"] > 3
              and about["permissions"] == [CAMERA] and "notes" not in about, about)
        check("data save: no lock or index of the live database in it", not (saved / "data/.lock").exists() and not list(saved.rglob("*-shm")))
        check("data save: its owner's alone", saved.stat().st_mode & 0o777 == 0o700, oct(saved.stat().st_mode))
        mixed = tmp / "mixed"  # saved data with something else beside it
        shutil.copytree(saved, mixed)
        (mixed / "other.txt").write_text("mine")
        for command, why in ((f"data save {typed}", "exists"), (f"data save {tmp} replace", "is not saved data"), (f"data save {mixed} replace", "other.txt too"), ("data", "usage"),
                             (f"data save {typed} over", "usage")):
            right, answer = app.send(command)
            check(f"refused: {command.split()[-1]}", not right and why in answer, answer)
        slot = str(app.slot())
        right, answer = app.send(f"data save {slot}/copy")
        check("refused: into the app's own data", not right and "own data" in answer, answer)
        app.prefs("mine", 6)
        check("refused: and nothing in a folder with more in it goes", (mixed / "other.txt").read_text() == "mine")
        shutil.rmtree(mixed)
        app.said(f"data save {tmp}/new/folder/save")
        check("data save: makes the folders above", (tmp / "new/folder/save/apksim-data.json").exists())
        shutil.rmtree(tmp / "new")
        app.said("home")  # also with the home screen over the app
        app.said(f"data save {typed} replace")
        app.said("resume")
        check("data save replace", '"6"' in (saved / "data/shared_prefs/mine.xml").read_text())
        app.prefs("mine", 5)
        app.said(f"data save {typed} replace")
        check("nothing is left beside it", sorted(p.name for p in tmp.iterdir()) == ["first.log", "saved data"], list(tmp.iterdir()))
        app.quit()
    # In a slot with other data, which goes.
    with App(tmp, "other", "--fresh", "--data-slots", "saveb") as app:
        app.prefs("other", 1)
        app.quit()
    with App(tmp, "second", "--data-from", str(saved), "--data-slots", "saveb") as app:
        check("--data-from: all of it is there", app.state() == then, app.state())
        check("--data-from: and nothing of what the slot had", app.prefs("other") is None)
        app.prefs("mine", 7)
        # An app that is stopped and started again goes on with what it wrote.
        app.shell("am force-stop dev.apksim.composeapp")
        time.sleep(3)
        app.connect()
        check("a stopped app keeps its changes", app.state() == then | {"prefs": 7}, app.state())
        app.said("open apksim://exit?kind=restart")
        time.sleep(3)
        app.connect()
        check("and so does one that restarts itself", app.state() == then | {"prefs": 7} and " restart: " in app.log.read_text(), app.state())
        app.quit()
    # A `cp` that fails, as when a file goes while it walks the folder.
    tools = tmp / "tools"
    tools.mkdir()
    (tools / "cp").write_text(f'#!/bin/sh\n[ "$1" = -pR ] && exit 1\nexec {shutil.which("cp")} "$@"\n')
    (tools / "cp").chmod(0o755)
    with App(tmp, "third", "--data-slots", "saveb", env=os.environ | {"PATH": f"{tools}:{os.environ['PATH']}"}) as app:
        if sys.platform != "darwin":  # where the folder is cloned, with no cp
            right, answer = app.send(f"data save {typed} replace")
            check("a copy without the open databases is not saved", not right and "not saved" in answer, answer)
        check("without the option, the slot is as it was left", app.state() | {"camera": False} == then | {"prefs": 7, "camera": False}, app.state())
        app.quit()
    check("the saved data is unchanged", '"5"' in (saved / "data/shared_prefs/mine.xml").read_text())

    backups(tmp)

    refused("refused: a test run", "not --instrument", "saveb", "--data-from", str(saved), "--instrument", APK)
    inside = pathlib.Path(slot).with_name("saveb-0.device") / "sdcard" / "copy"
    shutil.copytree(saved, inside)
    refused("refused: in the slot that would be emptied", "would empty", "saveb", "--data-from", str(inside))
    check("and it is still there", (inside / "apksim-data.json").exists())
    refused("refused: a folder that is none", "not a folder that", "saveb", "--data-from", str(tmp))
    about = json.loads((saved / "apksim-data.json").read_text())
    (saved / "apksim-data.json").write_text(json.dumps(about | {"package": "com.example.other"}))
    refused("refused: another app's", "is the data of com.example.other", "saveb", "--data-from", str(saved))
    return finish(tmp)


if __name__ == "__main__":
    sys.exit(art() if ART else main())
