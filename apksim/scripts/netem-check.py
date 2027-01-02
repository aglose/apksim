#!/usr/bin/env python3
"""Measures `apksim serve` video streaming (VP9 / H.264, adaptive vs pinned bitrate) over impaired links via `tc netem`.

Runs `apksim serve` in one container and the WebSocket client (reusing `scripts/serve-check.py`'s WS/Session) in a
second container on a dedicated Docker bridge network, applying `tc qdisc replace dev eth0 root netem ...` to shape
RTT, packet loss and downlink bandwidth without touching loopback traffic between `serve` and its Android instance.

Usage:
    # Build a Linux image first (`scripts/docker-build.sh apksim:mine --platform linux/arm64`); the script adds `tc` on
    # top of it as `apksim:mine-netem` once and keeps that image as a cache (`docker rmi` it when done).
    # Full Track 3B grid (RTT 20/80/150 ms x loss 0/0.5/1/2/5% x cap none/10/3 Mbps x vp9/h264 x adaptive/pinned),
    # with loss on both directions as in docs/internals/serve-and-beam.md:
    python3 scripts/netem-check.py --image apksim:mine --symmetric-loss --apk testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk

    # Focused subset or quick check:
    python3 scripts/netem-check.py --image apksim:mine --symmetric-loss --apk ... --rtts 20,80 --losses 0,1,2 --caps none,3 --codecs vp9,h264 --modes adaptive

    # Worker mode (drive an already-running server directly, no Docker/tc orchestration):
    python3 scripts/netem-check.py --worker --url http://server:8080 --token /tmp/tok --app ID --codec vp9
"""
import argparse
import importlib.util
import json
import math
import os
import secrets
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import urllib.request


def load_serve_check():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "serve-check.py")
    spec = importlib.util.spec_from_file_location("serve_check", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def percentile(xs, p):
    if not xs:
        return None
    s = sorted(xs)
    idx = (len(s) - 1) * (p / 100.0)
    lo = int(math.floor(idx))
    hi = min(len(s) - 1, lo + 1)
    frac = idx - lo
    return s[lo] + (s[hi] - s[lo]) * frac


def summarize_phase(frames, start_ms, end_ms, stats_samples, start_stats, end_stats):
    """Computes fps, latency percentiles, longest stall, bytes/s, keyframes, pace and bitrate stats for one phase."""
    dur_s = max(0.001, (end_ms - start_ms) / 1000.0)
    video = [f for f in frames if f[9] in (0, 1)]
    lats = [f[0] - f[1] for f in video]
    encs = [f[2] for f in video]
    total_bytes = sum(f[3] for f in video)
    keyframes_rx = sum(1 for f in video if f[7])

    # Longest stall while the app is drawing: inter-frame gaps plus leading/trailing gap inside the phase.
    stamps = [start_ms] + [f[0] for f in video] + [end_ms]
    gaps = [stamps[i] - stamps[i - 1] for i in range(1, len(stamps))]
    longest_stall = max(gaps) if gaps else (end_ms - start_ms)
    inter_gaps = [video[i][0] - video[i - 1][0] for i in range(1, len(video))]

    # Pace and bitrate trajectories from stats samples collected during the phase.
    paces = [s["paceMs"] for s in stats_samples if "paceMs" in s]
    bitrates = [s["bitrateKbps"] for s in stats_samples if "bitrateKbps" in s]
    pace_changes = 0
    prev_pace = start_stats.get("paceMs") if start_stats else None
    for p in paces:
        if prev_pace is not None and p != prev_pace:
            pace_changes += 1
        prev_pace = p
    end_pace = end_stats.get("paceMs") if end_stats else (paces[-1] if paces else 0)
    if prev_pace is not None and end_pace is not None and end_pace != prev_pace:
        pace_changes += 1

    stats_missing = start_stats is None or end_stats is None
    kd0 = (start_stats or {}).get("keyDrops", 0)
    kd1 = (end_stats or {}).get("keyDrops", kd0)
    if end_stats and "bitrateKbps" in end_stats:
        bitrates = bitrates + [end_stats["bitrateKbps"]]
    if end_stats and "paceMs" in end_stats:
        paces = paces + [end_stats["paceMs"]]

    def r1(v):
        return round(v, 1) if v is not None else None

    return {
        "durS": round(dur_s, 2),
        "frames": len(video),
        "fps": round(len(video) / dur_s, 1),
        "latP50Ms": r1(percentile(lats, 50)),
        "latP95Ms": r1(percentile(lats, 95)),
        "latP99Ms": r1(percentile(lats, 99)),
        "latMaxMs": r1(max(lats)) if lats else None,
        "stallMaxMs": round(longest_stall, 1),
        "interGapP95Ms": r1(percentile(inter_gaps, 95)),
        "keyframesRx": keyframes_rx,
        "keyDrops": None if stats_missing else max(0, kd1 - kd0),
        "statsMissing": stats_missing,
        "keyDropsTotal": kd1,
        "paceChanges": pace_changes,
        "paceMaxMs": max(paces) if paces else 0,
        "paceFinalMs": end_pace or 0,
        "bitrateMinKbps": min(bitrates) if bitrates else None,
        "bitrateMaxKbps": max(bitrates) if bitrates else None,
        "bitrateFinalKbps": (end_stats or {}).get("bitrateKbps"),
        "bytesPerSec": round(total_bytes / dur_s),
        "mbps": round(total_bytes * 8.0 / dur_s / 1e6, 2),
        "kbPerFrame": round(total_bytes / max(1, len(video)) / 1024.0, 1),
        "encodeP50Ms": r1(percentile(encs, 50)),
        "windowFinal": (end_stats or {}).get("window"),
        "pingRttMs": (end_stats or {}).get("pingRttMs"),
        "ackRttMs": (end_stats or {}).get("ackRttMs"),
        "busyMs": (end_stats or {}).get("busyMs"),
        "tabFrameMs": (end_stats or {}).get("tabFrameMs"),
    }


def run_worker(args):
    """Drives one session (clock sync -> continuous drag -> Shader tab) and prints a single JSON result line."""
    sc = load_serve_check()
    token = open(args.token).readline().strip() if args.token else None
    url = args.url.rstrip("/")

    t0 = time.time()
    s = sc.Session(url, token, args.app, args.device, codec=args.codec, still=False)
    if s.ws.status != 101:
        print(json.dumps({"error": f"ws status {s.ws.status}"}), flush=True)
        sys.exit(1)
    if not s.pump(args.first_frame_timeout, until=lambda: len(s.frames) > 0):
        print(json.dumps({"error": "first frame timeout"}), flush=True)
        sys.exit(1)
    first_frame_ms = (time.time() - t0) * 1000.0
    sid = next((json.loads(t[2:]).get("id") for t in s.texts if t.startswith("i ")), None)

    # Clock sync (same `t` protocol as serve.html / serve-check.py).
    for _ in range(5):
        s.ws.send(f"t {time.time() * 1000.0}")
        s.pump(0.18)
    s.pump(0.25)  # allow final `t` reply on 150+ ms links
    s.pump(0.3)

    def fetch_stats(timeout=3.0):
        s.stats = {}
        s.ws.send("stats")
        got = s.pump(timeout, until=lambda: "keyDrops" in s.stats)
        # None (not {}) when no answer came, so a missing snapshot is reported rather than read as 0 keyframe drops.
        return dict(s.stats) if got else None

    # Capture every `s ` message as a timestamped stats sample by tracking s.texts length.
    def collect_s_messages(texts_from):
        out = []
        for t in s.texts[texts_from:]:
            if t.startswith("s "):
                try:
                    out.append(json.loads(t[2:]))
                except ValueError:
                    pass
        return out

    # Tell the instance we have a 120 Hz display (as serve.html does), wait briefly.
    s.ws.send("vsync 8333 0")

    # ---- Phase 1: sustained continuous back-and-forth drag on the Home list ----
    drag_start_stats = fetch_stats()
    s.ws.send("touch down 400 1300")
    s.pump(0.05)

    n0 = len(s.frames)
    t_txt0 = len(s.texts)
    t_drag_start = time.time()
    t_drag_end = t_drag_start + args.drag_secs
    y = 1300
    step = -10  # 10 px per 8.33 ms = 1200 px/s continuous scroll
    next_move = t_drag_start
    next_stat = t_drag_start + 0.5
    while True:
        now = time.time()
        if now >= t_drag_end:
            break
        if now >= next_move:
            y += step
            if y <= 500:
                y = 500
                step = 10
            elif y >= 1300:
                y = 1300
                step = -10
            s.ws.send(f"touch move 400 {y}")
            next_move += 1.0 / 120.0
            if next_move < now - 0.05:
                next_move = now + 1.0 / 120.0
        if now >= next_stat:
            s.ws.send("stats")
            next_stat += 0.5
        wait_s = min(0.008, max(0.001, next_move - time.time()), max(0.001, t_drag_end - time.time()))
        s.pump(wait_s)

    t_drag_done = time.time()
    drag_frames = list(s.frames[n0:])
    drag_samples = collect_s_messages(t_txt0)
    s.ws.send(f"touch up 400 {y}")
    drag_end_stats = fetch_stats()

    # ---- Phase 2: Shader tab (full-screen animated noise, every frame differs) ----
    s.ws.send("touch down 720 1690")
    s.ws.send("touch up 720 1690")
    s.pump(0.8)  # let tab switch finish

    shader_start_stats = fetch_stats()
    n1 = len(s.frames)
    t_txt1 = len(s.texts)
    t_sh_start = time.time()
    t_sh_end = t_sh_start + args.shader_secs
    next_stat = t_sh_start + 0.5
    while True:
        now = time.time()
        if now >= t_sh_end:
            break
        if now >= next_stat:
            s.ws.send("stats")
            next_stat += 0.5
        s.pump(min(0.05, max(0.005, t_sh_end - time.time())))
    t_sh_done = time.time()
    shader_frames = list(s.frames[n1:])
    shader_samples = collect_s_messages(t_txt1)
    shader_end_stats = fetch_stats()

    try:
        s.ws.s.close()
    except OSError:
        pass

    res = {
        "sessionId": sid,
        "codecRequested": args.codec,
        "codec": s.codec,
        "firstFrameMs": round(first_frame_ms, 1),
        "clockSyncRttMs": round(s.best_rtt, 1) if math.isfinite(s.best_rtt) else None,
        "clockOffsetMs": round(s.offset, 1),
        "drag": summarize_phase(drag_frames, t_drag_start * 1000.0, t_drag_done * 1000.0,
                                drag_samples, drag_start_stats, drag_end_stats),
        "shader": summarize_phase(shader_frames, t_sh_start * 1000.0, t_sh_done * 1000.0,
                                  shader_samples, shader_start_stats, shader_end_stats),
    }
    print("NETEM_RESULT " + json.dumps(res), flush=True)


def run_cmd(cmd, check=True, capture=True):
    return subprocess.run(cmd, check=check, text=True,
                          stdout=subprocess.PIPE if capture else None,
                          stderr=subprocess.PIPE if capture else None)


def apply_netem(container, delay_ms, loss_pct=0.0, rate_mbps=None, limit_pkts=1000):
    """Applies tc netem on eth0 egress inside a container (or removes it when all zero/None)."""
    if delay_ms <= 0 and loss_pct <= 0 and not rate_mbps:
        run_cmd(["docker", "exec", container, "tc", "qdisc", "del", "dev", "eth0", "root"], check=False)
        return
    parts = ["tc", "qdisc", "replace", "dev", "eth0", "root", "netem", "limit", str(limit_pkts)]
    if delay_ms > 0:
        parts += ["delay", f"{delay_ms}ms"]
    if loss_pct > 0:
        parts += ["loss", f"{loss_pct}%"]
    if rate_mbps:
        parts += ["rate", f"{rate_mbps}mbit"]
    run_cmd(["docker", "exec", container] + parts)


def ensure_netem_image(base_image):
    """Returns an image that has `tc` installed (base_image itself, or a derived tag)."""
    r = run_cmd(["docker", "run", "--rm", "--entrypoint", "which", base_image, "tc"], check=False)
    if r.returncode == 0:
        return base_image
    derived = f"{base_image}-netem"
    r2 = run_cmd(["docker", "image", "inspect", derived], check=False)
    if r2.returncode == 0:
        return derived
    df = f"FROM {base_image}\nRUN apt-get update && apt-get install -y --no-install-recommends iproute2 iputils-ping && rm -rf /var/lib/apt/lists/*\n"
    subprocess.run(["docker", "build", "-t", derived, "-"], input=df, text=True, check=True)
    return derived


def wait_server_ready(srv_name, timeout=60):
    end = time.time() + timeout
    while time.time() < end:
        r = run_cmd(["docker", "exec", srv_name, "python3", "-c",
                     "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:8080/api/health', timeout=2).read().decode())"],
                    check=False)
        if r.returncode == 0 and "ok" in r.stdout:
            return True
        time.sleep(0.3)
    return False


def wait_no_sessions(srv_name, token, timeout=15):
    end = time.time() + timeout
    code = (
        "import urllib.request, json; "
        f"req = urllib.request.Request('http://127.0.0.1:8080/api/status', headers={{'Authorization': 'Bearer {token}'}}); "
        "d = json.loads(urllib.request.urlopen(req, timeout=2).read()); "
        "print(len(d.get('sessions', [])))"
    )
    while time.time() < end:
        r = run_cmd(["docker", "exec", srv_name, "python3", "-c", code], check=False)
        if r.returncode == 0 and r.stdout.strip() == "0":
            return True
        time.sleep(0.2)
    return False


def wait_standby_ready(srv_name, timeout=15):
    end = time.time() + timeout
    while time.time() < end:
        r = run_cmd(["docker", "exec", srv_name, "bash", "-c",
                     "for s in /tmp/apksim-standby-*.sock; do [ -S \"$s\" ] && echo \"$s\" && break; done"], check=False)
        if r.returncode == 0 and r.stdout.strip():
            return True
        time.sleep(0.2)
    return False


def list_apps(srv_name, token):
    code = (
        "import urllib.request, json; "
        f"req = urllib.request.Request('http://127.0.0.1:8080/api/apps', headers={{'Authorization': 'Bearer {token}'}}); "
        "print(urllib.request.urlopen(req, timeout=5).read().decode())"
    )
    r = run_cmd(["docker", "exec", srv_name, "python3", "-c", code])
    return json.loads(r.stdout)


def run_orchestrator(args):
    image = ensure_netem_image(args.image)
    apk_path = os.path.abspath(args.apk)
    apk_dir = os.path.dirname(apk_path)
    apk_name = os.path.basename(apk_path)
    scripts_dir = os.path.dirname(os.path.abspath(__file__))

    # Mountable scratch dir under $HOME (Colima shares only $HOME).
    home_tmp = os.path.join(os.path.expanduser("~"), ".cache", "apksim-netem-tmp")
    os.makedirs(home_tmp, exist_ok=True)
    run_dir = tempfile.mkdtemp(prefix="run-", dir=home_tmp)
    token = secrets.token_hex(16)
    tok_file = os.path.join(run_dir, "tok")
    with open(tok_file, "w") as f:
        f.write(token + "\n")
    cache_dir = os.path.join(run_dir, "cache")
    os.makedirs(cache_dir, exist_ok=True)

    rtts = [float(x) for x in args.rtts.split(",") if x.strip()]
    losses = [float(x) for x in args.losses.split(",") if x.strip()]
    caps = [None if x.strip().lower() == "none" else float(x) for x in args.caps.split(",") if x.strip()]
    codecs = [x.strip() for x in args.codecs.split(",") if x.strip()]
    modes = [x.strip() for x in args.modes.split(",") if x.strip()]

    tag = f"apksim-netem-{os.getpid()}"
    net_name = f"{tag}-net"
    cli_name = f"{tag}-cli"
    srv_name = None
    out_fp = open(args.out, "a") if args.out else None

    def stop_container(name):
        if name:
            run_cmd(["docker", "rm", "-f", name], check=False)

    results = []
    try:
        run_cmd(["docker", "network", "create", net_name])
        # Copy the image's pre-built framework cache into our shared cache_dir once so restarts keep warm APK cache.
        run_cmd(["docker", "run", "--rm", "-v", f"{cache_dir}:/mnt/cache", "--entrypoint", "bash", image,
                 "-c", "cp -a /opt/apksim/work/cache/. /mnt/cache/"])

        # Start client container (idle sleeper; we exec the worker per cell).
        run_cmd([
            "docker", "run", "-d", "--name", cli_name, "--network", net_name,
            "--cap-add=NET_ADMIN",
            "-v", f"{scripts_dir}:/scripts:ro",
            "-v", f"{run_dir}:/run_io:ro",
            "--entrypoint", "sleep", image, "infinity",
        ])

        for mode in modes:
            stop_container(srv_name)
            srv_name = f"{tag}-srv-{mode}"
            serve_args = [
                "serve", "--bind", "0.0.0.0", "--port", "8080",
                "--token", "/run_io/tok",
                "--apps", f"/apks/{apk_name}",
                "--warm", "off",
                "--warm-standby", "1",
            ]
            if args.in_flight is not None:  # else serve's own default
                serve_args += ["--in-flight", str(args.in_flight)]
            if mode == "pinned":
                serve_args += ["--bitrate", str(args.pinned_bitrate)]
            elif mode != "adaptive":
                raise SystemExit(f"unknown mode: {mode} (expected adaptive or pinned)")

            cmd = [
                "docker", "run", "-d", "--init", "--name", srv_name, "--network", net_name,
                "--cap-add=NET_ADMIN",
                "-v", f"{apk_dir}:/apks:ro",
                "-v", f"{run_dir}:/run_io:ro",
                "-v", f"{cache_dir}:/opt/apksim/work/cache",
            ]
            if args.cpus:
                cmd += ["--cpus", str(args.cpus)]
            if args.extra_env:
                for kv in args.extra_env:
                    cmd += ["-e", kv]
            cmd += [image] + serve_args
            run_cmd(cmd)
            if not wait_server_ready(srv_name):
                logs = run_cmd(["docker", "logs", srv_name], check=False).stdout
                raise RuntimeError(f"server failed to start:\n{logs}")

            apps = list_apps(srv_name, token)
            app_id = apps[0]["id"]
            # Wait for standby to boot, and warm APK cache once if first mode.
            wait_standby_ready(srv_name, timeout=25)
            if mode == modes[0] and not args.skip_warmup:
                apply_netem(srv_name, 0)
                apply_netem(cli_name, 0)
                print(f"[warmup] warming APK cache on {srv_name}...", file=sys.stderr, flush=True)
                run_cmd([
                    "docker", "exec", cli_name, "python3", "/scripts/netem-check.py",
                    "--worker", "--url", f"http://{srv_name}:8080", "--token", "/run_io/tok",
                    "--app", app_id, "--codec", "h264", "--drag-secs", "1.0", "--shader-secs", "0.5",
                ], check=False)
                wait_no_sessions(srv_name, token)
                wait_standby_ready(srv_name, timeout=20)

            for codec in codecs:
                for cap in caps:
                    for rtt in rtts:
                        for loss in losses:
                            half_rtt = rtt / 2.0
                            up_loss = loss if args.symmetric_loss else 0.0
                            apply_netem(srv_name, half_rtt, loss_pct=loss, rate_mbps=cap, limit_pkts=args.netem_limit)
                            apply_netem(cli_name, half_rtt, loss_pct=up_loss, rate_mbps=None, limit_pkts=args.netem_limit)

                            # Wait for standby refill before opening the cell's session (not timed as part of the link).
                            wait_standby_ready(srv_name, timeout=10)
                            t_cell = time.time()
                            r = run_cmd([
                                "docker", "exec", cli_name, "python3", "/scripts/netem-check.py",
                                "--worker",
                                "--url", f"http://{srv_name}:8080",
                                "--token", "/run_io/tok",
                                "--app", app_id,
                                "--device", args.device,
                                "--codec", codec,
                                "--drag-secs", str(args.drag_secs),
                                "--shader-secs", str(args.shader_secs),
                            ], check=False)

                            # Clear netem immediately so teardown/cleanup is fast.
                            apply_netem(srv_name, 0)
                            apply_netem(cli_name, 0)
                            wait_no_sessions(srv_name, token, timeout=15)

                            rec = {
                                "mode": mode,
                                "pinnedBitrateKbps": args.pinned_bitrate if mode == "pinned" else None,
                                "inFlight": args.in_flight,
                                "codec": codec,
                                "rttMs": rtt,
                                "lossPct": loss,
                                "symmetricLoss": args.symmetric_loss,
                                "capMbps": cap,
                                "netemLimit": args.netem_limit,
                                "wallS": round(time.time() - t_cell, 2),
                            }
                            parsed = None
                            for line in (r.stdout or "").splitlines():
                                if line.startswith("NETEM_RESULT "):
                                    parsed = json.loads(line[len("NETEM_RESULT "):])
                                    break
                            if parsed:
                                rec.update(parsed)
                            else:
                                rec["error"] = (r.stdout + "\n" + r.stderr).strip()[-400:]
                            results.append(rec)
                            if out_fp:
                                out_fp.write(json.dumps(rec) + "\n")
                                out_fp.flush()

                            d = rec.get("drag") or {}
                            sh = rec.get("shader") or {}
                            cap_s = f"{cap:g}M" if cap else "none"
                            print(
                                f"{mode:8s} {codec:4s} cap={cap_s:4s} rtt={rtt:3.0f}ms loss={loss:3.1f}% | "
                                f"drag: {d.get('fps', '-'):>5}fps p50/95/99={d.get('latP50Ms', '-')}/{d.get('latP95Ms', '-')}/{d.get('latP99Ms', '-')}ms "
                                f"stall={d.get('stallMaxMs', '-')}ms kd={d.get('keyDrops', '-')} pc={d.get('paceChanges', '-')}(max {d.get('paceMaxMs', '-')}) "
                                f"br={d.get('bitrateFinalKbps', '-')}k {d.get('mbps', '-')}Mbps | "
                                f"sh: {sh.get('fps', '-'):>4}fps p95={sh.get('latP95Ms', '-')}ms stall={sh.get('stallMaxMs', '-')}ms kd={sh.get('keyDrops', '-')} {sh.get('mbps', '-')}Mbps",
                                flush=True,
                            )
    finally:
        if out_fp:
            out_fp.close()
        stop_container(srv_name)
        stop_container(cli_name)
        run_cmd(["docker", "network", "rm", net_name], check=False)
        shutil.rmtree(run_dir, ignore_errors=True)

    return results


def main():
    ap = argparse.ArgumentParser(description="Measure apksim serve streaming over tc netem links.")
    ap.add_argument("--worker", action="store_true", help="Run as the WebSocket client worker against --url.")
    ap.add_argument("--url", help="Server URL (worker mode).")
    ap.add_argument("--token", help="Token file path (worker mode).")
    ap.add_argument("--app", help="App ID (worker mode).")
    ap.add_argument("--codec", default="vp9", help="Codec to request in worker mode (vp9 or h264).")
    ap.add_argument("--device", default="phone")
    ap.add_argument("--first-frame-timeout", type=int, default=60)
    ap.add_argument("--drag-secs", type=float, default=6.0)
    ap.add_argument("--shader-secs", type=float, default=4.0)

    # Orchestrator args
    ap.add_argument("--image", help="Linux apksim image to test (scripts/docker-build.sh TAG); needed but in --worker mode.")
    ap.add_argument("--apk", help="Path to APK under $HOME.")
    ap.add_argument("--rtts", default="20,80,150", help="Comma-separated RTTs in ms.")
    ap.add_argument("--losses", default="0,0.5,1,2,5", help="Comma-separated packet loss percentages.")
    ap.add_argument("--caps", default="none,10,3", help="Comma-separated downlink caps in Mbps (or 'none').")
    ap.add_argument("--codecs", default="vp9,h264", help="Comma-separated codecs.")
    ap.add_argument("--modes", default="adaptive,pinned", help="Comma-separated modes: adaptive, pinned.")
    ap.add_argument("--pinned-bitrate", type=int, default=4000, help="Bitrate kbps for pinned mode.")
    ap.add_argument("--in-flight", type=int, help="Server --in-flight cap (default: serve's own).")
    ap.add_argument("--symmetric-loss", action="store_true",
                    help="Apply loss%% on both server->client and client->server (default: downlink only, RTT/2 symmetric).")
    ap.add_argument("--netem-limit", type=int, default=1000, help="tc netem queue limit in packets.")
    ap.add_argument("--cpus", type=float, help="Optional --cpus cap for server container.")
    ap.add_argument("--extra-env", action="append", help="Optional -e KEY=VAL for server container.")
    ap.add_argument("--skip-warmup", action="store_true")
    ap.add_argument("--out", help="Optional path to append JSONL results.")
    a = ap.parse_args()

    if a.worker:
        run_worker(a)
    else:
        if not a.apk:
            ap.error("--apk is required in orchestrator mode")
        if not a.image:
            ap.error("--image is required in orchestrator mode")
        run_orchestrator(a)


if __name__ == "__main__":
    main()
