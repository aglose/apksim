"""JDK for standalone interpreter checks. Use the launcher's resolver on Unix."""
from functools import lru_cache
import os
from pathlib import Path
import re
import shutil
import subprocess
import zipfile

ROOT = Path(__file__).resolve().parents[1]


@lru_cache(maxsize=1)
def home():
    if os.name != "nt":
        path = subprocess.check_output(["bash", ROOT / "scripts/art-jdk.sh", ROOT], text=True).strip()
        if path:
            return Path(path).resolve()
    else:
        if os.getenv("APKSIM_JDK"):
            return Path(os.environ["APKSIM_JDK"]).resolve()
        saved = ROOT / "work/jdk.path"
        candidates = []
        if os.getenv("JAVA_HOME"):
            candidates.append(Path(os.environ["JAVA_HOME"]))
        if saved.is_file():
            candidates.append(ROOT / saved.read_text(encoding="utf-8").strip())
        candidates.append(ROOT / "work/jdk-24")
        compiler = shutil.which("javac.exe")
        if compiler:
            candidates.append(Path(compiler).resolve().parents[1])
        fallback = None
        for path in candidates:
            if not all((path / "bin" / tool).is_file() for tool in ("java.exe", "javac.exe")):
                continue
            fallback = fallback or path
            release = path / "release"
            if release.is_file():
                version = re.search(r'^JAVA_VERSION="(\d+)', release.read_text(encoding="utf-8"), re.M)
                if version and int(version[1]) >= 22:
                    return path.resolve()
        if fallback:
            return fallback.resolve()
    raise SystemExit("Set APKSIM_JDK to a JDK 17+ home or put javac on PATH")


def tool(name):
    return str(home() / "bin" / (name + ".exe" if os.name == "nt" else name))


def computes_natively(apk):
    """Whether native code draws each of the app's frames (Flutter) or compiles a bundle of plain JavaScript (React Native
    without Hermes bytecode), which is worth the JVM's optimizing compiler."""
    try:
        with zipfile.ZipFile(apk) as z:
            names = set(z.namelist())
            if "lib/arm64-v8a/libflutter.so" in names:
                return True
            if "assets/index.android.bundle" not in names:
                return False
            with z.open("assets/index.android.bundle") as bundle:
                return bundle.read(4) not in (b"", bytes.fromhex("c61fbc03"))
    except (OSError, zipfile.BadZipFile):
        return False


def stop_launcher(proc):
    """Clean up our launch after a failed check. PowerShell's JVM inherits the open log."""
    if proc.poll() is not None:
        return
    if os.name == "nt" and "-File" in proc.args:
        # Terminating just the wrapper leaves Java running and locks the temporary directory.
        taskkill = Path(os.environ["SystemRoot"]) / "System32/taskkill.exe"
        try:
            subprocess.run([taskkill, "/PID", str(proc.pid), "/T", "/F"], timeout=10,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        except (OSError, subprocess.TimeoutExpired):
            pass
    if proc.poll() is None:
        proc.kill()
    proc.wait(15)


def native_heap(apk, options):
    """Choose JVM settings only. The guest decides which libraries can run."""
    if "--no-native" in options:
        return False
    if "--allow-native" in options or "--translate-arm64" in options:
        return True
    try:
        with zipfile.ZipFile(apk) as archive:
            return any(n.startswith("lib/arm64-v8a/") and n.endswith(".so") for n in archive.namelist())
    except (OSError, zipfile.BadZipFile):
        return False  # leave diagnostics to the launcher


def windows_launcher(native=False, apk=None):
    # Own the JVM directly so a timeout cannot leave a PowerShell child running.
    options = ["art/jvm.options"] + (["art/jvm-native.options"] if native else [])
    if native and apk and computes_natively(apk):
        options.append("art/jvm-c2.options")
    if (ROOT / "work/art.options").is_file():
        options.append("work/art.options")  # the build's class archive (ClassArchive.java)
    return [tool("java"), *("@" + str(ROOT / name) for name in options), "-jar", ROOT / "work/art.jar"]
