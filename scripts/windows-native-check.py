#!/usr/bin/env python3
"""Exercise an extracted Windows zip, including both PowerShell launchers. No SDK or Docker."""
import os
from pathlib import Path
import re
import shutil
import socket
import struct
import subprocess
import tempfile
import time
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]


def png(path, width, height):
    with path.open("rb") as f:
        assert f.read(8) == b"\x89PNG\r\n\x1a\n"
        assert f.read(8)[4:] == b"IHDR"
        assert struct.unpack(">II", f.read(8)) == (width, height)


def adb(port):
    # Device-side handshake. No external adb installation or persistent emulator registration.
    with socket.create_connection(("127.0.0.1", port), timeout=15) as sock:
        command, data = 0x4e584e43, b"host::\0"
        sock.sendall(struct.pack("<6I", command, 0x01000000, 4096, len(data), sum(data), command ^ 0xffffffff) + data)
        with sock.makefile("rb") as f:
            reply, _, _, size, _, _ = struct.unpack("<6I", f.read(24))
            assert reply == command and size <= 4096 and f.read(size).startswith(b"device::")


def desktop(log, shot):
    control = int(re.search(r"control port (\d+)", log)[1])
    with socket.create_connection(("127.0.0.1", control), timeout=30) as sock, sock.makefile("rwb") as channel:
        def run(line):
            channel.write(line.encode() + b"\n")
            channel.flush()
            result = channel.readline().decode().strip()
            print(line, result[:120])
            return result

        try:
            adb(int(re.search(r"adb device on localhost:(\d+)", log)[1]))
            assert run("window") == "background"
            run("settle 3000")
            assert "open second" in run("nodes").lower()
            if (shot.parent / "work/runtime/libsimaudio.dll").exists():
                for ext in ("h264", "h265", "aac", "mp3"):
                    clip = ROOT / "testapks/media-fixture" / ("clip." + ext)
                    result = run("selftest " + clip.as_posix())
                    assert "WRONG" not in result and result.count(" ok") >= 2, result
            run("rotate right")
            run("settle 3000")
            run("wshot " + shot.as_posix())
            png(shot, 1782, 822)
        finally:
            # The JVM exits without a reply. Check its exit status in check().
            channel.write(b"quit\n")
            channel.flush()


def check(folder):
    with ZipFile(ROOT / "dist/apksim-windows-x64.zip") as archive:
        archive.extractall(folder)
    launcher = ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File", folder / "apksim.ps1", "native", "--no-defaults"]
    apk = folder / "Back test.apk"
    shutil.copyfile(ROOT / "testapks/back-fixture/back-fixture.apk", apk)
    shot = folder / "first frame.png"
    subprocess.run(["powershell.exe", *launcher, "--headless", "--exit-after-first-frame", "--shot", shot, apk],
                   timeout=120, check=True)
    png(shot, 822, 1782)
    jni = ROOT / "work/windows/jni-gles.apk"
    if jni.exists():
        proof = folder / "jni-gles.png"
        subprocess.run(["pwsh.exe", *launcher, "--headless", "--gles", "on", "--exit-after-first-frame",
                        "--shot", proof, jni], timeout=120, check=True)
        png(proof, 822, 1782)
        # The Android cache must survive JVM exit even without Windows symlink privileges.
        shared = folder / "work/cache/data/dev.apksim.backfixture/default/cache/shared.bin"
        assert shared.stat().st_size == 8192 and shared.read_bytes()[4096 + 33] == ord("q")
    fixture = ROOT / "testapks/manifest-fixture"
    tests = subprocess.run(["pwsh.exe", *launcher, "--window", "background", "--jvm", "-Dapksim.testWindow.shots=.",
                            "--instrument", fixture / "manifest-fixture-test.apk",
                            fixture / "manifest-fixture.apk"], cwd=folder, timeout=120, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    print(tests.stdout.decode(errors="replace"))
    tests.check_returncode()
    assert b"OK (4 tests)" in tests.stdout
    captures = list(folder.glob("*.ppm"))
    assert len(captures) == 4
    for capture in captures:
        with capture.open("rb") as f:
            assert f.readline() == b"P6\n" and f.readline() == b"822 1782\n"
    path = folder / "desktop.log"
    with path.open("wb") as out:
        p = subprocess.Popen(["pwsh.exe", *launcher, "--window", "background", "--control", "auto", "--adb", "auto",
                              "--timeout", "90", apk], stdout=out, stderr=subprocess.STDOUT)
        try:
            deadline = time.monotonic() + 90
            while time.monotonic() < deadline and p.poll() is None:
                log = path.read_text(errors="replace")
                if all(s in log for s in ("first-frame", "control port ", "adb device on localhost:")):
                    desktop(log, folder / "rotated.png")
                    assert p.wait(timeout=30) == 0
                    break
                time.sleep(0.2)
            else:
                raise RuntimeError("desktop did not start")
        finally:
            if p.poll() is None:
                subprocess.run(["taskkill", "/T", "/F", "/PID", str(p.pid)], check=False)
                p.wait(timeout=10)
            print(path.read_text(errors="replace"))


if __name__ == "__main__":
    os.environ.pop("APKSIM_HOME", None)
    with tempfile.TemporaryDirectory(dir=ROOT / "work") as temp:
        check(Path(temp))
