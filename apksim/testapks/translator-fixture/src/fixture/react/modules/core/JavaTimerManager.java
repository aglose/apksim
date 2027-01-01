package fixture.react.modules.core;

public final class JavaTimerManager {
  private JavaTimerManager() {}

  public static long createTimer(boolean inlined) {
    return inlined ? System.nanoTime() : fixture.react.common.SystemClock.nanoTime();
  }

  public static long createTimer() { return com.facebook.react.common.SystemClock.nanoTime(); }

  public static long poll() {
    return System.nanoTime();
  }
}
