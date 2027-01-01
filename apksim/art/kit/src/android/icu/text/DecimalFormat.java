package android.icu.text;

import android.icu.util.Currency;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.math.MathContext;
import java.math.RoundingMode;
import java.text.FieldPosition;
import java.text.ParsePosition;
import java.util.Locale;

/** A number format by pattern. The library writes the digits. Significant digits and a constant sign are ICU's. */
public class DecimalFormat extends NumberFormat {
  private java.text.DecimalFormat plain;
  private DecimalFormatSymbols symbols;
  private int minSignificant = 1, maxSignificant = 6;
  private boolean significant, sign;

  public DecimalFormat() { this(new java.text.DecimalFormat(), Locale.getDefault()); }
  public DecimalFormat(String pattern) { this(pattern, new DecimalFormatSymbols()); }
  public DecimalFormat(String pattern, DecimalFormatSymbols symbols) {
    this.symbols = (DecimalFormatSymbols) symbols.clone();
    applyPattern(pattern);
  }
  DecimalFormat(java.text.DecimalFormat plain, Locale locale) { this.plain = plain; symbols = new DecimalFormatSymbols(locale); symbols.plain = plain.getDecimalFormatSymbols(); even(); }
  private void even() { plain.setRoundingMode(RoundingMode.HALF_EVEN); }

  public void applyPattern(String pattern) {
    if (pattern.indexOf('@') >= 0) { // @@# asks for two or three significant digits
      int from = pattern.indexOf('@'), min = 0, max = 0;
      for (int i = from; i < pattern.length() && (pattern.charAt(i) == '@' || pattern.charAt(i) == '#'); i++) { max++; if (pattern.charAt(i) == '@') min++; }
      significant = true;
      minSignificant = min;
      maxSignificant = max;
      pattern = pattern.replaceFirst("@#*", "0").replace("@", "");
    }
    if (pattern.indexOf('*') >= 0) throw new UnsupportedOperationException("android.icu.text.DecimalFormat padding");
    if (plain == null) plain = new java.text.DecimalFormat(pattern, symbols.plain); else plain.applyPattern(pattern);
    even();
  }
  public String toPattern() { return plain.toPattern(); }
  public DecimalFormatSymbols getDecimalFormatSymbols() { return (DecimalFormatSymbols) symbols.clone(); }
  public void setDecimalFormatSymbols(DecimalFormatSymbols s) { symbols = (DecimalFormatSymbols) s.clone(); plain.setDecimalFormatSymbols(symbols.plain); }

  private java.text.DecimalFormat rounded(BigDecimal n) {
    java.text.DecimalFormat f = plain;
    if (significant) {
      int integers = n.signum() == 0 ? 1 : n.precision() - n.scale(), wanted = Math.max(0, minSignificant - integers);
      f = (java.text.DecimalFormat) plain.clone();
      f.setMaximumFractionDigits(Math.max(wanted, Math.max(0, n.stripTrailingZeros().scale())));
      f.setMinimumFractionDigits(wanted);
    }
    return f;
  }
  private BigDecimal cut(BigDecimal n) { return significant ? n.round(new MathContext(maxSignificant, plain.getRoundingMode())) : n; }
  private StringBuffer write(BigDecimal n, StringBuffer to, FieldPosition at) {
    n = cut(n);
    if (sign && n.signum() >= 0) to.append(symbols.getPlusSign());
    return rounded(n).format(n, to, at);
  }
  @Override public java.text.AttributedCharacterIterator formatToCharacterIterator(Object o) {
    if (!(o instanceof Number)) throw new IllegalArgumentException("Cannot format given Object as a Number");
    boolean odd = (o instanceof Double || o instanceof Float) && (Double.isNaN(((Number) o).doubleValue()) || Double.isInfinite(((Number) o).doubleValue()));
    BigDecimal n = odd ? null : cut(o instanceof BigDecimal ? (BigDecimal) o : new BigDecimal(o.toString()));
    java.text.AttributedCharacterIterator runs = odd ? plain.formatToCharacterIterator(o) : rounded(n).formatToCharacterIterator(n);
    boolean plus = sign && !odd && n.signum() >= 0;
    java.text.AttributedCharacterIterator out = named(runs, format(o, new StringBuffer(), new FieldPosition(0)).toString(), plus ? 1 : 0, Field::of);
    return out;
  }
  @Override public StringBuffer format(double n, StringBuffer to, FieldPosition at) {
    if (Double.isNaN(n) || Double.isInfinite(n) || !significant && !sign) return plain.format(n, to, at);
    return write(BigDecimal.valueOf(n), to, at);
  }
  @Override public StringBuffer format(long n, StringBuffer to, FieldPosition at) { return significant || sign ? write(BigDecimal.valueOf(n), to, at) : plain.format(n, to, at); }
  @Override public StringBuffer format(BigInteger n, StringBuffer to, FieldPosition at) { return write(new BigDecimal(n), to, at); }
  @Override public StringBuffer format(BigDecimal n, StringBuffer to, FieldPosition at) { return write(n, to, at); }
  @Override public Number parse(String text, ParsePosition at) { return plain.parse(text, at); }

  @Override public int getMaximumFractionDigits() { return plain.getMaximumFractionDigits(); }
  @Override public void setMaximumFractionDigits(int n) { plain.setMaximumFractionDigits(n); }
  @Override public int getMinimumFractionDigits() { return plain.getMinimumFractionDigits(); }
  @Override public void setMinimumFractionDigits(int n) { plain.setMinimumFractionDigits(n); }
  @Override public int getMaximumIntegerDigits() { return plain.getMaximumIntegerDigits(); }
  @Override public void setMaximumIntegerDigits(int n) { plain.setMaximumIntegerDigits(n); }
  @Override public int getMinimumIntegerDigits() { return plain.getMinimumIntegerDigits(); }
  @Override public void setMinimumIntegerDigits(int n) { plain.setMinimumIntegerDigits(n); }
  @Override public boolean isGroupingUsed() { return plain.isGroupingUsed(); }
  @Override public void setGroupingUsed(boolean on) { plain.setGroupingUsed(on); }
  @Override public boolean isParseIntegerOnly() { return plain.isParseIntegerOnly(); }
  @Override public void setParseIntegerOnly(boolean on) { plain.setParseIntegerOnly(on); }
  public String getPositivePrefix() { return plain.getPositivePrefix(); }
  public void setPositivePrefix(String s) { plain.setPositivePrefix(s); }
  public String getPositiveSuffix() { return plain.getPositiveSuffix(); }
  public void setPositiveSuffix(String s) { plain.setPositiveSuffix(s); }
  public String getNegativePrefix() { return plain.getNegativePrefix(); }
  public void setNegativePrefix(String s) { plain.setNegativePrefix(s); }
  public String getNegativeSuffix() { return plain.getNegativeSuffix(); }
  public void setNegativeSuffix(String s) { plain.setNegativeSuffix(s); }
  public int getMultiplier() { return plain.getMultiplier(); }
  public void setMultiplier(int n) { plain.setMultiplier(n); }
  public int getGroupingSize() { return plain.getGroupingSize(); }
  public void setGroupingSize(int n) { plain.setGroupingSize(n); }
  public boolean isDecimalSeparatorAlwaysShown() { return plain.isDecimalSeparatorAlwaysShown(); }
  public void setDecimalSeparatorAlwaysShown(boolean on) { plain.setDecimalSeparatorAlwaysShown(on); }
  public boolean isParseBigDecimal() { return plain.isParseBigDecimal(); }
  public void setParseBigDecimal(boolean on) { plain.setParseBigDecimal(on); }
  public boolean areSignificantDigitsUsed() { return significant; }
  public void setSignificantDigitsUsed(boolean used) { significant = used; }
  public int getMinimumSignificantDigits() { return minSignificant; }
  public int getMaximumSignificantDigits() { return maxSignificant; }
  public void setMinimumSignificantDigits(int n) { minSignificant = Math.max(1, n); maxSignificant = Math.max(maxSignificant, minSignificant); significant = true; }
  public void setMaximumSignificantDigits(int n) { maxSignificant = Math.max(1, n); minSignificant = Math.min(minSignificant, maxSignificant); significant = true; }
  public boolean isSignAlwaysShown() { return sign; }
  public void setSignAlwaysShown(boolean on) { sign = on; }
  @Override public Currency getCurrency() { return plain.getCurrency() == null ? null : Currency.getInstance(plain.getCurrency().getCurrencyCode()); }
  @Override public void setCurrency(Currency c) {
    if (c == null) return;
    java.util.Currency own = java.util.Currency.getInstance(c.getCurrencyCode());
    boolean money = plain.toPattern().indexOf('\u00a4') >= 0;
    plain.setCurrency(own);
    symbols.plain.setCurrency(own);
    symbols.setCurrencySymbol(own.getSymbol(symbols.getLocale()));
    plain.setDecimalFormatSymbols(symbols.plain);
    if (money && own.getDefaultFractionDigits() >= 0) { plain.setMaximumFractionDigits(own.getDefaultFractionDigits()); plain.setMinimumFractionDigits(own.getDefaultFractionDigits()); }
  }
  @Override public int getRoundingMode() { return plain.getRoundingMode().ordinal(); }
  @Override public void setRoundingMode(int mode) { plain.setRoundingMode(RoundingMode.valueOf(mode)); }
  @Override public Object clone() {
    DecimalFormat f = (DecimalFormat) super.clone();
    f.plain = (java.text.DecimalFormat) plain.clone();
    f.symbols = (DecimalFormatSymbols) symbols.clone();
    return f;
  }
  @Override public boolean equals(Object o) {
    return o instanceof DecimalFormat && plain.equals(((DecimalFormat) o).plain) && significant == ((DecimalFormat) o).significant && sign == ((DecimalFormat) o).sign
        && minSignificant == ((DecimalFormat) o).minSignificant && maxSignificant == ((DecimalFormat) o).maxSignificant;
  }
  @Override public int hashCode() { return plain.hashCode(); }
}
