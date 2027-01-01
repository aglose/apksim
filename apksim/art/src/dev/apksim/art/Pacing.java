package dev.apksim.art;

import java.nio.file.Path;

/**
 * What keeps the main thread on the display's pace.
 *
 * <p>macOS ends a timed wait late to save power: half as late again as was asked for, or a quarter on a thread with a raised
 * priority. The frame after an 8 ms wait then starts up to 4 ms into its period. A wait in shorter and shorter steps ends within
 * a tenth of a millisecond, for three more wake-ups.
 *
 * <p>A thread nobody classed shares the cores evenly with a build's compilers. native/threadqos.c has what is done about it for
 * the default engine's main thread and the JVM's, and this asks for the same.
 */
final class Pacing {
  private static final boolean MAC = System.getProperty("os.name").startsWith("Mac");
  // From JDK 24 HotSpot itself requests fine timer resolution while a monitor waiter is parked.
  static final boolean COARSE_TIMER = System.getProperty("os.name").startsWith("Windows") && Runtime.version().feature() < 24;
  /** Longer waits have nobody watching when they end. Shorter ones are late by less than a step costs. */
  private static final long LONGEST = 40_000_000, SHORTEST = 200_000;
  /** Above the default priority: as the default engine's ThreadQos. */
  private static final int IMPORTANCE = 16;

  private Pacing() {}

  /** How long to ask for when nanos are left. The caller waits again for what is left then. */
  static long step(long nanos) { return MAC && nanos > SHORTEST && nanos < LONGEST ? nanos * 3 / 5 : nanos; }

  /** On Windows an 8 ms park or queue poll can take a whole 15.6 ms timer tick.
   * HotSpot uses a finer timer for sleeps under 10 ms. Leave long, idle waits alone. */
  static long windowsSleepMillis(long nanos) {
    if (!COARSE_TIMER || nanos <= 0 || nanos >= LONGEST) return 0;
    return Math.max(1, Math.min(9, nanos / 1_000_000));
  }

  /** One step. The caller rechecks the deadline and the interrupt flag. */
  static void park(long nanos) {
    long sleep = windowsSleepMillis(nanos);
    if (sleep == 0) java.util.concurrent.locks.LockSupport.parkNanos(nanos);
    else try { Thread.sleep(sleep); }
    catch (InterruptedException e) { Thread.currentThread().interrupt(); }
  }

  static void sleepUntil(long nanoTime) throws InterruptedException {
    for (long left; (left = nanoTime - System.nanoTime()) > 0; ) {
      long step = step(left);
      Thread.sleep(step / 1_000_000, (int) (step % 1_000_000));
    }
  }

  /** The calling thread is the app's main thread, and somebody waits for this launch. Not for test runs, which are batch work. */
  static void raise() {
    if (!MAC || Boolean.getBoolean("apksim.noBoost")) return;
    try {
      Path jar = Path.of(Pacing.class.getProtectionDomain().getCodeSource().getLocation().toURI());
      Path library = jar.resolveSibling("runtime").resolve(System.mapLibraryName("threadqos"));
      System.load(library.toRealPath().toString());
      nativeRaise(IMPORTANCE);
    } catch (Exception | UnsatisfiedLinkError e) {
      // The jar alone, or a runtime folder older than it: launches as before.
    }
  }

  private static native void nativeRaise(int importance);
}
