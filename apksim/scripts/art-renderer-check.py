#!/usr/bin/env python3
"""Run the real Wear services and a Watch Face Format APK with the standalone plugin adapter.
Build ART and :assembleDebug :watchface:assembleDebug :formatface:assembleDebug in testapks/wearapp.
"""
import os
from pathlib import Path
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time

from art_plugin_check import build_plugin
from png_pixels import read_png


def check(tmp, mode):
    wear = Path("testapks/wearapp")
    face = (wear / "formatface/build/outputs/apk/debug/formatface-debug.apk").resolve()
    app = wear / "build/outputs/apk/debug/wearapp-debug.apk"
    assert app.exists() and face.exists(), "build :assembleDebug and :formatface:assembleDebug in testapks/wearapp"
    flags = ["--launcher"] if mode == "launcher" else []
    env = dict(os.environ, APKSIM_NO_PIN="1")
    if mode == "runtime":
        runtime = tmp / "runtime.apk"
        shutil.copyfile(wear / "watchface/build/outputs/apk/debug/watchface-debug.apk", runtime)
        env["JAVA_TOOL_OPTIONS"] = f"-Dcheck.runtime={runtime}"
        jar = build_plugin(tmp, Path("scripts/format-runtime-plugin/Runtime.java"), "check.Runtime")
        for permissions, extra, expected in [(0o644, ["--watchface-apk", runtime], "runtime APK must be read-only"),
                                             (0o444, [], "supply the APK with --watchface-apk")]:
            runtime.chmod(permissions)
            result = subprocess.run(["./apksim", "--no-defaults", "--engine", "art", "--headless", "--no-network",
                                     "--device", "watch", "--exit-after-first-frame", "--timeout", "30",
                                     "--plugin", jar, *extra, app], env=env, capture_output=True, text=True, timeout=45)
            output = result.stdout + result.stderr
            assert result.returncode and expected in output, output[-1800:]
            print("PASS", expected, flush=True)
        flags.extend(["--plugin", jar, "--watchface-apk", runtime])
    for name in {"launcher": ("Renderers",), "runtime": (), "wallpaper": ("Wallpaper",), "tiles": ("Renderers", "FormatRenderer")}[mode]:
        jar = build_plugin(tmp, Path("scripts/renderer-plugin") / (name + ".java"), "check." + name)
        flags.extend(["--plugin", jar])
    log = tmp / "renderer.log"
    with log.open("wb") as output:
        proc = subprocess.Popen(["./apksim", "--no-defaults", "--engine", "art", "--headless", "--no-network",
                                 "--device", "watch", "--no-activity", "--permissions", "grant", "--control", "auto",
                                 "--timeout", "120", *flags, "--watchface-apk", face, app],
                                env=env, stdout=output, stderr=subprocess.STDOUT)
    port = None
    try:
        until = time.monotonic() + 60
        while time.monotonic() < until and proc.poll() is None:
            match = re.search(r"control port (\d+)", log.read_text())
            if match:
                port = int(match[1])
                break
            time.sleep(.1)
        assert port, log.read_text()[-1500:]
        with socket.create_connection(("127.0.0.1", port), timeout=45) as sock, sock.makefile("rb") as stream:
            def expect(command, expected="ok"):
                sock.sendall((command + "\n").encode())
                reply = stream.readline().decode().strip()
                assert expected in reply, (command, reply, log.read_text()[-1500:])
                print("PASS", command.split()[0], reply, flush=True)

            def picture():
                shot = tmp / "frame.png"
                expect("shot " + str(shot))
                return read_png(shot)[2]

            if mode == "launcher":
                expect("tile show ClockTile")
                expect("settle", "settled")
                expect("nodes", "Drawn by a plugin")
                expect("tile refresh")
                expect("tile", "container=-1 ear")
                expect("tile show CounterWidgetService small")
                expect("settle", "settled")
                expect("tile", "container=2 ea")
                expect("tile remove")
                expect("launcher", "face")
                return

            if mode == "runtime":
                expect("watchface show " + str(app.resolve()), "that is the app itself, which is not in the Watch Face Format")
                expect("watchface show " + str(face), "ok dev.apksim.formatface")
                expect("watchface status", "shown")
                pixel = picture()
                assert pixel(227, 22)[:3] == (0, 0, 64)
                assert pixel(227, 90)[:3] == (0, 255, 255)
                expect("ambient on")
                pixel = picture()
                assert pixel(227, 22)[:3] == (0, 0, 0)
                assert pixel(227, 90)[:3] == (0, 255, 255)
                expect("ambient off")
                assert picture()(227, 22)[:3] == (0, 0, 64)
                expect("watchface hide")
            elif mode == "wallpaper":
                expect("watchface show " + str(app.resolve()))
                expect("nodes", 'text="Ready"')
                pixel = picture()
                assert pixel(227, 185)[:3] == (255, 0, 0)
                assert pixel(227, 227)[:3] == (0, 255, 255)
                assert pixel(350, 227)[:3] == (0, 0, 64)
                expect("tap 350 227")
                expect("nodes", 'text="Ready"')
                expect("tap 227 227")
                expect("nodes", 'text="Pressed"')
                assert picture()(227, 227)[:3] == (0, 128, 0)
                expect("watchface show " + str(face))
                expect("watchface status", "shown")
                assert picture()(40, 40)[:3] == (0, 0, 64)
                expect("tap 40 40")
                expect("watchface refresh")
                assert picture()(40, 40)[:3] == (0, 128, 0)
                expect("watchface hide")
            else:
                expect("tile list", "ClockTile")
                expect("tile show ClockTile")
                expect("settle", "settled")
                expect("tile", ".ClockTile shown id=1 container=-1 ea")
                expect("nodes", "Drawn by a plugin")
                pixel = picture()
                assert any(pixel(x, y)[:3] == (255, 255, 255) for x in range(80, 375) for y in range(200, 255))
                expect("tile refresh")
                expect("tile", "ear")
                expect("tile show ClockTile")
                expect("settle", "settled")
                expect("tile", "id=1 container=-1 eb")
                expect("tile remove")
                expect("tile", "no tile")
                expect("tile show CounterWidgetService small")
                expect("settle", "settled")
                expect("tile", ".CounterWidgetService shown id=2 container=2 ea")
                expect("tile refresh")
                expect("settle", "settled")
                expect("tile", "container=2 ear")
                until = time.monotonic() + 10
                while time.monotonic() < until and not re.search(r"container=2 ear(pu|up)", log.read_text()):
                    time.sleep(.1)
                expect("tile remove")
                expect("tile show BrokenTile")
                expect("tile", "AssertionError: no such luck")
                expect("watchface show undeclared.apk", "error:")
                expect("watchface show " + str(face))
                expect("watchface status", "shown")
                expect("watchface", "shown")
                assert picture()(40, 40)[:3] == (0, 0, 64)
                expect("tap 40 40")
                assert picture()(40, 40)[:3] == (0, 128, 0)
                expect("ambient on")
                assert picture()(40, 40)[:3] == (0, 0, 0)
                expect("watchface hide")
    finally:
        if port and proc.poll() is None:
            subprocess.run([sys.executable, "scripts/drive.py", str(port), "quit"], check=True)
        proc.wait(timeout=125)
    text = log.read_text()
    assert proc.returncode == 0 and "watch face cleanup:" not in text, text[-1500:]
    if mode == "wallpaper":
        assert "wallpaper surface released" in text and "wallpaper engine released" in text
        print("PASS nested views and wallpaper lifecycle")
        return
    if mode == "runtime":
        print("PASS AndroidX runtime interactive and ambient pixels")
        return
    assert "renderer: id=1 container=-1 earlc" in text and "renderer: id=1 container=-1 eblx" in text
    assert re.search(r"container=2 ear(pu|up)", text), text[-1500:]
    print("PASS tile cleanup and widget update channels")


if __name__ == "__main__":
    for mode in ("launcher", "runtime", "wallpaper", "tiles"):
        with tempfile.TemporaryDirectory(dir="/tmp") as folder:
            check(Path(folder), mode)
