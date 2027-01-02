package dev.apksim.art;

import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;

/** Resolver ABI, guest descriptors and policy. No external lookup, even with the radios on. */
final class ArmDnsTest {
  static void run(Path apk) throws Exception {
    Vm vm = new Vm(List.of(), "test.dns");
    Connectivity.Profile.ONLINE.blockedLaunch().initialize(vm);
    try (var threads = vm.threads) {
      NativeWay.enable(vm, apk);
      ArmDnsTest test = new ArmDnsTest(vm.natives.armRuntime());
      test.local();
      test.raw();
      test.network(vm);
      threads.checkFailure();
    }
  }

  private final ArmRuntime rt;
  private final ArmMemory mem;
  private final ArmCpu cpu;
  private final long buffer, rcode, poll;

  private ArmDnsTest(ArmRuntime rt) {
    this.rt = rt;
    mem = rt.mem;
    cpu = new ArmCpu(mem);
    cpu.tls = rt.state().tls;
    buffer = mem.allocate(512);
    rcode = mem.allocate(4);
    poll = mem.allocate(8);
  }

  private long call(String name, long... args) {
    System.arraycopy(args, 0, cpu.x, 0, args.length);
    return rt.libc.call(name, cpu, rt.state());
  }

  private static void check(long expected, long got) {
    if (expected != got) throw new AssertionError("expected " + expected + ", got " + got);
  }

  private long query(String host, int type) {
    return call("android_res_nquery", 0, rt.libc.literal(host), 1, type, 0);
  }

  private ByteBuffer result(long fd, int expectedCode, int count) {
    check(1, call("fcntl", fd, 1, 0)); // FD_CLOEXEC
    mem.write(poll, 4, fd);
    mem.write(poll + 4, 2, 1);
    check(1, call("poll", poll, 1, 2000));
    check(1, mem.read(poll + 6, 2) & 1);
    mem.write(rcode, 4, -1);
    int n = (int) call("android_res_nresult", fd, rcode, buffer, 512);
    if (n < 12) throw new AssertionError("DNS result " + n);
    check(-1, call("fcntl", fd, 1, 0));
    check(expectedCode, mem.read(rcode, 4));
    ByteBuffer b = ByteBuffer.wrap(mem.get(buffer, n));
    check(128, b.get(2) & 128);
    check(expectedCode, b.get(3) & 15);
    check(1, b.getShort(4));
    check(count, b.getShort(6));
    return b;
  }

  private void local() {
    long lib = call("dlopen", rt.libc.literal("libandroid.so"), 2);
    if (lib == 0) throw new AssertionError("libandroid.so");
    for (String name : List.of("android_getaddrinfofornetwork", "android_res_nquery", "android_res_nsend",
        "android_res_nresult", "android_res_cancel")) {
      if (call("dlsym", lib, rt.libc.literal(name)) == 0) throw new AssertionError(name);
    }
    call("dlclose", lib);
    check(0, call("android_getaddrinfofornetwork", 0, rt.libc.literal("localhost"), rt.libc.literal("80"), 0, buffer));
    long info = mem.read(buffer, 8);
    check(2, mem.read(info + 4, 4));
    call("freeaddrinfo", info);
    check(-22, call("android_res_nquery", 0, 0, 1, 1, 0));
    check(-22, query("", 1));
    check(-22, query("a..b", 1));
    check(-22, query("x".repeat(64), 1));
    check(-22, query("localhost", 65536));
    check(-9, call("android_res_nresult", -1, 0, 0, 0));
    ByteBuffer a = result(query("LOCALHOST.", 1), 0, 1);
    check(43, a.limit());
    check(0xc00c, a.getShort(27) & 65535);
    check(1, a.getShort(29));
    check(4, a.getShort(37));
    check(0x7f000001, a.getInt(39));
    ByteBuffer v6 = result(query("localhost", 28), 0, 1);
    check(28, v6.getShort(29));
    check(16, v6.getShort(37));
    check(0, v6.getLong(39));
    check(1, v6.getLong(47));
    result(query("localhost", 255), 0, 2);
    result(query("localhost", 33), 0, 0);
    result(query("missing.invalid", 1), 3, 0);

    long fd = query("localhost", 1);
    mem.write(rcode, 4, -1);
    check(-90, call("android_res_nresult", fd, rcode, buffer, 12));
    check(0, mem.read(rcode, 4));
    check(-1, call("fcntl", fd, 1, 0));
    fd = query("localhost", 1);
    check(-14, call("android_res_nresult", fd, 0, 0, 12));
    check(-1, call("fcntl", fd, 1, 0));
    fd = query("localhost", 1);
    long copy = call("dup", fd);
    call("android_res_cancel", fd);
    check(-1, call("fcntl", fd, 1, 0));
    result(copy, 0, 1);
  }

  private void raw() {
    byte[] raw = {0x42, 0x77, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0,
        9, 'l', 'o', 'c', 'a', 'l', 'h', 'o', 's', 't', 0, 0, 1, 0, 1};
    mem.put(buffer, raw);
    check(-22, call("android_res_nsend", 0, buffer, raw.length - 1, 0));
    check(-22, call("android_res_nsend", 0, buffer, -1, 0));
    mem.write(buffer + 12, 2, 0x0cc0); // compression loop
    check(-22, call("android_res_nsend", 0, buffer, raw.length, 0));
    mem.put(buffer, raw);
    long fd = call("android_res_nsend", 0, buffer, raw.length, 0);
    mem.write(buffer, 2, 0);
    ByteBuffer answer = result(fd, 0, 1);
    check(0x4277, answer.getShort(0));
    if (!Arrays.equals(raw, 12, raw.length, answer.array(), 12, raw.length)) throw new AssertionError("question changed");
  }

  private void network(Vm vm) throws Exception {
    String host = "mapped.test";
    vm.net.map(host + "=127.0.0.1:8080");
    check(-101, query(host, 1));
    byte[] raw = {1, 2, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0,
        6, 'm', 'a', 'p', 'p', 'e', 'd', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1};
    mem.put(buffer, raw);
    check(-101, call("android_res_nsend", 0, buffer, raw.length, 0));
    check(7, call("android_getaddrinfofornetwork", 0, rt.libc.literal(host), 0, 0, buffer));
    Connectivity.Profile.ONLINE.initialize(vm);
    long cancelled = query(host, 1);
    call("android_res_cancel", cancelled);
    long reused = query("localhost", 1);
    check(cancelled, reused);
    ByteBuffer mapped = result(query(host, 1), 0, 1);
    check(ByteBuffer.wrap(vm.net.routeForHost(host).syntheticIp()).getInt(), mapped.getInt(mapped.limit() - 4));
    check(0x7f000001, result(reused, 0, 1).getInt(39));
    ByteBuffer mapped6 = result(query(host, 28), 0, 1);
    check(65535, mapped6.getShort(mapped6.limit() - 6) & 65535);
    check(mapped.getInt(mapped.limit() - 4), mapped6.getInt(mapped6.limit() - 4));
    Connectivity.command(vm, "offline");
    check(-101, query(host, 1));
    Connectivity.command(vm, "online");
    result(query(host, 1), 0, 1);
    HarReplay.install(vm, HarReplay.load(Path.of("testapks/composeapp/app/src/androidTest/network/greeting.har")));
    check(-101, query(host, 1));
  }
}
