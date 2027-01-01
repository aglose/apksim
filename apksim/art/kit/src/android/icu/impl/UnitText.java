package android.icu.impl;

import android.icu.util.MeasureUnit;
import java.util.HashMap;
import java.util.Locale;
import java.util.Map;

/**
 * Units as text. The JDK has no unit data, so this lists English in full, and for the other languages in the Latin
 * alphabet the symbols they share. Anything else is refused by name rather than shown in the wrong language.
 */
public final class UnitText {
  public static final int NARROW = 0, SHORT = 1, FULL = 2;
  // unit: narrow | short, and its plural | full, and its plural. {0} stands for the number, which otherwise comes first.
  private static final String[] ENGLISH = {
      "celsius: {0}°C | {0}°C | degree Celsius, degrees Celsius", "fahrenheit: {0}° | {0}°F | degree Fahrenheit, degrees Fahrenheit",
      "kelvin: {0}K | K | kelvin, kelvins", "generic: {0}° | {0}° | degree, degrees",
      "nanometer: {0}nm | nm | nanometer, nanometers", "micrometer: {0}μm | μm | micrometer, micrometers",
      "millimeter: {0}mm | mm | millimeter, millimeters", "centimeter: {0}cm | cm | centimeter, centimeters",
      "decimeter: {0}dm | dm | decimeter, decimeters", "meter: {0}m | m | meter, meters", "kilometer: {0}km | km | kilometer, kilometers",
      "inch: {0}″ | in | inch, inches", "foot: {0}′ | ft | foot, feet", "yard: {0}yd | yd | yard, yards", "mile: {0}mi | mi | mile, miles",
      "nautical-mile: {0}nmi | nmi | nautical mile, nautical miles",
      "microgram: {0}μg | μg | microgram, micrograms", "milligram: {0}mg | mg | milligram, milligrams", "gram: {0}g | g | gram, grams",
      "kilogram: {0}kg | kg | kilogram, kilograms", "tonne: {0}t | t | metric ton, metric tons", "ounce: {0}oz | oz | ounce, ounces", "pound: {0}# | lb | pound, pounds",
      "stone: {0}st | st | stone, stones", "ton: {0}tn | tn | ton, tons",
      "meter-per-second: {0}m/s | m/s | meter per second, meters per second",
      "kilometer-per-hour: {0}km/h | km/h | kilometer per hour, kilometers per hour",
      "mile-per-hour: {0}mph | mph | mile per hour, miles per hour", "knot: {0}kn | kn | knot, knots", "beaufort: B{0} | B {0} | Beaufort {0}, Beaufort {0}",
      "pascal: {0}Pa | Pa | pascal, pascals", "hectopascal: {0}hPa | hPa | hectopascal, hectopascals", "kilopascal: {0}kPa | kPa | kilopascal, kilopascals",
      "bar: {0}bar | bar | bar, bars", "millibar: {0}mb | mbar | millibar, millibars", "atmosphere: {0}atm | atm | atmosphere, atmospheres",
      "inch-ofhg: {0}″ Hg | inHg | inch of mercury, inches of mercury", "millimeter-ofhg: {0}mmHg | mmHg | millimeter of mercury, millimeters of mercury",
      "pound-force-per-square-inch: {0}psi | psi | pound-force per square inch, pounds-force per square inch",
      "nanosecond: {0}ns | ns | nanosecond, nanoseconds", "microsecond: {0}μs | μs | microsecond, microseconds", "millisecond: {0}ms | ms | millisecond, milliseconds",
      "second: {0}s | sec | second, seconds", "minute: {0}m | min | minute, minutes", "hour: {0}h | hr | hour, hours", "day: {0}d | day, days | day, days",
      "week: {0}w | wk, wks | week, weeks", "month: {0}m | mth, mths | month, months", "year: {0}y | yr, yrs | year, years",
      "bit: {0}bit | bit | bit, bits", "byte: {0}B | byte | byte, bytes", "kilobit: {0}kb | kb | kilobit, kilobits", "kilobyte: {0}kB | kB | kilobyte, kilobytes",
      "megabit: {0}Mb | Mb | megabit, megabits", "megabyte: {0}MB | MB | megabyte, megabytes", "gigabit: {0}Gb | Gb | gigabit, gigabits",
      "gigabyte: {0}GB | GB | gigabyte, gigabytes", "terabit: {0}Tb | Tb | terabit, terabits", "terabyte: {0}TB | TB | terabyte, terabytes", "petabyte: {0}PB | PB | petabyte, petabytes",
      "milliliter: {0}mL | mL | milliliter, milliliters", "liter: {0}L | L | liter, liters", "gallon: {0}gal | gal | gallon, gallons", "cup: {0}c | c | cup, cups",
      "fluid-ounce: {0}fl oz | fl oz | fluid ounce, fluid ounces", "pint: {0}pt | pt | pint, pints", "quart: {0}qt | qt | quart, quarts",
      "tablespoon: {0}tbsp | tbsp | tablespoon, tablespoons", "teaspoon: {0}tsp | tsp | teaspoon, teaspoons",
      "calorie: {0}cal | cal | calorie, calories", "kilocalorie: {0}kcal | kcal | kilocalorie, kilocalories", "foodcalorie: {0}Cal | Cal | Calorie, Calories",
      "joule: {0}J | J | joule, joules", "kilojoule: {0}kJ | kJ | kilojoule, kilojoules", "kilowatt-hour: {0}kWh | kWh | kilowatt hour, kilowatt-hours",
      "watt: {0}W | W | watt, watts", "kilowatt: {0}kW | kW | kilowatt, kilowatts", "horsepower: {0}hp | hp | horsepower, horsepower",
      "degree: {0}° | deg | degree, degrees", "radian: {0}rad | rad | radian, radians", "arc-minute: {0}′ | arcmin | arcminute, arcminutes", "arc-second: {0}″ | arcsec | arcsecond, arcseconds",
      "square-meter: {0}m² | m² | square meter, square meters", "square-kilometer: {0}km² | km² | square kilometer, square kilometers", "hectare: {0}ha | ha | hectare, hectares",
      "acre: {0}ac | ac | acre, acres", "square-foot: {0}ft² | sq ft | square foot, square feet", "cubic-meter: {0}m³ | m³ | cubic meter, cubic meters",
      "hertz: {0}Hz | Hz | hertz, hertz", "kilohertz: {0}kHz | kHz | kilohertz, kilohertz", "megahertz: {0}MHz | MHz | megahertz, megahertz", "gigahertz: {0}GHz | GHz | gigahertz, gigahertz",
      "volt: {0}V | V | volt, volts", "ampere: {0}A | A | ampere, amperes", "milliampere: {0}mA | mA | milliampere, milliamperes", "ohm: {0}Ω | Ω | ohm, ohms", "lux: {0}lx | lx | lux, lux",
      "percent: {0}% | {0}% | percent, percent", "permille: {0}‰ | {0}‰ | permille, permille", "permillion: {0}ppm | ppm | part per million, parts per million",
      "microgram-per-cubic-meter: {0}μg/m³ | μg/m³ | microgram per cubic meter, micrograms per cubic meter",
      "milligram-per-cubic-meter: {0}mg/m³ | mg/m³ | milligram per cubic meter, milligrams per cubic meter"};
  // Symbols that every language in the Latin alphabet writes alike, after a space.
  private static final String SHARED = " celsius fahrenheit kelvin nanometer micrometer millimeter centimeter meter kilometer microgram milligram gram kilogram "
      + "meter-per-second pascal hectopascal kilopascal millibar millimeter-ofhg nanosecond microsecond millisecond kilowatt-hour joule kilojoule watt kilowatt "
      + "square-meter square-kilometer cubic-meter hertz kilohertz megahertz gigahertz volt ampere milliampere ohm microgram-per-cubic-meter milligram-per-cubic-meter ";
  private static final Map<String, String[]> UNITS = new HashMap<>();
  static {
    for (String line : ENGLISH) {
      int colon = line.indexOf(": ");
      String[] forms = line.substring(colon + 2).split(" \\| ");
      String[] out = new String[6];
      for (int i = 0; i < 3; i++) {
        String[] each = forms[i].split(", ");
        for (int j = 0; j < 2; j++) { String s = each[Math.min(j, each.length - 1)]; out[i * 2 + j] = s.contains("{0}") ? s : "{0} " + s; }
      }
      UNITS.put(line.substring(0, colon), out);
    }
  }

  private static UnsupportedOperationException missing(MeasureUnit unit, Locale locale) {
    return new UnsupportedOperationException("text of the unit " + unit.getSubtype() + " in " + locale.toLanguageTag());
  }

  /** The unit's pattern, with {0} for the number. */
  public static String pattern(Locale locale, MeasureUnit unit, int width, boolean one) {
    String id = unit.getSubtype(), language = locale.getLanguage();
    String[] forms = UNITS.get(id);
    if (forms != null && language.equals("en")) return forms[width * 2 + (one ? 0 : 1)];
    if (id.equals("percent") && width < FULL) return ((java.text.DecimalFormat) java.text.NumberFormat.getPercentInstance(locale)).toPattern().replaceAll("[#0,.]+", "{0}");
    if (width == FULL || locale.getScript().length() > 0 && !locale.getScript().equals("Latn") || !latin(language)) throw missing(unit, locale);
    if (id.equals("kilometer-per-hour")) {
      if ("da no nb nn".contains(language)) return "{0} km/t";
      if (language.equals("nl")) return "{0} km/u";
      if (language.equals("tr")) return "{0} km/sa";
      if ("id ms sw af".contains(language)) throw missing(unit, locale);
      return "{0} km/h";
    }
    if (forms == null || !SHARED.contains(" " + id + " ")) throw missing(unit, locale);
    String symbol = forms[2].replace("{0}", "").trim();
    return "{0} " + symbol;
  }

  private static boolean latin(String language) {
    return " de fr es it pt nl da sv nb nn no fi pl cs sk sl hr ro hu et lv lt tr is ga ca gl eu id ms vi sq af sw ".contains(" " + language + " ");
  }

  public static String write(Locale locale, MeasureUnit unit, MeasureUnit per, int width, String number, boolean one) {
    if (per == null) return pattern(locale, unit, width, one).replace("{0}", number);
    String together = unit.getSubtype() + "-per-" + per.getSubtype();
    if (UNITS.containsKey(together)) return pattern(locale, MeasureUnit.forIdentifier(together), width, one).replace("{0}", number);
    String amount = pattern(locale, unit, width, one).replace("{0}", number), below = pattern(locale, per, width == NARROW ? SHORT : width, true).replace("{0}", "").trim();
    if (width < FULL && per.getSubtype().equals("hour")) below = "h";
    if (width < FULL && per.getSubtype().equals("second")) below = "s";
    return width == FULL ? amount + " per " + below : amount + "/" + below;
  }

  /** The unit without a number, in the plural. */
  public static String name(Locale locale, MeasureUnit unit, int width) { return pattern(locale, unit, width, false).replace("{0}", "").trim(); }

  private UnitText() {}
}
