#!/usr/bin/env python3
"""Coverage of the lines a pull request changes (docs/coverage.md "Changed lines").

    scripts/coverage-diff.py COVDIR [COVDIR...] (--base REF | --diff FILE) [--out OUT] [--expect-shards N] [--partial TEXT]
                             [--mapping R8_MAPPING.txt] [--source-prefix P] [--link-base URL] [--repo DIR]

Each COVDIR is what one test job left behind (`instrument.py --coverage`: `cov-*.cov`, `universe-*.cov`). They are
merged with scripts/coverage.py (shards and retries add up). The added lines of the diff (`git diff -U0 REF...HEAD` in
--repo, or a unified diff in FILE) are looked up in the merged report. Writes to OUT (default `coverage-diff`):

    changed.md       the summary for a pull request comment or the job summary
    changed.html     the same with every added line and its count
    changed.json     the numbers
    jacoco.xml lcov.info index.html coverage.json   the complete reports (scripts/coverage.py's)

Informational: the exit status is 0 whatever the numbers, and 2 only for a usage error. What is not a count of zero:
  no data      no COVDIR has any cov file: nothing is claimed about any line
  unmapped     a .kt/.java file the report has no source file for (a path that matches no file of the report, an
               ambiguous one, or code the probed packages leave out)
  no code      the file is in the report but none of the added lines is executable (comments, declarations)
a run with no `universe-*.cov` gets a warning (an unreached line is absent, not 0)
and the report says so when a shard is missing (a COVDIR without cov files, or fewer COVDIRs than --expect-shards) or
the suite was partial (--partial TEXT, for example the classes that were run).
"""
import argparse, glob, json, os, re, shutil, subprocess, sys, tempfile, html
from urllib.parse import quote

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import coverage

SOURCE = (".kt", ".java")
TESTS = re.compile(r"(^|/)src/(androidTest|test|testFixtures)/")


# ---------------------------------------------------------------- the diff

def parse_diff(text):
    """{path: {line: text}} of the lines the diff adds (a unified diff, any context size). File headers are only looked
    for outside a hunk (the header says how many lines it has), so an added line that starts with `++ ` is a line."""
    out, path, new, left_old, left_new = {}, None, 0, 0, 0
    for raw in text.splitlines():
        if (left_old > 0 or left_new > 0) and raw[:1] in ("+", "-", " ", "\\", ""):
            if raw.startswith("+"):
                out[path][new] = raw[1:]
                new += 1
                left_new -= 1
            elif raw.startswith("-"):
                left_old -= 1
            elif raw.startswith(" ") or raw == "":
                new += 1
                left_old -= 1
                left_new -= 1
            continue
        left_old = left_new = 0
        if raw.startswith("+++ "):
            p = raw[4:].split("\t")[0]
            path = None if p == "/dev/null" else (p[2:] if p.startswith("b/") else p)
            if path is not None:
                out.setdefault(path, {})
        elif raw.startswith("@@") and path is not None:
            m = re.match(r"@@ -\d+(?:,(\d+))? \+(\d+)(?:,(\d+))?", raw)
            if m:
                left_old = int(m.group(1)) if m.group(1) is not None else 1
                new = int(m.group(2))
                left_new = int(m.group(3)) if m.group(3) is not None else 1
    return {p: v for p, v in out.items() if v}


# ---------------------------------------------------------------- merging

def merge(dirs, expect):
    """Copies the cov files of every COVDIR into one folder (names prefixed by the shard). Returns (folder, problems)."""
    tmp = tempfile.mkdtemp(prefix="covdiff-")
    problems, have_cov, have_universe = [], 0, False
    for i, d in enumerate(dirs):
        cov = sorted(glob.glob(os.path.join(d, "cov-*.cov")))
        uni = sorted(glob.glob(os.path.join(d, "universe-*.cov")))
        if not cov and not uni:
            problems.append(f"shard {i + 1} ({d}) has no coverage files: missing shard")
            continue
        if not cov:
            problems.append(f"shard {i + 1} ({d}) has no cov-*.cov files: missing shard (a crashed run?)")
        for f in cov + uni:
            b = os.path.basename(f)
            shutil.copy(f, os.path.join(tmp, b.replace("-", f"-s{i}-", 1)))  # keeps the cov-/universe- prefix
        have_cov += len(cov)
        have_universe = have_universe or bool(uni)
    if expect and len(dirs) < expect:
        problems.append(f"{expect - len(dirs)} of {expect} expected shards were not given: missing shards")
    return tmp, problems, have_cov, have_universe


# ---------------------------------------------------------------- lookup

def find_file(path, report_files, prefix):
    """The report's key for a repository path: the longest key that is a path suffix of it."""
    p = path[len(prefix):] if prefix and path.startswith(prefix) else path
    best = None
    for k in report_files:
        if p == k or p.endswith("/" + k):
            if best is None or len(k) > len(best):
                best = k
    return best


def ranges(nums):
    out, nums = [], sorted(nums)
    for n in nums:
        if out and n == out[-1][1] + 1:
            out[-1][1] = n
        else:
            out.append([n, n])
    return [(a, b) for a, b in out]


def analyse(diff, files, universe, prefix):
    """Per changed source file: status and the numbers."""
    rows, claimed = [], {}
    for path, added in sorted(diff.items()):
        if not path.endswith(SOURCE):
            rows.append({"path": path, "status": "not code"})
        elif TESTS.search(path):
            rows.append({"path": path, "status": "test code"})
        else:
            key = find_file(path, files, prefix)
            if key:
                claimed.setdefault(key, []).append(path)
            rows.append({"path": path, "status": None, "key": key, "added": added})
    for r in rows:
        if r["status"] is not None:
            continue
        key = r["key"]
        if key is None:
            r["status"] = "unmapped"
            continue
        if len(claimed[key]) > 1:
            r["status"] = "unmapped"
            r["note"] = "ambiguous: " + ", ".join(claimed[key])
            continue
        hits = {int(k): v for k, v in files[key].items()}
        exe = sorted(n for n in r["added"] if n in hits)
        r["executable"] = len(exe)
        r["covered"] = sum(1 for n in exe if hits[n] > 0)
        r["lines"] = {n: hits.get(n) for n in sorted(r["added"])}
        r["uncovered"] = [n for n in exe if hits[n] == 0]
        r["status"] = "ok" if exe else ("no code" if universe else "unknown")
    return rows


# ---------------------------------------------------------------- output

def link(base, path, a, b):
    if not base:
        return f"{a}-{b}" if a != b else str(a)
    path = quote(path, safe="/")
    frag = f"#L{a}" if a == b else f"#L{a}-L{b}"
    return f"[{a}-{b}]({base}/{path}{frag})" if a != b else f"[{a}]({base}/{path}{frag})"


def summarize(rows):
    ok = [r for r in rows if r["status"] == "ok"]
    ex = sum(r["executable"] for r in ok)
    cv = sum(r["covered"] for r in ok)
    return {"executable": ex, "covered": cv, "uncovered": ex - cv, "files": len(ok),
            "unmapped": sum(1 for r in rows if r["status"] == "unmapped"),
            "unknown": sum(1 for r in rows if r["status"] == "unknown"),
            "no_code": sum(1 for r in rows if r["status"] == "no code"),
            "not_code": sum(1 for r in rows if r["status"] in ("not code", "test code"))}


def warnings(problems, nodata, universe, partial):
    w = list(problems)
    if nodata:
        w.append("no coverage data: nothing below is a measurement")
    elif not universe:
        w.append("no universe file: a line the run never reached is absent from the report, so a changed line with no "
                 "count may be unexecuted or not code, and unexecuted lines are not counted")
    if partial:
        w.append("partial suite: " + partial)
    return w


def markdown(rows, s, warns, nodata, link_base, title):
    out = [f"### {title}", ""]
    for w in warns:
        out.append(f"> **Warning:** {w}")
    if warns:
        out.append("")
    if nodata:
        out.append("No coverage data was found, so no changed line is reported as covered or uncovered.")
        return "\n".join(out) + "\n"
    pct = f"{100.0 * s['covered'] / s['executable']:.1f}%" if s["executable"] else "-"
    out.append(f"**{s['covered']} of {s['executable']} executable changed lines covered ({pct})** in {s['files']} "
               f"file(s); {s['unmapped']} source file(s) unmapped, {s['no_code']} with no executable changed line, "
               f"{s['unknown']} with unknown coverage, {s['not_code']} non-source or test files. Informational only.")
    out.append("")
    ok = [r for r in rows if r["status"] == "ok"]
    if ok:
        out += ["| File | Covered | Executable | Uncovered lines |", "|---|---:|---:|---|"]
        for r in ok:
            un = ", ".join(link(link_base, r["path"], a, b) for a, b in ranges(r["uncovered"])) or "-"
            out.append(f"| `{r['path']}` | {r['covered']} | {r['executable']} | {un} |")
        out.append("")
    other = [r for r in rows if r["status"] in ("unmapped", "no code", "unknown")]
    if other:
        out += ["| File | Status |", "|---|---|"]
        for r in other:
            what = "no executable changed lines"
            if r["status"] == "unmapped":
                what = "unmapped (" + r.get("note", "not in the report") + ")"
            elif r["status"] == "unknown":
                what = "no counts for these lines (missing universe)"
            out.append(f"| `{r['path']}` | {what} |")
        out.append("")
    out.append("The complete reports (`index.html`, `jacoco.xml`, `lcov.info`) and `changed.html` are in the job's "
               "`coverage-diff` artifact.")
    return "\n".join(out) + "\n"


def html_page(rows, s, warns, nodata, title):
    e = html.escape
    parts = []
    for r in rows:
        if r["status"] != "ok":
            continue
        body = []
        for n, text in sorted(r["added"].items()):
            h = r["lines"].get(n)
            cls, tag = ("", "") if h is None else (("c", f"{h}") if h > 0 else ("u", "0"))
            body.append(f'<tr class="{cls}"><td class="n">{n}</td><td class="n">{tag}</td><td><code>{e(text)}</code></td></tr>')
        parts.append(f"<h2>{e(r['path'])} <span class=n>{r['covered']}/{r['executable']}</span></h2><table>{''.join(body)}</table>")
    rest = "".join(f"<li><code>{e(r['path'])}</code>: {e(r['status'])} {e(r.get('note', ''))}</li>"
                   for r in rows if r["status"] != "ok")
    warn = "".join(f"<p class=w>Warning: {e(w)}</p>" for w in warns)
    head = ("No coverage data." if nodata else
            f"{s['covered']} of {s['executable']} executable changed lines covered.")
    return f"""<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{e(title)}</title><style>
:root{{--bg:#fff;--fg:#1c1b1f;--mut:#625f66;--ok:#d7f0d9;--bad:#f9d6d5;--w:#8a5a00}}
@media(prefers-color-scheme:dark){{:root{{--bg:#141316;--fg:#e6e1e6;--mut:#a19ca6;--ok:#1d3a20;--bad:#4a2220;--w:#e0a84a}}}}
body{{background:var(--bg);color:var(--fg);font:15px/1.5 system-ui,sans-serif;margin:0 auto;max-width:960px;padding:16px}}
table{{border-collapse:collapse;width:100%}}td{{padding:0 8px}}td.n,.n{{text-align:right;color:var(--mut);font-variant-numeric:tabular-nums}}
tr.c{{background:var(--ok)}}tr.u{{background:var(--bad)}}code{{white-space:pre-wrap}}h2{{font-size:1.05rem;margin-top:24px}}.w{{color:var(--w)}}
</style></head><body><h1>{e(title)}</h1>{warn}<p>{head}</p>{''.join(parts)}<ul>{rest}</ul></body></html>
"""


# ---------------------------------------------------------------- main

def main(argv):
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("dirs", nargs="+", metavar="COVDIR")
    g = p.add_mutually_exclusive_group(required=True)
    g.add_argument("--base", help="diff REF...HEAD in --repo")
    g.add_argument("--diff", help="a unified diff file")
    p.add_argument("--repo", default=".")
    p.add_argument("--out", default="coverage-diff")
    p.add_argument("--expect-shards", type=int, default=0)
    p.add_argument("--partial", default="", help="say the suite was partial (and how) in the report")
    p.add_argument("--mapping")
    p.add_argument("--source-prefix", default="", help="the repository path before the report's paths, stripped when matching")
    p.add_argument("--link-base", default="", help="URL of the files at the head commit (https://github.com/O/R/blob/SHA)")
    p.add_argument("--title", default="Coverage of changed lines")
    a = p.parse_args(argv)

    def no_diff(why):  # informational: say so and exit 0
        os.makedirs(a.out, exist_ok=True)
        msg = f"### {a.title}\n\n> **Warning:** the diff could not be read, so nothing is reported: {why}\n"
        with open(os.path.join(a.out, "changed.md"), "w", encoding="utf-8") as f:
            f.write(msg)
        sys.stdout.write(msg)

    if a.diff:
        try:
            with open(a.diff, encoding="utf-8", errors="replace") as f:
                text = f.read()
        except OSError as e:
            return no_diff(e)
    else:
        r = subprocess.run(["git", "-C", a.repo, "diff", "-U0", "--no-color", "--no-ext-diff",
                            "--src-prefix=a/", "--dst-prefix=b/", f"{a.base}...HEAD"],
                           capture_output=True, text=True, errors="replace")
        if r.returncode:  # a shallow checkout has no merge base
            return no_diff(r.stderr.strip())
        text = r.stdout
    diff = parse_diff(text)
    os.makedirs(a.out, exist_ok=True)
    tmp, problems, ncov, universe = merge(a.dirs, a.expect_shards)
    nodata = ncov == 0
    files = {}
    try:
        if not nodata:
            try:
                coverage.write_reports(tmp, a.out, a.mapping, a.source_prefix, title="apksim coverage", quiet=True)
                files = json.load(open(os.path.join(a.out, "coverage.json"), encoding="utf-8"))["files"]
            except (Exception, SystemExit) as e:  # a malformed .cov file: informational, so report it as no data
                problems.append(f"the coverage files could not be read ({e})")
                nodata = True
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    rows = analyse(diff, files, universe, a.source_prefix) if not nodata else \
        [{"path": q, "status": "unmapped"} for q in sorted(diff) if q.endswith(SOURCE) and not TESTS.search(q)]
    s = summarize(rows)
    warns = warnings(problems, nodata, universe, a.partial)
    md = markdown(rows, s, warns, nodata, a.link_base, a.title)
    open(os.path.join(a.out, "changed.md"), "w", encoding="utf-8").write(md)
    open(os.path.join(a.out, "changed.html"), "w", encoding="utf-8").write(html_page(rows, s, warns, nodata, a.title))
    json.dump({"summary": s, "warnings": warns, "no_data": nodata,
               "files": [{k: v for k, v in r.items() if k not in ("added", "lines")} for r in rows]},
              open(os.path.join(a.out, "changed.json"), "w", encoding="utf-8"), indent=1, sort_keys=True)
    sys.stdout.write(md)


if __name__ == "__main__":
    main(sys.argv[1:])
