package dev.apksim;

import android.os.Looper;
import android.os.SystemClock;
import java.util.ArrayDeque;

/**
 * Host's vsyncs for native code: the frame callbacks of the NDK's AChoreographer (native/alooper.c) and the pictures a
 * native window has queued ({@link NativeWindows}), which are shown one per vsync in the order they came, as a device's
 * BufferQueue hands them to SurfaceFlinger.
 *
 * <p>What is asked for here counts for Host's loop as a vsync a Java Choreographer asked for: the clock moves only to
 * frame lines and the loop sleeps until the next one. A callback asked for between two lines runs at the next line,
 * never in the turn it was asked in.
 *
 * <p>Times cross to native code as System.nanoTime(), which native/alooper.c turns into CLOCK_MONOTONIC: they differ
 * here by the time the Mac has slept, and the app's own uptime is another clock again.
 */
final class NativeVsync {
  private NativeVsync() {}

  private static final long NONE = -1;
  /** The app's uptime (ms) of the frame line asked for, or NONE. Guarded by the class. */
  private static volatile long dueMs = NONE;
  /** The uptime (ms) the turn of the last vsync moved the clock to. Guarded by the class. */
  private static long servedMs;
  /** Host's loop runs: it gives the vsyncs. Not in a test run, where the thread's own Choreographer does. */
  private static volatile boolean loop;
  /** System.nanoTime() less the app's uptime in nanoseconds, as Host's loop has it now. */
  private static volatile long clockOffset;
  /** The main thread's native choreographer, when it asked for a frame. Guarded by the class. */
  private static long mainAsked;
  /** The same from {@link #latch} until its callbacks run. Main thread only. */
  private static long latched;
  /** Native windows with a picture queued. Guarded by the class. */
  private static final ArrayDeque<NativeWindows.Window> queued = new ArrayDeque<>();

  // ---------------------------------------------------------------- Host's side, main thread

  static void loopStarts() {
    loop = true;
  }

  static boolean loopRuns() {
    return loop;
  }

  /** Host's clock after a turn's step: the app's uptime [uptimeMs] was at [hostNanos] of System.nanoTime(). */
  static void clock(long hostNanos, long uptimeMs) {
    clockOffset = hostNanos - uptimeMs * 1_000_000L;
  }

  static boolean wanted() {
    return dueMs != NONE;
  }

  /** The uptime (ms) of the line asked for; Long.MAX_VALUE when none is. */
  static long dueMs() {
    long due = dueMs;
    return due == NONE ? Long.MAX_VALUE : due;
  }

  /**
   * A vsync begins: each window's next picture is the one its view shows, in the frame this turn draws. The
   * native choreographer that waits for the vsync has its {@link #callbacks} after that frame. The turn is about to
   * move the clock to [uptimeMs]; what its messages ask for on the way there is for the line after.
   */
  static void latch(long uptimeMs) {
    NativeWindows.Window[] windows;
    synchronized (NativeVsync.class) {
      if (mainAsked != 0) latched = mainAsked;
      mainAsked = 0;
      dueMs = NONE;
      servedMs = uptimeMs;
      windows = queued.toArray(new NativeWindows.Window[0]);
      queued.clear();
    }
    for (NativeWindows.Window w : windows) w.latch();
  }

  /** Runs the frame callbacks {@link #latch} found asked for, for the vsync that was at [vsyncNanos] of System.nanoTime(). */
  static void callbacks(long vsyncNanos) {
    long asked = latched;
    latched = 0;
    if (asked != 0) NativeLoopers.frame(asked, vsyncNanos);
  }

  /**
   * App code threw out of a turn and the loop goes on (-Dapksim.crashes=log): callbacks it did not come to run at the
   * next vsync, or an engine that asks for its next frame only from them would never draw again.
   */
  static void turnThrew() {
    long asked = latched;
    latched = 0;
    if (asked != 0) post(asked, true);
  }

  /**
   * When the frame line at or before [uptimeMs] was, in System.nanoTime(), given that the uptime was at [hostNanos]:
   * on the exact grid (k * 1e9 / hz), not the whole milliseconds the app's clock has.
   */
  static long lineNanos(long hostNanos, long uptimeMs, long hz) {
    long line = Host.lineAtOrBefore(uptimeMs, hz);
    long k = (line * hz + 999) / 1000;
    return hostNanos - uptimeMs * 1_000_000L + k * 1_000_000_000L / hz;
  }

  // ---------------------------------------------------------------- any thread

  /** Asks Host's loop for its next vsync. */
  private static void want() {
    synchronized (NativeVsync.class) {
      if (dueMs != NONE) return;
      dueMs = Host.lineAfter(Math.max(servedMs, SystemClock.uptimeMillis()), Features.maxFps());
    }
    // It may sleep with nothing to do. Asked on its own thread it goes on to wait for the line.
    if (Looper.myLooper() != Looper.getMainLooper()) Host.wake();
  }

  /** [window] has a picture for the next vsync. */
  static void queue(NativeWindows.Window window) {
    synchronized (NativeVsync.class) {
      if (!queued.contains(window)) queued.add(window);
    }
    want();
  }

  /**
   * The main thread's AChoreographer: its callbacks run ({@link NativeLoopers#frame}) at Host's next vsync, asked for
   * [now]. False when Host's loop does not run.
   */
  static boolean post(long choreographer, boolean now) {
    if (!loop) return false;
    if (now) {
      synchronized (NativeVsync.class) {
        mainAsked = choreographer;
      }
      want();
    }
    return true;
  }

  /** Frames a second: the display's rate, or the cap below it. */
  static int hz() {
    return Math.min(Features.displayHz(), Features.maxFps());
  }

  /** The next vsync's System.nanoTime(), for a looper on another thread, which waits for it itself. */
  static long next() {
    long now = System.nanoTime(), until = Features.maxFps() >= 120 ? SimWindow.untilVsync() : -1;
    if (until >= 0) return now + until;
    long hz = hz(), offset = clockOffset;
    return offset + ((now - offset) * hz / 1_000_000_000L + 1) * 1_000_000_000L / hz;
  }

  /** The time between two vsyncs as {@link #next} gives them, in nanoseconds: the display's when it follows one. */
  static long step() {
    long period = Features.maxFps() >= 120 ? SimWindow.vsyncPeriodNanos() : -1;
    return period > 0 ? period : 1_000_000_000L / hz();
  }
}
