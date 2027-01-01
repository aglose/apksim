#!/usr/bin/env python3
"""Exercise diff privacy checks with a synthetic denylist in an isolated repository."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

HOOK = Path(__file__).resolve().parent / "hooks/check-private"


def main():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        env = dict(PATH=os.environ["PATH"], HOME=tmp, GIT_CONFIG_NOSYSTEM="1",
                   LC_ALL="en_US.UTF-8" if sys.platform == "darwin" else "C.UTF-8",
                   PRIVATE_DENYLIST="fixture-forbidden\n^exact-value$\ncafé")

        def git(*args):
            return subprocess.check_output(["git", *args], cwd=root, env=env, text=True).strip()

        def check(*args, expected=()):
            result = subprocess.run([HOOK, *args], cwd=root, env=env, capture_output=True, timeout=15)
            if b"fixture-forbidden" in (result.stdout + result.stderr).lower():
                raise AssertionError("printed matching content")
            if result.returncode != int(bool(expected)) or any(s.encode() not in result.stderr for s in expected):
                raise AssertionError((args, result.returncode, result.stderr))

        git("init", "-q")
        git("config", "user.name", "fixture")
        git("config", "user.email", "fixture@users.noreply.github.com")
        path = root / "with spaces"
        path.write_text("ok\n" * 10)
        git("add", ".")
        git("commit", "-qm", "base")
        path.write_text("ok\nexact-value\n" + "ok\n" * 7 + "++ FIXTURE-FORBIDDEN\n")
        (root / "other").write_text("ok\nlast: fixture-forbidden")
        git("add", ".")
        locations = ("with spaces:2", "with spaces:10", "other:2")
        check("--staged", expected=locations)
        git("commit", "-qm", "add")
        path.write_text("ok\n" * 20000)
        (root / "other").unlink()
        git("add", "-A")
        check("--staged")
        git("commit", "-qm", "remove")
        check("--commits", "HEAD~2..HEAD", expected=locations)
        check("--commits", "HEAD~1..HEAD")
        # A Latin-1 file in a UTF-8 locale must not expose matching text in diagnostics.
        (root / "latin1").write_bytes(b"ok\ncaf\xe9 fixture-forbidden\nCAF\xc3\x89\n")
        git("add", "latin1")
        check("--staged", expected=("latin1:2", "latin1:3"))
        git("commit", "-qm", "legacy encoding")
        check("--commits", "HEAD~1..HEAD", expected=("latin1:2", "latin1:3"))
        (root / "exact-value").touch()
        git("add", ".")
        check("--staged", expected=("file name",))
    print("Diff privacy checks passed")


if __name__ == "__main__":
    main()
