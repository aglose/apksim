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
      vm.natives.enable(apk, true);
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
  }

  private void window(long out) {
    GuestSurface surface = new GuestSurface(rt.vm);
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

  private void process(long out) {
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
    mem.write(out, 8, (1L << 8) | (1L << 18) | 3);
    check(0, call("sigprocmask", 2, out, out + 8));
    check(0, mem.read(out + 8, 8));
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
        check(0, other.call("sigprocmask", 0, 0, out));
        check(0, mem.read(out, 8));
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

  private void run() throws Exception {
    edges();
    aligned();
    long out = mem.allocate(128);
    process(out);
    masksAndLocks(out);
    nativeFiles(out);
    sharedDescriptors(out);
    events(out);
    arithmetic();
    numbers();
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
