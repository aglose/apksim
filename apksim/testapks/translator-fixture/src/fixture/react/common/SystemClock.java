package fixture.react.common;

public final class SystemClock {
  private SystemClock() {}

  public static long nanoTime() {
    return System.nanoTime();
  }
}
