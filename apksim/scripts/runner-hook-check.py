#!/usr/bin/env python3
"""The self-hosted runners' job-started hook (scripts/runner-job-started.sh) lets through the jobs it should and no other.

Usage: runner-hook-check.py
Runs the hook on made-up GitHub events, under a shell that stands for the runner's worker: a refused job's worker must be
killed, not only told that the hook failed, since a later step with `if: always()` would still run (docs/startup-gate.md,
"A self-hosted Mac"). No runner and no network. Exit 0 when every case is decided as wanted.
The hook looks for the worker among the processes above it, and in CI this check has a real one there: it once killed the
job it ran in. So the hook gets a `ps` that calls the stand-in Runner.Worker and no other process.
"""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor

HOOK = os.path.join(os.path.dirname(os.path.abspath(__file__)), "runner-job-started.sh")
REPO, FORK = "owner/repo", "someone/repo"


PS = """#!/bin/bash
# ps -o comm= -p PID or ps -o ppid= -p PID, as the hook asks
[ "$2" = comm= ] || exec /bin/ps "$@"
if [ "$4" = "$STAND_IN" ]; then echo /runner/bin/Runner.Worker; else echo bash; fi
"""
# A Mac and a Linux machine take different jobs: each case names its system.
UNAME = """#!/bin/bash
echo "$SYSTEM"
"""
# The worker, a shell of the runner's between it and the hook, and a step that runs whatever the hook said.
WORKER = """export STAND_IN=$$
/bin/bash -c '/bin/bash "$0"; exit $?' "$0"; rc=$?
echo "a later step"; exit $rc"""


def ref(name, repo=REPO):
    return f"{repo}/.github/workflows/{name}@refs/pull/1/merge"


def by_hand(branch):
    return {"repository": {"full_name": REPO}, "ref": f"refs/heads/{branch}"}


def pushed(name):
    return {"repository": {"full_name": REPO}, "ref": f"refs/{name}"}


def event(head=REPO, repo=REPO):
    return {"repository": {"full_name": repo}, "pull_request": {"head": {"repo": head and {"full_name": head}}}}


GATE, CI, RELEASE = ref("startup-gate.yml"), ref("ci.yml"), ref("release.yml")
MAC = [  # allowed, what, job, workflow, event name, payload
    (True, "startup-gate of an own branch", "startup-gate", GATE, "pull_request", event()),
    (True, "startup-gate when it was ci.yml's", "startup-gate", CI, "pull_request", event()),
    (True, "startup-gate of a push", "startup-gate", GATE, "push", event()),
    (True, "startup-gate by hand", "startup-gate", GATE, "workflow_dispatch", event()),
    (True, "package of an own branch", "package", RELEASE, "pull_request", event()),
    (False, "startup-gate of a fork", "startup-gate", GATE, "pull_request", event(FORK)),
    (False, "startup-gate of a deleted fork", "startup-gate", GATE, "pull_request", event(None)),
    (False, "startup-gate of pull_request_target", "startup-gate", GATE, "pull_request_target", event()),
    (False, "startup-gate of a schedule", "startup-gate", GATE, "schedule", event()),
    (False, "package of a fork", "package", RELEASE, "pull_request", event(FORK)),
    (False, "package of a deleted fork", "package", RELEASE, "pull_request", event(None)),
    (False, "package of a push (main, a tag)", "package", RELEASE, "push", event()),
    (True, "package of a release branch by hand", "package", RELEASE, "workflow_dispatch", by_hand("release/1.2.3")),
    (False, "package of main by hand", "package", RELEASE, "workflow_dispatch", by_hand("main")),
    (False, "package of a branch named like a release's", "package", RELEASE, "workflow_dispatch", by_hand("release/1.2.3-x")),
    (False, "package by hand with no ref", "package", RELEASE, "workflow_dispatch", event()),
    (False, "package of a push to a release branch", "package", RELEASE, "push", by_hand("release/1.2.3")),
    (False, "package of pull_request_target", "package", RELEASE, "pull_request_target", event()),
    (False, "package of no event", "package", RELEASE, "", event()),
    (False, "package in ci.yml", "package", CI, "pull_request", event()),
    (False, "package in a workflow of its own", "package", ref("other.yml"), "pull_request", event()),
    (False, "package of another repository's release.yml", "package", ref("release.yml", FORK), "pull_request", event()),
    (False, "package with a path before the repository", "package", "x/" + RELEASE, "pull_request", event()),
    (False, "package of a workflow with no ref", "package", RELEASE.split("@")[0], "pull_request", event()),
    (False, "package with another repository's event", "package", RELEASE, "pull_request", event(REPO, FORK)),
    (False, "package with no event payload", "package", RELEASE, "pull_request", None),
    (False, "startup-gate in release.yml", "startup-gate", RELEASE, "pull_request", event()),
    (False, "mac-native", "mac-native", CI, "pull_request", event()),
    (False, "another job of release.yml", "notarize", RELEASE, "pull_request", event()),
    (False, "no job", "", "", "pull_request", event()),
    (False, "Linux's minified", "minified", CI, "pull_request", event()),
]
LINUX = [
    (True, "minified of an own branch", "minified", CI, "pull_request", event()),
    (True, "instrument-checks of an own branch", "instrument-checks", CI, "pull_request", event()),
    (True, "quick-checks of an own branch", "quick-checks", CI, "pull_request", event()),
    (True, "apks of an own branch", "apks", RELEASE, "pull_request", event()),
    (False, "minified of a fork", "minified", CI, "pull_request", event(FORK)),
    (False, "apks of a deleted fork", "apks", RELEASE, "pull_request", event(None)),
    (True, "minified of a tag", "minified", CI, "push", pushed("tags/v1.2.3")),
    (True, "instrument-checks of a tag", "instrument-checks", CI, "push", pushed("tags/v1.2.3")),
    (True, "quick-checks of a tag", "quick-checks", CI, "push", pushed("tags/v1.2.3")),
    (False, "minified of a push to main", "minified", CI, "push", pushed("heads/main")),
    (False, "minified of another tag", "minified", CI, "push", pushed("tags/v1.2.3-x")),
    (False, "minified of a branch named like a tag", "minified", CI, "push", pushed("heads/v1.2.3")),
    (False, "minified of a push with no ref", "minified", CI, "push", event()),
    (False, "build of a tag", "build", CI, "push", pushed("tags/v1.2.3")),
    (False, "apks of a tag", "apks", RELEASE, "push", pushed("tags/v1.2.3")),
    (True, "apks of a release branch by hand", "apks", RELEASE, "workflow_dispatch", by_hand("release/1.2.3")),
    (False, "apks of main by hand", "apks", RELEASE, "workflow_dispatch", by_hand("main")),
    (False, "minified of a release branch by hand", "minified", CI, "workflow_dispatch", by_hand("release/1.2.3")),
    (False, "apks of a push (main, a tag)", "apks", RELEASE, "push", event()),
    (False, "minified of pull_request_target", "minified", CI, "pull_request_target", event()),
    (False, "minified in a workflow of its own", "minified", ref("other.yml"), "pull_request", event()),
    (False, "changes, which reads a secret", "changes", CI, "pull_request", event()),
    (False, "build", "build", CI, "pull_request", event()),
    (False, "linux, which needs Docker", "linux", CI, "pull_request", event()),
    (False, "linux-minified, which needs Docker", "linux-minified", CI, "pull_request", event()),
    (False, "the Mac's startup-gate", "startup-gate", GATE, "pull_request", event()),
    (False, "the Mac's package", "package", RELEASE, "pull_request", event()),
]
IMAGE = [  # a machine with `image-jobs` beside the hook
    (True, "linux of an own branch", "linux", CI, "pull_request", event()),
    (True, "linux-minified of an own branch", "linux-minified", CI, "pull_request", event()),
    (False, "linux of a fork", "linux", CI, "pull_request", event(FORK)),
    (False, "linux-minified of a deleted fork", "linux-minified", CI, "pull_request", event(None)),
    (False, "linux of a push to main", "linux", CI, "push", pushed("heads/main")),
    (False, "linux of a tag", "linux", CI, "push", pushed("tags/v1.2.3")),
    (False, "linux by hand", "linux", CI, "workflow_dispatch", by_hand("release/1.2.3")),
    (False, "linux of pull_request_target", "linux", CI, "pull_request_target", event()),
    (False, "linux in a workflow of its own", "linux", ref("other.yml"), "pull_request", event()),
    (False, "linux with another repository's event", "linux", CI, "pull_request", event(REPO, FORK)),
    (False, "linux-arm64", "linux-arm64", CI, "pull_request", event()),
    (False, "minified", "minified", CI, "pull_request", event()),
    (False, "quick-checks", "quick-checks", CI, "pull_request", event()),
    (False, "apks", "apks", RELEASE, "pull_request", event()),
]
MAC_IMAGE = [
    (False, "linux with the file on a Mac", "linux", CI, "pull_request", event()),
]
CASES = [(c[0], f"{system}: {c[1]}", *c[2:], system) for system, cases in (("Darwin", MAC), ("Linux", LINUX), ("Linux-image", IMAGE), ("Darwin-image", MAC_IMAGE)) for c in cases]


def decide(tmp, number, job, workflow, name, data, system):
    """The hook's answer to one event: (the worker's exit status, everything printed)."""
    payload = os.path.join(tmp, f"event-{number}.json")
    if data:
        with open(payload, "w") as f:
            json.dump(data, f)
    env = {"PATH": tmp + ":/usr/bin:/bin", "GITHUB_REPOSITORY": REPO, "GITHUB_JOB": job, "GITHUB_WORKFLOW_REF": workflow,
           "GITHUB_EVENT_NAME": name, "GITHUB_EVENT_PATH": payload, "SYSTEM": system.split("-")[0]}
    hook = os.path.join(tmp, "image", "hook.sh") if system.endswith("-image") else HOOK
    p = subprocess.run(["/bin/bash", "-c", WORKER, hook], env=env,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=60)
    return p.returncode, p.stdout


def main():
    failed = 0
    # Side by side: a hook that refused sleeps 5 s after it killed its worker, and holds the output open that long.
    with tempfile.TemporaryDirectory() as tmp, ThreadPoolExecutor(len(CASES)) as pool:
        for name, text in (("ps", PS), ("uname", UNAME)):
            with open(os.path.join(tmp, name), "w") as f:
                f.write(text)
            os.chmod(os.path.join(tmp, name), 0o755)
        os.mkdir(os.path.join(tmp, "image"))
        shutil.copy(HOOK, os.path.join(tmp, "image", "hook.sh"))
        open(os.path.join(tmp, "image", "image-jobs"), "w").close()
        answers = list(pool.map(lambda c: decide(tmp, c[0], *c[1][2:]), enumerate(CASES)))
    for (allowed, what, *_), (status, out) in zip(CASES, answers):
        went_on = "a later step" in out
        ok = status == 0 and went_on and ": allowed" in out if allowed else status == -9 and not went_on
        failed += not ok
        print(f"{'ok  ' if ok else 'FAIL'} {'allows' if allowed else 'refuses'}: {what}")
        if not ok:
            print(f"     status {status}: {out.strip()}")
    print(f"runner-hook-check: {len(CASES) - failed} of {len(CASES)} as wanted")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
