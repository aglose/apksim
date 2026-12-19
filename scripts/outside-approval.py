#!/usr/bin/env python3
"""The `outside-approval` commit status: a pull request whose author cannot write to the repository needs an approval.

GitHub's own approval count applies to every author alike, so this is a status the ruleset for main requires instead.
It passes when the author has write access, and otherwise once somebody with write access has approved the pull
request's current head (a later push needs a new approval) and nobody with write access still asks for changes.

Every run looks at every open pull request, so no run depends on what triggered it. It reads only GitHub's API, never
a pull request's code. Run by .github/workflows/outside-approval.yml.

  outside-approval.py OWNER/REPO [--dry-run]    --dry-run prints the statuses and sets none
  outside-approval.py --self-test
"""
import json
import subprocess
import sys

CONTEXT = "outside-approval"
DECISIVE = ("APPROVED", "CHANGES_REQUESTED", "DISMISSED")   # a later plain comment does not withdraw an approval


def decide(author, head, reviews, can_write):
    """(state, description) for one pull request; `reviews` oldest first, `can_write` a function of a login."""
    if author and can_write(author):
        return "success", "The author has write access"
    latest = {}
    for r in reviews:
        login = (r.get("user") or {}).get("login")
        if login and login != author and r["state"] in DECISIVE:
            latest[login] = r
    latest = {login: r for login, r in latest.items() if can_write(login)}
    blocking = sorted(l for l, r in latest.items() if r["state"] == "CHANGES_REQUESTED")
    if blocking:
        return "pending", f"Changes requested by {blocking[0]}"
    approvals = {l: r for l, r in latest.items() if r["state"] == "APPROVED"}
    current = sorted(l for l, r in approvals.items() if r["commit_id"] == head)
    if current:
        return "success", f"Approved by {current[0]}"
    if approvals:
        return "pending", "New commits since the approval: needs another"
    return "pending", "Outside contribution: needs an approval from a collaborator"


def combine(results):
    """One commit can be the head of several pull requests but has one status: it passes when they all do."""
    return next((r for r in results if r[0] != "success"), results[0])


def gh(*args):
    return subprocess.run(["gh", "api", *args], capture_output=True, text=True)


def get(path):
    """Every page of a list."""
    p = gh("--paginate", path, "--jq", ".[]")
    if p.returncode:
        sys.exit(f"{path}: {p.stderr.strip()}")
    return [json.loads(line) for line in p.stdout.splitlines() if line.strip()]


def main(repo, dry_run):
    known = {}

    def can_write(login):
        if login not in known:
            p = gh(f"repos/{repo}/collaborators/{login}/permission", "--jq", ".permission")
            if p.returncode and "HTTP 404" not in p.stderr:
                sys.exit(f"permission of {login}: {p.stderr.strip()}")
            # GitHub reports maintain as write, and triage as read.
            known[login] = not p.returncode and p.stdout.strip() in ("admin", "write")
        return known[login]

    heads = {}
    for pr in get(f"repos/{repo}/pulls?state=open&per_page=100"):
        author, head = (pr.get("user") or {}).get("login"), pr["head"]["sha"]
        outside = not (author and can_write(author))
        reviews = get(f"repos/{repo}/pulls/{pr['number']}/reviews?per_page=100") if outside else []
        result = decide(author, head, reviews, can_write)
        print(f"#{pr['number']} {head[:8]} by {author}: {result[0]}: {result[1]}")
        heads.setdefault(head, []).append(result)
    failed = False
    for head, results in heads.items():
        state, description = combine(results)
        # Newest first. GitHub keeps at most 1000 statuses per commit and context: set only what changed.
        old = next((s for s in get(f"repos/{repo}/commits/{head}/statuses?per_page=100") if s["context"] == CONTEXT), {})
        if dry_run or (old.get("state"), old.get("description")) == (state, description):
            continue
        p = gh("-X", "POST", f"repos/{repo}/statuses/{head}", "-f", f"state={state}", "-f", f"context={CONTEXT}",
               "-f", f"description={description}")
        if p.returncode:
            print(f"{head[:8]}: {p.stderr.strip()}", file=sys.stderr)
            failed = True
    return 1 if failed else 0


def self_test():
    def review(login, state, commit="new"):
        return {"user": {"login": login} if login else None, "state": state, "commit_id": commit}

    cases = [
        ("a collaborator needs none", "owner", [], "success"),
        ("an outsider waits", "guest", [], "pending"),
        ("a deleted account waits", None, [], "pending"),
        ("approved", "guest", [review("owner", "APPROVED")], "success"),
        ("an outsider's approval does not count", "guest", [review("other", "APPROVED")], "pending"),
        ("a deleted reviewer's does not count", "guest", [review(None, "APPROVED")], "pending"),
        ("a push after the approval", "guest", [review("owner", "APPROVED", "old")], "pending"),
        ("approved again after the push", "guest",
         [review("owner", "APPROVED", "old"), review("owner", "APPROVED")], "success"),
        ("a comment keeps the approval", "guest",
         [review("owner", "APPROVED"), review("owner", "COMMENTED")], "success"),
        ("dismissed", "guest", [review("owner", "APPROVED"), review("owner", "DISMISSED")], "pending"),
        ("another collaborator asks for changes", "guest",
         [review("writer", "CHANGES_REQUESTED", "old"), review("owner", "APPROVED")], "pending"),
        ("changes asked for, then approved", "guest",
         [review("owner", "CHANGES_REQUESTED", "old"), review("owner", "APPROVED")], "success"),
        ("an outsider cannot block", "guest",
         [review("other", "CHANGES_REQUESTED"), review("owner", "APPROVED")], "success"),
    ]
    bad = 0
    for name, author, reviews, want in cases:
        got = decide(author, "new", reviews, lambda login: login in ("owner", "writer"))
        bad += got[0] != want
        print(f"{'ok' if got[0] == want else 'FAIL'}: {name}: {got}")
    shared = combine([("success", "a"), ("pending", "b")])
    bad += shared[0] != "pending"
    print(f"{'ok' if shared[0] == 'pending' else 'FAIL'}: one commit, two pull requests: {shared}")
    return 1 if bad else 0


if __name__ == "__main__":
    argv = sys.argv[1:]
    if argv == ["--self-test"]:
        sys.exit(self_test())
    names = [a for a in argv if a != "--dry-run"]
    if len(names) != 1 or names[0].startswith("-"):
        sys.exit(__doc__)
    sys.exit(main(names[0], "--dry-run" in argv))
