#!/usr/bin/env python3
"""Runs the platform-independent logic of the uikitmac shim (native/ios/uikitmac/) on Linux.

shim_input.m and shim_tree.m are compiled with clang against scripts/ios-shim-logic/mini_uikit.h (the UIKit they use,
small, on GNUstep Base) and driven by shim_logic_test.m: which window and element a touch lands on, touch state, text
input and its delegates, what the tree walks list. The replies are then read with the parsers that read them in use:
crawl.py's for `nodes tree`, mcp.py's for `nodes`. From shim_capture.m, the frame hash and the wide pixel formats'
conversion are cut out and compiled as C.

Needs clang and `apt-get install gobjc libgnustep-base-dev libblocksruntime-dev`; exits 2 without them. What only
Apple's frameworks can show (capture itself, private touch SPI) is not covered: scripts/ios-macos-e2e-check.py.
"""

from __future__ import annotations

import argparse
import importlib.util
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
TESTS = ROOT / "scripts" / "ios-shim-logic"

C_TEST = r"""
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef int dispatch_once_t;
#define dispatch_once(o, b) do { if (!*(o)) { *(o) = 1; (b)(); } } while (0)
%s
static int fails;
static void check(int ok, const char *what) { if (!ok) { fails++; fprintf(stderr, "FAIL %%s\n", what); } }
static void texel4(uint32_t v, unsigned long fmt, int b, int g, int r, int a, const char *what) {
  uint8_t t[4];
  memcpy(t, &v, 4);
  wide_texels_to_bgra8(t, 1, fmt);
  if (t[0] != b || t[1] != g || t[2] != r || t[3] != a) {
    fails++;
    fprintf(stderr, "FAIL %%s: BGRA %%d,%%d,%%d,%%d\n", what, t[0], t[1], t[2], t[3]);
  }
}
int main(void) {
  // Every pixel counts, at a width that is a multiple of 4 (where sampled words line up in columns) and one that is not.
  for (int w = 8; w <= 10; w += 2) {
    size_t len = (size_t)w * 6 * 4;
    uint8_t *px = calloc(1, len);
    uint64_t base = hash_pixels(px, len);
    for (size_t i = 0; i < len; i++) {
      px[i] = 255;
      if (hash_pixels(px, len) == base) {
        fails++;
        fprintf(stderr, "FAIL hash_pixels: byte %%zu of a %%dx6 frame is not seen\n", i, w);
        break;
      }
      px[i] = 0;
    }
    check(hash_pixels(px, len - 4) != base, "hash_pixels: size");
    free(px);
  }
  texel4(1023u | (1u << 30), 90, 0, 0, 255, 85, "RGB10A2 red");
  texel4(1023u | (3u << 30), 94, 255, 0, 0, 255, "BGR10A2 blue");
  texel4(894u << 20 | 384u << 10 | 384u, 554, 0, 0, 255, 255, "BGR10_XR red");
  texel4(0u | 639u << 10 | 1023u << 20, 555, 0, 128, 255, 255, "BGR10_XR out of range is clamped");
  uint16_t f[8] = {0x3C00, 0x3800, 0xBC00, 0x3C00, 0x7E00, 0x7C00, 0x0001, 0x3400};  // 1, .5, -1, 1; NaN, inf, tiny, .25
  wide_texels_to_bgra8((uint8_t *)f, 2, 115);
  const uint8_t want[8] = {0, 128, 255, 255, 0, 255, 0, 64};
  check(memcmp(f, want, 8) == 0, "RGBA16Float");
  uint16_t x[4] = {384 << 6, 639 << 6, 894 << 6, 894 << 6};
  wide_texels_to_bgra8((uint8_t *)x, 1, 552);
  const uint8_t wantx[4] = {0, 128, 255, 255};
  check(memcmp(x, wantx, 4) == 0, "BGRA10_XR");
  check(wide_texel_bytes(80) == 0 && wide_texel_bytes(115) == 8 && wide_texel_bytes(94) == 4, "wide_texel_bytes");
  printf("capture logic: %%d failed\n", fails);
  return fails != 0;
}
"""


def function(source: str, name: str) -> str:
    """The definition of the static C function [name] in [source]: from its first line to the closing brace at column 0."""
    m = re.search(r"^static [\w *]*\b%s\([^;{]*\{\n.*?^\}\n" % re.escape(name), source, re.M | re.S)
    if not m:
        raise SystemExit(f"FAIL: {name}() is not in shim_capture.m")
    return m.group(0)


def module(name: str):
    spec = importlib.util.spec_from_file_location(name, ROOT.parent / "scripts" / f"{name}.py")
    mod = importlib.util.module_from_spec(spec)
    sys.modules[name] = mod
    spec.loader.exec_module(mod)
    return mod


def check_replies(out: Path) -> list[str]:
    bad = []

    def check(ok, what):
        if not ok:
            bad.append(what)

    recs = module("crawl").parse_tree((out / "nodes-tree").read_text(encoding="utf-8"))
    by = {r.cls: r for r in recs}
    check(len(recs) == 8, f"crawl.py reads {len(recs)} records of `nodes tree`, not 8")
    if len(recs) == 8:
        label, field, switch = by["UILabel"], by["UITextField"], by["UISwitch"]
        check(recs[0].depth == 0 and recs[0].box == (0, 0, 786, 1704), f"the window: {recs[0].box}")
        check(label.depth == 2 and label.rid == "greeting" and label.box == (20, 40, 220, 100) and label.flags == "v",
              f"the label: {label.depth} {label.rid} {label.box} {label.flags}")
        check(label.text == 'say "hi" to C:\\dir  ; text="x"', f"the label's text: {label.text!r}")
        check(field.text == "" and field.hint == "Password" and set("cepv") <= set(field.flags), f"the password field: {field.text!r} {field.flags}")
        check(set("kKdv") <= set(switch.flags) and "c" not in switch.flags, f"the disabled switch that is on: {switch.flags}")
        inside, below = [r for r in recs if r.cls == "UIButton"]
        box = recs[recs.index(inside) - 1]
        check("v" in box.flags and "v" in inside.flags, "an empty view with a child that shows hides it from the crawler")
        check("v" not in below.flags, "a button below the screen is listed as visible")
    raw = (out / "nodes-tree").read_text(encoding="utf-8").split("\x1e")
    check(raw[0].split("\t")[8:] == ["v1"], f"`nodes tree ids`: a ninth field, the id: {raw[0]!r}")

    nodes = (out / "nodes").read_text(encoding="utf-8")
    parsed = module("mcp").parse_nodes(nodes)
    check("hunter2" not in nodes + "".join(raw), "a password is in the replies")
    check("\n" not in nodes, "`nodes` is one line")
    check(any(n["text"] == 'say "hi"\tto\nC:\\dir \x1e; text="x"' for n in parsed), f"mcp.py reads the label back: {[n['text'] for n in parsed]}")
    return bad


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--shim", type=Path, default=ROOT / "native" / "ios" / "uikitmac", help="the shim's sources")
    args = ap.parse_args()

    clang, config = shutil.which("clang"), shutil.which("gnustep-config")
    if not clang or not config:
        print("ios-shim-logic-check: needs clang, gobjc, libgnustep-base-dev and libblocksruntime-dev", file=sys.stderr)
        return 2
    failed = False
    with tempfile.TemporaryDirectory(prefix="apksim-ios-shim-logic-") as tmp:
        t = Path(tmp)
        # C: the parts of shim_capture.m that touch no framework.
        capture = (args.shim / "shim_capture.m").read_text(encoding="utf-8")
        parts = [function(capture, n) for n in
                 ("hash_pixels", "unorm8", "half_value", "wide_texel_bytes", "wide_texels_to_bgra8")]
        (t / "capture.c").write_text(C_TEST % "\n".join(parts), encoding="utf-8")
        subprocess.run([clang, "-std=gnu11", "-O1", "-fblocks", "-Wall", "-Werror", "-fsanitize=undefined",
                        str(t / "capture.c"), "-lBlocksRuntime", "-lm", "-o", str(t / "capture")], check=True)
        failed |= subprocess.run([str(t / "capture")]).returncode != 0

        inc = t / "include"
        for header, text in {
            "UIKit/UIKit.h": '#import "mini_uikit.h"\n',
            "UIKit/UIGestureRecognizerSubclass.h": '#import "mini_uikit.h"\n',
            "objc/message.h": '#include_next <objc/message.h>\n#include <objc/runtime.h>\nid objc_msgSend(id, SEL, ...);\n',
            "objc/blocks_runtime.h": "#include <Block.h>\n",
            "os/lock.h": "#pragma once\ntypedef int os_unfair_lock;\n#define OS_UNFAIR_LOCK_INIT 0\n"
                         "static inline void os_unfair_lock_lock(os_unfair_lock *l) { (void)l; }\n"
                         "static inline void os_unfair_lock_unlock(os_unfair_lock *l) { (void)l; }\n",
        }.items():
            (inc / header).parent.mkdir(parents=True, exist_ok=True)
            (inc / header).write_text(text, encoding="utf-8")
        # GCC's runtime takes array[i] for pointer arithmetic.
        tree = (args.shim / "shim_tree.m").read_text(encoding="utf-8").replace("wins[i]", "[wins objectAtIndex:i]")
        (t / "shim_tree.m").write_text(tree, encoding="utf-8")
        # /usr/include/GNUstep, or in the folder of the architecture (Ubuntu 26.04).
        gnustep = subprocess.run([config, "--variable=GNUSTEP_SYSTEM_HEADERS"], capture_output=True, text=True).stdout.strip()
        gcc_objc = subprocess.run(["gcc", "-print-file-name=include"], capture_output=True, text=True).stdout.strip()
        subprocess.run(
            [clang, "-O1", "-g", "-w", "-fblocks", "-fobjc-runtime=gcc", "-fexceptions", "-fobjc-exceptions",
             "-D_NATIVE_OBJC_EXCEPTIONS", "-DGNUSTEP", "-DGNUSTEP_BASE_LIBRARY=1", "-DGNU_RUNTIME=1",
             "-fconstant-string-class=NSConstantString", "-I", str(inc), "-I", str(TESTS), "-I", str(args.shim),
             f"-I{gnustep or '/usr/include/GNUstep'}", "-idirafter", gcc_objc,
             str(args.shim / "shim_input.m"), str(t / "shim_tree.m"),
             str(TESTS / "mini_uikit.m"), str(TESTS / "shim_logic_test.m"),
             "-rdynamic", "-lgnustep-base", "-lobjc", "-lBlocksRuntime", "-lm", "-lpthread", "-o", str(t / "shim")],
            check=True)
        out = t / "out"
        out.mkdir()
        failed |= subprocess.run([str(t / "shim"), str(out)], timeout=60).returncode != 0
        for what in check_replies(out):
            failed = True
            print("FAIL " + what, file=sys.stderr)
    print("FAIL" if failed else "PASS: the uikitmac shim's input, tree and capture logic")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
