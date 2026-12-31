#!/usr/bin/env python3
"""`apksim serve --engine art` on a Mac, checked as its tabs use it, by the checks the default engine's server has.

    scripts/art-serve-check.py [APK] [--only NAME[,NAME]] [--out DIR]

APK is the test app (its debug build by default). One server of its own on a free port, then, a check's output in
OUT/NAME.log (work/art-serve-check):
  link     web links and a sign-in's way back (serve-link-check.py)
  beam     fresh offline sessions on the local ART agent (beam-check.py --only art, keyboard fixture)
  skin     skins, their cutout and where a click lands (serve-skin-check.py, a server of its own, needs Chrome)
  inspector  the network inspector's rows and rules (inspector-check.py, a server of its own with a forward target)
  audio    the app's sound as PCM and as Opus (serve-audio-check.py)
  stream   frames, H.264, stills, input, a sign-in's fields, a rejoin, a crash's report (serve-check.py)
link, skin and inspector run together; audio and stream measure times and run by themselves. Exits 1 when one fails.
"""
import argparse
import json
import os
import socket
import subprocess
import sys
import time
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"


def script(name, *args):
    return [sys.executable, os.path.join(ROOT, "scripts", name), *args]


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def serve(apk, out, *options):
    """A server for this app: its process, its address and the app's id."""
    port = free_port()
    with open(out, "w") as log:
        server = subprocess.Popen([os.path.join(ROOT, "apksim"), "serve", "--engine", "art", "--port", str(port), "--max", "4", *options, "--apps", apk],
                                  stdout=log, stderr=log)
    for _ in range(300):
        if server.poll() is not None:
            break
        try:
            return server, f"http://127.0.0.1:{port}", json.load(urllib.request.urlopen(f"http://127.0.0.1:{port}/api/apps", timeout=5))[0]["id"]
        except OSError:
            time.sleep(0.1)
    stop(server)
    sys.exit("the server did not start:\n" + open(out).read())


def stop(server):
    server.terminate()
    try:
        server.wait(15)
    except subprocess.TimeoutExpired:
        server.kill()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("apk", nargs="?", default=os.path.join(ROOT, "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"))
    ap.add_argument("--only")
    ap.add_argument("--out", default=os.path.join(ROOT, "work/art-serve-check"))
    a = ap.parse_args()
    os.makedirs(a.out, exist_ok=True)
    apk = os.path.abspath(a.apk)
    servers = []
    try:
        server, url, app = serve(apk, os.path.join(a.out, "serve.log"))
        servers.append(server)
        upstream = free_port()
        checks = {
            "link": script("serve-link-check.py", url),
            "beam": script("beam-check.py", os.path.join(ROOT, "testapks/keyboard-fixture/keyboard-fixture.apk"), "--only", "art"),
            "skin": script("serve-skin-check.py", apk, "--engine", "art"),
            "inspector": None,
            "audio": script("serve-audio-check.py", url, app, "--opus", "required"),
            "stream": script("serve-check.py", url, "--h264", "required", "--vp9", "skip", "--rejoin"),
        }
        only = a.only.split(",") if a.only else list(checks)
        if set(only) - set(checks):
            ap.error(f"--only takes {', '.join(checks)}")
        if "skin" in only and not os.path.exists(CHROME):
            print("skipped skin: no Chrome here")
            only.remove("skin")
        if "inspector" in only:
            server, watched, _ = serve(apk, os.path.join(a.out, "serve-inspector.log"), "--allow-rec", "--inspect-network", "--inspect-forward-allow",
                                       f"http://127.0.0.1:{upstream}/mock", "--issue-url", "https://tracker.example/new?title={title}&body={body}")
            servers.append(server)
            checks["inspector"] = script("inspector-check.py", watched, "--forward-port", str(upstream))
        failed = []
        for group in (["link", "skin", "inspector", "beam"], ["audio"], ["stream"]):
            runs = []
            for name in group:
                if name in only:
                    log = open(os.path.join(a.out, name + ".log"), "w")
                    runs.append((name, time.time(), log, subprocess.Popen(checks[name], stdout=log, stderr=subprocess.STDOUT)))
            for name, began, log, run in runs:
                try:
                    rc = run.wait(400)
                except subprocess.TimeoutExpired:
                    run.kill()
                    rc = "timeout"
                log.close()
                print(f"{'ok  ' if rc == 0 else 'FAIL'} {name} ({time.time() - began:.0f} s)", flush=True)
                if rc != 0:
                    failed.append(name)
                    text = open(log.name).read().splitlines()
                    print("\n".join("     " + x for x in ([x for x in text if x.startswith("FAIL")] or text[-15:])))
        print("art serve check " + ("FAILED: " + ", ".join(failed) if failed else "passed"))
        sys.exit(1 if failed else 0)
    finally:
        for server in servers:
            stop(server)


main()
