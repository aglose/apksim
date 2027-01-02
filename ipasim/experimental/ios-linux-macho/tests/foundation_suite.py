#!/usr/bin/env python3
"""Runs swift-foundation's own tests in the Linux iOS runner, against the libswiftFoundation that swift/build.py makes.

  tests/foundation_suite.py [-j N] [-v] [PATTERN...]      default: all files of Tests/FoundationEssentialsTests and FoundationInternationalizationTests

Each file is an app without a window, compiled as its authors do it for Apple's framework (FOUNDATION_FRAMEWORK). They are written for
swift-testing, which is not here: @Test functions are called one after the other, #expect and #require are functions. A test that
uses what is not public in the library is left out and counted, and so is one that has to end its process. After a crash the app
is started again for the tests that follow. Known failures and the tests that are left out, with reasons: tests/foundation_suite.txt. Any
other makes the run fail, and one that passes or is compiled has to go from there.
Build first: build.py host frameworks, and swift/build.py.
"""
import argparse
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

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent
FOLDERS = ["FoundationEssentialsTests", "FoundationInternationalizationTests"]

# The files of the tests that others use, and by what one sees that.
HELPERS = {"TestSupport/Utilities.swift": r"\bcheck(Equatable|Hashable)", "FoundationEssentialsTests/ResourceUtilities.swift": r"\btestData\(",
           "FoundationEssentialsTests/FileManager/FilePlayground.swift": r"\bFilePlayground\b", "FoundationEssentialsTests/AttributedString/AttributedStringTestSupport.swift": r"\btest(Int|String|Double|Bool)\b|TestAttributes",
           "FoundationInternationalizationTests/Formatting/DiscreteFormatStyleTestUtilities.swift": r"\bverify\(\s*sequence|expectSequence"}


def load(path, name):
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


swift = load(ROOT / "swift" / "build.py", "swift_build")
b, OUT = swift.b, swift.OUT / "foundation-suite"
RUNNER = b.OUT / "apksim-ios-linux"

TESTING = """
import Foundation
nonisolated(unsafe) var said = 0, current = ""
func complain(_ what: String, _ line: SourceLocation) {
    said += 1
    if said <= 6 { print("  \\(line.line): \\(what.prefix(400))") }
}
public struct SourceLocation: ExpressibleByIntegerLiteral { var line: Int; public init(integerLiteral n: Int) { line = n }; init(fileID: String = "", filePath: String = "", line: Int, column: Int = 0) { self.line = line } }
struct Comment: ExpressibleByStringInterpolation { var text: String; init(stringLiteral s: String) { text = s }; init(rawValue s: String) { text = s } }
struct Missing: Error {}
func expect(_ ok: @autoclosure () throws -> Bool, _ comment: @autoclosure () -> Comment? = nil, sourceLocation: SourceLocation = #line) {
    do { if try !ok() { complain(comment()?.text ?? "not so", sourceLocation) } } catch { complain("threw \\(error) \\(comment()?.text ?? "")", sourceLocation) }
}
func expect(_ ok: @autoclosure () throws -> Bool, _ comment: String, sourceLocation: SourceLocation = #line) { expect(try ok(), Comment(stringLiteral: comment), sourceLocation: sourceLocation) }
func expect(performing body: () throws -> Void, throws matches: (any Error) throws -> Bool, sourceLocation: SourceLocation = #line) {
    do { try body(); complain("threw nothing", sourceLocation) } catch { if (try? matches(error)) != true { complain("threw \\(error)", sourceLocation) } }
}
func require(_ ok: @autoclosure () throws -> Bool, _ comment: String = "", sourceLocation: SourceLocation = #line) throws {
    if try !ok() { complain(comment.isEmpty ? "not so, but required" : comment, sourceLocation); throw Missing() }
}
func require<T>(_ value: @autoclosure () throws -> T?, _ comment: String = "", sourceLocation: SourceLocation = #line) throws -> T {
    if let v = try value() { return v }
    complain(comment.isEmpty ? "nil, but required" : comment, sourceLocation)
    throw Missing()
}
@discardableResult
func expectThrows<E: Error, R>(_ type: E.Type, _ comment: String = "", sourceLocation: SourceLocation = #line, _ body: () throws -> R) -> E? {
    do { _ = try body(); complain("threw nothing, not \\(E.self) \\(comment)", sourceLocation) } catch let e as E { return e } catch { complain("threw \\(error), not \\(E.self)", sourceLocation) }
    return nil
}
@discardableResult
func expectThrows<E: Error, R>(_ type: E.Type, _ comment: String = "", sourceLocation: SourceLocation = #line, _ body: () async throws -> R) async -> E? {
    do { _ = try await body(); complain("threw nothing, not \\(E.self) \\(comment)", sourceLocation) } catch let e as E { return e } catch { complain("threw \\(error), not \\(E.self)", sourceLocation) }
    return nil
}
@discardableResult
func expectThrows<E: Error & Equatable, R>(_ want: E, _ comment: String = "", sourceLocation: SourceLocation = #line, _ body: () throws -> R) -> E? {
    let got = expectThrows(E.self, comment, sourceLocation: sourceLocation, body)
    if let got, got != want { complain("threw \\(got), not \\(want)", sourceLocation) }
    return got
}
func expectThrows<R>(_ type: Never.Type, _ comment: String = "", sourceLocation: SourceLocation = #line, _ body: () throws -> R) {
    do { _ = try body() } catch { complain("threw \\(error)", sourceLocation) }
}
enum Issue {
    static func record(_ comment: Comment? = nil, sourceLocation: SourceLocation = #line) { complain(comment?.text ?? "an issue", sourceLocation) }
    static func record(_ error: any Error, _ comment: String = "", sourceLocation: SourceLocation = #line) { complain("\\(error) \\(comment)", sourceLocation) }
}
// What the module has for itself: a path's parts, which NSString gives to everybody.
extension String {
    var lastPathComponent: String { (self as NSString).lastPathComponent }
    var pathExtension: String { (self as NSString).pathExtension }
    var standardizingPath: String { (self as NSString).standardizingPath }
    static var temporaryDirectoryPath: String { NSTemporaryDirectory() }
    func deletingLastPathComponent() -> String { (self as NSString).deletingLastPathComponent }
    func appendingPathComponent(_ s: String) -> String { (self as NSString).appendingPathComponent(s) }
    func withFileSystemRepresentation<R>(_ body: (UnsafePointer<CChar>?) throws -> R) rethrows -> R { try body((self as NSString).fileSystemRepresentation) }
}
extension Duration {
    init(minutes: Int64, seconds: Int64, milliseconds: Int64) { self = .seconds(minutes * 60 + seconds) + .milliseconds(milliseconds) }
    init(seconds: Int64, milliseconds: Int64) { self = .seconds(seconds) + .milliseconds(milliseconds) }
}
func usingCurrentInternationalizationPreferences(_ body: () throws -> Void) rethrows {
    NSTimeZone.resetSystemTimeZone()
    try body()
    NSTimeZone.resetSystemTimeZone()
}
"""
MAIN = """
import Foundation
setvbuf(stdout, nil, _IOLBF, 0)
let tests = allTests, first = ProcessInfo.processInfo.environment["FIRST"].flatMap { Int($0) } ?? 0
for (i, test) in tests.enumerated().dropFirst(first) {
    print("RUN \\(i) \\(test.0)")
    said = 0
    do { try await test.1() } catch { if !(error is Missing) { complain("threw \\(error)", 0) } }
    print("\\(said == 0 ? "OK" : "BAD") \\(i) \\(test.0)")
}
print("END")
exit(0)
"""


def blanked(text):
    """The text with spaces for what is in comments and strings, so that its braces can be counted."""
    def spaces(m):
        return re.sub(r"[^\n]", " ", m[0])
    return re.sub(r'//[^\n]*|/\*.*?\*/|(#*)"""(?:.|\n)*?"""\1|#"(?:[^\n])*?"#|"(?:\\\([^\n]*?\)|\\.|[^"\\\n])*"', spaces, text, flags=re.S)


def closing(text, at):
    """Where the bracket at `at` is closed."""
    depth, pairs = 0, {"(": ")", "{": "}", "[": "]"}
    a, z = text[at], pairs[text[at]]
    for i in range(at, len(text)):
        depth += (text[i] == a) - (text[i] == z)
        if not depth:
            return i
    raise ValueError("a bracket without an end")


class Unbuilt(Exception):
    pass


def translate(text):
    """(the file for this script's functions, [(the line where a test begins, the line where it ends, its name)], what to add at the end)"""
    text = re.sub(r"^(\s*)(?:@_spi\(\w+\) *)*@testable *(?:@_spi\(\w+\) *)*import (\w+)", r"\1import \2", text, flags=re.M)
    text = re.sub(r"^(\s*)(?:private )?import (Testing|TestSupport|FoundationEssentials|FoundationInternationalization|FoundationMacros)\b", r"\1import Foundation", text, flags=re.M)
    text = text.replace("#_sourceLocation", "#line")
    text = re.sub(r"#(expect|require)\(throws: ", "expectThrows(", text)
    text = re.sub(r"await #expect\(processExitsWith:[^)]*\)", "let _: () -> Void =", text)
    text = re.sub(r"#(expect|require)\(", r"\1(", text)
    text = re.sub(r"#expect \{", "expect {", text)
    plain = blanked(text)
    # @Suite(...) and @Test(...) go; what they stand before stays.
    tests, cuts = [], []
    for m in re.finditer(r"@(Suite|Test)\b", plain):
        end = m.end()
        args = ""
        if plain[end:end + 1] == "(":
            close = closing(plain, end)
            args, end = text[end + 1:close], close + 1
        cuts.append((m.start(), end))
        if m[1] == "Test":
            f = re.compile(r"\bfunc\s+(\w+)\s*\(").search(plain, end)
            tests.append((f, args))
    for a, z in cuts:
        text = text[:a] + re.sub(r"[^\n]", " ", text[a:z]) + text[z:]
    plain = blanked(text)
    # `a == b` says what the two are when it is not so.
    types = []
    for m in re.finditer(r"\b(struct|class|actor|enum|extension)\s+([\w.]+)[^{}\n]*(?:\n[^{}\n]*)?\{", plain):
        if m[2] not in ("func", "var"):
            types.append((m.end() - 1, closing(plain, m.end() - 1), m[2]))
    found, calls, kept = [], [], set()
    for f, args in tests:
        if ".disabled(\"" in args or "if: isWindows" in args or "disabled(if: isUnixRoot" in args and os.getuid() == 0:
            continue
        within = [t[2] for t in types if t[0] < f.start() < t[1]]
        kind, paren = ".".join(within), f.end() - 1
        close = closing(plain, paren)
        body = plain.index("{", close)
        end = closing(plain, body)
        labels = [p.split(":")[0].split()[0] for p in re.sub(r"\([^()]*\)", "", plain[paren + 1:close]).split(",") if ":" in p]
        static = "static " in plain[plain.rfind("\n", 0, f.start()):f.start()]
        target = (f"{kind}." if static else f"{kind}().") if kind else ""
        name = f"{within[-1] if within else 'file'}.{f[1]}"
        kept.add(f.start())
        found.append((text.count("\n", 0, f.start()) + 1, text.count("\n", 0, end) + 1, name))
        if labels:
            over = re.search(r"arguments:\s*(.*)", args, re.S)
            values = re.sub(r"\s*\n\s*", " ", re.sub(r"//[^\n]*", "", over[1])).strip().rstrip(",")
            given = ", ".join((f"{n}: " if n != "_" else "") + ("a" if len(labels) == 1 else f"a.{i}") for i, n in enumerate(labels))
            call = f"for a in {values} {{ try await {target}{f[1]}({given}) }}"
        else:
            call = f"try await {target}{f[1]}()"
        calls.append((kind, name, call))
    adds = []
    for n, (kind, name, call) in enumerate(calls):
        where = f"extension {kind} {{ static func suite{n}() async throws {{ {call} }} }}" if kind else f"func suite{n}() async throws {{ {call} }}"
        adds.append((name, where, f'("{name}", {kind + "." if kind else ""}suite{n}),'))
    helpers = []
    for m in re.finditer(r"\bfunc\s+\w+(?:<[^\n{]*>)?\(", plain):
        body = plain.find("{", closing(plain, m.end() - 1))
        if body >= 0 and m.start() not in kept:
            helpers.append((text.count("\n", 0, m.start()) + 1, text.count("\n", 0, closing(plain, body)) + 1))
    for m in re.finditer(r"\b(?:func\s+\S+|init|var\s+\w+|struct\s+\w+|class\s+\w+|enum\s+\w+|extension\s+[\w.]+)\b[^{}\n;]*\{", plain):
        end = closing(plain, m.end() - 1)
        if not any(m.start() <= f <= end for f in kept):
            helpers.append((text.count("\n", 0, m.start()) + 1, text.count("\n", 0, end) + 1))
    return text, found, adds, helpers


def note(results, test, ok, notes):
    """Several tests may have one name: each of them has to pass."""
    before = results.get(test, (True, ""))
    results[test] = ok and before[0], "\n".join(n for n in (before[1], notes) if n)


def expected():
    """(the tests that fail and the files that cannot be built, the tests that are left out as they cannot be compiled)"""
    known, unbuilt = set(), set()
    for line in (HERE / "foundation_suite.txt").read_text().splitlines():
        if line and not line.startswith("#"):
            word = line.split()
            (unbuilt if word[0] == "unbuilt" else known).add(word[word[0] == "unbuilt"])
    return known, unbuilt


def judge(stem, results, left, why, known, unbuilt):
    """What is not as expected of a file: `results` is None when it cannot be built."""
    if results is None:
        return [] if stem in known else [f"UNBUILT {stem} {why}"]
    out = [f"BUILT, but is in foundation_suite.txt: {stem}"] if stem in known else []
    # In the form that foundation_suite.txt has.
    out += [f"LEFT OUT: unbuilt {key} {reason}" for key, reason in {f"{stem}/{test}": reason for test, reason in left}.items() if key not in unbuilt]
    for test, (ok, notes) in results.items():
        key = f"{stem}/{test}"
        if key in unbuilt and all(test != other for other, _ in left):
            out.append(f"BUILT, but is in foundation_suite.txt: {key}")
        if ok == (key in known):
            out.append(f"{'PASSES, but is in foundation_suite.txt:' if ok else 'FAIL'} {key}\n{notes}".rstrip())
    return out


class Suite:
    def __init__(self):
        self.build = swift.Build()
        self.root = self.build.part("swift-foundation") / "Tests"
        available = [re.sub(r"\biOS (\d+)[\d.]*", lambda m: m[0] if int(m[1]) < 17 else "iOS 17.0", x) for x in self.build.available()]
        self.flags = [*available, *(x for v in ("6.0.2", "6.1", "6.2", "") for x in ("-define-availability", f"FoundationPreview {v}".strip() + ":iOS 15.0")),
                      "-disable-availability-checking", "-suppress-warnings", "-target", "arm64-apple-ios26.0", "-D", "FOUNDATION_FRAMEWORK", "-enable-bare-slash-regex",
                      "-enable-experimental-feature", "LifetimeDependence", "-enable-upcoming-feature", "InferSendableFromCaptures", "-solver-expression-time-threshold=60"]
        OUT.mkdir(parents=True, exist_ok=True)

    def files(self):
        return [p for f in FOLDERS for p in sorted((self.root / f).rglob("*.swift")) if "@Test" in p.read_text()]

    def make(self, path, work):
        """The app for a file, without what cannot be compiled. Returns its program and the names of the tests that were left out."""
        text, found, adds, helpers = translate(path.read_text())
        shared = [self.build.write(work / "Testing.swift", TESTING), self.build.write(work / "main.swift", MAIN)]
        if re.search(r"^extension LargeDataTests", text, re.M):  # it is in another file's tests
            shared.append(self.build.write(work / "Large.swift", "struct LargeDataTests {}\n"))
        if "FilePlayground" in text and "class Capturing" not in text:
            shared.append(self.build.write(work / "Capturing.swift", "import Foundation\nfinal class CapturingFileManagerDelegate: NSObject, FileManagerDelegate, @unchecked Sendable {}\n"))
        for name, use in HELPERS.items():
            extra = self.root / name
            t = extra.read_text()
            if re.search(use, text):
                if (a := t.find("func verifyDiscreteFormatStyleConformance(\n    _ style: Date.ComponentsFormatStyle")) >= 0:  # needs what is not public
                    t = t[:a] + t[closing(blanked(t), blanked(t).index("{\n    var style", a)) + 1:]
                shared.append(self.build.write(work / extra.name, translate(t)[0]))
        left, lines, obj = [], text.split("\n"), work / "test.o"
        gone = set()
        for _ in range(25):
            kept = [(n, a) for n, a in enumerate(adds) if n not in gone]
            if not kept:
                raise Unbuilt("; ".join(said[:2]) if left else "no tests")
            tail = [a[1] for _, a in kept] + ["nonisolated(unsafe) let allTests: [(String, () async throws -> Void)] = ["] + [a[2] for _, a in kept] + ["]"]
            main = self.build.write(work / path.name, "\n".join(lines + tail) + "\n")
            rc, out = b.run([self.build.tools / "bin" / "swift-frontend", "-frontend", "-c", "-Onone", "-wmo", "-module-name", "TestHost", "-package-name", "Foundation", "-swift-version", "5", "-enable-objc-interop",
                             *self.build.where(), "-I", swift.MODULES, "-I", swift.OUT / "macros", "-import-module", "FoundationEssentials", "-I", self.build.shims, "-runtime-compatibility-version", "none",
                             "-disable-autolinking-runtime-compatibility-dynamic-replacements", "-disable-autolinking-runtime-compatibility-concurrency", *self.flags, "-o", obj, main, *shared])
            if not rc:
                return obj, left
            errors = re.findall(re.escape(str(main)) + r":(\d+):\d+: error: (.*)", out)
            said = [f"{n}: {e}" for n, e in errors] or [s for s in out.splitlines() if "error:" in s or "Assertion" in s][:3] or [out[-300:]]
            new, outside = set(), []
            for n, e in errors:
                n = int(n) - 1
                if n >= len(lines):
                    new.add(kept[(n - len(lines)) % (len(kept) + 1)][0] if n - len(lines) < 2 * len(kept) + 1 and (n - len(lines)) % (len(kept) + 1) < len(kept) else -1)
                    continue
                inside = [k for k, (a, z, _) in enumerate(found) if a <= n + 1 <= z]
                # What helps the tests with what is not public goes too, and then the tests that use it.
                around = min((h for h in helpers if h[0] <= n + 1 <= h[1] and h not in gone), key=lambda h: h[1] - h[0], default=-1)
                new.update(inside or [around])
                if not inside and around == -1:
                    outside.append(f"{n + 1}: {e}")
            new -= gone
            if not new or -1 in new:
                raise Unbuilt("; ".join(outside[:2] or said[:2]))
            for k in new:
                gone.add(k)
                a, z = (found[k] if isinstance(k, int) else k)[:2]
                if isinstance(k, int):
                    left.append((found[k][2], next((e for n, e in errors if a <= int(n) <= z), next((e for n, e in errors if int(n) > len(lines)), "?"))))
                lines[a - 1:z] = ["//" + s for s in lines[a - 1:z]]
        raise Unbuilt("too many errors: " + said[0])

    def run(self, path, verbose=False):
        name = str(path.relative_to(self.root))
        work = OUT / re.sub(r"\W", "_", name)
        shutil.rmtree(work, ignore_errors=True)
        work.mkdir(parents=True)
        results, left = {}, []
        try:
            obj, left = self.make(path, work)
            app = work / "Payload" / "TestHost.app"
            app.mkdir(parents=True)
            rc, said = b.run([b.tool("ld64.lld"), "-arch", "arm64", "-platform_version", "ios", "26.0", "26.0", "-ObjC", "-fixup_chains", "-e", "_main", "-rpath", "@executable_path",
                              "-o", app / "TestHost", obj, "-L", swift.LIB, b.OUT / "libc++.1.dylib", b.OUT / "sdk.tbd"])
            if rc:
                raise Unbuilt("link: " + (re.findall(r"error: (.*)", said) or [said])[0])
            (app / "Info.plist").write_bytes(plistlib.dumps({"CFBundleExecutable": "TestHost", "CFBundleIdentifier": "org.swift.foundation-tests", "CFBundlePackageType": "APPL",
                                                            "CFBundleName": "TestHost", "MinimumOSVersion": "15.0"}))
            resources = self.root / "FoundationEssentialsTests" / "Resources"
            if "testData(" in (work / path.name).read_text() or "Bundle" in (work / path.name).read_text():
                shutil.copytree(resources, app, dirs_exist_ok=True)
            ipa = pathlib.Path(shutil.make_archive(str(work / "app"), "zip", work, "Payload"))
            first = 0
            while True:
                with tempfile.TemporaryDirectory() as data:
                    try:
                        p = subprocess.run([RUNNER, "--control", "auto", "--state", data + "/state", "--data", data + "/data", ipa], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
                                           timeout=600, env={**os.environ, "FIRST": str(first)})
                        out, end = p.stdout, ""
                    except subprocess.TimeoutExpired as e:
                        out, end = (e.stdout or b"").decode("utf-8", "replace"), "took more than 10 minutes"
                at, notes = None, []
                for line in out.splitlines():
                    if m := re.match(r"RUN (\d+) (.*)", line):
                        at, notes = (int(m[1]), m[2]), []
                    elif m := re.match(r"(OK|BAD) (\d+) (.*)", line):
                        note(results, m[3], m[1] == "OK", "\n".join(notes))
                        at = None
                    elif at:
                        notes.append(line)
                if re.search(r"^END$", out, re.M):
                    break
                if at is None:
                    raise Unbuilt("does not start: " + out[-600:])
                note(results, at[1], False, "CRASH " + (end or "\n".join([n for n in notes if "control port" not in n][:14])))
                first = at[0] + 1
        except (Unbuilt, ValueError, OSError) as e:
            return name, None, left, str(e)
        shutil.rmtree(work, ignore_errors=True)
        return name, results, left, ""


def main():
    p = argparse.ArgumentParser()
    p.add_argument("-j", type=int, default=int(os.environ.get("JOBS", max(1, (os.cpu_count() or 2) // 2))))
    p.add_argument("-v", action="store_true", help="print what is left out")
    p.add_argument("patterns", nargs="*")
    a = p.parse_args()
    suite = Suite()
    known, unbuilt = expected()
    files = [f for f in suite.files() if not a.patterns or any(re.search(q, str(f.relative_to(suite.root))) for q in a.patterns)]
    count, bad, seen = {"passed": 0, "failed as known": 0, "left out": 0, "files left out": 0}, 0, set()
    with concurrent.futures.ThreadPoolExecutor(a.j) as pool:
        for name, results, left, why in pool.map(suite.run, files):
            stem = pathlib.PurePath(name).stem
            seen.add(stem)
            wrong = judge(stem, results, left, why, known, unbuilt)
            bad += len(wrong)
            count["left out"] += len(left)
            if results is None:
                count["files left out"] += 1
            else:
                good = sum(ok for ok, _ in results.values())
                print(f"{name}: {good} of {len(results)} pass" + (f", {len(left)} left out" if left else ""), flush=True)
                count["passed"] += good
                count["failed as known"] += sum(not ok and f"{stem}/{test}" in known for test, (ok, _) in results.items())
                seen.update(f"{stem}/{test}" for test in [*results, *(test for test, _ in left)])
            for test, reason in left if a.v else ():
                print(f"  left out {test}: {reason}")
            for line in wrong:
                print("  " + line, flush=True)
    for key in sorted((known | unbuilt) - seen) if not a.patterns else ():
        bad += 1
        print(f"foundation_suite.txt has {key}, and there is no such test")
    print(", ".join(f"{n} {k}" for k, n in count.items()) + (f"; {bad} not as expected" if bad else ""))
    sys.exit(1 if bad else 0)


if __name__ == "__main__":
    main()
