#!/usr/bin/env python3
"""Builds the documentation site (website/mkdocs.yml) from sources that stay where they are.

Pages come from three places, all flat in one folder:
  website/pages/*.md   shared site pages (landing page, quick start, visual feature guides), overlaid onto all versions
  website/docs/*.md    version-specific site pages (installation, options, reference), snapshotted per release
  docs/*.md            deep-dive docs, as they are

docs/*.md files are written for github.com, so on the way in:
  - links are rewritten: docs/X.md to X.md, README.md to index.md, any other path in the repository to its page on
    github.com;
  - a table's code spans lose the backslash GitHub wants before a | (website/docs/*.md gets this too);
  - lists get what Python-Markdown needs and GitHub does not: a blank line before a list that follows a paragraph,
    and each nesting level four spaces in, whether the source nests by two or by four.

A page's <title> and meta description come from its front matter (`title:`, `description:`). website/pages/*.md
and website/docs/*.md carry their own; docs/*.md are read on github.com, which would show front matter as a table,
so theirs is in website/descriptions.tsv (`page.md<TAB>title<TAB>description`, the title may be empty, # starts a
comment; changelog.md, which is generated, has a row too) and is put into the assembled copy.

Usage:
  scripts/docs-site.py [--serve] [--strict] [--out DIR]
    --serve    live preview (zensical serve); pages are assembled once, so run again after editing a source
    --strict   exit 1 when a link between pages has no target, when a page in the nav has no description or one
               outside 50-160 characters, and, with --all-versions, when the checks under "Search engines" fail (CI)
    --no-build only assemble work/site/docs and check links
    --version V   build the copy that is served under /V/ (a release's number, or "dev"), with the version picker
    --all-versions  build the whole published tree into work/site/tree: one copy per release tag, "dev" from this
                  checkout, "latest" (the newest release's copy), versions.json, the root redirect, sitemap.xml,
                  robots.txt, llms.txt and the files of website/root/
    --deploy   build, then publish to Firebase Hosting (https://apksim.dev); with --all-versions the tree
    --deploy-only  publish the tree a --all-versions run left

Versions. The site keeps a snapshot of the docs for each release, as mike does for MkDocs sites, but without a branch
of built pages: every deploy builds each release again from its tag. A tag is a snapshot when its release is published and it has this
script (`git cat-file -e TAG:scripts/docs-site.py`); its sources (README.md, docs/, website/) are exported and built by the
tag's OWN copy of this script, run as `docs-site.py --version X.Y.Z --out DIR` with zensical on the PATH and
APKSIM_RELEASES_JSON naming a file of GitHub's release list. Keep that command line working: future versions of this
script call past ones with it.

Search engines. The tree holds the same page many times (/latest/, each release, /dev/), and a tag's script knows
nothing of the other copies, so `finish_tree` goes over the built tree once every copy is there (`finish_copy` for
each; a plain build gets the same pass with itself as the only copy):
  - canonical: a page that /latest/ has names /latest/'s copy, in every copy, so the address search engines keep
    does not change at a release. A page /latest/ lacks keeps its own address and is marked noindex, as 404.html is.
    Every canonical is absolute and on SITE's host: a second host serving the same files points at SITE's.
  - title and description: where a page still has the site's description, the one this checkout has for it (front
    matter, descriptions.tsv) is set, and its title; that is how a release built before they were written gets them.
  - Open Graph and Twitter card tags, and JSON-LD: SoftwareApplication and WebSite on the home page, a
    BreadcrumbList from the copy's nav on the others.
  - sitemap.xml at the root lists the dashboard, roadmap and /latest/ pages with their source dates (`last_changed`),
    and robots.txt names it. A copy's own sitemap.xml stays, because
    the theme's script reads it (instant navigation, and the version picker's "same page in the other version"),
    but lists /latest/ addresses: the script rebases them onto the copy it runs in.
  - llms.txt at the root lists /latest/'s pages with their descriptions for language models (`llms_txt`), and the
    tree's 404.html gets links to the pages a reader most likely wanted.
  - website/root/* is copied to the root as it is: a search engine's site-verification file goes there.
What the pass adds is in the page's <head>, between two comments, and a second run changes nothing. A page's
address is always made from SITE: moving the site to another host is that constant and website/mkdocs.yml's
site_url (docs/internals/scripts-docs-ci.md has the list).

Browser caches. website/firebase.json lets a browser keep site.css for a year and a picture for a month, which is
safe only because the same pass (`stamp`) ends every page's address for one with ?v= and a hash of the file: a
changed file has a new address, and the page that names it is kept for an hour at most. `check_tree` refuses a
tree whose /latest/ pages name site.css without it. The pass also has each page ask for the text font itself
(FONT_PRELOAD), so that a browser fetches it beside the stylesheet that names it and not after reading that.

Needs Zensical, on the PATH or in work/site-venv (once):
  python3 -m venv work/site-venv && work/site-venv/bin/pip install -r website/requirements.txt
"""
import argparse
import hashlib
import html
import json
import os
import re
import shutil
import subprocess
import sys
import urllib.parse
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO = "https://github.com/aglose/apksim"
FIREBASE_PROJECT = "apksim"   # its Hosting sites: apksim-docs (SITE's domain) and apksim (the old address)
SITE = "https://apksim.dev/"
OLD_SITES = ("https://apksim.web.app/",)      # where the site was: a release's notes may still link there
# The project shares its name with two things it has nothing to do with. Said to search engines and to language
# models where they look for it (the home page's JSON-LD, llms.txt), when the page that tells them apart exists.
NOT_THIS = "apksim-vs-droidsim.md"
NOT_THIS_TEXT = ("An independent open-source project (github.com/aglose/apksim). It is not the apksim subcommand of "
                 "Google's Android CLI, whose simulator is droidsim, and not the APK download website apksim.com.")
API_RELEASES = "https://api.github.com/repos/aglose/apksim/releases?per_page=100"
RELEASE_TAG = re.compile(r"^v(\d+)\.(\d+)\.(\d+)$")

# Internal docs, spikes, and historical plans under docs/ hidden from the website across all versions.
# They stay in docs/ in git, and any links to them rewrite to GitHub.
DOCS_HIDDEN = {
    "ios-simulator-parity.md",
    "corpus.md",
    "compatibility-plan.md",
    "agent-priorities.md",
    "workflow-plan.md",
    "crawl-deps-spike.md",
    "plan.md",
    "perf-plan.md",
    "throughput-plan.md",
    "linux-stream-quality-plan.md",
    "roadmap.md",
    "api-levels.md",
    "startup-gate.md",
    "art-ready.md",
    "test-cpu-gate.md",
    "conformance.md",
    "ci-testbed.md",
    "uiautomator-engine.md",
    "saved-options.md",
}
# Docs under docs/ that have a concise, user-facing page in website/pages/ (links still point on-site).
DOCS_REPLACED = {
    "beam.md",
    "serve.md",
    "pr-preview.md",
    "network.md",
    "mcp.md",
    "flight-recorder.md",
    "replay.md",
    "trace-viewer.md",
    "crawl.md",
}
DOCS_SKIP = DOCS_HIDDEN | DOCS_REPLACED

FENCE = re.compile(r"^(\s*)(```+|~~~+)")
LIST_ITEM = re.compile(r"^(\s*)([-*+]|\d+[.)])\s+\S")
HEADING = re.compile(r"^(#{1,6})\s+(.*?)\s*#*\s*$")
HEADING_ID = re.compile(r"\s*\{:?\s*#([\w-]+)\s*\}$")
LINK = re.compile(r"(\]\()([^)\s]+)((?:\s+\"[^\"]*\")?\))")


def scalar(text):
    """A YAML scalar's text: quotes and a trailing comment off."""
    text = text.strip()
    if text[:1] == '"':
        try:
            return json.loads(text)
        except ValueError:
            return text.strip('"')
    if text[:1] == "'":
        return text[1:text.rfind("'")].replace("''", "'") if text.rfind("'") > 0 else text[1:]
    return re.sub(r"\s+#.*$", "", text)


def front_matter(lines):
    """A page's lines as (meta, front, body): its YAML front matter's top-level scalars as {key: text} (a nested
    value is ""), the front matter's lines without the two --- lines, and the rest. No YAML library: the script
    runs with whatever Python has Zensical on its PATH."""
    if not lines or lines[0].rstrip() != "---":
        return {}, [], lines
    end = next((k for k in range(1, len(lines)) if lines[k].rstrip() == "---"), None)
    if end is None:
        return {}, [], lines
    front, meta, k = lines[1:end], {}, 0
    while k < len(front):
        m = re.match(r"^([A-Za-z_][\w-]*):(?:\s+(.*))?$", front[k])
        k += 1
        if not m:
            continue
        value, more = (m.group(2) or "").strip(), []
        while k < len(front) and (not front[k].strip() or front[k][0] in " \t"):
            more.append(front[k].strip())
            k += 1
        if value[:1] in (">", "|"):                    # a block scalar: folded, or kept line by line
            value = ("\n" if value[0] == "|" else " ").join(l for l in more if l or value[0] == "|").strip()
        elif value and value[0] not in "[{":
            value = scalar(" ".join([value] + [l for l in more if l]))
        else:
            value = ""
        meta[m.group(1)] = value
    return meta, front, lines[end + 1:]


def descriptions(problems):
    """website/descriptions.tsv as {page: {"title": ..., "description": ...}}: the metadata of pages whose source
    cannot carry front matter (docs/*.md, the generated changelog)."""
    path = os.path.join(ROOT, "website", "descriptions.tsv")
    rows = {}
    if not os.path.exists(path):
        return rows
    with open(path, encoding="utf-8") as f:
        for n, line in enumerate(f.read().split("\n"), 1):
            if not line.strip() or line.startswith("#"):
                continue
            cells = [c.strip() for c in line.split("\t")]
            if len(cells) != 3 or not cells[0].endswith(".md"):
                problems.append("website/descriptions.tsv line %d: not page.md<TAB>title<TAB>description" % n)
            elif cells[0] in rows:
                problems.append("website/descriptions.tsv line %d: a second row for %s" % (n, cells[0]))
            else:
                rows[cells[0]] = {"title": cells[1], "description": cells[2]}
    return rows


def slug(text):
    """GitHub's anchor for a heading (and pymdownx's slugify(case='lower'), which the site is set to)."""
    text = re.sub(r"`|\*\*|__|\[([^\]]*)\]\([^)]*\)", lambda m: m.group(1) or "", text)
    text = re.sub(r"[^\w\- ]", "", text.strip().lower())
    return text.replace(" ", "-")


def outside_fences(lines):
    """Yields (index, line, in_fence)."""
    fence = None
    for i, line in enumerate(lines):
        m = FENCE.match(line)
        if fence is None and m:
            fence = m.group(2)[0] * 3
            yield i, line, True
        elif fence is not None:
            if m and m.group(2).startswith(fence) and line.strip().strip("`~") == "":
                fence = None
            yield i, line, True
        else:
            yield i, line, False


def headings(lines):
    """(line, level, text, anchor) of each heading. A heading that names its anchor (`## Text {#id}`, attr_list)
    has that one, and its text is what is before the braces."""
    seen = {}
    out = []
    for i, line, fenced in outside_fences(lines):
        m = None if fenced else HEADING.match(line)
        named = HEADING_ID.search(m.group(2)) if m else None
        if named:
            out.append((i, len(m.group(1)), m.group(2)[:named.start()], named.group(1)))
        elif m:
            s = slug(m.group(2))
            n = seen.get(s, 0)
            seen[s] = n + 1
            out.append((i, len(m.group(1)), m.group(2), s if n == 0 else "%s-%d" % (s, n)))
    return out


def fix_lists(lines):
    """Lists as Python-Markdown wants them: a blank line before a list that follows a paragraph, and each nesting
    level four spaces in, whether the source nested by two spaces or by four."""
    out = []
    stack = []            # the indentation of the list items open above this line, outermost first
    block_has_list = False
    prev_blank = True
    shift = None          # inside a fence: (closing marker, spaces to remove, spaces to add)
    for line in lines:
        if shift is not None:
            body = line[shift[1]:] if line[:shift[1]].strip() == "" else line.lstrip(" ")
            out.append(" " * shift[2] + body if line.strip() else line)
            m = FENCE.match(line)
            if m and m.group(2).startswith(shift[0]) and line.strip().strip("`~") == "":
                shift = None
            continue
        if not line.strip():
            out.append(line)
            prev_blank = True
            block_has_list = False
            continue
        indent = len(line) - len(line.lstrip(" "))
        fence = FENCE.match(line)
        item = LIST_ITEM.match(line)
        if item:
            while stack and stack[-1] > indent:
                stack.pop()
            if not stack or indent >= stack[-1] + 2:
                stack.append(indent)
            if not prev_blank and not block_has_list and len(stack) == 1:
                out.append("")
            block_has_list = True
            out.append(" " * (4 * (len(stack) - 1)) + line.lstrip(" "))
        elif indent == 0 and not fence:
            stack = []
            out.append(line)
        elif not stack:
            if fence:
                shift = (fence.group(2)[0] * 3, 0, 0)
            out.append(line)
        else:
            # inside a list item: its text, or a fence, sits one level in from the item's marker
            while len(stack) > 1 and stack[-1] >= indent:
                stack.pop()
            if indent == 0:
                stack = []
                shift = (fence.group(2)[0] * 3, 0, 0)
                out.append(line)
            else:
                inner = 4 * len(stack)
                if fence:
                    shift = (fence.group(2)[0] * 3, indent, inner)
                out.append(" " * inner + line.lstrip(" "))
        prev_blank = False
    return out


def vkey(version):
    m = RELEASE_TAG.match("v" + version.lstrip("v"))
    return tuple(int(x) for x in m.groups()) if m else (0, 0, 0)


def fetch(url):
    """GitHub's API answer for url, with CI's token when there is one."""
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    headers = {"Accept": "application/vnd.github+json", "User-Agent": "apksim-docs-site"}
    if token:
        headers["Authorization"] = "Bearer " + token
    try:
        with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20) as r:
            return r.read().decode("utf-8")
    except OSError:
        # a python.org Python on a Mac has no root certificates until its installer's script is run: curl has the
        # system's. The headers go in on stdin: a command line shows in `ps`
        config = "".join('header = "%s: %s"\n' % kv for kv in headers.items())
        return subprocess.run(["curl", "-fsSL", "--max-time", "20", "--config", "-", url], input=config,
                              capture_output=True, text=True, check=True).stdout


def releases():
    """GitHub's published releases, newest first, or None when they cannot be read (offline, rate limit)."""
    path = os.environ.get("APKSIM_RELEASES_JSON")
    try:
        if path:
            with open(path, encoding="utf-8") as f:
                data = json.load(f)
        else:
            data, page = [], 1
            while True:
                batch = json.loads(fetch("%s&page=%d" % (API_RELEASES, page)))
                data += batch
                page += 1
                if len(batch) < 100:
                    break
    except Exception as e:     # the site builds without a changelog rather than not at all
        print("docs-site: release notes not read (%s): the changelog page only links to GitHub" % e, file=sys.stderr)
        return None
    data = [r for r in data if not r.get("draft") and not r.get("prerelease") and RELEASE_TAG.match(r["tag_name"])]
    return sorted(data, key=lambda r: vkey(r["tag_name"]), reverse=True)


def changelog(rels, upto=None):
    """The changelog page: each release's notes as GitHub has them, newest first, none newer than `upto`."""
    lines = ["# Changelog", "",
             "What changed in each release, from the [release notes on GitHub](%s/releases)." % REPO, ""]
    if not rels:
        return lines + ["The notes could not be read when this page was built."]
    for r in rels:
        version = r["tag_name"].lstrip("v")
        if upto and vkey(version) > vkey(upto):
            continue
        lines += ["## " + version, "",
                  "Released %s. [Downloads on GitHub](%s)" % ((r.get("published_at") or "")[:10], r["html_url"]), ""]
        body = r.get("body") or ""
        for old in OLD_SITES:        # notes written before the site moved: no reader is sent through a redirect
            body = body.replace(old, SITE)
        body = body.replace("\r", "").split("\n")
        for _, line, fenced in outside_fences(body):
            m = None if fenced else HEADING.match(line)
            lines.append("#" * max(3, len(m.group(1))) + " " + m.group(2) if m else line)   # under its "## VERSION"
        lines.append("")
    return lines


def format_table_pipes(line):
    if not line.lstrip().startswith("|"):
        return line
    # GitHub reads \| inside a table's code span as |; Python-Markdown shows the backslash
    # and an option's alternatives (`--window front|nofocus|...`) may wrap after each |
    parts = re.split(r"(`[^`]*`)", line)
    for k in range(1, len(parts), 2):
        code = parts[k][1:-1].replace("\\|", "|")
        if "|" in code:
            code = code.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
            parts[k] = "<code>" + code.replace("|", "&#124;<wbr>") + "</code>"
    return "".join(parts)


class Site:
    def __init__(self):
        self.pages = {}      # name -> lines, without the front matter
        self.front = {}      # name -> the front matter's lines
        self.meta = {}       # name -> the front matter's top-level scalars
        self.anchors = {}    # name -> set of anchors
        self.origin = {}     # name -> source folder (or "generated")
        self.problems = []

    def load(self):
        pages_dir = os.path.join("website", "pages")
        for folder in ("docs", os.path.join("website", "docs"), pages_dir):
            folder_path = os.path.join(ROOT, folder)
            if not os.path.isdir(folder_path):
                continue
            for name in sorted(os.listdir(folder_path)):
                if name.endswith(".md"):
                    if folder == "docs" and name in DOCS_SKIP:
                        continue
                    if name in self.pages and not (folder == pages_dir and os.environ.get("APKSIM_UI_OVERLAY")):
                        sys.exit("docs-site: two sources for the page " + name)
                    with open(os.path.join(folder_path, name), encoding="utf-8") as f:
                        # the front matter is kept apart: a # comment in it is no heading, and it is no Markdown
                        # for convert() to rewrite
                        self.meta[name], self.front[name], self.pages[name] = front_matter(f.read().split("\n"))
                    self.origin[name] = folder
        self.repeated = {}   # name -> anchors of a heading whose text an earlier heading of the page has
        for name, lines in self.pages.items():
            heads = headings(lines)
            self.anchors[name] = {h[3] for h in heads}
            self.repeated[name] = {h[3] for h in heads if re.fullmatch(re.escape(slug(h[2])) + r"-\d+", h[3])}

    def describe(self, table):
        """Each page's title and description, {page: {"title": ..., "description": ...}}: its own front matter's,
        else its row's in `table` (descriptions.tsv)."""
        out = {}
        for page in set(self.pages) | set(table):         # a generated page (the changelog) has a row only
            own, row = self.meta.get(page, {}), table.get(page, {})
            out[page] = {k: own.get(k) or row.get(k) or "" for k in ("title", "description")}
        return out

    def assembled(self, page, lines, described):
        """The page as the site generator reads it: front matter, with the title and description the source's own
        front matter lacks, then `lines`."""
        own = self.meta.get(page, {})
        extra = ["%s: %s" % (k, json.dumps(described[page][k], ensure_ascii=False))     # JSON's string is YAML's
                 for k in ("title", "description") if described[page][k] and not own.get(k)]
        front = self.front.get(page, []) + extra
        return ["---"] + front + ["---"] + lines if front else lines

    def target(self, page, url):
        """Where a link written in `page`'s source goes on the site."""
        if re.match(r"^[a-z][a-z0-9+.-]*:", url) or url.startswith("//"):
            return url
        folder = self.origin.get(page)
        path, _, anchor = url.partition("#")
        if folder and folder.startswith("website"):
            return url                                    # written for the site
        if not path:
            return url
        full = os.path.normpath(os.path.join(folder or "", path))
        if full == "README.md":
            return "index.md" if not anchor else REPO + "#" + anchor
        if os.path.dirname(full) == "docs" and os.path.exists(os.path.join(ROOT, full)):
            if (full.endswith(".md") and os.path.basename(full) not in DOCS_HIDDEN) or full.endswith(".svg"):
                return os.path.basename(full) + ("#" + anchor if anchor else "")
        if full.startswith(".."):
            self.problems.append("%s: link leaves the repository: %s" % (page, url))
            return url
        if not os.path.exists(os.path.join(ROOT, full)):
            self.problems.append("%s: no such file: %s" % (page, url))
        kind = "tree" if os.path.isdir(os.path.join(ROOT, full)) else "blob"
        return "%s/%s/main/%s%s" % (REPO, kind, full, "#" + anchor if anchor else "")

    def convert(self, page):
        lines = self.pages[page]
        origin = self.origin.get(page, "")
        if origin == os.path.join("website", "pages"):
            return lines                                  # written for the site's Markdown already
        if origin == os.path.join("website", "docs"):
            return [line if fenced else format_table_pipes(line)
                    for _, line, fenced in outside_fences(lines)]
        if origin == "generated":
            return fix_lists(lines)                       # GitHub's release notes: their links are absolute
        out = []
        for _, line, fenced in outside_fences(lines):
            if not fenced:
                # not inside `code spans`
                parts = re.split(r"(`[^`]*`)", line)
                for k in range(0, len(parts), 2):
                    parts[k] = LINK.sub(lambda m: m.group(1) + self.target(page, m.group(2)) + m.group(3), parts[k])
                line = format_table_pipes("".join(parts))
            out.append(line)
        return fix_lists(out)

    def check(self, page, lines):
        if getattr(self, "origin", {}).get(page) == "generated":
            return
        for _, line, fenced in outside_fences(lines):
            if fenced:
                continue
            for part in re.split(r"(`[^`]*`)", line)[::2]:
                for m in LINK.finditer(part):
                    url = m.group(2)
                    if re.match(r"^[a-z][a-z0-9+.-]*:", url) or url.startswith("//"):
                        continue
                    path, _, anchor = url.partition("#")
                    to = path or page
                    if to.endswith(".md"):
                        if to not in self.pages:
                            self.problems.append("%s: link to a page that does not exist: %s" % (page, url))
                        elif anchor and anchor in self.repeated[to]:
                            self.problems.append("%s: %s#%s is a repeated heading's numbered anchor, which the "
                                                 "site numbers differently" % (page, to, anchor))
                        elif anchor and anchor not in self.anchors[to]:
                            self.problems.append("%s: %s has no heading #%s" % (page, to, anchor))


def nav_pages(config):
    return set(re.findall(r":\s+([\w.-]+\.md)\s*$", config, re.M))


def find_zensical():
    venv = os.path.join(ROOT, "work", "site-venv", "bin", "zensical")
    tool = shutil.which("zensical") or (venv if os.path.exists(venv) else None)
    if not tool:
        sys.exit("docs-site: zensical is not installed. Once:\n"
                 "  python3 -m venv work/site-venv && work/site-venv/bin/pip install -r website/requirements.txt")
    return tool


def git(*args):
    return subprocess.run(["git", "-C", ROOT] + list(args), capture_output=True, text=True)


def snapshot_tags(rels):
    """Tags of published releases whose commit has this script, newest first: the releases the site keeps a copy
    of. A tag alone is not one: a release is a draft from its tag's push until it is published, and /latest/ must
    not move before that. With no release list (rels is None, offline) every such tag counts."""
    names = [t for t in git("tag", "--list", "v*").stdout.split() if RELEASE_TAG.match(t)]
    if rels is not None:
        published = {r["tag_name"] for r in rels}
        names = [t for t in names if t in published]
    names = [t for t in names if git("cat-file", "-e", t + ":scripts/docs-site.py").returncode == 0
             and git("cat-file", "-e", t + ":website/mkdocs.yml").returncode == 0]
    return sorted(names, key=vkey, reverse=True)


def strip_hidden_nav(nav_text, hidden):
    """Remove nav entries pointing at pages in `hidden`, and prune any section left with no children."""
    lines = []
    for line in nav_text.splitlines():
        m = re.search(r":\s+([\w.-]+\.md)\s*$", line)
        if m and m.group(1) in hidden:
            continue
        lines.append(line)
    # Prune section headers (lines ending with ':') that no longer have any more-indented children.
    changed = True
    while changed:
        changed = False
        pruned = []
        for i, line in enumerate(lines):
            if line.rstrip().endswith(":"):
                indent = len(line) - len(line.lstrip(" "))
                has_child = False
                for nxt in lines[i + 1:]:
                    if not nxt.strip():
                        continue
                    nxt_indent = len(nxt) - len(nxt.lstrip(" "))
                    has_child = nxt_indent > indent
                    break
                if not has_child:
                    changed = True
                    continue
            pruned.append(line)
        lines = pruned
    return "\n".join(lines) + ("\n" if nav_text.endswith("\n") else "")


def overlay_ui(dest):
    """Apply this checkout's site UI (assets, theme/chrome config, hidden-page filter, and website/pages/*.md)
    onto an exported release tag so readability and nav cleanup reach every published version while each tag
    keeps its own version-specific docs (README.md, docs/, and remaining nav)."""
    # Not the sample app map (6 MB): a tag that has the page about it (docs/app-map.md) has its own.
    shutil.copytree(os.path.join(ROOT, "website", "assets"),
                    os.path.join(dest, "website", "assets"), dirs_exist_ok=True, ignore=shutil.ignore_patterns("app-map"))
    # The shared home and System design pages reference the same SVG as the README.
    shutil.copyfile(os.path.join(ROOT, "docs", "architecture.svg"),
                    os.path.join(dest, "docs", "architecture.svg"))
    main_cfg_path = os.path.join(ROOT, "website", "mkdocs.yml")
    tag_cfg_path = os.path.join(dest, "website", "mkdocs.yml")
    with open(main_cfg_path, encoding="utf-8") as f:
        main_cfg = f.read()
    with open(tag_cfg_path, encoding="utf-8") as f:
        tag_cfg = f.read()
    marker = "\nnav:\n"
    if marker in main_cfg and marker in tag_cfg:
        main_head = main_cfg.split(marker, 1)[0]
        tag_nav = strip_hidden_nav(tag_cfg.split(marker, 1)[1], DOCS_HIDDEN)
        # Earlier releases called their detailed plan "Roadmap". Keep it available alongside
        # the current overview so /latest/ gets the new destination on the first deploy.
        tag_nav = tag_nav.replace("      - 'Roadmap': public-roadmap.md",
                                  "      - 'Roadmap ↗': " + SITE + "roadmap/\n"
                                  "      - 'Roadmap details': public-roadmap.md")
        tag_cfg = main_head + marker + tag_nav
        with open(tag_cfg_path, "w", encoding="utf-8") as f:
            f.write(tag_cfg)
    listed = nav_pages(tag_cfg)
    pages_src = os.path.join(ROOT, "website", "pages")
    pages_dst = os.path.join(dest, "website", "pages")
    os.makedirs(pages_dst, exist_ok=True)
    overlaid = set()
    for name in sorted(os.listdir(pages_src)):
        if name.endswith(".md") and name in listed:
            with open(os.path.join(pages_src, name), encoding="utf-8") as f:
                if "](app-map.md" in f.read() and "app-map.md" not in listed:
                    continue  # about the app map, which that release does not have: its own page stays
            shutil.copy(os.path.join(pages_src, name), os.path.join(pages_dst, name))
            overlaid.add(name)
    # Patch the tag's docs-site.py so:
    # 1. DOCS_HIDDEN pages are skipped on load and links to them rewrite to GitHub (no broken links);
    # 2. Overlaid website/pages/*.md cleanly replace README_PAGES and docs/*.md without collisions.
    tag_script = os.path.join(dest, "scripts", "docs-site.py")
    if os.path.exists(tag_script):
        with open(tag_script, encoding="utf-8") as f:
            code = f.read()
        hidden_decl = (
            "OVERLAY_HIDDEN = %r\n"
            "OVERLAY_PAGES = %r\n"
            "FENCE = re.compile"
        ) % (sorted(DOCS_HIDDEN), sorted(overlaid))
        if "OVERLAY_HIDDEN =" not in code:
            code = code.replace("FENCE = re.compile", hidden_decl, 1)
        load_marker = 'if name.endswith(".md"):'
        load_patch = (
            'if name.endswith(".md"):\n'
            '                    if folder == "docs" and (name in OVERLAY_HIDDEN or name in OVERLAY_PAGES):\n'
            '                        continue'
        )
        if "name in OVERLAY_HIDDEN" not in code:
            code = code.replace(load_marker, load_patch, 1)
        old_coll = 'if name in self.pages:\n                        sys.exit("docs-site: two sources for the page " + name)'
        new_coll = ('if name in self.pages and not folder.startswith("website"):\n'
                    '                        sys.exit("docs-site: two sources for the page " + name)')
        if old_coll in code:
            code = code.replace(old_coll, new_coll, 1)
        # 3. The tag's copy is built for this checkout's address: the tag's script insists that mkdocs.yml's
        #    site_url, which is this checkout's now, is its own SITE, and writes its canonicals from it.
        code = re.sub(r'^SITE = "[^"\n]*"', lambda m: "SITE = %r" % SITE, code, count=1, flags=re.M)
        old_target = 'if full.endswith(".md") or full.endswith(".svg"):'
        new_target = 'if (full.endswith(".md") and os.path.basename(full) not in OVERLAY_HIDDEN) or full.endswith(".svg"):'
        if old_target in code:
            code = code.replace(old_target, new_target, 1)
        with open(tag_script, "w", encoding="utf-8") as f:
            f.write(code)


def export(tag, dest):
    """A tag's sources for the site, and an empty file for every other path it has, so that the tag's script can
    tell which of its links name a file and which a folder."""
    shutil.rmtree(dest, ignore_errors=True)
    os.makedirs(dest)
    archive = subprocess.Popen(["git", "-C", ROOT, "archive", tag, "README.md", "docs", "website",
                                "scripts/docs-site.py"], stdout=subprocess.PIPE)
    untar = subprocess.run(["tar", "-x", "-C", dest], stdin=archive.stdout)
    archive.stdout.close()     # so that git archive ends, not blocks, when tar stopped reading
    if archive.wait() != 0 or untar.returncode != 0:
        return False
    for name in git("ls-tree", "-r", "-z", "--name-only", tag).stdout.split("\0"):
        path = os.path.join(dest, name)
        if name and not os.path.exists(path):
            os.makedirs(os.path.dirname(path), exist_ok=True)
            open(path, "w").close()
    overlay_ui(dest)
    return True


# What finish_copy adds to a page's <head> sits between these two comments, so that a later run, or a later version
# of this script going over a copy an earlier one finished, takes it out and writes it again. Keep them as they are.
HEAD_OPEN, HEAD_CLOSE = "<!-- docs-site.py: search engines and link previews -->", "<!-- /docs-site.py -->"
HEAD_BLOCK = re.compile(re.escape(HEAD_OPEN) + ".*?" + re.escape(HEAD_CLOSE) + "\n", re.S)
# the generator's own tags, as Zensical 0.1.2 writes them
HEAD_CANONICAL = re.compile(r'<link rel="canonical" href="[^"]*">')
HEAD_DESCRIPTION = re.compile(r'<meta name="description" content="([^"]*)">')
HEAD_TITLE = re.compile(r"<title>(.*?)</title>", re.S)
ANY_CANONICAL = re.compile(r"""<link\b[^>]*\brel=["']?canonical["']?[^>]*>""", re.I)
SOCIAL_CARD = os.path.join("site-assets", "social-card.png")      # website/assets/social-card.png, when there is one
# The font of running text (website/assets/fonts, named in site.css): each page asks for it in its <head>, since a
# browser otherwise learns of it only once it has read site.css. A new cut of the font is a new name in both
# (check_tree compares them).
FONT_PRELOAD = "site-assets/fonts/atkinson-hyperlegible-next-v7-latin.woff2"
SITE_CSS = re.compile(r'href="([^"?#]*)site-assets/site\.css(?:\?v=[0-9a-f]+)?"')
# A page's own stylesheet and pictures, by a path (not another site's, and not one with a query of its own), in a
# tag's src or href: a page that shows HTML as text has the same words outside a tag
TAG = re.compile(r"<[a-zA-Z][^<>]*>")
STAMPED = re.compile(r'(?<![\w-])(src|href)="([^"?#:]+\.(?:svg|png|webp|jpe?g|gif)|[^"?#:]*site-assets/site\.css)'
                     r'(?:\?v=[0-9a-f]+)?"')
NAV_ITEM = re.compile(r"""^(\s*)-\s+(?:'((?:[^']|'')*)'|"([^"]*)"|([^:'"][^:]*?))\s*:(?:\s+(.*?))?\s*$""")


def site_setting(config, key):
    m = re.search(r"^%s:\s*(.+)$" % key, config, re.M)
    return scalar(m.group(1)) if m else ""


def nav_trails(config):
    """A mkdocs.yml's nav as (trails, titles): trails[page] is the sections the page is under, outermost first,
    each (title, the section's first page: where the theme's tab for it goes); titles[page] is its nav title."""
    entries = []
    for line in ("\n" + config).partition("\nnav:\n")[2].split("\n"):
        m = NAV_ITEM.match(line)
        if m:
            title = m.group(2).replace("''", "'") if m.group(2) is not None else m.group(3) or m.group(4) or ""
            entries.append((len(m.group(1)), title, scalar(m.group(5) or "")))
        elif line.strip() and not line[0].isspace() and not line.startswith(("#", "-")):
            break                                         # the next top-level key
    trails, titles, open_sections = {}, {}, []
    for k, (indent, title, to) in enumerate(entries):
        while open_sections and open_sections[-1][0] >= indent:
            open_sections.pop()
        if not to:
            first = None
            for indent2, _, to2 in entries[k + 1:]:
                if indent2 <= indent:
                    break
                if to2.endswith(".md"):
                    first = to2
                    break
            open_sections.append((indent, title, first))
        elif to.endswith(".md") and to not in trails:
            trails[to] = [(t, first) for _, t, first in open_sections]
            titles[to] = title
    return trails, titles


def page_files(folder):
    """The pages of a built copy, as paths under it ("index.html", "quickstart/index.html", "404.html"), sorted.
    The theme's and the site's asset folders hold no pages."""
    out = []
    for where, dirs, files in os.walk(folder):
        if where == folder:
            dirs[:] = [d for d in dirs if d not in ("assets", "site-assets")]
        out += [os.path.relpath(os.path.join(where, f), folder) for f in files if f.endswith(".html")]
    return sorted(p.replace(os.sep, "/") for p in out)


def page_path(rel):
    """A page's address under its copy: "quickstart/" for "quickstart/index.html", "" for the home page."""
    return rel[:-len("index.html")] if rel == "index.html" or rel.endswith("/index.html") else rel


def page_source(rel):
    """The source's name for a built page: "quickstart.md" for "quickstart/index.html"."""
    if rel == "index.html":
        return "index.md"
    return rel[:-len("/index.html")] + ".md" if rel.endswith("/index.html") else None


def built_page(source):
    """page_source's inverse."""
    return "index.html" if source == "index.md" else source[:-len(".md")] + "/index.html"


def png_size(path):
    with open(path, "rb") as f:
        head = f.read(24)
    if head[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")


def write_if_changed(path, text):
    try:
        with open(path, encoding="utf-8") as f:
            if f.read() == text:
                return
    except OSError:
        pass
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def sitemap(urls, days=None):
    """`days`: the day an address's page last changed (YYYY-MM-DD), for those it is known for."""
    days = days or {}
    return ('<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n'
            + "".join("  <url><loc>%s</loc>%s</url>\n" % (html.escape(u, quote=False),
                                                         "<lastmod>%s</lastmod>" % days[u] if days.get(u) else "")
                      for u in urls) + "</urlset>\n")


def last_changed(newest, rels):
    """The day each of /latest/'s pages last changed, by its source's name ("quickstart.md"), for the sitemap's
    <lastmod>: a search engine reads a page again sooner when the date moved, and stops believing dates that move
    with every deploy. A page of website/pages/ is this checkout's in every copy (overlay_ui), so its day is its
    last commit here; any other page is the newest release's, and its day is its last commit up to that tag; the
    changelog is made from the release list, and its day is that release's. No day is given where the history
    cannot say: a shallow clone would date every page by its one commit."""
    if git("rev-parse", "--is-shallow-repository").stdout.strip() != "false":
        return {}

    def days(ref, *folders):
        out, day = {}, None
        log = git("log", "--format=@%cs", "--name-only", "--diff-filter=d", ref, "--", *folders)
        for line in log.stdout.split("\n") if log.returncode == 0 else []:
            if line.startswith("@"):
                day = line[1:]
            elif line.endswith(".md"):
                out.setdefault(os.path.basename(line), day)     # newest commit first
        return out

    ref = "HEAD" if newest == "dev" else "v" + newest
    # docs/internals/ is not on the site, and a note there may share a page's name
    out = days(ref, "website/pages", "website/docs", "docs", ":(exclude)docs/internals")
    shared = os.path.join(ROOT, "website", "pages")
    out.update((name, day) for name, day in days("HEAD", "website/pages").items()
               if os.path.exists(os.path.join(shared, name)))
    out.pop("changelog.md", None)
    for r in rels or []:
        if newest == "dev" or r["tag_name"] == "v" + newest:
            out["changelog.md"] = (r.get("published_at") or "")[:10]
            break
    return {name: day for name, day in out.items() if re.fullmatch(r"\d{4}-\d\d-\d\d", day or "")}


def stamp(text, folder, rel, hashes):
    """`text` (of the page at `rel` in the copy in `folder`) with ?v= and the file's hash after each address of
    site.css or a picture that the build has: what lets website/firebase.json give them long lifetimes. An address
    that starts with / (404.html's do) is from the root: a plain build's own folder, or the tree's, which holds the
    copy. One that leaves its root is left alone. `hashes` keeps the hashes between pages."""
    def digest(root, *parts):
        root = os.path.normpath(root)
        path = os.path.normpath(os.path.join(root, *parts))
        if not path.startswith(root + os.sep):
            return None
        if path not in hashes:
            try:
                with open(path, "rb") as f:
                    hashes[path] = hashlib.sha256(f.read()).hexdigest()[:10]
            except OSError:
                hashes[path] = None
        return hashes[path]

    def one(m):
        url = urllib.parse.unquote(html.unescape(m.group(2)))
        if url.startswith("/"):
            found = digest(folder, url.lstrip("/")) or digest(os.path.dirname(folder), url.lstrip("/"))
        else:
            found = digest(folder, os.path.dirname(rel), url)
        return '%s="%s%s"' % (m.group(1), m.group(2), "?v=" + found if found else "")
    return TAG.sub(lambda tag: STAMPED.sub(one, tag.group(0)), text)


def json_ld(data):
    # "<" as an escape: nothing in the JSON can then end the script element
    return '<script type="application/ld+json">%s</script>' % json.dumps(
        data, ensure_ascii=False, separators=(",", ":")).replace("<", "\\u003c")


def finish_copy(folder, own, canon, canon_dir, about):
    """The search-engine pass over one built copy (this file's header says what it does and why). `own` is the
    copy's address, `canon` and `canon_dir` the address and folder of the copy that search engines are sent to
    (the same copy for /latest/ itself and for a plain build). `about` has the site's name and description, the
    newest release, {page: title and description} and the copy's mkdocs.yml (for its nav)."""
    name, default = about["site_name"], about["site_description"]
    owner = REPO.rsplit("/", 1)[0]
    author = {"@type": "Person", "name": owner.rsplit("/", 1)[1], "url": owner}
    trails, nav_titles = nav_trails(about.get("config", ""))
    card = os.path.join(canon_dir, SOCIAL_CARD)
    card_size = png_size(card) if os.path.exists(card) else None

    def address(rel):
        """Where search engines are sent for the page at `rel` in this copy."""
        return (canon if os.path.exists(os.path.join(canon_dir, rel)) else own) + page_path(rel)

    pages = page_files(folder)
    hashes = {}
    for rel in pages:
        path = os.path.join(folder, rel)
        with open(path, encoding="utf-8") as f:
            text = f.read()
        start, end = text.find("<head>"), text.find("</head>")
        if start < 0 or end < start:
            continue
        head = stamp(HEAD_BLOCK.sub("", text[start:end]), folder, rel, hashes)
        lost = os.path.basename(rel) == "404.html"
        source = page_source(rel)
        mine = about["pages"].get(source, {})
        add = []

        if mine.get("title") and HEAD_TITLE.search(head):
            # as the theme writes a front matter title, but for one that names the site already
            title = mine["title"] if re.search(r"\b%s\b" % re.escape(name), mine["title"], re.I) \
                else "%s - %s" % (mine["title"], name)
            head = HEAD_TITLE.sub(lambda m: "<title>%s</title>" % html.escape(title, quote=False), head, count=1)
        m = HEAD_TITLE.search(head)
        title = html.unescape(" ".join(m.group(1).split())) if m else name
        if title.endswith(" - " + name):
            title = title[:-len(" - " + name)]

        m = HEAD_DESCRIPTION.search(head)
        description = html.unescape(m.group(1)) if m else default
        if mine.get("description") and (not m or description == default) and not lost:
            description = mine["description"]
            tag = '<meta name="description" content="%s">' % html.escape(description)
            if m:
                head = head[:m.start()] + tag + head[m.end():]
            else:
                add.append(tag)

        url = address(rel)
        if lost:
            head = HEAD_CANONICAL.sub("", head)
        elif HEAD_CANONICAL.search(head):
            head = HEAD_CANONICAL.sub(lambda m: '<link rel="canonical" href="%s">' % html.escape(url), head)
        else:
            add.append('<link rel="canonical" href="%s">' % html.escape(url))
        if lost or not url.startswith(canon):
            add.append('<meta name="robots" content="noindex, follow">')

        if not lost:
            day = about.get("changed", {}).get(source) if url.startswith(canon) else None
            properties = [("og:type", "website" if rel == "index.html" else "article"), ("og:site_name", name),
                          ("og:title", title), ("og:description", description), ("og:url", url)]
            if day and rel != "index.html":
                properties.append(("article:modified_time", day))
            if card_size:
                properties += [("og:image", canon + SOCIAL_CARD.replace(os.sep, "/")), ("og:image:type", "image/png"),
                               ("og:image:width", str(card_size[0])), ("og:image:height", str(card_size[1])),
                               ("og:image:alt", "%s: %s" % (name, default))]
            add += ['<meta property="%s" content="%s">' % (k, html.escape(v)) for k, v in properties]
            add.append('<meta name="twitter:card" content="%s">' % ("summary_large_image" if card_size else "summary"))
            if rel == "index.html":
                software = {
                    "@type": "SoftwareApplication", "@id": canon + "#software", "name": name, "description": default,
                    "url": canon, "applicationCategory": "DeveloperApplication",
                    "operatingSystem": "macOS (Apple Silicon), Linux (Docker)",
                    "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
                    "license": "https://www.apache.org/licenses/LICENSE-2.0", "author": author,
                    "sameAs": [REPO, REPO + "/pkgs/container/apksim", owner + "/homebrew-apksim"],
                    "downloadUrl": REPO + "/releases/latest"}
                if os.path.exists(os.path.join(canon_dir, built_page(NOT_THIS))):
                    software["disambiguatingDescription"] = NOT_THIS_TEXT
                    software["subjectOf"] = {"@type": "WebPage", "url": canon + page_path(built_page(NOT_THIS))}
                if about.get("release"):
                    software["softwareVersion"] = about["release"]
                if card_size:
                    software["image"] = canon + SOCIAL_CARD.replace(os.sep, "/")
                # WebSite's url is the host's root, which is what a search engine names a site by (the root
                # answers with a redirect to this page)
                add.append(json_ld({"@context": "https://schema.org", "@graph": [
                    {"@type": "WebSite", "@id": SITE + "#website", "name": name,
                     "alternateName": name + " documentation", "url": SITE,
                     "description": default}, software,
                    {"@type": "SoftwareSourceCode", "@id": canon + "#source", "name": name, "codeRepository": REPO,
                     "license": "https://www.apache.org/licenses/LICENSE-2.0", "author": author,
                     "targetProduct": {"@id": canon + "#software"}}]}))
            elif source:
                article = {"@context": "https://schema.org", "@type": "TechArticle", "headline": title,
                           "description": description, "url": url, "mainEntityOfPage": url, "inLanguage": "en",
                           # named in full: the home page's nodes are not read from another page by their @id
                           "isPartOf": {"@type": "WebSite", "@id": SITE + "#website", "name": name, "url": SITE},
                           "about": {"@type": "SoftwareApplication", "@id": canon + "#software", "name": name,
                                     "url": canon},
                           "author": author}
                if day:
                    article["dateModified"] = day
                if card_size:
                    article["image"] = canon + SOCIAL_CARD.replace(os.sep, "/")
                add.append(json_ld(article))
            if rel != "index.html" and source in trails:
                # a section has no page of its own: its entry goes where the theme's tab for it goes
                crumbs = [(nav_titles["index.md"], "index.html")] if "index.md" in nav_titles else []
                crumbs += [(t, built_page(first)) for t, first in trails[source] if first]
                # a section whose first page is this one would be the page's own address twice
                crumbs = [c for c in crumbs if c[1] != rel and os.path.exists(os.path.join(folder, c[1]))]
                crumbs.append((nav_titles[source], rel))
                add.append(json_ld({"@context": "https://schema.org", "@type": "BreadcrumbList", "itemListElement": [
                    {"@type": "ListItem", "position": k + 1, "name": t, "item": address(to)}
                    for k, (t, to) in enumerate(crumbs)]}))

        # beside site.css, by the same path the page names that with: site.css's own address for the font
        m = SITE_CSS.search(head)
        if m and os.path.exists(os.path.join(folder, FONT_PRELOAD)):
            add.append('<link rel="preload" href="%s%s" as="font" type="font/woff2" crossorigin>'
                       % (m.group(1), FONT_PRELOAD))

        block = HEAD_OPEN + "\n" + "".join("    %s\n" % line for line in add) + "    " + HEAD_CLOSE + "\n"
        write_if_changed(path, text[:start] + head + block + stamp(text[end:], folder, rel, hashes))

    # The theme's script reads the copy's sitemap.xml: it follows a link without a page load only when the list
    # has it, and the version picker stays on the same page when the other version's list has it. It rebases the
    # addresses onto the copy it runs in (the shortest one is taken for the copy's root), so every page of the copy
    # is listed, under the address of the copy search engines are sent to: no list names a release's address.
    listed = sorted(canon + page_path(rel) for rel in pages if os.path.basename(rel) != "404.html")
    write_if_changed(os.path.join(folder, "sitemap.xml"), sitemap(listed))
    if os.path.exists(os.path.join(folder, "sitemap.xml.gz")):
        os.remove(os.path.join(folder, "sitemap.xml.gz"))


PAGE_404 = [("index.md", "Documentation home"), ("quickstart.md", "Quick start"),
            ("installation.md", "Installation"), ("instrumented-tests.md", "Instrumented tests"),
            ("linux-and-docker.md", "Linux and Docker"), ("limitations.md", "Limitations"),
            ("changelog.md", "Changelog")]


def llms_txt(latest, about, config):
    """llms.txt (llmstxt.org): what the project is and a list of /latest/'s pages with their descriptions, in the
    nav's order under its sections, for a language model or an agent's fetch tool that asks the site what it holds.
    Made from the built pages, so it lists what is there and says of each what its own <head> says."""
    name = about["site_name"]
    trails, nav_titles = nav_trails(config)
    order = {source: k for k, source in enumerate(nav_titles)}
    sections, home = {}, SITE + "latest/"
    for rel in page_files(latest):
        source = page_source(rel)
        if not source or rel == "index.html":
            continue
        with open(os.path.join(latest, rel), encoding="utf-8") as f:
            head = f.read()
        head = head[:head.find("</head>")]
        m = HEAD_TITLE.search(head)
        title = html.unescape(" ".join(m.group(1).split())) if m else nav_titles.get(source, source)
        if title.endswith(" - " + name):
            title = title[:-len(" - " + name)]
        m = HEAD_DESCRIPTION.search(head)
        line = "- [%s](%s)" % (title.replace("[", "(").replace("]", ")"), home + page_path(rel))
        if m and html.unescape(m.group(1)) != about["site_description"]:
            line += ": " + html.unescape(m.group(1))
        section = trails[source][0][0] if trails.get(source) else "More"
        sections.setdefault(section, []).append((order.get(source, len(order)), line))
    out = ["# " + name, "", "> " + about["site_description"], ""]
    intro = ("%s is open source (Apache License 2.0). Source and releases: %s. Documentation: %s (the current "
             "release's; every page below is under it)." % (name, REPO, home))
    if os.path.exists(os.path.join(latest, built_page(NOT_THIS))):
        intro += " " + NOT_THIS_TEXT + " " + home + page_path(built_page(NOT_THIS)) + " tells them apart."
    out += [intro, ""]
    for section in sorted(sections, key=lambda s: (s == "More", min(sections[s])[0])):
        out += ["## " + section, ""] + [line for _, line in sorted(sections[section])] + [""]
    return "\n".join(out)


def finish_tree(tree, copies, newest, about, configs, changed=None):
    """The search-engine pass over the published tree, and its root's sitemap.xml, robots.txt and website/root/
    files. `copies` are the tree's folders but latest, `configs` their mkdocs.yml, `changed` is last_changed's
    answer. Returns the problems found."""
    latest = os.path.join(tree, "latest")
    configs = dict(configs, latest=configs.get(newest, ""))
    for copy in copies + ["latest"]:
        # the days are /latest/'s pages': another copy's page, where it is not sent there, may be older
        finish_copy(os.path.join(tree, copy), "%s%s/" % (SITE, copy), SITE + "latest/", latest,
                    dict(about, config=configs.get(copy, ""), changed=(changed or {}) if copy == "latest" else {}))

    # 404.html is the one page whose links are absolute, so /latest/'s names the release it was copied from: it is
    # also the tree's (Firebase serves the root's for any missing path), and its links should not move a reader
    # to a numbered copy
    page404 = os.path.join(latest, "404.html")
    if os.path.exists(page404):
        with open(page404, encoding="utf-8") as f:
            text = f.read()
        if newest != "latest":
            text = text.replace('"/%s/' % newest, '"/latest/').replace('"/%s"' % newest, '"/latest"')
        # the theme's page is a heading and nothing else: a reader of a link that no longer leads anywhere is
        # given the ways on, the pages that exist among PAGE_404's
        ways = "".join('<li><a href="/latest/%s">%s</a></li>' % (page_path(built_page(page)), html.escape(label))
                       for page, label in PAGE_404 if os.path.exists(os.path.join(latest, built_page(page))))
        text = HEAD_TITLE.sub("<title>Page not found - %s</title>" % html.escape(about["site_name"]), text, count=1)
        text = re.sub(r"<h1>404 - Not found</h1>", lambda m: (
            "<h1>Page not found</h1>\n<p>Nothing is at this address. The page may have moved, or may belong to a "
            "release whose copy of the documentation is no longer kept. The search box above looks through the "
            "current documentation.</p>\n<ul>%s</ul>" % ways), text, count=1)
        write_if_changed(page404, text)
        write_if_changed(os.path.join(tree, "404.html"), text)

    pages = [p for p in page_files(latest) if os.path.basename(p) != "404.html"]
    days = {SITE + "latest/" + page_path(p): (changed or {}).get(page_source(p)) for p in pages}
    # Refreshed independently from the versioned pages.
    days[SITE + "compatibility/"] = None
    days[SITE + "roadmap/"] = None
    write_if_changed(os.path.join(tree, "sitemap.xml"), sitemap(sorted(days), days))
    # every copy may be crawled: an older copy's pages say where their current one is, which a crawler must read
    write_if_changed(os.path.join(tree, "robots.txt"), "User-agent: *\nAllow: /\n\nSitemap: %ssitemap.xml\n" % SITE)

    # website/root/: files served from the site's root as they are, such as the file a search engine asks for to
    # show who owns the site. Nothing in it may take the place of what the build makes.
    problems = []
    write_if_changed(os.path.join(tree, "llms.txt"), llms_txt(latest, about, configs["latest"]))
    made = set(copies) | {"latest", "index.html", "404.html", "versions.json", "sitemap.xml", "robots.txt",
                          "llms.txt", "compatibility"}
    extras = os.path.join(ROOT, "website", "root")
    for entry in sorted(os.listdir(extras)) if os.path.isdir(extras) else []:
        if entry.startswith("."):
            continue
        if entry in made:
            problems.append("website/root/%s: the build makes a %s of its own" % (entry, entry))
        elif os.path.isdir(os.path.join(extras, entry)):
            shutil.copytree(os.path.join(extras, entry), os.path.join(tree, entry), dirs_exist_ok=True)
        else:
            shutil.copy(os.path.join(extras, entry), os.path.join(tree, entry))
    return problems + check_tree(tree, newest)


def check_tree(tree, newest):
    """What must hold for search engines to keep one address per page, as a list of problems."""
    problems = []
    latest = os.path.join(tree, "latest")
    pages = page_files(latest)
    for rel in pages:
        with open(os.path.join(latest, rel), encoding="utf-8") as f:
            text = f.read()
        head = text[:text.find("</head>")]
        found = [html.unescape(m) for m in re.findall(r'href="([^"]*)"', " ".join(ANY_CANONICAL.findall(head)))]
        if os.path.basename(rel) == "404.html":
            if found or 'name="robots" content="noindex' not in head:
                problems.append("latest/%s: a canonical address, or no noindex" % rel)
        elif found != [SITE + "latest/" + page_path(rel)]:
            problems.append("latest/%s: canonical is %s, not its own /latest/ address alone"
                            % (rel, found or "missing"))
        # as an address, not as text: a description may say /dev/kvm when the newest copy is dev's
        if newest != "latest" and (SITE + newest + "/" in head or '"/%s/' % newest in head):
            problems.append("latest/%s: its <head> names /%s/" % (rel, newest))
        # website/firebase.json lets a browser keep site.css for a year: only a page that names it by its hash
        # gets the next one
        if any("?v=" not in m.group(0) for m in SITE_CSS.finditer(head)):
            problems.append("latest/%s: names site.css without its hash" % rel)
    try:
        with open(os.path.join(latest, "site-assets", "site.css"), encoding="utf-8") as f:
            css = f.read()
        # the font each page asks for must be one site.css uses, or every reader fetches a file for nothing
        if not os.path.isfile(os.path.join(latest, FONT_PRELOAD)) \
                or "url(%s)" % FONT_PRELOAD[len("site-assets/"):] not in css:
            problems.append("FONT_PRELOAD (%s) is not a font that site-assets/site.css names" % FONT_PRELOAD)
    except OSError:
        pass                # a tree from before the site had a stylesheet of its own
    try:
        with open(os.path.join(tree, "sitemap.xml"), encoding="utf-8") as f:
            text = f.read()
        listed = re.findall(r"<loc>([^<]*)</loc>", text)
        if any(not re.fullmatch(r"\d{4}-\d\d-\d\d", d) for d in re.findall(r"<lastmod>([^<]*)</lastmod>", text)):
            problems.append("sitemap.xml has a <lastmod> that is not a day")
    except OSError:
        listed = None
    if not os.path.isfile(os.path.join(tree, "llms.txt")):
        problems.append("llms.txt is missing")
    try:
        with open(os.path.join(tree, "404.html"), encoding="utf-8") as f:
            if "<h1>Page not found</h1>" not in f.read():
                # the theme's heading changed: finish_tree's pattern for it needs the new one
                problems.append("404.html still has the theme's text, not the links finish_tree gives it")
    except OSError:
        pass                # a tree with no /latest/404.html has none
    wanted = [SITE + "latest/" + page_path(p) for p in pages if os.path.basename(p) != "404.html"]
    wanted.extend([SITE + "compatibility/", SITE + "roadmap/"])
    if listed is None:
        problems.append("sitemap.xml is missing")
    elif sorted(listed) != sorted(wanted):
        problems.append("sitemap.xml lists %d addresses, expected %d including the dashboard and roadmap" % (len(listed), len(wanted)))
    for copy in sorted(os.listdir(tree)):
        own = os.path.join(tree, copy, "sitemap.xml")
        if os.path.isfile(own):
            with open(own, encoding="utf-8") as f:
                if any(not u.startswith(SITE + "latest/") for u in re.findall(r"<loc>([^<]*)</loc>", f.read())):
                    problems.append("%s/sitemap.xml lists an address outside /latest/" % copy)
    try:
        with open(os.path.join(tree, "robots.txt"), encoding="utf-8") as f:
            if "Sitemap: %ssitemap.xml" % SITE not in f.read():
                problems.append("robots.txt does not name %ssitemap.xml" % SITE)
    except OSError:
        problems.append("robots.txt is missing")
    return problems


def page_about(described, config, release):
    """What finish_copy needs to know that is the same for every copy."""
    return {"site_name": site_setting(config, "site_name"),
            "site_description": site_setting(config, "site_description"), "pages": described, "release": release}


def check_roadmap(tree):
    """Check the shared topic URLs and their destinations after the dashboard has been built."""
    problems = []
    try:
        with open(os.path.join(tree, "roadmap", "index.html"), encoding="utf-8") as f:
            roadmap = f.read()
        if '<link rel="canonical" href="%sroadmap/">' % SITE not in roadmap:
            problems.append("roadmap/index.html needs its own canonical for copied links")
        # Each disclosure is a share target. A duplicate id would open the wrong topic.
        topics = re.findall(r'<details\b[^>]*>', roadmap)
        ids = re.findall(r'\bid="([^"]*)"', roadmap)
        for topic in topics:
            match = re.search(r'\bid="([a-z0-9-]+)"', topic)
            if not match or ids.count(match.group(1)) != 1:
                problems.append("roadmap/index.html needs a unique topic id on %s" % topic)
    except OSError:
        return ["roadmap/index.html is missing"]

    for link in set(re.findall(r'(?:href|src)="([^"]+)"', roadmap)):
        url = urllib.parse.urljoin(SITE + "roadmap/", link)
        if not url.startswith(SITE):
            continue
        target = urllib.parse.urlsplit(url)
        path = os.path.join(tree, target.path.lstrip("/"))
        if os.path.isdir(path):
            path = os.path.join(path, "index.html")
        if not os.path.isfile(path):
            problems.append("roadmap/index.html: missing target " + link)
        elif target.fragment:
            with open(path, encoding="utf-8") as f:
                if 'id="%s"' % target.fragment not in f.read():
                    problems.append("roadmap/index.html: missing anchor " + link)
    return problems


def build_tree(args, work, tool, publishing):
    """Every published copy of the site under one folder, as Firebase serves it."""
    tree = os.path.join(work, "tree")
    shutil.rmtree(tree, ignore_errors=True)
    os.makedirs(tree)
    # the builds get no deploy credentials: a tag's script and the site generator need none
    env = {k: v for k, v in os.environ.items()
           if k not in ("GOOGLE_APPLICATION_CREDENTIALS", "FIREBASE_SERVICE_ACCOUNT", "FIREBASE_TOKEN")}
    env["PATH"] = os.path.dirname(os.path.abspath(tool)) + os.pathsep + env.get("PATH", "")
    rels = releases()
    if rels is None and publishing:
        print("docs-site: not publishing without GitHub's release list: it says which tags are released, and the "
              "changelog is made from it", file=sys.stderr)
        return 1
    if rels is not None:
        env["APKSIM_RELEASES_JSON"] = os.path.join(work, "releases.json")
        with open(env["APKSIM_RELEASES_JSON"], "w", encoding="utf-8") as f:
            json.dump(rels, f)

    built, failed, configs = [], [], {}
    tags = snapshot_tags(rels)
    tag_env = dict(env, APKSIM_UI_OVERLAY="1")
    for tag in tags:
        version = tag[1:]
        src = os.path.join(work, "tags", version)
        ok = export(tag, src) and subprocess.call(
            [sys.executable, os.path.join(src, "scripts", "docs-site.py"), "--version", version,
             "--out", os.path.join(tree, version)], env=tag_env) == 0
        (built if ok else failed).append(version)
        if ok:
            with open(os.path.join(src, "website", "mkdocs.yml"), encoding="utf-8") as f:
                configs[version] = f.read()               # its nav, for finish_tree
        shutil.rmtree(src, ignore_errors=True)
    status = subprocess.call([sys.executable, os.path.abspath(__file__), "--version", "dev",
                              "--out", os.path.join(tree, "dev")] + (["--strict"] if args.strict else []), env=env)
    if status != 0:
        return status

    for v in failed:
        # GitHub Actions shows this on the run
        print("::warning::docs-site: release %s's copy of the site did not build and is left out" % v)
    if tags and tags[0][1:] in failed and (publishing or args.strict):
        # an older copy that stops building must not block every deploy, but the newest is what /latest/ shows
        print("docs-site: the newest release's copy (%s) did not build: /latest/ would fall back to an older one"
              % tags[0][1:], file=sys.stderr)
        return 1
    newest = built[0] if built else "dev"
    shutil.copytree(os.path.join(tree, newest), os.path.join(tree, "latest"))
    versions = [{"version": v, "title": v, "aliases": ["latest"] if v == newest else []} for v in built]
    versions.append({"version": "dev", "title": "dev (main)", "aliases": ["latest"] if newest == "dev" else []})
    with open(os.path.join(tree, "versions.json"), "w", encoding="utf-8") as f:
        json.dump(versions, f, indent=1)
    # Firebase answers / with a redirect to /latest/ (website/firebase.json) before it looks for this file, which
    # is for a host with no redirects and for a preview of the tree
    with open(os.path.join(tree, "index.html"), "w", encoding="utf-8") as f:
        f.write('<!doctype html>\n<meta charset="utf-8">\n<title>apksim</title>\n'
                '<link rel="canonical" href="%slatest/">\n<meta http-equiv="refresh" content="0; url=latest/">\n'
                '<p><a href="latest/">apksim documentation</a></p>\n' % SITE)
    with open(os.path.join(ROOT, "website", "mkdocs.yml"), encoding="utf-8") as f:
        configs["dev"] = f.read()
    site = Site()
    site.load()
    release = built[0] if built else rels[0]["tag_name"].lstrip("v") if rels else None
    problems = finish_tree(tree, built + ["dev"], newest,
                           page_about(site.describe(descriptions([])), configs["dev"], release), configs,
                           last_changed(newest, rels))
    # Build this once, outside the releases. CI refreshes before the separate deploy step.
    dashboard = [sys.executable, os.path.join(ROOT, "apksim", "scripts", "compatibility.py"),
                 "--out", os.path.join(tree, "compatibility")]
    if subprocess.call(dashboard + (["--refresh"] if args.deploy else []), env=env):
        return 1
    problems.extend(check_roadmap(tree))
    for p in problems:
        print("docs-site: " + p, file=sys.stderr)
    if problems and (publishing or args.strict):
        return 1
    print("docs-site: tree in %s: %s; latest is %s" % (os.path.relpath(tree, ROOT), ", ".join(built + ["dev"]), newest))
    return 0


def deploy(work, public):
    """Publishes to the project's two Hosting sites (website/firebase.json): the docs site, which SITE's domain is
    connected to, gets `public`; the project's default site, where the docs were first published
    (apksim.web.app), gets website/old-host and the 301s that send each of its old addresses to SITE."""
    firebase = shutil.which("firebase")
    if not firebase:
        sys.exit("docs-site: the firebase CLI is not installed: npm install -g firebase-tools")
    with open(os.path.join(ROOT, "website", "firebase.json"), encoding="utf-8") as f:
        config = json.load(f)
    docs, old = config["hosting"]
    docs["public"] = public
    only = "hosting"
    if public != "tree":
        docs.pop("redirects", None)          # / goes to /latest/, which only the tree has
        only = "hosting:" + docs["site"]     # one copy is not the site: the old addresses keep their redirects
    old_public = os.path.join(work, old["public"])
    shutil.rmtree(old_public, ignore_errors=True)
    shutil.copytree(os.path.join(ROOT, "website", "old-host"), old_public)
    with open(os.path.join(work, "firebase.json"), "w", encoding="utf-8") as f:
        json.dump(config, f, indent=2)
    status = subprocess.call([firebase, "deploy", "--only", only, "--project", FIREBASE_PROJECT], cwd=work)
    if status == 0 and public == "tree":
        announce(os.path.join(work, public))
    return status


def announce(tree):
    """Tells the search engines that take IndexNow (Bing and others; not Google, which reads the sitemap) that the
    sitemap's pages changed. The key is public: website/root/KEY.txt, a file whose content is its own name, which
    the site serves at its root as proof that the sender publishes the site. Only a release's deploy and one made
    by hand announce: a deploy for a push to main publishes the same /latest/ pages again, and the protocol asks
    for changed addresses only. Nothing here may fail a deploy that is already done: whatever goes wrong is
    reported, and the engines find the pages by the sitemap anyway."""
    if os.environ.get("GITHUB_EVENT_NAME", "release") != "release":
        return
    try:
        root = os.path.join(ROOT, "website", "root")
        key = None
        for name in sorted(os.listdir(root)):
            if re.fullmatch(r"[0-9a-f]{32}\.txt", name):
                with open(os.path.join(root, name), encoding="utf-8") as f:
                    if f.read().strip() == name[:-4]:
                        key = name[:-4]
        if not key:
            return
        with open(os.path.join(tree, "sitemap.xml"), encoding="utf-8") as f:
            urls = re.findall(r"<loc>([^<]+)</loc>", f.read())
        body = json.dumps({"host": SITE.split("/")[2], "key": key, "keyLocation": SITE + key + ".txt",
                           "urlList": urls})
        req = urllib.request.Request("https://api.indexnow.org/indexnow", data=body.encode("utf-8"),
                                     headers={"Content-Type": "application/json; charset=utf-8"})
        with urllib.request.urlopen(req, timeout=30) as r:
            print("docs-site: IndexNow took %d addresses (HTTP %d)" % (len(urls), r.status))
    except Exception as e:
        print("docs-site: IndexNow did not take the sitemap's addresses: %s" % e, file=sys.stderr)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--serve", action="store_true")
    ap.add_argument("--strict", action="store_true")
    ap.add_argument("--no-build", action="store_true")
    ap.add_argument("--version", help='build the copy served under /VERSION/: a release number, or "dev"')
    ap.add_argument("--all-versions", action="store_true",
                    help="build every published copy into work/site/tree (see this file's header)")
    ap.add_argument("--deploy", action="store_true",
                    help="after a build with no problems, publish to Firebase Hosting (needs the firebase CLI, "
                         "signed in or with GOOGLE_APPLICATION_CREDENTIALS set)")
    ap.add_argument("--deploy-only", action="store_true",
                    help="publish work/site/tree as --all-versions left it, building nothing (CI: the build runs "
                         "without the deploy's credentials)")
    ap.add_argument("--out", help="the built site's folder (default work/site/out)")
    args = ap.parse_args()

    work = os.path.join(ROOT, "work", "site")
    if args.deploy_only:
        if not os.path.exists(os.path.join(work, "tree", "versions.json")):
            sys.exit("docs-site: no built tree to publish: run --all-versions first")
        return deploy(work, "tree")
    if args.all_versions:
        if args.serve or args.version or args.out or args.no_build:
            sys.exit("docs-site: --all-versions goes with --strict and --deploy only")
        status = build_tree(args, work, find_zensical(), args.deploy)
        return deploy(work, "tree") if status == 0 and args.deploy else status

    src = os.path.join(work, "docs")
    shutil.rmtree(src, ignore_errors=True)
    os.makedirs(src)

    site = Site()
    site.load()
    rels = releases()
    release = args.version if args.version and RELEASE_TAG.match("v" + args.version) else None
    site.pages["changelog.md"] = changelog(rels, upto=release)
    site.origin["changelog.md"] = "generated"
    site.anchors["changelog.md"] = {h[3] for h in headings(site.pages["changelog.md"])}
    site.repeated["changelog.md"] = set()
    # @VERSION@ in a page written for the site is the release it describes: this copy's, else the newest one.
    # A line that has it goes when no release is known.
    shown = release or (rels[0]["tag_name"].lstrip("v") if rels else None)
    for page, folder in site.origin.items():
        if folder.startswith("website"):
            site.pages[page] = [l.replace("@VERSION@", shown or "") for l in site.pages[page]
                                if shown or "@VERSION@" not in l]

    table = descriptions(site.problems)
    for page in sorted(set(table) - set(site.pages)):
        site.problems.append("website/descriptions.tsv: a row for %s, which is no page of the site" % page)
    described = site.describe(table)
    for page in sorted(site.pages):
        lines = site.convert(page)
        site.check(page, lines)
        with open(os.path.join(src, page), "w", encoding="utf-8") as f:
            f.write("\n".join(site.assembled(page, lines, described)))
    for name in os.listdir(os.path.join(ROOT, "docs")):
        if name.endswith((".svg", ".png", ".jpg")):
            shutil.copy(os.path.join(ROOT, "docs", name), src)
    shutil.copytree(os.path.join(ROOT, "website", "assets"), os.path.join(src, "site-assets"))
    with open(os.path.join(ROOT, "website", "mkdocs.yml"), encoding="utf-8") as f:
        config = f.read()
    listed = nav_pages(config)
    if args.version:
        # served under /VERSION/, where the theme's version picker reads ../versions.json (mike's layout)
        if "site_url: " + SITE + "\n" not in config or "\nextra:\n" not in config:
            sys.exit("docs-site: website/mkdocs.yml has no 'site_url: %s' or no 'extra:' to set a version in" % SITE)
        config = config.replace("site_url: " + SITE + "\n", "site_url: %s%s/\n" % (SITE, args.version))
        config = config.replace("\nextra:\n", "\nextra:\n  version:\n    provider: mike\n", 1)
    with open(os.path.join(work, "mkdocs.yml"), "w", encoding="utf-8") as f:
        f.write(config)

    for page in sorted(set(site.pages) - listed):
        site.problems.append("%s: not in website/mkdocs.yml's nav" % page)
    for page in sorted(listed - set(site.pages)):
        site.problems.append("website/mkdocs.yml: nav names %s, which no source gives" % page)
    for page in sorted(listed & set(site.pages)):
        # a search result shows about 160 characters of it; a shorter one than 50 says too little to be chosen
        text = described[page]["description"]
        if not text:
            site.problems.append("%s: no description (front matter in its source, or a row in "
                                 "website/descriptions.tsv for a docs/ page)" % page)
        elif not 50 <= len(text) <= 160:
            site.problems.append("%s: its description has %d characters, not 50 to 160" % (page, len(text)))
    # two pages with one description, or one title, are one search result twice
    for what in ("description", "title"):
        seen = {}
        for page in sorted(listed & set(site.pages)):
            text = described[page].get(what)
            if text and text in seen:
                site.problems.append("%s: its %s is also %s's" % (page, what, seen[text]))
            elif text:
                seen[text] = page

    for p in site.problems:
        print("docs-site: " + p, file=sys.stderr)
    print("docs-site: %s%d pages in %s, %d problems" % (args.version + ": " if args.version else "", len(site.pages),
                                                       os.path.relpath(src, ROOT), len(site.problems)))
    if (args.strict or args.deploy) and site.problems:
        return 1
    if args.no_build:
        return 0

    tool = find_zensical()
    if args.serve:
        return subprocess.call([tool, "serve"], cwd=work)
    status = subprocess.call([tool, "build", "--clean"], cwd=work)
    if status == 0 and not args.version:
        # a copy of the tree gets this from finish_tree, which knows what /latest/ has
        out = os.path.join(work, "out")
        finish_copy(out, SITE, SITE, out, dict(page_about(described, config, shown), config=config))
    if status == 0 and args.out:
        shutil.rmtree(args.out, ignore_errors=True)
        shutil.copytree(os.path.join(work, "out"), args.out)
    if status == 0 and args.deploy:
        status = deploy(work, "out")
    return status


if __name__ == "__main__":
    sys.exit(main())
