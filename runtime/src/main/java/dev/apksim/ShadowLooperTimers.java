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

  /** The main looper's queue; Host's loop sets it, so it is null where none runs. */
  private static volatile ShadowLooperTimers main;
  /** Whether a message was posted to the main queue since {@link #begin}. */
  private static volatile boolean mainPosted;
  /** Held to ask for a shorter sleep and to take note of it, so that no such request ends the poll after the next. */
  private static final Object ASKING = new Object();

  /** The loop is about to look when its next message is due: from here on {@link #mainPosted} tells of a new one. Main thread. */
  static void begin() {
    // Not this shadow with --realtime-clock on an ordinary launch: no looper is listed there then, and none asks.
    if (main == null && Shadow.extract(Looper.getMainLooper().getQueue()) instanceof ShadowLooperTimers queue) main = queue;
    synchronized (ASKING) {
      mainPosted = false;
    }
  }

  /**
   * Ends the loop's sleep, if it sleeps: something came for the main thread that Robolectric's poll may not see (a
   * delayed message, a wake behind a sync barrier). Any thread; asks until the loop has woken, some 50 us, because one that
   * is just about to poll does not notice.
   */
  static void endSleep() {
    if (main == null) return;
    mainPosted = true;
    while (sleepEnds != null) {
      synchronized (ASKING) {
        if (!mainPosted || sleepEnds == null) return;
        main.removeSyncBarrier(0);
      }
      LockSupport.parkNanos(20_000);
    }
  }

  /**
   * Whether a message has come to the main queue since {@link #begin}. A delayed one ends Robolectric's poll but not the
   * next, which looks only for one that is due. Main thread.
   */
  static boolean mainPosted() {
    return mainPosted;
  }

  /**
   * How long the loop may sleep, in ms: until {@code latest} ({@link System#nanoTime}) or the first message another
   * looper waits for. From here to {@link #awake} a looper that starts a shorter wait ends Robolectric's poll. The end is
   * set before the loopers are looked at, and a looper is listed before it looks at the end: one of the two sees the
   * other. Main thread.
   */
  static long sleepMs(long latest) {
    synchronized (ASKING) {
      shorten = false;
      sleepEnds = latest;
    }
    long now = System.nanoTime(), end = latest;
    if (!WAITING.isEmpty()) {
      long clockMs = clockMs(), behind = behindNanos(now);
      for (Due due : WAITING.values()) {
        // One the clock has reached is awake already, only still listed: it lists its next wait itself.
        if (due.clockMs <= clockMs) continue;
        // Later than it was listed for once the clock has dropped time (a launch, a long turn): it waits for the clock.
        long at = now + (due.clockMs - clockMs) * 1_000_000L - behind;
        if (at - due.nanos < 0) at = due.nanos;
        if (at - end < 0) end = at;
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

  /** How far the clock, which stands still while the loop sleeps, is behind real time at {@code now}. */
  private static long behindNanos(long now) {
    long clock = ApksimClock.uptimeNanos();
    return FrameTimerClock.startNanos(clock, now) - clock;
  }

  /**
   * A message posted while the loop sleeps got its time from a clock that stands still, so its delay counts from now, not
   * from when the sleep began. Its time stays as it is. One for the main queue ends the sleep ({@link #mainPosted}).
   */
  @Implementation
  @Override
  protected boolean enqueueMessage(Message msg, long when) {
    if (this == main) {
      mainPosted = true;  // before the post, which ends the poll going on
      boolean queued = super.enqueueMessage(msg, when);
      if (when > clockMs()) endSleep();  // one that is due, the poll sees
      return queued;
    }
    if (sleepEnds != null) {
      long clockMs = clockMs();
      Due before = posted;
      if (when > clockMs && (before == null || before.clockMs <= clockMs || when < before.clockMs)) {
        posted = new Due(when, System.nanoTime() + (when - clockMs) * 1_000_000L);
      }
    }
    return super.enqueueMessage(msg, when);
  }

  /** Ends the main queue's poll if the loop has not looked at the loopers since {@link #shorten} was set. */
  private static boolean askAgain() {
    synchronized (ASKING) {
      if (!shorten || sleepEnds == null) return false;
      main.removeSyncBarrier(0);
      return true;
    }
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
    long now = System.nanoTime();
    Due due = fresh != null && fresh.clockMs == clockMs ? fresh
        : new Due(clockMs, now + timeoutMillis * 1_000_000L - behindNanos(now));
    WAITING.put(this, due);
    try {
      Long ends = sleepEnds;
      if (ends != null && ends - due.nanos > 1_000_000L) {
        shorten = true;
        // Tells the main queue's poll to return, with nothing queued: a message there would mean a turn of the loop.
        // Until the loop has looked again: told just before the poll begins, it would not notice.
        while (askAgain()) LockSupport.parkNanos(20_000);
      }
      super.nativePollOnce(ptr, timeoutMillis);
    } finally {
      WAITING.remove(this);
    }
  }
}
