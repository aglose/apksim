package dev.apksim.graphicsfixture;

import android.graphics.*;
import android.text.*;
import android.text.style.*;

/** Widths and glyphs come from each engine's fonts, so these cells are looked at, not compared pixel by pixel. */
final class TextPages {
  private static TextPaint text(Paint p, float size) { TextPaint t = new TextPaint(p); t.setTextSize(size); return t; }

  private static void layout(Canvas c, CharSequence s, TextPaint p, int width, Layout.Alignment align) { StaticLayout.Builder.obtain(s, 0, s.length(), p, width).setAlignment(align).build().draw(c); }

  private static void span(MainActivity.Sheet s, String name, Object... spans) {
    s.add(name, (c, p) -> { SpannableString t = new SpannableString("Some spanned words here"); for (Object span : spans) t.setSpan(span, 5, 12, 0); layout(c, t, text(p, 24), 120, Layout.Alignment.ALIGN_NORMAL); });
  }

  static void text(MainActivity.Sheet s) {
    s.add("latin", (c, p) -> c.drawText("Hamburg", 5, 50, text(p, 28)));
    s.add("bold", (c, p) -> { TextPaint t = text(p, 28); t.setTypeface(Typeface.DEFAULT_BOLD); c.drawText("Hamburg", 5, 50, t); });
    s.add("serif", (c, p) -> { TextPaint t = text(p, 28); t.setTypeface(Typeface.SERIF); c.drawText("Hamburg", 5, 50, t); });
    s.add("mono", (c, p) -> { TextPaint t = text(p, 28); t.setTypeface(Typeface.MONOSPACE); c.drawText("Hamil", 5, 50, t); });
    s.add("italic", (c, p) -> { TextPaint t = text(p, 28); t.setTypeface(Typeface.create("sans-serif", Typeface.ITALIC)); c.drawText("Hamburg", 5, 50, t); });
    s.add("light", (c, p) -> { TextPaint t = text(p, 28); t.setTypeface(Typeface.create("sans-serif-light", Typeface.NORMAL)); c.drawText("Hamburg", 5, 50, t); });
    s.add("accents", (c, p) -> c.drawText("\u00c5\u00e9\u00f1\u00df\u0142\u0151", 5, 50, text(p, 28)));
    s.add("greek cyrillic", (c, p) -> c.drawText("\u03a9\u03bb \u0416\u0434\u044f", 5, 50, text(p, 28)));
    s.add("cjk", (c, p) -> c.drawText("\u65e5\u672c\ud55c\uae00", 5, 50, text(p, 28)));
    s.add("arabic", (c, p) -> c.drawText("\u0645\u0631\u062d\u0628\u0627", 5, 50, text(p, 28)));
    s.add("hebrew", (c, p) -> c.drawText("\u05e9\u05dc\u05d5\u05dd", 5, 50, text(p, 28)));
    s.add("thai hindi", (c, p) -> c.drawText("\u0e44\u0e17\u0e22 \u0928\u092e", 5, 50, text(p, 28)));
    s.add("emoji", (c, p) -> c.drawText("\ud83d\ude00\ud83c\udf89\u2764\ufe0f", 5, 50, text(p, 28)));
    s.add("emoji sequences", (c, p) -> c.drawText("\ud83d\udc4d\ud83c\udffd\ud83c\uddeb\ud83c\uddf7\ud83d\udc68\u200d\ud83d\udc69\u200d\ud83d\udc67", 5, 50, text(p, 28)));
    s.add("symbols", (c, p) -> c.drawText("\u2713\u2192\u2605\u25cf\u2022\u2026\u20ac", 5, 50, text(p, 28)));
    for (Paint.Align align : Paint.Align.values()) s.add("align " + align, (c, p) -> { TextPaint t = text(p, 24); t.setTextAlign(align); c.drawLine(60, 0, 60, 120, p); c.drawText("Align", 60, 50, t); });
    s.add("spacing", (c, p) -> { TextPaint t = text(p, 20); t.setLetterSpacing(.2f); c.drawText("Spaced", 5, 40, t); t.setLetterSpacing(0); t.setTextScaleX(1.5f); c.drawText("Wide", 5, 80, t); });
    s.add("skew underline", (c, p) -> { TextPaint t = text(p, 24); t.setTextSkewX(-.25f); t.setUnderlineText(true); c.drawText("Skewed", 5, 40, t); t.setStrikeThruText(true); t.setUnderlineText(false); c.drawText("Struck", 5, 80, t); });
    s.add("stroke text", (c, p) -> { TextPaint t = text(p, 60); t.setStyle(Paint.Style.STROKE); t.setStrokeWidth(3); c.drawText("Rg", 5, 80, t); });
    s.add("gradient text", (c, p) -> { TextPaint t = text(p, 50); t.setShader(new LinearGradient(0, 0, 110, 0, 0xffff0000, 0xff0000ff, Shader.TileMode.CLAMP)); c.drawText("Text", 5, 80, t); });
    s.add("shadow text", (c, p) -> { TextPaint t = text(p, 40); t.setShadowLayer(6, 4, 4, 0xff0000ff); c.drawText("Text", 5, 70, t); });
    s.add("on path", (c, p) -> { Path path = new Path(); path.addArc(15, 15, 105, 105, 180, 270); c.drawTextOnPath("Around a circle", path, 0, -4, text(p, 20)); });
    s.add("run rtl", (c, p) -> c.drawTextRun("abc \u05d0\u05d1\u05d2", 0, 7, 0, 7, 10, 60, true, text(p, 24)));
    s.add("bounds", (c, p) -> { TextPaint t = text(p, 40); Rect b = new Rect(); t.getTextBounds("Agj", 0, 3, b); b.offset(10, 70); p.setColor(0xffffcc88); c.drawRect(b, p); c.drawText("Agj", 10, 70, t); });
    for (Layout.Alignment align : Layout.Alignment.values()) s.add("layout " + align, (c, p) -> layout(c, "Several words that wrap over lines", text(p, 20), 120, align));
    s.add("ellipsis", (c, p) -> { TextPaint t = text(p, 22); String v = "A long line to cut short"; StaticLayout.Builder.obtain(v, 0, v.length(), t, 110).setMaxLines(2).setEllipsize(TextUtils.TruncateAt.END).build().draw(c); });
    span(s, "span color", new ForegroundColorSpan(0xffff0000));
    span(s, "span background", new BackgroundColorSpan(0xffffff00));
    span(s, "span size", new RelativeSizeSpan(1.5f), new StyleSpan(Typeface.BOLD));
    span(s, "span absolute", new AbsoluteSizeSpan(14), new TypefaceSpan("monospace"));
    span(s, "span lines", new UnderlineSpan(), new StrikethroughSpan());
    span(s, "span script", new SuperscriptSpan(), new RelativeSizeSpan(.6f));
    span(s, "span url", new URLSpan("https://example.com"));
    span(s, "span scale", new ScaleXSpan(1.6f));
    span(s, "span replacement", new ReplacementSpan() {
      @Override public int getSize(Paint p, CharSequence t, int a, int b, Paint.FontMetricsInt f) { return 30; }
      @Override public void draw(Canvas c, CharSequence t, int a, int b, float x, int top, int y, int bottom, Paint p) { c.drawRect(x + 2, top + 2, x + 28, bottom - 2, p); }
    });
    s.add("paragraph spans", (c, p) -> {
      SpannableString t = new SpannableString("one two three\nfour\nfive");
      t.setSpan(new BulletSpan(10, 0xffff0000), 0, 14, 0); t.setSpan(new LeadingMarginSpan.Standard(30, 10), 14, 19, 0); t.setSpan(new QuoteSpan(0xff0000ff), 19, 23, 0);
      layout(c, t, text(p, 20), 120, Layout.Alignment.ALIGN_NORMAL);
    });
    s.add("precomputed", (c, p) -> { TextPaint t = text(p, 20); PrecomputedText v = PrecomputedText.create("Computed ahead of time", new PrecomputedText.Params.Builder(t).build()); layout(c, v, t, 120, Layout.Alignment.ALIGN_NORMAL); });
    s.add("boring", (c, p) -> { TextPaint t = text(p, 22); BoringLayout.Metrics m = BoringLayout.isBoring("Boring", t); new BoringLayout("Boring", t, 120, Layout.Alignment.ALIGN_CENTER, 1, 0, m, true).draw(c); });
  }
}
