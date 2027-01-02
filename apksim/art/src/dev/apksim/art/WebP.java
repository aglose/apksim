package dev.apksim.art;

import java.io.IOException;
import java.io.InputStream;
import java.io.UncheckedIOException;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Comparator;
import java.util.List;
import java.util.Scanner;

/** WebP still images and animations: the container, VP8 key frames, alpha planes. Lossless data is in WebPLossless. */
final class WebP {
  /** One picture of a file. x, y and the flags matter only in an animation. */
  record Frame(int x, int y, int width, int height, int duration, boolean blend, boolean clear, int[] argb, boolean alpha) {}
  record File(int width, int height, int loops, List<Frame> frames) {}

  private static int u16(byte[] b, int at) {
    if (at + 2 > b.length) throw new Images.Bad("truncated WebP");
    return b[at] & 255 | (b[at + 1] & 255) << 8;
  }
  private static int u24(byte[] b, int at) { return u16(b, at) | (at + 2 < b.length ? (b[at + 2] & 255) << 16 : 0); }
  private static int u32(byte[] b, int at) { return u16(b, at) | u16(b, at + 2) << 16; }
  private static String tag(byte[] b, int at) { return at + 4 > b.length ? "" : new String(b, at, 4, StandardCharsets.ISO_8859_1); }

  static boolean matches(byte[] b) { return b.length >= 16 && tag(b, 0).equals("RIFF") && tag(b, 8).equals("WEBP"); }

  /** Width and height from the first 30 bytes. */
  static int[] size(byte[] b) {
    return switch (tag(b, 12)) {
      case "VP8X" -> new int[]{u24(b, 24) + 1, u24(b, 27) + 1};
      case "VP8L" -> { int bits = u32(b, 21); yield new int[]{(bits & 0x3fff) + 1, (bits >>> 14 & 0x3fff) + 1}; }
      case "VP8 " -> new int[]{u16(b, 26) & 0x3fff, u16(b, 28) & 0x3fff};
      default -> throw new Images.Bad("WebP chunk");
    };
  }

  static File read(byte[] b) {
    int[] size = size(b);
    List<Frame> frames = new ArrayList<>();
    int loops = 0, alphaAt = -1, alphaLength = 0;
    for (int at = 12; at + 8 <= b.length; ) {
      int length = u32(b, at + 4), body = at + 8;
      if (length < 0 || body + (long) length > b.length + 1L) length = b.length - body;
      switch (tag(b, at)) {
        case "ANIM" -> loops = u16(b, body + 4);
        case "ANMF" -> {
          int w = u24(b, body + 6) + 1, h = u24(b, body + 9) + 1, flags = b[body + 15];
          int inner = body + 16, end = body + length, plane = -1, planeLength = 0;
          while (inner + 8 <= end) {
            int part = u32(b, inner + 4);
            String kind = tag(b, inner);
            if (kind.equals("ALPH")) { plane = inner + 8; planeLength = part; }
            else if (kind.equals("VP8 ") || kind.equals("VP8L")) {
              Frame f = picture(b, kind, inner + 8, Math.min(part, end - inner - 8), plane, planeLength);
              if (f.width != w || f.height != h) throw new Images.Bad("WebP frame size");
              frames.add(new Frame(2 * u24(b, body), 2 * u24(b, body + 3), w, h, u24(b, body + 12), (flags & 2) == 0, (flags & 1) != 0, f.argb, f.alpha));
              break;
            }
            inner += 8 + part + (part & 1);
          }
        }
        case "ALPH" -> { alphaAt = body; alphaLength = length; }
        case "VP8 ", "VP8L" -> { if (frames.isEmpty()) frames.add(picture(b, tag(b, at), body, length, alphaAt, alphaLength)); }
        default -> {}
      }
      at = body + length + (length & 1);
    }
    if (frames.isEmpty()) throw new Images.Bad("WebP without a picture");
    return new File(size[0], size[1], loops, frames);
  }

  private static Frame picture(byte[] b, String kind, int at, int length, int alphaAt, int alphaLength) {
    if (kind.equals("VP8L")) {
      WebPLossless d = new WebPLossless(b, at, at + length);
      int[] size = d.header();
      return new Frame(0, 0, size[0], size[1], 0, true, false, d.image(size[0], size[1]), d.alpha);
    }
    WebP vp8 = new WebP(b, at, at + length);
    int[] argb = vp8.decode();
    boolean alpha = alphaAt >= 0;
    if (alpha) {
      byte[] plane = alpha(b, alphaAt, alphaAt + alphaLength, vp8.width, vp8.height);
      for (int i = 0; i < argb.length; i++) argb[i] = argb[i] & 0xffffff | plane[i] << 24;
    }
    return new Frame(0, 0, vp8.width, vp8.height, 0, true, false, argb, alpha);
  }

  private static byte[] alpha(byte[] b, int at, int end, int w, int h) {
    int head = b[at++], filter = head >> 2 & 3;
    byte[] out = new byte[w * h];
    if ((head & 3) == 0) System.arraycopy(b, at, out, 0, Math.min(out.length, end - at));
    else {
      int[] coded = new WebPLossless(b, at, end).image(w, h);
      for (int i = 0; i < out.length; i++) out[i] = (byte) (coded[i] >> 8);
    }
    if (filter != 0) for (int y = 0, i = 0; y < h; y++) for (int x = 0; x < w; x++, i++) {
      if (i == 0) continue;
      int left = x > 0 ? out[i - 1] & 255 : out[i - w] & 255, up = y > 0 ? out[i - w] & 255 : left, guess;
      if (x == 0) guess = up;
      else if (y == 0) guess = left;
      else if (filter == 1) guess = left;
      else if (filter == 2) guess = up;
      else guess = Math.min(255, Math.max(0, left + up - (out[i - w - 1] & 255)));
      out[i] += guess;
    }
    return out;
  }

  // ---- VP8 key frames (RFC 6386) ----

  /** The boolean entropy decoder of section 7. Bytes past the end read as zero. */
  private static final class Bools {
    final byte[] data;
    int at, value, range = 255, bits;
    final int end;

    Bools(byte[] data, int at, int end) {
      this.data = data;
      this.end = Math.min(end, data.length);
      this.at = at + 2;
      value = next(at) << 8 | next(at + 1);
    }

    private int next(int i) { return i < end ? data[i] & 255 : 0; }

    int bit(int probability) {
      int split = 1 + ((range - 1) * probability >> 8), big = split << 8, out;
      if (value >= big) { out = 1; range -= split; value -= big; }
      else { out = 0; range = split; }
      while (range < 128) {
        value <<= 1;
        range <<= 1;
        if (++bits == 8) { bits = 0; value |= next(at++); }
      }
      return out;
    }

    int literal(int n) {
      int v = 0;
      while (n-- > 0) v = v << 1 | bit(128);
      return v;
    }
    int signed(int n) { int v = literal(n); return bit(128) == 1 ? -v : v; }
    int delta(int n) { return bit(128) == 1 ? signed(n) : 0; }
    int tree(int[] tree, int[] p, int from) {
      int i = 0;
      do i = tree[i + bit(p[from + (i >> 1)])]; while (i > 0);
      return -i;
    }
  }

  private static int[] update, defaults, modeOdds, dcTable, acTable;

  private static synchronized void tables() {
    if (update != null) return;
    int[][] read = new int[5][];
    int[] sizes = {1056, 1056, 900, 128, 128};
    try (InputStream in = WebP.class.getResourceAsStream("vp8.txt")) {
      String text = new String(in.readAllBytes(), StandardCharsets.US_ASCII).replaceAll("(?m)^[#a-z].*$", "");
      Scanner numbers = new Scanner(text);
      for (int i = 0; i < 5; i++) {
        read[i] = new int[sizes[i]];
        for (int k = 0; k < sizes[i]; k++) read[i][k] = numbers.nextInt();
      }
    } catch (IOException e) {
      throw new UncheckedIOException(e);
    }
    defaults = read[1];
    modeOdds = read[2];
    dcTable = read[3];
    acTable = read[4];
    update = read[0];
  }

  private static final int DC = 0, V = 1, H = 2, TM = 3, B = 4;
  private static final int[] YMODES = {-B, 2, 4, 6, -DC, -V, -H, -TM}, YODDS = {145, 156, 163, 128};
  private static final int[] UVMODES = {-DC, 2, -V, 4, -H, -TM}, UVODDS = {142, 114, 183};
  // Subblock modes: DC, TM, VE, HE, LD, RD, VR, VL, HD, HU.
  private static final int[] BMODES = {0, 2, -1, 4, -2, 6, 8, 12, -3, 10, -5, -6, -4, 14, -7, 16, -8, -9};
  private static final int[] SEGMENTS = {2, 4, 0, -1, -2, -3};
  private static final int[] BANDS = {0, 1, 2, 3, 6, 4, 5, 6, 6, 6, 6, 6, 6, 6, 6, 7, 0};
  private static final int[] ZIGZAG = {0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 13, 10, 7, 11, 14, 15};
  private static final int[][] EXTRA = {{159}, {165, 145}, {173, 148, 140}, {176, 155, 140, 135}, {180, 157, 141, 134, 130},
      {254, 254, 243, 230, 196, 177, 153, 140, 133, 130, 129}};
  private static final int[] BASE = {5, 7, 11, 19, 35, 67};

  private final byte[] data;
  private final int start, end;
  int width, height;
  private int columns, rows, strideY, strideC;
  private byte[] planeY, planeU, planeV; // whole macroblocks
  private int[] odds;
  private final short[] block = new short[25 * 16];

  private WebP(byte[] data, int start, int end) {
    this.data = data;
    this.start = start;
    this.end = Math.min(end, data.length);
  }

  private int[] decode() {
    tables();
    int head = u24(data, start);
    if ((head & 1) != 0) throw new Images.Bad("VP8 inter frame");
    if (u24(data, start + 3) != 0x2a019d) throw new Images.Bad("VP8 start code");
    width = u16(data, start + 6) & 0x3fff;
    height = u16(data, start + 8) & 0x3fff;
    if (width == 0 || height == 0) throw new Images.Bad("VP8 size");
    columns = width + 15 >> 4;
    rows = height + 15 >> 4;
    strideY = columns * 16;
    strideC = columns * 8;
    planeY = new byte[strideY * rows * 16];
    planeU = new byte[strideC * rows * 8];
    planeV = new byte[strideC * rows * 8];
    int first = start + 10, tokens = first + (head >> 5);
    Bools d = new Bools(data, first, tokens);
    d.literal(2); // color space and clamping, which reconstruction always does
    boolean segmented = d.bit(128) == 1, map = false, absolute = false;
    int[] quant = new int[4], level = new int[4], segmentOdds = {255, 255, 255};
    if (segmented) {
      map = d.bit(128) == 1;
      if (d.bit(128) == 1) {
        absolute = d.bit(128) == 1;
        for (int i = 0; i < 4; i++) quant[i] = d.delta(7);
        for (int i = 0; i < 4; i++) level[i] = d.delta(6);
      }
      if (map) for (int i = 0; i < 3; i++) if (d.bit(128) == 1) segmentOdds[i] = d.literal(8);
    }
    boolean simple = d.bit(128) == 1;
    int filter = d.literal(6), sharp = d.literal(3);
    int[] adjust = new int[8];
    boolean adjusted = d.bit(128) == 1;
    if (adjusted && d.bit(128) == 1) for (int i = 0; i < 8; i++) if (d.bit(128) == 1) adjust[i] = d.signed(6);
    int parts = 1 << d.literal(2);
    int base = d.literal(7), y1dc = d.delta(4), y2dc = d.delta(4), y2ac = d.delta(4), uvdc = d.delta(4), uvac = d.delta(4);
    d.bit(128); // refresh_entropy_probs matters only to later frames
    odds = defaults.clone();
    for (int i = 0; i < odds.length; i++) if (d.bit(update[i]) == 1) odds[i] = d.literal(8);
    int skipOdds = d.bit(128) == 1 ? d.literal(8) : -1;
    int[][] q = new int[4][];
    for (int s = 0; s < 4; s++) {
      int i = segmented ? absolute ? quant[s] : base + quant[s] : base;
      q[s] = new int[]{factor(dcTable, i + y1dc), factor(acTable, i), factor(dcTable, i + y2dc) * 2,
          Math.max(8, factor(acTable, i + y2ac) * 155 / 100), Math.min(132, factor(dcTable, i + uvdc)), factor(acTable, i + uvac)};
    }
    Bools[] streams = new Bools[parts];
    int at = tokens + 3 * (parts - 1);
    for (int i = 0; i < parts; i++) {
      int length = i == parts - 1 ? end - at : u24(data, tokens + 3 * i);
      streams[i] = new Bools(data, at, Math.min(end, at + Math.max(0, length)));
      at += length;
    }

    int[] above = new int[columns * 4], left = new int[4], modes = new int[16];
    int[] topFull = new int[columns * 9], leftFull = new int[9]; // which neighbours have coefficients: 4 Y, 2 U, 2 V, Y2
    byte[] levels = new byte[columns * rows];
    boolean[] inner = new boolean[columns * rows];
    for (int my = 0; my < rows; my++) {
      Arrays.fill(left, 0);
      Arrays.fill(leftFull, 0);
      Bools t = streams[my & parts - 1];
      for (int mx = 0; mx < columns; mx++) {
        int segment = map ? d.tree(SEGMENTS, segmentOdds, 0) : 0;
        boolean skip = skipOdds >= 0 && d.bit(skipOdds) == 1;
        int mode = d.tree(YMODES, YODDS, 0);
        for (int i = 0; i < 16; i++) {
          int up = i < 4 ? above[mx * 4 + i] : modes[i - 4], side = (i & 3) == 0 ? left[i >> 2] : modes[i - 1];
          // A whole-block mode stands for the like-named subblock mode as context.
          modes[i] = mode == B ? d.tree(BMODES, modeOdds, (up * 10 + side) * 9) : mode == DC ? 0 : mode == V ? 2 : mode == H ? 3 : 1;
        }
        for (int i = 0; i < 4; i++) { above[mx * 4 + i] = modes[12 + i]; left[i] = modes[i * 4 + 3]; }
        int chroma = d.tree(UVMODES, UVODDS, 0);
        boolean coded = false;
        Arrays.fill(block, (short) 0);
        if (skip) {
          int keepTop = topFull[mx * 9 + 8], keepLeft = leftFull[8];
          Arrays.fill(topFull, mx * 9, mx * 9 + 9, 0);
          Arrays.fill(leftFull, 0);
          if (mode == B) { topFull[mx * 9 + 8] = keepTop; leftFull[8] = keepLeft; }
        } else coded = residue(t, mode != B, topFull, mx * 9, leftFull, q[segment]);
        luma(mx, my, mode, modes);
        chroma(planeU, mx, my, chroma, 16);
        chroma(planeV, mx, my, chroma, 20);
        int strength = segmented ? absolute ? level[segment] : filter + level[segment] : filter;
        if (adjusted) strength += adjust[0] + (mode == B ? adjust[4] : 0);
        levels[my * columns + mx] = (byte) Math.min(63, Math.max(0, strength));
        inner[my * columns + mx] = coded || mode == B;
      }
    }
    if (filter != 0) for (int my = 0; my < rows; my++) for (int mx = 0; mx < columns; mx++)
      smooth(mx, my, levels[my * columns + mx], sharp, inner[my * columns + mx], simple);
    return colors();
  }

  private static int factor(int[] table, int index) { return table[Math.min(127, Math.max(0, index))]; }

  /** All coefficients of a macroblock, dequantized. True when any is not zero. */
  private boolean residue(Bools t, boolean whole, int[] top, int topAt, int[] left, int[] q) {
    boolean any = false;
    int first = 0, plane = 3;
    if (whole) {
      int n = coefficients(t, 1, top[topAt + 8] + left[8], 0, 24 * 16, q[2], q[3]);
      top[topAt + 8] = left[8] = n > 0 ? 1 : 0;
      any = n > 0;
      if (n > 0) walsh();
      first = 1;
      plane = 0;
    }
    for (int i = 0; i < 16; i++) {
      int n = coefficients(t, plane, top[topAt + (i & 3)] + left[i >> 2], first, i * 16, q[0], q[1]);
      top[topAt + (i & 3)] = left[i >> 2] = n > first ? 1 : 0;
      any |= n > first;
    }
    for (int i = 16; i < 24; i++) {
      int side = 4 + (i - 16 >> 2) * 2 + (i >> 1 & 1), up = 4 + (i - 16 >> 2) * 2 + (i & 1);
      int n = coefficients(t, 2, top[topAt + up] + left[side], 0, i * 16, q[4], q[5]);
      top[topAt + up] = left[side] = n > 0 ? 1 : 0;
      any |= n > 0;
    }
    return any;
  }

  /** The position after the last token read, so 0 or the first index for an empty block. */
  private int coefficients(Bools t, int plane, int context, int i, int at, int dc, int ac) {
    int p = (plane * 8 + BANDS[i]) * 33 + context * 11;
    if (t.bit(odds[p]) == 0) return i;
    while (true) {
      if (t.bit(odds[p + 1]) == 0) {
        if (++i == 16) return 16;
        p = (plane * 8 + BANDS[i]) * 33;
        continue; // no end of block after a zero
      }
      int v;
      if (t.bit(odds[p + 2]) == 0) v = 1;
      else if (t.bit(odds[p + 3]) == 0) v = t.bit(odds[p + 4]) == 0 ? 2 : 3 + t.bit(odds[p + 5]);
      else {
        int category = t.bit(odds[p + 6]) == 0 ? t.bit(odds[p + 7]) : 2 + 2 * t.bit(odds[p + 8]);
        if (category >= 2) category += t.bit(odds[p + 9 + (category - 2 >> 1)]);
        int extra = 0;
        for (int odd : EXTRA[category]) extra = extra << 1 | t.bit(odd);
        v = BASE[category] + extra;
      }
      block[at + ZIGZAG[i]] = (short) ((t.bit(128) == 1 ? -v : v) * (i == 0 ? dc : ac));
      if (++i == 16) return 16;
      p = (plane * 8 + BANDS[i]) * 33 + (v == 1 ? 11 : 22);
      if (t.bit(odds[p]) == 0) return i;
    }
  }

  private void walsh() {
    int[] m = new int[16];
    int in = 24 * 16;
    for (int i = 0; i < 4; i++) {
      int a = block[in + i] + block[in + 12 + i], b = block[in + 4 + i] + block[in + 8 + i];
      int c = block[in + 4 + i] - block[in + 8 + i], d = block[in + i] - block[in + 12 + i];
      m[i] = a + b;
      m[4 + i] = c + d;
      m[8 + i] = a - b;
      m[12 + i] = d - c;
    }
    for (int i = 0; i < 16; i += 4) {
      int a = m[i] + m[i + 3], b = m[i + 1] + m[i + 2], c = m[i + 1] - m[i + 2], d = m[i] - m[i + 3];
      block[i * 16] = (short) (a + b + 3 >> 3);
      block[(i + 1) * 16] = (short) (c + d + 3 >> 3);
      block[(i + 2) * 16] = (short) (a - b + 3 >> 3);
      block[(i + 3) * 16] = (short) (d - c + 3 >> 3);
    }
  }

  private static byte clamp(int v) { return (byte) (v < 0 ? 0 : Math.min(v, 255)); }

  private final int[] work = new int[16];

  /** Add the inverse transform of a 4x4 block to the prediction. */
  private void add(int index, byte[] plane, int at, int stride) {
    int in = index * 16;
    boolean any = false;
    for (int i = 0; i < 16; i++) any |= block[in + i] != 0;
    if (!any) return;
    int[] m = work;
    for (int i = 0; i < 4; i++) {
      int p = block[in + i], q = block[in + 4 + i], r = block[in + 8 + i], s = block[in + 12 + i];
      int a = p + r, b = p - r, c = (q * 35468 >> 16) - s - (s * 20091 >> 16), d = q + (q * 20091 >> 16) + (s * 35468 >> 16);
      m[i] = a + d;
      m[12 + i] = a - d;
      m[4 + i] = b + c;
      m[8 + i] = b - c;
    }
    for (int i = 0; i < 4; i++, at += stride) {
      int p = m[i * 4], q = m[i * 4 + 1], r = m[i * 4 + 2], s = m[i * 4 + 3];
      int a = p + r, b = p - r, c = (q * 35468 >> 16) - s - (s * 20091 >> 16), d = q + (q * 20091 >> 16) + (s * 35468 >> 16);
      plane[at] = clamp((plane[at] & 255) + (a + d + 4 >> 3));
      plane[at + 3] = clamp((plane[at + 3] & 255) + (a - d + 4 >> 3));
      plane[at + 1] = clamp((plane[at + 1] & 255) + (b + c + 4 >> 3));
      plane[at + 2] = clamp((plane[at + 2] & 255) + (b - c + 4 >> 3));
    }
  }

  /** DC, vertical, horizontal and "true motion" prediction of a whole square block. */
  private static void predict(byte[] p, int at, int stride, int size, int mode, boolean hasTop, boolean hasLeft) {
    if (mode == DC) {
      int sum = 0, n = 0;
      if (hasTop) { for (int i = 0; i < size; i++) sum += p[at - stride + i] & 255; n += size; }
      if (hasLeft) { for (int i = 0; i < size; i++) sum += p[at + i * stride - 1] & 255; n += size; }
      byte v = (byte) (n == 0 ? 128 : (sum + n / 2) / n);
      for (int i = 0; i < size; i++) Arrays.fill(p, at + i * stride, at + i * stride + size, v);
      return;
    }
    // Rows above the image read as 127 and columns left of it as 129. The corner belongs to the row.
    int corner = hasTop ? hasLeft ? p[at - stride - 1] & 255 : 129 : 127;
    for (int y = 0; y < size; y++) {
      int row = at + y * stride, side = hasLeft ? p[row - 1] & 255 : 129;
      for (int x = 0; x < size; x++) {
        int up = hasTop ? p[at - stride + x] & 255 : 127;
        p[row + x] = mode == V ? (byte) up : mode == H ? (byte) side : clamp(side + up - corner);
      }
    }
  }

  private void chroma(byte[] plane, int mx, int my, int mode, int first) {
    int at = my * 8 * strideC + mx * 8;
    predict(plane, at, strideC, 8, mode, my > 0, mx > 0);
    for (int i = 0; i < 4; i++) add(first + i, plane, at + (i >> 1) * 4 * strideC + (i & 1) * 4, strideC);
  }

  private final int[] edge = new int[13]; // left column upwards, corner, then the row above and to its right

  private static int three(int a, int b, int c) { return a + 2 * b + c + 2 >> 2; }
  private int three(int i) { return three(edge[i - 1], edge[i], edge[i + 1]); }
  private int two(int i) { return edge[i] + edge[i + 1] + 1 >> 1; }

  private void luma(int mx, int my, int mode, int[] modes) {
    int at = my * 16 * strideY + mx * 16;
    byte[] p = planeY;
    if (mode != B) {
      predict(p, at, strideY, 16, mode, my > 0, mx > 0);
      for (int i = 0; i < 16; i++) add(i, p, at + (i >> 2) * 4 * strideY + (i & 3) * 4, strideY);
      return;
    }
    int[] right = new int[4]; // above and right of the macroblock, used by the whole right column. The last
    // macroblock repeats its corner pixel, as Android's decoder does.
    for (int i = 0; i < 4; i++)
      right[i] = my == 0 ? 127 : p[at - strideY + (mx + 1 < columns ? 16 + i : 15)] & 255;
    for (int n = 0; n < 16; n++) {
      int bx = n & 3, by = n >> 2, o = at + by * 4 * strideY + bx * 4;
      boolean top = my > 0 || by > 0, left = mx > 0 || bx > 0;
      for (int i = 0; i < 4; i++) edge[3 - i] = left ? p[o + i * strideY - 1] & 255 : 129;
      edge[4] = !top ? 127 : left ? p[o - strideY - 1] & 255 : 129;
      for (int i = 0; i < 8; i++)
        edge[5 + i] = i >= 4 && bx == 3 ? right[i - 4] : top ? p[o - strideY + i] & 255 : 127;
      subblock(modes[n], o);
      add(n, p, o, strideY);
    }
  }

  private void set(int o, int value, int... cells) { for (int c : cells) planeY[o + (c >> 2) * strideY + (c & 3)] = (byte) value; }

  private void subblock(int mode, int o) {
    int[] e = edge;
    switch (mode) {
      case 0 -> {
        int v = 4;
        for (int i = 0; i < 4; i++) v += e[i] + e[5 + i];
        for (int i = 0; i < 16; i++) set(o, v >> 3, i);
      }
      case 1 -> { for (int y = 0; y < 4; y++) for (int x = 0; x < 4; x++) planeY[o + y * strideY + x] = clamp(e[3 - y] + e[5 + x] - e[4]); }
      case 2 -> { for (int x = 0; x < 4; x++) set(o, three(5 + x), x, 4 + x, 8 + x, 12 + x); }
      case 3 -> {
        for (int y = 0; y < 3; y++) set(o, three(3 - y), y * 4, y * 4 + 1, y * 4 + 2, y * 4 + 3);
        set(o, three(e[1], e[0], e[0]), 12, 13, 14, 15);
      }
      case 4 -> {
        set(o, three(6), 0);
        set(o, three(7), 1, 4);
        set(o, three(8), 2, 5, 8);
        set(o, three(9), 3, 6, 9, 12);
        set(o, three(10), 7, 10, 13);
        set(o, three(11), 11, 14);
        set(o, three(e[11], e[12], e[12]), 15);
      }
      case 5 -> {
        set(o, three(1), 12);
        set(o, three(2), 13, 8);
        set(o, three(3), 14, 9, 4);
        set(o, three(4), 15, 10, 5, 0);
        set(o, three(5), 11, 6, 1);
        set(o, three(6), 7, 2);
        set(o, three(7), 3);
      }
      case 6 -> {
        set(o, three(2), 12);
        set(o, three(3), 8);
        set(o, three(4), 13, 4);
        set(o, two(4), 9, 0);
        set(o, three(5), 14, 5);
        set(o, two(5), 10, 1);
        set(o, three(6), 15, 6);
        set(o, two(6), 11, 2);
        set(o, three(7), 7);
        set(o, two(7), 3);
      }
      case 7 -> {
        set(o, two(5), 0);
        set(o, three(6), 4);
        set(o, two(6), 8, 1);
        set(o, three(7), 5, 12);
        set(o, two(7), 9, 2);
        set(o, three(8), 13, 6);
        set(o, two(8), 10, 3);
        set(o, three(9), 14, 7);
        set(o, three(10), 11);
        set(o, three(11), 15);
      }
      case 8 -> {
        set(o, two(0), 12);
        set(o, three(1), 13);
        set(o, two(1), 8, 14);
        set(o, three(2), 9, 15);
        set(o, two(2), 10, 4);
        set(o, three(3), 11, 5);
        set(o, two(3), 6, 0);
        set(o, three(4), 7, 1);
        set(o, three(5), 2);
        set(o, three(6), 3);
      }
      default -> {
        set(o, two(2), 0);
        set(o, three(2), 1);
        set(o, two(1), 2, 4);
        set(o, three(1), 3, 5);
        set(o, two(0), 6, 8);
        set(o, three(e[1], e[0], e[0]), 7, 9);
        set(o, e[0], 10, 11, 12, 13, 14, 15);
      }
    }
  }

  // ---- loop filter (section 15) ----

  private static int c(int v) { return v < -128 ? -128 : Math.min(v, 127); }

  private static int adjust(boolean outer, byte[] p, int at, int step) {
    int p1 = (p[at - 2 * step] & 255) - 128, p0 = (p[at - step] & 255) - 128, q0 = (p[at] & 255) - 128, q1 = (p[at + step] & 255) - 128;
    int a = c((outer ? c(p1 - q1) : 0) + 3 * (q0 - p0)), b = c(a + 3) >> 3;
    a = c(a + 4) >> 3;
    p[at] = (byte) (c(q0 - a) + 128);
    p[at - step] = (byte) (c(p0 + b) + 128);
    return a;
  }

  private static int gap(byte[] p, int a, int b) { return Math.abs((p[a] & 255) - (p[b] & 255)); }

  private static void edge(byte[] p, int at, int step, int along, int count, int limit, int interior, int hev, boolean simple, boolean outer) {
    for (int i = 0; i < count; i++, at += along) {
      if (gap(p, at - step, at) * 2 + gap(p, at - 2 * step, at + step) / 2 > limit) continue;
      if (simple) { adjust(true, p, at, step); continue; }
      if (gap(p, at - 4 * step, at - 3 * step) > interior || gap(p, at - 3 * step, at - 2 * step) > interior
          || gap(p, at - 2 * step, at - step) > interior || gap(p, at + 3 * step, at + 2 * step) > interior
          || gap(p, at + 2 * step, at + step) > interior || gap(p, at + step, at) > interior) continue;
      boolean high = gap(p, at - 2 * step, at - step) > hev || gap(p, at + step, at) > hev;
      if (high) { adjust(true, p, at, step); continue; }
      int p1 = (p[at - 2 * step] & 255) - 128, q1 = (p[at + step] & 255) - 128;
      if (!outer) {
        int a = adjust(false, p, at, step) + 1 >> 1;
        p[at + step] = (byte) (c(q1 - a) + 128);
        p[at - 2 * step] = (byte) (c(p1 + a) + 128);
        continue;
      }
      int p0 = (p[at - step] & 255) - 128, q0 = (p[at] & 255) - 128, w = c(c(p1 - q1) + 3 * (q0 - p0));
      for (int k = 0; k < 3; k++) {
        int a = c((27 - 9 * k) * w + 63 >> 7), before = at - (k + 1) * step, after = at + k * step;
        p[after] = (byte) (c((p[after] & 255) - 128 - a) + 128);
        p[before] = (byte) (c((p[before] & 255) - 128 + a) + 128);
      }
    }
  }

  private void smooth(int mx, int my, int level, int sharp, boolean inner, boolean simple) {
    if (level == 0) return;
    int interior = level;
    if (sharp > 0) interior = Math.min(interior >> (sharp > 4 ? 2 : 1), 9 - sharp);
    interior = Math.max(1, interior);
    int hev = level >= 40 ? 2 : level >= 15 ? 1 : 0, outer = (level + 2) * 2 + interior, sub = level * 2 + interior;
    int y = my * 16 * strideY + mx * 16, uv = my * 8 * strideC + mx * 8;
    byte[][] chroma = simple ? new byte[0][] : new byte[][]{planeU, planeV};
    if (mx > 0) {
      edge(planeY, y, 1, strideY, 16, outer, interior, hev, simple, true);
      for (byte[] p : chroma) edge(p, uv, 1, strideC, 8, outer, interior, hev, false, true);
    }
    if (inner) {
      for (int i = 4; i < 16; i += 4) edge(planeY, y + i, 1, strideY, 16, sub, interior, hev, simple, false);
      for (byte[] p : chroma) edge(p, uv + 4, 1, strideC, 8, sub, interior, hev, false, false);
    }
    if (my > 0) {
      edge(planeY, y, strideY, 1, 16, outer, interior, hev, simple, true);
      for (byte[] p : chroma) edge(p, uv, strideC, 1, 8, outer, interior, hev, false, true);
    }
    if (inner) {
      for (int i = 4; i < 16; i += 4) edge(planeY, y + i * strideY, strideY, 1, 16, sub, interior, hev, simple, false);
      for (byte[] p : chroma) edge(p, uv + 4 * strideC, strideC, 1, 8, sub, interior, hev, false, false);
    }
  }

  // ---- color ----

  private static int channel(int v) { return v < 0 ? 0 : Math.min(255, v >> 6); }

  /** Chroma for one luma pixel: the nearest sample weighs 9/16, its neighbours 3, 3 and 1. */
  private int upsampled(byte[] p, int x, int y, int cw, int ch) {
    int cx = x >> 1, cy = y >> 1;
    int nx = Math.min(cw - 1, Math.max(0, (x & 1) == 0 ? cx - 1 : cx + 1)), ny = Math.min(ch - 1, Math.max(0, (y & 1) == 0 ? cy - 1 : cy + 1));
    return 9 * (p[cy * strideC + cx] & 255) + 3 * (p[cy * strideC + nx] & 255) + 3 * (p[ny * strideC + cx] & 255) + (p[ny * strideC + nx] & 255) + 8 >> 4;
  }

  private int[] colors() {
    int[] out = new int[width * height];
    int cw = width + 1 >> 1, ch = height + 1 >> 1;
    for (int y = 0, i = 0; y < height; y++) for (int x = 0; x < width; x++, i++) {
      int l = (planeY[y * strideY + x] & 255) * 19077 >> 8, u = upsampled(planeU, x, y, cw, ch), v = upsampled(planeV, x, y, cw, ch);
      out[i] = 0xff000000 | channel(l + (v * 26149 >> 8) - 14234) << 16
          | channel(l - (u * 6419 >> 8) - (v * 13320 >> 8) + 8708) << 8 | channel(l + (u * 33050 >> 8) - 17685);
    }
    return out;
  }

  /** Offsets of the 120 short distance codes of lossless images, nearest first. */
  static int[][] nearest() {
    List<int[]> all = new ArrayList<>();
    for (int y = 0; y < 8; y++) for (int x = -7; x < 9; x++) if (y > 0 || x > 0) all.add(new int[]{x, y});
    all.sort(Comparator.<int[]>comparingInt(p -> p[0] * p[0] + p[1] * p[1]).thenComparingInt(p -> Math.abs(p[0])).thenComparingInt(p -> -p[0]));
    return all.toArray(int[][]::new);
  }
}
