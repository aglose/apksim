#!/usr/bin/env python3
"""Builds CheckFlutter with Flutter and Xcode, on a Mac: `build.py [--out DIR] [--flutter DIR] [--project-only]`

Without --flutter it fetches the stable Flutter that is named here from its official release and compares the sha256; `flutter` itself
fetches its engine for iOS after that, at the version that the release names. The Xcode project comes from Flutter's own template
(`flutter create`), made anew in DIR/work each time, so that it is not in this folder. The app is built in Release for the device, without a
signature, checked by `flutter analyze` and `flutter test` before that, and packed as DIR/CheckFlutter-iosN.ipa, N being the first iOS that
the template is for. Beside the app's code it holds App.framework (Dart, compiled) and Flutter.framework (the engine, BSD licence), and nothing
else may be there. `--project-only` ends before Xcode, on any system.
"""
import argparse
import hashlib
import importlib.util
import os
import pathlib
import platform
import plistlib
import shutil
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
RELEASES = "https://storage.googleapis.com/flutter_infra_release/releases/stable/macos/"
VERSION = "3.50.4"
ARCHIVES = {  # from releases_macos.json beside them
    "x86_64": (f"flutter_macos_{VERSION}-stable.zip", "e8bda45ddb055a6358e5d466f98390a713e52de3703980fd248e9660be03a539"),
    "arm64": (f"flutter_macos_arm64_{VERSION}-stable.zip", "1a2b7f8d79929ac65234d9e779f88be6f7ef94b1244abd694637c371ed72f8ed"),
}


def run(*command, cwd=None):
    print("$", *command, flush=True)
    subprocess.run([str(c) for c in command], cwd=cwd, check=True)


def fetch(to):
    name, wanted = ARCHIVES[platform.machine()]
    to.mkdir(parents=True, exist_ok=True)
    archive = to / name
    run("curl", "-fsSL", "--retry", "3", "-o", archive, RELEASES + name)
    with open(archive, "rb") as f:
        found = hashlib.file_digest(f, "sha256").hexdigest() if hasattr(hashlib, "file_digest") else hashlib.sha256(f.read()).hexdigest()
    if found != wanted:
        archive.unlink()
        sys.exit(f"{name} has the sha256 {found}, not {wanted}")
    run("unzip", "-q", archive, "-d", to)  # it keeps the links and what may be executed
    archive.unlink()
    return to / "flutter"


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--out", type=pathlib.Path, default=HERE.parent / "build")
    parser.add_argument("--flutter", type=pathlib.Path, help="a Flutter that is there already")
    parser.add_argument("--project-only", action="store_true")
    a = parser.parse_args()
    out = a.out.resolve()
    work = out / "work" / "CheckFlutter"
    shutil.rmtree(work, ignore_errors=True)
    os.environ.update(CI="true", FLUTTER_SUPPRESS_ANALYTICS="true")
    flutter = (a.flutter.resolve() if a.flutter else fetch(out / "work" / "sdk")) / "bin" / "flutter"
    run(flutter, "--version")
    work.parent.mkdir(parents=True, exist_ok=True)
    run(flutter, "create", "--platforms=ios", "--org=dev.apksim.fixtures", "--project-name=check_flutter", "--no-pub", work)
    for p in work.iterdir():  # of the template only the project for iOS is wanted
        if p.name != "ios":
            shutil.rmtree(p) if p.is_dir() else p.unlink()
    shutil.copytree(HERE, work, ignore=shutil.ignore_patterns("*.py", "__pycache__", "build", ".dart_tool"), dirs_exist_ok=True)
    run(flutter, "pub", "get", "--enforce-lockfile", cwd=work)
    run(flutter, "analyze", "--no-fatal-infos", cwd=work)
    run(flutter, "test", cwd=work)
    if a.project_only:
        return print(work)
    run(flutter, "build", "ios", "--release", "--no-codesign", cwd=work)
    app = work / "build" / "ios" / "iphoneos" / "Runner.app"
    inside = {p.name for p in (app / "Frameworks").iterdir()}
    if inside != {"App.framework", "Flutter.framework"}:
        sys.exit(f"{app.name} brings other libraries: {', '.join(sorted(inside))}")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    ipa = out / f"CheckFlutter-ios{info['MinimumOSVersion'].removesuffix('.0')}.ipa"
    spec = importlib.util.spec_from_file_location("fixtures", HERE.parent / "build.py")
    fixtures = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(fixtures)
    fixtures.pack(app, ipa, tuple(inside))
    print(f"{ipa.name}: {ipa.stat().st_size >> 10} KB, SDK {info.get('DTSDKName')}, Xcode {info.get('DTXcode')}, Flutter {VERSION if not a.flutter else 'as given'}")


if __name__ == "__main__":
    main()
