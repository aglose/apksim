"""Run the same notification probe twice, each time with empty simulator state."""
import argparse
import hashlib
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from types import SimpleNamespace

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import journey


def require(ok, detail):
    if not ok:
        raise SystemExit(f"notification probe failed: {detail}")


def exercise(control, answer):
    granted = answer == "allow"
    permission = "granted" if granted else "denied"
    enabled = "true" if granted else "false"
    for cmd, prefix in [
        ("permission", "waiting: none; granted: none"),
        ("tap-text Run probe", "tapped "),
        ("settle", "settled"),
        ("permission", "waiting: POST_NOTIFICATIONS;"),
        ("permission " + answer, "ok"),
        ("settle", "settled"),
        ("tap-text Check delivery", "tapped "),
        ("settle", "settled"),
    ]:
        reply = control(cmd)
        require(reply.startswith(prefix), f"{cmd} returned {reply!r}")
    reports = [node["text"] for node in journey.nodes(control)
               if node.get("text", "").startswith("runtime=")]
    require(len(reports) == 1, reports)
    lines = reports[0].splitlines()
    require(lines[0].endswith(" target=33") and lines[1:] == [
        "initial permission=denied enabled=false",
        "request=POST_NOTIFICATIONS",
        "callback=" + permission,
        f"before post permission={permission} enabled={enabled}",
        "notify=returned",
        "active=" + enabled,
    ], lines)
    listing = control("notifications")
    require(listing == ("1: Probe 1016 — Local test" if granted else "none"), listing)
    print(answer, *lines, "notifications=" + listing, sep=" | ")


def run(launch, answer):
    proc, control = journey.start(launch, {})
    try:
        exercise(control, answer)
    finally:
        try:
            control("quit")
        except OSError:
            pass  # quit can close the connection before sending a reply
        try:
            proc.wait(timeout=30)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()
    require(proc.returncode == 0, f"launcher exited {proc.returncode}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("apk", type=Path)
    parser.add_argument("--root", type=Path, default=ROOT, help="folder with the apksim launcher")
    args = parser.parse_args()
    journey.ROOT = str(args.root.resolve())
    release = args.root / "work/release"
    print("apksim", release.read_text().strip() if release.is_file() else "source checkout")
    print("APK SHA-256", hashlib.sha256(args.apk.read_bytes()).hexdigest())
    os.environ.update(APKSIM_NO_TRAIN="1", APKSIM_NO_PIN="1", APKSIM_NO_DEFAULTS="1",
                      APKSIM_STANDBY="0", APKSIM_APK_AOT="0")
    for answer in ("allow", "deny"):
        with tempfile.TemporaryDirectory(prefix="notification-probe-") as tmp:
            os.environ["APKSIM_HOME"] = str(Path(tmp).resolve() / "state")
            launch = SimpleNamespace(start="launch", keep=False, apk=str(args.apk.resolve()),
                                     xml=str(Path(tmp) / "probe.xml"),
                                     apksim=["--no-network", "--device", "phone", "--locale", "en-US",
                                             "--permissions", "ask", "--jvm", "-XX:ActiveProcessorCount=2"])
            try:
                run(launch, answer)
            except (Exception, SystemExit):
                log = Path(launch.xml + ".app.log")
                if log.is_file():
                    print(log.read_text(errors="replace")[-2000:], file=sys.stderr)
                raise


if __name__ == "__main__":
    main()
