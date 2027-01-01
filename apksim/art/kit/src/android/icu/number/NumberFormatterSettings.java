package android.icu.number;

import android.icu.text.DecimalFormatSymbols;
import android.icu.util.MeasureUnit;
import java.math.RoundingMode;

/** What a number format was asked for. Every call answers a new format. */
public abstract class NumberFormatterSettings<T extends NumberFormatterSettings<?>> implements Cloneable {
  Notation notation = Notation.simple();
  MeasureUnit unit, per;
  Precision precision;
  RoundingMode rounding = RoundingMode.HALF_EVEN;
  NumberFormatter.GroupingStrategy grouping = NumberFormatter.GroupingStrategy.AUTO;
  IntegerWidth integers = IntegerWidth.zeroFillTo(1);
  DecimalFormatSymbols symbols;
  NumberFormatter.UnitWidth width = NumberFormatter.UnitWidth.SHORT;
  NumberFormatter.SignDisplay sign = NumberFormatter.SignDisplay.AUTO;
  NumberFormatter.DecimalSeparatorDisplay separator = NumberFormatter.DecimalSeparatorDisplay.AUTO;
  Scale scale = Scale.none();
  String usage;

  NumberFormatterSettings() {}
  void copy(NumberFormatterSettings<?> o) {
    notation = o.notation; unit = o.unit; per = o.per; precision = o.precision; rounding = o.rounding; grouping = o.grouping; integers = o.integers;
    symbols = o.symbols; width = o.width; sign = o.sign; separator = o.separator; scale = o.scale; usage = o.usage;
  }
  @SuppressWarnings("unchecked") private T next() {
    try { return (T) super.clone(); } catch (CloneNotSupportedException impossible) { throw new AssertionError(impossible); }
  }
  public T notation(Notation v) { T n = next(); n.notation = v; return n; }
  public T unit(MeasureUnit v) { T n = next(); n.unit = v; return n; }
  public T perUnit(MeasureUnit v) { T n = next(); n.per = v; return n; }
  public T precision(Precision v) { T n = next(); n.precision = v; return n; }
  public T roundingMode(RoundingMode v) { T n = next(); n.rounding = v; return n; }
  public T grouping(NumberFormatter.GroupingStrategy v) { T n = next(); n.grouping = v; return n; }
  public T integerWidth(IntegerWidth v) { T n = next(); n.integers = v; return n; }
  public T symbols(DecimalFormatSymbols v) { T n = next(); n.symbols = (DecimalFormatSymbols) v.clone(); return n; }
  public T unitWidth(NumberFormatter.UnitWidth v) { T n = next(); n.width = v; return n; }
  public T sign(NumberFormatter.SignDisplay v) { T n = next(); n.sign = v; return n; }
  public T decimal(NumberFormatter.DecimalSeparatorDisplay v) { T n = next(); n.separator = v; return n; }
  public T scale(Scale v) { T n = next(); n.scale = v; return n; }
  public T usage(String v) {
    if (v != null && v.isEmpty()) throw new IllegalArgumentException("Input usage string is empty");
    T n = next(); n.usage = v; return n;
  }
}
