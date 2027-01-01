package android.icu.number;

import android.icu.util.MeasureUnit;
import java.math.BigDecimal;

/** A number as text. */
public class FormattedNumber implements CharSequence {
  private final String text;
  private final BigDecimal shown;
  private final MeasureUnit unit;
  FormattedNumber(String text, BigDecimal shown, MeasureUnit unit) { this.text = text; this.shown = shown; this.unit = unit; }
  @Override public String toString() { return text; }
  @Override public int length() { return text.length(); }
  @Override public char charAt(int i) { return text.charAt(i); }
  @Override public CharSequence subSequence(int from, int to) { return text.subSequence(from, to); }
  public <A extends Appendable> A appendTo(A out) {
    try { out.append(text); } catch (java.io.IOException e) { throw new android.icu.util.ICUUncheckedIOException(e); }
    return out;
  }
  public BigDecimal toBigDecimal() { return shown; }
  public MeasureUnit getOutputUnit() { return unit; }
  @Override public int hashCode() { return text.hashCode(); }
  @Override public boolean equals(Object o) { return o instanceof FormattedNumber && text.equals(((FormattedNumber) o).text) && shown.equals(((FormattedNumber) o).shown); }
}
