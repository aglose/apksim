#!/usr/bin/env python3
"""Builds the Swift overlays: what `import UIKit`, `import Dispatch` and so on add to our SDK's headers for Swift.

  overlays/build.py [NAME...]      default: all of MODULES in modules.py; those that a named one needs have to be there

It is a part of swift/build.py, which does the same after the libraries that it makes: same compiler, folders and cache. For each
overlay: build/swift/lib/libswift<Name>.dylib, which the runner loads both for that name and, in an app written in Swift, for the
framework <Name>; build/swift/modules/<Name>.swiftmodule; build/swift/symbols/<Name>.txt, the names that it defines; and
build/swift/frameworks/<Name>.framework, to link an app with these names as Xcode does it for newer systems.
The sources are those that the Swift project had of Apple's overlays (overlays/fetch.py), with the changes in PATCHES, and ours in
overlays/<Name>/*.swift for what came later.
"""
import importlib.util
import pathlib
import re
import shutil
import sys

HERE = pathlib.Path(__file__).resolve().parent
TOP = HERE.parent
sys.path.insert(0, str(HERE))
import modules as config  # noqa: E402


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


def without(text, start, file):
    """The code without the declaration whose line begins like this: its attributes and comments, and its body in braces."""
    at = re.search(r"^[ \t]*" + re.escape(start), text, flags=re.M)
    if not at:
        sys.exit(f"overlays/build.py: {file} has no {start}")
    before = text[:at.start()].splitlines(keepends=True)
    while before and before[-1].strip().startswith(("@", "//")):
        before.pop()
    depth, end = 0, text.index("{", at.end())
    for end in range(end, len(text)):
        depth += {"{": 1, "}": -1}.get(text[end], 0)
        if not depth:
            break
    return "".join(before) + text[end + 1:].lstrip("\n")


class Overlays:
    def __init__(self, build):
        """`build`: swift/build.py's Build, whose core library and _Concurrency are there."""
        self.build, self.b = build, sys.modules[type(build).__module__]
        fetch = load(HERE / "fetch.py", "overlays_fetch")
        self.old = fetch.fetch(self.b.OUT / "from" / "overlays")
        self.gen, self.symbols = self.b.GEN / "overlays", self.b.OUT / "symbols"
        self.shims, self.notes = self.make_shims(), self.make_notes()

    def source(self, spec):
        """A file of modules.py: `5.4.3/...` of one of the old releases, or `6.2.4/...` of the one that everything is built from."""
        version, rest = spec.split("/", 1)
        return (self.build.src if version == self.b.fetch.VERSION else self.old / version) / rest

    def make_notes(self):
        """The notes with the Swift names of Objective-C methods, where the compiler looks for them: the last ones of each
        framework, and those that are ours. Returns what they say, as a key."""
        notes = {p.name: p for d in (self.old / "4.0", self.build.src) for p in sorted((d / "apinotes").glob("*.apinotes"))}
        folder = self.build.resources() / "apinotes"
        said = []
        for name, p in sorted(notes.items()):
            text = p.read_text()
            for old, new in config.NOTES.get(p.stem, []):
                if old not in text:
                    sys.exit(f"overlays/build.py: {name} has no `{old}` to change")
                text = text.replace(old, new)
            self.build.write(folder / name, text)
            said += [name, text]
        for p in folder.iterdir():
            if p.name not in notes:
                p.unlink()
        return self.b.digest(*said)

    def make_shims(self):
        """The headers for the overlays' own use, as modules, without those that the newer core library brings."""
        old = self.old / "5.4.3/stdlib/public/SwiftShims"
        text = "".join(f'module {m[1]} [system] {{ header "{m[2]}" }}\n' for m in
                       re.finditer(r'module (_Swift\w+OverlayShims) \{\s*header "(\w+\.h)"', (old / "module.modulemap").read_text()))
        for h in old.glob("*.h"):
            self.build.write(self.gen / "shims" / h.name, h.read_text())
        self.build.write(self.gen / "shims" / "module.modulemap", text)
        return self.gen / "shims"

    def sources(self, name):
        """The files of one overlay, generated and patched, in the order in which the Swift project lists them, then ours."""
        files, code = [], []
        for spec in config.MODULES[name].get("sources", []):
            p = self.source(spec)
            text = p.read_text()
            if p.suffix == ".gyb":
                text = self.build.gyb(p).read_text()
            for old, new in config.PATCHES.get(f"{name}/{p.name}", []):
                if old not in text:
                    sys.exit(f"overlays/build.py: {p.name} has nothing like this to change:\n{old}")
                text = text.replace(old, new)
            for start in config.WITHOUT.get(f"{name}/{p.name}", []):
                text = without(text, start, p.name)
            text = re.sub(r"^import (_Swift\w+OverlayShims)$", r"@_implementationOnly import \1", text, flags=re.M)  # as from 5.4 on
            to = self.build.write(self.gen / name / p.name.removesuffix(".gyb"), text)
            (files if to.suffix == ".swift" else code).append(to)
        ours = sorted((HERE / name).glob("*")) if (HERE / name).is_dir() else []
        files += [p if p.suffix == ".swift" else self.build.gyb(p) for p in ours if p.suffix in (".swift", ".gyb")]
        code += [p for p in ours if p.suffix in (".m", ".c", ".mm")]
        return files, code

    def flags(self, name):
        module = config.MODULES[name]
        out = ["-swift-version", "5", "-O", "-wmo", "-enable-library-evolution", "-autolink-force-load",
               "-runtime-compatibility-version", "none", "-disable-autolinking-runtime-compatibility-dynamic-replacements",
               "-disable-autolinking-runtime-compatibility-concurrency",
               "-disable-objc-attr-requires-foundation-module", "-I", self.shims, "-disable-implicit-string-processing-module-import",
               "-suppress-warnings"]
        if not module.get("concurrency"):
            out += ["-disable-implicit-concurrency-module-import"]
        if module.get("swiftui"):
            out += ["-I", self.b.OUT / "client", "-disable-cross-import-overlays"]
        return out + module.get("flags", [])

    def library(self, name):
        """One overlay, compiled, linked and with its module in place, unless nothing that it reads has changed."""
        build, b, link_name = self.build, self.b, f"swift{name}"
        if maker := config.MODULES[name].get("made by"):
            getattr(b, maker).build(build)
        else:
            self.compile(name, build, b, link_name)
        listed = b.b.nm(b.LIB / f"lib{link_name}.dylib", "--defined-only", "--extern-only")
        build.write(self.symbols / f"{name}.txt", "\n".join(sorted(listed)) + "\n")
        if between := config.MODULES[name].get("between"):
            build.write(b.MODULES / f"{between[0]}.swiftcrossimport" / f"{between[1]}.swiftoverlay", f"%YAML 1.2\n---\nversion: 1\nmodules:\n  - name: {name}\n")
        build.stub(name, listed)

    def compile(self, name, build, b, link_name):
        files, code = self.sources(name)
        folder, module = b.OUT / "obj" / link_name, b.MODULES / f"{name}.swiftmodule"
        obj, rules = folder / f"{name}.o", folder / f"{name}.d"
        cmd = [build.tools / "bin" / "swift-frontend", "-frontend", "-c", "-target", b.TARGET, "-enable-objc-interop", "-module-name", name,
               "-module-link-name", link_name, *build.where(), *build.available(), "-I", b.MODULES, "-I", build.shims, *self.flags(name),
               *(["-parse-as-library"] if len(files) == 1 else []), "-emit-module-path", module, "-o", obj, *files]
        key = b.digest(b.fetch.TAG, self.notes, *cmd)
        folder.mkdir(parents=True, exist_ok=True)
        if not build.fresh(link_name, key, obj, module):
            print(f"compiling {name}", flush=True)
            build.run(*cmd, "-track-system-dependencies", "-emit-dependencies-path", rules)
            # The dependency file also names the object. Do not let the link step reuse its old digest.
            build.done(link_name, key, rules, [module, obj])
        headers = [x for d in sorted({self.source(s).parent for s in config.MODULES[name].get("sources", [])}) for x in ("-I", d)]
        native = ["-target", b.TARGET, "-O2", "-g0", "-fblocks", "-fobjc-arc", "-isysroot", b.b.SDK.parent, "-isystem", b.b.SDK, "-w", "-I", self.shims]
        objects = [obj, *build.native(link_name, code, headers, native)]
        build.link(link_name, objects, cxx=False)


def main():
    names = sys.argv[1:] or list(config.MODULES)
    for n in names:
        if n not in config.MODULES:
            sys.exit(f"overlays/build.py: no module {n}\n{__doc__}")
    build = load(TOP / "swift" / "build.py", "swift_build").Build()
    overlays = Overlays(build)
    for n in config.MODULES:
        if n in names:
            overlays.library(n)


if __name__ == "__main__":
    main()
