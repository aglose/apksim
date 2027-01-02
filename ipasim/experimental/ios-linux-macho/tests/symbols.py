#!/usr/bin/env python3
"""Compares the Swift symbols that Apple's documentation lists for our types with what our Swift libraries export.

  tests/symbols.py [MODULE...] [--fetch] [--all] [--list] [--only-missing] [--all-types]

Apple's names come from `metadata.externalID` of the public pages at developer.apple.com, cached in $APKSIM_APPLE_DOCS
(default: ~/.cache/apksim/apple-docs), never in this repository. --fetch downloads pages not yet in the cache; without it,
missing pages are only counted. Ours come from swift-symbolgraph-extract on the built Swift modules and `nm` on the built
libraries in build/swift/lib/, normalizing `14CoreFoundation7CGFloatV` to `12CoreGraphics7CGFloatV` and `11SwiftUICore` to
`7SwiftUI`.

By default, every documented iOS Swift member of the types our modules define is checked (use --all-types to include types
not yet implemented). A name listed in `overlays/<module>/names.txt` is accepted as an intentional export even when not
public in the symbol graph (such as `value(of:)`).

Fails for a difference not listed in tests/symbols.txt beside it, and for a stale entry there. A line:
    Network -s:7Network...    the reason
`-`: Apple documents it for iOS, ours lacks it; `+`: ours exports a public symbol Apple's page lacks. `*` matches any part.
--all: shows known differences too. --list: prints differences as lines for symbols.txt, without reasons."""
import argparse
import collections
import concurrent.futures
import fnmatch
import json
import os
import pathlib
import re
import shutil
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
PAGES = {"_Concurrency": "Swift", "_StringProcessing": "Swift", "CoreFoundation": "CoreFoundation", "os": "os", "SwiftUICore": "SwiftUI",
         "Darwin": "Kernel", "FoundationEssentials": "Foundation"}
NOT_THEIRS = {"CollectionsInternal", "_RegexParser", "SwiftOnoneSupport", "_Builtin_float", "Darwin", "Synchronization", "Swift", "_Concurrency",
              "_StringProcessing", "Distributed", "RegexBuilder"}
TYPE_KINDS = {"struct", "enum", "class", "protocol", "actor"}
MEMBER_KINDS = {"associatedtype", "case", "func", "init", "method", "op", "property", "subscript", "typealias", "var"}
SYMBOL_KINDS = TYPE_KINDS | MEMBER_KINDS


def normalize(usr):
    """Normalizes a Swift USR or mangled symbol name so Apple's and ours compare directly."""
    if usr.startswith("_$s"):
        usr = "s:" + usr[3:]
    elif usr.startswith("$s"):
        usr = "s:" + usr[2:]
    return usr.replace("14CoreFoundation7CGFloatV", "12CoreGraphics7CGFloatV").replace("11SwiftUICore", "7SwiftUI")


def nm_variants(symbol):
    """USR forms that an exported Mach-O symbol satisfies (getter -> property, metadata -> type, thunk -> base)."""
    u = normalize(symbol)
    if not u.startswith("s:"):
        return ()
    out = [u]
    # Dispatch thunk / async resume / coroutine suffixes
    for suffix in ("Tj", "Tq", "Tu"):
        if u.endswith(suffix):
            u = u[:-len(suffix)]
            out.append(u)
    # Property accessors -> property USR
    for suffix, repl in (("vgZ", "vpZ"), ("vsZ", "vpZ"), ("vMZ", "vpZ"), ("vrZ", "vpZ"),
                         ("vg", "vp"), ("vs", "vp"), ("vM", "vp"), ("vr", "vp")):
        if u.endswith(suffix):
            out.append(u[:-len(suffix)] + repl)
            break
    # Type metadata / nominal descriptor -> type USR
    for suffix in ("Ma", "Mn", "Mp", "N"):
        if u.endswith(suffix) and len(u) > len(suffix) + 3 and u[-len(suffix) - 1] in "VCOP":
            out.append(u[:-len(suffix)])
            break
    return out


def page_of(module):
    m = re.fullmatch(r"_(\w+)_SwiftUI", module)
    return m[1] if m else PAGES.get(module, module)


def is_ios(page):
    """True if the page applies to iOS (or Mac Catalyst) and is not unavailable there."""
    platforms = page.get("metadata", {}).get("platforms")
    if not platforms:
        return True
    return any(p.get("name") in ("iOS", "Mac Catalyst") and not p.get("unavailable") for p in platforms)


# ---------------------------------------------------------------- theirs
class Site:
    """Pages of Apple's public documentation, from $APKSIM_APPLE_DOCS or fetched on demand."""

    def __init__(self, fetch):
        self.fetch, self.gate, self.asked = fetch, threading.Lock(), 0

    def get(self, path):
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
            with self.gate:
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
                sys.exit(f"tests/symbols.py: {path}: {r.stderr.strip() or status}")
            with self.gate:
                time.sleep(wait)

    def index(self, doc_module):
        """Returns (types_by_title, member_paths_by_owner_path, top_level_paths) for `doc_module`."""
        file = f"index_{doc_module.lower()}"
        if self.fetch and not self.known(file):
            self.load(f"index/{doc_module.lower()}", CACHE / f"{file}.json")
        found = self.get(file) or {}
        prefix = f"/documentation/{doc_module.lower()}/"
        types = {}              # "NWProtocolIP.Metadata" -> path ("documentation/...")
        members = collections.defaultdict(list)  # owner path -> [(title, member path, kind)]
        top = []                # [(title, path, kind)]

        def walk(nodes, owner_path=None):
            for n in nodes:
                kind, path, title = n.get("type"), n.get("path", ""), n.get("title", "")
                in_mod = path.lower().startswith(prefix)
                norm = path[1:].lower() if path.startswith("/") else path.lower()
                next_owner = owner_path
                if in_mod and kind in TYPE_KINDS:
                    types.setdefault(title, norm)
                    if owner_path:
                        members[owner_path].append((title, norm, kind))
                    else:
                        top.append((title, norm, kind))
                    next_owner = norm
                elif in_mod and kind in MEMBER_KINDS:
                    if owner_path:
                        members[owner_path].append((title, norm, kind))
                    else:
                        top.append((title, norm, kind))
                walk(n.get("children", []), next_owner)

        walk(found.get("interfaceLanguages", {}).get("swift", []))
        return types, members, top


# ---------------------------------------------------------------- ours
def find_nm(swift_tools):
    for candidate in (swift_tools / "bin" / "llvm-nm", pathlib.Path("/usr/lib/llvm-18/bin/llvm-nm"),
                      shutil.which("llvm-nm"), shutil.which("nm")):
        if candidate and pathlib.Path(candidate).exists():
            return str(candidate)
    sys.exit("tests/symbols.py: neither llvm-nm nor nm found")


class Ours:
    def __init__(self):
        self.b = build.load(HERE / "swift" / "build.py")
        self.swift = self.b.Build()
        self.nm = find_nm(self.swift.tools)
        self.graph_usrs = collections.defaultdict(dict)   # module -> {normalized_usr: display_name}
        self.type_names = collections.defaultdict(set)    # module -> {"NWProtocolIP.Metadata", ...}
        self.exported = set()                             # normalized USRs from `nm` across all libraries
        self.keep_names = set()                           # normalized USRs from overlays/*/names.txt

    def modules(self):
        found = {p.name.removesuffix(".swiftmodule") for d in (self.b.MODULES, self.b.OUT / "client") for p in d.glob("*.swiftmodule")}
        return sorted(found - NOT_THEIRS)

    def demangle(self, usrs):
        swift = sorted({u for u in usrs if u.startswith("s:")})
        if not swift:
            return {}
        said = subprocess.run([str(self.swift.tools / "bin" / "swift-demangle"), "-compact"],
                              input="".join(f"$s{u[2:]}\n" for u in swift),
                              text=True, capture_output=True, check=True).stdout.splitlines()
        return dict(zip(swift, said, strict=True))

    def read_keep_names(self):
        for f in (HERE / "overlays").glob("*/names.txt"):
            for line in f.read_text().splitlines():
                line = line.strip()
                if line and not line.startswith("#") and not line.startswith("="):
                    self.keep_names.update(nm_variants(line))

    def read_nm(self, modules):
        libs = set()
        for m in modules:
            for name in (f"libswift{m}.dylib", f"lib{m}.dylib"):
                p = self.b.LIB / name
                if p.exists():
                    libs.add(p)
        for lib in sorted(libs):
            r = subprocess.run([self.nm, "-gU", "--just-symbol-name", str(lib)], capture_output=True, text=True)
            if r.returncode != 0:
                r = subprocess.run([self.nm, "-g", "--defined-only", "--just-symbol-name", str(lib)], capture_output=True, text=True)
            if r.returncode != 0:
                sys.exit(f"tests/symbols.py: nm failed on {lib}: {r.stderr.strip()}")
            for line in r.stdout.splitlines():
                sym = line.strip().split()[-1] if line.strip() else ""
                for v in nm_variants(sym):
                    self.exported.add(v)

    def read(self, modules):
        self.read_keep_names()
        self.read_nm(modules)
        raw = []
        with tempfile.TemporaryDirectory() as out:
            for m in modules:
                r = subprocess.run([str(c) for c in (
                    self.swift.tools / "bin" / "swift-symbolgraph-extract", "-module-name", m, "-target", self.b.TARGET,
                    "-sdk", build.SDK.parent, "-Isystem", build.SDK, "-resource-dir", self.swift.resources(),
                    "-module-cache-path", self.b.OUT / "cache", "-I", self.b.OUT / "client", "-I", self.b.MODULES,
                    "-I", self.swift.shims, "-skip-synthesized-members", "-skip-inherited-docs",
                    "-minimum-access-level", "public", "-output-dir", out)], capture_output=True, text=True)
                if r.returncode:
                    sys.exit(f"tests/symbols.py: {m}: {r.stderr[-2000:]}")
            for file in sorted(pathlib.Path(out).glob("*.symbols.json")):
                mod = file.name.split(".")[0].split("@")[0]
                graph = json.loads(file.read_text())
                raw.append((mod, graph["symbols"]))
        for mod, symbols in raw:
            for s in symbols:
                usr = s["identifier"]["precise"]
                if not usr.startswith("s:"):
                    continue
                norm = normalize(usr)
                path_parts = s.get("pathComponents") or []
                if any(p.startswith("_") for p in path_parts):
                    continue
                title = ".".join(path_parts) if path_parts else s.get("names", {}).get("title", usr)
                self.graph_usrs[mod][norm] = title
                kind = s["kind"]["identifier"].split(".")[-1]
                if kind in TYPE_KINDS and path_parts:
                    self.type_names[mod].add(".".join(path_parts))

    def has(self, norm_usr):
        if norm_usr in self.exported or norm_usr in self.keep_names:
            return True
        return any(norm_usr in usrs for usrs in self.graph_usrs.values())


def known_ones():
    out = {}
    for n, line in enumerate(KNOWN.read_text().splitlines() if KNOWN.exists() else [], 1):
        if line.strip() and not line.startswith("#"):
            parts = line.split(None, 2)
            if len(parts) < 3 or parts[1][0] not in "+-":
                sys.exit(f"tests/symbols.txt:{n}: expected `MODULE +|-USR reason`")
            out[parts[0], parts[1]] = [parts[2], 0]
    return out


def self_test():
    assert normalize("_$s7Network12NWProtocolIPC8MetadataC3ecnyAEXDAC3ECNOF") == "s:7Network12NWProtocolIPC8MetadataC3ecnyAEXDAC3ECNOF"
    assert normalize("s:11SwiftUICore4ViewP5frame5widthy14CoreFoundation7CGFloatVSg_tF") == "s:7SwiftUI4ViewP5frame5widthy12CoreGraphics7CGFloatVSg_tF"
    assert "s:12AVFoundation22AVPartialAsyncPropertyCAASo10AVURLAssetCRbzlE10sidecarURLAA07AVAsyncD0Cyx10Foundation0G0VSgGvpZ" in nm_variants(
        "_$s12AVFoundation22AVPartialAsyncPropertyCAASo10AVURLAssetCRbzlE10sidecarURLAA07AVAsyncD0Cyx10Foundation0G0VSgGvgZ"
    )
    assert "s:7Network12NWProtocolIPC8MetadataC" in nm_variants("_$s7Network12NWProtocolIPC8MetadataCMn")
    assert "s:7Network12NWProtocolIPC8MetadataC3ecnyAEXDAC3ECNOF" in nm_variants("_$s7Network12NWProtocolIPC8MetadataC3ecnyAEXDAC3ECNOFTj")
    assert is_ios({"metadata": {"platforms": [{"name": "iOS", "introducedAt": "26.0"}]}})
    assert not is_ios({"metadata": {"platforms": [{"name": "macOS", "introducedAt": "15.0"}]}})
    assert not is_ios({"metadata": {"platforms": [{"name": "iOS", "unavailable": True}]}})
    assert is_ios({"metadata": {}})
    print("tests/symbols.py self-test: ok")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("module", nargs="*")
    p.add_argument("--fetch", action="store_true")
    p.add_argument("--all", action="store_true")
    p.add_argument("--list", action="store_true")
    p.add_argument("--only-missing", action="store_true")
    p.add_argument("--all-types", action="store_true")
    p.add_argument("--self-test", action="store_true")
    a = p.parse_args()
    if a.self_test:
        self_test()
        return

    ours, site = Ours(), Site(a.fetch)
    modules = a.module or ours.modules()
    if unknown := set(modules) - set(ours.modules()):
        sys.exit(f"tests/symbols.py: no module {', '.join(sorted(unknown))}")
    ours.read(ours.modules())

    known = known_ones()
    found = []  # (module, "-USR" or "+USR", display)
    total_pages, without_page, not_ios, checked = 0, [], 0, 0
    compared_modules = set()

    for m in modules:
        doc_mod = page_of(m)
        types_idx, members_idx, top_idx = site.index(doc_mod)
        wanted_paths = []
        if a.all_types:
            seen = set()
            for title, path, kind in top_idx:
                if path not in seen:
                    seen.add(path)
                    wanted_paths.append((title, path))
            for owner_path, items in members_idx.items():
                for title, path, kind in items:
                    if path not in seen:
                        seen.add(path)
                        wanted_paths.append((title, path))
        else:
            seen = set()
            for t in sorted(ours.type_names.get(m, ())):
                owner_path = types_idx.get(t)
                if not owner_path:
                    continue
                if owner_path not in seen:
                    seen.add(owner_path)
                    wanted_paths.append((t, owner_path))
                for title, path, kind in members_idx.get(owner_path, ()):
                    if path not in seen:
                        seen.add(path)
                        wanted_paths.append((f"{t}.{title}", path))

        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            pages = dict(zip((path for _, path in wanted_paths),
                             pool.map(lambda item: site.get(item[1]), wanted_paths), strict=True))

        theirs_usrs = set()
        for label, path in wanted_paths:
            total_pages += 1
            page = pages[path]
            if page is None:
                without_page.append(path)
                continue
            if not is_ios(page):
                not_ios += 1
                continue
            ext = page.get("metadata", {}).get("externalID") or ""
            if not ext.startswith("s:"):
                continue
            checked += 1
            compared_modules.add(m)
            norm = normalize(ext)
            theirs_usrs.add(norm)
            if not ours.has(norm):
                found.append((m, "-" + norm, label))

        if not a.only_missing and theirs_usrs:
            # Report public symbols in our graph for compared types that Apple does not document
            for norm, title in sorted(ours.graph_usrs.get(m, {}).items()):
                if norm not in theirs_usrs and norm not in ours.keep_names:
                    owner = title.rsplit(".", 1)[0] if "." in title else title
                    if owner in types_idx and pages.get(types_idx[owner]) is not None:
                        found.append((m, "+" + norm, title))

    demangled = ours.demangle([u[1:] for _, u, _ in found])
    new = 0
    for m, what, label in found:
        reason = None
        for (mod_pat, sym_pat), entry in known.items():
            if fnmatch.fnmatchcase(m, mod_pat) and fnmatch.fnmatchcase(what, sym_pat):
                entry[1] += 1
                reason = entry[0]
                break
        new += reason is None
        pretty = demangled.get(what[1:], label)
        if a.list:
            print(f"{m} {what}    # {pretty}")
        elif reason is None or a.all:
            tag = "only Apple: " if what[0] == "-" else "only ours: "
            print(f"{m}: {tag}{pretty} [{what[1:]}]" + (f"  ({reason})" if reason else ""))

    stale = [k for k, (_, used) in known.items() if not used and any(fnmatch.fnmatchcase(m, k[0]) for m in compared_modules)]
    for mod_pat, sym_pat in stale:
        print(f"tests/symbols.txt: {mod_pat} {sym_pat} is no difference any more")

    signs = collections.Counter(w[0] for _, w, _ in found)
    print(f"{len(modules)} modules, {checked} Swift symbols compared ({total_pages} pages, {not_ios} non-iOS): "
          f"{signs['-']} only Apple, {signs['+']} only ours; {new} new. {len(without_page)} pages without cache"
          + (f" ({sum(not site.known(p) for p in without_page)} never asked for)" if without_page else ""))
    if a.all and without_page:
        print("without a page:", *without_page[:30], ("..." if len(without_page) > 30 else ""))
    sys.exit(1 if new or stale else 0)


if __name__ == "__main__":
    main()
