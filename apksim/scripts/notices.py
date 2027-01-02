#!/usr/bin/env python3
"""The licence notices of what apksim's packages redistribute: licenses/components.tsv is the list, licenses/ the texts.

Usage: notices.py --check                 the list, the texts and THIRD-PARTY-NOTICES.md's tables agree
       notices.py --write                 writes those tables from the list
       notices.py --artifacts RUNTIME     what is in a runtime folder (work/runtime, after scripts/build.sh) is on the list
       notices.py --fonts RUNTIME         prints licenses/fonts.txt for a runtime folder's fonts
       notices.py --package DIR [mac|linux]  a staged package holds the notices and every text its components need
       notices.py --self-test             the checks above can fail

--artifacts is what notices a dependency upgrade that brings something new. It reads every jar and the Java packages
in it, repackaged ones too where the library's name is left in theirs, the source paths left in the native libraries
(external/PROJECT, crates/NAME, rust/deps/NAME), each font's licence and each hyphenation file. A C library that leaves no path of its own in a binary (FreeType did not) is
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
# Where a library's own name starts inside a longer one: com.android.internal.org.bouncycastle, android.media.internal's
# guava_common, apksim.relocated.com.google.common. A library inside another is found too (Conscrypt's FlatBuffers).
ROOTS = re.compile(r"(?<=/)(?=(?:(?:com|org|edu|gov|co|de|androidx)/[a-z0-9_]+|io/(?:grpc|netty|perfmark|reactivex|opencensus)|kotlinx?|okhttp3?|"
                   r"okio|dagger|flatbuffers|protobuf|phonenumbers|jni_zero|lottie|gson|zxing|guava[a-z_]*|javax/(?:inject|annotation))/)")
NOT_ROOTS = ("com/android/",)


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
        if f not in used and not f.startswith("."):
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


def framework_jars(runtime):
    return [j for j in sorted(glob.glob(os.path.join(runtime, "lib", "*.jar")))
            if re.match(r"(android-all|nativeruntime-dist)", os.path.basename(j))]


def data_files(runtime, folder, suffixes):
    """({name: bytes} of a runtime's FOLDER, whether the unpacked files are another version's). The jars' own files where
    they have them (a new jar is not unpacked by build.sh, and CI's quick checks unpack none), else the unpacked ones (the
    packages' jars have none)."""
    loose = {os.path.basename(f): open(f, "rb").read() for f in glob.glob(os.path.join(runtime, folder, "*")) if f.endswith(suffixes)}
    got = {}
    for j in framework_jars(runtime):
        with zipfile.ZipFile(j) as z:
            got.update({os.path.basename(n): z.read(n) for n in z.namelist() if n.startswith(folder + "/") and n.endswith(suffixes)})
    return got or loose, bool(got and loose and got != loose)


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


def fonts_text(files):
    if not files:
        fail("no fonts there: give a runtime folder (work/runtime, after scripts/build.sh)")
    got, unknown = fonts(files)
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
CRATE = re.compile(rb"android-crates-io/crates/([A-Za-z0-9_-]+)/|/rust/deps/([A-Za-z0-9_-]+?)-[0-9][0-9A-Za-z.+-]*/")
RUST_PROJECT = re.compile(rb"external/rust/(?!android-crates-io)([A-Za-z0-9_-]+)/")


def projects(data):
    got = {"ext:external/rust/" + m.decode() for m in RUST_PROJECT.findall(data)}
    got |= {"ext:external/" + m.decode() for m in SOURCE_PATH.findall(data)} - {"ext:external/rust"}
    got -= {"ext:external/" + g.rsplit("/", 1)[1] for g in got if g.startswith("ext:external/rust/")}
    return got | {"crate:" + (a or b).decode() for a, b in CRATE.findall(data)}


def java_packages(names):
    """The third-party libraries among class names, each by the path from its own root: {com/google/common/base: an example}."""
    got = {}
    for n in names:
        if not n.endswith(".class") or "/" not in n or n.startswith("META-INF/") or STAND_INS.match(n):
            continue
        folder = n.rsplit("/", 1)[0] + "/"
        found = [folder[m.start():] for m in ROOTS.finditer(folder)]
        if not OWN.match(n) and not n.startswith("apksim/relocated/"):
            found.append(folder)
        for f in found:
            if not f.startswith(NOT_ROOTS):
                got.setdefault(f, n)
    return got



def artifacts(runtime, root=ROOT):
    rs, bad = rows(root), []
    keys = {k for r in rs for k in r.match}
    jars = sorted(glob.glob(os.path.join(runtime, "lib", "*.jar")))
    if not jars:
        fail(f"no jars in {runtime}/lib: run scripts/build.sh")
    framework = framework_jars(runtime)
    globs = [k[4:] for k in keys if k.startswith("jar:")]
    for j in jars:
        if not any(fnmatch.fnmatch(os.path.basename(j), g) for g in globs):
            bad.append(f"{os.path.basename(j)} is not on the list")
    for g in globs:
        if not any(fnmatch.fnmatch(os.path.basename(j), g) for j in jars):
            bad.append(f"no jar matches jar:{g} any more")
    listed = tuple(k[4:] + "/" for k in keys if k.startswith("pkg:"))
    seen_libraries = set()
    # The framework's classes: in its jar in a checkout, in the flat jar where a package dropped them there.
    flat = (os.path.join(runtime, "android-all-flat.jar"), os.path.join(runtime, "..", "apksim.jar"))
    for j in jars + [p for p in flat if os.path.isfile(p)]:
        said = set()
        with zipfile.ZipFile(j) as z:
            for p, example in sorted(java_packages(z.namelist()).items()):
                seen_libraries.add(p)
                short = "/".join(p.split("/")[:2]).rstrip("/")
                if not p.startswith(listed) and short not in said:
                    said.add(short)
                    bad.append(f"Java package {short} is not on the list ({os.path.basename(j)}: {example})")
    seen_natives = 0
    for name, data in natives(runtime, framework):
        found = projects(data)
        seen_natives += len(found)
        for k in sorted(found - keys):
            bad.append(f"{k[k.index(':') + 1:]} is not on the list ({name})")
    if not seen_libraries or not seen_natives:
        bad.append(f"found {len(seen_libraries)} Java packages and {seen_natives} native projects: the check reads nothing")
    def text(name):
        return open(os.path.join(root, "licenses", name), encoding="utf-8").read()
    files, stale = data_files(runtime, "fonts", FONT_FILES)
    if not files:
        bad.append(f"no fonts in {runtime}")
    unknown = fonts(files)[1]
    bad += [f"a font of an unknown licence: {u}" for u in unknown]
    if files and not unknown and fonts_text(files) != text("fonts.txt"):
        bad.append(f"licenses/fonts.txt is not what the fonts say: scripts/notices.py --fonts {runtime}")
    patterns, stale_patterns = data_files(runtime, "hyphen-data", (".hyb",))
    patterns = set(patterns)
    bad += [f"{runtime}/{f} is not what the jars have: delete it and run scripts/prepare-runtime.sh"
            for f, is_stale in (("fonts", stale), ("hyphen-data", stale_patterns)) if is_stale]
    named = set(re.findall(r"\bhyph-[a-z0-9-]+\.hyb\b", text("hyphenation.txt")))
    if not patterns:
        bad.append(f"no hyphenation files in {runtime}")
    bad += [f"licenses/hyphenation.txt lacks {f}" for f in sorted(patterns - named)]
    bad += [f"licenses/hyphenation.txt has {f}, which does not ship" for f in sorted(named - patterns) if patterns]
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
               b"external/newthing/x/y.cc\0external/storage/emulated\0/rust/deps/miniz_oxide-0.8.9/src/a.rs\0")
      == {"ext:external/skia", "ext:external/rust/cxx", "crate:ryu", "crate:miniz_oxide", "ext:external/newthing"})
    t("the libraries among class names, repackaged ones and one inside another too",
      set(java_packages(["android/app/Activity.class", "com/android/internal/org/bouncycastle/A.class", "org/tukaani/xz/B.class",
                         "android/net/http/internal/org/chromium/C.class", "io/example/lib/D.class", "java/lang/E.class",
                         "com/android/internal/com/airbnb/lottie/protobuf/F.class", "android/media/internal/guava_common/G.class",
                         "com/android/org/conscrypt/internal/flatbuffers/H.class", "org/jni_zero/I.class",
                         "apksim/relocated/com/google/common/J.class", "com/android/internal/com/android/K.class"]))
      == {"org/bouncycastle/", "org/tukaani/xz/", "org/chromium/", "io/example/lib/", "com/airbnb/lottie/protobuf/", "lottie/protobuf/",
          "protobuf/", "guava_common/", "org/conscrypt/internal/flatbuffers/", "flatbuffers/", "org/jni_zero/", "jni_zero/",
          "com/google/common/"})
    with tempfile.TemporaryDirectory() as d:  # a runtime folder made from the list, then one new thing at a time
        root, runtime, rs = d + "/root", d + "/work/runtime", rows()
        shutil.copytree(os.path.join(ROOT, "licenses"), root + "/licenses")
        for f in ("lib", "fonts", "hyphen-data"):
            os.makedirs(f"{runtime}/{f}")

        def jar(name, *entries):
            with zipfile.ZipFile(f"{runtime}/lib/{name}", "w") as z:
                for n, data in entries:
                    z.writestr(n, data)

        def font(name, copyright_, licence):
            strings = [(0, copyright_.encode("utf-16-be")), (13, licence.encode("utf-16-be"))]
            table_, at = struct.pack(">HHH", 0, len(strings), 6 + 12 * len(strings)), 0
            for n, raw in strings:
                table_ += struct.pack(">6H", 3, 1, 0x409, n, len(raw), at)
                at += len(raw)
            table_ += b"".join(raw for _, raw in strings)
            open(f"{runtime}/fonts/{name}", "wb").write(
                b"\0\1\0\0" + struct.pack(">HHHH", 1, 0, 0, 0) + struct.pack(">4sIII", b"name", 0, 28, len(table_)) + table_)
        for k in {k for r in rs for k in r.match if k.startswith("jar:") and "android-all" not in k}:
            jar(k[4:].replace("*", "0") + ".jar")
        good = [("android/app/Activity.class", b""), ("org/tukaani/xz/A.class", b""),
                ("native/linux/x86_64/libandroid_runtime.so", b"\0external/skia/src/a.cpp\0")]
        framework = "android-all-instrumented-0.jar"
        jar(framework, *good)
        for h in re.findall(r"\bhyph-[a-z0-9-]+\.hyb\b", open(root + "/licenses/hyphenation.txt", encoding="utf-8").read()):
            open(f"{runtime}/hyphen-data/{h}", "w").close()
        font("A.ttf", "Copyright A", "SIL Open Font License")

        def write_fonts():
            with open(root + "/licenses/fonts.txt", "w", encoding="utf-8") as f:
                f.write(fonts_text(data_files(runtime, "fonts", FONT_FILES)[0]))
        write_fonts()
        t("a runtime of listed things passes", artifacts(runtime, root) == [])

        def finds(what, name):
            bad = artifacts(runtime, root)
            t(name, len(bad) == 1 and what in bad[0])
        jar("newthing-1.jar")
        finds("newthing-1.jar", "a new jar is found")
        os.remove(runtime + "/lib/newthing-1.jar")
        jar(framework, *good, ("com/android/internal/com/example/lib/A.class", b""))
        finds("com/example", "a new repackaged library")
        jar(framework, *good)
        jar("sqlite4java-0.jar", ("org/other/A.class", b""))
        finds("org/other", "a library inside a listed jar")
        jar("sqlite4java-0.jar")
        jar(framework, *good[:2], (good[2][0], good[2][1] + b"external/newthing/a.cc\0"))
        finds("external/newthing", "a new native project")
        jar(framework, *good[:2])
        finds("reads nothing", "natives that say nothing")
        jar(framework, *good)
        font("A.ttf", "Copyright A", "Apache License")
        finds("fonts.txt", "a font whose licence changed")
        font("A.ttf", "Copyright A", "All rights reserved")
        finds("unknown licence", "a font whose licence is not known")
        font("A.ttf", "Copyright A", "SIL Open Font License")
        open(runtime + "/hyphen-data/hyph-xx.hyb", "w").close()
        finds("hyph-xx.hyb", "a new hyphenation file")
        os.remove(runtime + "/hyphen-data/hyph-xx.hyb")
        unpacked = open(runtime + "/fonts/A.ttf", "rb").read()
        jar(framework, *good, ("fonts/A.ttf", unpacked))
        t("fonts unpacked from the jar there is pass", artifacts(runtime, root) == [])
        font("A.ttf", "Copyright B", "SIL Open Font License")
        renewed = open(runtime + "/fonts/A.ttf", "rb").read()
        open(runtime + "/fonts/A.ttf", "wb").write(unpacked)
        jar(framework, *good, ("fonts/A.ttf", renewed))
        bad = artifacts(runtime, root)
        t("a new jar's font is found beside the old unpacked one",
          len(bad) == 2 and any("fonts.txt" in b for b in bad) and any("prepare-runtime.sh" in b for b in bad))
        try:
            fonts_text(data_files(d, "fonts", FONT_FILES)[0])
            t("a list of no fonts is refused", False)
        except SystemExit:
            t("a list of no fonts is refused", True)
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
        return sys.stdout.write(fonts_text(data_files(a[1], "fonts", FONT_FILES)[0]))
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
