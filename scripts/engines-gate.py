#!/usr/bin/env python3
"""Fails a pull request that changes how apps or the device behave and leaves ART out.

Usage: engines-gate.py OWNER/REPO NUMBER | --self-test

A pull request that changes the default runtime, the native code or the launcher (BEHAVIOUR) passes when one holds:
- it changes ART too (`art/`, its tests aside);
- the "Both engines" section of its description has `ART: shared: WHY` (the changed code serves both engines) or
  `ART: not needed: WHY`. The reviewer judges whether that is so;
- it has the label `art-later`, which only someone with triage rights can set. An issue alone does not do.

The description and labels are read from GitHub as they are now, not from the event: after an edit, re-running the failed
job is enough. Pull requests opened before SINCE are left alone.
"""
import json, re, subprocess, sys

SINCE = "2027-01-02T00:00:00Z"
LABEL = "art-later"
BEHAVIOUR = re.compile(r"^(runtime/src/|runtime/stubs/|native/|apksim$)")
ART = re.compile(r"^art/(?!test/)")
HEADING = re.compile(r"^\s*(?:#+\s+\S.*|\*\*[^*]+\*\*:?\s*)$")
BOTH = re.compile(r"^\s*(?:#+\s+|\*\*)both engines\b", re.I)
ART_LINE = re.compile(r"^\s*(?:[-*]\s+)?(?:\*\*)?ART(?: engine)?(?:\*\*)?\s*[:\u2014\u2013-]\s*(?:\*\*)?\s*(.*)$")
ITEM = re.compile(r"^\s*[-*]\s")
REASON = re.compile(r"^(?:shared|not needed|needs no change|not affected)\b[\s:;,.\u2014\u2013-]*(.*)$", re.I | re.S)


def art_answer(body):
    """What the "Both engines" section says of ART, or None without such a line."""
    lines = re.sub(r"<!--.*?-->", "", body or "", flags=re.S).replace("\r", "").split("\n")
    inside, said = False, None
    for line in lines:
        if HEADING.match(line):
            if said is not None: break
            inside = bool(BOTH.match(line))
        elif inside and said is None:
            m = ART_LINE.match(line)
            if m: said = [m.group(1)]
        elif inside:
            if ITEM.match(line) or not line.strip(): break
            said.append(line.strip())
    return None if said is None else " ".join(said).strip()


def verdict(created, body, labels, files):
    """(passes, why)"""
    if created < SINCE: return True, f"opened before {SINCE[:10]}"
    touched = [f for f in files if BEHAVIOUR.match(f)]
    if not touched: return True, "no change to the default runtime, native code or launcher"
    if any(ART.match(f) for f in files): return True, "ART is changed too"
    if LABEL in labels: return True, f"a maintainer put ART off (label {LABEL})"
    said = art_answer(body)
    m = REASON.match(said or "")
    if m and len(re.findall(r"\w+", m.group(1))) >= 3: return True, "ART: " + said[:200]
    what = ("the description has no `ART:` line under **Both engines**" if said is None
            else "the `ART:` line is empty" if not said
            else "the `ART:` line gives no reason" if m
            else "the `ART:` line says neither `shared` nor `not needed`")
    return False, f"{touched[0]}{f' and {len(touched) - 1} more' if len(touched) > 1 else ''} changed, nothing in art/ did, and {what}"


HELP = f"""New pull requests support ART (--engine art) as well as the default engine. Do one of these:
- make the change in art/ too, and check it there;
- in the description, under **Both engines**, write `- ART: shared: WHY` if the changed code serves both engines, or
  `- ART: not needed: WHY`;
- if ART cannot have it yet, ask a maintainer for the label `{LABEL}`, and link the issue that tracks it.
After editing the description or the labels, use "Re-run failed jobs": no push is needed."""


def api(path, *more):
    return subprocess.run(["gh", "api", path, *more], check=True, capture_output=True, text=True).stdout


def main(repo, number):
    pr = json.loads(api(f"repos/{repo}/pulls/{int(number)}"))
    rows = [json.loads(l) for l in api(f"repos/{repo}/pulls/{int(number)}/files?per_page=100", "--paginate",
                                       "--jq", ".[] | [.filename, .previous_filename // empty]").splitlines()]
    ok, why = verdict(pr["created_at"], pr["body"], [l["name"] for l in pr["labels"]], [f for r in rows for f in r])
    # One line, so that nothing of a description is read as a workflow command.
    print(("ok: " if ok else "FAIL: ") + " ".join(why.split()))
    if not ok: print(HELP)
    return 0 if ok else 1


def self_test():
    new, rt = "2027-01-02T10:00:00Z", ["runtime/src/main/java/dev/apksim/Host.java"]
    def body(art): return f"**Problem**\nx\n\n**Both engines**\n- Default: done\n{art}\n\n**Checked locally**\n- ART: shared: not this line\n"
    template = open(__file__.replace("scripts/engines-gate.py", ".github/pull_request_template.md")).read()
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
        ("no reason", False, (new, body("- ART: not needed"), [], rt)),
        ("a bold name and CRLF", True, (new, body("- **ART engine**: not affected; it has its own class lookup").replace("\n", "\r\n"), [], rt)),
        ("a dash", True, (new, body("- ART \u2014 not needed, it does not install these hooks"), [], rt)),
        ("a heading with #", True, (new, body("- ART: shared: one class for both").replace("**Both engines**", "## Both engines"), [], rt)),
        ("a comment", False, (new, body("<!-- - ART: shared: one class for both -->"), [], rt)),
        ("outside the section", False, (new, "- ART: shared: one class for both", [], rt)),
        ("native code", False, (new, "", [], ["native/elfloader.c"])),
        ("the launcher", False, (new, "", [], ["apksim"])),
        ("a file whose name starts like it", True, (new, "", [], ["apksim.ps1"])),
    ]
    bad = [name for name, want, args in cases if verdict(*args)[0] is not want]
    for name in bad: print("FAIL", name)
    print(f"engines-gate: {len(cases) - len(bad)} of {len(cases)} ok")
    return 1 if bad else 0


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]: sys.exit(self_test())
    if len(sys.argv) != 3: sys.exit(__doc__)
    sys.exit(main(*sys.argv[1:]))
