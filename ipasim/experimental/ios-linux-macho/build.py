#!/usr/bin/env python3
"""Builds the Linux iOS runner: host (ELF, arm64), frameworks, libc++ and Swift's libraries (Mach-O dylibs) and test apps (.ipa).

  build.py [host] [frameworks] [cxx] [javascriptcore] [swift] [apps] [thirdparty] [APP...]
           default: all but thirdparty, 1.2 GB to download the first time; a folder's name builds only that app

host        runtime/*.c, *.S and the shared control server -> build/apksim-ios-linux. Natively on arm64 with cc; elsewhere
            with clang and APKSIM_ARM64_SYSROOT (a copy of the Dockerfile's dev stage /usr).
frameworks  frameworks/**/*.m -> build/ApksimKit.dylib and, of System/Metal, build/Metal.dylib, and build/sdk.tbd (what apps link against): every symbol of the
            dylib and of the host. An app that uses something missing fails to link, by name.
cxx         LLVM's libc++ and libc++abi, fetched by cxx/fetch.py -> build/libc++.1.dylib, for apps with C++ in them.
javascriptcore  javascriptcore/*.{c,m} over QuickJS-ng, fetched by javascriptcore/fetch.py -> build/JavaScriptCore.dylib, for apps that
            link it (LDFLAGS with `-framework JavaScriptCore`).
swift       swift/build.py: Swift's libraries and overlays -> build/swift/lib, from sources that swift/fetch.py gets.
apps        apps/<Name>/**/*.{m,mm,c} + Info.plist + Resources/ -> build/apps/<Name>.ipa. Files beside Info.plist change the build:
            NO_ARC (empty): compiled without ARC. LDFLAGS: more linker options, such as -no_fixup_chains for the form older
            Xcodes gave. Frameworks/<F>/: sources of an embedded framework, in alphabetical order, each linked with those before it.
            Swift files (*.swift) are compiled with the libraries of swift/build.py, a module for the app and one for each framework.
            SWIFTFLAGS: more options for them, -Onone for a debug build. <Name>-Bridging-Header.h: what they see of the app's C.
            LDFLAGS with `-framework UIKit`: Swift's side of UIKit is linked as Xcode does it, from the framework.
            Those of swift/fixtures/, which Xcode builds, are built here too as far as our SwiftUI goes (UI_READY), and by name.
            SIMULATOR (empty): built for the iOS simulator instead of a device, as Xcode does for a Mac with an Apple processor.
            Absent/<Framework>/: Swift code of a framework that the app is linked with and that is not there when it runs.
            Test resources: apps/<Name>/resources.py makes what Xcode compiles from storyboards, xibs and asset catalogs.
            Its build(app, nib, car) gets the .app folder and the modules tests/tools/make_nib.py and make_car.py.
thirdparty  thirdparty/apps/<Name>/, apps that use well-known open-source libraries, which thirdparty/fetch.py fetches into
            build/thirdparty/src -> build/apps/<Name>.ipa. thirdparty/libraries.py says how those are compiled.
The Mach-O half needs clang and ld64.lld 18, on any CPU.

APPS_AT_ONCE=N builds N apps at once (not those of thirdparty/, which share the objects of their libraries), as the Dockerfile does. The default is 1:
compilers that run at once damage the cache of clang modules for each other when an earlier build left it there and the SDK's headers changed since.
"""
import ast
import concurrent.futures
import hashlib
import importlib.util
import os
import pathlib
import platform
import plistlib
import re
import shutil
import subprocess
import sys
import zipfile

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
OUT = pathlib.Path(os.environ.get("APKSIM_IOS_BUILD", HERE / "build"))
LLVM = "/usr/lib/llvm-18/bin/"
SDK = HERE / "sdk" / "include"
MACHO = ["-target", "arm64-apple-ios15.0", "-O2", "-g0", "-fblocks", "-isysroot", str(SDK.parent), "-isystem", str(SDK),
         "-Wall",
         "-Werror=objc-method-access", "-Werror=implicit-function-declaration", "-Werror=incompatible-pointer-types",
         "-Werror=return-type", "-Wno-nullability-completeness", "-Wno-deprecated-declarations"]
JOBS = int(os.environ.get("JOBS", os.cpu_count() or 2))


def tool(name):
    return LLVM + name if os.path.exists(LLVM + name) else name


def run(cmd):
    r = subprocess.run([str(c) for c in cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return r.returncode, r.stdout


def stamp(paths):
    h = hashlib.sha256()
    for p in sorted(paths):
        h.update(str(p).encode() + b"\0" + p.read_bytes())
    return h.hexdigest()


def compile_all(sources, objdir, flags, key):
    """Compiles what changed (source, headers or flags) in parallel; returns the objects."""
    objdir.mkdir(parents=True, exist_ok=True)

    def one(src):
        # One object per source path: two folders may hold files of the same name.
        obj = objdir / (hashlib.sha1(str(src).encode()).hexdigest()[:8] + "-" + src.name + ".o")
        cmd = [*flags(src), "-c", src, "-o", obj]
        want = hashlib.sha256((key + repr([str(c) for c in cmd])).encode() + src.read_bytes()).hexdigest()
        mark = obj.with_suffix(".key")
        if obj.exists() and mark.exists() and mark.read_text() == want:
            return obj, 0, ""
        mark.unlink(missing_ok=True)
        rc, text = run(cmd)
        if rc == 0:
            mark.write_text(want)
        return obj, rc, text

    with concurrent.futures.ThreadPoolExecutor(JOBS) as pool:
        results = list(pool.map(one, sources))
    for _, rc, text in results:
        if text.strip():
            print(text, file=sys.stderr)
    if any(rc for _, rc, _ in results):
        sys.exit("build.py: compile errors")
    live = {str(o) for o, _, _ in results}
    for old in objdir.glob("*.o"):
        if str(old) not in live:
            old.unlink()
    return [o for o, _, _ in results]


def build_host():
    srcs = sorted((HERE / "runtime").glob("*.c")) + sorted((HERE / "runtime").glob("*.S"))
    common = ROOT / "native" / "ios" / "common"
    srcs += [common / "ios_protocol.c", HERE / "webengine" / "client.c"]
    if (common / "ios_encoder_linux.c").exists():
        srcs.append(common / "ios_encoder_linux.c")
    base = ["-O2", "-g", "-std=gnu11", "-Wall", "-Wextra", "-fPIC", "-fexceptions", "-D_GNU_SOURCE",
            "-I", HERE / "runtime", "-I", common]
    if platform.machine() in ("aarch64", "arm64"):
        cc, extra = [os.environ.get("CC", "cc")], []
        inc = pathlib.Path("/usr/include")
    else:
        root = pathlib.Path(os.environ.get("APKSIM_ARM64_SYSROOT") or HERE / "build" / "sysroot-arm64")
        if not (root / "usr" / "include").is_dir():
            sys.exit("build.py host: set APKSIM_ARM64_SYSROOT to a copy of the dev image's /usr (see Dockerfile)")
        cc = [tool("clang"), "--target=aarch64-linux-gnu", f"--sysroot={root}"]
        extra = ["-fuse-ld=lld", f"-B{root}/usr/lib/aarch64-linux-gnu"]
        inc = root / "usr" / "include"
    base += ["-I", inc / "cairo", "-I", inc / "freetype2", *(x for d in sorted(inc.glob("openjpeg-*")) for x in ("-I", d))]
    key = stamp(list((HERE / "runtime").glob("*.h")) + list(common.glob("*.h")) + list((HERE / "webengine").glob("*.h")) + [SDK / "CryptoKit/Bridge.h"])
    objs = compile_all(srcs, OUT / "host", lambda s: [*cc, *base], key)
    exe = OUT / "apksim-ios-linux"
    rc, text = run([*cc, *extra, "-rdynamic", "-o", exe, *objs, "-lcairo", "-lharfbuzz", "-lasound", "-lfreetype", "-lcurl", "-ljpeg", "-lopenjp2", "-lpng",
                    "-lpcre2-16", "-lssl", "-lcrypto", "-llz4", "-llzma", "-lbrotlienc", "-lbrotlidec", "-lz", "-lm", "-ldl", "-lpthread"])
    if text.strip():
        print(text, file=sys.stderr)
    if rc:
        sys.exit("build.py: host link failed")
    host_symbols()  # stops at a name in two tables
    print(f"built {exe}")


def host_symbols():
    """The Mach-O names the host resolves: the tables in runtime/*.c and the apx_ API."""
    names, twice = {"__tlv_bootstrap", "dyld_stub_binder"}, []
    for f in sorted((HERE / "runtime").glob("*.c")):
        text = f.read_text()
        blocks = re.findall(r"// SYMBOLS-BEGIN(.*?)// SYMBOLS-END", text, re.S)
        if len(re.findall("SYMBOLS-(?:BEGIN|END)", text)) != 2 * len(blocks):  # its names would be missing without a word
            sys.exit(f"build.py: runtime/{f.name}: a list of names must be between `// SYMBOLS-BEGIN` and `// SYMBOLS-END`")
        for block in blocks:
            found = re.findall(r'"(_[A-Za-z0-9_$]+)"', block)
            found += ["_" + n for n in re.findall(r"\b(?:X|FF)\((\w+)[,)]", block)]
            found += [f"_{n}f" for n in re.findall(r"\bFF\((\w+)\)", block)]
            for n in found:
                twice += [n] if n in names else []
                names.add(n)
    if twice:
        sys.exit("build.py: more than one entry in the host's tables for: " + " ".join(sorted(twice)))
    for header in HERE / "runtime" / "apx.h", HERE / "runtime" / "websocket.h", HERE / "runtime" / "bonjour.h", HERE / "runtime" / "keys.h", SDK / "CryptoKit" / "Bridge.h":
        names.update("_" + n for n in re.findall(r"\b(apx_\w+)\(", header.read_text()))
    names.update(["_apx_set_forward_handler", "_apx_invoke", "_apx_class_missing"])  # sdk/include/objc/objc-internal.h
    return names


def nm(path, *flags):
    rc, text = run([tool("llvm-nm"), *flags, path])
    return {line.split()[-1] for line in text.splitlines() if line.strip()}


# Frameworks that few apps use, each a library of its own that is loaded with the first image linked with it (runtime/macho.c, kit_part):
# the tables and constants of the kit are written to when it is loaded, and would be memory of every app. Nothing in the kit is linked
# with one of these. NEEDS: the parts that one is linked with itself, which are loaded with it.
NEEDS = {"ARKit": ["SceneKit", "SpriteKit"]}
PARTS = ["ARKit", "CarPlay", "CoreBluetooth", "CoreML", "CoreNFC", "EventKitUI", "GameController", "GameKit", "GameplayKit", "HealthKit", "HomeKit", "MetricKit", "ModelIO", "MultipeerConnectivity", "NaturalLanguage", "PDFKit", "SceneKit", "ScreenCaptureKit", "SpriteKit", "XCTest"]


def tbd(path, framework, names):
    quoted = ", ".join(f"'{n}'" for n in sorted(names))
    path.write_text(f"--- !tapi-tbd\ntbd-version:     4\ntargets:         [ arm64-ios, arm64-ios-simulator ]\ninstall-name:    '{framework}'\n"
                    f"exports:\n  - targets:         [ arm64-ios, arm64-ios-simulator ]\n    symbols:         [ {quoted} ]\n...\n")


def build_frameworks():
    srcs = sorted((HERE / "frameworks").rglob("*.m")) + sorted((HERE / "frameworks").rglob("*.c"))
    key = stamp([p for p in [*SDK.rglob("*.h"), *(HERE / "frameworks").rglob("*.h"), HERE / "runtime" / "apx.h", HERE / "runtime" / "keys.h", HERE / "runtime" / "media_decoder.h", HERE / "webengine" / "protocol.h"]])

    # The parts' private headers, by name alone.
    private = [x for d in sorted({h.parent for h in (HERE / "frameworks").rglob("*.h")}) for x in ("-iquote", d)]
    def flags(src):
        arc = "-fno-objc-arc" if b"APX_NO_ARC" in src.read_bytes() else "-fobjc-arc"
        return [tool("clang"), *MACHO, *([arc] if src.suffix == ".m" else []), "-I", HERE / "runtime",
                "-I", HERE / "webengine", "-I", HERE / "frameworks", *private,
                # The headers say what Apple's do, for apps and Swift. The kit's own code gives its functions nil where they take it,
                # and its initializers do not chain as those of an app's subclass have to.
                "-Wno-nonnull", "-Wno-objc-designated-initializers"]

    groups, defined, needed = {"UIKit": []}, {}, {}
    for src, obj in zip(srcs, compile_all(srcs, OUT / "frameworks", flags, key)):
        part = src.parent.name if src.parent.parent.name == "System" and src.parent.name in (*PARTS, "Metal") else "UIKit"
        groups.setdefault(part, []).append(obj)
    for part, objs in sorted(groups.items(), key=lambda g: g[0] in NEEDS):
        lib, framework = OUT / {"UIKit": "ApksimKit.dylib", "Metal": "Metal.dylib"}.get(part, f"ApksimKit-{part}.dylib"), f"/System/Library/Frameworks/{part}.framework/{part}"
        rc, text = run([tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0", "-dylib", "-fixup_chains",
                        "-undefined", "dynamic_lookup", "-install_name", framework, "-o", lib, *objs,
                        *(OUT / f"ApksimKit-{n}.tbd" for n in NEEDS.get(part, ()))])
        if rc:
            sys.exit(f"build.py: {part}: link failed\n{text}")
        defined[part], needed[part] = nm(lib, "--defined-only", "--extern-only"), nm(lib, "--undefined-only")
        if part in PARTS:
            tbd(lib.with_suffix(".tbd"), framework, defined[part])
    for old in OUT.glob("ApksimKit-*"):
        if old.stem.partition("-")[2] not in PARTS:
            old.unlink()
    host = host_symbols()
    if inside := sorted(s for part in groups if part != "UIKit" for s in needed["UIKit"] & (defined[part] - host)):
        sys.exit("build.py: the kit is linked with a framework that is loaded later: " + " ".join(inside))
    missing = sorted(s for part in groups for s in needed[part].difference(host, defined["UIKit"], *(defined[p] for p in (part, *NEEDS.get(part, ())))) if not s.startswith("_cairo_"))
    kit, defined = OUT / "ApksimKit.dylib", set().union(*defined.values())
    modules = (SDK / "module.modulemap").read_text()
    for d in sorted(SDK.iterdir()):
        if (d / f"{d.name}.h").exists() and d.name[0].isupper() and f"module {d.name} " not in modules:
            print(f"build.py: WARNING: sdk/include/module.modulemap has no module {d.name}, so `@import {d.name};` fails", file=sys.stderr)
    if missing:
        print("build.py: WARNING: neither the frameworks nor the host define: " + " ".join(missing), file=sys.stderr)
    tbd(OUT / "sdk.tbd", "/System/Library/Frameworks/UIKit.framework/UIKit", defined | host)  # those of the parts too
    print(f"built {kit} and {len(groups) - 1} parts ({len(defined)} symbols, {len(host)} from the host)")


def load(path):
    spec = importlib.util.spec_from_file_location(f"{path.parent.name}_{path.stem}", path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = module
    spec.loader.exec_module(module)
    return module


CXX = HERE / "cxx"
CXX_SRC = pathlib.Path(os.environ.get("APKSIM_LLVM_SRC", OUT / "cxx-src"))


def cxx_flags(std="c++20"):
    """For C++ and Objective-C++ against our libc++: before MACHO, as libc++'s headers wrap the SDK's."""
    return [f"-std={std}", "-nostdinc++", "-isystem", CXX / "config", "-isystem", CXX_SRC / "libcxx" / "include",
            "-isystem", CXX_SRC / "libcxxabi" / "include", "-isystem", CXX / "include", "-Drestrict=__restrict"]


def cxx_headers(sources):
    """What stands for those headers in the key of objects: ours, and the mark of fetch.py for LLVM's."""
    if not any(p.suffix in (".mm", ".cpp") for p in sources):
        return []
    return [*CXX.rglob("*.h"), *(CXX / "config").iterdir(), *CXX_SRC.glob("VERSION")]


def build_cxx():
    fetch = load(CXX / "fetch.py")  # not imported: thirdparty/ has one of that name as well
    fetch.fetch(CXX_SRC)
    lib, abi = CXX_SRC / "libcxx" / "src", CXX_SRC / "libcxxabi" / "src"
    # What CMakeLists.txt in both folders lists for Apple's platforms. operator new and delete are libc++abi's.
    skip = {"new.cpp", "tz.cpp", "tzdb_list.cpp", "int128_builtins.cpp", "cxa_noexception.cpp", "cxa_thread_atexit.cpp"}
    srcs = [p for d in (lib, lib / "filesystem", lib / "ryu", abi) for p in sorted(d.glob("*.cpp")) if p.name not in skip]
    c = [p for d in ("", "sys", "mach", "mach-o") for p in (SDK / d).glob("*.h")]  # all that the Dockerfile's cxx stage has of the SDK
    key = stamp([*CXX.rglob("*.h"), *(CXX / "config").iterdir(), *c]) + fetch.SHA256

    def flags(src):
        own = ["-D_LIBCXXABI_BUILDING_LIBRARY"] if src.parent == abi else ["-D_LIBCPP_REMOVE_TRANSITIVE_INCLUDES"]
        return [tool("clang"), *cxx_flags("c++23"), "-isystem", CXX_SRC / "libunwind" / "include", *MACHO, "-w", "-I", lib,
                 "-D_LIBCPP_BUILDING_LIBRARY", "-DLIBCXX_BUILDING_LIBCXXABI", *own, "-fvisibility=hidden",
                "-fvisibility-inlines-hidden"]

    objs = compile_all(srcs, OUT / "cxx", flags, key)
    out = OUT / "libc++.1.dylib"
    rc, text = run([tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0", "-dylib", "-fixup_chains",
                    "-undefined", "dynamic_lookup", "-install_name", "/usr/lib/libc++.1.dylib", "-dead_strip", "-o", out, *objs])
    if rc:
        sys.exit("build.py: libc++ link failed\n" + text)
    # LLVM's list of what the library exports on Apple's arm64 platforms. A type of another name or size changes a symbol.
    listed = (CXX_SRC / "libcxx/lib/abi/arm64-apple-darwin.libcxxabi.v1.stable.exceptions.nonew.abilist").read_text()
    want = {e["name"] for e in map(ast.literal_eval, re.findall(r"^{.*}$", listed, re.M)) if e["is_defined"]}
    absent = sorted(want - nm(out, "--defined-only", "--extern-only"))
    if absent:
        sys.exit(f"build.py: libc++ lacks {len(absent)} of the {len(want)} symbols of Apple's ABI: " + " ".join(absent[:40]))
    print(f"built {out} ({out.stat().st_size >> 10} kB)")


def build_javascriptcore():
    folder, src = HERE / "javascriptcore", OUT / "quickjs-src"
    fetch = load(folder / "fetch.py")
    fetch.fetch(src)
    own = [*sorted(folder.glob("*.c")), *sorted(folder.glob("*.m"))]
    key = stamp([*SDK.rglob("*.h"), *folder.glob("*.h"), HERE / "runtime" / "apx.h"]) + fetch.SHA256

    def flags(p):
        ours = ["-I", src, "-I", HERE / "runtime"] if p.parent == folder else ["-w"]
        return [tool("clang"), *MACHO, "-fvisibility=hidden", *(["-fobjc-arc", "-fobjc-arc-exceptions"] if p.suffix == ".m" else []), *ours]

    objs = compile_all([*own, *(src / n for n in fetch.SOURCES)], OUT / "javascriptcore", flags, key)
    out, name = OUT / "JavaScriptCore.dylib", "/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore"
    rc, text = run([tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0", "-dylib", "-fixup_chains", "-undefined",
                    "dynamic_lookup", "-install_name", name, "-dead_strip", "-o", out, *objs])
    if rc:
        sys.exit("build.py: JavaScriptCore link failed\n" + text)
    there = host_symbols() | nm(OUT / "ApksimKit.dylib", "--defined-only", "--extern-only")
    missing = sorted(nm(out, "--undefined-only") - there)
    if missing:
        print("build.py: WARNING: JavaScriptCore needs what is not there: " + " ".join(missing), file=sys.stderr)
    names = nm(out, "--defined-only", "--extern-only")
    stub = OUT / "javascriptcore" / "JavaScriptCore.framework" / "JavaScriptCore.tbd"
    stub.parent.mkdir(exist_ok=True)
    quoted = ", ".join(f"'{n}'" for n in sorted(names))
    stub.write_text(f"--- !tapi-tbd\ntbd-version:     4\ntargets:         [ arm64-ios ]\ninstall-name:    '{name}'\n"
                    f"exports:\n  - targets:         [ arm64-ios ]\n    symbols:         [ {quoted} ]\n...\n")
    print(f"built {out} ({out.stat().st_size >> 10} kB, {len(names)} symbols)")


def third_party():
    if str(HERE / "thirdparty") not in sys.path:
        sys.path.insert(0, str(HERE / "thirdparty"))
    import libraries
    return libraries


def app_info(folder):
    """An app's Info.plist: what the folder has. For a fixture whose rest Xcode writes, with that."""
    path, name = folder / "Info.plist", folder.name
    info = plistlib.loads(path.read_bytes()) if path.exists() else {}
    if folder.parent.name == "fixtures":
        first = load(HERE / "swift" / "fixtures" / "build.py").APPS.get(name, 15)
        info = {"CFBundleExecutable": name, "CFBundleIdentifier": f"dev.apksim.fixtures.{name}", "CFBundleName": name, "CFBundlePackageType": "APPL",
                "CFBundleVersion": "1", "CFBundleShortVersionString": "1.0", "MinimumOSVersion": f"{first:.1f}", "UILaunchScreen": {}, "UIDeviceFamily": [1, 2], **info}
    return info


UI_READY = {"HelloUI", "CheckEffects", "CheckShaderArguments", "Counter", "CheckWidgets", "CheckIntents", "CheckUIBridges", "CheckReader", "CheckTabs", "CheckMedia", "CheckCharts", "Classic", "Quotes", "Layouts", "Todo", "Ledger"}  # without a macro that only Xcode has


def fixtures(named=()):
    """The folders of swift/fixtures that need nothing beyond what is built here, and those that are named."""
    more = re.compile(r"^\s*import (SwiftUI|SwiftData|CoreData)\b", re.M)
    named = set(named) | {"CheckLedger"}  # exercises the Core Data overlay without SwiftUI
    folders = [p for p in sorted((HERE / "swift" / "fixtures").glob("*")) if (p / "App.swift").exists()]
    return {p.name: p for p in folders if p.name in UI_READY or p.name in named or not any(more.search(s.read_text()) for s in p.glob("*.swift"))}


def compile_fixture(compiler, folder, sources, made, flags):
    """A fixture of swift/fixtures, for the first iOS that has what it uses, as swift/fixtures/build.py has Xcode do it. Without `#Preview`,
    whose macro is a part of Xcode. LayoutProbe names more than there is: what does not compile is taken out of a copy and named."""
    fixture, name, gone = load(HERE / "swift" / "fixtures" / "build.py"), folder.name, {}
    copy = OUT / "appswift" / f"{name}-source" / name
    shutil.rmtree(copy, ignore_errors=True)
    copy.mkdir(parents=True)
    for p in sources:
        (copy / p.name).write_text(re.sub(r"^#Preview\b.*$", "", p.read_text(), flags=re.M))
    while True:
        try:
            made = compiler.app(name, copy.glob("*.swift"), made, flags, f"{fixture.APPS.get(name, 15):.1f}")
        except SystemExit as e:
            more = fixture.drop(copy, str(e.code)) if name == fixture.PROBE else {}
            if not more:
                raise
            gone.update(more)
            continue
        if gone:
            print(f"{name}: without {len(gone)} steps that do not compile here: {'; '.join(gone)}")
        return made


def build_app(folder):
    name = folder.name
    third = third_party().Parts(sys.modules[__name__], folder) if folder.parent.parent.name == "thirdparty" else None
    srcs = sorted(p for p in folder.rglob("*") if p.suffix in (".m", ".mm", ".c") and "Resources" not in p.parts) + (third.sources if third else [])
    info = app_info(folder)
    arc = [] if (folder / "NO_ARC").exists() else ["-fobjc-arc"]
    simulator = (folder / "SIMULATOR").exists()
    incs = sorted({str(p.parent) for p in folder.rglob("*.h")})
    pch = sorted(folder.rglob("*.pch")) + (third.pch if third else [])
    key = stamp([*SDK.rglob("*.h"), *folder.rglob("*.h"), *pch, *(third.headers if third else []), *cxx_headers(srcs)])
    cxx = [OUT / "libc++.1.dylib"] if any(p.suffix == ".mm" for p in srcs) or third and third.cxx else []
    more = (folder / "LDFLAGS").read_text().split() if (folder / "LDFLAGS").exists() else []

    def flags(src):
        out = [tool("clang"), *(cxx_flags() if src.suffix == ".mm" else []), *MACHO, "-Wno-unused-variable", "-Wno-unused-function"]
        if simulator:
            out += ["-target", "arm64-apple-ios15.0-simulator"]  # the last one counts
        if src.suffix in (".m", ".mm"):
            out += arc
            for p in pch:
                out += ["-include", p]
        for i in incs:
            out += ["-I", i]
        return out + (third.flags if third else [])

    swift_srcs = sorted(p for p in folder.rglob("*.swift") if "Resources" not in p.parts)
    swift, done = {}, []
    if swift_srcs:  # first, since it makes the header for the Objective-C files
        made, compiler = OUT / "appswift" / name, load(HERE / "swift" / "build.py").Build()
        for part in sorted((folder / "Absent").glob("*")):  # a framework of the system's that the runner lacks: only linked with
            done += (own := [p for p in swift_srcs if part in p.parents])
            names = nm(compiler.app(part.name, own, made, ["-enable-library-evolution"]), "--defined-only", "--extern-only")
            compiler.stub(part.name, names, made)
        parts = [*sorted(p for kind in ("Frameworks", "PlugIns") for p in (folder / kind).glob("*") if p.is_dir()), folder]
        for part in parts:
            own = [p for p in swift_srcs if part in p.parents and p not in done]
            done += own
            flags_file = part / "SWIFTFLAGS"
            if own:
                extra = flags_file.read_text().split() if flags_file.exists() else []
                swift[part] = compile_fixture(compiler, folder, own, made, extra) if folder.parent.name == "fixtures" else compiler.app(part.name, own, made, extra)
        incs.append(str(made))
        key += stamp(sorted(made.glob("*.h")))
        cxx += ["-L", OUT / "swift" / "lib", "-F", OUT / "swift" / "frameworks", "-F", made]  # the object names what it needs
    objs = dict(zip(srcs, compile_all(srcs, OUT / "appobj" / name, flags, key)))
    stage = OUT / "appstage" / name / "Payload" / f"{name}.app"
    shutil.rmtree(stage.parent.parent, ignore_errors=True)
    stage.mkdir(parents=True)

    parts_have = {p: nm(p, "--defined-only", "--extern-only") for p in sorted(OUT.glob("ApksimKit-*.dylib"))
                  if not (third and "XCTest" in third.names and p.stem == "ApksimKit-XCTest")}
    def link(out, *args):
        out.parent.mkdir(parents=True, exist_ok=True)
        wanted = set().union(*(nm(a, "--undefined-only") for a in args if str(a).endswith((".o", ".a"))))
        args += tuple(p.with_suffix(".tbd") for p, names in parts_have.items() if names & wanted)  # before sdk.tbd, which has them too
        rc, text = run([tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios-simulator" if simulator else "ios", "15.0", "17.0", "-ObjC",
                        *(["-fixup_chains"] if "-no_fixup_chains" not in more else []), "-F", OUT / "javascriptcore", *more, "-o", out, *args, *cxx, OUT / "sdk.tbd"])
        if rc:
            sys.exit(f"build.py: {name}: link failed (what the runner does not implement is undefined)\n{text}")

    embedded, static = [], []

    def embed(name, objects, more=()):
        dylib = stage / "Frameworks" / f"{name}.framework" / name
        link(dylib, "-dylib", "-install_name", f"@rpath/{name}.framework/{name}", *objects, *embedded, *more)
        with (dylib.parent / "Info.plist").open("wb") as f:
            plistlib.dump({"CFBundleExecutable": name, "CFBundleName": name, "CFBundlePackageType": "FMWK",
                           "CFBundleIdentifier": f"{info['CFBundleIdentifier']}.{name}"}, f, fmt=plistlib.FMT_BINARY)
        embedded.append(dylib)

    for lib, objects, framework in third.libraries() if third else []:
        if framework:
            embed(lib, objects, third.links(lib))
        else:
            static += [*objects, *third.links(lib)]
        for p in third.resources(lib):
            shutil.copytree(p, (embedded[-1].parent if framework else stage) / p.name)
    for d in sorted(p for p in (folder / "Frameworks").glob("*") if p.is_dir()):
        embed(d.name, [objs.pop(p) for p in srcs if d in p.parents] + [swift.pop(p) for p in [d] if p in swift])
    for d in sorted(p for p in (folder / "PlugIns").glob("*") if p.is_dir()):  # app extensions, with an Info.plist each
        appex = stage / "PlugIns" / f"{d.name}.appex"
        own = [objs.pop(p) for p in srcs if d in p.parents] + [swift.pop(p) for p in [d] if p in swift]
        link(appex / d.name, "-e", "_NSExtensionMain", "-rpath", "@executable_path/Frameworks", "-rpath", "@executable_path/../../Frameworks", *own, *embedded)
        with (appex / "Info.plist").open("wb") as f:
            plistlib.dump({"CFBundleExecutable": d.name, "CFBundleName": d.name, "CFBundlePackageType": "XPC!", "CFBundleIdentifier": f"{info['CFBundleIdentifier']}.{d.name}",
                           **plistlib.loads((d / "Info.plist").read_bytes())}, f, fmt=plistlib.FMT_BINARY)
    link(stage / info["CFBundleExecutable"], "-e", "_main", "-rpath", "@executable_path/Frameworks", *objs.values(), *swift.values(), *static, *embedded)
    with (stage / "Info.plist").open("wb") as f:
        plistlib.dump(info, f, fmt=plistlib.FMT_BINARY)
    res = folder / "Resources"
    if res.is_dir():
        shutil.copytree(res, stage, dirs_exist_ok=True)
    shaders = sorted(folder.glob("*.metal"))
    if shaders:  # Xcode compiles them into default.metallib; here that is their text, which the runner compiles
        (stage / "default.metallib").write_text("\n".join(p.read_text() for p in shaders))
    if (folder / "resources.py").exists():
        load(folder / "resources.py").build(stage, load(HERE / "tests/tools/make_nib.py"), load(HERE / "tests/tools/make_car.py"),
                                            *([third.src] if third else []))
    ipa = OUT / "apps" / f"{name}.ipa"
    ipa.parent.mkdir(parents=True, exist_ok=True)
    tmp = ipa.with_suffix(".tmp")
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for p in sorted(stage.rglob("*")):
            if p.is_file():
                z.write(p, p.relative_to(stage.parent.parent))
    tmp.replace(ipa)
    return ipa


def share_jobs(at_once):
    """In a process that builds one of several apps at once: its part of what may run, and one more for when others wait for a compiler."""
    global JOBS
    JOBS = JOBS // at_once + 1


def main():
    args = sys.argv[1:] or ["host", "frameworks", "cxx", "javascriptcore", "swift", "apps"]
    OUT.mkdir(parents=True, exist_ok=True)
    if "host" in args:
        build_host()
    if "frameworks" in args:
        build_frameworks()
    if "cxx" in args:
        build_cxx()
    if "javascriptcore" in args:
        build_javascriptcore()
    if "swift" in args:
        load(HERE / "swift" / "build.py").main([])
    known = {p.name: p for p in sorted((HERE / "apps").glob("*")) if (p / "Info.plist").exists()}
    known.update(fixtures(args))
    third = {p.name: p for p in sorted((HERE / "thirdparty" / "apps").glob("*")) if (p / "Info.plist").exists()}
    chosen = [p for n, p in [*known.items(), *third.items()] if n in args or ("thirdparty" if n in third else "apps") in args]
    known.update(third)
    for a in args:
        if a not in ("host", "frameworks", "cxx", "javascriptcore", "swift", "apps", "thirdparty") and a not in known:
            sys.exit(f"build.py: no such part or app: {a}")
    several, one_by_one = [], []
    for folder in chosen:
        if folder.name not in args and not (OUT / "swift" / "lib" / "libswiftCore.dylib").exists() and any(folder.rglob("*.swift")):
            print(f"build.py: left out {folder.name}, which is written in Swift: `swift/build.py` makes the libraries for it first", file=sys.stderr)
            continue
        (one_by_one if folder.name in third else several).append(folder)
    if (at_once := int(os.environ.get("APPS_AT_ONCE", 1))) > 1:
        with concurrent.futures.ProcessPoolExecutor(at_once, initializer=share_jobs, initargs=(at_once,)) as pool:
            try:
                for ipa in pool.map(build_app, several):
                    print(f"built {ipa}", flush=True)
            except BaseException:  # with sys.exit's message, as below
                pool.shutdown(cancel_futures=True)
                raise
    else:
        one_by_one = several + one_by_one
    for folder in one_by_one:
        print(f"built {build_app(folder)}")


if __name__ == "__main__":
    main()
