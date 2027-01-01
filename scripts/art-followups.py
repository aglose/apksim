"""Open one tracking issue per art-later PR, including PRs merged before the label event ran."""
import json
import re
import subprocess
import sys


def api(path, *args):
    result = subprocess.run(["gh", "api", path, *args], capture_output=True, text=True)
    if result.returncode:
        if not args and re.search(r"\(HTTP (404|410)\)", result.stderr):
            return None
        sys.exit(result.stderr)
    return json.loads(result.stdout)


def track(repo, dry_run=False, request=api):
    root = f"repos/{repo}/issues"
    pages = request(f"{root}?labels=art-later&state=all&per_page=100", "--paginate", "--slurp")
    items = [item for page in pages for item in page]
    # Use the issues endpoint, not the search index. Closed trackers also count on a retry.
    tracked = set()
    for issue in items:
        if "pull_request" not in issue and issue["user"]["login"] == "github-actions[bot]":
            tracked.update(re.findall(r"<!-- art-later-pr:([0-9]+) -->", issue["body"] or ""))
    for pr in items:
        if "pull_request" not in pr or (pr["state"] == "closed" and not pr["pull_request"].get("merged_at")):
            continue
        n = pr["number"]
        if str(n) in tracked:
            continue
        # Reuse a specific issue, never an incidental reference or a PR number.
        ref = re.search(r"(?im)^ART follow-up: #([1-9][0-9]{0,9})[ \t]*\r?$", pr["body"] or "")
        if ref:
            number = ref[1]
            issue = request(f"{root}/{number}")
            if issue and "pull_request" not in issue:
                print(f"#{n} already tracked by #{number}")
                continue
        title = f"ART: follow up on deferred support in #{n}"
        body = (f"<!-- art-later-pr:{n} -->\nA maintainer deferred ART support in #{n}. "
                "Compare the affected behavior on ART and the default engine. Implement the missing behavior, "
                "exercise it on both engines and remove any corresponding expected failures before closing this issue.")
        if dry_run:
            print(f"Would create {title}")
        else:
            created = request(root, "-f", f"title={title}", "-f", f"body={body}", "-f", "labels[]=art-later")
            print(f"#{n} tracked by #{created['number']}")


if __name__ == "__main__":
    if len(sys.argv) not in (2, 3) or sys.argv[2:] not in ([], ["--dry-run"]):
        sys.exit("art-followups.py OWNER/REPO [--dry-run]")
    track(sys.argv[1], len(sys.argv) == 3)
