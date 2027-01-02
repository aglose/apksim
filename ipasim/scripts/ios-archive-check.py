#!/usr/bin/env python3
"""Runs native/ios/common/ios_archive.m on hostile archives, on Linux (and on a Mac).

The .ipa an iOS runner opens is untrusted. This builds the file's C code (all but the Info.plist reader, which needs
Foundation) with the mock SDK headers of ios-native-syntax-check.py and checks, with the real unzip and zip:
  - the validator refuses what unzip would extract differently from what was validated, or would ask a password for;
  - of several apps in one archive, and of a universal binary, it sees what scripts/ios_archive.py sees;
  - ordinary archives, links inside the bundle and names such as "App[1].ipa" extract;
  - an import or an export that cannot be completed says so, and an import then leaves the old data;
  - folders nested deep fit the 512 KB stack of a control connection's thread;
  - a program it runs and that fails, dies or hangs is reported as just that, with its words;
  - mutated archives and Mach-O files do not trip AddressSanitizer or UBSan.
Needs clang, unzip and zip; no network.
"""
import importlib.util
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "native/ios/common/ios_archive.m"
NOBODY = 65534
sys.path.insert(0, str(ROOT / "scripts"))
import ios_archive  # noqa: E402

DRIVER = r"""
#include "ios_archive.h"
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#ifndef __APPLE__
extern char **environ;
char ***_NSGetEnviron(void) { return &environ; }
#endif

static char **A;
static int failed;

static void report(bool ok, const char *err) {
  printf("%s %s\n", ok ? "ok" : "no", err);
  failed = !ok;
}

static void mutate(const char *path, const char *scratch, int rounds) {
  static unsigned char orig[1 << 20], buf[1 << 20];
  FILE *f = fopen(path, "rb");
  size_t len = f ? fread(orig, 1, sizeof(orig), f) : 0;
  if (f) fclose(f);
  if (len == 0) { report(false, "cannot read"); return; }
  srandom(1);
  for (int r = 0; r < rounds; r++) {
    static const unsigned char edge[] = {0, 1, 0x7f, 0x80, 0xff};
    memcpy(buf, orig, len);
    for (int k = (int)(random() % 6); k >= 0; k--) {
      buf[(size_t)random() % len] = random() % 2 ? edge[random() % 5] : (unsigned char)random();
    }
    size_t n = random() % 4 ? len : (size_t)random() % len;
    if (!(f = fopen(scratch, "wb"))) { report(false, "cannot write"); return; }
    fwrite(buf, 1, n, f);
    fclose(f);
    char err[256] = {0};
    ApksimMachoInfo info;
    (void)apksim_validate_zip(scratch, err, sizeof(err));
    (void)apksim_inspect_macho(scratch, &info);
  }
  report(true, "");
}

static void *run(void *arg) {
  (void)arg;
  char err[512] = {0};
  uint64_t bytes = 0;
  if (!strcmp(A[1], "validate")) report(apksim_validate_zip(A[2], err, sizeof(err)), err);
  else if (!strcmp(A[1], "unzip")) report(apksim_safe_unzip(A[2], A[3], err, sizeof(err)), err);
  else if (!strcmp(A[1], "pack")) report(apksim_pack_container(A[2], A[3], &bytes, err, sizeof(err)), err);
  else if (!strcmp(A[1], "unpack")) report(apksim_unpack_container(A[2], A[3], err, sizeof(err)), err);
  else if (!strcmp(A[1], "rm")) report(apksim_remove_tree(A[2]), "");
  else if (!strcmp(A[1], "app")) {
    ApksimIosAppInfo info;
    bool ok = apksim_unpack_ios_bundle(A[2], A[3], &info);
    report(ok, ok ? info.app_bundle_path + strlen(A[3]) + strlen("/bundle/") : info.error);
  } else if (!strcmp(A[1], "macho")) {
    ApksimMachoInfo info;
    bool ok = apksim_inspect_macho(A[2], &info);
    snprintf(err, sizeof(err), "arm64=%d x86_64=%d device=%d simulator=%d", info.has_arm64, info.has_x86_64,
             info.has_device_slice, info.has_simulator_slice);
    report(ok, err);
  }
  else if (!strcmp(A[1], "spawn")) {  // LIMIT_MS PROGRAM ARGS...: how it ended, and what the older call gives
    ApksimSpawnEnd end;
    char *out = NULL, *plain = NULL;
    int rc = apksim_spawn_run((const char *const *)A + 3, NULL, NULL, atoi(A[2]), true, &out, NULL, &end);
    apksim_spawn_describe(&end, out, err, sizeof(err));
    int rc2 = apksim_spawn_exec((const char *const *)A + 3, NULL, NULL, atoi(A[2]), true, &plain, NULL);
    report(rc == rc2 && (end.timeout_ms == 0 || !plain), err);
    free(out);
    free(plain);
  }
  else mutate(A[2], A[3], atoi(A[4]));
  return NULL;
}

int main(int argc, char **argv) {
  (void)argc;
  A = argv;
  pthread_attr_t at;
  pthread_attr_init(&at);
  pthread_attr_setstacksize(&at, STACK_KB * 1024);
  pthread_t t;
  if (pthread_create(&t, &at, run, NULL) != 0) return 3;
  pthread_join(t, NULL);
  return failed;
}
"""


def portable_source(tmp: Path) -> tuple[Path, list[str]]:
    """ios_archive.m as C, without the Info.plist reader, and the flags to build it here (ios-install-check.py too)."""
    text = SOURCE.read_text(encoding="utf-8")
    start = text.index("// ---- Info.plist Reader ----")
    end = text.index("// ---- Pure-C ZIP Central Directory Validator")
    stub = ("bool apksim_read_app_info(const char *p, ApksimIosAppInfo *i) "
            "{ memset(i, 0, sizeof(*i)); snprintf(i->app_bundle_path, sizeof(i->app_bundle_path), \"%s\", p); return true; }\n")
    text = (text[:start] + stub + text[end:]).replace("#import <Foundation/Foundation.h>\n", "").replace("#import", "#include")
    (tmp / "ios_archive.c").write_text(text, encoding="utf-8")
    if sys.platform == "darwin":
        return tmp / "ios_archive.c", []
    spec = importlib.util.spec_from_file_location("syntax", ROOT / "scripts/ios-native-syntax-check.py")
    syntax = importlib.util.module_from_spec(spec)
    sys.modules["syntax"] = syntax
    spec.loader.exec_module(syntax)
    inc, _ = syntax.materialize_mock_sdk(tmp / "sdk")
    return tmp / "ios_archive.c", ["-I", str(inc)]


def build(tmp: Path) -> tuple[Path, Path]:
    """The driver with the sanitizers, and without them on a Mac's thread stack and PATH_MAX."""
    source, sdk = portable_source(tmp)
    text = source.read_text(encoding="utf-8")
    (tmp / "ios_archive_mac.c").write_text(re.sub(r"\bPATH_MAX\b", "1024", text), encoding="utf-8")
    (tmp / "driver.c").write_text(DRIVER, encoding="utf-8")
    flags = ["-O1", "-g", "-pthread", "-D_GNU_SOURCE", "-I", str(SOURCE.parent), *sdk]
    out = []
    for name, src, extra in (("asan", "ios_archive.c", ["-DSTACK_KB=8192", "-fsanitize=address,undefined",
                                                        "-fno-sanitize-recover=undefined"]),
                             ("mac", "ios_archive_mac.c", ["-DSTACK_KB=512"])):
        subprocess.run(["clang", *flags, *extra, str(tmp / "driver.c"), str(tmp / src), "-o", str(tmp / name)], check=True)
        out.append(tmp / name)
    return out[0], out[1]


def entry(name, data=b"x", mode=0o100644, flags=0, extra=b""):
    return (name.encode(), data, mode, flags, extra)


def link(name, target):
    return entry(name, target.encode(), 0o120777)


def make_zip(entries, comment=b"", base=0) -> bytes:
    out, cd = bytearray(), bytearray()
    for name, data, mode, flags, extra in entries:
        crc, off = zlib.crc32(data), base + len(out)
        out += struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, flags, 0, 0, 0x5A21, crc, len(data), len(data), len(name), len(extra))
        out += name + extra + data
        cd += struct.pack("<IHHHHHHIIIHHHHHII", 0x02014B50, (3 << 8) | 20, 20, flags, 0, 0, 0x5A21, crc, len(data), len(data),
                          len(name), len(extra), 0, 0, 0, mode << 16, off) + name + extra
    end = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, len(entries), len(entries), len(cd), base + len(out), len(comment))
    return bytes(out + cd + end + comment)


def macho(cpu=0x0100000C, platform=2) -> bytes:
    cmds = struct.pack("<IIIIII", 0x32, 24, platform, 15 << 16, 17 << 16, 0) + struct.pack("<IIIIII", 0x2C, 24, 4096, 4096, 0, 0)
    return struct.pack("<IiiIIIII", 0xFEEDFACF, cpu, 0, 2, 2, len(cmds), 0, 0) + cmds + bytes(64)


def fat(endian, wide, slices) -> bytes:
    head, body = struct.pack(endian + "II", 0xCAFEBABF if wide else 0xCAFEBABE, len(slices)), b""
    for cpu, data in slices:
        off = 4096 + len(body)
        head += struct.pack(endian + ("IIQQII" if wide else "IIIII"), cpu, 0, off, len(data), 12, *([0] if wide else []))
        body += data
    return head.ljust(4096, b"\0") + body


APP = "Payload/App.app/"
GOOD = [entry(APP + "Info.plist"), entry(APP + "App", macho(), 0o100755), entry("./" + APP + "dotted"),
        entry(APP + "Fw/Versions/A/Fw"), link(APP + "Fw/Fw", "Versions/A/Fw"), link(APP + "gone", "not/there")]


def refused() -> dict[str, bytes]:
    fine = (APP + "fine").encode()
    other = (APP + "../../../out/pwn").encode()
    unicode_path = struct.pack("<HHBI", 0x7075, 5 + len(other), 1, zlib.crc32(fine)) + other
    # A second archive in the first one's comment: a parser that skips the last end record sees the first.
    first = make_zip(GOOD)
    second = make_zip([entry("evil/Info.plist")], base=len(first)) + b"Z"
    return {
        "a parent path": make_zip([*GOOD, entry(APP + "../../../pwn")]),
        "an entry under a link": make_zip([*GOOD, link(APP + "l", ".."), entry(APP + "l/pwn")]),
        "an entry under a link, by ./": make_zip([*GOOD, link(APP + "l", ".."), entry(APP + "./l/pwn")]),
        "an entry under a link, by //": make_zip([*GOOD, link(APP + "l", ".."), entry(APP + "/l/pwn")]),
        "an entry under a link, by case": make_zip([*GOOD, link(APP + "l", ".."), entry(APP + "L/pwn")]),
        "a second name in a Unicode Path field": make_zip([*GOOD, entry(fine.decode(), extra=unicode_path)]),
        "a second end record in the comment": first[:-2] + struct.pack("<H", len(second)) + second,
        "a password": make_zip([*GOOD, entry(APP + "secret", bytes(32), flags=1)]),
        "5000 links": make_zip([*GOOD, *(link(f"{APP}l{i}", "x") for i in range(5000))]),
        "100 nested folders": make_zip([*GOOD, entry(APP + "d/" * 100 + "f")]),
    }


class Checks:
    def __init__(self):
        self.failed = 0

    def check(self, ok, what, detail=""):
        print(f"{'ok  ' if ok else 'FAIL'} {what}" + (f": {detail.strip()}" if detail and not ok else ""))
        self.failed += not ok


def main() -> int:
    for tool in ("clang", "unzip", "zip"):
        if not shutil.which(tool):
            print(f"ios-archive-check: {tool} is not installed", file=sys.stderr)
            return 2
    c = Checks()
    with tempfile.TemporaryDirectory(prefix="apksim-ios-archive-") as td:
        tmp = Path(td).resolve()
        asan, mac = build(tmp)

        def drive(binary, *args, user=None):
            r = subprocess.run([str(binary), *map(str, args)], capture_output=True, text=True, timeout=60, cwd=tmp,
                               stdin=subprocess.DEVNULL, user=user, errors="replace",
                               env={**os.environ, "ASAN_OPTIONS": "detect_leaks=0", "LC_ALL": "C.UTF-8", "HOME": str(tmp)})
            return r.returncode == 0, r.stdout + (r.stderr if r.returncode not in (0, 1) else "")

        good = tmp / "good.ipa"
        good.write_bytes(make_zip(GOOD))
        ok, out = drive(asan, "unzip", good, tmp / "good")
        c.check(ok and (tmp / "good" / APP / "Fw/Fw").read_bytes() == b"x", "an ordinary archive extracts", out)

        for i, (what, data) in enumerate(refused().items()):
            path = tmp / f"bad{i}.ipa"
            path.write_bytes(data)
            ok, out = drive(asan, "validate", path)
            c.check(not ok and out.startswith("no "), f"refused: {what}", out)

        # Its last ".." leaves the folder, as "up" is a link; read as text the path stays inside.
        broken = tmp / "broken.ipa"
        broken.write_bytes(make_zip([*GOOD, link(APP + "a/up", "../../.."), link(APP + "a/x", "up/../../nothere")]))
        ok, out = drive(asan, "unzip", broken, tmp / "broken")
        c.check(not ok and "symlink" in out and not (tmp / "broken").exists(), "refused: a broken link that leaves the folder", out)

        # unzip's archive argument is a pattern.
        (tmp / "App1.ipa").write_bytes(make_zip([entry(APP + "which", b"App1")]))
        (tmp / "App[1].ipa").write_bytes(make_zip([entry(APP + "which", b"App[1]")]))
        ok, out = drive(asan, "unzip", "App[1].ipa", tmp / "brackets")
        got = (tmp / "brackets" / APP / "which").read_bytes() if ok else b""
        c.check(got == b"App[1]", "App[1].ipa is not taken for App1.ipa", out + repr(got))
        c.check(not list(tmp.glob("brackets.src*")), "its alias is removed")

        # A program that failed says how: a run that was cut off once left no more than `simctl install failed: `.
        for what, limit, script, want in (
                ("a status", 20000, "echo out; echo '  two\n lines' >&2; exit 22", "exit status 22: out two lines"),
                ("no words", 20000, "exit 3", "exit status 3, and it said nothing"),
                ("a signal", 20000, "echo half; kill -9 $$", "killed by signal 9: half"),
                ("our limit", 500, "echo waiting; exec sleep 30", "no answer in 0.5 s: waiting"),
                ("our limit, silent", 500, "exec sleep 30", "no answer in 0.5 s, and it said nothing")):
            ok, out = drive(asan, "spawn", limit, "/bin/sh", "-c", script)
            c.check(ok and out == f"ok {want}\n", f"how a program ended: {what}", out)
        # The reason has room for 511 bytes: how it started, and most of all where it stopped.
        for what, line, last in (("ASCII", "waiting for a service", "stuck at the last one"), ("UTF-8", "\u00e4\u20ac\U0001f600\u00e9 ", "\u20ac at the end")):
            script = f"echo FIRST; i=0; while [ $i -lt 200 ]; do echo '{line}'; i=$((i+1)); done; echo '{last}'; exec sleep 30"
            ok, out = drive(asan, "spawn", 2000, "/bin/sh", "-c", script)
            c.check(ok and out.startswith("ok no answer in 2 s: FIRST") and " ... " in out and out.endswith(last + "\n")
                    and 490 < len(out.encode()) <= 515 and "\ufffd" not in out, f"a long {what} answer keeps both ends", out)
        ok, out = drive(asan, "spawn", 1000, tmp / "not-there")
        c.check(ok and out.startswith("ok could not run: No such file"), "how a program ended: never started", out)

        # Folders without rights: root ignores them, so as another user.
        locked = tmp / "locked.ipa"
        user = NOBODY if os.geteuid() == 0 else None
        area = tmp / "area"
        area.mkdir()
        if user:
            for p in (tmp, area):
                os.chown(p, user, -1)
        locked.write_bytes(make_zip([entry(APP + "ro/", b"", 0o040555), entry(APP + "ro/f")]))
        ok, out = drive(asan, "unzip", locked, area / "ro", user=user)
        ok2, out2 = drive(asan, "rm", area / "ro", user=user)
        c.check(ok and ok2 and not (area / "ro").exists(), "a read-only folder from an archive can be removed", out + out2)
        locked.write_bytes(make_zip([entry(APP + "q/", b"", 0o040311), link(APP + "q/l", "/etc")]))
        ok, out = drive(asan, "unzip", locked, area / "q", user=user)
        c.check(not ok and out.startswith("no "), "refused: a link in a folder that cannot be listed", out)

        # Which bundle and which slices: as scripts/ios_archive.py, which chooses the backend, sees them.
        with_plist = [entry(f"{d}{n}.app/Info.plist") for d in ("Payload/", "", "Other/") for n in ("m", "z.app", "c", "k", "z", "e", "d")]
        for name, entries in (("a.ipa", with_plist), ("b.app.zip", with_plist), ("c.ipa", [entry("Payload/a.app/x"), *with_plist]),
                              ("d.app.zip", [e for e in with_plist if b"/" in e[0].removesuffix(b"/Info.plist")])):
            (tmp / name).write_bytes(make_zip(entries))
            with zipfile.ZipFile(tmp / name) as zf:
                want = ios_archive._find_app_root_in_zip(zf, name.split(".", 1)[1])[0].rstrip("/")
            ok, out = drive(asan, "app", tmp / name, tmp / "work")
            c.check(ok and out.split() == ["ok", want], f"{name}: {want} of several apps", out)
        slices = [(0x01000007, macho(0x01000007, 7)), (0x0100000C, macho())]
        for endian, wide in ((">", False), (">", True), ("<", False), ("<", True)):
            (tmp / "fat").write_bytes(fat(endian, wide, slices))
            assert ios_archive.parse_macho((tmp / "fat").read_bytes())["architectures"] == ["x86_64", "arm64"]
            ok, out = drive(asan, "macho", tmp / "fat")
            c.check(ok and out.split() == ["ok", "arm64=1", "x86_64=1", "device=1", "simulator=1"],
                    f"a {'64' if wide else '32'}-bit fat header, {'big' if endian == '>' else 'little'}-endian", out)

        # Containers.
        def container(path):
            for d in ("Documents", "Library/Caches", "tmp"):
                (path / d).mkdir(parents=True)
            (path / "Documents/saved").write_text("old")
            (path / "Library/stale").write_text("old")
            return path

        src, dst = container(tmp / "src"), container(tmp / "dst")
        deep = src / "Documents" / "/".join("d" * 60)
        deep.mkdir(parents=True)
        (deep / "f").write_text("deep")
        (src / "Documents/saved").write_text("new")
        (src / "Library/stale").unlink()
        ok, out = drive(mac, "pack", src, tmp / "c.zip")
        c.check(ok, "a container with 60 nested folders exports on a 512 KB stack", out)
        ok, out = drive(mac, "unpack", tmp / "c.zip", dst)
        c.check(ok and (dst / "Documents" / "/".join("d" * 60) / "f").exists() and (dst / "Documents/saved").read_text() == "new"
                and not (dst / "Library/stale").exists() and (dst / "Library/Caches").is_dir(), "and imports", out)
        c.check(sorted(p.name for p in dst.iterdir()) == ["Documents", "Library", "tmp"], "leaving nothing beside the folders")

        (tmp / "other.zip").write_bytes(make_zip([entry("hello/x")]))
        ok, out = drive(asan, "unpack", tmp / "other.zip", dst)
        c.check(not ok and (dst / "Documents/saved").exists(), "an archive that is no container is refused", out)

        # One name too long for where the container is, as a stand-in for a full disk: an error in the middle of the copy.
        far = tmp
        while len(str(far)) < 850:
            far = far / ("p" * 60)
        far = container(far)
        (tmp / "long.zip").write_bytes(make_zip([entry("Documents/a", b"new"), entry("Documents/" + "n" * 200), entry("Library/x")]))
        ok, out = drive(mac, "unpack", tmp / "long.zip", far)
        c.check(not ok and out.startswith("no ") and (far / "Documents/saved").read_text() == "old"
                and (far / "Library/stale").exists() and len(list(far.iterdir())) == 3,
                "an import that fails half way says so and keeps the old data", out)

        for name, data in (("zip", make_zip(GOOD)), ("macho", macho())):
            (tmp / f"seed.{name}").write_bytes(data)
            ok, out = drive(asan, "mutate", tmp / f"seed.{name}", tmp / "scratch", 4000)
            c.check(ok, f"4000 mutated {name} files", out[-2000:])
    print(f"ios-archive-check: {'PASS' if not c.failed else f'{c.failed} FAILED'}")
    return 1 if c.failed else 0


if __name__ == "__main__":
    sys.exit(main())
