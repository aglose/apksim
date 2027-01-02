#!/usr/bin/env python3
"""Verify that the repository root's scripts/ directory holds only repository-wide tools.

Android-specific scripts belong under apksim/scripts/, and iOS-specific scripts under ipasim/scripts/.
Keeping this allowlist stops rebases or merges from silently stranding new Android scripts at the root.
"""
import os
import subprocess
import sys

APKSIM_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_ROOT = os.path.dirname(APKSIM_ROOT)
ROOT_SCRIPTS = os.path.join(REPO_ROOT, "scripts")

ALLOWED = {
    "agent-review.py",
    "app_targets.py",
    "appsim-cli-check.py",
    "appsim.py",
    "art-followups-check.py",
    "art-followups.py",
    "art-support.py",
    "docs-site.py",
    "drive.py",
    "hooks",
    "issue-claims-check.mjs",
    "issue-claims.mjs",
    "launch-both-check.py",
    "launch-both.py",
    "main-triage-check.py",
    "main-triage.py",
    "outside-approval.py",
    "pr-merge-docs.py",
    "pr-turns.py",
}
IGNORED = {"__pycache__", ".DS_Store"}


def root_script_entries():
    git_probe = subprocess.run(
        ["git", "-C", REPO_ROOT, "ls-files", "-z", "--", "scripts"],
        capture_output=True,
    )
    if git_probe.returncode == 0 and git_probe.stdout:
        entries = set()
        for raw in git_probe.stdout.decode("utf-8", errors="replace").split("\0"):
            if not raw.startswith("scripts/"):
                continue
            rest = raw[len("scripts/"):]
            top = rest.split("/", 1)[0]
            if top and top not in IGNORED:
                entries.add(top)
        return entries
    if not os.path.isdir(ROOT_SCRIPTS):
        sys.exit(f"missing {ROOT_SCRIPTS}")
    return {name for name in os.listdir(ROOT_SCRIPTS) if name not in IGNORED}


def main():
    entries = root_script_entries()
    extra = sorted(entries - ALLOWED)
    missing = sorted(ALLOWED - entries)
    if extra or missing:
        if extra:
            print("unexpected entries in root scripts/ (move Android scripts to apksim/scripts/ or list repo-wide tools in apksim/scripts/check-root-scripts.py):", file=sys.stderr)
            for name in extra:
                print(f"  + scripts/{name}", file=sys.stderr)
        if missing:
            print("listed root scripts/ entries missing:", file=sys.stderr)
            for name in missing:
                print(f"  - scripts/{name}", file=sys.stderr)
        sys.exit(1)
    print(f"root scripts/ ok ({len(entries)} repository-wide entries)")


if __name__ == "__main__":
    main()
