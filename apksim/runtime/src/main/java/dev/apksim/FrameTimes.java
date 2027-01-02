package dev.apksim;

/**
 * How long each frame took, from the start of its recording on the main thread until it was shown, since launch or the
 * last `dumpsys gfxinfo PKG reset`. Kept apart from the `fps` and `frames` commands' counters, which each read starts
 * over. Buckets of 0.1 ms; a frame of half a second or more is in the last one.
 */
final class FrameTimes {
  private static final long BUCKET_NANOS = 100_000;
  private static final int[] BUCKETS = new int[5001];
  /** The same of the longer stage, recording or drawing. */
  private static final int[] STAGES = new int[BUCKETS.length];
  private static long since = System.nanoTime();

  private FrameTimes() {}

  /** Raster thread, once a frame: how long it took in all, and the longer of its two stages. */
  static synchronized void add(long nanos, long stageNanos) {
    STAGES[(int) Math.min(STAGES.length - 1, Math.max(0, stageNanos) / BUCKET_NANOS)]++;
    BUCKETS[(int) Math.min(BUCKETS.length - 1, Math.max(0, nanos) / BUCKET_NANOS)]++;
  }

  /** At the start of a launch (a standby's JVM is older than it), and for `gfxinfo reset`. */
  static synchronized void reset() {
    java.util.Arrays.fill(BUCKETS, 0);
    java.util.Arrays.fill(STAGES, 0);
    since = System.nanoTime();
  }

  /** The lines a device's gfxinfo has under "Stats since". A frame is janky when recording or drawing it, which overlap,
   * took longer than the display's period: the next one is late then. The percentiles are of the whole time. */
  static synchronized String summary(long uptimeMillis, float refreshRate) {
    long total = 0, janky = 0;
    double periodNanos = 1e9 / refreshRate;
    for (int i = 0; i < BUCKETS.length; i++) {
      total += BUCKETS[i];
      if (i * (double) BUCKET_NANOS >= periodNanos) janky += STAGES[i];
    }
    long sinceUptime = Math.max(0, uptimeMillis * 1_000_000 - (System.nanoTime() - since));
    StringBuilder b = new StringBuilder("Stats since: " + sinceUptime + "ns\n");
    b.append("Total frames rendered: ").append(total).append('\n');
    b.append(String.format(java.util.Locale.ROOT, "Janky frames: %d (%.2f%%)\n", janky, total == 0 ? 0 : 100.0 * janky / total));
    for (int p : new int[] {50, 90, 95, 99}) b.append(p).append("th percentile: ").append(percentile(total, p)).append("ms\n");
    return b.toString();
  }

  private static long percentile(long total, int p) {
    long want = (long) Math.ceil(total * p / 100.0), seen = 0;
    if (total == 0) return 0;
    for (int i = 0; i < BUCKETS.length; i++) {
      seen += BUCKETS[i];
      if (seen >= want) return Math.round((i + 0.5) * BUCKET_NANOS / 1e6);
    }
    return 0;
  }
}
