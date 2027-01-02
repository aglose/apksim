package dev.apksim.video;

/** H.264 of the screen for a stream of it (FrameStream), from the same library as {@link MacCodecs}. */
public final class ScreenEncoder implements VideoEncoder {
  private final long handle;
  private final int width, height;

  private ScreenEncoder(long handle, int width, int height) {
    this.handle = handle;
    this.width = width;
    this.height = height;
  }

  private static final class Probe {
    static final boolean WORKS = probe();

    private static boolean probe() {
      if (!MacCodecs.h264Library()) return false;
      try (ScreenEncoder e = create(64, 64, 500)) {
        byte[] unit = e == null ? null : e.encode(new byte[64 * 64 * 4], 64 * 4, 0, true);
        return unit != null && unit.length > 1 && unit[0] == 1;
      } catch (LinkageError old) { return false; }
    }
  }

  /** Whether an encoder opens and gives a keyframe here. */
  public static boolean works() { return Probe.WORKS; }

  /** For frames of this size, or its even part, or null. */
  public static ScreenEncoder open(int w, int h, int kbps) { return works() ? create(w, h, kbps) : null; }

  private static ScreenEncoder create(int w, int h, int kbps) {
    int ew = w & ~1, eh = h & ~1;
    long handle = ew < 16 || eh < 16 ? 0 : H264Encoder.nativeOpen(ew, eh, kbps);
    return handle == 0 ? null : new ScreenEncoder(handle, ew, eh);
  }

  @Override public int width() { return width; }
  @Override public int height() { return height; }
  @Override public boolean setBitrate(int kbps) { return H264Encoder.nativeSetBitrate(handle, kbps); }
  @Override public byte[] encode(byte[] bgra, int stride, long micros, boolean key) {
    return H264Encoder.nativeEncode(handle, bgra, stride, true, micros, key);
  }
  @Override public void close() { H264Encoder.nativeClose(handle); }
}
