#!/usr/bin/env python3
"""Compares the protocols that the types of our Swift libraries conform to with those that Apple's documentation lists for them.

  tests/conformances.py [MODULE...] [--fetch] [--all] [--list]

A conformance that only Apple's type has is a missing symbol: an app that uses it ends at start or at its first use. One that only ours has
lets code compile here that Xcode refuses. MODULE: `Charts`, `SwiftUI`; default: every Swift module that is built (swift/build.py first).
Ours come from the compiler (swift-symbolgraph-extract reads the built module): with types inside others, conditions, and protocols that
follow from others. Theirs are the "Conforms To" and "Inherits From" of the public pages at developer.apple.com, which are kept in
$APKSIM_APPLE_DOCS (default: ~/.cache/apksim/apple-docs), never in this repository; --fetch asks for those that are not there yet, and
without it a type whose page is not there is only counted.

It compares too which structures and enumerations are `@frozen` (`@frozen` with a sign, as a conformance): an app from Xcode passes a frozen
value itself and another by its address, so a type that is one there and the other here crashes, which no app built here shows.

It fails for a difference that conformances.txt beside it does not have, and for a line there that is no difference any more. A line:
    Charts.ChartBinRange +Sendable    the reason
`+`: only ours has it; `-`: only Apple's; `?`: both, under other conditions. `*` stands for any part of either.
--all: shows the known ones too. --list: prints the differences as lines for that file, without reasons.

A page that gives no condition says nothing about it. Not compared: Copyable, Escapable, BitwiseCopyable and SendableMetatype, which have
no witness tables that apps import; and what comes with an Objective-C class or enumeration. Sendable has no symbol either, but decides
what compiles in Swift 6."""
import argparse
import collections
import concurrent.futures
import fnmatch
import json
import os
import pathlib
import re
import subprocess
import sys
import tempfile
import threading
import time

HERE = pathlib.Path(__file__).resolve().parent.parent
sys.path.insert(0, str(HERE))
import build  # noqa: E402

KNOWN = pathlib.Path(__file__).with_suffix(".txt")
CACHE = pathlib.Path(os.environ.get("APKSIM_APPLE_DOCS") or pathlib.Path.home() / ".cache/apksim/apple-docs")
SITE = "https://developer.apple.com/tutorials/data/"
IGNORED = {"Copyable", "Escapable", "BitwiseCopyable", "SendableMetatype"}
# Modules whose documentation stands under another name, and those of ours that are not a framework of Apple's.
PAGES = {"_Concurrency": "Swift", "_StringProcessing": "Swift", "CoreFoundation": "CoreFoundation", "os": "os", "SwiftUICore": "SwiftUI",
         "Darwin": "Kernel", "FoundationEssentials": "Foundation"}
NOT_THEIRS = {"CollectionsInternal", "_RegexParser", "SwiftOnoneSupport", "_Builtin_float", "Darwin", "Synchronization", "Swift", "_Concurrency",
              "_StringProcessing", "Distributed", "RegexBuilder"}  # the rest: compiled from the Swift project's sources as they are
MODULES = {"Swift", "_Concurrency", "ObjectiveC", "SwiftUICore"}  # and all that are built
KINDS = {"struct", "enum", "class", "protocol", "actor"}


# ---------------------------------------------------------------- theirs
class Site:
    """Pages of the documentation, from the cache or, with `fetch`, from the site: at most four at a time, all waiting after an error."""

    def __init__(self, fetch):
        self.fetch, self.gate, self.asked = fetch, threading.Lock(), 0

    def get(self, path):
        """The page, or None if there is none (or it was never asked for: `known` tells)."""
        file = CACHE / f"{path}.json"
        if not file.exists():
            if not self.fetch:
                return None
            self.load(path, file)
        text = file.read_text()
        return json.loads(text) if text else None

    def known(self, path):
        return (CACHE / f"{path}.json").exists()

    def load(self, path, file):
        for wait in (5, 20, 60, 180, None):
            with self.gate:  # is held while somebody waits
                self.asked += 1
            r = subprocess.run(["curl", "-sS", "-m", "120", "-w", "\n%{http_code}", SITE + path + ("" if path.startswith("index/") else ".json")],
                               capture_output=True, text=True)
            body, _, status = r.stdout.rpartition("\n")
            if r.returncode == 0 and status in ("200", "404"):
                if status == "200":
                    json.loads(body)
                file.parent.mkdir(parents=True, exist_ok=True)
                part = file.with_suffix(f".{threading.get_ident()}")
                part.write_text(body if status == "200" else "")
                part.replace(file)
                return
            if wait is None:
                sys.exit(f"tests/conformances.py: {path}: {r.stderr.strip() or status}")
            with self.gate:
                time.sleep(wait)

    def index(self, module):
        """{`Color.Resolved`: (path of its page, kind)} of a framework, from its table of contents."""
        file = f"index_{module.lower()}"
        if self.fetch and not self.known(file):
            self.load(f"index/{module.lower()}", CACHE / f"{file}.json")
        out, found = {}, self.get(file) or {}

        def walk(nodes):
            for n in nodes:
                if n.get("type") in KINDS and n.get("path", "").startswith("/documentation/"):
                    out.setdefault(n["title"], (n["path"][1:].lower(), n["type"]))
                walk(n.get("children", []))
        walk(found.get("interfaceLanguages", {}).get("swift", []))
        return out


def condition(pieces):
    """`ID conforms to Copyable and Hashable, and Value is Int` as ("ID", ":", "Hashable"), ("Value", "==", "Int")."""
    text = "".join(p.get("code") or p.get("text") or "" for p in pieces or []).strip().rstrip(".")
    verb, out = r"((?:each )?[\w.]+) (conforms to|is|inherits from|inherits) ", set()
    for one in re.split(rf"(?:, and |, | and )(?={verb})", text)[::3]:  # what the look-ahead catches is in the list too
        m = re.match(verb, one)
        if not m:
            out |= {(one, "", "")} if one else set()
            continue
        subject, how = m[1], "==" if m[2] == "is" else ":"
        out |= {(subject, how, plain(n)) for n in ([one[m.end():]] if how == "==" else re.split(r", and |, | and ", one[m.end():]))}
    return frozenset(c for c in out if c[2] not in IGNORED)


def plain(name):
    """A protocol or type without its modules: `Swift.Hashable` and `Hashable` are the same here."""
    return re.sub(rf"(?<![\w.])(?:{'|'.join(MODULES)})\.(?=\w)", "", name)


def listed(page):
    """{protocol: conditions} and the class above, as a page has them; None if the type is not for iOS."""
    platforms = page["metadata"].get("platforms")
    if platforms and not any(p.get("name") in ("iOS", "Mac Catalyst") and not p.get("unavailable") for p in platforms):
        return None
    out = {}
    for section in page.get("relationshipsSections", []):
        if section.get("type") not in ("conformsTo", "inheritsFrom"):
            continue
        for i in section["identifiers"]:
            r = page["references"].get(i, {})
            name, last = r.get("title") or i.rsplit("/", 1)[-1], i.rsplit("/", 1)[-1]
            if name != last and name.isidentifier() and last.isidentifier() and last.endswith(name):
                name = last  # TipKit's protocol TipOption has a page named Option
            if section["type"] == "inheritsFrom" and page["metadata"].get("symbolKind") == "class":
                name = "class " + name
            out[plain(name)] = condition((r.get("conformance") or {}).get("constraints"))
    return out


# ---------------------------------------------------------------- ours
class Ours:
    def __init__(self):
        self.b = build.load(HERE / "swift" / "build.py")
        self.swift = self.b.Build()
        self.types = {}      # "Charts.ChartBinRange" -> {protocol: conditions}
        self.kinds = {}      # -> struct, enum, class, protocol
        self.generic = {}    # -> what its own parameters have to be, which is no condition
        self.frozen = set()  # the structures and enumerations that are
        self.above = collections.defaultdict(set)     # protocol -> those it inherits from
        self.home = {}       # plain name of a protocol -> its module

    def modules(self):
        found = {p.name.removesuffix(".swiftmodule") for d in (self.b.MODULES, self.b.OUT / "client") for p in d.glob("*.swiftmodule")}
        return sorted(found - NOT_THEIRS)

    def names(self, usrs):
        """USRs as names: the compiler's demangler knows all but those of C."""
        usrs = sorted(usrs)
        swift = [u for u in usrs if u.startswith("s:")]
        said = subprocess.run([self.swift.tools / "bin" / "swift-demangle", "-compact"], input="".join(f"$s{u[2:]}\n" for u in swift),
                              text=True, capture_output=True, check=True).stdout.splitlines()
        return dict(zip(swift, said, strict=True))

    def read(self, modules):
        """`modules` and Swift's own, for what its protocols inherit."""
        raw = []
        with tempfile.TemporaryDirectory() as out:
            for m in [*modules, "Swift"]:
                r = subprocess.run([str(c) for c in (
                    self.swift.tools / "bin" / "swift-symbolgraph-extract", "-module-name", m, "-target", self.b.TARGET, "-sdk", build.SDK.parent, "-Isystem", build.SDK,
                    "-resource-dir", self.swift.resources(), "-module-cache-path", self.b.OUT / "cache", "-I", self.b.OUT / "client", "-I", self.b.MODULES,
                    "-I", self.swift.shims, "-skip-synthesized-members", "-skip-inherited-docs", "-minimum-access-level", "public",
                    "-output-dir", out)], capture_output=True, text=True)
                if r.returncode:
                    sys.exit(f"tests/conformances.py: {m}: {r.stderr[-2000:]}")
            for file in sorted(pathlib.Path(out).glob("*.symbols.json")):
                graph = json.loads(file.read_text())
                raw.append((file.name.split(".")[0].split("@")[0], graph["symbols"], graph["relationships"]))
        usrs = {u for _, symbols, relations in raw for u in [s["identifier"]["precise"] for s in symbols if s["kind"]["identifier"].split(".")[-1] in KINDS]
                + [x for r in relations if r["kind"] in ("conformsTo", "inheritsFrom") for x in (r["source"], r["target"])]}
        name = self.names(usrs)
        for m, symbols, relations in raw:
            for s in symbols:
                kind = s["kind"]["identifier"].split(".")[-1]
                if kind in KINDS and (n := name.get(s["identifier"]["precise"])):
                    self.types.setdefault(n, {})
                    self.kinds[n] = kind
                    if any("@frozen" in f["spelling"] for f in s.get("declarationFragments", [])):
                        self.frozen.add(n)
                    self.generic[n] = self.conditions(s.get("swiftGenerics", {}).get("constraints", []))
                    if kind == "protocol":
                        self.home[n.split(".", 1)[1]] = n.split(".")[0]
        for m, symbols, relations in raw:
            for r in relations:
                if r["kind"] not in ("conformsTo", "inheritsFrom"):
                    continue
                source = name.get(r["source"]) or self.of_c(r["source"], r.get("sourceOrigin", {}))
                target = name.get(r["target"]) or r.get("targetFallback") or r["target"].rsplit(")", 1)[-1].rsplit("@", 1)[-1]
                if not source or (m == "Swift" and self.kinds.get(source) != "protocol"):
                    continue
                short = plain(target)
                if self.kinds.get(source) == "protocol":
                    self.above[source.split(".", 1)[1]].add(short)
                if r["kind"] == "inheritsFrom" and self.kinds.get(source) == "class":
                    short = "class " + short
                needs = self.conditions(r.get("swiftConstraints", [])) - self.generic.get(source, frozenset())
                had = self.types.setdefault(source, {})
                if short not in had or len(needs) < len(had[short]):
                    had[short] = needs
        self.read_libraries(modules)

    def read_libraries(self, modules):
        """The graphs say nothing of types that conform to _StringProcessing's protocols (RegexComponent), so the names in the libraries do."""
        names = set()
        for m in modules:
            for lib in (self.b.LIB / f"libswift{m}.dylib", self.b.LIB / f"lib{m}.dylib"):
                if lib.exists():
                    names |= {n.decode() for n in re.findall(rb"\$s\w+17_StringProcessing\w+Mc(?=\0)", lib.read_bytes())}
        said = subprocess.run([self.swift.tools / "bin" / "swift-demangle", "-compact"], input="\n".join(sorted(names)), text=True, capture_output=True, check=True)
        for line in said.stdout.splitlines():
            m = re.fullmatch(r"protocol conformance descriptor for (?:<.+?> )?(.+) : _StringProcessing\.(\w+) in \w+", line)
            if m and (source := re.sub(r"<[^<>]*>", "", m[1])) in self.types:
                self.types[source].setdefault(m[2], frozenset())

    @staticmethod
    def conditions(constraints):
        out = ((plain(c["lhs"]), ":" if c["kind"] in ("conformance", "superclass") else "==", plain(c["rhs"])) for c in constraints)
        return frozenset(c for c in out if c[2] not in IGNORED)

    @staticmethod
    def of_c(usr, _):
        m = re.fullmatch(r"c:(?:@S@|@E@|@SA@|@T@|\w+\.h@T@|objc\(cs\)|@M@\w+@objc\(cs\)|@M@\w+@E@|objc\(pl\))(\w+)", usr)
        return m and "C." + m[1]

    def closure(self, protocols):
        """With all that they inherit from. A condition goes down with them: `Hashable where T: Hashable` gives Equatable no better."""
        out, todo = dict(protocols), list(protocols)
        while todo:
            p = todo.pop()
            for q in self.above.get(p, ()):
                if q not in out:
                    out[q] = out[p]
                    todo.append(q)
        return out

    def above_classes(self, name):
        """What a class gets from the one above it, if that is ours too."""
        own = self.types[name]
        for p in [p for p in own if p.startswith("class ")]:
            for other in self.types:
                if other.split(".", 1)[1] == p[6:] and other != name:
                    return {**{q: c for q, c in self.above_classes(other).items() if not q.startswith("class ")}, **own}
        return own


def page_of(module):
    """The framework that has the documentation of a module: _PhotosUI_SwiftUI's is with PhotosUI."""
    m = re.fullmatch(r"_(\w+)_SwiftUI", module)
    return m[1] if m else PAGES.get(module, module)


def is_frozen(page):
    """Whether the declaration on a page says `@frozen`; None if there is none."""
    for section in page.get("primaryContentSections", []):
        if section.get("kind") == "declarations":
            return any("@frozen" in t.get("text", "") for d in section["declarations"] for t in d.get("tokens", []))
    return None


def text_of(needs):
    return " where " + ", ".join(sorted(f"{a}{':' if op == ':' else ' =='} {b}" for a, op, b in needs)) if needs else ""


def known_ones():
    out = {}
    for n, line in enumerate(KNOWN.read_text().splitlines() if KNOWN.exists() else [], 1):
        if line.strip() and not line.startswith("#"):
            kind, what, *reason = line.split(None, 2)
            if not reason or what[0] not in "+-?":
                sys.exit(f"tests/conformances.txt:{n}: a type, a sign with a protocol, and a reason")
            out[kind, what] = [reason[0], 0]
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("module", nargs="*")
    p.add_argument("--fetch", action="store_true")
    p.add_argument("--all", action="store_true")
    p.add_argument("--list", action="store_true")
    a = p.parse_args()
    ours, site = Ours(), Site(a.fetch)
    modules = a.module or ours.modules()
    if unknown := set(modules) - set(ours.modules()):
        sys.exit(f"tests/conformances.py: no module {', '.join(sorted(unknown))}")
    MODULES.update(ours.modules())
    ours.read(ours.modules())   # all of them: one says what another's types conform to
    indexes = {m: site.index(m) for m in sorted({page_of(m) for m in modules})}

    names = [n for n in sorted(ours.types) if n.split(".")[0] in modules and not any(x.startswith("_") for x in n.split(".")[1:])]

    def path(name):
        module, short = name.split(".", 1)
        return indexes[page_of(module)].get(short, (f"documentation/{page_of(module).lower()}/{short.replace('.', '/').lower()}",))[0]
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        pages = dict(zip(names, pool.map(lambda n: site.get(path(n)), names), strict=True))
    known, found = known_ones(), []
    without = [n for n in names if pages[n] is None]
    not_ios = []
    for n in names:
        if pages[n] is None:
            continue
        theirs = listed(pages[n])
        if theirs is None:
            not_ios.append(n)
            continue
        if ours.kinds.get(n) in ("struct", "enum") and (fixed := is_frozen(pages[n])) is not None and fixed != (n in ours.frozen):
            found.append((n, "-@frozen" if fixed else "+@frozen", ""))
        mine, theirs = ours.closure(ours.above_classes(n)), ours.closure(theirs)
        for q in sorted(set(mine) | set(theirs)):
            if q in IGNORED or q.startswith("_"):
                continue
            if q not in theirs:
                found.append((n, "+" + q, text_of(mine[q])))
            elif q not in mine:
                found.append((n, "-" + q, text_of(theirs[q])))
            elif (wanted := theirs[q] - ours.generic.get(n, frozenset())) and mine[q] != wanted:  # many pages do not give the conditions
                found.append((n, "?" + q, f"{text_of(mine[q]) or ' always'}; Apple:{text_of(theirs[q]) or ' always'}"))
    new = 0
    for n, what, more in found:
        reason = None
        for (kind, sign), entry in known.items():
            if fnmatch.fnmatchcase(what.replace(" ", ""), sign) and fnmatch.fnmatchcase(n, kind):
                entry[1] += 1
                reason = entry[0]
                break
        new += reason is None
        if a.list:
            print(f"{n} {what.replace(' ', '')}{more}")
        elif reason is None or a.all:
            print(f"{n}: {dict(zip('+-?', ('only ours: ', 'only Apple: ', 'conditions of ')))[what[0]]}{what[1:]}{more}" + (f"  ({reason})" if reason else ""))
    stale = [k for k, (_, used) in known.items() if not used and any(fnmatch.fnmatchcase(n, k[0]) and pages[n] is not None for n in names)]
    for kind, what in stale:
        print(f"tests/conformances.txt: {kind} {what} is no difference any more")
    signs = collections.Counter(w[0] for _, w, _ in found)
    print(f"{len(names)} types of {len(modules)} modules, {len(names) - len(without) - len(not_ios)} compared: {signs['-']} conformances only Apple has, "
          f"{signs['+']} only ours, {signs['?']} with other conditions; {new} of them new. {len(without)} types without a page"
          + (f" ({sum(not site.known(path(n)) for n in without)} never asked for)" if without else ""))
    if a.all and without:
        print("without a page:", *without)
    sys.exit(1 if new or stale else 0)


if __name__ == "__main__":
    main()
