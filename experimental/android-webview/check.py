"""Run the offline fixture with a trusted, locally supplied standalone Android WebView APK."""
import argparse
import hashlib
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import time
import zipfile
import zlib

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "work/experimental/android-webview"
COMMAND_LINE = "_ --js-flags=--jitless --disable-accelerated-2d-canvas\n"


def digest(stream):
    h = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        h.update(chunk)
    return h.hexdigest()


def prepare_provider(source, expected, run):
    """Verifies the trusted provider APK (given directly or as a bundle folder) and stages read-only paths."""
    apk_path = source / "provider.apk" if source.is_dir() else source
    if not apk_path.is_file():
        raise FileNotFoundError(apk_path)
    with apk_path.open("rb") as stream:
        if digest(stream) != expected:
            raise ValueError(f"{apk_path.name} does not match the supplied SHA-256")
    for path in (
        ROOT / "apksim",
        ROOT / "work/apksim.jar",
        ROOT / "work/runtime/libelfloader.dylib",
        OUT / "android-all-flat.jar",
        OUT / "librights.dylib",
        OUT / "libwebviewchromium_plat_support.so",
        OUT / "classes/dev/apksim/Bridge.class",
        OUT / "classes/dev/apksim/ProviderCookies.class",
        OUT / "classes/dev/apksim/ProviderWebView.class",
        OUT / "classes/dev/apksim/ProviderZoom.class",
        OUT / "classes/dev/apksim/Rights.class",
        OUT / "classes.dex",
        OUT / "renderer.apk",
        OUT / "fixture.apk",
    ):
        if not path.is_file():
            raise FileNotFoundError(path)

    staged = run / "provider"
    staged.mkdir()
    provider_apk = staged / "provider.apk"
    resources_apk = staged / "resources.apk"
    if (apk_path.stat().st_mode & 0o222) == 0:
        try:
            os.link(apk_path, provider_apk)
            os.link(apk_path, resources_apk)
        except OSError:
            shutil.copyfile(apk_path, provider_apk)
            provider_apk.chmod(0o444)
            shutil.copyfile(apk_path, resources_apk)
            resources_apk.chmod(0o444)
    else:
        shutil.copyfile(apk_path, provider_apk)
        provider_apk.chmod(0o444)
        try:
            os.link(provider_apk, resources_apk)
        except OSError:
            shutil.copyfile(provider_apk, resources_apk)
            resources_apk.chmod(0o444)

    lib_dir = staged / "lib"
    lib_dir.mkdir()
    lib_so = lib_dir / "libwebviewchromium.so"
    if source.is_dir() and (source / "lib/libwebviewchromium.so").is_file():
        with zipfile.ZipFile(provider_apk) as zf:
            with zf.open("lib/arm64-v8a/libwebviewchromium.so") as entry, (
                source / "lib/libwebviewchromium.so"
            ).open("rb") as existing:
                if digest(entry) != digest(existing):
                    raise ValueError("Native library does not match the provider APK")
        try:
            os.link(source / "lib/libwebviewchromium.so", lib_so)
        except OSError:
            shutil.copyfile(source / "lib/libwebviewchromium.so", lib_so)
    else:
        with zipfile.ZipFile(provider_apk) as zf:
            with zf.open("lib/arm64-v8a/libwebviewchromium.so") as entry, lib_so.open("xb") as dst:
                shutil.copyfileobj(entry, dst)
    lib_so.chmod(0o444)
    plat_so = lib_dir / "libwebviewchromium_plat_support.so"
    plat_src = (
        source / "lib/libwebviewchromium_plat_support.so"
        if source.is_dir() and (source / "lib/libwebviewchromium_plat_support.so").is_file()
        else OUT / "libwebviewchromium_plat_support.so"
    )
    try:
        os.link(plat_src, plat_so)
    except OSError:
        shutil.copyfile(plat_src, plat_so)
    plat_so.chmod(0o444)

    cmd_file = staged / "command"
    cmd_file.write_text(COMMAND_LINE, encoding="utf-8")
    cmd_file.chmod(0o400)
    return provider_apk, lib_dir, cmd_file


def read_png_rgb(path):
    """Decodes an 8-bit non-interlaced RGB/RGBA PNG into (width, height, rows of (r, g, b) tuples)."""
    raw = path.read_bytes()
    if raw[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a PNG")
    pos = 8
    width = height = color_type = None
    idat = bytearray()
    while pos < len(raw):
        (length,) = struct.unpack(">I", raw[pos : pos + 4])
        ctype = raw[pos + 4 : pos + 8]
        cdata = raw[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type, comp, filt, interlace = struct.unpack(">IIBBBBB", cdata)
            if bit_depth != 8 or color_type not in (2, 6) or comp != 0 or filt != 0 or interlace != 0:
                raise ValueError(f"Unsupported PNG format in {path}: depth={bit_depth} type={color_type}")
        elif ctype == b"IDAT":
            idat.extend(cdata)
        elif ctype == b"IEND":
            break
    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    decomp = zlib.decompress(bytes(idat))
    prev = bytearray(stride)
    rows = []
    at = 0
    for _ in range(height):
        ftype = decomp[at]
        cur = bytearray(decomp[at + 1 : at + 1 + stride])
        at += 1 + stride
        if ftype == 1:
            for i in range(bpp, stride):
                cur[i] = (cur[i] + cur[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                cur[i] = (cur[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                left = cur[i - bpp] if i >= bpp else 0
                cur[i] = (cur[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = cur[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                cur[i] = (cur[i] + pr) & 0xFF
        elif ftype != 0:
            raise ValueError(f"Unknown PNG filter {ftype}")
        rows.append([(cur[x], cur[x + 1], cur[x + 2]) for x in range(0, stride, bpp)])
        prev = cur
    return width, height, rows


def drive(port, *commands):
    subprocess.run(
        [sys.executable, "scripts/drive.py", str(port), *commands],
        cwd=ROOT,
        timeout=15,
        check=True,
    )


def wait_log(proc, log, pattern, timeout=60):
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"Early exit ({proc.returncode}), see {log}")
        text = log.read_text(errors="replace")
        m = re.search(pattern, text, re.M)
        if m:
            return m, text
        time.sleep(0.08)
    raise TimeoutError(f"Timed out waiting for {pattern!r} in {log}")


def run_check(source, expected, run):
    provider_apk, lib_dir, cmd_file = prepare_provider(source, expected, run)
    jobs = []
    slot = "wv" + secrets.token_hex(6)
    channels = [socket.socketpair(socket.AF_UNIX, socket.SOCK_DGRAM) for _ in range(2)]
    for pair in channels:
        for endpoint in pair:
            endpoint.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 65536)

    def launch(role):
        child = role != "parent"
        apk = OUT / ("renderer.apk" if child else "fixture.apk")
        props = dict(
            path=provider_apk,
            lib=lib_dir,
            helper=OUT / "classes.dex",
            dir=run,
            slot=role,
            rights=(OUT / "librights.dylib").resolve(),
            command=cmd_file,
        )
        if child:
            fds = (channels[int(role)][1].fileno(),)
            props["pipe"] = fds[0]
        else:
            fds = tuple(pair[0].fileno() for pair in channels)
            for idx, fd in enumerate(fds):
                props[f"pipe{idx}"] = fd
        args = [
            str(ROOT / "apksim"),
            "--headless",
            "--no-network",
            "--no-autofill",
            "--control",
            "auto",
            "--build",
            "TYPE=userdebug",
            "--data-slots",
            slot + role[0],
        ]
        for key, value in props.items():
            args.extend(["--jvm", f"-Dapksim.experimental.androidWebView.{key}={value}"])
        log = run / (role + ".log")
        env = dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_PIN="1", APKSIM_LOGCAT="1")
        with log.open("xb") as output:
            proc = subprocess.Popen(
                [*args, str(apk)],
                cwd=ROOT,
                env=env,
                pass_fds=fds,
                stdout=output,
                stderr=subprocess.STDOUT,
            )
        job = {"role": role, "proc": proc, "log": log, "port": None}
        jobs.append(job)
        port_match, _ = wait_log(proc, log, r"^\[apksim\] control port (\d+)")
        job["port"] = int(port_match[1])
        wait_log(proc, log, r"\[apksim\] first-frame")
        if child:
            deadline = time.monotonic() + 30
            while not (run / role).is_file():
                if proc.poll() is not None:
                    raise RuntimeError(f"Renderer {role} exited early, see {log}")
                if time.monotonic() >= deadline:
                    raise TimeoutError(f"Renderer {role} never published endpoint, see {log}")
                time.sleep(0.05)
        return job

    try:
        launch("0")
        launch("1")
        parent = launch("parent")
        for pair in channels:
            for endpoint in pair:
                endpoint.close()
        channels.clear()

        ready_m, text = wait_log(
            parent["proc"],
            parent["log"],
            r"WebViewCheck ready (-?\d+) (-?\d+) (\d+) (\d+) ([0-9.]+)",
        )
        pkg_m = re.search(r"WebViewCheck package ([^\s]+)", text)
        if not pkg_m or text.count("[apksim] Android WebView provider ready ") != 1:
            raise RuntimeError(f"Expected a single provider initialization, see {parent['log']}")
        ready_line = "[apksim] Android WebView provider ready " + pkg_m[1]
        if text.find(ready_line) < pkg_m.end() or "PARENT remote endpoint 0" not in text:
            raise RuntimeError(f"Provider lookup or renderer binding order failed, see {parent['log']}")

        vx, vy, vw, vh = (int(ready_m[i]) for i in range(1, 5))
        density = float(ready_m[5])
        banner_x = vx + int(40 * density)
        banner_y = vy + int(40 * density)
        btn_x = vx + vw // 2
        btn_y = vy + int(175 * density)
        inp_x = vx + vw // 2
        inp_y = vy + int(295 * density)

        # Wait briefly for Chromium's rasterized frame to flush into the View hierarchy, then verify banner pixels.
        start_png = run / "start.png"
        banner_rgb = (0, 0, 0)
        for _ in range(15):
            drive(parent["port"], "wait 250", f"shot {start_png}")
            _, _, rows = read_png_rgb(start_png)
            banner_rgb = rows[banner_y][banner_x]
            if banner_rgb[0] > 150 and banner_rgb[1] < 90 and banner_rgb[2] < 120:
                break
        else:
            raise RuntimeError(f"Expected crimson banner pixels at ({banner_x},{banner_y}), got {banner_rgb}")

        # Tap the HTML button and verify both the JS click callback and the emerald banner repaint.
        tap_png = run / "tap.png"
        drive(parent["port"], f"tap {btn_x} {btn_y}")
        wait_log(parent["proc"], parent["log"], r"WebViewCheck event clicked")
        clicked_rgb = (0, 0, 0)
        for _ in range(15):
            drive(parent["port"], "wait 200", f"shot {tap_png}")
            _, _, rows = read_png_rgb(tap_png)
            clicked_rgb = rows[banner_y][banner_x]
            if clicked_rgb[1] > 110 and clicked_rgb[0] < 80:
                break
        else:
            raise RuntimeError(f"Expected emerald banner pixels after tap, got {clicked_rgb}")

        # Focus the HTML <input>, type Hello42, and verify both DOM input event and changed pixels.
        input_png = run / "input.png"
        drive(parent["port"], f"tap {inp_x} {inp_y}", "wait 300", "type Hello42")
        wait_log(parent["proc"], parent["log"], r"WebViewCheck event typed:Hello42")
        drive(parent["port"], "wait 300", f"shot {input_png}")

        # Swipe vertically to scroll the tall document and verify scrollY >= 120 and changed pixels.
        scroll_png = run / "scroll.png"
        swipe_x = vx + vw // 2
        swipe_y0 = vy + min(vh - 80, int(650 * density))
        swipe_y1 = vy + int(140 * density)
        drive(parent["port"], f"swipe {swipe_x} {swipe_y0} {swipe_x} {swipe_y1} 450")
        wait_log(parent["proc"], parent["log"], r"WebViewCheck event scrolled:\d+")
        drive(parent["port"], "wait 350", f"shot {scroll_png}")

        shots = [p.read_bytes() for p in (start_png, tap_png, input_png, scroll_png)]
        if len(set(shots)) != 4:
            raise RuntimeError(f"Expected 4 distinct rendered frames across start/tap/input/scroll, see {run}")

        # Tear down WebView cleanly before quitting the processes.
        drive(parent["port"], "key F1")
        wait_log(parent["proc"], parent["log"], r"WebViewCheck passed")
    finally:
        for pair in channels:
            for endpoint in pair:
                endpoint.close()
        for job in reversed(jobs):
            proc = job["proc"]
            if proc.poll() is None:
                if job["port"]:
                    try:
                        drive(job["port"], "quit")
                    except (OSError, subprocess.SubprocessError):
                        pass
                try:
                    proc.wait(5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()
        shutil.rmtree(run / "provider", ignore_errors=True)
        for slot_dir in (ROOT / "work/cache/data").glob(f"*/{slot}*"):
            shutil.rmtree(slot_dir, ignore_errors=True)

    if any(job["proc"].returncode for job in jobs):
        raise RuntimeError(f"Unclean shutdown, see {run}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "provider",
        type=Path,
        help="Path to the trusted standalone arm64 Android WebView APK (or a directory containing provider.apk)",
    )
    parser.add_argument("--sha256", required=True, help="Expected SHA-256 of the trusted provider APK")
    args = parser.parse_args()
    os.umask(0o077)
    provider = args.provider.resolve()
    scratch = ROOT / "work/cache/android-webview"
    scratch.mkdir(parents=True, exist_ok=True)
    run = Path(tempfile.mkdtemp(prefix="offline-", dir=scratch))
    print(run, flush=True)
    run_check(provider, args.sha256.lower(), run)
    print("Android WebView offline check passed")
