#!/usr/bin/env python3
"""Read-only main failure selection. Only --notify can send a webhook, with workflow name and run id alone."""
import concurrent.futures
import json
import os
import subprocess
import sys
import urllib.request

REPO = "aglose/apksim"
WATCH = ("ci", "startup-gate", "release", "main-commits", "docs", "corpus", "windows-wrapper")
GATES = {"linux-smoke", "linux-smoke-arm64", "release-checks"}
BAD = {"failure", "timed_out", "startup_failure", "action_required"}
# Not mac-native, though no pull request needs it: a release tag does, and each of main's runs had failed in it for seven hours when 0.112.0 was tagged.
ADVISORY = {"test-cpu-gate", "visual-diff", "linux-flutter", "flutter-apk", "build-arm64"}


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", f"repos/{REPO}/{path}"], timeout=30))


def decisive(rows):
    return [r for r in rows if r["status"] == "completed" and r["conclusion"] in BAD | {"success"}]


def failures(run):
    data = api(f"actions/runs/{run['id']}/jobs?filter=latest&per_page=100")
    if data["total_count"] != len(data["jobs"]):
        raise ValueError("incomplete job list")
    bad = [j for j in data["jobs"] if j["conclusion"] not in ("success", "skipped", "neutral")]
    roots = [j for j in bad if j["name"] not in GATES]
    return roots or bad


def classify(workflow, jobs):
    failed = [j for j in jobs if j["conclusion"] == "failure"]
    if not failed:
        if jobs and all(j["conclusion"] == "cancelled" and any(
                "not acquired by Runner of type hosted" in a.get("message", "")
                for a in api(f"check-runs/{j['id']}/annotations")) for j in jobs):
            return "runner capacity"
        return "needs inspection"
    if workflow == "main-commits" or any(j["name"] == "changes" for j in failed):
        return "privacy or policy"
    if workflow == "ci" and len(failed) == len(jobs) and all(j["name"] in ADVISORY or j["name"].startswith("linux-arm64 (") for j in failed):
        return "advisory"
    if workflow == "startup-gate":
        return "performance or Mac setup"
    if workflow in ("release", "docs"):
        return "packaging or deployment"
    return "check failure"


def signature(jobs):
    return sorted((j["name"], s["name"]) for j in jobs if j["conclusion"] == "failure"
                  for s in j.get("steps", []) if s["conclusion"] == "failure")


def inspect(workflow, trigger=None):
    # Read each workflow separately. A busy workflow can fill the entire repository-wide results page.
    query = f"actions/workflows/{workflow}.yml/runs?branch=main&per_page=50"
    rows = api(query)["workflow_runs"]
    runs = decisive([r for r in rows if r["event"] in ("push", "schedule", "workflow_run")])
    if not runs:
        return {"workflow": workflow, "state": "unverified"}
    run = runs[0]
    if run["conclusion"] == "success":
        return None
    if trigger and (run["id"], run["run_attempt"]) != trigger:
        return None
    jobs = failures(run)
    kind = classify(workflow, jobs)
    # Delivery deduplication uses the run id at the receiver. Two pushes can break the very
    # same step for different reasons. Leave advisory-only incidents to the scheduled sweep.
    if trigger and kind in ("runner capacity", "advisory"):
        return None
    return {"workflow": workflow, "state": kind, "run": run["id"], "attempt": run["run_attempt"],
            "sha": run["head_sha"][:12], "jobs": [j["name"][:70] for j in jobs[:6]],
            "failed_steps": [s[:90] for _, s in signature(jobs)[:5]],
            "last_green": next((r["head_sha"][:12] for r in runs if r["conclusion"] == "success"), None)}


def notify():
    with open(os.environ["GITHUB_EVENT_PATH"]) as f:
        run = json.load(f)["workflow_run"]
    name = run["name"]
    if (name not in WATCH or run["head_branch"] != "main" or run["event"] != "push"
            or run["head_repository"]["full_name"] != REPO or run["conclusion"] not in BAD):
        return
    alert = inspect(name, (run["id"], run["run_attempt"]))
    if not alert or "run" not in alert:
        print("Superseded, advisory or handled by the capacity retry workflow")
        return
    print("Triage:", name, alert["state"])
    url = os.environ.get("MAIN_TRIAGE_URL")
    if not url:
        print("::warning::No webhook configured. Scheduled triage will pick this up.")
        return
    body = json.dumps({"workflow": name, "run": str(run["id"])}).encode()
    try:
        with urllib.request.urlopen(urllib.request.Request(url, body, {"Content-Type": "application/json"}), timeout=15) as r:
            if not 200 <= r.status < 300:
                sys.exit("Triage delivery failed")
    except (OSError, ValueError):
        sys.exit("Triage delivery failed. Check the environment secret and scheduled fallback.")


if __name__ == "__main__":
    if sys.argv[1:] == ["--notify"]:
        notify()
    elif sys.argv[1:] in ([], ["--ci-only"]):
        with concurrent.futures.ThreadPoolExecutor(3) as pool:
            reports = [x for x in pool.map(inspect, WATCH) if x]
            if sys.argv[1:]:
                reports = [r for r in reports if r["state"] not in ("advisory", "runner capacity")]
        print(json.dumps(reports) if reports else "No actionable failures in monitored main workflows.")
    else:
        sys.exit("usage: main-triage.py [--ci-only | --notify]")
