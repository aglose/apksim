#!/usr/bin/env python3
"""Launch each local APK on each device and save a private report. See docs/smoke.md."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
from html import escape
import itertools
import json
import os
from pathlib import Path
import re
import resource
import signal
import sys
import tempfile
import threading
import time

sys.path.insert(0, str(Path(__file__).resolve().parent))  # launcher uses python3 -I
import layout
import snapshot


def stage_apk(path, directory):
    # A concurrent build can replace the original between devices. Run exactly the bytes we hashed.
    directory.mkdir()
    copy = directory / path.name
    h = hashlib.sha256()
    with path.open("rb") as f, copy.open("xb") as out:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
            out.write(chunk)
    return copy, h.hexdigest()


def save(path, data):
    """Always a new file: an app still running may be able to write to --out, and must not aim a report at another file."""
    with snapshot.report_log(path) as f:
        f.buffer.write(data if isinstance(data, bytes) else data.encode())


class Case(snapshot.Worker):
    """One fresh process. A wall-clock limit covers launch, hung control commands and shutdown alike."""

    def __init__(self, i, apk, sha, device, home, args):
        self.lock, self.stopped = threading.Lock(), threading.Event()
        options = ["--no-defaults", "--no-autofill", "--no-relaunch-on-exit"]
        # No core file, but the launcher's crash summary stays in the log (APKSIM_NO_CORE would turn both off).
        options += ["--jvm", "-XX:-CreateCoredumpOnCrash"]
        if args.no_network:
            options.append("--no-network")
        ctx = {"out": args.out, "apk": str(apk.resolve()), "spec": {}, "snapshot": False, "fresh_log": True, "apksim": options,
               "launch_env": {"APKSIM_HOME": home, "APKSIM_NO_TRAIN": "1", "APKSIM_APK_AOT": "0",
                       "APKSIM_DEVICE_PROFILE": "", "APKSIM_NO_CORE": "", "NO_SANDBOX": ""},
               "spawn": (self.lock, self.stopped)}
        super().__init__(i, [{"device": device}], ctx)
        self.args = args
        self.row = dict(index=i, apk=apk.name, sha256=sha, device=device, log=f"logs/instance-{i}.log",
                        status="failed", settled=None, matched=None)

    def stop(self):
        with self.lock:  # also held across the Popen in Worker.start
            self.stopped.set()
            if self.proc and self.proc.poll() is None:
                self.proc.kill()

    def run(self):
        t0 = time.monotonic()
        timer = threading.Timer(self.args.timeout, self.stop)
        timer.start()
        r = self.row
        stage = "launch"
        try:
            self.start()  # snapshot.Worker waits for a nonzero frame count
            r["readyMs"] = round((time.monotonic() - t0) * 1000)
            stage = "settle"
            reply = self.send("settle 2500 150")
            if not reply.startswith(("settled", "error: not settled")):
                raise ValueError("unexpected settle response")
            r["settled"] = reply.startswith("settled")
            if self.args.expect:
                stage = "selector"
                reply = self.send(f"wait until visible=true {self.args.expect} present timeout=5000")
                r["matched"] = reply.startswith("ok ")
                if not r["matched"]:
                    r["failure"] = ("expected element missing" if reply.startswith("error: timed out")
                                    else "selector rejected")
            # Preserve the last screen on an assertion failure too. Never echo selectors or nearby node text.
            stage = "capture"
            tree, png, changed = layout.capture(self.send, include_tree=self.args.layout)
            image = f"screen-{self.i}.png"
            save(self.args.out / image, png)
            r["image"] = image
            if self.args.layout:
                stage = "layout"
                page = f"layout-{self.i}.html"
                save(self.args.out / page, layout.render(tree, png, changed=changed))
                r.update(layout=page, changed=changed)
            stage = "foreground check"
            if not self.expect("stack").split(";")[0].endswith("=resumed"):
                r.setdefault("failure", "no foreground activity")
        except (OSError, ValueError, RecursionError, snapshot.Closed, snapshot.StepFailed):
            r.setdefault("failure", stage + " failed")
        finally:
            self.quit(fast=True)
            timer.cancel()
            timer.join()
        if self.stopped.is_set():
            r["failure"] = "timed out"
        if self.proc:
            r["exitCode"] = self.proc.returncode
            if self.proc.returncode != 0:
                r.setdefault("failure", "abnormal exit")
        if "failure" not in r:
            r["status"] = "passed"
        r["elapsedMs"] = round((time.monotonic() - t0) * 1000)
        print(f"{self.i:>3}  {r['status']:6}  {r['device']:<10} {r['apk']!r}  {r.get('failure', '')}", flush=True)
        return r


def new_report(out):
    """A new folder, never one that exists: runs do not mix. Its screens can be private, so only this user may open it.
    As root (the Linux image, whose --out is a folder of the host's) umask decides, or the host's user could not read it."""
    out.mkdir(mode=0o700 if os.getuid() else 0o777, parents=True)


def link_cache(state, home):
    """Lends a disposable state folder the framework cache, as maestro.py does. Never train into disposable state."""
    for name in ("app.aot", "app.aot.root", "app.aot.release"):
        if (state / name).is_file():
            (home / name).symlink_to((state / name).resolve())


def report(out, rows, elapsed):
    failed = sum(r["status"] == "failed" for r in rows)
    data = dict(schemaVersion=1, total=len(rows), failed=failed, elapsedMs=elapsed, results=rows)
    save(out / "results.json", json.dumps(data, indent=2) + "\n")
    cards = []
    for r in rows:
        title = escape(r["apk"])
        status = r["status"]
        links = f'<a href="{r["log"]}">Log</a>'
        if "layout" in r:
            links += f'<a href="{r["layout"]}">Inspect layout</a>'
        image = '<div class="empty">No screenshot</div>'
        if "image" in r:
            image = f'<a class="frame" href="{r["image"]}"><img loading="lazy" alt="Open screenshot of {title}" src="{r["image"]}"></a>'
        notes = []
        if "failure" in r:
            notes.append(r["failure"].capitalize())
        if r["matched"]:
            notes.append("Expected element visible")
        if r["settled"] is False:
            notes.append("UI still busy")
        if r.get("changed"):
            notes.append("Screen changed during inspection")
        notes = " · ".join(notes) or "Launch only"
        cards.append(f"""<article>
<div class="meta"><b>{escape(r['device'])}</b><span class="{status}">{status}</span></div>
<h2>{title}</h2><small>#{r['index']} · {r['sha256'][:12]} · {r['elapsedMs']/1000:.2f} s</small>
{image}<p>{escape(notes)}</p><footer>{links}</footer></article>""")
    page = f"""<!doctype html>
<html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src 'self' file:; style-src 'unsafe-inline'; base-uri 'none'">
<title>apksim smoke report</title>
<style>
*{{box-sizing:border-box}}body{{margin:0 auto;max-width:1440px;padding:clamp(16px,4vw,60px);font:15px/1.5 system-ui;color:#232137;background:#f6f5fa}}
header,.meta,footer{{display:flex;align-items:center;gap:16px;flex-wrap:wrap}}header,.meta{{justify-content:space-between}}
header{{border-bottom:1px solid #d8d6e1;padding-bottom:20px}}h1,h2,p{{margin:0}}h1{{font-size:clamp(22px,4vw,34px);letter-spacing:-.04em}}
main{{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,285px),1fr));gap:20px;margin:26px 0}}
article{{background:white;border:1px solid #dfddea;border-radius:16px;padding:18px;overflow-wrap:anywhere;display:flex;flex-direction:column}}
h2{{margin-top:12px;font-size:19px}}small,.empty,aside{{color:#615e73}}small{{font-variant-numeric:tabular-nums}}
.frame,.empty{{height:340px;margin:18px 0;display:grid;place-items:center;background:#f4f3f8;border-radius:8px}}
img{{width:100%;height:340px;object-fit:contain}}p{{margin-bottom:16px}}footer{{margin-top:auto}}a{{color:#554099;text-underline-offset:3px}}
span{{padding:3px 10px;border-radius:20px;font-weight:600;text-transform:capitalize;font-size:13px}}
.passed{{color:#116344;background:#dff6eb}}.failed{{color:#962e28;background:#ffede9}}
</style>
<header><h1>apksim · Smoke report</h1><b>{len(rows)-failed} passed · {failed} failed · {elapsed/1000:.2f} s</b>
<a href="results.json">Results JSON</a></header>
<main>{''.join(cards)}</main><aside>Each run used fresh app data. Screens and logs can contain private information.</aside></html>
"""
    save(out / "report.html", page)
    print(f"{failed} of {len(rows)} failed. Report in {out / 'report.html'}")
    return int(bool(failed))


def main():
    p = argparse.ArgumentParser(prog="apksim smoke", description=__doc__)
    p.add_argument("apks", metavar="APP.apk", type=Path, nargs="+", help="trusted local APKs")
    p.add_argument("--devices", default="phone,tablet", help="comma-separated device names (default phone,tablet)")
    p.add_argument("--expect", metavar="SELECTOR", help="require a visible element, e.g. 'text=Welcome' (5 s)")
    p.add_argument("--layout", action="store_true", help="also save an interactive offline layout for each screen")
    p.add_argument("--out", "-o", type=Path, help="new report directory (default under the apksim state folder)")
    p.add_argument("-j", type=int, default=2, help="concurrent instances (default 2)")
    p.add_argument("--timeout", type=int, default=60, metavar="SEC", help="limit per run in seconds (default 60)")
    p.add_argument("--no-network", action="store_true", help="allow only loopback on macOS (Linux: docker run --network none)")
    args = p.parse_args()
    devices = [v.strip() for v in args.devices.split(",")]
    if not all(re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9.@_-]*", d) for d in devices) or len(set(devices)) != len(devices):
        p.error("use distinct device names separated by commas")
    if args.expect is not None and (not re.match(r"(?!limit=|visible=)[A-Za-z]+=[^\s]", args.expect)
                                    or any(c in args.expect for c in "\r\n\0")):
        p.error("--expect needs a single-line selector such as text=Welcome (visible=true is implicit)")
    if args.j < 1 or not 1 <= args.timeout <= 180:
        p.error("use at least one worker and a timeout of 1 to 180 seconds")
    if args.no_network and sys.platform != "darwin":
        p.error("on Linux, use docker run --network none")
    if args.no_network and (os.environ.get("APKSIM_NOCACHE") or os.environ.get("APKSIM_SANDBOXED")):
        p.error("--no-network requires a new Mac sandbox, unset APKSIM_NOCACHE and APKSIM_SANDBOXED")
    for path in args.apks:
        if not path.is_file() or path.suffix.lower() != ".apk":
            p.error(f"expected a local APK file: {path}")
    resource.setrlimit(resource.RLIMIT_CORE, (0, resource.getrlimit(resource.RLIMIT_CORE)[1]))  # the instances inherit it
    try:
        state = Path(snapshot.state_dir())
        if args.out is None:
            parent = state / "smoke"
            parent.mkdir(parents=True, exist_ok=True)
            args.out = Path(tempfile.mkdtemp(prefix="run-", dir=parent))
        else:
            new_report(args.out)
        (args.out / "logs").mkdir()
        t0 = time.monotonic()
        with tempfile.TemporaryDirectory(prefix="apksim-smoke-") as tmp:
            root = Path(tmp).resolve()
            home = root / "state"
            home.mkdir()
            link_cache(state, home)
            apks = [stage_apk(path, root / str(n)) for n, path in enumerate(args.apks)]
            cases = [Case(i, path, sha, device, str(home), args)
                     for i, ((path, sha), device) in enumerate(itertools.product(apks, devices), 1)]
            with ThreadPoolExecutor(max_workers=min(args.j, len(cases))) as pool:
                try:
                    rows = list(pool.map(Case.run, cases))
                except BaseException:
                    for case in cases:
                        case.stop()
                    raise
        return report(args.out, rows, round((time.monotonic() - t0) * 1000))
    except OSError as e:
        p.error(str(e))


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(130)
