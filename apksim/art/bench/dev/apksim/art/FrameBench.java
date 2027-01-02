package dev.apksim.art;

import java.lang.management.ManagementFactory;
import java.nio.file.Path;
import java.util.Arrays;

/**
 * What a frame of a real app costs the main thread, without waiting for a display: the framework's clock is stepped by one 120 Hz
 * period after the other while flings go up and down, and the thread's CPU time says what each frame took. Other work on the
 * computer changes such numbers far less than it changes frames per second. scripts/art-frame-bench.py compares builds.
 *
 * <p>APK, options: tap=TEXT (before the flings, repeatable), warm=FRAMES, frames=FRAMES, x=PIXELS, idle=1 (no flings: an animation).
 */
public final class FrameBench {
  private static long period, at;

  public static void main(String[] args) throws Exception {
    int warm = 2400, frames = 1200, x = 400;
    boolean flings = true, draw = false;
    var taps = new java.util.ArrayList<String>();
    for (int i = 1; i < args.length; i++) {
      String value = args[i].substring(args[i].indexOf('=') + 1);
      switch (args[i].substring(0, args[i].indexOf('='))) {
        case "tap" -> taps.add(value);
        case "warm" -> warm = Integer.parseInt(value);
        case "frames" -> frames = Integer.parseInt(value);
        case "x" -> x = Integer.parseInt(value);
        case "idle" -> flings = value.equals("0");
        case "draw" -> draw = value.equals("1");
        default -> throw new IllegalArgumentException(args[i]);
      }
    }
    Path file = Path.of(args[0]);
    Apk apk = Apk.read(file);
    var manifest = apk.manifest();
    Vm vm = new Vm(apk.files(), manifest.packageName());
    vm.resources.configure(file, "en-US");
    Framework f = vm.framework;
    f.logs = false;
    f.manifest = manifest;
    f.application(manifest.application());
    f.launch(apk.launchTarget(null));
    live(f, 1500);
    for (String text : taps) {
      String answer = f.command("tap-text " + text);
      if (answer.startsWith("error:")) throw new AssertionError(answer);
      live(f, 700);
    }
    long base = f.now();
    f.clock = () -> base + at;
    long began = System.nanoTime();
    mark("COLD");
    long[] cold = run(f, 240, x, flings, draw);
    mark("COLDEND");
    System.out.println(line("COUNTS first"));
    run(f, warm, x, flings, draw);
    Thread.sleep(1500); // what the compilers still have in their queues
    run(f, 240, x, flings, draw);
    var threads = (com.sun.management.ThreadMXBean) ManagementFactory.getThreadMXBean();
    var os = (com.sun.management.OperatingSystemMXBean) ManagementFactory.getOperatingSystemMXBean();
    long self = Thread.currentThread().getId(), bytes = threads.getThreadAllocatedBytes(self), cpu = os.getProcessCpuTime(), count = vm.instructions();
    var before = new java.util.HashMap<Long, Long>();
    for (long id : threads.getAllThreadIds()) before.put(id, threads.getThreadCpuTime(id));
    mark("BEGIN");
    long[] hot = run(f, frames, x, flings, draw);
    mark("END");
    System.out.println(line("COUNTS hot"));
    double n = hot.length;
    System.out.printf(java.util.Locale.ROOT, "FRAMES first p50=%.2f p95=%.2f p99=%.2f mean=%.2f within=%d hot p50=%.2f p95=%.2f p99=%.2f mean=%.2f within=%d process=%.2f kb=%.0f instructions=%.0f%n",
        at(cold, 50), at(cold, 95), at(cold, 99), Arrays.stream(cold).sum() / 240 / 1e6, within(cold), at(hot, 50), at(hot, 95), at(hot, 99), Arrays.stream(hot).sum() / n / 1e6, within(hot),
        (os.getProcessCpuTime() - cpu) / n / 1e6, (threads.getThreadAllocatedBytes(self) - bytes) / n / 1024, (vm.instructions() - count) / n);
    if (Boolean.getBoolean("bench.stats")) {
      System.out.println(vm.jit.stats());
      for (var t : threads.getThreadInfo(threads.getAllThreadIds())) {
        double ms = t == null ? 0 : (threads.getThreadCpuTime(t.getThreadId()) - before.getOrDefault(t.getThreadId(), 0L)) / n / 1e6;
        if (ms > .02) System.out.printf(java.util.Locale.ROOT, "  %-40s %.2f ms/frame%n", t.getThreadName(), ms);
      }
    }
    System.exit(0);
  }

  /** Lets a script read this process's counters at the same points: Java has no instruction count. */
  private static void mark(String name) throws java.io.IOException {
    if (!Boolean.getBoolean("bench.sync")) return;
    System.out.println(name);
    System.in.read();
  }

  private static double at(long[] sorted, int percent) { return sorted[Math.min(sorted.length - 1, sorted.length * percent / 100)] / 1e6; }
  /** Percent of the frames that fit in 8.3 ms. */
  private static long within(long[] sorted) { return Arrays.stream(sorted).filter(v -> v <= 8_333_333L).count() * 100 / sorted.length; }

  /** The main loop in real time. */
  private static void live(Framework f, long millis) throws Exception {
    for (long end = System.nanoTime() + millis * 1_000_000; System.nanoTime() < end; ) {
      f.vm.threads.checkFailure();
      if (f.nextDelay() <= 0) f.tick(); else Thread.sleep(1);
    }
  }

  /** Instructions this thread has retired, from the Mac's own counters. Other processes hardly move them, unlike CPU time. */
  private static final java.lang.invoke.MethodHandle COUNTS = counts();
  private static final java.lang.foreign.MemorySegment BOTH = java.lang.foreign.Arena.global().allocate(16, 8);

  private static java.lang.invoke.MethodHandle counts() {
    var linker = java.lang.foreign.Linker.nativeLinker();
    var size = java.lang.foreign.ValueLayout.JAVA_LONG;
    return linker.defaultLookup().find("thread_selfcounts").map(at -> linker.downcallHandle(at, java.lang.foreign.FunctionDescriptor.of(
        java.lang.foreign.ValueLayout.JAVA_INT, java.lang.foreign.ValueLayout.JAVA_INT, java.lang.foreign.ValueLayout.ADDRESS, size))).orElse(null);
  }

  private static long retired() {
    if (COUNTS == null) return 0;
    try { return (int) COUNTS.invokeExact(1, BOTH, 16L) != 0 ? 0 : BOTH.get(java.lang.foreign.ValueLayout.JAVA_LONG, 0); }
    catch (Throwable e) { throw new AssertionError(e); }
  }

  /** Marks the frames over so many millions of instructions in a flight recording, to see what only those do. */
  private static final double SLOW = Double.parseDouble(System.getProperty("bench.slow", "0"));

  @jdk.jfr.Name("apksim.SlowFrame")
  static final class SlowFrame extends jdk.jfr.Event { double instructions; }

  /** Millions of instructions of the main thread in each frame of the last run, sorted. */
  private static double[] retired;

  private static String line(String name) {
    int n = retired.length;
    return String.format(java.util.Locale.ROOT, "%s p50=%.2f p95=%.2f p99=%.2f mean=%.2f", name, retired[n / 2], retired[n * 95 / 100], retired[n * 99 / 100], Arrays.stream(retired).sum() / n);
  }

  private static long[] run(Framework f, int frames, int x, boolean flings, boolean draw) throws Exception {
    long[] out = new long[frames];
    double[] instructions = new double[frames];
    var threads = ManagementFactory.getThreadMXBean();
    int n = 0, step = 0;
    long quiet = System.nanoTime();
    while (n < frames) {
      if (flings) { // a finger that moves for 18 frames, and what the list does with the speed it had
        int at = step % 100, from = step / 100 % 2 == 0 ? 1400 : 500, way = 1900 - from - from;
        if (at <= 18) {
          String answer = f.command("touch " + (at == 0 ? "down " : at == 18 ? "up " : "move ") + x + " " + (from + way * at / 18));
          if (answer.startsWith("error:")) throw new AssertionError(answer);
        }
        step++;
      }
      period++;
      at = period * 1000 / 120;
      int before = f.frames();
      SlowFrame slow = SLOW > 0 ? new SlowFrame() : null;
      if (slow != null) slow.begin();
      long start = threads.getCurrentThreadCpuTime(), from = retired();
      f.turn();
      if (draw && before != f.frames()) Scratch.done(f.render());
      long took = threads.getCurrentThreadCpuTime() - start;
      double count = (retired() - from) / 1e6;
      if (slow != null && count > SLOW) {
        slow.instructions = count;
        slow.commit();
      }
      if (before != f.frames()) { instructions[n] = count; out[n++] = took; quiet = System.nanoTime(); }
      else if (System.nanoTime() - quiet > 20_000_000_000L) throw new AssertionError("nothing moves: " + f.command("nodes"));
      f.vm.threads.checkFailure();
    }
    if (flings && (step - 1) % 100 < 18) f.command("touch up " + x + " 950"); // the next run starts with a new finger
    Arrays.sort(out);
    Arrays.sort(retired = instructions);
    return out;
  }
}
