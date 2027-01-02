package android.icu.text;

import android.icu.util.Calendar;
import android.icu.util.TimeZone;
import android.icu.util.ULocale;
import java.text.FieldPosition;
import java.text.ParsePosition;
import java.util.Date;
import java.util.Locale;

/** A date format by pattern. */
public class SimpleDateFormat extends DateFormat {
  private String pattern;
  private final Locale locale;
  private java.text.SimpleDateFormat plain;
  public SimpleDateFormat() { this(((SimpleDateFormat) DateFormat.getInstance()).pattern); }
  public SimpleDateFormat(String pattern) { this(pattern, Locale.getDefault()); }
  public SimpleDateFormat(String pattern, ULocale locale) { this(pattern, locale.toLocale()); }
  public SimpleDateFormat(String pattern, Locale locale) {
    this.locale = locale;
    calendar = Calendar.getInstance(locale);
    applyPattern(pattern);
  }

  /** The library's spelling of the pattern. A few letters are ICU's own. */
  private static String plain(String pattern) {
    StringBuilder s = new StringBuilder();
    boolean quoted = false;
    for (int i = 0, end; i < pattern.length(); i = end) {
      char c = pattern.charAt(i);
      for (end = i + 1; end < pattern.length() && pattern.charAt(end) == c && c != '\''; ) end++;
      int n = end - i;
      if (c == '\'') quoted = !quoted;
      if (!quoted) {
        if (c == 'c' || c == 'e') { if (n < 3) throw new UnsupportedOperationException("android.icu.text.SimpleDateFormat pattern letter " + c); c = 'E'; }
        else if (c == 'v' || c == 'V' || c == 'O') c = 'z';
        else if (c == 'Z' && n == 5) { c = 'X'; n = 3; }
        else if (c == 'x') c = 'X';
        else if (c == 'b') c = 'a';
        else if (c == 'S' && n != 3 || "QqBUrgAW".indexOf(c) >= 0 && c != 'W') throw new UnsupportedOperationException("android.icu.text.SimpleDateFormat pattern letter " + c);
        if ((c == 'E' || c == 'a' || c == 'G') && n == 5) n = 1;
        else if (c == 'y' && n == 1) n = 4; // the whole year, however long
      }
      if (c == 'y' && n == 4 && end - i == 1) { s.append('y'); continue; }
      for (int k = 0; k < n; k++) s.append(c);
    }
    return s.toString();
  }
  public void applyPattern(String pattern) { plain = new java.text.SimpleDateFormat(plain(pattern), locale); this.pattern = pattern; }
  public String toPattern() { return pattern; }
  public String toLocalizedPattern() { return pattern; }
  private void align(Calendar c) { plain.setTimeZone(TimeZone.plain(c.getTimeZone())); plain.setLenient(c.isLenient()); }
  @Override public synchronized StringBuffer format(Calendar c, StringBuffer to, FieldPosition at) {
    align(c);
    int start = to.length();
    return placed(plain.format(c.getTime(), to, at), start, locale);
  }
  @Override public synchronized java.text.AttributedCharacterIterator formatToCharacterIterator(Object o) {
    Date d = o instanceof Calendar ? ((Calendar) o).getTime() : o instanceof Number ? new Date(((Number) o).longValue()) : (Date) o;
    String text = format(o, new StringBuffer(), new FieldPosition(0)).toString();
    return named(plain.formatToCharacterIterator(d), text, 0, Field::of);
  }
  @Override public synchronized void parse(String text, Calendar into, ParsePosition at) {
    align(into);
    Date d = plain.parse(text, at);
    if (d != null) into.setTime(d);
  }
  @Override public Object clone() { SimpleDateFormat f = (SimpleDateFormat) super.clone(); f.plain = (java.text.SimpleDateFormat) plain.clone(); return f; }
  @Override public boolean equals(Object o) { return super.equals(o) && pattern.equals(((SimpleDateFormat) o).pattern) && locale.equals(((SimpleDateFormat) o).locale); }
  @Override public int hashCode() { return pattern.hashCode(); }
}
