#!/usr/bin/env python3
"""Exercise single-suite ART output locks, receipts and reports with the checked-in fixture APKs."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

import instrument as ins


def check(root):
    out, cov, xml = root / "test artifacts", root / "coverage", root / "results.xml"
    options = ["--bundles", out, "--record", "all", "--record-dir", out, "--coverage", cov]
    env = dict(os.environ, APKSIM_HOME=str(root / "state"), APKSIM_NO_DEFAULTS="1")
    env.pop("APKSIM_JOBS", None)

    def run(code, *args, fixture="manifest", launch=()):
        apk = Path("testapks") / (fixture + "-fixture") / (fixture + "-fixture.apk")
        cmd = [sys.executable, "scripts/instrument.py", apk, apk.with_name(apk.stem + "-test.apk"),
               "--engine", "art", "--timings", "off", "--xml", xml, *args, "--", "--headless", "--no-network", *launch]
        xml.unlink(missing_ok=True)
        result = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=60)
        if result.returncode != code or xml.exists() != (code != 2) or "Traceback" in result.stderr:
            raise AssertionError((cmd, result.returncode, result.stdout, result.stderr[-1500:]))
        return result.stderr

    run(0, *options, "-e", "class", "dev.apksim.replacedfixture.ReplacedClassesTest#aTabActivityShowsItsTabs",
        fixture="replaced-class", launch=("--bundles-on", "all"))
    props = {e.get("name"): e.get("value") for e in ET.parse(xml).findall(".//testcase/properties/property")}
    movie = root / props["apksim.recording"]
    header = movie.read_bytes()[:12]
    assert header[:4] == b"RIFF" and header[8:] == b"AVI " and movie.suffix == ".avi"
    assert json.loads(movie.with_suffix(".json").read_text())["start_epoch_ms"] == int(props["apksim.recording.startEpochMs"])
    index = json.loads((out / "index.json").read_text())["tests"][0]
    assert "\\" not in index["files"]["recording"] and out / index["files"]["recording"] == movie
    assert (root / props["apksim.bundle"] / "failure.txt").is_file()
    assert all((cov / name).stat().st_size for name in ("jacoco.xml", "lcov.info", "index.html"))
    assert any(any(c["methods"].values()) for c in json.loads((cov / "coverage.json").read_text())["classes"])
    for folder in out, cov:
        assert (folder / ins.OUTPUT_RECEIPT).stat().st_size == 32
        with ins.output_directory(folder, lock=True):
            assert "cannot reuse" in run(2, *options)
        assert movie.exists() and not (folder / ins.OUTPUT_LOCK).exists()
    # No Python cleanup on abrupt exit. Partial output still needs a receipt to qualify for reuse.
    interrupted = root / "interrupted"
    interrupted.mkdir()
    child = """import os, sys, instrument
with instrument.output_directory(sys.argv[1], lock=True):
    open(os.path.join(sys.argv[1], 'index.html'), 'x').close()
    os._exit(7)
"""
    assert subprocess.run([sys.executable, "-c", child, interrupted], cwd="scripts", env=env, timeout=10).returncode == 7
    assert not (interrupted / ins.OUTPUT_LOCK).exists()
    assert "no record" in run(2, "--bundles", interrupted) and (interrupted / "index.html").exists()

    # A failed second attempt retires the first capture. A later pass clears both the evidence and the index entry.
    run(1, *options, "-e", "fixture", "wrong", "--workers", "1", "--retry-isolated", "1")
    failed, = json.loads((out / "index.json").read_text())["tests"]
    assert failed["attempt"] == 2 and failed["status"] == "failed" and not movie.exists()
    failure = out / failed["files"]["failure"]
    assert "capture complete" in failure.read_text(encoding="utf-8") and not list(out.rglob("*.retry-*"))
    extra = cov / "notes"
    extra.write_text("keep")
    assert "cannot reuse" in run(2, *options) and extra.read_text() == "keep" and failure.exists()
    extra.unlink()
    # Linking a tracked file changes its ctime even after unlink, invalidating the receipt on Unix.
    os.link(interrupted / "index.html", extra)
    assert "unexpected" in run(2, *options) and failure.exists()
    extra.unlink()
    run(0, *options, "-e", "fixture", "given")
    assert not failure.exists() and not json.loads((out / "index.json").read_text())["tests"]
    assert "own directory" in run(2, "--coverage", out, "--bundles", out)
    assert "nested" in run(2, "--bundles", out, "--coverage", out / "nested")
    if os.name == "nt":
        import _winapi
        with ins.output_directory(interrupted.name, str(root)):
            try:
                interrupted.rename(root / "renamed")
            except PermissionError:
                pass
            else:
                raise AssertionError("renamed an open output directory")
        link = root / "junction"
        _winapi.CreateJunction(str(cov), str(link))
        assert "symlink" in run(2, "--coverage", link)
        link.rmdir()
        assert "unavailable" in run(2, "--suite-report", root / "report")
    report = cov / "lcov.info"
    report.write_text("edited")
    assert "output changed" in run(2, *options) and report.read_text() == "edited"


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(dir=Path("work").resolve()) as tmp:
        check(Path(tmp))
    print("ART output locking, reuse, retries, reports and cleanup passed")
