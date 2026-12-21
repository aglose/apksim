#!/usr/bin/env python3
"""Times launches: Enter to window, and Enter to first app frame.
Usage: bench.py RUNS APK [APK...] [--cold|--warm] [--mem] [--headless] [--load N[,N...]]

Cold launches start a JVM (APKSIM_STANDBY=0). Warm ones are handed to a standby (Standby.java), the normal case on a
Mac once anything has launched from this folder: each waits until the standby is ready, as it is when launches are
seconds apart. Both are measured unless --cold or --warm is given.

--mem also reports memory: each launch then runs headless with a control port and, 5 s after its first frame, reads
`stats` footprintMb (the physical footprint, as `footprint PID` shows it) before quitting; with warm launches, the
standby's footprint too.

--load N[,N...] also times launches on a busy machine: N processes each spinning on a core while the launch runs (N a
number, `cores` or `2x` for twice the cores), so the answer does not depend on what else the Mac happens to be doing.
Each round takes one quiet launch and one for each N, in turn, so a loaded figure always has a quiet one from the same
minute beside it; the standby for a loaded launch boots before the load starts, as one that waited for its launch has.
--load-qos background|utility|default starts the spinners at that QoS (default: default, what a build's compilers
and another session's JVMs run at; macOS only). --headless launches without a window."""
import os, re, socket, statistics, subprocess, sys, threading, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
argv = sys.argv[1:]
cores = os.cpu_count() or 1


def option(name):
    """--name VALUE, taken out of argv; None when absent."""
    if name not in argv:
        return None
    i = argv.index(name)
    if i + 1 >= len(argv):
        sys.exit(f"{name} needs a value")
    value = argv[i + 1]
    del argv[i:i + 2]
    return value


def load_count(word):
    n = cores if word == "cores" else 2 * cores if word == "2x" else int(word) if word.isdigit() else 0
    if n < 1:
        sys.exit(f"--load {word}: a number of busy processes, `cores` or `2x`")
    return n


loads = [load_count(w) for w in (option("--load") or "").split(",") if w]
load_qos = option("--load-qos") or "default"
if load_qos not in ("default", "utility", "background"):
    sys.exit("--load-qos background|utility|default")
plugins = [p.strip() for p in (option("--plugins") or "").split(",") if p.strip()]
plugin_args = [x for p in plugins for x in ("--plugin", p)]
args = [a for a in argv if not a.startswith("--")]
headless = "--headless" in argv
modes = [m for m in ("cold", "warm") if "--" + m in argv] or (["cold"] if plugins else ["cold", "warm"])
runs = int(args[0])
launcher = os.path.join(root, "apksim")
client = os.path.join(root, "work", "runtime", "apksim-client")
mem = "--mem" in argv


def ctl(port, cmd):
    with socket.create_connection(("127.0.0.1", port), timeout=10) as s:
        s.sendall((cmd + "\n").encode())
        return s.makefile().readline().strip()


def footprint_mb(pid):
    """A process's physical footprint (macOS `footprint`), or None."""
    out = subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint: ([\d.]+) (MB|GB|KB)", out)
    return None if not m else float(m[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m[2]]


def launch_mem(apk, env):
    """One launch, held 5 s past its first frame: (window ms, first frame ms, footprint MB)."""
    p = subprocess.Popen([launcher, "--no-network", "--headless", "--control", "auto", *plugin_args, apk], stderr=subprocess.PIPE,
                         stdout=subprocess.DEVNULL, text=True, env=env)
    marks = {}
    first_frame = threading.Event()

    def drain():
        # Read stderr for the whole launch: a pipe left full would block the app's logging, and `stats` or `quit` with it.
        for line in p.stderr:
            for key, pattern in (("port", r"control port (\d+)"), ("window", r"window-open\s+(\d+) ms"),
                                 ("frame", r"first-frame\s+(\d+) ms")):
                if key not in marks and (m := re.search(pattern, line)):
                    marks[key] = int(m[1])
            if "frame" in marks:
                first_frame.set()
        first_frame.set()  # the process ended without one

    reader = threading.Thread(target=drain, daemon=True)
    reader.start()
    fp = None
    try:
        first_frame.wait(120)
        if "port" in marks and "frame" in marks:
            time.sleep(5)
            fp = int(re.search(r"footprintMb=(-?\d+)", ctl(marks["port"], "stats"))[1])
            ctl(marks["port"], "quit")
            p.wait(10)
    except (OSError, subprocess.TimeoutExpired, TypeError):
        pass
    finally:
        if p.poll() is None:
            p.kill()
        p.wait()
        reader.join(5)
    return marks.get("window"), marks.get("frame"), fp


class Load:
    """N processes spinning, for the length of a `with`."""

    def __init__(self, n):
        self.n, self.procs = n, []

    def __enter__(self):
        cmd = [sys.executable, "-c", "while True: pass"]
        if load_qos != "default" and sys.platform == "darwin":
            cmd = ["taskpolicy", "-c", load_qos] + cmd
        self.procs = [subprocess.Popen(cmd, stdin=subprocess.DEVNULL) for _ in range(self.n)]
        if self.n:
            time.sleep(1.0)  # all of them started and spinning, the scheduler's view of them settled
        return self

    def __exit__(self, *exc):
        for p in self.procs:
            p.kill()
        for p in self.procs:
            p.wait()


def standby_ready(timeout=20):
    sock = subprocess.run([client, "sock", root, "n"], capture_output=True, text=True).stdout.strip()
    if not os.path.exists(sock):
        subprocess.run([launcher, "--spawn-standby", "n"])
    end = time.time() + timeout
    while time.time() < end and not os.path.exists(sock):
        time.sleep(0.05)
    time.sleep(0.3)
    return os.path.exists(sock)


def launch(apk, mode, load):
    """One launch under `load` spinners: (window ms, first frame ms, footprint MB, standby MB), each None if unknown."""
    env = dict(os.environ)
    standby = None
    if mode == "cold":
        env["APKSIM_STANDBY"] = "0"
    elif not standby_ready():
        print("standby did not come up", file=sys.stderr)
        return None
    if mem and mode == "warm":
        sock = subprocess.run([client, "sock", root, "n"], capture_output=True, text=True).stdout.strip()
        try:
            standby = footprint_mb(int(open(sock + ".pid").read().strip()))
        except (OSError, ValueError):
            pass
    with Load(load):
        env["APKSIM_T0"] = str(int(time.time() * 1000))
        if mem:
            w, f, fp = launch_mem(apk, env)
        else:
            cmd = [launcher, "--no-network", "--exit-after-first-frame"] + (["--headless"] if headless else []) + plugin_args + [apk]
            p = subprocess.run(cmd, capture_output=True, text=True, env=env)
            w = re.search(r"window-open\s+(\d+) ms", p.stderr)
            f = re.search(r"first-frame\s+(\d+) ms", p.stderr)
            w, f, fp = w and int(w[1]), f and int(f[1]), None
    return w, f, fp, standby


for apk in args[1:]:
    for mode in modes:
        if mode == "warm" and not os.path.exists(client):
            print(f"{apk.split('/')[-1]:32} warm: no standby client (scripts/build-native.sh)")
            continue
        conditions = [0] + loads
        window, frame, fps, standbys = ({c: [] for c in conditions} for _ in range(4))
        for _ in range(runs):
            for load in conditions:
                got = launch(apk, mode, load)
                if got is None:
                    break
                w, f, fp, standby = got
                if fp is not None: fps[load].append(fp)
                if standby is not None: standbys[load].append(standby)
                # Headless (--mem, --headless, and Linux, which has no window) has no window-open mark.
                if f is not None and (w is not None or mem or headless or sys.platform != "darwin"):
                    frame[load].append(f)
                    if w is not None: window[load].append(w)
                time.sleep(0.5)
        for load in conditions:
            name = f"{apk.split('/')[-1]:32} {mode}" + (f"  load {load:<3}" if loads else "")
            if not frame[load]:
                print(name, "FAILED"); continue
            shown = f"window median {statistics.median(window[load]):5.0f} ms   " if window[load] else ""
            line = (f"{name}  {shown}first frame median "
                    f"{statistics.median(frame[load]):5.0f} ms   min {min(frame[load])}  max {max(frame[load])}  ({len(frame[load])}/{runs} ok)")
            if load and frame[0]:
                line += f"   {statistics.median(frame[load]) / statistics.median(frame[0]):.2f}x quiet"
            if fps[load]:
                line += f"   footprint median {statistics.median(fps[load]):.0f} MB"
            if standbys[load]:
                line += f"   standby {statistics.median(standbys[load]):.0f} MB"
            print(line)
