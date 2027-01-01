package dev.apksim.video;

import java.io.IOException;

/**
 * A WAV or a FLAC file as MediaExtractor gives it to an app, on both engines: one track of PCM of 16 bits, whatever the
 * file's samples are, from any sample on, as Android's own extractors do. Only mediaserver gets floats from them. The
 * A-law or mu-law of a WAV comes as it is, for a decoder. {@link SoundReader} reads a WAV with this too.
 */
final class Pcm {
  /** A device's extractor has buffers of this size for a WAV. */
  private static final int WAV_BUFFER = 1 << 15;

  final String mime;
  final int rate, channels;
  final long frames;
  /** The bytes of the sound in the file: of all of it for a FLAC. */
  final long bytes;
  /** The most that one sample of the track has. */
  final int most;

  private final MediaProbe.Source in;
  private final Flac flac;
  private final long from;
  private final int width;  // the bytes of a sample in a WAV
  private final boolean floats, coded;
  private final int piece;  // frames
  private long at;

  private Pcm(Flac f, long length) {
    flac = f;
    in = null;
    mime = "audio/raw";
    rate = f.rate;
    channels = f.channels;
    frames = f.total;
    bytes = length;
    piece = f.block;
    from = 0;
    width = 2;
    floats = coded = false;
    most = piece * channels * 2;
  }

  private Pcm(MediaProbe.Source in, int code, int rate, int channels, int width, long from, long bytes) {
    this.in = in;
    flac = null;
    this.rate = rate;
    this.channels = channels;
    this.width = width;
    this.from = from;
    this.bytes = bytes;
    floats = code == 3;
    coded = code == 6 || code == 7;
    mime = coded ? code == 6 ? "audio/g711-alaw" : "audio/g711-mlaw" : "audio/raw";
    frames = bytes / (width * channels);
    piece = (width == 1 ? WAV_BUFFER / 2 : WAV_BUFFER) / (width * channels);
    most = WAV_BUFFER;
  }

  /** Null for another file, and for a WAV that holds something else, such as ADPCM. */
  static Pcm of(MediaProbe.Source in) throws IOException {
    Flac f = Flac.of(in);
    return f != null ? new Pcm(f, in.length()) : wav(in, false);
  }

  /** [open]: a length of 0, which a recorder writes before it knows better, is all that follows. A device's extractor finds no sound then. */
  static Pcm wav(MediaProbe.Source in, boolean open) throws IOException {
    long length = in.length();
    byte[] h = new byte[12], f = null;
    if (!Mp4.fill(in, 0, h, 12) || !is(h, 0, "RIFF") || !is(h, 8, "WAVE")) return null;
    for (long p = 12; p + 8 <= length && Mp4.fill(in, p, h, 8); ) {
      long size = le(h, 4, 4);
      if (is(h, 0, "fmt ")) {
        f = new byte[(int) Math.min(size, 40)];
        if (f.length < 16 || !Mp4.fill(in, p + 8, f, f.length)) return null;
      } else if (is(h, 0, "data")) {
        if (f == null) return null;
        int code = (int) le(f, 0, 2);
        if (code == 0xfffe && f.length >= 26) code = (int) le(f, 24, 2);  // extensible: the real one is in its GUID
        int channels = (int) le(f, 2, 2), rate = (int) le(f, 4, 4), bits = (int) le(f, 14, 2);
        boolean known = code == 1 && (bits == 8 || bits == 16 || bits == 24 || bits == 32) || code == 3 && bits == 32 || (code == 6 || code == 7) && bits == 8;
        if (!known || channels < 1 || channels > 12 || rate < 1) return null;
        long there = length - p - 8;
        return new Pcm(in, code, rate, channels, bits / 8, p + 8, open && size == 0 ? there : Math.min(size, there));
      }
      p += 8 + size + (size & 1);
    }
    return null;
  }

  boolean raw() {
    return !coded;
  }

  String container() {
    return flac == null ? "audio/wav" : "audio/flac";
  }

  long durationUs() {
    return us(frames);
  }

  private long us(long frame) {
    return frame * 1_000_000 / rate;
  }

  /** Whether there is another piece. */
  boolean more() {
    return at < frames;
  }

  long timeUs() {
    return us(at);
  }

  /** To the sample of that time itself: each one is a key frame. */
  void seek(long us) {
    at = us < 0 ? 0 : us >= durationUs() ? frames : us * rate / 1_000_000;
  }

  /** A FLAC's pieces are its frames where they are all of one length, or the rest of one after a seek. */
  private int now() {
    return (int) Math.min(flac == null ? piece : piece - at % piece, frames - at);
  }

  /** The bytes of this piece. */
  int size() {
    return now() * channels * (coded ? 1 : 2);
  }

  boolean advance() {
    at += now();
    return more();
  }

  /** This piece, or null when the file was cut short under it. */
  byte[] read() throws IOException {
    byte[] out = new byte[size()];
    if (flac != null) {
      flac.bytes(at, out, 0, out.length);
      return out;
    }
    if (coded) return Mp4.fill(in, from + at * channels, out, out.length) ? out : null;
    short[] pcm = samples(at, now());
    if (pcm == null) return null;
    for (int i = 0; i < pcm.length; i++) {
      out[i * 2] = (byte) pcm[i];
      out[i * 2 + 1] = (byte) (pcm[i] >> 8);
    }
    return out;
  }

  /** A WAV's samples, interleaved, or null when the file was cut short. */
  short[] samples(long frame, int count) throws IOException {
    byte[] b = new byte[count * channels * width];
    if (!Mp4.fill(in, from + frame * channels * width, b, b.length)) return null;
    short[] out = new short[count * channels];
    for (int i = 0; i < out.length; i++) {
      int p = i * width;
      out[i] = floats ? (short) Math.max(-32768, Math.min(32767, Math.round(Float.intBitsToFloat((int) le(b, p, 4)) * 32768f)))
          : width == 1 ? (short) ((b[p] & 0xff) - 128 << 8)
          : (short) (b[p + width - 2] & 0xff | b[p + width - 1] << 8);
    }
    return out;
  }

  private static boolean is(byte[] b, int at, String tag) {
    for (int i = 0; i < 4; i++) if (b[at + i] != tag.charAt(i)) return false;
    return true;
  }

  private static long le(byte[] b, int off, int n) {
    long v = 0;
    for (int i = n - 1; i >= 0; i--) v = v << 8 | b[off + i] & 0xff;
    return v;
  }
}
