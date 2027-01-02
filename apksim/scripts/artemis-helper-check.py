#!/usr/bin/env python3
"""Exercise the ARTEMIS helper v2 client sequence on ComposeApp, without ARTEMIS or a helper download.
Run with APP.apk for a private headless instance, or --serial localhost:PORT on CI's connected test app.
"""
import argparse
import base64
import contextlib
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import time
import xml.etree.ElementTree as ET
import zipfile

ROOT = Path(__file__).resolve().parents[1]
ADB = os.environ.get("ADB", "adb")
PACKAGE = "com.artemis.helper"
SERVICE = PACKAGE + "/.ArtemisAccessibilityService"


def stub(apk, code):
    """Binary manifest only. An Android string pool, a start tag with three attributes and its end tag."""
    names = ["manifest", "package", PACKAGE, "http://schemas.android.com/apk/res/android",
             "versionCode", "versionName", "v" + str(code)]
    data, offsets = bytearray(), bytearray()
    for name in names:
        offsets += struct.pack("<I", len(data))
        data += bytes([len(name), len(name)]) + name.encode() + b"\0"
    data += b"\0" * (-len(data) % 4)
    start = 28 + len(offsets)
    pool = struct.pack("<HH6I", 1, 28, start + len(data), len(names), 0, 0x100, start, 0) + offsets + data
    tag = struct.pack("<HHIIiii6H", 0x102, 16, 96, 1, -1, -1, 0, 20, 20, 3, 0, 0, 0)
    for ns, key, kind, value in [(-1, 1, 3, 2), (3, 4, 16, code), (3, 5, 3, 6)]:
        tag += struct.pack("<iiiHBBI", ns, key, -1, 8, 0, kind, value)
    end = struct.pack("<HHIIiii", 0x103, 16, 24, 1, -1, -1, 0)
    with zipfile.ZipFile(apk, "w") as z:
        z.writestr("AndroidManifest.xml", struct.pack("<HHI", 3, 8, 8 + len(pool + tag + end)) + pool + tag + end)


@contextlib.contextmanager
def device(apk, serial, folder, *options):
    if serial:
        yield serial
        return
    log = folder / "instance.log"
    with log.open("w") as out:
        proc = subprocess.Popen([ROOT / "apksim", "--headless", "--no-autofill", "--fresh", "--data-slots", "artemischeck",
                                 "--control", "auto", "--adb", "auto", *options, Path(apk).resolve()],
                                cwd=folder, stdout=out, stderr=out,
                                env=dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1",
                                         APKSIM_HOME=str(folder), APKSIM_NO_TRAIN="1"))
    control = None

    def stop():
        # Only this Popen child is ours. A port can already belong to a different instance.
        if proc.poll() is not None:
            return
        try:
            if control:
                subprocess.run([sys.executable, ROOT / "scripts/drive.py", control[1], "quit"], timeout=30, check=True)
                proc.wait(timeout=30)
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=10)

    with contextlib.ExitStack() as cleanup:
        cleanup.callback(stop)
        end = time.monotonic() + 90
        while time.monotonic() < end and proc.poll() is None:
            text = log.read_text(errors="replace")
            control = re.search(r"control port (\d+)", text)
            port = re.search(r"adb device on localhost:(\d+)", text)
            if control and port and "first-frame" in text:
                break
            time.sleep(.1)
        else:
            raise RuntimeError("headless instance did not start: " + log.read_text(errors="replace")[-1000:])
        serial = "localhost:" + port[1]
        cleanup.callback(subprocess.run, [ADB, "disconnect", serial], timeout=30, check=True)
        subprocess.run([ADB, "connect", serial], check=True, timeout=30)
        yield serial


def check(serial, folder, recording=False):
    def adb(*args):
        return subprocess.check_output([ADB, "-s", serial, *args], text=True, timeout=60).strip()

    def shell(*args):
        return adb("shell", *args)

    def authorize(value):
        assert "result=0" in shell("am", "broadcast", "-n", PACKAGE + "/.TokenReceiver", "-a", PACKAGE + ".SET_TOKEN",
                                   "--es", "token", value)

    def request(path, key=None, payload=None, status=200):
        with contextlib.closing(http.client.HTTPConnection("127.0.0.1", int(port), timeout=15)) as c:
            headers = {"X-Artemis-Token": key} if key else {}
            body = json.dumps(payload, ensure_ascii=False).encode() if payload is not None else None
            c.request("POST" if body else "GET", path, body, headers)
            response = c.getresponse()
            data = response.read()
            assert response.status == status, (path.split("?")[0], response.status, data[:100])
            return data.decode() if response.getheader("Content-Type").startswith("application/xml") else json.loads(data)

    def action(cmd, **args):
        assert request("/action", token, dict(cmd=cmd, **args))["success"], cmd

    adb("wait-for-device")
    shell("apksim", "restart")
    shell("apksim", "settle", "15000", "200")
    # adbutils app_current's first query must work without a piped shell fallback.
    focus = re.search(r"mCurrentFocus=Window\{.*\s+([^\s]+)/([^\s]+)\}", shell("dumpsys", "window", "windows"))
    assert focus and focus[1] == "dev.apksim.composeapp" and focus[2].endswith("MainActivity")
    assert re.search(r"^\s*\d+\s+dev.apksim.composeapp$", shell("ps", "-A", "-o", "PID,ARGS"), re.M)
    shell("pkill", "-f", "screenrecord")
    apk = folder / "helper.apk"
    stub(apk, 37)

    def restore(k, v):
        if not v or v == "null":
            shell("settings", "delete", "secure", k)
        else:
            shell("settings", "put", "secure", k, v)

    def uninstall():
        assert "Success" in shell("pm", "uninstall", PACKAGE)
        if port:
            try:
                request("/ping")
            except (ConnectionError, http.client.RemoteDisconnected):
                return
            raise AssertionError("helper still answering after uninstall")

    port = None
    with contextlib.ExitStack() as cleanup:
        # Keep the forward through the uninstall probe, even if a settings restore fails.
        cleanup.callback(lambda: port and adb("forward", "--remove", "tcp:" + port))
        assert "Success" in adb("install", "-r", "-g", str(apk))
        cleanup.callback(uninstall)
        assert "versionCode=37" in shell("dumpsys", "package", PACKAGE)
        for k, v in (("enabled_accessibility_services", SERVICE), ("accessibility_enabled", "1")):
            cleanup.callback(restore, k, shell("settings", "get", "secure", k))
            shell("settings", "put", "secure", k, v)
        assert SERVICE in shell("settings", "get", "secure", "enabled_accessibility_services").split(":")
        port = adb("forward", "tcp:0", "tcp:18888")
        ping = request("/ping")
        assert ping["protocol_version"] == 2 and ping["version_name"] == "v37" and not ping["token_set"]
        request("/dump_xml", status=401)
        token = secrets.token_hex(24)
        authorize(token)
        assert request("/ping", token)["authenticated"]
        # Neither read has an EOF. Both streams must expire while the transport stays usable.
        address = ("127.0.0.1", int(port))
        with socket.create_connection(address, timeout=15) as head, socket.create_connection(address, timeout=15) as body:
            head.sendall(b"GET /ping HTTP/1.1\r\nHost:")
            body.sendall(b"POST /action HTTP/1.1\r\nContent-Length: 20\r\n\r\n{")
            assert shell("apksim", "ping") == "pong"
            assert head.recv(1) == body.recv(1) == b""
            assert request("/ping", token)["authenticated"] and shell("apksim", "ping") == "pong"
        request("/action", "bad", {"cmd": "tap", "x": 733, "y": 1533}, 401)
        start = time.monotonic()
        shot = request("/snapshot?fields=xml", token)
        elapsed = (time.monotonic() - start) * 1000
        assert shot["success"] and shot["has_screenshot"] and "elements" not in shot
        assert (shot["width"], shot["height"], shot["rotation"]) == (822, 1782, 0)
        assert base64.b64decode(shot["screenshot_base64"], validate=True).startswith(b"\xff\xd8\xff")
        ET.fromstring(shot["xml"])
        count = int(re.search(r"FAB clicks: (\d+)", shot["xml"])[1])
        warm = []
        for _ in range(5):
            start = time.monotonic()
            sample = request("/snapshot?fields=xml", token)
            warm.append((time.monotonic() - start) * 1000)
            assert sample["has_screenshot"] and f"FAB clicks: {count}" in sample["xml"]
        assert "FAB clicks:" in request("/hierarchy.xml?token=" + token)
        action("tap", x=733.0, y=1533.0)
        shell("apksim", "settle")
        assert f"FAB clicks: {count + 1}" in request("/dump_xml", token)
        dump = request("/dump?fields=xml,elements", token)
        assert any(n["text"] == f"FAB clicks: {count + 1}" and n["parsed_bounds"] for n in dump["elements"])
        assert not request("/action", token, {"cmd": "quit"})["success"]
        action("tap", x=300, y=1690)
        shell("apksim", "settle")
        shell("apksim", "tap-text", "Trip", "note")
        shell("apksim", "settle")
        action("type", text="Café")
        shell("apksim", "settle")
        action("type", text="  12", append=True)
        shell("apksim", "settle")
        assert "Café  12" in request("/dump_xml", token)
        action("clear")
        shell("apksim", "settle")
        assert "Café" not in request("/dump_xml", token)
        shell("apksim", "open", "apksim://edittext")
        shell("apksim", "settle")
        action("type", text="7", append=True)
        shell("apksim", "settle")
        assert 'text="7"' in request("/dump_xml", token)
        if recording:
            # Only our private instance has the local TLS fixture mapped in. Compose reports bullets
            # for the password, so the recorder cannot recover the value by reading the editor.
            shell("apksim", "rec", "on", "input", "net")
            shell("apksim", "rec", "checkpoint", "now")
            action("clear")
            shell("apksim", "open", "apksim://network?signin=1")
            shell("apksim", "settle")
            shell("apksim", "tap-text", "Password")
            shell("apksim", "settle")
            password = "correct horse"  # scripts/network-fixture.py
            action("type", text=password)
            shell("apksim", "settle")
            assert not request("/action", token, dict(cmd="type", append=True, text="x"))["success"]
            shell("apksim", "tap-text", "Sign", "in")
            for _ in range(100):
                if "signin: 200" in request("/dump_xml", token):
                    break
                time.sleep(.1)
            else:
                raise AssertionError("fixture sign-in failed")
            assert shell("apksim", "rec", "save", "helper.apkrec").startswith("saving")
            for _ in range(100):
                if "KB in" in shell("apksim", "rec"):
                    break
                time.sleep(.1)
            shell("apksim", "rec", "off")
            with zipfile.ZipFile(folder / "helper.apkrec") as bundle:
                har = bundle.read("network.har")
                entries = json.loads(har)["log"]["entries"]
                signin, = [e for e in entries if e["request"]["url"].endswith("/v1/signin")]
                journal = bundle.read("input.jsonl")
                assert password.encode() not in har + journal and signin.get("_apksimRedactedInput")
                assert json.loads(signin["request"]["postData"]["text"])["password"] == "x" * len(password)
                commands = [json.loads(line).get("cmd", []) for line in journal.splitlines()]
                assert [cmd for cmd in commands if cmd[:1] == ["clear-text"]] == [["clear-text"]]
        # adb answers once the keys are queued. Do not settle before the helper's edit.
        shell("apksim", "open", "apksim://edittext")
        shell("apksim", "settle")
        failures = []
        for cmd in ("clear", "type"):
            shell("input", "text", "abc" * 16)
            action(cmd, **({"text": "Done"} if cmd == "type" else {}))
            shell("apksim", "settle", "8000")
            xml = request("/dump_xml", token)
            if "abc" in xml or (cmd == "type" and 'text="Done"' not in xml):
                failures.append(cmd + " overtook queued text")

        # The editor remains visible and locally focused behind a non-modal dialog.
        shell("apksim", "open", "apksim://edittext?window=dialog")
        shell("apksim", "settle")
        before = shell("apksim", "nodes")
        assert "Original" in before and "overlay" in before.lower(), before
        edit = subprocess.run([ADB, "-s", serial, "shell", "apksim", "replace64", "Q2hhbmdlZA=="],
                              text=True, capture_output=True, timeout=30)
        # Legacy adb shell transports report zero even when the command returns an error.
        if "error: cannot clear the focused editor" not in edit.stdout or "Original" not in shell("apksim", "nodes"):
            failures.append("replacement behind dialog")
        for cmd in ("clear", "type"):
            if request("/action", token, dict(cmd=cmd, text="Changed"))["success"] or "Original" not in shell("apksim", "nodes"):
                failures.append(cmd + " accepted behind dialog")
        shell("apksim", "back")
        shell("apksim", "settle")
        assert not failures, failures
        for screen, package in (("home", "com.android.launcher3"), ("lock", "com.android.systemui")):
            shell("apksim", screen)
            try:
                hidden = request("/snapshot", token)
                assert package in hidden["xml"] and not hidden["has_screenshot"] and "screenshot_base64" not in hidden
            finally:
                shell("apksim", "resume")
            shell("apksim", "settle")
            assert request("/snapshot", token)["has_screenshot"]
        # The chart appears after one second. No nodes, ui or wait-until call can wake it first.
        shell("apksim", "open", "apksim://own-nodes?bars=late")
        shell("apksim", "settle")
        time.sleep(1.2)
        assert "bar 1" in request("/dump_xml", token)
        assert "bar 2" in request("/snapshot", token)["xml"]
        authorize(secrets.token_hex(24))
        request("/snapshot", token, status=401)
        stub(apk, 38)
        assert "Success" in adb("install", "-r", "-g", str(apk))
        ping = request("/ping")
        assert ping["version_code"] == 38 and not ping["token_set"]
    # The next check in the shared adb session traces a tap on the Home screen's FAB.
    # The chart left by the last snapshot has no such button and the tap draws no frame.
    shell("apksim", "restart")
    shell("apksim", "settle", "15000", "200")
    assert "FAB clicks:" in shell("apksim", "nodes"), "Home screen missing after helper check"
    print("ARTEMIS helper v2 passed (first snapshot %.1f ms, warm median %.1f ms)" % (elapsed, statistics.median(warm)))


def cleanup_check():
    """A broken check, restore, uninstall, disconnect and quit still release the forward and owned child."""
    from unittest.mock import Mock, patch

    calls = []

    def answer(argv, **kwargs):
        args = tuple(argv[3:])
        calls.append(args)
        if args[:3] in (("shell", "settings", "delete"), ("shell", "pm", "uninstall")):
            raise OSError("cleanup failed")
        return {("shell", "dumpsys", "window", "windows"): "mCurrentFocus=Window{1 dev.apksim.composeapp/.MainActivity}",
                ("shell", "ps", "-A", "-o", "PID,ARGS"): "1 dev.apksim.composeapp",
                ("shell", "dumpsys", "package", PACKAGE): "versionCode=37",
                ("shell", "settings", "get", "secure", "enabled_accessibility_services"): SERVICE,
                ("forward", "tcp:0", "tcp:18888"): "1234"}.get(args, "Success" if args[0] == "install" else "null")

    def run(argv, **kwargs):
        if argv[1] != "connect":
            raise OSError("disconnected")

    proc = Mock()
    proc.poll.return_value = None
    with tempfile.TemporaryDirectory() as tmp, patch.object(subprocess, "Popen", return_value=proc), \
            patch.object(subprocess, "run", side_effect=run), patch.object(subprocess, "check_output", side_effect=answer), \
            patch.object(Path, "read_text", return_value="control port 1 adb device on localhost:2 first-frame"), \
            patch.object(http.client, "HTTPConnection", side_effect=OSError("failed ping")):
        with contextlib.suppress(OSError), device("test.apk", None, Path(tmp)) as serial:
            check(serial, Path(tmp))
    assert ("shell", "settings", "delete", "secure", "accessibility_enabled") in calls
    assert calls[-3:] == [("shell", "settings", "put", "secure", "enabled_accessibility_services", SERVICE),
                          ("shell", "pm", "uninstall", PACKAGE), ("forward", "--remove", "tcp:1234")]
    proc.terminate.assert_called_once()
    proc.wait.assert_called_once()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", nargs="?")
    parser.add_argument("--serial")
    args = parser.parse_args()
    if bool(args.apk) == bool(args.serial):
        parser.error("give APP.apk or --serial SERIAL")
    cleanup_check()
    with tempfile.TemporaryDirectory() as tmp, contextlib.ExitStack() as cleanup:
        folder = Path(tmp).resolve()
        options = []
        if args.apk:
            fixture = cleanup.enter_context(subprocess.Popen(
                [sys.executable, ROOT / "scripts/network-fixture.py", folder], stdout=subprocess.PIPE, text=True))
            cleanup.callback(fixture.terminate)
            ready = re.fullmatch(r"ready (\d+)", fixture.stdout.readline().strip())
            assert ready, "network fixture did not start"
            options = ["--network-host", "api.apksim.test=127.0.0.1:" + ready[1], "--network-trust", folder / "cert.pem"]
        serial = cleanup.enter_context(device(args.apk, args.serial, folder, *options))
        check(serial, folder, recording=bool(args.apk))
