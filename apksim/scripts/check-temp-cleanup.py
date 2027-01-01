#!/usr/bin/env python3
"""Exercise only the temporary directory setup and EXIT trap, even on a broken copy."""
from pathlib import Path
import re
import subprocess
import tempfile


def setup(name):
    # Stop at the first trap, even if it changed. The sandbox check has another trap
    # after it starts the fixtures. Never fall through to that one if the first is gone.
    lines = []
    with Path(__file__).with_name(name).open() as source:
        for line in source:
            if line.startswith(("fails=", "fail()", "mkdir ", "old=")):
                break
            lines.append(line)
            if line.lstrip().startswith("trap"):
                if re.fullmatch(r"""trap (?:cleanup|'[^']*rm -rf "\$(?:T|root)"') EXIT\n""", line):
                    return "".join(lines)
                break
    raise SystemExit(f"{name}: missing or unexpected first EXIT trap")


def check(name):
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        tree = root / "tree"
        script = tree / "scripts" / name
        script.parent.mkdir(parents=True)
        script.write_text(setup(name))
        command = ["/bin/bash", str(script)]
        # No real rm or chmod in PATH. Exercise the Mac-only setup on Linux too.
        tools = root / "bin"
        tools.mkdir()
        (tools / "dirname").symlink_to("/usr/bin/dirname")
        if name == "standby-folder-check.sh":
            (tools / "basename").symlink_to("/usr/bin/basename")
            (tree / "empty.apk").touch()
            (tree / "apksim").symlink_to("/usr/bin/true")  # cleanup calls --stop-standbys
            command.append("empty.apk")
        for tool, body in {
            "uname": "echo Darwin",
            "mktemp": 'echo "$RESULT"; exit "$STATUS"',
            "rm": 'printf "%s\\n" "$@"',
            "chmod": ":",
        }.items():
            path = tools / tool
            path.write_text("#!/bin/bash\n" + body + "\n")
            path.chmod(0o700)

        physical = root / "private folder"
        physical.mkdir()
        start = script.parent if name == "check-migrate-state.sh" else tree
        link = start / "link"
        link.symlink_to(physical)
        (start / physical.name).mkdir()  # A logical cd through link/.. would select this one.
        (root / "link").mkdir()  # CDPATH must not redirect a relative mktemp result.
        for label, status, result, success in [
            ("failure", 1, "", False),
            ("failure with output", 1, link, False),
            ("empty success", 0, "", False),
            ("empty with CDPATH", 0, "", False),
            ("missing directory", 0, root / "missing", False),
            ("physical path", 0, link, True),
            ("linked parent", 0, link / ".." / physical.name, True),
            ("relative path", 0, "link", True),
        ]:
            env = dict(PATH=str(tools), HOME=tmp, TMPDIR=tmp, STATUS=str(status), RESULT=str(result))
            if label in ("relative path", "empty with CDPATH"):
                env["CDPATH"] = str(root)
            run = subprocess.run(command, cwd=tree, env=env, capture_output=True, text=True)
            expected = ["-rf", str(physical)] if success else []
            if (run.returncode == 0) != success or run.stdout.splitlines() != expected:
                raise SystemExit(f"{name} {label}: exit {run.returncode}, rm args {run.stdout!r}, {run.stderr}")
    print(f"ok   {name}")


for check_name in ("check-train-status.sh", "check-state-folders.sh", "check-sandbox-writes.sh",
                   "check-migrate-state.sh", "check-avd.sh", "standby-folder-check.sh"):
    check(check_name)
