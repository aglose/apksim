#!/usr/bin/env python3
"""Create the JNI/GLES APK from the checked-in x86_64 NDK fixtures and back-fixture manifest."""
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def build():
    sdk = Path(os.environ.get("ANDROID_HOME", "."))
    d8 = os.environ.get("D8_JAR")
    if not d8:
        d8 = sorted((sdk / "build-tools").glob("*/lib/d8.jar"))[-1]
    jdk = Path(os.environ["JAVA_HOME"]) / "bin"
    out = ROOT / "work/windows/jni-gles.apk"
    out.parent.mkdir(exist_ok=True, parents=True)
    probe = out.parent / "libwinprobe.so"
    if os.name != "nt":
        # CI builds this object alongside the Windows DLLs on Linux.
        include = jdk.parent / "include"
        subprocess.run(["cc", "-shared", "-nostdlib", "-fPIC", "-O2", "-fstack-protector-strong",
                        "-I", include, "-I", include / "linux", HERE / "bridge.c", "-o", probe], check=True)
    cp = os.pathsep.join(str(ROOT / "work" / name) for name in ("runtime/android-all-flat.jar", "runtime/lib/*", "apksim.jar"))
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        subprocess.run([jdk / "javac", "--release", "11", "-proc:none", "-cp", cp, "-d", folder, *HERE.glob("*.java")], check=True)
        subprocess.run([jdk / "java", "-cp", d8, "com.android.tools.r8.D8", "--min-api", "28",
                        "--output", folder, *folder.rglob("*.class")], check=True)
        with ZipFile(ROOT / "testapks/back-fixture/back-fixture.apk") as base, ZipFile(out, "w") as apk:
            apk.writestr("AndroidManifest.xml", base.read("AndroidManifest.xml"))
            apk.write(folder / "classes.dex", "classes.dex")
            apk.write(probe, "lib/x86_64/libwinprobe.so")
            for suffix in ("grand", "child", "reg"):
                rel = "x86_64/libdepjava" + suffix + ".so"
                apk.write(ROOT / "testapks/composeapp/app/src/main/jniLibs" / rel, "lib/" + rel)
    print(out)


if __name__ == "__main__":
    build()
