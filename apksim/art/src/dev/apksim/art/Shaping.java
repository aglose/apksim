package dev.apksim.art;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Typefaces.Face;
import dev.apksim.art.Typefaces.Strand;
import java.awt.Font;
import java.awt.GraphicsEnvironment;
import java.awt.font.GlyphVector;
import java.awt.geom.Point2D;
import java.text.Bidi;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.concurrent.ConcurrentHashMap;

/**
 * Advances and glyphs of text, a word at a time as on a phone: words are measured once and kept, and layout and
 * drawing share them. A plain word uses the font's own tables; one with marks or joined letters goes through Java2D.
 */
final class Shaping {
  /** Paint flags: this run starts at the left edge of its line, or ends at the right edge, where letter spacing is left out. */
  static final int LEFT = 1, RIGHT = 2;

  private Shaping() {}

  /** Glyph vectors in visual order with their origins, for text that starts at x. */
  record Glyphs(GlyphVector vector, float x) {}
  /** The width at the first char of each cluster, and the glyphs. */
  private record Word(float[] advances, List<Glyphs> glyphs, float width) {}
  private record Key(Face face, float size, boolean exact, String features, boolean rtl, String text) {}
  /** A stretch of one direction. */
  record Run(int start, int end, boolean rtl) {}

  private static final Map<Key, Word> WORDS = new LinkedHashMap<>(256, .75f, true) {
    @Override protected boolean removeEldestEntry(Map.Entry<Key, Word> eldest) { return size() > 3000; }
  };
  private static final Map<String, Map<String, Integer>> FEATURES = new ConcurrentHashMap<>();
  /** Turns joined letters off, as a phone does for spaced text. */
  private static final String APART = "liga 0, clig 0";

  // ---- Text ----

  /** The runs of a text in the order they are seen, with the direction that its first letter gives it. */
  static List<Run> runs(String text, int start, int end) {
    char[] chars = text.substring(start, end).toCharArray();
    if (!Bidi.requiresBidi(chars, 0, chars.length)) return List.of(new Run(start, end, false));
    Bidi bidi = new Bidi(chars, 0, null, 0, chars.length, Bidi.DIRECTION_DEFAULT_LEFT_TO_RIGHT);
    int count = bidi.getRunCount();
    byte[] levels = new byte[count];
    Run[] runs = new Run[count];
    for (int i = 0; i < count; i++) {
      levels[i] = (byte) bidi.getRunLevel(i);
      runs[i] = new Run(start + bidi.getRunStart(i), start + bidi.getRunLimit(i), (levels[i] & 1) == 1);
    }
    Bidi.reorderVisually(levels, 0, runs, 0, count);
    return List.of(runs);
  }

  private static int edges(int i, int count) { return (i == 0 ? LEFT : 0) | (i == count - 1 ? RIGHT : 0); }

  /** One advance per char: the first char of a cluster has its width and the others have none. */
  static float[] advances(String text, int start, int end, Ink ink) {
    List<Run> runs = runs(text, start, end);
    float[] all = new float[end - start];
    for (int i = 0; i < runs.size(); i++) {
      Run run = runs.get(i);
      System.arraycopy(advances(text, run.start, run.end, ink, run.rtl, edges(i, runs.size())), 0, all, run.start - start, run.end - run.start);
    }
    return all;
  }

  static List<Glyphs> glyphs(String text, int start, int end, Ink ink) { return glyphs(text, start, end, ink, LEFT | RIGHT); }

  static List<Glyphs> glyphs(String text, int start, int end, Ink ink, int trim) {
    List<Run> runs = runs(text, start, end);
    if (runs.size() == 1) return glyphs(text, start, end, ink, runs.get(0).rtl, trim);
    List<Glyphs> all = new ArrayList<>();
    float x = 0;
    for (int i = 0; i < runs.size(); i++) {
      Run run = runs.get(i);
      int edges = edges(i, runs.size()) & trim;
      for (Glyphs g : glyphs(text, run.start, run.end, ink, run.rtl, edges)) all.add(new Glyphs(g.vector, x + g.x));
      for (float w : advances(text, run.start, run.end, ink, run.rtl, edges)) x += w / ink.scaleX;
    }
    return all;
  }

  /** What Paint.measureText answers: whole pixels, rounded up. */
  static float measure(String text, int start, int end, Ink ink) { return (float) Math.ceil(width(text, start, end, ink)); }

  static float width(String text, int start, int end, Ink ink) {
    float sum = 0;
    for (float advance : advances(text, start, end, ink)) sum += advance;
    return sum;
  }

  /** The advances of one direction's run. */
  static float[] advances(String text, int start, int end, Ink ink, boolean rtl, int edges) {
    float[] result = new float[end - start];
    float spacing = ink.letterSpacing * ink.textSize * ink.scaleX;
    for (int at = start; at < end;) {
      int next = next(text, at, end);
      Word word = word(text.substring(at, next), ink, rtl);
      for (int i = 0; i < word.advances.length; i++) {
        float w = word.advances[i];
        if (w == 0) continue;
        w = w * ink.scaleX + spacing;
        if (ink.wordSpacing != 0 && text.charAt(at + i) == ' ') w += ink.wordSpacing;
        result[at + i - start] = w;
      }
      at = next;
    }
    if (spacing != 0 && edges != 0) {
      int first = 0, last = end - start - 1;
      while (first < last && result[first] == 0) first++;
      while (last > first && result[last] == 0) last--;
      if (end > start) {
        if ((edges & LEFT) != 0) result[rtl ? last : first] -= spacing / 2;
        if ((edges & RIGHT) != 0) result[rtl ? first : last] -= spacing / 2;
      }
    }
    return result;
  }

  /** Gives the letters of a ligature an equal part of its width each, for carets between them. */
  static float[] spread(String text, int start, float[] widths) {
    for (int i = 0; i < widths.length;) {
      int next = i + 1, letters = 1;
      while (next < widths.length && widths[next] == 0) next++;
      if (next > i + 1 && widths[i] > 0) {
        for (int at = cluster(text, start + i, start + next); at < start + next; at = cluster(text, at, start + next)) if (!hidden(text.charAt(at))) letters++;
        if (letters > 1) {
          float part = widths[i] / letters;
          widths[i] = part;
          for (int at = cluster(text, start + i, start + next); at < start + next; at = cluster(text, at, start + next)) if (!hidden(text.charAt(at))) widths[at - start] = part;
        }
      }
      i = next;
    }
    return widths;
  }

  /** The glyphs of one direction's run, before the paint's horizontal scale. */
  static List<Glyphs> glyphs(String text, int start, int end, Ink ink, boolean rtl, int edges) {
    List<String> words = new ArrayList<>();
    for (int at = start; at < end;) {
      int next = next(text, at, end);
      words.add(text.substring(at, next));
      at = next;
    }
    if (rtl) java.util.Collections.reverse(words);
    List<Glyphs> result = new ArrayList<>(words.size());
    float spacing = ink.letterSpacing * ink.textSize, x = (edges & LEFT) != 0 ? -spacing / 2 : 0;
    for (String one : words) {
      Word word = word(one, ink, rtl);
      if (spacing == 0) {
        for (Glyphs g : word.glyphs) result.add(new Glyphs(g.vector, x + g.x));
        x += word.width;
      } else for (Glyphs g : word.glyphs) {
        int count = g.vector.getNumGlyphs();
        GlyphVector vector = g.vector instanceof Emoji.Run pictures ? pictures.copy() : g.vector.getFont().createGlyphVector(Typefaces.CONTEXT, g.vector.getGlyphCodes(0, count, null));
        float extra = 0;
        for (int i = 0; i <= count; i++) {
          Point2D p = g.vector.getGlyphPosition(i);
          boolean wide = i < count && g.vector.getGlyphPosition(i + 1).getX() > p.getX();
          vector.setGlyphPosition(i, new Point2D.Float((float) p.getX() + extra + (wide ? spacing / 2 : 0), (float) p.getY()));
          if (wide) extra += spacing;
        }
        result.add(new Glyphs(vector, x));
        x += (float) g.vector.getGlyphPosition(count).getX() + extra;
      }
      if (ink.wordSpacing != 0 && one.equals(" ")) x += ink.wordSpacing / ink.scaleX;
    }
    return result;
  }

  private static boolean space(char c) { return c == ' ' || c >= 0x2000 && c <= 0x200a || c == 0x3000 || c < ' '; }
  private static boolean ideograph(char c) { return c >= 0x3400 && c <= 0x9fff; }

  /** Where the word that starts here ends: a space is a word of its own. */
  private static int next(String text, int at, int end) {
    for (int i = at + 1; i < end; i++) {
      char before = text.charAt(i - 1), c = text.charAt(i);
      if (space(before) || space(c) || ideograph(c) || i - at >= 200 && !Character.isLowSurrogate(c)) return i;
    }
    return end;
  }

  // ---- Words ----

  private static Word word(String text, Ink ink, boolean rtl) {
    // A phone rounds advances to whole pixels, those of the whole size below, unless the paint asks for exact ones.
    boolean exact = ink.scaleX != 1 || ink.skewX != 0 || (ink.bits & Ink.LINEAR) != 0 || ink.textSize < 1;
    String features = ink.letterSpacing == 0 ? ink.features : ink.features == null ? APART : APART + "," + ink.features;
    Key key = new Key(Typefaces.face(ink.typeface), ink.textSize, exact, features, rtl, text);
    synchronized (WORDS) {
      Word word = WORDS.get(key);
      if (word != null) return word;
    }
    Word word = shape(key);
    synchronized (WORDS) { WORDS.put(key, word); }
    return word;
  }

  /** A stretch that one font shows. */
  private record Piece(int start, int end, int place, boolean joined) {}

  /** A hinted advance: to the nearest 64th of a pixel first, and that to the nearest pixel. */
  private static float pixels(float advance) { return (float) Math.floor((Math.floor(advance * 64 + .5) + 32) / 64); }

  private static Word shape(Key key) {
    char[] text = key.text.toCharArray();
    for (int i = 0; i < text.length; i++) if (text[i] < 32) text[i] = ' ';
    Strand own = place(key, 0);
    boolean exact = key.exact || own.slanted(); // hinting is for upright letters
    List<Piece> pieces = new ArrayList<>(1);
    for (int at = 0; at < text.length;) {
      int next = cluster(text, at, text.length), cp = Character.codePointAt(text, at, text.length), place;
      boolean joined = key.rtl || next - at > Character.charCount(cp) || joined(cp);
      if (hidden(cp) && next - at == 1) place = NOTHING;
      else place = emoji(text, at, next, cp) ? EMOJI : own.shows(cp) ? 0 : other(key, cp, text[next - 1] == 0xfe0e);
      if (place == EMOJI || place == HOST_EMOJI) joined = true;
      Piece last = pieces.isEmpty() ? null : pieces.get(pieces.size() - 1);
      if (last != null && last.place == place && last.joined == joined) pieces.set(pieces.size() - 1, new Piece(last.start, next, place, joined));
      else pieces.add(new Piece(at, next, place, joined));
      at = next;
    }
    if (key.rtl) java.util.Collections.reverse(pieces);
    float[] advances = new float[text.length];
    List<Glyphs> glyphs = new ArrayList<>(pieces.size());
    float x = 0;
    for (Piece piece : pieces) {
      if (piece.place == NOTHING) continue;
      Strand strand = piece.place == EMOJI ? null : place(key, piece.place);
      GlyphVector vector;
      int count;
      int[] from;
      float[] widths;
      if (strand == null) {
        Emoji.Run run = Emoji.get().shape(text, piece.start, piece.end, key.size, key.rtl);
        vector = run;
        count = run.getNumGlyphs();
        from = new int[count];
        widths = new float[count];
        for (int i = 0; i < count; i++) {
          from[i] = run.from(i);
          widths[i] = (float) (run.getGlyphPosition(i + 1).getX() - run.getGlyphPosition(i).getX());
        }
      } else if (strand.tables() != null && !piece.joined) {
        var shaped = strand.tables().shape(text, piece.start, piece.end, FEATURES.computeIfAbsent(key.features == null ? "" : key.features, OpenType::features));
        count = shaped.count;
        from = shaped.from;
        widths = new float[count];
        float scale = key.size / strand.tables().units, whole = (float) Math.floor(key.size) / strand.tables().units;
        for (int i = 0; i < count; i++) widths[i] = (exact ? strand.tables().advance(shaped.glyph[i]) * scale : pixels(strand.tables().advance(shaped.glyph[i]) * whole)) + shaped.kern[i] * scale;
        vector = strand.font().createGlyphVector(Typefaces.CONTEXT, Arrays.copyOf(shaped.glyph, count));
        float at = 0;
        for (int i = 0; i <= count; i++) {
          vector.setGlyphPosition(i, new Point2D.Float(at, 0));
          if (i < count) at += widths[i];
        }
      } else {
        vector = strand.font().layoutGlyphVector(Typefaces.CONTEXT, Arrays.copyOfRange(text, piece.start, piece.end), 0, piece.end - piece.start,
            key.rtl ? Font.LAYOUT_RIGHT_TO_LEFT : Font.LAYOUT_LEFT_TO_RIGHT);
        count = vector.getNumGlyphs();
        from = new int[count];
        widths = new float[count];
        float extra = 0;
        for (int i = 0; i <= count; i++) {
          Point2D p = vector.getGlyphPosition(i);
          if (i < count) {
            from[i] = Math.max(0, Math.min(vector.getGlyphCharIndex(i), piece.end - piece.start - 1));
            widths[i] = (float) (vector.getGlyphPosition(i + 1).getX() - p.getX());
            // Korean syllables are as wide as a phone's, so that lines break alike on every host.
            char c = text[piece.start + from[i]];
            if (piece.place != 0 && c >= 0xac00 && c <= 0xd7a3 && widths[i] > 0) { extra += .92f * key.size - widths[i]; widths[i] = .92f * key.size; }
          }
          float down = piece.place == HOST_EMOJI ? emojiDrop * key.size : 0;
          if (extra != 0 || down != 0) vector.setGlyphPosition(i, new Point2D.Float((float) p.getX() + extra, (float) p.getY() + down));
          if (i < count && !exact && piece.place != HOST_EMOJI) {
            float whole = Math.round(widths[i]);
            extra += whole - widths[i];
            widths[i] = whole;
          }
        }
      }
      for (int i = 0; i < count; i++) {
        // A cluster is reached only at its first char, whichever glyph carried the width.
        advances[piece.start + from[i]] += widths[i];
      }
      glyphs.add(new Glyphs(vector, x));
      x += (float) vector.getGlyphPosition(count).getX();
    }
    for (int at = 0; at < text.length;) {
      int next = cluster(text, at, text.length);
      for (int i = at + 1; i < next; i++) { advances[at] += advances[i]; advances[i] = 0; }
      at = next;
    }
    return new Word(advances, glyphs, x);
  }

  /** Characters without a picture or a width of their own: joiners, direction marks, soft hyphens and selectors. */
  private static boolean hidden(int cp) {
    return cp == 0xad || cp == 0x34f || cp == 0x61c || cp >= 0x200b && cp <= 0x200f || cp >= 0x202a && cp <= 0x202e || cp >= 0x2060 && cp <= 0x206f
        || cp >= 0xfe00 && cp <= 0xfe0f || cp == 0xfeff || cp >= 0xe0000 && cp <= 0xe0fff;
  }

  /** Whether letters of this script change with their neighbours in ways that OpenType.shape does not cover. */
  private static boolean joined(int cp) {
    if (cp < 0x300) return false;
    int type = Character.getType(cp);
    if (type == Character.NON_SPACING_MARK || type == Character.COMBINING_SPACING_MARK || type == Character.ENCLOSING_MARK) return true;
    if (type == Character.PRIVATE_USE) return false;
    return switch (Character.UnicodeScript.of(cp)) {
      case LATIN, GREEK, CYRILLIC, HAN, HIRAGANA, KATAKANA, HANGUL, ARMENIAN, GEORGIAN, COMMON, BOPOMOFO, CHEROKEE -> false;
      default -> true;
    };
  }

  // ---- Clusters and fonts ----

  private static boolean extends_(int cp) {
    if (cp < 0x300) return false;
    int type = Character.getType(cp);
    return type == Character.NON_SPACING_MARK || type == Character.COMBINING_SPACING_MARK || type == Character.ENCLOSING_MARK || cp == 0x200d
        || cp == 0xe33 || cp == 0xeb3 || cp >= 0x1f3fb && cp <= 0x1f3ff || cp >= 0xe0020 && cp <= 0xe007f || cp >= 0x1160 && cp <= 0x11ff;
  }

  /** The end of the character, as a reader sees it, that starts here: with its marks, joined emoji or the pair of a flag. */
  static int cluster(char[] text, int at, int end) {
    int cp = Character.codePointAt(text, at, end), i = at + Character.charCount(cp);
    if (cp == '\r' && i < end && text[i] == '\n') return i + 1;
    if (cp < 32) return i;
    if (cp >= 0x1f1e6 && cp <= 0x1f1ff && i < end) {
      int pair = Character.codePointAt(text, i, end);
      if (pair >= 0x1f1e6 && pair <= 0x1f1ff) i += 2;
    }
    boolean picture = cp >= 0x2000;
    while (i < end) {
      int next = Character.codePointAt(text, i, end);
      if (!extends_(next)) {
        if (!picture || text[i - 1] != 0x200d || next < 0x2000) break;
      }
      i += Character.charCount(next);
    }
    return i;
  }

  static int cluster(CharSequence text, int at, int end) {
    char next = at + 1 < end ? text.charAt(at + 1) : 0;
    if (next < 0x300 && text.charAt(at) != '\r') return at + 1;
    char[] chars = new char[end - at];
    for (int i = at; i < end; i++) chars[i - at] = text.charAt(i);
    return at + cluster(chars, 0, chars.length);
  }

  /** Whether the text asks for a picture, though a font of letters or symbols may have the character too. */
  private static boolean emoji(char[] text, int start, int end, int cp) {
    if (end - start == Character.charCount(cp)) return false;
    boolean asked = false;
    for (int i = start; i < end; i++) {
      if (text[i] == 0xfe0e) return false;
      if (text[i] == 0xfe0f || text[i] == 0x20e3 || i > start && text[i] == 0xd83c && i + 1 < end && text[i + 1] >= 0xdffb && text[i + 1] <= 0xdfff) asked = true; // or a skin color
    }
    return asked && Emoji.get().shows(cp);
  }

  private static final int NOTHING = -2, EMOJI = -1, HOST_EMOJI = -3;
  /** The width of a phone's emoji for a text size of one. */
  private static final float EMOJI_WIDTH = 1.245f;
  private static final Map<Integer, Font> FOUND = new ConcurrentHashMap<>();
  private static final Font NONE = new Font(Font.SANS_SERIF, Font.PLAIN, 1);
  private static volatile Font emoji;
  private static volatile float emojiDrop; // how far down to move them, for a size of one, to sit where a phone's do

  /** The host's color emoji at the size that makes them as wide as a phone's, or null when it has none. */
  private static Font emojiFont() {
    Font font = emoji;
    if (font == null) {
      font = NONE;
      for (String name : new String[]{"Apple Color Emoji", "Segoe UI Emoji", "Noto Color Emoji", "Twemoji"}) {
        Font one = new Font(name, Font.PLAIN, 1);
        if (!one.getFamily(Locale.ENGLISH).equals(name)) continue;
        float width = (float) one.deriveFont(100f).createGlyphVector(Typefaces.CONTEXT, "\ud83d\ude00").getGlyphPosition(1).getX() / 100;
        if (name.startsWith("Apple")) emojiDrop = .14f;
        font = one.deriveFont(width > .3f ? EMOJI_WIDTH / width : 1);
        break;
      }
      emoji = font;
    }
    return font == NONE ? null : font;
  }

  /**
   * The font at a place in a typeface's order: its own, its fallbacks, the phone's letters, symbols and signs, the
   * host's, then any that has the character. The phone's emoji are between the symbols, but not a font for Java2D.
   */
  private static Strand place(Key key, int place) {
    Face face = key.face;
    if (place == 0) return Typefaces.strand(face, key.size);
    if (place == HOST_EMOJI) return new Strand(emojiFont().deriveFont(emojiFont().getSize2D() * key.size), null);
    int own = face.family() == null ? 0 : face.family().rest.size();
    if (place <= own) return Typefaces.strand(Typefaces.pick(face.family().rest.get(place - 1), List.of(), face.weight(), face.italic()), key.size);
    if (place <= own + SYSTEM.length) return Typefaces.strand(new Face(SYSTEM[place - own - 1], face.weight(), face.italic(), null, face.weight()), key.size);
    return new Strand(FOUND.get(place - own - SYSTEM.length - 1).deriveFont(key.size), null);
  }

  private static final String[] SYSTEM = {"sans-serif", SystemFonts.SYMBOLS, SystemFonts.SIGNS, SystemFonts.MORE_SYMBOLS, SystemFonts.HOST};

  private static int other(Key key, int cp, boolean plain) {
    int own = key.face.family() == null ? 0 : key.face.family().rest.size();
    // Suns, clouds, telephones, hands and card suits are plain signs unless the text asks for a picture.
    for (int i = 1; i <= own + 3; i++) if (place(key, i).shows(cp)) return i;
    if (!plain && Emoji.get().shows(cp)) return EMOJI;
    if (place(key, own + 4).shows(cp)) return own + 4;
    if (Emoji.get().shows(cp)) return EMOJI;
    // Keep private icons supplied by the app or bundled fonts, but never substitute a host icon.
    // Even the host's logical sans-serif can include private glyphs from Windows symbol fonts.
    int type = Character.getType(cp);
    if (type == Character.PRIVATE_USE || type == Character.UNASSIGNED) return 0;
    // Asking the host loads all of its fonts, for a quarter of a second the first time. Only other scripts need that.
    if (cp >= 0x1f000 && cp <= 0x1faff && emojiFont() != null && emojiFont().canDisplay(cp)) return HOST_EMOJI; // newer than the phone's
    if (place(key, own + 5).shows(cp)) return own + 5;
    Font found = FOUND.computeIfAbsent(cp, c -> {
      for (Font font : GraphicsEnvironment.getLocalGraphicsEnvironment().getAllFonts()) if (font.canDisplay(c) && !font.getName().contains("LastResort")) return font;
      return NONE;
    });
    return found == NONE ? 0 : own + SYSTEM.length + 1 + cp; // the font's own box for a character that nothing here has
  }

  /**
   * Ascent (negative) and descent, for a size of one, of the fonts that a phone has for a script that its own Latin
   * font lacks. The host's fonts have other measures, so lines would differ in height from host to host.
   */
  private static float[] height(int cp) {
    return switch (Character.UnicodeScript.of(cp)) {
      case HAN, HIRAGANA, KATAKANA, HANGUL, BOPOMOFO -> IDEOGRAPH;
      case ARABIC -> new float[]{-1.069f, .63f};
      case HEBREW -> new float[]{-1.069f, .293f};
      case THAI, LAO -> new float[]{-1.12f, .26f};
      case DEVANAGARI, BENGALI, GUJARATI, GURMUKHI -> new float[]{-.928f, .41f};
      case TAMIL, TELUGU, KANNADA, MALAYALAM -> new float[]{-.928f, .37f};
default -> {
        if (cp < 0x2000) yield null;
        if (symbols(SystemFonts.SIGNS, cp)) yield IDEOGRAPH;
        if (symbols(SystemFonts.SYMBOLS, cp)) yield new float[]{-1.069f, .293f};
        if (cp >= 0x1f000 || Emoji.get().shows(cp)) yield PICTURE;
        yield symbols(SystemFonts.MORE_SYMBOLS, cp) ? new float[]{-1.069f, .293f} : null;
      }
    };
  }

  private static final float[] PICTURE = {-.928f, .25f}, IDEOGRAPH = {-1.16f, .32f};

  private static boolean symbols(String family, int cp) { return SystemFonts.tables(family, 400, false).glyph(cp) != 0; }

  /** The largest ascent and descent of the fonts that stand in for characters which the paint's font lacks, or null. */
  static float[] fallbackMetrics(String text, int start, int end, Ink ink) {
    float[] all = null;
    Strand own = null;
    for (int i = start; i < end; i += Character.charCount(text.codePointAt(i))) {
      int cp = text.codePointAt(i);
      if (cp < 0x590 || hidden(cp)) continue;
      if (own == null) own = Typefaces.strand(ink);
      int next = i + Character.charCount(cp);
      boolean picture = next < end && text.charAt(next) == 0xfe0f && Emoji.get().shows(cp);
      float[] h = picture ? PICTURE : own.shows(cp) ? null : height(cp);
      if (h == null) continue;
      if (all == null) all = new float[2];
      all[0] = Math.min(all[0], h[0] * ink.textSize);
      all[1] = Math.max(all[1], h[1] * ink.textSize);
    }
    return all;
  }

  /** Whether some font has a picture for the text, as one glyph. */
  static boolean shows(String text, Ink ink) {
    char[] chars = text.toCharArray();
    if (chars.length == 0 || cluster(chars, 0, chars.length) != chars.length) return false;
    int cp = text.codePointAt(0);
    if (emoji(chars, 0, chars.length, cp)) return true;
    Key key = new Key(Typefaces.face(ink.typeface), 12, true, null, false, text);
    return place(key, 0).shows(cp) || other(key, cp, chars[chars.length - 1] == 0xfe0e) != 0;
  }
}
