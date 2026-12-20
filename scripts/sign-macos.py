#!/usr/bin/env python3
"""Sign a disposable package-release staging tree, optionally submit it to Apple."""
import argparse
import json
import plistlib
import subprocess
import tempfile
import zipfile
from pathlib import Path


def run(*args):
    subprocess.run(args, check=True)


def prepare_tree(root, identity, tmp):
    # The launcher preloads device paths and loopback. HotSpot and the ELF loader
    # generate executable code. Keep these exceptions off the other executables.
    entitlements = tmp / "java.plist"
    entitlements.write_bytes(plistlib.dumps({
        "com.apple.security.cs.allow-dyld-environment-variables": True,
        "com.apple.security.cs.allow-jit": True,
        "com.apple.security.cs.allow-unsigned-executable-memory": True,
    }))
    java = root / "work/jre/bin/java"

    binaries = []

    def process(path):
        options = ["--entitlements", entitlements] if path == java else []
        if identity:
            run("codesign", "--force", "--options", "runtime", "--sign", identity,
                "--timestamp", *options, path)
        run("codesign", "--verify", "--strict", "--all-architectures", path)
        run("codesign", "-v", "-R=anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists", path)
        binaries.append(path)

    # These two unsigned jars also contain Mach-O code. sqlite4java's
    # Intel-only library cannot run on Apple Silicon. Conscrypt extracts its
    # library at runtime, so sign the actual bytes it will load.
    lib = root / "work/runtime/lib"
    conscrypt, = lib.glob("conscrypt-openjdk-uber-*.jar")
    shadows, = lib.glob("shadows-framework-*.jar")
    sqlite = "sqlite4java/osx/libsqlite4java.dylib"
    with zipfile.ZipFile(shadows) as jar:
        if sqlite in jar.namelist():
            if not identity:
                raise RuntimeError("unexpected Intel sqlite4java library")
            run("zip", "-qd", shadows, sqlite)
    entry = "META-INF/native/libconscrypt_openjdk_jni-osx-aarch_64.dylib"
    with zipfile.ZipFile(conscrypt) as jar:
        native = Path(jar.extract(entry, tmp))
    process(native)
    if identity:
        subprocess.run(["zip", "-q", conscrypt, entry], cwd=tmp, check=True)
    with zipfile.ZipFile(conscrypt) as jar:
        if jar.read(entry) != native.read_bytes():
            raise RuntimeError("signed Conscrypt library missing")

    for path in sorted(root.rglob("*")):
        if path.is_symlink() or not path.is_file():
            continue
        with path.open("rb") as stream:
            magic = stream.read(4)
        if magic in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
            process(path)
    return binaries


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--identity", help="Developer ID Application identity hash")
    mode.add_argument("--already-signed", action="store_true", help="check existing signatures without re-signing")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--profile", help="submit to Apple with this notarytool keychain profile")
    action.add_argument("--check-notarization", action="store_true", help="verify tickets without submitting")
    parser.add_argument("--keychain", help="keychain containing the notarytool profile")
    args = parser.parse_args()
    if args.keychain and not args.profile:
        parser.error("--keychain requires --profile")
    root = args.stage.resolve()
    if not (root / "work/release").is_file() or not (root / "work/jre/bin/java").is_file():
        parser.error("expected an unpacked Mac release")
    if args.check_notarization and args.identity:
        parser.error("--check-notarization requires --already-signed")
    if args.identity in ("", "-") or args.profile == "":
        parser.error("expected Developer ID identity and nonempty profile when specified")
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        binaries = prepare_tree(root, args.identity, tmp)
        if args.profile:
            archive = tmp / "apksim.zip"
            run("ditto", "-c", "-k", "--keepParent", root, archive)
            credentials = ["--keychain-profile", args.profile]
            if args.keychain:
                credentials.extend(["--keychain", args.keychain])
            result = subprocess.check_output([
                "xcrun", "notarytool", "submit", archive, *credentials, "--wait", "--output-format", "json"])
            print(result.decode())
            response = json.loads(result)
            if response["status"] != "Accepted":
                run("xcrun", "notarytool", "log", response["id"], *credentials)
                raise SystemExit("Apple did not accept the submission")
        if args.profile or args.check_notarization:
            # Homebrew's check for standalone binaries, including the extracted JNI library.
            for path in binaries:
                run("codesign", "--verify", "-R=notarized", "--check-notarization", path)
            print(f"Verified notarization for {len(binaries)} binaries")


if __name__ == "__main__":
    main()
