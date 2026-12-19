#!/usr/bin/env python3
"""Check the packaged scan of the test app plus small inputs for individual findings. No runtime needed."""
import io
import json
from pathlib import Path
import runpy
import struct
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
compat = runpy.run_path(str(ROOT / "scripts/compat.py"))


def check_app(report):
    assert report["package"] == "dev.apksim.composeapp" and report["targetSdk"] == 36
    assert report["dexFiles"] and report["hostAbi"] in report["abis"]
    findings = {f["check"]: f for f in report["findings"]}
    for key in ("camera", "biometrics", "ble"):
        assert findings[key]["status"] == "partial", key
    assert "--permissions grant" in findings["permissions"]["message"]
    libs = {lib["name"]: lib for lib in report["libraries"]}
    for name in ("libloaderfixture.so", "libbitmapfixture.so"):
        lib = libs[name]
        assert lib["aligned16k"] and not lib["sharedCodeData16k"], lib
        assert not lib["missingImports"], lib
    # RELRO may share a code page. Ordinary writable data may not.
    for name, conflict in (("4k", False), ("norelro", True)):
        lib = libs["libpagefixture" + name + ".so"]
        assert not lib["aligned16k"] and lib["sharedCodeData16k"] == conflict, lib
    assert "--move-shared-data" in findings["pages"]["message"]


def check_dex():
    # Type IDs, one method ID and its prototype. A WebView string alone must not count.
    strings = ["Landroid/graphics/Movie;", "I", "Lorg/chromium/net/CronetEngine;",
               "Lio/ktor/client/engine/cio/CIO;", "Landroidx/sqlite/driver/bundled/BundledSQLiteDriver;",
               "Lcom/google/android/gms/common/GoogleApiAvailability;", "Landroid/webkit/WebView;", "duration"]
    d = bytearray(188)
    d[:8] = b"dex\n039\0"
    struct.pack_into("<10I", d, 56, 8, 112, 6, 144, 1, 168, 0, 0, 1, 180)
    for i, s in enumerate(strings):
        struct.pack_into("<I", d, 112+4*i, len(d))
        d.extend(bytes([len(s)]) + s.encode() + b"\0")
    struct.pack_into("<6I", d, 144, *range(6))
    struct.pack_into("<IIIHHI", d, 168, 1, 1, 0, 0, 0, 7)
    for result in (1, 0):
        struct.pack_into("<I", d, 172, result)
        surfaces, defaults = set(), set()
        compat["dex_refs"](d, compat["framework_stubs"](), surfaces, defaults)
        assert surfaces == {"play-services", "cronet", "ktor-cio", "bundled-sqlite"}, surfaces
        assert defaults == ({"android.graphics.Movie.duration()I"} if result else set()), defaults


def check_imports():
    symbols = {"eglInitialize", "glBindBuffer", "slCreateEngine", "SL_IID_PLAY", "__unknown_bionic"}
    libs = {"client": ([], symbols | {"optional", "provided", "shim", "glGetString"}, [], {"optional"}),
            "other": ([], [], ["provided"], set())}
    assert compat["so"].missing(libs, {"shim", "glGetString"}) == {"client": sorted(symbols)}


def check_inputs(apk, tmp):
    def run(*args):
        return subprocess.run([ROOT / "apksim", "compat", *args], capture_output=True, text=True, cwd=tmp)

    with zipfile.ZipFile(ROOT / "testapks/split-fixture/split-fixture.apks") as archive:
        split = archive.read("splits/feature-master.apk")
    path = tmp / "test split.apk"
    path.write_bytes(split)
    result = run(path)
    assert result.returncode == 0 and "complete .apks" in result.stdout, result
    with zipfile.ZipFile(io.BytesIO(split)) as z:
        manifest = z.read("AndroidManifest.xml")
    abi = compat["ABI"]
    with zipfile.ZipFile(apk) as z:
        data = z.read(f"lib/{abi}/libbitmapfixture.so")
    # Change one known shim import in a copy of the fixture to a name the loader cannot supply.
    old = b"AndroidBitmap_getInfo"
    new = b"AndroidBitmap_unknown"
    assert len(old) == len(new) and old in data
    for target in (abi, "armeabi-v7a"):
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("AndroidManifest.xml", manifest)
            z.writestr(f"lib/{target}/libfixture.so", data.replace(old, new))
        result = run("--json", path)
        assert result.returncode == 0, result
        report = json.loads(result.stdout)
        if target == abi:
            assert report["libraries"][0]["missingImports"] == [new.decode()], report
        else:
            assert not report["libraries"] and any(f["check"] == "abi" and f["status"] == "likely blocker"
                                                   for f in report["findings"]), report
    path.write_bytes(b"not a zip")
    result = run("--json", path)
    assert result.returncode == 2 and not result.stdout and "Traceback" not in result.stderr, result


if __name__ == "__main__":
    apk = Path(sys.argv[1]).resolve()
    check_app(json.loads(Path(sys.argv[2]).read_text()) if len(sys.argv) > 2 else compat["scan"](apk))
    check_dex()
    check_imports()
    with tempfile.TemporaryDirectory() as tmp:
        check_inputs(apk, Path(tmp))
    print("compat-check: ok")
