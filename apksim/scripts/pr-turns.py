#!/usr/bin/env python3
"""Whose turn is each open pull request? Only reads: it never comments, approves, merges, pushes or starts a run.

  pr-turns.py [--repo OWNER/REPO] [--json]    every open pull request, by whose turn it is, the longest wait first
  pr-turns.py since NUMBER [--repo ...]       what its author changed since an owner last approved, reviewed or commented,
                                              without what main changed meanwhile
  pr-turns.py --self-test

The turns:
  you      an owner decides: a contributor's pull request is reviewed and green, and needs an approval
  agent    an owner's agent acts: review, fix, rebase, rerun or merge
  author   a contributor has something to fix or answer
  ci       required checks are running
  parked   a draft, or stacked on another pull request

It keeps no state and judges no gate itself. The required checks come from main's ruleset, and the approval and the review
from the statuses that outside-approval.py, art-support.py and agent-review.py set, so the list can be up to half an hour behind them.
"""
import argparse
import importlib.util
import json
import os
import re
import subprocess
import sys
import tempfile
from datetime import datetime, timedelta, timezone

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_spec = importlib.util.spec_from_file_location("agent_review", os.path.join(ROOT, "scripts", "agent-review.py"))
review = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(review)

TURNS = {"you": "Your turn: decide", "agent": "An agent's turn", "author": "The author's turn", "ci": "Waiting for CI",
         "parked": "Parked"}
STUCK = timedelta(hours=3)    # three of four runs end within 2.3 hours of the push (60 pull requests, 29 December 2026)
PASSED = ("SUCCESS", "SKIPPED", "NEUTRAL")
LOST = ("CANCELLED", "TIMED_OUT", "STARTUP_FAILURE", "STALE")    # says nothing about the change
DOCS = re.compile(r"(README\.md|docs/.+\.md|website/(docs|pages)/.+\.md)")

QUERY = """query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){
pullRequests(states:OPEN,first:20,after:$after){pageInfo{hasNextPage endCursor} nodes{
number title body url isDraft mergeable baseRefName headRefOid createdAt changedFiles author{login}
files(first:100){nodes{path changeType}}
commits(last:1){nodes{commit{committedDate checkSuites(first:20){nodes{createdAt}} statusCheckRollup{contexts(first:100){pageInfo{hasNextPage} nodes{__typename
... on CheckRun{databaseId name status conclusion completedAt} ... on StatusContext{context state description createdAt}}}}}}}
timelineItems(last:1,itemTypes:[HEAD_REF_FORCE_PUSHED_EVENT]){nodes{... on HeadRefForcePushedEvent{createdAt}}}
comments(last:50){nodes{body createdAt author{login}}}
reviews(last:50){nodes{state submittedAt author{login}}}}}}}"""


def when(text):
    return datetime.fromisoformat(text.replace("Z", "+00:00"))


def login(node):
    return (node.get("author") or {}).get("login")


def visible(text):
    """Text of somebody else's for a terminal: what would move the cursor, colour or reorder it is spelled out."""
    return re.sub(r"[^\n\t\x20-\x7e\xa0-\U0010ffff]|[\u061c\u200e\u200f\u2028-\u202e\u2066-\u2069]",
                  lambda m: f"<U+{ord(m[0]):04X}>", text)


def seen_by_github(commit):
    """When GitHub first saw the commit as somebody's head, or None. A commit's own dates are whatever its author wrote."""
    return min((n["createdAt"] for n in commit["checkSuites"]["nodes"]), default=None)


def contexts_of(pr):
    commit = pr["commits"]["nodes"][0]["commit"]
    return (commit["statusCheckRollup"] or {}).get("contexts") or {"nodes": [], "pageInfo": {"hasNextPage": False}}


def all_passed(pr):
    """Did everything that ran on the head pass, required or not? By run, not by name: two workflows have a job `build`."""
    found = contexts_of(pr)
    return bool(found["nodes"]) and not found["pageInfo"]["hasNextPage"] and all(
        (c["status"] == "COMPLETED" and c["conclusion"] in PASSED) if c["__typename"] == "CheckRun" else c["state"] == "SUCCESS"
        for c in found["nodes"])


def checks_of(pr):
    """({name: (state, when it ended, description)}, does any still run) of the head commit; of several runs with a name, the newest."""
    found, order, running = {}, {}, False
    for c in contexts_of(pr)["nodes"]:
        if c["__typename"] == "CheckRun":
            if c["name"] in ("outside-approval", "art-support", review.CONTEXT):    # these are statuses: a pull request can name a job so
                continue
            done = c["status"] == "COMPLETED"
            name, state, at = c["name"], c["conclusion"] if done else "PENDING", c["completedAt"] if done else None
            running = running or not done
            if order.get(name, -1) > c["databaseId"]:
                continue
            order[name] = c["databaseId"]
            found[name] = (state, at, "")
        else:
            found[c["context"]] = (c["state"], c["createdAt"], c["description"] or "")
    return found, running


def docs_only(paths, policy):
    """Are they all pages of the documentation, none of which only an owner may change?"""
    paths = list(paths)
    return bool(paths) and all(DOCS.fullmatch(p) and not any(review.fnmatch.fnmatchcase(p, o) for o in policy["owner_only"])
                               for p in paths)


def turn(pr, required, policy, now, default="main"):
    """(turn, what to do, since when)."""
    author, owners = login(pr), policy["owners"]
    ours = author in owners
    fixer = "agent" if ours else "author"
    checks, running = checks_of(pr)
    commit = pr["commits"]["nodes"][0]["commit"]
    pushed = max([when(seen_by_github(commit)) if seen_by_github(commit) else min(when(commit["committedDate"]), now),
                  when(pr["createdAt"])] + [when(e["createdAt"]) for e in pr["timelineItems"]["nodes"]])
    # An owner's receipt is a review for the status, not a question to the author.
    said = [(when(c["createdAt"]), login(c)) for c in pr["comments"]["nodes"] if not review.RECEIPT.search(c["body"])]
    said += [(when(r["submittedAt"]), login(r)) for r in pr["reviews"]["nodes"]
             if r["submittedAt"] and r["state"] in ("COMMENTED", "CHANGES_REQUESTED")]
    asked = max((t for t, who in said if who in owners and not ours), default=None)
    answered = max([pushed] + [t for t, who in said if who == author])

    if pr["isDraft"]:
        return "parked", "a draft", pushed
    if pr["baseRefName"] != default:
        return "parked", f"stacked on {pr['baseRefName']}", pushed
    if pr["mergeable"] == "CONFLICTING":
        return fixer, "conflicts with main: rebase", pushed

    gates = [n for n in required if n != "outside-approval"]
    state = {n: checks[n][0] if n in checks else "MISSING" for n in gates}
    ended = max([pushed] + [when(checks[n][1]) for n in gates if n in checks and checks[n][1]])
    approved, _, approval_text = checks.get("outside-approval", ("MISSING", None, ""))
    if approved != "SUCCESS" and asked and asked > answered:
        return "author", "an owner's comment is unanswered", asked

    failed = [n for n in gates if state[n] not in PASSED + LOST + ("PENDING", "EXPECTED", "MISSING")]
    if failed:
        return fixer, f"{', '.join(failed)} failed", ended
    lost = [n for n in gates if state[n] in LOST]
    if lost:
        return "agent", f"{', '.join(lost)} was cancelled or never ran: rerun", ended

    text = checks.get(review.CONTEXT, ("", None, ""))[2].removeprefix("Not required yet. ")
    if text.startswith("Open findings") or "asks for fixes" in text:
        return fixer, text[0].lower() + text[1:], answered
    if not text.startswith("Reviewed "):
        return "agent", f"review it ({text[0].lower() + text[1:] if text else 'no agent-review status yet'})", answered

    waiting = [n for n in gates if state[n] not in PASSED]
    if waiting:
        names = ", ".join(waiting)
        if now - pushed > STUCK:
            return "agent", f"{names} not done long after the push: is a runner off, or a run waiting to be let start?", pushed
        if not running and now - pushed > timedelta(minutes=30):
            return "agent", f"{names} missing and nothing runs: let the workflows start", pushed
        return "ci", names, pushed
    if approved != "SUCCESS":
        if approved == "MISSING":
            return "agent", "no outside-approval status: gh workflow run outside-approval.yml", ended
        return "you", f"approve or answer ({approval_text[0].lower() + approval_text[1:]})", max(ended, answered)
    if pr["mergeable"] != "MERGEABLE":
        return "ci", "GitHub is still working out whether it merges", ended
    return "agent", "merge", ended


def unanswered(pr, owners):
    """A contributor's pull request that no owner has written a word on."""
    return login(pr) not in owners and not pr["isDraft"] and \
        not any(login(n) in owners for n in pr["comments"]["nodes"] + pr["reviews"]["nodes"])


def open_pulls(repo):
    owner, name = repo.split("/")
    after = {}
    while True:
        page = review.query(QUERY, owner=owner, name=name, **after)["pullRequests"]
        yield from page["nodes"]
        if not page["pageInfo"]["hasNextPage"]:
            return
        after = {"after": page["pageInfo"]["endCursor"]}


def required_checks(repo):
    names = [c["context"] for rule in review.approval.get(f"repos/{repo}/rules/branches/main")
             if rule["type"] == "required_status_checks" for c in rule["parameters"]["required_status_checks"]]
    if not names:    # else everything would look green
        sys.exit("main's ruleset names no required checks")
    return names


def policy_of():
    with open(os.path.join(ROOT, ".github", "review-policy.json")) as f:
        return json.load(f)


def rows_of(repo):
    required, policy, now = required_checks(repo), policy_of(), datetime.now(timezone.utc)
    rows = []
    for pr in open_pulls(repo):
        whose, what, since = turn(pr, required, policy, now)
        paths = [f["path"] for f in pr["files"]["nodes"]]
        docs = len(paths) == pr["changedFiles"] and docs_only(paths, policy) and \
            not any(f["changeType"] == "RENAMED" for f in pr["files"]["nodes"])    # from where, this query cannot say
        notes = ["docs only"] if docs else []
        if what == "merge" and not all_passed(pr):
            notes.append("a check that is not required failed or still runs")
        if unanswered(pr, policy["owners"]):
            notes.append("no owner has answered it yet")
        if whose == "you" and not docs and not re.search(r"\bbefore\b", pr["body"] or "", re.I):
            notes.append("shows no before and after")
        if contexts_of(pr)["pageInfo"]["hasNextPage"]:
            notes.append("has more than 100 checks, not all read")
        rows.append({"number": pr["number"], "turn": whose, "do": what, "hours": round((now - since).total_seconds() / 3600, 1),
                     "author": login(pr), "title": pr["title"], "url": pr["url"], "head": pr["headRefOid"], "docs": docs, "all_passed": all_passed(pr), "notes": notes})
    order = list(TURNS)
    return sorted(rows, key=lambda r: (order.index(r["turn"]), -r["hours"]))


def show(rows):
    for whose, heading in TURNS.items():
        mine = [r for r in rows if r["turn"] == whose]
        if mine:
            print(f"\n{heading} ({len(mine)})")
        for r in mine:
            waited = f"{r['hours']:.0f} h" if r["hours"] < 72 else f"{r['hours'] / 24:.0f} d"
            print(f"  #{r['number']:<5} {waited:>5}  {r['do']}{''.join(f' [{n}]' for n in r['notes'])}\n"
                  f"                {r['author']}: {visible(r['title'][:90])}")
    return 0


def git(folder, *args, ok=(0,)):
    p = subprocess.run(["git", "-C", folder, *args], capture_output=True)
    if p.returncode not in ok:
        sys.exit(f"git {args[0]}: {p.stderr.decode(errors='replace').strip()}")
    return p.stdout.decode(errors="replace").strip()


def changed_since(folder, main, old, head):
    """What was done to `old` to make `head`, apart from main's changes: the diff to `head` from what git makes of `old` and
    the main that `head` starts from. Where git found a conflict that diff takes out its markers
    and the side not taken, or is empty when the author took what git left: those files are named too, with their diff from `old`."""
    base = git(folder, "merge-base", main, head)
    tree, *clashes = git(folder, "merge-tree", "--write-tree", "-z", "--name-only", "--no-messages", base, old, ok=(0, 1)).split("\0")
    clashes = [c for c in clashes if c]
    diff = ["diff", "--no-ext-diff", "--no-textconv", "--stat", "--patch"]
    out = git(folder, *diff, tree, head)
    if clashes:
        out += "\n\nConflicts were resolved in these files. Above: against both sides; below: since that look, with main's changes:\n" + "".join(f"  {c}\n" for c in clashes)
        out += git(folder, *diff, old, head, "--", *(f":(literal){c}" for c in clashes))
    return out.strip()


def head_at(moment, pushes, commits):
    """The head when an owner wrote a comment, which names no commit; None when it cannot be told. `pushes`: the force pushes
    as (when, head before), `commits`: the ones there now, both oldest first; a head and a commit are (sha, when GitHub saw it)."""
    later = [before for at, before in pushes if at > moment]
    seen = [sha for sha, at in (later[:1] or commits) if at and at <= moment]
    return seen[-1] if seen else None


def commented(repo, number, owners):
    """The last plain comment of an owner as a look at the pull request: [(when, commit, what)]."""
    owner, name = repo.split("/")
    pr = review.query("""query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){
comments(last:100){nodes{body createdAt author{login}}} commits(last:100){nodes{commit{oid checkSuites(first:20){nodes{createdAt}}}}}
timelineItems(last:100,itemTypes:[HEAD_REF_FORCE_PUSHED_EVENT]){nodes{... on HeadRefForcePushedEvent{createdAt
beforeCommit{oid checkSuites(first:20){nodes{createdAt}}}}}}}}}""", owner=owner, name=name, number=number)["pullRequest"]

    def head(commit):
        return (commit["oid"], seen_by_github(commit)) if commit else (None, None)

    times = [c["createdAt"] for c in pr["comments"]["nodes"] if login(c) in owners and not review.RECEIPT.search(c["body"])]
    sha = head_at(max(times), [(e["createdAt"], head(e["beforeCommit"])) for e in pr["timelineItems"]["nodes"]],
                  [head(c["commit"]) for c in pr["commits"]["nodes"]]) if times else None
    return [(max(times), sha, "commented on, as far as the times tell,")] if sha else []


def since(repo, number):
    owners = policy_of()["owners"]
    pr = json.loads(review.approval.gh(f"repos/{repo}/pulls/{number}").stdout or "{}")
    if "head" not in pr:
        sys.exit(f"#{number}: not found")
    head = pr["head"]["sha"]
    looks = [(r["submitted_at"], r["commit_id"], r["state"].lower().replace("_", " "))
             for r in review.approval.get(f"repos/{repo}/pulls/{number}/reviews?per_page=100")
             if (r.get("user") or {}).get("login") in owners and r.get("submitted_at") and r["commit_id"]]
    for c in review.approval.get(f"repos/{repo}/issues/{number}/comments?per_page=100"):
        receipt = review.parsed(review.RECEIPT, c["body"]) if (c.get("user") or {}).get("login") in owners else None
        if receipt and review.SHA.fullmatch(str(receipt.get("commit"))):
            looks.append((c["created_at"], receipt["commit"], "review posted"))
    # A look that names its commit is worth more than a later comment.
    if not looks and (pr["user"] or {}).get("login") not in owners:
        looks = commented(repo, number, owners)
    if not looks:
        sys.exit(f"#{number}: no owner's look at it can be tied to a commit: read the whole diff (gh pr diff {number})")
    at, old, what = max(looks)
    print(f"#{number}: {what} at {old[:8]} on {at[:10]}, now {head[:8]}")
    if old == head:
        print("Nothing was pushed since.")
        return 0
    with tempfile.TemporaryDirectory() as folder:    # its objects only: nothing of the pull request is checked out or run
        git(folder, "init", "-q", "--bare")
        for key, value in (("url", f"https://github.com/{repo}"), ("promisor", "true"), ("partialclonefilter", "blob:none")):
            git(folder, "config", f"remote.origin.{key}", value)
        git(folder, "fetch", "-q", "--filter=blob:none", "origin", "+refs/heads/main:refs/heads/main", old, head)
        print(visible(changed_since(folder, "refs/heads/main", old, head)) or "Only rebased: the change is the same.")
    return 0


def self_test():
    policy = {"owners": ["owner"], "own_reviews": [], "codex_app": "codex", "owner_only": [".github/*", "website/docs/secret.md"]}
    required = ["linux-smoke", "outside-approval"]
    now = when("2026-01-10T12:00:00Z")

    def at(hours):
        return (now - timedelta(hours=hours)).isoformat()

    def run(state="SUCCESS", number=1, name="linux-smoke"):
        done = state != "PENDING"
        return {"__typename": "CheckRun", "databaseId": number, "name": name, "status": "COMPLETED" if done else "QUEUED",
                "conclusion": state if done else None, "completedAt": at(1) if done else None}

    def status(name, state, text):
        return {"__typename": "StatusContext", "context": name, "state": state, "description": text, "createdAt": at(1)}

    # The texts come from the scripts that set them, so a new wording there fails here.
    def reviewed(comments, enforce=False, files=("a",)):
        got = review.decide("guest", review.reviews_of(comments, "codex"), policy, lambda s: s == "a" * 40, lambda: files)
        state, text = review.shown(got, enforce)
        return status("agent-review", state.upper(), text)

    def receipt(verdict="ready", commit="a" * 40, who="owner", hours=1):
        return {"author": {"__typename": "User", "login": who}, "createdAt": at(hours), "body": review.receipt(commit, verdict, 1, 0, "n")}

    def codex(open_findings):
        state = {"code_review": {"commit_sha": "a" * 40, "has_unresolved_findings": open_findings, "status": "completed"}}
        return {"author": {"__typename": "Bot", "login": "codex"}, "createdAt": at(1),
                "body": f"<!-- codex-pull-request-review-summary -->\n<!-- codex-review-state:v1 {json.dumps(state)} -->"}

    def approval(author, reviews=()):
        state, text = review.approval.decide(author, "new", list(reviews), lambda who: who == "owner")
        return status("outside-approval", state.upper(), text)

    good, waits, passes = reviewed([receipt()]), approval("guest"), approval("owner")

    def pr(checks, author="guest", pushed=2, comments=(), reviews=(), dated=None, **more):
        return {"author": {"login": author}, "isDraft": False, "mergeable": "MERGEABLE", "baseRefName": "main", "createdAt": at(50),
                "timelineItems": {"nodes": []}, "comments": {"nodes": list(comments)}, "reviews": {"nodes": list(reviews)},
                "commits": {"nodes": [{"commit": {"committedDate": at(dated or pushed), "checkSuites": {"nodes": [{"createdAt": at(pushed)}]}, "statusCheckRollup":
                                                  {"contexts": {"nodes": checks, "pageInfo": {"hasNextPage": False}}} if checks else None}}]}, **more}

    def says(who, hours):
        return {"author": {"login": who}, "createdAt": at(hours), "body": "text"}

    def asks(hours):
        return {"author": {"login": "owner"}, "submittedAt": at(hours), "state": "CHANGES_REQUESTED"}

    cases = [
        ("reviewed and green", pr([run(), good, waits]), "you", "approve"),
        ("approved", pr([run(), good, passes]), "agent", "merge"),
        ("the owner's own", pr([run(), good, passes], "owner"), "agent", "merge"),
        ("a skipped check passes", pr([run("SKIPPED"), good, passes]), "agent", "merge"),
        ("no review", pr([run(), reviewed([]), waits]), "agent", "review it"),
        ("no review, enforced", pr([run(), reviewed([], True), waits]), "agent", "review it"),
        ("no statuses", pr([run()]), "agent", "review it"),
        ("review while CI runs", pr([run("PENDING"), reviewed([]), waits]), "agent", "review it"),
        ("review before a push", pr([run(), reviewed([receipt(commit="b" * 40)]), waits]), "agent", "review it"),
        ("Codex's, owner-only file", pr([run(), reviewed([codex(False)], files=(".github/x",)), waits]), "agent", "review it"),
        ("Codex's findings", pr([run(), reviewed([codex(True)]), waits]), "author", "open findings"),
        ("an owner's receipt asks for fixes", pr([run(), reviewed([receipt("fix-first")]), waits]), "author", "asks for fixes"),
        ("the same on the owner's own", pr([run(), reviewed([receipt("fix-first")]), passes], "owner"), "agent", "asks for fixes"),
        ("an owner's question", pr([run(), good, waits], comments=[says("owner", 1)]), "author", "unanswered"),
        ("answered by a comment", pr([run(), good, waits], comments=[says("owner", 1.5), says("guest", 1)]), "you", "approve"),
        ("answered by a push", pr([run(), good, waits], comments=[says("owner", 3)]), "you", "approve"),
        ("somebody else's comment", pr([run(), good, waits], comments=[says("other", 1)]), "you", "approve"),
        ("an owner's receipt is no question", pr([run(), good, waits], comments=[receipt()]), "you", "approve"),
        ("changes asked for", pr([run(), good, waits], reviews=[asks(1)]), "author", "unanswered"),
        ("a comment after the approval", pr([run(), good, passes], comments=[says("owner", 1)]), "agent", "merge"),
        ("a failed check", pr([run("FAILURE"), good, waits]), "author", "failed"),
        ("a failed check of the owner's own", pr([run("FAILURE"), good, passes], "owner"), "agent", "failed"),
        ("run again since", pr([run("SUCCESS", 2), run("FAILURE", 1), good, passes]), "agent", "merge"),
        ("an unknown conclusion is no pass", pr([run("NEW_WORD"), good, passes]), "author", "failed"),
        ("cancelled", pr([run("CANCELLED"), good, waits]), "agent", "rerun"),
        ("running", pr([run("PENDING"), good, waits]), "ci", "linux-smoke"),
        ("its legs run, it is not there yet", pr([run("PENDING", name="linux (app)"), good, waits]), "ci", "linux-smoke"),
        ("never started", pr([good, waits]), "agent", "let the workflows start"),
        ("stuck", pr([run("PENDING"), good, waits], pushed=9), "agent", "is a runner off"),
        ("no approval status", pr([run(), good]), "agent", "outside-approval.yml"),
        ("conflicts", pr([run(), good, waits], mergeable="CONFLICTING"), "author", "rebase"),
        ("GitHub does not know yet", pr([run(), good, passes], mergeable="UNKNOWN"), "ci", "GitHub"),
        ("a draft", pr([run()], isDraft=True), "parked", "draft"),
        ("stacked", pr([run()], baseRefName="topic"), "parked", "topic"),
        ("a commit dated in the future", pr([run(), good, waits], dated=-99, comments=[says("owner", 1)]), "author", "unanswered"),
        ("a job named as the approval", pr([run(), good, run(name="outside-approval")]), "agent", "outside-approval.yml"),
        ("a deleted account", {**pr([run(), good, waits]), "author": None}, "you", "approve"),
        ("no checks at all", pr([], pushed=9), "agent", "review it"),
    ]
    results = []
    for name, given, whose, words in cases:
        got = turn(given, required, policy, now)
        results.append((name, got[:2], got[0] == whose and words in got[1]))
    for name, paths, want in [
            ("pages", ["README.md", "docs/a.md", "docs/internals/b.md", "website/docs/c.md"], True), ("no files", [], False),
            ("a page and code", ["docs/a.md", "scripts/a.py"], False), ("a script in docs", ["docs/a.py"], False),
            ("an owner's page", ["website/docs/secret.md"], False), ("agent instructions", ["AGENTS.md"], False),
            ("a page elsewhere", ["skills/x/README.md"], False)]:
        results.append((f"docs only: {name}", paths, docs_only(paths, policy) == want))

    commits = [("a", "1"), ("b", "4"), ("unseen", None)]
    for name, moment, pushes, want in [
            ("after the last push", "5", [("3", ("x", "1"))], "b"), ("before a push", "3", [], "a"),
            ("before a force push", "2", [("3", ("x", "1")), ("4", ("y", "3"))], "x"),
            ("before a push that was replaced", "2", [("4", ("y", "3"))], None),
            ("before a push of a commit GitHub never ran", "2", [("4", ("y", None))], None), ("before every commit", "0", [], None)]:
        got = head_at(moment, pushes, commits)
        results.append((f"commented {name}", got, got == want))
    for name, checks, want in [
            ("all", [run(), good], True), ("none", [], False), ("one runs", [run(), run("PENDING", name="x")], False),
            ("a failed job with the name of a skipped one", [run("SKIPPED", 2, "build"), run("FAILURE", 1, "build")], False),
            ("a waiting status", [run(), waits], False)]:
        results.append((f"all passed: {name}", "", all_passed(pr(checks)) == want))
    shown = visible("evil()\x1b[2K\r+# fine\u202e\x9b\tok é\n")
    results.append(("control characters", shown, shown == "evil()<U+001B>[2K<U+000D>+# fine<U+202E><U+009B>\tok é\n"))
    results.append(("nobody answered", "", unanswered(pr([]), ["owner"]) and not unanswered(pr([], comments=[says("owner", 1)]), ["owner"])
                    and not unanswered(pr([], "owner"), ["owner"])))

    with tempfile.TemporaryDirectory() as d:
        def commit(on, **files):
            git(d, "checkout", "-q", "--detach", on)
            for name, text in files.items():
                if text is None:
                    os.remove(os.path.join(d, name))
                    continue
                with open(os.path.join(d, name), "w") as f:
                    f.write(text)
            git(d, "add", "-A")
            git(d, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
                "commit", "-q", "-m", "c")
            return git(d, "rev-parse", "HEAD")
        git(d, "init", "-q")
        git(d, "-c", "user.name=t", "-c", "user.email=t@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null",
            "commit", "-q", "--allow-empty", "-m", "root")
        first = commit("HEAD", a="1\n", b="1\n")
        main = commit(first, a="2\n")
        old = commit(first, b="mine\n")
        rebased, edited = commit(main, b="mine\n"), commit(main, b="mine\n", c="new\n")
        clash = commit(first, a="mine\n")
        results.append(("since: only rebased", "", changed_since(d, main, old, rebased) == ""))
        diff = changed_since(d, main, old, edited)
        results.append(("since: an edit, without main's", "", "+new" in diff and "a/a" not in diff and "a/b" not in diff))
        results.append(("since: a resolved conflict", "", "+both" in changed_since(d, main, clash, commit(main, a="both\n"))))
        kept = changed_since(d, main, clash, commit(main, a="mine\n"))
        results.append(("since: the author's side kept, main's line dropped", "", "\n-2\n" in kept and "Conflicts were resolved" in kept))
        odd = 'q"x\ty'
        with_odd = commit(first, **{odd: "1\n"})
        without = commit(with_odd, **{odd: None})
        got = changed_since(d, without, commit(with_odd, **{odd: "2\n"}), commit(without, **{odd: "3\n"}))
        results.append(("since: a conflicted file with an odd name", "", f"\n  {odd}\n" in got + "\n" and "-2\n+3" in got.split("Conflicts were")[1]))
        gone, main2 = commit(first, a=None), commit(first, a=None)
        for name, got in [("main's side taken", changed_since(d, main, clash, commit(main, b="2\n"))),
                          ("a removal dropped", changed_since(d, main, gone, commit(main, b="2\n"))),
                          ("a file main removed kept", changed_since(d, main2, clash, commit(main2, a="mine\n", b="2\n")))]:
            results.append((f"since: {name}", "", "Conflicts were resolved" in got and "\n  a\n" in got + "\n"))
    for name, got, ok in results:
        print(f"{'ok' if ok else 'FAIL'}: {name}: {got}")
    return 0 if all(ok for _, _, ok in results) else 1


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", nargs="?", choices=["since"])
    parser.add_argument("number", nargs="?", type=int)
    parser.add_argument("--repo", default="aglose/apksim")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    if args.command and args.number is None:
        parser.error("since: which pull request?")
    try:
        if args.command:
            sys.exit(since(args.repo, args.number))
        found = rows_of(args.repo)
    except review.Unknown as e:
        sys.exit(f"GitHub did not answer: {e}")
    if args.json:
        print(json.dumps(found, indent=1))
    else:
        show(found)
