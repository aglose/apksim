package android.media;

import android.util.Size;

/** A picture size and rate a codec keeps up with, counted in blocks of 16 by 16. */
public final class MediaCodecInfo$VideoCapabilities$PerformancePoint {
  private static MediaCodecInfo$VideoCapabilities$PerformancePoint p(int w, int h, int rate) { return new MediaCodecInfo$VideoCapabilities$PerformancePoint(w, h, rate); }
  public static final MediaCodecInfo$VideoCapabilities$PerformancePoint
      SD_24 = p(720, 480, 24), SD_25 = p(720, 576, 25), SD_30 = p(720, 480, 30), SD_48 = p(720, 480, 48), SD_50 = p(720, 576, 50), SD_60 = p(720, 480, 60),
      HD_24 = p(1280, 720, 24), HD_25 = p(1280, 720, 25), HD_30 = p(1280, 720, 30), HD_50 = p(1280, 720, 50), HD_60 = p(1280, 720, 60),
      HD_100 = p(1280, 720, 100), HD_120 = p(1280, 720, 120), HD_200 = p(1280, 720, 200), HD_240 = p(1280, 720, 240),
      FHD_24 = p(1920, 1080, 24), FHD_25 = p(1920, 1080, 25), FHD_30 = p(1920, 1080, 30), FHD_50 = p(1920, 1080, 50), FHD_60 = p(1920, 1080, 60),
      FHD_100 = p(1920, 1080, 100), FHD_120 = p(1920, 1080, 120), FHD_200 = p(1920, 1080, 200), FHD_240 = p(1920, 1080, 240),
      UHD_24 = p(3840, 2160, 24), UHD_25 = p(3840, 2160, 25), UHD_30 = p(3840, 2160, 30), UHD_50 = p(3840, 2160, 50), UHD_60 = p(3840, 2160, 60),
      UHD_100 = p(3840, 2160, 100), UHD_120 = p(3840, 2160, 120), UHD_200 = p(3840, 2160, 200), UHD_240 = p(3840, 2160, 240);

  private final int across, down, rate, blockWide, blockHigh;
  private final long blocksPerSecond;

  public MediaCodecInfo$VideoCapabilities$PerformancePoint(int width, int height, int rate) { this(width, height, rate, rate, new Size(16, 16)); }
  public MediaCodecInfo$VideoCapabilities$PerformancePoint(int width, int height, int rate, int max, Size block) {
    powerOfTwo(block.getWidth(), "block width");
    powerOfTwo(block.getHeight(), "block height");
    blockWide = Math.max(1, (block.getWidth() + 15) / 16);
    blockHigh = Math.max(1, (block.getHeight() + 15) / 16);
    across = up(up(Math.max(1, width), 16), blockWide) * blockWide;
    down = up(up(Math.max(1, height), 16), blockHigh) * blockHigh;
    this.rate = Math.max(1, Math.max(rate, max)); // Media3 asks with -1 for a stream that does not say
    blocksPerSecond = (long) Math.max(1, rate) * across * down;
  }
  private static void powerOfTwo(int value, String what) {
    if (value == 0 || (value & value - 1) != 0) throw new IllegalArgumentException(what + " (" + value + ") must be a power of 2");
  }
  private static int up(int n, int by) { return (n + by - 1) / by; }

  public boolean covers(MediaFormat format) {
    return covers(p(format.getInteger(MediaFormat.KEY_WIDTH, 0), format.getInteger(MediaFormat.KEY_HEIGHT, 0), Math.round((float) Math.ceil(format.getNumber(MediaFormat.KEY_FRAME_RATE, 0).doubleValue()))));
  }
  public boolean covers(MediaCodecInfo$VideoCapabilities$PerformancePoint o) {
    int wide = Math.max(blockWide, o.blockWide), high = Math.max(blockHigh, o.blockHigh);
    long mine = (long) up(across, wide) * wide * up(down, high) * high, its = (long) up(o.across, wide) * wide * up(o.down, high) * high;
    return mine >= its && rate >= o.rate && blocksPerSecond >= o.blocksPerSecond;
  }
  @Override public int hashCode() { return rate; }
  @Override public boolean equals(Object o) { return o instanceof MediaCodecInfo$VideoCapabilities$PerformancePoint && covers((MediaCodecInfo$VideoCapabilities$PerformancePoint) o) && ((MediaCodecInfo$VideoCapabilities$PerformancePoint) o).covers(this); }
  @Override public String toString() {
    long at = (blocksPerSecond + (long) across * down - 1) / ((long) across * down);
    return "PerformancePoint(" + across * 16 + "x" + down * 16 + "@" + at + (at < rate ? ", max " + rate + "fps" : "")
        + (blockWide > 1 || blockHigh > 1 ? ", " + blockWide * 16 + "x" + blockHigh * 16 + " blocks" : "") + ")";
  }
}
