#!/usr/bin/env python3
"""Checks the reader of OpenUSD layers (frameworks/System/SceneKit/Stage.c) on whole and damaged files.

Builds it for this machine with address and undefined-behaviour sanitizers, so it needs only a C compiler and Python.
The seeds are layers that each have one thing which a careless reader falls over. A binary layer is written with its
blocks not packed, so that damage reaches what is in them.

    tests/stage.py [MUTATIONS]
"""

import os
import pathlib
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "apps/CheckSceneKit"))
import resources as made  # noqa: E402

TEXTS = {
    "empty": 'def Mesh "M" {\n point3f[] points = [()]\n int[] faceVertexCounts = [(), (), ()]\n int[] none = []\n float2 x = ()\n int[] some = [(1, 2), ()]\n}\n',
    "blocked": 'def Shader "T" {\n asset inputs:file = None\n asset inputs:file.timeSamples = { 0: @a.png@, 1: None }\n asset inputs:other.connect = </Nope.outputs:x>\n}\n',
    "types": 'def Xform "Q" {\n quatf turn.timeSamples = { 0: (1, 0, 0, 0), 48: (0, 1, 0, 0), 24: () }\n quatf turn = (1, 0, 0, 0) ( typeName = 5 )\n quatf b ( typeName = [] )\n}\n',
    "names": b'def Xform "caf\xe9" { def "\xff\xfe" { }\n def "" { } }\ndef SkelRoot "R" { def Skeleton "K" { uniform token[] joints = ["/Root", "/", "", "a//b"] } }\n',
    "arcs": 'def Xform "A" (\n prepend references = [@b.usda@</X> (offset = 1; scale = 2), @b.usda@, </B>]\n append references = @c.usda@\n payload = None\n variants = { string color = "red" }\n prepend variantSets = "color"\n)'
            ' {\n variantSet "color" = {\n "red" { def "In" { } }\n "blue" ( kind = "x" ) { float y = 1 }\n }\n}\n',
    "many": "def Xform \"X\" (\n customData = { " + " ".join("int a%d = %d" % (i, i) for i in range(300)) + " }\n) { " + " ".join("float b%d = %d" % (i, i) for i in range(300)) + " }\n",
}


def crates():
    made.lz4 = lambda data: b"\0" + (bytes([len(data) << 4]) if len(data) < 15 else b"\xf0" + b"\xff" * ((len(data) - 15) // 255) + bytes([(len(data) - 15) % 255])) + data
    yield "scene", made.scene(), "31 parts"
    yield "loop", made.damaged(), "2 parts"
    c = made.Crate()
    c.spec("/", 7, primChildren=("tokens", ["A"]), subLayers=("tokens", ["b.usda"]))
    c.spec("/A", 6, specifier=("specifier", 0), customData=("dictionary", {"a": ("int", 7), "b": ("dictionary", {"c": ("string", "d")})}), references=("references", [("b.usda", "/A", {"note": ("int", 1)}), ("", "/", {})]))
    c.spec("/A.x", 1, typeName=("token", "float3[]"), timeSamples=("samples", {0: ("float3[]", [(1, 2, 3)]), 1: ("float3[]", [])}))
    yield "nested", c.finish(), "3 parts"


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 3000
    cc = os.environ.get("CC") or "cc"
    with tempfile.TemporaryDirectory() as folder:
        folder = pathlib.Path(folder)
        run = lambda *a: subprocess.run([str(x) for x in a], capture_output=True, text=True, errors="replace", timeout=600, env={**os.environ, "ASAN_OPTIONS": "allocator_may_return_null=1", "UBSAN_OPTIONS": "halt_on_error=1"})
        tool = folder / "stage"
        r = run(cc, "-g", "-O1", "-D_GNU_SOURCE", "-fsanitize=address,undefined", "-o", tool, HERE / "stage_fuzz.c", HERE.parent / "frameworks/System/SceneKit/Stage.c", "-lm")
        if r.returncode:
            sys.exit(r.stderr)
        files, failed = [], 0

        def write(name, data):
            files.append(folder / name)
            files[-1].write_bytes(data)
        for name, text in TEXTS.items():
            write(name + ".usda", b"#usda 1.0\n" + (text if isinstance(text, bytes) else text.encode()))
        for name, data, says in crates():
            write(name + ".usdc", data)
            r = run(tool, "show", files[-1])
            if r.returncode or says not in r.stdout or "slow" in r.stdout:
                failed += 1
                print(f"FAIL {name}: not {says}: {r.stdout}{r.stderr[-2000:]}")
        # more names in one place than any scene has are refused, not looked through again and again
        (folder / "wide.usda").write_text("#usda 1.0\n( " + " ".join("a%d=1" % i for i in range(200000)) + " )\n")
        r = run(tool, "show", folder / "wide.usda")
        if "refused" not in r.stdout or "slow" in r.stdout:
            failed += 1
            print(f"FAIL wide: {r.stdout}{r.stderr[-2000:]}")
        r = run(tool, "fuzz", 1, count, *files)
        if r.returncode:
            failed += 1
            print(f"FAIL damaged: {r.stdout[-1000:]}{r.stderr[-3000:]}")
        print(f"{len(files)} files, {count} rounds each: {r.stdout.strip().splitlines()[-1] if r.stdout else ''}; {failed} failed")
        sys.exit(failed > 0)


if __name__ == "__main__":
    main()
