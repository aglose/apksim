package dev.apksim.video;

import java.io.IOException;
import java.util.Arrays;

/**
 * A FLAC file's sound as 16-bit PCM from any place in it, after RFC 9639, for {@link SoundReader} and for ART's
 * ContainerReader, or that of one frame after another, for MediaCodec on both engines. In Java, so that a Mac and Linux have the same one: it is lossless, and the decoder is small. Samples of more than
 * 16 bits lose the lowest. A damaged frame is silent, and so is what is missing between two. JDK types only. One thread at a time.
 */
final class Flac {
  final int rate, channels;
  /** The samples of each channel: what the header says, or, when it says nothing, where the last frame ends. */
  final long total;
  private long end;  // where the sound ends: before [total] in a file that was cut short, once that is known
  private final long origin;  // the number of the first sample: a file cut out of a longer one can keep the numbers
  private final int bits, block;  // of a sample; the most samples of a frame, and of every one but the last where that is fixed
  private final long first;  // where the frames begin
  private MediaProbe.Source in;  // null for frames that come one by one
  private long length;

  private byte[] buffer;
  private long bufferAt;
  private int buffered;
  private long at;  // the next byte to take
  private long held;  // bits taken and not used
  private int holds;
  private int crc8, crc16;

  private final long[][] pcm;
  private long start;  // the first sample of the frame in [pcm]
  private int size;  // its samples, 0 when there is none
  private long place;  // the next sample to give

  /** Null for a file that is not FLAC, or none that is read here, such as one that claims more than it has room for. */
  static Flac of(MediaProbe.Source in) throws IOException {
    byte[] h = new byte[42];
    if (!Mp4.fill(in, 0, h, 42) || h[0] != 'f' || h[1] != 'L' || h[2] != 'a' || h[3] != 'C' || (h[4] & 127) != 0) return null;
    long p = 4, length = in.length();
    for (boolean last = false; !last; ) {
      byte[] b = new byte[4];
      if (!Mp4.fill(in, p, b, 4)) return null;
      last = b[0] < 0;
      p += 4 + ((b[1] & 255) << 16 | (b[2] & 255) << 8 | b[3] & 255);
    }
    Flac f = new Flac(in, length, p, h);
    if (f.rate < 1 || f.rate > 384000 || f.bits < 4 || f.block < 1 || f.total < 1) return null;
    return f.total / f.block > length / 10 ? null : f;  // a frame is ten bytes at least
  }

  /** A FLAC file as MediaExtractor gives it, as Android's own extractor does: one track of raw PCM. Null for another file. */
  static Mp4 extracted(MediaProbe.Source in) throws IOException {
    Flac f = of(in);
    if (f == null) return null;
    int step = f.channels * 2, chunk = Math.max(1, 4096 / step);
    if (f.total > (long) Mp4.SAMPLES_MAX * chunk) return null;
    Mp4.Track t = new Mp4.Track();
    t.id = 1;
    t.mime = "audio/raw";
    t.rate = f.rate;
    t.channels = f.channels;
    t.durationUs = f.total * 1_000_000 / f.rate;
    for (long at = 0; at < f.total; at += chunk) t.add(at * step, (int) Math.min(chunk, f.total - at) * step, at * 1_000_000 / f.rate, true);
    return Mp4.of(new MediaProbe.Source() {
      @Override public long length() { return f.total * step; }
      @Override public int read(long pos, byte[] b, int off, int len) throws IOException {
        f.bytes(pos / step, b, off, len);
        return len;
      }
    }, t);
  }

  /** The PCM from a sample on, little-endian: what a file that was cut short lacks is silent. */
  void bytes(long sample, byte[] out, int off, int len) throws IOException {
    if (place != sample) seek(sample);
    int step = channels * 2, to = off + len;
    for (short[] pcm; to - off >= step && (pcm = next((to - off) / step)) != null; ) {
      for (short s : pcm) {
        out[off++] = (byte) s;
        out[off++] = (byte) (s >> 8);
      }
    }
    Arrays.fill(out, off, to, (byte) 0);
  }

  /** The decoder of a MediaCodec, whose configuration (csd-0) is a file's first bytes; null when it is not. */
  static Flac codec(byte[] config) {
    if (config == null || config.length < 42 || config[0] != 'f' || config[1] != 'L' || config[2] != 'a' || config[3] != 'C' || (config[4] & 127) != 0) return null;
    try {
      Flac f = new Flac(null, 0, 0, config);
      return f.rate < 1 || f.bits < 4 || f.block < 1 ? null : f;
    } catch (IOException e) {
      throw new AssertionError(e);  // nothing is read
    }
  }

  /** The samples of the frame that [data] is, interleaved, or null for a damaged one. */
  short[] frame(byte[] data) throws IOException {
    buffer = data;
    length = buffered = data.length;
    bufferAt = at = 0;
    return decode() ? samples(0, size) : null;
  }

  /** The bytes of the longest frame: as PCM of 16 bits, or as it comes, when it is not smaller than the sound was. */
  int most(boolean coded) {
    return block * channels * (coded ? (bits + 7) / 8 : 2) + (coded ? 64 : 0);
  }

  private Flac(MediaProbe.Source in, long length, long first, byte[] h) throws IOException {
    this.in = in;
    if (in != null) buffer = new byte[1 << 15];
    this.length = length;
    this.first = at = first;
    block = (h[10] & 255) << 8 | h[11] & 255;
    rate = (h[18] & 255) << 12 | (h[19] & 255) << 4 | (h[20] & 255) >> 4;
    channels = (h[20] >> 1 & 7) + 1;
    bits = ((h[20] & 1) << 4 | (h[21] & 255) >> 4) + 1;
    pcm = new long[channels][];
    long samples = (h[21] & 15L) << 32 | (h[22] & 255L) << 24 | (h[23] & 255) << 16 | (h[24] & 255) << 8 | h[25] & 255;
    origin = in != null && block > 0 && frame(first + 1) ? start : 0;
    at = first;
    size = 0;
    if (in != null && samples == 0 && block > 0) {  // written to a pipe
      locate(Long.MAX_VALUE);
      while (frame(length)) samples = start + size;
      at = first;
      size = 0;
    }
    total = end = samples;
  }

  /** The next samples, interleaved, [most] of each channel or fewer, or null at the end. */
  short[] next(int most) throws IOException {
    if (place >= end) return null;
    while (size == 0 || place >= start + size) {
      size = 0;
      if (!frame(length)) {
        end = place;
        return null;
      }
    }
    int silent = (int) Math.min(Math.max(0, start - place), most), n = silent > 0 ? silent : (int) Math.min(most, start + size - place);
    n = (int) Math.min(n, end - place);
    short[] out = silent > 0 ? new short[n * channels] : samples((int) (place - start), n);
    place += n;
    return out;
  }

  private short[] samples(int from, int n) {
    short[] out = new short[n * channels];
    for (int c = 0; c < channels; c++) {
      long[] v = pcm[c];
      for (int i = 0, o = c; i < n; i++, o += channels) out[o] = (short) (bits > 16 ? v[from + i] >> bits - 16 : v[from + i] << 16 - bits);
    }
    return out;
  }

  void seek(long sample) throws IOException {
    sample = Math.max(0, Math.min(sample, total));
    if (sample < end && (size == 0 || sample < start || sample >= start + size)) locate(sample);
    place = sample;
  }

  /** Goes to a frame that begins at [sample] or not long before. */
  private void locate(long sample) throws IOException {
    long low = first, high = length;
    while (high - low > buffer.length) {
      long middle = (low + high) >>> 1;
      at = middle;
      if (frame(high) && start <= sample) {
        low = Math.max(middle, began);
      } else {
        high = middle;
      }
    }
    at = low;
    size = 0;
  }

  private long began;  // where the frame in [pcm] begins in the file

  /**
   * Decodes the next whole frame that begins before [limit]. One that does not decode, or whose checksum is wrong, is passed
   * over. What looks like a frame and is none can be read many times over, and a few bytes of it can make many samples, so
   * there is an end to both.
   */
  private boolean frame(long limit) throws IOException {
    long most = 8 * (limit - at) + (1 << 20);
    for (long p = at; p < limit && most > 0; most -= at - p + made / 8, p++) {
      at = p;
      made = 0;
      int b = take();
      if (b < 0) break;
      if (b != 0xff) continue;
      at = p;
      if (decode()) {
        began = p;
        return true;
      }
    }
    size = 0;
    return false;
  }

  private int take() throws IOException {
    if (at < bufferAt || at >= bufferAt + buffered) {
      if (in == null) return -1;
      buffered = 0;
      bufferAt = at;
      int n = (int) Math.min(buffer.length, length - at);
      for (int got; buffered < n && (got = in.read(at + buffered, buffer, buffered, n - buffered)) > 0; ) buffered += got;
      if (buffered <= 0) return -1;
    }
    return buffer[(int) (at++ - bufferAt)] & 255;
  }

  // ---------------------------------------------------------------- one frame

  private static final class Damaged extends IOException {
    @Override public Throwable fillInStackTrace() { return this; }
  }

  private static final Damaged DAMAGED = new Damaged();
  private static final int[] CRC8 = table(0x07, 8), CRC16 = table(0x8005, 16);

  private static int[] table(int polynomial, int width) {
    int[] t = new int[256];
    for (int i = 0; i < 256; i++) {
      int v = i << width - 8;
      for (int k = 0; k < 8; k++) v = v << 1 ^ ((v >> width - 1 & 1) != 0 ? polynomial : 0);
      t[i] = v & (1 << width) - 1;
    }
    return t;
  }

  private void more() throws IOException {
    int b = take();
    if (b < 0) throw DAMAGED;
    crc8 = CRC8[crc8 ^ b];
    crc16 = (crc16 << 8 ^ CRC16[crc16 >> 8 ^ b]) & 0xffff;
    held = held << 8 | b;
    holds += 8;
  }

  /** 33 bits at most. */
  private long read(int n) throws IOException {
    while (holds < n) more();
    holds -= n;
    return held >>> holds & (1L << n) - 1;
  }

  private long signed(int n) throws IOException {
    return n == 0 ? 0 : read(n) << 64 - n >> 64 - n;
  }

  /** The zeros before the next one. */
  private int zeros() throws IOException {
    int n = 0;
    while (true) {
      long rest = held & (1L << holds) - 1;
      if (rest != 0) {
        int lead = Long.numberOfLeadingZeros(rest) - (64 - holds);
        holds -= lead + 1;
        return n + lead;
      }
      n += holds;
      holds = 0;
      more();
    }
  }

  private boolean decode() throws IOException {
    size = 0;
    held = holds = crc8 = crc16 = 0;
    try {
      int n = header();
      int sides = assignment;
      for (int c = 0; c < channels; c++) {
        if (pcm[c] == null || pcm[c].length < n) pcm[c] = new long[n];
        subframe(pcm[c], n, bits + (sides == 9 && c == 0 || (sides == 8 || sides == 10) && c == 1 ? 1 : 0));
      }
      holds = 0;  // up to the byte
      int sum = crc16;
      if (read(16) != sum) return false;
      if (sides >= 8) join(sides, n);
      size = n;
      return true;
    } catch (Damaged e) {
      return false;
    }
  }

  private long made;  // the samples that decoding has worked out, one that is predicted counting once more for each it is predicted from
  private int assignment;

  private int header() throws IOException {
    if (read(15) != 0x7ffc) throw DAMAGED;
    boolean counted = read(1) != 0;  // in samples, as the frames differ in length
    int sizes = (int) read(4), rates = (int) read(4);
    assignment = (int) read(4);
    int depth = (int) read(3);
    if (read(1) != 0 || rates == 15 || sizes == 0 || depth == 3 || assignment > 10) throw DAMAGED;
    if ((assignment < 8 ? assignment + 1 : 2) != channels) throw DAMAGED;
    if (depth != 0 && new int[] {0, 8, 12, 0, 16, 20, 24, 32}[depth] != bits) throw DAMAGED;
    long number = read(8);  // as UTF-8 has a character, up to 36 bits
    int lead = Integer.numberOfLeadingZeros(~((int) number << 24));
    if (lead == 1 || lead > 7) throw DAMAGED;
    if (lead > 1) number &= (1 << 7 - lead) - 1;
    for (int i = 1; i < lead; i++) {
      long b = read(8);
      if ((b & 0xc0) != 0x80) throw DAMAGED;
      number = number << 6 | b & 63;
    }
    int n = sizes == 1 ? 192 : sizes < 6 ? 144 << sizes : sizes == 6 ? (int) read(8) + 1 : sizes == 7 ? (int) read(16) + 1 : 1 << sizes;
    if (rates >= 12) read(rates == 12 ? 8 : 16);
    int sum = crc8;
    if (read(8) != sum) throw DAMAGED;
    if (n > block) throw DAMAGED;
    start = (counted ? number : number * block) - origin;
    return n;
  }

  private void subframe(long[] out, int n, int width) throws IOException {
    if (read(1) != 0) throw DAMAGED;
    int type = (int) read(6), wasted = read(1) == 0 ? 0 : zeros() + 1;
    width -= wasted;
    if (width < 1) throw DAMAGED;
    made += n;
    if (type == 0) {
      Arrays.fill(out, 0, n, signed(width));
    } else if (type == 1) {
      for (int i = 0; i < n; i++) out[i] = signed(width);
    } else if (type >= 8 && type <= 12 || type >= 32) {
      int order = type >= 32 ? type - 31 : type - 8, shift = 0;
      if (order > n) throw DAMAGED;
      for (int i = 0; i < order; i++) out[i] = signed(width);
      long[] by = type >= 32 ? new long[order] : FIXED[order];
      if (type >= 32) {
        int precision = (int) read(4) + 1;
        shift = (int) signed(5);
        if (precision == 16 || shift < 0) throw DAMAGED;
        for (int i = 0; i < order; i++) by[i] = signed(precision);
      }
      residual(out, n, order);
      made += (long) n * order;
      for (int i = order; i < n; i++) {
        long sum = 0;
        for (int k = 0; k < order; k++) sum += by[k] * out[i - 1 - k];
        out[i] += sum >> shift;
      }
    } else {
      throw DAMAGED;
    }
    if (wasted > 0) for (int i = 0; i < n; i++) out[i] <<= wasted;
  }

  private static final long[][] FIXED = {{}, {1}, {2, -1}, {3, -3, 1}, {4, -6, 4, -1}};

  private void residual(long[] out, int n, int order) throws IOException {
    int method = (int) read(2), parts = (int) read(4);
    if (method > 1 || (n & (1 << parts) - 1) != 0 || n >> parts < order) throw DAMAGED;
    int width = 4 + method, escape = (1 << width) - 1;
    for (int p = 0, i = order; p < 1 << parts; p++) {
      int end = (p + 1) * (n >> parts), k = (int) read(width);
      if (k == escape) {
        int raw = (int) read(5);
        while (i < end) out[i++] = signed(raw);
      } else {
        while (i < end) {
          long v = (long) zeros() << k | read(k);
          out[i++] = v >>> 1 ^ -(v & 1);
        }
      }
    }
  }

  /** Left and right from one of them or the middle, and the difference. */
  private void join(int sides, int n) {
    long[] a = pcm[0], b = pcm[1];
    for (int i = 0; i < n; i++) {
      if (sides == 8) {
        b[i] = a[i] - b[i];
      } else if (sides == 9) {
        a[i] += b[i];
      } else {
        long middle = a[i] << 1 | b[i] & 1;
        a[i] = middle + b[i] >> 1;
        b[i] = a[i] - b[i];
      }
    }
  }
}
