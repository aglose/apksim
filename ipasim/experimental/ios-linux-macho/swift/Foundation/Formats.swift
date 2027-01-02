// The format styles that swift-foundation has only the outside of: of the parts of an interval, and of measurements.
// Written from Apple's documentation of Date.ComponentsFormatStyle and Measurement.FormatStyle; the words are ICU's.
internal import _FoundationICU

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Date {
    /// An interval as its length in fields of a calendar: "2 months, 1 week".
    public struct ComponentsFormatStyle: Codable, Hashable, Sendable {
        public struct Field: Codable, Hashable, Sendable {
            enum Option: Int, Codable, Hashable, CaseIterable, Comparable {
                case year, month, week, day, hour, minute, second

                var component: Calendar.Component {
                    switch self {
                    case .year: return .year
                    case .month: return .month
                    case .week: return .weekOfMonth
                    case .day: return .day
                    case .hour: return .hour
                    case .minute: return .minute
                    case .second: return .second
                    }
                }
                init?(component: Calendar.Component) {
                    guard let found = Self.allCases.first(where: { $0.component == component }) ?? (component == .weekOfYear ? .week : nil) else { return nil }
                    self = found
                }
                static func < (a: Self, b: Self) -> Bool { a.rawValue > b.rawValue }
            }
            var option: Option
            public static var year: Field { .init(option: .year) }
            public static var month: Field { .init(option: .month) }
            public static var week: Field { .init(option: .week) }
            public static var day: Field { .init(option: .day) }
            public static var hour: Field { .init(option: .hour) }
            public static var minute: Field { .init(option: .minute) }
            public static var second: Field { .init(option: .second) }
        }

        public struct Style: Codable, Hashable, Sendable {
            enum Option: Int, Codable, Hashable { case wide, abbreviated, condensedAbbreviated, narrow, spellOut, timeDuration }
            var option: Option
            /// "2 hours, 5 minutes"
            public static var wide: Style { .init(option: .wide) }
            /// "2 hr, 5 min"
            public static var abbreviated: Style { .init(option: .abbreviated) }
            /// "2 hr 5 min"
            public static var condensedAbbreviated: Style { .init(option: .condensedAbbreviated) }
            /// "2h 5m"
            public static var narrow: Style { .init(option: .narrow) }
            /// "two hours, five minutes"
            public static var spellOut: Style { .init(option: .spellOut) }
            /// "2:05:00"
            public static var timeDuration: Style { .init(option: .timeDuration) }
        }

        public var style: Style
        public var locale: Locale
        public var calendar: Calendar
        public var fields: Set<Field>?

        public init(style: Style, locale: Locale = .autoupdatingCurrent, calendar: Calendar = .autoupdatingCurrent, fields: Set<Field>? = nil) {
            self.style = style
            self.locale = locale
            self.calendar = calendar
            self.fields = fields
        }
        public func calendar(_ calendar: Calendar) -> Self { var copy = self; copy.calendar = calendar; return copy }
        public func locale(_ locale: Locale) -> Self { var copy = self; copy.locale = locale; return copy }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Date.ComponentsFormatStyle: FormatStyle {
    public func format(_ interval: Range<Date>) -> String {
        let clock = style.option == .timeDuration, options = options
        let parts = calendar.dateComponents(Set(options.map(\.component)), from: interval.lowerBound, to: interval.upperBound)
        var values = options.map { ($0, parts.value(for: $0.component) ?? 0) }
        if clock {
            // The leading field stays though it is zero when only two are left.
            while values.count > 2, values[0].1 == 0 { values.removeFirst() }
            return values.enumerated().map { i, v in
                v.1.formatted(.number.locale(locale).grouping(.never).precision(.integerLength((i == 0 ? 1 : 2)...)))
            }.joined(separator: ":")
        }
        let shown = values.filter { $0.1 != 0 }
        let texts = (shown.isEmpty ? values.suffix(1) : shown).map { text($0.1, $0.0) }
        switch style.option {
        case .narrow, .condensedAbbreviated: return texts.joined(separator: " ")
        default: return texts.joined(separator: ", ")
        }
    }

    /// The fields that are shown, from the largest.
    var options: [Field.Option] {
        let asked = fields ?? (style.option == .timeDuration ? [.hour, .minute, .second] : [.year, .month, .day, .hour, .minute, .second])
        return Field.Option.allCases.filter { asked.contains(Field(option: $0)) }
    }

    private func text(_ value: Int, _ field: Field.Option) -> String {
        let width: ICUMeasurementNumberFormatter.UnitWidth
        switch style.option {
        case .wide, .spellOut, .timeDuration: width = .wide
        case .abbreviated, .condensedAbbreviated: width = .abbreviated
        case .narrow: width = .narrow
        }
        let skeleton = ICUMeasurementNumberFormatter.skeleton("measure-unit/duration-\(field)", width: width, usage: nil, numberFormatStyle: nil)
        let text = ICUMeasurementNumberFormatter.create(for: skeleton, locale: locale)?.format(Int64(value)) ?? "\(value) \(field)"
        guard style.option == .spellOut else { return text }
        let words = NumberFormatter()
        words.locale = locale
        words.numberStyle = .spellOut
        let digits = value.formatted(.number.locale(locale))
        return words.string(from: value as NSNumber).map { text.replacingOccurrences(of: digits, with: $0) } ?? text
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle where Self == Date.ComponentsFormatStyle {
    public static var timeDuration: Self { .init(style: .timeDuration) }
    public static func components(style: Date.ComponentsFormatStyle.Style, fields: Set<Date.ComponentsFormatStyle.Field>? = nil) -> Self {
        .init(style: style, fields: fields)
    }
}

// ---- Measurements ----

/// What a measurement is of, by which a locale chooses the unit.
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
public struct MeasurementFormatUnitUsage<UnitType: Dimension>: Codable, Hashable, Sendable {
    let usage: String
    var icu: ICUMeasurementNumberFormatter.Usage? { ICUMeasurementNumberFormatter.Usage(rawValue: usage) }
    init(_ usage: ICUMeasurementNumberFormatter.Usage) { self.usage = usage.rawValue }

    public static var general: Self { .init(.general) }
    /// The unit of the measurement itself.
    public static var asProvided: Self { .init(.asProvided) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitEnergy {
    public static var food: Self { .init(.food) }
    public static var workout: Self { .init(.food) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitLength {
    public static var person: Self { .init(.person) }
    public static var personHeight: Self { .init(.personHeight) }
    public static var road: Self { .init(.road) }
    public static var focalLength: Self { .init(.focalLength) }
    public static var rainfall: Self { .init(.rainfall) }
    public static var snowfall: Self { .init(.snowfall) }
    public static var visibility: Self { .init(.visibility) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitMass { public static var personWeight: Self { .init(.person) } }
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitPressure { public static var barometric: Self { .init(.barometric) } }
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitSpeed { public static var wind: Self { .init(.wind) } }
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitTemperature {
    public static var person: Self { .init(.person) }
    public static var weather: Self { .init(.weather) }
}
@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension MeasurementFormatUnitUsage where UnitType == UnitVolume { public static var liquid: Self { .init(.fluid) } }

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Measurement where UnitType: Dimension {
    public struct FormatStyle: Sendable {
        public struct UnitWidth: Codable, Hashable, Sendable {
            enum Option: Int, Codable, Hashable { case wide, abbreviated, narrow }
            var option: Option
            /// "37.20 Calories"
            public static var wide: Self { .init(option: .wide) }
            /// "37.20 Cal"
            public static var abbreviated: Self { .init(option: .abbreviated) }
            /// "37.20Cal"
            public static var narrow: Self { .init(option: .narrow) }
            var skeleton: String { icu.rawValue }
            var icu: ICUMeasurementNumberFormatter.UnitWidth { option == .wide ? .wide : option == .abbreviated ? .abbreviated : .narrow }
        }

        public var width: UnitWidth
        public var hidesScaleName: Bool
        public var locale: Locale
        public var usage: MeasurementFormatUnitUsage<UnitType>?
        public var numberFormatStyle: FloatingPointFormatStyle<Double>?
        /// The same style with attributes for the value and its unit.
        public var attributed: AttributedStyle { AttributedStyle(style: self) }

        public init(width: UnitWidth, locale: Locale = .autoupdatingCurrent, usage: MeasurementFormatUnitUsage<UnitType> = .general, numberFormatStyle: FloatingPointFormatStyle<Double>? = nil) {
            self.width = width
            self.locale = locale
            self.usage = usage
            self.numberFormatStyle = numberFormatStyle
            hidesScaleName = false
        }
        public init(width: UnitWidth, locale: Locale = .autoupdatingCurrent, usage: MeasurementFormatUnitUsage<UnitType> = .general, hidesScaleName: Bool = false, numberFormatStyle: FloatingPointFormatStyle<Double>? = nil) where UnitType == UnitTemperature {
            self.width = width
            self.locale = locale
            self.usage = usage
            self.numberFormatStyle = numberFormatStyle
            self.hidesScaleName = hidesScaleName
        }

        public struct AttributedStyle: Foundation.FormatStyle, Codable, Hashable, Sendable {
            var style: Measurement.FormatStyle
            public func format(_ value: Measurement) -> AttributedString {
                guard let (formatter, value) = style.formatter(for: value) else { return AttributedString(style.plain(value)) }
                return formatter.attributedFormat(.floatingPoint(value))
            }
            public func locale(_ locale: Locale) -> Self { AttributedStyle(style: style.locale(locale)) }
        }
    }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Measurement.FormatStyle: Codable, Hashable where UnitType: Dimension {}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Measurement.FormatStyle: Foundation.FormatStyle where UnitType: Dimension {
    public func format(_ value: Measurement<UnitType>) -> String {
        formatter(for: value).flatMap { $0.0.format($0.1) } ?? plain(value)
    }
    public func locale(_ locale: Locale) -> Self { var copy = self; copy.locale = locale; return copy }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Measurement.FormatStyle where UnitType: Dimension {
    /// A unit that CLDR has no words for: the number and the unit's symbol.
    fileprivate func plain(_ m: Measurement<UnitType>) -> String {
        m.value.formatted((numberFormatStyle ?? .number).locale(locale)) + (width.option == .narrow ? "" : " ") + m.unit.symbol
    }

    fileprivate func formatter(for m: Measurement<UnitType>) -> (ICUMeasurementNumberFormatter, Double)? {
        let usage = (usage ?? .general).icu ?? .general
        if hidesScaleName, m.unit is UnitTemperature {
            // "20°": in the scale that the locale reads temperatures in.
            var value = m.value
            if usage != .asProvided {
                let scale: UnitTemperature = locale.region.map { ["US", "BS", "BZ", "KY", "LR", "PW", "FM", "MH"].contains($0.identifier) } == true ? .fahrenheit : .celsius
                value = scale.converter.value(fromBaseUnitValue: m.unit.converter.baseUnitValue(fromValue: m.value))
            }
            let number = numberFormatStyle ?? .number.precision(.fractionLength(0))
            let skeleton = ICUMeasurementNumberFormatter.skeleton("measure-unit/temperature-generic", width: .narrow, usage: nil, numberFormatStyle: number)
            return ICUMeasurementNumberFormatter.create(for: skeleton, locale: locale).map { ($0, value) }
        }
        guard let unit = cldrUnits[ObjectIdentifier(type(of: m.unit))]?[m.unit.symbol] else { return nil }
        let skeleton = ICUMeasurementNumberFormatter.skeleton("measure-unit/" + unit, width: width.icu, usage: usage == .asProvided ? nil : usage, numberFormatStyle: numberFormatStyle)
        return ICUMeasurementNumberFormatter.create(for: skeleton, locale: locale).map { ($0, m.value) }
    }
}

// CLDR's names of Foundation's units.
nonisolated(unsafe) private let cldrUnits: [ObjectIdentifier: [String: String]] = {
    var out: [ObjectIdentifier: [String: String]] = [:]
    func add(_ kind: String, _ units: [(Dimension, String)]) {
        out[ObjectIdentifier(type(of: units[0].0))] = Dictionary(units.map { ($0.0.symbol, "\(kind)-\($0.1)") }, uniquingKeysWith: { a, _ in a })
    }
    add("acceleration", [(UnitAcceleration.metersPerSecondSquared, "meter-per-square-second"), (UnitAcceleration.gravity, "g-force")])
    add("angle", [(UnitAngle.degrees, "degree"), (UnitAngle.arcMinutes, "arc-minute"), (UnitAngle.arcSeconds, "arc-second"), (UnitAngle.radians, "radian"), (UnitAngle.revolutions, "revolution")])
    add("area", [(UnitArea.squareKilometers, "square-kilometer"), (UnitArea.squareMeters, "square-meter"), (UnitArea.squareCentimeters, "square-centimeter"), (UnitArea.squareInches, "square-inch"),
                 (UnitArea.squareFeet, "square-foot"), (UnitArea.squareYards, "square-yard"), (UnitArea.squareMiles, "square-mile"), (UnitArea.acres, "acre"), (UnitArea.hectares, "hectare")])
    add("duration", [(UnitDuration.seconds, "second"), (UnitDuration.minutes, "minute"), (UnitDuration.hours, "hour"), (UnitDuration.milliseconds, "millisecond"), (UnitDuration.microseconds, "microsecond"), (UnitDuration.nanoseconds, "nanosecond")])
    add("electric", [(UnitElectricCurrent.amperes, "ampere"), (UnitElectricCurrent.milliamperes, "milliampere")])
    add("electric", [(UnitElectricPotentialDifference.volts, "volt")])
    add("electric", [(UnitElectricResistance.ohms, "ohm")])
    add("energy", [(UnitEnergy.kilojoules, "kilojoule"), (UnitEnergy.joules, "joule"), (UnitEnergy.kilocalories, "kilocalorie"), (UnitEnergy.calories, "calorie"), (UnitEnergy.kilowattHours, "kilowatt-hour")])
    add("frequency", [(UnitFrequency.gigahertz, "gigahertz"), (UnitFrequency.megahertz, "megahertz"), (UnitFrequency.kilohertz, "kilohertz"), (UnitFrequency.hertz, "hertz")])
    add("consumption", [(UnitFuelEfficiency.litersPer100Kilometers, "liter-per-100-kilometer"), (UnitFuelEfficiency.milesPerGallon, "mile-per-gallon"), (UnitFuelEfficiency.milesPerImperialGallon, "mile-per-gallon-imperial")])
    add("light", [(UnitIlluminance.lux, "lux")])
    add("digital", [(UnitInformationStorage.bits, "bit"), (UnitInformationStorage.bytes, "byte"), (UnitInformationStorage.kilobits, "kilobit"), (UnitInformationStorage.kilobytes, "kilobyte"), (UnitInformationStorage.megabits, "megabit"),
                    (UnitInformationStorage.megabytes, "megabyte"), (UnitInformationStorage.gigabits, "gigabit"), (UnitInformationStorage.gigabytes, "gigabyte"), (UnitInformationStorage.terabits, "terabit"), (UnitInformationStorage.terabytes, "terabyte"), (UnitInformationStorage.petabytes, "petabyte")])
    add("length", [(UnitLength.kilometers, "kilometer"), (UnitLength.meters, "meter"), (UnitLength.decimeters, "decimeter"), (UnitLength.centimeters, "centimeter"), (UnitLength.millimeters, "millimeter"), (UnitLength.micrometers, "micrometer"),
                   (UnitLength.nanometers, "nanometer"), (UnitLength.picometers, "picometer"), (UnitLength.inches, "inch"), (UnitLength.feet, "foot"), (UnitLength.yards, "yard"), (UnitLength.miles, "mile"), (UnitLength.scandinavianMiles, "mile-scandinavian"),
                   (UnitLength.lightyears, "light-year"), (UnitLength.nauticalMiles, "nautical-mile"), (UnitLength.fathoms, "fathom"), (UnitLength.furlongs, "furlong"), (UnitLength.astronomicalUnits, "astronomical-unit"), (UnitLength.parsecs, "parsec")])
    add("mass", [(UnitMass.kilograms, "kilogram"), (UnitMass.grams, "gram"), (UnitMass.milligrams, "milligram"), (UnitMass.micrograms, "microgram"), (UnitMass.ounces, "ounce"), (UnitMass.pounds, "pound"), (UnitMass.stones, "stone"),
                 (UnitMass.metricTons, "metric-ton"), (UnitMass.shortTons, "ton"), (UnitMass.carats, "carat"), (UnitMass.ouncesTroy, "ounce-troy")])
    add("power", [(UnitPower.gigawatts, "gigawatt"), (UnitPower.megawatts, "megawatt"), (UnitPower.kilowatts, "kilowatt"), (UnitPower.watts, "watt"), (UnitPower.milliwatts, "milliwatt"), (UnitPower.horsepower, "horsepower")])
    add("pressure", [(UnitPressure.hectopascals, "hectopascal"), (UnitPressure.kilopascals, "kilopascal"), (UnitPressure.megapascals, "megapascal"), (UnitPressure.newtonsPerMetersSquared, "pascal"), (UnitPressure.inchesOfMercury, "inch-ofhg"),
                     (UnitPressure.bars, "bar"), (UnitPressure.millibars, "millibar"), (UnitPressure.millimetersOfMercury, "millimeter-ofhg"), (UnitPressure.poundsForcePerSquareInch, "pound-force-per-square-inch")])
    add("speed", [(UnitSpeed.metersPerSecond, "meter-per-second"), (UnitSpeed.kilometersPerHour, "kilometer-per-hour"), (UnitSpeed.milesPerHour, "mile-per-hour"), (UnitSpeed.knots, "knot")])
    add("temperature", [(UnitTemperature.kelvin, "kelvin"), (UnitTemperature.celsius, "celsius"), (UnitTemperature.fahrenheit, "fahrenheit")])
    add("volume", [(UnitVolume.megaliters, "megaliter"), (UnitVolume.liters, "liter"), (UnitVolume.deciliters, "deciliter"), (UnitVolume.centiliters, "centiliter"), (UnitVolume.milliliters, "milliliter"), (UnitVolume.cubicKilometers, "cubic-kilometer"),
                   (UnitVolume.cubicMeters, "cubic-meter"), (UnitVolume.cubicCentimeters, "cubic-centimeter"), (UnitVolume.cubicInches, "cubic-inch"), (UnitVolume.cubicFeet, "cubic-foot"), (UnitVolume.cubicYards, "cubic-yard"), (UnitVolume.cubicMiles, "cubic-mile"),
                   (UnitVolume.acreFeet, "acre-foot"), (UnitVolume.bushels, "bushel"), (UnitVolume.teaspoons, "teaspoon"), (UnitVolume.tablespoons, "tablespoon"), (UnitVolume.fluidOunces, "fluid-ounce"), (UnitVolume.cups, "cup"), (UnitVolume.pints, "pint"),
                   (UnitVolume.quarts, "quart"), (UnitVolume.gallons, "gallon"), (UnitVolume.imperialTeaspoons, "teaspoon"), (UnitVolume.imperialFluidOunces, "fluid-ounce-imperial"), (UnitVolume.imperialGallons, "gallon-imperial"), (UnitVolume.metricCups, "cup-metric")])
    return out
}()

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension Measurement where UnitType: Dimension {
    public func formatted<S: Foundation.FormatStyle>(_ style: S) -> S.FormatOutput where S.FormatInput == Measurement<UnitType> { style.format(self) }
    public func formatted() -> String { FormatStyle(width: .abbreviated).format(self) }
}

@available(macOS 12.0, iOS 15.0, tvOS 15.0, watchOS 8.0, *)
extension FormatStyle {
    public static func measurement<UnitType>(width: Measurement<UnitType>.FormatStyle.UnitWidth, usage: MeasurementFormatUnitUsage<UnitType> = .general,
                                             numberFormatStyle: FloatingPointFormatStyle<Double>? = nil) -> Self where Self == Measurement<UnitType>.FormatStyle {
        .init(width: width, usage: usage, numberFormatStyle: numberFormatStyle)
    }
    public static func measurement(width: Measurement<UnitTemperature>.FormatStyle.UnitWidth, usage: MeasurementFormatUnitUsage<UnitTemperature> = .general, hidesScaleName: Bool = false,
                                   numberFormatStyle: FloatingPointFormatStyle<Double>? = nil) -> Self where Self == Measurement<UnitTemperature>.FormatStyle {
        .init(width: width, usage: usage, hidesScaleName: hidesScaleName, numberFormatStyle: numberFormatStyle)
    }
}
