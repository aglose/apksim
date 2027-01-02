package fixture;

/** React Native's SystemClock as R8 renames it, in classes2.dex. */
public final class MultiClock {
  private MultiClock() {}

  public static long a() {
    return System.currentTimeMillis();
  }

  public static long b() {
    return System.nanoTime();
  }
}
