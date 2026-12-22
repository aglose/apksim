package dev.apksim;

/** Project a worker's timer start onto the frame clock without advancing any looper. */
public final class FrameTimerClock {
  private FrameTimerClock() {}

  private record Anchor(long offset, long bound) {}
  private static volatile Anchor current;

  static void anchor(long uptimeMs, long hostNanos) {
    current = new Anchor(uptimeMs * 1_000_000L - hostNanos, Host.MAX_CATCH_UP_MS * 1_000_000L);
  }

  // Host replays the time spent polling in addition to the normal catch-up allowance.
  static void idle(long sleepMs) {
    Anchor a = current;
    if (a != null) current = new Anchor(a.offset, (sleepMs + Host.MAX_CATCH_UP_MS) * 1_000_000L);
  }

  /** Called by translated timer code. Outside Host (including instrumentation), use the supplied uptime. */
  public static long startNanos(long uptimeNanos) {
    return startNanos(uptimeNanos, System.nanoTime());
  }

  static long startNanos(long uptimeNanos, long hostNanos) {
    Anchor a = current;
    if (a == null) return uptimeNanos;
    // Host drops excess time after a stall. Do not turn that discarded time into a longer timer.
    return Math.clamp(hostNanos + a.offset, uptimeNanos, uptimeNanos + a.bound);
  }
}
