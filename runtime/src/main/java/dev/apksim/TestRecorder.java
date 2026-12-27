package dev.apksim;

import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.os.Looper;
import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import org.junit.runner.Description;

/**
 * A movie of each test in an `--instrument` run (`--record failed|all --record-dir DIR`, issue 132): Motion-JPEG in
 * DIR/&lt;class&gt;/&lt;method&gt;-&lt;hash&gt;.avi ({@link Bundles#folder}'s name), kept for a failed test (or every test with
 * `all`) and deleted otherwise. A test run has no window or Host loop, so frames are not presented: after each window
 * draw ({@link ShadowSimViewRootImpl}, which keeps what it recorded) the windows' recordings are rasterized by HWUI
 * ({@link Bundles#screenBitmapDrawn}; no view is drawn again, issue 881), at most {@code --record-fps} (default 15)
 * times a second of real time, scaled to fit
 * {@code --record-size} (default 1280x720, never up). {@link MjpegRecorder} repeats the last frame at that rate while
 * nothing changes, so the movie runs in real time; the simulated clock's jumps over idle time do not show in it.
 * The recorder starts at a test's first frame (a test that never shows a window leaves no file) and ends at its end.
 * A process that dies mid-test leaves its movie unfinished (no index): players that can read AVI streams still play it.
 *
 * <p>A recording must never be what fails a test (issue 144: a capture taken inside ViewRootImpl.performDraw, through
 * HWUI's HardwareRenderingScreenshot, never returned from nSyncAndDrawFrame and held the test past its timeout). So a
 * frame is taken from a main-thread message posted after the traversal, never inside a window draw. Until issue 881
 * it was drawn again on a CPU canvas, which ran every view's onDraw and computeScroll once more per frame; it now
 * rasterizes the window draw's own display list through HWUI, outside any draw, as a failure bundle's screen.png is
 * taken. A frame slower than {@link #SLOW_MS} ends that test's movie there.
 */
final class TestRecorder {
  private TestRecorder() {}

  private static final String MODE = System.getProperty("apksim.record");
  private static final String DIR = System.getProperty("apksim.record.dir");
  static final boolean RECORD = ("failed".equals(MODE) || "all".equals(MODE)) && DIR != null && TestActivities.testRun()
      && !Boolean.parseBoolean(System.getProperty("apksim.instrument.log"));
  /**
   * `--window MODE` with `--instrument` (issue 881): the same frames go to a window that only watches
   * ({@link SimWindow#openViewer}), for every test, with or without a movie.
   */
  static final boolean LIVE = System.getProperty("apksim.testWindow") != null && TestActivities.testRun() && (HostOs.MAC || HostOs.WINDOWS)
      && !Boolean.parseBoolean(System.getProperty("apksim.instrument.log"));
  /** For scripts/test-window-check.py: the window's own pixels after each test, DIR/Class#method.ppm (`wshot`'s capture). */
  private static final String WINDOW_SHOTS = System.getProperty("apksim.testWindow.shots");
  private static boolean viewerFailed;
  static final boolean ON = RECORD || LIVE;
  private static final boolean ALL = "all".equals(MODE);
  /** `--record-format mp4` (H.264, {@link Mp4Recorder}) or avi (Motion-JPEG, the default). */
  private static final boolean MP4 = "mp4".equals(System.getProperty("apksim.record.format", "avi"));
  private static boolean warnedNoEncoder;
  private static boolean usingMp4;
  private static final int FPS = Math.max(1, Math.min(30, Integer.getInteger("apksim.record.fps", 15)));
  private static final int[] MAX = size(System.getProperty("apksim.record.size", "1280x720"));
  /** A frame that took this long stops the test's movie (the rest of the test runs without one). */
  static final long SLOW_MS = Long.getLong("apksim.record.slowMs", 2_000);  // a property for the check of this path
  private static boolean posted;  // a capture message is queued
  private static boolean cutOff;  // the writer was stopped mid-test (a slow frame): finish() keeps its result
  private static long cutOffMs;

  private static Description current;
  private static Path file;
  private static Path base;  // the movie's path without its extension (also the sidecar's)
  private static boolean started, capturing, active, pending, scheduled, failed;
  private static android.os.Handler main;
  private static java.util.concurrent.ScheduledExecutorService timer;
  private static java.util.concurrent.ScheduledFuture<?> timerTask;
  private static int generation;  // bumped at each test boundary: a callback from an earlier test does nothing
  private static long lastNanos;  // when the last capture ended
  private static long lastTookNanos;  // how long it took
  private static final int BUSY_FACTOR = 4;
  /**
   * For scripts/record-check.py (issue 360): each capture sleeps this long, as a screen that is slow to draw, and each
   * test's end prints how many captures it took and how much of the test's time they were.
   */
  private static final long TEST_DELAY_MS = Long.getLong("apksim.record.captureDelayMs", 0);
  private static int captures;
  private static long busyNanos, testStartNanos;
  private static int w, h;
  private static Bitmap scaled;
  private static Paint filter;  // made at the first frame: android.graphics needs the sandbox

  private static Paint filter() {
    if (filter == null) filter = new Paint(Paint.FILTER_BITMAP_FLAG);
    return filter;
  }

  private static int[] size(String s) {
    String[] p = s.split("x");
    try {
      return new int[] {Math.max(16, Integer.parseInt(p[0])), Math.max(16, Integer.parseInt(p[1]))};
    } catch (RuntimeException e) {
      throw new IllegalArgumentException("--record-size WxH: " + s);
    }
  }

  static void testStarted(Description d) {
    if (!ON) return;
    finish(false);
    resetScheduling();
    current = d;
    if (LIVE) SimWindow.viewerTitle(d.getClassName().replaceAll(".*\\.", "") + "#" + d.getMethodName());
    if (RECORD) {
      base = Paths.get(DIR, d.getClassName(), Bundles.folder(d.getClassName(), d.getMethodName()));
      file = Paths.get(base + (MP4 ? ".mp4" : ".avi"));
    }
    started = false;
    lastNanos = 0;
    lastTookNanos = 0;
    captures = 0;
    busyNanos = 0;
    testStartNanos = System.nanoTime();
    active = true;
    pending = false;
    failed = false;
    cutOff = false;
  }

  /**
   * Robolectric's reset between tests discards messages queued on the main looper, so a deadline callback posted by an
   * earlier test may never run: forget it (and the timer entry that would post it) so this test can schedule its own.
   * The handler is dropped too, in case the looper was replaced.
   */
  private static void resetScheduling() {
    generation++;
    scheduled = false;
    posted = false;
    pending = false;
    main = null;
    if (timerTask != null) {
      timerTask.cancel(false);
      timerTask = null;
    }
  }

  /** The path of the movie a finished test kept, for its status block, or null. */
  static String recordingOf(Description d) {
    return ON && keptFor != null && d.equals(current) ? keptFor.toString() : null;
  }

  private static Path keptFor;

  /** After a window traversal: takes a frame if the current test's movie is due one. */
  static void onDraw() {
    if (!ON || !active || failed || capturing || Looper.myLooper() != Looper.getMainLooper()) return;
    long now = System.nanoTime();
    // The next frame is due an interval after the last capture ENDED, and at least BUSY_FACTOR times as long as that
    // capture took: a screen whose draw costs more than 1/fps would otherwise be due again at once, and the main
    // looper (idle() in beforeUiThreadAction) never ran anything else (issue 360). Recording takes at most ~1/BUSY_FACTOR
    // of the main thread's time; the movie repeats frames at its own rate meanwhile.
    long interval = Math.max(1_000_000_000L / FPS, lastTookNanos * BUSY_FACTOR);
    if (started && now - lastNanos < interval) {
      // Too soon: keep the update and capture it at the next allowed time, so a screen that then goes idle still
      // reaches the movie. A timer thread only posts to the main looper (no clock advance; the capture runs when the
      // looper next runs).
      pending = true;
      if (!scheduled) {
        scheduled = true;
        if (main == null) main = new android.os.Handler(Looper.getMainLooper());
        if (timer == null) {
          timer = java.util.concurrent.Executors.newSingleThreadScheduledExecutor(r -> {
            Thread t = new Thread(r, "apksim-record-timer");
            t.setDaemon(true);
            return t;
          });
        }
        final int gen = generation;
        final android.os.Handler handler = main;
        timerTask = timer.schedule(() -> {
          try {
            handler.post((Task) () -> onDeadline(gen));
          } catch (RuntimeException e) {
            // The looper went away with its test: nothing to capture.
          }
        }, lastNanos + interval - now, java.util.concurrent.TimeUnit.NANOSECONDS);
      }
      return;
    }
    // Due: take it once this draw has returned (a posted message, not now: see the class comment).
    pending = true;
    post();
  }

  /**
   * The recorder's own main-thread messages. {@link RealTimeClock} does not count one held behind a sync barrier as work
   * waiting for the barrier's frame: a capture queued every 1/fps s made each idle() wait out a frame in real time and
   * kept the barrier streak from starting, so a short Espresso test polling in a loop timed out (issue 197).
   */
  interface Task extends Runnable {}

  static boolean isTask(android.os.Message m) {
    return m.getCallback() instanceof Task;
  }

  private static void post() {
    if (posted) return;
    if (main == null) main = new android.os.Handler(Looper.getMainLooper());
    posted = true;
    final int gen = generation;
    main.post((Task) () -> {
      if (gen != generation) return;  // queued by an earlier test
      posted = false;
      if (!ON || !active || failed || capturing || !pending) return;
      // Run from a looper drained inside a draw: not now, and not posted again (that drain would never go idle).
      // `pending` stays set, and the outer draw's onDraw, once it returns, posts the capture.
      if (ShadowSimViewRootImpl.drawing > 0) return;
      capture(System.nanoTime());
    });
  }

  /**
   * A window is about to go (an activity's pause, before its stop and destroy drop its views' display lists;
   * ViewRootImpl.die for any other window): a frame its last draw made that is still waiting for its time is taken
   * now, from that draw's recording, or it would be lost (a test rule closes its activity before the test's end, and
   * a test that ends right after a change was drawn showed the screen before it).
   */
  static void windowGoing() {
    if (!ON || !active || failed || capturing || !pending || ShadowSimViewRootImpl.drawing > 0
        || Looper.myLooper() != Looper.getMainLooper()) {
      return;
    }
    capture(System.nanoTime());
  }

  private static void onDeadline(int gen) {
    if (gen != generation) return;  // a callback that outlived its test's boundary
    scheduled = false;
    if (!ON || !active || !pending || !started || capturing) return;
    // A traversal may have captured since this was scheduled (lastNanos moved): decide against the latest one, which
    // posts the capture if due and otherwise schedules the new deadline.
    onDraw();
  }

  /**
   * One frame: the screen as the windows last drew it, their own recordings rasterized ({@link Bundles#screenBitmapDrawn}).
   * Nothing here draws a view, so a view that counts or changes state in onDraw or computeScroll sees the same draws
   * whether the run is watched or not (issue 881).
   */
  private static void capture(long now) {
    capturing = true;
    pending = false;
    final boolean first = !started;  // its time includes one-off setup (files, encoder): not a measure of a draw
    Bitmap screen = null;
    try {
      screen = Bundles.screenBitmapDrawn();
      if (TEST_DELAY_MS > 0) Thread.sleep(TEST_DELAY_MS);
      if (LIVE) {
        try {
          SimWindow.viewerFrame(screen);
        } catch (RuntimeException | LinkageError e) {  // the window's trouble must not cost the movie its frame
          if (!viewerFailed) System.err.println("[apksim] the test window: " + e);
          viewerFailed = true;
        }
      }
      if (!RECORD) {
        started = true;  // the interval between frames counts from here, as for a movie
        return;
      }
      if (!started) {
        double k = Math.min(1.0, Math.min(MAX[0] / (double) screen.getWidth(), MAX[1] / (double) screen.getHeight()));
        w = Math.max(16, (int) (screen.getWidth() * k) & ~1);
        h = Math.max(16, (int) (screen.getHeight() * k) & ~1);
        try {
          Files.createDirectories(file.getParent());
          shareWithHost(file.getParent());
          String err = null;
          usingMp4 = false;
          if (MP4) {
            err = Mp4Recorder.start(file.toString(), w, h, FPS);
            if (err == null) {
              usingMp4 = true;
            } else {
              // No H.264 encoder here (Linux without libopenh264): an AVI, said once.
              if (!warnedNoEncoder) {
                warnedNoEncoder = true;
                System.err.println("[apksim] --record-format mp4: no H.264 encoder (" + err + "); recording AVI instead");
              }
              file = Paths.get(base + ".avi");
            }
          }
          if (!usingMp4) err = MjpegRecorder.start(file.toString(), w, h, FPS);
          if (err != null) throw new IOException(err);
        } catch (IOException | RuntimeException e) {
          // Not the expected no-window case: say why there is no movie, and do not retry for this test.
          failed = true;
          pending = false;
          System.err.println("[apksim] cannot record " + (current == null ? "" : current.getClassName() + "#"
              + current.getMethodName() + " ") + "to " + file + ": " + e);
          return;
        }
        started = true;
        if (scaled == null || scaled.getWidth() != w || scaled.getHeight() != h) {
          if (scaled != null) scaled.recycle();
          scaled = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        }
      }
      // Fit inside w x h (a rotation changes the display mid-test; the movie keeps its first size).
      Canvas c = new Canvas(scaled);
      c.drawColor(0xff000000);
      double k = Math.min(w / (double) screen.getWidth(), h / (double) screen.getHeight());
      int dw = (int) (screen.getWidth() * k), dh = (int) (screen.getHeight() * k);
      c.drawBitmap(screen, null, new Rect((w - dw) / 2, (h - dh) / 2, (w - dw) / 2 + dw, (h - dh) / 2 + dh), filter());
      ByteBuffer pixels = ByteBuffer.allocate(w * h * 4);
      scaled.copyPixelsToBuffer(pixels);
      pixels.flip();
      if (usingMp4) Mp4Recorder.frame(pixels); else MjpegRecorder.frame(pixels);
    } catch (VirtualMachineError e) {
      throw e;  // out of memory and the like: not the recorder's to hide
    } catch (Throwable e) {
      // No window drawn yet (or any more), or HWUI could not rasterize: the movie keeps its last frame. A failing frame never fails the test.
    } finally {
      if (screen != null) screen.recycle();
      capturing = false;
      long end = System.nanoTime();
      lastNanos = end;
      captures++;
      busyNanos += end - now;
      lastTookNanos = first ? 0 : Math.min(end - now, 2_000_000_000L);
      // Slow, whether the frame made it or the draw threw after a while: the movie ends here.
      long took = (end - now) / 1_000_000;
      if (took > SLOW_MS && !failed) cutOff(took);
    }
  }

  /**
   * Stops this test's movie after a slow frame: finished now (index written), not left to repeat its last frame until
   * the test ends; finish() keeps or deletes it as for any other movie. Nothing here may fail the test.
   */
  private static void cutOff(long took) {
    failed = true;
    pending = false;
    if (started && RECORD) {
      try {
        cutOffMs = usingMp4 ? Mp4Recorder.stop() : MjpegRecorder.stop();
      } catch (VirtualMachineError e) {
        throw e;
      } catch (Throwable e) {
        cutOffMs = -1;  // nothing usable to keep
      }
      cutOff = true;
    }
    System.err.println("[apksim] " + (RECORD ? "recording " : "the test window, ") + (current == null ? "" : current.getClassName() + "#"
        + current.getMethodName() + " ") + "stopped: a frame took " + took + " ms (the test goes on without it)");
  }

  /** The test's end: one last frame if a window still shows, then the movie is kept (failed, or all) or deleted. */
  static void testFinished(Description d, boolean failed) {
    if (!ON || !d.equals(current)) return;
    if (started && !TestRecorder.failed && ShadowSimViewRootImpl.drawing == 0) capture(System.nanoTime());
    // Capture ends here: a traversal in class-level cleanup must not reopen this test's file. `current` stays for
    // recordingOf().
    active = false;
    pending = false;
    if (TEST_DELAY_MS > 0) {
      System.err.println("[apksim] recording " + d.getClassName() + "#" + d.getMethodName() + ": " + captures
          + " captures, busy " + busyNanos / 1_000_000 + " ms of " + (System.nanoTime() - testStartNanos) / 1_000_000
          + " ms");
    }
    finish(failed || ALL);
    if (LIVE && WINDOW_SHOTS != null) {
      SimWindow.viewerSnapshot(Paths.get(WINDOW_SHOTS, d.getClassName() + "#" + d.getMethodName() + ".ppm").toString());
    }
  }

  /**
   * In a container apksim runs as root over a mounted folder, and the host's instrument.py deletes earlier movies
   * from it: make the class folder (and the record folder) writable by everyone, as {@link Bundles} does for bundles.
   */
  private static void shareWithHost(Path dir) {
    if (!"root".equals(System.getProperty("user.name"))) return;
    var all = java.nio.file.attribute.PosixFilePermissions.fromString("rwxrwxrwx");
    Path root = Paths.get(DIR).toAbsolutePath();
    for (Path p = dir.toAbsolutePath(); p != null && p.startsWith(root); p = p.getParent()) {
      try {
        Files.setPosixFilePermissions(p, all);
      } catch (IOException | UnsupportedOperationException e) {
        return;
      }
    }
  }

  private static void finish(boolean keep) {
    keptFor = null;
    if (!started) return;
    started = false;
    if (!RECORD) return;  // only the window: no movie to finish
    long ms;
    try {
      ms = cutOff ? cutOffMs : usingMp4 ? Mp4Recorder.stop() : MjpegRecorder.stop();
    } catch (VirtualMachineError e) {
      throw e;
    } catch (Throwable e) {
      ms = -1;  // a writer that cannot finish: the movie is not kept
      System.err.println("[apksim] could not finish the recording " + file + ": " + e);
    }
    cutOff = false;
    try {
      Path sidecar = Paths.get(base + ".json");
      if (keep && ms >= 0) {
        keptFor = file;
        writeSidecar(sidecar);
      } else {
        Files.deleteIfExists(file);
        Files.deleteIfExists(sidecar);
      }
    } catch (IOException e) {
      System.err.println("[apksim] could not remove the recording " + file + ": " + e);
    }
  }

  /**
   * DIR/&lt;class&gt;/&lt;method&gt;-&lt;hash&gt;.json beside the movie: when its first frame (t = 0) was taken in wall-clock time, so a
   * test's own timestamps (Allure steps under --realtime-clock) can be placed on the movie's timeline.
   */
  private static void writeSidecar(Path sidecar) throws IOException {
    long start = usingMp4 ? Mp4Recorder.lastStartEpochMs : MjpegRecorder.lastStartEpochMs;
    long dur = usingMp4 ? Mp4Recorder.lastDurationMs : MjpegRecorder.lastDurationMs;
    String json = "{\"start_epoch_ms\": " + start + ", \"duration_ms\": " + dur + ", \"fps\": " + FPS + ", \"width\": "
        + w + ", \"height\": " + h + ", \"format\": \"" + (usingMp4 ? "mp4" : "avi") + "\"}\n";
    Files.writeString(sidecar, json);
  }
}
