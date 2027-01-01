package android.icu.number;

/** How many digits stand before the point. */
public class IntegerWidth {
  final int min, max;
  private IntegerWidth(int min, int max) { this.min = min; this.max = max; }
  public static IntegerWidth zeroFillTo(int n) { return new IntegerWidth(check(n), -1); }
  public IntegerWidth truncateAt(int n) {
    if (n != -1 && check(n) < min) throw new IllegalArgumentException("Integer digits must be at least " + min);
    return new IntegerWidth(min, n);
  }
  private static int check(int n) { if (n < 0 || n > 999) throw new IllegalArgumentException("Integer digits must be between 0 and 999 (inclusive)"); return n; }
}
