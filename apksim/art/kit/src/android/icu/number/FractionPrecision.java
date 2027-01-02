package android.icu.number;

import java.math.BigDecimal;
import java.math.RoundingMode;

/** A number of digits after the point. */
public class FractionPrecision extends Precision {
  private final int min, max;
  FractionPrecision(int min, int max) { this.min = min; this.max = max; }
  @Override BigDecimal round(BigDecimal n, RoundingMode mode) { return fraction(n, min, max, mode); }

  /** Shows more digits than this where the number has fewer significant ones. */
  public Precision withMinDigits(int digits) {
    if (digits < 1 || digits > 999) throw new IllegalArgumentException("Significant digits must be between 1 and 999 (inclusive)");
    return new Precision() {
      @Override BigDecimal round(BigDecimal n, RoundingMode mode) {
        int integers = n.signum() == 0 ? 1 : n.precision() - n.scale();
        return fraction(n, min, max < 0 ? -1 : Math.max(max, digits - integers), mode);
      }
    };
  }
  /** Shows fewer digits than this where the number would have more significant ones. */
  public Precision withMaxDigits(int digits) {
    if (digits < 1 || digits > 999) throw new IllegalArgumentException("Significant digits must be between 1 and 999 (inclusive)");
    return new Precision() {
      @Override BigDecimal round(BigDecimal n, RoundingMode mode) {
        int integers = n.signum() == 0 ? 1 : n.precision() - n.scale(), most = digits - integers;
        if (max >= 0 && max <= most) return fraction(n, min, max, mode);
        return fraction(significant(n, 1, digits, mode), min, -1, mode);
      }
    };
  }
}
