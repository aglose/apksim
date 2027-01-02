package dev.apksim.video;

/**
 * VP9 encoding of the screen for `apksim serve`'s video stream ({@code FrameStream}) on Linux
 * (native/linux/vp9enc_linux.c, which opens libvpx at run time). Each call gives one raw VP9 frame with a leading
 * keyframe flag byte (1 for a keyframe, 0 for a delta) and no frame reordering. Null from {@link #open} when there
 * is no VP9 encoder here (macOS, or Linux without libvpx): the stream falls back to H.264 or JPEG.
 */
public final class Vp9Encoder implements VideoEncoder {
  private static final boolean AVAILABLE = load();
  private final long handle;
  public final int width;
  public final int height;

  private Vp9Encoder(long handle, int width, int height) {
    this.handle = handle;
    this.width = width;
    this.height = height;
  }

  private static boolean load() {
    try {
      java.nio.file.Path lib = dev.apksim.HostOs.runtimeLib("libvp9enc");
      if (!java.nio.file.Files.exists(lib)) return false;
      System.load(lib.toString());
      return nativeAvailable();
    } catch (Throwable t) {
      return false;
    }
  }

  public static boolean available() {
    return AVAILABLE;
  }

  private static volatile Boolean works;

  /**
   * Whether a VP9 encoder opens and gives a keyframe here (once per process: a small grey frame), so that a stream is
   * offered as VP9 only where it can be.
   */
  public static boolean works() {
    Boolean w = works;
    if (w != null) return w;
    synchronized (Vp9Encoder.class) {
      if (works != null) return works;
      boolean ok = false;
      if (AVAILABLE) {
        try (Vp9Encoder e = open(64, 64, 500)) {
          if (e != null) {
            byte[] grey = new byte[64 * 64 * 4];
            java.util.Arrays.fill(grey, (byte) 0x80);
            byte[] unit = nativeEncode(e.handle, grey, 64 * 4, true, 0, true);
            ok = unit != null && unit.length > 1 && unit[0] == 1;
          }
        } catch (Throwable t) {
          System.err.println("[apksim] no VP9 encoder: " + t);
        }
      }
      works = ok;
      return ok;
    }
  }

  public static Vp9Encoder open(int w, int h, int kbps) {
    if (!AVAILABLE) return null;
    int ew = w & ~1;
    int eh = h & ~1;
    if (ew < 16 || eh < 16) return null;
    long handle = nativeOpen(ew, eh, kbps);
    return handle == 0 ? null : new Vp9Encoder(handle, ew, eh);
  }

  @Override
  public int width() {
    return width;
  }

  @Override
  public int height() {
    return height;
  }

  @Override
  public byte[] encode(byte[] pixels, int stride, long micros, boolean key) {
    return nativeEncode(handle, pixels, stride, VideoToolbox.BITMAP_BGRA, micros, key);
  }

  @Override
  public boolean setBitrate(int kbps) {
    return nativeSetBitrate(handle, kbps);
  }

  @Override
  public void close() {
    nativeClose(handle);
  }

  private static native boolean nativeAvailable();

  private static native long nativeOpen(int w, int h, int kbps);

  private static native boolean nativeSetBitrate(long handle, int kbps);

  private static native byte[] nativeEncode(long handle, byte[] pixels, int stride, boolean bgra, long micros, boolean key);

  private static native void nativeClose(long handle);
}
