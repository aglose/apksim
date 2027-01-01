package android.icu.util;

/** An amount of a unit. */
public class Measure {
  private final Number number;
  private final MeasureUnit unit;
  public Measure(Number number, MeasureUnit unit) {
    if (number == null || unit == null) throw new NullPointerException("Number and MeasureUnit must not be null");
    this.number = number;
    this.unit = unit;
  }
  public Number getNumber() { return number; }
  public MeasureUnit getUnit() { return unit; }
  @Override public boolean equals(Object o) {
    return o instanceof Measure && unit.equals(((Measure) o).unit) && (number.equals(((Measure) o).number) || number.doubleValue() == ((Measure) o).number.doubleValue());
  }
  @Override public int hashCode() { return 31 * Double.valueOf(number.doubleValue()).hashCode() + unit.hashCode(); }
  @Override public String toString() { return number + " " + unit; }
}
