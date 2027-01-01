package com.facebook.react.modules.core;

public final class JavaTimerManager {
  private JavaTimerManager() {}

  public static long createTimer(boolean inlined) {
    return inlined ? System.nanoTime() : com.facebook.react.common.SystemClock.nanoTime();
  }

  static long deadline;

  public static long deadline() {
    return deadline;
  }

  /** The signature and code React Native has, with its clock renamed. */
  public static void createTimer(int id, long duration, boolean repeat) {
    deadline = fixture.RenamedClock.b() / 1_000_000L + duration;
  }

  /** The method of RenamedClock with this name. */
  public static long createTimer(String clock) {
    switch (clock) {
      case "a": return fixture.RenamedClock.a();
      case "c": return fixture.RenamedClock.c();
      case "constant": return fixture.RenamedClock.constant();
      case "offset": return fixture.RenamedClock.offset();
      case "millis": return fixture.RenamedClock.millis();
      case "counted": return fixture.RenamedClock.counted();
      case "locked": return fixture.RenamedClock.locked();
      case "caught": return fixture.RenamedClock.caught();
      case "delegated": return fixture.RenamedClock.delegated();
      default: throw new IllegalArgumentException(clock);
    }
  }

  public static long poll() {
    return System.nanoTime();
  }

  public static long pollRenamed() {
    return fixture.RenamedClock.b();
  }
}
