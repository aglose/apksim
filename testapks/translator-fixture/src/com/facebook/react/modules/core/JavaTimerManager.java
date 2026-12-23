package com.facebook.react.modules.core;

public final class JavaTimerManager {
  private JavaTimerManager() {}

  public static long createTimer(boolean inlined) {
    return inlined ? System.nanoTime() : com.facebook.react.common.SystemClock.nanoTime();
  }

  public static long poll() {
    return System.nanoTime();
  }
}
