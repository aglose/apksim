package dev.apksim.art;

import java.util.concurrent.TimeUnit;

/**
 * When a quiet app's garbage is collected. The JVM itself only collects when its heap is full, so what a screen left
 * behind would stay for as long as the app does nothing. Runs on the main thread, between two events, and spends at
 * most about 2% of its time.
 */
final class IdleTrim {
  static final long QUIET = TimeUnit.SECONDS.toNanos(2), PAUSE = TimeUnit.SECONDS.toNanos(5), LONGEST = TimeUnit.SECONDS.toNanos(80);
  /**
   * An app that never stops drawing loses a few frames to a collection, so it gets fewer: one for BUSY_WORTH of garbage after
   * 500 times what the last one took. A burst earns a shorter interval, never less than
   * 50 pauses. A slow collection during startup must not keep a recreated screen resident.
   */
  static final long BUSY = TimeUnit.SECONDS.toNanos(8);
  /** Garbage that is worth a collection. */
  static final long WORTH = 3 << 20, BUSY_WORTH = 16 << 20;

  /** Nothing has moved for this long: between two swipes a collection for BUSY_WORTH stops nobody's scrolling. */
  static final long GAP = TimeUnit.MILLISECONDS.toNanos(150);

  interface Heap {
    long used();
    /** rest: nothing was drawn for a moment, so the heap's empty pages can go back to the system too. */
    void collect(boolean rest);
  }

  private final Heap heap;
  private final java.util.function.LongSupplier clock;
  private long at, next, busy, last, took, frame, pause = PAUSE, live = -1;

  IdleTrim(Heap heap, java.util.function.LongSupplier clock) {
    this.heap = heap;
    this.clock = clock;
    at = clock.getAsLong() + QUIET;
    frame = at - QUIET;
    busy = frame + BUSY;
  }

  /** The app drew. */
  void drawn() {
    long now = clock.getAsLong();
    if (live >= 0) at = Math.max(next, now + QUIET); else at = now + QUIET;
    if (now - frame > QUIET) busy = Math.max(busy, now + BUSY); // it was quiet, and may soon be again
    frame = now;
    pause = PAUSE;
  }

  /** Collect if it is time, with nothing else to do for {@code idle} ms. Returns how many of them to wait at most. */
  long poll(long idle) {
    long now = clock.getAsLong();
    if (live > 0) live = Math.min(live, heap.used()); // someone else collected
    if (now - busy >= 0) {
      double garbage = (double) (heap.used() - live) / BUSY_WORTH;
      // Preserve the normal rate up to 32 MiB. Ramp from there to the quiet-app
      // budget at 64 MiB, even if a periodic timer leaves no 100 ms idle window.
      double weight = Math.min(10, garbage + 3 * Math.max(0, garbage - 2));
      if (live < 0 || garbage >= 1 && (now - last) * weight >= 500.0 * took) collect(now, false);
      else busy = now + TimeUnit.SECONDS.toNanos(1);
    } else if (idle > 100 && now - gap() >= 0 && heap.used() - live >= BUSY_WORTH) {
      collect(now, true);
    } else if (now - at >= 0 && idle > 100) {
      if (live < 0 || heap.used() - live >= WORTH) collect(now, true);
      else {
        // Background threads can still allocate. Look again, less and less often.
        at = now + pause;
        pause = Math.min(LONGEST, pause * 2);
      }
    }
    if (idle <= 100) return idle;
    now = clock.getAsLong();
    long due = now - gap() < 0 && heap.used() - live >= BUSY_WORTH ? Math.min(at, gap()) : at;
    return Math.min(idle, TimeUnit.NANOSECONDS.toMillis(Math.max(0, due - now)) + 1);
  }

  /** No earlier than any quiet app's next collection, and not before the first one has said what stays. */
  private long gap() { return live < 0 ? at : Math.max(next, frame + GAP); }

  private void collect(long now, boolean rest) {
    heap.collect(rest);
    live = heap.used();
    last = clock.getAsLong();
    took = last - now;
    next = at = last + Math.max(PAUSE, 50 * took);
    busy = last + BUSY;
    pause = PAUSE;
  }
}
