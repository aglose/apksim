#!/usr/bin/env python3
"""Sign a disposable package-release staging tree, optionally submit it to Apple."""
import argparse
import json
import plistlib
import shutil
import subprocess
import tempfile
import time
import zipfile
from pathlib import Path

# What java, and the JDK's tools beside it (jcmd, jfr, keytool...: each starts a JVM of its own), may do under the hardened
# runtime. Signing replaces the list they came with (Temurin's), so whatever they need has to be here; no other file gets
# any of it but JSENGINE.
JAVA_ENTITLEMENTS = {
    # The launcher preloads device paths and loopback.
    "com.apple.security.cs.allow-dyld-environment-variables": True,
    # HotSpot and the ELF loader generate executable code.
    "com.apple.security.cs.allow-jit": True,
    "com.apple.security.cs.allow-unsigned-executable-memory": True,
    # Libraries signed by others: the user's ANGLE (the Android SDK's or APKSIM_GLES_DIR, which every Flutter app needs)
    # and `--jvm -agentpath:...`. Without it dyld loads only this signature's team's and Apple's.
    "com.apple.security.cs.disable-library-validation": True,
}

# Runs an app's scripts with JavaScriptCore (native/jsengine.c), which compiles nothing without the entitlement.
JSENGINE = "work/runtime/apksim-jsengine"
JSENGINE_ENTITLEMENTS = {"com.apple.security.cs.allow-jit": True}

# What signing takes away on purpose, each with the reason. It stops at a program that would lose anything else.
NOT_KEPT = {
    "com.apple.security.cs.debugger": "for jhsdb on a running process; jcmd, jstack and jdb do not use it",
    # Homebrew's openjdk has these two, for a package made with it; Temurin, which releases ship, has neither.
    "com.apple.security.get-task-allow": "lets a debugger attach to the JDK; Apple notarizes nothing that has it",
    "com.apple.security.device.audio-input": "java does not open the Mac's microphone: what --mic gives an app is made here, a file, or another program's",
}
NEEDS_NONE = {
    "work/jre/lib/jspawnhelper": "starts a program for java and is replaced by it: no JVM, no library of anybody's",
}
AD_HOC = "-"  # codesign's name for a signature by nobody


def run(*args):
    subprocess.run(args, check=True)


def check_tickets(binaries):
    # Allow for ticket propagation after acceptance. Share one retry budget
    # across the tree and never resubmit or repeat successful checks.
    deadline = time.monotonic() + 600
    for path in binaries:
        delay = 10
        while True:
            try:
                run("codesign", "--verify", "-R=notarized", "--check-notarization", path)
                break
            except subprocess.CalledProcessError:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    raise
                print(f"Retrying ticket lookup for {path.name}", flush=True)
                time.sleep(min(delay, remaining))
                delay = min(delay * 2, 60)
    print(f"Verified notarization for {len(binaries)} binaries")


def submit(archive, credentials):
    result = subprocess.run([
        "xcrun", "notarytool", "submit", archive, *credentials, "--wait", "--output-format", "json"],
        stdout=subprocess.PIPE, text=True)
    print(result.stdout, flush=True)
    try:
        response = json.loads(result.stdout)
    except json.JSONDecodeError:
        result.check_returncode()
        raise
    if response.get("status") != "Accepted":
        if response.get("id"):
            run("xcrun", "notarytool", "log", response["id"], *credentials)
        raise SystemExit("Apple did not accept the submission")
    result.check_returncode()


def is_macho(header):
    if header[:4] == bytes.fromhex("cffaedfe"):
        return True
    # Universal binaries and Java classes share CAFEBABE. The next word is
    # the architecture count in a fat header and the class version in Java.
    return (header[:4] in (bytes.fromhex("cafebabe"), bytes.fromhex("cafebabf"))
            and 0 < int.from_bytes(header[4:8], "big") <= 20)


def has_macho(path):
    with path.open("rb") as stream:
        return is_macho(stream.read(8))


def is_program(path):
    """A file macOS starts, not a library: its entitlements are the process's, and a library's own count for nothing."""
    with path.open("rb") as stream:
        header = stream.read(16)
    # The file type (2 is MH_EXECUTE). A universal binary's comes after its table: taken for a program.
    return header[:4] != bytes.fromhex("cffaedfe") or int.from_bytes(header[12:16], "little") == 2


def write_entitlements(tmp, name="java", entitlements=JAVA_ENTITLEMENTS):
    path = tmp / f"{name}.plist"
    path.write_bytes(plistlib.dumps(entitlements))
    return path


def sign(path, identity, *options, entitlements=None):
    """Every signature a release has, and the ad hoc ones that stand in for them, is made here."""
    if entitlements:
        options = ("--entitlements", entitlements, *options)
    run("codesign", "--force", "--options", "runtime", "--sign", identity, *options, path)


def entitlements_of(path):
    result = subprocess.run(["codesign", "-d", "--entitlements", "-", "--xml", path],
                            stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode and b"not signed at all" not in result.stderr:
        raise SystemExit(f"could not read the entitlements of {path}: {result.stderr.decode(errors='replace').strip()}")
    return plistlib.loads(result.stdout) if result.stdout else {}


def jdk_tools(root):
    return sorted(path for path in (root / "work/jre/bin").iterdir() if path.is_file() and has_macho(path))


def check_dropped(root, binaries):
    """Signing must not take from a program, unseen, what its makers let it do."""
    tools = set(jdk_tools(root))
    lost = []
    for path in filter(is_program, binaries):
        name = path.relative_to(root).as_posix()
        kept = JAVA_ENTITLEMENTS.keys() if path in tools else JSENGINE_ENTITLEMENTS.keys() if name == JSENGINE else set()
        dropped = set() if name in NEEDS_NONE else entitlements_of(path).keys() - kept - NOT_KEPT.keys()
        if dropped:
            lost.append(f"{name}: {', '.join(sorted(dropped))}")
    if lost:
        raise SystemExit("signing would take from\n  " + "\n  ".join(lost) + "\nKeep each (JAVA_ENTITLEMENTS), or give the "
                         "reason not to (NOT_KEPT, NEEDS_NONE) in sign-macos.py")


def ad_hoc_java(root, tmp):
    """A copy of the release's java signed as a release's is, but by nobody, so it needs no key. Its libraries keep
    their signatures: to this java they are someone else's, as a user's library is to a released one."""
    jre = tmp / "jre"
    (jre / "bin").mkdir(parents=True)
    (jre / "lib").symlink_to(root / "work/jre/lib")
    (jre / "conf").symlink_to(root / "work/jre/conf")
    java = jre / "bin/java"
    shutil.copyfile(root / "work/jre/bin/java", java)
    java.chmod(0o755)
    # Without any entitlement it cannot load even the JDK's own libraries. Where it can, the check below shows nothing.
    sign(java, "-")
    if subprocess.run([java, "-version"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0:
        print("::warning::this Mac loads libraries signed by others without the entitlement: only java's list is checked here")
    sign(java, "-", entitlements=write_entitlements(tmp))
    return java


def check_tools(root):
    """Each JDK tool may do what java may, and one of them starts: from 0.99.0 to 0.103.0 only java did."""
    for path in jdk_tools(root):
        entitlements = entitlements_of(path)
        if entitlements != JAVA_ENTITLEMENTS:
            raise SystemExit(f"{path} is signed with the entitlements {sorted(entitlements)}, not {sorted(JAVA_ENTITLEMENTS)}")
    entitlements = entitlements_of(root / JSENGINE)
    if entitlements != JSENGINE_ENTITLEMENTS:
        raise SystemExit(f"{JSENGINE} is signed with the entitlements {sorted(entitlements)}, not {sorted(JSENGINE_ENTITLEMENTS)}")
    if subprocess.run([root / "work/jre/bin/jcmd", "-h"], stdout=subprocess.DEVNULL).returncode:
        raise SystemExit("the signed jcmd does not start")
    print("the JDK's tools start")


def check_java(java, tmp):
    """Reads java's entitlements back, and has it load a library that nobody signed."""
    entitlements = entitlements_of(java)
    if entitlements != JAVA_ENTITLEMENTS:
        raise SystemExit(f"{java} is signed with the entitlements {sorted(entitlements)}, not {sorted(JAVA_ENTITLEMENTS)}")
    source, probe = tmp / "probe.c", tmp / "probe.dylib"
    source.write_text("int Agent_OnLoad(void *vm, char *options, void *reserved) { return 0; }\n")
    run("cc", "-arch", "arm64", "-dynamiclib", "-o", probe, source)
    if subprocess.run([java, f"-agentpath:{probe}", "-version"]).returncode:
        raise SystemExit(f"{java} does not load a library signed by others: no ANGLE, so no Flutter app")
    print(f"{java} loads libraries signed by others")


def prepare_tree(root, identity, tmp, keychain=None):
    entitlements = write_entitlements(tmp)
    jsengine = write_entitlements(tmp, "jsengine", JSENGINE_ENTITLEMENTS)
    java = root / "work/jre/bin/java"
    ad_hoc = identity == AD_HOC
    shipped = [path for path in sorted(root.rglob("*")) if not path.is_symlink() and path.is_file() and has_macho(path)]
    tools = set(jdk_tools(root))
    if java not in tools:
        raise RuntimeError(f"no java in {java.parent}")
    if identity:
        check_dropped(root, shipped)

    binaries = []

    def process(path):
        if identity:
            # Apple's time server stamps no signature that has no certificate.
            sign(path, identity, *([] if ad_hoc else ["--timestamp"]), *(["--keychain", keychain] if keychain else []),
                 entitlements=entitlements if path in tools else jsengine if path == root / JSENGINE else None)
        run("codesign", "--verify", "--strict", "--all-architectures", path)
        if not ad_hoc:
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

    for path in shipped:
        process(path)
    return binaries


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", type=Path)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--identity", help="Developer ID Application identity hash")
    mode.add_argument("--ad-hoc", action="store_true",
                      help="sign as a release is but by nobody, which needs no key, to test what signing changes")
    mode.add_argument("--already-signed", action="store_true", help="check existing signatures without re-signing")
    mode.add_argument("--check-java", choices=("signed", "ad-hoc"),
                      help="run java, as it is signed or in a copy signed by nobody, and have it load a library")
    action = parser.add_mutually_exclusive_group()
    action.add_argument("--profile", help="submit to Apple with this notarytool keychain profile")
    action.add_argument("--check-notarization", action="store_true", help="verify tickets without submitting")
    parser.add_argument("--keychain", help="keychain containing the signing identity and notarytool profile")
    args = parser.parse_args()
    if args.keychain and not args.profile:
        parser.error("--keychain requires --profile")
    if args.check_java and (args.profile is not None or args.check_notarization):
        parser.error("--check-java is a check of its own")
    root = args.stage.resolve()
    if not (root / "work/release").is_file() or not (root / "work/jre/bin/java").is_file():
        parser.error("expected an unpacked Mac release")
    if args.check_notarization and args.identity:
        parser.error("--check-notarization requires --already-signed")
    if args.ad_hoc and (args.profile is not None or args.check_notarization):
        parser.error("Apple takes no ad hoc signatures")
    if args.identity in ("", AD_HOC) or args.profile == "":
        parser.error("expected Developer ID identity and nonempty profile when specified")
    with tempfile.TemporaryDirectory() as directory:
        tmp = Path(directory)
        if args.check_java:
            check_java(ad_hoc_java(root, tmp) if args.check_java == "ad-hoc" else root / "work/jre/bin/java", tmp)
            if args.check_java == "signed":
                check_tools(root)
            return
        binaries = prepare_tree(root, AD_HOC if args.ad_hoc else args.identity, tmp, args.keychain)
        if args.profile:
            archive = tmp / "apksim.zip"
            run("ditto", "-c", "-k", "--keepParent", root, archive)
            credentials = ["--keychain-profile", args.profile]
            if args.keychain:
                credentials.extend(["--keychain", args.keychain])
            submit(archive, credentials)
        if args.profile or args.check_notarization:
            check_tickets(binaries)


if __name__ == "__main__":
    main()
