package android.icu.util;

import java.io.Serializable;

/** A unit of measure, by kind and name. */
public class MeasureUnit implements Serializable {
  private final String type, subtype;
  MeasureUnit(String type, String subtype) { this.type = type; this.subtype = subtype; }
  public static final MeasureUnit BIT = new MeasureUnit("digital", "bit");
  public static final MeasureUnit BYTE = new MeasureUnit("digital", "byte");
  public static final MeasureUnit KILOBIT = new MeasureUnit("digital", "kilobit");
  public static final MeasureUnit KILOBYTE = new MeasureUnit("digital", "kilobyte");
  public static final MeasureUnit MEGABIT = new MeasureUnit("digital", "megabit");
  public static final MeasureUnit MEGABYTE = new MeasureUnit("digital", "megabyte");
  public static final MeasureUnit GIGABIT = new MeasureUnit("digital", "gigabit");
  public static final MeasureUnit GIGABYTE = new MeasureUnit("digital", "gigabyte");
  public static final MeasureUnit TERABIT = new MeasureUnit("digital", "terabit");
  public static final MeasureUnit TERABYTE = new MeasureUnit("digital", "terabyte");
  public static final MeasureUnit PETABYTE = new MeasureUnit("digital", "petabyte");
  public static final MeasureUnit MICROSECOND = new MeasureUnit("duration", "microsecond");
  public static final MeasureUnit MILLISECOND = new MeasureUnit("duration", "millisecond");
  public static final MeasureUnit NANOSECOND = new MeasureUnit("duration", "nanosecond");
  public static final MeasureUnit MILLIMETER = new MeasureUnit("length", "millimeter");
  public static final MeasureUnit CENTIMETER = new MeasureUnit("length", "centimeter");
  public static final MeasureUnit DECIMETER = new MeasureUnit("length", "decimeter");
  public static final MeasureUnit METER = new MeasureUnit("length", "meter");
  public static final MeasureUnit KILOMETER = new MeasureUnit("length", "kilometer");
  public static final MeasureUnit INCH = new MeasureUnit("length", "inch");
  public static final MeasureUnit FOOT = new MeasureUnit("length", "foot");
  public static final MeasureUnit YARD = new MeasureUnit("length", "yard");
  public static final MeasureUnit MILE = new MeasureUnit("length", "mile");
  public static final MeasureUnit NAUTICAL_MILE = new MeasureUnit("length", "nautical-mile");
  public static final MeasureUnit MILLIGRAM = new MeasureUnit("mass", "milligram");
  public static final MeasureUnit GRAM = new MeasureUnit("mass", "gram");
  public static final MeasureUnit KILOGRAM = new MeasureUnit("mass", "kilogram");
  public static final MeasureUnit OUNCE = new MeasureUnit("mass", "ounce");
  public static final MeasureUnit POUND = new MeasureUnit("mass", "pound");
  public static final MeasureUnit STONE = new MeasureUnit("mass", "stone");
  public static final MeasureUnit TON = new MeasureUnit("mass", "ton");
  public static final MeasureUnit CELSIUS = new MeasureUnit("temperature", "celsius");
  public static final MeasureUnit FAHRENHEIT = new MeasureUnit("temperature", "fahrenheit");
  public static final MeasureUnit KELVIN = new MeasureUnit("temperature", "kelvin");
  public static final MeasureUnit GENERIC_TEMPERATURE = new MeasureUnit("temperature", "generic");
  public static final MeasureUnit METER_PER_SECOND = new MeasureUnit("speed", "meter-per-second");
  public static final MeasureUnit KILOMETER_PER_HOUR = new MeasureUnit("speed", "kilometer-per-hour");
  public static final MeasureUnit MILE_PER_HOUR = new MeasureUnit("speed", "mile-per-hour");
  public static final MeasureUnit KNOT = new MeasureUnit("speed", "knot");
  public static final MeasureUnit MILLILITER = new MeasureUnit("volume", "milliliter");
  public static final MeasureUnit LITER = new MeasureUnit("volume", "liter");
  public static final MeasureUnit GALLON = new MeasureUnit("volume", "gallon");
  public static final MeasureUnit CUP = new MeasureUnit("volume", "cup");
  public static final MeasureUnit FLUID_OUNCE = new MeasureUnit("volume", "fluid-ounce");
  public static final MeasureUnit PINT = new MeasureUnit("volume", "pint");
  public static final MeasureUnit QUART = new MeasureUnit("volume", "quart");
  public static final MeasureUnit TABLESPOON = new MeasureUnit("volume", "tablespoon");
  public static final MeasureUnit TEASPOON = new MeasureUnit("volume", "teaspoon");
  public static final MeasureUnit HECTOPASCAL = new MeasureUnit("pressure", "hectopascal");
  public static final MeasureUnit MILLIBAR = new MeasureUnit("pressure", "millibar");
  public static final MeasureUnit INCH_HG = new MeasureUnit("pressure", "inch-ofhg");
  public static final MeasureUnit MILLIMETER_OF_MERCURY = new MeasureUnit("pressure", "millimeter-ofhg");
  public static final MeasureUnit POUND_PER_SQUARE_INCH = new MeasureUnit("pressure", "pound-force-per-square-inch");
  public static final MeasureUnit ATMOSPHERE = new MeasureUnit("pressure", "atmosphere");
  public static final MeasureUnit CALORIE = new MeasureUnit("energy", "calorie");
  public static final MeasureUnit KILOCALORIE = new MeasureUnit("energy", "kilocalorie");
  public static final MeasureUnit FOODCALORIE = new MeasureUnit("energy", "foodcalorie");
  public static final MeasureUnit JOULE = new MeasureUnit("energy", "joule");
  public static final MeasureUnit KILOJOULE = new MeasureUnit("energy", "kilojoule");
  public static final MeasureUnit KILOWATT_HOUR = new MeasureUnit("energy", "kilowatt-hour");
  public static final MeasureUnit WATT = new MeasureUnit("power", "watt");
  public static final MeasureUnit KILOWATT = new MeasureUnit("power", "kilowatt");
  public static final MeasureUnit HORSEPOWER = new MeasureUnit("power", "horsepower");
  public static final MeasureUnit DEGREE = new MeasureUnit("angle", "degree");
  public static final MeasureUnit RADIAN = new MeasureUnit("angle", "radian");
  public static final MeasureUnit ARC_MINUTE = new MeasureUnit("angle", "arc-minute");
  public static final MeasureUnit ARC_SECOND = new MeasureUnit("angle", "arc-second");
  public static final TimeUnit SECOND = new TimeUnit("second");
  public static final TimeUnit MINUTE = new TimeUnit("minute");
  public static final TimeUnit HOUR = new TimeUnit("hour");
  public static final TimeUnit DAY = new TimeUnit("day");
  public static final TimeUnit WEEK = new TimeUnit("week");
  public static final TimeUnit MONTH = new TimeUnit("month");
  public static final TimeUnit YEAR = new TimeUnit("year");
  public static final MeasureUnit PERCENT = new MeasureUnit("concentr", "percent");
  public static final MeasureUnit PERMILLE = new MeasureUnit("concentr", "permille");
  public static final MeasureUnit PART_PER_MILLION = new MeasureUnit("concentr", "permillion");
  public static final MeasureUnit NANOMETER = new MeasureUnit("length", "nanometer");
  public static final MeasureUnit MICROMETER = new MeasureUnit("length", "micrometer");
  public static final MeasureUnit MICROGRAM = new MeasureUnit("mass", "microgram");
  public static final MeasureUnit METRIC_TON = new MeasureUnit("mass", "tonne");
  public static final MeasureUnit PASCAL = new MeasureUnit("pressure", "pascal");
  public static final MeasureUnit KILOPASCAL = new MeasureUnit("pressure", "kilopascal");
  public static final MeasureUnit BAR = new MeasureUnit("pressure", "bar");
  public static final MeasureUnit SQUARE_METER = new MeasureUnit("area", "square-meter");
  public static final MeasureUnit SQUARE_KILOMETER = new MeasureUnit("area", "square-kilometer");
  public static final MeasureUnit SQUARE_FOOT = new MeasureUnit("area", "square-foot");
  public static final MeasureUnit HECTARE = new MeasureUnit("area", "hectare");
  public static final MeasureUnit ACRE = new MeasureUnit("area", "acre");
  public static final MeasureUnit CUBIC_METER = new MeasureUnit("volume", "cubic-meter");
  public static final MeasureUnit HERTZ = new MeasureUnit("frequency", "hertz");
  public static final MeasureUnit KILOHERTZ = new MeasureUnit("frequency", "kilohertz");
  public static final MeasureUnit MEGAHERTZ = new MeasureUnit("frequency", "megahertz");
  public static final MeasureUnit GIGAHERTZ = new MeasureUnit("frequency", "gigahertz");
  public static final MeasureUnit VOLT = new MeasureUnit("electric", "volt");
  public static final MeasureUnit AMPERE = new MeasureUnit("electric", "ampere");
  public static final MeasureUnit MILLIAMPERE = new MeasureUnit("electric", "milliampere");
  public static final MeasureUnit OHM = new MeasureUnit("electric", "ohm");
  public static final MeasureUnit LUX = new MeasureUnit("light", "lux");

  private static java.util.Map<String, MeasureUnit> known;
  private static synchronized java.util.Map<String, MeasureUnit> known() {
    if (known != null) return known;
    java.util.Map<String, MeasureUnit> all = new java.util.HashMap<>();
    try {
      for (java.lang.reflect.Field f : MeasureUnit.class.getFields()) if (MeasureUnit.class.isAssignableFrom(f.getType())) {
        MeasureUnit unit = (MeasureUnit) f.get(null);
        all.put(unit.subtype, unit);
      }
    } catch (IllegalAccessException impossible) { throw new AssertionError(impossible); }
    all.put("beaufort", new MeasureUnit("speed", "beaufort"));
    return known = all;
  }
  /** Units this library knows, and those made of them with -per-. */
  public static MeasureUnit forIdentifier(String id) {
    MeasureUnit unit = known().get(id);
    if (unit != null) return unit;
    int per = id.indexOf("-per-");
    if (per < 0) throw new UnsupportedOperationException("android.icu.util.MeasureUnit.forIdentifier " + id);
    if (!id.substring(per).equals("-per-cubic-meter")) { forIdentifier(id.substring(0, per)); forIdentifier(id.substring(per + 5)); }
    return new MeasureUnit("none", id);
  }
  public static java.util.Set<String> getAvailableTypes() {
    java.util.Set<String> out = new java.util.HashSet<>();
    for (MeasureUnit unit : known().values()) out.add(unit.type);
    return out;
  }
  public static java.util.Set<MeasureUnit> getAvailable(String type) {
    java.util.Set<MeasureUnit> out = new java.util.HashSet<>();
    for (MeasureUnit unit : known().values()) if (unit.type.equals(type)) out.add(unit);
    return out;
  }
  public static java.util.Set<MeasureUnit> getAvailable() { return new java.util.HashSet<>(known().values()); }
  public String getType() { return type; }
  public String getSubtype() { return subtype; }
  public String getIdentifier() { return subtype; }
  @Override public int hashCode() { return 31 * type.hashCode() + subtype.hashCode(); }
  @Override public boolean equals(Object o) { return o instanceof MeasureUnit && type.equals(((MeasureUnit) o).type) && subtype.equals(((MeasureUnit) o).subtype); }
  @Override public String toString() { return type + "-" + subtype; }
}
