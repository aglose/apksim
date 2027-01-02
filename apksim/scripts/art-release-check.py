#!/usr/bin/env python3
"""Smoke-test a freshly unpacked macOS release of apksim. Pass its read-only installation directory."""
import argparse
from contextlib import contextmanager
from pathlib import Path
import runpy
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
READY = runpy.run_path(str(ROOT / "scripts/art-ready.py"))


def environment(home):
    # The installed engine must use the bundled JRE even with a newer JDK on the host. No developer
    # overrides, settings, trained cache or background standbys. Keep the working directory outside the install.
    return dict(HOME=str(home), JAVA_HOME=str(home / "host jdk"), PATH="/usr/bin:/bin:/usr/sbin:/sbin",
                APKSIM_HOME=str(home / "state"), APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1")


def plugin(install, home):
    # Compile against the public API alone. Inside the real sandbox, initialize the SQLite bindings
    # and load the WebView library without opening a browser or requiring a login session.
    source = home / "ReleaseProbe.java"
    source.write_text("""
import dev.apksim.plugin.PortablePlugin;
import java.nio.file.*;
public class ReleaseProbe implements PortablePlugin {
    public void install(Registry registry) throws Exception {
        Class<?> sqlite = Class.forName("dev.apksim.art.Sqlite", true, ClassLoader.getSystemClassLoader());
        Path jar = Path.of(sqlite.getProtectionDomain().getCodeSource().getLocation().toURI());
        System.load(jar.resolveSibling("runtime/libwebview.dylib").toString());
        Path archive = Path.of(System.getenv("APKSIM_HOME"), "cache/cds/art.jsa");
        try (var in = Files.newInputStream(archive)) {
            if (in.read() < 0) throw new AssertionError("empty archive");
        }
        try (var out = Files.newByteChannel(archive, StandardOpenOption.WRITE)) {
            throw new AssertionError("plugin can overwrite the class archive");
        } catch (FileSystemException denied) {}
        System.err.println("release probe installed for " + registry.packageName());
    }
}
""")
    subprocess.run([install / "work/jre/bin/javac", "--release", "17", "-cp", install / "work/art-plugin-api.jar",
                    source], cwd=home, env=environment(home), check=True, timeout=60)
    with zipfile.ZipFile(home / "probe plugin.jar", "w") as jar:
        jar.writestr("META-INF/apksim-plugin.properties", "api=1\nid=probe\nclass=ReleaseProbe\n")
        jar.write(home / "ReleaseProbe.class", "ReleaseProbe.class")


def launch(launcher, home, art, native=False, processor=False):
    name = "art" if art else "default"
    shot = home / "state/first frame.png"
    shot.unlink(missing_ok=True)
    env = dict(environment(home), JAVA_TOOL_OPTIONS="-Xlog:class+load=info")
    options = ["--engine", "art"] if art else []
    fixture = "arm64" if native or processor else "keyboard"
    if processor:
        options += ["--allow-native"]  # no --no-network: that takes the translator
    else:
        options += ["--no-network"]
    if native:
        options += ["--allow-native", "--translate-arm64", "--plugin", "probe plugin.jar"]
    result = subprocess.run([launcher, *options, "--headless", "--timeout", "60",
                             "--exit-after-first-frame", "--shot", shot, fixture + ".apk"],
                            cwd=home, env=env, capture_output=True,
                            text=True, errors="replace", timeout=90)
    # Loading the engine entry point from the shared archive catches a stale path and a CDS fallback.
    entry = "dev.apksim.art.Main source: shared objects file" if art else "dev.apksim.Main source:"
    log = result.stdout + "\n" + result.stderr
    expected = [entry, "[apksim] first-frame"]
    if native:
        expected += ["interpreting ARM64", "release probe installed for dev.apksim.armprobe"]
    if processor:
        expected += ["running ARM64 Android libraries natively", "inside the sandbox"]
    if result.returncode or not all(marker in log for marker in expected) or not shot.is_file():
        lines = [line for line in log.splitlines() if "[class,load]" not in line or ".Main source:" in line]
        raise SystemExit(f"{name} {fixture} launch failed (exit {result.returncode}, expected {expected})\n"
                         + "\n".join(lines[-60:]))
    if not art and "dev.apksim.art.Main source:" in log:
        raise SystemExit("Default launch loaded the ART entry point")
    picture = READY["read_png"](shot.read_bytes())
    reason = READY["empty"](READY["measure"](picture))
    if reason:
        raise SystemExit(f"{name} first frame: {reason}")
    print(f"Installed {name} engine drew the {fixture} fixture ({picture[0]}x{picture[1]})")


@contextmanager
def installation(release):
    # Move a private copy of the files themselves. Moving a symlink leaves canonical paths valid.
    with tempfile.TemporaryDirectory(prefix="art release ") as tmp:
        home = Path(tmp).resolve()
        copies = home / "copies"
        install = copies / "original/installation"
        install.parent.mkdir(parents=True)
        try:
            subprocess.run(["/bin/cp", "-Rc", release, install], check=True)
            subprocess.run(["/bin/chmod", "-R", "a-w", install], check=True)
            yield home, install
        finally:
            # macOS needs write access to remove read-only directories, including after a failure.
            subprocess.run(["/bin/chmod", "-R", "u+w", copies], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("install", type=Path)
    release = parser.parse_args().install.resolve()
    for file in ("apksim", "work/release", "work/jre/bin/java", "work/jre/bin/javac", "scripts/ArtMaestro.java",
                 "scripts/maestro.py", "work/art.classlist", "scripts/art-jdk.sh", "scripts/art-sandbox.sh", "art/jvm.options",
                 "art/jvm-c2.options", "art/jvm-native.options", "work/runtime/libwebview.dylib",
                 "work/runtime/libartmetal.dylib", "work/runtime/libartelf.dylib"):
        if not (release / file).is_file() or not (release / file).stat().st_size:
            raise SystemExit(f"Missing from macOS release: {file}")
    if (release / "work/art.classlist").stat().st_mode & 0o444 != 0o444:
        raise SystemExit("work/art.classlist must be readable by all users of the installation")
    for jar, entry in (("art.jar", "art/Sqlite"), ("art-plugin.jar", "artbridge/PluginAdapter"),
                       ("art-plugin-api.jar", "plugin/PortablePlugin")):
        with zipfile.ZipFile(release / "work" / jar) as archive:
            if f"dev/apksim/{entry}.class" not in archive.namelist():
                raise SystemExit(f"Missing {entry} in {jar}")
    for file in ("work/art.options", "work/art.jsa"):
        if (release / file).exists():
            raise SystemExit(f"{file} contains checkout paths and must not ship")
    with installation(release) as (home, install):
        (home / "state").mkdir()
        launcher = home / "apksim"
        launcher.symlink_to(install.relative_to(home) / "apksim")
        jdk = home / "host jdk"
        (jdk / "bin").mkdir(parents=True)
        (jdk / "release").write_text('JAVA_VERSION="25"\n')
        for tool in ("java", "javac"):
            (jdk / "bin" / tool).symlink_to("/usr/bin/false")
        for name in ("keyboard", "arm64"):
            shutil.copyfile(ROOT / f"testapks/{name}-fixture/{name}-fixture.apk", home / (name + ".apk"))
        archive = home / "state/cache/cds/art.jsa"
        launch(launcher, home, art=False)
        if archive.exists():
            raise SystemExit("Default launch built the ART class archive")
        launch(launcher, home, art=True)
        before = archive.stat()
        launch(launcher, home, art=True)
        after = archive.stat()
        if (before.st_ino, before.st_mtime_ns) != (after.st_ino, after.st_mtime_ns):
            raise SystemExit("Second ART launch rebuilt the class archive")
        # Change the install path without discarding the state folder, as after a Homebrew upgrade.
        # The old path no longer exists, so this also catches a reference to the original installation.
        moved = install.parent.rename(install.parent.with_name("moved")) / install.name
        launcher.unlink()
        launcher.symlink_to(moved.relative_to(home) / "apksim")
        launch(launcher, home, art=True)
        relocated = archive.stat()
        if relocated.st_ino == before.st_ino:
            raise SystemExit("Moved installation reused the old class archive")
        # HotSpot writes the archive with mode 0444. Make our disposable copy owner-writable
        # so only the sandbox can prevent the plugin from opening it for writing.
        archive.chmod(0o644)
        plugin(moved, home)
        launch(launcher, home, art=True, native=True)
        if archive.stat().st_ino != relocated.st_ino:
            raise SystemExit("Plugin launch replaced the archive under test")
        launch(launcher, home, art=True, processor=True)
        launch(launcher, home, art=False)


if __name__ == "__main__":
    main()
