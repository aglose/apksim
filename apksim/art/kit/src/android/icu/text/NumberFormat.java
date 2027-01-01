package android.icu.text;

import android.icu.util.Currency;
import android.icu.util.ULocale;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.text.AttributedCharacterIterator;
import java.text.FieldPosition;
import java.text.ParseException;
import java.text.ParsePosition;
import java.util.Locale;

/** ICU's number format. */
public abstract class NumberFormat extends UFormat {
  public static final int ACCOUNTINGCURRENCYSTYLE = 7;
  public static final int CASHCURRENCYSTYLE = 8;
  public static final int CURRENCYSTYLE = 1;
  public static final int FRACTION_FIELD = 1;
  public static final int INTEGERSTYLE = 4;
  public static final int INTEGER_FIELD = 0;
  public static final int ISOCURRENCYSTYLE = 5;
  public static final int NUMBERSTYLE = 0;
  public static final int PERCENTSTYLE = 2;
  public static final int PLURALCURRENCYSTYLE = 6;
  public static final int SCIENTIFICSTYLE = 3;
  public static final int STANDARDCURRENCYSTYLE = 9;

  private DisplayContext context = DisplayContext.CAPITALIZATION_NONE;
  public NumberFormat() {}
  public static NumberFormat getInstance() { return getInstance(Locale.getDefault(), NUMBERSTYLE); }
  public static NumberFormat getInstance(Locale locale) { return getInstance(locale, NUMBERSTYLE); }
  public static NumberFormat getInstance(ULocale locale) { return getInstance(locale.toLocale(), NUMBERSTYLE); }
  public static NumberFormat getNumberInstance() { return getInstance(Locale.getDefault(), NUMBERSTYLE); }
  public static NumberFormat getNumberInstance(Locale locale) { return getInstance(locale, NUMBERSTYLE); }
  public static NumberFormat getNumberInstance(ULocale locale) { return getInstance(locale.toLocale(), NUMBERSTYLE); }
  public static NumberFormat getCurrencyInstance() { return getInstance(Locale.getDefault(), CURRENCYSTYLE); }
  public static NumberFormat getCurrencyInstance(Locale locale) { return getInstance(locale, CURRENCYSTYLE); }
  public static NumberFormat getCurrencyInstance(ULocale locale) { return getInstance(locale.toLocale(), CURRENCYSTYLE); }
  public static NumberFormat getPercentInstance() { return getInstance(Locale.getDefault(), PERCENTSTYLE); }
  public static NumberFormat getPercentInstance(Locale locale) { return getInstance(locale, PERCENTSTYLE); }
  public static NumberFormat getPercentInstance(ULocale locale) { return getInstance(locale.toLocale(), PERCENTSTYLE); }
  public static NumberFormat getIntegerInstance() { return getInstance(Locale.getDefault(), INTEGERSTYLE); }
  public static NumberFormat getIntegerInstance(Locale locale) { return getInstance(locale, INTEGERSTYLE); }
  public static NumberFormat getIntegerInstance(ULocale locale) { return getInstance(locale.toLocale(), INTEGERSTYLE); }
  public static NumberFormat getScientificInstance() { return getInstance(Locale.getDefault(), SCIENTIFICSTYLE); }
  public static NumberFormat getScientificInstance(Locale locale) { return getInstance(locale, SCIENTIFICSTYLE); }
  public static NumberFormat getScientificInstance(ULocale locale) { return getInstance(locale.toLocale(), SCIENTIFICSTYLE); }
  public static NumberFormat getInstance(int style) { return getInstance(Locale.getDefault(), style); }
  public static NumberFormat getInstance(ULocale locale, int style) { return getInstance(locale.toLocale(), style); }
  public static NumberFormat getInstance(Locale locale, int style) {
    java.text.NumberFormat f;
    switch (style) {
      case NUMBERSTYLE: f = java.text.NumberFormat.getNumberInstance(locale); break;
      case CURRENCYSTYLE: case STANDARDCURRENCYSTYLE: f = java.text.NumberFormat.getCurrencyInstance(locale); break;
      case PERCENTSTYLE: f = java.text.NumberFormat.getPercentInstance(locale); break;
      case INTEGERSTYLE: f = java.text.NumberFormat.getIntegerInstance(locale); break;
      case SCIENTIFICSTYLE: return new DecimalFormat("0.###E0", new DecimalFormatSymbols(locale));
      default: throw new UnsupportedOperationException("android.icu.text.NumberFormat style " + style);
    }
    return new DecimalFormat((java.text.DecimalFormat) f, locale);
  }
  public static Locale[] getAvailableLocales() { return java.text.NumberFormat.getAvailableLocales(); }

  public abstract StringBuffer format(double n, StringBuffer to, FieldPosition at);
  public abstract StringBuffer format(long n, StringBuffer to, FieldPosition at);
  public abstract StringBuffer format(BigInteger n, StringBuffer to, FieldPosition at);
  public abstract StringBuffer format(BigDecimal n, StringBuffer to, FieldPosition at);
  public abstract Number parse(String text, ParsePosition at);
  public final String format(double n) { return format(n, new StringBuffer(), new FieldPosition(0)).toString(); }
  public final String format(long n) { return format(n, new StringBuffer(), new FieldPosition(0)).toString(); }
  public final String format(BigInteger n) { return format(n, new StringBuffer(), new FieldPosition(0)).toString(); }
  public final String format(BigDecimal n) { return format(n, new StringBuffer(), new FieldPosition(0)).toString(); }
  @Override public StringBuffer format(Object n, StringBuffer to, FieldPosition at) {
    if (n instanceof BigInteger) return format((BigInteger) n, to, at);
    if (n instanceof BigDecimal) return format((BigDecimal) n, to, at);
    if (n instanceof Double || n instanceof Float) return format(((Number) n).doubleValue(), to, at);
    if (n instanceof Number) return format(((Number) n).longValue(), to, at);
    throw new IllegalArgumentException("Cannot format given Object as a Number");
  }
  @Override public AttributedCharacterIterator formatToCharacterIterator(Object o) { throw new UnsupportedOperationException(getClass().getName() + ".formatToCharacterIterator"); }

  /** The part of a number that a run of text is. */
  public static class Field extends java.text.Format.Field {
    public static final Field SIGN = new Field("sign"), INTEGER = new Field("integer"), FRACTION = new Field("fraction"), EXPONENT = new Field("exponent"),
        EXPONENT_SIGN = new Field("exponent sign"), EXPONENT_SYMBOL = new Field("exponent symbol"), DECIMAL_SEPARATOR = new Field("decimal separator"),
        GROUPING_SEPARATOR = new Field("grouping separator"), PERCENT = new Field("percent"), PERMILLE = new Field("per mille"), CURRENCY = new Field("currency"),
        MEASURE_UNIT = new Field("measure unit"), COMPACT = new Field("compact");
    protected Field(String name) { super(name); }
    @Override public String toString() { return getClass().getName() + "(" + getName() + ")"; }

    static Field of(AttributedCharacterIterator.Attribute a) {
      java.text.NumberFormat.Field[] from = {java.text.NumberFormat.Field.SIGN, java.text.NumberFormat.Field.INTEGER, java.text.NumberFormat.Field.FRACTION,
          java.text.NumberFormat.Field.EXPONENT, java.text.NumberFormat.Field.EXPONENT_SIGN, java.text.NumberFormat.Field.EXPONENT_SYMBOL,
          java.text.NumberFormat.Field.DECIMAL_SEPARATOR, java.text.NumberFormat.Field.GROUPING_SEPARATOR, java.text.NumberFormat.Field.PERCENT,
          java.text.NumberFormat.Field.PERMILLE, java.text.NumberFormat.Field.CURRENCY};
      Field[] to = {SIGN, INTEGER, FRACTION, EXPONENT, EXPONENT_SIGN, EXPONENT_SYMBOL, DECIMAL_SEPARATOR, GROUPING_SEPARATOR, PERCENT, PERMILLE, CURRENCY};
      for (int i = 0; i < from.length; i++) if (from[i] == a) return to[i];
      return null;
    }
  }
  @Override public final Object parseObject(String text, ParsePosition at) { return parse(text, at); }
  public Number parse(String text) throws ParseException {
    ParsePosition at = new ParsePosition(0);
    Number n = parse(text, at);
    if (at.getIndex() == 0) throw new ParseException("Unparseable number: \"" + text + '"', at.getErrorIndex());
    return n;
  }
  public abstract int getMaximumFractionDigits();
  public abstract void setMaximumFractionDigits(int n);
  public abstract int getMinimumFractionDigits();
  public abstract void setMinimumFractionDigits(int n);
  public abstract int getMaximumIntegerDigits();
  public abstract void setMaximumIntegerDigits(int n);
  public abstract int getMinimumIntegerDigits();
  public abstract void setMinimumIntegerDigits(int n);
  public abstract boolean isGroupingUsed();
  public abstract void setGroupingUsed(boolean used);
  public abstract boolean isParseIntegerOnly();
  public abstract void setParseIntegerOnly(boolean only);
  public abstract Currency getCurrency();
  public abstract void setCurrency(Currency currency);
  public abstract int getRoundingMode();
  public abstract void setRoundingMode(int mode);
  public void setContext(DisplayContext context) { this.context = context; }
  public DisplayContext getContext(DisplayContext.Type type) { return type == DisplayContext.Type.CAPITALIZATION ? context : null; }
}
