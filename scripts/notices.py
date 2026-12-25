#!/usr/bin/env python3
"""The licence notices of what apksim's packages redistribute: licenses/components.tsv is the list, licenses/ the texts.

Usage: notices.py --check                 the list, the texts and THIRD-PARTY-NOTICES.md's tables agree
       notices.py --write                 writes those tables from the list
       notices.py --artifacts RUNTIME     what is in a runtime folder (work/runtime, after scripts/build.sh) is on the list
       notices.py --fonts DIR             prints licenses/fonts.txt for a fonts folder
       notices.py --package DIR [mac|linux]  a staged package holds the notices and every text its components need
       notices.py --self-test             the checks above can fail

--artifacts is what notices a dependency upgrade that brings something new. It reads every jar's name, the Java packages
of the framework jar and apksim.jar, the source paths left in the native libraries (external/PROJECT, crates/NAME), each
font's licence and each hyphenation file. A C library that leaves no path of its own in a binary (FreeType did not) is
not seen: after a Robolectric upgrade, look at the symbols too (docs/internals/releases-and-linux.md "Notices").
"""
import collections, fnmatch, glob, os, re, shutil, struct, sys, tempfile, zipfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GROUPS = [("runtime", "apksim's runtime"),
          ("native", "Inside the native libraries of Android's framework"),
          ("java", "Inside the framework jar"),
          ("data", "Fonts and hyphenation"),
          ("linux", "Only in the Linux image"),
          ("not shipped", "Used, but in no package")]
BEGIN, END = "<!-- notices.py: begin -->", "<!-- notices.py: end -->"
SYSTEM = "/usr/share/doc"
Row = collections.namedtuple("Row", "group name url where licence ships texts match")

# Java packages that are Android's own (or the JDK's names, which libcore fills).
OWN = re.compile(r"^(android|com/android|com/google/(android|wear|security/cryptauth)|dalvik|"
                 r"dev/apksim|java|javax/(microedition|xml|net|security|crypto)|libcore|sun|jdk)/")
# apksim's own stand-ins under a library's names (runtime/src/main/java).
STAND_INS = re.compile(r"^(androidx/window/extensions|net/bytebuddy/agent)/")
# Libraries repackaged below Android's own packages (com.android.internal.org.bouncycastle, android.net.http.internal).
NESTED = re.compile(r"/((?:com/google/(?:common|protobuf|gson|errorprone|crypto|flatbuffers|auto|thirdparty)|"
                    r"com/(?:squareup|ibm|github|sun|fasterxml)/[a-z0-9]+|androidx/[a-z0-9_]+|"
                    r"org/(?:apache/[a-z]+(?:/[a-z]+)?|[a-z0-9]+)|kotlinx?|okhttp3?|okio|dagger|protobuf|"
                    r"io/(?:grpc|netty|perfmark)|javax/(?:inject|annotation)|phonenumbers|gov/nist|co/nstant))/")


def fail(msg):
    raise SystemExit(f"notices.py: {msg}")


def rows(root=ROOT):
    out = []
    path = os.path.join(root, "licenses", "components.tsv")
    for n, line in enumerate(open(path, encoding="utf-8"), 1):
        line = line.rstrip("\n")
        if not line or line.startswith("#"):
            continue
        f = line.split("\t")
        if len(f) != 8:
            fail(f"components.tsv:{n}: {len(f)} fields, not 8")
        out.append(Row(*f[:6], f[6].split(), f[7].split()))
    return out


def table(all_rows):
    out = []
    for group, title in GROUPS:
        out += [f"### {title}", "", "| Component | Where | License | Text |", "|---|---|---|---|"]
        for r in all_rows:
            if r.group != group:
                continue
            name = f"[{r.name}]({r.url})" if r.url else r.name
            texts = []
            for t in r.texts:
                if t == SYSTEM:
                    texts.append("in the package")
                elif t != "-":
                    rel = os.path.normpath(os.path.join("licenses", t))
                    texts.append(f"[{os.path.basename(t)}]({rel})")
            out.append(f"| {name} | {r.where} | {r.licence} | {', '.join(texts)} |")
        out.append("")
    return "\n".join(out)


def notices_with_table(root, all_rows):
    text = open(os.path.join(root, "THIRD-PARTY-NOTICES.md"), encoding="utf-8").read()
    if text.count(BEGIN) != 1 or text.count(END) != 1:
        fail("THIRD-PARTY-NOTICES.md needs one begin and one end marker")
    return text, text[:text.index(BEGIN) + len(BEGIN)] + "\n\n" + table(all_rows) + "\n" + text[text.index(END):]


def check(root=ROOT):
    bad, rs = [], rows(root)
    known = {g for g, _ in GROUPS}
    used = {"components.tsv"}
    for r in rs:
        if r.group not in known:
            bad.append(f"{r.name}: no group {r.group!r}")
        ships = r.ships.split()
        if ships != ["no"] and not (ships and set(ships) <= {"mac", "linux"}):
            bad.append(f"{r.name}: ships {r.ships!r}, not mac, linux or no")
        if ships != ["no"] and (not r.texts or r.texts == ["-"]):
            bad.append(f"{r.name} ships without a licence text")
        if SYSTEM in r.texts and ships != ["linux"]:
            bad.append(f"{r.name}: only the image's Ubuntu packages bring their own text")
        for t in r.texts:
            if t in ("-", SYSTEM):
                continue
            used.add(t)
            p = os.path.join(root, "licenses", t)
            if not os.path.isfile(p) or os.path.getsize(p) < 40:
                bad.append(f"{r.name}: licenses/{t} is missing or empty")
    for f in sorted(os.listdir(os.path.join(root, "licenses"))):
        if f not in used:
            bad.append(f"licenses/{f} belongs to no component")
    text, want = notices_with_table(root, rs)
    if text != want:
        bad.append("THIRD-PARTY-NOTICES.md's tables are not components.tsv's: run scripts/notices.py --write")
    return bad


def package(d, system):
    """What a package of SYSTEM must hold beside its files, so that a copy of it has every notice (by its own list)."""
    bad = []
    for f in ("LICENSE", "NOTICE", "THIRD-PARTY-NOTICES.md", "licenses/components.tsv"):
        if not os.path.isfile(os.path.join(d, f)):
            bad.append(f"no {f}")
    if "no licenses/components.tsv" in bad:
        return bad
    for r in rows(d):
        if system in r.ships.split():
            for t in r.texts:
                if t not in ("-", SYSTEM) and not os.path.isfile(os.path.join(d, "licenses", t)):
                    bad.append(f"no licenses/{t} ({r.name})")
    jre = os.path.join(d, "work", "jre")
    if os.path.isdir(jre) and not os.path.isfile(os.path.join(jre, "legal", "java.base", "LICENSE")):
        bad.append("work/jre has no legal folder")
    return bad


def font_strings(data):
    """A font's copyright, licence and licence URL (its `name` table; a collection's first font)."""
    def one(off):
        for i in range(struct.unpack(">H", data[off + 4:off + 6])[0]):
            tag, _, start, _ = struct.unpack(">4sIII", data[off + 12 + 16 * i:off + 28 + 16 * i])
            if tag != b"name":
                continue
            count, strings = struct.unpack(">HH", data[start + 2:start + 6])
            got = {}
            for k in range(count):
                rec = start + 6 + 12 * k
                platform, _, lang, name, length, at = struct.unpack(">6H", data[rec:rec + 12])
                raw = data[start + strings + at:start + strings + at + length]
                if name in (0, 13, 14) and (name not in got or (platform, lang) == (3, 0x409)):
                    got[name] = raw.decode("utf-16-be" if platform in (0, 3) else "latin-1", "replace")
            return tuple(" ".join(got.get(n, "").split()) for n in (0, 13, 14))
        return "", "", ""
    if data[:4] == b"ttcf":
        return one(struct.unpack(">I", data[12:16])[0])
    return one(0)


# Fonts whose own licence field does not say.
FONT_LICENCE = {"NanumGothic.ttf": ("OFL-1.1", 'with Reserved Font Name Nanum, Naver Nanum, NanumGothic, Naver NanumGothic '
                                    "(https://android.googlesource.com/platform/external/naver-fonts/+/refs/heads/main/NOTICE)")}


def data_files(runtime, jars, folder, suffixes):
    """{name: bytes} of work/runtime/FOLDER; from the jars where they are not unpacked yet (CI's quick checks)."""
    loose = [f for f in glob.glob(os.path.join(runtime, folder, "*")) if f.endswith(suffixes)]
    if loose:
        return {os.path.basename(f): open(f, "rb").read() for f in loose}
    got = {}
    for j in jars:
        with zipfile.ZipFile(j) as z:
            got.update({os.path.basename(n): z.read(n) for n in z.namelist() if n.startswith(folder + "/") and n.endswith(suffixes)})
    return got


FONT_FILES = (".ttf", ".ttc", ".otf")


def fonts(files):
    """{(licence, copyright): [files]} and the files whose licence is not known, of {name: bytes}."""
    got, unknown = collections.defaultdict(list), []
    for n, data in sorted(files.items()):
        copyright_, licence, url = font_strings(data)
        said = f"{licence} {url}".lower()
        if n in FONT_LICENCE:
            kind, more = FONT_LICENCE[n]
            copyright_ = f"{copyright_} {more}"
        elif "apache" in said:
            kind = "Apache-2.0"
        elif "open font license" in said or "openfont license" in said or "sil.org/ofl" in said:
            kind = "OFL-1.1"
        else:
            unknown.append(f"{n}: {licence or 'no licence field'}")
            continue
        got[kind, copyright_].append(n)
    return got, unknown


def fonts_text(d):
    got, unknown = fonts(data_files(d, [], "", FONT_FILES))
    if unknown:
        fail("fonts of an unknown licence: " + "; ".join(unknown))
    out = ["The fonts of Android's framework (work/runtime/fonts), by licence and by the copyright each font names in its own",
           "`name` table. The texts: OFL-1.1.txt and Apache-2.0.txt. Written by scripts/notices.py --fonts."]
    for kind in ("OFL-1.1", "Apache-2.0"):
        out += ["", "=" * 78, kind, "=" * 78]
        for (k, c), files in sorted(got.items()):
            if k == kind:
                out += ["", c] + ["  " + f for f in files]
    return "\n".join(out) + "\n"


def natives(runtime, jars):
    """(name, bytes) of every native library: loose ones, and those inside the jars."""
    for f in sorted(glob.glob(os.path.join(runtime, "lib*android_runtime.*")) + glob.glob(os.path.join(runtime, "librobolectric*"))):
        yield os.path.basename(f), open(f, "rb").read()
    for j in jars:
        with zipfile.ZipFile(j) as z:
            for n in z.namelist():
                if n.endswith((".so", ".dylib")):
                    yield f"{os.path.basename(j)}!{n}", z.read(n)


SOURCE_PATH = re.compile(rb"(?:external/rust/(?!android-crates-io)|external/)([A-Za-z0-9_.+-]+)/[A-Za-z0-9_./+-]+\.(?:cc|cpp|cxx|c|h|hpp|rs|inc)\b")
CRATE = re.compile(rb"android-crates-io/crates/([A-Za-z0-9_-]+)/")
RUST_PROJECT = re.compile(rb"external/rust/(?!android-crates-io)([A-Za-z0-9_-]+)/")


def projects(data):
    got = {"ext:external/rust/" + m.decode() for m in RUST_PROJECT.findall(data)}
    got |= {"ext:external/" + m.decode() for m in SOURCE_PATH.findall(data)} - {"ext:external/rust"}
    got -= {"ext:external/" + g.rsplit("/", 1)[1] for g in got if g.startswith("ext:external/rust/")}
    return got | {"crate:" + m.decode() for m in CRATE.findall(data)}


def java_packages(names):
    """The third-party packages among class names: {package: an example}."""
    got = {}
    for n in names:
        if not n.endswith(".class") or "/" not in n or STAND_INS.match(n):
            continue
        m = NESTED.search("/" + n)
        if m:
            got.setdefault(m[1], n)
        elif not OWN.match(n):
            got.setdefault("/".join(n.split("/")[:-1][:3]), n)
    return got


def artifacts(runtime, root=ROOT):
    rs, bad = rows(root), []
    keys = {k for r in rs for k in r.match}
    jars = sorted(glob.glob(os.path.join(runtime, "lib", "*.jar")))
    if not jars:
        fail(f"no jars in {runtime}/lib: run scripts/build.sh")
    framework = [j for j in jars if re.match(r"(android-all|nativeruntime-dist)", os.path.basename(j))]
    globs = [k[4:] for k in keys if k.startswith("jar:")]
    for j in jars:
        if not any(fnmatch.fnmatch(os.path.basename(j), g) for g in globs):
            bad.append(f"{os.path.basename(j)} is not on the list")
    for g in globs:
        if not any(fnmatch.fnmatch(os.path.basename(j), g) for j in jars):
            bad.append(f"no jar matches jar:{g} any more")
    listed = tuple(k[4:] for k in keys if k.startswith("pkg:"))
    seen_libraries = 0
    # The framework's classes: in its jar in a checkout, in the flat jar where a package dropped them there.
    code = [j for j in jars if os.path.basename(j).startswith("android-all-")]
    code += [p for p in (os.path.join(runtime, "android-all-flat.jar"), os.path.join(runtime, "..", "apksim.jar")) if os.path.isfile(p)]
    for j in code:
        with zipfile.ZipFile(j) as z:
            for p, example in sorted(java_packages(z.namelist()).items()):
                seen_libraries += 1
                if not any((p + "/").startswith(k + "/") or ("/" + example).find("/" + k + "/") >= 0 for k in listed):
                    bad.append(f"Java package {p} is not on the list ({os.path.basename(j)}: {example})")
    seen_natives = 0
    for name, data in natives(runtime, framework):
        found = projects(data)
        seen_natives += len(found)
        for k in sorted(found - keys):
            bad.append(f"{k[k.index(':') + 1:]} is not on the list ({name})")
    if not seen_libraries or not seen_natives:
        bad.append(f"found {seen_libraries} Java libraries and {seen_natives} native projects: the check reads nothing")
    listed_fonts = open(os.path.join(root, "licenses", "fonts.txt"), encoding="utf-8").read()
    got, unknown = fonts(data_files(runtime, framework, "fonts", FONT_FILES))
    bad += [f"font {u}" for u in unknown]
    if not got:
        bad.append(f"no fonts in {runtime}/fonts")
    for (_, c), files in sorted(got.items()):
        for f in files:
            if f"\n  {f}\n" not in listed_fonts or c not in listed_fonts:
                bad.append(f"licenses/fonts.txt lacks {f}: scripts/notices.py --fonts {runtime}/fonts")
    hyphenation = open(os.path.join(root, "licenses", "hyphenation.txt"), encoding="utf-8").read().split()
    patterns = data_files(runtime, framework, "hyphen-data", (".hyb",))
    if not patterns:
        bad.append(f"no patterns in {runtime}/hyphen-data")
    bad += [f"licenses/hyphenation.txt lacks {f}" for f in sorted(patterns) if f not in hyphenation]
    return bad


def self_test():
    tests = []

    def t(name, ok):
        tests.append(ok)
        print(("ok      " if ok else "FAILED  ") + name)
    t("the repository's own notices agree", not check())
    with tempfile.TemporaryDirectory() as d:
        def fresh():
            shutil.rmtree(d + "/r", ignore_errors=True)
            shutil.copytree(os.path.join(ROOT, "licenses"), d + "/r/licenses")
            os.makedirs(d + "/r/scripts")
            shutil.copy(os.path.join(ROOT, "scripts", "appmap-font-OFL.txt"), d + "/r/scripts/")
            for f in ("LICENSE", "NOTICE", "THIRD-PARTY-NOTICES.md"):
                shutil.copy(os.path.join(ROOT, f), d + "/r/")
            return d + "/r"
        r = fresh()
        t("a copy of them agrees", not check(r))
        t("a package with everything passes", not package(r, "mac") and not package(r, "linux"))
        os.remove(r + "/licenses/ffmpeg.txt")
        t("a missing text is found", any("ffmpeg.txt" in b for b in check(r)))
        t("in the Linux package", any("ffmpeg.txt" in b for b in package(r, "linux")))
        t("not in the Mac's, which has no FFmpeg", not package(r, "mac"))
        r = fresh()
        os.makedirs(r + "/work/jre/lib")
        t("a Java runtime without its legal folder is found", any("legal" in b for b in package(r, "mac")))
        os.remove(r + "/licenses/components.tsv")
        t("a package without the list is found", package(r, "mac")[0] == "no licenses/components.tsv")
        r = fresh()
        open(r + "/licenses/stray.txt", "w").write("x" * 50)
        t("a text of no component is found", any("stray.txt" in b for b in check(r)))
        r = fresh()
        with open(r + "/licenses/components.tsv", "a") as f:
            f.write("runtime\tNew\thttps://example.com\tthere\tMIT\tmac linux\t-\t\n")
        t("a component without a text, and a stale table, are found",
          any("New ships without" in b for b in check(r)) and any("--write" in b for b in check(r)))
    t("a native library's projects",
      projects(b"\0external/skia/src/a.cpp\0external/rust/cxx/src/b.rs\0external/rust/android-crates-io/crates/ryu/src/c.rs\0"
               b"external/newthing/x/y.cc\0external/storage/emulated\0")
      == {"ext:external/skia", "ext:external/rust/cxx", "crate:ryu", "ext:external/newthing"})
    t("a framework jar's libraries",
      set(java_packages(["android/app/Activity.class", "com/android/internal/org/bouncycastle/A.class", "org/tukaani/xz/B.class",
                         "android/net/http/internal/org/chromium/C.class", "io/example/lib/D.class", "java/lang/E.class"]))
      == {"org/bouncycastle", "org/tukaani", "org/chromium", "io/example/lib"})
    if not all(tests):
        fail(f"{tests.count(False)} of {len(tests)} self-tests failed")


def main(a):
    if a[:1] == ["--write"] and len(a) == 1:
        _, want = notices_with_table(ROOT, rows())
        open(os.path.join(ROOT, "THIRD-PARTY-NOTICES.md"), "w", encoding="utf-8").write(want)
        return
    if a[:1] == ["--self-test"] and len(a) == 1:
        return self_test()
    if a[:1] == ["--fonts"] and len(a) == 2:
        return sys.stdout.write(fonts_text(a[1]))
    if a[:1] == ["--check"] and len(a) == 1:
        bad, said = check(), "the list, the texts and the tables agree"
    elif a[:1] == ["--artifacts"] and len(a) == 2:
        bad, said = artifacts(a[1]), f"everything found in {a[1]} is on the list"
    elif a[:1] == ["--package"] and len(a) == 3 and a[2] in ("mac", "linux"):
        bad, said = package(a[1], a[2]), f"{a[1]} has its notices"
    else:
        fail("usage: " + __doc__.split("Usage: ")[1].split("\n\n")[0])
    for b in bad:
        print(f"notices.py: {b}", file=sys.stderr)
    if bad:
        raise SystemExit(1)
    print(f"notices.py: {said}")


if __name__ == "__main__":
    main(sys.argv[1:])
