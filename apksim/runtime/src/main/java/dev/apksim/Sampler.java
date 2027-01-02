package dev.apksim;

import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;

/**
 * Debug aid (-Dapksim.profile=true): samples the main thread's stack from the launch on and prints the frames that
 * dominate (inclusive counts). With -Dapksim.profile.out=FILE (under the state folder for a sandboxed launch) it also
 * writes every distinct stack with its count, root first, frames joined by ';' (the "collapsed" format flame graph
 * tools read), which shows what a frame's time is made of; scripts/prof-tree.py prints it as a tree.
 * -Dapksim.profile.intervalMs (default 5) sets the pause between samples, and -Dapksim.profile.threads=all writes
 * every thread's stacks, each under its thread's name (digits dropped, so a pool's threads add up): what the main
 * thread waits for is on another. A stack that ends waiting for a monitor ends in a "[blocked]" frame. Samples are
 * taken at safepoints, so a long native call or a loop without one is charged to where it was entered.
 */
final class Sampler {
  private static final Map<String, Integer> INCLUSIVE = new HashMap<>();
  private static final Map<String, Integer> STACKS = new HashMap<>();
  private static int samples;

  private Sampler() {}

  static void start() {
    boolean stacks = System.getProperty("apksim.profile.out") != null;
    boolean all = "all".equals(System.getProperty("apksim.profile.threads"));
    long pause = Math.max(1, Long.getLong("apksim.profile.intervalMs", 5));
    Thread t = new Thread(() -> {
      Set<String> seen = new HashSet<>();
      StringBuilder line = new StringBuilder();
      while (true) {
        synchronized (Sampler.class) {
          for (var e : Thread.getAllStackTraces().entrySet()) {
            String n = e.getKey().getName();
            boolean main = n.startsWith("main") || n.startsWith("SDK");
            if (!main && !(all && stacks) || e.getKey() == Thread.currentThread()) continue;
            StackTraceElement[] st = e.getValue();
            if (st.length == 0) continue;
            if (main) {
              seen.clear();
              for (StackTraceElement f : st) {
                String key = f.getClassName() + "." + f.getMethodName();
                if (seen.add(key)) INCLUSIVE.merge(key, 1, Integer::sum);
              }
            }
            if (stacks) {
              line.setLength(0);
              if (all) line.append('<').append(n.replaceAll("[0-9]+", "")).append(">;");
              for (int i = st.length - 1; i >= 0; i--) {
                line.append(st[i].getClassName()).append('.').append(st[i].getMethodName());
                if (i > 0) line.append(';');
              }
              if (e.getKey().getState() == Thread.State.BLOCKED) line.append(";[blocked]");
              STACKS.merge(line.toString(), 1, Integer::sum);
            }
          }
          samples++;
        }
        try {
          Thread.sleep(pause);
        } catch (InterruptedException ex) {
          return;
        }
      }
    }, "apksim-sampler");
    t.setDaemon(true);
    t.start();
  }

  static synchronized void report() {
    System.err.println("[apksim] samples=" + samples);
    INCLUSIVE.entrySet().stream()
        .filter(e -> !e.getKey().startsWith("org.junit") && !e.getKey().startsWith("java.lang.Thread")
            && !e.getKey().startsWith("java.util.concurrent"))
        .sorted((a, b) -> b.getValue() - a.getValue())
        .limit(Integer.getInteger("apksim.profile.top", 70))
        .forEach(e -> System.err.printf("%6d  %s%n", e.getValue(), e.getKey()));
    String out = System.getProperty("apksim.profile.out");
    if (out == null) return;
    StringBuilder b = new StringBuilder();
    STACKS.forEach((stack, n) -> b.append(stack).append(' ').append(n).append('\n'));
    try {
      java.nio.file.Files.writeString(Storage.absolute(out), b);
    } catch (java.io.IOException | RuntimeException e) {
      System.err.println("[apksim] profile: cannot write " + out + ": " + e);
    }
  }
}
