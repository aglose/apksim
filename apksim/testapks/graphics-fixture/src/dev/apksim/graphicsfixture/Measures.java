package dev.apksim.graphicsfixture;

import android.graphics.*;
import android.text.*;
import android.text.style.*;
import java.util.Arrays;
import java.util.Locale;

/** Numbers about text, one "name = value" a line: what an app sees when it measures and lays text out. */
public final class Measures {
  private static final String LOREM = "The quick brown fox jumps over the lazy dog, then internationalization committees reconsider extraordinary well-known typographical "
      + "recommendations; afterwards (perhaps) everything/anything at https://example.com/a/long/path?with=query looks different.";
  private static StringBuilder out;

  private static void put(String name, Object value) { out.append(name).append(" = ").append(value).append('\n'); }
  private static String n(float v) { return String.format(Locale.ROOT, "%.2f", v); }
  private static String n(float... v) { StringBuilder b = new StringBuilder(); for (float x : v) b.append(b.length() == 0 ? "" : " ").append(n(x)); return b.toString(); }

  private static TextPaint paint(float size) { TextPaint p = new TextPaint(Paint.ANTI_ALIAS_FLAG); p.setTextSize(size); return p; }
  private static TextPaint paint(float size, String family, int style) { TextPaint p = paint(size); p.setTypeface(Typeface.create(family, style)); return p; }

  private static void widths(String name, String text, TextPaint p) {
    float[] w = new float[text.length()];
    int count = p.getTextWidths(text, w);
    Rect b = new Rect();
    p.getTextBounds(text, 0, text.length(), b);
    put(name + " width", n(p.measureText(text)));
    put(name + " widths " + count, n(w));
    put(name + " bounds", b.flattenToString());
  }

  private static void lines(String name, Layout l) {
    StringBuilder b = new StringBuilder();
    for (int i = 0; i < l.getLineCount(); i++) {
      b.append(l.getLineEnd(i)).append('/').append(l.getLineBaseline(i)).append('/').append(l.getLineBottom(i)).append('/').append(n(l.getLineMax(i))).append('/').append(n(l.getLineLeft(i)));
      if (l.getEllipsisCount(i) > 0) b.append('/').append(l.getEllipsisStart(i)).append('+').append(l.getEllipsisCount(i));
      b.append(' ');
    }
    put(name + " lines " + l.getLineCount() + " height " + l.getHeight(), b.toString().trim());
  }

  private static StaticLayout.Builder of(CharSequence s, TextPaint p, int width) { return StaticLayout.Builder.obtain(s, 0, s.length(), p, width); }

  public static String all() {
    out = new StringBuilder();
    String[] families = {"sans-serif", "sans-serif-medium", "sans-serif-light", "sans-serif-condensed", "serif", "monospace"};
    for (String family : families) for (int style = 0; style < 4; style++) {
      TextPaint p = paint(37, family, style);
      Paint.FontMetrics m = p.getFontMetrics();
      Paint.FontMetricsInt i = p.getFontMetricsInt();
      put(family + " " + style + " metrics", n(m.top, m.ascent, m.descent, m.bottom, m.leading, p.ascent(), p.descent(), p.getFontSpacing()) + " | " + i.top + " " + i.ascent + " " + i.descent + " " + i.bottom + " " + i.leading);
      put(family + " " + style + " width", n(p.measureText("AVATAR To. office fluffy 0123"), p.measureText("Hamburgefonstiv")));
    }
    widths("kerning", "AVATo,", paint(100));
    widths("ligature", "office fl ffi", paint(100));
    widths("small", "Settings and more", paint(11.5f));
    for (float size : new float[]{11.2f, 11.5f, 11.8f, 13.3f, 24.4f, 24.5f, 26.25f, 36.75f, 40.8f}) {
      float[] each = new float[26];
      paint(size).getTextWidths("abcdefghijklmnopqrstuvwxyz", each);
      put("size " + size, n(each));
    }
    for (String family : new String[]{"serif", "monospace"}) {
      float[] each = new float[26];
      paint(24.6f, family, 0).getTextWidths("abcdefghijklmnopqrstuvwxyz", each);
      put("size " + family, n(each));
    }
    TextPaint exact = paint(24.5f);
    exact.setSubpixelText(true);
    widths("subpixel", "Settings and", exact);
    exact = paint(24.5f);
    exact.setLinearText(true);
    widths("linear", "Settings and", exact);
    widths("accents", "\u00c5\u00e9\u00f1\u00df e\u0301", paint(40));
    widths("cyrillic", "\u0416\u0434\u044f \u03a9\u03bb", paint(40));
    TextPaint p = paint(40);
    p.setLetterSpacing(.1f);
    widths("spaced", "Spaced", p);
    p.setTextAlign(Paint.Align.CENTER);
    widths("centered", "Spaced", p);
    p = paint(40);
    p.setTextScaleX(1.5f);
    p.setTextSkewX(-.25f);
    widths("scaled", "Wide", p);
    p = paint(40);
    p.setFakeBoldText(true);
    widths("fake bold", "Bold", p);
    p = paint(40);
    p.setWordSpacing(12);
    widths("words", "a b  c", p);
    p = paint(40);
    p.setFontFeatureSettings("'tnum' 1, 'kern' 0, 'liga' 0");
    widths("features", "AVA 111 office", p);
    p.setFontFeatureSettings("smcp");
    widths("small caps", "Small", p);
    p = paint(40);
    p.setStyle(Paint.Style.STROKE); p.setStrokeWidth(6);
    widths("stroked", "Rg", p);
    p = paint(40);
    float[] used = new float[1];
    put("break forward", p.breakText("Hamburgefonstiv", true, 100, used) + " " + n(used));
    put("break backward", p.breakText("Hamburgefonstiv", false, 100, used) + " " + n(used));
    put("run advance", n(p.getRunAdvance("office AVA", 0, 10, 0, 10, false, 3), p.getRunAdvance("office AVA", 0, 10, 0, 10, false, 9)));
    put("offset for advance", p.getOffsetForAdvance("office AVA", 0, 10, 0, 10, false, 50) + " " + p.getOffsetForAdvance("office AVA", 0, 10, 0, 10, false, 130));
    put("cursor", p.getTextRunCursor("ae\u0301b", 0, 4, false, 1, Paint.CURSOR_AFTER) + " " + p.getTextRunCursor("ae\u0301b", 0, 4, false, 3, Paint.CURSOR_BEFORE));
    put("glyphs", p.hasGlyph("A") + " " + p.hasGlyph("\ue000") + " " + p.hasGlyph("\ud83d\ude00") + " " + p.hasGlyph("\u65e5") + " " + p.hasGlyph("\udbff\udffd"));
    put("underline", n(p.getUnderlinePosition(), p.getUnderlineThickness(), p.getStrikeThruPosition(), p.getStrikeThruThickness()));
    Path path = new Path();
    p.getTextPath("Rg", 0, 2, 5, 50, path);
    RectF bounds = new RectF();
    path.computeBounds(bounds, true);
    put("path", n(bounds.left, bounds.top, bounds.right, bounds.bottom));

    p = paint(24);
    for (int width : new int[]{90, 170, 300, 520}) {
      lines("simple " + width, of(LOREM, p, width).build());
      lines("quality " + width, of(LOREM, p, width).setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY).build());
      lines("balanced " + width, of(LOREM, p, width).setBreakStrategy(Layout.BREAK_STRATEGY_BALANCED).build());
      lines("hyphens " + width, of(LOREM, p, width).setBreakStrategy(Layout.BREAK_STRATEGY_HIGH_QUALITY).setHyphenationFrequency(Layout.HYPHENATION_FREQUENCY_FULL).build());
    }
    lines("short balanced", of("Choose a photo to continue", p, 250).setBreakStrategy(Layout.BREAK_STRATEGY_BALANCED).build());
    lines("spacing", of(LOREM, p, 300).setLineSpacing(3, 1.3f).setIncludePad(false).build());
    lines("center", of(LOREM, p, 300).setAlignment(Layout.Alignment.ALIGN_CENTER).build());
    lines("indents", of(LOREM, p, 300).setIndents(new int[]{40, 10}, new int[]{0, 20}).build());
    Layout just = of(LOREM, p, 300).setJustificationMode(1).build();
    lines("justified", just);
    put("justified x", n(just.getPrimaryHorizontal(4), just.getPrimaryHorizontal(12), just.getLineRight(0)));
    for (TextUtils.TruncateAt cut : new TextUtils.TruncateAt[]{TextUtils.TruncateAt.START, TextUtils.TruncateAt.MIDDLE, TextUtils.TruncateAt.END})
      lines("cut " + cut, of(LOREM, p, 200).setMaxLines(cut == TextUtils.TruncateAt.END ? 2 : 1).setEllipsize(cut).build());
    for (TextUtils.TruncateAt cut : TextUtils.TruncateAt.values()) if (cut != TextUtils.TruncateAt.MARQUEE) put("ellipsize " + cut, TextUtils.ellipsize(LOREM, p, 210, cut));
    lines("paragraphs", of("one\n\ntwo\n", p, 300).build());
    lines("empty", of("", p, 300).build());
    lines("no break", of("aa\u00a0bb cc\u2011dd ee\u00adff gg\u200bhh", p, 70).build());
    lines("spaces", of("one     two     three    ", p, 70).build());
    SpannableStringBuilder s = new SpannableStringBuilder(LOREM);
    s.setSpan(new RelativeSizeSpan(1.7f), 10, 19, 0);
    s.setSpan(new StyleSpan(Typeface.BOLD), 30, 60, 0);
    s.setSpan(new TypefaceSpan("monospace"), 60, 80, 0);
    s.setSpan(new SuperscriptSpan(), 81, 88, 0);
    lines("spans", of(s, p, 300).build());
    s = new SpannableStringBuilder("tab\tstop\tlong text\n\tnext\nlast");
    s.setSpan(new LeadingMarginSpan.Standard(20, 40), 0, 19, Spanned.SPAN_PARAGRAPH);
    s.setSpan(new TabStopSpan.Standard(90), 0, 19, Spanned.SPAN_PARAGRAPH);
    lines("tabs", of(s, p, 120).build());
    s = new SpannableStringBuilder(LOREM);
    s.setSpan(new LineHeightSpan.Standard(40), 0, s.length(), 0);
    lines("line height", of(s, p, 300).build());
    Layout l = of("abc \u05d0\u05d1\u05d2 def", p, 300).build();
    put("bidi runs", l.getParagraphDirection(0) + " " + l.isRtlCharAt(1) + " " + l.isRtlCharAt(5));
    l = of("The quick brown fox", p, 120).build();
    float[] x = new float[20];
    for (int i = 0; i < 20; i++) x[i] = l.getPrimaryHorizontal(i);
    put("carets", n(x));
    int[] at = new int[13];
    for (int i = 0; i < 13; i++) at[i] = l.getOffsetForHorizontal(0, i * 10);
    put("offsets", Arrays.toString(at));
    for (int k = 0; k < 4; k++) for (Layout.Alignment align : Layout.Alignment.values()) {
      SpannableString t = new SpannableString(k % 2 == 0 ? "first words wrap here\nx" : "\u05d0\u05d1\u05d2 \u05d0\u05d1\u05d2 \u05d0\u05d1\u05d2 \u05d0\u05d1\u05d2\n\u05d0");
      if (k > 1) t.setSpan(new LeadingMarginSpan.Standard(31), 0, t.length(), 0);
      StaticLayout g = of(t, p, 131).setAlignment(align).build();
      StringBuilder b = new StringBuilder();
      for (int i = 0; i < g.getLineCount(); i++) b.append(n(g.getLineLeft(i), g.getLineRight(i), g.getLineWidth(i), g.getPrimaryHorizontal(g.getLineStart(i)), g.getParagraphLeft(i), g.getParagraphRight(i))).append(" | ");
      if (k % 2 == 0) put("geometry " + k + " " + align, b); else put("host geometry " + k + " " + align, b);
    }
    lines("soft hyphen", of("inter\u00adnational\u00adization of soft\u00adware", p, 100).build());
    lines("ligature lines", of("office affluent fjord waffle offices", p, 100).build());
    lines("links", of("mail some.body@example.co.uk, see http://a.b/c-d_e~f?g=h&i or w.x/y 1/2 3.5 a/b (c)d \"e\" $5 5% x\u2014y etc... no!yes?maybe", p, 60).build());
    put("desired", n(Layout.getDesiredWidth("two\nlines here", p)));
    BoringLayout.Metrics boring = BoringLayout.isBoring("Boring text", p);
    put("boring", boring.width + " " + boring.top + " " + boring.ascent + " " + boring.descent + " " + boring.bottom + " " + BoringLayout.isBoring("a\nb", p));
    String[] scripts = {"han \u65e5\u672c", "kana \u3042\u30a2", "hangul \ud55c\uae00", "arabic \u0645\u0631", "hebrew \u05e9\u05dc", "thai \u0e44\u0e17\u0e22", "hindi \u0928\u092e",
        "bengali \u0986\u09ae", "tamil \u0ba4\u0bae", "emoji \ud83d\ude00", "symbols \u2713\u2605", "arrows \u2192\u21d2", "latin A"};
    p = paint(100);
    for (String script : scripts) {
      int cut = script.indexOf(' ');
      Layout f = of(script.substring(cut + 1), p, 1000).setUseLineSpacingFromFallbacks(true).setIncludePad(false).build();
      put("fallback " + script.substring(0, cut), f.getLineAscent(0) + " " + f.getLineDescent(0));
      put("host width " + script.substring(0, cut), n(p.measureText(script.substring(cut + 1))));
    }
    float[] em = new float[14];
    p.getTextWidths("\u2764\u2600\u2714\u2665\u00a9\u260e\u2611\u2b50\u2705\u203c\u2122\u267b\u25b6\u2194", em);
    put("host pictures", n(em));
    p = paint(24);
    p.setLetterSpacing(.05f);
    lines("spaced lines", of(LOREM, p, 300).build());
    return out.toString();
  }
}
