#!/usr/bin/env python3
"""The `agent-review` commit status: somebody's agent has reviewed this version of a pull request, and nothing serious is open.

It passes on a receipt, a pull request comment that `post` writes, or on a review by Codex's GitHub app, when the pull
request's change is still the one that was reviewed (a rebase that leaves the diff alone keeps it). Whose reviews
count is in .github/review-policy.json:
  owners       count for every pull request, and an owner's `fix-first` holds it until an owner posts `ready`
  own_reviews  contributors whose receipts count for their own pull requests
  codex_app    the login of Codex's app; it counts for every pull request
  owner_only   files for which only an owner's receipt counts (as fnmatch patterns; `*` matches `/` too)
  enforce      false: the status always passes, and says what it would have waited for
A receipt proves who posted it and for which commit, not how the review was done: hence the short lists.

It reads only GitHub's API, never a pull request's code. Run by .github/workflows/agent-review.yml from main's copy.

  agent-review.py check OWNER/REPO [--dry-run]    every open pull request; --dry-run prints the statuses and sets none
  agent-review.py post NUMBER --commit SHA --verdict ready|fix-first --found N --left N --notes FILE [--repo OWNER/REPO] [--dry-run]
      --commit: the full SHA of the current head, which the verdict is about, with the fixes made after the review
      --left:   findings not fixed; the notes say why for each. `ready` means that none of them is serious
      --notes:  Markdown (- for stdin): what was reviewed, what was found, and whether it fits the project's scope
  agent-review.py --self-test
"""
import argparse
import fnmatch
import hashlib
import importlib.util
import json
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_spec = importlib.util.spec_from_file_location("outside_approval", os.path.join(ROOT, "scripts", "outside-approval.py"))
approval = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(approval)

CONTEXT = "agent-review"
RECEIPT = re.compile(r"\A<!-- apksim-review:v1 (\{[^\n]*\}) -->")    # only at the start: a quoted receipt is not one
CODEX = re.compile(r"^<!-- codex-review-state:v1 (\{[^\n]*\}) -->$", re.M)
SHA = re.compile(r"[0-9a-f]{40}")
MOST_FILES = 3000    # GitHub lists no more of a pull request's files

# The newest 100 comments of each: a review that has scrolled out of them has to be posted again.
QUERY = """query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){
pullRequests(states:OPEN,first:25,after:$after){pageInfo{hasNextPage endCursor} nodes{
number baseRefName headRefOid author{login}
commits(last:1){nodes{commit{status{context(name:"agent-review"){state description}}}}}
comments(last:100){nodes{body author{__typename login} editor{login}}}}}}}"""


def parsed(pattern, body):
    m = pattern.search(body.replace("\r\n", "\n"))
    try:
        found = json.loads(m.group(1)) if m else None
    except ValueError:
        return None
    return found if isinstance(found, dict) else None


def reviews_of(comments, codex_app):
    """The reviews among a pull request's comments, oldest first: {by, codex, commit, verdict}."""
    out = []
    for c in comments:
        author, editor = c.get("author") or {}, c.get("editor") or {}
        login = author.get("login")
        # Whoever can write to the repository can edit another's comment: then it is no longer its author's word.
        if not login or editor.get("login", login) != login:
            continue
        if author["__typename"] == "Bot":
            state = parsed(CODEX, c["body"]) if login == codex_app else None
            code = (state or {}).get("code_review")
            if not isinstance(code, dict) or code.get("status") != "completed":
                continue
            commit = code.get("commit_sha")
            verdict = "ready" if code.get("has_unresolved_findings") is False else "fix-first"
        else:
            receipt = parsed(RECEIPT, c["body"]) or {}
            commit, verdict = receipt.get("commit"), receipt.get("verdict")
        if isinstance(commit, str) and SHA.fullmatch(commit) and verdict in ("ready", "fix-first"):
            out.append({"by": login, "codex": author["__typename"] == "Bot", "commit": commit, "verdict": verdict})
    return out


def decide(author, reviews, policy, same_change, files):
    """(state, description). `same_change(sha)`: is the change still what it was at that commit; `files()`: its files,
    or None when GitHub does not list them all. Both cost requests, so they are asked only when they matter."""
    def latest(wanted):
        return list({r["by"]: r for r in reviews if wanted(r)}.values())    # dict keeps the last of each reviewer

    owners = latest(lambda r: not r["codex"] and r["by"] in policy["owners"])
    held = [r for r in owners if r["verdict"] == "fix-first"]
    if held:
        return "pending", f"{held[0]['by']}'s review asks for fixes first"
    for r in owners:
        if same_change(r["commit"]):
            return "success", f"Reviewed for {r['by']} at {r['commit'][:8]}"
    others = latest(lambda r: r["codex"] or (r["by"] == author and author in policy["own_reviews"]))
    waiting = "New changes since the review: needs another" if owners or others else "Needs an agent's review"
    current = [r for r in others if same_change(r["commit"])]
    if not current:
        return "pending", waiting
    unfixed = [r for r in current if r["verdict"] == "fix-first"]
    if unfixed:
        return "pending", f"Open findings in the review by {unfixed[0]['by']}"
    names = files()
    if names is None:
        return "pending", "Too many files to list: needs an owner's review"
    touched = sorted(n for n in names if any(fnmatch.fnmatchcase(n, p) for p in policy["owner_only"]))
    if touched:
        return "pending", f"Needs an owner's review: changes {touched[0]}"
    return "success", f"Reviewed by {current[0]['by']} at {current[0]['commit'][:8]}"


def shown(result, enforce):
    """What the status says. While it is only reported it passes, so that nothing waits for it."""
    state, description = result
    if not enforce and state != "success":
        state, description = "success", f"Not required yet. {description}"
    return state, description[:140]    # GitHub refuses a longer one


def fingerprint(diff):
    """A diff without what a rebase changes: line numbers, the text after them, and blob names. None when that would hide something."""
    kept = []
    for line in diff.split("\n"):    # not splitlines: a changed line can hold other separators
        if line.startswith("Binary files ") or line.startswith("GIT binary patch"):
            return None    # the diff does not say what changed
        if line.startswith("@@ "):
            line = "@@"
        elif line.startswith("index "):
            line = "index " + line.partition(" ")[2].partition(" ")[2]    # the mode
        kept.append(line)
    return hashlib.sha256("\n".join(kept).encode()).hexdigest()


def same_change(repo, base, head, reviewed):
    if head == reviewed:
        return True
    prints = []
    for sha in (reviewed, head):
        p = subprocess.run(["gh", "api", f"repos/{repo}/compare/{base}...{sha}", "-H", "Accept: application/vnd.github.diff"],
                           capture_output=True)
        # No such commit, or a diff too large to serve. An empty one says nothing either.
        prints.append(fingerprint(p.stdout.decode("utf-8", "surrogateescape").encode("utf-8", "backslashreplace").decode())
                      if not p.returncode and p.stdout.strip() else None)
    return prints[0] is not None and prints[0] == prints[1]


def files_of(repo, number):
    entries = approval.get(f"repos/{repo}/pulls/{number}/files?per_page=100")
    if len(entries) >= MOST_FILES:
        return None
    return {e[k] for e in entries for k in ("filename", "previous_filename") if e.get(k)}


def open_pulls(repo):
    owner, name = repo.split("/")
    after = None
    while True:
        args = ["graphql", "-f", f"query={QUERY}", "-f", f"owner={owner}", "-f", f"name={name}"]
        p = approval.gh(*args, *(["-f", f"after={after}"] if after else []))
        if p.returncode:
            sys.exit(f"open pull requests: {p.stderr.strip()}")
        page = json.loads(p.stdout)["data"]["repository"]["pullRequests"]
        yield from page["nodes"]
        if not page["pageInfo"]["hasNextPage"]:
            return
        after = page["pageInfo"]["endCursor"]


def check(repo, dry_run):
    with open(os.path.join(ROOT, ".github", "review-policy.json")) as f:
        policy = json.load(f)
    heads, old = {}, {}
    for pr in open_pulls(repo):
        head, author = pr["headRefOid"], (pr["author"] or {}).get("login")
        result = decide(author, reviews_of(pr["comments"]["nodes"], policy["codex_app"]), policy,
                        lambda sha: same_change(repo, pr["baseRefName"], head, sha), lambda: files_of(repo, pr["number"]))
        print(f"#{pr['number']} {head[:8]} by {author}: {result[0]}: {result[1]}", flush=True)
        heads.setdefault(head, []).append(result)
        nodes = pr["commits"]["nodes"]
        old[head] = ((nodes[0]["commit"]["status"] if nodes else None) or {}).get("context") or {}
    failed = False
    for head, results in heads.items():
        state, description = shown(approval.combine(results), policy["enforce"])
        if dry_run or (old[head].get("state", "").lower(), old[head].get("description")) == (state, description):
            continue
        p = approval.gh("-X", "POST", f"repos/{repo}/statuses/{head}", "-f", f"state={state}", "-f", f"context={CONTEXT}",
                        "-f", f"description={description}")
        if p.returncode:
            print(f"{head[:8]}: {p.stderr.strip()}", file=sys.stderr)
            failed = True
    return 1 if failed else 0


def receipt(commit, verdict, found, left, notes):
    data = json.dumps({"commit": commit, "verdict": verdict, "found": found, "left": left})
    return (f"<!-- apksim-review:v1 {data} -->\n**Review of `{commit[:8]}`: {verdict}**. "
            f"Findings: {found}, fixed: {found - left}, left: {left}.\n\n{notes.strip()}\n")


def post(a):
    if not SHA.fullmatch(a.commit):
        sys.exit("--commit: give the full 40-character SHA")
    if not 0 <= a.left <= a.found:
        sys.exit("--left: between 0 and --found")
    if a.notes == "-":
        notes = sys.stdin.read()
    else:
        with open(a.notes) as f:
            notes = f.read()
    if not notes.strip():
        sys.exit("--notes: empty; say what was reviewed and what was found")
    body = receipt(a.commit, a.verdict, a.found, a.left, notes)
    if subprocess.run([os.path.join(ROOT, "scripts", "hooks", "check-private"), "--text"], input=body, text=True, cwd=ROOT).returncode:
        sys.exit("The notes hold something private: not posted")
    p = approval.gh(f"repos/{a.repo}/pulls/{a.number}", "--jq", ".head.sha")
    if p.returncode:
        sys.exit(f"#{a.number}: {p.stderr.strip()}")
    if p.stdout.strip() != a.commit:
        sys.exit(f"#{a.number} is at {p.stdout.strip()[:8]} now, not {a.commit[:8]}: review what changed first")
    if a.dry_run:
        print(body)
        return 0
    return subprocess.run(["gh", "pr", "comment", str(a.number), "-R", a.repo, "--body-file", "-"], input=body, text=True).returncode


def self_test():
    new, old, moved = "a" * 40, "b" * 40, "c" * 40    # moved: rebased, with the same change
    policy = {"owners": ["owner"], "own_reviews": ["trusted"], "codex_app": "codex", "owner_only": [".github/*", "apksim"]}

    def by(login, verdict="ready", commit=new, **more):
        return {"author": {"__typename": "User", "login": login}, "body": receipt(commit, verdict, 2, 1, "notes"), **more}

    def codex(commit=new, unresolved=False, status="completed", login="codex", kind="Bot"):
        state = {"code_review": {"commit_sha": commit, "has_unresolved_findings": unresolved, "status": status}}
        return {"author": {"__typename": kind, "login": login},
                "body": f"<!-- summary -->\n<!-- codex-review-state:v1 {json.dumps(state)} -->\n\ntext"}

    quoted = by("owner")
    quoted["body"] = "> " + quoted["body"]
    garbled = {**by("owner"), "body": "<!-- apksim-review:v1 {nonsense} -->"}
    listed = {**by("owner"), "body": '<!-- apksim-review:v1 {"commit": [], "verdict": []} -->'}
    cases = [
        # name, author, comments, files, wanted
        ("no review", "guest", [], ["a"], "pending"),
        ("the owner's own pull request needs one too", "owner", [], ["a"], "pending"),
        ("an owner's receipt", "guest", [by("owner")], ["a"], "success"),
        ("an owner's, for owner-only files", "guest", [by("owner")], [".github/workflows/ci.yml"], "success"),
        ("an owner's, before a push", "guest", [by("owner", commit=old)], ["a"], "pending"),
        ("an owner's, before a rebase", "guest", [by("owner", commit=moved)], ["a"], "success"),
        ("an owner asks for fixes", "trusted", [by("owner", "fix-first", old), by("trusted")], ["a"], "pending"),
        ("then is content", "guest", [by("owner", "fix-first", old), by("owner")], ["a"], "success"),
        ("a guest's own receipt", "guest", [by("guest")], ["a"], "pending"),
        ("a listed contributor's own", "trusted", [by("trusted")], ["a"], "success"),
        ("a listed contributor's for another", "guest", [by("trusted")], ["a"], "pending"),
        ("a listed contributor's, unfixed", "trusted", [by("trusted", "fix-first")], ["a"], "pending"),
        ("a listed contributor's, owner-only file", "trusted", [by("trusted")], ["a", "apksim"], "pending"),
        ("a listed contributor's, too many files", "trusted", [by("trusted")], None, "pending"),
        ("Codex", "guest", [codex()], ["a"], "success"),
        ("Codex, owner-only file", "guest", [codex()], [".github/x"], "pending"),
        ("Codex, open findings", "guest", [codex(unresolved=True)], ["a"], "pending"),
        ("Codex, no word on findings", "guest", [codex(unresolved=None)], ["a"], "pending"),
        ("Codex, still running", "guest", [codex(status="running")], ["a"], "pending"),
        ("Codex, an older version", "guest", [codex(old)], ["a"], "pending"),
        ("Codex finds what the author's agent did not", "trusted", [by("trusted"), codex(unresolved=True)], ["a"], "pending"),
        ("a person who writes as Codex", "guest", [codex(login="guest", kind="User")], ["a"], "pending"),
        ("a person named as Codex", "guest", [codex(kind="User")], ["a"], "pending"),
        ("another app", "guest", [codex(login="other")], ["a"], "pending"),
        ("a receipt somebody else edited", "guest", [by("owner", editor={"login": "writer"})], ["a"], "pending"),
        ("a receipt its author edited", "guest", [by("owner", editor={"login": "owner"})], ["a"], "success"),
        ("a quoted receipt", "guest", [quoted], ["a"], "pending"),
        ("a garbled receipt", "guest", [garbled, listed], ["a"], "pending"),
        ("a deleted account's", None, [{**by("owner"), "author": None}], ["a"], "pending"),
    ]
    results = [(name, got := decide(author, reviews_of(comments, "codex"), policy, lambda s: s in (new, moved), lambda: files), got[0] == want)
               for name, author, comments, files, want in cases]

    diff = "diff --git a/f b/f\nindex 111..222 100644\n--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@ here\n one\n-two\n+index 3\n"
    rebased = diff.replace("111..222", "333..444").replace("-1,2 +1,2 @@ here", "-9,2 +9,2 @@ there")
    base = fingerprint(diff)
    for name, other, same in [("a rebase", rebased, True), ("a changed line", diff.replace("index 3", "index 4"), False),
                              ("only indentation", diff.replace("+index 3", "+  index 3"), False),
                              ("a file's mode", diff.replace("100644", "100755"), False)]:
        results.append((f"fingerprint: {name}", other != diff, (fingerprint(other) == base) == same))
    results.append(("fingerprint: a binary file", "", fingerprint("Binary files a/x and b/x differ\n") is None))
    wait = ("pending", "Needs " + "x" * 200)
    results.append(("only reported", shown(wait, False)[0], shown(wait, False)[0] == "success" and len(shown(wait, False)[1]) == 140))
    results.append(("enforced", shown(wait, True)[0], shown(wait, True)[0] == "pending"))
    with open(os.path.join(ROOT, ".github", "review-policy.json")) as f:
        real = json.load(f)
    kinds = {"enforce": bool, "owners": list, "own_reviews": list, "codex_app": str, "owner_only": list}
    results.append(("the policy file", sorted(real), {k: type(v) for k, v in real.items()} == kinds))
    missing = [p for p in real["owner_only"] if not os.path.exists(os.path.join(ROOT, p.removesuffix("/*")))]
    results.append(("its files exist", missing, not missing))
    for name, got, ok in results:
        print(f"{'ok' if ok else 'FAIL'}: {name}: {got}")
    return 0 if all(ok for _, _, ok in results) else 1


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True)
    c = commands.add_parser("check")
    c.add_argument("repo")
    c.add_argument("--dry-run", action="store_true")
    c = commands.add_parser("post")
    c.add_argument("number", type=int)
    c.add_argument("--commit", required=True)
    c.add_argument("--verdict", required=True, choices=["ready", "fix-first"])
    c.add_argument("--found", required=True, type=int)
    c.add_argument("--left", required=True, type=int)
    c.add_argument("--notes", required=True)
    c.add_argument("--repo", default="aglose/apksim")
    c.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    sys.exit(post(args) if args.command == "post" else check(args.repo, args.dry_run))
