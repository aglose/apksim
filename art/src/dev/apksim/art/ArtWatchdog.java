package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.io.PrintStream;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * ANR watchdog ({@code --anr-timeout N}, default 5, 0 off) for running ART instances.
 * Ends the process with exit code 11 and every thread's stack when the main thread does not
 * finish a turn of the main loop within the limit. Before the first frame, the limit is at
 * least {@link #FIRST_FRAME_FLOOR_SECONDS} seconds so cold startup is not mistaken for an ANR.
 */
final class ArtWatchdog {
  static final int ANR = 11;
  static final int FIRST_FRAME_FLOOR_SECONDS = 30;

  private final int limitSeconds;
  private volatile long busySince;
  private volatile int held;
  private volatile boolean firstFrame = true;
  private volatile Thread main;
  private volatile Vm vm;
  private volatile boolean started;
  private volatile boolean stopped;
  private volatile Thread thread;
  private final AtomicBoolean claimed = new AtomicBoolean();

  ArtWatchdog(int limitSeconds) {
    this.limitSeconds = limitSeconds;
  }

  void attach(Vm vm) {
    this.vm = vm;
  }

  void turn(boolean awaitingFirstFrame) {
    if (limitSeconds <= 0 || stopped) return;
    busySince = System.nanoTime();
    firstFrame = awaitingFirstFrame;
    if (main == null) main = Thread.currentThread();
    if (!started) start();
  }

  void beat() {
    if (busySince != 0) busySince = System.nanoTime();
  }

  void idle() {
    busySince = 0;
  }

  void hold() {
    held++;
  }

  void release() {
    held--;
    busySince = System.nanoTime();
  }

  void stop() {
    stopped = true;
    held += 1_000_000;
    Thread t = thread;
    if (t != null) t.interrupt();
  }

  static boolean hostOwned(String verb) {
    return switch (verb) {
      case "shot", "diff", "rec", "trace", "ui", "stats", "nodes", "viewtree", "insets", "settle" -> true;
      default -> false;
    };
  }

  private synchronized void start() {
    if (started || limitSeconds <= 0 || stopped) return;
    started = true;
    long limit = limitSeconds;
    long poll = Math.max(20L, Math.min(250L, limit * 1000L / 5L));
    Thread t = new Thread(() -> {
      while (!stopped) {
        try {
          Thread.sleep(poll);
        } catch (InterruptedException e) {
          return;
        }
        long since = busySince;
        if (since == 0 || held > 0 || stopped) continue;
        long limitNanos = Math.max(limit, firstFrame ? FIRST_FRAME_FLOOR_SECONDS : 0L) * 1_000_000_000L;
        long stalled = System.nanoTime() - since;
        if (stalled < limitNanos || busySince != since) continue;
        trigger(stalled, limit);
        return;
      }
    }, "apksim-art-anr");
    t.setDaemon(true);
    thread = t;
    t.start();
  }

  private void trigger(long stalledNanos, long limit) {
    if (stopped || !claimed.compareAndSet(false, true)) return;
    Thread guard = new Thread(() -> {
      try {
        Thread.sleep(3000);
      } catch (InterruptedException e) {
        return;
      }
      Runtime.getRuntime().halt(ANR);
    }, "apksim-art-watchdog-halt");
    guard.setDaemon(true);
    guard.start();

    StringBuilder out = new StringBuilder();
    out.append("[apksim] exit ").append(ANR)
        .append(": the main thread did not answer for ").append(stalledNanos / 1_000_000L)
        .append(" ms (--anr-timeout ").append(limit).append(')');

    Vm current = vm;
    Thread m = main;
    try {
      if (current != null && m != null) {
        StackTraceElement[] guestMain = current.stack.trace(m);
        out.append("\n  \"main\" ").append(m.getState());
        for (StackTraceElement f : guestMain) out.append("\n    at ").append(f);
        for (StackTraceElement f : m.getStackTrace()) out.append("\n    at ").append(f);
      } else if (m != null) {
        appendHostStack(out, m, m.getStackTrace());
      }
      if (current != null) {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        current.threads.dump(new PrintStream(bytes, true, StandardCharsets.UTF_8));
        String guestThreads = bytes.toString(StandardCharsets.UTF_8).strip();
        if (!guestThreads.isEmpty()) {
          for (String line : guestThreads.split("\n")) out.append("\n  ").append(line);
        }
      }
      for (Map.Entry<Thread, StackTraceElement[]> e : Thread.getAllStackTraces().entrySet()) {
        if (e.getKey() != m && e.getKey() != Thread.currentThread()) {
          appendHostStack(out, e.getKey(), e.getValue());
        }
      }
    } catch (Throwable ignored) {
      // Best-effort stack dump; still report the ANR and exit 11.
    }

    System.err.println(out);
    System.err.flush();
    try { ArtTracer.stopOnExit(); } catch (Throwable ignored) {}
    if (current != null && current.processes != null) {
      try { current.processes.close(); } catch (Throwable ignored) {}
    }
    Runtime.getRuntime().halt(ANR);
  }

  private static void appendHostStack(StringBuilder out, Thread t, StackTraceElement[] st) {
    out.append("\n  \"").append(t.getName()).append("\" ").append(t.getState());
    for (StackTraceElement f : st) out.append("\n    at ").append(f);
  }
}
