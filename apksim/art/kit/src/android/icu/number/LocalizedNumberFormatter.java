package android.icu.number;

import android.icu.impl.UnitText;
import android.icu.text.CompactDecimalFormat;
import android.icu.text.PluralRules;
import android.icu.util.Currency;
import android.icu.util.Measure;
import android.icu.util.MeasureUnit;
import java.math.BigDecimal;
import java.math.RoundingMode;
import java.text.DecimalFormat;
import java.text.DecimalFormatSymbols;
import java.util.Locale;

/** A number format for one language. */
public class LocalizedNumberFormatter extends NumberFormatterSettings<LocalizedNumberFormatter> {
  private final Locale locale;
  LocalizedNumberFormatter(NumberFormatterSettings<?> settings, Locale locale) { copy(settings); this.locale = locale; }

  public FormattedNumber format(long n) { return format(BigDecimal.valueOf(n), unit); }
  public FormattedNumber format(double n) {
    if (Double.isNaN(n) || Double.isInfinite(n)) {
      DecimalFormatSymbols s = DecimalFormatSymbols.getInstance(locale);
      return new FormattedNumber(dress(Double.isNaN(n) ? s.getNaN() : s.getInfinity(), n < 0, false, unit, false), null, unit);
    }
    return format(new BigDecimal(Double.toString(n)), unit);
  }
  public FormattedNumber format(Number n) {
    if (n instanceof Double || n instanceof Float) return format(Double.parseDouble(n.toString()));
    return n instanceof BigDecimal ? format((BigDecimal) n, unit) : n instanceof java.math.BigInteger ? format(new BigDecimal((java.math.BigInteger) n), unit) : format(n.longValue());
  }
  public FormattedNumber format(Measure m) { return unit(m.getUnit()).format(m.getNumber()); }

  private FormattedNumber format(BigDecimal n, MeasureUnit unit) {
    Precision precision = this.precision;
    if (usage != null) {
      if (unit == null) throw new IllegalArgumentException("We cannot format with a usage and no unit");
      MeasureUnit wanted = preferred(unit);
      n = convert(n, unit, wanted);
      unit = wanted;
      if (precision == null) precision = Precision.integer().withMinDigits(2); // two digits, and whole ones above that
    }
    n = n.multiply(scale.by);
    if (precision == null) precision = notation.kind == 1 || notation.kind == 2 ? null : unit instanceof Currency ? Precision.money((Currency) unit) : Precision.maxFraction(6);
    String text;
    BigDecimal shown = n;
    if (notation.kind == 1 || notation.kind == 2) {
      if (precision != null) throw new UnsupportedOperationException("android.icu.number: a precision with compact notation");
      text = CompactDecimalFormat.getInstance(locale, notation.kind == 1 ? CompactDecimalFormat.CompactStyle.SHORT : CompactDecimalFormat.CompactStyle.LONG).format(n.abs());
    } else if (notation.kind >= 3) {
      int step = notation.kind == 3 ? 1 : 3, exponent = n.signum() == 0 ? 0 : Math.floorDiv(n.precision() - n.scale() - 1, step) * step;
      BigDecimal digits = precision.round(n.movePointLeft(exponent), rounding);
      text = digits(digits) + DecimalFormatSymbols.getInstance(locale).getExponentSeparator() + (exponent < 0 ? "-" : "") + Math.abs(exponent);
    } else {
      shown = precision.round(n, rounding);
      text = digits(shown);
    }
    return new FormattedNumber(dress(text, n.signum() < 0, shown.signum() == 0, unit, PluralRules.forLocale(locale).select(new Shown(shown)).equals("one")), shown, unit);
  }

  /** Hands the plural rules a number with the digits it is shown with. */
  private static final class Shown extends FormattedNumber { Shown(BigDecimal n) { super("", n, null); } }

  private String digits(BigDecimal n) {
    if (symbols != null) throw new UnsupportedOperationException("android.icu.number: symbols");
    DecimalFormat f = (DecimalFormat) java.text.NumberFormat.getNumberInstance(locale);
    f.setMaximumFractionDigits(Math.max(0, n.scale()));
    f.setMinimumFractionDigits(Math.max(0, n.scale()));
    n = n.abs();
    boolean grouped = grouping != NumberFormatter.GroupingStrategy.OFF && (grouping != NumberFormatter.GroupingStrategy.MIN2 || n.compareTo(BigDecimal.valueOf(10000)) >= 0);
    // These languages leave four digits together.
    if (grouping == NumberFormatter.GroupingStrategy.AUTO && " es pt pl it ".contains(" " + locale.getLanguage() + " ") && n.compareTo(BigDecimal.valueOf(10000)) < 0
        && !(locale.getLanguage().equals("pt") && !locale.getCountry().equals("PT")) && !(locale.getLanguage().equals("es") && !locale.getCountry().equals("ES") && !locale.getCountry().isEmpty())) grouped = false;
    f.setGroupingUsed(grouped);
    if (integers.max >= 0) n = n.remainder(BigDecimal.ONE.movePointRight(integers.max));
    f.setMinimumIntegerDigits(integers.min);
    f.setDecimalSeparatorAlwaysShown(separator == NumberFormatter.DecimalSeparatorDisplay.ALWAYS);
    f.setRoundingMode(RoundingMode.UNNECESSARY);
    return f.format(n);
  }

  private String dress(String text, boolean negative, boolean zero, MeasureUnit unit, boolean one) {
    DecimalFormatSymbols s = DecimalFormatSymbols.getInstance(locale);
    String mark = "";
    switch (sign) {
      case AUTO: mark = negative ? "-" : ""; break;
      case ALWAYS: mark = negative ? "-" : "+"; break;
      case NEVER: break;
      case EXCEPT_ZERO: mark = zero ? "" : negative ? "-" : "+"; break;
      case NEGATIVE: mark = negative && !zero ? "-" : ""; break;
      default: throw new UnsupportedOperationException("android.icu.number: accounting signs");
    }
    if (mark.equals("-")) mark = String.valueOf(s.getMinusSign());
    text = mark + text;
    if (unit == null || width == NumberFormatter.UnitWidth.HIDDEN) return text;
    if (unit instanceof Currency) {
      if (per != null || width == NumberFormatter.UnitWidth.FULL_NAME) throw new UnsupportedOperationException("android.icu.number: currency names");
      java.util.Currency c = java.util.Currency.getInstance(((Currency) unit).getCurrencyCode());
      String symbol = width == NumberFormatter.UnitWidth.ISO_CODE ? c.getCurrencyCode() : c.getSymbol(locale);
      String pattern = ((DecimalFormat) java.text.NumberFormat.getCurrencyInstance(locale)).toPattern();
      if (width == NumberFormatter.UnitWidth.NARROW && !symbol.replaceAll("[A-Za-z]", "").isEmpty()) symbol = symbol.replaceAll("[A-Za-z]", ""); // $ for CA$
      if (pattern.indexOf(';') >= 0) pattern = pattern.substring(0, pattern.indexOf(';'));
      int at = pattern.indexOf('\u00a4');
      String bare = text.substring(mark.length());
      boolean apart = pattern.indexOf('\u00a0') >= 0 || Character.isLetter(symbol.charAt(at == 0 ? symbol.length() - 1 : 0));
      return at == 0 ? mark + symbol + (apart ? "\u00a0" : "") + bare : mark + bare + (apart ? "\u00a0" : "") + symbol;
    }
    int size;
    switch (width) {
      case NARROW: size = UnitText.NARROW; break;
      case SHORT: size = UnitText.SHORT; break;
      case FULL_NAME: size = UnitText.FULL; break;
      default: throw new UnsupportedOperationException("android.icu.number: unit width " + width);
    }
    return UnitText.write(locale, unit, per, size, text, one);
  }

  // The regions that measure in degrees Fahrenheit.
  private static final String FAHRENHEIT = " US BS BZ KY PR PW FM MH LR GU VI AS MP UM ";
  /** CLDR's unit for a purpose: temperatures follow the region, or the -u-mu- of the locale. */
  private MeasureUnit preferred(MeasureUnit unit) {
    if (!unit.getType().equals("temperature")) throw new UnsupportedOperationException("android.icu.number: usage " + usage + " of " + unit);
    String asked = locale.getUnicodeLocaleType("mu"), region = locale.getCountry();
    if ("celsius".equals(asked)) return MeasureUnit.CELSIUS;
    if ("fahrenhe".equals(asked)) return MeasureUnit.FAHRENHEIT;
    if ("kelvin".equals(asked)) return MeasureUnit.KELVIN;
    if (region.isEmpty() && locale.getLanguage().equals("en")) region = "US"; // the likely one
    return FAHRENHEIT.contains(" " + region + " ") ? MeasureUnit.FAHRENHEIT : MeasureUnit.CELSIUS;
  }
  private static BigDecimal convert(BigDecimal n, MeasureUnit from, MeasureUnit to) {
    if (from.equals(to)) return n;
    BigDecimal zero = new BigDecimal("273.15"), c = from.equals(MeasureUnit.CELSIUS) ? n : from.equals(MeasureUnit.KELVIN) ? n.subtract(zero)
        : n.subtract(BigDecimal.valueOf(32)).multiply(BigDecimal.valueOf(5)).divide(BigDecimal.valueOf(9), java.math.MathContext.DECIMAL64);
    return to.equals(MeasureUnit.CELSIUS) ? c : to.equals(MeasureUnit.KELVIN) ? c.add(zero) : c.multiply(new BigDecimal("1.8")).add(BigDecimal.valueOf(32));
  }
}
