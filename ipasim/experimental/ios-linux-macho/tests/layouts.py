#!/usr/bin/env python3
"""The layouts that apps built by Xcode know, from swift/fixtures/LayoutProbe:

  tests/layouts.py run LayoutProbe-ios17.ipa OUT.txt     runs it in the runner, over as many starts as it needs, and keeps what it printed
  tests/layouts.py diff XCODE.txt OURS.txt [-v]          what the probe built by Xcode says otherwise than the one built here: each line
                                                         about a type is a layout of ours that is wrong; at the end what we have nothing for

Run both with the same libraries. What is resilient both ask the library for; the rest each has from its compiler. Bytes that no field has
are left out where the probe could tell. Values of the same size whose bytes differ are named, and shown with -v: most have what the
library left in unused bytes, but where one of ours has the number that went in and Xcode's an address, a field is somewhere else.
A step at which the probe ends is left out by itself; a function that ends before its first step is skipped with one byte sequence, `ret`,
in a copy of the app: the types it names are missing from our libraries, and are listed.
"""
import bisect
import os
import pathlib
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).resolve().parent))
from apptest import RUNNER, SLOW  # noqa: E402


def starts(exe):
    said = subprocess.run([os.environ.get("LLVM_OBJDUMP", "llvm-objdump-18"), "--macho", "--function-starts", str(exe)], capture_output=True, text=True, check=True).stdout
    return sorted(int(x, 16) & 0xffffffff for x in re.findall(r"^\s*([0-9a-f]{8,16})", said, re.M))


def run(ipa, out):
    with tempfile.TemporaryDirectory(prefix="apksim-layouts-") as tmp:
        tmp = pathlib.Path(tmp)
        zipfile.ZipFile(ipa).extractall(tmp / "z")
        app = next((tmp / "z" / "Payload").glob("*.app"))
        exe, functions = app / app.stem, None
        lines, step, n = tmp / "data/Documents/layouts.txt", tmp / "data/Documents/step.txt", 0
        while True:
            was, n = step.read_text() if step.exists() else "", n + 1
            r = subprocess.run([RUNNER, "--state", tmp / "state", "--data", tmp / "data", "--timeout", str(int(20 * SLOW)), "--control", "auto", app],
                               capture_output=True, text=True, errors="replace")
            got = lines.read_text(errors="replace").splitlines() if lines.exists() else []
            pathlib.Path(out).write_text("\n".join(got) + "\n")
            if got[-1:] == ["done"]:
                break
            if (step.read_text() if step.exists() else "") != was:
                continue
            log = r.stdout + r.stderr
            functions = functions or starts(exe)
            frames = [int(x) for x in re.findall(exe.name + r"`\S+ \+ (\d+)", log)]
            if not frames:
                sys.exit("tests/layouts.py: the probe does not go on:\n" + log[-3000:])
            within = [bisect.bisect_right(functions, x) - 1 for x in frames]
            i = max((i for i in within if i + 1 < len(functions)), key=lambda i: functions[i + 1] - functions[i])  # the long ones are those with the steps
            at = functions[i]
            why = re.findall(r"exit \d+: (.*)", log)
            print(f"skipped the function at {at:#x} after `{was.strip()}`: {(why or [''])[0][:300]}", flush=True)
            code = bytearray(exe.read_bytes())
            if code[at:at + 4] == bytes.fromhex("c0035fd6"):
                sys.exit(f"tests/layouts.py: the function at {at:#x} is skipped already\n" + log[-3000:])
            code[at:at + 4] = bytes.fromhex("c0035fd6")
            exe.write_bytes(code)
            shutil.rmtree(tmp / "state", ignore_errors=True)
        print(f"{len(got)} lines after {n} starts")


def read(path):
    out, now, last, cut = {}, "", "", {}
    for line in pathlib.Path(path).read_text(errors="replace").splitlines():
        if m := re.match(r"type (.*?) (size .*)", line):
            out["type " + m[1]] = m[2]
        elif m := re.match(r"value (.*) size (\d+): (.*)", line):
            now = "value " + m[1]
            out[now] = f"{m[2]}: {m[3]}"
        elif line.startswith("  retains"):
            out[now] += " |" + line.split()[-1]
        elif m := re.match(r"copy (.*) retains word (\d+)", line):
            if last.startswith("ended copy ") and "copy " + m[1] not in out:
                cut["copy " + m[1]] = True  # the start after an end goes on in the middle of the next type
            out["copy " + m[1]] = out.get("copy " + m[1], "retains") + " " + m[2]
        elif m := re.match(r"ended (.*)", line):
            out["ended " + m[1]] = "ended"
        last = line
    return {k: v for k, v in out.items() if k not in cut}


def diff(theirs, ours, verbose):
    others = 0
    a, b, same, wrong, differ, gone = read(theirs), read(ours), 0, 0, [], []
    for k, x in a.items():
        what, y = k.split(" ", 1), b.get(k)
        if y is None or what[0] == "value" and y.startswith("0:") and not x.startswith("0:"):
            gone += [k] if what[0] != "ended" else []  # a name that we lack, or a stand-in without fields
        elif x == y:
            same += 1
        elif what[0] in ("type", "copy"):
            wrong += 1
            print(f"{k}\n   xcode {x}\n   ours  {y}")
        elif what[0] == "value":
            size = x.split(":")[0] != y.split(":")[0]
            others += size
            if not size:
                differ.append(what[1])
            if size or verbose:
                print(f"{k}\n   xcode {x}\n   ours  {y}")
    alone = {s: len({k for k in m if k.startswith("type ")} - set(n)) for s, m, n in (("Xcode's", a, b), ("ours", b, a))}
    print(f"{same} the same; {wrong} types with another layout; {others} values of another size: a library of another Xcode may give them another type; "
          f"types that only one names: {alone}")
    print(f"{len(differ)} values with other bytes, to be looked at with -v: " + "; ".join(differ))
    print(f"{len(gone)} that only Xcode's has something for:" + "".join(f"\n   {k}: {a[k]}" for k in gone))
    return 1 if wrong else 0


if __name__ == "__main__":
    if len(sys.argv) == 4 and sys.argv[1] == "run":
        run(sys.argv[2], sys.argv[3])
    elif len(sys.argv) >= 4 and sys.argv[1] == "diff":
        sys.exit(diff(sys.argv[2], sys.argv[3], "-v" in sys.argv))
    else:
        sys.exit(__doc__)
