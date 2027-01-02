#!/usr/bin/env python3
"""Imports nothing implements, called as ELF code calls them (native/bionic_common.c's missing_stub; by hand, no app).

Loads the built loader library (default work/runtime/libelfloader.dylib, .so on Linux) and checks what the stubs of
missing functions return, what they leave in the caller's variables, that each name has one slot, that names past the
last slot still get a stub that says so, that the host's function of a name is bound only as the census allows, and that a gl*
stub calls the real function, with its arguments as the host's C code takes them, where Java has a real GLES context
current (a pretend library here). Usage: scripts/native-stubs-check.py [LIBRARY]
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


def gl_checks(lib, call, check):
    """GL stubs with a real context current, as Gl.current says of a thread: BIND(glGetString, eglGetProcAddress, version)."""
    bind = lib.Java_dev_apksim_gl_Gl_00024Native_bind
    bind.argtypes, bind.restype = [C.c_void_p, C.c_void_p, C.c_void_p, C.c_void_p, C.c_int], None
    lock, unlock = (getattr(lib, f"Java_dev_apksim_gl_Gl_00024Native_{n}") for n in ("lock", "unlock"))
    i, b, p, f, u64 = C.c_int32, C.c_uint8, C.c_void_p, C.c_float, C.c_uint64
    seen = []

    def real(name, ret, *types):
        def function(*args):
            seen.append((name, *args))
            return {None: None, p: 0x1234, i: 77}[ret]
        return C.CFUNCTYPE(ret, *types)(function)

    functions = {
        "glGetStringi": real("glGetStringi", p, i, i), "glGetError": real("glGetError", i),
        "glClearColor": real("glClearColor", None, f, f, f, f), "glDepthMask": real("glDepthMask", None, b),
        "glSampleCoverage": real("glSampleCoverage", None, f, b), "glDrawTexsOES": real("glDrawTexsOES", None, *[C.c_int16] * 5),
        "glUniformMatrix4fv": real("glUniformMatrix4fv", None, i, i, b, p), "glFlush": real("glFlush", None), "glFinish": real("glFinish", None),
        "glTexSubImage3D": real("glTexSubImage3D", None, *[i] * 10, p), "glCopyImageSubData": real("glCopyImageSubData", None, *[i] * 15),
        "glClientWaitSync": real("glClientWaitSync", i, p, i, u64),
    }
    get_proc = C.CFUNCTYPE(p, C.c_char_p)(lambda name: C.cast(functions[name.decode()], p).value if name.decode() in functions else None)
    get_string = C.cast(functions["glGetError"], p)  # (only its being there matters)
    lib.common_lookup.restype = p
    dlsym = lambda name: C.CFUNCTYPE(p, p, C.c_char_p)(lib.common_lookup(b"dlsym"))(None, name)

    def with_floats(name, *args):
        address = lib.missing_stub(name.encode())
        C.CFUNCTYPE(None, *[f if isinstance(a, float) else C.c_int64 for a in args])(address)(*args)

    def last(name, *args, floats=False):
        seen.clear()
        (with_floats if floats else call)(name, *args)
        return seen[:]

    mac = sys.platform == "darwin"
    high = 0x5500 if mac else 0  # what Android code may leave above a byte in its register
    check("dlsym and eglGetProcAddress find no glGetStringi without a real GLES", (dlsym(b"glGetStringi"), call("eglGetProcAddress", C.c_char_p(b"glGetStringi"))), (None, 0))
    check("nor dlsym an eglGetProcAddress", dlsym(b"eglGetProcAddress"), None)
    call("eglGetError")
    bind(None, None, get_string, get_proc, 0)
    check("glGetStringi is the real one's", (call("glGetStringi", 0x1F03, 5), seen), (0x1234, [("glGetStringi", 0x1F03, 5)]))
    check("glGetError is the real one's", call("glGetError"), 77)
    check("one the library lacks fails as before", call("glGetAttribLocation", 1, 0), MINUS_ONE)
    check("floats", last("glClearColor", 0.25, 0.5, 1.0, 0.75, floats=True), [("glClearColor", 0.25, 0.5, 1.0, 0.75)])
    check("a byte is only that", last("glDepthMask", high + 1) + last("glDepthMask", high), [("glDepthMask", 1), ("glDepthMask", 0)])
    check("a byte among others", last("glUniformMatrix4fv", 3, 1, high, 0x99), [("glUniformMatrix4fv", 3, 1, 0, 0x99)])
    check("a byte after a float", last("glSampleCoverage", 0.5, high + 1, floats=True), [("glSampleCoverage", 0.5, 1)])
    check("shorts keep their sign", last("glDrawTexsOES", -2 & 0xFFFF, 3, -4 & 0xFFFF, 5, 6), [("glDrawTexsOES", -2, 3, -4, 5, 6)])
    check("eleven arguments", last("glTexSubImage3D", *range(1, 11), 0x123456789A), [("glTexSubImage3D", *range(1, 11), 0x123456789A)])
    check("fifteen arguments", last("glCopyImageSubData", *range(1, 16)), [("glCopyImageSubData", *range(1, 16))])
    # The two that wait do it without the Mac's lock, after a flush with it.
    check("glFinish", last("glFinish"), [("glFlush",), ("glFinish",)] if mac else [("glFinish",)])
    check("glClientWaitSync", last("glClientWaitSync", 0x99, 1, 10**10),
          [("glFlush",), ("glClientWaitSync", 0x99, 0, 10**10)] if mac else [("glClientWaitSync", 0x99, 1, 10**10)])
    found = dlsym(b"glGetStringi"), call("eglGetProcAddress", C.c_char_p(b"glGetStringi"))
    check("dlsym and eglGetProcAddress find its stub", found, (lib.missing_stub(b"glGetStringi"),) * 2)
    check("and none for a function it lacks", (dlsym(b"glNoSuchThing"), call("eglGetProcAddress", C.c_char_p(b"glNoSuchThing"))), (None, 0))
    check("which is an answer, not an EGL error", call("eglGetError"), 0x3000)
    check("dlsym finds eglGetProcAddress too", dlsym(b"eglGetProcAddress"), lib.missing_stub(b"eglGetProcAddress"))
    check("nor a native EGL function", call("eglGetProcAddress", C.c_char_p(b"eglCreateImageKHR")), 0)
    other = []
    thread = threading.Thread(target=lambda: other.append(call("glGetError")))
    thread.start(), thread.join()
    check("a thread without the context gets the failure", other, [0])
    if mac:
        # One call at a time, Java's and native ones: whether a native call gets through while this thread has the lock.
        def through(seconds):
            def native():
                bind(None, None, get_string, get_proc, 0)
                call("glGetError")
            lock(None, None)
            thread = threading.Thread(target=native)
            thread.start()
            thread.join(seconds)
            done = not thread.is_alive()
            unlock(None, None)
            thread.join()
            return done
        check("a native call does not wait for the lock for ever", through(60), True)
        check("but waits for it, also after that", through(0.3), False)
    bind(None, None, None, None, 0)
    check("released, glGetStringi is NULL again", call("glGetStringi", 0x1F03, 0), 0)
    gl_checks.keep = functions, get_proc


def epoll_copies(lib, check):
    """A Rust reactor can register via one descriptor and wait on another."""
    def fn(name, *args):
        return C.CFUNCTYPE(C.c_int, *args)(lib.bionic_lookup(name.encode()))

    num, ptr = C.c_int, C.c_void_p
    create = fn("epoll_create1", num)
    ctl = fn("epoll_ctl", num, num, num, ptr)
    wait = fn("epoll_wait", num, ptr, num, num)
    close = fn("close", num)
    fcntl = fn("fcntl", num, num, C.c_long)
    errno = C.CFUNCTYPE(C.POINTER(num))(lib.bionic_lookup(b"__errno"))()
    rd, wr = os.pipe()
    live = {rd, wr}

    def keep(fd):
        if fd < 0:
            raise RuntimeError(f"epoll fixture descriptor failed: errno {errno[0]}")
        live.add(fd)
        return fd

    try:
        ep = keep(create(0))
        copy = keep(fcntl(ep, 1030, 3))  # Android F_DUPFD_CLOEXEC
        other = keep(fn("dup", num)(copy))
        target = keep(create(0))
        event = (C.c_uint64 * 2)(1, 123)  # arm64 EPOLLIN, padding, data
        check("cloned epoll is close-on-exec", fcntl(copy, 1, 0) & 1, 1)
        check("register on cloned epoll", ctl(copy, 1, rd, event), 0)
        check("dup2 replaces another epoll", fn("dup2", num, num)(other, target), target)
        for op, label in ((1, "ADD"), (2, "DEL"), (3, "MOD")):
            result = ctl(ep, op, target, None if op == 2 else event)
            check(f"epoll {label} rejects a copy of itself", (result, errno[0]), (-1, 22))
        os.write(wr, b"x")
        for fd in (ep, copy, other, target):
            out = (C.c_uint64 * 2)()
            check("shared registrations survive close", (wait(fd, out, 1, 100), out[1]), (1, 123))
            check("close epoll descriptor", close(fd), 0)
            live.remove(fd)
    finally:
        for fd in live:
            close(fd)


def signal_altstack(lib, check):
    """SA_ONSTACK reaches an existing host handler for SIGPIPE/SIGXFSZ only, leaving SIGSEGV and other signals alone."""
    mac = sys.platform == "darwin"
    flags_off, host_onstack = (12, 0x0001) if mac else (136, 0x08000000)
    libc = C.CDLL(None)
    libc.sigaction.argtypes, libc.sigaction.restype = [C.c_int, C.c_void_p, C.c_void_p], C.c_int
    s_sigaction = C.CFUNCTYPE(C.c_int, C.c_int, C.c_void_p, C.c_void_p)(lib.common_lookup(b"sigaction"))
    s_sigaction64 = C.CFUNCTYPE(C.c_int, C.c_int, C.c_void_p, C.c_void_p)(lib.common_lookup(b"sigaction64"))
    s_signal = C.CFUNCTYPE(C.c_void_p, C.c_int, C.c_void_p)(lib.common_lookup(b"signal"))
    s_bsd_signal = C.CFUNCTYPE(C.c_void_p, C.c_int, C.c_void_p)(lib.common_lookup(b"bsd_signal"))
    guest_pipe, host_pipe = 13, signal.SIGPIPE
    guest_xfsz, host_xfsz = 25, signal.SIGXFSZ
    guest_segv, host_segv = 11, signal.SIGSEGV

    def host_buf(sig=host_pipe):
        buf = (C.c_ubyte * 160)()
        assert libc.sigaction(sig, None, buf) == 0
        return buf

    def host_flags(sig=host_pipe):
        return C.c_int32.from_buffer(host_buf(sig), flags_off).value

    def host_handler(sig=host_pipe):
        return C.c_void_p.from_buffer(host_buf(sig), 0).value

    def clear_host_onstack(sig=host_pipe):
        buf = host_buf(sig)
        C.c_int32.from_buffer(buf, flags_off).value &= ~host_onstack
        assert libc.sigaction(sig, buf, None) == 0
        assert (host_flags(sig) & host_onstack) == 0

    def guest_act(flags, handler):
        return (C.c_uint64 * 4)(flags, handler, 0, 0)

    saved = [(sig, host_buf(sig)) for sig in (host_pipe, host_xfsz, host_segv)]
    nop = lambda *_: None
    try:
        for sig in (host_pipe, host_xfsz, host_segv):
            signal.signal(sig, nop)
            clear_host_onstack(sig)
        want_handler = host_handler(host_pipe)
        want_segv_flags = host_flags(host_segv)
        check("sigaction without SA_ONSTACK leaves host SA_ONSTACK clear",
              (s_sigaction(guest_pipe, guest_act(0x00000004, 0x4000), None), bool(host_flags() & host_onstack)),
              (0, False))
        check("sigaction with SIG_ERR leaves host SA_ONSTACK clear",
              (s_sigaction(guest_pipe, guest_act(0x08000000, MINUS_ONE), None), bool(host_flags() & host_onstack)),
              (0, False))
        check("sigaction with SA_ONSTACK sets host SA_ONSTACK and keeps host handler",
              (s_sigaction(guest_pipe, guest_act(0x08000004, 0x4000), None),
               bool(host_flags() & host_onstack), host_handler()),
              (0, True, want_handler))
        clear_host_onstack()
        check("sigaction64 with SA_ONSTACK sets host SA_ONSTACK",
              (s_sigaction64(guest_pipe, guest_act(0x08000000, 0x4000), None), bool(host_flags() & host_onstack)),
              (0, True))
        clear_host_onstack()
        check("sigaction with SIG_IGN sets host SA_ONSTACK",
              (s_sigaction(guest_pipe, guest_act(0, 1), None), bool(host_flags() & host_onstack)),
              (0, True))
        clear_host_onstack()
        s_signal(guest_pipe, 0x4000)
        check("signal with a handler leaves host SA_ONSTACK clear", bool(host_flags() & host_onstack), False)
        s_signal(guest_pipe, 1)
        check("signal with SIG_IGN sets host SA_ONSTACK", bool(host_flags() & host_onstack), True)
        clear_host_onstack()
        s_bsd_signal(guest_pipe, 1)
        check("bsd_signal with SIG_IGN sets host SA_ONSTACK", bool(host_flags() & host_onstack), True)
        signal.signal(host_pipe, signal.SIG_DFL)
        s_sigaction(guest_pipe, guest_act(0x08000004, 0x4000), None)
        check("sigaction with SA_ONSTACK leaves a SIG_DFL host signal at SIG_DFL", host_handler(), None)
        check("sigaction(SIGXFSZ, SA_ONSTACK) sets host SA_ONSTACK",
              (s_sigaction(guest_xfsz, guest_act(0x08000004, 0x4000), None), bool(host_flags(host_xfsz) & host_onstack)),
              (0, True))
        check("sigaction(SIGSEGV, SA_ONSTACK) leaves host flags alone",
              (s_sigaction(guest_segv, guest_act(0x08000004, 0x4000), None), host_flags(host_segv)),
              (0, want_segv_flags))
        s_signal(guest_segv, 1)
        check("signal(SIGSEGV, SIG_IGN) leaves host flags alone", host_flags(host_segv), want_segv_flags)
    finally:
        for g in (guest_pipe, guest_xfsz, guest_segv):
            s_signal(g, None)
        for sig, buf in saved:
            assert libc.sigaction(sig, buf, None) == 0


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
    check("pointers of functions no header declares are NULL", [call(n, 0, 0) for n in ("__memrchr_chk", "__getcwd_chk", "gzopen64")], [0] * 3)
    check("a name nobody knows is -1", call("no_such_function"), MINUS_ONE)
    check("a double function is 0.0", call("no_such_double", ret=C.c_double), 0.0)
    check("a missing variable reads as NULL", C.c_void_p.from_address(lib.missing_stub(b"SL_IID_ENGINE")).value, None)
    # Legacy native code dereferences the _ctype_ data symbol before indexing the table.
    ctype = C.POINTER(C.c_uint8).from_address(lib.bionic_lookup(b"_ctype_"))
    check("_ctype_ points to the ASCII class table",
          [ctype[c + 1] for c in (-1, ord("\t"), ord(" "), ord("0"), ord("A"), ord("Z"), ord("a"), 127, 255)],
          [0, 0x28, 0x88, 0x04, 0x41, 0x01, 0x42, 0x20, 0])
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
    # What a library blocks is kept beside the host's mask, which is HotSpot's (bionic_signals.c).
    mask = lambda how, new, old: C.CFUNCTYPE(C.c_int, C.c_int, C.c_void_p, C.c_void_p)(lib.common_lookup(b"pthread_sigmask"))(how, new, old)
    host = signal.pthread_sigmask(signal.SIG_BLOCK, [])
    full, old, now = C.c_uint64(MINUS_ONE), C.c_uint64(), C.c_uint64()
    check("every signal blocked", (mask(2, C.addressof(full), C.addressof(old)), mask(0, None, C.addressof(now))), (0, 0))
    check("is a mask without KILL, STOP and bionic's", now.value, MINUS_ONE & ~(1 << 8 | 1 << 18 | 0x3FF << 31))
    check("and the host's is as it was", signal.pthread_sigmask(signal.SIG_BLOCK, []), host)
    mask(2, C.addressof(old), None)
    child = os.fork()
    if not child:
        tgkill(os.getpid(), threading.get_native_id() if sys.platform == "darwin" else os.getpid(), 6)
        os._exit(0)
    status = os.waitpid(child, 0)[1]
    check("tgkill with SIGABRT", os.WTERMSIG(status), 0 if sys.platform == "darwin" else signal.SIGABRT)
    signal_altstack(lib, check)

    if sys.platform == "darwin":
        epoll_copies(lib, check)
    gl_checks(lib, call, check)

    # App-scoped environment: defaults, mutations, environ table, and isolation from the host process.
    host_libc = C.CDLL(None)
    host_getenv = host_libc.getenv
    host_getenv.argtypes, host_getenv.restype = [C.c_char_p], C.c_char_p
    c_getenv = C.CFUNCTYPE(C.c_char_p, C.c_char_p)(lib.bionic_lookup(b"getenv"))
    c_setenv = C.CFUNCTYPE(C.c_int, C.c_char_p, C.c_char_p, C.c_int)(lib.bionic_lookup(b"setenv"))
    c_unsetenv = C.CFUNCTYPE(C.c_int, C.c_char_p)(lib.bionic_lookup(b"unsetenv"))
    c_putenv = C.CFUNCTYPE(C.c_int, C.c_char_p)(lib.bionic_lookup(b"putenv"))
    c_clearenv = C.CFUNCTYPE(C.c_int)(lib.bionic_lookup(b"clearenv"))
    env_addr = lib.bionic_lookup(b"environ")
    def env_entries():
        out, i, table = [], 0, C.POINTER(C.c_char_p).from_address(env_addr)
        while table and table[i]:
            out.append(table[i])
            i += 1
        return out
    check("app env has Android defaults",
          (c_getenv(b"ANDROID_ROOT"), c_getenv(b"ANDROID_DATA"), c_getenv(b"ANDROID_STORAGE")),
          (b"/system", b"/data", b"/storage"))
    check("app environ lists Android defaults",
          all(e in env_entries() for e in (b"ANDROID_ROOT=/system", b"ANDROID_DATA=/data", b"ANDROID_STORAGE=/storage")), True)
    check("app setenv updates app env", (c_setenv(b"APKSIM_STUB_ENV", b"one", 1), c_getenv(b"APKSIM_STUB_ENV")), (0, b"one"))
    check("app setenv overwrite=0 keeps value", (c_setenv(b"APKSIM_STUB_ENV", b"two", 0), c_getenv(b"APKSIM_STUB_ENV")), (0, b"one"))
    check("app setenv does not leak to host", host_getenv(b"APKSIM_STUB_ENV"), None)
    put_buf = C.create_string_buffer(b"APKSIM_STUB_PUT=alpha")
    check("app putenv updates app env", (c_putenv(put_buf), c_getenv(b"APKSIM_STUB_PUT")), (0, b"alpha"))
    check("app putenv does not leak to host", host_getenv(b"APKSIM_STUB_PUT"), None)
    check("app unsetenv removes key", (c_unsetenv(b"APKSIM_STUB_ENV"), c_getenv(b"APKSIM_STUB_ENV")), (0, None))
    # The host's time functions read the host's TZ, so that one variable goes there: Android's localtime_r reads it each time.
    host_tz, tm = host_getenv(b"TZ"), (C.c_int * 32)()
    c_localtime_r = C.CFUNCTYPE(C.c_void_p, C.POINTER(C.c_int64), C.c_void_p)(lib.bionic_lookup(b"localtime_r"))
    def hour():
        c_localtime_r(C.byref(C.c_int64(0)), tm)
        return tm[2]
    before = hour()
    check("app setenv(TZ) counts for localtime_r", (c_setenv(b"TZ", b"AAA-3", 1), hour(), c_setenv(b"TZ", b"BBB-5", 1), hour()), (0, 3, 0, 5))
    check("app unsetenv(TZ) does too", (c_unsetenv(b"TZ"), host_getenv(b"TZ")), (0, None))
    if host_tz is not None:
        c_setenv(b"TZ", host_tz, 1)
    check("the host's zone is back", (host_getenv(b"TZ"), hour()), (host_tz, before))
    # `environ` assigned by native code: an array of its own, then NULL.
    slot, own = C.c_void_p.from_address(env_addr), (C.c_char_p * 3)(b"OWN=1", b"PATH=/own", None)
    whole, saved = env_entries(), slot.value
    slot.value = C.addressof(own)
    check("an environ of the app's own is read", (c_getenv(b"OWN"), c_getenv(b"PATH"), c_getenv(b"ANDROID_ROOT")), (b"1", b"/own", None))
    check("and changed, not past its end", (c_setenv(b"NEW", b"2", 1), c_unsetenv(b"OWN"), env_entries(), list(own)),
          (0, 0, [b"PATH=/own", b"NEW=2"], [b"OWN=1", b"PATH=/own", None]))
    twice = (C.c_char_p * 4)(b"A=1", b"A=2", b"B=3", None)
    slot.value = C.addressof(twice)
    check("unsetenv takes every one of a name", (c_unsetenv(b"A"), c_getenv(b"A"), env_entries()), (0, None, [b"B=3"]))
    slot.value = None
    check("environ = NULL clears", (c_getenv(b"PATH"), c_unsetenv(b"PATH"), c_setenv(b"PATH", b"/x", 1), env_entries()), (None, 0, 0, [b"PATH=/x"]))
    slot.value = C.addressof(own)
    c_clearenv()
    slot.value = saved
    check("an environ put back is as it was", env_entries(), whole)
    named = C.create_string_buffer(b"AB=1")
    c_putenv(named)
    named.value = b"C=2"
    check("a putenv string is the caller's to change", (c_setenv(b"C", b"3", 1), c_getenv(b"C"), sum(e.startswith(b"C=") for e in env_entries())), (0, b"3", 1))
    c_unsetenv(b"C")
    kept_ptr = C.CFUNCTYPE(C.c_void_p, C.c_char_p)(lib.bionic_lookup(b"getenv"))
    c_setenv(b"KEPT", b"first", 1)
    first = kept_ptr(b"KEPT")
    for i in range(1000):
        c_setenv(b"KEPT", b"%05d" % i, 1)
    check("what getenv returned stays readable", (C.string_at(first), c_unsetenv(b"KEPT")), (b"first", 0))
    host_path = host_getenv(b"PATH")
    if host_path is not None:
        check("app unsetenv(PATH) leaves host PATH intact",
              (c_unsetenv(b"PATH"), c_getenv(b"PATH"), host_getenv(b"PATH")), (0, None, host_path))
    check("app clearenv clears app env only",
          (c_clearenv(), c_getenv(b"ANDROID_ROOT"), env_entries(), host_getenv(b"PATH")),
          (0, None, [], host_path))

    # A slot per name, not per library that imports it, and stubs for every name past them.
    check("a name has one stub", lib.missing_stub(b"inotify_init1"), lib.missing_stub(b"inotify_init1"))
    many = [lib.missing_stub(b"filler_%d" % i) for i in range(1100)]
    check("every name has a stub", all(many), True)
    check("a function past the last slot is -1", call("filler_1099"), MINUS_ONE)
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
    for line in ("unsupported function: glGetStringi\n", "unsupported function: one of those past the first 1024"):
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
