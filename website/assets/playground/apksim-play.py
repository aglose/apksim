#!/usr/bin/env python3
"""Launch the apksim sample or an authorized Google Play build in a local browser session."""
import argparse
import hashlib
import json
import os
import re
import secrets
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import time
import webbrowser
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import parse_qs, quote, urlsplit
from urllib.request import Request, ProxyHandler, build_opener, urlopen
from zipfile import BadZipFile, ZIP_STORED, ZipFile, is_zipfile


def check_apk(path):
    if is_zipfile(path):
        with ZipFile(path) as apk:
            if "AndroidManifest.xml" in apk.namelist():
                return
    raise ValueError("Expected an Android APK. No app was launched.")


def sample(folder):
    # Some macOS Python installs do not include a CA bundle. Use the system roots there.
    context = ssl.create_default_context()
    if not context.get_ca_certs() and Path("/etc/ssl/cert.pem").is_file():
        context.load_verify_locations("/etc/ssl/cert.pem")
    with urlopen("https://api.github.com/repos/aglose/apksim/releases/latest", timeout=30, context=context) as response:
        tag = json.load(response)["tag_name"]
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", tag):
        raise ValueError("No stable apksim release found.")
    path = folder / ("apksim-testapp-" + tag[1:] + ".apk")
    with urlopen("https://github.com/aglose/apksim/releases/download/" + tag + "/" + path.name,
                 timeout=90, context=context) as response, path.open("wb") as out:
        shutil.copyfileobj(response, out)
    check_apk(path)
    return path


@contextmanager
def play_session():
    try:
        import google.auth
        from google.auth.transport.requests import AuthorizedSession
        from google.auth.exceptions import GoogleAuthError
        from requests.exceptions import RequestException
    except ImportError:
        raise ValueError("Install google-auth[requests] in a Python virtual environment for Play Console.")
    try:
        credentials, _ = google.auth.default(scopes=["https://www.googleapis.com/auth/androidpublisher"])
        with AuthorizedSession(credentials) as api:
            yield api
    except (GoogleAuthError, RequestException):
        # Authentication errors can contain private details.
        raise ValueError("Play download failed. Check credentials, Play access and version code.") from None


def publisher(folder, package, version):
    base = ("https://androidpublisher.googleapis.com/androidpublisher/v3/applications/"
            + package + "/generatedApks/" + version)
    path = folder / (package + ".apk")
    with play_session() as api:
        response = api.get(base, timeout=30)
        response.raise_for_status()
        ids = [key["generatedUniversalApk"]["downloadId"] for key in response.json().get("generatedApks", [])
               if key.get("generatedUniversalApk")]
        if not ids:
            raise ValueError("No universal APK for this bundle. Use Play device instead.")
        url = base + "/downloads/" + quote(ids[0], safe="") + ":download"
        with api.get(url, params={"alt": "media"}, stream=True, timeout=90) as download:
            download.raise_for_status()
            with path.open("wb") as out:
                for chunk in download.iter_content(1024 * 1024):
                    out.write(chunk)
    check_apk(path)
    return path


def device(folder, package):
    def adb(*args):
        try:
            return subprocess.check_output(["adb", *args], text=True, timeout=180).splitlines()
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired):
            raise ValueError("adb failed. Connect one authorized device or set ANDROID_SERIAL.") from None

    if not shutil.which("adb"):
        raise ValueError("Install Android SDK Platform Tools and put adb on PATH.")
    # Installer metadata is a filter, not a safety guarantee. Never copy data or install anything.
    def installed_paths():
        records = adb("shell", "pm", "list", "packages", "-i", package)
        fields = (line.split() for line in records)
        if not any(row and row[0] == "package:" + package and "installer=com.android.vending" in row[1:]
                   for row in fields):
            raise ValueError("No matching Google Play installation. Check the device and package name.")
        lines = adb("shell", "pm", "path", package)
        if not lines or not all(re.fullmatch(r"package:/[^\s]+\.apk", s) for s in lines):
            raise ValueError("Android did not return installed APK paths.")
        return [s[len("package:"):] for s in lines]

    paths = installed_paths()
    files = []
    for i, remote in enumerate(paths):
        local = folder / ("base.apk" if i == 0 else "split-%d.apk" % i)
        adb("pull", remote, str(local))
        check_apk(local)
        files.append(local)
    if paths != installed_paths():
        raise ValueError("Installation changed during the copy. Try again.")
    if len(files) == 1:
        return files[0]
    archive = folder / (package + ".apks")
    with ZipFile(archive, "w", compression=ZIP_STORED) as bundle:
        for file in files:
            bundle.write(file, file.name)
    return archive


# Only curated public release pages can trigger browser automation. Never navigate to pasted URLs.
ONEPASSWORD = "com.onepassword.android"
SIGNER = "b35b68d5ce8450557c6a55fd64b51feac110cb36d6a3521c5948db3a380a34a9"
MIRROR = ("https://www.apkmirror.com/apk/agilebits/1password-8/1password-password-manager-8-12-42-release/"
          "1password-password-manager-8-12-42-android-apk-download/")
BUNDLE_BYTES = 80790934
BUNDLE_SHA = "b60580829bd74be5ebd94c58d6c441421e3bef5f65a668c49be6f1f88902544c"
# 1344 x 2992 at a lower stream resolution, with the same 420 x 935 dp layout.
PHONE = "420x935@2"


def pinned_bundle(path):
    if not path.is_file() or path.stat().st_size != BUNDLE_BYTES:
        return False
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest() == BUNDLE_SHA


def browser_download(page, cache):
    # A normal browser download. Wait for the provider's own button and any manual checks.
    page.goto(MIRROR, wait_until="domcontentloaded", timeout=60000)
    if "Attention Required" in page.title():
        raise ValueError("APKMirror declined this download. Use the manual file option.")
    button = page.get_by_role("link", name=re.compile(r"download apk bundle", re.I)).first
    button.wait_for(timeout=90000)
    if urlsplit(page.url).netloc != "www.apkmirror.com":
        raise ValueError("Unexpected download page. Choose your download manually.")
    with page.expect_download(timeout=90000) as result:
        button.click()
    cache.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache.parent) as directory:
        temp = Path(directory) / "download.apkm"
        result.value.save_as(temp)
        if not pinned_bundle(temp):
            raise ValueError("The download differs from the verified release. Choose your file manually.")
        temp.replace(cache)


def pasted_package(value):
    url = urlsplit(value.strip())
    ids = parse_qs(url.query, keep_blank_values=True).get("id")
    if (url.scheme == "https" and url.netloc == "play.google.com" and url.path == "/store/apps/details"
            and ids == [ONEPASSWORD]):
        return ONEPASSWORD
    raise ValueError("Automatic download currently supports the 1Password Google Play link. Use Play link for other apps.")


def automatic(prompt=False):
    cache = Path.home() / "Library/Caches/apksim-play" / (BUNDLE_SHA + ".apkm")
    if not prompt and pinned_bundle(cache):
        return cache
    try:
        from playwright.sync_api import sync_playwright, Error
    except ImportError:
        if prompt:
            raise ValueError("Install Playwright in a Python virtual environment and Chrome on this Mac.")
        print("Playwright is not installed. Select your APKMirror download manually.", flush=True)
        return None
    waiting_for_link = prompt
    try:
        with sync_playwright() as driver:
            browser = driver.chromium.launch(channel="chrome", headless=False)
            page = browser.new_page(accept_downloads=True, viewport={"width": 820, "height": 620})
            if prompt:
                page.set_content("""<!doctype html><title>Play link · apksim</title>
                  <style>body{background:#181524;color:#faf7ff;font:18px/1.5 system-ui;margin:18vh auto;
                  max-width:560px;padding:24px}input{box-sizing:border-box;width:100%;font:inherit;
                  color:inherit;background:#221d33;border:2px solid #c7b4ff;border-radius:16px;padding:16px}
                  h1{letter-spacing:-.04em}p{color:#c3bbd6}strong{color:#c7b4ff}</style>
                  <strong>apksim</strong><h1>Run an Android app</h1>
                  <label for="link">Paste a Google Play link</label>
                  <input autofocus autocomplete="off" type="url" id="link" placeholder="https://play.google.com/store/apps/details?id=…">
                  <p>Paste the 1Password listing to start. We’ll use a verified APKMirror download
                  and run the app in local Docker. Use sample data only.</p>
                  <p role="status"></p>""")
                while True:
                    value = page.wait_for_function("() => document.querySelector('input').value", timeout=0).json_value()
                    try:
                        pasted_package(value)
                        waiting_for_link = False
                        break
                    except ValueError as error:
                        page.locator("input").fill("")
                        page.locator("[role=status]").evaluate("(el, msg) => el.textContent = msg", str(error))
            if not pinned_bundle(cache):
                print("Opening APKMirror. Complete any browser verification if prompted.", flush=True)
                browser_download(page, cache)
            browser.close()
        return cache
    except (Error, ValueError) as error:
        if waiting_for_link:
            raise ValueError("Could not read the Play link. Check Chrome or use the manual Play link option.") from None
        # Only our validation errors are safe to display. Browser errors may include signed URLs.
        print(str(error) if isinstance(error, ValueError) else "Chrome could not finish the download.", flush=True)
        print("Download the file manually from", MIRROR, flush=True)
        return None


def sdk_tool(name):
    found = shutil.which(name)
    if found:
        return found
    sdk = os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT") or Path.home() / "Library/Android/sdk"
    versions = Path(sdk) / "build-tools"
    tools = [tool for tool in versions.glob("*/" + name) if os.access(tool, os.X_OK) and "-" not in tool.parent.name]
    if not tools:
        raise ValueError("Install Android SDK Build Tools and Java to verify mirror downloads.")
    return str(max(tools, key=lambda tool: tuple(map(int, re.findall(r"\d+", tool.parent.name)))))


def verify_apk(path, package, signer):
    def inspect(*args):
        result = subprocess.run(args, capture_output=True, text=True, timeout=60)
        if result.returncode:
            raise ValueError("APK verification failed. Check the download and Android SDK Build Tools.")
        return result.stdout

    if inspect(sdk_tool("aapt2"), "dump", "packagename", str(path)).strip() != package:
        raise ValueError("The APK does not match the Google Play package.")
    report = inspect(sdk_tool("apksigner"), "verify", "--print-certs", str(path))
    certs = re.findall(r"^(?:Signer #\d+|V[0-9.]+ Signer:) certificate SHA-256 digest: ([a-f0-9]{64})$", report, re.M)
    if set(certs) != {signer}:
        raise ValueError("The signing certificate does not match the publisher.")


def mirror(folder, package, signer, source):
    # Repack only the bytes we check. Ignore paths, metadata, expansion files and nested archives.
    limit = 1024 * 1024 * 1024
    if source.stat().st_size > limit:
        raise ValueError("Download exceeds 1 GiB.")
    if source.suffix.lower() == ".apk":
        apk = folder / "app.apk"
        shutil.copyfile(source, apk)
        verify_apk(apk, package, signer)
        return apk
    if source.suffix.lower() not in (".apkm", ".xapk") or not is_zipfile(source):
        raise ValueError("Choose an APK, unencrypted APKM or XAPK.")
    archive = folder / "app.apks"
    with ZipFile(source) as bundle, ZipFile(archive, "w", compression=ZIP_STORED) as out:
        parts = [f for f in bundle.infolist() if f.filename.lower().endswith(".apk")]
        if not 1 <= len(parts) <= 256 or sum(f.file_size for f in parts) > limit or any(f.flag_bits & 1 for f in parts):
            raise ValueError("Expected up to 256 unencrypted APKs totalling at most 1 GiB.")
        apk = folder / "part.apk"
        for i, part in enumerate(parts, 1):
            print(f"Checking package and signature {i}/{len(parts)}…", flush=True)
            with bundle.open(part) as src, apk.open("wb") as dest:
                shutil.copyfileobj(src, dest)
            verify_apk(apk, package, signer)
            out.write(apk, f"part-{i}.apk")
        apk.unlink()
    return archive


def docker_serve(path):
    folder = path.parent
    token = secrets.token_hex(32)
    (folder / "token").write_text(token)
    (folder / "apps.txt").write_text(path.name + f" -- --device {PHONE} --network-profile offline\n")
    name = "apksim-play-" + secrets.token_hex(8)
    image = os.environ.get("APKSIM_PLAY_IMAGE")
    if not image:
        image = "ghcr.io/aglose/apksim:latest"
        subprocess.run(["docker", "pull", image], check=True)
        label = subprocess.check_output(["docker", "image", "inspect", "--format",
                                         '{{index .Config.Labels "dev.apksim.jni.context-loader"}}', image], text=True)
        if label.strip() != "1":
            raise ValueError("This Docker release lacks the Android class loader fix. Use a newer build via APKSIM_PLAY_IMAGE.")
    print("Starting a local Docker container…", flush=True)
    # Bind only on loopback. Serve also requires a token when listening on the container interface.
    try:
        subprocess.run(["docker", "run", "--rm", "-d", "--cap-drop=ALL", "--security-opt=no-new-privileges",
                        "--pids-limit=512", "--memory=2g", "--name", name, "-p", "127.0.0.1::8080",
                        "-v", f"{folder}:/apps:ro", "--entrypoint", "apksim", image,
                        "serve", "--bind", "0.0.0.0", "--token", "/apps/token", "--apps", "/apps/apps.txt",
                        "--max", "1", "--warm-standby", "0", "--rejoin-grace", "0", "--no-shell"],
                       stdout=subprocess.DEVNULL, check=True)
        port = subprocess.check_output(["docker", "port", name, "8080/tcp"], text=True).strip().split(":")[-1]
        address = f"http://127.0.0.1:{int(port)}/"
        local = build_opener(ProxyHandler({}))
        request = Request(address + "api/apps", headers={"Authorization": "Bearer " + token})
        for _ in range(60):
            try:
                with local.open(request, timeout=2) as response:
                    app = json.load(response)[0]["id"]
                break
            except OSError:
                time.sleep(.25)
        else:
            raise ValueError("The Docker simulator did not become ready.")
        print("Opening the app. Press Ctrl+C to stop and remove the container.", flush=True)
        url = address + "?app=" + quote(app, safe="") + "&token=" + token
        if not webbrowser.open(url):
            raise ValueError("Could not open the local simulator in a browser.")
        subprocess.run(["docker", "wait", name], stdout=subprocess.DEVNULL, check=True)
    finally:
        subprocess.run(["docker", "rm", "-f", name], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def serve(path):
    # A catalog allows .apks as a single app, including all its splits.
    catalog = path.parent / "apps.txt"
    catalog.write_text(path.name + f" -- --device {PHONE}\n", encoding="utf-8")
    command = ["apksim", "serve", "--port", "0", "--max", "1", "--rejoin-grace", "0", "--apps", str(catalog)]
    env = os.environ.copy()
    env.pop("GOOGLE_APPLICATION_CREDENTIALS", None)
    with subprocess.Popen(command, stderr=subprocess.PIPE, text=True, env=env) as process:
        try:
            opened = False
            for line in process.stderr:
                print(line, end="", file=sys.stderr)
                match = re.match(r"\[serve\] (http://localhost:[0-9]+/)\s", line)
                if match and not opened:
                    address = match[1]
                    # The process we just started is always on loopback, even with a system proxy.
                    local = build_opener(ProxyHandler({}))
                    try:
                        with local.open(address + "api/apps", timeout=15) as response:
                            app = json.load(response)[0]["id"]
                    except (OSError, ValueError, KeyError, IndexError, TypeError):
                        raise ValueError("Could not load the app list from the local simulator.") from None
                    url = address + "?app=" + quote(app, safe="")
                    print("Open", url, "· Press Ctrl+C here to stop.", flush=True)
                    webbrowser.open(url)
                    opened = True
            if process.wait() or not opened:
                raise ValueError("Could not start apksim serve. Check your apksim installation.")
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=8)
                except subprocess.TimeoutExpired:
                    process.kill()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sources = parser.add_subparsers(dest="source", required=True)
    sources.add_parser("browser")
    sources.add_parser("sample")
    sources.add_parser("device").add_argument("package")
    download = sources.add_parser("mirror")
    download.add_argument("package")
    download.add_argument("signer")
    download.add_argument("--file", type=Path)
    console = sources.add_parser("publisher")
    console.add_argument("package")
    console.add_argument("version")
    args = parser.parse_args()
    if args.source == "browser":
        if not shutil.which("docker"):
            parser.error("Start Docker on this Mac first.")
        args.file = None
        args.package, args.signer = ONEPASSWORD, SIGNER
    if args.source != "sample" and (len(args.package) > 255 or not re.fullmatch(
            r"[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+", args.package)):
        parser.error("Expected an Android package name.")
    if args.source == "publisher" and (not re.fullmatch(r"[1-9][0-9]{0,9}", args.version)
                                       or int(args.version) > 2100000000):
        parser.error("Expected a positive Play version code.")
    if args.source in ("browser", "mirror"):
        if not re.fullmatch("[a-f0-9]{64}", args.signer):
            parser.error("Expected a SHA-256 signing certificate fingerprint.")
        if not shutil.which("docker"):
            parser.error("Start Docker on this Mac first.")
        source = args.file
        if not source and args.package == ONEPASSWORD and args.signer == SIGNER:
            source = automatic(prompt=args.source == "browser")
        if not source:
            try:
                source = Path(subprocess.check_output([
                    "osascript", "-e", 'POSIX path of (choose file with prompt "Choose your APK, APKM or XAPK download")'
                ], text=True, stderr=subprocess.DEVNULL).rstrip("\n"))
            except subprocess.CalledProcessError:
                raise ValueError("No file selected. Launch cancelled.") from None
        # Colima shares the home directory with Docker, but not macOS temporary directories.
        with tempfile.TemporaryDirectory(prefix=".apksim-play-", dir=Path.home()) as directory:
            docker_serve(mirror(Path(directory), args.package, args.signer, source))
        return
    if not shutil.which("apksim"):
        parser.error("Install apksim first and put it on PATH.")
    with tempfile.TemporaryDirectory(prefix="apksim-play-") as directory:
        folder = Path(directory)
        print("Preparing APK…", flush=True)
        if args.source == "sample":
            path = sample(folder)
        elif args.source == "device":
            path = device(folder, args.package)
        else:
            path = publisher(folder, args.package, args.version)
        serve(path)


def stop(signum, frame):
    # Unwind the server and temporary directory when the terminal closes.
    raise SystemExit(128 + signum)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGHUP, stop)
    try:
        main()
    except KeyboardInterrupt:
        pass
    except (ValueError, BadZipFile, OSError, subprocess.SubprocessError, KeyError, IndexError) as error:
        sys.exit("apksim playground: " + str(error))
