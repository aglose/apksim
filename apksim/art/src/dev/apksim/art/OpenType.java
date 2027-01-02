package dev.apksim.art;

import dev.apksim.art.Typefaces.Face;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.TreeMap;

/**
 * The tables of a font file that measuring needs: characters to glyphs, advances, line metrics, and the substitution
 * and kerning rules for scripts whose letters stand side by side. Java2D can shape text, but not with the features
 * that an app picks, and its fractions differ from a phone's.
 */
final class OpenType {
  /** The whole file of a variable font, or null; the faces made from it, and for one of those the face it came from. */
  final byte[] variable;
  final Map<Map<String, Float>, Face> variants = new java.util.concurrent.ConcurrentHashMap<>();
  Face origin;
  private byte[] font;
  private final Map<String, int[]> tables = new HashMap<>();
  final int units, glyphs;
  private final int cmap, hmtx, wide;
  private final Layout gsub, gpos;
  private final Map<Integer, Integer> kern = new HashMap<>();

  OpenType(byte[] font, int index) {
    this.font = font;
    int start = 0;
    if (font.length > 16 + 4 * index && tag(0).equals("ttcf")) start = i32(12 + 4 * index);
    for (int i = 0, count = u16(start + 4), at = start + 12; i < count; i++, at += 16) tables.put(tag(at), new int[]{i32(at + 8), i32(at + 12)});
    variable = tables.containsKey("fvar") && tables.containsKey("gvar") && !tag(0).equals("ttcf") ? font : null;
    keep("head", "hhea", "maxp", "hmtx", "cmap", "GSUB", "GPOS", "kern", "OS/2", "post");
    int head = table("head"), hhea = table("hhea"), maxp = table("maxp");
    units = head < 0 || u16(head + 18) == 0 ? 1000 : u16(head + 18);
    glyphs = maxp < 0 ? 0 : u16(maxp + 4);
    wide = hhea < 0 ? 0 : u16(hhea + 34);
    hmtx = table("hmtx");
    cmap = characters();
    gsub = table("GSUB") < 0 ? null : new Layout(table("GSUB"));
    gpos = table("GPOS") < 0 ? null : new Layout(table("GPOS"));
    if ((gpos == null || !gpos.names().contains("kern")) && table("kern") >= 0) kern(table("kern"));
  }

  /** Lets go of the rest of the file: most of it is outlines, which Java2D has read. */
  private void keep(String... names) {
    var out = new java.io.ByteArrayOutputStream();
    Map<String, int[]> kept = new HashMap<>();
    for (String name : names) {
      int[] t = tables.get(name);
      if (t == null || t[0] < 0 || t[0] >= font.length) continue;
      int size = Math.min(name.equals("post") ? 32 : t[1], font.length - t[0]);
      kept.put(name, new int[]{out.size(), size});
      out.write(font, t[0], size);
    }
    tables.clear();
    tables.putAll(kept);
    font = out.toByteArray();
  }

  // ---- Bytes ----

  int u8(int at) { return at < 0 || at >= font.length ? 0 : font[at] & 255; }
  int u16(int at) { return u8(at) << 8 | u8(at + 1); }
  int s16(int at) { return (short) u16(at); }
  int i32(int at) { return u16(at) << 16 | u16(at + 2); }
  private String tag(int at) { return at + 4 > font.length ? "" : new String(font, at, 4, StandardCharsets.ISO_8859_1); }

  /** Where a table starts, or -1. */
  int table(String name) { int[] t = tables.get(name); return t == null ? -1 : t[0]; }

  // ---- Characters and advances ----

  private int characters() {
    int start = table("cmap"), best = -1, rank = -1;
    if (start < 0) return -1;
    for (int i = 0; i < u16(start + 2); i++) {
      int platform = u16(start + 4 + 8 * i), encoding = u16(start + 6 + 8 * i), at = start + i32(start + 8 + 8 * i), format = u16(at);
      int score = format != 4 && format != 12 && format != 6 && format != 0 ? -1 : platform == 3 && encoding == 10 ? 6 : platform == 0 && format == 12 ? 5
          : platform == 3 && encoding == 1 ? 4 : platform == 0 ? 3 : platform == 3 && encoding == 0 ? 2 : 1;
      if (score > rank) { best = at; rank = score; }
    }
    return best;
  }

  /** The glyph of a character, 0 when the font has none. */
  int glyph(int cp) {
    if (cmap < 0) return 0;
    switch (u16(cmap)) {
      case 0: return cp < 256 ? u8(cmap + 6 + cp) : 0;
      case 6: { int i = cp - u16(cmap + 6); return i >= 0 && i < u16(cmap + 8) ? u16(cmap + 10 + 2 * i) : 0; }
      case 4: {
        if (cp > 0xffff) return 0;
        int twice = u16(cmap + 6), ends = cmap + 14, low = 0, high = twice / 2 - 1;
        while (low < high) { int mid = (low + high) >>> 1; if (u16(ends + 2 * mid) < cp) low = mid + 1; else high = mid; }
        int starts = ends + twice + 2 + 2 * low, first = u16(starts), delta = u16(starts + twice), offset = u16(starts + 2 * twice);
        if (cp < first || cp > u16(ends + 2 * low)) return 0;
        if (offset == 0) return cp + delta & 0xffff;
        int glyph = u16(starts + 2 * twice + offset + 2 * (cp - first));
        return glyph == 0 ? 0 : glyph + delta & 0xffff;
      }
      default: {
        int low = 0, high = i32(cmap + 12) - 1;
        while (low <= high) {
          int mid = (low + high) >>> 1, at = cmap + 16 + 12 * mid;
          if (cp < i32(at)) high = mid - 1;
          else if (cp > i32(at + 4)) low = mid + 1;
          else return i32(at + 8) + cp - i32(at);
        }
        return 0;
      }
    }
  }

  /** The advance of a glyph in font units. */
  int advance(int glyph) { return hmtx < 0 || wide == 0 ? 0 : u16(hmtx + 4 * Math.min(glyph, wide - 1)); }

  /** Ascent (negative), descent, top (negative), bottom and leading for a size of one. */
  float[] metrics() {
    int hhea = table("hhea"), os2 = table("OS/2"), head = table("head");
    int up = hhea < 0 ? 0 : s16(hhea + 4), down = hhea < 0 ? 0 : s16(hhea + 6), gap = hhea < 0 ? 0 : s16(hhea + 8);
    if (os2 >= 0 && ((u16(os2 + 62) & 128) != 0 || up == 0 && down == 0)) {
      up = s16(os2 + 68); down = s16(os2 + 70); gap = s16(os2 + 72);
      if (up == 0 && down == 0) { up = u16(os2 + 74); down = -u16(os2 + 76); }
    }
    float top = head < 0 ? up : s16(head + 42), bottom = head < 0 ? down : s16(head + 38), u = units;
    return new float[]{-up / u, -down / u, -top / u, -bottom / u, gap / u};
  }

  /** Underline position (down) and thickness for a size of one. */
  float[] underline() {
    int post = table("post");
    if (post < 0 || s16(post + 10) == 0) return new float[]{1 / 9f, 1 / 18f};
    return new float[]{-s16(post + 8) / (float) units, s16(post + 10) / (float) units};
  }

  private void kern(int start) {
    if (u16(start) != 0) return;
    for (int i = 0, at = start + 4; i < u16(start + 2); i++, at += u16(at + 2)) {
      if (u16(at + 4) >> 8 != 0 || (u16(at + 4) & 7) != 1) continue;
      for (int j = 0; j < u16(at + 6); j++) kern.put(i32(at + 14 + 6 * j), s16(at + 18 + 6 * j));
    }
  }

  // ---- Shaping ----

  /** Glyphs with the index of the character that each began at and the kerning after each, in font units. */
  static final class Shaped {
    int[] glyph, from, kern;
    int count;
    private void replace(int at, int[] with) {
      int more = with.length - 1;
      if (count + more > glyph.length) {
        glyph = Arrays.copyOf(glyph, count + more + 8);
        from = Arrays.copyOf(from, count + more + 8);
      }
      System.arraycopy(glyph, at + 1, glyph, at + 1 + more, count - at - 1);
      System.arraycopy(from, at + 1, from, at + 1 + more, count - at - 1);
      for (int i = 0; i < with.length; i++) { glyph[at + i] = with[i]; from[at + i] = from[at]; }
      count += more;
    }
    private void drop(int at) {
      System.arraycopy(glyph, at + 1, glyph, at, count - at - 1);
      System.arraycopy(from, at + 1, from, at, count - at - 1);
      count--;
    }
  }

  private static final Set<String> ALWAYS = Set.of("ccmp", "locl", "rlig", "liga", "clig", "calt", "kern", "dist");

  /** The features of a setting like "'tnum' 1, liga off", with the ones that are always on. */
  static Map<String, Integer> features(String setting) {
    Map<String, Integer> all = new TreeMap<>();
    for (String name : ALWAYS) all.put(name, 1);
    if (setting == null) return all;
    for (String part : setting.split(",")) {
      var m = java.util.regex.Pattern.compile("\\s*([+-]?)(['\"]?)([!-~ ]{4})\\2\\s*=?\\s*(on|off|\\d+|)\\s*").matcher(part);
      if (!m.matches()) continue; // the phone's parser leaves out what it cannot read too
      String value = m.group(4);
      all.put(m.group(3), m.group(1).equals("-") || value.equals("off") ? 0 : value.isEmpty() || value.equals("on") ? 1 : Integer.parseInt(value));
    }
    return all;
  }

  Shaped shape(char[] text, int start, int end, Map<String, Integer> features) {
    Shaped s = new Shaped();
    s.glyph = new int[end - start];
    s.from = new int[end - start];
    String script = "DFLT";
    for (int i = start; i < end;) {
      int cp = Character.codePointAt(text, i, end);
      if (script.equals("DFLT") && Character.isLetter(cp)) script = switch (Character.UnicodeScript.of(cp)) {
        case CYRILLIC -> "cyrl"; case GREEK -> "grek"; case HAN -> "hani"; case HIRAGANA, KATAKANA -> "kana"; case HANGUL -> "hang";
        case ARMENIAN -> "armn"; case GEORGIAN -> "geor"; default -> "latn";
      };
      s.from[s.count] = i - start;
      s.glyph[s.count++] = glyph(cp);
      i += Character.charCount(cp);
    }
    if (gsub != null) for (int[] lookup : gsub.lookups(script, features)) for (int i = 0; i < s.count;) i = gsub.substitute(lookup[0], s, i, lookup[1], 0);
    s.kern = new int[s.count];
    if (gpos != null) for (int[] lookup : gpos.lookups(script, features)) for (int i = 0; i < s.count; i++) gpos.adjust(lookup[0], s, i);
    if (!kern.isEmpty() && features.get("kern") != 0) for (int i = 0; i + 1 < s.count; i++) s.kern[i] += kern.getOrDefault(s.glyph[i] << 16 | s.glyph[i + 1], 0);
    return s;
  }

  /** The scripts, features and lookups of GSUB or GPOS. */
  private final class Layout {
    final int scripts, list, lookups;
    private final Map<String, List<int[]>> chosen = new java.util.concurrent.ConcurrentHashMap<>();

    Layout(int start) {
      scripts = start + u16(start + 4);
      list = start + u16(start + 6);
      lookups = start + u16(start + 8);
    }

    /** The lookups that the features turn on, each with its feature's value, in the font's order. */
    List<int[]> lookups(String script, Map<String, Integer> features) {
      return chosen.computeIfAbsent(script + features, key -> {
        int at = script(script);
        if (at < 0) at = script("DFLT");
        if (at < 0) at = script("latn");
        if (at < 0 || u16(at) == 0) return List.of();
        int lang = at + u16(at);
        TreeMap<Integer, Integer> found = new TreeMap<>();
        for (int i = -1; i < u16(lang + 4); i++) {
          int index = i < 0 ? u16(lang + 2) : u16(lang + 6 + 2 * i);
          if (index == 0xffff) continue;
          Integer value = i < 0 ? Integer.valueOf(1) : features.get(tag(list + 2 + 6 * index));
          if (value == null || value == 0) continue;
          int feature = list + u16(list + 6 + 6 * index);
          for (int j = 0; j < u16(feature + 2); j++) found.put(u16(feature + 4 + 2 * j), value);
        }
        List<int[]> result = new ArrayList<>();
        for (var e : found.entrySet()) result.add(new int[]{e.getKey(), e.getValue()});
        return result;
      });
    }

    private int script(String name) {
      for (int i = 0; i < u16(scripts); i++) if (tag(scripts + 2 + 6 * i).equals(name)) return scripts + u16(scripts + 6 + 6 * i);
      return -1;
    }

    private int coverage(int at, int glyph) {
      int count = u16(at + 2), low = 0, high = count - 1;
      boolean ranges = u16(at) == 2;
      while (low <= high) {
        int mid = (low + high) >>> 1, entry = at + 4 + mid * (ranges ? 6 : 2);
        if (glyph < u16(entry)) high = mid - 1;
        else if (glyph > (ranges ? u16(entry + 2) : u16(entry))) low = mid + 1;
        else return ranges ? u16(entry + 4) + glyph - u16(entry) : mid;
      }
      return -1;
    }

    private int classOf(int at, int glyph) {
      if (u16(at) == 1) { int i = glyph - u16(at + 2); return i >= 0 && i < u16(at + 4) ? u16(at + 6 + 2 * i) : 0; }
      int low = 0, high = u16(at + 2) - 1;
      while (low <= high) {
        int mid = (low + high) >>> 1, entry = at + 4 + 6 * mid;
        if (glyph < u16(entry)) high = mid - 1;
        else if (glyph > u16(entry + 2)) low = mid + 1;
        else return u16(entry + 4);
      }
      return 0;
    }

    /** Applies a lookup at a glyph and returns where to go on. */
    int substitute(int lookup, Shaped s, int at, int value, int depth) {
      int table = lookups + u16(lookups + 2 + 2 * lookup), kind = u16(table);
      if (depth > 6) return at + 1;
      for (int i = 0; i < u16(table + 4); i++) {
        int sub = table + u16(table + 6 + 2 * i), type = kind;
        if (type == 7) { type = u16(sub + 2); sub += i32(sub + 4); }
        if (type == 5 || type == 6) {
          int next = context(sub, type == 6, s, at, value, depth);
          if (next >= 0) return next;
          continue;
        }
        if (type < 1 || type > 4) continue; // 8 is for connected scripts, which Java2D shapes
        int covered = coverage(sub + u16(sub + 2), s.glyph[at]);
        if (covered < 0) continue;
        if (type == 1) { s.glyph[at] = u16(sub) == 1 ? s.glyph[at] + s16(sub + 4) & 0xffff : u16(sub + 6 + 2 * covered); return at + 1; }
        int set = sub + u16(sub + 6 + 2 * covered), count = u16(set);
        if (type == 2) {
          if (count == 0) { s.drop(at); return at; }
          int[] with = new int[count];
          for (int j = 0; j < count; j++) with[j] = u16(set + 2 + 2 * j);
          s.replace(at, with);
          return at + count;
        }
        if (type == 3) {
          if (value > count) continue;
          s.glyph[at] = u16(set + 2 * value);
          return at + 1;
        }
        for (int j = 0; j < count; j++) {
          int ligature = set + u16(set + 2 + 2 * j), parts = u16(ligature + 2);
          if (at + parts > s.count) continue;
          int k = 1;
          while (k < parts && s.glyph[at + k] == u16(ligature + 2 + 2 * k)) k++;
          if (k < parts) continue;
          s.glyph[at] = u16(ligature);
          for (k = 1; k < parts; k++) s.drop(at + 1);
          return at + 1;
        }
      }
      return at + 1;
    }

    /** A substitution that depends on the glyphs around. Returns where to go on, or -1 when it does not fit. */
    private int context(int sub, boolean chained, Shaped s, int at, int value, int depth) {
      int format = u16(sub);
      if (format == 3) {
        int p = sub + 2, before = 0, backs = 0, after = 0, aheads = 0;
        if (chained) { before = u16(p); backs = p + 2; p = backs + 2 * before; }
        int count = u16(p), inputs = p + 2;
        p = inputs + 2 * count;
        if (!chained) { inputs += 2; p += 2; }
        else { after = u16(p); aheads = p + 2; p = aheads + 2 * after; }
        if (at < before || at + count + after > s.count) return -1;
        for (int i = 0; i < before; i++) if (coverage(sub + u16(backs + 2 * i), s.glyph[at - 1 - i]) < 0) return -1;
        for (int i = 0; i < count; i++) if (coverage(sub + u16(inputs + 2 * i), s.glyph[at + i]) < 0) return -1;
        for (int i = 0; i < after; i++) if (coverage(sub + u16(aheads + 2 * i), s.glyph[at + count + i]) < 0) return -1;
        int records = chained ? u16(p) : u16(sub + 4);
        return apply(chained ? p + 2 : p, records, s, at, count, value, depth);
      }
      int covered = coverage(sub + u16(sub + 2), s.glyph[at]);
      if (covered < 0) return -1;
      boolean classes = format == 2;
      int backs = 0, inputs = 0, aheads = 0, sets = sub + 4;
      if (classes && chained) { backs = sub + u16(sub + 4); inputs = sub + u16(sub + 6); aheads = sub + u16(sub + 8); sets = sub + 10; }
      else if (classes) { inputs = sub + u16(sub + 4); sets = sub + 6; }
      int which = classes ? classOf(inputs, s.glyph[at]) : covered;
      if (which >= u16(sets) || u16(sets + 2 + 2 * which) == 0) return -1;
      int set = sub + u16(sets + 2 + 2 * which);
      rules:
      for (int r = 0; r < u16(set); r++) {
        int p = set + u16(set + 2 + 2 * r), before = 0, after = 0, records = 0;
        if (chained) {
          before = u16(p); p += 2;
          if (at < before) continue;
          for (int i = 0; i < before; i++, p += 2) if (u16(p) != (classes ? classOf(backs, s.glyph[at - 1 - i]) : s.glyph[at - 1 - i])) continue rules;
        }
        int count = u16(p); p += 2;
        if (!chained) { records = u16(p); p += 2; }
        if (at + count > s.count) continue;
        for (int i = 1; i < count; i++, p += 2) if (u16(p) != (classes ? classOf(inputs, s.glyph[at + i]) : s.glyph[at + i])) continue rules;
        if (chained) {
          after = u16(p); p += 2;
          if (at + count + after > s.count) continue;
          for (int i = 0; i < after; i++, p += 2) if (u16(p) != (classes ? classOf(aheads, s.glyph[at + count + i]) : s.glyph[at + count + i])) continue rules;
          records = u16(p); p += 2;
        }
        return apply(p, records, s, at, count, value, depth);
      }
      return -1;
    }

    private int apply(int records, int count, Shaped s, int at, int inputs, int value, int depth) {
      int end = at + inputs;
      for (int i = 0; i < count; i++) {
        int place = at + u16(records + 4 * i), size = s.count;
        if (place >= end) continue;
        substitute(u16(records + 2 + 4 * i), s, place, value, depth + 1);
        end += s.count - size;
      }
      return Math.max(at + 1, end);
    }

    /** Adds a positioning lookup's change of advance at a glyph: for a single glyph or a pair. */
    void adjust(int lookup, Shaped s, int at) {
      int table = lookups + u16(lookups + 2 + 2 * lookup), kind = u16(table);
      for (int i = 0; i < u16(table + 4); i++) {
        int sub = table + u16(table + 6 + 2 * i), type = kind;
        if (type == 9) { type = u16(sub + 2); sub += i32(sub + 4); }
        if (type != 1 && type != 2) continue; // marks go through Java2D
        int covered = coverage(sub + u16(sub + 2), s.glyph[at]), first = u16(sub + 4);
        if (covered < 0) continue;
        if (type == 1) { s.kern[at] += advance(first, u16(sub) == 1 ? sub + 6 : sub + 8 + covered * size(first)); return; }
        if (at + 1 >= s.count) return;
        int second = u16(sub + 6), step = size(first) + size(second);
        if (u16(sub) == 1) {
          int set = sub + u16(sub + 10 + 2 * covered), low = 0, high = u16(set) - 1, next = s.glyph[at + 1];
          while (low <= high) {
            int mid = (low + high) >>> 1, pair = set + 2 + mid * (2 + step);
            if (next < u16(pair)) high = mid - 1;
            else if (next > u16(pair)) low = mid + 1;
            else {
              s.kern[at] += advance(first, pair + 2);
              s.kern[at + 1] += advance(second, pair + 2 + size(first));
              return;
            }
          }
        } else {
          int one = classOf(sub + u16(sub + 8), s.glyph[at]), two = classOf(sub + u16(sub + 10), s.glyph[at + 1]);
          int value = sub + 16 + (one * u16(sub + 14) + two) * step;
          s.kern[at] += advance(first, value);
          s.kern[at + 1] += advance(second, value + size(first));
          return;
        }
      }
    }

    Set<String> names() {
      Set<String> names = new java.util.HashSet<>();
      for (int i = 0; i < u16(list); i++) names.add(tag(list + 2 + 6 * i));
      return names;
    }

    private int size(int format) { return 2 * Integer.bitCount(format); }
    private int advance(int format, int at) { return (format & 4) == 0 ? 0 : s16(at + 2 * Integer.bitCount(format & 3)); }
  }
}
