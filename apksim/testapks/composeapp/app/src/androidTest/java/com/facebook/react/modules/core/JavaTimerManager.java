package com.facebook.react.modules.core;

/** The two call sites for the same timer deadline, before and after R8 inlines the clock wrapper. */
public final class JavaTimerManager {
  private JavaTimerManager() {}

  public static long createTimer(boolean inlined, long delayMillis) {
    long now = inlined ? System.nanoTime() : com.facebook.react.common.SystemClock.nanoTime();
    return now / 1_000_000L + delayMillis;
  }
}
