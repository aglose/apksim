package dev.apksim.art;

import java.text.BreakIterator;
import java.util.ArrayList;
import java.util.List;

/**
 * Where lines may break and where they do: the Unicode line breaking rules with a phone's own for links, then either
 * filling each line in turn or weighing all the lines of a paragraph together.
 */
final class LineBreaks {
  private LineBreaks() {}

  // ---- Places where a line may break ----

  /** Unicode's line breaking classes. Those that the rules treat alike share one. */
  private enum Kind { BK, SP, ZW, WJ, GL, CM, ZWJ, BA, BB, B2, HY, CL, CP, EX, IN, IS, SY, OP, QU, NS, NU, PR, PO, ID, EB, EM, RI, H2, H3, JL, JV, JT, HL, SA, AL, CB }

  private static final String OPENING = "\u00a1\u00bf\u2e18", CLOSING = "\u3001\u3002\ufe11\ufe12\ufe50\ufe52\uff0c\uff0e\uff61\uff64",
      SMALL = "\u3005\u303b\u303c\u309b\u309c\u309d\u309e\u30a0\u30fb\u30fc\u30fd\u30fe\uff1a\uff1b\uff65\uff70\uff9e\uff9f\u203c\u203d\u2047\u2048\u2049\u17d6"
          + "\u3041\u3043\u3045\u3047\u3049\u3063\u3083\u3085\u3087\u308e\u3095\u3096\u30a1\u30a3\u30a5\u30a7\u30a9\u30c3\u30e3\u30e5\u30e7\u30ee\u30f5\u30f6";

  private static Kind kind(int cp) {
    if (cp < 128) {
      if (cp >= '0' && cp <= '9') return Kind.NU;
      if (Character.isLetter(cp)) return Kind.AL;
      switch (cp) {
        case '\n': case '\r': case 0xb: case 0xc: return Kind.BK;
        case ' ': return Kind.SP;
        case '\t': case '|': return Kind.BA;
        case '-': return Kind.HY;
        case '!': case '?': return Kind.EX;
        case ',': case '.': case ':': case ';': return Kind.IS;
        case '/': return Kind.SY;
        case '(': case '[': case '{': return Kind.OP;
        case ')': case ']': return Kind.CP;
        case '}': return Kind.CL;
        case '"': case '\'': return Kind.QU;
        case '$': case '+': case '\\': return Kind.PR;
        case '%': return Kind.PO;
        default: return cp < 32 || cp == 127 ? Kind.CM : Kind.AL;
      }
    }
    switch (cp) {
      case 0x85: case 0x2028: case 0x2029: return Kind.BK;
      case 0x200b: return Kind.ZW;
      case 0x2060: case 0xfeff: return Kind.WJ;
      case 0xa0: case 0x202f: case 0x2007: case 0x2011: case 0x34f: case 0x180e: return Kind.GL;
      case 0x200d: return Kind.ZWJ;
      case 0xad: case 0x2010: case 0x2012: case 0x2013: case 0x58a: case 0x5be: case 0x964: case 0x965: case 0x3000: case 0x205f: case 0x1680: return Kind.BA;
      case 0xb4: case 0x2c8: case 0x2cc: case 0x1ffd: return Kind.BB;
      case 0x2014: return Kind.B2;
      case 0x2024: case 0x2025: case 0x2026: case 0xfe19: return Kind.IN;
      case 0x37e: case 0x589: case 0x60c: case 0x60d: case 0x7f8: case 0x2044: return Kind.IS;
      case 0x5c6: case 0x61b: case 0x61e: case 0x61f: case 0x6d4: case 0xff01: case 0xff1f: case 0xfe56: case 0xfe57: return Kind.EX;
      case 0xa2: case 0xb0: case 0x2030: case 0x2031: case 0x2032: case 0x2033: case 0x2034: case 0x2103: case 0x2109: case 0xff05: case 0xffe0: return Kind.PO;
      case 0xb1: case 0x2116: case 0x2212: case 0x2213: return Kind.PR;
      case 0xfffc: return Kind.CB;
      default:
    }
    if (OPENING.indexOf(cp) >= 0) return Kind.OP;
    if (CLOSING.indexOf(cp) >= 0) return Kind.CL;
    if (SMALL.indexOf(cp) >= 0) return Kind.NS;
    if (cp >= 0x2000 && cp <= 0x200a) return Kind.BA;
    if (cp >= 0x1f1e6 && cp <= 0x1f1ff) return Kind.RI;
    if (cp >= 0x1f3fb && cp <= 0x1f3ff) return Kind.EM;
    if (cp >= 0xac00 && cp <= 0xd7a3) return (cp - 0xac00) % 28 == 0 ? Kind.H2 : Kind.H3;
    if (cp >= 0x1100 && cp <= 0x115f) return Kind.JL;
    if (cp >= 0x1160 && cp <= 0x11a7) return Kind.JV;
    if (cp >= 0x11a8 && cp <= 0x11ff) return Kind.JT;
    var script = Character.UnicodeScript.of(cp);
    int type = Character.getType(cp);
    if (script == Character.UnicodeScript.THAI || script == Character.UnicodeScript.LAO || script == Character.UnicodeScript.KHMER || script == Character.UnicodeScript.MYANMAR)
      return type == Character.DECIMAL_DIGIT_NUMBER ? Kind.NU : Kind.SA;
    switch (type) {
      case Character.NON_SPACING_MARK: case Character.COMBINING_SPACING_MARK: case Character.ENCLOSING_MARK: case Character.CONTROL: case Character.FORMAT: return Kind.CM;
      case Character.DECIMAL_DIGIT_NUMBER: return cp >= 0xff10 && cp <= 0xff19 ? Kind.ID : Kind.NU;
      case Character.START_PUNCTUATION: return Kind.OP;
      case Character.END_PUNCTUATION: return Kind.CL;
      case Character.INITIAL_QUOTE_PUNCTUATION: case Character.FINAL_QUOTE_PUNCTUATION: return Kind.QU;
      case Character.CURRENCY_SYMBOL: return Kind.PR;
      default:
    }
    if (cp >= 0x1f000 && cp <= 0x1faff) return cp >= 0x1f466 && cp <= 0x1f478 || cp >= 0x1f44a && cp <= 0x1f450 || cp >= 0x1f645 && cp <= 0x1f64f ? Kind.EB : Kind.ID;
    if (script == Character.UnicodeScript.HAN || script == Character.UnicodeScript.HIRAGANA || script == Character.UnicodeScript.KATAKANA || script == Character.UnicodeScript.BOPOMOFO
        || cp >= 0x3000 && cp <= 0x33ff || cp >= 0xff01 && cp <= 0xff60 || cp >= 0x2614 && cp <= 0x2615 || cp >= 0x231a && cp <= 0x231b || cp >= 0x20000 && cp <= 0x3ffff) return Kind.ID;
    return script == Character.UnicodeScript.HEBREW ? Kind.HL : Kind.AL;
  }

  private static boolean letter(Kind k) { return k == Kind.AL || k == Kind.HL; }
  private static boolean picture(Kind k) { return k == Kind.ID || k == Kind.EB || k == Kind.EM; }
  private static boolean korean(Kind k) { return k == Kind.H2 || k == Kind.H3 || k == Kind.JL || k == Kind.JV || k == Kind.JT; }

  /** Whether a line may break before each char of the text. The end always may. Hyphens count only when words may be divided. */
  static boolean[] places(String text, boolean divide) {
    int length = text.length();
    boolean[] may = new boolean[length + 1];
    may[length] = true;
    Kind before = null, base = null; // the last class with marks folded in, and the last one before spaces
    boolean spaces = false, thai = false, number = false;
    int flags = 0;
    for (int i = 0; i < length;) {
      int cp = text.codePointAt(i);
      Kind now = kind(cp);
      if (now == Kind.SA) { thai = true; now = Kind.AL; }
      boolean joined = before == Kind.ZWJ;
      if (now == Kind.CM || now == Kind.ZWJ) {
        if (before != null && before != Kind.BK && before != Kind.SP && before != Kind.ZW) { // a mark belongs to what it follows
          before = now == Kind.ZWJ ? now : base;
          i += Character.charCount(cp);
          continue;
        }
        now = Kind.AL;
      }
      if (i > 0 && !joined) may[i] = between(before == Kind.SP ? before : base, base, now, spaces, flags, number);
      flags = now == Kind.RI ? flags + 1 : 0;
      number = now == Kind.NU || number && (now == Kind.SY || now == Kind.IS || now == Kind.CL || now == Kind.CP);
      before = now;
      spaces = now == Kind.SP;
      if (now != Kind.SP) base = now;
      i += Character.charCount(cp);
    }
    if (thai) dictionary(text, may);
    if (!divide) for (int i = 1; i < length; i++) if (text.charAt(i - 1) == '\u00ad' || text.charAt(i - 1) == '-' && !Character.isWhitespace(text.charAt(i))) may[i] = false;
    links(text, may);
    return may;
  }

  /** The numbered rules of the Unicode algorithm from 4 on. last is the class before any spaces. */
  private static boolean between(Kind before, Kind last, Kind now, boolean spaces, int flags, boolean number) {
    if (before == Kind.BK) return true;
    if (now == Kind.BK || now == Kind.SP || now == Kind.ZW) return false;
    if (last == Kind.ZW) return true;
    if (now == Kind.WJ || last == Kind.WJ && !spaces) return false;
    if (last == Kind.GL && !spaces) return false;
    if (now == Kind.GL) return spaces || last == Kind.BA || last == Kind.HY;
    if (now == Kind.CL || now == Kind.CP || now == Kind.EX || now == Kind.IS || now == Kind.SY) return false;
    if (last == Kind.OP) return false;
    if ((last == Kind.CL || last == Kind.CP) && now == Kind.NS) return false;
    if (last == Kind.B2 && now == Kind.B2) return false;
    if (spaces || last == null) return true;
    if (now == Kind.QU || last == Kind.QU) return false;
    if (now == Kind.CB || last == Kind.CB) return true;
    if (now == Kind.BA || now == Kind.HY || now == Kind.NS || last == Kind.BB) return false;
    if (last == Kind.SY && now == Kind.HL) return false;
    if (now == Kind.IN) return false;
    if (letter(last) && now == Kind.NU || last == Kind.NU && letter(now)) return false;
    if (last == Kind.PR && picture(now) || picture(last) && now == Kind.PO) return false;
    if ((last == Kind.PR || last == Kind.PO) && letter(now) || letter(last) && (now == Kind.PR || now == Kind.PO)) return false;
    if (number && (now == Kind.PO || now == Kind.PR || now == Kind.NU)) return false;
    if ((last == Kind.PO || last == Kind.PR) && (now == Kind.OP || now == Kind.NU)) return false;
    if (now == Kind.NU && (last == Kind.HY || last == Kind.IS || last == Kind.NU || last == Kind.SY)) return false;
    if (last == Kind.JL && (now == Kind.JL || now == Kind.JV || now == Kind.H2 || now == Kind.H3)) return false;
    if ((last == Kind.JV || last == Kind.H2) && (now == Kind.JV || now == Kind.JT) || (last == Kind.JT || last == Kind.H3) && now == Kind.JT) return false;
    if (korean(last) && now == Kind.PO || last == Kind.PR && korean(now)) return false;
    if (letter(last) && letter(now)) return false;
    if (last == Kind.IS && letter(now)) return false;
    if ((letter(last) || last == Kind.NU) && now == Kind.OP || last == Kind.CP && (letter(now) || now == Kind.NU)) return false;
    if (last == Kind.RI && now == Kind.RI) return flags % 2 == 0;
    return !(last == Kind.EB && now == Kind.EM);
  }

  /** Thai and its neighbours have no spaces between words, so Java's dictionary finds them. */
  private static void dictionary(String text, boolean[] may) {
    BreakIterator words = BreakIterator.getLineInstance(java.util.Locale.forLanguageTag("th"));
    words.setText(text);
    for (int at = words.first(); at != BreakIterator.DONE; at = words.next())
      if (at > 0 && at < text.length() && kind(text.codePointAt(at)) == Kind.SA && kind(text.codePointBefore(at)) == Kind.SA) may[at] = true;
  }

  /** A web or mail address breaks beside its punctuation, not where the usual rules would break it. */
  private static void links(String text, boolean[] may) {
    if (text.indexOf('@') < 0 && !text.contains("://")) return;
    int length = text.length();
    for (int start = 0; start < length;) {
      if (Character.isWhitespace(text.charAt(start))) { start++; continue; }
      int end = start;
      while (end < length && !Character.isWhitespace(text.charAt(end))) end++;
      String word = text.substring(start, end);
      int mail = word.indexOf('@'), web = word.indexOf("://");
      if (mail >= 0 && mail < word.length() - 1 || web >= 0 && web < word.length() - 3) for (int i = 1; i < word.length(); i++) {
        char last = word.charAt(i - 1), now = word.charAt(i);
        boolean slash = now == '/' && last != '/' && !(i + 1 < word.length() && word.charAt(i + 1) == '/');
        may[start + i] = ":=&".indexOf(last) >= 0 || last == '/' && i >= 2 && word.charAt(i - 2) == '/' || last != '-' && ("~.,-_?#%=&".indexOf(now) >= 0 || slash);
      }
      start = end;
    }
  }

  /** The start of the web or mail address that a place is in, or -1. */
  static int link(String text, int at) {
    int start = at, end = at;
    while (start > 0 && !Character.isWhitespace(text.charAt(start - 1))) start--;
    while (end < text.length() && !Character.isWhitespace(text.charAt(end))) end++;
    int mail = text.indexOf('@', start), web = text.indexOf("://", start);
    return start < at && (mail >= 0 && mail < end - 1 || web >= 0 && web < end - 3) ? start : -1;
  }

  // ---- Choosing breaks ----

  /** Spaces that hang past the end of a line without taking room. */
  static boolean hangs(char c) {
    return c == ' ' || c == '\t' || c == '\n' || c == 0x1680 || c >= 0x2000 && c <= 0x200a && c != 0x2007 || c == 0x205f || c == 0x3000;
  }

  /** The room on each line of a paragraph, counted from zero. */
  interface Room { float at(int line); }

  private static final float OVERFULL = 1e12f, DESPERATE = 1e10f;

  /**
   * The ends of the lines of a paragraph that is weighed as a whole: the squares of the room left over count, and so
   * does every line. With balanced the last line counts as well. Widths start at from, as the text does.
   */
  static int[] weigh(String text, int from, int end, boolean[] may, float[] widths, int base, Room room, boolean balanced, float size) {
    float narrow = Math.min(room.at(0), room.at(1));
    // Each place: its offset, the width up to it with and without the spaces there, and what it costs.
    List<float[]> costs = new ArrayList<>();
    List<Integer> offsets = new ArrayList<>();
    offsets.add(from);
    costs.add(new float[]{0, 0, 0});
    float sum = 0, seen = 0, word = 0;
    int start = from;
    for (int i = from; i < end; i++) {
      sum += widths[i - base];
      if (!hangs(text.charAt(i))) seen = sum;
      if (!may[i + 1 - from]) continue;
      if (seen - word > narrow) {
        // The word needs more than a line, so it may break inside too, at a price.
        float inside = word;
        for (int j = start; j <= i; j++) {
          if (j > start && widths[j - base] > 0 && inside <= seen) { offsets.add(j); costs.add(new float[]{inside, inside, DESPERATE}); }
          inside += widths[j - base];
        }
      }
      offsets.add(i + 1);
      costs.add(new float[]{sum, seen, 0});
      word = sum;
      start = i + 1;
    }
    int count = offsets.size();
    float[] score = new float[count];
    int[] previous = new int[count], line = new int[count];
    float each = size * room.at(0); // the price of one more line
    int active = 0;
    for (int i = 1; i < count; i++) {
      boolean last = i == count - 1;
      float best = Float.MAX_VALUE, hope = 0;
      int at = -1, width = -1;
      float left = 0;
      for (int j = active; j < i; j++) {
        if (line[j] != width) { width = line[j]; left = costs.get(i)[1] - room.at(width); hope = 0; }
        if (score[j] + hope >= best) continue;
        float over = costs.get(j)[0] - left, cost = 0, more = 0;
        if (over < -.001f) cost = OVERFULL;
        else if (last && !balanced) more = 4 * costs.get(j)[2];
        else cost = over * over;
        if (over < -.001f) active = j + 1;
        else hope = cost;
        float all = score[j] + cost + more;
        if (all <= best) { best = all; at = j; }
      }
      if (at < 0) at = i - 1;
      score[i] = best + costs.get(i)[2] + each;
      previous[i] = at;
      line[i] = line[at] + 1;
    }
    int[] ends = new int[line[count - 1]];
    for (int i = count - 1, k = ends.length; i > 0; i = previous[i]) ends[--k] = offsets.get(i);
    return ends;
  }
}
