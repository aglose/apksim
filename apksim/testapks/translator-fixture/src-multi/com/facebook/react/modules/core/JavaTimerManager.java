package com.facebook.react.modules.core;

/** React Native's timer deadline, its clock renamed and in another DEX file (classes2.dex). */
public final class JavaTimerManager {
  private JavaTimerManager() {}

  public static long deadline;

  public static void createTimer(int id, long duration, boolean repeat) {
    deadline = fixture.MultiClock.b() / 1_000_000L + duration;
  }

  public static long createTimer() {
    return fixture.MultiClock.a();
  }

  public static long createTimer(int id) {
    return fixture.Gone.b();
  }
}
