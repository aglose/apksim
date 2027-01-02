package android.os;

/** The plain JVM has no Android clock. Count translated reads without depending on host time. */
public final class SystemClock {
  private SystemClock() {}

  public static int reads;

  public static long uptimeNanos() {
    reads++;
    return 123_000_000L;
  }

  /** What app code reads itself: not counted. */
  public static long uptimeMillis() {
    return 456L;
  }
}
