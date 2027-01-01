"""Run reviewed, offline app journeys twice in fresh Linux arm64 containers. See docs/corpus.md."""
import argparse
import hashlib
import json
import re
import subprocess
import tempfile
import uuid
import xml.etree.ElementTree as ET
from pathlib import Path

import corpus

ROOT = Path(__file__).resolve().parents[1]
SPECS = ROOT / "scripts/journeys"
SLUG = r"[a-z0-9][a-z0-9_-]{0,63}"
RUN = """python3 /opt/apksim/scripts/journey.py /work/task.json --start launch --apk /work/app.apk \
  --timeout 5 --xml /tmp/task.xml -- --no-network --device phone --locale en-US >/tmp/task.log 2>&1
status=$?
if test -f /tmp/task.xml; then head -c 65537 /tmp/task.xml; fi
exit "$status" """


def require(ok, message):
    if not ok:
        raise ValueError(message)


def label(text):
    return isinstance(text, str) and text.isprintable() and text.strip() and len(text) <= 160


def selector(key, value):
    if not isinstance(value, str):
        return False
    # Flutter semantics can include a line break before a tab number. Match the original string exactly.
    if key == "desc":
        return label(value.replace("\n", " "))
    if key == "view":
        return label(value) and re.fullmatch(r"[a-zA-Z_$][a-zA-Z0-9_$.]*", value)
    return label(value.replace("\u00a0", " "))


def expectation(value):
    if isinstance(value, dict):
        return len(value) == 1 and set(value) <= {"desc", "view"} and selector(*next(iter(value.items())))
    return selector("text", value)


def validate(raw):
    """Keep the v1 reader stable for published history. New formats get their own validator."""
    require(len(raw) <= 16384, "oversized journey")
    spec = json.loads(raw)
    require(isinstance(spec, dict) and spec.get("format") == "apksim-journey/1", "bad journey format")
    return validate_v1(spec, raw)


def validate_v1(spec, raw):
    """A deliberately small subset of journey.py. No shell, control commands, coordinates or recordings."""
    require(set(spec) == {"format", "title", "steps"} and label(spec["title"]), "bad journey header")
    steps = spec["steps"]
    require(isinstance(steps, list) and 1 <= len(steps) <= 16, "expected 1–16 steps")
    for n, step in enumerate(steps, 1):
        require(isinstance(step, dict) and type(step.get("n")) is int and step["n"] == n, "bad step number")
        action = step.get("do")
        fields = {"n", "do", "expect"}
        if action == "tap":
            fields.add("target")
            target = step.get("target")
            require(isinstance(target, dict) and len(target) == 1 and set(target) <= {"id", "text", "desc"}
                    and selector(*next(iter(target.items()))), f"bad target at step {n}")
        elif action == "type":
            fields.add("text")
            require(label(step.get("text")), f"bad input at step {n}")
        else:
            require(action in ("back", "home-resume"), f"bad action at step {n}")
        require(set(step) <= fields, f"extra fields at step {n}")
        if "expect" in step or n == len(steps):
            expected = step.get("expect")
            require(isinstance(expected, list) and 1 <= len(expected) <= 4 and all(map(expectation, expected)),
                    f"missing or invalid expectation at step {n}")
    return dict(title=spec["title"], steps=len(steps), revision=hashlib.sha256(raw).hexdigest())


def catalog(apps):
    result = {}
    for path in sorted(SPECS.rglob("*.json")):
        app, task = path.parent.name, path.stem
        require(path.parent.parent == SPECS and app in apps and re.fullmatch(SLUG, app) and re.fullmatch(SLUG, task)
                and not path.is_symlink() and not path.parent.is_symlink(), f"invalid journey path {path}")
        try:
            result[app, task] = validate(path.read_bytes())
        except ValueError as e:
            raise ValueError(f"{path}: {e}") from e
    for app in apps:
        require(sum(name == app for name, _ in result) <= 20, f"too many journeys for {app}")
    return result


def classify(code, xml, count):
    """An absent or inconsistent suite is never evidence that an assertion passed or failed."""
    blocked = {"result": "blocked"}
    if code not in (0, 1) or not xml or len(xml) > 65536 or b"<!" in xml:
        return blocked
    try:
        suite = ET.fromstring(xml)
    except (ET.ParseError, LookupError, ValueError):
        return blocked
    if suite.tag != "testsuite" or len(suite) != count or suite.get("tests") != str(count):
        return blocked
    failed = None
    for n, case in enumerate(suite, 1):
        if case.tag != "testcase" or not case.get("name", "").startswith(f"{n:02d} "):
            return blocked
        tags = [child.tag for child in case]
        if not failed and tags == ["failure"]:
            failed = n
        elif tags != (["skipped"] if failed else []):
            return blocked
    if (code != int(bool(failed)) or suite.get("failures") != str(code)
            or suite.get("skipped") != str(count - failed if failed else 0)):
        return blocked
    return dict(result="failed", step=failed) if failed else dict(result="passed")


def attempt(image, apk, path, count):
    # No writable host mount. Only bounded JUnit leaves the container, and only status and step leave this function.
    name = "journey-" + uuid.uuid4().hex
    command = ["docker", "run", "--rm", "--init", "--name", name, "--platform", "linux/arm64",
               "--network", "none", "--memory", "4g", "--pids-limit", "512", "--cap-drop", "ALL",
               "--security-opt", "no-new-privileges", "-e", "APKSIM_APK_AOT_AUTO=0", "-v", f"{apk}:/work/app.apk:ro",
               "-v", f"{path}:/work/task.json:ro", "--entrypoint", "sh", image, "-c", RUN]
    try:
        result = subprocess.run(command, stdout=subprocess.PIPE, timeout=100)
    except subprocess.TimeoutExpired:
        try:
            subprocess.run(["docker", "rm", "-f", name], stdout=subprocess.DEVNULL, timeout=15)
        except subprocess.TimeoutExpired:
            print(f"::warning::Docker cleanup timed out for {name}", flush=True)
        return dict(result="blocked")
    return classify(result.returncode, result.stdout, count)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--image", default="apksim:corpus")
    parser.add_argument("--only", help="comma-separated corpus names")
    parser.add_argument("--report", type=Path, help="attach results to this launch report atomically")
    parser.add_argument("--check", action="store_true", help="validate all tasks offline")
    args = parser.parse_args()
    apps = {a["name"]: a for a in json.loads((ROOT / "scripts/corpus.json").read_text())["apps"]}
    tasks = catalog(apps)
    selected = set(args.only.split(",")) if args.only else set(apps)
    require(selected <= apps.keys(), "unknown app")
    if args.check:
        print(f"{len(tasks)} validated journeys for {len(set(app for app, _ in tasks))} apps")
        return
    if not args.report:
        require(any(app in selected for app, _ in tasks), "no journeys for this selection")
    if args.report:
        report = json.loads(args.report.read_text())
        rows = {r["name"]: r for r in report["apps"]}
        require(report["host"] == "linux-arm64" and set(rows) == selected and len(rows) == len(report["apps"])
                and all(r["sha256"] == apps[n]["sha256"] for n, r in rows.items()), "launch report mismatch")
        for row in rows.values():
            row.pop("journeys", None)
    failed = False
    for (app, task), spec in tasks.items():
        if app not in selected:
            continue
        apk, error = corpus.fetch(apps[app], str(ROOT / "work/corpus"))
        require(not error, error)
        path = SPECS / app / (task + ".json")
        attempts = [attempt(args.image, apk, path, spec["steps"]) for _ in range(2)]
        print(f"{app}/{task} {json.dumps(attempts)}", flush=True)
        failed |= any(a["result"] != "passed" for a in attempts)
        if args.report:
            rows[app].setdefault("journeys", []).append(dict(id=task, attempts=attempts, **spec))
            # Checkpoint only complete pairs. A later timeout cannot erase the work already done.
            with tempfile.NamedTemporaryFile(mode="w", dir=args.report.parent, delete=False) as out:
                json.dump(report, out, indent=2)
                out.write("\n")
            Path(out.name).replace(args.report)
    if failed and not args.report:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
