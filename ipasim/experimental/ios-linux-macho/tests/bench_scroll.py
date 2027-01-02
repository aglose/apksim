#!/usr/bin/env python3
"""Benchmarks 5,000-row UITableView scrolling on the Linux runner across plain, material, and Liquid Glass overlays.

Subscribes a live stream consumer so the 60 Hz display ticker renders every scroll frame,
then reports p50 / p95 / max / mean CPU frame times and effective FPS from `frametimes`.

Run inside the Linux dev/build container (from experimental/ios-linux-macho/):
  python3 tests/bench_scroll.py
"""
import pathlib
import re
import socket
import struct
import sys
import threading

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from apptest import App, OUT  # noqa: E402


def parse_ft(reply: str) -> dict:
    return {k: float(v) for k, v in re.findall(r"(\w+)=([0-9.]+)", reply)}


def start_stream_sink(port: int, stop: threading.Event):
    sock = socket.create_connection(("127.0.0.1", port), timeout=10)
    sock.sendall(b"stream 75 jpeg\n")
    f = sock.makefile("rb")
    handshake = f.readline()
    if not handshake.startswith(b"ok stream"):
        sock.close()
        raise RuntimeError(f"stream handshake failed: {handshake!r}")
    received = [0]

    def drain():
        sock.settimeout(0.5)
        try:
            while not stop.is_set():
                hdr = f.read(4)
                if len(hdr) < 4:
                    return
                n = struct.unpack(">i", hdr)[0]
                if n <= 0 or n > 64 * 1024 * 1024:
                    return
                body = f.read(n)
                if len(body) < n:
                    return
                received[0] += 1
        except OSError:
            pass
        finally:
            try:
                f.close()
            except Exception:
                pass
            sock.close()

    t = threading.Thread(target=drain, daemon=True)
    t.start()
    return t, received


def main() -> None:
    ipa = OUT / "apps" / "BenchScroll.ipa"
    if not ipa.exists():
        sys.exit(f"missing {ipa}: build it first with `python3 build.py BenchScroll`")
    app = App(ipa, name="BenchScroll")
    stop = threading.Event()
    port = app.sock.getpeername()[1]
    sink_thread, received = start_stream_sink(port, stop)
    try:
        app.wait_text("5,000 Rows Benchmark")
        print(f"{'Mode':12s} {'Frames':>7s} {'p50 (ms)':>10s} {'p95 (ms)':>10s} {'max (ms)':>10s} {'mean (ms)':>10s} {'eff FPS':>9s}", flush=True)
        print("-" * 74, flush=True)
        for mode in ("plain", "material", "glass", "clear"):
            app.cmd(f"open benchscroll://mode/{mode}")
            app.settle()
            app.cmd("frametimes reset")
            for i in range(4):
                y0, y1 = (1300, 320) if i % 2 == 0 else (360, 1340)
                app.cmd(f"swipe 380 {y0} 380 {y1} 150")
                app.settle()
            ft = parse_ft(app.cmd("frametimes"))
            print(f"{mode:12s} {int(ft.get('count', 0)):7d} {ft.get('p50Ms', 0):10.2f} "
                  f"{ft.get('p95Ms', 0):10.2f} {ft.get('maxMs', 0):10.2f} "
                  f"{ft.get('meanMs', 0):10.2f} {ft.get('fps', 0):9.1f}", flush=True)
    finally:
        stop.set()
        app.close()
        sink_thread.join(timeout=2)


if __name__ == "__main__":
    main()
