#!/usr/bin/env python3
"""Exercise the three fork routing steps without GitHub, a runner or a checkout of fork code."""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
from unittest.mock import patch

WORKFLOWS = Path(__file__).resolve().parents[1] / ".github/workflows"
SHA = "a" * 40
LABEL = "reviewed-" + "b" * 32
DESCRIPTION = SHA + "-" + LABEL
# Stand in for timeout, gh and sleep. Run only this repository's routing step, with no inherited credentials.
MOCK = """
sleep() { :; }
timeout() {
  [[ "$1 $2 $3 $4 $5 $6" == "5 gh api repos/owner/project/labels/$KEY --jq .description" ]] || exit 1
  [[ "$i" -ge "$READY" ]] || return 1
  printf '%s\\n' "$VALUE"
}
"""


def retries():
    """Run the workflow's Python with fixed GitHub replies, including the superseded-head check."""
    source = (WORKFLOWS / "retry-hosted-runner.yml").read_text()
    script = textwrap.dedent(source.split("python3 - <<'EOF'\n", 1)[1].split("\n          EOF", 1)[0])
    api = ["gh", "api", "-X", "POST", "repos/owner/project/actions/jobs/123/rerun"]
    failed = ["gh", "run", "rerun", "888", "--failed", "-R", "owner/project"]
    for job, route, other, conclusion, current, expected in [
        ("package", "success", False, "cancelled", True, api),
        ("startup-gate", "success", False, "cancelled", True, api),
        ("mac-native", "success", False, "cancelled", True, api),
        ("package", "skipped", False, "cancelled", True, failed),
        ("package", "success", True, "cancelled", True, failed),
        ("package", "success", False, "failure", True, None),
        ("package", "success", False, "cancelled", False, None),
    ]:
        jobs = [dict(name=job, id=42, conclusion=conclusion), dict(name="route-" + job, id=123, conclusion=route)]
        if other:
            jobs.append(dict(name="build", id=43, conclusion="cancelled"))
        calls = []

        def output(args, **kwargs):
            if ".jobs[]" in args:
                return "\n".join(map(json.dumps, jobs))
            if any("/pulls?" in a for a in args):
                return SHA if current else ""
            if args[-1].endswith("/annotations"):
                return json.dumps([{"message": "not acquired by Runner of type hosted"}])
            raise AssertionError(args)

        with patch.dict(os.environ, dict(REPO="owner/project", RUN_ID="888", ATTEMPT="1", HEAD_SHA=SHA,
                                         EVENT="pull_request", HEAD_BRANCH="topic"), clear=True), \
                patch("subprocess.check_output", output), patch("subprocess.check_call", calls.append), \
                patch("time.sleep"), patch("builtins.print"):
            try:
                exec(script, {})
            except SystemExit as e:
                if e.code != 0:
                    raise
        if calls != ([expected] if expected else []):
            raise AssertionError(calls)
    print("fork capacity retries: 7 cases passed")


def main():
    retries()
    cases = 0
    for workflow, job in (("ci", "mac-native"), ("startup-gate", "startup-gate"), ("release", "package")):
        source = (WORKFLOWS / (workflow + ".yml")).read_text()
        step = source.split("  route-" + job + ":\n", 1)[1].split("        run: |\n", 1)[1].split("\n\n", 1)[0]
        runs_on = source.split(f"  {job}:\n", 1)[1].split("    runs-on: >-", 1)[1].split("}}", 1)[0]
        if "needs.route-" + job + ".outputs.attempt == github.run_attempt" not in runs_on:
            raise SystemExit("missing attempt check for " + job)
        for attempt, value, ready, wanted in [
            (1, DESCRIPTION, 1, True), (1, DESCRIPTION, 4, True), (2, DESCRIPTION, 1, True),
            (3, DESCRIPTION, 7, True), (1, DESCRIPTION, 8, False), (2, "", 1, False),
            (1, "c" * 40 + "-" + LABEL, 1, False), (2, DESCRIPTION + "x", 1, False),
            (1, SHA + "-self-hosted", 1, False), (1, DESCRIPTION + "\nrunner=other", 1, False),
        ]:
            with tempfile.TemporaryDirectory() as temp:
                out = Path(temp) / "out"
                out.touch()
                env = dict(PATH=os.defpath, GITHUB_OUTPUT=str(out), GITHUB_REPOSITORY="owner/project",
                           PR="42", HEAD_SHA=SHA, GITHUB_RUN_ID="888", GITHUB_RUN_ATTEMPT=str(attempt),
                           KEY=f"mac-{job.removeprefix('mac-')}-42-888-{attempt}", VALUE=value, READY=str(ready))
                subprocess.run(["/bin/bash", "-e", "-c", MOCK + textwrap.dedent(step)], env=env,
                               check=True, stdout=subprocess.DEVNULL, timeout=3)
                expected = f"runner={LABEL}\nattempt={attempt}\n" if wanted else ""
                if out.read_text() != expected:
                    raise SystemExit(f"wrong route for {job}, attempt {attempt}, case {cases + 1}")
                cases += 1
    print(f"fork routing: {cases} cases passed")


if __name__ == "__main__":
    main()
