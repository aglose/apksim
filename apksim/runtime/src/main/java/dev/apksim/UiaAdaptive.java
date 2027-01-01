package dev.apksim;

import java.io.IOException;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.nio.file.Path;
import java.nio.file.StandardCopyOption;
import java.util.concurrent.atomic.AtomicLong;

/**
 * Hints for repeated UiAutomator queries on a screen that keeps drawing. Only the confidence per input
 * transition survives a test. A shortcut always requires a prior full wait in this process and fresh tree
 * samples. No time, selector, text, coordinates or assertion result from a previous run establishes readiness.
 */
final class UiaAdaptive {
  private UiaAdaptive() {}

  static final boolean ON = "adaptive".equals(System.getProperty("apksim.uia"));
  // Accessibility events can arrive from another thread. Only the main thread reads or updates a prediction.
  private static final AtomicLong changes = new AtomicLong();
  private static final int LIMIT = 512;
  private static String test;
  private static Path file;
  private static byte[] scores;
  private static boolean dirty;
  private static int action;
  private static long lastTree, lastChange;
  private static boolean valid;
  private static int repeats;
  private static int shortcuts, misses, loaded, wakes;

  static void begin(String name) {
    test = name;
    file = null;
    scores = null;
    dirty = false;
    action = 0;
    burst = 0;
    invalidate();
  }

  static void invalidate() {
    valid = false;
    repeats = 0;
  }

  static void changed() {
    changes.incrementAndGet();
  }

  static void input(android.view.InputEvent event) {
    changed();
    if (event instanceof android.view.MotionEvent m && m.getActionMasked() == android.view.MotionEvent.ACTION_DOWN
        || event instanceof android.view.KeyEvent k && k.getAction() == android.view.KeyEvent.ACTION_DOWN) {
      if (action < LIMIT) action++;
    }
    invalidate();
  }

  /** Load lazily, only for tests which encounter a continuously animating screen. */
  private static void load() {
    scores = new byte[LIMIT];
    if (test == null || System.getProperty("apksim.testApk") == null || System.getProperty("apksim.cache") == null) return;
    try {
      String key = ApkCache.key(Path.of(System.getProperty("apksim.testApk")));
      String id = Integer.toHexString(java.util.Objects.hash(test, RealTimeClock.requested(),
          System.getProperty("apksim.qualifiers")));
      Path cache = Path.of(System.getProperty("apksim.cache"));
      file = cache.resolve("uia-v1-" + key + "-" + id);
      if (!Files.isRegularFile(file, LinkOption.NOFOLLOW_LINKS)) return;
      try (var in = Files.newInputStream(file, LinkOption.NOFOLLOW_LINKS)) {
        byte[] data = in.readNBytes(LIMIT + 1);
        if (data.length != LIMIT) return;
        for (byte b : data) if (b < 0 || b > 3) return;
        scores = data;
        loaded++;
      }
    } catch (IOException | SecurityException ignored) {
      file = null; // cache unavailable: learn for this test only
    }
  }

  /** Bounded per-test file, atomically replaced. Concurrent runs of the same test can lose a hint. */
  static void finish(boolean passed) {
    test = null;
    invalidate();
    if (file == null) return;
    Path tmp = null;
    try {
      if (!passed) {
        Files.deleteIfExists(file);
      } else if (dirty) {
        tmp = Files.createTempFile(file.getParent(), "uia-", ".tmp");
        Files.write(tmp, scores, LinkOption.NOFOLLOW_LINKS);
        Files.move(tmp, file, StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING);
      }
    } catch (IOException | SecurityException ignored) {
      // A read-only cache or failed write cannot fail a test.
    } finally {
      if (tmp != null) try { Files.deleteIfExists(tmp); } catch (IOException | SecurityException ignored) {}
    }
  }

  /** A fresh full-length check periodically, and after any invalidation. */
  static long window(long normal) {
    if (!valid || lastChange != changes.get() || action >= LIMIT || repeats >= 8) return normal;
    return Math.min(normal, 96L >> scores[action]);
  }

  static boolean matches(long tree) {
    return valid && lastChange == changes.get() && lastTree == tree;
  }

  static void miss() {
    if (valid && action < LIMIT) {
      scores[action] = 0;
      dirty = true;
      misses++;
    }
    invalidate();
  }

  static void steady(long tree, boolean shortened) {
    if (action >= LIMIT) return;
    if (scores == null) load();
    // An intervening event forced a full check. A different result without input is evidence
    // against the last short window, even though the current check did not try a shortcut.
    if (!shortened && repeats > 0 && tree != lastTree) miss();
    if (shortened) {
      shortcuts++;
      repeats++;
      if (scores[action] < 3) {
        scores[action]++;
        dirty = true;
      }
    } else {
      repeats = 0;
    }
    lastChange = changes.get();
    lastTree = tree;
    valid = true;
  }

  /** Run due messages while waiting in real time. An event only requests another condition check. */
  static void poll(long ms) {
    long before = changes.get();
    long start = System.nanoTime();
    long budget = java.util.concurrent.TimeUnit.MILLISECONDS.toNanos(ms);
    // Coalesce animation events. Do not busy-loop re-evaluating selectors on every notification.
    if (TestActivities.pumpUntil(() -> changes.get() != before && System.nanoTime() - start >= 16_000_000L
        && Uia.quietForPoll(), budget)) {
      wakes++;
    } else if (Thread.currentThread().isInterrupted()) {
      // SystemClock.sleep finishes the interval and restores the interrupt, as in the ordinary engine.
      long left = budget - (System.nanoTime() - start);
      if (left > 0) android.os.SystemClock.sleep(Math.ceilDiv(left, 1_000_000L));
    }
  }

  // Optional bridge for a test harness that owns its own retry loop. Only a direct call from the
  // explicitly named method is eligible. Kotlin mangles functions with inline value parameters.
  private static final String POLLER = System.getProperty("apksim.uia.pollMethod", "");
  private static int burst, polls;
  private static long previous, savedMs;

  static long pollInterval(long ms) {
    if (POLLER.isEmpty() || ms < 2 || ms > 100 || test == null) return ms;
    boolean match = StackWalker.getInstance().walk(s -> s.skip(2).findFirst().map(f -> {
      String name = f.getClassName() + "#" + f.getMethodName();
      return name.equals(POLLER) || name.startsWith(POLLER + "-");
    }).orElse(false));
    if (!match) return ms;
    // Check promptly while progress is likely. Back off to the original interval on long waits.
    long now = System.nanoTime();
    if (now - previous > (ms + 16) * 1_000_000L) burst = 0;
    previous = now;
    long interval = Math.min(ms, 1L << (burst / 4));
    if (burst < 28) burst++;
    polls++;
    savedMs += ms - interval;
    return interval;
  }

  static void report() {
    if (!POLLER.isEmpty()) System.err.printf("[apksim] uia poll method: %d sleeps, %d ms trimmed%n", polls, savedMs);
    System.err.printf("[apksim] uia adaptive: %d profiles loaded, %d shorter waits, %d fallbacks, %d poll wakeups%n",
        loaded, shortcuts, misses, wakes);
  }
}
