#!/usr/bin/env python3
"""Every variadic function of the NDK has an entry of its own in the macOS bionic shim (CI quick check; runs anywhere).

Android passes variable arguments in registers and macOS on the stack, and the two va_lists differ, so one found in
libSystem by name reads garbage and crashes (the syslog of libwebrtc, then swprintf, asprintf and gzprintf). For each
function in scripts/ndk-variadics.tsv (made by gen-ndk-returns.py from the NDK's headers) the shim's tables must name
it, or the list below say why not. On a Mac it also checks that the ones excused as missing there are.
"""
import ctypes, importlib.util, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Not in macOS's libraries either, so a call gets a stub that names it and fails, never a function read the wrong way.
NOT_ON_MACOS = {"clone", "error", "error_at_line"}


def main():
    spec = importlib.util.spec_from_file_location("so_imports", ROOT / "scripts/so-imports.py")
    so = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(so)
    shim = so.shim_symbols(True)
    names = [line.split("\t")[0] for line in (ROOT / "scripts/ndk-variadics.tsv").read_text().splitlines() if not line.startswith("#")]
    bad = []
    if len(names) < 60 or "printf" not in names:
        bad.append("scripts/ndk-variadics.tsv is incomplete: run scripts/gen-ndk-returns.py")
    for name in names:
        if name not in shim and name not in NOT_ON_MACOS:
            bad.append(f"{name}: no entry in the macOS shim, so ELF code would get libSystem's, which reads its arguments the Apple way: "
                       "add a THUNK (or an AVaList function) to native/bionic.c")
    for name in sorted(NOT_ON_MACOS):
        if name in shim:
            bad.append(f"{name}: in the shim, so take it out of NOT_ON_MACOS")
        if sys.platform == "darwin" and hasattr(ctypes.CDLL(None), name):
            bad.append(f"{name}: macOS has it after all: it needs an entry in native/bionic.c")
    for b in bad:
        print(f"FAILED: {b}", file=sys.stderr)
    if not bad:
        print(f"ok: {len(names)} variadic NDK functions, {len(names) - len(NOT_ON_MACOS)} in the macOS shim, {len(NOT_ON_MACOS)} not on macOS")
    return bool(bad)


if __name__ == "__main__":
    sys.exit(main())
