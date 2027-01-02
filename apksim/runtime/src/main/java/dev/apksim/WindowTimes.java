package dev.apksim;

import java.util.List;

/**
 * The app times of the window's touches. A gesture's events keep the time that passed between them as they came from
 * the window, as a device stamps them, not as they go out: a finger with no sample for 40 ms has stopped to the
 * velocity tracker, so a flick that ended while the app was busy did not fling.
 *
 * <p>The app's clock drops the rest of a turn over {@link Host#MAX_CATCH_UP_MS}, so after a stall a gesture's times run
 * ahead of it. The next gesture keeps its real distance from the last one, up to {@link #GAP_MS} (two taps are a double
 * tap by it, and no more than that apart), and is on the clock again once more time than that has passed.
 *
 * <p>Host's thread only. Times are ms of SystemClock.uptimeMillis; {@code came} and {@code nowNanos} are
 * System.nanoTime's. Checked by {@link WindowTimesCheck}.
 */
final class WindowTimes {
  /** Longer than ViewConfiguration's double tap timeout (300 ms), so a cut gap never makes a double tap. */
  static final long GAP_MS = 400;
  /**
   * How close a merged move's samples are kept, as a swipe's are (Host.Drag). VelocityTracker reads the last 20 samples
   * of the last 100 ms: at 1000 a second they were 20 ms, and a slip as the button was let go decided the fling.
   */
  static final long SAMPLE_MS = 8;

  private boolean open;
  private boolean any;
  private long downAt;
  private long downNanos;
  private long lastAt;
  private long lastNanos;
  private long sentAt;

  /**
   * A finger goes down, now or while the app was busy: at most the turn before it went out, which moved the clock by
   * MAX_CATCH_UP_MS at most. Set back by all the real time it waited, a tap that waited for 500 ms was due as a long
   * press before its UP went out (GestureDetector posts it for the DOWN's time and a timeout).
   */
  long down(long now, long nowNanos, long came) {
    downAt = now - Math.min(ms(nowNanos - came), Host.MAX_CATCH_UP_MS);
    if (any) downAt = Math.max(downAt, lastAt + Math.min(ms(came - lastNanos), GAP_MS));
    downNanos = came;
    open = any = true;
    sentAt = downAt;
    return last(downAt, came);
  }

  /** A move of the gesture, or its {@code end}. With none open (its DOWN went elsewhere) it says nothing about later ones. */
  long next(long now, long came, boolean end) {
    if (!open) return now;
    open = !end;
    return last(Math.max(lastAt, downAt + ms(came - downNanos)), came);
  }

  /** Leaves of the moves merged into one at {@code at}, oldest first, those {@link #SAMPLE_MS} after the one before: its history. */
  void thin(List<Host.Due> missed, long at) {
    missed.removeIf(m -> {
      if (m.at() < sentAt + SAMPLE_MS || m.at() + SAMPLE_MS / 2 > at) return true;
      sentAt = m.at();
      return false;
    });
    sentAt = at;
  }

  private long last(long at, long came) {
    lastNanos = came;
    return lastAt = at;
  }

  private static long ms(long nanos) {
    return Math.max(0, nanos) / 1_000_000L;
  }
}
