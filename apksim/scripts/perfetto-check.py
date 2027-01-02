#!/usr/bin/env python3
"""End-to-end check for Perfetto tracing (Tier 1 + Tier 2):
- --trace FILE --trace-samples (startup + flush on exit)
- control commands: trace / trace start FILE --samples / trace stop
- adb shell perfetto (-o /data/misc/perfetto-traces/..., -o - stdout, -t, --samples)
- adb shell atrace (--async_start / --async_stop)
- Protobuf validation of emitted .perfetto-trace files (ProcessDescriptor, ThreadDescriptor,
  CounterDescriptor, TrackEvent slices/instants/counters, PerfSample + InternedData callstacks).
"""
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APK = ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
APKSIM = str(ROOT / "apksim")


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def ctl(port, cmd):
    with socket.create_connection(("127.0.0.1", port), timeout=10) as s:
        s.sendall((cmd + "\n").encode())
        data = b""
        while not data.endswith(b"\n"):
            chunk = s.recv(4096)
            if not chunk:
                break
            data += chunk
        return data.decode(errors="replace").strip()


def wait_ready(port, timeout=30):
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            if ctl(port, "ping") == "pong":
                return
        except OSError:
            pass
        time.sleep(0.1)
    raise RuntimeError(f"apksim on port {port} did not respond to ping")


def frames(port):
    """Frames drawn since the launch. The main thread answers it between two frames, so each one counted is complete."""
    return int(re.search(r"frames=(\d+)", ctl(port, "stats"))[1])


def draw(port, tap, timeout=30):
    """Taps, and waits until a frame is drawn. The control channel answers a tap once it is queued: on a busy computer
    the app handles it, and draws, a second or more later. The frame count is not the tracer's, so a trace that was on
    all along and holds no frame has lost it."""
    before = frames(port)
    ctl(port, tap)
    deadline = time.time() + timeout
    while frames(port) == before:
        assert time.time() < deadline, f"'{tap}' drew nothing in {timeout} s"
        time.sleep(0.02)


def timed_trace(port, record):
    """The answer of record(MS), a command that traces for that long, with a frame drawn while it did. Such a command ends
    by the clock whatever the app got to, so one that was over before the frame is run again for twice as long."""
    ms = 500
    while True:
        with ThreadPoolExecutor(1) as pool:
            recording = pool.submit(record, ms)
            while not recording.done() and ctl(port, "trace") == "trace off":
                time.sleep(0.02)
            drawn = False
            if not recording.done():
                draw(port, "tap 733 1533")
                drawn = ctl(port, "trace").startswith("tracing to ")
            answer = recording.result()
        if drawn:
            return answer
        assert ms < 16_000, f"no frame was drawn during a trace of {ms} ms: {answer.stdout[:300]!r}"
        ms *= 2
        print(f"  the trace ended before the tap's frame: again, for {ms} ms")


# --- Minimal protobuf decoder for perfetto.protos.Trace ---

def read_varint(buf, pos):
    val = 0
    shift = 0
    while True:
        b = buf[pos]
        pos += 1
        val |= (b & 0x7F) << shift
        if (b & 0x80) == 0:
            return val, pos
        shift += 7


def iter_fields(buf):
    pos = 0
    n = len(buf)
    while pos < n:
        tag, pos = read_varint(buf, pos)
        field = tag >> 3
        wt = tag & 7
        if wt == 0:
            v, pos = read_varint(buf, pos)
            yield field, wt, v
        elif wt == 1:
            v = buf[pos:pos + 8]
            pos += 8
            yield field, wt, v
        elif wt == 2:
            length, pos = read_varint(buf, pos)
            v = buf[pos:pos + length]
            pos += length
            yield field, wt, v
        elif wt == 5:
            v = buf[pos:pos + 4]
            pos += 4
            yield field, wt, v
        else:
            raise ValueError(f"unsupported wire type {wt} at pos {pos}")


def parse_perfetto_trace(data):
    stats = {
        "packets": 0,
        "process_names": set(),
        "thread_names": set(),
        "counter_tracks": set(),
        "categories": {},
        "event_names": {},
        "function_names": {},
        "frames": 0,
        "callstacks": 0,
        "slices_begin": 0,
        "slices_end": 0,
        "instants": 0,
        "counters": 0,
        "samples": 0,
        "seen_event_names": set(),
    }
    for f, wt, val in iter_fields(data):
        assert f == 1 and wt == 2, f"unexpected top-level field {f} wt {wt}"
        stats["packets"] += 1
        pkt_te = None
        for pf, pwt, pval in iter_fields(val):
            if pf == 60 and pwt == 2:  # TrackDescriptor
                td_name = None
                has_counter = False
                for tf, twt, tval in iter_fields(pval):
                    if tf == 2 and twt == 2:
                        td_name = tval.decode("utf-8")
                    elif tf == 3 and twt == 2:  # ProcessDescriptor
                        for df, dwt, dval in iter_fields(tval):
                            if df == 6 and dwt == 2:
                                stats["process_names"].add(dval.decode("utf-8"))
                    elif tf == 4 and twt == 2:  # ThreadDescriptor
                        for df, dwt, dval in iter_fields(tval):
                            if df == 5 and dwt == 2:
                                stats["thread_names"].add(dval.decode("utf-8"))
                    elif tf == 8 and twt == 2:
                        has_counter = True
                if has_counter and td_name:
                    stats["counter_tracks"].add(td_name)
            elif pf == 12 and pwt == 2:  # InternedData
                for inf, inwt, inval in iter_fields(pval):
                    if inf == 1 and inwt == 2:  # EventCategory
                        iid, name = 0, ""
                        for cf, cwt, cval in iter_fields(inval):
                            if cf == 1: iid = cval
                            elif cf == 2: name = cval.decode("utf-8")
                        stats["categories"][iid] = name
                    elif inf == 2 and inwt == 2:  # EventName
                        iid, name = 0, ""
                        for cf, cwt, cval in iter_fields(inval):
                            if cf == 1: iid = cval
                            elif cf == 2: name = cval.decode("utf-8")
                        stats["event_names"][iid] = name
                    elif inf == 5 and inwt == 2:  # function_names
                        iid, name = 0, ""
                        for cf, cwt, cval in iter_fields(inval):
                            if cf == 1: iid = cval
                            elif cf == 2: name = cval.decode("utf-8")
                        stats["function_names"][iid] = name
                    elif inf == 6 and inwt == 2:
                        stats["frames"] += 1
                    elif inf == 7 and inwt == 2:
                        stats["callstacks"] += 1
            elif pf == 11 and pwt == 2:  # TrackEvent
                pkt_te = pval
            elif pf == 66 and pwt == 2:  # PerfSample
                stats["samples"] += 1
        if pkt_te is not None:
            te_type = 0
            name_iid = 0
            for ef, ewt, eval_ in iter_fields(pkt_te):
                if ef == 9 and ewt == 0: te_type = eval_
                elif ef == 10 and ewt == 0: name_iid = eval_
            if te_type == 1: stats["slices_begin"] += 1
            elif te_type == 2: stats["slices_end"] += 1
            elif te_type == 3: stats["instants"] += 1
            elif te_type == 4: stats["counters"] += 1
            if name_iid and name_iid in stats["event_names"]:
                stats["seen_event_names"].add(stats["event_names"][name_iid])
    return stats


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, help="attach to an already-running --control port")
    ap.add_argument("--adb-port", type=int, help="adb port of the running instance")
    ap.add_argument("--traces", nargs=2, metavar=("INSTANCE_DIR", "LOCAL_DIR"),
                    help="dir where the instance writes trace files and where this script reads them")
    args = ap.parse_args()

    tmp_dir = Path(tempfile.mkdtemp(prefix="apksim-perfetto-check-"))
    try:
        if args.port:
            remote_dir, local_dir = (Path(args.traces[0]), Path(args.traces[1])) if args.traces else (tmp_dir, tmp_dir)
            check_live(args.port, args.adb_port, remote_dir, local_dir, tmp_dir)
            print("perfetto-check: ALL PASSED")
            return

        assert APK.exists(), f"missing test APK: {APK}"
        # 1. Launch with --trace FILE --trace-samples and flush on quit
        trace1 = tmp_dir / "launch.perfetto-trace"
        port1 = free_port()
        p1 = subprocess.Popen(
            [APKSIM, "--headless", "--control", str(port1),
             "--trace", str(trace1), "--trace-samples", str(APK)],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
        )
        try:
            wait_ready(port1)
            st = ctl(port1, "trace")
            assert st.startswith("tracing to "), f"expected tracing status, got: {st}"
            draw(port1, "tap 733 1533")
            draw(port1, "tap 720 1690")
            ctl(port1, "quit")
            p1.wait(timeout=15)
        finally:
            if p1.poll() is None:
                p1.kill()

        assert trace1.exists() and trace1.stat().st_size > 0, f"trace1 missing or empty: {trace1}"
        s1 = parse_perfetto_trace(trace1.read_bytes())
        print(f"[check 1] --trace --trace-samples: packets={s1['packets']} begin={s1['slices_begin']} "
              f"end={s1['slices_end']} instants={s1['instants']} counters={s1['counters']} "
              f"samples={s1['samples']} callstacks={s1['callstacks']}")
        assert "dev.apksim.composeapp" in s1["process_names"], s1["process_names"]
        assert "Host.render" in s1["seen_event_names"], s1["seen_event_names"]
        assert "HwRenderer.draw" in s1["seen_event_names"], s1["seen_event_names"]
        assert any(n.startswith("Choreographer#doFrame") or n == "traversal" for n in s1["seen_event_names"]), (
            f"missing Android Trace slices (ShadowSimTrace): {sorted(s1['seen_event_names'])[:20]}"
        )
        assert "apksim.frames" in s1["counter_tracks"], s1["counter_tracks"]
        assert s1["slices_begin"] >= 10 and s1["slices_end"] >= 10, s1
        assert s1["samples"] >= 1 and s1["callstacks"] >= 1 and s1["frames"] >= 1, s1

        # 2. Live control (trace start / stop) + adb shell perfetto & atrace
        port2 = free_port()
        adb_port = free_port()
        p2 = subprocess.Popen(
            [APKSIM, "--headless", "--control", str(port2), "--adb", str(adb_port), str(APK)],
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
        )
        try:
            wait_ready(port2)
            work_tmp = ROOT / "work/tmp"
            work_tmp.mkdir(parents=True, exist_ok=True)
            check_live(port2, adb_port, work_tmp, work_tmp, tmp_dir)
            ctl(port2, "quit")
            p2.wait(timeout=15)
        finally:
            if p2.poll() is None:
                p2.kill()

        print("perfetto-check: ALL PASSED")
    finally:
        shutil.rmtree(tmp_dir, ignore_errors=True)


def check_live(port, adb_port, remote_dir, local_dir, tmp_dir):
    assert ctl(port, "trace") == "trace off", ctl(port, "trace")
    remote_trace = remote_dir / "live.perfetto-trace"
    local_trace = local_dir / "live.perfetto-trace"
    r = ctl(port, f"trace start {remote_trace} --samples 5")
    assert r.startswith("tracing to "), r
    r_dup = ctl(port, f"trace start {remote_trace}")
    assert r_dup.startswith("error: already tracing"), r_dup
    draw(port, "tap 733 1533")
    r = ctl(port, "trace stop")
    assert r.startswith("trace saved to "), r
    assert ctl(port, "trace") == "trace off"
    s2 = parse_perfetto_trace(local_trace.read_bytes())
    print(f"[check 2] control trace start/stop: packets={s2['packets']} begin={s2['slices_begin']} samples={s2['samples']}")
    assert "Host.render" in s2["seen_event_names"], s2["seen_event_names"]
    assert any(n.startswith("Choreographer#doFrame") or n == "traversal" for n in s2["seen_event_names"]), (
        f"missing Android Trace slices in check 2: {sorted(s2['seen_event_names'])[:20]}"
    )
    local_trace.unlink(missing_ok=True)

    adb = shutil.which("adb")
    if adb and adb_port:
        serial = f"localhost:{adb_port}"
        subprocess.run([adb, "connect", serial], check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        try:
            res = timed_trace(port, lambda ms: subprocess.run(
                [adb, "-s", serial, "shell", "perfetto", "-o", "/data/misc/perfetto-traces/adb.pftrace", "-t", f"{ms}ms", "--samples"],
                check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
            ))
            assert "trace saved to" in res.stdout, res.stdout
            pulled = tmp_dir / "adb.pftrace"
            subprocess.run([adb, "-s", serial, "pull", "/data/misc/perfetto-traces/adb.pftrace", str(pulled)],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            s3 = parse_perfetto_trace(pulled.read_bytes())
            print(f"[check 3a] adb shell perfetto (file): packets={s3['packets']} begin={s3['slices_begin']} samples={s3['samples']}")
            assert s3["packets"] >= 5, s3
            assert "Host.render" in s3["seen_event_names"], s3  # the stack samples alone are more than 5 packets

            raw = timed_trace(port, lambda ms: subprocess.run(
                [adb, "-s", serial, "exec-out", "perfetto", "-c", "-", "--txt", "-o", "-"],
                input=f"duration_ms: {ms}\n".encode(),
                check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
            )).stdout
            s4 = parse_perfetto_trace(raw)
            print(f"[check 3b] adb exec-out perfetto -c - -o -: packets={s4['packets']} begin={s4['slices_begin']}")
            assert s4["packets"] >= 3, s4
            assert "Host.render" in s4["seen_event_names"], s4

            subprocess.run([adb, "-s", serial, "shell", "atrace", "--async_start", "app", "gfx"],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            draw(port, "tap 733 1533")
            subprocess.run([adb, "-s", serial, "shell", "atrace", "--async_stop", "-o", "/data/local/tmp/atrace.pftrace"],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            pulled2 = tmp_dir / "atrace.pftrace"
            subprocess.run([adb, "-s", serial, "pull", "/data/local/tmp/atrace.pftrace", str(pulled2)],
                           check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
            s5 = parse_perfetto_trace(pulled2.read_bytes())
            print(f"[check 3c] adb shell atrace: packets={s5['packets']} begin={s5['slices_begin']}")
            assert s5["packets"] >= 3, s5
            assert "Host.render" in s5["seen_event_names"], s5
        finally:
            subprocess.run([adb, "disconnect", serial], stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    else:
        print("[check 3] skipped (adb not in PATH or no --adb-port)")


if __name__ == "__main__":
    main()
