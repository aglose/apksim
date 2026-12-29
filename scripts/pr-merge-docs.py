#!/usr/bin/env python3
"""Merges the owners' pull requests that change only the documentation, once nothing is left to do for them.

  pr-merge-docs.py [--repo OWNER/REPO]            says which it would merge
  pr-merge-docs.py --merge [--repo OWNER/REPO]    merges them
  pr-merge-docs.py --self-test

One is merged when pr-turns.py says that only the merge is left (every required check passed or was skipped, an owner's
agent reviewed this change and left nothing serious, no conflict, no draft), its author is an owner, and each file, by its
old name too, is a page of the documentation that .github/review-policy.json does not keep for owners. To hold one back,
make it a draft. It squashes with the author email the project uses, which GitHub's own auto-merge would not, and only the
commit that was looked at. Run main's copy: it runs with your GitHub sign-in.
"""
import argparse
import importlib.util
import os
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_spec = importlib.util.spec_from_file_location("pr_turns", os.path.join(ROOT, "scripts", "pr-turns.py"))
turns = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(turns)

EMAIL = "7216340+aglose@users.noreply.github.com"


def ready(row, policy, files):
    """`files(number)`: every path it touches, or None when GitHub does not list them all."""
    if (row["turn"], row["do"]) != ("agent", "merge") or row["author"] not in policy["owners"]:
        return False
    paths = files(row["number"])
    return paths is not None and turns.docs_only(paths, policy)


def merge_command(repo, row):
    return ["gh", "pr", "merge", str(row["number"]), "-R", repo, "--squash", "--author-email", EMAIL, "--match-head-commit", row["head"]]


def main(repo, merge):
    policy = turns.policy_of()
    found = [r for r in turns.rows_of(repo) if ready(r, policy, lambda n: turns.review.files_of(repo, n))]
    failed = False
    for row in found:
        print(f"{'merging' if merge else 'would merge'} #{row['number']} at {row['head'][:8]}: {row['title']}", flush=True)
        failed = merge and subprocess.run(merge_command(repo, row)).returncode != 0 or failed
    if not found:
        print("No documentation pull request is ready to merge.")
    return 1 if failed else 0


def self_test():
    policy = {"owners": ["owner"], "owner_only": ["website/docs/secret.md"]}
    row = {"number": 1, "turn": "agent", "do": "merge", "author": "owner", "head": "a" * 40}
    cases = [("a page", {}, {"docs/a.md"}, True), ("a contributor's", {"author": "guest"}, {"docs/a.md"}, False),
             ("no author", {"author": None}, {"docs/a.md"}, False), ("not reviewed", {"do": "review it"}, {"docs/a.md"}, False),
             ("waits for CI", {"turn": "ci", "do": "linux-smoke"}, {"docs/a.md"}, False), ("code", {}, {"docs/a.md", "apksim"}, False),
             ("code renamed to a page", {}, {"docs/a.md", "scripts/a.py"}, False), ("an owner's page", {}, {"website/docs/secret.md"}, False),
             ("too many files", {}, None, False), ("no files", {}, set(), False)]
    bad = 0
    for name, more, files, want in cases:
        ok = ready({**row, **more}, policy, lambda n: files) is want
        bad += not ok
        print(f"{'ok' if ok else 'FAIL'}: {name}")
    # The hook that keeps account emails out of main has to accept the command.
    with open(os.path.join(ROOT, ".claude", "hooks", "guard-command.py")) as f:
        same = f"--squash --author-email {EMAIL}" in f.read() and f"--squash --author-email {EMAIL}" in " ".join(merge_command("o/r", row))
    print(f"{'ok' if same else 'FAIL'}: the author email is the one guard-command.py asks for")
    return 1 if bad or not same else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--merge", action="store_true")
    parser.add_argument("--repo", default="aglose/apksim")
    args = parser.parse_args()
    try:
        sys.exit(main(args.repo, args.merge))
    except turns.review.Unknown as e:
        sys.exit(f"GitHub did not answer: {e}")
