#!/usr/bin/env python3
"""Check the same portable service JARs with offline Android clients, one guest at a time."""
from contextlib import contextmanager
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time

from art_plugin_check import build_plugin


@contextmanager
def guest(engine, name, pilots=(), flags=()):
    fixture = name + "-fixture"
    apk = Path("testapks") / fixture / "build/outputs/apk/debug" / (fixture + "-debug.apk")
    plugins = [part for pilot in pilots for part in ("--plugin", f"work/experimental/portable-{pilot}.jar")]
    command = ["./apksim", "--no-defaults", *flags, "--engine", engine, "--headless", "--no-network", "--no-autofill",
               "--control", "auto", "--timeout", "90", "--permissions", "grant", *plugins, apk]
    env = dict(os.environ, APKSIM_NO_PIN="1", APKSIM_STANDBY="0", APKSIM_STANDBY_REFILL="0", APKSIM_APK_AOT="0")
    print(engine, name, *pilots, *flags, flush=True)
    with tempfile.TemporaryDirectory(dir="work") as tmp:
        log = Path(tmp) / "log"
        with log.open("w") as output:
            proc = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, env=env)
        try:
            deadline = time.monotonic() + 50
            while True:
                match = re.search(r"control port (\d+)", log.read_text(errors="replace"))
                if match:
                    break
                if proc.poll() is not None or time.monotonic() > deadline:
                    raise AssertionError("no control port")
                time.sleep(.1)
            with socket.create_connection(("127.0.0.1", int(match[1])), timeout=25) as sock, sock.makefile("rw") as conn:
                def send(command):
                    conn.write(command + "\n")
                    conn.flush()
                    line = conn.readline()
                    if not line and command != "quit":
                        raise AssertionError("control disconnected during " + command)
                    return line.strip()

                def expect(*patterns):
                    until = time.monotonic() + 15
                    while True:
                        nodes = send("nodes")
                        if all(re.search(pattern, nodes) for pattern in patterns):
                            return nodes
                        if time.monotonic() > until:
                            raise AssertionError((patterns, nodes))
                        time.sleep(.1)
                try:
                    yield send, expect
                finally:
                    if proc.poll() is None:
                        send("quit")
            if proc.wait(timeout=15):
                raise AssertionError("guest exit " + str(proc.returncode))
        except BaseException:
            print(log.read_text(errors="replace")[-3200:])
            raise
        finally:
            if proc.poll() is None:
                try:
                    proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait()


def check_location(engine):
    with guest(engine, "fusedloc") as (_, expect):
        expect(r"FUSED#1 ERR ApiException\(17\)", "avail=9")
    with guest(engine, "fusedloc", ["fused"], ["--location", "51.5,-0.12"]) as (send, expect):
        expect(r"FUSED#1 OK 51\.50000,-0\.12000 acc=5\.0 avail=0")
        send("tap-text CURRENT")
        expect(r"CURRENT#1 OK 51\.5000,-0\.1200")
        send("tap-text FOLLOW")
        expect(r"UPDATES callback=[1-9]\d* listener=[1-9]\d* two=[12] at 51\.5000,-0\.1200")
        send("location 48.12347 11.12347")
        expect(r"UPDATES callback=(?:[2-9]|[1-9]\d+) listener=(?:[2-9]|[1-9]\d+) two=2 at 48\.1235,11\.1235")
        send("tap-text STOP")
        send("permission revoke android.permission.ACCESS_FINE_LOCATION")
        send("tap-text REFRESH")
        nodes = expect(r"FUSED#2 OK [-.\d]+,[-.\d]+ acc=2000\.0 avail=0")
        if "FUSED#2 OK 48.12347,11.12347" in nodes:
            raise AssertionError("coarse-only client received exact coordinates")
        send("permission revoke android.permission.ACCESS_COARSE_LOCATION")
        send("tap-text REFRESH")
        expect("FUSED#3 ERR SecurityException")
        send("permission grant android.permission.ACCESS_FINE_LOCATION")
        send("location none")
        send("tap-text REFRESH")
        expect("FUSED#4 OK null avail=0")


def check_watch(engine, extras):
    with guest(engine, "wearable", ["wearable"]) as (send, expect):
        expect("START OK local=local-1", r"NODES#1 OK count=0 \[\] avail=0")
        send("tap-text SEND")
        expect(r"SEND#1 ERR ApiException\(4000\)")
    with guest(engine, "portable", ["wearable", "measure", "cloudmessaging"], ["--device", "watch", "--plugin", extras]) as (send, expect):
        expect("Signing OK", "Services OK", "Extras OK", "Heart rate supported", "Measure binder OK", "Ack OK", "Received AB", "Sent 1")
        send("push sample=roundtrip")
        expect("FCM roundtrip")
        send('push {"data":{"sample":"two words"}}')
        expect("FCM two words")


def check_art_flags():
    # The shell sees these options before --engine. An ART-only checkout has no Android-specific pilot JARs.
    flags = ["--experimental-gms-location", "--experimental-gms-wearable"]
    with guest("art", "fusedloc", flags=flags) as (_, expect):
        expect("FUSED#1 OK null avail=0")
    with guest("art", "wearable", flags=flags) as (_, expect):
        expect("START OK local=local-1", r"NODES#1 OK count=0 \[\] avail=0")


if __name__ == "__main__":
    os.chdir(Path(__file__).resolve().parents[1])
    check_art_flags()
    with tempfile.TemporaryDirectory(dir="work") as tmp:
        extras = build_plugin(Path(tmp), Path("scripts/service-plugin/PortableExtras.java"), "check.PortableExtras", True)
        for engine in ("art", "apksim"):
            check_location(engine)
            check_watch(engine, extras)
            print(engine, "portable pilots passed", flush=True)
