"""How `build.py thirdparty` compiles the libraries of fetch.py: what their podspecs say, against our SDK.

An app of thirdparty/apps/<Name>/ is built as one of apps/ (see build.py). Two more files beside Info.plist say what it takes:
LIBRARIES   names from the table below, one a line. Those with "framework" are embedded as dynamic frameworks, as CocoaPods'
            use_frameworks! and Carthage do, the others are linked in.
SOURCES     sources, a prefix header (.pch) or folders to include, as globs below build/thirdparty/src: a library's example or tests.
            A line with ! in front takes files out again.

"uses" in the table below names libraries whose headers one needs, and "resources" what comes into the app beside its code, or into the
framework that it is.
"""
import functools
import hashlib
import pathlib
import re
import shutil

import fetch

HERE = pathlib.Path(__file__).resolve().parent
# without: globs of files that are left out. flags: more for the compiler.
# module: its name for @import. link: libraries of build/ that it needs.
LIBRARIES = {
    "AFNetworking": {"sources": ["AFNetworking/*.m", "UIKit+AFNetworking/*.m"], "headers": ["AFNetworking/*.h", "UIKit+AFNetworking/*.h"], "framework": True},
    "SDWebImage": {"sources": ["SDWebImage/Core/*.m", "SDWebImage/Private/*.m"], "headers": ["SDWebImage/Core/*.h", "WebImage/SDWebImage.h"],
                   "private": ["SDWebImage/Private"], "framework": True},
    "Masonry": {"sources": ["Masonry/*.m"], "headers": ["Masonry/*.h"]},
    "FMDB": {"sources": ["src/fmdb/*.m", "src/extra/fts3/*.m"], "headers": ["src/fmdb/*.h", "src/extra/fts3/*.h"], "folder": "fmdb"},
    "MBProgressHUD": {"sources": ["MBProgressHUD.m"], "headers": ["MBProgressHUD.h"]},
    "CocoaLumberjack": {"sources": ["Sources/CocoaLumberjack/**/*.m"], "headers": ["Sources/CocoaLumberjack/include/CocoaLumberjack/*.h",
                                                                                    "Sources/CocoaLumberjack/Supporting Files/*.h"]},
    "XCTest": {"own": "xctest", "sources": ["*.m"], "headers": ["XCTest/*.h"]},  # ours: an app with it runs the tests of its SOURCES
    "Mantle": {"sources": ["Mantle/*.m", "Mantle/extobjc/*.m"], "headers": ["Mantle/include/*.h"], "private": ["Mantle/extobjc/include"], "framework": True},
    "IQKeyboardManager": {"sources": ["IQKeyboardManager/**/*.m"], "headers": ["IQKeyboardManager/**/*.h"], "framework": True},
    "DZNEmptyDataSet": {"sources": ["Source/*.m"], "headers": ["Source/*.h"]},
    "FDFullscreenPopGesture": {"sources": ["FDFullscreenPopGesture/*.m"], "headers": ["FDFullscreenPopGesture/*.h"]},
    "FDTemplateLayoutCell": {"sources": ["Classes/*.m"], "headers": ["Classes/*.h"], "folder": "UITableView+FDTemplateLayoutCell"},
    "MJRefresh": {"sources": ["MJRefresh/**/*.m"], "headers": ["MJRefresh/**/*.h"], "resources": ["MJRefresh/MJRefresh.bundle"]},
    "SVProgressHUD": {"sources": ["SVProgressHUD/*.m"], "headers": ["SVProgressHUD/*.h"], "resources": ["SVProgressHUD/SVProgressHUD.bundle"], "framework": True},
    "SDCycleScrollView": {"sources": ["SDCycleScrollView/Lib/**/*.m"], "headers": ["SDCycleScrollView/Lib/**/*.h"], "uses": ["SDWebImage"]},
    "FSCalendar": {"sources": ["FSCalendar/*.m"], "headers": ["FSCalendar/*.h"], "framework": True},
    "HMSegmentedControl": {"sources": ["HMSegmentedControl/*.m"], "headers": ["HMSegmentedControl/*.h"]},
    "iCarousel": {"sources": ["iCarousel/*.m"], "headers": ["iCarousel/*.h"]},
    "Toast": {"sources": ["Toast/*.m"], "headers": ["Toast/*.h"]},
    "PureLayout": {"sources": ["PureLayout/PureLayout/*.m"], "headers": ["PureLayout/PureLayout/include/*.h"]},
    "SWRevealViewController": {"sources": ["SWRevealViewController/*.m"], "headers": ["SWRevealViewController/*.h"]},
    "MMDrawerController": {"sources": ["MMDrawerController/*.m"], "headers": ["MMDrawerController/*.h"]},
    "YYKit": {"sources": ["YYKit/**/*.m"], "headers": ["YYKit/**/*.h"], "no_arc": ["NSObject+YYAddForARC.m", "NSThread+YYAdd.m"]},
    "TTTAttributedLabel": {"sources": ["TTTAttributedLabel/*.m"], "headers": ["TTTAttributedLabel/*.h"]},
    "pop": {"sources": ["pop/**/*.mm", "pop/**/*.cpp"], "headers": ["pop/POP*.h"], "std": "c++11"},
    "Lottie": {"sources": ["lottie-ios/Classes/**/*.m"], "headers": ["lottie-ios/Classes/PublicHeaders/*.h"]},
    "FLEX": {"sources": ["Classes/**/*.m", "Classes/**/*.c", "Classes/**/*.mm"], "headers": ["Classes/**/*.h"], "framework": True,
             "link": ["libc++.1.dylib"]},
    "ReactiveObjC": {"sources": ["ReactiveObjC/*.m", "ReactiveObjC/*.d", "ReactiveObjC/extobjc/*.m"], "headers": ["ReactiveObjC/*.h", "ReactiveObjC/extobjc/*.h"],
                     "without": [f"ReactiveObjC/*{s}*" for s in ("AppKit", "NSControl", "NSText")], "framework": True},
    "KVOController": {"sources": ["FBKVOController/*.m"], "headers": ["FBKVOController/*.h"]},
    "JSONModel": {"sources": ["JSONModel/**/*.m"], "headers": ["JSONModel/**/*.h"], "module": "JSONModel", "framework": True},
    "MJExtension": {"sources": ["MJExtension/*.m"], "headers": ["MJExtension/*.h"], "module": "MJExtension", "framework": True},
    "GCDWebServer": {"sources": ["GCDWeb*/**/*.m"], "headers": ["GCDWeb*/**/*.h"], "flags": ["-D__GCDWEBSERVER_ENABLE_TESTING__"],
                     "without": ["GCDWebDAVServer/*"]},
    "CocoaAsyncSocket": {"sources": ["Source/GCD/*.m"], "headers": ["Source/GCD/*.h"], "module": "CocoaAsyncSocket"},
    "SSZipArchive": {"sources": ["SSZipArchive/*.m", "SSZipArchive/minizip/*.c", "SSZipArchive/minizip/compat/*.c"], "headers": ["SSZipArchive/*.h", "SSZipArchive/include/*.h"],
                     "flags": ["-DHAVE_ARC4RANDOM_BUF", "-DHAVE_ICONV", "-DHAVE_INTTYPES_H", "-DHAVE_PKCRYPT", "-DHAVE_STDINT_H", "-DHAVE_WZAES", "-DHAVE_ZLIB", "-DZLIB_COMPAT"]},
    "WebViewJavascriptBridge": {"sources": ["WebViewJavascriptBridge/*.m"], "headers": ["WebViewJavascriptBridge/*.h"]},
}


def lines(path):
    return [s for s in path.read_text().splitlines() if s.strip()] if path.exists() else []


@functools.cache
def module_cache(out, sdk):
    """A folder for the modules that clang makes of the SDK's and our XCTest's headers as they are now: several compilers at once that find
    outdated ones there damage them for each other."""
    h = hashlib.sha256()
    for path in sorted(p for folder in (sdk, HERE / "xctest") for p in folder.rglob("*") if p.suffix in (".h", ".modulemap")):
        h.update(f"{path} {path.stat().st_size} {path.stat().st_mtime_ns}\n".encode())
    folder = out / "thirdparty" / "modules" / h.hexdigest()[:16]
    for old in folder.parent.glob("*"):
        if old != folder:
            shutil.rmtree(old, ignore_errors=True)
    return folder


def flags(b):
    """As Xcode's defaults are for a new target."""
    return ["-fmodules", f"-fmodules-cache-path={module_cache(b.OUT, b.SDK)}"]


def probes(source, folder):
    """The header that Xcode's `dtrace -h` makes of a .d file with D probes: nothing traces an app here, so no probe is ever on."""
    text = source.read_text()
    provider = re.search(r"provider (\w+)", text)[1].upper()
    out = "".join(f"#define {provider}_{probe.upper()}_ENABLED() (0)\n#define {provider}_{probe.upper()}(...) ((void)0)\n"
                  for probe in re.findall(r"probe (\w+)", text))
    folder.mkdir(parents=True, exist_ok=True)
    header = folder / f"{source.stem}.h"
    if not header.exists() or header.read_text() != out:
        header.write_text(out)


class Parts:
    """What build_app adds to an app: b is the module build.py."""

    def __init__(self, b, folder):
        self.b, self.src, self.names = b, b.OUT / "thirdparty" / "src", lines(folder / "LIBRARIES")
        for name in {*(n for n in self.names if "own" not in LIBRARIES[n]), *(s.lstrip("!").split("/")[0] for s in lines(folder / "SOURCES"))}:
            fetch.fetch(self.src, name)
        self.extra = [p for s in lines(folder / "SOURCES") if s[0] != "!" for p in self.glob(self.src, s)]
        self.extra = [p for p in self.extra if p not in {q for s in lines(folder / "SOURCES") if s[0] == "!" for q in self.glob(self.src, s[1:])}]
        self.sources = [p for p in self.extra if p.suffix in (".m", ".mm", ".c")]
        self.pch = [p for p in self.extra if p.suffix == ".pch"]
        self.headers = [p for d in {p if p.is_dir() else p.parent for p in self.extra} for p in d.glob("*.h")]
        self.flags = [*flags(b), *self.sdk_modulemap_flags(), *(x for n in self.names for d in (self.public(n).parent, self.public(n)) for x in ("-I", d)), "-Wno-everything"]
        self.flags += [f"-fmodule-map-file={self.root(n) / 'module.modulemap'}" for n in self.names if "own" in LIBRARIES[n]]
        self.flags += [f"-fmodule-map-file={self.module(n)}" for n in self.names if "module" in LIBRARIES[n]]
        self.flags += [x for d in sorted({p.parent for p in self.headers}) for x in ("-I", d)]
        self.headers += [h for n in self.names for h in self.root(n).rglob("*.h")]  # compile again when these change
        self.cxx = any(p.suffix in (".mm", ".cpp") for n in self.names for g in LIBRARIES[n]["sources"] for p in self.glob(self.root(n), g))

    def root(self, name):
        own = LIBRARIES[name].get("own")
        return HERE / own if own else self.src / name

    @staticmethod
    def glob(root, pattern):
        found = sorted(root.glob(pattern))
        if not found and root.is_dir() and (root / pattern.split("/")[0]).is_dir():
            raise SystemExit(f"thirdparty: nothing matches {pattern} below {root}")
        return found

    def files(self, lib, root, kind):
        out = {p for g in lib.get("without", []) for p in self.glob(root, g)}
        return [p for g in lib[kind] for p in self.glob(root, g) if p not in out]

    def public(self, name):
        """The folder that makes #import <Library/Header.h> work, which CocoaPods makes too."""
        lib = LIBRARIES[name]
        to = self.b.OUT / "thirdparty" / "headers" / name / lib.get("folder", name)
        want = {h.name: h for h in self.files(lib, self.root(name), "headers")}
        if {p.name: p.resolve() for p in to.glob("*")} != {n: h.resolve() for n, h in want.items()}:
            shutil.rmtree(to, ignore_errors=True)
            to.mkdir(parents=True)
            for n, h in want.items():
                (to / n).symlink_to(h.resolve())  # not a copy: #import tells files apart, not contents
        return to

    def resources(self, name):
        """Files and bundles that belong beside the code."""
        return [p for g in LIBRARIES[name].get("resources", []) for p in self.glob(self.root(name), g)]

    def sdk_modulemap_flags(self):
        if "XCTest" not in self.names:
            return []
        return ["-fno-implicit-module-maps", f"-fmodule-map-file={self.sdk_modulemap()}",
                *(f"-fmodule-map-file={p}" for p in pathlib.Path("/usr/lib/llvm-18/lib/clang").glob("*/include/module.modulemap"))]

    def sdk_modulemap(self):
        """The SDK's module map without its system XCTest module, so thirdparty/xctest owns module XCTest."""
        path = self.b.OUT / "thirdparty" / "made" / "sdk.modulemap"
        path.parent.mkdir(parents=True, exist_ok=True)
        raw = (self.b.SDK / "module.modulemap").read_text()
        filtered = "\n".join(line for line in raw.splitlines() if not line.startswith("module XCTest ")) + "\n"
        text = re.sub(r'(header\s+)"([^"]+)"', lambda m: f'{m[1]}"{self.b.SDK / m[2]}"', filtered)
        if not path.exists() or path.read_text() != text:
            path.write_text(text)
        return path

    def module(self, name):
        """For @import, as CocoaPods makes one of every library."""
        path = self.b.OUT / "thirdparty" / "made" / name / "module.modulemap"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f'module {LIBRARIES[name]["module"]} {{ umbrella "{self.public(name)}" export * module * {{ export * }} }}\n')
        return path

    def links(self, name):
        """What the linker is told for a library: other libraries."""
        return [self.b.OUT / p for p in LIBRARIES[name].get("link", [])]

    def libraries(self):
        """[(name, objects, as a framework)], compiled."""
        out = []
        for name in self.names:
            lib, root, public = LIBRARIES[name], self.root(name), self.public(name)
            srcs = [p for p in self.files(lib, root, "sources") if p.suffix != ".d"]
            made = self.b.OUT / "thirdparty" / "made" / name
            for p in {*self.files(lib, root, "sources")} - {*srcs}:
                probes(p, made)
            folders = [public, *(root / p for p in lib.get("private", [])), *sorted({s.parent for s in srcs}), made]
            own = [x for d in folders for x in ("-I", d)]
            own += [x for n in lib.get("uses", []) for d in (self.public(n).parent, self.public(n)) for x in ("-I", d)]
            seen = [self.b.SDK, root, made, *(self.root(n) for n in lib.get("uses", []))]
            key = self.b.stamp([*(h for d in seen for h in d.rglob("*.h")), *self.b.cxx_headers(srcs)])
            cc = [*self.b.MACHO, "-Wno-everything", "-Werror=objc-method-access", "-Werror=implicit-function-declaration", *lib.get("flags", [])]
            pch = ["-include", "UIKit/UIKit.h"]  # what the prefix header holds that CocoaPods writes for each library

            def command(source):  # C++ without modules, as Xcode compiles it
                kind = self.b.cxx_flags(lib.get("std", "gnu++17")) if source.suffix in (".mm", ".cpp") else [*flags(self.b), *(self.sdk_modulemap_flags() if name == "XCTest" else [])]
                arc = "-fno-objc-arc" if source.name in lib.get("no_arc", []) else "-fobjc-arc"
                return [self.b.tool("clang"), *kind, *cc, arc, *(pch if source.suffix == ".m" else []), "-I", public.parent, *own]
            objs = self.b.compile_all(srcs, self.b.OUT / "thirdparty" / "obj" / name, command, key)
            out.append((name, objs, lib.get("framework", False)))
        return out
