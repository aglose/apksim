#!/usr/bin/env python3
"""Exercise only the temporary directory setup and EXIT trap, even on a broken copy."""
from pathlib import Path
import subprocess
import tempfile


def check(name):
    # End the copy at the first cleanup trap. Never start the check's fixtures or launcher.
    lines = Path(__file__).with_name(name).read_text().splitlines(keepends=True)
    end = next(i for i, line in enumerate(lines) if line.startswith("trap ") and line.rstrip().endswith(" EXIT"))
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        tree = root / "tree"
        script = tree / "scripts" / name
        script.parent.mkdir(parents=True)
        script.write_text("".join(lines[:end + 1]))
        # No real rm or chmod in PATH. Exercise the Mac-only setup on Linux too.
        tools = root / "bin"
        tools.mkdir()
        (tools / "dirname").symlink_to("/usr/bin/dirname")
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
            ("missing directory", 0, root / "missing", False),
            ("physical path", 0, link, True),
            ("linked parent", 0, link / ".." / physical.name, True),
            ("relative path", 0, "link", True),
        ]:
            env = dict(PATH=str(tools), HOME=tmp, TMPDIR=tmp, STATUS=str(status), RESULT=str(result))
            if result == "link":
                env["CDPATH"] = str(root)
            run = subprocess.run(["/bin/bash", str(script)], cwd=tree, env=env, capture_output=True, text=True)
            expected = ["-rf", str(physical)] if success else []
            if (run.returncode == 0) != success or run.stdout.splitlines() != expected:
                raise SystemExit(f"{name} {label}: exit {run.returncode}, rm args {run.stdout!r}, {run.stderr}")
    print(f"ok   {name}")


for check_name in ("check-train-status.sh", "check-state-folders.sh", "check-sandbox-writes.sh", "check-migrate-state.sh"):
    check(check_name)
