package dev.apksim;

import android.os.Looper;
import android.os.Message;
import android.os.MessageQueue;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.locks.LockSupport;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadow.api.Shadow;
import org.robolectric.shadows.ApksimClock;
import org.robolectric.shadows.ShadowPausedMessageQueue;

/**
 * Running instances (not test runs): the delayed messages of loopers other than the main one, for Host's idle sleep.
 * Such a looper waits until the app's clock reaches its next message, and only Host's loop moves that clock: asleep for
 * up to 250 ms with an eye on the main queue alone, it ran a HandlerThread's 5 ms timer every 206-247 ms while the
 * screen was still. A looper says here how long it is about to wait ({@link #nativePollOnce}), which bounds the sleep
 * ({@link #sleepMs}), or shortens the one going on.
 *
 * <p>Only a looper that waits with a timeout is listed, by its own thread, for as long as it waits. So one that is busy, has
 * no timer or has quit costs nothing and leaves nothing behind.
 */
@Implements(value = MessageQueue.class, isInAndroidSdk = false)
public class ShadowLooperTimers extends ShadowPausedMessageQueue {
  /** When a wait is over: by the app's clock (ms), and in real time ({@link System#nanoTime}). */
  private record Due(long clockMs, long nanos) {}

  private static final ConcurrentHashMap<ShadowLooperTimers, Due> WAITING = new ConcurrentHashMap<>();

  /** The {@link System#nanoTime} at which the loop's idle sleep ends, or null while it is awake. */
  private static volatile Long sleepEnds;

  /** The next message posted here while the loop slept, or null. */
  private volatile Due posted;

  /** Whether a looper has asked for a shorter sleep since the loop last worked one out. */
  private static volatile boolean shorten;

  /**
   * How long the loop may sleep, in ms: until {@code latest} ({@link System#nanoTime}) or the first message another
   * looper waits for. From here to {@link #awake} a looper that starts a shorter wait ends Robolectric's poll. The end is
   * set before the loopers are looked at, and a looper is listed before it looks at the end: one of the two sees the
   * other. Main thread.
   */
  static long sleepMs(long latest) {
    shorten = false;
    sleepEnds = latest;
    long now = System.nanoTime(), end = latest;
    if (!WAITING.isEmpty()) {
      long clockMs = clockMs();
      for (Due due : WAITING.values()) {
        // One the clock has reached is awake already, only still listed: it lists its next wait itself.
        if (due.clockMs > clockMs && due.nanos - end < 0) end = due.nanos;
      }
      if (end != latest) sleepEnds = end;
    }
    return Math.max(0, (end - now + 999_999L) / 1_000_000L);
  }

  /** Whether the poll that has just returned was ended for a shorter one. Main thread. */
  static boolean shortened() {
    return shorten;
  }

  /** The loop does not sleep, or no longer. Main thread. */
  static void awake() {
    sleepEnds = null;
  }

  private static long clockMs() {
    return ApksimClock.uptimeNanos() / 1_000_000L;
  }

  /** How far the clock, which stands still while the loop sleeps, is behind real time. */
  private static long behindNanos() {
    long clock = ApksimClock.uptimeNanos();
    return FrameTimerClock.startNanos(clock) - clock;
  }

  /**
   * A message posted while the loop sleeps got its time from a clock that stands still, so its delay counts from now, not
   * from when the sleep began. Its time stays as it is.
   */
  @Implementation
  @Override
  protected boolean enqueueMessage(Message msg, long when) {
    if (sleepEnds != null) {
      long clockMs = clockMs();
      Due before = posted;
      if (when > clockMs && (before == null || before.clockMs <= clockMs || when < before.clockMs)) {
        posted = new Due(when, System.nanoTime() + (when - clockMs) * 1_000_000L);
      }
    }
    return super.enqueueMessage(msg, when);
  }

  @Implementation
  @Override
  protected void nativePollOnce(long ptr, int timeoutMillis) {
    if (timeoutMillis <= 0) {  // a message is due, or there is none
      super.nativePollOnce(ptr, timeoutMillis);
      return;
    }
    long clockMs = clockMs() + timeoutMillis;
    Due fresh = posted;
    Due due = fresh != null && fresh.clockMs == clockMs ? fresh
        : new Due(clockMs, System.nanoTime() + timeoutMillis * 1_000_000L - behindNanos());
    WAITING.put(this, due);
    try {
      Long ends = sleepEnds;
      if (ends != null && ends - due.nanos > 1_000_000L) {
        shorten = true;
        // Tells the main queue's poll to return, with nothing queued: a message there would mean a turn of the loop.
        // Until the loop has looked again: told just before the poll begins, it would not notice.
        ShadowLooperTimers main = Shadow.extract(Looper.getMainLooper().getQueue());
        while (shorten && sleepEnds != null) {
          main.removeSyncBarrier(0);
          LockSupport.parkNanos(20_000);
        }
      }
      super.nativePollOnce(ptr, timeoutMillis);
    } finally {
      WAITING.remove(this);
    }
  }
}
