package dev.apksim.gpu;

/**
 * Decisions to leave a draw or an effect to HWUI. Count at the decision, not on every playback of a
 * display list. Software canvases and effect setters can also run on workers. Only Host reads intervals.
 */
public final class GpuFallbacks {
  enum Reason {
    shaderDisabled, shaderTranslation, shaderCompile, shaderSize, shaderInput, shaderSampling,
    shaderTexture, shaderMatrix, shaderPicture, shaderSlots, shaderMetal,
    layerPlainNode, layerBlur, layerChain, layerOther, layerDisabled, layerInputs, layerWaiting,
    layerSize, layerMetal, layerFailed,
    bitmapSmall, bitmapConfig, bitmapNew, bitmapBudget, bitmapSource, bitmapUnaligned, bitmapDensity, bitmapResample;

    private long count;
    private long previous;

    void hit() {
      synchronized (GpuFallbacks.class) {
        count++;
        total++;
      }
    }

    long count() {
      synchronized (GpuFallbacks.class) {
        return count;
      }
    }

    <T> T reject() {
      hit();
      return null;
    }
  }

  private static volatile long total;
  private static long atSync, peak, affected;

  private GpuFallbacks() {}

  public static long total() {
    return total;
  }

  /** One sample per HWUI sync, including work since the previous recording. No per-frame snapshots. */
  public static void frame() {
    long now = total();
    if (now != atSync) {
      peak = Math.max(peak, now - atSync);
      affected++;
      atSync = now;
    }
  }

  /** 'frames' takes deltas. 'shaders' never consumes them. */
  public static synchronized String report(boolean interval) {
    StringBuilder reasons = new StringBuilder();
    long sum = 0;
    for (Reason r : Reason.values()) {
      long n = r.count();
      long value = interval ? n - r.previous : n;
      if (interval) r.previous = n;
      if (value != 0) reasons.append(' ').append(r).append('=').append(value);
      sum += value;
    }
    String frames = "";
    if (interval) {
      frames = " affectedFrames=" + affected + " peakPerFrame=" + peak;
      affected = peak = 0;
      atSync = total;  // leave no unsynced decisions for the next interval
    }
    return "gpuFallbacks=" + sum + frames + reasons;
  }
}
