#!/usr/bin/env python3
"""Build a Windows x64 archive from a prepared checkout on any build host."""
import io
from pathlib import Path
from zipfile import ZipFile, ZIP_DEFLATED, ZIP_STORED

ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ROOT / "work/runtime"
OUTPUT = ROOT / "dist/apksim-windows-x64.zip"


def resources(jar):
    # Robolectric looks up this jar by name. As in docker/Dockerfile, the flat jar
    # provides classes and the native runtime reads its files from disk.
    buf = io.BytesIO()
    with ZipFile(jar) as src, ZipFile(buf, "w", ZIP_DEFLATED) as dst:
        for name in src.namelist():
            if name.endswith(("/", ".class")) or name.startswith(("native/", "icu/", "fonts/", "hyphen-data/")):
                continue
            dst.writestr(name, src.read(name))
    return buf.getvalue()


def files():
    for name in ("apksim", "apksim.ps1", "LICENSE", "NOTICE", "THIRD-PARTY-NOTICES.md",
                 "scripts/windows-sdk.ps1", "scripts/windows-sandbox.ps1", "scripts/wsl.sh", "scripts/wsl-sandbox.sh",
                 "scripts/windows-angle.sh", "scripts/windows-codecs.sh", "scripts/build-windows-native.sh",
                 "scripts/windows-engine-check.py", "scripts/windows-gl.py", "native/windows/gl.txt", "scripts/windows-jni.py", "scripts/windows-imports.py", "docker/scripts.list", "work/apksim.jar",
                 "work/experimental/gms-location.jar", "work/experimental/gms-wearable.jar",
                 "work/runtime/android-all-flat.jar", "work/runtime/icu/icudt.dat",
                 "work/runtime/libandroid_runtime.dll", "work/runtime/robolectric-nativeruntime.dll"):
        yield ROOT / name
    for name in (ROOT / "docker/scripts.list").read_text().splitlines():
        if name and not name.startswith("#"):
            yield ROOT / "scripts" / name
    for folder in ("native", "native/linux", "native/windows"):
        yield from sorted((ROOT / folder).glob("*.[chS]"))
    if (RUNTIME / "libelfloader.dll").exists():
        yield RUNTIME / "libelfloader.dll"
    if (RUNTIME / "gles/libEGL.dll").exists():
        for name in ("libEGL.dll", "libGLESv2.dll", "LICENSE", "LICENSES.chromium.html"):
            yield RUNTIME / "gles" / name
    if (RUNTIME / "libsimaudio.dll").exists():
        for name in ("libvtdecoder", "libsimaudio", "libaudioenc", "libwinpthread-1", "avcodec-61", "avutil-59", "swscale-8"):
            yield RUNTIME / (name + ".dll")
        for name in ("ffmpeg.tar.xz", "opus-LICENSE", "mingw-copyright"):
            yield ROOT / "work/windows" / name
    for folder in (ROOT / "licenses", RUNTIME / "fonts", RUNTIME / "hyphen-data"):
        yield from sorted(p for p in folder.rglob("*") if p.is_file())
    for jar in sorted((RUNTIME / "lib").glob("*.jar")):
        if not jar.name.startswith("nativeruntime-dist-"):
            yield jar


def main():
    if not (RUNTIME / "fonts/fonts.xml").is_file() or len(list((RUNTIME / "lib").glob("android-all-instrumented-*.jar"))) != 1:
        raise SystemExit("Build the runtime and run scripts/prepare-windows.sh first.")
    OUTPUT.parent.mkdir(exist_ok=True)
    temp = OUTPUT.with_suffix(".zip.tmp")
    with ZipFile(temp, "w", ZIP_DEFLATED) as out:
        out.write(ROOT / "docs/windows.md", "WINDOWS.md")
        for prefix, so in (("android-all-instrumented-", "libandroid_runtime.so"),
                           ("nativeruntime-dist-compat-", "librobolectric-nativeruntime.so")):
            jar, = (RUNTIME / "lib").glob(prefix + "*.jar")
            with ZipFile(jar) as src:
                out.writestr("work/wsl/" + so, src.read("native/linux/x86_64/" + so))
        for path in files():
            name = path.relative_to(ROOT).as_posix()
            if path.name.startswith("android-all-instrumented-"):
                out.writestr(name, resources(path), ZIP_STORED)
            else:
                out.write(path, name)
    temp.replace(OUTPUT)
    print(OUTPUT)


if __name__ == "__main__":
    main()
