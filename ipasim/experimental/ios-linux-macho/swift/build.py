#!/usr/bin/env python3
"""Builds the Swift standard libraries for arm64 iOS from the open-source release, with Apple's ABI.

  swift/build.py [LIBRARY...]      default: all, in the order of LIBRARIES below, then the overlays (../overlays/modules.py) and SwiftUI

Into build/swift/: lib/libswiftCore.dylib and the others, which the runner loads in place of iOS's /usr/lib/swift, and
modules/*.swiftmodule, which Swift code is compiled against. swift/fetch.py gets the compiler and the sources, or takes
them from $APKSIM_SWIFT_HOME. Each step is run again only when something it reads has changed. swift/check_abi.py
compares the exports with the lists of Apple's libraries that the Swift project keeps.
JOBS limits what runs at once; the compiler itself uses one core for each module here.
"""
import concurrent.futures
import hashlib
import importlib.util
import json
import os
import pathlib
import re
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
TOP = HERE.parent


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


b = load(TOP / "build.py", "runner_build")
fetch = load(HERE / "fetch.py", "swift_fetch")
foundation = load(HERE / "foundation.py", "swift_foundation")
OUT = b.OUT / "swift"
LIB, MODULES, GEN = OUT / "lib", OUT / "modules", OUT / "gen"
STUBS = OUT / "frameworks"  # <Name>.framework/<Name>.tbd: a framework's Swift names, for an app that is linked with it as Xcode does
MIN_IOS = "15.0"
TARGET = f"arm64-apple-ios{MIN_IOS}"

# What the CMake files of the release define for a build of iOS's libraries (stdlib/cmake, Runtimes/Core).
DEFINES = ["SWIFT_RUNTIME", "SWIFT_OBJC_INTEROP=1", "SWIFT_LIBRARY_EVOLUTION=1", "SWIFT_ENABLE_REFLECTION", "SWIFT_THREADING_DARWIN",
           "SWIFT_STDLIB_HAS_STDIN", "SWIFT_STDLIB_HAS_ENVIRON", "SWIFT_STDLIB_HAS_DLADDR", "SWIFT_STDLIB_HAS_DLSYM=1",
           "SWIFT_STDLIB_HAS_LOCALE", "SWIFT_STDLIB_HAS_FILESYSTEM", "SWIFT_STDLIB_HAS_TYPE_PRINTING", "SWIFT_STDLIB_HAS_DARWIN_LIBMALLOC=1",
           "SWIFT_STDLIB_ENABLE_UNICODE_DATA", "SWIFT_STDLIB_ENABLE_VECTOR_TYPES", "SWIFT_STDLIB_SHORT_MANGLING_LOOKUPS",
           "SWIFT_STDLIB_OVERRIDABLE_RETAIN_RELEASE", "SWIFT_STDLIB_SUPPORT_BACK_DEPLOYMENT", "SWIFT_STDLIB_CONCURRENCY_TRACING=0",
           "SWIFT_RUNTIME_OS_VERSIONING", "SWIFT_SUPPORT_OLD_MANGLING", "SWIFT_INLINE_NAMESPACE=__runtime",
           "SWIFT_CONCURRENCY_ENABLE_DISPATCH=1", "SWIFT_CONCURRENCY_USES_DISPATCH=1", 'SWIFT_ARCH="arm64"', 'SWIFT_LIB_SUBDIR="iphoneos"',
           "LLVM_DISABLE_ABI_BREAKING_CHECKS_ENFORCING=1", "__STDC_WANT_LIB_EXT1__=1", "NDEBUG",
           "SWIFT_HAVE_CRASHREPORTERCLIENT=1"]
SWIFT_DEFINES = ["SWIFT_ENABLE_REFLECTION", "SWIFT_RUNTIME_OS_VERSIONING", "SWIFT_STDLIB_HAS_COMMANDLINE", "SWIFT_STDLIB_HAS_STDIN",
                 "SWIFT_STDLIB_HAS_ENVIRON", "SWIFT_STDLIB_ENABLE_VECTOR_TYPES", "SWIFT_STDLIB_ENABLE_UNICODE_DATA",
                 "SWIFT_STDLIB_OVERRIDABLE_RETAIN_RELEASE", "SWIFT_ENABLE_EXPERIMENTAL_CONCURRENCY", "SWIFT_ENABLE_EXPERIMENTAL_OBSERVATION",
                 "SWIFT_ENABLE_EXPERIMENTAL_STRING_PROCESSING", "SWIFT_ENABLE_SYNCHRONIZATION", "SWIFT_CONCURRENCY_USES_DISPATCH",
                 "SWIFT_CONCURRENCY_ENABLE_DISPATCH", "SWIFT_THREADING_DARWIN"]
# SWIFT_STANDARD_LIBRARY_SWIFT_FLAGS (StdlibOptions.cmake)
FEATURES = ["NoncopyableGenerics2", "SuppressedAssociatedTypes", "SE427NoInferenceOnExtension", "NonescapableTypes", "LifetimeDependence",
            "InoutLifetimeDependence", "LifetimeDependenceMutableAccessors", "Lifetimes", "MemberImportVisibility", "TypedThrows", "Macros",
            "FreestandingMacros", "BitwiseCopyable", "Extern", "AllowUnsafeAttribute", "ValueGenerics", "AddressableParameters",
            "AddressableTypes"]

STDLIB_OPTIONS = ["-disable-implicit-concurrency-module-import", "-disable-implicit-string-processing-module-import", "-enable-lexical-lifetimes=false",
                  "-enable-ossa-modules"]

# What has to differ from the release here: (file, text, replacement). The compiler sees the changed copies (vfs.yaml).
PATCHES = [
    # Linux hands out addresses of 48 bits. The mask of iOS keeps 36.
    ("stdlib/public/runtime/Private.h", "#      define SWIFT_ISA_MASK 0x0000000ffffffff8ULL", "#      define SWIFT_ISA_MASK 0xfffffffffffffff8ULL"),
    # A box for a Swift value is an NSObject, whose memory has the runner's reference count before it.
    ("stdlib/public/runtime/SwiftValue.mm", """  void *instanceMemory = swift_slowAlloc(totalSize, alignMask);
  __SwiftValue *instance
    = objc_constructInstance(getSwiftValueClass(), instanceMemory);
""", """  __SwiftValue *instance = apx_object_create(getSwiftValueClass(), totalSize, alignMask + 1);
"""),
    ("stdlib/public/runtime/SwiftValue.mm", """  objc_destructInstance(self);
  auto totalSize = getSwiftValuePayloadOffset(alignMask) +
                   instanceType->getValueWitnesses()->size;
  swift_slowDealloc(self, totalSize, alignMask);
""", """  object_dispose(self);
"""),
    # Here a unit of mach time and of dispatch_time_t is a nanosecond (mach_timebase_info says so).
    ("stdlib/public/Concurrency/DispatchGlobalExecutor.cpp", "#define TIME_UNIT_USES_NANOSECONDS 0", "#define TIME_UNIT_USES_NANOSECONDS 1"),
]


def digest(*parts):
    h = hashlib.sha256()
    for p in parts:
        h.update((p if isinstance(p, bytes) else str(p).encode()) + b"\0")
    return h.hexdigest()


class Build:
    def __init__(self):
        where = fetch.fetch(OUT / "from")
        self.tools, self.src, self.matching = where["toolchain"] / "usr", where["swift-src"], where["string-processing"]
        self.public = self.src / "stdlib" / "public"
        self.shims = self.public / "SwiftShims"
        b.load(b.CXX / "fetch.py").fetch(b.CXX_SRC)
        for d in (LIB, MODULES, GEN, OUT / "keys"):
            d.mkdir(parents=True, exist_ok=True)
        self.seen = {}
        self.generate()

    def part(self, name):
        """A folder of sources that only some libraries need."""
        return fetch.fetch(OUT / "from", (name,))[name]

    # ---- Generated sources ----
    def generate(self):
        conf = GEN / "include" / "swift" / "Runtime" / "CMakeConfig.h"
        major, minor = fetch.VERSION.split(".")[:2]
        self.write(conf, "#pragma once\n#define SWIFT_BNI_OS_BUILD 0\n#define SWIFT_BNI_XCODE_BUILD 0\n"
                         f'#define SWIFT_VERSION_MAJOR "{major}"\n#define SWIFT_VERSION_MINOR "{minor}"\n')

        changed = {}
        for name, old, new in PATCHES:
            text = changed.get(name) or (self.src / name).read_text()
            if text.count(old) != 1:
                sys.exit(f"swift/build.py: {name} is not as expected: {old!r} is there {text.count(old)} times")
            changed[name] = text.replace(old, new)
        roots = [{"name": str(self.src / n), "type": "file", "external-contents": str(self.write(GEN / "patched" / n, t))} for n, t in changed.items()]
        self.patched = {r["name"]: r["external-contents"] for r in roots}
        self.vfs = self.write(GEN / "vfs.yaml", json.dumps({"version": 0, "use-external-names": False, "roots": roots}))

    def write(self, path, text):
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.exists() or path.read_text() != text:
            path.write_text(text)
        return path

    def gyb(self, template):
        """Runs the release's own template tool."""
        out = GEN / template.parent.name / template.name.removesuffix(".gyb")  # there are two AtomicInt.swift
        step = f"gyb-{template.parent.name}-{out.name}"
        if not self.fresh(step, digest(fetch.TAG, template.read_bytes()), out):
            out.parent.mkdir(parents=True, exist_ok=True)
            self.run(sys.executable, "-B", self.src / "utils" / "gyb.py", "-DCMAKE_SIZEOF_VOID_P=8", "--line-directive=", "-o", out, template)
            self.done(step, digest(fetch.TAG, template.read_bytes()))
        return out

    # ---- Steps ----
    def run(self, *cmd, show=False):
        r = subprocess.run([str(c) for c in cmd], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        if r.returncode:
            lines = r.stdout.splitlines()
            errors = [i for i, line in enumerate(lines) if "error: " in line]
            keep = [lines[i] for i in sorted({i for e in errors[:40] for i in range(e, min(e + 3, len(lines)))})]
            keep = keep or [s for s in lines if re.match(r"\d+\.\s|Assertion|.*(?:fatal|undefined|LLVM ERROR)", s)] or lines[-60:]  # what the compiler was at when it crashed
            sys.exit("swift/build.py: failed: " + " ".join(str(c) for c in cmd[:3]) + " ...\n" + "\n".join(keep))
        if show and r.stdout.strip():
            print(r.stdout, file=sys.stderr)

    def sha(self, path):
        if path not in self.seen:
            p = pathlib.Path(self.patched.get(path, path))  # the compiler names the file that it asked for
            self.seen[path] = hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else ""
        return self.seen[path]

    def fresh(self, step, key, *outputs):
        """Was the step done with this key, and is every file that it read then still the same?"""
        mark = OUT / "keys" / step
        if not mark.exists() or not all(o.exists() for o in outputs):
            return False
        try:
            was = json.loads(mark.read_text())
        except ValueError:  # an interrupted build's
            return False
        return was["key"] == key and all(self.sha(p) == h for p, h in was["read"].items())

    def done(self, step, key, read=(), made=()):
        """`read`: the files besides those in the key; or the make rules that the compiler wrote, whose files they are."""
        if isinstance(read, pathlib.Path):
            words = re.sub(r"\\\n", " ", read.read_text()).replace("\\ ", "\0").split()
            read = {w.replace("\0", " ") for w in words if not w.endswith(":")}
        for o in made:
            self.seen.pop(str(o), None)
        skip = str(OUT / "cache")
        (OUT / "keys" / step).write_text(json.dumps({"key": key, "read": {str(p): self.sha(str(p)) for p in sorted(map(str, read)) if not str(p).startswith(skip)}}))

    def c_flags(self, name):
        inc = [HERE / "include", GEN / "include", self.src / "include", self.src / "stdlib" / "include", self.shims, self.public]
        return ["-target", TARGET, "-O2", "-g0", "-fblocks", "-isysroot", b.SDK.parent, "-isystem", b.SDK, "-w", "-fvisibility=hidden",
                "-ivfsoverlay", self.vfs,
                *[f"-D{d}" for d in DEFINES], f"-D{name}_EXPORTS", f"-DSWIFT_TARGET_LIBRARY_NAME={'swiftRuntimeCore' if name == 'swiftCore' else name}",
                *[x for i in inc for x in ("-I", i)]]

    def native(self, name, sources, extra=(), flags=None):
        """The C, C++ and Objective-C part of a library; `flags`: in place of those for the project's own code."""
        cxx = ["-std=c++17", "-fno-rtti", "-fno-exceptions", "-funwind-tables", "-fvisibility-inlines-hidden"]
        folder = OUT / "obj" / name
        folder.mkdir(parents=True, exist_ok=True)

        def one(src):
            obj = folder / f"{src.parent.name}-{src.name}.o"  # there are two Errors.cpp
            cmd = [self.tools / "bin" / "clang", *([] if src.suffix in (".c", ".m") else [*b.cxx_flags("c++17"), *cxx]), *(flags or self.c_flags(name)), *extra,
                   *(["-fobjc-arc"] if "ARC" in src.name else []), "-c", src, "-o", obj]
            step, key, rules = f"{name}-{obj.stem}", digest(fetch.TAG, *cmd), obj.with_suffix(".d")
            if not self.fresh(step, key, obj):
                self.run(*cmd, "-MD", "-MF", rules)
                self.done(step, key, rules)
            return obj
        with concurrent.futures.ThreadPoolExecutor(b.JOBS) as pool:
            return list(pool.map(one, sources))

    def resources(self):
        """The compiler's own files, without the modules for Linux that the toolchain has beside them. overlays/build.py adds API notes."""
        own = OUT / "resource"
        (own / "apinotes").mkdir(parents=True, exist_ok=True)
        for name, to in (("clang", self.tools / "lib/swift/clang"), ("shims", self.shims / "swift" / "shims")):
            if not (own / name).is_symlink() or (own / name).resolve() != to.resolve():
                (own / name).unlink(missing_ok=True)
                (own / name).symlink_to(to)
        return own

    def where(self):
        return ["-sdk", b.SDK.parent, "-Isystem", b.SDK, "-resource-dir", self.resources(), "-plugin-path", self.tools / "lib/swift/host/plugins",
                "-module-cache-path", OUT / "cache"]

    def available(self):
        """The names for versions that the sources use. StdlibDeploymentTarget is the version that has something, or our target if older."""
        out, target = [], [int(n) for n in MIN_IOS.split(".")]
        for line in (self.src / "utils" / "availability-macros.def").read_text().splitlines():
            if not (line := line.split("#")[0].strip()):
                continue
            out += ["-define-availability", line]
            if m := re.match(r"SwiftStdlib (\S+?):.*?\biOS ([\d.]+)", line):
                if m[1] != "9999":
                    out += ["-define-availability", f"StdlibDeploymentTarget {m[1]}:iOS " + ".".join(map(str, min([int(n) for n in m[2].split(".")], target)))]
        return out

    def swift_command(self, module, link_name, flags=(), evolution=True, stdlib=True, single=False, plain=False):
        """What compiles one module, but for the names of its files. `plain`: one that is not of the standard libraries."""
        obj, out = OUT / "obj" / f"{module}.o", MODULES / f"{module}.swiftmodule"
        # Not the driver: it wants a standard library for the target to be there first.
        return [self.tools / "bin" / "swift-frontend", "-frontend", "-c", "-target", TARGET, "-O", "-wmo", "-module-name", module,
                *(["-parse-as-library"] if single else []),  # one file would be a program, whose globals main() sets
                "-module-link-name", link_name, "-swift-version", "5", "-enable-objc-interop", "-library-level", "api",
                *(["-enable-library-evolution"] if evolution else []), "-enforce-exclusivity=checked", "-suppress-warnings",
                *([] if plain else STDLIB_OPTIONS),
                "-disable-autolinking-runtime-compatibility-dynamic-replacements", "-runtime-compatibility-version", "none",
                "-disable-autolinking-runtime-compatibility-concurrency",
                *[x for f in FEATURES for x in ("-enable-experimental-feature", f)], *self.available(), *[x for d in SWIFT_DEFINES for x in ("-D", d)],
                *self.where(),
                "-I", self.shims, "-I", MODULES, "-Xcc", "-fmodules-validate-system-headers", "-Xcc", f"-D{link_name}_EXPORTS",
                "-Xcc", "-DSWIFT_STDLIB_HAS_ENVIRON", *(["-nostdimport"] if stdlib else []), *flags,
                "-emit-module-path", out, "-o", obj]

    def swift(self, module, link_name, sources, flags=(), evolution=True, stdlib=True, plain=False, folder=MODULES):
        """One module of Swift code: its object file; its .swiftmodule goes to `folder`."""
        obj, out = OUT / "obj" / f"{module}.o", folder / f"{module}.swiftmodule"
        cmd = self.swift_command(module, link_name, flags, evolution, stdlib, len(sources) == 1, plain)
        cmd[cmd.index("-emit-module-path") + 1] = out
        key = digest(fetch.TAG, *cmd, *sources)
        if not self.fresh(module, key, obj, out):
            for f in (obj, out):
                f.parent.mkdir(parents=True, exist_ok=True)
            print(f"compiling {module}", flush=True)
            listed, rules = self.write(OUT / "obj" / f"{module}.files", "".join(f'"{s}"\n' if " " in str(s) else f"{s}\n" for s in sources)), obj.with_suffix(".d")
            self.run(*cmd, "-track-system-dependencies", "-emit-dependencies-path", rules, f"@{listed}")
            self.done(module, key, rules, [obj, out])  # the compiler's rules name the object too: its old digest is not to be the link's
        return obj

    def link(self, name, objects, needs=(), cxx=True, framework=None, options=()):
        """`framework`: the one that this is, for a framework that has no side but Swift's: <framework>.dylib, which the runner loads for it.
        For the linker there is a lib<name>.tbd too, since the compiler asks for a library."""
        out = LIB / (f"{framework}.dylib" if framework else f"lib{name}.dylib")
        path = f"/System/Library/Frameworks/{framework}.framework/{framework}" if framework else f"/usr/lib/swift/lib{name}.dylib"
        libraries = [LIB / f"lib{n}.dylib" for n in needs] + ([b.OUT / "libc++.1.dylib"] if cxx else [])
        cmd = [b.tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", MIN_IOS, "17.0", "-dylib", "-fixup_chains", "-undefined",
               "dynamic_lookup", "-install_name", path, "-dead_strip", "--ignore-auto-link-option=-lobjc",
               "--ignore-auto-link-option=-lc++", "-L", LIB, *options, "-o", out, *objects,
               *libraries]
        step, key = f"link-{name}", digest(*cmd)
        if self.fresh(step, key, out):
            return
        self.run(*cmd)
        self.done(step, key, [*objects, *libraries], [out, *objects])
        print(f"built {out} ({out.stat().st_size >> 10} kB)")

    def stub(self, framework, names, folder=STUBS):
        """What the linker takes for a framework of the system with these names in it."""
        quoted = ", ".join(f"'{n}'" for n in sorted(names))
        where = f"/System/Library/Frameworks/{framework}.framework/{framework}"
        self.write(folder / f"{framework}.framework" / f"{framework}.tbd", "--- !tapi-tbd\ntbd-version:     4\ntargets:         [ arm64-ios ]\n"
                   f"install-name:    '{where}'\nexports:\n  - targets:         [ arm64-ios ]\n    symbols:         [ {quoted} ]\n...\n")

    # ---- The libraries ----
    def listed(self, cmake, pattern):
        return re.findall(pattern, re.sub(r"#.*", "", cmake.read_text()), re.M)

    def core(self):
        cmake = self.public / "core" / "CMakeLists.txt"
        names = self.listed(cmake, r"^\s*(?:EMBEDDED|NORMAL)\s+([\w+/]+\.swift(?:\.gyb)?)\s*$")
        names += ["SIMDVector.swift", "SIMDConcreteOperations.swift.gyb", "SIMDVectorTypes.swift.gyb", "ObjectIdentifier+DebugDescription.swift"]
        folder = self.public / "core"
        # The compiler does not take these files in every order: the list's own, and what is generated after the rest.
        plain = [folder / n for n in dict.fromkeys(names) if not n.endswith(".gyb")]
        sources = plain + [self.gyb(folder / n) for n in dict.fromkeys(names) if n.endswith(".gyb")]
        swift = self.swift("Swift", "swiftCore", sources, ["-parse-stdlib", "-disable-objc-attr-requires-foundation-module",
                                                           "-enable-experimental-concise-pound-file", "-strict-memory-safety", "-Xllvm", "-sil-inline-generics",
                                                           "-Xllvm", "-sil-partial-specialization"])
        rt, stubs, lib = self.public / "runtime", self.public / "stubs", self.src / "lib"
        cpp = [rt / n for n in self.listed(rt / "CMakeLists.txt", r"^\s+(\w+\.(?:cpp|mm))\)?\s*$")
               if n not in ("Leaks.mm", "Backtrace.cpp", "BacktraceUtils.cpp", "CrashHandlerMacOS.cpp", "CrashHandlerLinux.cpp",
                            "SwiftRT-COFF.cpp", "SwiftRT-ELF-WASM.cpp", "ThreadingError.cpp")]
        cpp = list(dict.fromkeys(cpp)) + [self.public / "CompatibilityOverride" / "CompatibilityOverride.cpp",
                                          self.public / "CommandLineSupport" / "CommandLine.cpp"]
        cpp += [stubs / n for n in dict.fromkeys(self.listed(stubs / "CMakeLists.txt", r"^\s+([\w/]+\.(?:cpp|mm|m))\)?\s*$"))]
        cpp += [self.gyb(stubs / "SwiftNativeNSXXXBase.mm.gyb")]
        cpp += [lib / "Demangling" / n for n in self.listed(lib / "Demangling" / "CMakeLists.txt", r"^\s+(\w+\.cpp)\)?\s*$") if n != "CrashReporter.cpp"]  # the runtime has it too
        cpp += [lib / "Threading" / n for n in ("Errors.cpp", "ThreadSanitizer.cpp")]
        cpp += [self.public / "LLVMSupport" / n for n in self.listed(self.public / "LLVMSupport" / "CMakeLists.txt", r"^\s+(\w+\.cpp)\s*$")]
        cpp += sorted((HERE / "support").glob("core*"))
        self.link("swiftCore", [swift, *self.native("swiftCore", cpp)])

    def concurrency(self):
        folder = self.public / "Concurrency"
        cmake = re.split(r"# Embedded Swift Concurrency library", (folder / "CMakeLists.txt").read_text())[0]
        text = re.sub(r"#.*", "", cmake)
        names = [n for n in dict.fromkeys(re.findall(r"^\s+([\w+/]+\.swift(?:\.gyb)?)\s*$", text, re.M))
                 if n not in ("PlatformExecutorNone.swift", "PlatformExecutorCooperative.swift")]
        sources = [self.gyb(folder / n) if n.endswith(".gyb") else folder / n for n in names]
        swift = self.swift("_Concurrency", "swift_Concurrency", sources,
                           ["-parse-stdlib", "-I", folder / "InternalShims", "-swift-async-frame-pointer=always", "-strict-memory-safety",
                            "-enable-experimental-feature", "IsolatedAny"], stdlib=False)
        cpp = [n for n in dict.fromkeys(re.findall(r"^\s+(\w+\.cpp)\s*$", text, re.M)) if n != "CooperativeGlobalExecutor.cpp"]
        cpp = [folder / n for n in cpp] + [self.public / "CompatibilityOverride" / "CompatibilityOverride.cpp"]
        self.link("swift_Concurrency", [swift, *self.native("swift_Concurrency", cpp, ["-fswift-async-fp=always", "-I", folder])], ["swiftCore"])

    def onone(self):
        """What code that is not optimized calls: specializations of the standard library's generic functions."""
        obj = self.swift("SwiftOnoneSupport", "swiftSwiftOnoneSupport", [self.public / "SwiftOnoneSupport" / "SwiftOnoneSupport.swift"],
                         ["-parse-stdlib", "-Xllvm", "-sil-inline-generics=false", "-validate-tbd-against-ir=none", "-check-onone-completeness",
                          "-disable-access-control", "-strict-memory-safety"], stdlib=False)
        self.link("swiftSwiftOnoneSupport", [obj], ["swiftCore"], cxx=False)

    def regex(self):
        parser = self.swift("_RegexParser", "swift_RegexParser", sorted((self.matching / "Sources" / "_RegexParser").rglob("*.swift")),
                            ["-enable-experimental-feature", "AllowRuntimeSymbolDeclarations"], evolution=False, stdlib=False)
        self.link("swift_RegexParser", [parser], ["swiftCore", "swift_Concurrency"], cxx=False)
        folder = self.matching / "Sources"
        swift = self.swift("_StringProcessing", "swift_StringProcessing", sorted((folder / "_StringProcessing").rglob("*.swift")),
                           ["-DRESILIENT_LIBRARIES", "-I", folder / "_CUnicode" / "include"], stdlib=False)
        c = self.native("swift_StringProcessing", sorted((folder / "_CUnicode").rglob("*.c")), ["-I", folder / "_CUnicode" / "include"])
        self.link("swift_StringProcessing", [swift, *c], ["swiftCore", "swift_RegexParser", "swift_Concurrency"], cxx=False)

    def synchronization(self):
        folder = self.public / "Synchronization"
        sources = [folder / "Cell.swift", *sorted((folder / "Atomics").glob("*.swift")), folder / "Mutex" / "DarwinImpl.swift",
                   folder / "Mutex" / "Mutex.swift", *[self.gyb(p) for p in sorted((folder / "Atomics").glob("*.gyb"))]]
        obj = self.swift("Synchronization", "swiftSynchronization", sources,
                         ["-enable-builtin-module", "-strict-memory-safety", "-enable-experimental-feature", "RawLayout",
                          "-enable-experimental-feature", "StaticExclusiveOnly"], stdlib=False)
        self.link("swiftSynchronization", [obj], ["swiftCore"], cxx=False)

    def observation(self):
        folder = self.public / "Observation" / "Sources" / "Observation"
        obj = self.swift("Observation", "swiftObservation", sorted(folder.glob("*.swift")),
                         ["-enable-experimental-feature", "ExtensionMacros"], stdlib=False)
        self.link("swiftObservation", [obj, *self.native("swiftObservation", sorted(folder.glob("*.cpp")))], ["swiftCore", "swift_Concurrency"])

    def regexbuilder(self):
        obj = self.swift("RegexBuilder", "swiftRegexBuilder", sorted((self.matching / "Sources" / "RegexBuilder").glob("*.swift")), stdlib=False)
        self.link("swiftRegexBuilder", [obj], ["swiftCore", "swift_RegexParser", "swift_StringProcessing"], cxx=False)

    def float(self):
        """<float.h>, which was in the Darwin library first and still has its name in the symbols."""
        obj = self.swift("_Builtin_float", "swift_Builtin_float", [self.gyb(self.public / "ClangOverlays" / "float.swift.gyb")],
                         ["-module-abi-name", "Darwin", "-autolink-force-load"], stdlib=False)
        self.link("swift_Builtin_float", [obj], ["swiftCore"], cxx=False)

    def distributed(self):
        folder = self.public / "Distributed"
        obj = self.swift("Distributed", "swiftDistributed", sorted(folder.glob("*.swift")),
                         ["-parse-stdlib", "-strict-memory-safety", "-enable-experimental-feature", "AllowUnsafeAttribute"], stdlib=False)
        self.link("swiftDistributed", [obj, *self.native("swiftDistributed", [folder / "DistributedActor.cpp"])], ["swiftCore", "swift_Concurrency"])

    def combine(self):
        """Ours, from Apple's documentation. The names that an app is linked with are those of Combine.framework."""
        obj = self.swift("Combine", "swiftCombine", sorted((HERE / "Combine").glob("*.swift")), stdlib=False)
        self.link("swiftCombine", [obj], ["swiftCore", "swift_Concurrency"], cxx=False, framework="Combine")
        (LIB / "libswiftCombine.dylib").unlink(missing_ok=True)  # its name in builds before it was a framework: the runner would load both
        self.stub("Combine", b.nm(LIB / "Combine.dylib", "--defined-only", "--extern-only"))
        self.write(LIB / "libswiftCombine.tbd", (STUBS / "Combine.framework/Combine.tbd").read_text())

    # ---- Apps (build.py) ----
    def app(self, module, sources, out, flags=(), first=MIN_IOS):
        """The Swift code of an app or of a framework in it as Xcode compiles it: one object file, MODULE.swiftmodule for the
        modules after it, and MODULE-Swift.h for Objective-C code. `first` is the first iOS that the app is for."""
        sources, bridge = sorted(sources), sorted(h for p in {s.parent for s in sources} for h in p.glob("*-Bridging-Header.h"))
        out.mkdir(parents=True, exist_ok=True)
        obj, header = out / f"{module}.swift.o", out / f"{module}-Swift.h"
        optimize = [] if any(str(f).startswith("-O") for f in flags) else ["-O"]
        cmd = [self.tools / "bin" / "swift-frontend", "-frontend", "-c", "-target", f"arm64-apple-ios{first}", *optimize, "-wmo", "-module-name", module,
               "-swift-version", "5", "-enable-objc-interop", "-enable-cross-import-overlays", *self.where(), "-I", MODULES, "-I", OUT / "client", "-I", out,
               "-I", self.shims, "-runtime-compatibility-version", "none", "-disable-autolinking-runtime-compatibility-dynamic-replacements",
               "-disable-autolinking-runtime-compatibility-concurrency",
               "-Xcc", "-fmodules-validate-system-headers", *[x for h in bridge for x in ("-import-objc-header", h)],
               *(["-parse-as-library"] if all(s.name != "main.swift" for s in sources) else []), *flags,
               "-emit-module-path", out / f"{module}.swiftmodule", "-emit-objc-header-path", header, "-o", obj, *sources]
        for f in ("_Concurrency", "_StringProcessing"):
            if not (MODULES / f"{f}.swiftmodule").exists():
                cmd[2:2] = ["-disable-implicit-concurrency-module-import" if f == "_Concurrency" else "-disable-implicit-string-processing-module-import"]
        # The compiler for Linux writes FoundationEssentials.PredicateExpressions for #Predicate, where Xcode's writes Foundation's.
        if (OUT / "macros" / "FoundationEssentials.swiftmodule").exists() and any(re.search(r"#(Predicate|Expression)\b", s.read_text()) for s in sources):
            cmd[2:2] = ["-import-module", "FoundationEssentials", "-I", OUT / "macros"]
        step, key, rules = f"app-{out.name}-{module}", digest(fetch.TAG, *cmd), obj.with_suffix(".d")
        if not self.fresh(step, key, obj, header):
            self.run(*cmd, "-track-system-dependencies", "-emit-dependencies-path", rules)
            self.done(step, key, rules, [obj, out / f"{module}.swiftmodule"])
            load(HERE / "SwiftUI" / "build.py", "swiftui_build").check_app(sys.modules[__name__], obj)
        return obj

    def missing(self):
        """What the libraries import and neither they nor the runner have, when the runner's own names are there (build.py frameworks)."""
        if not (names := OUT.parent / "sdk.tbd").exists():
            return
        libraries = [*LIB.glob("*.dylib"), OUT.parent / "libc++.1.dylib"]
        step, key = "missing", "1"
        if self.fresh(step, key):
            return
        have = set(re.findall(r"'([^']+)'", names.read_text())).union(*(b.nm(p, "--defined-only", "--extern-only") for p in libraries))
        lacking = {p.name: sorted(n for n in b.nm(p, "--undefined-only") - have if not n.startswith("_apx_")) for p in sorted(LIB.glob("*.dylib"))}
        if any(lacking.values()):
            sys.exit("swift/build.py: nothing defines what these libraries import:\n" + "\n".join(f"{n}: {' '.join(v)}" for n, v in lacking.items() if v))
        self.done(step, key, [names, *libraries])


LIBRARIES = ["core", "concurrency", "onone", "regex", "synchronization", "observation", "float", "regexbuilder", "distributed", "combine"]


def main(wanted):
    overlays = load(TOP / "overlays" / "build.py", "swift_overlays")
    names = [*LIBRARIES, *overlays.config.MODULES, "SwiftUI"]
    wanted = wanted or names
    for w in wanted:
        if w not in names:
            sys.exit(f"swift/build.py: no library {w}; there are: {' '.join(names)}")
    build = Build()
    made = overlays.Overlays(build)  # before the first library is compiled, as it completes the compiler's files
    for name in LIBRARIES:
        if name in wanted:
            getattr(build, name)()
    for name, options in overlays.config.MODULES.items():
        if name in wanted and not options.get("swiftui"):
            made.library(name)
    if "SwiftUI" in wanted:
        load(HERE / "SwiftUI" / "build.py", "swiftui_build").library(build)
    # Some framework overlays extend the public SwiftUI protocols.
    for name, options in overlays.config.MODULES.items():
        if name in wanted and options.get("swiftui"):
            made.library(name)
    build.missing()


if __name__ == "__main__":
    main(sys.argv[1:])
