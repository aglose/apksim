package dev.apksim.art;

import java.io.ByteArrayOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.TreeMap;

/**
 * Makes an ordinary font file out of a variable one at given axis values, such as a weight between two others. Java2D
 * shows only the default shapes of a variable font.
 */
final class VariableFont {
  private final byte[] font;
  private final Map<String, int[]> tables = new TreeMap<>();
  private final int glyphs, metrics, loca, glyf, hmtx;
  private final boolean wide;

  private VariableFont(byte[] font) {
    this.font = font;
    for (int i = 0, at = 12; i < u16(4); i++, at += 16) tables.put(new String(font, at, 4, StandardCharsets.ISO_8859_1), new int[]{i32(at + 8), i32(at + 12)});
    glyphs = u16(table("maxp") + 4);
    metrics = u16(table("hhea") + 34);
    wide = u16(table("head") + 50) != 0;
    loca = table("loca");
    glyf = table("glyf");
    hmtx = table("hmtx");
  }

  private int u8(int at) { return at < 0 || at >= font.length ? 0 : font[at] & 255; }
  private int u16(int at) { return u8(at) << 8 | u8(at + 1); }
  private int s16(int at) { return (short) u16(at); }
  private int i32(int at) { return u16(at) << 16 | u16(at + 2); }
  private int table(String name) { int[] t = tables.get(name); return t == null ? -1 : t[0]; }

  /** The axes of a font with their smallest, default and largest values, or nothing for an ordinary one. */
  static Map<String, float[]> axes(byte[] font) {
    Map<String, float[]> all = new LinkedHashMap<>();
    if (font.length < 12 || font[0] == 't' && font[1] == 't') return all;
    VariableFont f;
    try { f = new VariableFont(font); }
    catch (RuntimeException e) { return all; } // not a font: whoever reads it says so
    int fvar = f.table("fvar");
    if (fvar < 0 || f.table("gvar") < 0 || f.glyf < 0) return all;
    int at = fvar + f.u16(fvar + 4), size = f.u16(fvar + 10);
    for (int i = 0; i < f.u16(fvar + 8); i++, at += size)
      all.put(new String(font, at, 4, StandardCharsets.ISO_8859_1), new float[]{f.i32(at + 4) / 65536f, f.i32(at + 8) / 65536f, f.i32(at + 12) / 65536f});
    return all;
  }

  /** The font at some axis values; axes that are not named keep their defaults. */
  static byte[] at(byte[] font, Map<String, Float> values) { return new VariableFont(font).write(values); }

  // ---- Places on the axes ----

  private float[] coordinates(Map<String, Float> values) {
    Map<String, float[]> axes = axes(font);
    float[] all = new float[axes.size()];
    int i = 0, avar = table("avar"), map = avar + 8;
    for (var axis : axes.entrySet()) {
      float[] range = axis.getValue();
      float v = Math.max(range[0], Math.min(range[2], values.getOrDefault(axis.getKey(), range[1])));
      v = v == range[1] ? 0 : v < range[1] ? (v - range[1]) / (range[1] - range[0]) : (v - range[1]) / (range[2] - range[1]);
      if (avar >= 0) {
        int count = u16(map);
        for (int k = 1; k < count; k++) {
          float from = s16(map + 2 + 4 * k) / 16384f, before = s16(map - 2 + 4 * k) / 16384f;
          if (v > from && k < count - 1) continue;
          float to = s16(map + 4 + 4 * k) / 16384f, start = s16(map + 4 * k) / 16384f;
          v = from == before ? to : start + (to - start) * (v - before) / (from - before);
          break;
        }
        map += 2 + 4 * count;
      }
      all[i++] = Math.round(v * 16384) / 16384f;
    }
    return all;
  }

  // ---- Changes to a glyph's points ----

  private int read; // where the packed numbers go on

  private int[] points() {
    int count = u8(read++);
    if (count == 0) return null; // every point
    if (count >= 128) count = (count & 127) << 8 | u8(read++);
    int[] all = new int[count];
    for (int i = 0, last = 0; i < count;) {
      int run = u8(read++);
      for (int k = 0; k <= (run & 127) && i < count; k++) {
        last += run >= 128 ? u16(read) : u8(read);
        read += run >= 128 ? 2 : 1;
        all[i++] = last;
      }
    }
    return all;
  }

  private int[] deltas(int count) {
    int[] all = new int[count];
    for (int i = 0; i < count;) {
      int run = u8(read++);
      for (int k = 0; k <= (run & 63) && i < count; k++) {
        if ((run & 128) == 0) {
          all[i] = (run & 64) != 0 ? s16(read) : (byte) u8(read);
          read += (run & 64) != 0 ? 2 : 1;
        }
        i++;
      }
    }
    return all;
  }

  /** Adds up the changes of x and y for each point of a glyph. ends holds the last point of each contour. */
  private void vary(int glyph, float[] at, int[] x, int[] y, int[] ends, float[] dx, float[] dy) {
    int gvar = table("gvar"), shared = gvar + i32(gvar + 8), offsets = gvar + 20, base = gvar + i32(gvar + 16);
    if (glyph >= u16(gvar + 12)) return;
    boolean far = (u16(gvar + 14) & 1) != 0;
    int start = far ? i32(offsets + 4 * glyph) : 2 * u16(offsets + 2 * glyph), end = far ? i32(offsets + 4 * glyph + 4) : 2 * u16(offsets + 2 * glyph + 2);
    if (end <= start) return;
    start += base;
    int count = u16(start), header = start + 4, axes = at.length, data = start + u16(start + 2);
    int[] common = null;
    if ((count & 0x8000) != 0) {
      read = data;
      common = points();
      data = read;
    }
    for (int t = 0; t < (count & 0xfff); t++) {
      int size = u16(header), index = u16(header + 2), peak = shared + 2 * axes * (index & 0xfff);
      header += 4;
      if ((index & 0x8000) != 0) { peak = header; header += 2 * axes; }
      int from = 0, to = 0;
      if ((index & 0x4000) != 0) { from = header; to = header + 2 * axes; header += 4 * axes; }
      float scale = 1;
      for (int i = 0; i < axes && scale != 0; i++) {
        float p = s16(peak + 2 * i) / 16384f, v = at[i];
        if (p == 0 || v == p) continue;
        float low = from != 0 ? s16(from + 2 * i) / 16384f : Math.min(0, p), high = from != 0 ? s16(to + 2 * i) / 16384f : Math.max(0, p);
        if (v <= low && low != p || v >= high && high != p || v < low || v > high) scale = 0;
        else if (v < p) scale *= (v - low) / (p - low);
        else scale *= (high - v) / (high - p);
      }
      if (scale != 0) {
        read = data;
        int[] points = (index & 0x2000) != 0 ? points() : common;
        int number = points == null ? x.length : points.length;
        int[] mx = deltas(number), my = deltas(number);
        if (points == null) for (int i = 0; i < number; i++) { dx[i] += scale * mx[i]; dy[i] += scale * my[i]; }
        else {
          float[] ox = new float[x.length], oy = new float[x.length];
          boolean[] set = new boolean[x.length];
          for (int i = 0; i < number; i++) if (points[i] < x.length) { ox[points[i]] = mx[i]; oy[points[i]] = my[i]; set[points[i]] = true; }
          if (ends != null) for (int c = 0, first = 0; c < ends.length; first = ends[c++] + 1) { between(x, ox, set, first, ends[c]); between(y, oy, set, first, ends[c]); }
          for (int i = 0; i < x.length; i++) { dx[i] += scale * ox[i]; dy[i] += scale * oy[i]; }
        }
      }
      data += size;
    }
  }

  /** Points of a contour that are not named move with their named neighbours. */
  private static void between(int[] at, float[] move, boolean[] set, int first, int last) {
    int one = first;
    while (one <= last && !set[one]) one++;
    if (one > last) return;
    int before = one;
    do {
      int next = before == last ? first : before + 1;
      while (!set[next]) next = next == last ? first : next + 1;
      for (int i = before == last ? first : before + 1; i != next; i = i == last ? first : i + 1) {
        int a = at[before], b = at[next], v = at[i];
        float da = move[before], db = move[next];
        if (a > b) { int s = a; a = b; b = s; float d = da; da = db; db = d; }
        move[i] = a == b ? da == db ? da : 0 : v <= a ? da : v >= b ? db : da + (db - da) * (v - a) / (b - a);
      }
      before = next;
    } while (before != one);
  }

  // ---- Writing ----

  private static void put(ByteArrayOutputStream out, int value) { out.write(value >> 8); out.write(value); }

  private byte[] write(Map<String, Float> values) {
    float[] at = coordinates(values);
    ByteArrayOutputStream shapes = new ByteArrayOutputStream(tables.get("glyf")[1]), sizes = new ByteArrayOutputStream(), places = new ByteArrayOutputStream();
    for (int g = 0; g < glyphs; g++) {
      put(places, shapes.size() >> 16);
      put(places, shapes.size());
      int start = glyf + (wide ? i32(loca + 4 * g) : 2 * u16(loca + 2 * g)), end = glyf + (wide ? i32(loca + 4 * g + 4) : 2 * u16(loca + 2 * g + 2));
      int advance = u16(hmtx + 4 * Math.min(g, metrics - 1)), side = s16(g < metrics ? hmtx + 4 * g + 2 : hmtx + 4 * metrics + 2 * (g - metrics));
      int contours = end > start ? s16(start) : 0, left = end > start ? s16(start + 2) : 0;
      int[] ends = new int[Math.max(0, contours)];
      int p = start + 10, count = 0;
      if (contours > 0) {
        for (int i = 0; i < contours; i++, p += 2) ends[i] = u16(p);
        count = ends[contours - 1] + 1;
        p += 2 + u16(p); // without the hinting program
      } else if (contours < 0) for (int q = p, flags = 32; (flags & 32) != 0; count++) { flags = u16(q); q += part(flags); }
      int[] x = new int[count + 4], y = new int[count + 4];
      byte[] flag = new byte[count];
      if (contours > 0) {
        for (int i = 0; i < count;) {
          int f = u8(p++), again = (f & 8) != 0 ? u8(p++) : 0;
          for (int k = 0; k <= again && i < count; k++) flag[i++] = (byte) f;
        }
        for (int i = 0, v = 0; i < count; i++) {
          if ((flag[i] & 2) != 0) v += (flag[i] & 16) != 0 ? u8(p++) : -u8(p++);
          else if ((flag[i] & 16) == 0) { v += s16(p); p += 2; }
          x[i] = v;
        }
        for (int i = 0, v = 0; i < count; i++) {
          if ((flag[i] & 4) != 0) v += (flag[i] & 32) != 0 ? u8(p++) : -u8(p++);
          else if ((flag[i] & 32) == 0) { v += s16(p); p += 2; }
          y[i] = v;
        }
      }
      x[count] = left - side; // the glyph's origin and the end of its advance move as points do
      x[count + 1] = left - side + advance;
      float[] dx = new float[count + 4], dy = new float[count + 4];
      vary(g, at, x, y, contours < 0 ? null : ends, dx, dy);
      int origin = Math.round(x[count] + dx[count]), to = Math.round(x[count + 1] + dx[count + 1]);
      if (contours > 0) {
        int x0 = Integer.MAX_VALUE, y0 = x0, x1 = Integer.MIN_VALUE, y1 = x1;
        for (int i = 0; i < count; i++) {
          x[i] = Math.round(x[i] + dx[i]);
          y[i] = Math.round(y[i] + dy[i]);
          x0 = Math.min(x0, x[i]); x1 = Math.max(x1, x[i]); y0 = Math.min(y0, y[i]); y1 = Math.max(y1, y[i]);
        }
        left = x0;
        for (int v : new int[]{contours, x0, y0, x1, y1}) put(shapes, v);
        for (int v : ends) put(shapes, v);
        put(shapes, 0);
        for (int i = 0; i < count; i++) shapes.write(flag[i] & 0x41); // on the curve or not; every number takes two bytes
        for (int i = 0; i < count; i++) put(shapes, x[i] - (i == 0 ? 0 : x[i - 1]));
        for (int i = 0; i < count; i++) put(shapes, y[i] - (i == 0 ? 0 : y[i - 1]));
      } else if (contours < 0) {
        shapes.write(font, start, 10);
        for (int i = 0, flags; i < count; i++, p += part(flags)) {
          flags = u16(p);
          boolean words = (flags & 1) != 0;
          int one = words ? s16(p + 4) : (byte) u8(p + 4), two = words ? s16(p + 6) : (byte) u8(p + 5);
          if ((flags & 2) != 0) { one += Math.round(dx[i]); two += Math.round(dy[i]); }
          else if (!words) { one &= 255; two &= 255; } // point numbers
          put(shapes, (flags | 1) & ~0x100);
          put(shapes, u16(p + 2));
          put(shapes, one);
          put(shapes, two);
          int head = words ? 8 : 6;
          shapes.write(font, p + head, part(flags) - head);
        }
      }
      while ((shapes.size() & 3) != 0) shapes.write(0);
      put(sizes, Math.max(0, to - origin));
      put(sizes, left - origin);
    }
    put(places, shapes.size() >> 16);
    put(places, shapes.size());

    Map<String, byte[]> all = new TreeMap<>();
    for (var t : tables.entrySet()) if (!java.util.Set.of("fvar", "gvar", "avar", "HVAR", "VVAR", "MVAR", "STAT", "cvar", "cvt ", "fpgm", "prep", "gasp", "DSIG", "hdmx", "VDMX", "LTSH").contains(t.getKey()))
      all.put(t.getKey(), java.util.Arrays.copyOfRange(font, t.getValue()[0], t.getValue()[0] + t.getValue()[1]));
    all.put("glyf", shapes.toByteArray());
    all.put("loca", places.toByteArray());
    all.put("hmtx", sizes.toByteArray());
    all.get("head")[51] = 1; // long offsets
    all.get("hhea")[34] = (byte) (glyphs >> 8);
    all.get("hhea")[35] = (byte) glyphs;
    if (all.containsKey("OS/2") && values.containsKey("wght")) {
      int weight = Math.round(values.get("wght"));
      all.get("OS/2")[4] = (byte) (weight >> 8);
      all.get("OS/2")[5] = (byte) weight;
    }
    ByteArrayOutputStream out = new ByteArrayOutputStream(), body = new ByteArrayOutputStream();
    out.write(font, 0, 4);
    int power = Integer.highestOneBit(all.size());
    put(out, all.size());
    put(out, power * 16);
    put(out, Integer.numberOfTrailingZeros(power));
    put(out, (all.size() - power) * 16);
    for (var t : all.entrySet()) {
      out.writeBytes(t.getKey().getBytes(StandardCharsets.ISO_8859_1));
      int offset = 12 + 16 * all.size() + body.size();
      for (int v : new int[]{0, offset, t.getValue().length}) { put(out, v >> 16); put(out, v); }
      body.writeBytes(t.getValue());
      while ((body.size() & 3) != 0) body.write(0);
    }
    out.writeBytes(body.toByteArray());
    return out.toByteArray();
  }

  /** The size of one component of a glyph made of others. */
  private static int part(int flags) { return ((flags & 1) != 0 ? 8 : 6) + ((flags & 8) != 0 ? 2 : (flags & 64) != 0 ? 4 : (flags & 128) != 0 ? 8 : 0); }
}
