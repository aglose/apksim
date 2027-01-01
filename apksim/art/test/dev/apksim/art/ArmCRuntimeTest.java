package dev.apksim.art;

import java.nio.charset.StandardCharsets;
import java.nio.file.Path;
import java.util.List;

/** The guest's C runtime against values from the C standard and Android's bionic: text, numbers, time and sockets. */
final class ArmCRuntimeTest {
  private final ArmRuntime rt;
  private final ArmRuntime.State state;
  private final ArmCpu cpu;
  private final ArmMemory mem;
  private final long out;

  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.libc");
    vm.network = false;
    try (var threads = vm.threads) {
      NativeWay.enable(vm, apk);
      ArmCRuntimeTest test = new ArmCRuntimeTest(vm.natives.armRuntime());
      test.text();
      test.wide();
      test.numbers();
      test.gzip();
      test.time();
      test.environment();
      test.programs();
      test.streams();
      test.joined();
      test.forwarded();
      test.kernel();
      if (test.rt.host == null) test.guestVectors();
      test.temporaryFiles();
      test.less();
      test.mapped();
      test.datagrams();
      test.names();
      threads.checkFailure();
    }
  }

  private ArmCRuntimeTest(ArmRuntime runtime) {
    rt = runtime;
    mem = rt.mem;
    state = rt.new State();
    rt.attach(state);
    cpu = new ArmCpu(mem);
    cpu.tls = state.tls;
    cpu.x[31] = mem.allocate(65536) + 32768;
    out = mem.allocate(1024);
  }

  /** Doubles go to the vector registers, as a variadic call passes them. */
  private long call(String name, Object... args) {
    int x = 0, d = 0;
    for (Object a : args) {
      if (a instanceof Double v) { cpu.v[d] = Double.doubleToRawLongBits(v); cpu.hi[d++] = 0; }
      else {
        long value = a instanceof String s ? text(s) : ((Number) a).longValue();
        if (x < 8) cpu.x[x++] = value;
        else mem.write(cpu.x[31] + 8L * (x++ - 8), 8, value);
      }
    }
    return rt.libc.call(name, cpu, state);
  }

  private long text(String value) {
    byte[] bytes = (value + "\0").getBytes(StandardCharsets.UTF_8);
    long ptr = mem.allocate(bytes.length);
    mem.put(ptr, bytes);
    return ptr;
  }

  private static void check(Object expected, Object value) {
    if (expected instanceof Integer i) expected = (long) i;
    if (value instanceof Integer i) value = (long) i;
    if (!expected.equals(value)) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private void fails(int errno, long result) {
    check(-1, (int) result);
    check(errno, mem.read(cpu.tls + 96, 4));
  }

  private void prints(String expected, String format, Object... args) {
    Object[] all = new Object[args.length + 3];
    all[0] = out;
    all[1] = 1024;
    all[2] = format;
    System.arraycopy(args, 0, all, 3, args.length);
    long n = call("snprintf", all);
    check(expected, mem.string(out, 1024));
    check(expected.getBytes(StandardCharsets.UTF_8).length, n);
  }

  private void text() {
    prints("7 -7 7 ff FF 0x1f 017", "%d %d %u %x %X %#x %#o", 7, -7, 7, 255, 255, 31, 15);
    prints("   42|42   |00042|+42", "%5d|%-5d|%05d|%+d", 42, 42, 42, 42);
    prints("abc|  abc|ab", "%s|%5s|%.2s", "abc", "abc", "abc");
    prints("1.500000 1.50 1.5 1e+20 0.0001 1.500000e+00", "%f %.2f %g %g %g %e", 1.5, 1.5, 1.5, 1e20, 1e-4, 1.5);
    prints("inf -inf nan", "%f %f %f", Double.POSITIVE_INFINITY, Double.NEGATIVE_INFINITY, Double.NaN);
    prints("-9223372036854775808 18446744073709551615", "%ld %lu", Long.MIN_VALUE, -1L);
    prints("1 2 3 4 5 6 7 8 9", "%d %d %d %d %d %d %d %d %d", 1, 2, 3, 4, 5, 6, 7, 8, 9); // some on the stack
    prints("%A", "%%%c", 65);
    check(6, call("snprintf", out, 4, "abcdef")); // cut, and the full length returned
    check("abc", mem.string(out, 16));
    long a = mem.allocate(8), b = mem.allocate(8), c = mem.allocate(16);
    check(3, call("sscanf", "12 0x1F hello", "%d %x %15s", a, b, c));
    check(12, mem.read(a, 4));
    check(31, mem.read(b, 4));
    check("hello", mem.string(c, 16));
    check(3, call("strlen", "a\u00e9"));
    check(0, call("strcasecmp", "HeLLo", "hEllO"));
    check(7, call("regcomp", out, "[abc", 1));
    check(8, call("regcomp", out, "(abc", 1));
    check(11, call("regcomp", out, "[z-a]", 1));
    mem.fill(out, 8, 0x55);
    check(out, call("__gnu_strerror_r", 99999, out, 4));
    check("Unk", mem.string(out, 4));
    check(0x55, mem.read(out + 4, 1));
    check(4096, call("pathconf", "/", 5));

    // The last byte completes the character. Only the next call returns its low
    // surrogate, without touching the following character or the rest of the buffer.
    long rocket = text("\ud83d\ude80x"), state = mem.allocate(8);
    mem.fill(out, 8, 0x55);
    check(-2, call("mbrtoc16", out, rocket, 3, state));
    check(1, call("mbrtoc16", out, rocket + 3, 2, state));
    check(0, call("mbsinit", state));
    check(-3, call("mbrtoc16", out + 2, rocket + 4, 1, state));
    check(0x55555555de80d83dL, mem.read(out, 8));
    check(1, call("mbsinit", state));
    check(1, call("mbrtoc16", out, rocket + 4, 1, state));
    check((int) 'x', mem.read(out, 2));
    check(0, call("c16rtomb", out, 0xd83d, state));
    fails(84, call("c16rtomb", out, (int) 'x', state));
    check(1, call("mbsinit", state));
    // Each function has its own implicit state on a thread.
    check(4, call("mbrtoc16", out, rocket, 4, 0));
    check(1, call("mbrtoc32", out + 4, rocket + 4, 1, 0));
    check(-3, call("mbrtoc16", out + 2, rocket + 4, 1, 0));
    check(0x00000078de80d83dL, mem.read(out, 8));
    check(0, call("c16rtomb", out, 0xd83d, 0));
    check(4, call("c16rtomb", out, 0xde80, 0));
    check(mem.read(rocket, 4), mem.read(out, 4));
  }

  private long wide(String value) {
    int[] points = value.codePoints().toArray();
    long ptr = mem.allocate(4 * (points.length + 1));
    for (int i = 0; i < points.length; i++) mem.write(ptr + 4L * i, 4, points[i]);
    return ptr;
  }

  private void wide() {
    long count = mem.allocate(4), word = wide("é🚀a");
    check("UTF-8", mem.string(call("nl_langinfo_l", 1, -1)));
    check("", mem.string(call("nl_langinfo", 999)));
    check(0, call("wcsncasecmp_l", word, wide("É🚀Z"), 2, -1));
    check(3, call("wcswidth", wide("e\u0301中a"), 3));
    check(-1, call("wcswidth", wide("a\n"), 2));
    check(3, call("wcsxfrm", 0, word, 0));
    mem.fill(out, 12, 0x55);
    check(3, call("wcsxfrm_l", out, word, 2, -1));
    check(0xe9, mem.read(out, 8));
    check(0x55, mem.read(out + 8, 1));
    prints("é|é🚀", "%.5ls|%.6ls", word, word); // precision in bytes, no half-character
    check(8, call("swprintf", out, 9, wide("€%4.2ls|%.1s%n!"), word, "中b", count));
    check(7, mem.read(count, 4));
    check(0, call("wcscmp", out, wide("€  é🚀|中!")));
    check(-1, call("swprintf", out, 3, wide("%ls"), word));
    check(2, call("swscanf", wide("é🚀 中ab"), wide("%2ls %2s%n"), out, out + 16, count));
    check(0, call("wcscmp", out, wide("é🚀")));
    check("中a", mem.string(out + 16));
    check(5, mem.read(count, 4));
    check(1, call("sscanf", "é🚀!", "%2ls%n", out, count));
    check(6, mem.read(count, 4));
    check(0, call("wcscmp", out, wide("é🚀")));
    check(1, call("swscanf", wide("é漢字"), wide("%l[é漢]"), out));
    check(0, call("wcscmp", out, wide("é漢")));
    mem.write(out + 100, 2, 0xc2); // incomplete UTF-8, terminated
    fails(84, call("swprintf", out, 4, wide("%s"), out + 100));

    // A character spanning two reads stays available after a scanset stops before it.
    long path = text(rt.vm.storage.tempDir() + "/wide.txt");
    long file = call("fopen", path, "w");
    check(8193, call("fwprintf", file, wide("%ls🚀!"), wide("a".repeat(8191))));
    check(file, call("freopen", path, "r", file));
    check(0, call("fwscanf", file, wide("%*l[a]%n"), count));
    check(8191, mem.read(count, 4));
    check(0x1f680, call("fgetwc", file));
    check((int) '!', call("fgetwc", file));
    check(-1, call("fgetwc", file));
    check(0, call("fclose", file));
    check(0, call("unlink", path));
  }

  private void numbers() {
    long end = mem.allocate(8);
    String number = "  -0x10z";
    long at = text(number);
    check(-16, call("strtol", at, end, 0));
    check(at + 7, mem.read(end, 8));
    check(Long.MAX_VALUE, call("strtol", "99999999999999999999", 0, 10));
    check(34, mem.read(cpu.tls + 96, 4)); // ERANGE
    call("strtod", "1.25e3xyz", 0);
    check(1250.0, Double.longBitsToDouble(cpu.v[0]));
    call("strtod", "0x1.8p1", 0);
    check(3.0, Double.longBitsToDouble(cpu.v[0]));
    call("pow", 2.0, 10.0);
    check(1024.0, Double.longBitsToDouble(cpu.v[0]));
    call("fmod", -7.0, 3.0);
    check(-1.0, Double.longBitsToDouble(cpu.v[0]));

    // One quad ULP below 1/2 must not round via double, where it becomes exactly 1/2.
    cpu.hi[0] = 0x3ffdffffffffffffL;
    cpu.v[0] = -1;
    check(0, call("llroundl"));
    cpu.hi[0] = 0xc03e000000000000L;
    cpu.v[0] = 0;
    check(Long.MIN_VALUE, call("lroundl"));
    check(0, call("feclearexcept", 31));
    cpu.hi[0] = 0x7fff000000000000L;
    cpu.v[0] = 7;
    call("sqrtl");
    check(0x7fff800000000000L, cpu.hi[0]);
    check(7, cpu.v[0]);
    check(1, call("fetestexcept", 31));
    check(0, call("feholdexcept", out));
    check(0, call("fetestexcept", 31));
    cpu.hi[0] = 0;
    cpu.v[0] = 1; // least positive subnormal has an exact square root
    call("sqrtl");
    check(0x1fc8000000000000L, cpu.hi[0]);
    check(0, cpu.v[0]);
    check(0, call("fetestexcept", 31));
    for (int mode = 0; mode < 4; mode++) {
      check(0, call("fesetround", mode));
      cpu.hi[0] = 0x3ffeffffffffffffL;
      cpu.v[0] = -2;
      call("sqrtl");
      check(0x3ffeffffffffffffL, cpu.hi[0]);
      check(mode < 2 ? -1 : -2, cpu.v[0]);
      check(16, call("fetestexcept", 31));
    }
    check(0, call("fesetenv", out));
    check(0, call("fegetround"));
    check(1, call("fetestexcept", 31));
    check(0, call("fesetenv", rt.libc.dataSymbol("__fe_dfl_env")));
    check(0, call("fetestexcept", 31));
  }

  private void gzip() throws Exception {
    check(HostImports.Kind.ENGINE, HostImports.of("gzopen", rt.libc));
    String path = rt.vm.storage.tempDir() + "/log.gz";
    check(0, call("gzopen", path, "rb"));
    fails(2, call("execl", path, path, 0));
    long gz = call("gzopen", path, "wb6");
    check(4, call("gzprintf", gz, "%d:%.0f!", 7, 2.0));
    byte[] data = new byte[70000];
    new java.util.Random(49).nextBytes(data);
    long buffer = mem.allocate(data.length);
    mem.put(buffer, data);
    check(data.length, call("gzwrite", gz, buffer, data.length));
    check(0, call("gzclose", gz));
    fails(13, call("execv", path, 0));
    try (var input = new java.util.zip.GZIPInputStream(rt.vm.storage.contents(path))) {
      check("7:2!", new String(input.readNBytes(4), StandardCharsets.UTF_8));
      check(true, java.util.Arrays.equals(data, input.readAllBytes()));
    }
    gz = call("gzopen64", path, "ab");
    check(101, call("gzputc", gz, 101));
    check(2, call("gzwrite", gz, "nd", 2));
    check(0, call("gzclose_w", gz));
    gz = call("gzopen", path, "rb");
    check(0, call("unlink", path));
    check(4, call("gzread", gz, out, 4));
    check(4, call("gztell", gz));
    check(data.length, call("gzread", gz, buffer, data.length));
    check(true, java.util.Arrays.equals(data, mem.get(buffer, data.length)));
    check(0, call("gzeof", gz));
    check(101, call("gzgetc", gz));
    check(2, call("gzread", gz, out, 4));
    check(1, call("gzeof", gz));
    check(0, call("gzclose_r", gz));
    mem.free(buffer);

    // A plain file is transparent. An invalid gzip header remains a read error on retry.
    try (var file = rt.vm.storage.create(path)) { file.write(65); }
    gz = call("gzopen", path, "r");
    check(65, call("gzgetc", gz));
    check(-1, call("gzgetc", gz));
    check(0, call("gzclose", gz));
    try (var file = rt.vm.storage.create(path)) { file.write(new byte[]{31, (byte) 139, 0, 1, 2, 3}); }
    gz = call("gzopen", path, "r");
    check(-1, call("gzread", gz, out, 4));
    check(-1, call("gzread", gz, out, 4));
    check(0, call("gzclose", gz));
    check(0, call("unlink", path));
  }

  private void time() {
    long when = mem.allocate(8), tm = mem.allocate(64);
    mem.write(when, 8, 951_782_400L); // 2000-02-29, a leap day
    check(tm, call("gmtime_r", when, tm));
    check(29, mem.read(tm + 12, 4));
    check(1, mem.read(tm + 16, 4));
    check(100, mem.read(tm + 20, 4));
    check(951_782_400L, call("timegm", tm));
    check(19, call("strftime", out, 64, "%Y-%m-%d %H:%M:%S", tm));
    check("2000-02-29 00:00:00", mem.string(out, 64));
    long date = text("Sun 7 MAY 2023!");
    check(date + 14, call("strptime", date, "%a %d %B %Y", tm));
    check(4, mem.read(tm + 16, 4));
    check(123, mem.read(tm + 20, 4));
    check(0, call("strptime", "13", "%m", tm));
    long stamp = text("2026-12-31 12:34:56");
    check(stamp + 19, call("strptime_l", stamp, "%F %T", tm, -1));
    check(56, mem.read(tm, 4));
    check(11, mem.read(tm + 16, 4));
  }

  private void environment() {
    // Skia builds the path of every font from ANDROID_ROOT.
    check("/system", mem.string(call("getenv", "ANDROID_ROOT"), 64));
    check(0, call("getenv", "HOST_ONLY"));
    long fd = call("open", "/system/etc/fonts.xml", 0);
    if ((int) fd < 0) throw new AssertionError("no fonts.xml");
    call("read", fd, out, 21);
    check("<?xml", mem.string(out, 1024).substring(0, 5));
    check(0, call("close", fd));
  }

  private void programs() {
    long pipe = call("popen", "echo 'two words' | cat", "re");
    long fd = call("fileno", pipe);
    check(1, call("fcntl", fd, 1)); // FD_CLOEXEC
    check(out, call("fgets", out, 64, pipe));
    check("two words\n", mem.string(out, 64));
    check(-1, (int) call("fgetc", pipe));
    check(0, call("pclose", pipe));
    fails(9, call("read", fd, out, 1));
    fails(10, call("pclose", pipe));
    pipe = call("popen", "printenv ANDROID_ROOT NO_SUCH_GUEST_VARIABLE", "r");
    fd = call("fileno", pipe);
    check(0, call("fcntl", fd, 1));
    check(8, call("read", fd, out, 64));
    check(0, call("memcmp", out, "/system\n", 8));
    check(1 << 8, call("pclose", pipe)); // wait status of printenv
    for (String script : List.of("echo ok; id", "echo $PATH", "/usr/bin/echo no", "cat /etc/passwd")) {
      check(0, call("popen", script, "r"));
      check(13, mem.read(cpu.tls + 96, 4));
    }
    check(0, call("popen", "echo ok", "r+"));
    check(22, mem.read(cpu.tls + 96, 4));
    check(0, call("popen", "echo " + "x".repeat(4096), "r"));
    check(7, mem.read(cpu.tls + 96, 4));

    check(1, call("hcreate", 1));
    long key = text("key"), entry = call("hsearch", key, out, 1);
    long[] added = new long[128];
    for (int i = 0; i < added.length; i++) {
      added[i] = call("hsearch", "key" + i, i + 1, 1);
      if (added[i] == 0) throw new AssertionError("hsearch stopped at " + (i + 1) + " entries");
    }
    for (int i = 0; i < added.length; i++) {
      check(added[i], call("hsearch", "key" + i, 0, 0));
      check(i + 1, mem.read(added[i] + 8, 8));
    }
    check(entry, call("hsearch", "key", 0, 1));
    check(entry, call("hsearch", "key", 0, 0));
    check(key, mem.read(entry, 8));
    check(out, mem.read(entry + 8, 8));
    check(0, call("hsearch", "missing", 0, 0));
    call("hdestroy");
    check("key", mem.string(key, 4));
    check(1, call("hcreate", 1));
    check(0, call("hsearch", key, 0, 0));
    check(0, call("hsearch", "key127", 0, 0));
    check(out, mem.read(call("hsearch", key, out, 1) + 8, 8));
    call("hdestroy");
    long group = call("getgrgid", 10000), members = mem.read(group + 24, 8);
    check("u0_a0", mem.string(mem.read(group, 8), 64));
    check(10000, mem.read(group + 16, 4));
    check(mem.read(group, 8), mem.read(members, 8));
    check(0, mem.read(members + 8, 8));
    check(0, call("getgrgid", 77));
  }

  private long address(int port) {
    long at = mem.allocate(16);
    mem.put(at, new byte[]{2, 0, (byte) (port >> 8), (byte) port, 127, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0});
    return at;
  }

  private void streams() throws Exception {
    long length = mem.allocate(4), at = mem.allocate(16), poll = mem.allocate(8);
    mem.write(length, 4, 16);
    long server = call("socket", 2, 1, 0);
    check(0, call("bind", server, address(0), 16));
    check(0, call("listen", server, 4));
    check(0, call("getsockname", server, at, length));
    int port = Short.toUnsignedInt(Short.reverseBytes((short) mem.read(at + 2, 2)));
    if (port < 32768) throw new AssertionError("ephemeral port " + port);
    fails(98, call("bind", call("socket", 2, 1, 0), address(port), 16));
    long client = call("socket", 2, 1 | 0x800, 0);
    fails(115, call("connect", client, address(port), 16));
    mem.write(poll, 4, server);
    mem.write(poll + 4, 4, 1);
    check(1, call("poll", poll, 1, 0));
    long peer = call("accept", server, 0, 0);
    fails(11, call("recv", client, out, 16, 0));
    check(5, call("send", peer, "hello", 5, 0));
    check(5, call("recv", client, out, 16, 2)); // MSG_PEEK
    check(5, call("read", client, out, 16));
    mem.write(out + 5, 1, 0);
    check("hello", mem.string(out, 16));
    adoptedStreams((int) client, peer);
    check(0, call("recv", client, out, 16, 0));
    check(2, call("write", client, "ok", 2)); // the other direction is still open
    check(2, call("recv", peer, out, 16, 0));
    check(0, call("close", client));
    check(0, call("recv", peer, out, 16, 0));
    fails(32, call("send", peer, "x", 1, 0));
    call("close", peer);
    call("close", server);
    fails(111, call("connect", call("socket", 2, 1, 0), address(port), 16));
    long far = mem.allocate(16);
    mem.put(far, new byte[]{2, 0, 0, 80, 10, 1, 2, 3, 0, 0, 0, 0, 0, 0, 0, 0});
    fails(101, call("connect", call("socket", 2, 1, 0), far, 16)); // no network in this VM
  }

  /** Java and libc share a nonblocking stream. Detached wrappers must never follow the number. */
  private void adoptedStreams(int client, long peer) throws Exception {
    Vm vm = rt.vm;
    String pfd = Descriptors.PFD;
    Vm.Obj parcel = (Vm.Obj) vm.callStatic(pfd, "adoptFd", "(I)" + pfd, client);
    Object handle = vm.call(parcel, "getFileDescriptor", "()Ljava/io/FileDescriptor;");
    // dup2 may need the filesystem lock to close a file while holding the socket looper.
    // A socket constructor must be able to take the looper without taking that lock first.
    var open = new java.util.concurrent.FutureTask<>(() ->
        vm.construct("Ljava/io/FileInputStream;", "(Ljava/io/FileDescriptor;)V", handle));
    Object input;
    synchronized (vm.storage) {
      new Thread(open, "apksim-test-socket-open").start();
      input = open.get(3, java.util.concurrent.TimeUnit.SECONDS);
    }
    Object copy = vm.call(parcel, "dup", "()" + pfd);
    Object output = vm.construct("Landroid/os/ParcelFileDescriptor$AutoCloseOutputStream;", "(" + pfd + ")V", copy);
    check(0, vm.call(input, "read", "([B)I", new byte[0]));
    expectReadError(input);
    check(3, call("write", peer, "abc", 3));
    check(3, vm.call(input, "available", "()I"));
    check(97, vm.call(input, "read", "()I"));
    byte[] bytes = new byte[4];
    check(2, vm.call(input, "read", "([BII)I", bytes, 1, 3));
    vm.call(output, "write", "([BII)V", bytes, 1, 2);
    vm.call(output, "write", "(I)V", 255);
    vm.call(output, "close", "()V");
    check(3, call("read", peer, out, 3));
    check(0x6362, mem.read(out, 2));
    check(255, mem.read(out + 2, 1));
    check(client, vm.call(parcel, "detachFd", "()I"));
    check(1, call("write", peer, "x", 1));
    expectReadError(input);
    vm.call(input, "close", "()V");
    check(1, call("read", client, out, 1));

    Object second = vm.callStatic(pfd, "fromFd", "(I)" + pfd, client);
    Object reader = vm.construct("Landroid/os/ParcelFileDescriptor$AutoCloseInputStream;", "(" + pfd + ")V", second);
    check(1, call("write", peer, "y", 1));
    check(0, call("shutdown", peer, 1));
    check(121, vm.call(reader, "read", "()I"));
    check(-1, vm.call(reader, "read", "()I"));
    vm.call(reader, "close", "()V");
    expectReadError(reader);
  }

  private void expectReadError(Object input) {
    try { rt.vm.call(input, "read", "()I"); throw new AssertionError("unexpected socket read"); }
    catch (Vm.Thrown failure) {
      if (!rt.vm.isInstance(failure.value, "Ljava/io/IOException;")) throw failure;
    }
  }

  /** The app's Java connects to the port on which its native code listens, also without a network. */
  private void joined() throws Exception {
    long length = mem.allocate(4), at = mem.allocate(16), server = call("socket", 2, 1, 0);
    check(0, call("bind", server, address(0), 16));
    check(0, call("listen", server, 4));
    mem.write(length, 4, 16);
    check(0, call("getsockname", server, at, length));
    int port = Short.toUnsignedInt(Short.reverseBytes((short) mem.read(at + 2, 2)));
    var here = new java.net.InetSocketAddress(java.net.InetAddress.getLoopbackAddress(), port);
    try (GuestSocket java = new GuestSocket(rt.vm)) {
      java.connect(here);
      java.setSoTimeout(5000);
      long peer = call("accept", server, 0, 0);
      java.getOutputStream().write("ping".getBytes(StandardCharsets.UTF_8));
      check(4, call("recv", peer, out, 16, 0));
      check(4, call("send", peer, "pong", 4, 0));
      check("pong", new String(java.getInputStream().readNBytes(4), StandardCharsets.UTF_8));
      java.shutdownOutput();
      check(0, call("recv", peer, out, 16, 0));
      call("close", peer);
      check(-1, java.getInputStream().read());
    }
    call("close", server);
    try (GuestSocket java = new GuestSocket(rt.vm)) {
      java.connect(here);
      throw new AssertionError("nothing listens any more");
    } catch (java.net.ConnectException expected) { /* refused */ }
  }

  /** An adb forward terminates inside the guest, including an abstract Unix socket and its shell credentials. */
  private void forwarded() throws Exception {
    for (boolean local : List.of(false, true)) {
      long server = call("socket", local ? 1 : 2, 1, 0);
      long at = mem.allocate(16);
      if (local) {
        mem.put(at, new byte[]{1, 0, 0, 't', 'e', 's', 't'});
        check(0, call("bind", server, at, 7));
      } else check(0, call("bind", server, address(0), 16));
      check(0, call("listen", server, 1));
      long length = mem.allocate(4);
      mem.write(length, 4, 16);
      check(0, call("getsockname", server, at, length));
      int port = Short.toUnsignedInt(Short.reverseBytes((short) mem.read(at + 2, 2)));
      String target = local ? "localabstract:test" : "tcp:" + port;
      try (var socket = AdbListeners.forward(rt.vm, target)) {
        try (var busy = AdbListeners.forward(rt.vm, target)) { throw new AssertionError("full backlog accepted"); }
        catch (java.net.ConnectException expected) { }
        long peer = call("accept", server, 0, 0);
        if (local) {
          mem.write(length, 4, 12);
          check(0, call("getsockopt", peer, 1, 17, out, length));
          check(2000, mem.read(out + 4, 4));
        }
        socket.setSoTimeout(3000);
        socket.getOutputStream().write(23);
        check(1, call("recv", peer, out, 1, 0));
        check(23, mem.read(out, 1));
        check(1, call("send", peer, "q", 1, 0));
        check(113, socket.getInputStream().read());
        check(0, call("close", peer));
        check(-1, socket.getInputStream().read());
      }
      check(0, call("close", server));
    }
  }

  private long system(long number, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.kernel.call(cpu, state, number);
  }

  private void guestVectors() {
    long pid = call("getpid"), errno = call("__errno");
    mem.write(errno, 4, 77);
    // Foreign IDs and malformed counts fail before looking at either array.
    check(-1, system(270, pid + 1, 1, 1, 1, 1, 0));
    check(-1, system(271, pid + 1, 1, 1, 1, 1, 0));
    check(-22, system(270, pid, 1, 1025, 1, 1, 0));
    check(-22, system(271, pid, 1, 1, 1, 1, 1));
    check(-14, system(270, pid, 1, 1, 1, 1, 0));
    check(77, mem.read(errno, 4));
    fails(1, call("process_vm_writev", pid + 1, 1, 1, 1, 1, 0));

    long local = mem.allocate(32), remote = mem.allocate(16);
    long pages = call("mmap", 0, 8192, 3, 0x22, -1, 0);
    check(0, call("mprotect", pages + 4096, 4096, 0));
    mem.write(local, 8, 1); // a zero-length vector has no data to read
    mem.write(local + 8, 8, 0);
    mem.write(local + 16, 8, out);
    mem.write(local + 24, 8, 8);
    mem.write(remote, 8, pages + 4093);
    mem.write(remote + 8, 8, 8);
    mem.write(out, 4, 0x44332211);
    check(3, system(271, pid, local, 2, remote, 1, 0));
    mem.write(out, 4, 0);
    check(3, call("process_vm_readv", pid, local, 2, remote, 1, 0));
    check(0x332211, mem.read(out, 4));
    check(0, call("mprotect", pages, 4096, 1));
    fails(14, call("process_vm_writev", pid, local, 2, remote, 1, 0));
    mem.write(local + 24, 8, -1);
    check(-22, system(270, pid, local, 2, remote, 1, 0));
    check(-14, system(135, -1, pages + 4096, 0, 8));
    check(-22, system(135, -1, pages, 0, 8));
    check(-22, system(135, -1, pages + 4096, 0, 4));
    check(0, call("munmap", pages, 8192));
    mem.free(local);
    mem.free(remote);
  }

  /** Raw system calls answer with the negative error and leave errno alone. */
  private void kernel() {
    long errno = call("__errno");
    mem.write(errno, 4, 77);
    check(-2, system(56, -100, text("/no/such/file"), 0, 0)); // openat: ENOENT
    check(77, mem.read(errno, 4));
    check(-13, system(220, 17, 0, 0, 0, 0)); // clone of a process: EACCES
    check(-9, system(57, 999)); // close: EBADF
    long dir = text(rt.vm.storage.tempDir() + "/calls"), made = text(rt.vm.storage.tempDir() + "/calls/fonts.xml");
    check(0, system(34, -100, dir, 0700)); // mkdirat
    check(0, system(57, system(56, -100, made, 0x41, 0600)));
    long folder = system(56, -100, dir, 0x4000, 0);
    check(-22, system(61, folder, out, 23)); // Too small for the first entry. Nothing consumed.
    for (String name : List.of(".", "..", "fonts.xml")) {
      long n = system(61, folder, out, 32); // getdents64, one record at a time
      check(name.equals("fonts.xml") ? 32 : 24, n);
      check(n, mem.read(out + 16, 2));
      check(name.equals("fonts.xml") ? 8 : 4, mem.read(out + 18, 1));
      check(name, mem.string(out + 19, 13));
    }
    check(0, system(61, folder, out, 32));
    check(0, system(57, folder));
    check(0, system(35, -100, made, 0));
    check(0, system(35, -100, dir, 0x200));
    long auxv = system(56, -100, text("/proc/self/auxv"), 0, 0), bytes = system(63, auxv, out, 1024), page = 0;
    for (long at = out; at < out + bytes; at += 16) if (mem.read(at, 8) == 6) page = mem.read(at + 8, 8);
    check(call("getauxval", 6), page);
    system(57, auxv);
    long two = call("mmap", 0, 8192, 3, 0x22, -1, 0);
    check(0, system(232, two, 8192, out));
    check(0, call("munmap", two, 8192));
    check(-12, system(232, two, 8192, out)); // ENOMEM: how Go tests that an address is free
  }

  private void temporaryFiles() {
    String stem = rt.vm.storage.tempDir() + "/file-XXXXXX";
    long path = text(stem);
    long fd = call("mkostemp", path, 0x80400); // O_CLOEXEC | O_APPEND
    check(1, call("fcntl", fd, 1));
    check(0x402, call("fcntl", fd, 3));
    check(1, call("write", fd, "a", 1));
    check(0, call("lseek", fd, 0, 0));
    check(1, call("write", fd, "b", 1));
    check(0, call("lseek", fd, 0, 3)); // SEEK_DATA
    check(2, call("lseek", fd, 0, 4)); // SEEK_HOLE
    fails(6, call("lseek", fd, 2, 3)); // ENXIO at EOF
    fails(6, call("lseek", fd, 3, 4));
    check(2, call("lseek", fd, 0, 1));
    check(0, call("close", fd));
    check(0, call("unlink", path));
    fails(22, call("mkstemp", stem + ".tmp"));
    fails(22, call("mkstemps", stem, -1));
    fails(22, call("mkstemps", stem + ".tmp", 3));
    path = text(stem + ".é");
    fd = call("mkstemps", path, 3); // suffix size in bytes
    check(true, mem.string(path, 4096).endsWith(".é"));
    check(0, call("close", fd));
    check(0, call("unlink", path));
  }

  /** Functions that few libraries use. */
  private void less() {
    long pipe = mem.allocate(8), sets = mem.allocate(256), time = mem.allocate(16);
    check(0, call("pipe", pipe));
    long in = mem.read(pipe, 4), into = mem.read(pipe + 4, 4);
    mem.fill(sets, 256, 0);
    call("__FD_SET_chk", in, sets, 128);
    call("__FD_SET_chk", into, sets + 128, 128);
    check(1, call("select", into + 1, sets, sets + 128, 0, 0));
    check(0, call("__FD_ISSET_chk", in, sets, 128)); // nothing to read yet
    check(1, call("__FD_ISSET_chk", into, sets + 128, 128));
    call("__FD_SET_chk", in, sets, 128);
    mem.write(time, 8, 0);
    mem.write(time + 8, 8, 20000);
    check(0, call("select", in + 1, sets, 0, 0, time));
    check(0, mem.read(time + 8, 8));
    check(1, call("write", into, "x", 1));
    call("__FD_SET_chk", in, sets, 128);
    check(1, call("pselect", in + 1, sets, 0, 0, 0, 0));
    check(1, call("__FD_ISSET_chk", in, sets, 128));
    // A readable pipe keeps this finite even if a bad timespec is mistaken for a null pointer.
    mem.write(out, 4, in);
    mem.write(out + 4, 2, 1);
    mem.write(time + 8, 8, 1_000_000_000);
    fails(22, call("ppoll", out, 1, time, 0));
    mem.write(time + 8, 8, 0);
    mem.write(time, 8, -1);
    fails(22, call("__ppoll64_chk", out, 1, time, 0, 8));
    check(1, call("ppoll", out, 1, 0, 0));
    call("close", in);
    fails(9, call("select", in + 1, sets, 0, 0, 0));

    long dir = text(rt.vm.storage.tempDir() + "/d-XXXXXX");
    check(dir, call("mkdtemp", dir));
    for (int i = 0; i < 300; i++) { // any random name fits its template
      long other = text(rt.vm.storage.tempDir() + "/e-XXXXXX");
      check(other, call("mkdtemp", other));
      check(0, call("rmdir", other));
    }
    long file = text(mem.string(dir, 4096) + "/f"), fd = call("open", file, 66, 0600);
    check(0, call("posix_fallocate", fd, 100, 28));
    check(128, call("lseek", fd, 0, 2));
    check(0, call("fallocate", fd, 0, 0, 10));
    check(128, call("lseek", fd, 0, 2));
    long free = rt.vm.storage.freeBlocks();
    check(0, system(47, fd, 1, 0, 8320)); // KEEP_SIZE changes the block count, not EOF
    check(0, call("fstat", fd, out));
    check(128, mem.read(out + 48, 8));
    check(17, mem.read(out + 64, 8));
    check(free - 2, rt.vm.storage.freeBlocks());
    check(0, call("ftruncate", fd, 128));
    check(free, rt.vm.storage.freeBlocks());
    check(0, call("ftruncate", fd, 0));
    check(512, call("lseek", fd, 512, 0));
    check(0, call("posix_fallocate", fd, 0, 128));
    check(512, call("lseek", fd, 0, 1)); // a reservation does not move the file offset
    mem.write(cpu.tls + 96, 4, 77);
    check(27, call("posix_fallocate", fd, 10, Long.MAX_VALUE));
    check(77, mem.read(cpu.tls + 96, 4));

    fails(61, call("fgetxattr", fd, "user.x", out, 8));
    long key = text("user.x");
    check(0, system(5, file, key, text("abc"), 3, 1));
    check(3, system(10, fd, key, out, 8));
    check(0x636261, mem.read(out, 4) & 0xffffff);
    check(-34, system(10, fd, key, out, 2));
    check(61, mem.read(cpu.tls + 96, 4));
    String path = mem.string(file, 4096);
    rt.vm.storage.setAttr(path, "apksim.pushed", new byte[]{1});
    check(7, call("flistxattr", fd, out, 32));
    check("user.x", mem.string(out, 32));
    fails(61, call("fgetxattr", fd, "user.apksim.pushed", out, 8));
    fails(1, call("fsetxattr", fd, "user.apksim.pushed", "x", 1, 0));
    check(0, call("unlink", file));
    long replacement = call("open", file, 66, 0600);
    check(3, call("fgetxattr", fd, key, out, 8));
    fails(61, call("getxattr", file, key, out, 8));
    check(0, system(16, fd, key));
    check(0, call("close", fd));
    check(0, call("close", replacement));
    check(0, call("unlink", file));
    check(0, call("rmdir", dir));

    long random = call("open", "/dev/random", 0), copy = call("dup", random);
    check(0, call("close", random));
    mem.write(out, 4, copy);
    mem.write(out + 4, 2, 64 | 256); // POLLRDNORM and POLLWRNORM
    check(1, call("poll", out, 1, 0));
    check(64, mem.read(out + 6, 2));
    check(0, call("close", copy));

    long user = call("getpwuid", 10000);
    check("u0_a0", mem.string(mem.read(user, 8), 32));
    check(10000, mem.read(user + 16, 4));
    check("/data", mem.string(mem.read(user + 32, 8), 32));
    check("/bin/sh", mem.string(mem.read(user + 40, 8), 32));
    check(0, call("getpwuid", 77));
    check(0, call("setregid", -1, 10000));
    fails(1, call("setreuid", 0, 0));

    check(3, call("mbstowcs", out, "a\u00e9\u6c34", 64));
    check(0x6c34, mem.read(out + 8, 4));
    check(6, call("wcstombs", out + 64, out, 64));
    check("a\u00e9\u6c34", mem.string(out + 64, 64));
    long barrier = mem.allocate(32);
    check(0, call("pthread_barrier_init", barrier, 0, 1));
    check(-1, (int) call("pthread_barrier_wait", barrier)); // the serial thread
    check(0, call("pthread_barrier_destroy", barrier));
  }

  /** A system file is read page by page when it is used, which must not show. */
  private void mapped() {
    long fd = call("open", "/system/fonts/Roboto-Regular.ttf", 0), length = call("lseek", fd, 0, 2);
    call("lseek", fd, 0, 0);
    long copy = mem.allocate((int) length), map = call("mmap", 0, length, 3, 2, fd, 0);
    for (long n = 0; n < length; ) n += call("read", fd, copy + n, length - n);
    check(0, call("memcmp", map, copy, length));
    check(0, mem.read(map + length, 1)); // the rest of the last page
    long from = (map + 0x1ffff & -0x10000), at = from - map; // a page that has only file contents
    mem.write(from + 8, 1, ~mem.read(from + 8, 1) & 255);
    check(0, call("madvise", from, 0x10000, 4)); // MADV_DONTNEED: the file's contents again
    check(0, call("memcmp", from, copy + at, 0x10000));
    long other = call("mmap", 0, length, 1, 2, fd, 4096), part = (other + 0x1ffff & -0x10000);
    check(0, call("munmap", part + 4096, 4096)); // before this page was ever used
    check(part + 4096, call("mmap", part + 4096, 4096, 3, 0x32, -1, 0));
    check(0, mem.read(part + 4096, 8));
    check(0, call("memcmp", part, copy + 4096 + part - other, 4096));
    check(0, call("memcmp", part + 8192, copy + 4096 + 8192 + part - other, 0xe000));
    check(0, call("munmap", other, length));
    check(0, call("munmap", map, length));
    call("close", fd);
  }

  private void datagrams() {
    long left = call("socket", 2, 2, 0), right = call("socket", 2, 2 | 0x800, 0), from = mem.allocate(16), length = mem.allocate(4);
    check(0, call("bind", left, address(40001), 16));
    check(0, call("bind", right, address(40002), 16));
    check(3, call("sendto", left, "one", 3, 0, address(40002), 16));
    check(0, call("sendto", left, "", 0, 0, address(40002), 16));
    mem.write(length, 4, 16);
    check(3, call("recvfrom", right, out, 16, 0, from, length));
    check(40001, Short.toUnsignedInt(Short.reverseBytes((short) mem.read(from + 2, 2))));
    check(0, call("recvfrom", right, out, 16, 0, from, length)); // an empty datagram is one
    fails(11, call("recvfrom", right, out, 16, 0, from, length));
    // The checked call inserts the buffer size before flags and the destination address.
    check(3, call("__sendto_chk", left, "two", 3, 4, 0, address(40002), 16));
    check(3, call("recvfrom", right, out, 16, 0, from, length));
    check(0, call("memcmp", out, "two", 3));
    try {
      call("__sendto_chk", left, "two", 3, 2, 0, address(40002), 16);
      throw new AssertionError("send past the buffer");
    } catch (IllegalArgumentException expected) {
      check("ARM64 transfer exceeds buffer", expected.getMessage());
    }
    call("close", left);
    call("close", right);
  }

  private void names() {
    long result = mem.allocate(8);
    check(0, call("getaddrinfo", "127.0.0.1", "8080", 0, result));
    long at = mem.read(result, 8);
    check(2, mem.read(at + 4, 4));
    check(0x901f0002L, mem.read(mem.read(at + 32, 8), 4));
    call("freeaddrinfo", at);
    check(7, call("getaddrinfo", "example.invalid", 0, 0, result));
    check(1, call("inet_pton", 10, "2001:db8::1", out));
    call("inet_ntop", 10, out, out + 64, 64);
    check("2001:db8::1", mem.string(out + 64, 64));
    check(0, call("inet_pton", 2, "256.1.1.1", out));
    check(0, call("getifaddrs", result));
    check("lo", mem.string(mem.read(mem.read(result, 8) + 8, 8), 16));
    call("freeifaddrs", mem.read(result, 8));
  }
}
