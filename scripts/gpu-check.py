#!/usr/bin/env python3
"""Fallback counters on the settled test app (PORT), or Metal profile round trip (--metal APP.apk, Mac)."""
import argparse
import os
from pathlib import Path
import re
import socket
import subprocess
import tempfile
import time


def counts(line):
    return {k: int(v) for k, v in re.findall(r"(\w+)=(\d+)", line)}


def counters(send):
    assert send("settle 15000").startswith("settled")
    send("frames")
    before = counts(send("stats"))["gpuFallbacks"]
    result = send("selftest gpu")
    assert result in ("ok gpu shaderInput", "ok gpu shaderDisabled"), result
    send("redraw")
    assert send("settle 15000").startswith("settled")
    total = counts(send("stats"))["gpuFallbacks"]
    cumulative = counts(send("shaders"))
    interval = counts(send("frames"))
    assert total == cumulative["gpuFallbacks"] == before + interval["gpuFallbacks"], (before, cumulative, interval)
    # The self-test checks its own exact deltas. The app may also have drawn during redraw.
    for reason in ("layerBlur", "layerChain", "layerPlainNode", result.split()[-1]):
        assert interval.get(reason, 0) >= 1, interval
    assert interval["affectedFrames"] >= 1 and interval["peakPerFrame"] >= 4, interval
    assert counts(send("frames"))["gpuFallbacks"] == 0
    assert counts(send("shaders"))["gpuFallbacks"] == total


def client(stream):
    def send(command):
        stream.write(command + "\n")
        stream.flush()
        return stream.readline().strip()
    return send


def launch(home, apk, mode):
    root = Path(__file__).resolve().parents[1]
    log = home / "run.log"
    env = dict(os.environ, APKSIM_HOME=str(home), APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1", APKSIM_NO_PIN="1")
    with log.open("w") as out:
        args = [root / "apksim", "--headless", "--control", "0", "--jvm", "-Dapksim.prewarmShaders=" + mode, apk]
        p = subprocess.Popen(args, env=env, stdout=out, stderr=out)
        try:
            until = time.monotonic() + 60
            while True:
                text = log.read_text()
                port = re.search(r"\[apksim\] control port (\d+)", text)
                if port and "first-frame" in text:
                    break
                assert p.poll() is None and time.monotonic() < until, text
                time.sleep(.1)
            with socket.create_connection(("127.0.0.1", int(port[1])), timeout=30) as s, s.makefile("rw") as stream:
                send = client(stream)
                assert send("settle 15000").startswith("settled")
                before = send("shaders")
                if mode == "record":
                    counters(send)
                else:
                    assert "prewarmed 1 Metal pipeline" in text and "GPU gpuRuns=0 created=0" in before, (text, before)
                    assert "GPU(inputs)" not in before, before  # selftest's shader never ran on Metal
                send("tap 720 1690")
                until = time.monotonic() + 10
                while not re.search(r"GPU gpuRuns=[1-9]\d* created=1 ", send("shaders")):
                    assert time.monotonic() < until, send("shaders")
                    time.sleep(.1)
                # fast-drag runs its ~40 vsyncs with no frame shown between them: each records the animated shader, which
                # must use its slot again (issue 1079). Past 32 slots the CPU drew it.
                assert send("fast-drag 400 1200 400 700") == "ok"
                assert "shaderSlots" not in counts(send("shaders")), send("shaders")
                send("quit")
            assert p.wait(timeout=15) == 0, log.read_text()
        finally:
            if p.poll() is None:
                p.terminate()
                p.wait(timeout=10)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group(required=True)
    modes.add_argument("port", nargs="?", type=int)
    modes.add_argument("--metal", type=Path, metavar="APK")
    args = parser.parse_args()
    if args.metal:
        with tempfile.TemporaryDirectory() as tmp:
            for mode in ("record", "true"):
                launch(Path(tmp), args.metal.resolve(), mode)
    else:
        with socket.create_connection(("127.0.0.1", args.port), timeout=30) as sock, sock.makefile("rw") as stream:
            counters(client(stream))
    print("gpu-check: ok")
