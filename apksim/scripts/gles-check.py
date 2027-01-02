#!/usr/bin/env python3
"""`apksim gles` (scripts/gles.sh) against a server of the check's own, in a temporary home folder: no network, no real library.

Usage: gles-check.py                            the installer, the licence question, status, remove (a CI quick check)
       gles-check.py --launch FLUTTER.apk DIR   by hand, on a Mac: what a Flutter app says without a library, and that it
                                                draws with an installed one, cold, warm and in the beam sandbox. FLUTTER.apk
                                                is testapks/flutter-fixture's, DIR a folder with ANGLE's two files (copied
                                                into the temporary home, as if installed)
Nothing here accepts a licence: the files the check installs are its own."""
import hashlib, http.server, os, pathlib, pty, re, shutil, struct, subprocess, sys, tempfile, threading, time, zlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
TESTAPP = ROOT / "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
GAPS = ROOT / "testapks/gaps-fixture/gaps-fixture.apk"
COLD = "[apksim] cold launch: "  # said, with APKSIM_COLD_WHY_LOG=1, by every launch that no standby takes
MAC = sys.platform == "darwin"
NAMES = ("libEGL.dylib", "libGLESv2.dylib")
failed = []


def check(what, ok, seen=""):
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"\n     {str(seen)[-1500:]}"), flush=True)
    if not ok:
        failed.append(what)


class Server(http.server.BaseHTTPRequestHandler):
    body, mode, asked = b"", "", []

    def do_GET(self):
        Server.asked.append(self.path)
        if Server.mode == "missing":
            return self.send_error(404)
        if self.path.endswith(".xml"):
            part, code = b'<license id="android-sdk-license" type="text">THE &quot;SDK&quot; TERMS\n</license>\n<license id="x">NOT THIS</license>\n', 200
        elif Server.mode == "no ranges":
            part, code = Server.body, 200
        else:
            a, b = map(int, re.fullmatch(r"bytes=(\d+)-(\d+)", self.headers["Range"]).groups())
            part, code = Server.body[a:b + 1], 206
        self.send_response(code)
        self.send_header("Content-Length", str(len(part)))
        self.end_headers()
        self.wfile.write(part[:len(part) // 2] if Server.mode == "cut off" else part)

    def log_message(self, *a):
        pass


def installer(tmp):
    home, sources = tmp / "home", tmp / "sources"
    home.mkdir()
    sources.mkdir()
    # A package that is not deflated text at offset 0, and gles.sh with that package's pins and address.
    files, package, pins = {}, bytearray(os.urandom(777)), []
    for name in NAMES:
        files[name] = data = os.urandom(30000) + b"text " * 9000
        z = zlib.compressobj(9, zlib.DEFLATED, -15)
        packed = z.compress(data) + z.flush()
        pins.append(f"{name} {len(package)} {len(packed)} {len(data)} {zlib.crc32(data):08x} {hashlib.sha256(data).hexdigest()}")
        package += packed + os.urandom(99)
    package += os.urandom(200000)
    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Server)
    server.handle_error = lambda *a: None  # curl hangs up on a server that sends the whole package
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"

    def script(name, pins, at=base):
        text = (ROOT / "scripts/gles.sh").read_text()
        for pattern, value in ((r"^URL=.*$", f"URL={at}/package.zip"), (r"^LICENCES=.*$", f"LICENCES={at}/repository.xml"),
                               (r'^FILES="[^"]*"$', 'FILES="' + "\n".join(pins) + '"')):
            text, n = re.subn(pattern, value, text, flags=re.M)
            assert n == 1, pattern
        path = sources / name
        path.write_text(text)
        path.chmod(0o755)
        return path

    good = script("gles.sh", pins)
    env = {k: v for k, v in os.environ.items() if k.lower() not in ("http_proxy", "all_proxy")}
    env.update(HOME=str(home), ANDROID_HOME="", ANDROID_SDK_ROOT="", APKSIM_GLES_DIR="")
    if not MAC:  # the command is for Macs, what it does is not
        (tmp / "bin").mkdir()
        (tmp / "bin/uname").write_text("#!/bin/sh\necho Darwin\n")
        (tmp / "bin/uname").chmod(0o755)
        env["PATH"] = f"{tmp / 'bin'}:{env['PATH']}"
    root, versions, here = tmp / "root", home / ".apksim-versions", home / ".apksim-versions/gles"

    def run(*args, path=good, **more):
        r = subprocess.run([path, root, *args], stdin=subprocess.DEVNULL, capture_output=True, text=True, env={**env, **more})
        return r.returncode, r.stdout + r.stderr

    def typed(answers):
        """`install` in a terminal, where somebody types."""
        master, slave = pty.openpty()
        p = subprocess.Popen([good, root, "install"], stdin=slave, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env)
        os.close(slave)
        os.write(master, answers.encode())
        out = p.communicate(timeout=60)[0].decode()
        os.close(master)
        return p.returncode, out

    def bytes_there():
        return {n: (here / n).read_bytes() for n in NAMES} if here.exists() else None

    def leftovers():
        return [p.name for p in versions.glob(".*")] if versions.exists() else []

    code, out = run()
    check("status without a library names the command", code == 1 and "run: apksim gles install" in out, out)
    Server.asked.clear()
    code, out = run("install")
    check("without a terminal nothing is accepted or downloaded",
          code == 1 and "--accept-licence" in out and not Server.asked and not versions.exists(), (code, out, Server.asked))
    said = [s in out for s in (f"{base}/package.zip", "4 MB", "BSD 3-Clause", "Android Software Development Kit License Agreement",
                               "https://developer.android.com/studio/terms", str(here))]
    check("source, size, both licences and the place are said first", all(said), (said, out))
    for answer in ("no\n", "\n", "y\n", "\x04"):
        code, out = typed(answer)
        check(f"{answer!r} is not yes", code == 1 and "nothing was downloaded" in out and not Server.asked and not here.exists(), (code, out))
    code, out = typed("read\nno\n")
    check("read shows both licences in full, and asks again", code == 1 and 'THE "SDK" TERMS' in out and "NOT THIS" not in out
          and "THIS SOFTWARE IS PROVIDED BY" in out and out.count("Do you accept") == 2 and not here.exists(), (code, out))
    code, out = run("install", "--yes")
    check("no other flag accepts", code == 2 and not here.exists(), (code, out))

    Server.body = bytes(package)
    for mode, want, says in (("cut off", 4, "download failed"), ("no ranges", 4, "does not send parts"), ("missing", 4, "download failed")):
        Server.mode = mode
        code, out = run("install", "--accept-licence")
        check(f"a download that is {mode}: nothing is left", code == want and says in out and not here.exists() and not leftovers(), (code, out, leftovers()))
    Server.mode = ""
    code, out = run("install", "--accept-licence", path=script("nobody.sh", pins, "http://127.0.0.1:9"))
    check("no server: nothing is left", code == 4 and not here.exists() and not leftovers(), (code, out))
    older = versions / "0.103.0"
    older.mkdir(parents=True)
    (older / "apksim").write_text("#!/bin/sh\n")
    (older / "apksim").chmod(0o755)
    (versions / "use").write_text("0.103.0\n")
    code, out = typed("yes\n")
    check("yes installs both files", code == 0 and bytes_there() == files and "Installed" in out, (code, out))
    warns = "this Mac runs apksim 0.103.0 (apksim use), which does not look there"
    check("a pinned release that does not look there is named, by status too", warns in out and warns in run("status")[1], out)
    (older / "scripts").mkdir()
    (older / "scripts/gles.sh").write_text("")
    check("and not one that does", "apksim use" not in run("status")[1], run("status"))
    shutil.rmtree(older)
    (versions / "use").unlink()
    check("with ANGLE's licence and where they are from, and no download left", "THIS SOFTWARE IS PROVIDED BY" in (here / "LICENSE.txt").read_text()
          and base in (here / "LICENSE.txt").read_text() and not leftovers(), leftovers())
    code, out = run("status")
    check("status finds it", code == 0 and str(here) in out and "from apksim gles install" in out, (code, out))
    Server.asked.clear()
    code, out = run("install")
    check("a second install has nothing to ask or fetch", code == 0 and "Already installed" in out and not Server.asked, (code, out))

    newer = [re.sub(r"\S+$", "0" * 64, p) for p in pins]
    code, out = run("install", "--accept-licence", path=script("newer.sh", newer))
    check("bytes that are not the pinned ones are refused, and the earlier copy stays",
          code == 5 and bytes_there() == files and not leftovers(), (code, out))
    code, out = run("status", path=sources / "newer.sh")
    check("status says when the copy is another apksim's", code == 0 and "earlier apksim gles install" in out, (code, out))
    (here / NAMES[0]).write_bytes(b"old")
    code, out = run("install", "--accept-license")
    check("an install replaces an earlier copy", code == 0 and bytes_there() == files and not leftovers(), (code, out))

    parity(run, env, tmp, root, here)
    code, out = run("remove")
    check("remove takes it away", code == 0 and not here.exists(), (code, out))
    code, out = run("remove")
    check("and says when there is nothing", code == 0 and "Nothing to remove" in out, (code, out))
    server.shutdown()


def parity(run, env, tmp, root, here):
    """The shell's search and the runtime's (Gl.libraryDir) name the same folder, whichever are there."""
    jar = ROOT / "work/apksim.jar"
    jdk = subprocess.run(["bash", "-c", 'ROOT=$PWD; . scripts/jdk.sh; echo "$JDK"'], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    java = f"{jdk}/bin/java"
    if not jar.exists() or not jdk:
        return check("the runtime's search: work/apksim.jar and a JDK (scripts/build.sh)", False)
    src = tmp / "Where.java"
    src.write_text("public class Where { public static void main(String[] a) { System.out.println(dev.apksim.gl.Gl.libraryDir()); } }\n")
    explicit, own, sdk = tmp / "explicit", root / "work/runtime/gles", tmp / "sdk/emulator/lib64/gles_angle"
    usual = pathlib.Path(env["HOME"], "Library/Android/sdk/emulator/lib64/gles_angle")
    kept = tmp / "kept"
    shutil.copytree(here, kept)
    for there in ((explicit, own, here, sdk, usual), (own, here, sdk, usual), (here, sdk, usual), (sdk, usual), (usual,), ()):
        for d in (explicit, own, here, sdk, usual):
            shutil.rmtree(d, ignore_errors=True)
            if d in there:
                shutil.copytree(kept, d)
        shell = run("dir", APKSIM_GLES_DIR=str(explicit), ANDROID_HOME=str(tmp / "sdk"))[1].strip()
        # os.name: the folders are a Mac's, whatever runs this check.
        r = subprocess.run([java, "-Dos.name=Mac OS X", f"-Duser.home={env['HOME']}", f"-Dapksim.runtime={root / 'work/runtime'}", f"-Dapksim.gles.dir={explicit}",
                            f"-Dapksim.gles.sdk={tmp / 'sdk'}", f"-Dapksim.gles.installed={here}", "-cp", str(jar), str(src)], capture_output=True, text=True)
        want = str(there[0]) if there else ""
        check(f"the shell and the runtime both take {there[0].relative_to(tmp) if there else 'none'}",
              shell == want and r.stdout.strip() == (want or "null"), (want, shell, r.stdout, r.stderr))
    for d in (explicit, own, sdk, usual):
        shutil.rmtree(d, ignore_errors=True)
    shutil.copytree(kept, here)


def launches(tmp, apk, angle):
    home = tmp / "home"
    here = home / ".apksim-versions/gles"
    broken = tmp / "broken"
    for d in (home, broken):
        d.mkdir()
    for n in NAMES:
        (broken / n).write_text("not a library")
    env = {**os.environ, "HOME": str(home), "ANDROID_HOME": "", "ANDROID_SDK_ROOT": "", "APKSIM_GLES_DIR": "", "APKSIM_STANDBY": "0",
           "APKSIM_COLD_WHY_LOG": "1",
           "JAVA_TOOL_OPTIONS": f"-Duser.home={home}"}  # HOME alone does not move Java's, where the SDK's usual folder is

    def launch(what, *options, app=apk, **more):
        r = subprocess.run([ROOT / "apksim", *options, "--headless", "--no-network", "--exit-after-first-frame", app],
                           stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", timeout=180, env={**env, **more})
        return r.returncode, r.stdout, ([l for l in r.stdout.splitlines() if l.startswith("[apksim]")] or [""])[-1]

    needs = "libflutter.so draws with OpenGL ES, "
    code, out, last = launch("none")
    check("no library: the last line says what to run", code == 10 and needs + "and this Mac has no library for it (ANGLE)" in last
          and last.endswith("run: apksim gles install"), (code, last))
    check("and no other engine is suggested", "--engine droidsim" not in out, out)
    code, out, last = launch("broken", APKSIM_GLES_DIR=str(broken))
    check("one that does not load: why, and not to install", code == 10 and f"{needs}and the library for it in {broken} cannot be used: " in last
          and "gles install" not in out, (code, last))
    code, out, last = launch("off", "--gles", "off")
    check("--gles off is named", code == 10 and needs + "which --gles off turns off" in last, (code, last))
    code, out, last = launch("fixture", app=TESTAPP)
    check("an app that needs none starts, and nothing is said", code == 0 and "gles install" not in out, (code, last))
    code, out, last = launch("its native EGL", "--activity", ".NativeSurfaceActivity", app=TESTAPP)
    lines = [l for l in out.splitlines() if "libeglfixture.so draws with OpenGL ES" in l]
    check("a library of any app that lacks it has a line of its own", len(lines) == 1 and lines[0].endswith("run: apksim gles install"), out)
    for how, end in (("crash", "native crash: SIGSEGV in lib/arm64-v8a/libgapsgles.so+0x"), ("abort", "native abort"), ("lookup", "native abort")):
        for why, says, more in (("no library", "and this Mac has no library for it (ANGLE). To get it, run: apksim gles install", {}),
                                ("one that does not load", f"and the library for it in {broken} cannot be used: ", {"APKSIM_GLES_DIR": str(broken)})):
            code, out, last = launch(how, "--feature", f"gapsfixture.gles-{how}", app=GAPS, **more)
            tail = out[out.find("[apksim] exit 134: " + end):] if "[apksim] exit 134: " + end in out else ""
            check(f"a native {how} with {why}: its end says so, and suggests no other engine", code in (134, -6)
                  and tail.count("[apksim] the app's native code draws with OpenGL ES, " + says) == 1 and "--engine droidsim" not in out, (code, out))
    here.mkdir(parents=True)
    for n in NAMES:
        shutil.copy(pathlib.Path(angle, n), here / n)
    code, out, last = launch("crash", "--feature", "gapsfixture.gles-crash", app=GAPS)
    check("with a library a native crash says nothing about one", code in (134, -6) and f"[apksim] native EGL: {here}" in out
          and "draws with OpenGL ES" not in out, (code, out))
    code, out, last = launch("installed")
    check("the installed one draws, cold", code == 0 and f"[apksim] native EGL: {here}" in out and COLD in out, (code, out))
    code, out, last = launch("beam", "--fresh", "--data-slots", "beam", APKSIM_BEAM_SANDBOX="1")
    check("and in the beam sandbox", code == 0 and f"[apksim] native EGL: {here}" in out, (code, out))
    sdk = home / "Library/Android/sdk/emulator/lib64"
    sdk.mkdir(parents=True)
    here.rename(sdk / "gles_angle")
    code, out, last = launch("beam sdk", "--fresh", "--data-slots", "beam", APKSIM_BEAM_SANDBOX="1")
    check("and there the Android SDK's", code == 0 and f"[apksim] native EGL: {sdk}/gles_angle" in out, (code, out))
    (sdk / "gles_angle").rename(here)
    try:
        for _ in range(8):  # the first launch starts the standby, which takes a few seconds
            code, out, last = launch("warm", APKSIM_STANDBY="1")
            if COLD not in out:
                break
            time.sleep(2)
        pressure = subprocess.run(["sysctl", "-n", "kern.memorystatus_vm_pressure_level"], capture_output=True, text=True).stdout.strip()
        check("and warm", code == 0 and f"[apksim] native EGL: {here}" in out and COLD not in out,
              out + f"\nexit {code}; macOS's memory pressure is {pressure} (above 1 a standby quits, and every launch is cold)")
    finally:
        subprocess.run([ROOT / "apksim", "--stop-standbys"], env=env, capture_output=True)


with tempfile.TemporaryDirectory() as t:
    t = pathlib.Path(t).resolve()
    if sys.argv[1:2] == ["--launch"] and len(sys.argv) == 4:
        launches(t, pathlib.Path(sys.argv[2]).resolve(), pathlib.Path(sys.argv[3]).resolve())
    elif len(sys.argv) == 1:
        installer(t)
    else:
        sys.exit(__doc__)
print(f"gles-check: {len(failed)} failed" if failed else "gles-check: ok")
sys.exit(bool(failed))
