package android.util;

public final class Rational extends Number implements Comparable<Rational> {
  public static final Rational NaN = new Rational(0, 0), POSITIVE_INFINITY = new Rational(1, 0),
      NEGATIVE_INFINITY = new Rational(-1, 0), ZERO = new Rational(0, 1);
  private final int numerator, denominator;

  public Rational(int numerator, int denominator) {
    if (denominator < 0) { numerator = -numerator; denominator = -denominator; }
    if (denominator == 0) numerator = Integer.signum(numerator);
    else if (numerator == 0) denominator = 1;
    else {
      int a = Math.abs(numerator), b = denominator;
      while (b != 0) { int rest = a % b; a = b; b = rest; }
      numerator /= Math.abs(a);
      denominator /= Math.abs(a);
    }
    this.numerator = numerator;
    this.denominator = denominator;
  }

  public int getNumerator() { return numerator; }
  public int getDenominator() { return denominator; }
  public boolean isNaN() { return denominator == 0 && numerator == 0; }
  public boolean isInfinite() { return denominator == 0 && numerator != 0; }
  public boolean isFinite() { return denominator != 0; }
  public boolean isZero() { return denominator != 0 && numerator == 0; }
  @Override public double doubleValue() { return (double) numerator / denominator; }
  @Override public float floatValue() { return (float) numerator / denominator; }
  @Override public int intValue() { return denominator == 0 ? (int) floatValue() : numerator / denominator; }
  @Override public long longValue() { return denominator == 0 ? (long) floatValue() : numerator / denominator; }
  @Override public short shortValue() { return (short) intValue(); }
  @Override public int compareTo(Rational o) {
    if (equals(o)) return 0;
    if (isNaN()) return 1;
    if (o.isNaN()) return -1;
    if (isInfinite() || o.isInfinite()) return Double.compare(doubleValue(), o.doubleValue());
    return Long.compare((long) numerator * o.denominator, (long) o.numerator * denominator);
  }
  @Override public boolean equals(Object o) {
    return o instanceof Rational && ((Rational) o).numerator == numerator && ((Rational) o).denominator == denominator;
  }
  @Override public int hashCode() { return denominator ^ (numerator << 16 | numerator >>> 16); }
  @Override public String toString() {
    return isNaN() ? "NaN" : isInfinite() ? numerator > 0 ? "Infinity" : "-Infinity" : numerator + "/" + denominator;
  }
  public static Rational parseRational(String text) {
    if (text.equals("NaN")) return NaN;
    if (text.equals("Infinity")) return POSITIVE_INFINITY;
    if (text.equals("-Infinity")) return NEGATIVE_INFINITY;
    int at = text.indexOf(':');
    if (at < 0) at = text.indexOf('/');
    if (at < 0) throw new NumberFormatException("Invalid Rational: \"" + text + "\"");
    try { return new Rational(Integer.parseInt(text.substring(0, at)), Integer.parseInt(text.substring(at + 1))); }
    catch (NumberFormatException e) { throw new NumberFormatException("Invalid Rational: \"" + text + "\""); }
  }
}
