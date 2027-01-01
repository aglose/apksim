package fixture;

/**
 * React Native's SystemClock as an R8 full mode build leaves it: renamed, not inlined, its three clocks side by side
 * (issue 1603). JavaTimerManager.createTimer must read Android's uptime for {@link #b} only. The rest are methods of
 * the same signature that do anything else, and must run as they are.
 */
public final class RenamedClock {
  private RenamedClock() {}

  static int calls;

  public static long a() {
    return System.currentTimeMillis();
  }

  public static long b() {
    return System.nanoTime();
  }

  public static long c() {
    return android.os.SystemClock.uptimeMillis();
  }

  public static long constant() {
    return 42L;
  }

  public static long offset() {
    return System.nanoTime() + 1L;
  }

  public static long millis() {
    return System.nanoTime() / 1_000_000L;
  }

  public static long counted() {
    calls++;
    return System.nanoTime();
  }

  public static synchronized long locked() {
    return System.nanoTime();
  }

  public static long caught() {
    try {
      return System.nanoTime();
    } catch (RuntimeException e) {
      return 0L;
    }
  }

  /** One more step to the clock: not followed. */
  public static long delegated() {
    return b();
  }
}
