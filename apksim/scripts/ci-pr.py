"""Pick Linux legs for narrow PRs. By default measure the subset against the full run."""
import datetime
import json
import os
import re
import subprocess
import sys

LEGS = "app timing serve replay crawl sweep suites options tools".split()
# A failed sign-in replay on a change to crossapp-check.py showed up only on the first attempt.
# Keep replay for every selection, including changes to the checks themselves.
REQUIRED = {"app", "suites", "replay"}
# Every subset keeps the whole device suite, app smoke, observer and the separate minified/Wear job.
RULES = {
    r"runtime/src/main/java/dev/apksim/(ble|health|wear|camera)/(?!ShadowSimPackageManager\.)\w+\.java": "options",
    r"runtime/src/main/java/dev/apksim/skin/\w+\.java": "serve",
    r"runtime/src/main/java/dev/apksim/rec/\w+\.java": "sweep options",
    r"testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/\w+Test\.kt": "options tools",
    r"testapks/wearapp/src/(main|androidTest)/.*\.(kt|xml)": "options",
    r"scripts/health-services-check\.sh": "options",
    r"runtime/src/main/java/dev/apksim/(AdbShell|Dumpsys|ShadowSimUiAutomation|LiveInstrumentation)\.java": "tools options",
    r"scripts/(adb|crossapp)-check\.py": "tools",
    r"testapks/composeapp/uiserver/src/main/java/dev/apksim/uiserver/UiServer\.java": "tools options",
    r"runtime/src/main/java/dev/apksim/(WearHome|WearTiles|Sensors|TimeZones|SystemFeatures)\.java": "timing options",
    r"runtime/src/main/resources/dev/apksim/serve/(serve|trace-viewer)\.html": "serve",
    r"scripts/(crawl|crawl-select|pr-evidence)\.py": "crawl sweep tools",
    r"scripts/(replay-adb|replay-adb-check)\.py": "",
    r"scripts/(slot|apk-cache|network)-check\.sh": "tools",
    r"scripts/(ui-inspect|agent-controls|compat)-check\.py": "options",
    r"scripts/(instrument|capacity|suites|appmap|health-store|recording-isolation|crawl-data)-check\.py": "",
    r"scripts/(rec|recording|journey-start|scene|bisect-rec)-check\.py": "sweep",
    r"scripts/(webview|permission-request|picture)-check\.py": "options",
    r"runtime/src/main/java/dev/apksim/webview/(PageScripts|PageTree)\.java": "options crawl sweep",
    r"runtime/src/main/java/dev/apksim/(TestActivities|ActivityResults|ShadowSimBroadcastReceiver|ShadowSimActivityManager|ShadowSimWindowManagerImpl|AdbLog)\.java": "options tools",
    r"runtime/src/main/java/dev/apksim/(MediaStoreProvider|DocumentChooser|ShadowSimImagesMedia)\.java": "tools options",
    r"runtime/src/main/java/dev/apksim/(Replay|ReplayPlan|Journey|FlightRecorder)\.java": "sweep options serve",
    r"scripts/(swipe|drag|video|viewport|still-frame|input-merge)-check\.py": "timing",
    r"scripts/(serve|serve-audio|serve-link|serve-skin|serve-standby|inspector|share)-check\.py": "serve",
    r"scripts/(scene-check\.sh|journey-check\.py|replay-check\.py)": "",
    r"scripts/(crawl|pr-evidence)-check\.py": "crawl sweep",
    r"scripts/(ble-check\.py|wear(-home|-tile|-weather)?-check\.sh)": "",
}


def subset(paths):
    keep = REQUIRED.copy()
    matched = False
    for path in paths:
        path = path.removeprefix("apksim/")
        if path.startswith(("docs/", "website/")) or path in {"README.md", "AGENTS.md"}:
            continue
        for pattern, extra in RULES.items():
            if re.fullmatch(pattern, path):
                keep.update(extra.split())
                matched = True
                break
        else:
            return LEGS
    return [leg for leg in LEGS if leg in keep] if matched else LEGS


def api(path):
    return json.loads(subprocess.check_output(["gh", "api", "repos/" + os.environ["GITHUB_REPOSITORY"]
                                               + "/actions/" + path], timeout=12))


def healthy():
    # A queued push or a coalesced cancellation does not clear a failure.
    for workflow in ("ci", "startup-gate", "release", "main-commits"):
        runs = api(f"workflows/{workflow}.yml/runs?branch=main&event=push&per_page=30")["workflow_runs"]
        last = next((r for r in runs if r["status"] == "completed" and r["conclusion"] != "cancelled"), None)
        if not last or last["conclusion"] != "success":
            return False
    return True


def plan():
    env = os.environ
    proposed = actual = LEGS
    if env["GITHUB_EVENT_NAME"] == "pull_request":
        files = subprocess.check_output(["git", "diff", "--name-only", "--no-renames", "-z",
                                         env["BASE"] + "..." + env["HEAD_SHA"]])
        proposed = subset(os.fsdecode(files).rstrip("\0").split("\0"))
        # Re-running all jobs after a health change must recover full coverage even if main turns green again.
        if (proposed != LEGS and env.get("INTERNAL") == "true" and env.get("FAST_PR_MODE") == "enabled"
                and env.get("GITHUB_RUN_ATTEMPT") == "1"):
            try:
                if healthy():
                    actual = proposed
            except (ValueError, KeyError, OSError, subprocess.SubprocessError):
                print("::warning::Could not verify main, running all legs")
    with open(env["GITHUB_OUTPUT"], "a") as out:
        print("pilot=" + str(proposed != LEGS).lower(), file=out)
        print("legs=" + json.dumps(actual), file=out)
        print("proposed=" + json.dumps(proposed), file=out)


def comparison(jobs, proposed, actual):
    def finished(names):
        rows = [j for j in jobs if j["name"] in names]
        if len(rows) != len(names) or {j["name"] for j in rows} != names:
            return "incomplete"
        if any(j["conclusion"] != "success" for j in rows):
            return "not green"
        return max(j["completed_at"] for j in rows)

    common = {"build", "minified", "changes", "instrument-checks", "quick-checks", "linux-minified"}
    if os.environ.get("AFFECTED") == "true":
        common.add("affected")
    trial = finished(common | {f"linux ({leg})" for leg in proposed})
    full = finished(common | {f"linux ({leg})" for leg in actual})
    result = "incomplete"
    if trial.endswith("Z"):
        if full == "not green":
            result = "MISSED FAILURE"
        elif full.endswith("Z"):
            def stamp(t):
                return datetime.datetime.fromisoformat(t.replace("Z", "+00:00"))
            result = f"{int((stamp(full) - stamp(trial)).total_seconds())}s earlier"
    elif trial == "not green":
        result = "subset also blocked"
    return f"Linux pilot ({', '.join(proposed)}): {result}. Subset {trial}, full {full}."


def report():
    legs, proposed = map(json.loads, (os.environ["LEGS"], os.environ["PROPOSED"]))
    if legs != LEGS:
        # Keep this guard independent of the variable, which may change during the run.
        if legs != proposed or not healthy():
            sys.exit("Main health changed or selection invalid. Run the full workflow again.")
        msg = "Reduced Linux matrix: " + ", ".join(legs)
    else:
        try:
            jobs = api("runs/" + os.environ["GITHUB_RUN_ID"] + "/jobs?filter=latest&per_page=100")["jobs"]
            msg = comparison(jobs, proposed, legs)
        except (ValueError, KeyError, OSError, subprocess.SubprocessError):
            msg = "Linux pilot comparison unavailable"
    print(msg)
    with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as out:
        print(msg, file=out)


if __name__ == "__main__":
    if sys.argv[1] == "all":
        print(*LEGS, sep="\n")
    elif sys.argv[1] == "plan":
        plan()
    elif sys.argv[1] == "report":
        report()
    else:
        sys.exit("expected all, plan or report")
