package dev.apksim.art;

import static dev.apksim.art.Gfx.f;

import dev.apksim.art.GuestCanvas.Ink;
import dev.apksim.art.Vm.Obj;
import java.awt.geom.AffineTransform;
import java.awt.geom.Rectangle2D;
import java.util.Locale;

/** The text half of Paint and Canvas: metrics, measuring and drawing of single runs. */
final class PaintText {
  private static final String METRICS = "Landroid/graphics/Paint$FontMetrics;", METRICS_INT = "Landroid/graphics/Paint$FontMetricsInt;";

  private static int bits(float value) { return Float.floatToIntBits(value); }

  /** The text of a String, CharSequence or char[] argument with its range, given as (start, end) or (index, count). */
  private record Range(String text, int start, int end) {
    static Range of(String method, Object[] a) {
      if (a[0] instanceof char[] chars) return new Range(new String(chars, (int) a[1], (int) a[2]), 0, (int) a[2]);
      String text = a[0].toString();
      return a.length > 2 && method.contains(";II") ? new Range(text, (int) a[1], (int) a[2]) : new Range(text, 0, text.length());
    }
  }

  static Object invoke(Vm vm, String owner, Obj self, Ink ink, String method, Object[] a) {
    switch (method) {
      case "setTextSize(F)V" -> { if (f(a[0]) >= 0) ink.textSize = f(a[0]); }
      case "getTextSize()F" -> { return bits(ink.textSize); }
      case "setTypeface(Landroid/graphics/Typeface;)Landroid/graphics/Typeface;" -> { ink.typeface = (Obj) a[0]; return a[0]; }
      case "getTypeface()Landroid/graphics/Typeface;" -> { return ink.typeface; }
      case "setLetterSpacing(F)V" -> ink.letterSpacing = f(a[0]);
      case "getLetterSpacing()F" -> { return bits(ink.letterSpacing); }
      case "setTextScaleX(F)V" -> ink.scaleX = f(a[0]);
      case "getTextScaleX()F" -> { return bits(ink.scaleX); }
      case "setTextSkewX(F)V" -> ink.skewX = f(a[0]);
      case "getTextSkewX()F" -> { return bits(ink.skewX); }
      case "setUnderlineText(Z)V" -> ink.underline = (int) a[0] != 0;
      case "isUnderlineText()Z" -> { return ink.underline ? 1 : 0; }
      case "setStrikeThruText(Z)V" -> ink.strike = (int) a[0] != 0;
      case "isStrikeThruText()Z" -> { return ink.strike ? 1 : 0; }
      case "setFakeBoldText(Z)V" -> ink.fakeBold = (int) a[0] != 0;
      case "isFakeBoldText()Z" -> { return ink.fakeBold ? 1 : 0; }
      case "setFontFeatureSettings(Ljava/lang/String;)V" -> ink.features = (String) a[0];
      case "getFontFeatureSettings()Ljava/lang/String;" -> { return ink.features; }
      case "setFontVariationSettings(Ljava/lang/String;)Z" -> {
        String settings = a[0] == null || ((String) a[0]).isEmpty() ? null : (String) a[0];
        if (java.util.Objects.equals(settings, ink.variations)) return 1;
        Typefaces.Face old = Typefaces.face(ink.typeface);
        Object[] axes = settings == null ? null : (Object[]) vm.callStatic(Typefaces.AXIS, "fromFontVariationSettings", "(Ljava/lang/String;)[" + Typefaces.AXIS, settings);
        Typefaces.Face face = Typefaces.vary(old, axes);
        if (settings != null && face == old) return 0; // the font has none of these axes
        if (face != old) ink.typeface = Typefaces.typeface(vm, face);
        ink.variations = settings;
        return 1;
      }
      case "getFontVariationSettings()Ljava/lang/String;" -> { return ink.variations; }
      case "setTextLocale(Ljava/util/Locale;)V" -> ink.locale = a[0];
      case "getTextLocale()Ljava/util/Locale;" -> {
        return ink.locale instanceof Obj list ? vm.call(list, "get", "(I)Ljava/util/Locale;", 0) : ink.locale instanceof Locale l ? l : Locale.getDefault();
      }
      case "getTextLocales()Landroid/os/LocaleList;" -> {
        return ink.locale instanceof Obj list ? list : Locales.of(vm, java.util.List.of(ink.locale instanceof Locale l ? l : Locale.getDefault()));
      }
      case "setTextLocales(Landroid/os/LocaleList;)V" -> ink.locale = a[0];
      case "setElegantTextHeight(Z)V" -> ink.elegant = (int) a[0] != 0; // picks between two fallback fonts for some scripts; the host has one
      case "isElegantTextHeight()Z" -> { return ink.elegant ? 1 : 0; }
      case "setWordSpacing(F)V" -> ink.wordSpacing = f(a[0]);
      case "getWordSpacing()F" -> { return bits(ink.wordSpacing); }
      case "setStartHyphenEdit(I)V" -> ink.startHyphen = (int) a[0];
      case "getStartHyphenEdit()I" -> { return ink.startHyphen; }
      case "setEndHyphenEdit(I)V" -> ink.endHyphen = (int) a[0];
      case "getEndHyphenEdit()I" -> { return ink.endHyphen; }
      case "getUnderlinePosition()F" -> { return bits(decorations(ink)[0]); }
      case "getUnderlineThickness()F" -> { return bits(decorations(ink)[1]); }
      case "getStrikeThruPosition()F" -> { return bits(decorations(ink)[2]); }
      case "getStrikeThruThickness()F" -> { return bits(decorations(ink)[3]); }
      case "equalsForTextMeasurement(Landroid/graphics/Paint;)Z" -> {
        Ink o = GuestCanvas.ink(a[0]);
        return ink.textSize == o.textSize && ink.scaleX == o.scaleX && ink.skewX == o.skewX && ink.letterSpacing == o.letterSpacing
            && ink.wordSpacing == o.wordSpacing && ink.flags() == o.flags() && ink.elegant == o.elegant && ink.startHyphen == o.startHyphen
            && ink.endHyphen == o.endHyphen && java.util.Objects.equals(ink.features, o.features) && java.util.Objects.equals(ink.variations, o.variations)
            && java.util.Objects.equals(ink.locale, o.locale) && Typefaces.face(ink.typeface).equals(Typefaces.face(o.typeface)) ? 1 : 0;
      }
      case "measureText(Ljava/lang/String;)F", "measureText(Ljava/lang/String;II)F", "measureText(Ljava/lang/CharSequence;II)F",
           "measureText([CII)F" -> {
        Range r = Range.of(method, a);
        return bits(edited(Shaping.measure(r.text, r.start, r.end, ink), ink));
      }
      case "getTextWidths([CII[F)I", "getTextWidths(Ljava/lang/String;[F)I", "getTextWidths(Ljava/lang/String;II[F)I", "getTextWidths(Ljava/lang/CharSequence;II[F)I" -> {
        Range r = Range.of(method, a);
        float[] widths = Shaping.advances(r.text, r.start, r.end, ink);
        System.arraycopy(widths, 0, (float[]) a[a.length - 1], 0, widths.length);
        return widths.length;
      }
      case "breakText(Ljava/lang/String;ZF[F)I", "breakText(Ljava/lang/CharSequence;IIZF[F)I", "breakText([CIIF[F)I" -> {
        boolean array = a[0] instanceof char[]; // there a negative count asks for the end of the text
        Range r = array ? new Range(new String((char[]) a[0], (int) a[1], Math.abs((int) a[2])), 0, Math.abs((int) a[2])) : Range.of(method, a);
        float[] widths = Shaping.advances(r.text, r.start, r.end, ink);
        boolean forward = array ? (int) a[2] >= 0 : (int) a[a.length - 3] != 0;
        float max = f(a[a.length - 2]), sum = 0;
        int count = 0;
        while (count < widths.length) {
          int at = forward ? r.start + count : r.end - count - 1, size = 1;
          if (forward) size = Shaping.cluster(r.text, at, r.end) - at;
          else while (widths[at - r.start] == 0 && at > r.start) { at--; size++; }
          float next = widths[at - r.start];
          if (sum + next > max) break;
          sum += next;
          count += size;
        }
        if (a[a.length - 1] instanceof float[] out) out[0] = sum;
        return count;
      }
      case "getTextBounds(Ljava/lang/String;IILandroid/graphics/Rect;)V", "getTextBounds(Ljava/lang/CharSequence;IILandroid/graphics/Rect;)V",
           "getTextBounds([CIILandroid/graphics/Rect;)V" -> {
        Range r = Range.of(method, a);
        Rectangle2D all = new Rectangle2D.Float();
        for (var glyphs : Shaping.glyphs(r.text, r.start, r.end, ink, 0)) {
          Rectangle2D b = glyphs.vector().getVisualBounds();
          if (b.isEmpty() && r.text.substring(r.start, r.end).codePoints().anyMatch(c -> c >= 0x2000)) b = colored(glyphs.vector(), ink);
          if (b.isEmpty()) continue;
          if (ink.fakeBold) b.setRect(b.getX(), b.getY() - GuestCanvas.bolder(ink), b.getWidth() + GuestCanvas.bolder(ink), b.getHeight() + GuestCanvas.bolder(ink));
          AffineTransform place = place(ink, 0, 0, glyphs.x());
          b = place.createTransformedShape(ink.skewX == 0 || glyphs.vector().getVisualBounds().isEmpty() ? b : glyphs.vector().getOutline()).getBounds2D();
          all = all.isEmpty() ? b : all.createUnion(b);
        }
        Obj rect = (Obj) a[3];
        if (rect.fields == null) rect.fields = new java.util.HashMap<>();
        rect.fields.put("left", (int) Math.floor(all.getX()));
        rect.fields.put("top", (int) Math.floor(all.getY()));
        rect.fields.put("right", (int) Math.ceil(all.getMaxX()));
        rect.fields.put("bottom", (int) Math.ceil(all.getMaxY()));
      }
      case "getTextRunCursor(Ljava/lang/CharSequence;IIZII)I", "getTextRunCursor([CIIZII)I" -> {
        return cursor(chars(a[0]), (int) a[1], (int) a[1] + (a[0] instanceof char[] ? (int) a[2] : (int) a[2] - (int) a[1]), (int) a[4], (int) a[5]);
      }
      case "getRunAdvance(Ljava/lang/CharSequence;IIIIZI)F", "getRunAdvance([CIIIIZI)F" -> { return bits(advance(ink, a, (int) a[6], null, 0)); }
      case "getRunCharacterAdvance(Ljava/lang/CharSequence;IIIIZI[FI)F", "getRunCharacterAdvance([CIIIIZI[FI)F" -> {
        return bits(advance(ink, a, (int) a[6], (float[]) a[7], (int) a[8]));
      }
      case "getTextRunAdvances([CIIIIZ[FI)F" -> { // (index, count) here
        return bits(advance(ink, new Object[]{a[0], a[1], (int) a[1] + (int) a[2], null, null, a[5]}, (int) a[1] + (int) a[2], (float[]) a[6], (int) a[7]));
      }
      case "getOffsetForAdvance(Ljava/lang/CharSequence;IIIIZF)I", "getOffsetForAdvance([CIIIIZF)I" -> {
        String text = chars(a[0]);
        int start = (int) a[1], end = (int) a[2], best = start;
        float[] widths = Shaping.spread(text, start, Shaping.advances(text, start, end, ink, (int) a[5] != 0, 0));
        float want = f(a[6]), x = 0, near = Math.abs(want);
        for (int i = start; i < end;) {
          int next = Shaping.cluster(text, i, end);
          x += widths[i - start];
          if (Math.abs(want - x) < near) { near = Math.abs(want - x); best = next; }
          i = next;
        }
        return best;
      }
      case "getTextPath(Ljava/lang/String;IIFFLandroid/graphics/Path;)V", "getTextPath([CIIFFLandroid/graphics/Path;)V" -> {
        Range r = Range.of(method, a);
        var path = new java.awt.geom.Path2D.Float(java.awt.geom.Path2D.WIND_NON_ZERO);
        float x = f(a[3]);
        if (ink.align != 0) x -= Shaping.width(r.text, r.start, r.end, ink) / (ink.align == 1 ? 2 : 1);
        for (var glyphs : Shaping.glyphs(r.text, r.start, r.end, ink)) path.append(place(ink, x, f(a[4]), glyphs.x()).createTransformedShape(glyphs.vector().getOutline()), false);
        ((Obj) a[5]).data = new Paths.Trace(path);
      }
      case "hasGlyph(Ljava/lang/String;)Z" -> {
        return Shaping.shows((String) a[0], ink) ? 1 : 0;
      }
      case "ascent()F" -> { return bits(Typefaces.metrics(ink)[0]); }
      case "descent()F" -> { return bits(Typefaces.metrics(ink)[1]); }
      case "getFontSpacing()F" -> {
        float[] m = Typefaces.metrics(ink);
        return bits(m[1] - m[0] + m[4]);
      }
      case "getFontMetricsInt()" + METRICS_INT -> {
        Obj out = new Obj(METRICS_INT);
        TextLayouts.fill(out, TextLayouts.metricsInt(ink));
        return out;
      }
      case "getFontMetricsInt(" + METRICS_INT + ")I" -> {
        int[] m = TextLayouts.metricsInt(ink);
        if (a[0] != null) TextLayouts.fill((Obj) a[0], m);
        return m[1] - m[0] + m[4];
      }
      case "getFontMetricsInt(Ljava/lang/CharSequence;IIIIZ" + METRICS_INT + ")V", "getFontMetricsInt([CIIIIZ" + METRICS_INT + ")V" ->
          TextLayouts.fill((Obj) a[6], TextLayouts.metricsInt(ink, chars(a[0]), (int) a[1], (int) a[1] + (a[0] instanceof char[] ? (int) a[2] : (int) a[2])));
      case "getFontMetricsForLocale(" + METRICS + ")V" -> metrics((Obj) a[0], ink); // the same for every locale whose letters are in the font itself
      case "getFontMetricsIntForLocale(" + METRICS_INT + ")V" -> TextLayouts.fill((Obj) a[0], TextLayouts.metricsInt(ink));
      case "getFontMetrics()" + METRICS -> {
        Obj out = new Obj(METRICS);
        metrics(out, ink);
        return out;
      }
      case "getFontMetrics(" + METRICS + ")F" -> {
        if (a[0] != null) metrics((Obj) a[0], ink);
        float[] m = Typefaces.metrics(ink);
        return bits(m[1] - m[0] + m[4]);
      }
      default -> throw new UnsupportedOperationException(owner + "." + method);
    }
    return null;
  }

  private static void metrics(Obj out, Ink ink) {
    float[] m = Typefaces.metrics(ink);
    if (out.fields == null) out.fields = new java.util.HashMap<>();
    String[] keys = {"ascent", "descent", "top", "bottom", "leading"};
    for (int i = 0; i < keys.length; i++) out.fields.put(keys[i], bits(m[i]));
  }

  private static String chars(Object text) { return text instanceof char[] c ? new String(c) : text.toString(); }

  /** The rectangles where a color glyph has its pixels. */
  private static Rectangle2D colored(java.awt.font.GlyphVector vector, Ink ink) {
    double width = vector.getGlyphPosition(vector.getNumGlyphs()).getX();
    return new Rectangle2D.Double(0, -.927 * ink.textSize, width, 1.174 * ink.textSize);
  }

  /** Underline position and thickness, then strike-through position and thickness, in pixels. */
  private static float[] decorations(Ink ink) {
    OpenType tables = Typefaces.strand(ink).tables();
    float[] line = tables == null ? new float[]{1 / 9f, 1 / 18f} : tables.underline();
    float[] d = {line[0], line[1], -6 / 21f - 1 / 36f, 1 / 18f}; // a phone strikes through at the same place in every font
    for (int i = 0; i < 4; i++) d[i] *= ink.textSize;
    return d;
  }

  /** The way to an offset within a run given as text, start, end, context and direction. */
  private static float advance(Ink ink, Object[] a, int offset, float[] each, int index) {
    int start = (int) a[1];
    float[] widths = Shaping.advances(chars(a[0]), start, (int) a[2], ink, (int) a[5] != 0, 0);
    if (each != null) System.arraycopy(widths, 0, each, index, widths.length);
    if (offset < (int) a[2]) Shaping.spread(chars(a[0]), start, widths);
    float sum = 0;
    for (int i = 0; i < offset - start; i++) sum += widths[i];
    return sum;
  }

  static String hyphen(Ink ink) { return Typefaces.strand(ink).shows(0x2010) ? "\u2010" : "-"; }

  /** What the paint's hyphens add to a run. */
  private static String hyphenated(String text, int start, int end, Ink ink) {
    String part = text.substring(start, end), hyphen = hyphen(ink);
    if (ink.startHyphen != 0) part = hyphen + part;
    return switch (ink.endHyphen) {
      case 0 -> part;
      case 1 -> part.substring(0, Math.max(0, part.length() - 1)) + hyphen;
      case 3 -> part + "\u058a";
      case 4 -> part + "\u05be";
      case 5 -> part + "\u1400";
      default -> part + hyphen;
    };
  }
  private static float edited(float width, Ink ink) {
    if ((ink.startHyphen | ink.endHyphen) == 0) return width;
    Ink plain = new Ink(ink);
    plain.startHyphen = plain.endHyphen = 0;
    String hyphens = hyphenated("", 0, 0, ink);
    return width + Shaping.width(hyphens, 0, hyphens.length(), plain);
  }

  // Paint.CURSOR_AFTER, AT_OR_AFTER, BEFORE, AT_OR_BEFORE and AT over grapheme clusters.
  private static int cursor(String text, int start, int end, int offset, int option) {
    int before = -1, at = start, after;
    while (at < offset && at < end) { before = at; at = Shaping.cluster(text, at, end); }
    boolean boundary = at == offset;
    after = boundary ? at < end ? Shaping.cluster(text, at, end) : -1 : at;
    return switch (option) {
      case 0 -> after;
      case 1 -> boundary ? offset : after;
      case 2 -> before;
      case 3 -> boundary ? offset : before;
      case 4 -> boundary ? offset : -1;
      default -> throw new Vm.Thrown(new IllegalArgumentException("Invalid cursor option " + option));
    };
  }

  static Object draw(GuestCanvas canvas, String method, Object[] a) {
    switch (method) {
      case "drawText(Ljava/lang/String;FFLandroid/graphics/Paint;)V", "drawText(Ljava/lang/String;IIFFLandroid/graphics/Paint;)V",
           "drawText(Ljava/lang/CharSequence;IIFFLandroid/graphics/Paint;)V", "drawText([CIIFFLandroid/graphics/Paint;)V" -> {
        Range r = Range.of(method, a);
        run(canvas, r.text, r.start, r.end, f(a[a.length - 3]), f(a[a.length - 2]), (Obj) a[a.length - 1], null);
      }
      case "drawTextRun(Ljava/lang/CharSequence;IIIIFFZLandroid/graphics/Paint;)V" ->
          run(canvas, a[0].toString(), (int) a[1], (int) a[2], f(a[5]), f(a[6]), (Obj) a[8], (int) a[7] != 0);
      case "drawTextRun([CIIIIFFZLandroid/graphics/Paint;)V" ->
          run(canvas, new String((char[]) a[0]), (int) a[1], (int) a[1] + (int) a[2], f(a[5]), f(a[6]), (Obj) a[8], (int) a[7] != 0);
      case "drawTextOnPath(Ljava/lang/String;Landroid/graphics/Path;FFLandroid/graphics/Paint;)V" -> {
        String text = (String) a[0];
        along(canvas, text, 0, text.length(), (java.awt.Shape) Gfx.data(a[1]), f(a[2]), f(a[3]), GuestCanvas.ink(a[4]));
      }
      case "drawTextOnPath([CIILandroid/graphics/Path;FFLandroid/graphics/Paint;)V" -> {
        String text = new String((char[]) a[0], (int) a[1], (int) a[2]);
        along(canvas, text, 0, text.length(), (java.awt.Shape) Gfx.data(a[3]), f(a[4]), f(a[5]), GuestCanvas.ink(a[6]));
      }
      case "drawPosText(Ljava/lang/String;[FLandroid/graphics/Paint;)V", "drawPosText([CII[FLandroid/graphics/Paint;)V" -> {
        String text = a[0] instanceof String s ? s : new String((char[]) a[0], (int) a[1], (int) a[2]);
        float[] at = (float[]) a[a.length - 2];
        for (int i = 0; i < text.length(); i++) run(canvas, text, i, i + 1, at[2 * i], at[2 * i + 1], (Obj) a[a.length - 1], null);
      }
      default -> throw new UnsupportedOperationException(GuestCanvas.TYPE + "." + method);
    }
    return null;
  }

  /** Each glyph stands upright on the path at the middle of its own advance. Glyphs past either end are left out. */
  private static void along(GuestCanvas canvas, String text, int start, int end, java.awt.Shape path, float x, float up, Ink ink) {
    var contours = Paths.Contour.of(path, false);
    if (contours.isEmpty() || start == end) return;
    var line = contours.get(0);
    if (ink.align != 0) {
      double room = line.length;
      for (float w : Shaping.advances(text, start, end, ink)) room -= w;
      x += (float) (ink.align == 1 ? room / 2 : room);
    }
    Ink plain = new Ink(ink);
    plain.pathEffect = null;
    for (var glyphs : Shaping.glyphs(text, start, end, ink)) {
      var vector = glyphs.vector();
      for (int i = 0; i < vector.getNumGlyphs(); i++) {
        double from = vector.getGlyphPosition(i).getX() * ink.scaleX, half = vector.getGlyphMetrics(i).getAdvanceX() * ink.scaleX / 2;
        double middle = x + glyphs.x() * ink.scaleX + from + half;
        if (middle < 0 || middle > line.length) continue;
        double[] at = line.at(middle);
        AffineTransform place = new AffineTransform(at[2], at[3], -at[3], at[2], at[0], at[1]);
        place.translate(-half, up);
        place.concatenate(new AffineTransform(ink.scaleX, 0, ink.skewX, 1, 0, 0));
        place.translate(-vector.getGlyphPosition(i).getX(), 0);
        canvas.draw(place.createTransformedShape(vector.getGlyphOutline(i)), plain);
      }
    }
  }

  private static AffineTransform place(Ink ink, float x, float y, float from) {
    AffineTransform place = AffineTransform.getTranslateInstance(x, y);
    if (ink.scaleX != 1 || ink.skewX != 0) place.concatenate(new AffineTransform(ink.scaleX, 0, ink.skewX, 1, 0, 0)); // the slant is not scaled
    place.translate(from, 0);
    return place;
  }

  /** Draws text that finds its own direction when rtl is null, or one run of a line. */
  private static void run(GuestCanvas canvas, String text, int start, int end, float x, float y, Obj paint, Boolean rtl) {
    Ink ink = GuestCanvas.ink(paint);
    if ((ink.startHyphen | ink.endHyphen) != 0) {
      text = hyphenated(text, start, end, ink);
      start = 0;
      end = text.length();
    }
    if (start == end) return;
    float width = 0;
    if (ink.underline || ink.strike || ink.align != 0)
      for (float w : rtl == null ? Shaping.advances(text, start, end, ink) : Shaping.advances(text, start, end, ink, rtl, ink.edges)) width += w;
    if (ink.align != 0) x -= ink.align == 1 ? width / 2 : width;
    for (var glyphs : rtl == null ? Shaping.glyphs(text, start, end, ink) : Shaping.glyphs(text, start, end, ink, rtl, ink.edges))
      canvas.glyphs(glyphs.vector(), place(ink, x, y, glyphs.x()), ink);
    if (ink.underline || ink.strike) {
      float[] d = decorations(ink);
      Ink line = new Ink(ink);
      line.style = 0;
      if (ink.underline) canvas.draw(new Rectangle2D.Float(x, y + d[0], width, Math.max(1, d[1])), line);
      if (ink.strike) canvas.draw(new Rectangle2D.Float(x, y + d[2], width, Math.max(1, d[3])), line);
    }
  }
}
