#!/usr/bin/env python3
"""Launch the apksim sample or an authorized Google Play build in a local browser session."""
import argparse
import json
import os
import re
import shutil
import signal
import ssl
import subprocess
import sys
import tempfile
import webbrowser
from contextlib import contextmanager
from pathlib import Path
from urllib.parse import quote
from urllib.request import ProxyHandler, build_opener, urlopen
from zipfile import ZIP_STORED, ZipFile, is_zipfile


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


def serve(path):
    # A catalog allows .apks as a single app, including all its splits.
    catalog = path.parent / "apps.txt"
    catalog.write_text(path.name + "\n", encoding="utf-8")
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
    sources.add_parser("sample")
    sources.add_parser("device").add_argument("package")
    console = sources.add_parser("publisher")
    console.add_argument("package")
    console.add_argument("version")
    args = parser.parse_args()
    if args.source != "sample" and (len(args.package) > 255 or not re.fullmatch(
            r"[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+", args.package)):
        parser.error("Expected an Android package name.")
    if args.source == "publisher" and (not re.fullmatch(r"[1-9][0-9]{0,9}", args.version)
                                       or int(args.version) > 2100000000):
        parser.error("Expected a positive Play version code.")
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
    except (ValueError, OSError, subprocess.SubprocessError, KeyError, IndexError) as error:
        sys.exit("apksim playground: " + str(error))
