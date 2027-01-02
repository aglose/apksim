package com.facebook.react.common;

public final class SystemClock {
  private SystemClock() {}

  public static long nanoTime() {
    return System.nanoTime();
  }
}
