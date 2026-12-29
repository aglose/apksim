package dev.apksim.video;

import java.io.IOException;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.util.Arrays;

/**
 * The Opus stream of an Ogg file (RFC 7845), as {@link Mp4} describes a track, for {@link ShadowSimMediaExtractor}: the
 * container of voice notes and of what Android's own MediaRecorder writes as OGG. A packet may run over several pages, so
 * the track's samples are offsets into the pages' contents joined together, which is what {@link #read(long, byte[], int, int)}
 * reads. Other codecs in Ogg (Vorbis) are not read. JDK types only.
 */
final class OggOpus implements MediaProbe.Source {
  private static final int RATE = 48000;

  private final MediaProbe.Source file;
  /** Where each page's contents begin: joined together, and in the file. */
  private long[] joined = new long[64], at = new long[64];
  private int pages;
  private long length;

  private OggOpus(MediaProbe.Source file) {
    this.file = file;
  }

  /** The file's Opus track, or null when it is not an Ogg file with one. */
  static Mp4 read(MediaProbe.Source file) throws IOException {
    byte[] h = new byte[27 + 255];
    if (!Mp4.fill(file, 0, h, 28) || !page(h)) return null;
    return new OggOpus(file).tracks(h);
  }

  private static boolean page(byte[] h) {
    return h[0] == 'O' && h[1] == 'g' && h[2] == 'g' && h[3] == 'S' && h[4] == 0;
  }

  private static long le(byte[] b, int off, int n) {
    long v = 0;
    for (int i = n - 1; i >= 0; i--) v = v << 8 | b[off + i] & 0xff;
    return v;
  }

  private Mp4 tracks(byte[] h) throws IOException {
    long end = file.length(), serial = 0;
    Mp4.Track t = new Mp4.Track();
    int packets = 0, skip = 0;
    long position = 0, last = 0;  // samples: where the next packet begins, and the last granule position seen
    long from = 0;                // where the packet being read begins, in the joined contents
    boolean timed = false;
    for (long p = 0; p + 27 <= end; ) {
      if (!Mp4.fill(file, p, h, 27) || !page(h)) break;  // cut short, or not a page: what came before it counts
      int segments = h[26] & 0xff;
      byte[] lacing = new byte[segments];
      if (!Mp4.fill(file, p + 27, lacing, segments)) break;
      int size = 0;
      for (byte s : lacing) size += s & 0xff;
      long contents = p + 27 + segments;
      if (contents + size > end) break;
      p = contents + size;
      if (packets == 0) serial = le(h, 14, 4);
      else if (le(h, 14, 4) != serial) continue;  // another stream's
      if ((h[5] & 1) == 0) from = length;  // begins with a new packet: the end of one lost before it is not made up
      add(contents, size);
      int first = t.count;
      long samples = 0;
      long next = length - size;
      for (int i = 0; i < segments; i++) {
        next += lacing[i] & 0xff;
        if ((lacing[i] & 0xff) == 255) continue;
        int bytes = (int) Math.min(next - from, Integer.MAX_VALUE);
        if (packets == 0) {
          byte[] head = bytes(from, bytes);
          if (head.length < 19 || !new String(head, 0, 8, java.nio.charset.StandardCharsets.ISO_8859_1).equals("OpusHead")) return null;
          skip = (int) le(head, 10, 2);
          t.id = 1;
          t.mime = "audio/opus";
          t.rate = RATE;
          t.channels = head[9] & 0xff;
          t.csd.add(head);
          t.csd.add(nanos(skip * 1_000_000_000L / RATE));
          t.csd.add(nanos(80_000_000));  // what RFC 7845 says to decode before a place that is sought
        } else if (packets > 1 && bytes > 0) {  // packets[1] is the tags
          if (t.count >= Mp4.SAMPLES_MAX) throw new IOException("too many packets");
          int n = samples(bytes(from, Math.min(bytes, 2)));
          t.add(from, bytes, samples, true);
          samples += n;
        }
        packets++;
        from = next;
      }
      long granule = le(h, 6, 8);
      if (t.count > first) {
        // A page says where its last whole packet ends. The first page's packets are counted back from it (a stream cut
        // from a longer one does not begin at 0), unless it is the last page too, which may end before its packets do.
        boolean ending = (h[5] & 4) != 0;
        if (!timed && !ending && granule > samples) position = granule - samples;
        timed = true;
        for (int i = first; i < t.count; i++) t.pts[i] = Math.max(0, position + t.pts[i] - skip) * 1_000_000 / RATE;
        position += samples;
        if (granule > 0) {
          last = granule;
          if (!ending) position = granule;
        }
      }
    }
    if (t.mime == null) return null;
    if (last > skip) t.endUs = t.durationUs = (last - skip) * 1_000_000 / RATE;
    return Mp4.of(this, t);
  }

  private void add(long contents, int size) {
    if (pages == at.length) {
      joined = Arrays.copyOf(joined, pages * 2);
      at = Arrays.copyOf(at, pages * 2);
    }
    joined[pages] = length;
    at[pages++] = contents;
    length += size;
  }

  private byte[] bytes(long from, int n) throws IOException {
    byte[] b = new byte[n];
    if (!Mp4.fill(this, from, b, n)) throw new IOException("a packet is cut short");
    return b;
  }

  private static byte[] nanos(long ns) {
    return ByteBuffer.allocate(8).order(ByteOrder.nativeOrder()).putLong(ns).array();
  }

  /** How long a packet is, at 48 kHz, from its first byte or two (RFC 6716 3.1). */
  static int samples(byte[] packet) {
    if (packet.length == 0) return 0;
    int toc = packet[0] & 0xff, config = toc >> 3;
    int frame = config >= 16 ? 120 << (config & 3) : config >= 12 ? 480 << (config & 1) : (config & 3) == 3 ? 2880 : 480 << (config & 3);
    int frames = switch (toc & 3) {
      case 0 -> 1;
      case 3 -> packet.length > 1 ? packet[1] & 63 : 0;
      default -> 2;
    };
    return Math.min(frame * frames, 5760);
  }

  @Override
  public long length() {
    return length;
  }

  @Override
  public int read(long pos, byte[] b, int off, int len) throws IOException {
    if (pos < 0 || pos >= length) return -1;
    int i = Arrays.binarySearch(joined, 0, pages, pos);
    if (i < 0) i = -i - 2;
    while (i + 1 < pages && joined[i + 1] <= pos) i++;  // pages without contents
    long left = (i + 1 < pages ? joined[i + 1] : length) - pos;
    return file.read(at[i] + (pos - joined[i]), b, off, (int) Math.min(len, left));
  }
}
