package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.util.Arrays;

/** The lossless WebP bitstream: LZ77 with prefix codes, a color cache and four reversible transforms. */
final class WebPLossless {
  private static final int[][] NEAR = WebP.nearest();
  private static final int[] ORDER = {17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15};

  private final byte[] data;
  private final int end;
  private int at, bit;
  boolean alpha;

  WebPLossless(byte[] data, int at, int end) {
    this.data = data;
    this.at = at;
    this.end = Math.min(end, data.length);
  }

  private int bits(int n) {
    int v = 0;
    for (int got = 0; got < n; ) {
      if (at >= end) throw new Images.Bad("truncated lossless WebP");
      int take = Math.min(n - got, 8 - bit);
      v |= ((data[at] & 255) >> bit & (1 << take) - 1) << got;
      got += take;
      bit += take;
      if (bit == 8) { bit = 0; at++; }
    }
    return v;
  }

  int[] header() {
    if (bits(8) != 0x2f) throw new Images.Bad("lossless WebP signature");
    int w = bits(14) + 1, h = bits(14) + 1;
    alpha = bits(1) == 1;
    if (bits(3) != 0) throw new Images.Bad("lossless WebP version");
    return new int[]{w, h};
  }

  // ---- prefix codes ----

  /** Canonical codes: for each length the first code and where its symbols start. */
  private static final class Code {
    final int[] symbols, count = new int[16];
    final int single;

    Code(int[] lengths) {
      int used = 0, last = 0;
      for (int i = 0; i < lengths.length; i++) if (lengths[i] > 0) { count[lengths[i]]++; used++; last = i; }
      single = used == 0 ? 0 : used == 1 ? last : -1;
      symbols = new int[used];
      int[] next = new int[17];
      for (int i = 1; i < 16; i++) next[i + 1] = next[i] + count[i];
      for (int i = 0; i < lengths.length; i++) if (lengths[i] > 0) symbols[next[lengths[i]]++] = i;
      int room = 1;
      if (used > 1) for (int i = 1; i < 16; i++) { room = room * 2 - count[i]; if (room < 0) throw new Images.Bad("prefix code"); }
    }
  }

  private int symbol(Code code) {
    if (code.single >= 0) return code.single;
    int value = 0, first = 0, index = 0;
    for (int length = 1; length < 16; length++) {
      if (at >= end) throw new Images.Bad("truncated lossless WebP");
      value |= (data[at] & 255) >> bit & 1;
      if (++bit == 8) { bit = 0; at++; }
      int n = code.count[length];
      if (value - first < n) return code.symbols[index + value - first];
      index += n;
      first = first + n << 1;
      value <<= 1;
    }
    throw new Images.Bad("prefix code");
  }

  private Code code(int size) {
    int[] lengths = new int[size];
    if (bits(1) == 1) {
      int n = bits(1) + 1, first = bits(bits(1) == 1 ? 8 : 1);
      if (first < size) lengths[first] = 1;
      if (n == 2) { int second = bits(8); if (second < size) lengths[second] = 1; }
      return new Code(lengths);
    }
    int[] small = new int[19];
    for (int i = 0, n = bits(4) + 4; i < n; i++) small[ORDER[i]] = bits(3);
    Code of = new Code(small);
    int most = bits(1) == 1 ? 2 + bits(2 + 2 * bits(3)) : size, previous = 8;
    for (int i = 0; i < size && most-- > 0; ) {
      int s = symbol(of);
      if (s < 16) { lengths[i++] = s; if (s != 0) previous = s; continue; }
      int repeat = s == 16 ? 3 + bits(2) : s == 17 ? 3 + bits(3) : 11 + bits(7), value = s == 16 ? previous : 0;
      if (i + repeat > size) throw new Images.Bad("prefix code lengths");
      while (repeat-- > 0) lengths[i++] = value;
    }
    return new Code(lengths);
  }

  private int span(int symbol) {
    if (symbol < 4) return symbol + 1;
    int extra = symbol - 2 >> 1;
    return (2 + (symbol & 1) << extra) + bits(extra) + 1;
  }

  // ---- pixels ----

  private static int blocks(int size, int bits) { return size + (1 << bits) - 1 >> bits; }

  /** An entropy-coded image. Only the main one may switch codes between tiles. */
  private int[] stream(int w, int h, boolean main) {
    int cacheBits = bits(1) == 1 ? bits(4) : 0;
    if (cacheBits > 11) throw new Images.Bad("color cache");
    int tile = 0, groups = 1;
    int[] map = null;
    if (main && bits(1) == 1) {
      tile = bits(3) + 2;
      map = stream(blocks(w, tile), blocks(h, tile), false);
      for (int i = 0; i < map.length; i++) { map[i] = map[i] >> 8 & 0xffff; groups = Math.max(groups, map[i] + 1); }
    }
    Code[][] codes = new Code[groups][];
    for (int i = 0; i < groups; i++) codes[i] = new Code[]{code(280 + (cacheBits == 0 ? 0 : 1 << cacheBits)), code(256), code(256), code(256), code(40)};
    int[] out = new int[w * h], cache = new int[cacheBits == 0 ? 0 : 1 << cacheBits];
    int columns = map == null ? 0 : blocks(w, tile);
    for (int i = 0; i < out.length; ) {
      Code[] c = codes[map == null ? 0 : map[(i / w >> tile) * columns + (i % w >> tile)]];
      int green = symbol(c[0]);
      if (green < 256) {
        int red = symbol(c[1]), blue = symbol(c[2]), a = symbol(c[3]);
        store(out, i++, a << 24 | red << 16 | green << 8 | blue, cache, cacheBits);
      } else if (green < 280) {
        int length = span(green - 256), distance = span(symbol(c[4]));
        if (distance > 120) distance -= 120;
        else distance = Math.max(1, NEAR[distance - 1][0] + NEAR[distance - 1][1] * w);
        if (distance > i || length > out.length - i) throw new Images.Bad("back reference");
        while (length-- > 0) { store(out, i, out[i - distance], cache, cacheBits); i++; }
      } else store(out, i++, cache[green - 280], cache, cacheBits);
    }
    return out;
  }

  private static void store(int[] out, int i, int argb, int[] cache, int bits) {
    out[i] = argb;
    if (bits > 0) cache[argb * 0x1e35a7bd >>> 32 - bits] = argb;
  }

  private record Transform(int kind, int bits, int width, int[] data) {}

  /** Straight ARGB. */
  int[] image(int width, int height) {
    if ((long) width * height > 100_000_000) throw new Images.Bad("image size");
    Transform[] transforms = new Transform[4];
    int n = 0, w = width;
    while (bits(1) == 1) {
      int kind = bits(2);
      if (n == 4) throw new Images.Bad("transforms");
      if (kind < 2) {
        int size = bits(3) + 2;
        transforms[n++] = new Transform(kind, size, w, stream(blocks(w, size), blocks(height, size), false));
      } else if (kind == 2) transforms[n++] = new Transform(2, 0, w, null);
      else {
        int size = bits(8) + 1, packed = size <= 2 ? 3 : size <= 4 ? 2 : size <= 16 ? 1 : 0;
        int[] palette = stream(size, 1, false);
        for (int i = 1; i < size; i++) palette[i] = sum(palette[i], palette[i - 1]);
        transforms[n++] = new Transform(3, packed, w, palette);
        w = blocks(w, packed);
      }
    }
    int[] pixels = stream(w, height, true);
    while (n-- > 0) pixels = undo(transforms[n], pixels, height);
    return pixels;
  }

  private static int sum(int a, int b) {
    return (a & 0xff00ff00) + (b & 0xff00ff00) & 0xff00ff00 | (a & 0xff00ff) + (b & 0xff00ff) & 0xff00ff;
  }
  private static int mean(int a, int b) { return (((a ^ b) & 0xfefefefe) >>> 1) + (a & b); }

  private static int undo(int mode, int[] p, int i, int w) {
    int left = p[i - 1], up = p[i - w], corner = p[i - w - 1], right = p[i - w + 1];
    return switch (mode) {
      case 1 -> left;
      case 2 -> up;
      case 3 -> right;
      case 4 -> corner;
      case 5 -> mean(mean(left, right), up);
      case 6 -> mean(left, corner);
      case 7 -> mean(left, up);
      case 8 -> mean(corner, up);
      case 9 -> mean(up, right);
      case 10 -> mean(mean(left, corner), mean(up, right));
      case 11 -> {
        int toLeft = 0, toUp = 0;
        for (int s = 0; s < 32; s += 8) {
          int c = corner >>> s & 255;
          toLeft += Math.abs((up >>> s & 255) - c);
          toUp += Math.abs((left >>> s & 255) - c);
        }
        yield toLeft < toUp ? left : up;
      }
      case 12, 13 -> {
        int out = 0, both = mode == 13 ? mean(left, up) : 0;
        for (int s = 0; s < 32; s += 8) {
          int c = corner >>> s & 255, a = both >>> s & 255;
          int v = mode == 12 ? (left >>> s & 255) + (up >>> s & 255) - c : a + (a - c) / 2;
          out |= Math.min(255, Math.max(0, v)) << s;
        }
        yield out;
      }
      default -> 0xff000000;
    };
  }

  private static int[] undo(Transform t, int[] p, int h) {
    int w = t.width, mask = (1 << t.bits) - 1, columns = blocks(w, t.bits);
    switch (t.kind) {
      case 0 -> {
        for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++, i++) {
          int guess = i == 0 ? 0xff000000 : y == 0 ? p[i - 1] : x == 0 ? p[i - w]
              : undo(t.data[(y >> t.bits) * columns + (x >> t.bits)] >> 8 & 15, p, i, w);
          p[i] = sum(p[i], guess);
        }
      }
      case 1 -> {
        for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++, i++) {
          int m = t.data[(y >> t.bits) * columns + (x >> t.bits)], c = p[i], green = (byte) (c >> 8);
          int red = (c >> 16) + ((byte) m * green >> 5) & 255;
          int blue = c + ((byte) (m >> 8) * green >> 5) + ((byte) (m >> 16) * (byte) red >> 5) & 255;
          p[i] = c & 0xff00ff00 | red << 16 | blue;
        }
      }
      case 2 -> { for (int i = 0; i < p.length; i++) { int g = p[i] >> 8 & 255; p[i] = sum(p[i], g << 16 | g); } }
      default -> {
        int[] out = new int[w * h];
        int width = 8 >> t.bits, packed = blocks(w, t.bits);
        for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
          int index = p[y * packed + (x >> t.bits)] >> 8 & 255;
          if (t.bits > 0) index = index >> (x & mask) * width & (1 << width) - 1;
          out[y * w + x] = index < t.data.length ? t.data[index] : 0;
        }
        return out;
      }
    }
    return p;
  }

  // ---- encoder ----

  private static final class Out {
    final ByteArrayOutputStream bytes = new ByteArrayOutputStream();
    private long hold;
    private int held;
    void bits(int value, int n) {
      hold |= (value & (1L << n) - 1) << held;
      held += n;
      while (held >= 8) { bytes.write((int) hold); hold >>>= 8; held -= 8; }
    }
    void flush() { if (held > 0) bytes.write((int) hold); held = 0; hold = 0; }
  }

  /** Prefix code lengths up to the limit for these frequencies. */
  private static int[] lengths(int[] count, int limit) {
    int[] result = new int[count.length];
    for (int floor = 1; ; floor *= 2) {
      var queue = new java.util.PriorityQueue<long[]>((a, b) -> Long.compare(a[0], b[0]));
      int[] parent = new int[2 * count.length];
      int next = count.length;
      for (int i = 0; i < count.length; i++) if (count[i] > 0) queue.add(new long[]{Math.max(count[i], floor), i});
      if (queue.size() < 2) { for (long[] one : queue) result[(int) one[1]] = 1; return result; }
      while (queue.size() > 1) {
        long[] a = queue.poll(), b = queue.poll();
        parent[(int) a[1]] = parent[(int) b[1]] = next;
        queue.add(new long[]{a[0] + b[0], next++});
      }
      int root = next - 1, longest = 0;
      for (int i = 0; i < count.length; i++) if (count[i] > 0) {
        int depth = 0;
        for (int k = i; k != root; k = parent[k]) depth++;
        result[i] = depth;
        longest = Math.max(longest, depth);
      }
      if (longest <= limit) return result;
    }
  }

  private static int[] codes(int[] lengths) {
    int[] out = new int[lengths.length];
    int code = 0;
    for (int length = 1; length < 16; length++) {
      code <<= 1;
      for (int i = 0; i < lengths.length; i++) if (lengths[i] == length) out[i] = Integer.reverse(code++) >>> 32 - length;
    }
    return out;
  }

  /** Writes a code and returns {lengths, bits}. A code with one symbol takes no bits per use. */
  private static int[][] write(Out out, int[] count) {
    int used = 0, last = 0;
    for (int i = 0; i < count.length; i++) if (count[i] > 0) { used++; last = i; }
    if (used <= 1 && last < 256) {
      out.bits(1, 1);
      out.bits(0, 1);
      out.bits(last > 1 ? 1 : 0, 1);
      out.bits(last, last > 1 ? 8 : 1);
      return new int[][]{new int[count.length], new int[count.length]};
    }
    int[] lengths = lengths(count, 15), seen = new int[19];
    for (int length : lengths) seen[length]++;
    int[] small = lengths(seen, 7), smallCodes = codes(small);
    out.bits(0, 1);
    out.bits(15, 4);
    for (int i : ORDER) out.bits(small[i], 3);
    out.bits(0, 1);
    int kinds = 0;
    for (int n : seen) if (n > 0) kinds++;
    if (kinds > 1) for (int length : lengths) out.bits(smallCodes[length], small[length]);
    return new int[][]{lengths, codes(lengths)};
  }

  /** A complete WebP file from straight ARGB: subtract-green, left prediction and prefix codes. */
  static byte[] encode(int[] argb, int w, int h, boolean alpha) {
    int[] p = argb.clone();
    for (int i = 0; i < p.length; i++) { int g = p[i] >> 8 & 255; p[i] = p[i] & 0xff00ff00 | (p[i] >> 16) - g << 16 & 0xff0000 | (p[i] & 255) - g & 255; }
    int[] d = new int[p.length];
    for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++, i++) {
      int guess = i == 0 ? 0xff000000 : x == 0 ? p[i - w] : p[i - 1];
      for (int s = 0; s < 32; s += 8) d[i] |= ((p[i] >>> s) - (guess >>> s) & 255) << s;
    }
    Out out = new Out();
    out.bits(0x2f, 8);
    out.bits(w - 1, 14);
    out.bits(h - 1, 14);
    out.bits(alpha ? 1 : 0, 1);
    out.bits(0, 3);
    out.bits(1, 1);
    out.bits(2, 2); // subtract green, undone last
    out.bits(1, 1);
    out.bits(0, 2); // predictor in the largest tiles, all "left"
    out.bits(7, 3);
    int tiles = blocks(w, 9) * blocks(h, 9);
    int[] modes = new int[tiles];
    Arrays.fill(modes, 1 << 8);
    pixels(out, modes, false);
    out.bits(0, 1);
    pixels(out, d, true);
    out.flush();
    byte[] body = out.bytes.toByteArray();
    int padded = body.length + (body.length & 1);
    var file = java.nio.ByteBuffer.allocate(20 + padded).order(java.nio.ByteOrder.LITTLE_ENDIAN);
    file.put(new byte[]{'R', 'I', 'F', 'F'}).putInt(12 + padded).put(new byte[]{'W', 'E', 'B', 'P', 'V', 'P', '8', 'L'}).putInt(body.length).put(body);
    return file.array();
  }

  private static void pixels(Out out, int[] p, boolean main) {
    out.bits(0, 1); // no color cache
    if (main) out.bits(0, 1); // one set of codes
    int[][] count = {new int[280], new int[256], new int[256], new int[256]};
    int[] shift = {8, 16, 0, 24};
    for (int c : p) for (int k = 0; k < 4; k++) count[k][c >>> shift[k] & 255]++;
    int[][][] codes = new int[4][][];
    for (int k = 0; k < 4; k++) codes[k] = write(out, count[k]);
    write(out, new int[40]);
    for (int c : p) for (int k = 0; k < 4; k++) {
      int v = c >>> shift[k] & 255;
      out.bits(codes[k][1][v], codes[k][0][v]);
    }
  }
}
