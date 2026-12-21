#!/usr/bin/env python3
"""Imports nothing implements, called as ELF code calls them (native/bionic_common.c's missing_stub; by hand, no app).

Loads the built loader library (default work/runtime/libelfloader.dylib, .so on Linux) and checks what the stubs of
missing functions return, what they leave in the caller's variables, that each name has one slot, that names past the
last slot still get a stub that says so, and that the host's function of a name is bound only as the census allows. Usage: scripts/native-stubs-check.py [LIBRARY]
"""
import ctypes as C
import importlib.util, os, platform, signal, subprocess, sys, tempfile, threading
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MINUS_ONE = 2**64 - 1


def host_same():
    """The names scripts/native-census.tsv says to take from this host."""
    spec = importlib.util.spec_from_file_location("so_imports", ROOT / "scripts/so-imports.py")
    so = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(so)
    arch = "x86_64" if platform.machine() == "x86_64" else "arm64"
    return sorted(so.answered(sys.platform == "darwin", arch) - so.shim_symbols(sys.platform == "darwin", arch))


def mac_descriptors(lib, check):
    # Exercise the guest ABI through the loader, including close (which releases shim state).
    def fn(name, *args):
        return C.CFUNCTYPE(C.c_int, *args)(lib.bionic_lookup(name.encode()))

    num, ptr = C.c_int, C.c_void_p
    create = fn("epoll_create1", num)
    ctl = fn("epoll_ctl", num, num, num, ptr)
    wait = fn("epoll_wait", num, ptr, num, num)
    close = fn("close", num)
    fcntl = fn("fcntl", num, num, C.c_long)
    rd, wr = os.pipe()
    ep = create(0)
    copy = fcntl(ep, 1030, 3)  # Android F_DUPFD_CLOEXEC
    other = fn("dup", num)(copy)
    target = create(0)
    try:
        event = (C.c_uint64 * 2)(1, 123)  # arm64 epoll_event: EPOLLIN, padding, data
        check("cloned epoll is close-on-exec", fcntl(copy, 1, 0) & 1, 1)
        check("register on cloned epoll", ctl(copy, 1, rd, event), 0)
        check("dup2 replaces another epoll", fn("dup2", num, num)(other, target), target)
        os.write(wr, b"x")
        for fd in (ep, copy, other, target):
            out = (C.c_uint64 * 2)()
            check("shared epoll registrations survive closing aliases", (wait(fd, out, 1, 0), out[1]), (1, 123))
            close(fd)
    finally:
        close(rd)
        close(wr)


def checks(path):
    lib = C.CDLL(path)
    lib.missing_stub.restype = lib.bionic_lookup.restype = C.c_void_p
    failed = 0

    def call(name, *args, ret=C.c_uint64):
        address = lib.missing_stub(name.encode())
        return C.CFUNCTYPE(ret, *[C.c_void_p if not isinstance(a, int) else C.c_int64 for a in args])(address)(
            *[C.cast(a, C.c_void_p) if not isinstance(a, int) else a for a in args])

    def check(what, got, want):
        nonlocal failed
        if got != want:
            failed += 1
            print(f"FAILED: {what}: {got!r}, want {want!r}")
        else:
            print(f"ok: {what}")

    # The failure each kind of function has.
    check("glGetStringi is NULL", call("glGetStringi", 0x1F03, 0), 0)
    check("glGetError is GL_NO_ERROR", call("glGetError"), 0)
    check("glGetUniformLocation is -1", call("glGetUniformLocation", 1, 0), MINUS_ONE)
    check("an undeclared gl function is 0", call("glSomethingNewEXT"), 0)
    check("AMediaFormat_new is NULL", call("AMediaFormat_new"), 0)
    check("slCreateEngine is not SL_RESULT_SUCCESS", call("slCreateEngine") != 0, True)
    check("inotify_init1 is -1", call("inotify_init1", 0), MINUS_ONE)
    check("pthread_mutexattr_setprotocol is ENOSYS", call("pthread_mutexattr_setprotocol", 0, 0), 38)
    check("sbrk and shmat are (void *)-1", (call("sbrk", 0), call("shmat", 0, 0, 0)), (MINUS_ONE, MINUS_ONE))
    check("a name nobody knows is -1", call("no_such_function"), MINUS_ONE)
    check("a double function is 0.0", call("no_such_double", ret=C.c_double), 0.0)
    check("a missing variable reads as NULL", C.c_void_p.from_address(lib.missing_stub(b"SL_IID_ENGINE")).value, None)
    # EGL: false, and an error that a loop until EGL_SUCCESS gets past.
    major, minor, count = C.c_int32(-7), C.c_int32(-7), C.c_int32(-7)
    check("eglInitialize is EGL_FALSE", call("eglInitialize", 0, C.byref(major), C.byref(minor)), 0)
    check("eglInitialize clears the version", (major.value, minor.value), (0, 0))
    check("eglChooseConfig is EGL_FALSE", call("eglChooseConfig", 0, 0, 0, 1, C.byref(count)), 0)
    check("eglChooseConfig clears num_config", count.value, 0)
    check("eglGetError is EGL_NOT_INITIALIZED", call("eglGetError"), 0x3001)
    check("eglGetError is then EGL_SUCCESS", call("eglGetError"), 0x3000)
    # What GL would have written, and nothing past it.
    ints = (C.c_int32 * 4)(*[-7] * 4)
    call("glGetIntegerv", 0x821D, ints)
    check("glGetIntegerv clears one value", list(ints), [0, -7, -7, -7])
    ints = (C.c_int32 * 4)(*[-7] * 4)
    call("glGenTextures", 3, ints)
    check("glGenTextures clears its three names", list(ints), [0, 0, 0, -7])
    call("glGenTextures", -1, ints)
    check("glGenTextures(-1) writes nothing", list(ints), [0, 0, 0, -7])
    text, length = C.create_string_buffer(b"garbage"), C.c_int32(-7)
    call("glGetShaderInfoLog", 1, 8, C.byref(length), text)
    check("glGetShaderInfoLog is empty", (length.value, text.value), (0, b""))
    call("glGetIntegerv", 0x821D, 0)  # NULL is not written through
    # The seventh argument, which x86_64 passes on the stack.
    size, kind, text = C.c_int32(-7), C.c_int32(-7), C.create_string_buffer(b"garbage")
    call("glGetActiveUniform", 1, 0, 8, C.byref(length), C.byref(size), C.byref(kind), text)
    check("glGetActiveUniform has no name", (length.value, size.value, kind.value, text.value), (0, 0, 0, b""))
    # An error number leaves errno alone.
    lib.common_lookup.restype = C.c_void_p
    call("inotify_init1", 0)
    errno = C.CFUNCTYPE(C.POINTER(C.c_int))(lib.bionic_lookup(b"__errno"))()
    check("a failed call's errno is ENOSYS", errno[0], 38)
    errno[0] = 0
    call("pthread_mutexattr_setprotocol", 0, 0)
    check("an error number sets no errno", errno[0], 0)

    # A name the shim has nothing for: the host's only where scripts/native-census.tsv says it is as Android's.
    refused = [b"setitimer", b"ANativeWindow_fromSurface", b"mach_absolute_time" if sys.platform == "darwin" else b"gnu_get_libc_version"]
    check("the host's sqrt is bound", lib.bionic_lookup(b"sqrt") is not None, True)
    check("setitimer and what Android has not are refused", [lib.bionic_lookup(n) for n in refused], [None] * 3)
    if sys.platform == "darwin":
        from unittest.mock import patch
        mac_descriptors(lib, check)
        windows = [b"ANativeWindow_" + name for name in
                   (b"fromSurface", b"acquire", b"release", b"getWidth", b"getHeight", b"getFormat", b"lock", b"unlockAndPost")]
        lib.android_font_path.restype = C.c_char_p
        lib.android_font_path.argtypes = [C.c_char_p, C.c_char_p, C.c_size_t]
        buf = C.create_string_buffer(256)
        config = b"/system/etc/fonts.xml"
        with patch.dict(os.environ, ANDROID_ROOT="/test", APKSIM_FLUTTER_SOFTWARE="0"):
            check("software windows are opt-in", [n for n in windows if lib.bionic_lookup(n)], [])
            check("default font path", lib.android_font_path(config, buf, len(buf)), config)
            os.environ["APKSIM_FLUTTER_SOFTWARE"] = "1"
            link = C.CFUNCTYPE(C.c_ssize_t, C.c_char_p, C.c_void_p, C.c_size_t)(lib.bionic_lookup(b"readlink"))
            path = b"/proc/self/exe"
            target = b"/system/bin/app_process64"
            check("Dart executable path length", link(path, buf, len(buf)), len(target))
            check("Dart executable path", buf.value, target)
            buf.value = b"unchanged"
            check("short readlink preserves trailing bytes", (link(path, buf, 2), buf.value), (2, b"/schanged"))
            check("all software window symbols bind", [n for n in windows if not lib.bionic_lookup(n)], [])
            check("software font config", lib.android_font_path(config, buf, len(buf)), b"/test/fonts/fonts.xml")
            check("truncated paths are never mapped", lib.android_font_path(config, buf, 4), config)
            for invalid in (b"/system/fonts/../data", b"/system/fonts/sub/file", b"/system/fonts/.hidden"):
                check("only single font filenames are mapped", lib.android_font_path(invalid, buf, len(buf)), invalid)
    same = host_same()
    lost = [n for n in same if lib.bionic_lookup(n.encode()) is None]
    check(f"the census's {len(same)} host-same names are there", lost, [])
    fallthrough = C.c_int.in_dll(lib, "native_fallthrough")
    fallthrough.value = 1
    check("-Dapksim.nativeFallthrough binds them", lib.bionic_lookup(refused[0]) and lib.bionic_lookup(refused[2]) and True, True)
    # Not the desktop's OpenGL, whose glGetString crashes without a CGL context (issue 811).
    C.CDLL("/System/Library/Frameworks/OpenGL.framework/OpenGL") if sys.platform == "darwin" else None
    check("but no desktop OpenGL", [lib.bionic_lookup(n) for n in (b"glGetError", b"glGenTextures")], [None] * 2)
    fallthrough.value = 0

    # tgkill: a bad signal, none, one the app handles (dropped), and abort's, which ends the process on Linux.
    tgkill = C.CFUNCTYPE(C.c_int, C.c_int, C.c_int, C.c_int)(lib.common_lookup(b"tgkill"))
    me = os.getpid(), threading.get_native_id()
    check("tgkill with signal 99 is -1", tgkill(*me, 99), -1)
    check("tgkill with signal 0 is 0", tgkill(*me, 0), 0)
    C.CFUNCTYPE(C.c_void_p, C.c_int, C.c_void_p)(lib.common_lookup(b"signal"))(10, 4096)
    check("tgkill of a handled SIGUSR1 is dropped", tgkill(*me, 10), 0)
    child = os.fork()
    if not child:
        tgkill(os.getpid(), threading.get_native_id() if sys.platform == "darwin" else os.getpid(), 6)
        os._exit(0)
    status = os.waitpid(child, 0)[1]
    check("tgkill with SIGABRT", os.WTERMSIG(status), 0 if sys.platform == "darwin" else signal.SIGABRT)

    # A slot per name, not per library that imports it, and stubs for every name past them.
    check("a name has one stub", lib.missing_stub(b"inotify_init1"), lib.missing_stub(b"inotify_init1"))
    many = [lib.missing_stub(b"filler_%d" % i) for i in range(600)]
    check("every name has a stub", all(many), True)
    check("a function past the last slot is -1", call("filler_599"), MINUS_ONE)
    check("one that returns a pointer is still NULL", call("ANativeWindow_fromSurface", 0, 0), 0)
    check("an error number is still one", call("pthread_mutexattr_getprotocol", 0, 0), 38)
    return failed


def main():
    if len(sys.argv) > 2:  # the process that loads the library: a wrong stub can crash it
        sys.exit(1 if checks(sys.argv[2]) else 0)
    name = "libelfloader.dylib" if sys.platform == "darwin" else "libelfloader.so"
    path = sys.argv[1] if len(sys.argv) > 1 else str(ROOT / "work/runtime" / name)
    with tempfile.TemporaryFile("w+") as log:
        status = subprocess.run([sys.executable, "-u", __file__, "--in-process", path], stderr=log).returncode
        log.seek(0)
        said = log.read()
    for line in ("unsupported function: glGetStringi\n", "unsupported function: one of those past the first 512"):
        if line not in said:
            print(f"FAILED: no line with {line.strip()!r}")
            status = status or 1
    if status < 0:
        print(f"FAILED: the process died with signal {-status}")
    if status:
        print(said[-1500:], file=sys.stderr)
    sys.exit(1 if status else 0)


if __name__ == "__main__":
    main()
