#!/bin/bash
# Builds the Mac native libraries and helpers into work/runtime, recompiling only stale targets.
# The app's own dylibs must be arm64 like the JVM.
# Usage: scripts/build-native.sh [--clean] [--verbose] [-j N]   (FORCE=1 forces a full rebuild)
set -euo pipefail
unset CDPATH
ROOT="$(cd -P "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/scripts/jdk.sh"   # JNI headers
mkdir -p "$ROOT/work/runtime"
# The oldest macOS the libraries load on. Without it clang takes the building Mac's own version, and a release built on
# macOS 27 would start nowhere else (package-release.sh refuses one).
export MACOSX_DEPLOYMENT_TARGET="${MACOSX_DEPLOYMENT_TARGET:-15.0}"
exec python3 -I - "$ROOT" "$JDK" "$@" <<'PY'
from __future__ import annotations
import argparse
import concurrent.futures
import fcntl
import hashlib
import json
import os
import platform
import plistlib
import re
import shlex
import shutil
import signal
import subprocess
import sys
import threading
import time
from dataclasses import dataclass

STAMP_VERSION = 1
TRACKED_ENV_VARS = (
    "APKSIM_NATIVE_CC",
    "SDKROOT",
    "DEVELOPER_DIR",
    "MACOSX_DEPLOYMENT_TARGET",
    "CPATH",
    "C_INCLUDE_PATH",
    "OBJC_INCLUDE_PATH",
    "LIBRARY_PATH",
    "TOOLCHAINS",
    "ZERO_AR_DATE",
    "SOURCE_DATE_EPOCH",
    "APKSIM_NATIVE_CFLAGS",
    "APKSIM_NATIVE_LDFLAGS",
)


@dataclass(frozen=True)
class Target:
    output: str
    sources: tuple[str, ...]
    cflags: tuple[str, ...]
    ldflags: tuple[str, ...] = ()
    jni: bool = True
    dylib: bool = True
    entitlements: tuple[str, ...] = ()  # of a program (single-source targets): signed by nobody, with these


TARGETS = (
    Target(
        "libsimwindow.dylib",
        ("simwindow.m", "canvas.m", "agentsession.m"),
        ("-O2", "-fobjc-arc"),
        (
            "-framework", "Cocoa",
            "-framework", "Accelerate",
            "-framework", "QuartzCore",
            "-framework", "Metal",
            "-framework", "SceneKit",
            "-framework", "IOSurface",
            "-framework", "AVFoundation",
            "-framework", "CoreMedia",
            "-framework", "CoreVideo",
            "-framework", "UniformTypeIdentifiers",
            "-framework", "AuthenticationServices",
        ),
    ),
    Target(
        "libelfloader.dylib",
        (
            "aaudio.c", "elfloader.c", "bionic.c", "bionic_common.c", "bionic_signals.c",
            "bionic_libc.c", "bionic_fts.c", "bionic_sys.c", "bionic_wchar.c", "bionic_net.c",
            "bionic_events.c", "bionic_inotify.c", "jnibridge.c", "jnigraphics.c", "nativegl.c",
            "msaaresolve.c", "externaltex.c", "hwbuffer.c", "assets.c", "aconfig.c", "alooper.c",
            "atrace.c", "sharedmem.c", "crashnotes.c", "rawsyscalls.c", "nativeactivity.c",
        ),
        ("-O2", "-Wno-deprecated-declarations"),
        ("-lresolv", "-framework", "AudioToolbox"),
    ),
    # The same loader and C library for the ART engine (native.md "The ART engine"): JNI, files and windows are its Java's.
    Target(
        "libartelf.dylib",
        (
            "artbridge.c", "elfloader.c", "bionic.c", "bionic_common.c", "bionic_signals.c",
            "bionic_libc.c", "bionic_fts.c", "bionic_sys.c", "bionic_wchar.c", "bionic_net.c",
            "bionic_events.c", "bionic_inotify.c", "crashnotes.c", "rawsyscalls.c",
        ),
        ("-O2", "-Wno-deprecated-declarations", "-DAPKSIM_STANDALONE_ART", "-DAPKSIM_ART_BRIDGE"),
        ("-lresolv",),
    ),
    Target(
        "libgpushader.dylib",
        ("gpushader.m",),
        ("-O2", "-fobjc-arc"),
        ("-framework", "Metal", "-framework", "Foundation"),
    ),
    # The ART engine's Canvas and AGSL (art/ffm/dev/apksim/art/Metal.java).
    Target(
        "libartmetal.dylib",
        ("artmetal.m",),
        ("-O2", "-fobjc-arc", "-Wall", "-fvisibility=hidden"),
        ("-framework", "Metal", "-framework", "Foundation"),
        jni=False,
    ),
    # ANGLE's compiled shaders kept between launches: loaded with ANGLE (nativegl.c).
    Target(
        "libglcache.dylib",
        ("glcache.m",),
        ("-O2", "-fobjc-arc", "-Wall"),
        ("-lz", "-framework", "Metal", "-framework", "Foundation"),
        jni=False,
    ),
    Target(
        "libvtdecoder.dylib",
        ("videotoolbox.m",),
        ("-O2", "-fobjc-arc"),
        (
            "-framework", "VideoToolbox",
            "-framework", "CoreMedia",
            "-framework", "CoreVideo",
            "-framework", "CoreFoundation",
            "-framework", "Accelerate",
        ),
    ),
    # apksim serve's H.264 stream (dev.apksim.video.H264Encoder).
    Target(
        "libh264enc.dylib",
        ("h264enc.m",),
        ("-O2", "-fobjc-arc"),
        (
            "-framework", "VideoToolbox",
            "-framework", "CoreMedia",
            "-framework", "CoreVideo",
            "-framework", "CoreFoundation",
        ),
    ),
    Target(
        "libsimaudio.dylib",
        ("audio.m",),
        ("-O2", "-fobjc-arc"),
        ("-framework", "AudioToolbox", "-framework", "CoreAudio", "-framework", "Foundation"),
    ),
    # apksim serve's sound as Opus (dev.apksim.video.OpusEncoder): AudioToolbox's own Opus encoder.
    Target(
        "libaudioenc.dylib",
        ("opusenc.m",),
        ("-O2", "-fobjc-arc"),
        ("-framework", "AudioToolbox",),
    ),
    # android.webkit.WebView's pages (dev.apksim.webview): loaded when an app first loads one.
    Target(
        "libwebview.dylib",
        ("webview.m",),
        ("-O2", "-fobjc-arc", "-Wall"),
        (
            "-framework", "Cocoa",
            "-framework", "Network",
            "-framework", "Security",
            "-framework", "WebKit",
            "-framework", "Carbon",
        ),
    ),
    # android.graphics.pdf.PdfRenderer's documents (dev.apksim.ShadowSimPdfDocument): loaded when an app opens its first.
    Target(
        "libpdf.dylib",
        ("pdf.m",),
        ("-O2", "-fobjc-arc", "-Wall"),
        ("-framework", "AppKit", "-framework", "PDFKit", "-framework", "CoreGraphics"),
    ),
    # androidx.javascriptengine's isolates (dev.apksim.webview.JsSandbox): a process each, started when an app makes one.
    Target(
        "apksim-jsengine",
        ("jsengine.c",),
        ("-O2", "-Wall"),
        # JavaScriptCore compiles nothing in a program without the entitlement, which makes scripts several times slower.
        ("-framework", "JavaScriptCore", "-Wl,-no_adhoc_codesign"),
        jni=False,
        dylib=False,
        entitlements=("com.apple.security.cs.allow-jit",),
    ),
    # Warm launches (Standby.java): the standby's socket hand-off and the launcher's client.
    Target("libstandby.dylib", ("standby.c",), ("-O2",), ("-lobjc",)),
    Target("apksim-client", ("apksim-client.c",), ("-O2",), jni=False, dylib=False),
    # Unused heap pages given back while idle (HeapTrim.java).
    Target("libheaptrim.dylib", ("heaptrim.c",), ("-O2",)),
    # The screen as shared IOSurfaces for a host on the same Mac (SharedSurface.java, `surfacewatch`).
    Target(
        "libsharedsurface.dylib",
        ("sharedsurface.m",),
        ("-O2", "-fobjc-arc"),
        ("-framework", "Foundation", "-framework", "IOSurface"),
    ),
    # The scheduling class of the threads a launch waits for (ThreadQos.java).
    Target("libthreadqos.dylib", ("threadqos.c",), ("-O2",)),
    # Hardware layers and blurred shadows that did not change are not drawn again (HwuiPatch.java).
    Target("libhwuipatch.dylib", ("hwuipatch.c",), ("-O2", "-Wall")),
    # --no-network: Java's IPv4 loopback connects over IPv4 sockets, which the sandbox allows (loopback.c).
    Target("libloopback.dylib", ("loopback.c",), ("-O2",), jni=False),
    # External storage at /storage/emulated/0 (DevicePaths): file calls on it reach the data slot's sdcard folder.
    Target("libdevicepaths.dylib", ("devicepaths.c",), ("-O2",)),
    # android.util.Xml.parse with a SAX handler (NativeExpat.java): Android's ExpatParser over macOS's Expat.
    Target("libexpatparser.dylib", ("expatparser.c",), ("-O2", "-Wall"), ("-lexpat",)),
    # The system shell (`apksim os`, docs/multi-app.md): several apps' screens in one window, from their shared surfaces.
    Target(
        "apksim-shell",
        ("shell.m", "surfaceclient.m"),
        ("-O2", "-fobjc-arc", "-Wall"),
        (
            "-framework", "Cocoa",
            "-framework", "QuartzCore",
            "-framework", "IOSurface",
            "-framework", "ImageIO",
            "-framework", "CoreText",
            "-framework", "CoreImage",
            "-framework", "UniformTypeIdentifiers",
            "-framework", "Accelerate",
            "-lbsm",
        ),
        jni=False,
        dylib=False,
    ),
)


def fail(msg: str, code: int = 1) -> None:
    print(f"build-native.sh: {msg}", file=sys.stderr)
    raise SystemExit(code)


def sha256_json(obj) -> str:
    data = json.dumps(obj, sort_keys=True, separators=(",", ":")).encode("utf-8")
    return hashlib.sha256(data).hexdigest()


def hash_file_direct(path: str) -> str | None:
    try:
        digest = hashlib.sha256()
        with open(path, "rb") as f:
            while True:
                chunk = f.read(65536)
                if not chunk:
                    break
                digest.update(chunk)
        return digest.hexdigest()
    except OSError:
        return None


def parse_depfile(path: str, root: str) -> list[str]:
    with open(path, "r", encoding="utf-8", errors="surrogateescape") as f:
        raw = f.read()
    raw = raw.replace("\\\r\n", " ").replace("\\\n", " ")
    i = 0
    n = len(raw)
    colon = -1
    while i < n:
        c = raw[i]
        if c == "\\" and i + 1 < n:
            i += 2
            continue
        if c == ":":
            colon = i
            break
        i += 1
    if colon < 0:
        raise ValueError(f"malformed depfile (missing colon): {path}")
    rest = raw[colon + 1:]
    deps: list[str] = []
    buf: list[str] = []
    i = 0
    m = len(rest)
    while i < m:
        c = rest[i]
        if c in " \t\r\n":
            if buf:
                deps.append("".join(buf))
                buf.clear()
            i += 1
        elif c == "\\" and i + 1 < m:
            j = i
            while j < m and rest[j] == "\\":
                j += 1
            count = j - i
            if j < m and rest[j] in " \t:#":
                buf.append("\\" * (count // 2))
                buf.append(rest[j])
                i = j + 1
            else:
                buf.append(rest[i:j])
                i = j
        elif c == "$" and i + 1 < m and rest[i + 1] == "$":
            buf.append("$")
            i += 2
        else:
            buf.append(c)
            i += 1
    if buf:
        deps.append("".join(buf))
    resolved: list[str] = []
    seen: set[str] = set()
    for d in deps:
        p = os.path.normpath(d if os.path.isabs(d) else os.path.join(root, d))
        if p not in seen:
            seen.add(p)
            resolved.append(p)
    return resolved


def run_probe(cmd: list[str]) -> str:
    try:
        r = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    except OSError as e:
        fail(f"failed to run {' '.join(cmd)}: {e}")
    if r.returncode != 0:
        out = r.stdout.strip()
        fail(f"{' '.join(cmd)} failed (exit {r.returncode}){': ' + out if out else ''}")
    return r.stdout.strip()


def probe_toolchain(jdk: str) -> tuple[str, str, tuple[str, ...]]:
    cc = os.environ.get("APKSIM_NATIVE_CC", "").strip() or "clang"
    cc_path = shutil.which(cc)
    if not cc_path:
        fail(f"compiler not found: {cc}")
    cc_real = os.path.realpath(cc_path)
    try:
        st = os.stat(cc_real)
        cc_stat = [st.st_size, st.st_mtime_ns, st.st_ino]
    except OSError as e:
        fail(f"cannot stat compiler {cc_real}: {e}")

    with concurrent.futures.ThreadPoolExecutor(max_workers=3) as ex:
        f_ver = ex.submit(run_probe, [cc_path, "--version"])
        f_sdk_path = ex.submit(run_probe, ["xcrun", "--show-sdk-path"])
        f_sdk_ver = ex.submit(run_probe, ["xcrun", "--show-sdk-version"])
        cc_version = f_ver.result()
        sdk_path = f_sdk_path.result()
        sdk_version = f_sdk_ver.result()

    if not sdk_path or not sdk_version:
        fail("xcrun returned an empty macOS SDK path or version")

    sdk_real = os.path.realpath(sdk_path)
    skip_prefixes: list[str] = []
    for p in (os.path.normpath(sdk_path), os.path.normpath(sdk_real)):
        if p and p != "/":
            pref = p.rstrip("/") + "/"
            if pref not in skip_prefixes:
                skip_prefixes.append(pref)

    m = re.search(r"^InstalledDir:\s*(.+)$", cc_version, re.M)
    if m:
        inst_real = os.path.realpath(m.group(1).strip())
        clang_inc = os.path.normpath(os.path.join(os.path.dirname(inst_real), "lib", "clang"))
        if clang_inc and clang_inc != "/":
            skip_prefixes.append(clang_inc.rstrip("/") + "/")

    info = {
        "stamp_version": STAMP_VERSION,
        "cc": cc,
        "cc_path": cc_path,
        "cc_real": cc_real,
        "cc_stat": cc_stat,
        "cc_version": cc_version,
        "sdk_path": sdk_path,
        "sdk_real": sdk_real,
        "sdk_version": sdk_version,
        "jdk_real": os.path.realpath(jdk),
        "platform": [platform.system(), platform.machine()],
        "env": {k: os.environ.get(k) for k in TRACKED_ENV_VARS},
    }
    return cc_path, sha256_json(info), tuple(skip_prefixes)


def read_stamp(path: str) -> dict | None:
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        if isinstance(data, dict) and data.get("version") == STAMP_VERSION:
            return data
    except (OSError, ValueError):
        pass
    return None


def write_json_atomic(path: str, data: dict, pid: int) -> None:
    parent = os.path.dirname(path)
    os.makedirs(parent, exist_ok=True)
    tmp = os.path.join(parent, f".{os.path.basename(path)}.tmp.{pid}")
    try:
        with open(tmp, "w", encoding="utf-8") as f:
            json.dump(data, f, sort_keys=True, separators=(",", ":"))
            f.write("\n")
        os.replace(tmp, path)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def main() -> int:
    root = sys.argv[1]
    jdk = sys.argv[2]
    ap = argparse.ArgumentParser(prog="build-native.sh")
    ap.add_argument("--clean", action="store_true", help="force a full rebuild of all native targets")
    ap.add_argument("-v", "--verbose", action="store_true", help="log rebuilt and up-to-date targets")
    ap.add_argument("-j", "--jobs", type=int, default=0, help="parallel compiler jobs (default: CPU count)")
    args = ap.parse_args(sys.argv[3:])

    force_env = os.environ.get("FORCE", "").strip().lower()
    clean = args.clean or force_env not in ("", "0", "false", "no")
    jobs = args.jobs if args.jobs > 0 else max(1, os.cpu_count() or 4)
    verbose = args.verbose or os.environ.get("APKSIM_NATIVE_VERBOSE", "").strip() not in ("", "0")

    extra_cflags = tuple(shlex.split(os.environ.get("APKSIM_NATIVE_CFLAGS", "")))
    extra_ldflags = tuple(shlex.split(os.environ.get("APKSIM_NATIVE_LDFLAGS", "")))

    native_dir = os.path.join(root, "native")
    runtime_dir = os.path.join(root, "work", "runtime")
    build_dir = os.path.join(root, "work", "native-build")
    obj_dir = os.path.join(build_dir, "obj")
    stamp_dir = os.path.join(build_dir, "stamps")
    obj_stamp_dir = os.path.join(stamp_dir, "obj")
    dep_dir = os.path.join(build_dir, "deps")
    for d in (runtime_dir, obj_dir, stamp_dir, obj_stamp_dir, dep_dir):
        os.makedirs(d, exist_ok=True)

    lock_path = os.path.join(build_dir, "lock")
    lock_fd = open(lock_path, "a+")
    fcntl.flock(lock_fd.fileno(), fcntl.LOCK_EX)

    pid = os.getpid()
    known_outputs = {t.output for t in TARGETS}
    runtime_tmp_re = re.compile(r"^\.(.+)\.tmp\.(\d+)$")
    build_tmp_re = re.compile(r"\.tmp\.\d+(?:\.d)?$")

    def sweep_stale_temps() -> None:
        try:
            for name in os.listdir(runtime_dir):
                m = runtime_tmp_re.match(name)
                if m and m.group(1) in known_outputs:
                    try:
                        os.unlink(os.path.join(runtime_dir, name))
                    except OSError:
                        pass
        except OSError:
            pass
        for d in (obj_dir, stamp_dir, obj_stamp_dir, dep_dir):
            try:
                for name in os.listdir(d):
                    if build_tmp_re.search(name):
                        try:
                            os.unlink(os.path.join(d, name))
                        except OSError:
                            pass
            except OSError:
                pass

    temp_lock = threading.Lock()
    temp_files: set[str] = set()
    proc_lock = threading.Lock()
    active_procs: set[subprocess.Popen] = set()
    interrupted = threading.Event()
    print_lock = threading.Lock()

    def register_temp(path: str) -> None:
        with temp_lock:
            temp_files.add(path)

    def unregister_temp(path: str) -> None:
        with temp_lock:
            temp_files.discard(path)

    def terminate_active_procs() -> None:
        with proc_lock:
            procs = list(active_procs)
        for p in procs:
            try:
                p.terminate()
            except OSError:
                pass
        for p in procs:
            try:
                p.wait(timeout=5)
            except (OSError, subprocess.TimeoutExpired):
                try:
                    p.kill()
                    p.wait(timeout=2)
                except (OSError, subprocess.TimeoutExpired):
                    pass

    def cleanup_temps() -> None:
        with temp_lock:
            paths = list(temp_files)
            temp_files.clear()
        for p in paths:
            try:
                os.unlink(p)
            except OSError:
                pass

    def on_signal(signum, _frame):
        interrupted.set()
        with proc_lock:
            procs = list(active_procs)
        for p in procs:
            try:
                p.terminate()
            except OSError:
                pass
        raise SystemExit(128 + signum)

    signal.signal(signal.SIGINT, on_signal)
    signal.signal(signal.SIGTERM, on_signal)

    try:
        sweep_stale_temps()
        cc_path, toolchain_hash, skip_prefixes = probe_toolchain(jdk)
        jni_flags = (f"-I{jdk}/include", f"-I{jdk}/include/darwin")

        hash_lock = threading.Lock()
        hash_cache: dict[str, str | None] = {}

        def sha256_file(path: str) -> str | None:
            with hash_lock:
                if path in hash_cache:
                    return hash_cache[path]
            h = hash_file_direct(path)
            with hash_lock:
                hash_cache[path] = h
            return h

        def is_skipped_dep(path: str) -> bool:
            for pref in skip_prefixes:
                if path.startswith(pref):
                    return True
            return False

        def deps_fresh(stamp: dict, required_src: str) -> bool:
            deps = stamp.get("deps")
            if not isinstance(deps, dict) or required_src not in deps:
                return False
            for dep_path, expected_sha in deps.items():
                if not isinstance(dep_path, str) or not isinstance(expected_sha, str):
                    return False
                if sha256_file(dep_path) != expected_sha:
                    return False
            return True

        def collect_dep_hashes(
            dep_file: str,
            required_src: str,
            compile_start_ns: int,
            pre_hashes: dict[str, str],
        ) -> tuple[dict[str, str], bool]:
            """Parse depfile and hash every non-SDK dependency directly.

            Returns (deps, raced) where raced is True if any dependency's mtime/ctime is at or
            after compile_start_ns, or if any previously known dependency's content changed
            during compilation.
            """
            parsed = parse_depfile(dep_file, root)
            if required_src not in parsed:
                parsed.insert(0, required_src)
            deps: dict[str, str] = {}
            raced = False
            for p in parsed:
                if p != required_src and is_skipped_dep(p):
                    continue
                try:
                    st = os.stat(p)
                except OSError:
                    raise RuntimeError(f"dependency listed by compiler cannot be read: {p}")
                if st.st_mtime_ns >= compile_start_ns or st.st_ctime_ns >= compile_start_ns:
                    raced = True
                h = hash_file_direct(p)
                if h is None:
                    raise RuntimeError(f"dependency listed by compiler cannot be read: {p}")
                if p in pre_hashes and pre_hashes[p] != h:
                    raced = True
                deps[p] = h
            return deps, raced

        def run_compiler(cmd: list[str]) -> tuple[int, str]:
            if interrupted.is_set():
                return 1, ""
            proc = subprocess.Popen(
                cmd,
                cwd=root,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
            )
            with proc_lock:
                active_procs.add(proc)
                if interrupted.is_set():
                    try:
                        proc.terminate()
                    except OSError:
                        pass
            try:
                out, _ = proc.communicate()
                rc = proc.returncode
            finally:
                with proc_lock:
                    active_procs.discard(proc)
            if out:
                with print_lock:
                    sys.stderr.write(out)
                    sys.stderr.flush()
            return rc, out

        # Plan all compile units (multi-file .o units and single-file targets)
        stage1_tasks = []  # (sort_size_desc, kind, payload)
        multi_targets = []  # (target, obj_infos, link_argv, link_recipe_hash, final_out, stamp_path)
        single_targets_status: dict[str, bool] = {}  # output -> up_to_date

        for t in TARGETS:
            final_out = os.path.join(runtime_dir, t.output)
            stamp_path = os.path.join(stamp_dir, f"{t.output}.json")
            target_jni = jni_flags if t.jni else ()
            if len(t.sources) == 1:
                src = os.path.normpath(os.path.join(native_dir, t.sources[0]))
                canonical_argv = [
                    cc_path,
                    *t.cflags,
                    *target_jni,
                    *extra_cflags,
                    *(("-dynamiclib", "-install_name", final_out) if t.dylib else ()),
                    *t.ldflags,
                    *extra_ldflags,
                    "-o",
                    final_out,
                    src,
                ]
                recipe_hash = sha256_json([*canonical_argv, *t.entitlements])
                up_to_date = False
                prev_stamp = read_stamp(stamp_path)
                if not clean and os.path.isfile(final_out):
                    if (
                        prev_stamp is not None
                        and prev_stamp.get("toolchain") == toolchain_hash
                        and prev_stamp.get("recipe") == recipe_hash
                        and sha256_file(final_out) == prev_stamp.get("output_sha256")
                        and deps_fresh(prev_stamp, src)
                    ):
                        up_to_date = True
                single_targets_status[t.output] = up_to_date
                if not up_to_date:
                    prev_dep_paths = [src]
                    if prev_stamp is not None and isinstance(prev_stamp.get("deps"), dict):
                        for dp in prev_stamp["deps"]:
                            if isinstance(dp, str) and dp != src:
                                prev_dep_paths.append(dp)
                    size = os.path.getsize(src) if os.path.isfile(src) else 0
                    stage1_tasks.append((
                        -size,
                        "single",
                        (t, src, canonical_argv, recipe_hash, final_out, stamp_path, prev_dep_paths),
                    ))
            else:
                obj_infos = []
                obj_paths = []
                for src_name in t.sources:
                    src = os.path.normpath(os.path.join(native_dir, src_name))
                    obj_key = f"{t.output}__{src_name}"
                    obj_path = os.path.join(obj_dir, f"{obj_key}.o")
                    obj_stamp = os.path.join(obj_stamp_dir, f"{obj_key}.json")
                    compile_argv = [
                        cc_path,
                        *t.cflags,
                        *target_jni,
                        *extra_cflags,
                        "-c",
                        src,
                        "-o",
                        obj_path,
                    ]
                    recipe_hash = sha256_json(compile_argv)
                    up_to_date = False
                    obj_sha = None
                    prev_stamp = read_stamp(obj_stamp)
                    if not clean and os.path.isfile(obj_path):
                        if (
                            prev_stamp is not None
                            and prev_stamp.get("toolchain") == toolchain_hash
                            and prev_stamp.get("recipe") == recipe_hash
                        ):
                            obj_sha = sha256_file(obj_path)
                            if obj_sha == prev_stamp.get("output_sha256") and deps_fresh(prev_stamp, src):
                                up_to_date = True
                    prev_dep_paths = [src]
                    if prev_stamp is not None and isinstance(prev_stamp.get("deps"), dict):
                        for dp in prev_stamp["deps"]:
                            if isinstance(dp, str) and dp != src:
                                prev_dep_paths.append(dp)
                    obj_infos.append([
                        obj_key, src, obj_path, obj_stamp, compile_argv,
                        recipe_hash, up_to_date, obj_sha, False, prev_dep_paths,
                    ])
                    obj_paths.append(obj_path)
                    if not up_to_date:
                        size = os.path.getsize(src) if os.path.isfile(src) else 0
                        stage1_tasks.append((
                            -size,
                            "obj",
                            (t.output, obj_infos[-1]),
                        ))
                link_argv = [
                    cc_path,
                    *t.cflags,
                    *extra_cflags,
                    *(("-dynamiclib", "-install_name", final_out) if t.dylib else ()),
                    *t.ldflags,
                    *extra_ldflags,
                    "-o",
                    final_out,
                    *obj_paths,
                ]
                link_recipe_hash = sha256_json(link_argv)
                multi_targets.append((t, obj_infos, link_argv, link_recipe_hash, final_out, stamp_path))

        stage1_tasks.sort(key=lambda item: item[0])

        # Staged final outputs to publish atomically once every target succeeds:
        # list of (output_name, staged_out, final_out, stamp_path, stamp_data_or_None)
        staged_finals = []
        failed = False

        def snapshot_pre_hashes(paths: list[str]) -> dict[str, str]:
            out: dict[str, str] = {}
            for p in paths:
                h = hash_file_direct(p)
                if h is not None:
                    out[p] = h
            return out

        def mark_compile_start(dep_tmp: str) -> int:
            now_ns = time.time_ns()
            try:
                with open(dep_tmp, "wb"):
                    pass
                fs_ns = os.stat(dep_tmp).st_mtime_ns
                return min(now_ns, fs_ns)
            except OSError:
                return now_ns

        def exec_stage1(task):
            _, kind, payload = task
            if kind == "single":
                t, src, canonical_argv, recipe_hash, final_out, stamp_path, prev_dep_paths = payload
                staged_out = os.path.join(runtime_dir, f".{t.output}.tmp.{pid}")
                dep_tmp = os.path.join(dep_dir, f"{t.output}.tmp.{pid}.d")
                register_temp(staged_out)
                register_temp(dep_tmp)
                pre_hashes = snapshot_pre_hashes(prev_dep_paths)
                compile_start_ns = mark_compile_start(dep_tmp)
                cmd = [
                    cc_path,
                    "-MD",
                    "-MF",
                    dep_tmp,
                    *canonical_argv[1:-2],
                    staged_out,
                    canonical_argv[-1],
                ]
                rc, _ = run_compiler(cmd)
                if rc != 0:
                    return ("single", t.output, False, None)
                if not os.path.isfile(staged_out):
                    with print_lock:
                        print(f"build-native.sh: compiler exited 0 without producing {staged_out}", file=sys.stderr)
                    return ("single", t.output, False, None)
                if t.entitlements:
                    plist = os.path.join(dep_dir, f".{t.output}.plist.tmp.{pid}")
                    register_temp(plist)
                    with open(plist, "wb") as f:
                        plistlib.dump(dict.fromkeys(t.entitlements, True), f)
                    rc, _ = run_compiler(["codesign", "--sign", "-", "--identifier", t.output, "--entitlements", plist, staged_out])
                    os.unlink(plist)
                    unregister_temp(plist)
                    if rc != 0:
                        return ("single", t.output, False, None)
                try:
                    deps, raced = collect_dep_hashes(dep_tmp, src, compile_start_ns, pre_hashes)
                    out_sha = hash_file_direct(staged_out)
                    if out_sha is None:
                        raise RuntimeError(f"cannot read built output {staged_out}")
                except Exception as e:
                    with print_lock:
                        print(f"build-native.sh: {t.output}: {e}", file=sys.stderr)
                    return ("single", t.output, False, None)
                finally:
                    unregister_temp(dep_tmp)
                    try:
                        os.unlink(dep_tmp)
                    except OSError:
                        pass
                stamp_data = None if raced else {
                    "version": STAMP_VERSION,
                    "toolchain": toolchain_hash,
                    "recipe": recipe_hash,
                    "deps": deps,
                    "output_sha256": out_sha,
                }
                return ("single", t.output, True, (t.output, staged_out, final_out, stamp_path, stamp_data))
            else:
                target_out, info = payload
                obj_key, src, obj_path, obj_stamp, compile_argv, recipe_hash, _, _, _, prev_dep_paths = info
                obj_tmp = os.path.join(obj_dir, f".{obj_key}.o.tmp.{pid}")
                dep_tmp = os.path.join(dep_dir, f"{obj_key}.tmp.{pid}.d")
                register_temp(obj_tmp)
                register_temp(dep_tmp)
                pre_hashes = snapshot_pre_hashes(prev_dep_paths)
                compile_start_ns = mark_compile_start(dep_tmp)
                cmd = [
                    cc_path,
                    "-MD",
                    "-MF",
                    dep_tmp,
                    *compile_argv[1:-1],
                    obj_tmp,
                ]
                rc, _ = run_compiler(cmd)
                if rc != 0:
                    return ("obj", target_out, False, None)
                if not os.path.isfile(obj_tmp):
                    with print_lock:
                        print(f"build-native.sh: compiler exited 0 without producing {obj_tmp}", file=sys.stderr)
                    return ("obj", target_out, False, None)
                try:
                    deps, raced = collect_dep_hashes(dep_tmp, src, compile_start_ns, pre_hashes)
                    obj_sha = hash_file_direct(obj_tmp)
                    if obj_sha is None:
                        raise RuntimeError(f"cannot read built object {obj_tmp}")
                    os.replace(obj_tmp, obj_path)
                    unregister_temp(obj_tmp)
                    if raced:
                        try:
                            os.unlink(obj_stamp)
                        except OSError:
                            pass
                    else:
                        stamp_data = {
                            "version": STAMP_VERSION,
                            "toolchain": toolchain_hash,
                            "recipe": recipe_hash,
                            "deps": deps,
                            "output_sha256": obj_sha,
                        }
                        write_json_atomic(obj_stamp, stamp_data, pid)
                    info[6] = True
                    info[7] = obj_sha
                    info[8] = raced
                except Exception as e:
                    with print_lock:
                        print(f"build-native.sh: {obj_key}: {e}", file=sys.stderr)
                    return ("obj", target_out, False, None)
                finally:
                    unregister_temp(dep_tmp)
                    try:
                        os.unlink(dep_tmp)
                    except OSError:
                        pass
                return ("obj", target_out, True, obj_key)

        def exec_link(item):
            t, obj_hashes, link_argv, link_recipe_hash, final_out, stamp_path, target_raced = item
            staged_out = os.path.join(runtime_dir, f".{t.output}.tmp.{pid}")
            register_temp(staged_out)
            o_pos = len(link_argv) - len(obj_hashes) - 1
            cmd = [*link_argv[:o_pos], staged_out, *link_argv[o_pos + 1:]]
            rc, _ = run_compiler(cmd)
            if rc != 0:
                return (t.output, False, None)
            if not os.path.isfile(staged_out):
                with print_lock:
                    print(f"build-native.sh: linker exited 0 without producing {staged_out}", file=sys.stderr)
                return (t.output, False, None)
            out_sha = hash_file_direct(staged_out)
            if out_sha is None:
                return (t.output, False, None)
            stamp_data = None if target_raced else {
                "version": STAMP_VERSION,
                "toolchain": toolchain_hash,
                "recipe": link_recipe_hash,
                "objects": obj_hashes,
                "output_sha256": out_sha,
            }
            return (t.output, True, (t.output, staged_out, final_out, stamp_path, stamp_data))

        failed_multi_targets: set[str] = set()
        rebuilt_targets: set[str] = set()

        if stage1_tasks:
            with concurrent.futures.ThreadPoolExecutor(max_workers=min(jobs, len(stage1_tasks))) as ex:
                for kind, name, ok, res in ex.map(exec_stage1, stage1_tasks):
                    if not ok:
                        failed = True
                        if kind == "obj":
                            failed_multi_targets.add(name)
                    elif kind == "single":
                        staged_finals.append(res)
                        rebuilt_targets.add(name)

        # Stage 2: link multi-file targets whose objects are all present and valid.
        link_tasks = []
        for t, obj_infos, link_argv, link_recipe_hash, final_out, stamp_path in multi_targets:
            if t.output in failed_multi_targets:
                continue
            obj_hashes = {info[2]: info[7] for info in obj_infos}
            if any(h is None for h in obj_hashes.values()):
                failed = True
                continue
            target_raced = any(info[8] for info in obj_infos)
            up_to_date = False
            if not clean and not target_raced and os.path.isfile(final_out):
                st = read_stamp(stamp_path)
                if (
                    st is not None
                    and st.get("toolchain") == toolchain_hash
                    and st.get("recipe") == link_recipe_hash
                    and st.get("objects") == obj_hashes
                    and sha256_file(final_out) == st.get("output_sha256")
                ):
                    up_to_date = True
            if not up_to_date:
                link_tasks.append((t, obj_hashes, link_argv, link_recipe_hash, final_out, stamp_path, target_raced))

        if link_tasks:
            with concurrent.futures.ThreadPoolExecutor(max_workers=min(jobs, len(link_tasks))) as ex:
                for name, ok, res in ex.map(exec_link, link_tasks):
                    if not ok:
                        failed = True
                    else:
                        staged_finals.append(res)
                        rebuilt_targets.add(name)

        if failed:
            cleanup_temps()
            print("build-native.sh: a library did not compile (above)", file=sys.stderr)
            return 1

        # Stage 3: publish all newly built outputs atomically by rename, then record their stamps.
        for output_name, staged_out, final_out, stamp_path, stamp_data in staged_finals:
            os.replace(staged_out, final_out)
            unregister_temp(staged_out)
            if stamp_data is None:
                try:
                    os.unlink(stamp_path)
                except OSError:
                    pass
            else:
                write_json_atomic(stamp_path, stamp_data, pid)

        if verbose:
            for t in TARGETS:
                state = "rebuilt" if t.output in rebuilt_targets else "up-to-date"
                print(f"{state:10s} {t.output}")
        return 0
    finally:
        terminate_active_procs()
        cleanup_temps()
        try:
            fcntl.flock(lock_fd.fileno(), fcntl.LOCK_UN)
        finally:
            lock_fd.close()


if __name__ == "__main__":
    raise SystemExit(main())
PY
