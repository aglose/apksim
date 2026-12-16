#!/usr/bin/env python3
"""Measures `apksim serve` warm-launch standbys (`--warm-standby 1` vs `0`) on Linux Docker (Track 3C).

Runs four measurements against a Linux apksim Docker image:
  1. Interleaved cold vs warm-standby first-frame time (N pairs, warm APK cache), plus standby refill time.
  2. Idle memory (VmRSS, RssAnon, PSS, container cgroup memory.current) and idle CPU of `serve` alone vs with a standby.
  3. Concurrent sessions (2-4 sessions in one container): staggered arrivals, simultaneous burst, and tight memory limits.
  4. First-session cold-container startup: no cache volume vs pre-warmed cache (`work/cache:ro`, `work/cache/classes:ro`,
     and `work/cache:rw`), each with `--warm-standby 0` and `1`.

Usage:
    python3 scripts/standby-linux-bench.py --image apksim:mine --apk testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk
    python3 scripts/standby-linux-bench.py --image apksim:mine-amd64 --platform linux/amd64 --apk ... --only interleaved,idle
"""
import argparse
import concurrent.futures
import importlib.util
import json
import os
import secrets
import shutil
import statistics
import subprocess
import sys
import tempfile
import time


def load_serve_check():
    path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "serve-check.py")
    spec = importlib.util.spec_from_file_location("serve_check", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def run_cmd(cmd, check=True):
    return subprocess.run(cmd, check=check, text=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE)


def docker_run_args(platform):
    return ["--platform", platform] if platform else []


def wait_health(port, timeout=60):
    import urllib.request
    end = time.time() + timeout
    while time.time() < end:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/api/health", timeout=2) as r:
                if r.status == 200 and b"ok" in r.read():
                    return True
        except Exception:
            pass
        time.sleep(0.2)
    return False


def wait_standby_sock(container, timeout=25):
    t0 = time.time()
    end = t0 + timeout
    while time.time() < end:
        r = run_cmd(["docker", "exec", container, "bash", "-c",
                     "for s in /tmp/apksim-standby-*.sock; do [ -S \"$s\" ] && echo \"$s\" && break; done"],
                    check=False)
        if r.returncode == 0 and r.stdout.strip():
            return round((time.time() - t0) * 1000.0, 1)
        time.sleep(0.1)
    return None


def wait_no_sessions(port, token, timeout=15):
    sc = load_serve_check()
    end = time.time() + timeout
    while time.time() < end:
        st, body = sc.http(f"http://127.0.0.1:{port}", "/api/status", token)
        if st == 200 and len(json.loads(body).get("sessions", [])) == 0:
            return True
        time.sleep(0.15)
    return False


def first_app_id(port, token):
    sc = load_serve_check()
    st, body = sc.http(f"http://127.0.0.1:{port}", "/api/apps", token)
    if st != 200:
        raise RuntimeError(f"/api/apps failed: {st} {body}")
    return json.loads(body)[0]["id"]


def open_session_first_frame(port, token, app_id, codec="vp9", timeout=120, keep_open_s=0.0):
    """Opens a WS session, waits for first frame, returns (session, metrics_dict)."""
    sc = load_serve_check()
    url = f"http://127.0.0.1:{port}"
    t0 = time.time()
    s = sc.Session(url, token, app_id, "phone", codec=codec, still=False)
    if s.ws.status != 101:
        return s, {"error": f"ws {s.ws.status}"}
    got = s.pump(timeout, until=lambda: len(s.frames) > 0)
    client_ms = (time.time() - t0) * 1000.0
    if not got:
        err = next((t for t in s.texts if t.startswith(("x ", "e "))), "timeout")
        try:
            s.ws.s.close()
        except OSError:
            pass
        return None, {"error": err, "clientFirstFrameMs": round(client_ms, 1)}
    srv_ms = None
    for t in s.texts:
        if t.startswith("p first frame after ") and t.endswith(" ms"):
            try:
                srv_ms = int(t.split()[4])
            except ValueError:
                pass
    if keep_open_s > 0:
        s.pump(keep_open_s)
    return s, {
        "clientFirstFrameMs": round(client_ms, 1),
        "serverFirstFrameMs": srv_ms,
        "codec": s.codec,
    }


def close_session(s):
    if s is not None:
        try:
            s.ws.s.close()
        except OSError:
            pass


def container_mem_mb(container):
    """Reads Linux cgroup v2 (or v1) memory.current and memory.peak in MiB."""
    code = r"""
import os, json
def rd(p):
    try:
        return int(open(p).read().strip())
    except Exception:
        return None
cur = rd('/sys/fs/cgroup/memory.current') or rd('/sys/fs/cgroup/memory/memory.usage_in_bytes')
peak = rd('/sys/fs/cgroup/memory.peak') or rd('/sys/fs/cgroup/memory/memory.max_usage_in_bytes')
stat = {}
try:
    for line in open('/sys/fs/cgroup/memory.stat'):
        k, v = line.split()[:2]
        if k in ('anon', 'file', 'inactive_file', 'active_file', 'kernel'):
            stat[k] = round(int(v) / (1024 * 1024), 1)
except Exception:
    pass
print(json.dumps({
    'currentMb': round(cur / (1024 * 1024), 1) if cur else None,
    'peakMb': round(peak / (1024 * 1024), 1) if peak else None,
    'statMb': stat,
}))
"""
    r = run_cmd(["docker", "exec", container, "python3", "-c", code], check=False)
    return json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else {}


def proc_snapshot(container):
    """Inspects every java process inside the container: pid, role, VmRSS, RssAnon, Pss, cpu_ticks."""
    code = r"""
import glob, os, json
clk = os.sysconf('SC_CLK_TCK')
waiting_standbys = set()
for pf in glob.glob('/tmp/apksim-standby-*.pid'):
    try:
        waiting_standbys.add(int(open(pf).read().strip()))
    except Exception:
        pass
out = []
for pid in sorted(os.listdir('/proc')):
    if not pid.isdigit():
        continue
    try:
        cmd = open(f'/proc/{pid}/cmdline', 'rb').read().replace(b'\x00', b' ').decode('utf-8', 'replace').strip()
    except Exception:
        continue
    ipid = int(pid)
    if 'java' not in cmd or ipid == os.getpid():  # this probe's own command line names java and Serve
        continue
    role = 'serve' if 'dev.apksim.serve.Serve' in cmd else ('standby' if ipid in waiting_standbys else 'instance')
    status = {}
    try:
        for line in open(f'/proc/{pid}/status'):
            if line.startswith(('VmRSS:', 'RssAnon:', 'RssFile:', 'RssShmem:')):
                k, v = line.split()[:2]
                status[k[:-1]] = round(int(v) / 1024.0, 1)
    except Exception:
        pass
    smaps = {}
    try:
        for line in open(f'/proc/{pid}/smaps_rollup'):
            if line.startswith(('Pss:', 'Pss_Anon:', 'Private_Dirty:', 'Rss:')):
                k, v = line.split()[:2]
                smaps[k[:-1]] = round(int(v) / 1024.0, 1)
    except Exception:
        pass
    cpu_s = None
    try:
        st = open(f'/proc/{pid}/stat').read()
        rest = st[st.rfind(')') + 2:].split()
        cpu_s = round((int(rest[11]) + int(rest[12])) / clk, 3)
    except Exception:
        pass
    out.append({'pid': int(pid), 'role': role, 'statusMb': status, 'smapsMb': smaps, 'cpuS': cpu_s})
print(json.dumps(out))
"""
    r = run_cmd(["docker", "exec", container, "python3", "-c", code], check=False)
    return json.loads(r.stdout) if r.returncode == 0 and r.stdout.strip() else []


def summary_stats(xs):
    xs = [x for x in xs if x is not None]
    if not xs:
        return {}
    s = sorted(xs)
    return {
        "n": len(s),
        "median": round(statistics.median(s), 1),
        "min": round(s[0], 1),
        "max": round(s[-1], 1),
        "mean": round(statistics.mean(s), 1),
        "values": [round(x, 1) for x in xs],
    }


def start_serve(name, image, platform, port, apk_dir, apk_name, run_dir, warm_standby,
                cache_mount=None, memory=None, max_sessions=4, warm_mode="off", extra_mounts=None):
    cmd = [
        "docker", "run", "-d", "--init", "--name", name,
        *docker_run_args(platform),
        "-p", f"127.0.0.1:{port}:8080",
        "-v", f"{apk_dir}:/apks:ro",
        "-v", f"{run_dir}:/run_io:ro",
    ]
    if cache_mount:
        cmd += ["-v", cache_mount]
    if extra_mounts:
        for m in extra_mounts:
            cmd += ["-v", m]
    if memory:
        cmd += ["--memory", memory, "--memory-swap", memory]
    cmd += [
        image, "serve", "--bind", "0.0.0.0", "--port", "8080",
        "--token", "/run_io/tok",
        "--apps", f"/apks/{apk_name}",
        "--max", str(max_sessions),
        "--warm", warm_mode,
        "--warm-standby", str(warm_standby),
    ]
    run_cmd(cmd)
    if not wait_health(port):
        logs = run_cmd(["docker", "logs", name], check=False).stdout
        raise RuntimeError(f"serve {name} failed to start:\n{logs}")


def stop_container(name):
    run_cmd(["docker", "rm", "-f", name], check=False)


def prepare_warm_cache(image, platform, apk_dir, apk_name, cache_dir):
    """Populates cache_dir with the image's framework cache + one warm-up launch of the APK."""
    run_cmd([
        "docker", "run", "--rm", *docker_run_args(platform),
        "-v", f"{cache_dir}:/mnt/cache", "--entrypoint", "bash", image,
        "-c", "cp -a /opt/apksim/work/cache/. /mnt/cache/",
    ])
    run_cmd([
        "docker", "run", "--rm", *docker_run_args(platform),
        "-v", f"{apk_dir}:/apks:ro",
        "-v", f"{cache_dir}:/opt/apksim/work/cache",
        image, "--headless", "--exit-after-first-frame", f"/apks/{apk_name}",
    ])


def bench_interleaved(args, token, run_dir, apk_dir, apk_name, warm_cache):
    """Interleaved cold (--warm-standby 0) vs warm (--warm-standby 1) over N pairs, warm APK cache."""
    print(f"\n=== 1. Interleaved cold vs warm standby ({args.runs} pairs, {args.platform or 'native'}) ===", flush=True)
    tag = f"apksim-3c-{os.getpid()}"
    c_name, w_name = f"{tag}-cold", f"{tag}-warm"
    c_port, w_port = args.port, args.port + 1
    c_cache = os.path.join(run_dir, "cache-cold")
    w_cache = os.path.join(run_dir, "cache-warm")
    shutil.copytree(warm_cache, c_cache)
    shutil.copytree(warm_cache, w_cache)
    cold_client, cold_srv, warm_client, warm_srv, refill_ms = [], [], [], [], []
    failed_runs = []  # (kind, run, error): kept out of the medians, printed and saved
    try:
        start_serve(c_name, args.image, args.platform, c_port, apk_dir, apk_name, run_dir,
                    warm_standby=0, cache_mount=f"{c_cache}:/opt/apksim/work/cache")
        start_serve(w_name, args.image, args.platform, w_port, apk_dir, apk_name, run_dir,
                    warm_standby=1, cache_mount=f"{w_cache}:/opt/apksim/work/cache")
        c_app = first_app_id(c_port, token)
        w_app = first_app_id(w_port, token)
        init_boot = wait_standby_sock(w_name, timeout=45)
        print(f"  initial standby boot: {init_boot} ms", flush=True)

        # Unmeasured prime pair so JIT/page cache in serve itself is warm for both.
        s, _ = open_session_first_frame(c_port, token, c_app)
        close_session(s)
        wait_no_sessions(c_port, token)
        s, _ = open_session_first_frame(w_port, token, w_app)
        close_session(s)
        wait_no_sessions(w_port, token)
        wait_standby_sock(w_name, timeout=45)

        for i in range(args.runs):
            order = ("cold", "warm") if i % 2 == 0 else ("warm", "cold")
            for kind in order:
                if kind == "cold":
                    s, m = open_session_first_frame(c_port, token, c_app)
                    close_session(s)
                    wait_no_sessions(c_port, token)
                    if "error" in m:
                        failed_runs.append(("cold", i + 1, m["error"]))
                    else:
                        cold_client.append(m.get("clientFirstFrameMs"))
                        cold_srv.append(m.get("serverFirstFrameMs"))
                    print(f"  run {i+1} cold: client={m.get('clientFirstFrameMs')}ms srv={m.get('serverFirstFrameMs')}ms", flush=True)
                else:
                    wait_standby_sock(w_name, timeout=45)
                    t_open = time.time()
                    s, m = open_session_first_frame(w_port, token, w_app)
                    t_ff = time.time()
                    close_session(s)
                    wait_no_sessions(w_port, token)
                    # Measure standby refill from first frame until next socket is ready.
                    rf = wait_standby_sock(w_name, timeout=45)
                    rf_from_ff = round((time.time() - t_ff) * 1000.0, 1) if rf is not None else None
                    if "error" in m:
                        failed_runs.append(("warm", i + 1, m["error"]))
                    else:
                        warm_client.append(m.get("clientFirstFrameMs"))
                        warm_srv.append(m.get("serverFirstFrameMs"))
                    if rf_from_ff is not None:
                        refill_ms.append(rf_from_ff)
                    print(f"  run {i+1} warm: client={m.get('clientFirstFrameMs')}ms srv={m.get('serverFirstFrameMs')}ms refill={rf_from_ff}ms", flush=True)
    finally:
        stop_container(c_name)
        stop_container(w_name)
    res = {
        # From serve answering its health check, not from the container start: the standby is already booting by then.
        "standbyReadyAfterHealthMs": init_boot,
        "failedRuns": failed_runs,
        "coldClientMs": summary_stats(cold_client),
        "coldServerMs": summary_stats(cold_srv),
        "warmClientMs": summary_stats(warm_client),
        "warmServerMs": summary_stats(warm_srv),
        "standbyRefillFromFirstFrameMs": summary_stats(refill_ms),
    }
    for kind, run, err in failed_runs:
        print(f"  FAILED {kind} run {run}: {err}", flush=True)
    print("  SUMMARY:", json.dumps({k: {kk: vv for kk, vv in v.items() if kk != "values"} if isinstance(v, dict) else v for k, v in res.items()}), flush=True)
    return res


def bench_idle(args, token, run_dir, apk_dir, apk_name):
    """Measures idle RSS/PSS/cgroup memory and 30 s idle CPU of serve alone vs serve + standby."""
    print(f"\n=== 2. Idle memory & CPU ({args.platform or 'native'}) ===", flush=True)
    tag = f"apksim-3c-idle-{os.getpid()}"
    c_name, w_name = f"{tag}-nostandby", f"{tag}-standby"
    c_port, w_port = args.port, args.port + 1
    try:
        start_serve(c_name, args.image, args.platform, c_port, apk_dir, apk_name, run_dir, warm_standby=0)
        start_serve(w_name, args.image, args.platform, w_port, apk_dir, apk_name, run_dir, warm_standby=1)
        boot_ms = wait_standby_sock(w_name, timeout=45)
        # Wait 8 s past standby-ready so Standby.java's 5.5 s postMallocTrimmed fires.
        time.sleep(8.0)
        c_mem = container_mem_mb(c_name)
        c_procs = proc_snapshot(c_name)
        w_mem0 = container_mem_mb(w_name)
        w_procs0 = proc_snapshot(w_name)
        t0 = time.time()
        time.sleep(args.idle_secs)
        dt = time.time() - t0
        w_mem1 = container_mem_mb(w_name)
        w_procs1 = proc_snapshot(w_name)
    finally:
        stop_container(c_name)
        stop_container(w_name)

    sb0 = next((p for p in w_procs0 if p["role"] == "standby"), None)
    sb1 = next((p for p in w_procs1 if p["role"] == "standby"), None)
    idle_cpu_pct = None
    if sb0 and sb1 and sb0["cpuS"] is not None and sb1["cpuS"] is not None:
        idle_cpu_pct = round((sb1["cpuS"] - sb0["cpuS"]) / dt * 100.0, 3)

    res = {
        "standbyBootWallMs": boot_ms,
        "serveOnlyCgroup": c_mem,
        "serveOnlyProcs": c_procs,
        "servePlusStandbyCgroupBefore": w_mem0,
        "servePlusStandbyCgroupAfter": w_mem1,
        "standbyProcAfterTrim": sb1,
        "standbyIdleWindowS": round(dt, 1),
        "standbyIdleCpuPct": idle_cpu_pct,
        "standbyBootCpuS": sb0["cpuS"] if sb0 else None,
        "deltaCgroupMb": round((w_mem1.get("currentMb") or 0) - (c_mem.get("currentMb") or 0), 1),
    }
    print("  IDLE:", json.dumps(res), flush=True)
    return res


def bench_concurrent(args, token, run_dir, apk_dir, apk_name, warm_cache):
    """2-4 concurrent sessions in one container: staggered, simultaneous burst, and tight memory limit."""
    print(f"\n=== 3. Concurrent sessions (2-4 in one container, {args.platform or 'native'}) ===", flush=True)
    out = {}

    for scenario in ("staggered", "burst"):
        out[scenario] = {}
        for ws in (0, 1):
            label = "warm" if ws else "cold"
            name = f"apksim-3c-conc-{scenario}-{label}-{os.getpid()}"
            cache = os.path.join(run_dir, f"cache-{scenario}-{label}")
            shutil.copytree(warm_cache, cache)
            sessions = []
            try:
                start_serve(name, args.image, args.platform, args.port, apk_dir, apk_name, run_dir,
                            warm_standby=ws, cache_mount=f"{cache}:/opt/apksim/work/cache", max_sessions=4)
                app_id = first_app_id(args.port, token)
                if ws:
                    wait_standby_sock(name, timeout=45)
                if scenario == "staggered":
                    per_sess = []
                    for i in range(4):
                        if ws and i > 0:
                            wait_standby_sock(name, timeout=15)
                        s, m = open_session_first_frame(args.port, token, app_id)
                        sessions.append(s)
                        time.sleep(3.5)  # allow refill (if warm) & steady memory
                        mem = container_mem_mb(name)
                        procs = proc_snapshot(name)
                        standby_alive = any(p["role"] == "standby" for p in procs)
                        m["liveSessions"] = i + 1
                        m["cgroupMb"] = mem.get("currentMb")
                        m["peakMb"] = mem.get("peakMb")
                        m["standbyAlive"] = standby_alive
                        per_sess.append(m)
                        print(f"  staggered {label} S{i+1}: ff={m.get('clientFirstFrameMs')}ms cgroup={mem.get('currentMb')}MB peak={mem.get('peakMb')}MB standby={standby_alive}", flush=True)
                    out[scenario][label] = per_sess
                else:
                    # Simultaneous burst of 4 sessions
                    t_burst = time.time()
                    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
                        futs = [ex.submit(open_session_first_frame, args.port, token, app_id, "vp9", 120, 2.0) for _ in range(4)]
                        res_list = [f.result() for f in futs]
                    sessions = [s for s, _ in res_list]
                    metrics = [m for _, m in res_list]
                    time.sleep(2.5)
                    mem = container_mem_mb(name)
                    procs = proc_snapshot(name)
                    ffs = sorted(m.get("clientFirstFrameMs") for m in metrics
                                 if "error" not in m and m.get("clientFirstFrameMs") is not None)
                    out[scenario][label] = {
                        "sessions": metrics,
                        "firstFramesSortedMs": ffs,
                        "burstTotalMs": round((time.time() - t_burst) * 1000.0, 1),
                        "cgroup": mem,
                        "standbyAliveAfter4": any(p["role"] == "standby" for p in procs),
                        "javaProcsCount": len(procs),
                    }
                    print(f"  burst {label}: ffs={ffs} cgroup={mem.get('currentMb')}MB peak={mem.get('peakMb')}MB standby={out[scenario][label]['standbyAliveAfter4']}", flush=True)
            finally:
                for s in sessions:
                    close_session(s)
                stop_container(name)

    # Tight memory container check: --memory 1g and 1536m with --warm-standby 1, opening up to 4 staggered sessions.
    out["tightMemory"] = {}
    for mem_lim in ("1g", "1536m"):
        name = f"apksim-3c-tight-{mem_lim}-{os.getpid()}"
        cache = os.path.join(run_dir, f"cache-tight-{mem_lim}")
        shutil.copytree(warm_cache, cache)
        sessions = []
        steps = []
        try:
            start_serve(name, args.image, args.platform, args.port, apk_dir, apk_name, run_dir,
                        warm_standby=1, cache_mount=f"{cache}:/opt/apksim/work/cache",
                        memory=mem_lim, max_sessions=4)
            app_id = first_app_id(args.port, token)
            wait_standby_sock(name, timeout=30)
            for i in range(4):
                s, m = open_session_first_frame(args.port, token, app_id, timeout=60)
                if s:
                    sessions.append(s)
                time.sleep(3.0)
                mem = container_mem_mb(name)
                procs = proc_snapshot(name)
                steps.append({
                    "session": i + 1,
                    "firstFrameMs": m.get("clientFirstFrameMs"),
                    "error": m.get("error"),
                    "cgroupMb": mem.get("currentMb"),
                    "peakMb": mem.get("peakMb"),
                    "standbyAlive": any(p["role"] == "standby" for p in procs),
                    "instancesAlive": sum(1 for p in procs if p["role"] == "instance"),
                })
                print(f"  tight {mem_lim} S{i+1}: ff={m.get('clientFirstFrameMs')} err={m.get('error')} cgroup={mem.get('currentMb')}MB standby={steps[-1]['standbyAlive']} inst={steps[-1]['instancesAlive']}", flush=True)
        except Exception as e:
            steps.append({"fatal": str(e)})
        finally:
            for s in sessions:
                close_session(s)
            stop_container(name)
        out["tightMemory"][mem_lim] = steps
    return out


def bench_cache_volume(args, token, run_dir, apk_dir, apk_name, warm_cache):
    """First-session time in a fresh container: no cache vs pre-warmed cache (ro, classes:ro, rw), cold vs warm."""
    print(f"\n=== 4. First-session cache volume comparison ({args.platform or 'native'}) ===", flush=True)
    # Prepare a clean read-only copy of warm_cache and its classes subdir.
    ro_cache = os.path.join(run_dir, "cache-ro")
    shutil.copytree(warm_cache, ro_cache)
    classes_ro = os.path.join(ro_cache, "classes")

    cases = [
        ("cold-cache", None, None),
        ("prewarmed-cache-ro", f"{ro_cache}:/opt/apksim/work/cache:ro", None),
        ("prewarmed-classes-ro", None, [f"{classes_ro}:/opt/apksim/work/cache/classes:ro"]),
        ("prewarmed-cache-rw", "COPY_RW", None),
    ]
    out = {}
    for label, cache_mount, extra_mounts in cases:
        out[label] = {}
        for ws in (0, 1):
            wlabel = "warm" if ws else "cold"
            client_vals, srv_vals, errs = [], [], []
            n_runs = 3 if label != "prewarmed-cache-ro" else 1
            for r in range(n_runs):
                name = f"apksim-3c-vol-{label}-{wlabel}-{r}-{os.getpid()}"
                cm = cache_mount
                tmp_rw = None
                if cm == "COPY_RW":
                    tmp_rw = os.path.join(run_dir, f"cache-rw-{wlabel}-{r}")
                    shutil.copytree(warm_cache, tmp_rw)
                    cm = f"{tmp_rw}:/opt/apksim/work/cache"
                try:
                    start_serve(name, args.image, args.platform, args.port, apk_dir, apk_name, run_dir,
                                warm_standby=ws, cache_mount=cm, extra_mounts=extra_mounts)
                    app_id = first_app_id(args.port, token)
                    if ws:
                        wait_standby_sock(name, timeout=45)
                    s, m = open_session_first_frame(args.port, token, app_id, timeout=120)
                    close_session(s)
                    if "error" in m:
                        logs = run_cmd(["docker", "logs", name], check=False).stderr[-400:]
                        errs.append({"error": m["error"], "logs": logs})
                    else:
                        client_vals.append(m["clientFirstFrameMs"])
                        srv_vals.append(m["serverFirstFrameMs"])
                    print(f"  {label:20s} {wlabel:4s} r{r+1}: client={m.get('clientFirstFrameMs')}ms srv={m.get('serverFirstFrameMs')}ms err={m.get('error')}", flush=True)
                finally:
                    stop_container(name)
                    if tmp_rw:
                        shutil.rmtree(tmp_rw, ignore_errors=True)
            out[label][wlabel] = {
                "clientMs": summary_stats(client_vals),
                "serverMs": summary_stats(srv_vals),
                "errors": errs,
            }
    return out


def main():
    ap = argparse.ArgumentParser(description="Benchmark apksim serve warm standbys on Linux Docker (Track 3C).")
    ap.add_argument("--image", required=True, help="Linux apksim image (scripts/docker-build.sh TAG --platform ...)")
    ap.add_argument("--platform", help="Optional docker --platform (e.g. linux/arm64, linux/amd64).")
    ap.add_argument("--apk", required=True)
    ap.add_argument("--port", type=int, default=18080)
    ap.add_argument("--runs", type=int, default=7, help="Interleaved pairs for cold vs warm.")
    ap.add_argument("--idle-secs", type=int, default=30, help="Idle window for standby CPU measurement.")
    ap.add_argument("--only", help="Comma-separated subset of: interleaved,idle,concurrent,cache")
    ap.add_argument("--out", help="Write JSON results to this file.")
    a = ap.parse_args()

    only = set(a.only.split(",")) if a.only else {"interleaved", "idle", "concurrent", "cache"}
    apk_path = os.path.abspath(a.apk)
    apk_dir, apk_name = os.path.dirname(apk_path), os.path.basename(apk_path)

    home_tmp = os.path.join(os.path.expanduser("~"), ".cache", "apksim-3c-tmp")
    os.makedirs(home_tmp, exist_ok=True)
    run_dir = tempfile.mkdtemp(prefix="run-", dir=home_tmp)
    token = secrets.token_hex(16)
    with open(os.path.join(run_dir, "tok"), "w") as f:
        f.write(token + "\n")

    results = {"image": a.image, "platform": a.platform or "native", "apk": apk_name}
    try:
        warm_cache = os.path.join(run_dir, "warm-cache")
        os.makedirs(warm_cache, exist_ok=True)
        if only & {"interleaved", "concurrent", "cache"}:
            print("Preparing warm APK cache...", flush=True)
            prepare_warm_cache(a.image, a.platform, apk_dir, apk_name, warm_cache)

        if "interleaved" in only:
            results["interleaved"] = bench_interleaved(a, token, run_dir, apk_dir, apk_name, warm_cache)
        if "idle" in only:
            results["idle"] = bench_idle(a, token, run_dir, apk_dir, apk_name)
        if "concurrent" in only:
            results["concurrent"] = bench_concurrent(a, token, run_dir, apk_dir, apk_name, warm_cache)
        if "cache" in only:
            results["cache"] = bench_cache_volume(a, token, run_dir, apk_dir, apk_name, warm_cache)
    finally:
        shutil.rmtree(run_dir, ignore_errors=True)

    if a.out:
        with open(a.out, "w") as f:
            json.dump(results, f, indent=2)
        print(f"\nWrote {a.out}", flush=True)


if __name__ == "__main__":
    main()
