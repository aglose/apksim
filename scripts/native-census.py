#!/usr/bin/env python3
"""The native census: for every symbol of the NDK's libraries, what an app's native code gets from apksim.

scripts/native-census.tsv has a row per symbol (or per library, for those nothing here implements) with a status for the
Mac and for the Linux image:
  shim          a table of native/ has it
  host-same     the host's function of that name behaves as Android's does: reviewed, and bound by name
  host-differs  the host exports the name, but not as Android's: never bound, the reason is in the note
  missing       nobody has it
Only `host-same` names are bound to the host's libraries (native/native_census.h, made from the census; bionic_lookup);
any other name without a shim is a missing import (native.md "The native census").

  scripts/native-census.py             check (CI quick check; needs no NDK, uses one of the census's version if installed)
  scripts/native-census.py --update    rewrite native/native_census.h, and with an NDK add the symbols it has that the
                                       census lacks, as `unclassified` (the check fails until each has a status)
  scripts/native-census.py --compare mac|arm64|x86_64 [--headers DIR]
                                       compile the NDK's headers and the host's and write into the census's `differs`
                                       column, for each function, what of its prototype, structs and constants is not
                                       the same. DIR is a Linux image's /usr/include (for arm64 and x86_64).
"""
import argparse, glob, importlib.util, re, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CENSUS = ROOT / "scripts/native-census.tsv"
TABLE = ROOT / "native/native_census.h"
OSES = ("mac", "arm64", "x86_64")  # the Mac, and the Linux image's two architectures
STATUSES = {"shim", "host-same", "host-differs", "missing"}
# Nothing here implements a function of these (elf_system_lib): one row each, whatever they export.
WHOLE = {"libvulkan.so", "libaaudio.so", "libOpenSLES.so", "libOpenMAXAL.so", "libmediandk.so", "libcamera2ndk.so", "libicu.so",
         "libneuralnetworks.so", "libnativewindow.so", "libbinder_ndk.so", "libamidi.so", "libsync.so", "libnativehelper.so"}
HEAD = """# What an app's native code gets for each symbol of the NDK (scripts/native-census.py; native.md "The native census").
# linux is one status, or ARM64/X86_64 where the two differ. differs is written by --compare: what the NDK's headers and
# the host's do not agree on, per host. A host-same row with something there, and every host-differs row, says why in note.
"""
COLUMNS = ("symbol", "library", "mac", "linux", "differs", "note")


def sibling(name):
    spec = importlib.util.spec_from_file_location(name.replace("-", "_"), ROOT / f"scripts/{name}.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


class Row:
    def __init__(self, symbol, library, mac="unclassified", linux="unclassified", differs="", note=""):
        self.symbol, self.library, self.differs, self.note = symbol, library, differs, note
        arm64, _, x86_64 = linux.partition("/")
        self.status = {"mac": mac, "arm64": arm64, "x86_64": x86_64 or arm64}

    def line(self):
        a, x = self.status["arm64"], self.status["x86_64"]
        return "\t".join((self.symbol, self.library, self.status["mac"], a if a == x else f"{a}/{x}", self.differs, self.note)).rstrip("\t")

    def differences(self):
        """What --compare wrote: host -> text."""
        return dict(part.split(": ", 1) for part in self.differs.split("; ") if part)


def read(path=CENSUS):
    """(NDK version, rows) of the census; a library's row has the symbol `*`."""
    version, rows = "", []
    for line in path.read_text().splitlines():
        if line.startswith("# NDK "):
            version = line[6:]
        elif line and not line.startswith("#") and not line.startswith("symbol\t"):
            fields = line.split("\t")
            rows.append(Row(*fields))
    return version, rows


def write(version, rows):
    rows = sorted(rows, key=lambda r: (r.symbol != "*", r.symbol, r.library))
    CENSUS.write_text(HEAD + f"# NDK {version}\n" + "\t".join(COLUMNS) + "\n" + "".join(r.line() + "\n" for r in rows))


def header(rows):
    """native/native_census.h: the host-same names, sorted, each with a bit per host."""
    bits = {os: 1 << i for i, os in enumerate(OSES)}
    names = sorted((r.symbol, sum(bits[os] for os in OSES if r.status[os] == "host-same")) for r in rows)
    names = [(n, b) for n, b in names if b]
    lines, row, offsets, at = [], "   ", [], 0
    for n, b in names:
        item = f' "\\{b}{n}\\0"'
        if len(row) + len(item) > 120:
            lines.append(row)
            row = "   "
        row += item
        offsets.append(at)
        at += len(n) + 2
    lines.append(row)
    numbers, row = [], "   "
    for o in offsets:
        if len(row) + len(str(o)) + 2 > 120:
            numbers.append(row)
            row = "   "
        row += f" {o},"
    numbers.append(row)
    assert at < 65536, "census_offsets needs a wider type"
    return ("""// Generated by scripts/native-census.py --update from scripts/native-census.tsv: do not edit.
// The names an import or a dlsym may take from the host's libraries because the host's function behaves as Android's.
#include <stddef.h>
#include <stdint.h>
#include <string.h>

#if defined __APPLE__
#define CENSUS_HOST 1
#elif defined __aarch64__
#define CENSUS_HOST 2
#else
#define CENSUS_HOST 4
#endif

// Sorted by name; each entry is the hosts it holds for (CENSUS_HOST's bits), then the name.
static const char census_names[] =
""" + "\n".join(lines) + """;

static const uint16_t census_offsets[] = {
""" + "\n".join(numbers) + """
};

static int census_host_same(const char *name) {
  size_t lo = 0, hi = sizeof census_offsets / sizeof census_offsets[0];
  while (lo < hi) {
    size_t mid = (lo + hi) / 2;
    const char *entry = census_names + census_offsets[mid];
    int c = strcmp(name, entry + 1);
    if (!c) return *entry & CENSUS_HOST;
    if (c < 0) hi = mid;
    else lo = mid + 1;
  }
  return 0;
}
""")


# ---- the NDK's side, where one is installed

def ndk_symbols(version):
    """{symbol: libraries} of the installed NDK for both 64-bit ABIs, or None without an NDK (of VERSION, when given)."""
    gen = sibling("gen-ndk-returns")
    try:
        home = gen.ndk()
    except SystemExit:
        return None, None
    tool = Path(glob.glob(str(home / "toolchains/llvm/prebuilt/*"))[0])
    api = max(int(p.name) for p in (tool / "sysroot/usr/lib/aarch64-linux-android").iterdir() if p.name.isdigit())
    found = f"{home.name} (API {api})"
    if version and found != version:
        return None, found
    out = {}
    for arch in ("aarch64", "x86_64"):
        for lib in sorted((tool / f"sysroot/usr/lib/{arch}-linux-android/{api}").glob("*.so")):
            if lib.name == "libc++.so":
                continue  # a linker script
            for line in subprocess.run([tool / "bin/llvm-nm", "-D", "--defined-only", lib], capture_output=True, text=True, check=True).stdout.splitlines():
                out.setdefault(line.split()[2].split("@")[0], set()).add(lib.name)
    return out, found


def names_of(libraries):
    short = lambda n: n.removesuffix(".so").removeprefix("lib")
    return ",".join(sorted(short(n) for n in libraries))


# ---- the check

def check(version, rows):
    bad = []
    so = sibling("so-imports")
    by_name, wholes = {}, {r.library for r in rows if r.symbol == "*"}
    for r in rows:
        if r.symbol == "*":
            if not r.note:
                bad.append(f"{r.library}: a library's row says why nothing of it is there (note)")
            continue
        if r.symbol in by_name:
            bad.append(f"{r.symbol}: two rows")
        by_name[r.symbol] = r
        differences = r.differences()
        for os, status in r.status.items():
            if status not in STATUSES:
                bad.append(f"{r.symbol}: {status} on {os}: give it a status (native.md \"The native census\")")
            if not r.note and (status == "host-differs" and os not in differences or status == "host-same" and os in differences):
                bad.append(f"{r.symbol}: {status} on {os} needs a reason in its note"
                           + (f" (the headers differ: {differences[os]})" if os in differences else ""))
    if rows != sorted(rows, key=lambda r: (r.symbol != "*", r.symbol, r.library)):
        bad.append("scripts/native-census.tsv is not sorted: run scripts/native-census.py --update")

    # Every NDK symbol has a row: the NDK itself where the census's version is installed, else what is checked in of it.
    generated = re.search(r"from NDK (.*): do not edit", (ROOT / "native/ndk_returns.h").read_text())[1]
    if generated != version:
        bad.append(f"native/ndk_returns.h is from NDK {generated}, the census from {version}: run scripts/native-census.py --update")
    symbols, _ = ndk_symbols(version)
    variadic = [line.split("\t")[0] for line in (ROOT / "scripts/ndk-variadics.tsv").read_text().splitlines() if not line.startswith("#")]
    if symbols is None:
        symbols = {n: {"libc.so"} for n in variadic}
    for name, libraries in sorted(symbols.items()):
        if name not in by_name and {names_of([n]) for n in libraries} - wholes:
            bad.append(f"{name} ({names_of(libraries)}): not in the census: run scripts/native-census.py --update and classify it")

    # The shim's tables and the census name the same functions.
    for os in OSES:
        shims = so.shim_symbols(os == "mac", os)
        listed = {n for n, r in by_name.items() if r.status[os] == "shim"}
        for name in sorted(shims - listed):
            bad.append(f"{name}: in the {os} shim's tables, and {by_name[name].status[os] if name in by_name else 'not'} in the census: make it `shim`")
        for name in sorted(listed - shims):
            bad.append(f"{name}: `shim` on {os} in the census, but no table of native/ has it")

    # What dlopen answers NULL for has one row a library.
    loader = re.search(r"static const char \*none\[\] = \{([^}]+)\}", (ROOT / "native/elfloader.c").read_text())
    for name in sorted({names_of([n]) for n in re.findall(r'"([^"]+)"', loader[1])} - wholes):
        bad.append(f"lib{name}.so: nothing of it is implemented (elf_system_lib), so it has one row, `*`")

    # macOS passes variable arguments on the stack and has another va_list: one of its own by name reads garbage.
    if len(variadic) < 60 or "printf" not in variadic:
        bad.append("scripts/ndk-variadics.tsv is incomplete: run scripts/gen-ndk-returns.py")
    for name in variadic:
        if name in by_name and by_name[name].status["mac"] == "host-same":
            bad.append(f"{name}: takes variable arguments or a va_list, so macOS's is never Android's: add a THUNK (or an AVaList "
                       "function) to native/bionic.c, or make it host-differs")
    if not TABLE.exists() or TABLE.read_text() != header(rows):
        bad.append("native/native_census.h is stale: run scripts/native-census.py --update")
    for line in bad[:60]:
        print(line, file=sys.stderr)
    if bad:
        print(f"native-census: {len(bad)} problems", file=sys.stderr)
        return 1
    count = lambda os: ", ".join(f"{sum(r.status[os] == s for r in by_name.values())} {s}" for s in ("shim", "host-same", "host-differs", "missing"))
    print(f"native-census: {len(by_name)} symbols (NDK {version}); Mac: {count('mac')}; Linux arm64: {count('arm64')}")
    return 0


# ---- the comparison

# The constants a function exchanges, by name: a C prototype says only `int`. Those of families that are the same
# everywhere (PROT_*, LOCK_*) are here too, so that a host or an NDK that changes one is noticed.
CONSTANTS = [
    (r"(open|openat)(64)?|creat|mkostemps?(64)?|pipe2|dup3|posix_openpt|posix_spawn_file_actions_addopen", r"O_(?!LARGEFILE)\w+"),
    (r"fcntl(64)?", r"F_\w+|FD_CLOEXEC"),
    (r"lseek(64)?|fseeko?(64)?|fseek", r"SEEK_\w+"), (r"gzseek(64)?|gzopen(64)?|gzdopen", r"SEEK_(SET|CUR)"),
    (r"mmap(64)?", r"(MAP|PROT)_\w+"), (r"mprotect", r"PROT_\w+"), (r"msync", r"MS_\w+"), (r"madvise", r"MADV_\w+"),
    (r"posix_madvise", r"POSIX_MADV_\w+"), (r"posix_fadvise(64)?", r"POSIX_FADV_\w+"), (r"mlockall", r"MCL_\w+"), (r"flock", r"LOCK_\w+"),
    (r"lockf(64)?", r"F_(ULOCK|LOCK|TLOCK|TEST)"), (r"access|faccessat|euidaccess|eaccess", r"[FRWX]_OK"),
    (r"(faccess|fchmod|fchown|fstat|link|mkdir|mkfifo|mknod|readlink|rename|renameat2?|statx|symlink|unlink)(at)?(64)?|utimensat|statx", r"AT_(FDCWD|REMOVEDIR|EACCESS|SYMLINK\w*)|UTIME_\w+"), (r"chmod|fchmod|mkdir|umask|mkfifo|mknod", r"S_I[A-Z]+"), (r"futimens", r"UTIME_\w+"),
    (r"fnmatch", r"FNM_(?!NOSYS)\w+"), (r"glob(free)?(64)?", r"GLOB_\w+"), (r"reg(comp|exec|error)", r"REG_\w+"), (r"fts_\w+", r"FTS_\w+"),
    (r"n?ftw(64)?", r"FTW_\w+"), (r"nl_langinfo(_l)?", r"CODESET|RADIXCHAR|THOUSEP|[DT]_FMT|D_T_FMT|DAY_1|MON_1|YESEXPR"),
    (r"setlocale", r"LC_(?!\w+_MASK)\w+"), (r"newlocale", r"LC_\w+_MASK"),
    (r"(get|free)addrinfo", r"(AI|EAI|SOCK)_\w+|AF_(?!MAX)\w+"), (r"getnameinfo", r"(NI|EAI)_\w+|AF_(?!MAX)\w+"), (r"gai_strerror", r"EAI_\w+"), (r"(get|free)ifaddrs", r"IFF_\w+|AF_(?!MAX)\w+"),
    (r"socket|socketpair|inet_ntop|inet_pton|gethostby(addr|name2)(_r)?", r"AF_(?!MAX)\w+|SOCK_\w+"), (r"[gs]etsockopt", r"(SO|SOL|IP|IPV6|TCP)_\w+"),
    (r"(send|recv)(msg|to|from|mmsg|mmsg64)?", r"MSG_\w+"), (r"shutdown", r"SHUT_\w+"), (r"p?poll(64)?", r"POLL\w+"),
    (r"accept4", r"SOCK_\w+"), (r"h(error|strerror)|gethostbyname|res_n?(query|search)", r"HOST_NOT_FOUND|TRY_AGAIN|NO_RECOVERY|NO_DATA"),
    (r"openlog|setlogmask|v?syslog", r"LOG_(?!NFAC)\w+"), (r"wait(pid|4|3)?|system|pclose", r"W(NOHANG|UNTRACED|CONTINUED)|SIG(CHLD|USR[12]|BUS)"),
    (r"waitid", r"P_\w+|W[A-Z]+"), (r"clock_\w+|timer_create|timespec_get(res)?|pthread_condattr_[gs]etclock", r"CLOCK_\w+|TIME_UTC|TIMER_ABSTIME"),
    (r"clock", r"CLOCKS_PER_SEC"), (r"[gs]etitimer", r"ITIMER_\w+"), (r"[gs]etpriority", r"PRIO_(PROCESS|PGRP|USER)"),
    (r"sched_get_priority_(min|max)|sched_[gs]etscheduler|pthread_(attr_)?[gs]etsched(param|policy)", r"SCHED_(OTHER|NORMAL|FIFO|RR|BATCH|IDLE)"),
    (r"[gsp]r?e?tr?limit(64)?|[gs]etrlimit(64)?", r"RLIM(IT)?_\w+"), (r"getrusage", r"RUSAGE_\w+"),
    (r"fe(get|set)round", r"FE_(TONEAREST|DOWNWARD|UPWARD|TOWARDZERO)"),
    (r"fe(clear|test|raise|getexcept|setexcept)\w*|fe(enable|disable)except", r"FE_(INVALID|DIVBYZERO|OVERFLOW|UNDERFLOW|INEXACT|ALL_EXCEPT)"),
    (r"__fpclassify\w*", r"FP_(INFINITE|NAN|NORMAL|SUBNORMAL|ZERO)"), (r"ilogb[fl]?", r"FP_ILOGB\w+"),
    (r"pthread_attr_[gs]etdetachstate", r"PTHREAD_CREATE_\w+"), (r"pthread_mutexattr_[gs]ettype", r"PTHREAD_MUTEX_(NORMAL|RECURSIVE|ERRORCHECK|DEFAULT)"),
    (r"pthread_mutexattr_[gs]etprotocol", r"PTHREAD_PRIO_\w+"), (r"pthread_\w+_[gs]etpshared|sem_init", r"PTHREAD_PROCESS_\w+"),
    (r"pthread_attr_[gs]etscope", r"PTHREAD_SCOPE_\w+"), (r"pthread_attr_[gs]etinheritsched", r"PTHREAD_(EXPLICIT|INHERIT)_SCHED"),
    (r"pthread_rwlockattr_[gs]etkind_np", r"PTHREAD_RWLOCK_PREFER\w+"), (r"mtx_init", r"mtx_(plain|timed|recursive)"),
    (r"sem(get|op|ctl|timedop)|shm(get|at|ctl)|msg(get|rcv|snd|ctl)", r"IPC_\w+|SEM_UNDO|SHM_\w+|MSG_NOERROR|(GET|SET)(VAL|ALL|PID|NCNT|ZCNT)"),
    (r"(sys|path|fpath)conf", r"_(SC|PC)_\w+"), (r"tc\w+|cf\w+", r"TC[A-Z]+|B9600|VMIN|VTIME|ICANON"), (r"ioctl", r"(TIO|FIO|SIO)\w+"),
    (r"posix_spawnattr_[gs]etflags", r"POSIX_SPAWN_\w+"), (r"dl(open|sym|vsym)|android_dlopen_ext", r"RTLD_\w+"), (r"mount|umount2", r"MS_\w+|MNT_\w+"),
    (r"(l|f)?setxattr", r"XATTR_\w+"), (r"reboot", r"RB_\w+"), (r"twalk", r"preorder|postorder|endorder|leaf"),
    (r"kill|killpg|raise|signal|sig(action|set|hold|ignore|pause|relse|interrupt|addset|delset|ismember|wait|queue)\w*|bsd_signal|pthread_kill|psig\w+|strsignal|tgkill"
     r"|posix_spawnattr_[gs]etsig\w+|sys_sig\w+", r"SIG(?!STKSZ)[A-Z0-9]+"),
    (r"strerror(_[rl])?|__gnu_strerror_r", r"E[A-Z]{3,}"), (r"inflate\w*|deflate\w*|(un)?compress2?|gz\w+", r"Z_[A-Z]\w+"),
    (r"posix_spawnp?|pthread_(join|detach|create)|clock_nanosleep", r"EAGAIN|EDEADLK|ENOSYS"),  # they return an error number
]
KEYWORDS = set("void char unchar short int unsigned signed long float double const bool restrict volatile complex".split())


class Target:
    """One side of the comparison: what its headers say of NAMES."""

    def __init__(self, clang, include, skip=()):
        self.clang, self.include = [str(c) for c in clang], include
        self.tmp = tempfile.TemporaryDirectory()
        self.headers = [h for h in HEADERS if h not in skip and any((i / h).exists() for i in include)]
        good = []
        for h in self.headers:
            if self.run("".join(f"#include <{x}>\n" for x in good + [h]), "-fsyntax-only").returncode == 0:
                good.append(h)
        self.left_out = [h for h in self.headers if h not in good]
        self.headers = good
        self.prefix = "".join(f"#include <{x}>\n" for x in good)

    def run(self, source, *args):
        path = Path(self.tmp.name) / "probe.cc"
        path.write_text(source)
        return subprocess.run([*self.clang, "-w", "-D_GNU_SOURCE", "-D_DARWIN_C_SOURCE", "-U_FORTIFY_SOURCE", "-D_FORTIFY_SOURCE=0", "-D__BIONIC_NO_STDIO_FORTIFY",
                               "-nostdinc++", "-x", "c++", "-std=c++17", "-ferror-limit=0", "-fno-color-diagnostics", *args, str(path)],
                              capture_output=True, text=True)

    def probe(self, lines, before=""):
        """The LLVM IR of LINES, without those that do not compile."""
        start = self.prefix + before
        first = start.count("\n") + 1
        while True:
            r = self.run(start + "".join(x + "\n" for x in lines), "-S", "-emit-llvm", "-O0", "-o", "-")
            if r.returncode == 0:
                return r.stdout
            bad = {int(n) - first for n in re.findall(r"probe\.cc:(\d+):\d+: (?:fatal )?error", r.stderr) if int(n) >= first}
            if not bad:
                sys.exit("native-census: " + r.stderr[-2000:])
            lines = [x for i, x in enumerate(lines) if i not in bad]

    def values(self, expressions, before=""):
        ir = self.probe([f'extern "C" long long v_{i} = (long long)({e});' for i, e in enumerate(expressions)], before)
        found = re.findall(r"^@v_(\d+) = [^\n]*?global i64 (-?\d+)", ir, re.M)
        return {expressions[int(i)]: int(v) for i, v in found}

    def prototypes(self, names):
        """{name: its type, typedefs resolved}: the argument of a template instantiated with it, read off the mangled name."""
        ir = self.probe([f"int f_{i} = type<{i}>((decltype(&::{n}) *)0);" for i, n in enumerate(names)],
                        "template <int N, class T> int type(T *) { return 0; }\n")
        mangled = {int(i): m for m, i in re.findall(r"^define [^\n]*@(_Z4typeILi(\d+)E\w+)\(", ir, re.M)}
        text = subprocess.run(["c++filt", "-n"], input="\n".join(mangled.values()), capture_output=True, text=True, check=True).stdout.splitlines()
        return {names[i]: re.sub(r"^int type<\d+, (.*)>\(.*$", r"\1", t) for i, t in zip(mangled, text)}

    def constants(self):
        dump = self.run(self.prefix, "-dM", "-E").stdout
        tree = self.run(self.prefix, "-Xclang", "-ast-dump", "-fsyntax-only").stdout
        names = set(re.findall(r"^#define ([A-Za-z_]\w*) +\S", dump, re.M)) | set(re.findall(r"EnumConstantDecl .*? (\w+) '", tree))
        return self.values(sorted(n for n in names if any(re.fullmatch(c, n) for _, c in CONSTANTS)))

    def records(self, wanted):
        """{record: (size, [(offset, size, name, type)])} of the structs WANTED and of those they hold or point to."""
        out, todo = {}, set(wanted)
        while todo:
            names, todo = sorted(todo), set()
            # Each in a struct of its own, which names the typedef of an unnamed one too. Of the three spellings one
            # compiles (a typedef is no `struct`, and `stat` alone is the function).
            wrappers = [f"struct wrap_{i} {{ {t} {n} value; }}; constexpr int s_{i} = sizeof(wrap_{i});"
                        for i, (n, t) in enumerate((n, t) for n in names for t in ("struct", "union", ""))]
            r = self.run(self.prefix + "\n".join(wrappers), "-Xclang", "-fdump-record-layouts-complete", "-fsyntax-only")
            first = self.prefix.count("\n") + 1
            bad = {int(n) - first for n in re.findall(r"probe\.cc:(\d+):\d+: error", r.stderr)}
            found = {}
            for block in r.stdout.split("*** Dumping AST Record Layout")[1:]:
                lines = block.strip("\n").split("\n")
                head, size = re.match(r"\s*0 \| struct wrap_(\d+)$", lines[0]), re.search(r"\[sizeof=(\d+)", block)
                fields = [re.match(r"\s*(\d+)(?::[\d-]+)? \|     (\S.*?)(\w+)$", x) for x in lines[1:]]
                fields = [(int(f[1]), f[3], f[2].strip()) for f in fields if f]
                if head and size and fields and int(head[1]) not in bad:
                    found[int(head[1]) // 3] = wrappers[int(head[1])], int(size[1]), fields
            size_of = lambda i, f: f"sizeof((({found[i][0].split()[1]} *)0)->value.{f})"
            values = self.values([size_of(i, f) for i in found for _, f, _ in found[i][2]], "".join(w + "\n" for w, _, _ in found.values()))
            for i, n in enumerate(names):
                out[n] = None if i not in found else (found[i][1], [(at, values.get(size_of(i, f)), f, t) for at, f, t in found[i][2]])
                for _, _, t in found[i][2] if i in found else ():
                    todo |= set(re.findall(r"[A-Za-z_]\w*", t)) - KEYWORDS - {"struct", "union", "enum", "FILE", "DIR", "_Nullable", "_Nonnull", "_Null_unspecified"}
            todo -= set(out)
        return out


HEADERS = []


def plain(prototype):
    """Integers of one size are one to a caller whatever their names and signs, and so is what is const."""
    p = re.sub(r"\bconst\b", "", prototype).replace(" noexcept", "").replace("long long", "long").replace("signed char", "char").replace("unsigned char", "unchar")
    p = re.sub(r"\bunsigned (int|long)\b", r"\1", p)
    return re.sub(r"\bwchar_t\b", "int", p).replace("_IO_FILE", "__sFILE")


def compare(os, rows, headers):
    tool = Path(glob.glob(str(sibling("gen-ndk-returns").ndk() / "toolchains/llvm/prebuilt/*"))[0])
    include = tool / "sysroot/usr/include"
    HEADERS[:] = sorted(str(h.relative_to(include)) for f in ("", "arpa", "net", "netinet", "sys") for h in (include / f).glob("*.h")
                        if not re.match(r"(sys/_|jni|zconf|uconfig_local|libunwind|__|threads|uchar)", str(h.relative_to(include))))
    arch = "x86_64" if os == "x86_64" else "aarch64"
    ndk = Target([tool / "bin/clang", f"--target={arch}-linux-android35"], [include])
    if os == "mac":
        sdk = Path(subprocess.run(["xcrun", "--show-sdk-path"], capture_output=True, text=True, check=True).stdout.strip())
        host = Target(["/usr/bin/clang", "-target", "arm64-apple-macos13", "-isysroot", sdk, "-D_REENTRANT"], [sdk / "usr/include"])
    else:
        dirs = [Path(headers), Path(headers) / f"{arch}-linux-gnu"]
        host = Target([tool / "bin/clang", f"--target={arch}-linux-gnu", "-nostdlibinc", *[x for d in dirs if d.exists() for x in ("-isystem", d)]], dirs)
    # time64.h is for 32-bit ABIs; ucontext.h wants _XOPEN_SOURCE there. One more would leave its functions unjudged.
    if set(ndk.left_out) - {"time64.h"} or set(host.left_out) - ({"ucontext.h"} if os == "mac" else set()) or "stdio.h" not in host.headers:
        sys.exit(f"native-census: headers that are missing or do not compile: NDK {ndk.left_out}, host {host.left_out or host.include}")
    names = [r.symbol for r in rows if r.status[os] in ("host-same", "host-differs", "unclassified") and re.fullmatch(r"[a-zA-Z_]\w*", r.symbol) and not re.match(r"_Z|e?gl[A-Z]", r.symbol)]
    unread = [p for p, _ in CONSTANTS if not any(re.fullmatch(p, n) for n in names) and any(re.fullmatch(p, r.symbol) and r.status[os] in ("host-same", "host-differs") for r in rows)]
    if unread:
        sys.exit(f"native-census: no function is compared for {unread}")
    a, b = ndk.prototypes(names), host.prototypes(names)
    words = {w for p in (a, b) for t in p.values() for w in re.findall(r"[A-Za-z_]\w*", t)} - KEYWORDS
    ra, rb = ndk.records(words), host.records(words)
    ca, cb = ndk.constants(), host.constants()

    def struct(name, other, seen=()):
        x, y = ra.get(name), rb.get(other)
        if not x or not y or name in seen:
            return ""  # opaque on one side: only a pointer is passed around
        if x[0] != y[0]:
            return f"{name} is {x[0]} bytes against {y[0]}"
        fx, fy = x[1], y[1]
        named = lambda f: "" if re.match(r"_+(pad|unused|reserved|spare|lib)", f[2]) or f[2].startswith("__") else f[2]
        for p, q in zip(fx, fy):
            if p[:2] != q[:2] or (named(p) and named(q) and named(p) != named(q)):
                return f"{name}.{p[2]} ({p[1]} bytes at {p[0]} against {q[2]}, {q[1]} at {q[0]})"
        for p, q in zip(fx, fy):
            kinds = [[w for w in re.findall(r"[A-Za-z_]\w*", f[3]) if w not in KEYWORDS and w not in ("struct", "union") and not w.startswith("_N")] for f in (p, q)]
            for w, v in zip(*kinds):
                inner = struct(w, v, (*seen, name))
                if inner:
                    return inner
        return ""

    quad = os != "arm64"  # Android's 64-bit long double is IEEE quad, on a Mac it is a double and on x86_64 Linux the x87's
    for r in rows:
        d = r.differences()
        d.pop(os, None)
        n = r.symbol
        if n in names:
            found = []
            x, y = a.get(n), b.get(n)
            if x and not y:
                found.append("not in the host's headers")
            elif y and not x:
                found.append("not in the NDK's headers")
            elif not x:
                found.append("declared nowhere")
            else:
                if quad and "long double" in x:
                    found.append("long double is 16 bytes, IEEE quad, against " + ("8" if os == "mac" else "x87's 10"))
                p, q = plain(x), plain(y)
                if p.startswith("void (") and not q.startswith("void ("):
                    q = "void " + q[q.index("("):]  # a result nobody reads
                wx, wy = ([w for w in re.findall(r"\w+|[^\w\s]", t)] for t in (p, q))
                word = lambda w: w in KEYWORDS and w != "void" or not re.match(r"[A-Za-z_]", w)
                if len(wx) != len(wy) or any(s != t and (word(s) or word(t)) for s, t in zip(wx, wy)):
                    found.append(f"{x} against {y}".replace(" (*)", " "))
                else:
                    found += sorted({s for s in (struct(s, t) for s, t in zip(wx, wy) if not word(s)) if s})
            for functions, pattern in CONSTANTS:
                if re.fullmatch(functions, n):
                    c = [f"{k} {ca[k]}/{cb[k]}" for k in sorted(ca) if k in cb and ca[k] != cb[k] and re.fullmatch(pattern, k)]
                    if c:
                        found.append(", ".join(c[:4]) + (f" and {len(c) - 4} more" if len(c) > 4 else ""))
            if found:
                d[os] = ", ".join(found).replace(";", ",")
        r.differs = "; ".join(f"{k}: {d[k]}" for k in OSES if k in d)


def main():
    p = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    p.add_argument("--update", action="store_true")
    p.add_argument("--compare", choices=OSES)
    p.add_argument("--headers", help="with --compare arm64 or x86_64: that Linux's /usr/include")
    a = p.parse_args()
    version, rows = read()
    if a.compare:
        if a.compare != "mac" and not a.headers:
            p.error("--compare for Linux needs --headers")
        compare(a.compare, rows, a.headers)
        write(version, rows)
        return
    if a.update:
        symbols, found = ndk_symbols(None)
        if symbols:
            known, wholes = {r.symbol for r in rows}, {r.library for r in rows if r.symbol == "*"}
            new = sorted(n for n, libs in symbols.items() if n not in known and {names_of([x]) for x in libs} - wholes)
            rows += [Row(n, names_of(symbols[n])) for n in new]
            version = found
            if new:
                print(f"{len(new)} new symbols to classify: {' '.join(new[:20])}")
        write(version, rows)
        _, rows = read()
        TABLE.write_text(header(rows))
        return
    sys.exit(check(version, rows))


if __name__ == "__main__":
    main()
