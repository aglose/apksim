#!/usr/bin/env python3
"""Every control command's failure is marked as one (Answers.failed, Control.Pending.fail), so `checked COMMAND` says so.

Usage: check-control-failures.py [--self-test]
Reads the runtime's source: an answer worded as a failure (`error: `, `usage: `, `unknown command: `, `unknown key: `) in
a statement that neither marks it, throws it nor prints it is reported, and so is one kept in a constant and returned
unmarked. A failure worded any other way is not found: ClientCheck tries the older ones on a running app.
"""
import os, re, sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SOURCE = os.path.join(ROOT, "runtime/src/main/java/dev/apksim")
# Not the control channel's answers: adb's shell, `apksim serve` (which has its own), the launcher's skin tool, checks.
OTHER = re.compile(r"^(AdbShell\.java|(?!gpu/GpuFallbackCheck)(\w+/)*\w+(Check|Test)\.java)$|^(serve|skin)/")
# Statements that keep a failure for one that marks it.
KEPT = {
    ("FlightRecorder.java", 'done.add("error: no channel '),
    ("Inspect.java", 'error = "error: the snapshot failed: '),
    ("ScreenReader.java", 'if (i.getError() != null && i.getError().length() > 0) parts.add("error: "'),  # an app's error on a field, read as TalkBack does
    ("WearTiles.java", 'return error != null ? "error: " + error : String.valueOf(status)'),  # part of what `tile status` says
    ("WearComplications.java", 'if (error != null) return b.append("error: '),  # and `complication status`
    ("WearWatchFaces.java", 'if (error != null) return b.append("error: '),  # and `watchface status`
}
WORDING = re.compile(r'"(?:error|usage|unknown command|unknown key): ')
TOKEN = re.compile(r"//[^\n]*|/\*.*?\*/|\"\"\".*?\"\"\"|\"(?:\\.|[^\"\\\n])*\"|'(?:\\.|[^'\\\n])+'", re.S)
CALL = re.compile(r"(?:\bAnswers\.failed|\.fail|\bprint(?:ln|f)?|\.write|\.startsWith)\(")
CONSTANT = re.compile(r'\bString (\w+)\s*=\s*$')


def blank(m):
    """A comment as spaces, a literal as its quotes: what is left has the source's offsets and only code."""
    t = m.group()
    if t[0] == "/":
        return re.sub(r"[^\n]", " ", t)
    return t[0] + "_" * (len(t) - 2) + t[-1]


def statement(code, at):
    """Where the statement around `at` starts and ends. A switch arm's starts after its arrow."""
    start = max([0] + [code.rfind(c, 0, at) + len(c) for c in (";", "{", "}", "->") if c in code[:at]])
    end = code.find(";", at)
    return start, len(code) if end < 0 else end


def fine(code, start, at):
    """Whether what is at `at` is thrown, or an argument of a call that marks, prints or compares it."""
    if re.match(r"(?:[^;]*\))?\s*(?:else\s+)?throw\b", code[start:at]):
        return True
    for m in CALL.finditer(code, start, at):
        inside = code[m.end():at]
        depth = low = 0
        for c in inside:
            depth += (c == "(") - (c == ")")
            low = min(low, depth)
        if low == 0:
            return True
    return False


def unmarked(source):
    """(line, statement) of each failure that is not marked."""
    code = TOKEN.sub(blank, source)
    found, names = {}, set()
    for m in WORDING.finditer(source):
        if code[m.start()] != '"' or code[m.start() + 1] != "_":
            continue  # in a comment, or within a longer literal
        start, end = statement(code, m.start())
        constant = CONSTANT.search(code[start:m.start()])
        if constant:
            names.add(constant.group(1))
        elif not fine(code, start, m.start()):
            found[start] = end
    if names:
        for m in re.finditer(r"(?<![\w.])(?:%s)\b(?!\s*[=(.])" % "|".join(sorted(names)), code):
            start, end = statement(code, m.start())
            if re.search(r"\breturn\b|\byield\b|\.finish\($|->\s*$", code[max(0, start - 2):m.start()]) and not fine(code, start, m.start()):
                found[start] = end
    out = []
    for a, b in sorted(found.items()):
        text = source[a:b]
        out.append((source.count("\n", 0, b - len(text.lstrip())) + 1, " ".join(text.split())))
    return out


def check():
    bad = files = 0
    for folder, _, names in os.walk(SOURCE):
        for name in sorted(names):
            path = os.path.join(folder, name)
            rel = os.path.relpath(path, SOURCE)
            if not name.endswith(".java") or OTHER.match(rel):
                continue
            files += 1
            with open(path, encoding="utf-8") as f:
                source = f.read()
            for line, text in unmarked(source):
                if any(rel == file and text.startswith(start) for file, start in KEPT):
                    continue
                bad += 1
                print("%s:%d: %s" % (os.path.relpath(path, ROOT), line, text[:160]))
    if bad:
        print("%d failures of control commands are not marked: return Answers.failed(...) (Answers.java)" % bad)
        return 1
    print("control failures: all marked in %d files" % files)
    return 0


def self_test():
    cases = [
        ('return "error: x";', 1), ('return Answers.failed("error: x");', 0), ('if (a) return "usage: " + b;', 1),
        ('return ok ? "ok" : "error: x";', 1), ('return ok ? "ok" : Answers.failed("error: x");', 0),
        ('return switch (a) { case "x" -> "error: y"; default -> "ok"; };', 1), ('reply = "error: " + e;', 1),
        ('p.finish("error: late");', 1), ('p.fail("error: late");', 0), ('throw new X("usage: y");', 0),
        ('out.println("error: x");', 0), ('// return "error: x";\nreturn "ok";', 0), ('return "a \\"error: x\\"";', 0),
        ('String U = "usage: x"; return U;', 1), ('String U = "usage: x"; return Answers.failed(U);', 0),
        ('return Answers.failed("no window"); return "error: x";', 1), ('return ok ? Answers.failed("error: a") : "error: b";', 1),
        ('String U = "usage: x"; p.finish(U);', 1), ('String U = "usage: x"; x = switch (a) { default -> U; };', 1),
        ('return a.startsWith("b") ? "error: x" : "ok";', 1), ('return r.startsWith("error: ");', 0), ('if (f(a)) throw new X("usage: " + g(b));', 0), ('return "no error: here";', 0),
    ]
    wrong = [(s, n, unmarked(s)) for s, n in cases if len(unmarked(s)) != n]
    lines = unmarked('int a;\n\n  return "error: x";')
    if lines != [(3, 'return "error: x"')]:
        wrong.append(("line", 3, lines))
    for w in wrong:
        print("self-test: %s: expected %s, found %s" % w)
    return 1 if wrong else 0


if __name__ == "__main__":
    sys.exit(self_test() or (0 if "--self-test" in sys.argv[1:] else check()))
