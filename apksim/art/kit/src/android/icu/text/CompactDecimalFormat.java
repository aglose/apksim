package android.icu.text;

import android.icu.util.ULocale;
import java.math.BigDecimal;
import java.math.BigInteger;
import java.math.MathContext;
import java.math.RoundingMode;
import java.text.FieldPosition;
import java.util.Locale;

/** Numbers as 1.2K or 1.2 thousand. */
public class CompactDecimalFormat extends DecimalFormat {
  public enum CompactStyle { SHORT, LONG }
  private final String tag;
  private final CompactStyle style;
  private int digits = -1; // of the fraction, once the app has said
  private CompactDecimalFormat(Locale locale, CompactStyle style) { super((java.text.DecimalFormat) java.text.NumberFormat.getInstance(locale), locale); tag = locale.toLanguageTag(); this.style = style; }
  public static CompactDecimalFormat getInstance(ULocale locale, CompactStyle style) { return new CompactDecimalFormat(locale.toLocale(), style); }
  public static CompactDecimalFormat getInstance(Locale locale, CompactStyle style) { return new CompactDecimalFormat(locale, style); }
  /** Answered by the engine from the locale data of its Java library. */
  private static native String compact(String languageTag, boolean brief, String number, int fraction);
  @Override public void setMaximumFractionDigits(int n) { super.setMaximumFractionDigits(n); digits = n; }
  private StringBuffer write(BigDecimal n, StringBuffer to) {
    int fraction = digits;
    if (areSignificantDigitsUsed()) { n = n.round(new MathContext(getMaximumSignificantDigits(), RoundingMode.HALF_EVEN)); fraction = 15; }
    else if (fraction < 0) {
      // Without an answer from the app ICU keeps two digits of small numbers, and whole ones above that.
      int integers = n.signum() == 0 ? 1 : n.precision() - n.scale(), shown = integers <= 3 ? integers : (integers - 1) % 3 + 1;
      if (shown < 2) { n = n.round(new MathContext(2, RoundingMode.HALF_EVEN)); fraction = 1; } else fraction = 0;
    }
    return to.append(compact(tag, style == CompactStyle.SHORT, n.toPlainString(), fraction));
  }
  @Override public StringBuffer format(double n, StringBuffer to, FieldPosition at) { return Double.isNaN(n) || Double.isInfinite(n) ? super.format(n, to, at) : write(BigDecimal.valueOf(n), to); }
  @Override public StringBuffer format(long n, StringBuffer to, FieldPosition at) { return write(BigDecimal.valueOf(n), to); }
  @Override public StringBuffer format(BigInteger n, StringBuffer to, FieldPosition at) { return write(new BigDecimal(n), to); }
  @Override public StringBuffer format(BigDecimal n, StringBuffer to, FieldPosition at) { return write(n, to); }
}
