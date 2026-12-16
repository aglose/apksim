package dev.apksim.video;

/**
 * Opus encoding of the app's sound for a serve tab that asked for it ({@link OpusTap}): AudioToolbox's Opus encoder on
 * macOS (native/opusenc.m), libopus opened at run time on Linux (native/linux/opusenc_linux.c, libopus0 in the image).
 * 48 kHz input, one 20 ms packet per call, OPUS_APPLICATION_AUDIO (music and speech; the Mac's encoder has no other),
 * VBR at {@link #STEREO_BPS} for two channels and {@link #MONO_BPS} for one (docs/internals/serve-and-beam.md "Opus").
 * Null from {@link #open} where there is no encoder: such a tab gets 16-bit PCM, as one that did not ask.
 */
public final class OpusEncoder implements OpusTap.Encoder {
  public static final int RATE = 48_000;
  /** Samples per channel in a packet: 20 ms. */
  public static final int FRAME = 960;
  static final int STEREO_BPS = 96_000;
  static final int MONO_BPS = 64_000;
  private static final boolean AVAILABLE = load();
  private static volatile Boolean works;

  private final long handle;
  public final int channels;
  /** The encoder's delay in samples: a packet's decoded sound is its input this much later. */
  public final int lookahead;

  private OpusEncoder(long handle, int channels) {
    this.handle = handle;
    this.channels = channels;
    this.lookahead = Math.max(0, nativeLookahead(handle));
  }

  private static boolean load() {
    try {
      java.nio.file.Path lib = dev.apksim.HostOs.runtimeLib("libaudioenc");
      if (!java.nio.file.Files.exists(lib)) return false;
      System.load(lib.toString());
      return nativeAvailable();
    } catch (Throwable t) {
      return false;
    }
  }

  /** Whether an encoder opens and gives a packet here (once per process), so that Opus is sent only where it can be. */
  public static boolean works() {
    Boolean w = works;
    if (w != null) return w;
    synchronized (OpusEncoder.class) {
      if (works != null) return works;
      boolean ok = false;
      try (OpusEncoder e = open(2)) {
        ok = e != null && e.encode(new short[FRAME * 2], 0, new byte[1500]) > 0;
      } catch (Throwable t) {
        System.err.println("[apksim] no Opus encoder: " + t);
      }
      works = ok;
      return ok;
    }
  }

  /** An encoder for 1 or 2 channels at 48 kHz, or null. */
  public static OpusEncoder open(int channels) {
    if (!AVAILABLE || channels < 1 || channels > 2) return null;
    long h = nativeOpen(channels, channels == 2 ? STEREO_BPS : MONO_BPS, FRAME, false, 10);
    return h == 0 ? null : new OpusEncoder(h, channels);
  }

  @Override
  public int lookahead() {
    return lookahead;
  }

  /** One packet from {@link #FRAME} interleaved samples per channel of [pcm] from [offset]: its length in [out], or <= 0. */
  @Override
  public int encode(short[] pcm, int offset, byte[] out) {
    return nativeEncode(handle, pcm, offset, out);
  }

  @Override
  public void close() {
    nativeClose(handle);
  }

  private static native boolean nativeAvailable();

  private static native long nativeOpen(int channels, int bitrate, int frame, boolean lowDelay, int complexity);

  private static native int nativeLookahead(long handle);

  private static native int nativeEncode(long handle, short[] pcm, int offset, byte[] out);

  private static native void nativeClose(long handle);
}
