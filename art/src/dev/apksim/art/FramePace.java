package dev.apksim.art;

import java.util.Arrays;
import java.util.Locale;

/**
 * How evenly the main thread's frames came since somebody last asked, for the {@code frames} command. Only the guest's own
 * work is measured: input, messages, layout and recording. A window's pixels are drawn afterwards, and headless nobody's are.
 */
final class FramePace {
  private final long[] intervals = new long[8192], work = new long[8192];
  private int count;
  private long last = Long.MIN_VALUE, busy;
  private boolean idle = true;

  /** The main loop has nothing to do for longer than a frame. The time up to the next frame is a pause, not a late frame. */
  void idle() { idle = true; }

  /** One turn of the main loop, of which some drew a frame. */
  void turn(long start, long end, boolean drew) {
    busy += end - start;
    if (!drew) return;
    if (!idle && last != Long.MIN_VALUE && count < intervals.length) {
      intervals[count] = start - last;
      work[count++] = busy;
    }
    idle = false;
    last = start;
    busy = 0;
  }

  private static double at(long[] sorted, int percent) { return sorted[Math.min(sorted.length - 1, sorted.length * percent / 100)] / 1e6; }

  void reset() { count = 0; }

  /** The same frames for {@code dumpsys gfxinfo}. It leaves them for the next {@link #read}. */
  String summary(long period) {
    long[] did = Arrays.copyOf(work, count);
    Arrays.sort(did);
    long janky = Arrays.stream(did).filter(v -> v > period).count();
    StringBuilder out = new StringBuilder("Total frames rendered: " + count + "\n");
    out.append(String.format(Locale.ROOT, "Janky frames: %d (%.2f%%)\n", janky, count == 0 ? 0 : 100.0 * janky / count));
    for (int percent : new int[]{50, 90, 95, 99})
      out.append(percent).append("th percentile: ").append(count == 0 ? 0 : Math.round(at(did, percent))).append("ms\n");
    return out.toString();
  }

  /** Percentiles since the last call, against the period of one frame. */
  String read(long period) {
    if (count == 0) return "no frames in a row";
    long[] sorted = Arrays.copyOf(intervals, count), did = Arrays.copyOf(work, count);
    Arrays.sort(sorted);
    Arrays.sort(did);
    count = 0;
    // The loop waits in steps of up to a millisecond, so a frame may start that much late and still be the next one.
    long within = Arrays.stream(sorted).filter(v -> v <= period + 1_200_000L).count(), fits = Arrays.stream(did).filter(v -> v <= period).count();
    return String.format(Locale.ROOT, "in a row %d: avg=%.1f fps, interval p50=%.1fms p95=%.1fms p99=%.1fms max=%.1fms, on %d Hz pace: %d%%, "
            + "work p50=%.1fms p95=%.1fms p99=%.1fms, within a frame: %d%%", sorted.length, sorted.length / (Arrays.stream(sorted).sum() / 1e9),
        at(sorted, 50), at(sorted, 95), at(sorted, 99), sorted[sorted.length - 1] / 1e6, Math.round(1e9 / period), within * 100 / sorted.length,
        at(did, 50), at(did, 95), at(did, 99), fits * 100 / did.length);
  }
}
