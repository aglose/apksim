package dev.apksim;

import java.util.Map;

/**
 * Two ways a running instance ends itself when nothing is watching it (docs/exit-statuses.md), each with a status of
 * its own and one {@code [apksim] exit N: REASON} line (Exits):
 * <ul>
 *   <li>{@code --timeout SEC} ({@code -Dapksim.timeout}): the whole run took longer than SEC seconds, counted from
 *       the hand-off (a warm launch) or the JVM's start. Status {@link #TIMEOUT}, as timeout(1) gives. The app, Host
 *       and anything else is stopped as it stands; the line says what the app was doing (the main thread's stack).</li>
 *   <li>{@code --anr-timeout N} ({@code -Dapksim.anrTimeout}, default 5, 0 off): the main thread went N seconds
 *       without finishing a turn of Host's loop. A device's "Application Not Responding" has the same cause (an app
 *       that blocks the main thread) and apksim ends the run with every thread's stack, status {@link #ANR}.
 *       Host's loop calls {@link #turn} when a turn starts and {@link #idle} when it parks for the next message, so a
 *       quiet app is never late; {@link #hold} brackets what Host itself does on the main thread that can take
 *       seconds (a recording's save, the exit's own flush). Before the first frame the limit is at least
 *       {@link #FIRST_FRAME_FLOOR_SECONDS} s: a cold launch of a large app translates its classes on that thread.
 *       Off with {@code --debug} (a breakpoint is not an ANR).</li>
 * </ul>
 * Both end the process with {@link Standby#haltNow}, which takes no lock the stuck thread may hold, and neither
 * waits for the app: a main thread in {@code Thread.sleep} or a lock cannot be asked to stop.
 */
final class Watchdog {
  private Watchdog() {}

  /** What a run past {@code --timeout} ends with (timeout(1)'s). */
  static final int TIMEOUT = 124;
  /** What an unresponsive main thread ends with (10 is a crash). */
  static final int ANR = 11;
  static final int FIRST_FRAME_FLOOR_SECONDS = 30;

  /** {@link System#nanoTime} of the start of the main thread's current stretch of work, or 0 while it is parked. */
  private static volatile long busySince;
  private static volatile int held;
  private static volatile boolean firstFrame = true;
  private static volatile Thread main;
  private static volatile boolean started;
  private static final java.util.concurrent.atomic.AtomicBoolean CLAIMED = new java.util.concurrent.atomic.AtomicBoolean();

  /** Starts the run-time limit, if one was given. Called once the launch's options are known (cold or warm). */
  static void startTimeout() {
    long seconds = seconds("apksim.timeout", 0);
    if (seconds <= 0) return;
    long deadline = System.nanoTime() + seconds * 1_000_000_000L;
    daemon("apksim-timeout", () -> {
      for (;;) {
        long left = deadline - System.nanoTime();
        if (left <= 0) break;
        try {
          Thread.sleep(Math.min(250, left / 1_000_000 + 1));
        } catch (InterruptedException e) {
          return;
        }
      }
      end(TIMEOUT, "--timeout " + seconds + " reached", false);
    });
  }

  /** Host's loop starts a turn. The first call (on the main thread) starts the ANR watch, unless it is off. */
  static void turn(boolean awaitingFirstFrame) {
    // Publish the new start before dropping the floor. The poller rechecks
    // busySince, so it cannot apply the shorter limit to the preceding turn.
    busySince = System.nanoTime();
    if (!awaitingFirstFrame && firstFrame) firstFrame = false;
    if (main == null) main = Thread.currentThread();
    if (!started) start();
  }

  /** The main thread parks, waiting for a message, a vsync or input: it answers whatever comes. */
  static void idle() {
    busySince = 0;
  }

  /** Host does something of its own on the main thread that can take long: not the app's to be blamed for. */
  /** The run is ending by another way (a crash's cleanup): the watchdog stands down for good. */
  static void stop() {
    held += 1_000_000;
  }

  static void hold() {
    held++;
  }

  static void release() {
    held--;
    busySince = System.nanoTime();
  }

  /** Control commands Host answers with work of its own (a save, a capture, a collection), not the app's code. */
  static boolean hostOwned(String command) {
    switch (command) {
      case "shot": case "shot-webp": case "wshot": case "record": case "rec": case "memory": case "selftest": case "diff": case "debug": case "profile": case "trace":
        return true;
      default:
        return false;
    }
  }

  private static synchronized void start() {
    if (started) return;
    started = true;
    long limit = seconds("apksim.anrTimeout", 5);
    if (limit <= 0 || Boolean.getBoolean("apksim.debugInfo")) return;
    long poll = Math.max(20, Math.min(250, limit * 1000 / 5));
    daemon("apksim-anr-watchdog", () -> {
      for (;;) {
        try {
          Thread.sleep(poll);
        } catch (InterruptedException e) {
          return;
        }
        long since = busySince;
        if (since == 0 || held > 0 || Exits.ending) continue;
        long limitNanos = Math.max(limit, firstFrame ? FIRST_FRAME_FLOOR_SECONDS : 0) * 1_000_000_000L;
        long stalled = System.nanoTime() - since;
        if (stalled < limitNanos || busySince != since) continue;
        end(ANR, "the main thread did not answer for " + stalled / 1_000_000 + " ms (--anr-timeout " + limit + ")", true);
        return;
      }
    });
  }

  private static void end(int code, String reason, boolean allThreads) {
    if (Exits.ending || !CLAIMED.compareAndSet(false, true)) return;
    // Listing the threads needs a safepoint: if the JVM never reaches one, this still ends the run.
    Thread guard = new Thread(() -> {
      try {
        Thread.sleep(3000);
      } catch (InterruptedException e) {
        return;
      }
      Runtime.getRuntime().halt(code);
    }, "apksim-watchdog-halt");
    guard.setDaemon(true);
    guard.start();
    Thread m = main;
    StringBuilder s = new StringBuilder(reason);
    try {
      if (m != null) appendStack(s, m, m.getStackTrace());
      if (allThreads) {
        for (Map.Entry<Thread, StackTraceElement[]> e : Thread.getAllStackTraces().entrySet()) {
          if (e.getKey() != m && e.getKey() != Thread.currentThread()) appendStack(s, e.getKey(), e.getValue());
        }
      }
    } catch (Throwable ignored) {
      // The line still says why.
    }
    Exits.log(code, s.toString());
    Standby.haltNow(code);
  }

  private static void appendStack(StringBuilder s, Thread t, StackTraceElement[] st) {
    s.append("\n  \"").append(t.getName()).append("\" ").append(t.getState());
    for (StackTraceElement f : st) s.append("\n    at ").append(f);
  }

  private static long seconds(String property, long dflt) {
    try {
      return Long.parseLong(System.getProperty(property, Long.toString(dflt)).trim());
    } catch (NumberFormatException e) {
      return dflt;
    }
  }

  private static void daemon(String name, Runnable r) {
    Thread t = new Thread(r, name);
    t.setDaemon(true);
    t.start();
  }
}
