#!/usr/bin/env python3
"""Tests the ELF host (loader, Objective-C runtime, GCD, C library shims, exits) without the frameworks.

  tests/host.py build       compiles the check (clang and ld64.lld 18, any CPU) into $APKSIM_IOS_BUILD or build/, below host-check/
  tests/host.py run         runs it: on arm64 Linux, or through ./run-dev.sh --exec python3 tests/host.py run
"""
import os
import pathlib
import re
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
OUT = pathlib.Path(os.environ.get("APKSIM_IOS_BUILD", HERE.parent / "build"))
DIR = OUT / "host-check"
# Each is an app of its own: tests/host/NAME.m, run to the end. APX_NO_ARC in the file: compiled without ARC.
REFUSED = {"vm_remap that shares memory which can be written to"}  # LibcCheck asks for it to see the refusal
CHECKS = ["ObjcCheck", "MemoryCheck", "GcdCheck", "LibcCheck", "NetCheck", "StressCheck"]
# Misuse that ends an app on iOS too: the check, its HOSTCHECK_CRASH, what the report says.
CRASHES = [
    ("MemoryCheck", "weak", "Cannot form weak reference to instance"),
    ("GcdCheck", "once", "dispatch_once"),
    ("GcdCheck", "target", "dispatch_sync called on queue"),
    ("LibcCheck", "unfair", "os_unfair_lock"),
]


RANGE = "*** Terminating app due to uncaught exception 'NSRangeException', reason: 'index 5 beyond bounds [0 .. 2]'"


# C++: the check's HOSTCHECK_CRASH, the exit status, what the log says (in this order) and what it does not.
THROWN = "terminating due to uncaught exception of type LibError: a reason that is too long for the string object itself"
ENDS = ["~thread_local", "atexit 2", "atexit from atexit", "atexit 1", "~app static 2", "~app static 1", "~inline variable", "~lib static"]
CXX = [
    ("return", 3, [*ENDS, "exit 3: the app's main returned"], "FAIL"),
    ("exit", 3, [*ENDS[1:], "exit 3: the app called exit"], "~thread_local"),
    ("throw", 134, ["CxxLib.dylib`_Z9lib_throw", "CxxCheck`main", f"exit 134: {THROWN}"], "~"),
    ("throw-int", 134, ["exit 134: terminating due to uncaught exception of type int"], "~"),
    ("throw-objc", 134, ["first throw call stack", "CxxCheck`_ZL10throw_objcv", "uncaught exception 'Name', reason: 'because'"], "~"),
    ("noexcept", 134, ["must_not_throw", f"exit 134: {THROWN}"], "caught\n"),
    ("queue", 134, ["CxxLib.dylib`_Z9lib_throw", f"exit 134: {THROWN}"], "~"),
    ("thread", 134, ["CxxLib.dylib`_Z9lib_throw", f"exit 134: {THROWN}"], "~"),
    ("handler", 134, ["own handler", "exit 134: native crash: Aborted"], "terminating"),
    ("verbose", 134, ["exit 134: the library gives up"], "~"),
]


def build():
    sys.path.insert(0, str(HERE.parent))
    import build as b
    app = DIR / "HostCheck.app"
    app.mkdir(parents=True, exist_ok=True)
    tbd = DIR / "host.tbd"
    names = sorted(b.host_symbols() | {"_OBJC_CLASS_$_NSObject", "_OBJC_METACLASS_$_NSObject", "_OBJC_CLASS_$_NSString",
                                       "___CFConstantStringClassReference",
                                       "_OBJC_CLASS_$_NSException", "_OBJC_METACLASS_$_NSException", "_OBJC_EHTYPE_$_NSException",
                                       # On iOS, but not here:
                                       "_OBJC_EHTYPE_$_AbsentException", "___gxx_personality_v0", "___cxa_allocate_exception", "___cxa_throw",
                                       "___cxa_begin_catch", "___cxa_end_catch", "__ZTIi", "__ZSt9terminatev"})
    tbd.write_text("--- !tapi-tbd\ntbd-version:     4\ntargets:         [ arm64-ios ]\ninstall-name:    '/usr/lib/libobjc.A.dylib'\n"
                   "exports:\n  - targets:         [ arm64-ios ]\n    symbols:         [ " + ", ".join(f"'{n}'" for n in names) + " ]\n...\n")
    cc = [b.tool("clang"), *b.MACHO, "-Wno-objc-root-class", "-Wno-objc-protocol-method-implementation", "-I", HERE.parent / "runtime"]
    link = [b.tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "15.0", "17.0", "-fixup_chains"]
    for cmd in ([*cc, "-fno-objc-arc", "-c", HERE / "host" / "MiniKit.m", "-o", DIR / "MiniKit.o"],
                [*cc, "-fobjc-arc", "-fobjc-arc-exceptions", "-c", HERE / "host" / "HostCheck.m", "-o", DIR / "HostCheck.o"],
                [*cc, "-c", HERE / "host" / "Cxx.cpp", "-o", DIR / "Cxx.o"],
                [*link, "-dylib", "-undefined", "dynamic_lookup", "-install_name", "/usr/lib/libobjc.A.dylib", "-o", DIR / "MiniKit.dylib", DIR / "MiniKit.o"],
                [*cc, "-fno-objc-arc", "-c", HERE / "host" / "Fixture.m", "-o", DIR / "Fixture.o"],
                [*link, "-dylib", "-undefined", "dynamic_lookup", "-install_name", "/usr/lib/libobjc.A.dylib", "-o", DIR / "FixtureKit.dylib", DIR / "MiniKit.o", DIR / "Fixture.o"],
                [*link, "-e", "_main", "-o", app / "HostCheck", DIR / "HostCheck.o", DIR / "Cxx.o", tbd]):
        subprocess.run([str(c) for c in cmd], check=True)
    for name in CHECKS:
        # What the host lacks is bound at launch, as for a real app: a gap, and a check that fails.
        src, obj, own = HERE / "host" / f"{name}.m", DIR / f"{name}.o", DIR / f"{name}.app"
        own.mkdir(parents=True, exist_ok=True)
        arc = "-fno-objc-arc" if b"APX_NO_ARC" in src.read_bytes() else "-fobjc-arc"
        for cmd in ([*cc, arc, "-c", src, "-o", obj], [*link, "-e", "_main", "-undefined", "dynamic_lookup", "-o", own / name, obj, DIR / "MiniKit.dylib"]):
            subprocess.run([str(c) for c in cmd], check=True)
        (own / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key>'
                                        f"<string>{name}</string><key>CFBundleIdentifier</key><string>dev.apksim.{name.lower()}</string></dict></plist>")
    build_cxx(b, cc, link)
    (app / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>Nested</key><dict><key>CFBundleExecutable</key>'
                                    "<string>wrong</string></dict><key>CFBundleExecutable</key><string>HostCheck</string>"
                                    "<key>CFBundleIdentifier</key><string>dev.apksim.hostcheck</string></dict></plist>")
    bare = DIR / "NoImports.app"  # a fixup table without a single name in it
    bare.mkdir(exist_ok=True)
    (bare / "main.c").write_text("int main(void) { return 5; }\n")
    subprocess.run([str(c) for c in [*cc, "-c", bare / "main.c", "-o", DIR / "bare.o"]], check=True)
    subprocess.run([str(c) for c in [*link, "-e", "_main", "-o", bare / "NoImports", DIR / "bare.o"]], check=True)
    (bare / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key><string>NoImports</string>'
                                     "<key>CFBundleIdentifier</key><string>dev.apksim.noimports</string></dict></plist>")
    build_siblings(cc, link)
    build_empty_symbol(b, cc, link)
    print(f"built {app}")


def build_siblings(cc, link):
    """Siblings.app, whose framework One finds Two beside it; and Outside.app, where Two is next to the bundle."""
    for name, path, status in (("Siblings", "@loader_path/../Two.framework/Two", 7),
                               ("Outside", "@loader_path/../../../Two", 8)):
        own = DIR / f"{name}.app"
        one = own / "Frameworks/One.framework/One"
        two = pathlib.Path(os.path.normpath(one.parent / path.split("/", 1)[1]))
        source = DIR / "siblings.c"
        for part, out, text, args in (
                ("two", two, f"int two(void) {{ return {status}; }}", ["-dylib", "-install_name", path]),
                ("one", one, "int two(void); int one(void) { return two(); }",
                 ["-dylib", "-install_name", "@rpath/One.framework/One", two]),
                ("main", own / name, "int one(void); int main(void) { return one(); }",
                 ["-e", "_main", "-rpath", "@executable_path/Frameworks", one])):
            out.parent.mkdir(parents=True, exist_ok=True)
            source.write_text(text + "\n")
            subprocess.run([str(c) for c in [*cc, "-c", source, "-o", DIR / f"{part}.o"]], check=True)
            subprocess.run([str(c) for c in [*link, *args, "-o", out, DIR / f"{part}.o"]], check=True)
        (own / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key>'
                                        f"<string>{name}</string><key>CFBundleIdentifier</key>"
                                        f"<string>dev.apksim.{name.lower()}</string></dict></plist>")


def build_empty_symbol(b, cc, link):
    """EmptySymbol.app: a symbol without code lies at the address of the function that catches, and its entry in the unwind table,
    which says that there is nothing to unwind, comes after that function's own. The order of the files decides that, and the order
    file where they lie. Compilers for Swift make such symbols."""
    own = DIR / "EmptySymbol.app"
    own.mkdir(parents=True, exist_ok=True)
    (DIR / "catches.m").write_text("""
@interface NSObject
+ (id)new;
@end
__attribute__((noinline)) void throws(void) { @throw [NSObject new]; }
__attribute__((noinline)) int catches(void) {
  @try { throws(); } @catch (id e) { return 9; }
  return 1;
}
int main(void) { return catches(); }
""")
    (DIR / "nothing.s").write_text(".text\n.p2align 2\n.globl _before, _nothing\n_before:\n  ret\n_nothing:\n.subsections_via_symbols\n")
    (DIR / "order.txt").write_text("_before\n_nothing\n_catches\n")
    for cmd in ([*cc, "-fobjc-arc", "-c", DIR / "catches.m", "-o", DIR / "catches.o"], [*cc, "-c", DIR / "nothing.s", "-o", DIR / "nothing.o"],
                [*link, "-e", "_main", "-undefined", "dynamic_lookup", "-order_file", DIR / "order.txt", "-o", own / "EmptySymbol",
                 DIR / "catches.o", DIR / "nothing.o", DIR / "MiniKit.dylib"]):
        subprocess.run([str(c) for c in cmd], check=True)
    at = {n: a for a, _, n in (x.split() for x in subprocess.run([str(b.tool("llvm-nm")), str(own / "EmptySymbol")], check=True, text=True, stdout=subprocess.PIPE).stdout.splitlines()
                               if len(x.split()) == 3)}
    if at["_nothing"] != at["_catches"]:
        sys.exit("tests/host.py: the linker laid out EmptySymbol in another way")
    (own / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key>'
                                    "<string>EmptySymbol</string><key>CFBundleIdentifier</key><string>dev.apksim.emptysymbol</string></dict></plist>")


def build_cxx(b, cc, link):
    """CxxCheck.app, with a dylib of its own; and CxxOldCheck.app, the same linked as older Xcodes did."""
    if not (OUT / "libc++.1.dylib").exists():
        b.build_cxx()
    absent = b.nm(OUT / "libc++.1.dylib", "--undefined-only") - b.host_symbols()
    if absent:
        sys.exit("tests/host.py: libc++ needs what the host does not define: " + " ".join(sorted(absent)))
    cxx = [cc[0], *b.cxx_flags(), *cc[1:], "-I", HERE / "host"]
    lib, old = DIR / "CxxLib.o", [a for a in link if a != "-fixup_chains"] + ["-no_fixup_chains"]
    subprocess.run([str(c) for c in [*cxx, "-fvisibility=hidden", "-c", HERE / "host" / "CxxLib.cpp", "-o", lib]], check=True)
    subprocess.run([str(c) for c in [*cxx, "-fobjc-arc", "-c", HERE / "host" / "CxxCheck.mm", "-o", DIR / "CxxCheck.o"]], check=True)
    for name, ld in (("CxxCheck", link), ("CxxOldCheck", old)):
        own = DIR / f"{name}.app"
        dylib = own / "Frameworks" / "CxxLib.dylib"
        dylib.parent.mkdir(parents=True, exist_ok=True)
        more = ["-undefined", "dynamic_lookup", OUT / "libc++.1.dylib"]
        for cmd in ([*ld, "-dylib", "-install_name", "@rpath/CxxLib.dylib", "-o", dylib, lib, *more],
                    [*ld, "-e", "_main", "-rpath", "@executable_path/Frameworks", "-o", own / "CxxCheck", DIR / "CxxCheck.o", dylib, *more, DIR / "MiniKit.dylib"]):
            subprocess.run([str(c) for c in cmd], check=True)
        (own / "Info.plist").write_text('<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleExecutable</key>'
                                        f"<string>CxxCheck</string><key>CFBundleIdentifier</key><string>dev.apksim.{name.lower()}</string></dict></plist>")


def in_order(text, wants):
    at = 0
    for w in wants:
        at = text.find(w, at) + 1
        if not at:
            return False
    return True


STATE = tempfile.TemporaryDirectory(prefix="apksim-ios-")  # the checks expect no data of an earlier run


def launch(*args, app=DIR / "HostCheck.app", **env):
    r = subprocess.run([OUT / "apksim-ios-linux", "--timeout", "300", *args, app], text=True, errors="replace",
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env={**os.environ, "APKSIM_IOS_KIT": str(DIR / "MiniKit.dylib"), "APKSIM_STATE": STATE.name, **env})
    return r.returncode, r.stdout


def run():
    bad = 0

    def check(what, ok, text):
        nonlocal bad
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            bad += 1
            print(text)

    rc, text = launch()
    check("runtime, exceptions, GCD and C library", rc == 0 and " 0 failed" in text and "exit 0: the app called exit" in text, f"status {rc}\n{text}")
    if "-v" in sys.argv:
        print(text)
    for name in CHECKS:
        overwrite_freed = {"MALLOC_PERTURB_": "165"} if name == "StressCheck" else {}
        rc, text = launch(app=DIR / f"{name}.app", **overwrite_freed)
        gaps = [x for x in re.findall(r"gap: (.*)", text) if x not in REFUSED]
        check(name, rc == 0 and " 0 failed" in text and not gaps, f"status {rc}\n{text}")
    for name, kind, wants in CRASHES:
        rc, text = launch(app=DIR / f"{name}.app", HOSTCHECK_CRASH=kind)
        check(f"{name}: {kind}", rc == 134 and wants in text, f"status {rc}, wanted 134 and {wants}\n{text}")
    for kind, status, wants in (("null", 134, ["native crash: Segmentation fault in HostCheck`main", "#1"]),
                                ("deep", 134, ["native crash: stack overflow", "HostCheck`deeper", " more\n", "HostCheck`begin_deep"]),
                                ("selector", 0, ["gap: -[Doc neverHeardOf]", "known gaps in this run"]),
                                ("assert", 134, ["Assertion failed: (0 == 1), function main, file HostCheck.m, line 1."]),
                                ("sync", 134, ["dispatch_sync called on queue"]),
                                ("throw", 134, ["handler got NSRangeException\n", RANGE, "HostCheck`throw_range", "HostCheck`main"]),
                                ("throw-finally", 134, ["finally ran\n", "first throw call stack", RANGE, "HostCheck`throw_range"]),
                                ("throw-queue", 134, [RANGE, "HostCheck`throw_range"]),
                                ("throw-cleanup", 134, ["uncaught exception of class 'Plain'", "HostCheck`-[Bomb dealloc]"]),
                                ("throw-thread", 134, ["uncaught exception of class 'Plain'", "HostCheck`throw_plain"]),
                                ("hang", 124, ["the main thread is busy at:", "HostCheck`main", "exit 124: --timeout 1 reached with the main thread busy"])):
        rc, text = launch(*(["--timeout", "1"] if kind == "hang" else []), HOSTCHECK_CRASH=kind)
        check(kind, rc == status and all(w in text for w in wants), f"status {rc}, wanted {status} and {wants}\n{text}")
    rc, text = launch(app=DIR / "LibcCheck.app", HOSTCHECK_CRASH="errx")
    check("errx", rc == 3 and "LibcCheck: no way\n" in text and "atexit ran" in text, f"status {rc}\n{text}")
    for name in ("CxxCheck", "CxxOldCheck"):
        rc, text = launch(app=DIR / f"{name}.app")
        check(name, rc == 0 and " 0 failed" in text and "gap:" not in text, f"status {rc}\n{text}")
    for kind, status, wants, never in CXX:
        rc, text = launch(app=DIR / "CxxCheck.app", HOSTCHECK_CRASH=kind)
        check(f"C++: {kind}", rc == status and in_order(text, wants) and never not in text, f"status {rc}, wanted {status}, {wants} and not {never!r}\n{text}")
    rc, text = launch(app=DIR / "NoImports.app")
    check("an app that imports nothing", rc == 5, f"status {rc}\n{text}")
    rc, text = launch(app=DIR / "EmptySymbol.app")
    check("an exception for a function that shares its address with an empty symbol", rc == 9, f"status {rc}\n{text}")
    rc, text = launch(app=DIR / "Siblings.app")
    check("a framework that needs the one beside it", rc == 7, f"status {rc}\n{text}")
    rc, text = launch(app=DIR / "Outside.app")
    refused = "One needs @loader_path/../../../Two, which is not in the app's bundle"
    check("a framework that needs a library outside the bundle", rc == 1 and refused in text, f"status {rc}\n{text}")
    rc, text = launch(app=DIR / "CxxCheck.app", APKSIM_IOS_CXX="/nowhere/libc++.1.dylib")
    check("C++ without the library", rc == 1 and "needs the C++ library, and this installation of the runner has no /nowhere/libc++.1.dylib" in text, f"status {rc}\n{text}")
    rc, text = launch(APKSIM_IOS_CXX="/nowhere/libc++.1.dylib")
    check("no C++ library for an app without C++", rc == 0, f"status {rc}\n{text}")
    for name, throws in (("DemoApp", 30), ("MultiScreenApp", 50)):
        rc, text = launch(app=HERE.parent / "fixtures" / f"{name}.ipa", APKSIM_IOS_KIT=str(DIR / "FixtureKit.dylib"))
        m = re.search(r"fixture: (\d+) exceptions, \d+ methods returned, 0 lost a register", text)
        check(f"exceptions through {name}, built by Xcode" + (f" ({m[0]})" if m else ""), rc == 0 and m and int(m[1]) >= throws, f"status {rc}\n{text}")
    sys.exit(1 if bad else 0)


{"build": build, "run": run}[sys.argv[1] if len(sys.argv) > 1 else "run"]()
