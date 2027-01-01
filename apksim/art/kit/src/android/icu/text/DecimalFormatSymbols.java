package android.icu.text;

import android.icu.util.Currency;
import android.icu.util.ULocale;
import java.io.Serializable;
import java.util.Locale;

/** The signs and digits of a locale's numbers. */
public class DecimalFormatSymbols implements Cloneable, Serializable {
  java.text.DecimalFormatSymbols plain;
  private final Locale locale;
  private char plus = '+';
  public DecimalFormatSymbols() { this(Locale.getDefault()); }
  public DecimalFormatSymbols(ULocale locale) { this(locale.toLocale()); }
  public DecimalFormatSymbols(Locale locale) { this.locale = locale; plain = java.text.DecimalFormatSymbols.getInstance(locale); }
  public static DecimalFormatSymbols getInstance() { return new DecimalFormatSymbols(); }
  public static DecimalFormatSymbols getInstance(Locale locale) { return new DecimalFormatSymbols(locale); }
  public static DecimalFormatSymbols getInstance(ULocale locale) { return new DecimalFormatSymbols(locale); }
  public static DecimalFormatSymbols forNumberingSystem(Locale locale, NumberingSystem system) {
    DecimalFormatSymbols s = new DecimalFormatSymbols(locale);
    s.plain.setZeroDigit(system.getDescription().charAt(0));
    return s;
  }
  public static DecimalFormatSymbols forNumberingSystem(ULocale locale, NumberingSystem system) { return forNumberingSystem(locale.toLocale(), system); }
  public static Locale[] getAvailableLocales() { return java.text.DecimalFormatSymbols.getAvailableLocales(); }
  public char getDecimalSeparator() { return plain.getDecimalSeparator(); }
  public void setDecimalSeparator(char value) { plain.setDecimalSeparator(value); }
  public char getGroupingSeparator() { return plain.getGroupingSeparator(); }
  public void setGroupingSeparator(char value) { plain.setGroupingSeparator(value); }
  public char getMinusSign() { return plain.getMinusSign(); }
  public void setMinusSign(char value) { plain.setMinusSign(value); }
  public char getPercent() { return plain.getPercent(); }
  public void setPercent(char value) { plain.setPercent(value); }
  public char getPerMill() { return plain.getPerMill(); }
  public void setPerMill(char value) { plain.setPerMill(value); }
  public char getZeroDigit() { return plain.getZeroDigit(); }
  public void setZeroDigit(char value) { plain.setZeroDigit(value); }
  public char getPatternSeparator() { return plain.getPatternSeparator(); }
  public void setPatternSeparator(char value) { plain.setPatternSeparator(value); }
  public char getDigit() { return plain.getDigit(); }
  public void setDigit(char value) { plain.setDigit(value); }
  public String getInfinity() { return plain.getInfinity(); }
  public void setInfinity(String value) { plain.setInfinity(value); }
  public String getNaN() { return plain.getNaN(); }
  public void setNaN(String value) { plain.setNaN(value); }
  public String getCurrencySymbol() { return plain.getCurrencySymbol(); }
  public void setCurrencySymbol(String value) { plain.setCurrencySymbol(value); }
  public String getInternationalCurrencySymbol() { return plain.getInternationalCurrencySymbol(); }
  public void setInternationalCurrencySymbol(String value) { plain.setInternationalCurrencySymbol(value); }
  public String getDecimalSeparatorString() { return String.valueOf(plain.getDecimalSeparator()); }
  public String getGroupingSeparatorString() { return String.valueOf(plain.getGroupingSeparator()); }
  public String getMinusSignString() { return String.valueOf(plain.getMinusSign()); }
  public String getPercentString() { return String.valueOf(plain.getPercent()); }
  public String getPerMillString() { return String.valueOf(plain.getPerMill()); }
  public char getPlusSign() { return plus; }
  public void setPlusSign(char sign) { plus = sign; }
  public String getPlusSignString() { return String.valueOf(plus); }
  public char getMonetaryDecimalSeparator() { return plain.getMonetaryDecimalSeparator(); }
  public void setMonetaryDecimalSeparator(char c) { plain.setMonetaryDecimalSeparator(c); }
  public String getExponentSeparator() { return plain.getExponentSeparator(); }
  public void setExponentSeparator(String s) { plain.setExponentSeparator(s); }
  public char[] getDigits() { char[] all = new char[10]; for (int i = 0; i < 10; i++) all[i] = (char) (plain.getZeroDigit() + i); return all; }
  public String[] getDigitStrings() { String[] all = new String[10]; for (int i = 0; i < 10; i++) all[i] = String.valueOf((char) (plain.getZeroDigit() + i)); return all; }
  public char getSignificantDigit() { return '@'; }
  public char getPadEscape() { return '*'; }
  public Currency getCurrency() { return plain.getCurrency() == null ? null : Currency.getInstance(plain.getCurrency().getCurrencyCode()); }
  public void setCurrency(Currency currency) { plain.setCurrency(java.util.Currency.getInstance(currency.getCurrencyCode())); }
  public Locale getLocale() { return locale; }
  public ULocale getULocale() { return ULocale.forLocale(locale); }
  @Override public Object clone() {
    DecimalFormatSymbols s = new DecimalFormatSymbols(locale);
    s.plain = (java.text.DecimalFormatSymbols) plain.clone();
    s.plus = plus;
    return s;
  }
  @Override public boolean equals(Object o) { return o instanceof DecimalFormatSymbols && plain.equals(((DecimalFormatSymbols) o).plain) && plus == ((DecimalFormatSymbols) o).plus; }
  @Override public int hashCode() { return plain.hashCode(); }
}
