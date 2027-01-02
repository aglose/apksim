package android.icu.util;

import java.util.*;

/** A currency, over the library's. */
public class Currency extends MeasureUnit {
  public static final int FORMAL_SYMBOL_NAME = 4;
  public static final int LONG_NAME = 1;
  public static final int NARROW_SYMBOL_NAME = 3;
  public static final int PLURAL_LONG_NAME = 2;
  public static final int SYMBOL_NAME = 0;
  public static final int VARIANT_SYMBOL_NAME = 5;

  private final java.util.Currency currency;
  private Currency(java.util.Currency currency) { super("currency", currency.getCurrencyCode()); this.currency = currency; }
  public static Currency getInstance(String code) { return new Currency(java.util.Currency.getInstance(code.toUpperCase(Locale.ROOT))); }
  public static Currency getInstance(Locale locale) { java.util.Currency c = java.util.Currency.getInstance(locale); return c == null ? null : new Currency(c); }
  public static Currency getInstance(ULocale locale) { return getInstance(locale.toLocale()); }
  public static Set<Currency> getAvailableCurrencies() {
    Set<Currency> all = new HashSet<>();
    for (java.util.Currency c : java.util.Currency.getAvailableCurrencies()) all.add(new Currency(c));
    return all;
  }
  public String getCurrencyCode() { return currency.getCurrencyCode(); }
  public int getNumericCode() { return currency.getNumericCode(); }
  public String getSymbol() { return currency.getSymbol(); }
  public String getSymbol(Locale locale) { return currency.getSymbol(locale); }
  public String getSymbol(ULocale locale) { return currency.getSymbol(locale.toLocale()); }
  public String getDisplayName() { return currency.getDisplayName(); }
  public String getDisplayName(Locale locale) { return currency.getDisplayName(locale); }
  public String getName(ULocale locale, int style, boolean[] choice) { return getName(locale.toLocale(), style, choice); }
  public String getName(Locale locale, int style, boolean[] choice) {
    if (choice != null) choice[0] = false;
    if (style == LONG_NAME) return currency.getDisplayName(locale);
    if (style == SYMBOL_NAME) return currency.getSymbol(locale);
    throw new UnsupportedOperationException("android.icu.util.Currency.getName style " + style);
  }
  public int getDefaultFractionDigits() { return currency.getDefaultFractionDigits(); }
  @Override public String toString() { return currency.toString(); }
}
