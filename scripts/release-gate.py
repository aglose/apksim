#!/usr/bin/env python3
"""Require successful push runs for this tag and commit, including jobs GitHub would accept as skipped."""
import argparse
import json
import os
import re
import subprocess
import sys
import time

IMAGE_LEGS = {"check (%s, %s)" % (arch, leg)
              for arch in ("amd64", "arm64")
              for leg in "app serve device replay crawl sweep tests-0 tests-1 tests-2 tests-3".split()}
CI = {"changes", "build", "minified", "instrument-checks", "quick-checks", "affected", "linux-minified",
      "linux-smoke", "linux-smoke-arm64", "mac-native", "linux-flutter", "test-cpu-gate", "visual-diff"}
CI.update("linux (%s)" % leg for leg in "app timing serve replay crawl sweep suites options tools".split())
CI.update("linux-arm64 (%s)" % leg for leg in "app serve-tests device-replay crawl".split())


def require_jobs(jobs, wanted):
    for name in sorted(wanted):
        states = [j["conclusion"] for j in jobs if j["name"] == name]
        if states != ["success"]:
            sys.exit(f"Expected one successful {name}, got {states}")


def verify(api, tag, sha, current=None, release=None, retry_grace=False):
    # A retry of the failed jobs includes the successful jobs of earlier attempts in filter=latest.
    def jobs(run):
        data = api(f"actions/runs/{run}/jobs?filter=latest&per_page=100")
        if len(data["jobs"]) != data["total_count"]:
            sys.exit("Incomplete release job list")
        return data["jobs"]

    def passed(workflow, required, expected=None):
        runs = api(f"actions/workflows/{workflow}.yml/runs?event=push&branch={tag}&per_page=1")["workflow_runs"]
        if not runs:
            return False
        run = runs[0]
        if (run["head_sha"] != sha or run["head_branch"] != tag or run["event"] != "push"
                or run["path"] != f".github/workflows/{workflow}.yml"
                or expected and run["id"] != expected):
            sys.exit(f"Unexpected {workflow} run for {tag}")
        if run["status"] != "completed":
            return False
        if run["conclusion"] != "success":
            # Give retry-hosted-runner time to start a new attempt. Never accept the failed one.
            if retry_grace and run["run_attempt"] < 3:
                bad = [j for j in jobs(run["id"]) if j["name"] not in
                       {"linux-smoke", "linux-smoke-arm64", "release-checks", "verified-release"}
                       and j["conclusion"] not in ("success", "skipped")]
                if bad and all(j["conclusion"] == "cancelled" for j in bad):
                    return False
            sys.exit(f"{workflow} run {run['id']} ended with {run['conclusion']}")
        require_jobs(jobs(run["id"]), required)
        return True

    if current:
        require_jobs(jobs(current), IMAGE_LEGS | {"promote", "release-checks"})
    if not (passed("ci", CI) and passed("startup-gate", {"startup-gate"})):
        return False
    if not current and not passed("release", IMAGE_LEGS | {"verified-release", "release-checks"}, release):
        return False
    def holds(branch):
        return api(f"compare/{sha}...{branch}?per_page=1")["status"] in ("ahead", "identical")

    # On main, or on the version's own release branch (keep it: publishing and the tap ask again).
    if api(f"commits/refs/tags/{tag}")["sha"] != sha or not (holds("main") or holds(f"release/{tag[1:]}")):
        sys.exit(f"{tag} must still point to {sha} on main or release/{tag[1:]}")
    return True


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("tag")
    p.add_argument("sha")
    group = p.add_mutually_exclusive_group()
    group.add_argument("--current", type=int, help="inside the release workflow, before drafting")
    group.add_argument("--release", type=int, help="require this completed release run")
    p.add_argument("--wait", action="store_true")
    args = p.parse_args()
    if not re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?", args.tag) or not re.fullmatch("[0-9a-f]{40}", args.sha):
        sys.exit("Expected a version tag and full commit SHA")
    repo = os.environ.get("GITHUB_REPOSITORY", "aglose/apksim")

    def api(path):
        for attempt in range(4):
            try:
                return json.loads(subprocess.check_output(["gh", "api", f"repos/{repo}/{path}"], timeout=45))
            except (subprocess.SubprocessError, ValueError):
                if attempt == 3 or not args.wait:
                    raise
                time.sleep(5 * (attempt + 1))

    end = time.monotonic() + 7200
    while not verify(api, args.tag, args.sha, args.current, args.release, args.wait):
        if not args.wait or time.monotonic() >= end:
            sys.exit(f"Missing or pending checks for {args.tag}")
        time.sleep(45)
    print(f"Verified {args.tag} at {args.sha}")


if __name__ == "__main__":
    main()
