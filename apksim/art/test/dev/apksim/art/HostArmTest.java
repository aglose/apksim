package dev.apksim.art;

import java.lang.ref.WeakReference;
import java.nio.ByteBuffer;
import java.nio.file.Path;
import java.util.Arrays;
import java.util.List;

/** ARM64 libraries run by the Mac's processor (HostArm): a VM's own copy of the loader, its memory and its end. */
public final class HostArmTest {
  private static final Path APK = Path.of("testapks/arm64-fixture/arm64-fixture.apk");
  private static final String MAIN = "Ldev/apksim/armprobe/Main;";

  private static void check(Object expected, Object value) {
    if (!expected.equals(value)) throw new AssertionError("expected " + expected + ", got " + value);
  }

  private static Vm vm() throws Exception {
    Apk apk = Apk.read(APK);
    Vm vm = new Vm(apk.files(), apk.manifest().packageName());
    vm.natives.enable(APK, GuestNatives.Mode.ARM64);
    if (vm.natives.armRuntime().host == null) throw new AssertionError("the libraries are interpreted");
    vm.natives.load("sensor");
    return vm;
  }

  private static void calls(Vm vm) {
    int[] samples = new int[16];
    for (int i = 0; i < 16; i++) samples[i] = 7 + i;
    check(42, vm.callStatic(MAIN, "calibrate", "([I)I", samples)); // which calls Java back
    for (int i = 0; i < 16; i++) check((7 + i) * 3 + 5, samples[i]);
    check("Sensor", vm.callStatic(MAIN, "label", "(Ljava/lang/String;)Ljava/lang/String;", "rosneS"));
  }

  private static void memory(ArmMemory mem) {
    int before = mem.used();
    long at = mem.allocate(100);
    mem.write(at, 8, 0x1122334455667788L);
    check(0x55667788L, mem.read(at, 4));
    check(0x1122334455667788L, mem.cas(at, 8, 0x1122334455667788L, 5));
    check(5L, mem.acquire(at, 8));
    mem.fill(at, 100, 9);
    check(9L, mem.read(at + 99, 1));
    mem.free(at);
    check(before, mem.used());
    // Outside every mapping: an exception of the engine's, before the processor would raise a signal.
    for (long bad : new long[]{0, 16, -1}) {
      try { mem.read(bad, 8); throw new AssertionError("read at " + bad); }
      catch (IllegalArgumentException expected) {}
    }
    // An array of Java's that native code has mapped: each side sees the other's writes at the next call.
    byte[] file = new byte[100_000];
    Arrays.fill(file, (byte) 1);
    long map = mem.allocateShared(file), again = mem.allocateShared(file);
    check(map, again);
    mem.write(map + 70_000, 1, 2);
    file[3] = 3;
    mem.sync();
    check((byte) 2, file[70_000]);
    check(3L, mem.read(map + 3, 1));
    mem.free(again);
    mem.write(map, 1, 4);
    mem.free(map); // the last one, with what was written since
    check((byte) 4, file[0]);
  }

  /** What malloc hands out again is empty, as the engine leaves out the zeros at the end of what it writes. */
  private static void zeroed(ArmMemory mem) {
    for (int size : new int[]{40, 5_000, 70_000, 3_000_000}) {
      for (int alignment : new int[]{16, 4096}) {
        long[] used = new long[20];
        for (int i = 0; i < used.length; i++) mem.fill(used[i] = mem.allocateAligned(size, alignment), size, 0xAB);
        for (long at : used) mem.free(at);
        for (int i = 0; i < used.length; i++) {
          used[i] = mem.allocateAligned(size, alignment);
          for (byte b : mem.get(used[i], size)) if (b != 0) throw new AssertionError(size + " bytes are not empty");
        }
        for (long at : used) mem.free(at);
      }
    }
  }

  /** An app may give back or protect a part of a mapping that the engine reads whole at each call. */
  private static void parts(ArmRuntime rt) {
    ArmMemory mem = rt.mem;
    long unmap = mem.host.symbol(-1, "munmap"), protect = mem.host.symbol(-1, "mprotect"), advise = mem.host.symbol(-1, "madvise");
    byte[] file = new byte[100_000];
    Arrays.fill(file, (byte) 1);
    long map = mem.allocateShared(file);
    check(0L, rt.function(unmap, map, 65536) & 0xffffffffL);
    check(0L, rt.function(unmap, map + 65536, 4096) & 0xffffffffL);
    check(0L, rt.function(protect, map, 100_000, 0) & 0xffffffffL);
    check(0xffffffffL, rt.function(protect, map, 4096, 5) & 0xffffffffL); // executable
    check(0L, rt.function(advise, map, 100_000, 4) & 0xffffffffL); // MADV_DONTNEED keeps what is shared
    check(0xffffffffL, rt.function(unmap, map - 16384, 32768) & 0xffffffffL);
    mem.write(map + 99_999, 1, 6);
    mem.sync();
    check((byte) 6, file[99_999]);
    check((byte) 1, file[0]);
    mem.free(map);
    mem.sync();
    // Memory of the app's own is not concerned.
    long own = rt.function(mem.host.symbol(-1, "mmap"), 0, 65536, 3, 0x22, -1, 0);
    mem.write(own + 60_000, 1, 1);
    check(0L, rt.function(protect, own, 65536, 1) & 0xffffffffL);
    check(0L, rt.function(unmap, own, 65536) & 0xffffffffL);
  }

  /** An app started again and again in one process. What each held of the process stays, so later ones are interpreted. */
  private static void many() throws Exception {
    int interpreted = 0;
    for (int i = 0; i < 300 && interpreted < 3; i++) {
      Apk apk = Apk.read(APK);
      Vm vm = new Vm(apk.files(), apk.manifest().packageName());
      vm.natives.enable(APK, GuestNatives.Mode.ARM64);
      if (vm.natives.armRuntime().host == null) interpreted++;
      vm.natives.load("sensor");
      check("Sensor", vm.callStatic(MAIN, "label", "(Ljava/lang/String;)Ljava/lang/String;", "rosneS"));
      vm.threads.close();
      if (interpreted == 1) System.out.println("HostArmTest: " + i + " more apps ran natively in one process");
    }
    if (interpreted == 0) throw new AssertionError("no limit reached: is a closed VM's library unloaded now?");
  }

  private static WeakReference<Vm> ended() throws Exception {
    Vm vm = vm();
    calls(vm); // This thread, like a test run's main one, outlives the VM whose native code it ran.
    vm.threads.close();
    return new WeakReference<>(vm);
  }

  public static void main(String[] args) throws Exception {
    Vm one = vm(), two = vm();
    ArmRuntime first = one.natives.armRuntime(), second = two.natives.armRuntime();
    calls(one);
    calls(two);
    // Each has its own library, so its own variables.
    long a = first.elf.symbol(first.elf.load("offset"), "adjust"), b = second.elf.symbol(second.elf.load("offset"), "adjust");
    if (a == b) throw new AssertionError("two VMs share a library");
    check(8L, first.function(a, 1));
    check(0L, first.elf.symbol(first.elf.load("offset"), "nothing"));
    if (!first.elf.where(a).startsWith("liboffset.so+0x")) throw new AssertionError(first.elf.where(a));
    memory(first.mem);
    zeroed(first.mem);
    parts(first);
    one.threads.close();
    calls(two); // the other goes on
    // A direct buffer is the memory itself.
    ByteBuffer direct = ByteBuffer.allocateDirect(64);
    direct.put(5, (byte) 77);
    long at = second.mem.host.address(direct);
    check(77L, second.mem.read(at + 5, 1));
    second.mem.write(at + 6, 1, 78);
    check((byte) 78, direct.get(6));
    two.threads.close();

    WeakReference<Vm> gone = ended();
    for (int i = 0; i < 50 && gone.get() != null; i++) { System.gc(); Thread.sleep(20); }
    if (gone.get() != null) throw new AssertionError("a closed VM is held");
    many();
    System.out.println("HostArmTest: passed");
  }
}
