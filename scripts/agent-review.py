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
      Run main's copy, not the one in the pull request's own worktree: it runs with your GitHub sign-in.
      --notes:  Markdown (- for stdin): what was reviewed, what was found, and whether it fits the project's scope
  agent-review.py --self-test
"""
import argparse
import fnmatch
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
# Its summary starts so. Anywhere else in a comment of Codex's, the line may be what somebody asked it to write.
CODEX = re.compile(r"\A<!-- codex-pull-request-review-summary -->\n<!-- codex-review-state:v1 (\{[^\n]*\}) -->")
CODEX_TIME = re.compile(r"\*\*Code Review\*\* \|[^|\n]*<relative-time datetime=\"([0-9T:.Z-]+)\"")
SHA = re.compile(r"[0-9a-f]{40}")
MOST_FILES = 3000    # GitHub lists no more of a pull request's files

COMMENTS = "pageInfo{hasPreviousPage startCursor} nodes{body createdAt author{__typename login} editor{login}}"
QUERY = """query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){
pullRequests(states:OPEN,first:25,after:$after){pageInfo{hasNextPage endCursor} nodes{
number baseRefName headRefOid author{login}
commits(last:1){nodes{commit{status{context(name:"agent-review"){state description}}}}}
timelineItems(last:1,itemTypes:[BASE_REF_CHANGED_EVENT,AUTOMATIC_BASE_CHANGE_SUCCEEDED_EVENT]){nodes{
... on BaseRefChangedEvent{createdAt} ... on AutomaticBaseChangeSucceededEvent{createdAt}}}
comments(last:100){""" + COMMENTS + """}}}}}"""
OLDER = """query($owner:String!,$name:String!,$number:Int!,$before:String!){repository(owner:$owner,name:$name){
pullRequest(number:$number){comments(last:100,before:$before){""" + COMMENTS + """}}}}"""


class Unknown(Exception):
    """GitHub did not answer: nothing can be said of this pull request now."""


def parsed(pattern, body):
    m = pattern.search(body.replace("\r\n", "\n"))
    try:
        found = json.loads(m.group(1)) if m else None
    except (ValueError, RecursionError):    # anybody can comment: deep nesting raises the second
        return None
    return found if isinstance(found, dict) else None


def reviews_of(comments, codex_app, rebased_at=""):
    """The reviews among a pull request's comments, oldest first: {by, codex, commit, verdict, stale}. `rebased_at`: when
    its base branch was last changed; the same head is another change then, so what was reviewed before is stale."""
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
            clean = code.get("has_unresolved_findings") is False
            security = state.get("security_review")
            if isinstance(security, dict) and security.get("status"):    # null when none was asked for
                if clean and security["status"] != "completed":
                    continue    # open findings of the code review count whatever becomes of this one
                clean = clean and security.get("has_unresolved_findings") is False
            verdict = "ready" if clean else "fix-first"
        else:
            receipt = parsed(RECEIPT, c["body"]) or {}
            commit, verdict = receipt.get("commit"), receipt.get("verdict")
        if isinstance(commit, str) and SHA.fullmatch(commit) and verdict in ("ready", "fix-first"):
            codex = author["__typename"] == "Bot"
            # Codex rewrites its one comment, for other reasons too: the table in it says when the code review ended.
            ended = CODEX_TIME.search(c["body"]) if codex else None
            at = ended.group(1) if ended else c.get("createdAt") or ""
            out.append({"by": login, "codex": codex, "commit": commit, "verdict": verdict, "stale": at < rebased_at})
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
        if not r["stale"] and same_change(r["commit"]):
            return "success", f"Reviewed for {r['by']} at {r['commit'][:8]}"
    others = latest(lambda r: r["codex"] or (r["by"] == author and author in policy["own_reviews"]))
    waiting = "New changes since the review: needs another" if owners or others else "Needs an agent's review"
    current = [r for r in others if not r["stale"] and same_change(r["commit"])]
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


def files_in(diff):
    """{header: (old blob, new blob, what changed without line numbers, binary)} of a diff."""
    files, header, blobs, body, binary, hunks = {}, None, ("", ""), [], False, False

    def end():
        if header is not None:
            files[header] = (*blobs, "\n".join(body), binary)

    for line in diff.split("\n"):    # not splitlines: a changed line can hold other separators
        if line.startswith("diff --git "):
            end()
            header, blobs, body, binary, hunks = line, ("", ""), [], False, False
        elif line.startswith("@@ "):
            hunks = True
            body.append("@@")
        elif not hunks and line.startswith("index "):
            names, _, mode = line[6:].partition(" ")
            blobs = tuple(names.split(".."))
            body.append("index " + mode)
        else:
            binary = binary or (not hunks and line.startswith(("Binary files ", "GIT binary patch")))
            body.append(line)
    end()
    return files


def same_diff(one, other, newer_base):
    """Do two diffs make the same change, but for what main changed in the same files meanwhile? `newer_base()`: does the
    second start from a later main than the first, not from one its author went back to."""
    def blob(a, b):
        return a.startswith(b) or b.startswith(a) if a and b else a == b    # abbreviated, maybe not to one length

    a, b = files_in(one), files_in(other)
    if not a or list(a) != list(b):
        return False
    for (old1, new1, body1, binary1), (old2, new2, body2, binary2) in zip(a.values(), b.values()):
        if body1 != body2 or binary1 != binary2:
            return False
        # From the same file the same change gives the same file: else it moved to another place that looks alike.
        # From another file only the text can be compared, and a binary file has none.
        if not blob(new1, new2) and (binary1 or blob(old1, old2) or not newer_base()):
            return False
    return True


def same_change(repo, base, head, reviewed):
    if head == reviewed:
        return True
    diffs = []
    for sha in (reviewed, head):
        p = subprocess.run(["gh", "api", f"repos/{repo}/compare/{base}...{sha}", "-H", "Accept: application/vnd.github.diff"],
                           capture_output=True)
        if p.returncode:
            error = p.stderr.decode(errors="replace").strip()
            if re.search(r"HTTP (404|406|422)\b", error):    # no such commit, or a diff too large to serve
                return False
            raise Unknown(error)
        diffs.append(p.stdout.decode("utf-8", "surrogateescape"))

    def ask(path, field):
        p = approval.gh(f"repos/{repo}/compare/{path}?per_page=1", "--jq", field)
        if p.returncode:
            raise Unknown(p.stderr.strip())
        return p.stdout.strip()

    def newer_base():
        before, after = (ask(f"{base}...{sha}", ".merge_base_commit.sha") for sha in (reviewed, head))
        return ask(f"{before}...{after}", ".status") in ("ahead", "identical")

    return same_diff(*diffs, newer_base)


def files_of(repo, number):
    entries = approval.get(f"repos/{repo}/pulls/{number}/files?per_page=100")
    if len(entries) >= MOST_FILES:
        return None
    return {e[k] for e in entries for k in ("filename", "previous_filename") if e.get(k)}


def query(text, **values):
    args = ["graphql", "-f", f"query={text}"]
    for k, v in values.items():
        args += ["-F" if isinstance(v, int) else "-f", f"{k}={v}"]
    p = approval.gh(*args)
    if p.returncode:
        raise Unknown(p.stderr.strip())
    return json.loads(p.stdout)["data"]["repository"]


def comments_of(repo, pr):
    """All of them: an owner's `fix-first` must not scroll away."""
    owner, name = repo.split("/")
    page = pr["comments"]
    nodes = page["nodes"]
    while page["pageInfo"]["hasPreviousPage"]:
        page = query(OLDER, owner=owner, name=name, number=pr["number"], before=page["pageInfo"]["startCursor"])["pullRequest"]["comments"]
        nodes = page["nodes"] + nodes
    return nodes


def open_pulls(repo):
    owner, name = repo.split("/")
    after = {}
    while True:
        page = query(QUERY, owner=owner, name=name, **after)["pullRequests"]
        yield from page["nodes"]
        if not page["pageInfo"]["hasNextPage"]:
            return
        after = {"after": page["pageInfo"]["endCursor"]}


def evaluate(repo, pr, policy):
    moved = pr["timelineItems"]["nodes"]
    return decide((pr["author"] or {}).get("login"),
                  reviews_of(comments_of(repo, pr), policy["codex_app"], moved[0]["createdAt"] if moved else ""), policy,
                  lambda sha: same_change(repo, pr["baseRefName"], pr["headRefOid"], sha), lambda: files_of(repo, pr["number"]))


def check(repo, dry_run):
    with open(os.path.join(ROOT, ".github", "review-policy.json")) as f:
        policy = json.load(f)
    heads, old, unknown, failed = {}, {}, set(), False
    for pr in open_pulls(repo):
        head = pr["headRefOid"]
        try:
            result = evaluate(repo, pr, policy)
        except (Exception, SystemExit) as e:    # one pull request must not keep the others from their status
            print(f"#{pr['number']} {head[:8]}: left as it is: {type(e).__name__}: {e}", file=sys.stderr, flush=True)
            unknown.add(head)
            failed = True
            continue
        print(f"#{pr['number']} {head[:8]}: {result[0]}: {result[1]}", flush=True)
        heads.setdefault(head, []).append(result)
        nodes = pr["commits"]["nodes"]
        old[head] = ((nodes[0]["commit"]["status"] if nodes else None) or {}).get("context") or {}
    for head, results in heads.items():
        if head in unknown:    # of another pull request with this commit
            continue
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

    def codex(commit=new, unresolved=False, status="completed", login="codex", kind="Bot", start="", security=(None, None)):
        state = {"code_review": {"commit_sha": commit, "has_unresolved_findings": unresolved, "status": status},
                 "security_review": {"commit_sha": None, "status": security[0], "has_unresolved_findings": security[1]}}
        return {"author": {"__typename": kind, "login": login},
                "body": f"{start}<!-- codex-pull-request-review-summary -->\n<!-- codex-review-state:v1 {json.dumps(state)} -->\n\ntext"}

    quoted = by("owner")
    quoted["body"] = "> " + quoted["body"]
    garbled = {**by("owner"), "body": "<!-- apksim-review:v1 {nonsense} -->"}
    listed = {**by("owner"), "body": '<!-- apksim-review:v1 {"commit": [], "verdict": []} -->'}
    ended = '\n| 📝 **Code Review** | ✅ **Completed** <relative-time datetime="{}T00:00:00.5Z">x</relative-time> | `aaaaaaa` |'
    deep = {**by("owner"), "body": '<!-- apksim-review:v1 {"a":' + "[" * 60000 + "]" * 60000 + "} -->"}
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
        ("Codex, asked to write the line", "guest", [codex(start="Sure:\n")], ["a"], "pending"),
        ("Codex, open security findings", "guest", [codex(security=("completed", True))], ["a"], "pending"),
        ("Codex, security review running", "guest", [codex(security=("running", None))], ["a"], "pending"),
        ("Codex, open findings, security review failed", "trusted",
         [by("trusted"), codex(unresolved=True, security=("failed", None))], ["a"], "pending"),
        ("Codex, both clean", "guest", [codex(security=("completed", False))], ["a"], "success"),
        ("Codex, before the base changed", "guest", [{**codex(), "createdAt": "2026-01-01"}], ["a"], "pending"),
        ("Codex, again after it", "guest", [{**codex(), "createdAt": "2026-01-01",
         "body": codex()["body"] + ended.format("2026-03-01")}], ["a"], "success"),
        ("Codex, before it, comment edited later", "guest", [{**codex(), "createdAt": "2026-03-01",
         "body": codex()["body"] + ended.format("2026-01-01")}], ["a"], "pending"),
        ("an owner's, before the base changed", "guest", [by("owner", createdAt="2026-01-01")], ["a"], "pending"),
        ("an owner's fixes, before the base changed", "trusted",
         [by("owner", "fix-first", createdAt="2026-01-01"), by("trusted", createdAt="2026-03-01")], ["a"], "pending"),
        ("a person who writes as Codex", "guest", [codex(login="guest", kind="User")], ["a"], "pending"),
        ("a person named as Codex", "guest", [codex(kind="User")], ["a"], "pending"),
        ("another app", "guest", [codex(login="other")], ["a"], "pending"),
        ("a receipt somebody else edited", "guest", [by("owner", editor={"login": "writer"})], ["a"], "pending"),
        ("a receipt its author edited", "guest", [by("owner", editor={"login": "owner"})], ["a"], "success"),
        ("a quoted receipt", "guest", [quoted], ["a"], "pending"),
        ("a garbled receipt", "guest", [garbled, listed], ["a"], "pending"),
        ("a deeply nested receipt", "guest", [deep], ["a"], "pending"),
        ("a deleted account's", None, [{**by("owner"), "author": None}], ["a"], "pending"),
    ]
    results = [(name, got := decide(author, reviews_of([{"createdAt": "2026-03-01", **c} for c in comments], "codex", "2026-02-01"), policy,
                                  lambda s: s in (new, moved), lambda: files), got[0] == want)
               for name, author, comments, files, want in cases]

    diff = "diff --git a/f b/f\nindex 111..222 100644\n--- a/f\n+++ b/f\n@@ -1,2 +1,2 @@ here\n one\n-two\n+index 3\n"
    lines = diff.replace("-1,2 +1,2 @@ here", "-9,2 +9,2 @@ there")
    rebased = lines.replace("111..222", "333..444")
    binary = "diff --git a/x b/x\nindex 111..222 100644\nBinary files a/x and b/x differ\n"
    for name, one, other, same in [
            ("a rebase", diff, rebased, True), ("longer blob names", diff, diff.replace("111..222", "1115..2225"), True),
            ("a changed line", diff, rebased.replace("index 3", "index 4"), False),
            ("only indentation", diff, rebased.replace("+index 3", "+  index 3"), False),
            ("a file's mode", diff, rebased.replace("100644", "100755"), False),
            ("moved within the same file", diff, lines.replace("222", "444"), False),
            ("one more file", diff, rebased + binary, False), ("nothing", "", "", False),
            ("a binary file left alone", binary, binary, True), ("another binary file", binary, binary.replace("222", "444"), False)]:
        results.append((f"diff: {name}", same_diff(one, other, lambda: True), same_diff(one, other, lambda: True) == same))
    results.append(("diff: the file of an older main", "", not same_diff(diff, rebased, lambda: False)))
    wait = ("pending", "Needs " + "x" * 200)
    results.append(("only reported", shown(wait, False)[0], shown(wait, False)[0] == "success" and len(shown(wait, False)[1]) == 140))
    results.append(("enforced", shown(wait, True)[0], shown(wait, True)[0] == "pending"))
    with open(os.path.join(ROOT, ".github", "review-policy.json")) as f:
        real = json.load(f)
    kinds = {"enforce": bool, "owners": list, "own_reviews": list, "codex_app": str, "owner_only": list}
    results.append(("the policy file", sorted(real), {k: type(v) for k, v in real.items()} == kinds))
    tracked = subprocess.run(["git", "ls-files"], cwd=ROOT, capture_output=True, text=True).stdout.splitlines()
    missing = [p for p in real["owner_only"] if not p.startswith((".codex/", ".agents/")) and not fnmatch.filter(tracked, p)]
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
