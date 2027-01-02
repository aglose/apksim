#!/usr/bin/env python3
"""Measure a fresh install through a verified tap. See website/docs/installation.md."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import threading
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
FIXTURE = ROOT / "testapks/keyboard-fixture/keyboard-fixture.apk"
APK_HASH = "6af5c2b836194b96abf92e0cce1a4119510623831769dde42a2dad8c283e33af"
REQUIREMENTS = {
    "macos": ["Apple Silicon", "Bash", "curl 7.66+", "tar"],
    "linux": ["glibc 2.38+", "Bash", "curl 7.66+", "tar", "libexpat", "tzdata"],
    "windows-art": ["Windows PowerShell", "HotSpot JDK 17+", "curl.exe"],
    "docker": ["Docker with Linux containers"],
}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(path):
    digest = hashlib.sha256()
    with path.open("rb") as source:
        for data in iter(lambda: source.read(1024 * 1024), b""):
            digest.update(data)
    return digest.hexdigest()


def verify(archive, sums):
    matches = [line.split()[0] for line in sums.read_text().splitlines()
               if re.fullmatch(r"[a-fA-F0-9]{64}\s+\*?" + re.escape(archive.name), line)]
    digest = sha(archive)
    require(len(matches) == 1 and matches[0].lower() == digest, "missing, ambiguous or mismatched release checksum")
    return digest


def run(*cmd, cwd=None, env=None, timeout=600):
    return subprocess.check_output(cmd, cwd=cwd, env=env, timeout=timeout, text=True, errors="replace")


def download(url, path):
    run("curl.exe" if os.name == "nt" else "curl", "-q", "-fsSL", "--proto", "=https",
        "--max-time", "540", "-o", path, url)
    return path.stat().st_size


def windows_jdk():
    """Use the same JDK for compilation, packaging and launch, even with an older jar.exe on PATH."""
    home = os.environ.get("JAVA_HOME")
    if not home:
        compiler = shutil.which("javac.exe")
        require(compiler, "set JAVA_HOME to a JDK 17 or newer")
        home = str(Path(compiler).resolve().parent.parent)
    tools = Path(home) / "bin"
    require(all((tools / name).is_file() for name in ("java.exe", "javac.exe", "jar.exe")),
            "set JAVA_HOME to a complete JDK 17 or newer")
    env = dict(os.environ, JAVA_HOME=home, PATH=str(tools) + os.pathsep + os.environ.get("PATH", ""))
    env.pop("APKSIM_JDK", None)  # Match probe() even on tags whose build prefers this override.
    return env


def install(args, root, report, mark, jdk=None):
    v = args.version
    if args.route == "windows-art":
        archive = root / "source.zip"
        report["download_bytes"] = download("https://codeload.github.com/aglose/apksim/zip/refs/tags/v" + v, archive)
        mark("download")
        report["archive_sha256"] = sha(archive)
        with zipfile.ZipFile(archive) as z:
            z.extractall(root)
        folder = root / ("apksim-" + v)
        mark("extract")
        ps = ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File"]
        # Source archives before the monorepo have the build scripts at the top level.
        project = folder / "apksim" if (folder / "apksim").is_dir() else folder
        run(*ps, project / "scripts/build-art.ps1", cwd=project, env=jdk)
        mark("build")
        return [*ps, folder / "apksim.ps1", "--engine", "art"]

    name = f"apksim-{v}-{args.route}-{report['arch']}"
    filename = name + ".tar.gz"
    checksum = "SHA256SUMS" if args.route == "macos" else filename + ".sha256"
    small = name + ".tar.xz"  # Mac releases after 0.112.0
    if args.archive:
        archive = args.archive.resolve()
        require(archive.name == filename or args.route == "macos" and archive.name == small, "expected " + filename)
    else:
        url = f"https://github.com/aglose/apksim/releases/download/v{v}/"
        curl = ("curl", "-q", "-fsSL", "--proto", "=https", "--max-time", "540")
        # Match install.sh: on a Mac the checksums come first and say which archive there is. Include their request in
        # both time and bytes.
        if args.route == "macos":
            run(*curl, "-o", root / checksum, url + checksum)
            if small in (root / checksum).read_text().split():
                filename = small
            archive = root / filename
            run(*curl, "-o", archive, url + filename)
        else:
            archive = root / filename
            run(*curl, "--parallel", "--fail-early", "-o", archive, url + filename, "-o", root / checksum, url + checksum)
        report["download_bytes"] = archive.stat().st_size + (root / checksum).stat().st_size
        mark("download")
    report["archive_bytes"] = archive.stat().st_size
    report["archive_sha256"] = verify(archive, archive.with_name(checksum))
    mark("verify")
    run("/usr/bin/tar" if args.route == "macos" else "tar", "-xf", archive, "-C", root)
    mark("extract")
    return [root / name / "apksim"]


def interact(send):
    before = send("nodes")
    require("ime: not checked" in before and "check keyboard" in before.lower() and "ime: visible=" not in before,
            "missing initial keyboard screen")
    require(send("tap-text Check keyboard").startswith("tapped "), "tap rejected")
    deadline = time.monotonic() + 10
    while True:
        after = send("nodes")
        if "ime: not checked" not in after and re.search(r"ime: visible=(true|false)\b", after):
            return
        require(time.monotonic() < deadline, "tap did not update the keyboard status")
        time.sleep(0.03)


def probe(cmd, root, apk, mark, inside=False, jdk=None):
    env = dict(jdk or os.environ, APKSIM_STANDBY="0", APKSIM_NO_TRAIN="1", APKSIM_NO_DEFAULTS="1",
               APKSIM_NO_PIN="1", APKSIM_DEVICE_PROFILE="", NO_SANDBOX="")
    if not inside:
        env["APKSIM_HOME"] = str(root / "state")
    for name in ("APKSIM_JAVA", "APKSIM_JDK", "APKSIM_CONTROL_TOKEN_FILE"):
        env.pop(name, None)
    log = root / "launch.log"
    with log.open("wb") as output:
        p = subprocess.Popen([*cmd, "--headless", "--control", "auto", "--no-network", "--no-autofill",
                              "--timeout", "90", apk], cwd=root, env=env, stdout=output, stderr=subprocess.STDOUT)
    try:
        deadline = time.monotonic() + 90
        while True:
            lines = log.read_text(errors="replace")
            port = re.search(r"control port (\d+)", lines)
            if port and "first-frame" in lines:
                break
            require(p.poll() is None and time.monotonic() < deadline, "no first frame or control port")
            time.sleep(0.03)
        mark("launch")
        with socket.create_connection(("127.0.0.1", int(port[1])), timeout=15) as sock, sock.makefile("rb") as f:
            def send(line):
                sock.sendall((line + "\n").encode())
                reply = f.readline()
                require(reply, "control connection closed")
                return reply.decode().strip()
            interact(send)
            mark("interaction")
            sock.sendall(b"quit\n")
        require(p.wait(timeout=20) == 0, "unclean simulator exit")
    finally:
        if p.poll() is None:
            if os.name == "nt":
                subprocess.run(["taskkill", "/PID", str(p.pid), "/T", "/F"], stdout=subprocess.DEVNULL, timeout=15)
            else:
                p.kill()
            p.wait(timeout=10)


def docker(args, root, report, mark):
    image = args.image
    if not image:
        arch = "amd64" if report["arch"] == "x64" else "arm64"
        image = f"ghcr.io/aglose/apksim:{args.version}-{arch}"
        report["empty_image_list"] = not run("docker", "image", "ls", "-aq").strip()
        info = json.loads(run("docker", "manifest", "inspect", "--verbose", image))
        descriptors = [item["Descriptor"] for item in (info if isinstance(info, list) else [info])]
        matches = [m["digest"] for m in descriptors if m.get("platform", {}).get("os") == "linux"
                   and m["platform"].get("architecture") == arch]
        require(len(matches) == 1, "cannot identify the Linux image for this machine")
        report["manifest_digest"] = matches[0]
        image = "ghcr.io/aglose/apksim@" + matches[0]
        manifest = json.loads(run("docker", "manifest", "inspect", image))
        report["compressed_layer_bytes"] = sum(layer["size"] for layer in manifest["layers"])
        run("docker", "pull", image)
        mark("pull")
    details = json.loads(run("docker", "image", "inspect", image))[0]
    report.update(image_id=details["Id"], image_arch=details["Architecture"])
    require(details["Os"] == "linux", "Docker needs Linux containers")
    if not args.image:
        # The classic image store reports the configuration digest. The containerd image
        # store can return the manifest digest for the very same image.
        require(details["Architecture"] == arch and details["Id"] in
                (report["manifest_digest"], manifest["config"]["digest"]), "image changed during the pull")
    shutil.copyfile(__file__, root / "probe.py")
    shutil.copyfile(FIXTURE, root / "app.apk")
    # No host control port, shared state or external network during the task.
    cmd = ["docker", "run", "--pull=never", "--network", "none", "--rm",
           "-v", f"{root}:/probe:ro", "--entrypoint", "python3", details["Id"],
           "/probe/probe.py", "--inside"]
    # Stamp the successful observation when the host sees it, before container shutdown.
    with subprocess.Popen(cmd, stdout=subprocess.PIPE) as p:
        line = b""

        def observe():
            nonlocal line
            line = p.stdout.readline()
            if line:
                mark("container")

        reader = threading.Thread(target=observe, daemon=True)
        reader.start()
        try:
            status = p.wait(timeout=150)
        except subprocess.TimeoutExpired:
            p.kill()
            raise
        finally:
            reader.join(timeout=5)
        require(status == 0 and line, "container did not complete")
        result = json.loads(line)
        require("interaction" in result and "launch" in result, "missing container observation")
        report["inside_ms"] = result


def measure(args, root, report):
    require(sha(FIXTURE) == APK_HASH, "keyboard fixture changed")
    start = last = time.monotonic()

    def mark(stage):
        nonlocal last
        now = time.monotonic()
        report["stages_ms"][stage] = round((now - last) * 1000)
        last = now

    if args.route == "docker":
        docker(args, root, report, mark)
    else:
        jdk = windows_jdk() if args.route == "windows-art" else None
        cmd = install(args, root, report, mark, jdk=jdk)
        probe(cmd, root, FIXTURE, mark, jdk=jdk)
    report.update(outcome="passed", total_ms=round((last - start) * 1000))


def main():
    if sys.argv[1:] == ["--inside"]:
        stages = {}
        start = time.monotonic()

        def mark(name):
            nonlocal start
            now = time.monotonic()
            stages[name] = round((now - start) * 1000)
            start = now
            if name == "interaction":
                print(json.dumps(stages), flush=True)

        with tempfile.TemporaryDirectory() as temp:
            apk = Path("/probe/app.apk")
            require(sha(apk) == APK_HASH, "keyboard fixture changed")
            probe(["apksim"], Path(temp), apk, mark, inside=True)
        return 0
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--route", choices=REQUIREMENTS, required=True)
    parser.add_argument("--version", help="numeric release, e.g. 0.111.0")
    parser.add_argument("--archive", type=Path, help="offline tarball with its published checksum file alongside")
    parser.add_argument("--image", help="use an existing local Linux image and skip the pull")
    parser.add_argument("--json", type=Path, required=True)
    args = parser.parse_args()
    if args.image and (args.version or args.route != "docker"):
        parser.error("--image replaces --version on the docker route only")
    if args.archive and args.route not in ("linux", "macos"):
        parser.error("--archive requires the linux or macos route")
    if not args.image and not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", args.version or ""):
        parser.error("give a release number with --version")
    host = platform.system()
    arch = {"x86_64": "x64", "amd64": "x64", "aarch64": "arm64", "arm64": "arm64"}.get(platform.machine().lower())
    if not arch or (args.route != "docker" and {"macos": "Darwin", "linux": "Linux", "windows-art": "Windows"}[args.route] != host):
        parser.error("route unavailable on this host")
    if args.route == "macos" and arch != "arm64":
        parser.error("Mac release requires Apple Silicon")
    report = dict(format="apksim-first-use/1", host=host, arch=arch, route=args.route, version=args.version,
                  prerequisites=REQUIREMENTS[args.route], apk_sha256=APK_HASH, stages_ms={}, total_ms=None,
                  download_bytes=None, acquisition="local" if args.archive or args.image else "network", outcome="blocked")
    work = ROOT / "work"
    work.mkdir(exist_ok=True)
    try:
        with tempfile.TemporaryDirectory(dir=work, prefix="first-use-") as d:
            measure(args, Path(d), report)
    except (OSError, ValueError, subprocess.SubprocessError, zipfile.BadZipFile, KeyError) as e:
        report["error"] = type(e).__name__
        print(f"First use failed: {e}", file=sys.stderr)
    args.json.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(report, indent=2)
    args.json.write_text(text + "\n")
    print(text)
    return int(report["outcome"] != "passed")


if __name__ == "__main__":
    sys.exit(main())
