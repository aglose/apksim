package dev.apksim.art;

import dev.apksim.dex.DexFile;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.List;

/** Interpreter throughput. Run by scripts/art-bench.py: VmBench [milliseconds per loop] [names,...]. */
public final class VmBench {
  // Each loop's size for the checksum pass (also its unit of work) and the expected result.
  private record Loop(String name, int size, int expected) {}
  private static final Loop[] LOOPS = {
      new Loop("ints", 2000, Reference.ints(2000)), new Loop("longs", 2000, Reference.longs(2000)),
      new Loop("floats", 2000, Reference.floats(2000)), new Loop("arrays", 2000, Reference.arrays(2000)),
      new Loop("fields", 2000, Reference.fields(2000)), new Loop("volatiles", 2000, 1999000),
      new Loop("statics", 2000, 15000), new Loop("calls", 2000, 1999000),
      new Loop("virtuals", 2000, 6003000), new Loop("interfaces", 2000, Reference.interfaces(2000)),
      new Loop("allocations", 1000, Reference.allocations(1000)), new Loop("types", 2000, 3600),
      new Loop("recursion", 15, 610), new Loop("library", 1000, Reference.library(1000)),
      new Loop("strings", 500, 500 * 5 + 10 + 180 + 1200), new Loop("keys", 500, 500),
      new Loop("lambdas", 1000, 500500), new Loop("locks", 1000, 0),
      new Loop("exceptions", 200, 100 * 100 - 100), new Loop("switches", 2000, Reference.switches(2000)),
  };

  public static void main(String[] args) throws Exception {
    long budget = (args.length > 0 ? Long.parseLong(args[0]) : 500) * 1_000_000;
    List<String> only = args.length > 1 ? List.of(args[1].split(",")) : List.of();
    Vm vm = new Vm(List.of(new DexFile(ByteBuffer.wrap(Files.readAllBytes(Path.of("testapks/vm-fixture/vm.dex"))))), "fixture");
    for (Loop loop : LOOPS) {
      if (!only.isEmpty() && !only.contains(loop.name)) continue;
      long cold = System.nanoTime();
      run(vm, loop);
      cold = System.nanoTime() - cold;
      long until = System.nanoTime() + budget;
      while (System.nanoTime() < until) run(vm, loop); // compile the interpreter and the loop
      long count = vm.instructions(), start = System.nanoTime(), end = start + budget, now, runs = 0;
      do { run(vm, loop); runs++; } while ((now = System.nanoTime()) < end);
      count = vm.instructions() - count;
      System.out.printf("%-12s %8.2f Minsn/s  %8.1f ns/iteration  first run %6.2f ms%n", loop.name,
          count * 1e3 / (now - start), (now - start) / (double) runs / loop.size, cold / 1e6);
    }
    vm.threads.close();
  }

  private static void run(Vm vm, Loop loop) {
    Object got = vm.callStatic("Lfixture/Bench;", loop.name, "(I)I", loop.size);
    if ((int) got != loop.expected) throw new AssertionError(loop.name + ": " + got + ", expected " + loop.expected);
  }

  /** The same arithmetic in host Java, for the loops without a closed form. */
  private static final class Reference {
    static int ints(int n) {
      int a = 1, b = 7;
      for (int i = 0; i < n; i++) { a = a * 31 + (b ^ i); b += a >>> 3; if ((a & 1) == 0) b--; }
      return a ^ b;
    }
    static int longs(int n) {
      long a = 1, b = 0x9e3779b97f4a7c15L;
      for (int i = 0; i < n; i++) { a = a * b + (a >>> 7); b ^= a << 3; }
      return (int) (a ^ b >>> 32);
    }
    static int floats(int n) {
      float a = 0;
      double d = 1;
      for (int i = 0; i < n; i++) { a = a * 0.5f + i; d = d * 0.25 + a; }
      return (int) (a + d);
    }
    static int arrays(int n) {
      int[] a = new int[64];
      byte[] b = new byte[64];
      for (int i = 0; i < n; i++) { int k = i & 63; a[k] += b[(k + 1) & 63] + i; b[k] = (byte) a[k]; }
      int sum = 0;
      for (int x : a) sum += x;
      return sum;
    }
    static int fields(int n) {
      int f = 0;
      long j = 0;
      for (int i = 0; i < n; i++) { f += i; j += f; f ^= 3; }
      return f + (int) j;
    }
    static int interfaces(int n) {
      int s = 0;
      for (int i = 0; i < n; i++) s += i % 3 == 0 ? 3 * i : i % 3 == 1 ? 3 + i : i ^ 5;
      return s;
    }
    static int allocations(int n) {
      int s = 0;
      for (int i = 0; i < n; i++) s += i - s;
      return s + ((n - 1 & 7) != 0 ? n - 2 : 0);
    }
    static int library(int n) {
      int size = 0;
      for (int i = 0; i < n; i++) { if (size > 100) size = 0; size++; }
      return (n - 4) / 32 + 1 + size;
    }
    static int switches(int n) {
      int s = 0;
      for (int i = 0; i < n; i++) {
        switch (i & 7) { case 0 -> s++; case 1 -> s += 3; case 2 -> s ^= i; case 5 -> s -= 2; default -> s += 7; }
        switch (i % 1000) { case 1 -> s++; case 100 -> s += 2; case 900 -> s += 3; default -> {} }
      }
      return s;
    }
  }
}
