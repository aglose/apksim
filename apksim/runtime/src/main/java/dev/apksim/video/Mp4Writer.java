package dev.apksim.video;

import java.io.ByteArrayOutputStream;
import java.io.Closeable;
import java.io.IOException;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;

/**
 * Writes an MP4 as MediaMuxer does: samples into one {@code mdat} as they come, and a {@code moov} with their tables at
 * the end. H.264, HEVC, AAC and MPEG-4 video tracks; parameter sets and samples arrive with start codes and leave with
 * lengths. For {@link ShadowSimMediaMuxer}. JDK types only.
 */
final class Mp4Writer implements Closeable {
  private static final long EPOCH_1904 = 2082844800L;

  static final class Track {
    final String mime;
    final int width, height, rate, channels;
    byte[][] csd;
    int count;
    long[] offset = new long[256], pts = new long[256];
    int[] size = new int[256];
    boolean[] sync = new boolean[256];
    /** The time an empty end-of-stream buffer gave: where the last sample ends. */
    long endUs = -1;

    Track(String mime, int width, int height, int rate, int channels, byte[][] csd) {
      this.mime = mime;
      this.width = width;
      this.height = height;
      this.rate = rate;
      this.channels = channels;
      this.csd = csd;
    }

    boolean video() {
      return mime.startsWith("video/");
    }

    boolean nals() {
      return mime.equals("video/avc") || mime.equals("video/hevc");
    }

    /** Ticks a second: the sample rate for sound, so an AAC frame is 1024 of them exactly; Android's 90 kHz for video. */
    int timescale() {
      return video() ? 90_000 : rate;
    }
  }

  /** On the standalone engine this is a guest file, so a path never crosses the process boundary. */
  interface Output extends Closeable {
    void setLength(long size) throws IOException;
    void seek(long at) throws IOException;
    void write(byte[] block) throws IOException;
  }

  private static final class FileOutput extends RandomAccessFile implements Output {
    FileOutput(String path) throws IOException { super(path, "rw"); }
  }

  private final Output out;
  private final boolean threeGp;
  final List<Track> tracks = new ArrayList<>();
  int rotation;
  /** ISO 6709, or null. */
  String location;
  private long mdatAt;
  private long at;

  /** The file stays the caller's descriptor's too: [path] is opened again beside it. */
  Mp4Writer(String path, boolean threeGp) throws IOException {
    this(new FileOutput(path), threeGp);
  }

  Mp4Writer(Output output, boolean threeGp) {
    this.threeGp = threeGp;
    out = output;
  }

  static boolean takes(String mime) {
    return switch (mime) {
      case "video/avc", "video/hevc", "video/mp4v-es", "audio/mp4a-latm" -> true;
      default -> false;
    };
  }

  void start() throws IOException {
    out.setLength(0);
    out.seek(0);
    Out b = new Out();
    int ftyp = b.open("ftyp");
    b.ascii(threeGp ? "3gp4" : "mp42").u32(0).ascii("isom").ascii(threeGp ? "3gp4" : "mp42");
    b.close(ftyp);
    mdatAt = b.size();
    b.u32(1).ascii("mdat").u64(16);  // a 64-bit size, known at stop()
    out.write(b.toByteArray());
    at = b.size();
  }

  void write(Track t, byte[] data, long ptsUs, boolean key) throws IOException {
    if (t.nals()) data = lengths(data);
    out.seek(at);
    out.write(data);
    if (t.count == t.offset.length) {
      int n = t.count * 2;
      t.offset = Arrays.copyOf(t.offset, n);
      t.pts = Arrays.copyOf(t.pts, n);
      t.size = Arrays.copyOf(t.size, n);
      t.sync = Arrays.copyOf(t.sync, n);
    }
    t.offset[t.count] = at;
    t.size[t.count] = data.length;
    t.pts[t.count] = ptsUs;
    t.sync[t.count++] = key || !t.video();
    at += data.length;
  }

  void stop() throws IOException {
    Out size = new Out();
    size.u64(at - mdatAt);
    out.seek(mdatAt + 8);
    out.write(size.toByteArray());
    out.seek(at);
    byte[] moov = moov();
    out.write(moov);
    out.setLength(at + moov.length);
  }

  @Override
  public void close() throws IOException {
    out.close();
  }

  // ---------------------------------------------------------------- NAL units

  /** The NAL units in start-coded data. */
  static List<byte[]> units(byte[] b) {
    List<byte[]> out = new ArrayList<>();
    int from = -1;
    for (int i = 0; i + 2 < b.length; i++) {
      if (b[i] != 0 || b[i + 1] != 0 || b[i + 2] != 1) continue;
      if (from >= 0) out.add(Arrays.copyOfRange(b, from, zeros(b, from, i)));
      from = i + 3;
      i += 2;
    }
    if (from >= 0) out.add(Arrays.copyOfRange(b, from, b.length));
    return out;
  }

  /** A unit's end without the zero that begins a 4-byte start code (and trailing zeros). */
  private static int zeros(byte[] b, int from, int to) {
    while (to > from && b[to - 1] == 0) to--;
    return to;
  }

  private static boolean startCoded(byte[] b) {
    return b.length >= 4 && b[0] == 0 && b[1] == 0 && (b[2] == 1 || b[2] == 0 && b[3] == 1);
  }

  private static byte[] lengths(byte[] b) {
    if (!startCoded(b)) return b;  // already lengths
    Out out = new Out();
    for (byte[] u : units(b)) out.u32(u.length).bytes(u);
    return out.toByteArray();
  }

  // ---------------------------------------------------------------- boxes

  /** Big-endian bytes, with boxes whose size is filled in when they close. */
  private static final class Out extends ByteArrayOutputStream {
    Out u8(int v) { write(v); return this; }
    Out u16(int v) { return u8(v >> 8).u8(v); }
    Out u24(int v) { return u8(v >> 16).u16(v); }
    Out u32(long v) { return u16((int) (v >> 16)).u16((int) v); }
    Out u64(long v) { return u32(v >> 32).u32(v); }
    Out zero(int n) { for (int i = 0; i < n; i++) write(0); return this; }
    Out bytes(byte[] b) { write(b, 0, b.length); return this; }
    Out ascii(String s) { return bytes(s.getBytes(StandardCharsets.ISO_8859_1)); }

    int open(String type) {
      int at = size();
      u32(0).ascii(type);
      return at;
    }

    int full(String type, int version, int flags) {
      int at = open(type);
      u8(version).u24(flags);
      return at;
    }

    void close(int at) {
      int n = size() - at;
      for (int i = 0; i < 4; i++) buf[at + i] = (byte) (n >> (24 - 8 * i));
    }
  }

  private static final int[] IDENTITY = {0x10000, 0, 0, 0, 0x10000, 0, 0, 0, 0x40000000};

  private static int[] matrix(int rotation) {
    return switch (rotation) {
      case 90 -> new int[] {0, 0x10000, 0, -0x10000, 0, 0, 0, 0, 0x40000000};
      case 180 -> new int[] {-0x10000, 0, 0, 0, -0x10000, 0, 0, 0, 0x40000000};
      case 270 -> new int[] {0, -0x10000, 0, 0x10000, 0, 0, 0, 0, 0x40000000};
      default -> IDENTITY;
    };
  }

  private byte[] moov() {
    long now = System.currentTimeMillis() / 1000 + EPOCH_1904;
    long start = Long.MAX_VALUE;
    for (Track t : tracks) for (int i = 0; i < t.count; i++) start = Math.min(start, t.pts[i]);
    if (start == Long.MAX_VALUE) start = 0;
    List<Times> times = new ArrayList<>();
    long movie = 0;
    for (Track t : tracks) {
      Times x = new Times(t, start);
      times.add(x);
      movie = Math.max(movie, x.emptyMs + -Math.floorDiv(-x.duration * 1000, t.timescale()));
    }
    Out b = new Out();
    int moov = b.open("moov");
    int mvhd = b.full("mvhd", 0, 0);
    b.u32(now).u32(now).u32(1000).u32(movie).u32(0x10000).u16(0x100).zero(10);
    for (int m : IDENTITY) b.u32(m);
    b.zero(24).u32(tracks.size() + 1);
    b.close(mvhd);
    if (location != null) {
      int udta = b.open("udta"), xyz = b.open("\u00a9xyz");
      b.u16(location.length()).u16(0x15c7).ascii(location);
      b.close(xyz);
      b.close(udta);
    }
    for (int i = 0; i < tracks.size(); i++) if (tracks.get(i).count > 0) trak(b, i + 1, tracks.get(i), times.get(i), now);
    b.close(moov);
    return b.toByteArray();
  }

  /** A track's decode times, worked out from its samples' presentation times, which come in decode order. */
  private static final class Times {
    final long[] dts, pts;
    /** Added to every composition offset so that none is negative; the edit list takes it off again. */
    long shift;
    long duration;
    long emptyMs;

    Times(Track t, long movieStart) {
      int n = t.count;
      int scale = t.timescale();
      pts = new long[n];
      long first = Long.MAX_VALUE;
      for (int i = 0; i < n; i++) first = Math.min(first, t.pts[i]);
      for (int i = 0; i < n; i++) pts[i] = Math.round((t.pts[i] - first) * (double) scale / 1e6);
      dts = pts.clone();
      Arrays.sort(dts);
      for (int i = 0; i < n; i++) shift = Math.max(shift, dts[i] - pts[i]);
      if (n == 0) return;
      emptyMs = Math.round((first - movieStart) / 1e3);
      long last = n > 1 ? dts[n - 1] - dts[n - 2] : t.video() ? 0 : 1024;
      if (t.endUs > 0) {
        long end = Math.round((t.endUs - first) * (double) scale / 1e6);
        if (end > dts[n - 1]) last = end - dts[n - 1];
      }
      duration = dts[n - 1] + last;
    }
  }

  private void trak(Out b, int id, Track t, Times x, long now) {
    int scale = t.timescale();
    long ms = -Math.floorDiv(-x.duration * 1000, scale);
    int trak = b.open("trak");
    int tkhd = b.full("tkhd", 0, 7);
    b.u32(now).u32(now).u32(id).u32(0).u32(x.emptyMs + ms).zero(8).u16(0).u16(0).u16(t.video() ? 0 : 0x100).u16(0);
    for (int m : t.video() ? matrix(rotation) : IDENTITY) b.u32(m);
    b.u32((long) t.width << 16).u32((long) t.height << 16);
    b.close(tkhd);
    if (x.emptyMs > 0 || x.shift > 0) {
      int edts = b.open("edts"), elst = b.full("elst", 0, 0);
      b.u32(x.emptyMs > 0 ? 2 : 1);
      if (x.emptyMs > 0) b.u32(x.emptyMs).u32(-1).u32(0x10000);
      b.u32(ms).u32(x.shift).u32(0x10000);
      b.close(elst);
      b.close(edts);
    }
    int mdia = b.open("mdia");
    int mdhd = b.full("mdhd", 0, 0);
    b.u32(now).u32(now).u32(scale).u32(x.duration).u16(0x55c4).u16(0);  // "und"
    b.close(mdhd);
    int hdlr = b.full("hdlr", 0, 0);
    b.u32(0).ascii(t.video() ? "vide" : "soun").zero(12).ascii(t.video() ? "VideoHandle" : "SoundHandle").u8(0);
    b.close(hdlr);
    int minf = b.open("minf");
    if (t.video()) {
      int vmhd = b.full("vmhd", 0, 1);
      b.zero(8);
      b.close(vmhd);
    } else {
      int smhd = b.full("smhd", 0, 0);
      b.zero(4);
      b.close(smhd);
    }
    int dinf = b.open("dinf"), dref = b.full("dref", 0, 0);
    b.u32(1);
    int url = b.full("url ", 0, 1);
    b.close(url);
    b.close(dref);
    b.close(dinf);
    int stbl = b.open("stbl");
    int stsd = b.full("stsd", 0, 0);
    b.u32(1);
    entry(b, t);
    b.close(stsd);
    tables(b, t, x);
    b.close(stbl);
    b.close(minf);
    b.close(mdia);
    b.close(trak);
  }

  private static void tables(Out b, Track t, Times x) {
    int n = t.count;
    // Durations, in runs.
    Out runs = new Out();
    int entries = 0;
    for (int i = 0; i < n; ) {
      long d = (i + 1 < n ? x.dts[i + 1] : x.duration) - x.dts[i];
      int j = i + 1;
      while (j < n && (j + 1 < n ? x.dts[j + 1] : x.duration) - x.dts[j] == d) j++;
      runs.u32(j - i).u32(d);
      entries++;
      i = j;
    }
    int stts = b.full("stts", 0, 0);
    b.u32(entries).bytes(runs.toByteArray());
    b.close(stts);
    if (x.shift > 0) {
      int ctts = b.full("ctts", 0, 0);
      b.u32(n);
      for (int i = 0; i < n; i++) b.u32(1).u32(x.pts[i] - x.dts[i] + x.shift);
      b.close(ctts);
    }
    if (t.video()) {
      int keys = 0;
      for (int i = 0; i < n; i++) if (t.sync[i]) keys++;
      int stss = b.full("stss", 0, 0);
      b.u32(keys);
      for (int i = 0; i < n; i++) if (t.sync[i]) b.u32(i + 1);
      b.close(stss);
    }
    int stsz = b.full("stsz", 0, 0);
    b.u32(0).u32(n);
    for (int i = 0; i < n; i++) b.u32(t.size[i]);
    b.close(stsz);
    // A chunk is a run of samples that lie one after the other.
    Out chunks = new Out(), perChunk = new Out();
    int count = 0, perEntries = 0, lastPer = -1;
    for (int i = 0; i < n; ) {
      int j = i + 1;
      while (j < n && t.offset[j] == t.offset[j - 1] + t.size[j - 1]) j++;
      chunks.u64(t.offset[i]);
      count++;
      if (j - i != lastPer) {
        perChunk.u32(count).u32(j - i).u32(1);
        perEntries++;
        lastPer = j - i;
      }
      i = j;
    }
    int stsc = b.full("stsc", 0, 0);
    b.u32(perEntries).bytes(perChunk.toByteArray());
    b.close(stsc);
    int co64 = b.full("co64", 0, 0);
    b.u32(count).bytes(chunks.toByteArray());
    b.close(co64);
  }

  private static void entry(Out b, Track t) {
    if (t.video()) {
      int e = b.open(t.mime.equals("video/avc") ? "avc1" : t.mime.equals("video/hevc") ? "hvc1" : "mp4v");
      b.zero(6).u16(1).zero(16).u16(t.width).u16(t.height).u32(0x480000).u32(0x480000).u32(0).u16(1).zero(32).u16(24).u16(-1);
      if (t.mime.equals("video/avc")) avcC(b, t);
      else if (t.mime.equals("video/hevc")) hvcC(b, t);
      else esds(b, 0x20, 0x11, t.csd.length > 0 ? t.csd[0] : new byte[0]);
      b.close(e);
    } else {
      int e = b.open("mp4a");
      b.zero(6).u16(1).zero(8).u16(t.channels).u16(16).u32(0).u32((long) t.rate << 16);
      esds(b, 0x40, 0x15, t.csd.length > 0 ? t.csd[0] : new byte[0]);
      b.close(e);
    }
  }

  private static List<byte[]> sets(Track t) {
    List<byte[]> all = new ArrayList<>();
    for (byte[] c : t.csd) all.addAll(units(c));
    return all;
  }

  private static void avcC(Out b, Track t) {
    List<byte[]> sps = new ArrayList<>(), pps = new ArrayList<>();
    for (byte[] u : sets(t)) {
      if (u.length == 0 || u.length < 4 && (u[0] & 31) == 7) continue;
      if ((u[0] & 31) == 7) sps.add(u);
      else if ((u[0] & 31) == 8) pps.add(u);
    }
    if (sps.isEmpty()) return;
    byte[] s = sps.get(0);
    int c = b.open("avcC");
    b.u8(1).u8(s[1]).u8(s[2]).u8(s[3]).u8(0xff).u8(0xe0 | sps.size());
    for (byte[] u : sps) b.u16(u.length).bytes(u);
    b.u8(pps.size());
    for (byte[] u : pps) b.u16(u.length).bytes(u);
    b.close(c);
  }

  private static void hvcC(Out b, Track t) {
    List<List<byte[]>> byType = List.of(new ArrayList<>(), new ArrayList<>(), new ArrayList<>());  // VPS, SPS, PPS
    for (byte[] u : sets(t)) {
      int type = u.length == 0 ? -1 : u[0] >> 1 & 63;
      if (type >= 32 && type <= 34) byType.get(type - 32).add(u);
    }
    // profile_tier_level is 12 bytes of the SPS after its 2-byte header and one byte of IDs, emulation bytes removed.
    byte[] ptl = new byte[12];
    if (!byType.get(1).isEmpty()) {
      byte[] sps = byType.get(1).get(0);
      int zeros = 0, n = 0;
      for (int i = 2; i < sps.length && n < 13; i++) {
        if (zeros >= 2 && sps[i] == 3) {
          zeros = 0;
          continue;
        }
        zeros = sps[i] == 0 ? zeros + 1 : 0;
        if (n > 0) ptl[n - 1] = sps[i];
        n++;
      }
    }
    int c = b.open("hvcC");
    // 4:2:0; the bit depth follows the profile (Main 10 is profile 2).
    int depth = (ptl[0] & 31) == 2 ? 2 : 0;
    b.u8(1).bytes(ptl).u16(0xf000).u8(0xfc).u8(0xfd).u8(0xf8 | depth).u8(0xf8 | depth).u16(0).u8(0x0f);
    int arrays = 0;
    for (List<byte[]> l : byType) if (!l.isEmpty()) arrays++;
    b.u8(arrays);
    for (int i = 0; i < 3; i++) {
      if (byType.get(i).isEmpty()) continue;
      b.u8(0x80 | 32 + i).u16(byType.get(i).size());
      for (byte[] u : byType.get(i)) b.u16(u.length).bytes(u);
    }
    b.close(c);
  }

  private static void esds(Out b, int objectType, int streamType, byte[] config) {
    int n = config.length;
    int e = b.full("esds", 0, 0);
    b.u8(3).u8(23 + n).u16(0).u8(0);
    b.u8(4).u8(15 + n).u8(objectType).u8(streamType).u24(0x1800).u32(0).u32(0);
    b.u8(5).u8(n).bytes(config);
    b.u8(6).u8(1).u8(2);
    b.close(e);
  }
}
