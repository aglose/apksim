#!/usr/bin/env python3
"""The `art-support` commit status: a pull request that changes how apps or the device behave covers ART too.

One that changes the default runtime, the native code or the launcher (BEHAVIOUR) passes when one of these holds:
- it changes ART too (`art/`, its tests aside);
- the "Both engines" section of its description has `ART: shared: WHY` (the changed code serves both engines) or
  `ART: not needed: WHY`. The reviewer judges whether that is so;
- it has the label `art-later`, which only somebody with triage rights can set. An issue alone does not do.
Pull requests opened before SINCE are left alone.

Every run looks at every open pull request, so no run depends on what triggered it. It reads only GitHub's API (one
request for 50 of them: the token's hourly limit is shared with CI), never a pull request's code. Run by .github/workflows/art-support.yml.

  art-support.py OWNER/REPO [--dry-run]    --dry-run prints the statuses and sets none
  art-support.py --self-test
"""
import importlib.util, json, os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_spec = importlib.util.spec_from_file_location("outside_approval", os.path.join(ROOT, "scripts", "outside-approval.py"))
approval = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(approval)

CONTEXT = "art-support"
SINCE = "2027-01-02T00:00:00Z"
LABEL = "art-later"
ART = re.compile(r"^(?:apksim/)?(art/(?!test/)|native/art(bridge\.c|metal\.m)$)")
BEHAVIOUR = re.compile(r"^(?:apksim/)?(runtime/src/|runtime/stubs/|native/(?!art(bridge\.c|metal\.m)$)|apksim(\.ps1)?$|build\.gradle\.kts$)")
ASIDE = r"(?:\s*\([^)]*\))?"
HEADING = re.compile(r"^\s*(?:#+\s+\S.*|\*\*[^*]+\*\*" + ASIDE + r":?\s*)$")
BOTH = re.compile(r"^\s*(?:#+\s+|\*\*)both engines\b", re.I)
ART_LINE = re.compile(r"^(\s*)(?:[-*]\s+)?(?:\*\*)?ART(?: engine)?(?:\*\*)?" + ASIDE + r"\s*[:\u2014\u2013-]\s*(?:\*\*)?\s*(.*)$")
ITEM = re.compile(r"^(\s*)[-*]\s")
OTHER = re.compile(r"^\s*default(?: engine| runtime)?\s*[:\u2014\u2013]", re.I)
# What follows the words has to end them: "shared preferences are missing" is no answer. And no reason is "not yet".
REASON = re.compile(r"^(?:shared|not needed|needs no change|not affected)\s*(?:[:;,.\u2014\u2013]|-\s|$)(.*)$", re.I | re.S)

LATER = re.compile(r"\b(?:yet|for now|follow-?up|tracked in)\b", re.I)
QUERY = """query($owner:String!,$name:String!,$after:String){repository(owner:$owner,name:$name){
pullRequests(states:OPEN,first:50,after:$after){pageInfo{hasNextPage endCursor} nodes{number createdAt body headRefOid
labels(first:50){nodes{name}} files(first:100){pageInfo{hasNextPage} nodes{path}}
commits(last:1){nodes{commit{status{context(name:"art-support"){state description}}}}}}}}}"""


def art_answer(body):
    """What the "Both engines" section says of ART, or None without such a line."""
    lines = re.sub(r"<!--.*?-->", "", body or "", flags=re.S).replace("\r", "").replace("**ART", "ART")
    lines = lines.split("\n")
    inside, said, indent = False, None, 0
    for line in lines:
        if HEADING.match(line):
            if said is not None: break
            inside = bool(BOTH.match(line))
        elif inside and said is None:
            m = ART_LINE.match(line)
            if m: indent, said = len(m.group(1)), [m.group(2)]
        elif inside:
            item = ITEM.match(line)
            if not line.strip() or (item and len(item.group(1)) <= indent) or OTHER.match(line.replace("*", "")): break
            said.append(ITEM.sub("", line).strip())
    return None if said is None else re.sub(r"\*\*|`", "", " ".join(said)).strip()


def decide(created, body, labels, files):
    """(state, description) for one pull request. GitHub takes 140 characters of a description."""
    if created < SINCE: return "success", f"Opened before {SINCE[:10]}"
    if not any(BEHAVIOUR.match(f) for f in files): return "success", "No change to the default runtime, native code or launcher"
    if any(ART.match(f) for f in files): return "success", "ART is changed too"
    if LABEL in labels: return "success", f"A maintainer put ART off ({LABEL})"
    said = art_answer(body)
    m = REASON.match(said or "")
    if m and LATER.search(said):
        return "failure", f"ART is put off: a maintainer has to agree, with the label {LABEL}"
    if m and len(re.findall(r"\w+", re.sub(r"#\d+", "", m.group(1)))) >= 2:
        return "success", "The description says why ART needs no change of its own"
    return "failure", ("Change art/ too, or write a reason after " if m else "Change art/ too, or write ") + \
        '"ART: shared: WHY" or "ART: not needed: WHY" under Both engines'


def open_pulls(repo):
    owner, name = repo.split("/")
    after = []
    while True:
        p = approval.gh("graphql", "-f", f"query={QUERY}", "-f", f"owner={owner}", "-f", f"name={name}", *after)
        if p.returncode: sys.exit(f"open pull requests: {p.stderr.strip()}")
        page = json.loads(p.stdout)["data"]["repository"]["pullRequests"]
        yield from page["nodes"]
        if not page["pageInfo"]["hasNextPage"]: return
        after = ["-f", f"after={page['pageInfo']['endCursor']}"]


def changed(repo, pr):
    """The paths of its files, or None when GitHub does not give them all (it lists 3,000)."""
    if not pr["files"]["pageInfo"]["hasNextPage"]: return [f["path"] for f in pr["files"]["nodes"]]
    p = approval.gh("--paginate", f"repos/{repo}/pulls/{pr['number']}/files?per_page=100", "--jq", ".[].filename")
    paths = p.stdout.splitlines()
    return None if p.returncode or len(paths) >= 3000 else paths


def main(repo, dry_run):
    heads = {}
    for pr in open_pulls(repo):
        files = changed(repo, pr) if pr["createdAt"] >= SINCE else []
        result = ("failure", "GitHub did not list all its files: see the log of art-support.yml") if files is None else \
            decide(pr["createdAt"], pr["body"], [l["name"] for l in pr["labels"]["nodes"]], files)
        print(f"#{pr['number']} {pr['headRefOid'][:8]}: {result[0]}: {result[1]}")
        old = ((pr["commits"]["nodes"][0]["commit"]["status"] or {}).get("context")) or {}
        heads.setdefault(pr["headRefOid"], ([], old))[0].append(result)
    failed = False
    for head, (results, old) in heads.items():
        state, description = approval.combine(results)
        # GitHub keeps at most 1000 statuses per commit and context: set only what changed.
        if dry_run or ((old.get("state") or "").lower(), old.get("description")) == (state, description):
            continue
        p = approval.gh("-X", "POST", f"repos/{repo}/statuses/{head}", "-f", f"state={state}", "-f", f"context={CONTEXT}",
                        "-f", f"description={description}",
                        "-f", f"target_url=https://github.com/{repo}/blob/main/CONTRIBUTING.md#submit-a-focused-pull-request")
        if p.returncode:
            print(f"{head[:8]}: {p.stderr.strip()}", file=sys.stderr)
            failed = True
    return 1 if failed else 0


def self_test():
    new, rt = "2027-01-02T10:00:00Z", ["runtime/src/main/java/dev/apksim/Host.java"]
    def body(art): return f"**Problem**\nx\n\n**Both engines**\n- Default: done\n{art}\n\n**Checked locally**\n- ART: shared: not this line\n"
    template = open(os.path.join(ROOT, ".github", "pull_request_template.md")).read()
    cases = [
        ("an old pull request", True, ("2027-01-01T23:59:59Z", "", [], rt)),
        ("docs only", True, (new, "", [], ["docs/art.md", "scripts/drive.py"])),
        ("ART only", True, (new, "", [], ["art/src/dev/apksim/art/Jobs.java"])),
        ("both changed", True, (new, None, [], rt + ["art/src/dev/apksim/art/Jobs.java"])),
        ("only a test of ART's", False, (new, None, [], rt + ["art/test/dev/apksim/art/WebViewTest.java"])),
        ("no description", False, (new, None, [], rt)),
        ("the template as it is", False, (new, template, [], rt)),
        ("an empty line", False, (new, body("- ART:"), [], rt)),
        ("an issue alone", False, (new, body("- ART: not covered, tracked in #1826"), [], rt)),
        ("not supported", False, (new, body("- ART: `car` answers \"not supported by the art engine\". #1762"), [], rt)),
        ("the label", True, (new, body("- ART: later, #1826"), ["art-later"], rt)),
        ("another label", False, (new, body("- ART: later, #1826"), ["bug"], rt)),
        ("shared", True, (new, body("- ART: shared: both engines read the one list"), [], rt)),
        ("not needed", True, (new, body("- ART: not needed: it reads APKs through ZipFile"), [], rt)),
        ("a reason on the next line", True, (new, body("- ART: not needed:\n  it reads APKs through ZipFile"), [], rt)),
        ("not yet", False, (new, body("- ART: not needed yet, tracked in #1826"), [], rt)),
        ("for now", False, (new, body("- ART: not needed for now; follow-up in #1826"), [], rt)),
        ("a word that starts like it", False, (new, body("- ART: shared preferences are not supported there, see #1826"), [], rt)),
        ("a compound that starts like it", False, (new, body("- ART: shared-memory support is still missing there"), [], rt)),
        ("only an issue as the reason", False, (new, body("- ART: not needed: #1826"), [], rt)),
        ("the other engine's line next", False, (new, body("- ART: not needed\nDefault: no change to the launch path"), [], rt)),
        ("the option in the name", True, (new, body("- ART (`--engine art`): not needed: it has its own"), [], rt)),
        ("a short reason", True, (new, body("- ART: shared: same code"), [], rt)),
        ("a reason in nested items", True, (new, body("- ART: not needed:\n  - it has its own lookup"), [], rt)),
        ("an aside after the heading", True, (new, body("- ART: shared: same code").replace("engines**", "engines** (checked on each)"), [], rt)),
        ("ART's own native code", True, (new, "", [], ["native/artmetal.m"])),
        ("ART's and the default engine's native code", True, (new, "", [], ["native/artmetal.m", "native/elfloader.c"])),
        ("Robolectric's version", False, (new, "", [], ["build.gradle.kts"])),
        ("no reason", False, (new, body("- ART: not needed"), [], rt)),
        ("a bold name and CRLF", True, (new, body("- **ART engine**: not affected; it has its own class lookup").replace("\n", "\r\n"), [], rt)),
        ("a dash", True, (new, body("- ART \u2014 not needed, it does not install these hooks"), [], rt)),
        ("a heading with #", True, (new, body("- ART: shared: one class for both").replace("**Both engines**", "## Both engines"), [], rt)),
        ("a comment", False, (new, body("<!-- - ART: shared: one class for both -->"), [], rt)),
        ("outside the section", False, (new, "- ART: shared: one class for both", [], rt)),
        ("native code", False, (new, "", [], ["native/elfloader.c"])),
        ("the launcher", False, (new, "", [], ["apksim"])),
        ("the Windows launcher", False, (new, "", [], ["apksim.ps1"])),
        ("a file whose name starts like it", True, (new, "", [], ["apksim.md"])),
        ("not yet after a comma", False, (new, body("- ART: not needed, yet. Tracked in #1826"), [], rt)),
        ("not yet after a dash", False, (new, body("- ART: not needed - not yet, tracked in #1826"), [], rt)),
        ("a wrapped line that starts with default", True, (new, body("- ART: not needed:\n  default engine's window only"), [], rt)),
        ("bold words", True, (new, body("- ART: **not needed**: it has its own lookup"), [], rt)),
        ("words in code", True, (new, body("- **ART:** `shared`: one class for both"), [], rt)),
        ("all in a nested item", True, (new, body("- ART:\n  - not needed: it has its own lookup"), [], rt)),
    ]
    bad = [name for name, want, args in cases if (decide(*args)[0] == "success") is not want or len(decide(*args)[1]) > 140]
    for name in bad: print("FAIL", name)
    print(f"art-support: {len(cases) - len(bad)} of {len(cases)} ok")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        sys.exit(self_test())
    if len(sys.argv) not in (2, 3) or sys.argv[2:] not in ([], ["--dry-run"]):
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], len(sys.argv) == 3))
