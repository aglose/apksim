#!/usr/bin/env python3
"""Runs the Swift project's own tests of its library and runtime in the Linux iOS runner.

  tests/swift_suite.py [-j N] [-v] [-o FILE] [PATTERN...]    default: all in the FOLDERS below, but not the variants for each kind of collection

They are those of swift/fetch.py's sources whose RUN lines build programs and libraries with Swift, run them and compare what they
print with CHECK lines: this script does what those lines ask for, with each program as an app without a window. StdlibUnittest, which many use, is
compiled from the same sources; it runs all of a file's tests in one process, and after a test that has to crash the app is started
again for those that follow.
A test that this SDK or compiler cannot build is counted apart. Known failures and those known not to build, with reasons:
tests/swift_suite.txt. Any other makes the run fail, and so does one of them that behaves in another way than it says.
Build first: build.py host frameworks, and swift/build.py.
"""
import argparse
import collections
import concurrent.futures
import importlib.util
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
DEPLOYMENT = "26.0"
FOLDERS = ["test/Interpreter", "test/stdlib", "test/Concurrency/Runtime", "test/Casting", "validation-test/Runtime", "validation-test/stdlib"]


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


swift = load(ROOT / "swift" / "build.py", "swift_build")
b, OUT = swift.b, swift.OUT / "suite"
RUNNER = b.OUT / "apksim-ios-linux"


# ---- A small FileCheck: what these files use of it ----
class Mismatch(Exception):
    pass


def check_regex(expr):
    # FileCheck uses POSIX ERE. Inside a bracket expression backslash is
    # literal, including immediately before the closing bracket.
    return re.sub(r"\\.|\[\^?\]?[^\]]*\]", lambda m: m[0].replace("\\", "\\\\") if m[0][0] == "[" else m[0], expr)


def pattern(text, names):
    out, at = "", 0
    for m in re.finditer(r"\{\{(.*?)\}\}|\[\[(\w+)(?::(.*?))?\]\](?!\])", text):
        out += re.sub(r"(\\ )+", r"[ \\t]+", re.escape(text[at:m.start()]))
        if m[1] is not None:
            out += f"(?:{check_regex(m[1])})"
        elif m[3] is not None:
            out += f"(?P<{m[2]}>{check_regex(m[3])})"
        else:
            out += re.escape(names[m[2]]) if m[2] in names else f"(?P={m[2]})"
        at = m.end()
    return out + re.sub(r"(\\ )+", r"[ \\t]+", re.escape(text[at:]))


def file_check(source, output, prefixes, names=()):
    checks = []
    for number, line in enumerate(source.splitlines(), 1):
        line = re.sub(r"\[\[#? ?@LINE ?([+-] ?\d+)?\]\]", lambda m: str(number + int((m[1] or "0").replace(" ", ""))), line)
        m = re.search(r"\b(" + "|".join(map(re.escape, prefixes)) + r")(-NEXT|-SAME|-NOT|-DAG|-LABEL|-EMPTY|-COUNT-\d+)?:(.*)", line)
        if m and "COM:" not in line:
            checks.append((m[2] or "", m[3].strip(), line.strip()))
    if not checks:
        raise Mismatch("no CHECK lines")
    names, at, nots, dag_start, dag_end = dict(names), 0, [], None, 0

    def find(text, start, end=None):
        try:
            m = re.compile(pattern(text, names), re.M).search(output, start, len(output) if end is None else end)
        except re.error as e:
            raise Mismatch(f"{text}: {e}")
        if m:
            names.update({k: v for k, v in m.groupdict().items() if v is not None})
        return m

    for kind, text, line in checks:
        if kind == "-NOT":
            nots.append((text, line))
            continue
        if kind == "-DAG":
            start = at if dag_start is None else dag_start
            m = find(text, start)
            if not m:
                raise Mismatch(line)
            dag_start, dag_end = start, max(dag_end, m.end())
            continue
        if dag_start is not None:
            at, dag_start, dag_end = dag_end, None, 0
        if kind == "-EMPTY":
            m = re.compile(r"\n(?=\n|$)").search(output, at)
            m = m if m and m.start() == output.find("\n", at) else None
        elif kind.startswith("-COUNT"):
            for _ in range(int(kind[7:])):
                m = find(text, at)
                if not m:
                    raise Mismatch(line)
                at = m.end()
        else:
            m = find(text, at)
            gap = output[at:m.start()] if m else ""
            if kind == "-NEXT" and m and gap.count("\n") != (1 if at else gap.count("\n")) or kind == "-SAME" and "\n" in gap:
                m = None
        if not m:
            raise Mismatch(line + "\n      there: " + output[at:at + 200].strip().replace("\n", "\n             "))
        for t, not_line in nots:
            if find(t, at, m.start()):
                raise Mismatch(not_line)
        nots, at = [], m.end()
    for t, not_line in nots:
        if find(t, dag_end or at):
            raise Mismatch(not_line)


# ---- The tests: their RUN lines, for the few commands that these use ----
class Other(Exception):
    """This is not a test for this script, because..."""


Command = collections.namedtuple("Command", "env crash words both check")
MACRO = re.compile(r"%(?:empty-directory|target-library-name|target-rpath|target-build-swift-dylib|target-run-(?:simple|stdlib)-swift(?:gyb)?)\(")


def words_of(text):
    """The words of a command; one with a parenthesis, as %target-rpath(a b), is one."""
    out, at = [], 0
    while at < len(text):
        if text[at].isspace():
            at += 1
            continue
        start, depth, quote = at, 0, ""
        while at < len(text) and (depth or quote or not text[at].isspace()):
            c = text[at]
            quote = ("" if c == quote else quote) if quote else c if c in "'\"" else ""
            depth += (c == "(" and (depth > 0 or bool(MACRO.search(text[start:at + 1])))) - (c == ")" and depth > 0)
            at += 1
        out.append(text[start:at].replace("'", "").replace('"', ""))
    return out


def commands(path, root):
    source = path.read_text(errors="replace")
    text = re.sub(r"\\\n\s*//\s*(?:RUN:)?", " ", source)
    runs = [r.strip() for r in re.findall(r"RUN:(.*)", text)]
    need, not_for = (" ".join(re.findall(rf"(?:{k}): *(.*)", source)) for k in ("REQUIRES", "UNSUPPORTED|XFAIL"))
    if re.search(r"OS=(?!ios)|swift_swift_parser|asserts|rdar|long_test|stress_test|synchronization_backdeploy|remote_mirror|leak-checker|swift_task_debug_log|swift_stdlib_debug_preconditions_in_release|lto|asan|tsan|PTRSIZE=32|embedded|stdlib_static_print",
                 need) and "OS=ios" not in need:
        raise Other("is for another system: " + need)
    if re.search(r"\*|OS=ios\b|CPU=arm64\b|objc_interop|device_run|executable_test", not_for):
        raise Other("is not for iOS: " + not_for)
    if not any("%target-run" in r for r in runs):
        raise Other("runs nothing")
    if re.search(r"CHECK\S*: stderr>>>", source):
        raise Other("reads what a second process says")  # here each test runs in the app itself
    out = []
    for line in (c.strip() for r in runs for c in r.split("&&")):
        env, crash, check = {}, False, None
        line, _, rest = line.partition("|")
        if rest:
            check = words_of(rest)
            if check[0] not in ("%FileCheck", "%raw-FileCheck"):
                raise Other(f"uses {check[0]}")
        both = "2>&1" in line
        words = words_of(line.replace("2>&1", ""))
        while words:
            if words[0] == "env":
                words.pop(0)
            elif words[0] == "not" or words[0] == "--crash":
                crash = True
                words.pop(0)
            elif m := re.fullmatch(r"(?:%env-)?([A-Z_]+)=(.*)", words[0]):
                env[m[1]] = m[2]
                words.pop(0)
            elif words[0].startswith("%line-directive"):
                words = words[words.index("--") + 1:]
            else:
                break
        if any(w in (">", ">>", "<", "2>", ";") or w.startswith(">") for w in words):
            raise Other("uses files of output")
        if words and words[0] not in ("%target-codesign", ":"):
            out.append(Command(env, crash, words, both, check))
    return source, out


class Suite:
    def __init__(self):
        self.build = swift.Build()
        # Match the deployment target in the compiler, linker and bundle. The
        # runner uses the latter for version checks inside the Swift libraries.
        self.flags = [*self.build.available(), "-disable-availability-checking", "-suppress-warnings", "-target", f"arm64-apple-ios{DEPLOYMENT}"]
        OUT.mkdir(parents=True, exist_ok=True)
        self.unittest = self.unit()

    def unit(self):
        """StdlibUnittest and what it uses: their objects."""
        private, out = self.build.src / "stdlib" / "private", OUT / "unittest"
        own = out / "StdlibUnittest.swift"
        text = (private / "StdlibUnittest" / "StdlibUnittest.swift").read_text()
        old = "var runTestsInProcess: Bool = !platformSupportsChildProcesses"
        if text.count(old) != 2:
            sys.exit("swift_suite.py: StdlibUnittest is not as expected")
        text = text.replace(old, "var runTestsInProcess: Bool = true").replace("internal import var Darwin.errno\n", "")
        text = text.replace('NSDictionary(contentsOfFile: "/System/Library/CoreServices/SystemVersion.plist")?[propertyName] as? String', "ProcessInfo.processInfo.operatingSystemVersionString.split(separator: \" \").dropFirst().first.map(String.init)")
        # $SUITE_DONE tests ran before the app was started again.
        text = text.replace('    print("[ RUN ', '    if suiteDone > 0 { suiteDone -= 1; return .pass }\n    print("[ RUN ')
        text += "\nnonisolated(unsafe) var suiteDone = getenv(\"SUITE_DONE\").flatMap { Int(String(cString: $0)) } ?? 0\n"
        self.build.write(own, re.sub(r"(func _childProcess(?:Async)?\(\) (?:async )?\{\n).*?\n\}\n", r"\1}\n", text, flags=re.S))
        # What Darwin's overlay for Swift adds to its headers, as long as the SDK here has none.
        extra = self.build.write(out / "Darwin.swift", """@_silgen_name("__error") func errnoPlace() -> UnsafeMutablePointer<Int32>
var errno: Int32 { get { errnoPlace().pointee } set { errnoPlace().pointee = newValue } }
""")
        # An app cannot start other processes, so there is none to watch.
        alone = self.build.write(out / "Subprocess.swift", """import Darwin
public enum ProcessTerminationStatus: CustomStringConvertible { case exit(Int), signal(Int); public var description: String { "" } }
public func spawnChild(_ args: [String]) -> (pid: pid_t, stdinFD: CInt, stdoutFD: CInt, stderrFD: CInt) { fatalError("no child processes") }
public func posixWaitpid(_ pid: pid_t) -> ProcessTerminationStatus { fatalError("no child processes") }
""")
        objects = {}
        for name in ("SwiftPrivate", "SwiftPrivateThreadExtras", "SwiftPrivateLibcExtras", "StdlibUnittest", "StdlibCollectionUnittest", "StdlibUnicodeUnittest", "StdlibUnittestFoundationExtras"):
            folder = private / name
            sources = [{own.name: own, alone.name: alone}.get(p.name, p) for p in sorted(folder.glob("*.swift"))]
            sources += [self.build.gyb(p) for p in sorted(folder.glob("*.gyb"))]
            sources += [extra] if name != "SwiftPrivate" and not (swift.MODULES / "Darwin.swiftmodule").exists() else []
            objects[name] = [self.build.app(name, sources, out, [*self.flags, "-O", *(["-parse-stdlib"] if name == "SwiftPrivate" else []), "-parse-as-library", "-disable-access-control", "-enable-experimental-feature",
                                                               "Lifetimes", "-D", "SWIFT_ENABLE_REFLECTION", "-D", "SWIFT_ENABLE_EXPERIMENTAL_CONCURRENCY", "-disable-objc-attr-requires-foundation-module"])]
            objects[name] += self.build.native(f"suite-{name}", [*folder.glob("*.cpp"), *folder.glob("*.mm")])
        return objects

    def run(self, path, root):
        start, name = time.time(), str(path.relative_to(root))
        work = OUT / "work" / re.sub(r"\W", "_", name)
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(parents=True)
        try:
            Script(self, path, root, work).run()
        except (OSError, LookupError, ValueError) as e:
            return "FAIL", f"this script: {e!r}", time.time() - start
        except (Other, Unbuilt, Mismatch) as e:
            if not isinstance(e, Mismatch):
                shutil.rmtree(work, ignore_errors=True)
            return {Other: "-", Unbuilt: "unbuilt", Mismatch: "FAIL"}[type(e)], str(e), time.time() - start
        shutil.rmtree(work, ignore_errors=True)
        return "PASS", "", time.time() - start


class Unbuilt(Exception):
    pass


WITH_ONE = {"-swift-version", "-I", "-D", "-Xcc", "-Xllvm", "-enable-experimental-feature", "-enable-upcoming-feature", "-assert-config", "-package-name", "-module-link-name", "-define-availability",
            "-import-objc-header", "-F", "-access-notes-path", "-plugin-path", "-load-plugin-library", "-load-plugin-executable", "-external-plugin-path", "-module-alias", "-public-autolink-library"}
DROP_ONE = {"-module-cache-path", "-target", "-sdk", "-num-threads", "-target-variant", "-tools-directory", "-j", "-emit-module-interface-path", "-emit-objc-header-path", "-working-directory", "-runtime-compatibility-version"}
DROP = {"-disable-bridging-pch", "-emit-executable", "-emit-module-interface", "-v", "-Xlinker", "-enable-batch-mode", "-incremental", "-lswiftCore", "-lswift_Concurrency", "-lswiftObjectiveC", "-sil-verify-all", "-gnone", "-lc++", "-static-stdlib"}


class Script:
    def __init__(self, suite, path, root, work):
        self.suite, self.build, self.path, self.work = suite, suite.build, path, work
        self.source, self.commands = commands(path, root)

    def expand(self, word):
        word = re.sub(r"%target-library-name\(([^)]*)\)", r"lib\1.dylib", word)
        word = re.sub(r"%\{?target-(?:pic-)?(?:cpu-apple|swift-[\d.]+|triple|future|next|stable)[\w.-]*\}?", f"arm64-apple-ios{DEPLOYMENT}", word)
        word = re.sub(r"%target-cpu", "arm64", re.sub(r"%target-ptrsize", "64", word))
        word = re.sub(r"%/?([sSt])(?![a-zA-Z{(])", lambda m: str({"s": self.path, "S": self.path.parent, "t": self.work / "t"}[m[1]]), word)
        if m := re.search(r"%[\w{-]+", word):
            raise Other(f"uses {m[0]}")
        return word

    def run(self):
        for c in self.commands:
            head, args = c.words[0], c.words[1:]
            macro = re.fullmatch(r"(%[\w-]+)\((.*)\)", head, re.S)
            inner = macro[2] if macro else ""
            head = macro[1] if macro else head
            if head == "%empty-directory":
                shutil.rmtree(self.expand(inner), ignore_errors=True)
                pathlib.Path(self.expand(inner)).mkdir(parents=True)
            elif head in ("mkdir", "rm"):
                for w in args:
                    if head == "mkdir" and w != "-p":
                        pathlib.Path(self.expand(w)).mkdir(parents=True, exist_ok=True)
            elif head == "split-file" or head == "%{python}" and args[0].endswith("split_file.py"):
                self.split(self.path, pathlib.Path(self.expand(args[1] if head == "split-file" else args[args.index("-o") + 1])))
            elif head in ("%target-build-swift", "%target-swiftc_driver"):
                self.compile(args)
            elif head == "%target-build-swift-dylib":
                self.compile(["-emit-library", "-o", inner, *args])
            elif head in ("%target-clang", "%clang"):
                self.clang(args)
            elif head == "%gyb":
                self.template(pathlib.Path(self.expand(args[0])), pathlib.Path(self.expand(args[args.index("-o") + 1])))
            elif re.fullmatch(r"%target-run-(simple|stdlib)-swift(gyb)?", head):
                source = "%s"
                if head.endswith("gyb"):
                    source = str(self.work / "t" / "main.swift")
                    self.template(self.path, pathlib.Path(source))
                self.compile([*words_of(inner), source, "-o", "%t-simple/a.out", "-module-name", "main"])
                self.start(c, ["%t-simple/a.out", *args])
            elif head == "%target-run":
                self.start(c, args)
            else:
                raise Other(f"uses {head}")

    def split(self, path, out):
        out.mkdir(parents=True, exist_ok=True)
        parts = re.split(r"^(?://|#)\s*(?:---|BEGIN) *(\S+)\s*\n", path.read_text(), flags=re.M)
        for name, text in zip(parts[1::2], parts[2::2]):
            (out / name).parent.mkdir(parents=True, exist_ok=True)
            (out / name).write_text(text)

    def template(self, path, out):
        out.parent.mkdir(parents=True, exist_ok=True)
        rc, text = b.run([sys.executable, "-B", self.build.src / "utils" / "gyb.py", "-DCMAKE_SIZEOF_VOID_P=8", "--line-directive=", "-o", out, path])
        if rc:
            raise Unbuilt("gyb: " + text.strip().splitlines()[-1])

    def clang(self, args):
        words, flags, source, out = [self.expand(a) for a in args if not a.startswith("%target-rpath") and a not in ("%target-cc-options", "-lobjc", "-fmodules")], [], None, None
        while words:
            w = words.pop(0)
            if w == "-o":
                out = words.pop(0)
            elif w in ("-target", "-isysroot"):
                words.pop(0)
            elif re.search(r"\.(m|c|mm|cpp)$", w):
                source = pathlib.Path(w)
            elif w in ("-dynamiclib", "-shared") or not w.startswith("-") and flags[-1:] != ["-I"]:
                raise Other("links with clang")
            elif w != "-c":
                flags.append(w)
        cxx = source.suffix in (".mm", ".cpp")
        rc, text = b.run([self.build.tools / "bin" / "clang", *(b.cxx_flags("c++17") if cxx else []), *self.build.c_flags("suite"), *flags, "-c", source, "-o", out])
        self.need(rc, text)

    def need(self, rc, text):
        if rc:
            said = [line.split("error: ")[-1] for line in text.splitlines() if "error: " in line and "ambiguous implicit" not in line]
            raise Unbuilt((said or [text.strip()[:200] or "?"])[0])

    def compile(self, args):
        words = [self.expand(w) for w in args if not w.startswith(("%target-rpath", "%import-", "-Wl,-rpath"))]
        flags, sources, objects, link, folders = [], [], [], [], []
        out = module = path = None
        library = only = want = False
        while words:
            w = words.pop(0)
            if w == "-Xfrontend":
                w = words.pop(0)
                if w in WITH_ONE:
                    del words[:words[0] == "-Xfrontend"]
            if w == "-o":
                out = pathlib.Path(words.pop(0))
            elif w == "-module-name":
                module = words.pop(0)
            elif w == "-emit-module-path":
                want, path = True, pathlib.Path(words.pop(0))
            elif w == "-emit-module":
                want = True
            elif w == "-emit-library":
                library = True
            elif w == "-c":
                only = True
            elif w == "-static":
                raise Other("makes a static library")
            elif w in ("-L", "-l"):
                link += [w + words.pop(0)]
            elif w == "-framework":  # sdk.tbd has them all
                words.pop(0)
            elif w == "-Xlinker":
                w = words.pop(0)
                if w.endswith((".o", ".a", ".dylib")):
                    objects.append(w)
                elif w in ("-install_name", "-rpath", "-add_ast_path"):
                    words[:2] = []
            elif w in WITH_ONE:
                flags += [w, words.pop(0)]
            elif w in DROP_ONE:
                words.pop(0)
            elif w.startswith(("-L", "-l")):
                link += [w] if w not in DROP else []
            elif w.endswith((".o", ".a", ".dylib")):
                objects.append(w)
            elif not w.startswith("-"):
                sources.append(w)
            elif w not in DROP:
                flags.append(w)
        out = out or self.work / "main"
        stem = pathlib.PurePath(re.sub(r"^lib(?=.*\.dylib$)", "", out.name)).stem  # "a.O.out" is "a.O", which is no name: "main", as with the driver
        module = module or (stem if re.fullmatch(r"[A-Za-z_]\w*", stem) else "main")
        if want and not path:
            path = out.parent / f"{module}.swiftmodule"
        if path and path.is_dir():
            path = path / f"{module}.swiftmodule"
        obj = out if only else pathlib.Path(f"{out}.swift.o")
        script = not library and not only and len(sources) == 1 or any(s.endswith("/main.swift") for s in sources)
        out.parent.mkdir(parents=True, exist_ok=True)
        text = "".join(pathlib.Path(s).read_text(errors="replace") for s in sources if pathlib.Path(s).exists())
        if sources:
            self.need(*b.run([self.build.tools / "bin" / "swift-frontend", "-frontend", "-c", *([] if any(f.startswith("-O") for f in flags) else ["-Onone"]), "-wmo", "-module-name", module,
                              *(["-swift-version", "4"] if "-swift-version" not in flags else []), "-enable-objc-interop", *self.build.where(), "-I", swift.MODULES, "-I", OUT / "unittest", "-I",
                              self.build.shims, "-runtime-compatibility-version", "none", "-disable-autolinking-runtime-compatibility-dynamic-replacements",
                              "-disable-autolinking-runtime-compatibility-concurrency", *([] if script or "-parse-as-library" in flags else ["-parse-as-library"]), *self.suite.flags, *flags,
                              *(["-emit-module-path", path] if path else []), "-o", obj, *sources]))
            objects.insert(0, obj)
        if only or want and not library and not args.count("-o"):
            return
        used = [m for m in re.findall(r"^\s*(?:@testable )?(?:internal |private )?import (\w+)", text, re.M) if m in self.suite.unittest]
        order = list(self.suite.unittest)  # each uses the ones before it, but the last three not each other
        unittest = [o for n in order if used and (order.index(n) < 4 or n in used) for o in self.suite.unittest[n]]
        kind = ["-dylib", "-install_name", f"@rpath/{out.name}"] if library else ["-e", "_main"]
        rc, said = b.run([b.tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", DEPLOYMENT, DEPLOYMENT, "-ObjC", "-fixup_chains", *kind, "-rpath", "@executable_path", "-o", out,
                          *objects, *unittest, *link, "-L", swift.LIB, b.OUT / "libc++.1.dylib", b.OUT / "sdk.tbd"])
        if rc:
            raise Unbuilt("link: " + (re.findall(r"error: (.*)", said) or [said])[0])

    def start(self, c, args):
        args = [self.expand(a) for a in args if not a.startswith("%import-")]
        if "import StdlibUnicodeUnittest" in self.source and len(args) > 1:
            args.insert(1, args[1])  # it takes its files from the second on
        app, limit = self.work / "main.app", 60 * float(os.environ.get("APKSIM_TEST_SLOW", "1"))
        shutil.rmtree(app, ignore_errors=True)
        app.mkdir()
        shutil.copyfile(args[0], app / "main")
        for lib in {p for d in {pathlib.Path(a).parent for a in args} for p in d.glob("*.dylib")}:
            shutil.copyfile(lib, app / lib.name)
        with (app / "Info.plist").open("wb") as f:
            plistlib.dump({"CFBundleExecutable": "main", "CFBundleIdentifier": "dev.apksim.suite", "CFBundleName": "main", "CFBundlePackageType": "APPL", "MinimumOSVersion": DEPLOYMENT}, f)
        with tempfile.TemporaryDirectory(prefix="apksim-suite-") as state:
            said, errors, done, earlier = "", "", 0, []
            while True:
                try:
                    r = subprocess.run([RUNNER, "--state", state, "--fresh", "--timeout", str(int(limit)), app, *(["--", *args[1:]] if args[1:] else [])], stdout=subprocess.PIPE,
                                       stderr=subprocess.STDOUT if c.both else subprocess.PIPE, timeout=limit + 30, env={**os.environ, "SWIFT_DETERMINISTIC_HASHING": "1", **c.env, "SUITE_DONE": str(done)})
                except subprocess.TimeoutExpired:
                    raise Mismatch("did not end")
                out, err = r.stdout.decode(errors="replace"), (r.stderr or b"").decode(errors="replace")
                said, errors = said + out, errors + err
                earlier += failures(out)
                last = out.rfind("[ RUN      ]")
                # A crash that was announced, or a TestSuite that ends the process at its end, as something in it failed: there may be others.
                if r.returncode != 134 or last < 0 or not any(x in out[last:] for x in (";expectCrash;false", "(XFAIL: ", ": Some tests failed, aborting")):
                    earlier = earlier if done else must_crash(out)  # what this process alone has seen is in its status
                    break
                done += out.count("[ RUN      ]")
        (self.work / "output.txt").write_text(said + "\n---- stderr\n" + errors)
        if bool(r.returncode or earlier) != c.crash:
            raise Mismatch(f"status {r.returncode}: " + "; ".join(dict.fromkeys([*earlier, *failures(out), *re.findall(r"^\[apksim\] exit \d+: (.*)", out + "\n" + err, re.M)]))[:300])
        if c.check:
            prefixes, names, sources, more = [], {}, [], list(c.check[1:])
            while more:
                w = more.pop(0)
                if m := re.fullmatch(r"--?check-prefix(?:es)?(?:=(\S+))?", w):
                    prefixes += (m[1] or more.pop(0)).split(",")
                elif m := re.fullmatch(r"-D(\w+)=(.*)", w):
                    names[m[1]] = self.expand(m[2])
                elif w in ("--dump-input", "-dump-input"):
                    more.pop(0)
                elif re.match(r"--?(implicit-check-not|match-full-lines|strict-whitespace)", w):
                    raise Other(f"uses {w} of FileCheck")
                elif not w.startswith("-"):
                    sources.append(self.expand(w))
            file_check(pathlib.Path(sources[0]).read_text(errors="replace"), said, prefixes or ["CHECK"], names)


def must_crash(out):
    """The tests of StdlibUnittest that said that they would crash, and did not: in one process it does not notice."""
    return [f"{m[1]} did not crash" for part in out.split("[ RUN      ] ")[1:] if ";expectCrash;" in part and (m := re.search(r"^\[       OK \] (.*)", part, re.M))]


def failures(out):
    """What failed in one run of a StdlibUnittest app, which may have been started again after it."""
    # One that is known to fail, and that does so by not crashing, is told as a surprise.
    surprises = [m[1] for part in out.split("[ RUN      ] ")[1:] if ";expectCrash;" not in part and (m := re.search(r"^\[   UXPASS \] (.*)", part, re.M))]
    return re.findall(r"^\[     FAIL \] (.*)", out, re.M) + surprises + must_crash(out)


def expected():
    """{the name of a test: what comes of it ("FAIL" or "unbuilt")}, of those that do not pass"""
    out = {}
    for line in (HERE / "swift_suite.txt").read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            word = line.split()
            out[word[word[0] == "unbuilt"]] = "unbuilt" if word[0] == "unbuilt" else "FAIL"
    return out


def judge(result, why, want):
    """(what to call the result, why, is it as expected?); `want` is None for a test that is to pass or is not for this script"""
    if want is None:
        return result, why, result in ("PASS", "-")
    if result == want:
        return "known" if want == "FAIL" else result, why, True
    return result, (why + "\n    " if why else "") + f"tests/swift_suite.txt says {want}: " + ("take it out there" if result == "PASS" else "correct it there"), False


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("-j", type=int, default=b.JOBS)
    p.add_argument("-v", action="store_true", help="also list the tests that pass, are not built, or are not for this script")
    p.add_argument("-o", type=pathlib.Path, help="write every result into this file")
    p.add_argument("patterns", nargs="*")
    a = p.parse_args()
    suite, known = Suite(), expected()
    root = suite.build.src
    if not (root / FOLDERS[0]).is_dir():
        sys.exit(f"swift_suite.py: {root} has no {FOLDERS[0]}: fetch the sources again (swift/fetch.py)")
    files = [f for d in FOLDERS for f in sorted((root / d).rglob("*.swift*"), key=str) if f.suffix in (".swift", ".gyb") and "Inputs" not in f.parts and "RUN:" in f.read_text(errors="replace")]
    if not a.patterns:  # some hundred of one kind, up to minutes each
        files = [f for f in files if not re.search(r"validation-test/stdlib/(Collection|Slice|Array|FixedPointConversion)/", str(f))]
    else:
        files = [f for f in files if any(re.search(x, str(f.relative_to(root))) for x in a.patterns)]
    count, lines, bad = collections.Counter(), [], 0
    with concurrent.futures.ThreadPoolExecutor(a.j) as pool:
        for f, (result, why, seconds) in zip(files, pool.map(lambda f: suite.run(f, root), files)):
            name = str(f.relative_to(root))
            result, why, good = judge(result, why, known.pop(name, None))
            bad += not good
            count[result] += 1
            line = f"{result:7} {name}  ({seconds:.1f} s)" + (f"\n    {why}" if why else "")
            lines.append(line)
            if a.v or not good:
                print(line, flush=True)
    for name in known if not a.patterns else ():
        print(f"gone    {name}: tests/swift_suite.txt has it, and there is no such test")
        bad += 1
    count["not for this script"] = count.pop("-", 0)
    print(", ".join(f"{n} {k}" for k, n in sorted(count.items())) + (f"; {bad} not as expected" if bad else ""))
    if a.o:
        a.o.write_text("\n".join(lines) + "\n")
    sys.exit(bool(bad))


if __name__ == "__main__":
    main()
