package dev.apksim;

/** Project a worker's timer start onto the frame clock without advancing any looper. */
public final class FrameTimerClock {
  private FrameTimerClock() {}

  private static volatile long offsetNanos = Long.MIN_VALUE;

  static void anchor(long uptimeMs, long hostNanos) {
    offsetNanos = uptimeMs * 1_000_000L - hostNanos;
  }

  /** Called by translated timer code. Outside Host (including instrumentation), use the supplied uptime. */
  public static long startNanos(long uptimeNanos) {
    return startNanos(uptimeNanos, System.nanoTime());
  }

  static long startNanos(long uptimeNanos, long hostNanos) {
    long offset = offsetNanos;
    if (offset == Long.MIN_VALUE) return uptimeNanos;
    // Host drops excess time after a stall. Do not turn that discarded time into a longer timer.
    return Math.clamp(hostNanos + offset, uptimeNanos, uptimeNanos + Host.MAX_CATCH_UP_MS * 1_000_000L);
  }
}
