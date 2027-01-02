#!/usr/bin/env python3
"""Prepare trusted local APKs for the Mac shell's experimental shared JVM."""
import argparse
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory
from zipfile import BadZipFile, ZipFile

from compat import audit, launcher_components, requires_splits

ROOT = Path(__file__).resolve().parents[1]


def pressure():
    level, available = map(int, subprocess.check_output(
        ["sysctl", "-n", "kern.memorystatus_vm_pressure_level", "kern.memorystatus_level"]).split())
    if level > 2 or available < 35:
        raise RuntimeError(f"stopping for memory pressure ({level}, {available})")


def android_sdk():
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
               or Path.home() / "Library/Android/sdk")

    def latest(pattern):
        def version(path):
            return tuple(map(int, re.findall(r"\d+", path.parent.name)))
        found = list(sdk.glob(pattern))
        if not found:
            raise RuntimeError(f"missing {pattern} under Android SDK {sdk}")
        return max(found, key=version)

    aapt = latest("build-tools/*/aapt2")
    android = latest("platforms/android-*/android.jar")
    return aapt, android


def fixture_apk(folder, jdk, name):
    aapt, android = android_sdk()
    src = ROOT / "scripts/shared-jvm" / name
    out = folder / name
    out.mkdir(exist_ok=True)
    apk = folder / f"{name}.apk"
    subprocess.run([aapt, "link", "-I", android, "--manifest", src / "AndroidManifest.xml", "-o", apk],
                   check=True, timeout=10)
    subprocess.run([f"{jdk}/bin/javac", "-J-Xmx96m", "-J-XX:ActiveProcessorCount=2", "-J-XX:+UseSerialGC",
                    "-J-XX:TieredStopAtLevel=1", "--release", "11", "-cp", android, "-d", out,
                    *sorted(src.glob("*.java"))],
                   check=True, timeout=30)
    subprocess.run([f"{jdk}/bin/java", "-Xmx150m", "-XX:ActiveProcessorCount=2", "-XX:+UseSerialGC",
                    "-XX:TieredStopAtLevel=1", "-cp", aapt.parent / "lib/d8.jar", "com.android.tools.r8.D8",
                    "--release", "--min-api", "30", "--output", out, *sorted(out.rglob("*.class"))],
                   check=True, timeout=30)
    with ZipFile(apk, "a") as z:
        z.write(out / "classes.dex", "classes.dex")


def cross_apks(folder):
    fixture_apk(folder, local_jdk(), "crossapp")
    aapt, android = android_sdk()
    template = (ROOT / "scripts/shared-jvm/crossapp/AndroidManifest.xml").read_text()
    specs = [
        ("dev.apksim.crossalpha", "Alpha", "ALPHA"),
        ("dev.apksim.crossbeta", "Beta", "BETA"),
        ("dev.apksim.crossgamma", "Gamma", "GAMMA"),
    ]
    packages = [pkg for pkg, _, _ in specs]
    apks = [folder / "crossapp.apk"]
    for pkg, label, suffix in specs[1:]:
        manifest = folder / f"{pkg}.xml"
        manifest.write_text(
            template  # beta sees gamma, and alpha beta
            .replace("dev.apksim.crossbeta", "dev.apksim.crossgamma")
            .replace("dev.apksim.crossalpha", pkg)
            .replace('android:label="Alpha"', f'android:label="{label}"')
            .replace("_ALPHA", f"_{suffix}")
        )
        apk = folder / f"{pkg}.apk"
        subprocess.run([aapt, "link", "-I", android, "--manifest", manifest, "-o", apk],
                       check=True, timeout=10)
        with ZipFile(apk, "a") as out:
            out.write(folder / "crossapp/classes.dex", "classes.dex")
        apks.append(apk)
    return packages, apks


def local_jdk():
    return subprocess.check_output(['bash', '-c', 'ROOT=$PWD; source scripts/jdk.sh; printf %s "$JDK"'],
                                  cwd=ROOT, text=True)


def plugin(folder, tiled=False, stopwatch=False, *, demo=True):
    pressure()
    jdk = local_jdk()
    subprocess.run([f"{jdk}/bin/javac", "-J-Xmx144m", "-J-XX:ActiveProcessorCount=2", "-J-XX:+UseSerialGC",
                    "-J-XX:TieredStopAtLevel=1", "--release", "22",
                    "-cp", "work/plugin-api.jar:work/runtime/android-all-flat.jar:work/runtime/lib/*",
                    "-d", folder, *sorted((ROOT / "scripts/shared-jvm").glob("*.java"))], cwd=ROOT, check=True, timeout=30)
    if tiled and demo:
        fixture_apk(folder, jdk, "notes")
        if stopwatch:
            fixture_apk(folder, jdk, "stopwatch")
    jar = folder / "pair.jar"
    entry = "TiledDesktop" if tiled else "FixturePair"
    if not (folder / f"check/{entry}.class").is_file():
        raise RuntimeError(f"javac left no {entry} in {folder}")
    with ZipFile(jar, "w") as out:
        out.writestr("META-INF/apksim-plugin.properties", f"api=1\nid=pair\nclass=check.{entry}\n")
        for file in (folder / "check").glob("*.class"):
            out.write(file, file.relative_to(folder))
    return jar


def package_name(apk):
    """Check the copied input without executing any app code. Android resolves resource references at launch."""
    try:
        with ZipFile(apk) as z:
            if len(z.namelist()) != len(set(z.namelist())):
                raise ValueError("duplicate ZIP entries")
            tags = list(audit.parse_axml(z.read("AndroidManifest.xml"), ends=True))
            if "classes.dex" not in z.namelist() or not z.getinfo("classes.dex").file_size:
                raise ValueError("expected a standalone APK with classes.dex")
    except (BadZipFile, KeyError, IndexError, struct.error) as exc:
        raise ValueError("invalid APK or manifest") from exc
    package = tags[0][1].get("package") if tags and tags[0][0] == "manifest" and tags[0][1] else None
    if not isinstance(package, str) or not package:
        raise ValueError("missing package name")
    if requires_splits(tags):
        raise ValueError("split APKs need a standalone build")
    if any(tag == "application" and attrs and attrs.get("enabled") is False for tag, attrs in tags):
        raise ValueError("application is disabled")
    for index, launcher in launcher_components(tags).items():
        attrs = tags[index][1]
        if launcher and attrs.get("enabled") is not False and attrs.get("exported") is not False:
            return package
    raise ValueError("no enabled, exported MAIN/LAUNCHER activity or alias")


def prepare_apps(destination, sources):
    pressure()
    destination = destination.absolute()  # javac runs in the checkout
    if not 2 <= len(sources) <= 6:
        raise ValueError("choose 2 through 6 trusted APKs")
    if destination.exists() or destination.is_symlink():
        raise ValueError(f"choose a new directory: {destination}")
    with TemporaryDirectory(dir=destination.parent) as temp:
        build = Path(temp)
        out = build / "desktop"
        out.mkdir()
        packages = set()
        for i, source in enumerate(sources):
            if not source.is_file():
                raise ValueError(f"{source}: expected an APK file")
            apk = out / (f"guest-{i}.apk" if i else "Workspace.apk")
            shutil.copyfile(source, apk)
            try:
                package = package_name(apk)
            except ValueError as exc:
                raise ValueError(f"{source}: {exc}") from exc
            if package in packages:
                raise ValueError(f"{source}: duplicate package {package}")
            packages.add(package)
        (out / "app-count").write_text(str(len(sources)))
        plugin(build, tiled=True, demo=False).rename(out / "desktop.jar")
        out.rename(destination)


def prepare(destination, compose, clock=None):
    """Publish a new folder only after every package check and compilation succeeds."""
    pressure()
    destination = destination.absolute()
    if destination.exists():
        raise ValueError(f"choose a new directory: {destination}")
    aapt, _ = android_sdk()
    with TemporaryDirectory(dir=destination.parent) as temp:
        build = Path(temp)
        out = build / "desktop"
        out.mkdir()
        for source, name, package in ((compose, "Workspace.apk", "dev.apksim.composeapp"),
                                      (clock, "clock.apk", "com.google.android.deskclock")):
            if source is None:
                continue
            apk = out / name
            shutil.copyfile(source, apk)
            info = subprocess.check_output([aapt, "dump", "badging", apk], text=True, timeout=15)
            if not info.startswith(f"package: name='{package}'"):
                raise ValueError(f"{source}: expected {package}")
        plugin(build, tiled=True, stopwatch=clock is None).rename(out / "desktop.jar")
        (build / "notes.apk").rename(out / "notes.apk")
        if clock is None:
            (build / "stopwatch.apk").rename(out / "clock.apk")
        out.rename(destination)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path, help="new directory for the plugin and APKs")
    parser.add_argument("--apps", nargs="+", type=Path, metavar="APK", help="2 to 6 trusted standalone APKs, primary first")
    parser.add_argument("compose", nargs="?", type=Path, help="trusted Compose sample")
    parser.add_argument("clock", nargs="?", type=Path, help="trusted SDK Clock 7.1 instead of the local stopwatch")
    args = parser.parse_args()
    try:
        if args.apps and not args.compose:
            prepare_apps(args.destination, args.apps)
        elif args.compose and not args.apps:
            prepare(args.destination, args.compose, args.clock)
        else:
            parser.error("choose --apps APK APK ... or the COMPOSE_APK [CLOCK_APK] demo")
    except (OSError, ValueError, RuntimeError, subprocess.SubprocessError) as exc:
        parser.error(str(exc))
