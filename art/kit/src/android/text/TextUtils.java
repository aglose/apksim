package android.text;

import android.os.Parcel;
import android.os.Parcelable;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** String helpers that keep the spans of styled text. */
public class TextUtils {
  public static final int CAP_MODE_CHARACTERS = InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS;
  public static final int CAP_MODE_WORDS = InputType.TYPE_TEXT_FLAG_CAP_WORDS;
  public static final int CAP_MODE_SENTENCES = InputType.TYPE_TEXT_FLAG_CAP_SENTENCES;
  public static final int SAFE_STRING_FLAG_TRIM = 1, SAFE_STRING_FLAG_SINGLE_LINE = 2, SAFE_STRING_FLAG_FIRST_LINE = 4;
  private static final String DOTS = "\u2026";

  public enum TruncateAt { START, MIDDLE, END, MARQUEE }

  public interface EllipsizeCallback { void ellipsized(int start, int end); }

  public interface StringSplitter extends Iterable<String> { void setString(String string); }

  public static class SimpleStringSplitter implements StringSplitter, Iterator<String> {
    private final char delimiter;
    private String text = "";
    private int at;
    public SimpleStringSplitter(char delimiter) { this.delimiter = delimiter; }
    @Override public void setString(String string) { text = string; at = 0; }
    @Override public Iterator<String> iterator() { return this; }
    @Override public boolean hasNext() { return at < text.length(); }
    @Override public String next() {
      int end = text.indexOf(delimiter, at);
      if (end < 0) end = text.length();
      String part = text.substring(at, end);
      at = end + 1;
      return part;
    }
    @Override public void remove() { throw new UnsupportedOperationException(); }
  }

  private TextUtils() {}

  public static boolean isEmpty(CharSequence s) { return s == null || s.length() == 0; }
  public static String nullIfEmpty(String s) { return isEmpty(s) ? null : s; }
  public static String emptyIfNull(String s) { return s == null ? "" : s; }

  public static boolean equals(CharSequence a, CharSequence b) {
    if (a == b) return true;
    if (a == null || b == null || a.length() != b.length()) return false;
    if (a instanceof String && b instanceof String) return a.equals(b);
    return regionMatches(a, 0, b, 0, a.length());
  }

  public static boolean regionMatches(CharSequence one, int from, CharSequence two, int to, int length) {
    if (length < 0) throw new IndexOutOfBoundsException();
    for (int i = 0; i < length; i++) if (one.charAt(from + i) != two.charAt(to + i)) return false;
    return true;
  }

  public static String join(CharSequence delimiter, Object[] tokens) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < tokens.length; i++) {
      if (i > 0) out.append(delimiter);
      out.append(tokens[i]);
    }
    return out.toString();
  }

  public static String join(CharSequence delimiter, Iterable tokens) {
    StringBuilder out = new StringBuilder();
    boolean first = true;
    for (Object token : tokens) {
      if (!first) out.append(delimiter);
      first = false;
      out.append(token);
    }
    return out.toString();
  }

  public static String[] split(String text, String expression) { return text.isEmpty() ? new String[0] : text.split(expression, -1); }
  public static String[] split(String text, Pattern pattern) { return text.isEmpty() ? new String[0] : pattern.split(text, -1); }

  public static void getChars(CharSequence s, int start, int end, char[] dest, int destoff) {
    if (s instanceof String) ((String) s).getChars(start, end, dest, destoff);
    else if (s instanceof GetChars) ((GetChars) s).getChars(start, end, dest, destoff);
    else for (int i = start; i < end; i++) dest[destoff++] = s.charAt(i);
  }

  public static int indexOf(CharSequence s, char c) { return indexOf(s, c, 0); }
  public static int indexOf(CharSequence s, char c, int start) { return indexOf(s, c, start, s.length()); }
  public static int indexOf(CharSequence s, char c, int start, int end) {
    for (int i = Math.max(0, start); i < end; i++) if (s.charAt(i) == c) return i;
    return -1;
  }
  public static int indexOf(CharSequence s, CharSequence what) { return indexOf(s, what, 0, s.length()); }
  public static int indexOf(CharSequence s, CharSequence what, int start) { return indexOf(s, what, start, s.length()); }
  public static int indexOf(CharSequence s, CharSequence what, int start, int end) {
    int length = what.length();
    for (int i = Math.max(0, start); i + length <= end; i++) if (regionMatches(s, i, what, 0, length)) return i;
    return -1;
  }
  public static int lastIndexOf(CharSequence s, char c) { return lastIndexOf(s, c, s.length() - 1); }
  public static int lastIndexOf(CharSequence s, char c, int last) { return lastIndexOf(s, c, 0, last); }
  public static int lastIndexOf(CharSequence s, char c, int start, int last) {
    for (int i = Math.min(last, s.length() - 1); i >= start; i--) if (s.charAt(i) == c) return i;
    return -1;
  }

  public static String substring(CharSequence s, int start, int end) {
    if (s instanceof String) return ((String) s).substring(start, end);
    char[] chars = new char[end - start];
    getChars(s, start, end, chars, 0);
    return new String(chars);
  }

  public static int getTrimmedLength(CharSequence s) {
    int start = 0, end = s.length();
    while (start < end && s.charAt(start) <= ' ') start++;
    while (end > start && s.charAt(end - 1) <= ' ') end--;
    return end - start;
  }

  public static CharSequence stringOrSpannedString(CharSequence s) {
    if (s == null || s instanceof SpannedString) return s;
    return s instanceof Spanned ? new SpannedString(s) : s.toString();
  }

  public static CharSequence concat(CharSequence... parts) {
    if (parts.length == 0) return "";
    if (parts.length == 1) return parts[0];
    boolean styled = false;
    for (CharSequence part : parts) styled |= part instanceof Spanned;
    if (!styled) {
      StringBuilder out = new StringBuilder();
      for (CharSequence part : parts) out.append(part);
      return out.toString();
    }
    SpannableStringBuilder out = new SpannableStringBuilder();
    for (CharSequence part : parts) out.append(part == null ? "null" : part);
    return new SpannedString(out);
  }

  public static CharSequence replace(CharSequence template, String[] sources, CharSequence[] destinations) {
    SpannableStringBuilder out = new SpannableStringBuilder(template);
    // Each source is marked first, so that what replaces one is not searched for the next.
    List<Object[]> marks = new ArrayList<>();
    for (int i = 0; i < sources.length; i++) {
      int at = indexOf(out, sources[i]);
      if (at < 0) continue;
      Object mark = new Object();
      out.setSpan(mark, at, at + sources[i].length(), Spanned.SPAN_EXCLUSIVE_EXCLUSIVE);
      marks.add(new Object[]{mark, destinations[i]});
    }
    for (Object[] mark : marks) {
      int start = out.getSpanStart(mark[0]), end = out.getSpanEnd(mark[0]);
      if (start >= 0) out.replace(start, end, (CharSequence) mark[1]);
      out.removeSpan(mark[0]);
    }
    return out;
  }

  public static CharSequence expandTemplate(CharSequence template, CharSequence... values) {
    if (values.length > 9) throw new IllegalArgumentException("max of 9 values are supported");
    SpannableStringBuilder out = new SpannableStringBuilder(template);
    for (int i = 0; i < out.length(); i++) {
      if (out.charAt(i) != '^' || i + 1 >= out.length()) continue;
      char next = out.charAt(i + 1);
      if (next == '^') out.delete(i + 1, i + 2);
      else if (Character.isDigit(next)) {
        int which = Character.getNumericValue(next) - 1;
        if (which < 0) throw new IllegalArgumentException("template requests value ^" + (which + 1));
        if (which >= values.length) throw new IllegalArgumentException("template requests value ^" + (which + 1) + "; only " + values.length + " provided");
        out.replace(i, i + 2, values[which]);
        i += values[which].length() - 1;
      }
    }
    return out;
  }

  public static void copySpansFrom(Spanned source, int start, int end, Class kind, Spannable dest, int destoff) {
    for (Object span : source.getSpans(start, end, kind == null ? Object.class : kind)) {
      int from = Math.max(source.getSpanStart(span), start), to = Math.min(source.getSpanEnd(span), end);
      dest.setSpan(span, from - start + destoff, to - start + destoff, source.getSpanFlags(span));
    }
  }

  public static CharSequence getReverse(CharSequence source, int start, int end) {
    return new StringBuilder(substring(source, start, end)).reverse().toString();
  }

  public static String htmlEncode(String s) {
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < s.length(); i++) {
      char c = s.charAt(i);
      switch (c) {
        case '<': out.append("&lt;"); break;
        case '>': out.append("&gt;"); break;
        case '&': out.append("&amp;"); break;
        case '\'': out.append("&#39;"); break;
        case '"': out.append("&quot;"); break;
        default: out.append(c);
      }
    }
    return out.toString();
  }

  public static boolean isGraphic(CharSequence s) {
    for (int i = 0; i < s.length(); ) {
      int c = Character.codePointAt(s, i);
      if (graphic(c)) return true;
      i += Character.charCount(c);
    }
    return false;
  }
  public static boolean isGraphic(char c) { return graphic(c); }
  private static boolean graphic(int c) {
    int type = Character.getType(c);
    return type != Character.CONTROL && type != Character.FORMAT && type != Character.SURROGATE && type != Character.UNASSIGNED
        && type != Character.LINE_SEPARATOR && type != Character.PARAGRAPH_SEPARATOR && type != Character.SPACE_SEPARATOR;
  }

  public static boolean isDigitsOnly(CharSequence s) {
    for (int i = 0; i < s.length(); ) {
      int c = Character.codePointAt(s, i);
      if (!Character.isDigit(c)) return false;
      i += Character.charCount(c);
    }
    return true;
  }

  public static int getOffsetBefore(CharSequence text, int offset) { return step(text, offset, -1); }
  public static int getOffsetAfter(CharSequence text, int offset) { return step(text, offset, 1); }
  private static int step(CharSequence text, int offset, int by) {
    int next = offset + by, length = text.length();
    if (next <= 0) return 0;
    if (next >= length) return length;
    if (Character.isLowSurrogate(text.charAt(next)) && Character.isHighSurrogate(text.charAt(next - 1))) next += by;
    if (text instanceof Spanned)
      for (android.text.style.ReplacementSpan span : ((Spanned) text).getSpans(next, next, android.text.style.ReplacementSpan.class)) {
        int start = ((Spanned) text).getSpanStart(span), end = ((Spanned) text).getSpanEnd(span);
        if (start < next && end > next) next = by < 0 ? start : end; // an image is passed in one step
      }
    return next;
  }

  /** The modes of reqModes that start a capital at this place. */
  public static int getCapsMode(CharSequence text, int offset, int modes) {
    if (offset < 0) return 0;
    int found = modes & CAP_MODE_CHARACTERS;
    if ((modes & (CAP_MODE_WORDS | CAP_MODE_SENTENCES)) == 0) return found;
    int i = offset;
    // Opening quotes and brackets belong to the word they are before.
    while (i > 0 && opens(text.charAt(i - 1))) i--;
    int before = i;
    while (before > 0 && (text.charAt(before - 1) == ' ' || text.charAt(before - 1) == '\t')) before--;
    if (before == 0 || text.charAt(before - 1) == '\n') return modes & (CAP_MODE_CHARACTERS | CAP_MODE_WORDS | CAP_MODE_SENTENCES);
    if (before == i) return found; // inside a word
    found |= modes & CAP_MODE_WORDS;
    if ((modes & CAP_MODE_SENTENCES) == 0) return found;
    while (before > 0 && closes(text.charAt(before - 1))) before--;
    if (before == 0) return found;
    char last = text.charAt(before - 1);
    if (last == '?' || last == '!') return found | CAP_MODE_SENTENCES;
    if (last != '.') return found;
    // "e.g." does not end a sentence: a word with a period inside.
    for (int j = before - 2; j >= 0 && (Character.isLetter(text.charAt(j)) || text.charAt(j) == '.'); j--) if (text.charAt(j) == '.') return found;
    return found | CAP_MODE_SENTENCES;
  }
  private static boolean opens(char c) { return c == '"' || c == '\'' || Character.getType(c) == Character.START_PUNCTUATION; }
  private static boolean closes(char c) { return c == '"' || c == '\'' || Character.getType(c) == Character.END_PUNCTUATION; }

  public static CharSequence ellipsize(CharSequence text, TextPaint paint, float avail, TruncateAt where) {
    return ellipsize(text, paint, avail, where, false, null);
  }

  public static CharSequence ellipsize(CharSequence text, TextPaint paint, float avail, TruncateAt where, boolean preserveLength,
      EllipsizeCallback callback) {
    int length = text.length();
    if (Layout.getDesiredWidth(text, paint) <= avail) {
      if (callback != null) callback.ellipsized(0, 0);
      return text;
    }
    String dots = where.name().equals("END_SMALL") ? "\u2025" : DOTS;
    float room = avail - paint.measureText(dots);
    int start = 0, end = length;
    if (room >= 0) {
      if (where == TruncateAt.START) end = tail(text, paint, room);
      else if (where == TruncateAt.MIDDLE) { // the end gets its half first, and the start what is left
        end = tail(text, paint, room / 2);
        start = Math.min(end, fit(text, paint, room - Layout.getDesiredWidth(text, end, length, paint)));
      } else start = fit(text, paint, room);
    }
    if (callback != null) callback.ellipsized(start, end);
    if (room < 0 && !preserveLength) return "";
    String gap = dots;
    if (preserveLength && end > start) {
      StringBuilder filled = new StringBuilder(dots);
      while (filled.length() < end - start) filled.append('\uFEFF');
      gap = filled.toString();
    }
    if (!(text instanceof Spanned)) return substring(text, 0, start) + gap + substring(text, end, length);
    return new SpannableStringBuilder(text, 0, start).append(gap).append(text, end, length);
  }

  /** How many chars from the start fit. */
  private static int fit(CharSequence text, TextPaint paint, float room) {
    int low = 0, high = text.length();
    while (low < high) {
      int mid = (low + high + 1) >>> 1;
      if (Layout.getDesiredWidth(text, 0, mid, paint) <= room) low = mid; else high = mid - 1;
    }
    if (low > 0 && low < text.length() && Character.isLowSurrogate(text.charAt(low))) low--;
    while (low > 0 && text.charAt(low - 1) == ' ') low--; // no space before the dots
    return low;
  }
  /** Where the longest end that fits begins. */
  private static int tail(CharSequence text, TextPaint paint, float room) {
    int low = 0, high = text.length();
    while (low < high) {
      int mid = (low + high) >>> 1;
      if (Layout.getDesiredWidth(text, mid, text.length(), paint) <= room) high = mid; else low = mid + 1;
    }
    return low > 0 && low < text.length() && Character.isLowSurrogate(text.charAt(low)) ? low + 1 : low;
  }

  public static CharSequence commaEllipsize(CharSequence text, TextPaint paint, float avail, String oneMore, String more) {
    if (paint.measureText(text, 0, text.length()) <= avail) return text;
    int left = 0;
    for (int i = 0; i < text.length(); i++) if (text.charAt(i) == ',') left++;
    int kept = 0;
    String suffix = "";
    for (int i = 0; i < text.length(); i++) {
      if (text.charAt(i) != ',') continue;
      String rest = " " + (left == 1 ? oneMore : String.format(more, left));
      left--;
      if (paint.measureText(text, 0, i + 1) + paint.measureText(rest) > avail) break;
      kept = i + 1;
      suffix = rest;
    }
    SpannableStringBuilder out = new SpannableStringBuilder(suffix);
    return out.insert(0, text, 0, kept);
  }

  public static CharSequence listEllipsize(android.content.Context context, List<CharSequence> elements, String separator, TextPaint paint, float avail, int more) {
    if (elements == null || elements.isEmpty()) return "";
    android.text.BidiFormatter bidi = android.text.BidiFormatter.getInstance();
    SpannableStringBuilder out = new SpannableStringBuilder();
    int[] ends = new int[elements.size()];
    for (int i = 0; i < ends.length; i++) {
      out.append(bidi.unicodeWrap(elements.get(i)));
      if (i != ends.length - 1) out.append(separator);
      ends[i] = out.length();
    }
    for (int i = ends.length - 1; i >= 0; i--) {
      out.delete(ends[i], out.length());
      int hidden = ends.length - i - 1;
      if (hidden > 0) out.append(bidi.unicodeWrap(context == null ? DOTS : context.getResources().getQuantityString(more, hidden, hidden)));
      if (paint.measureText(out, 0, out.length()) <= avail) return out;
    }
    return "";
  }

  public static int getLayoutDirectionFromLocale(Locale locale) {
    if (android.os.SystemProperties.getBoolean("debug.force_rtl", false)) return 1;
    if (locale == null || locale.equals(Locale.ROOT)) return 0;
    if (!locale.getScript().isEmpty()) {
      switch (locale.getScript()) {
        case "Arab": case "Hebr": case "Thaa": case "Nkoo": case "Adlm": case "Rohg": case "Syrc": case "Mand": case "Samr": return 1;
        default: return 0;
      }
    }
    switch (locale.getLanguage()) {
      case "ar": case "fa": case "he": case "iw": case "ur": case "ps": case "dv": case "yi": case "ji": case "ug": case "sd": case "ckb": case "nqo": return 1;
      default: return 0;
    }
  }

  public static CharSequence makeSafeForPresentation(String unclean, int maxCharactersToConsider, float ellipsizeDip, int flags) {
    if (maxCharactersToConsider < 0 || ellipsizeDip < 0) throw new IllegalArgumentException("a limit is negative");
    if ((flags & (SAFE_STRING_FLAG_SINGLE_LINE | SAFE_STRING_FLAG_FIRST_LINE)) == (SAFE_STRING_FLAG_SINGLE_LINE | SAFE_STRING_FLAG_FIRST_LINE))
      throw new IllegalArgumentException("Cannot set SAFE_STRING_FLAG_SINGLE_LINE and SAFE_STRING_FLAG_FIRST_LINE at the same time");
    String s = maxCharactersToConsider > 0 ? unclean.substring(0, Math.min(unclean.length(), maxCharactersToConsider)) : unclean;
    String text = Html.fromHtml(s, 0).toString();
    StringBuilder out = new StringBuilder();
    for (int i = 0; i < text.length(); ) {
      int c = text.codePointAt(i), type = Character.getType(c);
      i += Character.charCount(c);
      boolean line = c == '\n' || type == Character.LINE_SEPARATOR || type == Character.PARAGRAPH_SEPARATOR;
      if (line && (flags & SAFE_STRING_FLAG_FIRST_LINE) != 0) break;
      if (line && (flags & SAFE_STRING_FLAG_SINGLE_LINE) != 0) continue;
      if (type == Character.CONTROL && c != '\n') continue;
      if (type == Character.SPACE_SEPARATOR) c = ' ';
      out.appendCodePoint(c);
    }
    String result = (flags & SAFE_STRING_FLAG_TRIM) != 0 ? out.toString().trim() : out.toString();
    if (ellipsizeDip == 0) return result;
    TextPaint paint = new TextPaint();
    paint.setTextSize(42);
    return ellipsize(result, paint, ellipsizeDip, TruncateAt.END);
  }

  public static void dumpSpans(CharSequence text, android.util.Printer printer, String prefix) {
    if (!(text instanceof Spanned)) { printer.println(prefix + text + ": (no spans)"); return; }
    Spanned s = (Spanned) text;
    for (Object span : s.getSpans(0, text.length(), Object.class))
      printer.println(prefix + text.subSequence(s.getSpanStart(span), s.getSpanEnd(span)) + ": " + Integer.toHexString(System.identityHashCode(span))
          + " " + span.getClass().getCanonicalName() + " (" + s.getSpanStart(span) + "-" + s.getSpanEnd(span) + ") fl=#" + s.getSpanFlags(span));
  }

  public static void writeToParcel(CharSequence text, Parcel p, int flags) {
    boolean styled = text instanceof Spanned;
    p.writeInt(styled ? 0 : 1);
    if (styled) p.writeValue(text);
    else p.writeString(text == null ? null : text.toString());
  }

  public static final Parcelable.Creator<CharSequence> CHAR_SEQUENCE_CREATOR = new Parcelable.Creator<CharSequence>() {
    @Override public CharSequence createFromParcel(Parcel p) { return p.readInt() == 1 ? p.readString() : (CharSequence) p.readValue(null); }
    @Override public CharSequence[] newArray(int size) { return new CharSequence[size]; }
  };
}
