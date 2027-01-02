#!/usr/bin/env python3
"""Generates native/ndk_returns.h, native/gles_abi.h and scripts/ndk-variadics.tsv from an Android NDK (all checked in).

native/ndk_returns.h: what a missing import of each function the NDK's libraries export returns as its failure, for
missing_stub (native/bionic.c, native/linux/bionic_linux.c). Only the names whose failure is not the default, -1 with
errno ENOSYS, are in it. scripts/ndk-variadics.tsv: the functions that take variable arguments or a va_list, for
scripts/native-census.py. native/gles_abi.h: the arguments of the GL functions that macOS's calling convention takes
otherwise than Android's, for jnigraphics.c.

Reads every public header with the NDK's clang (its AST) and the stub libraries' symbols.
Usage: scripts/gen-ndk-returns.py   (NDK: $ANDROID_NDK_HOME, else the newest under $ANDROID_HOME/ndk)
"""
import glob, os, re, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SKIP_HEADERS = re.compile(r"^(arpa/nameser_compat|.*_aidl|android/(legacy_|versioning|ndk-version)|unicode/.*cpp"
                          r"|vulkan/vulkan_(?!android|core)|vulkan/vk_(icd|layer)|.*/platform\.h)")
FOLDERS = ["", "aaudio", "amidi", "android", "arpa", "camera", "EGL", "GLES", "GLES2", "GLES3", "media", "net", "netinet", "OMXAL",
           "SLES", "sys", "unicode", "vulkan"]
# int-returning functions that return an error number (like pthread_* and posix_*) rather than -1 with errno.
ERROR_NUMBERS = re.compile(r"(pthread_(?!equal|gettid_np)|posix_(?!openpt))\w+|clock_nanosleep|readdir(64)?_r|getlogin_r|ttyname_r|ptsname_r"
                           r"|strerror_r|get(pw|gr)(nam|uid|gid)_r")
# Functions returning an int that says yes or no.
PREDICATES = re.compile(r"is[a-z]+|u_(is|has)\w+|\w+_(is|has)[A-Z]\w*|pthread_equal|mallopt")
# Unsigned (or enum) types whose 0 is success, or whose failure is all ones: the default.
ONES = {"SLresult", "XAresult", "wint_t", "in_addr_t"}
# Exported but in no header, and return a pointer (bionic's sources, the C++ ABI's, zlib's); what the others return is a
# number or nothing.
UNDECLARED_POINTERS = re.compile(r"__(getcwd|mem(chr|cpy|move|pcpy|rchr|set)|st[pr]n?(cpy|cat)|fgets)_chk2?|(__gnu_)?basename|gets|gzopen64|__tls_get_addr"
                                 r"|__(res_)?hostalias|__loc_ntoa|__p_(?!query)\w+|__sym_nto[ps]|AHardwareBuffer_getNativeHandle|__cxa_get_\w+"
                                 r"|_Unwind_(Find\w+|GetLanguageSpecificData|Get(Data|Text)RelBase|GetRegionStart|GetIP|GetIPInfo|GetCFA|GetGR)")
# Their fortified entry points are only compiler builtins to the headers.
FORTIFY = {"__snprintf_chk": "variadic", "__sprintf_chk": "variadic", "__vsnprintf_chk": "va_list", "__vsprintf_chk": "va_list"}


def ndk():
    home = os.environ.get("ANDROID_NDK_HOME")
    if not home:
        sdk = os.environ.get("ANDROID_HOME", str(Path.home() / "Library/Android/sdk"))
        found = sorted(glob.glob(sdk + "/ndk/*"), key=lambda p: [int(x) for x in re.findall(r"\d+", Path(p).name)])
        if not found:
            sys.exit(f"no Android NDK under {sdk}/ndk (install one, or set ANDROID_NDK_HOME)")
        home = found[-1]
    return Path(home)


def exports(tool, api):
    """Every symbol the stub libraries export: name -> whether it is a function."""
    out = {}
    for lib in sorted((tool / f"sysroot/usr/lib/aarch64-linux-android/{api}").glob("*.so")):
        if lib.name == "libc++.so":
            continue  # a linker script
        for line in subprocess.run([tool / "bin/llvm-nm", "-D", "--defined-only", lib], capture_output=True, text=True, check=True).stdout.splitlines():
            _, kind, name = line.split()
            out[name.split("@")[0]] = kind in "TW"
    return out


def ast(tool, api):
    include = tool / "sysroot/usr/include"
    clang = [tool / "bin/clang", f"--target=aarch64-linux-android{api}", "-fsyntax-only", "-w", "-D_GNU_SOURCE", "-DGL_GLEXT_PROTOTYPES",
             "-DEGL_EGLEXT_PROTOTYPES", "-DVK_USE_PLATFORM_ANDROID_KHR", "-x", "c"]
    headers = []
    for folder in FOLDERS:
        for h in sorted((include / folder).glob("*.h")):
            name = str(h.relative_to(include))
            if not SKIP_HEADERS.match(name):
                headers.append(name)
    # One source with every header that compiles after the ones before it. A few conflict with one another (GLES 1
    # against 2): those go in a second source, and so on until only headers no C program can include are left.
    sums, rest = [], headers
    with tempfile.TemporaryDirectory() as tmp:
        source = Path(tmp) / "all.c"
        while rest:
            good, bad = [], []
            for h in rest:
                source.write_text("".join(f"#include <{x}>\n" for x in good + [h]))
                (good if subprocess.run([*clang, source], capture_output=True).returncode == 0 else bad).append(h)
            source.write_text("".join(f"#include <{x}>\n" for x in good))
            sums.append(subprocess.run([*clang, "-Xclang", "-ast-dump", "-fno-color-diagnostics", source], capture_output=True, text=True, check=True).stdout)
            headers = [h for h in headers if h not in bad] if not good else headers
            rest = bad if good else []
    return "\n".join(sums), headers


def argument(t, typedefs):
    """A GL argument's letter in native/gles_abi.h."""
    while t in typedefs and "*" not in t:
        t = re.sub(r"\b(const|volatile)\b", "", typedefs[t]).strip()
    letters = {"float": "f", "double": "f", "unsigned char": "b", "signed char": "c", "unsigned short": "h", "short": "s"}
    if "*" in t or t in ("long", "unsigned long", "long long", "unsigned long long"):
        return "p"
    if t not in letters and t not in ("int", "unsigned int"):
        sys.exit(f"gen-ndk-returns: a GL argument of type {t}: say how macOS passes it (native/gles_abi.h)")
    return letters.get(t, "i")


def gles_abi(functions, typedefs):
    """[(name, letters)] of the GL functions, extensions too, with an argument narrower than an int, or with stack
    arguments that macOS packs elsewhere than Android (one after an int that stands where eight bytes would)."""
    out = []
    for name, signature in sorted(functions.items()):
        if not re.match(r"gl[A-Z]", name) or name == "glDrawVkImageNV":  # (nine floats, for a Vulkan image: never here)
            continue
        ps = [p.strip() for p in signature[signature.index("(") + 1:signature.rindex(")")].split(",")]
        letters = "".join(argument(p, typedefs) for p in ps if p != "void")
        assert letters.count("f") <= 8, f"{name}: floats on the stack"
        whole = letters.replace("f", "")
        assert len(whole) <= 16, f"{name}: more stack arguments than GLES_STACK (native/elfloader.h)"
        android = [8 * i for i in range(len(whole[8:]))]
        mac, at = [], 0
        for c in whole[8:]:
            size = {"p": 8, "i": 4, "h": 2, "s": 2}.get(c, 1)
            at = -(-at // size) * size
            mac.append(at)
            at += size
        if mac != android or set(letters) & set("bchs"):
            out.append((name, letters))
    return out


def main():
    home = ndk()
    tool = Path(glob.glob(str(home / "toolchains/llvm/prebuilt/*"))[0])
    api = max(int(p.name) for p in (tool / "sysroot/usr/lib/aarch64-linux-android").iterdir() if p.name.isdigit())
    symbols = exports(tool, api)
    text, headers = ast(tool, api)
    typedefs = {m[1]: m[2] for m in re.finditer(r"TypedefDecl .*? (?:implicit )?(?:referenced )?(\w+) '([^']*)'(?::'[^']*')?$", text, re.M)}
    functions = {m[1]: m[2] for m in re.finditer(r"FunctionDecl .*? (?:implicit )?(?:used |referenced )?(\w+) '([^']*)'", text)}

    def clean(t):
        return re.sub(r"\s+", " ", re.sub(r"\b(const|volatile|restrict|extern|_Nonnull|_Nullable|_Null_unspecified)\b", " ", t)).strip()

    def failure(name, signature):
        """'0' zero or NULL, 'E' an error number, None the default (or nothing a caller reads: void, floating point)."""
        ret = clean(signature[:signature.index("(")])
        seen = set()
        while ret in typedefs and ret not in seen:
            if ret in ONES:
                return None
            if ret in ("EGLint", "UBool"):
                return "0"
            seen.add(ret)
            signature = typedefs[ret]
            ret = clean(signature)
        if "*" in ret or "(" in ret:
            return "0"
        if ret in ("void", "float", "double", "long double") or ret.startswith("enum"):
            return None
        if ret in ("_Bool", "bool") or ret.startswith(("unsigned", "struct", "union")):
            return "0"
        if ERROR_NUMBERS.fullmatch(name) and ret == "int":
            return "E"
        return "0" if PREDICATES.fullmatch(name) else None

    table = {}
    for name, function in symbols.items():
        if name.startswith("_Z"):
            continue  # C++ operators: new is never missing
        kind = ("D" if not function else failure(name, functions[name]) if name in functions else None)
        if not kind and re.match(r"(gl|egl)[A-Z]", name) and name in functions and not functions[name].startswith("void"):
            kind = "-"  # missing_stub takes an undeclared gl* or egl* name for a 0
        if function and name not in functions and UNDECLARED_POINTERS.fullmatch(name):
            kind = "0"
        if name in ("sbrk", "shmat"):
            kind = "-"  # (void *)-1, not NULL
        if kind:
            table[name] = kind
    blob, offsets, lines = 0, [], []
    for name in sorted(table):
        offsets.append(blob)
        lines.append(f'"{table[name]}{name}\\0"')
        blob += len(name) + 2
    assert blob < 65536, "ndk_offsets needs a wider type"

    def wrap(items, sep):
        rows, row = [], "   "
        for x in items:
            if len(row) + len(x) + 2 > 120:
                rows.append(row)
                row = "   "
            row += " " + x + sep
        return "\n".join(rows + [row])

    unknown = sorted(n for n, f in symbols.items() if f and n not in functions and not n.startswith("_Z"))
    (ROOT / "native/ndk_returns.h").write_text(f"""// Generated by scripts/gen-ndk-returns.py from NDK {home.name} (API {api}): do not edit.
// What a missing import of an NDK function returns as that function's failure: '0' is 0, NULL or false, 'E' an error
// number (ENOSYS), '-' is -1, 'D' not a function but a variable (it reads as zeros). A name that is not here fails with -1 and
// errno ENOSYS, or returns nothing a caller reads from x0 (void, floating point).
#include <stdint.h>
#include <string.h>

// Sorted by name; each entry is its kind, then the name.
static const char ndk_names[] =
{wrap(lines, "")};

static const uint16_t ndk_offsets[] = {{
{wrap([str(o) for o in offsets], ",")}
}};

static char ndk_failure(const char *name) {{
  size_t lo = 0, hi = sizeof ndk_offsets / sizeof ndk_offsets[0];
  while (lo < hi) {{
    size_t mid = (lo + hi) / 2;
    int c = strcmp(name, ndk_names + ndk_offsets[mid] + 1);
    if (!c) return ndk_names[ndk_offsets[mid]];
    if (c < 0) hi = mid;
    else lo = mid + 1;
  }}
  return 0;
}}
""")
    abi = gles_abi(functions, typedefs)
    (ROOT / "native/gles_abi.h").write_text(f"""// Generated by scripts/gen-ndk-returns.py from NDK {home.name} (API {api}): do not edit.
// The GL functions with an argument that macOS's C code does not find where Android's puts it, or not as wide: b, c an
// unsigned and a signed byte, h, s a short, i an int, p eight bytes, f a floating-point one.
#include <string.h>

// Sorted by name; each entry is the name, then the letter of each argument.
static const char *const gles_abi[][2] = {{
{wrap([f'{{"{n}", "{a}"}}' for n, a in abi], ",")}
}};

static const char *gles_args(const char *name) {{
  size_t lo = 0, hi = sizeof gles_abi / sizeof gles_abi[0];
  while (lo < hi) {{
    size_t mid = (lo + hi) / 2;
    int c = strcmp(name, gles_abi[mid][0]);
    if (!c) return gles_abi[mid][1];
    if (c < 0) hi = mid;
    else lo = mid + 1;
  }}
  return NULL;
}}
""")
    takes = dict(FORTIFY)
    for name, signature in functions.items():
        if symbols.get(name):
            if "...)" in signature:
                takes[name] = "variadic"
            elif "va_list" in signature:
                takes[name] = "va_list"
    (ROOT / "scripts/ndk-variadics.tsv").write_text(
        f"# Generated by scripts/gen-ndk-returns.py from NDK {home.name} (API {api}): functions taking variable arguments or a va_list.\n"
        + "".join(f"{n}\t{k}\n" for n, k in sorted(takes.items())))
    print(f"{len(headers)} headers, {len(symbols)} symbols, {len(table)} in native/ndk_returns.h, {len(abi)} in native/gles_abi.h, {len(takes)} variadic; "
          f"no declaration (default failure): {' '.join(unknown)}")


if __name__ == "__main__":
    main()
