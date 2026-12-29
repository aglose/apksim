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
def device(apk, serial, folder):
    if serial:
        yield serial
        return
    log = folder / "instance.log"
    with log.open("w") as out:
        proc = subprocess.Popen([ROOT / "apksim", "--headless", "--no-autofill", "--fresh", "--data-slots", "artemischeck",
                                 "--control", "auto", "--adb", "auto", apk], stdout=out, stderr=out,
                                env=dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1"))
    control = None
    try:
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
        subprocess.run([ADB, "connect", serial], check=True, timeout=30)
        yield serial
    finally:
        if serial:
            subprocess.run([ADB, "disconnect", serial], timeout=30)
        if control and proc.poll() is None:
            subprocess.run([sys.executable, ROOT / "scripts/drive.py", control[1], "quit"], timeout=30, check=True)
        proc.wait(timeout=30)


def check(serial, folder):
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
    assert "Success" in adb("install", "-r", "-g", str(apk))
    old = {k: shell("settings", "get", "secure", k) for k in ("enabled_accessibility_services", "accessibility_enabled")}
    port = None
    try:
        assert "versionCode=37" in shell("dumpsys", "package", PACKAGE)
        shell("settings", "put", "secure", "enabled_accessibility_services", SERVICE)
        shell("settings", "put", "secure", "accessibility_enabled", "1")
        assert SERVICE in shell("settings", "get", "secure", "enabled_accessibility_services").split(":")
        port = adb("forward", "tcp:0", "tcp:18888")
        ping = request("/ping")
        assert ping["protocol_version"] == 2 and ping["version_name"] == "v37" and not ping["token_set"]
        request("/dump_xml", status=401)
        token = secrets.token_hex(24)
        authorize(token)
        assert request("/ping", token)["authenticated"]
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
        authorize(secrets.token_hex(24))
        request("/snapshot", token, status=401)
        stub(apk, 38)
        assert "Success" in adb("install", "-r", "-g", str(apk))
        ping = request("/ping")
        assert ping["version_code"] == 38 and not ping["token_set"]
    finally:
        for k, v in old.items():
            if not v or v == "null":
                shell("settings", "delete", "secure", k)
            else:
                shell("settings", "put", "secure", k, v)
        assert "Success" in shell("pm", "uninstall", PACKAGE)
        if port:
            try:
                request("/ping")
            except (ConnectionError, http.client.RemoteDisconnected):
                pass
            else:
                raise AssertionError("helper still answering after uninstall")
            finally:
                adb("forward", "--remove", "tcp:" + port)
    print("ARTEMIS helper v2 passed (first snapshot %.1f ms, warm median %.1f ms)" % (elapsed, statistics.median(warm)))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", nargs="?")
    parser.add_argument("--serial")
    args = parser.parse_args()
    if bool(args.apk) == bool(args.serial):
        parser.error("give APP.apk or --serial SERIAL")
    with tempfile.TemporaryDirectory() as tmp, device(args.apk, args.serial, Path(tmp)) as serial:
        check(serial, Path(tmp))
