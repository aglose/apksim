#!/usr/bin/env python3
"""Times one APK on apksim and on the Android CLI's `apksim` command, interleaved. Usage:
compare.py RUNS APK [APK...] [--cold] [--hold SEC] [--no-android-cli]

For each APK and each run, both tools launch it headless and the script measures from its own clock:
  first frame  wall time from starting the launcher process to the tool's own "first frame" log line
               (apksim: `first-frame`; the Android CLI's engine: `DROIDSIM-GPU first frame`), so both include
               the launcher's start-up and neither is read off the tool's own stopwatch;
  footprint    the physical footprint (macOS `footprint`) --hold seconds (default 10) after the first frame:
               apksim's `stats` footprintMb, the engine's process for the other. For apksim the standby that waits
               beside an instance is reported too (what a user pays is both).
One unmeasured launch per tool and APK comes first (class cache, install), and the order within a run alternates, so
a drifting machine does not favour either tool. apksim runs warm (handed to a standby, as launches are in use) unless
--cold. The numbers are for one machine at one moment: read them with the machine's load beside them (printed).

The Android CLI is Google's, installed and licensed by the user: ANDROID_CLI_APKSIM=1 android apksim ... runs the
user's own copy. Its flags and its log lines were taken from its own `help` output and log of the build that
`android apksim -- version` reported as droidsim 0.1.0 (pack 1.1.17205650); another build may change them, and the
leg then fails or is skipped. The pid it reports in its `DROIDSIM-RUN bound` line is the same as the pid column of
its log lines (the engine's), and `DROIDSIM-GPU first frame` follows the window's first relayout, after the app has
drawn. apksim runs with --no-network and a control port, as bench.py does; the other tool gets neither. When `android` is missing, is not
the build that has the `apksim` command, or wants input (a download to accept), that leg is skipped and apksim
alone is measured. Not run in CI. The README's comparison table comes from this script: rerun it on a quiet machine
(load well under the core count) before changing those numbers."""
import os, re, shutil, socket, statistics, subprocess, sys, threading, time
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
launcher = os.path.join(root, "apksim")
client = os.path.join(root, "work", "runtime", "apksim-client")
INSTANCE = "apksim-compare"  # the Android CLI's data sandbox for these runs (reset at the end)


def usage():
    sys.exit(__doc__.split("\n\n")[0])


argv = sys.argv[1:]
hold, cold, want_android = 10.0, False, True
args = []
i = 0
while i < len(argv):
    a = argv[i]
    if a == "--cold":
        cold = True
    elif a == "--no-android-cli":
        want_android = False
    elif a == "--hold" and i + 1 < len(argv):
        i += 1
        try:
            hold = float(argv[i])
        except ValueError:
            usage()
        if hold < 3:
            sys.exit("--hold: at least 3 s (apksim boots its next standby after a launch, which would overlap the next run)")
    elif a.startswith("--"):
        usage()
    else:
        args.append(a)
    i += 1
if len(args) < 2 or not args[0].isdigit() or int(args[0]) < 1:
    usage()
runs = int(args[0])
apks = args[1:]
for apk in apks:
    if not os.path.isfile(apk):
        sys.exit(f"{apk}: no such file")


def footprint_mb(pid):
    """A process's physical footprint (macOS `footprint`), or None."""
    out = subprocess.run(["footprint", str(pid)], capture_output=True, text=True).stdout
    m = re.search(r"Footprint: ([\d.]+) (MB|GB|KB)", out)
    return None if not m else float(m[1]) * {"KB": 1 / 1024, "MB": 1, "GB": 1024}[m[2]]


def ctl(port, cmd):
    with socket.create_connection(("127.0.0.1", port), timeout=10) as s:
        s.sendall((cmd + "\n").encode())
        return s.makefile().readline().strip()


def android_cli():
    """The `android` executable if it has the `apksim` command and runs without asking anything, else None."""
    exe = shutil.which("android")
    if not exe:
        return None
    env = dict(os.environ, ANDROID_CLI_APKSIM="1")
    try:
        p = subprocess.run([exe, "apksim", "--", "version"], capture_output=True, text=True, env=env,
                           stdin=subprocess.DEVNULL, timeout=60)
    except (OSError, subprocess.TimeoutExpired):
        return None
    return exe if p.returncode == 0 and p.stdout.lstrip().lower().startswith("droidsim") else None


def standby_ready(timeout=20):
    sock = subprocess.run([client, "sock", root, "n"], capture_output=True, text=True).stdout.strip()
    if not os.path.exists(sock):
        subprocess.run([launcher, "--spawn-standby", "n"])
    end = time.time() + timeout
    while time.time() < end and not os.path.exists(sock):
        time.sleep(0.05)
    time.sleep(0.3)
    return os.path.exists(sock)


def standby_footprint():
    try:
        sock = subprocess.run([client, "sock", root, "n"], capture_output=True, text=True).stdout.strip()
        return footprint_mb(int(open(sock + ".pid").read().strip()))
    except (OSError, ValueError):
        return None


def run(cmd, env, frame_re, pid_re, port_re, measure, quit):
    """One launch. Returns (first frame ms by this script's clock, footprint MB, standby MB) (None where unknown)."""
    t0 = time.monotonic()
    p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL, text=True,
                         env=env)
    seen = {}
    frame = threading.Event()

    def drain():
        # Read the output to the end: a pipe left full would block the tool's logging.
        for line in p.stdout:
            if "frame" not in seen and frame_re.search(line):
                seen["frame"] = (time.monotonic() - t0) * 1000
                frame.set()
            for key, rx in (("pid", pid_re), ("port", port_re)):
                if key not in seen and (m := rx.search(line)):
                    seen[key] = int(m[1])
        frame.set()  # the process ended without a frame

    reader = threading.Thread(target=drain, daemon=True)
    reader.start()
    fp = sb = None
    try:
        frame.wait(120)
        if "frame" in seen:
            time.sleep(hold)
            fp, sb = measure(seen)
    except (OSError, KeyError, TypeError, ValueError, AttributeError, subprocess.SubprocessError):
        pass
    finally:
        try:
            quit(seen)
            p.wait(15)
        except (OSError, subprocess.SubprocessError):
            pass
        if p.poll() is None:
            p.kill()
        p.wait()
        reader.join(5)
    return seen.get("frame"), fp, sb


def apksim_run(apk):
    env = dict(os.environ)
    if cold:
        env["APKSIM_STANDBY"] = "0"
    elif not standby_ready():
        print("apksim: the standby did not come up", file=sys.stderr)

    def measure(seen):
        stats = ctl(seen["port"], "stats")
        return int(re.search(r"footprintMb=(-?\d+)", stats)[1]), (None if cold else standby_footprint())

    return run([launcher, "--no-network", "--headless", "--control", "auto", apk], env,
               re.compile(r"first-frame\s+\d+ ms"), re.compile(r"(?!)"), re.compile(r"control port (\d+)"), measure,
               lambda seen: ctl(seen["port"], "quit") if "port" in seen else None)


def android_run(exe, apk):
    env = dict(os.environ, ANDROID_CLI_APKSIM="1")

    def measure(seen):
        return footprint_mb(seen["pid"]), None

    def quit(seen):
        subprocess.run([exe, "apksim", "--", "ctl", INSTANCE, "quit"], env=env, capture_output=True,
                       stdin=subprocess.DEVNULL, timeout=15)

    return run([exe, "apksim", "--", apk, "--headless", "--instance", INSTANCE], env,
               re.compile(r"DROIDSIM-GPU first frame"), re.compile(r"DROIDSIM-RUN bound .*\bpid=(\d+)"),
               re.compile(r"(?!)"), measure, quit)


def line(name, apk, rows):
    ok = [r for r in rows if r[0] is not None]
    if not ok:
        return f"{os.path.basename(apk):28} {name:12} FAILED (0/{len(rows)})"
    frames = [r[0] for r in ok]
    fps = [r[1] for r in ok if r[1] is not None]
    sbs = [r[2] for r in ok if r[2] is not None]
    s = (f"{os.path.basename(apk):28} {name:12} first frame median {statistics.median(frames):6.0f} ms   "
         f"min {min(frames):.0f}  max {max(frames):.0f}")
    if fps:
        s += f"   footprint at +{hold:g} s median {statistics.median(fps):.0f} MB"
    if sbs:
        s += f"   + standby {statistics.median(sbs):.0f} MB"
    return s + f"   ({len(ok)}/{len(rows)} ok)"


exe = android_cli() if want_android else None
if want_android and not exe:
    print("Android CLI with the `apksim` command not available (or it asks for input): measuring apksim only.")
cores = os.cpu_count() or 1
print(f"load average {os.getloadavg()[0]:.1f} on {cores} cores; {runs} runs, apksim {'cold' if cold else 'warm'}")
if os.getloadavg()[0] > cores / 4:
    print("warning: the machine is busy, so both tools' numbers are noisy")

try:
    for apk in apks:
        apksim_run(apk)  # unmeasured: class cache and the first launch of this APK
        if exe:
            android_run(exe, apk)
        results = {"apksim": [], "android cli": []}
        for n in range(runs):
            order = ["apksim", "android cli"] if n % 2 == 0 else ["android cli", "apksim"]
            for tool in order:
                if tool == "android cli" and not exe:
                    continue
                results[tool].append(apksim_run(apk) if tool == "apksim" else android_run(exe, apk))
                time.sleep(0.5)
        for tool, rows in results.items():
            if rows:
                print(line(tool, apk, rows))
        a, b = results["apksim"], results["android cli"]
        fa = [r[0] for r in a if r[0] is not None]
        fb = [r[0] for r in b if r[0] is not None]
        if fa and fb:
            print(f"{'':28} apksim first frame is {statistics.median(fb) / statistics.median(fa):.2f}x as fast")
finally:
    if exe:
        subprocess.run([exe, "apksim", "--", "reset", INSTANCE], env=dict(os.environ, ANDROID_CLI_APKSIM="1"),
                       capture_output=True, stdin=subprocess.DEVNULL)
