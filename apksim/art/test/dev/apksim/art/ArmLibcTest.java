package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/** The Bionic imports exercised by Flutter must work without a native C library on the host. */
final class ArmLibcTest {
  private final ArmRuntime rt;
  private final ArmRuntime.State state;
  private final ArmCpu cpu;
  private final ArmMemory mem;

  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.libc");
    try (var threads = vm.threads) {
      NativeWay.enable(vm, apk);
      new ArmLibcTest(vm.natives.armRuntime()).run();
      threads.checkFailure();
    }
  }

  private ArmLibcTest(ArmRuntime runtime) {
    rt = runtime;
    mem = rt.mem;
    state = rt.new State();
    rt.attach(state);
    cpu = new ArmCpu(mem);
    cpu.tls = state.tls;
  }

  private long call(String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, state);
  }

  private static void check(long expected, long value) {
    if (expected != value) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private long text(String value) {
    byte[] bytes = (value + "\0").getBytes(StandardCharsets.UTF_8);
    long ptr = mem.allocate(bytes.length);
    mem.put(ptr, bytes);
    return ptr;
  }

  private void assets() {
    rt.vm.resources.configure(Path.of("testapks/credentials-fixture/credentials-fixture-plain.apk"), "en-US");
    Object context = rt.vm.allocate("Landroid/content/Context;");
    Object manager = rt.vm.call(context, "getAssets", "()Landroid/content/res/AssetManager;");
    long peer = call("AAssetManager_fromJava", state.env, state.refs.local(manager));
    check(0, call("AAssetManager_open", peer, text("../AndroidManifest.xml"), 0));
    long path = text("dexopt/baseline.prof");
    int before = mem.used();
    long asset = call("AAssetManager_open", peer, path, 3);
    if (call("AAsset_getLength", asset) < 4) throw new AssertionError("empty asset");
    check(0x006f7270, mem.read(call("AAsset_getBuffer", asset), 4)); // pro\0
    call("AAsset_close", asset);
    check(before, mem.used());
  }

  /** Native code reads the properties that android.os.SystemProperties has (issue 1672: Dart needs a ro.build.display.id). */
  private void properties() {
    String text = "Ljava/lang/String;";
    long value = mem.allocate(92);
    for (String[] p : new String[][] {{"ro.build.display.id", "DISPLAY"}, {"ro.build.id", "ID"}, {"ro.build.fingerprint", "FINGERPRINT"},
        {"ro.product.brand", "BRAND"}, {"ro.product.manufacturer", "MANUFACTURER"}, {"ro.product.model", "MODEL"},
        {"ro.product.device", "DEVICE"}, {"ro.hardware", "HARDWARE"}}) {
      String want = (String) rt.vm.callField("Landroid/os/Build;", p[1], text);
      check(want.length(), call("__system_property_get", text(p[0]), value));
      if (want.isEmpty() || !want.equals(mem.string(value, 92))) throw new AssertionError(p[0] + ": " + mem.string(value, 92) + ", not " + want);
      if (call("__system_property_find", text(p[0])) == 0) throw new AssertionError(p[0] + " is not found");
    }
    check(0, call("__system_property_get", text("apksim.no.such.property"), value));
    check(0, call("__system_property_find", text("apksim.no.such.property")));
    rt.vm.framework.context.buildProperties = java.util.Map.of("ro.build.display.id", "TEST.123");
    check(8, call("__system_property_get", text("ro.build.display.id"), value));
    if (!"TEST.123".equals(mem.string(value, 92))) throw new AssertionError(mem.string(value, 92));
    rt.vm.framework.context.buildProperties = java.util.Map.of();
    ArtProps props = ArtProps.of(rt.vm);
    String key = "debug.property";
    props.set(rt.vm, key, "café", java.util.Map.of());
    long info = call("__system_property_find", text(key));
    if (info == 0) throw new AssertionError(key);
    check(5, call("__system_property_get", text(key), value));
    check(5, call("__system_property_read", info, 0, value));
    if (!"café".equals(mem.string(value, 92))) throw new AssertionError(mem.string(value, 92));
    props.set(rt.vm, key, "", java.util.Map.of());
    check(info, call("__system_property_find", text(key)));
    check(0, call("__system_property_read", info, 0, value));
    check(0, mem.read(value, 1));
    check(0, call("__android_log_is_loggable", 4, text("Native"), 5));
    props.set(rt.vm, "log.tag.Native", "D", java.util.Map.of());
    check(1, call("__android_log_is_loggable", 3, text("Native"), 5));
  }

  private void window(long out) {
    GuestSurface.Holder surface = new GuestSurface.Holder(rt.vm);
    View v = new View(rt.vm.allocate(GuestSurface.VIEW), GuestSurface.VIEW, null);
    v.attached = true;
    v.width = 2;
    v.height = 1;
    surface.size(v);
    int before = mem.used();
    long window = call("ANativeWindow_fromSurface", state.env, state.refs.local(surface.surface));
    check(1, call("ANativeWindow_getFormat", window));
    mem.write(out + 48, 8, 0x1234);
    check(0, call("ANativeWindow_lock", window, out, 0));
    check(0x1234, mem.read(out + 48, 8)); // the caller's own variables follow the 48-byte ANativeWindow_Buffer
    check(2, mem.read(out + 8, 4));
    long bits = mem.read(out + 16, 8);
    mem.write(bits, 4, 0xff0000ffL);
    mem.write(bits + 4, 4, 0xffff0000L);
    check(0, call("ANativeWindow_unlockAndPost", window));
    var image = new java.awt.image.BufferedImage(2, 1, java.awt.image.BufferedImage.TYPE_INT_ARGB);
    var g = image.createGraphics();
    try { surface.draw(g, v.width, v.height); }
    finally { g.dispose(); }
    check(0xffff0000, image.getRGB(0, 0));
    check(0xff0000ff, image.getRGB(1, 0));
    // A producer with fixed geometry fills the view. RGBX ignores the otherwise transparent high byte.
    String geometry = "ANativeWindow_setBuffersGeometry";
    check(0, call(geometry, window, 1, 1, 2));
    check(-22, call(geometry, window, 0, 1, 1));
    check(-22, call(geometry, window, 1, 0, 1));
    check(-12, call(geometry, window, Integer.MAX_VALUE, Integer.MAX_VALUE, 1));
    check(1, call("ANativeWindow_getWidth", window));
    check(1, call("ANativeWindow_getHeight", window));
    check(2, call("ANativeWindow_getFormat", window));
    check(0, call("ANativeWindow_lock", window, out, 0));
    check(-16, call(geometry, window, 0, 0, 0));
    check(1, mem.read(out, 4));
    check(1, mem.read(out + 4, 4));
    check(1, mem.read(out + 8, 4));
    check(2, mem.read(out + 12, 4));
    mem.write(mem.read(out + 16, 8), 4, 0x0000ff00);
    check(0, call("ANativeWindow_unlockAndPost", window));
    g = image.createGraphics();
    try { surface.draw(g, v.width, v.height); }
    finally { g.dispose(); }
    check(0xff00ff00, image.getRGB(0, 0));
    check(0xff00ff00, image.getRGB(1, 0));
    check(0, call(geometry, window, 0, 0, 0));
    check(2, call("ANativeWindow_getWidth", window));
    check(1, call("ANativeWindow_getFormat", window));
    // After detach and return, the old ANativeWindow stays disconnected and cannot draw into the new surface.
    surface.detach();
    check(-19, call("ANativeWindow_lock", window, out, 0));
    surface.size(v);
    check(-19, call("ANativeWindow_lock", window, out, 0));
    long next = call("ANativeWindow_fromSurface", state.env, state.refs.local(surface.surface));
    if (next == 0 || next == window) throw new AssertionError("expected fresh ANativeWindow handle");
    check(0, call("ANativeWindow_lock", next, out, 0));
    mem.write(mem.read(out + 16, 8), 4, 0xffff0000L);
    mem.write(mem.read(out + 16, 8) + 4, 4, 0xffff0000L);
    check(0, call("ANativeWindow_unlockAndPost", next));
    g = image.createGraphics();
    try { surface.draw(g, v.width, v.height); }
    finally { g.dispose(); }
    check(0xff0000ff, image.getRGB(0, 0));
    call("ANativeWindow_release", next);
    call("ANativeWindow_release", window);
    check(before, mem.used());
  }

  private void aligned() {
    long out = mem.allocate(8);
    int before = mem.used();
    check(22, call("posix_memalign", out, 24, 16));
    check(0, mem.read(out, 8));
    for (int i = 0; i < 50; i++) {
      check(0, call("posix_memalign", out, 4096, 77));
      long p = mem.read(out, 8);
      check(0, p & 4095);
      mem.write(p + 76, 1, 42);
      call("free", p);
    }
    check(before, mem.used());
    mem.free(out);
  }

  private void limitsAndClocks(long out) {
    long errno = call("__errno"), pid = call("getpid"), tid = call("gettid");
    mem.write(out + 16, 8, 123);
    check(0, call("prlimit", pid, 7, 0, out));
    check(call("sysconf", 0x0b), mem.read(out, 8));
    check(FdNumbers.LIMIT, mem.read(out + 8, 8));
    check(123, mem.read(out + 16, 8));
    check(0, call("syscall", 261, 0, 7, out, out));
    mem.write(out, 8, -1);
    check(-1, call("prlimit64", 0, 7, out, out));
    check(22, mem.read(errno, 4));
    check(-1, mem.read(out, 8)); // invalid input and aliased output
    check(-1, call("getrlimit64", 16, out));
    check(22, mem.read(errno, 4));
    check(-1, call("getrlimit", 7, 0));
    check(14, mem.read(errno, 4));
    check(0, call("getrlimit", 3, out));
    check(8L << 20, mem.read(out, 8));
    check(-1, mem.read(out + 8, 8));

    check(0, call("sched_getparam", tid, out));
    check(0, mem.read(out, 4));
    check(0, call("syscall", 119, tid, 0, out));
    mem.write(out, 4, 1);
    check(-1, call("sched_setparam", tid, out));
    check(22, mem.read(errno, 4));
    check(-1, call("syscall", 120, 0x7fffffff));
    check(3, mem.read(errno, 4));

    check(0, call("pipe", out));
    long read = mem.read(out, 4), write = mem.read(out + 4, 4), copy = call("dup", read);
    mem.write(out, 4, 0); // F_OWNER_TID
    mem.write(out + 4, 4, tid);
    check(0, call("fcntl", read, 15, out));
    check(0, call("fcntl", copy, 10, 23)); // F_SETSIG
    check(-1, call("fcntl", copy, 10, 65));
    check(22, mem.read(errno, 4));
    check(23, call("fcntl", read, 11)); // F_GETSIG is shared
    check(0, call("fcntl", read, 4, 0x2800));
    check(0x2800, call("fcntl", copy, 3));
    check(0, call("fcntl", copy, 4, 0));
    check(0, call("fcntl", read, 3));
    mem.write(out + 4, 4, 0x7fffffff);
    check(-1, call("fcntl", copy, 15, out));
    check(3, mem.read(errno, 4));
    check(0, call("syscall", 25, copy, 16, out));
    check(tid, mem.read(out + 4, 4));
    for (long fd : new long[]{read, write, copy}) check(0, call("close", fd));

    check(0, call("pthread_getcpuclockid", call("pthread_self"), out));
    int clock = (int) mem.read(out, 4);
    check((~(int) tid << 3) | 6, clock);
    check(0, call("clock_gettime", clock, out));
    check(0, call("syscall", 114, clock, 0));
    check(22, call("clock_nanosleep", clock, 0, out, 0));
    check(-1, call("syscall", 115, clock, 0, out, 0));
    check(22, mem.read(errno, 4));
    check(3, call("pthread_getcpuclockid", -1, out));

    // A disarmed timer, then an absolute deadline already past. The kernel writes a 32-bit ID.
    mem.fill(out, 128, 0);
    mem.write(out + 12, 4, 1); // SIGEV_NONE
    mem.write(out + 68, 4, 123);
    check(0, call("syscall", 107, clock, out, out + 64));
    long timer = mem.read(out + 64, 4);
    check(123, mem.read(out + 68, 4));
    mem.write(out + 8, 8, 1_000_000_000);
    check(-1, call("syscall", 110, timer, 1, out, 0));
    check(22, mem.read(errno, 4));
    mem.write(out + 8, 8, 0);
    mem.write(out + 24, 8, 1);
    check(0, call("syscall", 110, timer, 1, out, 0));
    check(0, call("syscall", 108, timer, out));
    check(0, mem.read(out + 16, 8));
    check(0, mem.read(out + 24, 8));
    check(0, call("syscall", 111, timer));
    check(-1, call("syscall", 108, timer, out));
    check(22, mem.read(errno, 4));
  }

  private void process(long out) {
    check(0, call("syscall", 147, -1, 10000, -1));
    check(-1, call("syscall", 149, -1, 0, -1));
    check(1, mem.read(call("__errno"), 4));
    check(10000, call("syscall", 151, 0));
    check(10000, call("setfsgid", -1));
    check(0, call("syscall", 150, out, out + 4, out + 8));
    for (int i = 0; i < 3; i++) check(10000, mem.read(out + i * 4, 4));
    check(-1, call("syscall", 148, 0, out, out));
    check(14, mem.read(call("__errno"), 4));
    int cpus = (int) call("sysconf", 0x61);
    int bytes = 8 * ((cpus + 63) / 64);
    long mask = mem.allocate(bytes + 8);
    mem.write(mask + bytes, 8, -1);
    check(-1, call("sched_getaffinity", 0, bytes - 1, mask));
    check(22, mem.read(call("__errno"), 4));
    check(bytes, call("syscall", 123, 0, bytes + 8, mask));
    check(-1, mem.read(mask + bytes, 8));
    check(0, call("sched_getaffinity", call("gettid"), bytes + 8, mask));
    for (int i = 0; i < 8 * (bytes + 8); i++)
      check(i < cpus ? 1 : 0, mem.read(mask + i / 8, 1) >>> (i % 8) & 1);
    mem.free(mask);
    try {
      call("__stack_chk_fail");
      throw new AssertionError("ignored corrupt stack");
    } catch (IllegalArgumentException | ArmRuntime.Crash expected) {
      if (!expected.getMessage().contains("stack protector")) throw expected;
    }
    mem.write(out + 8, 8, 1234);
    check(0, call("sigaction", 10, out, out + 32));
    check(0, mem.read(out + 40, 8));
    check(0, call("sigaction", 10, 0, out + 32));
    check(1234, mem.read(out + 40, 8));
    check(-1, call("sigaction", 9, out, 0));
    mem.write(out, 8, 0);
    mem.write(out + 8, 8, 0);
    check(0, call("nanosleep", out, 0));
    check(call("time", out + 16), mem.read(out + 16, 8));
    check(70, mem.read(call("gmtime", out) + 20, 4));
    check(2, call("strspn", text("aabcd"), text("a")));
    check(3, call("strcspn", text("aabcd"), text("cd")));
    check(34, call("strerror_r", 9, out, 4));
    check(0, mem.read(out + 3, 1));
    mem.write(out, 8, 0);
    check(-1, call("syscall", 98, out, 128, 1, 0, 0, 0));
    check(11, mem.read(call("__errno"), 4));
    check(-1, call("syscall", 98, out, 137, 0, out, 0, -1));
    check(110, mem.read(call("__errno"), 4));
    check(0, call("syscall", 98, out, 129, 1, 0, 0, 0));
  }

  private void masksAndLocks(long out) throws Exception {
    long initial = 1L << 2 | 1L << 9 | 1L << 12; // ART blocks SIGQUIT, SIGUSR1 and SIGPIPE.
    mem.write(out, 8, (1L << 8) | (1L << 18) | 3);
    check(0, call("sigprocmask", 2, out, out + 8));
    check(initial, mem.read(out + 8, 8));
    check(0, call("pthread_sigmask", -1, 0, out + 8)); // query ignores how
    check(3, mem.read(out + 8, 8)); // SIGKILL and SIGSTOP excluded
    mem.write(out, 8, 1);
    check(0, call("sigprocmask64", 1, out, out + 8));
    check(3, mem.read(out + 8, 8));
    check(0, call("pthread_sigmask64", 0, out, out + 8));
    check(2, mem.read(out + 8, 8));
    check(-1, call("sigprocmask", 3, out, 0));
    check(22, mem.read(call("__errno"), 4));
    mem.write(call("__errno"), 4, 0);
    check(22, call("pthread_sigmask", 3, out, 0));
    check(0, mem.read(call("__errno"), 4));

    long lock = mem.allocate(56);
    check(0, call("pthread_rwlock_rdlock", lock)); // static zero initializer
    check(0, call("pthread_rwlock_rdlock", lock));
    check(16, call("pthread_rwlock_destroy", lock));
    check(16, call("pthread_rwlock_trywrlock", lock));
    check(35, call("pthread_rwlock_wrlock", lock));
    check(0, call("pthread_rwlock_unlock", lock));
    // A second thread can share the read lock but cannot release this thread's hold.
    var task = new java.util.concurrent.FutureTask<Void>(() -> {
      ArmLibcTest other = new ArmLibcTest(rt);
      try {
        check(state.tid, other.call("pthread_gettid_np", state.threadId));
        check(0, other.call("pthread_getcpuclockid", state.threadId, out));
        check((~state.tid << 3) | 6, (int) mem.read(out, 4));
        check(0, other.call("clock_gettime", mem.read(out, 4), out));
        check(0, other.call("pthread_getcpuclockid", other.state.threadId, out));
        int ownClock = (int) mem.read(out, 4);
        if (ownClock >= 0 || (~ownClock >>> 3) != other.state.tid) throw new AssertionError("bad thread clock " + ownClock);
        check(0, other.call("sigprocmask", 0, 0, out));
        check(initial, mem.read(out, 8)); // independently attached, not a pthread of the caller
        mem.write(out, 8, 0);
        check(0, other.call("pthread_rwlock_tryrdlock", lock));
        check(0, other.call("pthread_rwlock_unlock", lock));
        check(1, other.call("pthread_rwlock_unlock", lock));
        check(16, other.call("pthread_rwlock_trywrlock", lock));
        mem.write(out + 8, 8, 0);
        check(110, other.call("pthread_rwlock_timedwrlock", lock, out));
        return null;
      } finally { rt.detach(); }
    });
    Thread reader = new Thread(task, "apksim-arm-rwlock-test");
    reader.setDaemon(true);
    reader.start();
    task.get(5, java.util.concurrent.TimeUnit.SECONDS);
    check(0, call("sigprocmask", 2, out, out + 8));
    check(3, mem.read(out + 8, 8));
    check(0, call("pthread_rwlock_unlock", lock));
    check(0, call("pthread_rwlock_destroy", lock));
    check(0, call("pthread_rwlock_init", lock, 0));
    check(0, call("pthread_rwlock_wrlock", lock));
    check(16, call("pthread_rwlock_tryrdlock", lock));
    check(35, call("pthread_rwlock_wrlock", lock));
    check(0, call("pthread_rwlock_unlock", lock));
    check(0, call("pthread_rwlock_destroy", lock));
    mem.free(lock);
  }

  // The device test for glob also starts a shell. Exercise the guest-only part independently.
  private void glob(long out) {
    String dir = rt.vm.storage.tempDir() + "/names";
    check(0, call("mkdir", text(dir), 0700));
    for (String name : List.of("a", "b", ".hidden")) check(0, call("mkdir", text(dir + "/" + name), 0700));
    long pattern = text(dir + "/[a-z]"), extra = text(dir + "/.h*"), missing = text(dir + "/no*");
    int before = mem.used();
    mem.write(out + 16, 8, 1);
    check(0, call("glob", pattern, 2 | 8, 0, out)); // DOOFFS | MARK
    check(2, mem.read(out, 8));
    check(2, mem.read(out + 8, 8));
    check(0, call("glob", extra, 1 | 2, 0, out)); // APPEND | DOOFFS
    long vector = mem.read(out + 32, 8);
    check(3, mem.read(out, 8));
    check(1, mem.read(out + 8, 8));
    check(0, mem.read(vector, 8));
    int at = 1;
    for (String suffix : List.of("a/", "b/", ".hidden")) {
      String name = mem.string(mem.read(vector + 8L * at++, 8));
      if (!name.equals(dir + "/" + suffix)) throw new AssertionError(name);
    }
    check(0, mem.read(vector + 32, 8));
    call("globfree", out);
    check(-3, call("glob", missing, 0, 0, out));
    check(0, call("glob", missing, 16, 0, out)); // NOCHECK
    check(1, mem.read(out, 8));
    check(0, mem.read(out + 8, 8));
    call("globfree", out);
    check(before, mem.used());
  }

  private void nativeFiles(long out) {
    long dir = text(rt.vm.storage.tempDir() + "/native");
    long path = text(mem.string(dir) + "/test.db");
    check(0, call("mkdir", dir, 0700));
    check(-1, call("open", text("/etc/passwd"), 66, 0600));
    long fd = call("open", path, 0x800c2, 0600);
    if (fd < 0) throw new AssertionError("open");
    check(-1, call("open", path, 0xc2, 0600));
    check(17, mem.read(call("__errno"), 4));
    check(0, call("access", path, 6));
    check(3, call("write", fd, text("abc"), 3));
    check(1, call("pwrite", fd, text("!"), 1, 1));
    check(2, call("pread", fd, out, 8, 1));
    check(0x6321, mem.read(out, 2));
    check(1, call("write", fd, text("d"), 1)); // original offset was preserved
    check(-1, call("pwrite", fd, out, 1, GuestFiles.LIMIT));
    check(0, call("fsync", fd));
    check(0, call("fchmod", fd, 0600));
    check(0, call("fchown", fd, 10000, -1));
    mem.write(out + 16, 8, 12);
    mem.write(out + 24, 8, 34000);
    check(0, call("utimes", path, out));
    check(0, call("stat", path, out));
    check(12, mem.read(out + 88, 8));
    check(34000000, mem.read(out + 96, 8));
    long inode = mem.read(out + 8, 8);
    long reader = call("open", path, 0);
    check(-1, call("pwrite", reader, out, 1, 0));
    check(9, mem.read(call("__errno"), 4));
    check(0, call("close", reader));
    check(-1, call("rmdir", dir));
    check(0, call("unlink", path));
    check(-1, call("stat", path, out));
    check(0, call("fstat", fd, out));
    check(inode, mem.read(out + 8, 8));
    check(4, mem.read(out + 48, 8));
    check(4, call("pread", fd, out, 8, 0));
    check(0x64632161, mem.read(out, 4));
    check(0, call("close", fd));
    check(-1, call("fsync", fd));
    check(0, call("rmdir", dir));
  }

  /** Java and translated libc share the guest's open file, including after unlink and detach. */
  private void sharedDescriptors(long out) {
    Vm vm = rt.vm;
    String path = vm.storage.tempDir() + "/shared";
    long name = text(path);
    int fd = (int) call("open", name, 0x42, 0600);
    check(6, call("write", fd, text("abcdef"), 6));
    check(0, call("lseek", fd, 0, 0));
    Vm.Obj copy = (Vm.Obj) vm.callStatic(Descriptors.PFD, "fromFd", "(I)" + Descriptors.PFD, fd);
    int number = (int) vm.call(copy, "getFd", "()I");
    if (number == fd) throw new AssertionError("fromFd adopted its argument");
    Vm.Obj handle = (Vm.Obj) vm.call(copy, "getFileDescriptor", "()" + Descriptors.JAVA);
    check(number, Descriptors.number(vm, handle));
    check(0, call("unlink", name));
    check(2, call("read", fd, out, 2));
    check(0, call("close", fd));
    check(6, (long) vm.call(copy, "getStatSize", "()J"));
    check(number, (int) vm.call(copy, "detachFd", "()I"));
    check(-1, Descriptors.number(vm, handle));
    check(0, (int) vm.call(handle, "valid", "()Z"));
    vm.call(copy, "close", "()V");
    check(1, call("pread", number, out, 1, 0));
    check('a', mem.read(out, 1));
    check(4, call("read", number, out, 8));
    check(0x66656463, mem.read(out, 4));
    check(0, call("close", number));

    Vm.Obj writer = Descriptors.open(vm, vm.storage.file(path), Descriptors.parse("w"));
    int writeOnly = (int) vm.call(writer, "getFd", "()I");
    check(-1, call("read", writeOnly, out, 1));
    check(9, mem.read(call("__errno"), 4));
    long second = call("dup", writeOnly);
    vm.call(writer, "close", "()V");
    check(2, call("write", second, text("ok"), 2));
    check(0, call("close", second));
    Vm.Obj reader = Descriptors.open(vm, vm.storage.file(path), Descriptors.parse("r"));
    int readOnly = (int) vm.call(reader, "getFd", "()I");
    check(-1, call("write", readOnly, out, 1));
    check(9, mem.read(call("__errno"), 4));
    check(2, call("read", readOnly, out, 8));
    check(0x6b6f, mem.read(out, 2));
    check(0, call("close", readOnly));
    check(0, call("unlink", name));

    Vm.Obj[] pipe = Descriptors.pipeObjects(vm);
    int sink = (int) vm.call(pipe[1], "detachFd", "()I");
    check(3, call("write", sink, text("abc"), 3));
    check(0, call("close", sink));
    int source = (int) vm.call(pipe[0], "detachFd", "()I");
    check(3, call("read", source, out, 8));
    check(0x636261, mem.read(out, 4) & 0xffffff);
    check(0, call("read", source, out, 8));
    check(0, call("close", source));
  }

  /** A map keeps its original protection limit after the region loses write access and its descriptors close. */
  private void sharedMemory() {
    int before = mem.used();
    int size = ArmMemory.PAGE + 4096;
    check(-22, call("ASharedMemory_create", 0, 0));
    long fd = call("ASharedMemory_create", 0, size);
    check(-1, call("mmap", 0, Long.MAX_VALUE, 1, 1, fd, 4096));
    check(22, mem.read(call("__errno"), 4));
    long first = call("mmap", 0, size, 1, 1, fd, 0);
    check(0, call("ASharedMemory_setProt", fd, 1));
    long view = call("mmap", 0, ArmMemory.PAGE, 1, 1, fd, 4096);
    check(0, call("close", fd));
    check(-1, call("mprotect", first + size, 4096, 3)); // the unused part of the last 64 KiB
    check(0, call("mprotect", first + ArmMemory.PAGE, 4096, 3));
    mem.write(first + ArmMemory.PAGE, 4, 123);
    check(123, mem.read(view + ArmMemory.PAGE - 4096, 4));
    check(-1, call("mprotect", view + 4096, 4096, 3));
    check(13, mem.read(call("__errno"), 4));
    try {
      mem.write(view, 4, 1);
      throw new AssertionError("write through a read-only shared mapping");
    } catch (ArmMemory.Fault expected) {}
    check(0, call("munmap", first, size));
    check(123, mem.read(view + ArmMemory.PAGE - 4096, 4));
    check(0, call("munmap", view, ArmMemory.PAGE));
    check(before, mem.used());
  }

  private void events(long out) {
    long fd = call("eventfd", 0, 0x80800);
    long poll = call("epoll_create1", 0);
    long copy = call("fcntl", poll, 1030, 3);
    mem.write(out, 4, 1);
    mem.write(out + 8, 8, 123);
    check(0, call("epoll_ctl", poll, 1, fd, out));
    check(0, call("close", poll));
    check(-1, call("read", fd, out, 8));
    check(8, call("write", fd, out + 8, 8));
    check(1, call("epoll_wait", copy, out, 1, 0));
    check(8, call("read", fd, out, 8));
    check(123, mem.read(out, 8));
    check(0, call("epoll_wait", copy, out, 1, 0));
    check(0, call("close", copy));
    check(0, call("close", fd));
    check(-1, call("socketpair", 2, 1, 0, out)); // no host or network sockets
    check(0, call("socketpair", 1, 0x801, 0, out));
    long a = mem.read(out, 4), b = mem.read(out + 4, 4);
    long duplicate = call("fcntl", a, 1030, 3);
    check(0, call("close", a));
    a = duplicate;
    check(1, call("write", a, text("x"), 1));
    check(-1, call("read", a, out, 1));
    check(1, call("write", b, text("y"), 1));
    check(1, call("read", a, out, 1));
    check('y', mem.read(out, 1));
    check(0, call("close", a));
    check(1, call("read", b, out, 1));
    check('x', mem.read(out, 1));
    check(0, call("read", b, out, 1));
    check(0, call("close", b));
  }

  private void arithmetic() {
    cpu.v[0] = 0x0201040306050807L;
    cpu.hi[0] = -1;
    ArmSimd.execute(cpu, 0x6e202800); // uaddlp v0.8h, v0.16b
    check(0x00030007000b000fL, cpu.v[0]);
    check(0x01fe01fe01fe01feL, cpu.hi[0]);
    cpu.v[4] = 0x100000002L;
    cpu.hi[4] = -1;
    ArmSimd.execute(cpu, 0x6ea06880); // uadalp v0.2d, v4.4s
    check(0x00030007000b0012L, cpu.v[0]);
    check(0x01fe020001fe01fcL, cpu.hi[0]);
    cpu.v[0] = -1;
    ArmSimd.execute(cpu, 0x2e303800); // uaddlv h0, v0.8b
    check(2040, cpu.v[0]);
    check(0, cpu.hi[0]);
    cpu.v[0] = 0x007ffe01ff80fe01L;
    ArmSimd.execute(cpu, 0x2e208800); // cmge v0.8b, v0.8b, #0
    check(0xffff00ff000000ffL, cpu.v[0]);
    cpu.v[1] = 0x123456789abcdef0L;
    cpu.hi[1] = 0xfedcba9876543210L;
    ArmSimd.execute(cpu, 0x4e200821); // rev64 v1.16b, v1.16b
    check(0xf0debc9a78563412L, cpu.v[1]);
    check(0x1032547698badcfeL, cpu.hi[1]);
    cpu.v[2] = Long.MIN_VALUE;
    cpu.hi[2] = -42;
    ArmSimd.execute(cpu, 0x6ee0b842); // neg v2.2d, v2.2d
    check(Long.MIN_VALUE, cpu.v[2]);
    check(42, cpu.hi[2]);
    cpu.v[0] = Double.doubleToRawLongBits(1e-20);
    call("asinh");
    check(Double.doubleToRawLongBits(1e-20), cpu.v[0]);
    cpu.v[0] = Double.doubleToRawLongBits(-0.1);
    call("trunc");
    check(Double.doubleToRawLongBits(-0.0), cpu.v[0]);
  }

  /** Moving a private, read-only file view keeps the offset, file identity and access in /proc. */
  private void movedFileMapping() {
    long path = text(rt.vm.storage.tempDir() + "/mapped");
    long fd = call("open", path, 0x242, 0600);
    check(0, call("ftruncate", fd, 12288));
    long base = call("mmap", 0, 4096, 1, 2, fd, 4096);
    check(1L << 32, base);
    check(0, call("close", fd));
    long next = call("mmap", base + 4096, 4096, 0, 0x22, -1, 0);
    check(base + 4096, next);
    String original = mapping(base);
    if (!original.startsWith("r--p 00001000 ") || !original.endsWith("/mapped")) throw new AssertionError(original);
    long moved = call("mremap", base, 4096, 8192, 1);
    if (moved < 0 || moved == base || !mapping(moved).equals(original)) throw new AssertionError("remap at " + moved);
    check(ArmMemory.READ, mem.access(moved + 4096));
    check(0, call("munmap", moved, 8192));
    check(0, call("munmap", next, 4096));
  }

  private String mapping(long base) {
    String prefix = String.format(java.util.Locale.ROOT, "%012x-", base);
    String line = ArtProc.maps(rt.vm, false).lines().filter(l -> l.startsWith(prefix)).findFirst().orElseThrow();
    return line.substring(line.indexOf(' ') + 1);
  }

  /** Every kind of descriptor gets the lowest free number, and dup2 works on all of them. */
  private void numbers() {
    long ends = mem.allocate(8), set = mem.allocate(16), path = text(rt.vm.storage.tempDir() + "/numbers");
    long first = call("open", path, 0x42, 0600);
    if (first < 3 || first >= 64) throw new AssertionError("descriptor " + first);
    long event = call("eventfd", 0, 0), poll = call("epoll_create1", 0);
    check(first + 1, event);
    check(first + 2, poll);
    check(0, call("close", event));
    check(0, call("pipe", ends));
    check(first + 1, mem.read(ends, 4)); // the number that was closed
    check(first + 3, mem.read(ends + 4, 4));
    long saved = call("dup", 2);
    check(first + 4, saved);
    check(-1, call("dup2", 2, -1));
    check(2, call("dup2", first + 3, 2));
    check(-1, call("dup2", 999, 2)); // a bad source leaves stderr redirected
    check(3, call("write", 2, path, 3));
    check(2, call("dup2", saved, 2));
    check(0, call("close", saved));
    check(3, call("read", first + 1, set, 16));
    check(mem.read(path, 2), mem.read(set, 2));
    check(200, call("dup2", first + 1, 200));
    check(201, call("fcntl", first, 0, 200));
    check(3, call("write", first + 3, path, 3));
    check(3, call("read", 200, set, 16));
    check(0, call("close", 201));
    check(200, call("dup2", first, 200)); // closes the copy of the pipe
    check(-1, call("dup2", 999, 200));
    for (long fd : new long[]{200, first, first + 1, first + 2, first + 3}) check(0, call("close", fd));
    check(-1, call("close", first));
    check(first, call("eventfd", 0, 0));
    check(0, call("close", first));
  }

  /** EPOLLET reports every arrival, also when the reader emptied the queue and it filled again between two waits. */
  private void edges() {
    long out = mem.allocate(64), data = mem.allocate(65536), poll = call("epoll_create1", 0);
    check(0, call("socketpair", 1, 0x801, 0, out));
    long a = mem.read(out, 4), b = mem.read(out + 4, 4);
    long event = call("eventfd", 0, 0x800);
    mem.write(out, 4, 0x80000001L);
    check(0, call("epoll_ctl", poll, 1, a, out));
    check(0, call("epoll_ctl", poll, 1, event, out));
    check(0, call("epoll_wait", poll, out, 2, 0));
    check(4, call("write", b, data, 4));
    check(1, call("epoll_wait", poll, out, 2, 0));
    check(0, call("epoll_wait", poll, out, 2, 0)); // nothing new
    check(4, call("write", b, data, 4));
    check(1, call("epoll_wait", poll, out, 2, 0)); // more, on top of what was not read
    check(8, call("read", a, data, 64));
    check(-1, call("read", a, data, 64));
    check(4, call("write", b, data, 4));
    check(1, call("epoll_wait", poll, out, 2, 0)); // empty and full again since the last wait
    check(4, call("read", a, data, 64));
    check(0, call("epoll_wait", poll, out, 2, 0));

    mem.write(data, 8, 1);
    check(8, call("write", event, data, 8));
    check(1, call("epoll_wait", poll, out, 2, 0));
    check(8, call("read", event, data, 8));
    check(8, call("write", event, data, 8));
    check(1, call("epoll_wait", poll, out, 2, 0));

    mem.write(out, 4, 0x80000004L); // room to write
    check(0, call("epoll_ctl", poll, 3, a, out));
    check(1, call("epoll_wait", poll, out, 2, 0));
    while (call("write", a, data, 65536) > 0) { }
    check(65536, call("read", b, data, 65536));
    while (call("write", a, data, 65536) > 0) { }
    check(0, call("epoll_wait", poll, out, 2, 0)); // full again
    check(65536, call("read", b, data, 65536));
    check(1, call("epoll_wait", poll, out, 2, 0));
    for (long fd : new long[]{a, b, event, poll}) check(0, call("close", fd));
  }

  private void looperCallbacks(long main, long callback, long out) {
    Loopers loops = rt.vm.framework.loopers;
    long fd = call("eventfd", 1, 0x800);
    // A descriptor already ready at addFd must be delivered, unless removed before dispatch.
    check(1, call("ALooper_addFd", main, fd, -1, 1, callback, 0));
    check(1, call("ALooper_removeFd", main, fd));
    if (loops.dispatch(rt.vm.framework.now())) throw new AssertionError("removed callback still queued");
    check(1, call("ALooper_addFd", main, fd, -1, 1, callback, 0));
    check(8, call("read", fd, out, 8));
    loops.dispatch(rt.vm.framework.now());
    check(1, call("ALooper_removeFd", main, fd)); // the stale event never ran the zero-returning callback
    check(1, call("ALooper_addFd", main, fd, -1, 1, callback, 0));
    check(8, call("write", fd, out, 8));
    check(8, call("write", fd, out, 8));
    if (!loops.dispatch(rt.vm.framework.now())) throw new AssertionError("eventfd not dispatched");
    check(0, call("ALooper_removeFd", main, fd));
    if (loops.dispatch(rt.vm.framework.now())) throw new AssertionError("duplicate eventfd dispatch");
    check(1, call("ALooper_addFd", main, fd, -1, 1, callback, 0));
    check(0, call("close", fd));
    if (loops.dispatch(rt.vm.framework.now())) throw new AssertionError("closed descriptor still queued");

    // The timer outlives its original fd. Its duplicate has an independent registration.
    long timer = call("timerfd_create", 1, 0x800);
    long other = call("dup", timer);
    check(1, call("ALooper_addFd", main, other, -1, 1, callback, 0));
    long spec = mem.allocate(32);
    mem.write(spec + 24, 8, 1);
    check(0, call("timerfd_settime", timer, 1, spec, 0));
    check(0, call("close", timer));
    check(-2, call("ALooper_pollOnce", 0, 0, 0, 0));
    check(0, call("ALooper_removeFd", main, other));
    check(0, call("close", other));
    mem.free(spec);

    long clock = call("AChoreographer_getInstance");
    if (clock == 0) throw new AssertionError("no main choreographer");
    call("AChoreographer_registerRefreshRateCallback", clock, callback, out);
    call("AChoreographer_unregisterRefreshRateCallback", clock, callback, out);
    check(-3, call("ALooper_pollOnce", 25, 0, 0, 0));
    call("AChoreographer_postFrameCallback", clock, callback, out);
    check(-2, call("ALooper_pollOnce", 1000, 0, 0, 0));
    if (loops.dispatch(rt.vm.framework.now())) throw new AssertionError("pollOnce left its frame queued");
  }

  private void threadAttributes(long out) {
    long attr = out + 16, time = out + 80;
    check(0, call("pthread_condattr_init", attr));
    check(0, call("pthread_condattr_setclock", attr, 1));
    check(0, call("pthread_condattr_getclock", attr, out));
    check(1, mem.read(out, 4));
    check(0, call("pthread_condattr_destroy", attr));

    check(0, call("sem_init", attr, 0, 1));
    mem.write(time + 8, 8, 1_000_000_000);
    check(-1, call("sem_clockwait", attr, 3, time));
    check(22, mem.read(state.tls + 96, 4));
    check(0, call("sem_clockwait", attr, 1, time)); // take an available permit even with a bad deadline
    check(-1, call("sem_clockwait", attr, 1, time));
    check(22, mem.read(state.tls + 96, 4));
    mem.fill(time, 16, 0);
    check(-1, call("sem_clockwait", attr, 0, time));
    check(110, mem.read(state.tls + 96, 4));
    check(0, call("sem_destroy", attr));

    // Return the initial sp. Joining must free TLS but leave the caller's stack allocated.
    long sp = mem.executable(new byte[]{(byte) 0xe0, 3, 0, (byte) 0x91, (byte) 0xc0, 3, 0x5f, (byte) 0xd6});
    int size = 32 << 10, before = mem.used();
    long stack = mem.allocate(size);
    check(0, call("pthread_attr_init", attr));
    check(0, call("pthread_attr_setstack", attr, ArmMemory.SPACE - 16, size));
    check(22, call("pthread_create", out, attr, sp, 0));
    check(0, call("pthread_attr_setstack", attr, stack, size));
    check(0, call("pthread_create", out, attr, sp, 0));
    check(0, call("pthread_attr_destroy", attr));
    check(0, call("pthread_join", mem.read(out, 8), out + 8));
    check(stack + size, mem.read(out + 8, 8));
    mem.free(stack);
    check(before, mem.used());
  }

  private void piFutexes(long word) throws Exception {
    long past = word + 8, errno = call("__errno");
    mem.fill(word, 24, 0);
    check(-1, call("syscall", 98, word + 1, 134, 0, 0));
    check(22, mem.read(errno, 4));
    check(-1, call("syscall", 98, 0, 134, 0, 0));
    check(14, mem.read(errno, 4));
    check(-1, call("syscall", 98, word, 134, 0, 1));
    check(14, mem.read(errno, 4));
    check(0, call("syscall", 98, word, 134, 0, past)); // free even after the deadline
    check(state.tid, mem.read(word, 4));
    check(-1, call("syscall", 98, word, 136, 0, 0));
    check(35, mem.read(errno, 4));

    Thread other = rt.vm.threads.serviceWorker("apksim-pi-test", () -> {
      int tid = rt.state().tid;
      check(-1, rt.libc.sync.futex(word, 135, 0, 0, 0, 0, tid)); // not the owner
      check(-11, rt.libc.sync.futex(word, 136, 0, 0, 0, 0, tid));
      check(-110, rt.libc.sync.futex(word, 141, 0, past, 0, 0, tid)); // LOCK_PI2
    });
    other.start();
    other.join(5000);
    if (other.isAlive()) throw new AssertionError("PI lock ignored deadline");
    rt.vm.threads.checkFailure();
    check(0x80000000L | state.tid, mem.read(word, 4));
    check(0, call("syscall", 98, word, 135, 0, 0)); // no handoff to the expired waiter
    check(0, mem.read(word, 4));
  }

  private void run() throws Exception {
    edges();
    aligned();
    long out = mem.allocate(128);
    if (rt.host == null) piFutexes(out);
    limitsAndClocks(out);
    process(out);
    masksAndLocks(out);
    if (rt.host == null) threadAttributes(out);
    nativeFiles(out);
    glob(out);
    sharedDescriptors(out);
    if (mem.host == null) sharedMemory();
    events(out);
    arithmetic();
    numbers();
    if (rt.host == null) {
      long link = text("/proc/thread-self");
      for (long path : new long[]{0, 3}) {
        check(-1, call("syscall", 56, -100, path, 0, 0)); // openat
        check(14, mem.read(call("__errno"), 4));
        check(-1, call("readlinkat", -100, path, out, 64));
        check(14, mem.read(call("__errno"), 4));
      }
      check(-1, call("syscall", 78, -100, link, 0, 64));
      check(14, mem.read(call("__errno"), 4));
      check(1, call("readlinkat", -100, link, out, 1));
      mem.free(link);
    }
    long exe = text("/proc/self/exe");
    check(0, call("lstat64", exe, out));
    check(0120000, mem.read(out + 16, 4) & 0170000);
    long size = mem.read(out + 48, 8);
    mem.write(out + size, 1, 99);
    check(size, call("__readlink_chk", exe, out, 128, -1));
    check(99, mem.read(out + size, 1));
    String exePath = new String(mem.get(out, (int) size), StandardCharsets.UTF_8);
    if (!exePath.equals("/system/bin/app_process64")) throw new AssertionError(exePath);
    check(3, call("readlink", exe, out, 3));
    try {
      call("__readlink_chk", exe, out, 4, 3);
      throw new AssertionError("readlink ignored destination limit");
    } catch (IllegalArgumentException | ArmRuntime.Crash expected) {
      if (!expected.getMessage().contains("exceeds buffer")) throw expected;
    }
    mem.free(exe);
    assets();
    properties();
    cpu.v[0] = Double.doubleToRawLongBits(-7.5);
    cpu.v[1] = Double.doubleToRawLongBits(3.0);
    call("fmod");
    check(Double.doubleToRawLongBits(-1.5), cpu.v[0]);
    cpu.v[0] = Float.floatToIntBits(-0.5f);
    call("roundf");
    check(Integer.toUnsignedLong(Float.floatToIntBits(-1)), cpu.v[0]);
    mem.write(out + 64, 8, 0);
    check(out, call("gmtime_r", out + 64, out));
    check(70, mem.read(out + 20, 4));
    check(4, mem.read(out + 24, 4));
    check(0, mem.read(out + 40, 8));
    check(0, call("gettimeofday", out, 0));
    long micros = mem.read(out + 8, 8);
    if (mem.read(out, 8) <= 0 || micros < 0 || micros >= 1_000_000) throw new AssertionError("bad timeval");
    long cwd = call("getcwd", 0, 0);
    check(47, mem.read(cwd, 2));
    check(0, call("getcwd", cwd, 1));
    check(34, mem.read(cpu.tls + 96, 4));
    call("free", cwd);
    window(out);
    long word = text("  -0x1afz");
    check(-431, call("strtol", word, out, 0));
    check(word + 8, mem.read(out, 8));
    check(Long.MAX_VALUE, call("strtol", text("9223372036854775808"), 0, 10));
    check(34, mem.read(call("__errno"), 4));
    check(-1, call("strtoull", text("18446744073709551615"), 0, 10));
    check(word + 3, call("memchr", word, '0', 4));
    check(0, call("memchr", word, '0', 3));
    long wide = text("\ud83d\ude80");
    check(4, call("mbtowc", out, wide, 4));
    check(0x1f680, mem.read(out, 4));
    check(-1, call("mbtowc", out, wide, 3));
    long locale = call("newlocale", 1, text("C"), 0);
    check(-1, call("uselocale", locale));
    check(1, call("__ctype_get_mb_cur_max"));
    check(locale, call("uselocale", -1));
    call("freelocale", locale);
    check(0, call("dlopen", text("missing.so"), 2));
    if (call("dlerror") == 0) throw new AssertionError("missing dlerror");
    check(0, call("dlerror"));

    long read = text("re");
    check(0, call("fopen", text("/etc/passwd"), read));
    check(2, mem.read(call("__errno"), 4));
    String path = rt.vm.storage.tempDir() + "/test.txt";
    Object stream = rt.vm.allocate("Ljava/io/FileOutputStream;");
    rt.vm.call(stream, "<init>", "(Ljava/lang/String;)V", path);
    rt.vm.call(stream, "write", "(I)V", 67);
    rt.vm.call(stream, "close", "()V");
    long file = call("fopen", text(path), read);
    check(1, call("fread", out, 1, 8, file));
    check(67, mem.read(out, 1));
    check(0, call("fread", out, 1, 8, file));
    check(0, call("fclose", file));

    long fd = call("timerfd_create", 1, 0x800);
    long main = call("ALooper_forThread");
    // The worker cannot take the looper monitor until pollOnce begins waiting. A finite
    // timeout keeps a lost wake from hanging this test.
    ArmLooper looper = rt.libc.looper;
    Thread waker = new Thread(() -> looper.call("ALooper_wake", new long[]{main, 0, 0}, 0), "apksim-main-wake-test");
    synchronized (looper) {
      waker.start();
      check(-1, call("ALooper_pollOnce", 1500, 0, 0, 0));
    }
    waker.join();
    check(-3, call("ALooper_pollOnce", 0, 0, 0, 0));
    long time = mem.allocate(32);
    mem.write(time + 24, 8, 1);
    long callback = mem.executable(new byte[]{0, 0, (byte) 0x80, 0x52, (byte) 0xc0, 3, 0x5f, (byte) 0xd6}); // return 0
    looperCallbacks(main, callback, out);
    // A worker with a Java queue can still pump a guest datagram socket with pollOnce.
    var poller = new java.util.concurrent.FutureTask<Long>(() -> {
      ArmLibcTest worker = new ArmLibcTest(rt);
      try {
        rt.vm.framework.loopers.invoke(Loopers.LOOPER, null, "prepare()V", new Object[0]);
        long loop = worker.call("ALooper_prepare", 1);
        // A holder can wake a looper after its worker detached. A new looper reusing
        // that address must start with no pending wake.
        worker.call("ALooper_acquire", loop);
        looper.detach(worker.state.tls);
        worker.call("ALooper_wake", loop);
        worker.call("ALooper_release", loop);
        loop = worker.call("ALooper_prepare", 1);
        check(-3, worker.call("ALooper_pollOnce", 0, 0, 0, 0));
        long socket = worker.call("socket", 2, 2, 0);
        try {
          check(-1, worker.call("ALooper_addFd", main, socket, -1, 2, callback, 0));
          check(1, worker.call("ALooper_addFd", loop, socket, -1, 2, callback, 0));
          check(-2, worker.call("ALooper_pollOnce", 0, 0, 0, 0));
          check(0, worker.call("ALooper_removeFd", loop, socket)); // callback returned 0
          check(1, worker.call("ALooper_addFd", loop, socket, 17, 2, 0, 0));
          check(17, worker.call("ALooper_pollOnce", 0, 0, 0, 0));
        } finally { check(0, worker.call("close", socket)); }
        // Flutter releases its timer from another thread after this one exits.
        worker.call("ALooper_acquire", loop);
        check(1, worker.call("ALooper_addFd", loop, fd, -1, 1, callback, 0));
        return loop;
      } finally { rt.detach(); }
    });
    Thread worker = new Thread(poller, "apksim-arm-poll-test");
    worker.setDaemon(true);
    worker.start();
    long retained = poller.get(5, java.util.concurrent.TimeUnit.SECONDS);
    check(1, call("ALooper_removeFd", retained, fd));
    check(0, call("ALooper_removeFd", retained, fd));
    call("ALooper_release", retained);
    check(-1, call("ALooper_removeFd", retained, fd));
    check(1, call("ALooper_addFd", main, fd, -1, 1, callback, 0));
    check(0, call("timerfd_settime", fd, 1, time, 0));
    if (!rt.vm.framework.loopers.dispatch(rt.vm.framework.now())) throw new AssertionError("timer not dispatched");
    check(0, call("ALooper_removeFd", main, fd)); // zero return removed callback
    check(8, call("read", fd, out, 8));
    check(1, mem.read(out, 8));
    check(-1, call("read", fd, out, 8));
    check(0, call("close", fd));

    check(0, call("pipe2", out, 0x800));
    long reader = mem.read(out, 4), writer = mem.read(out + 4, 4), poll = call("epoll_create1", 0);
    mem.write(out, 4, 1);
    mem.write(out + 8, 8, 42);
    check(0, call("epoll_ctl", poll, 1, reader, out));
    check(0, call("epoll_wait", poll, out + 16, 1, 0));
    check(4, call("write", writer, word, 4));
    check(1, call("epoll_wait", poll, out + 16, 1, 0));
    check(42, mem.read(out + 24, 8));
    check(4, call("read", reader, out + 32, 8));
    check(mem.read(word, 4), mem.read(out + 32, 4));
    check(0, call("close", reader));
    check(0, call("close", writer));
    check(0, call("close", poll));

    movedFileMapping();
    // Dart reserves nearly 8 GiB to find a 4 GiB aligned region for compressed pointers.
    int idle = mem.used();
    long block = call("mmap", 0, 4096, 3, 0x22, -1, 0);
    check(1L << 32, block);
    mem.write(block, 8, 42);
    check(block, call("mremap", block, 4096, 8192, 1));
    check(42, mem.read(block, 8));
    check(0, mem.read(block + 4096, 8));
    check(-1, call("mremap", block, 8192, ArmMemory.LIMIT, 1));
    check(42, mem.read(block, 8));
    check(0, call("munmap", block, 8192));
    check(idle, mem.used());
    long region = call("mmap", 0, 0x1fffff000L, 0, 0x4022, -1, 0);
    check(1L << 32, region);
    check(idle, mem.used());
    // Reserving virtual address space must not turn it into resident pages in smaps.
    String smaps = ArtProc.maps(rt.vm, true);
    int row = smaps.indexOf("000100000000-0002fffff000 ---p ");
    if (row < 0) throw new AssertionError("missing reservation: " + smaps);
    String[] metrics = smaps.substring(row).split("\n", 6);
    long[] expectedKb = {0x1fffff000L / 1024, 0, 0, 0};
    for (int i = 0; i < expectedKb.length; i++)
      check(expectedKb[i], Long.parseLong(metrics[i + 1].split("\\s+")[1]));
    check(0, call("munmap", region + (1L << 32), 0xfffff000L));
    check(region, call("mmap", region, 4096, 3, 0x32, -1, 0));
    check(idle + 4096, mem.used());
    mem.write(region, 8, 123);
    check(123, mem.read(region, 8));
    check(0, call("mprotect", region, 4096, 1));
    try {
      mem.write(region, 8, 1);
      throw new AssertionError("read-only mapping accepted write");
    } catch (IllegalArgumentException | ArmRuntime.Crash expected) {}
    // A guest compiler's own code: it may change without another mprotect, however often it has run.
    check(region + 4096, call("mmap", region + 4096, 4096, 7, 0x32, -1, 0));
    for (int value = 1; value < 4; value++) {
      mem.write(region + 4096, 4, 0x52800000 | value << 5); // mov w0, #value
      mem.write(region + 4100, 4, 0xd65f03c0L);
      for (int i = 0; i < 100; i++) {
        ArmCpu own = new ArmCpu(mem);
        own.run(region + 4096, (c, at) -> { throw new AssertionError("trap"); });
        check(value, own.x[0]);
      }
    }
    check(0, call("munmap", region, 1L << 32));
    check(idle, mem.used());

    cpu.x[8] = 19;
    ArmSimd.execute(cpu, 0x9e03fd00); // ucvtf s0, x8, #1
    check(Float.floatToRawIntBits(9.5f), cpu.v[0]);
    cpu.v[1] = Double.doubleToRawLongBits(8.0);
    cpu.v[5] = Double.doubleToRawLongBits(7.0);
    cpu.hi[5] = Double.doubleToRawLongBits(3.0);
    ArmSimd.execute(cpu, 0x4e65f424); // fmax v4.2d, v1.2d, v5.2d
    check(cpu.v[1], cpu.v[4]);
    check(cpu.hi[5], cpu.hi[4]);

    long inc = mem.executable(new byte[]{0, 4, 0, (byte) 0x91, (byte) 0xc0, 3, 0x5f, (byte) 0xd6}); // x0++; ret
    int before = mem.used();
    for (int i = 0; i < 32; i++) {
      check(0, call("pthread_create", out, 0, inc, i));
      check(0, call("pthread_join", mem.read(out, 8), out + 8));
      check(i + 1, mem.read(out + 8, 8));
    }
    check(before, mem.used());
  }
}
