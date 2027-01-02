package android.icu.number;

import android.icu.util.Currency;
import java.math.BigDecimal;
import java.math.MathContext;
import java.math.RoundingMode;

/** How many digits a number is shown with. */
public abstract class Precision {
  Precision() {}
  /** The number to show. Its scale is how many digits follow the point. */
  abstract BigDecimal round(BigDecimal n, RoundingMode mode);

  static int check(int n) { if (n < 0 || n > 999) throw new IllegalArgumentException("Fraction length must be between 0 and 999 (inclusive)"); return n; }
  static BigDecimal fraction(BigDecimal n, int min, int max, RoundingMode mode) {
    if (max >= 0 && n.scale() > max) n = n.setScale(max, mode);
    n = n.signum() == 0 ? BigDecimal.ZERO : n.stripTrailingZeros();
    return n.scale() < min ? n.setScale(min) : n;
  }
  static BigDecimal significant(BigDecimal n, int min, int max, RoundingMode mode) {
    if (max > 0) n = n.round(new MathContext(max, mode));
    n = n.signum() == 0 ? BigDecimal.ZERO : n.stripTrailingZeros();
    int integers = n.signum() == 0 ? 1 : n.precision() - n.scale(), scale = Math.max(0, min - integers);
    return n.scale() < scale ? n.setScale(scale) : n;
  }
  private static final class Significant extends Precision {
    final int min, max;
    Significant(int min, int max) {
      if (min < 1 || max != -1 && max < min || max > 999) throw new IllegalArgumentException("Significant digits must be between 1 and 999 (inclusive)");
      this.min = min; this.max = max;
    }
    @Override BigDecimal round(BigDecimal n, RoundingMode mode) { return significant(n, min, max, mode); }
  }
  private static final class Step extends Precision {
    final BigDecimal by;
    Step(BigDecimal by) { if (by.signum() <= 0) throw new IllegalArgumentException("Rounding increment must be positive"); this.by = by; }
    @Override BigDecimal round(BigDecimal n, RoundingMode mode) { return n.divide(by, 0, mode).multiply(by).setScale(Math.max(0, by.scale())); }
  }

  public static Precision unlimited() { return new FractionPrecision(0, -1); }
  public static FractionPrecision integer() { return new FractionPrecision(0, 0); }
  public static FractionPrecision fixedFraction(int n) { return new FractionPrecision(check(n), n); }
  public static FractionPrecision minFraction(int n) { return new FractionPrecision(check(n), -1); }
  public static FractionPrecision maxFraction(int n) { return new FractionPrecision(0, check(n)); }
  public static FractionPrecision minMaxFraction(int min, int max) {
    if (check(min) > check(max)) throw new IllegalArgumentException("Fraction length must be between 0 and 999 (inclusive)");
    return new FractionPrecision(min, max);
  }
  public static Precision fixedSignificantDigits(int n) { return new Significant(n, n); }
  public static Precision minSignificantDigits(int n) { return new Significant(n, -1); }
  public static Precision maxSignificantDigits(int n) { return new Significant(1, n); }
  public static Precision minMaxSignificantDigits(int min, int max) { return new Significant(min, max); }
  public static Precision increment(BigDecimal step) { return new Step(step); }
  static Precision money(Currency c) { return fixedFraction(Math.max(0, c.getDefaultFractionDigits())); }
}
