#!/usr/bin/env python3
"""Plugins (PLUGINS.md): what the runner refuses before the app starts, and that it opens one at its first use and not before.

  tests/plugins.py build    compiles the plugins of this test (clang and lld 18, any CPU) into $APKSIM_IOS_BUILD or build/, below plugin-check/
  tests/plugins.py run      runs it: on arm64 Linux, or through ./run-dev.sh --exec python3 tests/plugins.py run
"""
import os
import pathlib
import shutil
import struct
import subprocess
import sys
import tempfile

HERE = pathlib.Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from apptest import App, Failure, OUT, RUNNER, SLOW, end_apps_with_us  # noqa: E402

DIR = OUT / "plugin-check"
PLAIN, DRAWS = HERE.parent / "fixtures" / "DemoApp.ipa", OUT / "apps" / "CheckOpenGLES.ipa"  # the second makes an EAGLContext when it starts
SAY = """
static void say(const char *s, long n) {
  register long x8 __asm__("x8") = 64, x0 __asm__("x0") = 2, x2 __asm__("x2") = n;
  register const char *x1 __asm__("x1") = s;
  __asm__ volatile("svc 0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
}
#define SAY(s) say(s, sizeof s - 1)
"""
# apx_gap is a function of the runner too: a plugin's libraries mean their own by the name, and the runner its own.
SOURCES = {
    "beside.c": SAY + 'void apx_gap(const char *what) { (void)what; SAY("[plugin] its own function\\n"); }',
    "opengl.c": SAY + 'void apx_gap(const char *);\n__attribute__((constructor)) static void opened(void) { SAY("[plugin] opened\\n"); apx_gap("x"); }\n'
                      "void *OSMesaGetProcAddress(const char *name) { (void)name; return 0; }",
    "helper.c": SAY + 'void _start(void) { SAY("[helper] started\\n"); for (;;) ; }',
    "other.c": "int other;",
}
failed = 0


def build():
    clang, llvm = ["clang-18", "-O1", "-fPIC", "-nostdlib", "-fuse-ld=lld"], "/usr/lib/llvm-18/bin/clang"
    clang[0] = llvm if os.path.exists(llvm) else clang[0]
    shutil.rmtree(DIR, ignore_errors=True)
    DIR.mkdir(parents=True)
    for name, text in SOURCES.items():
        (DIR / name).write_text(text + "\n")
    arm = [*clang, "--target=aarch64-linux-gnu"]
    for cmd in ([*arm, "-shared", "-Wl,-soname,libbeside.so", "-o", "libbeside.so", "beside.c"],
                [*arm, "-shared", "-Wl,-rpath,$ORIGIN", "-o", "libplugin.so", "opengl.c", "libbeside.so"],
                [*arm, "-static", "-o", "helper", "helper.c"],
                [*clang, "--target=x86_64-linux-gnu", "-shared", "-o", "libother.so", "other.c"]):
        subprocess.run(cmd, cwd=DIR, check=True)
    print(f"built {DIR}")


def check(ok, what, detail=""):
    global failed
    failed += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}{'' if ok else f': {detail}'}", flush=True)


GOOD = {"api": "1", "id": "opengl", "platform": "ios-linux", "arch": "arm64", "provides": "opengles", "library": "lib/libplugin.so"}
WEB = {**GOOD, "id": "web", "provides": "web-engine", "library": None, "helper": "bin/helper"}


def plugin(folder, fields=GOOD, text=None):
    (folder / "lib").mkdir(parents=True)
    (folder / "bin").mkdir()
    for f in ("libplugin.so", "libbeside.so", "libother.so"):
        shutil.copy(DIR / f, folder / "lib")
    shutil.copy(DIR / "helper", folder / "bin")
    if text is None:
        text = "".join(f"{k}={v}\n" for k, v in fields.items() if v is not None)
    (folder / "apksim-plugin.properties").write_bytes(text if isinstance(text, bytes) else text.encode())
    return folder


# Root reads every file, unless this right is taken from it.
ORDINARY = [] if os.geteuid() else ["setpriv", "--bounding-set=-dac_override,-dac_read_search", "--inh-caps=-dac_override,-dac_read_search"]


def loaded(elf):
    """Where the last part ends that is loaded; the sections' names, which come after it, nobody needs."""
    at, = struct.unpack_from("<Q", elf, 32)
    parts = [struct.unpack_from("<IIQQQQ", elf, at + 56 * i) for i in range(struct.unpack_from("<H", elf, 56)[0])]
    return max(offset + size for kind, _, offset, _, _, size in parts if kind == 1)


def refusals(tmp):
    def ends(what, why, *args, env=None, prefix=()):
        state = tmp / "state-of-a-refusal"
        p = subprocess.run([*prefix, RUNNER, "--state", state, "--exit-after-first-frame", *args, PLAIN], capture_output=True, text=True,
                           errors="replace", timeout=60 * SLOW, env={**os.environ, **(env or {})})
        said = [s for s in p.stderr.splitlines() if s.startswith("apksim-ios-linux: ")]
        check(p.returncode == 2 and len(said) == 1 and why in p.stderr and not state.exists() and "[plugin]" not in p.stderr,
              f"refused: {what}", f"status {p.returncode}, {p.stderr[-400:]}")

    def bad(what, why, fields=None, text=None, change=None, base=GOOD, prefix=()):
        n = sum(1 for _ in tmp.iterdir())
        folder = plugin(tmp / f"p{n}", {**base, **(fields or {})}, text)
        if change:
            change(folder)
        ends(what, why, "--plugin", folder, prefix=prefix)

    name = "apksim-plugin.properties"
    good, web = plugin(tmp / "good"), plugin(tmp / "web", WEB)
    whole = "".join(f"{k}={v}\n" for k, v in GOOD.items())
    ends("an id that is not beside the runner", "no such folder", "--plugin", "opengl-of-nobody")
    ends("a folder that is not there", f"--plugin {tmp}/nobody: no such folder", "--plugin", tmp / "nobody")
    ends("a file in place of a folder", "is not a folder", "--plugin", good / name)
    ends("what is neither", "neither the id of a plugin", "--plugin", "Open_GL")
    ends("nothing", "neither the id of a plugin", "--plugin=")
    ends("one from the environment", "APKSIM_IOS_PLUGINS", env={"APKSIM_IOS_PLUGINS": f"{good}, {tmp}/nobody"})
    ends("one id twice", "duplicate plugin id: opengl", "--plugin", good, "--plugin", good)
    ends("one id in the environment and as an option", "duplicate plugin id: opengl", "--plugin", good, env={"APKSIM_IOS_PLUGINS": str(good)})
    ends("one capability twice", "opengles is what the plugin opengl has already", "--plugin", good, "--plugin", plugin(tmp / "again", {**GOOD, "id": "mesa"}))
    ends("a good one and then a bad one", "no such folder", "--plugin", web, "--plugin", tmp / "nobody")
    ends("a visitor's", "--plugin is for local launches only", "--plugin", good, env={"APKSIM_BEAM_SANDBOX": "1"})

    bad("no descriptor", f"missing {name}", change=lambda p: (p / name).unlink())
    bad("another api", 'expected api=1 for opengles, not "2"', {"api": "2"})
    bad("no api", 'expected api=1 for opengles, not ""', {"api": None})
    bad("another platform", 'expected platform=ios-linux, not "android"', {"platform": "android"})
    bad("no platform", "expected platform=ios-linux", {"platform": None})
    bad("another arch", 'expected arch=arm64, not "amd64"', {"arch": "amd64"})
    for i in ("", "Mesa", "1gl", "a/b", "../x", "a b"):
        bad(f"the id {i!r}", f"invalid plugin id: {i}", {"id": i})
    bad("no id", "invalid plugin id: ", {"id": None})
    bad("a capability of nobody", 'the runner knows no capability "time-travel"', {"provides": "time-travel"})
    bad("no capability", 'the runner knows no capability ""', {"provides": None})
    bad("a program for a library", "expected library=FILE for opengles", {"library": None, "helper": "bin/helper"})
    bad("both", "expected library=FILE for opengles, and nothing else", {"helper": "bin/helper"})
    bad("a library for a program", "expected helper=FILE for web-engine", {"library": "lib/libplugin.so", "helper": None}, base=WEB)
    bad("no file named", "expected library=FILE", {"library": ""})

    bad("a file that is not there", "missing lib/nobody.so", {"library": "lib/nobody.so"})
    bad("a folder for a file", "lib is not a file", {"library": "lib"})
    for path in ("/etc/passwd", "../good/lib/libplugin.so", "lib/../../good/lib/libplugin.so", "lib/.."):
        bad(f"the path {path}", f"{path} lies outside", {"library": path})
    bad("a link out of the folder", "lib/link.so lies outside", {"library": "lib/link.so"},
        change=lambda p: (p / "lib/link.so").symlink_to(good / "lib/libplugin.so"))
    bad("a folder that is a link out", "more/libplugin.so lies outside", {"library": "more/libplugin.so"}, change=lambda p: (p / "more").symlink_to(good / "lib"))
    bad("a link in a circle", "cannot read lib/link.so", {"library": "lib/link.so"}, change=lambda p: (p / "lib/link.so").symlink_to("link.so"))
    bad("a pipe", "lib/pipe is not a file", {"library": "lib/pipe"}, change=lambda p: os.mkfifo(p / "lib/pipe"))
    bad("a library for another processor", "lib/libother.so is for another processor (ELF machine 62)", {"library": "lib/libother.so"})
    bad("text for a library", "lib/text is not a library", {"library": "lib/text"}, change=lambda p: (p / "lib/text").write_text("text" * 99))
    bad("a cut library", "lib/cut is not a library", {"library": "lib/cut"},
        change=lambda p: (p / "lib/cut").write_bytes((p / "lib/libplugin.so").read_bytes()[:40]))
    bad("a program for the library", "bin/helper is not a library", {"library": "bin/helper"})
    bad("a program that is not to be run", "bin/helper cannot be run", base=WEB, change=lambda p: (p / "bin/helper").chmod(0o644))
    bad("a library cut further on", "lib/cut is cut short", {"library": "lib/cut"}, change=lambda p: (p / "lib/cut").write_bytes(
        (whole_lib := (p / "lib/libplugin.so").read_bytes())[:loaded(whole_lib) - 1]))
    bad("a library cut in its headers", "lib/cut is cut short", {"library": "lib/cut"},
        change=lambda p: (p / "lib/cut").write_bytes((p / "lib/libplugin.so").read_bytes()[:80]))
    bad("a library that is not to be read", "cannot read lib/libplugin.so", change=lambda p: (p / "lib/libplugin.so").chmod(0), prefix=ORDINARY)
    bad("a descriptor that is not to be read", f"cannot read {name}", change=lambda p: (p / name).chmod(0), prefix=ORDINARY)
    ends("a line break in the path", "there is a line break in the folder's path", "--plugin", plugin(tmp / "two\nlines"))
    ends("a path longer than any", "the path is too long", "--plugin", f"{good}{'/.' * 2100}/../nobody")

    bad("a descriptor that is a link out", f"{name} lies outside", change=lambda p: ((p / name).unlink(), (p / name).symlink_to(good / name)))
    bad("a pipe for a descriptor", f"{name} is not a file", change=lambda p: ((p / name).unlink(), os.mkfifo(p / name)))
    bad("a folder for a descriptor", f"{name} is not a file", change=lambda p: ((p / name).unlink(), (p / name).mkdir()))
    bad("an empty descriptor", "expected platform", text="")
    bad("a descriptor that is too large", "is larger than 16384 bytes", text=whole + "# more\n" * 3000)
    bad("a descriptor that never ends", "is larger than 16384 bytes", change=lambda p: os.truncate(p / name, 1 << 40))
    bad("a descriptor with a NUL", "is damaged: byte 5", text=b"api=1\0" + whole.encode())
    bad("a line that is none", "is damaged: line 2 is not KEY=VALUE", text="api=1\nopengl\n" + whole)
    bad("a line without a key", "is damaged: line 1 is not KEY=VALUE", text="=1\n" + whole)
    bad("a key twice", "has id twice", text=whole + "id=other\n")


def lines(app):
    return [line for line in app.log if "[plugin]" in line or "[helper]" in line]


def mapped(app, name):
    return name in pathlib.Path(f"/proc/{app.proc.pid}/maps").read_text()


def launches(tmp):
    good, web = tmp / "good", tmp / "web"
    path, helper = good / "lib/libplugin.so", web / "bin/helper"
    line = f"id=opengl capability=opengles form=library api=1 open=%s path={path}"
    gap = 'OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)'

    def app(ipa, name, *args, env=None):
        return App(ipa, "plugins-" + name, args, env={"APKSIM_IOS_PLUGINS": "", **(env or {})})

    a = app(PLAIN, "none")
    try:
        check(a.cmd("plugins") == "none", "an ordinary launch has none", a.cmd("plugins"))
    finally:
        a.close()

    a = app(PLAIN, "unused", "--plugin", str(good), "--plugin", str(web))
    try:
        said = a.cmd("plugins")
        check(said == f"{line % 'no'}; id=web capability=web-engine form=helper api=1 open=no path={helper}", "`plugins` lists them", said)
        check(not lines(a) and not mapped(a, "libplugin.so") and not a.gaps(), "an app that does not use them opens none", a.tail())
        a.quit()
        check(not lines(a), "and none until its end", a.tail())
    finally:
        a.close()

    a = app(DRAWS, "used", env={"APKSIM_IOS_PLUGINS": f"{good},{web}"})
    try:
        a.wait_text("No OpenGL ES", 60)
        check(lines(a) == ["[plugin] opened", "[plugin] its own function"], "the first use opens it, once, with the library beside it and its own symbols", lines(a))
        check(mapped(a, str(path)) and a.cmd("plugins").startswith(line % "yes" + "; id=web"), "`plugins` says so", a.cmd("plugins"))
        check("OpenGL ES (libOSMesa.so.8 lacks what is needed)" in a.gaps() and gap not in a.gaps(), "what the library lacks is a gap", a.gaps())
    finally:
        a.close()

    # Its folder ends in a blank, which is not to get lost. A path that is relative to where the runner was started, and `restart`, whose process may be somewhere else.
    here, blank = os.getcwd(), plugin(tmp / "good ")
    os.chdir(tmp)
    try:
        a = app(DRAWS, "again", "--plugin", "./good ")
    finally:
        os.chdir(here)
    try:
        a.wait_text("No OpenGL ES", 60)
        check(a.cmd("restart") == "ok", "restart")
        a.wait_text("No OpenGL ES", 60)
        check(lines(a).count("[plugin] opened") == 2 and a.cmd("plugins") == (line % "yes").replace(str(good), str(blank)), "a restart keeps them", a.tail())
    finally:
        a.close()

    alone = plugin(tmp / "alone")
    (alone / "lib/libbeside.so").unlink()
    a = app(DRAWS, "alone", "--plugin", str(alone))
    try:
        a.wait_text("No OpenGL ES", 60)
        said = [g for g in a.gaps() if "does not open" in g]
        check(len(said) == 1 and said[0].startswith('OpenGL ES (the plugin "opengl" does not open: libbeside.so: cannot open'), "a library that cannot be opened is a gap that says why", a.gaps())
        check(a.cmd("plugins").split(" ")[4] == "open=no", "and it is not open", a.cmd("plugins"))
    finally:
        a.close()

    # By its id, from plugins/ beside the runner, where one that nobody named is not looked at.
    beside = tmp / "runner"
    beside.mkdir()
    for f in RUNNER.parent.iterdir():
        if f.name in ("ApksimKit.dylib", "libc++.1.dylib", "Metal.dylib", "JavaScriptCore.dylib", "swift") or f.name.startswith("ApksimKit"):
            (beside / f.name).symlink_to(f.resolve())
    shutil.copy(RUNNER, beside / "apksim-ios-linux")
    plugin(beside / "plugins/opengl")
    plugin(beside / "plugins/video", text="damaged")
    os.mkfifo(beside / "plugins/pipe")

    def end(*args, env=None):
        p = subprocess.run([beside / "apksim-ios-linux", "--state", tmp / "state", "--exit-after-first-frame", *args, DRAWS], capture_output=True,
                           text=True, errors="replace", timeout=90 * SLOW, env={**os.environ, "APKSIM_IOS_PLUGINS": "", **(env or {})})
        return p.returncode, p.stderr
    code, said = end()
    system = pathlib.Path("/usr/lib/aarch64-linux-gnu/libOSMesa.so.8").exists()  # one that is installed goes on working
    check(code == 0 and "[plugin]" not in said and (f"gap: {gap}\n" in said) != system, "nobody looks into the folder; the gap names the plugin", said[-400:])
    for how, (code, said) in {"--plugin opengl": end("--plugin", "opengl"), "APKSIM_IOS_PLUGINS=opengl": end(env={"APKSIM_IOS_PLUGINS": "opengl"})}.items():
        check(code == 0 and said.count("[plugin] opened\n") == 1, how, said[-400:])
    code, said = end("--plugin", "video")
    check(code == 2 and "is damaged: line 1" in said, "--plugin video, which is damaged", said[-400:])
    shutil.move(beside / "plugins/opengl", beside / "plugins/web")
    code, said = end("--plugin", "web")
    check(code == 2 and "the plugin there has the id opengl" in said, "a folder with another plugin in it", said[-400:])


def run():
    end_apps_with_us()
    os.environ.pop("APKSIM_IOS_PLUGINS", None)  # the image's own
    with tempfile.TemporaryDirectory(prefix="apksim-plugins-") as tmp:
        tmp = pathlib.Path(tmp).resolve()
        refusals(tmp)
        try:
            launches(tmp)
        except Failure as e:
            check(False, "the launches", e)
    print(f"plugins: {failed} failed" if failed else "plugins: all checks passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    if sys.argv[1:] not in (["build"], ["run"]):
        sys.exit(__doc__)
    build() if sys.argv[1] == "build" else run()
