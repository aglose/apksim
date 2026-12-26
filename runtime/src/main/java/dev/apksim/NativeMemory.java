package dev.apksim;

import dalvik.system.VMRuntime;
import org.robolectric.annotation.Implementation;
import org.robolectric.annotation.Implements;
import org.robolectric.shadows.ShadowVMRuntime;

/**
 * Native memory towards collection, as ART counts it. A Bitmap's pixels, HWUI's buffers and the framework's other
 * native allocations are freed by a Cleaner once their Java object is collected, but HotSpot never counts them: a
 * Bitmap is ~100 bytes of Java heap for ~1 MB of pixels, so an app that binds a new picture per list row and scrolls
 * made gigabytes of garbage pixels before its 64 MB young generation filled (8.5 GB flinging the test app's
 * `apksim://bitmaps?list=1`, still 6.2 GB idle afterwards). ART collects when native allocations have grown past a
 * threshold since the last collection; this does the same.
 *
 * <p>The framework reports every native allocation it registers ({@code NativeAllocationRegistry}): one of 300 KB or
 * more (a Bitmap's pixels) and every 384th smaller one call {@code VMRuntime.notifyNativeAllocationsInternal}, a no-op
 * in Robolectric, and non-malloced ones {@code registerNativeAllocation(bytes)}. Each call (at most every 5 ms) reads
 * the process's footprint; past {@code -Dapksim.nativeGcMB} (64) above what the last collection left, a thread of
 * its own runs a young collection (HeapTrim's: eden filled with garbage), then a full one if the young one gave back
 * less than a quarter of that, or what young ones left has added up to twice that since the last full one (the
 * pixels' objects had reached the old generation). Full collections stop the app
 * (~100 ms), so at most one every 2 s. A collection that gives nothing back doubles the threshold, up to 8 times
 * (a large live set is not garbage). On a Mac a productive young collection halves the default growth allowance for
 * the next young collection only. Running instances only (SimRunner): test runs
 * keep Robolectric's behaviour; enabled on macOS (phys_footprint) and Linux (RssAnon + malloc_trim) from 2 s after the
 * first frame ({@link #start}). {@code -Dapksim.nativeGcMB=0} turns it off.
 */
final class NativeMemory {
  private NativeMemory() {}

  static final long THRESHOLD = Long.getLong("apksim.nativeGcMB", 64) << 20;
  private static final boolean ADAPTIVE_YOUNG = HostOs.MAC && System.getProperty("apksim.nativeGcMB") == null;
  private static final boolean LOG = Boolean.getBoolean("apksim.nativeGc.log");
  private static final long CHECK_EVERY_NANOS = 5_000_000L;
  private static final long FULL_EVERY_NANOS = 2_000_000_000L;

  private static volatile boolean started;
  private static volatile long nextCheck;
  /** The footprint the last collection left, -1 before the first check. */
  private static volatile long floor = -1;
  private static volatile long threshold = THRESHOLD;
  private static volatile boolean collecting;
  private static long lastFull;
  /** The footprint the last full collection left, -1 before one. */
  private static long fullFloor = -1;
  private static int young, full;

  /** Enabled on both macOS (phys_footprint) and Linux (RssAnon from /proc/self/status). */
  static boolean on() {
    return THRESHOLD > 0;
  }

  /**
   * The app's first frame (Host): counting starts 2 s later. A launch grows by far more than the threshold (the app's
   * classes, heap and first screen), and a collection then would only slow it; a standby never counts.
   */
  static void start() {
    if (started || !on()) return;
    nextCheck = System.nanoTime() + 2_000_000_000L;
    started = true;
  }

  /** A native allocation was registered: checks the footprint now and then. Any thread. */
  static void allocated() {
    long now = System.nanoTime();
    if (!started || now - nextCheck < 0 || collecting) return;
    nextCheck = now + CHECK_EVERY_NANOS;
    long fp = Footprint.anonBytes();
    if (fp < 0) return;
    long f = floor;
    if (f < 0 || fp < f) {
      floor = fp;
      return;
    }
    if (fp - f <= threshold) return;
    synchronized (NativeMemory.class) {
      if (collecting) return;
      collecting = true;
    }
    Thread t = new Thread(() -> collect(fp), "apksim-native-gc");
    t.setDaemon(true);
    t.start();
  }

  private static void collect(long before) {
    try {
      long t0 = System.nanoTime();
      boolean wentFull = !HeapTrim.youngCollection();
      if (wentFull) lastFull = System.nanoTime();
      long after = settled();
      // A speculative young collection must not bring a full pause forward if the growth turns out to be live.
      boolean old = (threshold >= THRESHOLD && before - after < threshold / 4)
          || (fullFloor >= 0 && after - fullFloor > 2 * THRESHOLD);
      if (old && !wentFull && System.nanoTime() - lastFull > FULL_EVERY_NANOS) {
        // The garbage is old: the pictures' Bitmaps were promoted before their rows went (all of it, or what each
        // young collection leaves, adding up).
        System.gc();
        lastFull = System.nanoTime();
        wentFull = true;
        after = settled();
        fullFloor = after;
      }
      if (wentFull) {
        full++;
        fullFloor = after;
      } else {
        young++;
      }
      threshold = nextThreshold(threshold, before - after, wentFull, ADAPTIVE_YOUNG);
      floor = after;
      if (LOG) {
        System.err.printf("[apksim] native gc: %s, %d ms, footprint %d -> %d MB, next past +%d MB (%d young, %d full)%n",
            wentFull ? "full" : "young", (System.nanoTime() - t0) / 1_000_000, before >> 20, after >> 20,
            threshold >> 20, young, full);
      }
    } catch (Throwable e) {
      // Never the app's problem.
    } finally {
      collecting = false;
    }
  }

  // Streamed pictures die young. While the young collection gives back at least half the growth allowance,
  // ask sooner. Live growth (the app's own cache) still backs off, up to eight times the normal allowance.
  static long nextThreshold(long current, long freed, boolean full, boolean adaptive) {
    if (freed < current / 4) return Math.min(current * 2, THRESHOLD * 8);
    if (adaptive && !full && freed >= current / 2) return THRESHOLD / 2;
    return THRESHOLD;
  }

  /** The footprint once the collection's Cleaners have freed what they free (they run just after it, on their thread). */
  private static long settled() throws InterruptedException {
    Thread.sleep(50);
    if (!HostOs.MAC) HeapTrim.trimMalloc();
    long fp = Footprint.anonBytes();
    for (int i = 0; i < 4; i++) {
      Thread.sleep(25);
      if (!HostOs.MAC) HeapTrim.trimMalloc();
      long next = Footprint.anonBytes();
      if (next >= fp - (1 << 20)) return Math.min(fp, next);
      fp = next;
    }
    return fp;
  }

  /**
   * Exposes the host-matching instruction set from {@code VMRuntime.vmInstructionSet()} in both running
   * instances and test runs (Robolectric leaves it unshadowed, returning null; issue 1400).
   */
  @Implements(value = VMRuntime.class, isInAndroidSdk = false)
  public static class ShadowSimVMRuntime extends ShadowVMRuntime {
    @Implementation
    protected String vmInstructionSet() {
      String isa = VMRuntime.getCurrentInstructionSet();
      return isa != null ? isa : HostOs.instructionSet();
    }
  }

  /** The framework's native allocation reports reach {@link #allocated}. Running instances only (SimRunner). */
  @Implements(value = VMRuntime.class, isInAndroidSdk = false)
  public static class ShadowNativeCountingVMRuntime extends ShadowSimVMRuntime {
    @Implementation
    protected void notifyNativeAllocationsInternal() {
      allocated();
    }

    @Implementation
    protected void registerNativeAllocation(long bytes) {
      if (bytes >= 300_000) allocated();
    }
  }
}
