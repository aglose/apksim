#!/usr/bin/env python3
"""Writes sdk/include/Foundation/NSUnit.h and Units.inc: the units Foundation names, with their symbols, factors to the base
unit (the first one named "base") and CLDR names. The factors are those the public documentation of each class lists."""
import pathlib

HERE = pathlib.Path(__file__).resolve().parent
SDK = HERE.parents[3] / "sdk/include/Foundation"
K = {"tera": ("T", 1e12), "giga": ("G", 1e9), "mega": ("M", 1e6), "kilo": ("k", 1e3), "": ("", 1), "milli": ("m", 1e-3),
     "micro": ("µ", 1e-6), "nano": ("n", 1e-9), "pico": ("p", 1e-12), "femto": ("f", 1e-15)}


def si(prefixes, name, symbol, cldr=None):
    """name with each prefix; cldr: the CLDR name of the unprefixed unit, for the prefixes CLDR has."""
    have = cldr[1] if cldr else ()
    return [(p + name if not p or name != name.lower() else p + name, K[p][0] + symbol, K[p][1], f"{p}{cldr[0]}" if p in have else None)
            for p in prefixes]


CLASSES = {  # class: (base unit, [(name, symbol, factor[, constant], CLDR name)])
    "Acceleration": ("metersPerSecondSquared", [("metersPerSecondSquared", "m/s²", 1, "meter-per-square-second"), ("gravity", "g", 9.81, "g-force")]),
    "Angle": ("degrees", [("degrees", "°", 1, "degree"), ("arcMinutes", "ʹ", 0.016667, "arc-minute"), ("arcSeconds", "ʺ", 0.00027778, "arc-second"),
                          ("radians", "rad", 57.2958, "radian"), ("gradians", "grad", 0.9, None), ("revolutions", "rev", 360, "revolution")]),
    "Area": ("squareMeters", [
        ("squareMegameters", "Mm²", 1e12, None), ("squareKilometers", "km²", 1e6, "square-kilometer"), ("squareMeters", "m²", 1, "square-meter"),
        ("squareCentimeters", "cm²", 1e-4, "square-centimeter"), ("squareMillimeters", "mm²", 1e-6, None), ("squareMicrometers", "µm²", 1e-12, None),
        ("squareNanometers", "nm²", 1e-18, None), ("squareInches", "in²", 0.00064516, "square-inch"), ("squareFeet", "ft²", 0.092903, "square-foot"),
        ("squareYards", "yd²", 0.836127, "square-yard"), ("squareMiles", "mi²", 2.59e6, "square-mile"), ("acres", "ac", 4046.86, "acre"),
        ("ares", "a", 100, None), ("hectares", "ha", 10000, "hectare")]),
    "ConcentrationMass": ("gramsPerLiter", [("gramsPerLiter", "g/L", 1, None), ("milligramsPerDeciliter", "mg/dL", 0.01, "milligram-ofglucose-per-deciliter")]),
    "Dispersion": ("partsPerMillion", [("partsPerMillion", "ppm", 1, "permillion")]),
    "Duration": ("seconds", [("hours", "hr", 3600, "hour"), ("minutes", "min", 60, "minute"), ("seconds", "s", 1, "second"),
                             ("milliseconds", "ms", 1e-3, "millisecond"), ("microseconds", "µs", 1e-6, "microsecond"),
                             ("nanoseconds", "ns", 1e-9, "nanosecond"), ("picoseconds", "ps", 1e-12, None)]),
    "ElectricCharge": ("coulombs", [("coulombs", "C", 1, None), ("megaampereHours", "MAh", 3.6e9, None), ("kiloampereHours", "kAh", 3.6e6, None),
                                    ("ampereHours", "Ah", 3600, None), ("milliampereHours", "mAh", 3.6, None), ("microampereHours", "µAh", 0.0036, None)]),
    "ElectricCurrent": ("amperes", si(("mega", "kilo", "", "milli", "micro"), "amperes", "A", ("ampere", ("", "milli")))),
    "ElectricPotentialDifference": ("volts", si(("mega", "kilo", "", "milli", "micro"), "volts", "V", ("volt", ("",)))),
    "ElectricResistance": ("ohms", si(("mega", "kilo", "", "milli", "micro"), "ohms", "Ω", ("ohm", ("",)))),
    "Energy": ("joules", [("kilojoules", "kJ", 1000, "kilojoule"), ("joules", "J", 1, "joule"), ("kilocalories", "kCal", 4184, "kilocalorie"),
                          ("calories", "cal", 4.184, "calorie"), ("kilowattHours", "kWh", 3.6e6, "kilowatt-hour")]),
    "Frequency": ("hertz", si(("tera", "giga", "mega", "kilo", "", "milli", "micro", "nano"), "hertz", "Hz", ("hertz", ("giga", "mega", "kilo", "")))
                  + [("framesPerSecond", "fps", 1, None)]),
    "FuelEfficiency": ("litersPer100Kilometers", [("litersPer100Kilometers", "L/100km", 1, "liter-per-100-kilometer"),
                                                  ("milesPerImperialGallon", "mpg", 282.481, "mile-per-gallon-imperial"),
                                                  ("milesPerGallon", "mpg", 235.215, "mile-per-gallon")]),
    "Illuminance": ("lux", [("lux", "lx", 1, "lux")]),
    "InformationStorage": ("bits", [("bytes", "B", 8, "byte"), ("bits", "bit", 1, "bit"), ("nibbles", "nibble", 4, None)] + [
        (f"{p}{n}", s + u, f * 1000 ** (i + 1), f"{p}{n[:-1]}" if (p, n) in {(x, "bytes") for x in ("kilo", "mega", "giga", "tera", "peta")} |
         {(x, "bits") for x in ("kilo", "mega", "giga", "tera")} else None)
        for n, u, f in (("bytes", "B", 8), ("bits", "b", 1)) for i, (p, s) in enumerate(zip(
            ("kilo", "mega", "giga", "tera", "peta", "exa", "zetta", "yotta"), "kMGTPEZY"))] + [
        (f"{p}{n}", s + "i" + u, f * 1024 ** (i + 1), None)
        for n, u, f in (("bytes", "B", 8), ("bits", "b", 1)) for i, (p, s) in enumerate(zip(
            ("kibi", "mebi", "gibi", "tebi", "pebi", "exbi", "zebi", "yobi"), "KMGTPEZY"))]),
    "Length": ("meters", [
        ("megameters", "Mm", 1e6, None), ("kilometers", "km", 1000, "kilometer"), ("hectometers", "hm", 100, None), ("decameters", "dam", 10, None),
        ("meters", "m", 1, "meter"), ("decimeters", "dm", 0.1, "decimeter"), ("centimeters", "cm", 0.01, "centimeter"),
        ("millimeters", "mm", 0.001, "millimeter"), ("micrometers", "µm", 1e-6, "micrometer"), ("nanometers", "nm", 1e-9, "nanometer"),
        ("picometers", "pm", 1e-12, "picometer"), ("inches", "in", 0.0254, "inch"), ("feet", "ft", 0.3048, "foot"), ("yards", "yd", 0.9144, "yard"),
        ("miles", "mi", 1609.34, "mile"), ("scandinavianMiles", "smi", 10000, "mile-scandinavian"), ("lightyears", "ly", 9.461e15, "light-year"),
        ("nauticalMiles", "NM", 1852, "nautical-mile"), ("fathoms", "ftm", 1.8288, "fathom"), ("furlongs", "fur", 201.168, "furlong"),
        ("astronomicalUnits", "ua", 1.496e11, "astronomical-unit"), ("parsecs", "pc", 3.086e16, "parsec")]),
    "Mass": ("kilograms", [
        ("kilograms", "kg", 1, "kilogram"), ("grams", "g", 0.001, "gram"), ("decigrams", "dg", 1e-4, None), ("centigrams", "cg", 1e-5, None),
        ("milligrams", "mg", 1e-6, "milligram"), ("micrograms", "µg", 1e-9, "microgram"), ("nanograms", "ng", 1e-12, None),
        ("picograms", "pg", 1e-15, None), ("ounces", "oz", 0.0283495, "ounce"), ("poundsMass", "lb", 0.453592, "pound"),
        ("stones", "st", 0.157473, "stone"), ("metricTons", "t", 1000, "tonne"), ("shortTons", "ton", 907.185, "ton"),
        ("carats", "ct", 0.0002, "carat"), ("ouncesTroy", "oz t", 0.03110348, "ounce-troy"), ("slugs", "slug", 14.5939, None)]),
    "Power": ("watts", si(("tera", "giga", "mega", "kilo", "", "milli", "micro", "nano", "pico", "femto"), "watts", "W",
                          ("watt", ("giga", "mega", "kilo", "", "milli"))) + [("horsepower", "hp", 745.7, "horsepower")]),
    "Pressure": ("newtonsPerMetersSquared", [
        ("newtonsPerMetersSquared", "N/m²", 1, None), ("gigapascals", "GPa", 1e9, None), ("megapascals", "MPa", 1e6, "megapascal"),
        ("kilopascals", "kPa", 1000, "kilopascal"), ("hectopascals", "hPa", 100, "hectopascal"), ("inchesOfMercury", "inHg", 3386.39, "inch-ofhg"),
        ("bars", "bar", 100000, "bar"), ("millibars", "mbar", 100, "millibar"), ("millimetersOfMercury", "mmHg", 133.322, "millimeter-ofhg"),
        ("poundsForcePerSquareInch", "psi", 6894.76, "pound-force-per-square-inch")]),
    "Speed": ("metersPerSecond", [("metersPerSecond", "m/s", 1, "meter-per-second"), ("kilometersPerHour", "km/h", 0.277778, "kilometer-per-hour"),
                                  ("milesPerHour", "mph", 0.44704, "mile-per-hour"), ("knots", "kn", 0.514444, "knot")]),
    "Temperature": ("kelvin", [("kelvin", "K", 1, "kelvin"), ("celsius", "°C", 1, 273.15, "celsius"),
                               ("fahrenheit", "°F", 0.55555555555556, 255.37222222222427, "fahrenheit")]),
    "Volume": ("liters", [
        ("megaliters", "ML", 1e6, "megaliter"), ("kiloliters", "kL", 1000, None), ("liters", "L", 1, "liter"), ("deciliters", "dL", 0.1, "deciliter"),
        ("centiliters", "cL", 0.01, "centiliter"), ("milliliters", "mL", 0.001, "milliliter"), ("cubicKilometers", "km³", 1e12, "cubic-kilometer"),
        ("cubicMeters", "m³", 1000, "cubic-meter"), ("cubicDecimeters", "dm³", 1, None), ("cubicCentimeters", "cm³", 0.001, "cubic-centimeter"),
        ("cubicMillimeters", "mm³", 1e-6, None), ("cubicInches", "in³", 0.0163871, "cubic-inch"), ("cubicFeet", "ft³", 28.3168, "cubic-foot"),
        ("cubicYards", "yd³", 764.555, "cubic-yard"), ("cubicMiles", "mi³", 4.168e12, "cubic-mile"), ("acreFeet", "af", 1.233e6, "acre-foot"),
        ("bushels", "bsh", 35.2391, "bushel"), ("teaspoons", "tsp", 0.00492892, "teaspoon"), ("tablespoons", "tbsp", 0.0147868, "tablespoon"),
        ("fluidOunces", "fl oz", 0.0295735, "fluid-ounce"), ("cups", "cup", 0.24, "cup"), ("pints", "pt", 0.473176, "pint"),
        ("quarts", "qt", 0.946353, "quart"), ("gallons", "gal", 3.78541, "gallon"), ("imperialTeaspoons", "tsp", 0.00591939, None),
        ("imperialTablespoons", "tbsp", 0.0177582, None), ("imperialFluidOunces", "fl oz", 0.0284131, "fluid-ounce-imperial"),
        ("imperialPints", "pt", 0.568261, None), ("imperialQuarts", "qt", 1.13652, "quart-imperial"),
        ("imperialGallons", "gal", 4.54609, "gallon-imperial"), ("metricCups", "metric cup", 0.25, "cup-metric")]),
}

HEAD = """// Units and how they convert (generated by frameworks/Foundation/format/gen/gen_units.py).
#ifndef APX_NSUNIT_H
#define APX_NSUNIT_H
#include <Foundation/NSObject.h>
@class NSString;
NS_ASSUME_NONNULL_BEGIN
@interface NSUnitConverter : NSObject
- (double)baseUnitValueFromValue:(double)value;
- (double)valueFromBaseUnitValue:(double)baseUnitValue;
@end
@interface NSUnitConverterLinear : NSUnitConverter <NSSecureCoding>
@property(readonly) double coefficient;
@property(readonly) double constant;
- (instancetype)initWithCoefficient:(double)coefficient;
- (instancetype)initWithCoefficient:(double)coefficient constant:(double)constant NS_DESIGNATED_INITIALIZER;
@end
@interface NSUnit : NSObject <NSCopying, NSSecureCoding>
@property(readonly, copy) NSString *symbol;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)initWithSymbol:(NSString *)symbol NS_DESIGNATED_INITIALIZER;
@end
@interface NSDimension : NSUnit <NSSecureCoding>
@property(readonly, copy) NSUnitConverter *converter;
- (instancetype)initWithSymbol:(NSString *)symbol converter:(NSUnitConverter *)converter NS_DESIGNATED_INITIALIZER;
+ (instancetype)baseUnit;
@end
"""
h, c = [HEAD], ["// Generated by gen/gen_units.py: each class's units as UNIT(name, symbol, factor, constant, CLDR name).\n"]
named = []
for cls, (base, units) in CLASSES.items():
    h.append(f"@interface NSUnit{cls} : NSDimension <NSSecureCoding>\n")
    for name, *_ in units:
        h.append(f"@property(class, readonly, copy) NSUnit{cls} *{name};\n")
    if cls == "ConcentrationMass":
        h.append("+ (NSUnitConcentrationMass *)millimolesPerLiterWithGramsPerMole:(double)gramsPerMole;\n")
    h.append("@end\n")
    c.append(f"@implementation NSUnit{cls}\n+ (instancetype)baseUnit {{ return (id)self.{base}; }}\n")
    for name, symbol, factor, *rest in units:
        constant, cldr = rest if len(rest) == 2 else (0, rest[0])
        c.append(f'UNIT(NSUnit{cls}, {name}, @"{symbol}", {float(factor)!r}, {constant!r}, {chr(34) + cldr + chr(34) if cldr else "NULL"})\n')
        if cldr:
            named.append(f'    {{@"NSUnit{cls}", @"{symbol}", {float(factor)!r}, {constant!r}, "{cldr}"}},\n')
    if cls == "ConcentrationMass":
        c.append("""+ (NSUnitConcentrationMass *)millimolesPerLiterWithGramsPerMole:(double)gramsPerMole {
  return apx_unit(self, @"mmol/L", 18 * gramsPerMole, 0, "millimole-per-liter");
}
""")
    c.append("@end\n")
c.append("// Those that CLDR has a name for: an archive has only their class, symbol and factor.\n"
         "static const NamedUnit named_units[] = {\n" + "".join(named) + "};\n")
h.append("NS_ASSUME_NONNULL_END\n#endif\n")
(SDK / "NSUnit.h").write_text("".join(h))
(HERE.parent / "Units.inc").write_text("".join(c))
print(sum(len(u) for _, u in CLASSES.values()), "units")
