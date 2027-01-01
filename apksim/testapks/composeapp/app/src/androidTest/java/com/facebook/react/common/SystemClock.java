package com.facebook.react.common;

/** Stand-in for React Native's static clock wrapper in a debug APK. */
public final class SystemClock {
  private SystemClock() {}

  public static long nanoTime() {
    return System.nanoTime();
  }
}
