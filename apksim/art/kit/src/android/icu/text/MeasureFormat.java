package android.icu.text;

import android.icu.impl.UnitText;
import android.icu.util.Measure;
import android.icu.util.MeasureUnit;
import android.icu.util.ULocale;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.text.AttributedCharacterIterator;
import java.text.FieldPosition;
import java.text.ParsePosition;
import java.util.Locale;

/** Amounts with their units, such as 5 km or 1 hour, 20 minutes. */
public class MeasureFormat extends UFormat {
  public enum FormatWidth { WIDE, SHORT, NARROW, NUMERIC }

  private final Locale locale;
  private final FormatWidth width;
  private final NumberFormat number;
  private MeasureFormat(Locale locale, FormatWidth width, NumberFormat number) { this.locale = locale; this.width = width; this.number = number; }

  public static MeasureFormat getInstance(Locale locale, FormatWidth width) { return getInstance(locale, width, NumberFormat.getInstance(locale)); }
  public static MeasureFormat getInstance(ULocale locale, FormatWidth width) { return getInstance(locale.toLocale(), width); }
  public static MeasureFormat getInstance(ULocale locale, FormatWidth width, NumberFormat number) { return getInstance(locale.toLocale(), width, number); }
  public static MeasureFormat getInstance(Locale locale, FormatWidth width, NumberFormat number) { return new MeasureFormat(locale, width, (NumberFormat) number.clone()); }

  public FormatWidth getWidth() { return width; }
  public final ULocale getLocale() { return ULocale.forLocale(locale); }
  public NumberFormat getNumberFormat() { return (NumberFormat) number.clone(); }

  private int size() { return width == FormatWidth.WIDE ? UnitText.FULL : width == FormatWidth.SHORT ? UnitText.SHORT : UnitText.NARROW; }
  private static BigDecimal exact(Number n) {
    return n instanceof BigDecimal ? (BigDecimal) n : n instanceof Double || n instanceof Float ? new BigDecimal(n.toString()) : new BigDecimal(n.longValue());
  }
  private String text(Measure m, MeasureUnit per) {
    BigDecimal n = exact(m.getNumber());
    int digits = Math.max(number.getMinimumFractionDigits(), Math.min(Math.max(0, n.stripTrailingZeros().scale()), number.getMaximumFractionDigits()));
    boolean one = PluralRules.forLocale(locale).select(n.abs().setScale(digits, RoundingMode.HALF_EVEN)).equals("one");
    return UnitText.write(locale, m.getUnit(), per, size(), number.format(n), one);
  }

  public final String formatMeasures(Measure... measures) { return formatMeasures(new StringBuilder(), new FieldPosition(0), measures).toString(); }
  public StringBuilder formatMeasures(StringBuilder to, FieldPosition at, Measure... measures) {
    if (measures.length == 0) return to;
    if (measures.length == 1) return to.append(text(measures[0], null));
    if (width == FormatWidth.NUMERIC) {
      String clock = clock(measures);
      if (clock != null) return to.append(clock);
    }
    if (!locale.getLanguage().equals("en")) throw new UnsupportedOperationException("a list of units in " + locale.toLanguageTag());
    for (int i = 0; i < measures.length; i++) {
      Measure m = measures[i];
      if (i > 0) to.append(size() == UnitText.NARROW ? " " : ", ");
      to.append(text(i < measures.length - 1 ? new Measure(exact(m.getNumber()).setScale(0, RoundingMode.DOWN), m.getUnit()) : m, null)); // only the last keeps a fraction
    }
    return to;
  }

  /** 1:05:09, when the amounts are some of hours, minutes and seconds in that order. */
  private String clock(Measure[] measures) {
    int last = -1;
    StringBuilder out = new StringBuilder();
    for (Measure m : measures) {
      int at = m.getUnit().equals(MeasureUnit.HOUR) ? 0 : m.getUnit().equals(MeasureUnit.MINUTE) ? 1 : m.getUnit().equals(MeasureUnit.SECOND) ? 2 : -1;
      if (at < 0 || last >= 0 && at != last + 1) return null;
      String digits = number.format(exact(m.getNumber()));
      if (last >= 0) out.append(':');
      if (last >= 0 && exact(m.getNumber()).longValue() < 10) out.append(number.format(0L));
      out.append(digits);
      last = at;
    }
    return out.toString();
  }

  public StringBuilder formatMeasurePerUnit(Measure measure, MeasureUnit perUnit, StringBuilder to, FieldPosition at) { return to.append(text(measure, perUnit)); }
  public String getUnitDisplayName(MeasureUnit unit) { return UnitText.name(locale, unit, size()); }

  @Override public StringBuffer format(Object o, StringBuffer to, FieldPosition at) {
    if (o instanceof Measure) return to.append(text((Measure) o, null));
    if (o instanceof Measure[]) return to.append(formatMeasures((Measure[]) o));
    if (o instanceof java.util.Collection) return to.append(formatMeasures(((java.util.Collection<?>) o).toArray(new Measure[0])));
    throw new IllegalArgumentException("Cannot format given Object as a Measure");
  }
  @Override public AttributedCharacterIterator formatToCharacterIterator(Object o) { throw new UnsupportedOperationException("android.icu.text.MeasureFormat.formatToCharacterIterator"); }
  @Override public Measure parseObject(String text, ParsePosition at) { throw new UnsupportedOperationException(); }
  @Override public final boolean equals(Object o) {
    return o instanceof MeasureFormat && width == ((MeasureFormat) o).width && locale.equals(((MeasureFormat) o).locale) && number.equals(((MeasureFormat) o).number);
  }
  @Override public final int hashCode() { return (31 * number.hashCode() + locale.hashCode()) * 31 + width.hashCode(); }
}
