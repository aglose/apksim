#!/usr/bin/env python3
"""Offline check of scripts/ci-load-image.sh (overlap, cleanup on early failure or SIGTERM) and linux-minified ordering."""
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def write_exec(path, content):
    path.write_text(content)
    path.chmod(0o755)


def make_sandbox(tmp):
    scripts = tmp / "scripts"
    bindir = tmp / "bin"
    scripts.mkdir()
    bindir.mkdir()
    shutil.copy2(ROOT / "scripts/ci-load-image.sh", scripts / "ci-load-image.sh")
    write_exec(
        scripts / "ci-fetch-artifact.py",
        """#!/bin/bash
set -euo pipefail
log="$MOCK_LOG"
if [[ "$1" == testapp ]]; then
  echo "$$" > "$TESTAPP_PID_FILE"
  echo "testapp-start:$2:$3" >> "$log"
  echo ready >&"$RD_WR"
  if [[ "$TESTAPP_MODE" == block ]]; then
    read -t 10 -u "$GO_RD" _ || true
  fi
  echo "testapp-done:$TESTAPP_RC" >> "$log"
  exit "$TESTAPP_RC"
fi
if [[ "$2" == image.tar.zst ]]; then
  if [[ "$ORDER" != serial ]]; then
    read -t 5 -u "$RD_RD" _ || exit 98
  fi
  echo "fetch-image" >> "$log"
  echo "$IMG_PAYLOAD"
  [[ "$IMG_RC" == 0 ]] || exit "$IMG_RC"
else
  echo "fetch-classes" >> "$log"
  echo "$CLS_PAYLOAD"
  [[ "$CLS_RC" == 0 ]] || exit "$CLS_RC"
fi
""",
    )
    write_exec(
        bindir / "zstd",
        """#!/bin/bash
set -euo pipefail
read -r line
echo "$line"
[[ "$line" != packsBroken ]] || exit 9
""",
    )
    write_exec(
        scripts / "ci-class-apks.sh",
        """#!/bin/bash
set -euo pipefail
echo "class-apks:$1" >> "$MOCK_LOG"
[[ "$CLASS_APKS_RC" == 0 ]] || exit "$CLASS_APKS_RC"
""",
    )
    write_exec(
        bindir / "docker",
        """#!/bin/bash
set -euo pipefail
log="$MOCK_LOG"
echo "docker:$*" >> "$log"
case "$1" in
  load)
    read -r s
    [[ "$s" == image7 ]] && echo "Loaded image: fixture"
    ;;
  tag) [[ "$2 $3" == "fixture apksim:shipped" ]] ;;
  create) [[ "$2" == apksim:shipped ]]; echo box ;;
  cp)
    read -r s
    [[ "$s" == "$CLS_PAYLOAD" && "$3" == "box:/opt/apksim/work/cache/" ]]
    ;;
  commit) [[ "$2 $3" == "box apksim:ci" ]] ;;
  rm) ;;
  run)
    if [[ "$*" == *"apksim:shipped"* ]]; then
      [[ "$CLS_RC" == 0 ]] || exit "$CLS_RC"
      echo "$CLS_PAYLOAD"
      exit 0
    fi
    [[ "$CLS_PAYLOAD" != packs0 ]] || exit 10
    echo "verified" >> "$log"
    if [[ "$RELEASE_ON_VERIFY" == 1 ]]; then
      echo go >&"$GO_WR"
    fi
    ;;
  *) exit 92 ;;
esac
""",
    )
    return scripts / "ci-load-image.sh", bindir


def pid_alive(pid):
    try:
        os.kill(pid, 0)
        return True
    except ProcessLookupError:
        return False
    except PermissionError:
        return True


def run_case(name, args, *, testapp_mode="fast", testapp_rc=0, img_payload="image7", img_rc=0,
             cls_payload="packs2", cls_rc=0, class_apks_rc=0, release_on_verify=False, send_term=False):
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        loader, bindir = make_sandbox(tmp)
        imgtmp = tmp / "imgtmp"
        imgtmp.mkdir()
        log = tmp / "events.log"
        pid_file = tmp / "testapp.pid"
        rd_r, rd_w = os.pipe()
        go_r, go_w = os.pipe()
        fds = (rd_r, rd_w, go_r, go_w)
        order = "serial" if "--testapp" not in args else testapp_mode
        env = {
            "PATH": f"{bindir}:/usr/bin:/bin",
            "TMPDIR": str(imgtmp),
            "MOCK_LOG": str(log),
            "TESTAPP_PID_FILE": str(pid_file),
            "TESTAPP_MODE": testapp_mode,
            "TESTAPP_RC": str(testapp_rc),
            "IMG_PAYLOAD": img_payload,
            "IMG_RC": str(img_rc),
            "CLS_PAYLOAD": cls_payload,
            "CLS_RC": str(cls_rc),
            "CLASS_APKS_RC": str(class_apks_rc),
            "RELEASE_ON_VERIFY": "1" if release_on_verify else "0",
            "ORDER": order,
            "RD_RD": str(rd_r),
            "RD_WR": str(rd_w),
            "GO_RD": str(go_r),
            "GO_WR": str(go_w),
        }
        p = subprocess.Popen(
            ["/bin/bash", str(loader), *args],
            env=env,
            pass_fds=fds,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
        )
        try:
            if send_term:
                deadline = time.monotonic() + 5
                while time.monotonic() < deadline:
                    if log.exists() and "verified" in log.read_text().splitlines():
                        break
                    time.sleep(0.02)
                assert log.exists() and "verified" in log.read_text().splitlines(), f"{name}: never reached verify"
                p.send_signal(signal.SIGTERM)
            out, err = p.communicate(timeout=8)
            events = log.read_text().splitlines() if log.exists() else []
            child_pid = int(pid_file.read_text().strip()) if pid_file.exists() else None
            if child_pid is not None:
                assert not pid_alive(child_pid), f"{name}: background testapp worker {child_pid} survived loader exit"
            leftover = list(imgtmp.iterdir())
            assert not leftover, f"{name}: temp dirs leaked in TMPDIR: {leftover}"
            for e in events:
                if e.startswith("class-apks:"):
                    apks_dir = Path(e.split(":", 1)[1])
                    assert not apks_dir.exists(), f"{name}: --image temp dir leaked: {apks_dir}"
            return p.returncode, events, out, err
        finally:
            if p.poll() is None:
                p.kill()
                p.communicate()
            if pid_file.exists():
                child_pid = int(pid_file.read_text().strip())
                if pid_alive(child_pid):
                    try:
                        os.kill(child_pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
            for fd in fds:
                os.close(fd)


def check_workflow_order():
    text = (ROOT.parent / ".github/workflows/ci.yml").read_text()
    m = re.search(r"^  linux-minified:\n(.*?)(?=^  [a-z0-9-]+:|\Z)", text, re.M | re.S)
    assert m, "linux-minified job not found in .github/workflows/ci.yml"
    job = m.group(1)
    load_idx = job.find("scripts/ci-load-image.sh --testapp --artifact image")
    min_idx = job.find("name: minified")
    wear_idx = job.find("name: wearapp")
    assert load_idx != -1, "linux-minified does not invoke ci-load-image.sh --testapp --artifact image"
    assert min_idx != -1 and wear_idx != -1, "linux-minified missing minified or wearapp download"
    assert "name: testapp" not in job, "linux-minified still has a separate testapp download step"
    assert load_idx < min_idx and load_idx < wear_idx, (
        "linux-minified must run ci-load-image.sh --testapp before minified and wearapp downloads"
    )


def main():
    # 1. Clean overlap (fast debug worker)
    rc, ev, _, err = run_case("fast-ok", ["--testapp", "--artifact", "image"])
    assert rc == 0, (rc, ev, err)
    assert any(e.startswith("testapp-done:0") for e in ev) and "docker:rm box" in ev, ev

    # 2. Clean overlap (slow debug worker released after pack verification)
    rc, ev, _, err = run_case("slow-ok", ["--testapp", "--artifact", "image"],
                              testapp_mode="block", release_on_verify=True)
    assert rc == 0, (rc, ev, err)
    assert ev.index("verified") < ev.index("testapp-done:0"), ev

    # 3. --shipped waits for --testapp
    rc, ev, _, err = run_case("shipped-ok", ["--shipped", "--testapp", "--artifact", "image"])
    assert rc == 0 and "testapp-done:0" in ev and "docker:create apksim:shipped" not in ev, (rc, ev, err)

    # 4. --testapp failure propagates exit code
    rc, ev, _, err = run_case("testapp-fail", ["--testapp", "--artifact", "image"], testapp_rc=6)
    assert rc == 6, (rc, ev, err)

    # 5. Early image failure kills and reaps blocked --testapp before exiting
    rc, ev, _, err = run_case("image-fail", ["--testapp", "--artifact", "image"],
                              testapp_mode="block", img_rc=7)
    assert rc == 7, (rc, ev, err)
    assert not any(e.startswith("testapp-done:") for e in ev), ev

    # 6. Early classes failure after docker create kills --testapp AND removes container
    rc, ev, _, err = run_case("classes-fail", ["--testapp", "--artifact", "image"],
                              testapp_mode="block", cls_rc=8)
    assert rc == 8, (rc, ev, err)
    assert not any(e.startswith("testapp-done:") for e in ev), ev
    assert "docker:rm -f box" in ev, ev

    # 7. Zero class packs failure kills and reaps blocked --testapp
    rc, ev, _, err = run_case("zero-packs", ["--testapp", "--artifact", "image"],
                              testapp_mode="block", cls_payload="packs0")
    assert rc == 10, (rc, ev, err)
    assert not any(e.startswith("testapp-done:") for e in ev), ev

    # 8. SIGTERM while waiting for blocked --testapp kills and reaps it before exiting
    rc, ev, _, err = run_case("sigterm-wait", ["--testapp", "--artifact", "image"],
                              testapp_mode="block", send_term=True)
    assert rc == 143, (rc, ev, err)
    assert not any(e.startswith("testapp-done:") for e in ev), ev

    # 9. Missing arguments exit non-zero without spawning --testapp (including macOS bash 3.2)
    for label, bad_args in [
        ("missing-all", []),
        ("missing-after-testapp", ["--testapp"]),
        ("missing-artifact-name", ["--artifact"]),
        ("missing-image-name", ["--image"]),
    ]:
        rc, ev, _, err = run_case(label, bad_args)
        assert rc != 0 and not ev, (label, rc, ev, err)

    # 10. --image mode cleans up its mktemp -d directory on both success and failure (including bash 3.2 pipeline)
    rc, ev, _, err = run_case("image-mode-ok", ["--image", "fixture"])
    assert rc == 0 and any(e.startswith("class-apks:") for e in ev) and "docker:rm box" in ev, (rc, ev, err)
    rc, ev, _, err = run_case("image-mode-apks-fail", ["--image", "fixture"], class_apks_rc=11)
    assert rc != 0 and "docker:rm -f box" in ev and "docker:commit box apksim:ci" not in ev, (rc, ev, err)
    rc, ev, _, err = run_case("image-mode-docker-fail", ["--image", "fixture"], cls_rc=12)
    assert rc != 0 and "docker:rm -f box" in ev and "docker:commit box apksim:ci" not in ev, (rc, ev, err)

    # 11. Workflow step precedence in linux-minified
    check_workflow_order()

    print("ci-load-image-check.py: all checks passed")


if __name__ == "__main__":
    main()
