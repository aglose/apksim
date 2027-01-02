package android.icu.number;

import java.math.BigDecimal;

/** What a number is multiplied by before it is shown. */
public class Scale {
  final BigDecimal by;
  private Scale(BigDecimal by) { this.by = by; }
  public static Scale none() { return new Scale(BigDecimal.ONE); }
  public static Scale powerOfTen(int n) { return new Scale(BigDecimal.ONE.scaleByPowerOfTen(n)); }
  public static Scale byBigDecimal(BigDecimal n) { return new Scale(n); }
  public static Scale byDouble(double n) { return new Scale(BigDecimal.valueOf(n)); }
  public static Scale byDoubleAndPowerOfTen(double n, int power) { return new Scale(BigDecimal.valueOf(n).scaleByPowerOfTen(power)); }
}
