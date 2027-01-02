package android.text;

import java.util.Locale;

/** Wraps a text of one direction so that it shows correctly inside a text of the other. */
public final class BidiFormatter {
  private static final char LRE = '\u202A', RLE = '\u202B', PDF = '\u202C';
  private static final String LRM = "\u200E", RLM = "\u200F";
  private final boolean rtl, stereo;
  private final TextDirectionHeuristic usual;

  private BidiFormatter(boolean rtl, boolean stereo, TextDirectionHeuristic usual) { this.rtl = rtl; this.stereo = stereo; this.usual = usual; }

  private static boolean isRtl(Locale locale) { return TextUtils.getLayoutDirectionFromLocale(locale) == android.view.View.LAYOUT_DIRECTION_RTL; }

  public static final class Builder {
    private final boolean rtl;
    private boolean stereo = true;
    private TextDirectionHeuristic usual = TextDirectionHeuristics.FIRSTSTRONG_LTR;
    public Builder() { this(BidiFormatter.isRtl(Locale.getDefault())); }
    public Builder(boolean rtl) { this.rtl = rtl; }
    public Builder(Locale locale) { this(BidiFormatter.isRtl(locale)); }
    public Builder stereoReset(boolean value) { stereo = value; return this; }
    public Builder setTextDirectionHeuristic(TextDirectionHeuristic value) { usual = value; return this; }
    public BidiFormatter build() { return new BidiFormatter(rtl, stereo, usual); }
  }

  public static BidiFormatter getInstance() { return new Builder().build(); }
  public static BidiFormatter getInstance(boolean rtl) { return new Builder(rtl).build(); }
  public static BidiFormatter getInstance(Locale locale) { return new Builder(locale).build(); }

  public boolean isRtlContext() { return rtl; }
  public boolean getStereoReset() { return stereo; }
  public boolean isRtl(String text) { return isRtl((CharSequence) text); }
  public boolean isRtl(CharSequence text) { return usual.isRtl(text, 0, text.length()); }

  /** The direction of the first or last strong character: 1 for right to left, -1 for left to right, 0 for none. */
  private static int edge(CharSequence s, boolean last) {
    int n = s.length();
    for (int i = last ? n : 0; last ? i > 0 : i < n; ) {
      int c = last ? Character.codePointBefore(s, i) : Character.codePointAt(s, i);
      i += last ? -Character.charCount(c) : Character.charCount(c);
      byte d = Character.getDirectionality(c);
      if (d == Character.DIRECTIONALITY_LEFT_TO_RIGHT) return -1;
      if (d == Character.DIRECTIONALITY_RIGHT_TO_LEFT || d == Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC) return 1;
    }
    return 0;
  }
  private String mark(boolean textRtl, int edge) { return !rtl && (textRtl || edge == 1) ? LRM : rtl && (!textRtl || edge == -1) ? RLM : ""; }

  public String unicodeWrap(String text) { return unicodeWrap(text, usual, true); }
  public String unicodeWrap(String text, boolean isolate) { return unicodeWrap(text, usual, isolate); }
  public String unicodeWrap(String text, TextDirectionHeuristic how) { return unicodeWrap(text, how, true); }
  public String unicodeWrap(String text, TextDirectionHeuristic how, boolean isolate) {
    return text == null ? null : unicodeWrap((CharSequence) text, how, isolate).toString();
  }
  public CharSequence unicodeWrap(CharSequence text) { return unicodeWrap(text, usual, true); }
  public CharSequence unicodeWrap(CharSequence text, boolean isolate) { return unicodeWrap(text, usual, isolate); }
  public CharSequence unicodeWrap(CharSequence text, TextDirectionHeuristic how) { return unicodeWrap(text, how, true); }
  public CharSequence unicodeWrap(CharSequence text, TextDirectionHeuristic how, boolean isolate) {
    if (text == null) return null;
    boolean is = how.isRtl(text, 0, text.length());
    SpannableStringBuilder out = new SpannableStringBuilder();
    if (stereo && isolate) out.append(mark(is, edge(text, false)));
    if (is != rtl) out.append(is ? RLE : LRE).append(text).append(PDF);
    else out.append(text);
    if (isolate) out.append(mark(is, edge(text, true)));
    return out;
  }
}
