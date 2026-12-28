#!/usr/bin/env python3
"""Smoke-test a freshly unpacked macOS release of apksim. Pass its read-only installation directory."""
import argparse
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
READY = runpy.run_path(str(ROOT / "scripts/art-ready.py"))


def launch(launcher, home, art):
    name = "art" if art else "default"
    state = home / name
    state.mkdir(exist_ok=True)
    shot = state / "first frame.png"
    shot.unlink(missing_ok=True)
    # The installed engine must use the bundled JRE even with a newer JDK on the host. No developer
    # overrides, settings, trained cache or background standbys. Keep the working directory outside the install.
    env = dict(HOME=str(home), JAVA_HOME=str(home / "host jdk"), PATH="/usr/bin:/bin:/usr/sbin:/sbin",
               APKSIM_HOME=str(state), APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1",
               JAVA_TOOL_OPTIONS="-Xlog:class+load=info")
    options = ["--engine", "art"] if art else []
    result = subprocess.run([launcher, *options, "--headless", "--no-network", "--timeout", "60",
                             "--exit-after-first-frame", "--shot", shot, "keyboard.apk"],
                            cwd=home, env=env, capture_output=True,
                            text=True, errors="replace", timeout=90)
    # Loading the engine entry point from the shared archive catches a stale path and a CDS fallback.
    entry = "dev.apksim.art.Main source: shared objects file" if art else "dev.apksim.Main source:"
    log = result.stdout + "\n" + result.stderr
    if result.returncode or entry not in log or "[apksim] first-frame" not in log or not shot.is_file():
        lines = [line for line in log.splitlines() if "[class,load]" not in line or ".Main source:" in line]
        raise SystemExit(f"{name} launch failed (exit {result.returncode}, expected {entry} and a first frame)\n"
                         + "\n".join(lines[-60:]))
    picture = READY["read_png"](shot.read_bytes())
    reason = READY["empty"](READY["measure"](picture))
    if reason:
        raise SystemExit(f"{name} first frame: {reason}")
    print(f"Installed {name} engine drew the keyboard fixture ({picture[0]}x{picture[1]})")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("install", type=Path)
    release = parser.parse_args().install.resolve()
    for file in ("apksim", "work/release", "work/jre/bin/java", "work/jre/bin/javac", "scripts/ArtMaestro.java",
                 "scripts/maestro.py", "work/art.classlist", "scripts/art-jdk.sh", "scripts/art-sandbox.sh", "art/jvm.options",
                 "art/jvm-c2.options", "art/jvm-native.options", "work/runtime/libwebview.dylib"):
        if not (release / file).is_file() or not (release / file).stat().st_size:
            raise SystemExit(f"Missing from macOS release: {file}")
    for jar, entry in (("art.jar", "art/Sqlite"), ("art-plugin.jar", "artbridge/PluginAdapter"),
                       ("art-plugin-api.jar", "plugin/PortablePlugin")):
        with zipfile.ZipFile(release / "work" / jar) as archive:
            if f"dev/apksim/{entry}.class" not in archive.namelist():
                raise SystemExit(f"Missing {entry} in {jar}")
    for file in ("work/art.options", "work/art.jsa"):
        if (release / file).exists():
            raise SystemExit(f"{file} contains checkout paths and must not ship")
    with tempfile.TemporaryDirectory(prefix="art release ") as tmp:
        home = Path(tmp).resolve()
        (home / "installation").symlink_to(release, target_is_directory=True)
        launcher = home / "apksim"
        launcher.symlink_to("installation/apksim")
        jdk = home / "host jdk"
        (jdk / "bin").mkdir(parents=True)
        (jdk / "release").write_text('JAVA_VERSION="25"\n')
        for tool in ("java", "javac"):
            (jdk / "bin" / tool).symlink_to("/usr/bin/false")
        shutil.copyfile(ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk", home / "keyboard.apk")
        launch(launcher, home, art=False)
        launch(launcher, home, art=True)
        archive = home / "art/cache/cds/art.jsa"
        before = archive.stat()
        launch(launcher, home, art=True)
        after = archive.stat()
        if (before.st_ino, before.st_mtime_ns) != (after.st_ino, after.st_mtime_ns):
            raise SystemExit("Second ART launch rebuilt the class archive")
        # Change the install path without discarding the state folder, as after a Homebrew upgrade.
        # The old path no longer exists, so this also catches a reference to the original installation.
        (home / "installation").rename(home / "moved installation")
        launcher.unlink()
        launcher.symlink_to("moved installation/apksim")
        launch(launcher, home, art=True)


if __name__ == "__main__":
    main()
