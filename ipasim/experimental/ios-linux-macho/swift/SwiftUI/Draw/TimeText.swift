// Texts of the time that goes on: a source of the time, and the formats of iOS 18 for it. `Text(.currentDate, format: .stopwatch(startingAt: start))`.
import Foundation

public struct TimeDataSource<Value> {
  /// The value at a time; a time at which it is this value, none for what does not follow the clock.
  let value: (Date) -> Value, time: (Value, Date) -> Date?, id: AnyHashable
}
extension TimeDataSource {
  public static var currentDate: TimeDataSource<Date> { .init(value: { $0 }, time: { v, _ in v }, id: "date") }
  public static func dateRange(endingAt date: Date) -> TimeDataSource<Range<Date>> { .init(value: { min($0, date) ..< date }, time: { v, now in now >= date ? nil : v.lowerBound }, id: ["until": date]) }
  public static func dateRange(startingAt date: Date) -> TimeDataSource<Range<Date>> { .init(value: { date ..< max($0, date) }, time: { v, _ in v.upperBound }, id: ["since": date]) }
  /// How far the time is behind `date`: negative before it.
  public static func durationOffset(to date: Date) -> TimeDataSource<Duration> {
    .init(value: { .seconds($0.timeIntervalSince(date)) }, time: { v, _ in date.addingTimeInterval(v / .seconds(1)) }, id: ["offset": date])
  }
}
extension TimeDataSource: @unchecked Sendable where Value: Sendable {}

final class _ApxTimeStorage<F: DiscreteFormatStyle>: _ApxTextStorage {
  let source: TimeDataSource<F.FormatInput>, format: F, write: (F.FormatOutput, EnvironmentValues, _ApxTextLook) -> [_ApxTextRun]
  init(_ s: TimeDataSource<F.FormatInput>, _ f: F, _ w: @escaping (F.FormatOutput, EnvironmentValues, _ApxTextLook) -> [_ApxTextRun]) { source = s; format = f; write = w }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxTimeStorage<F>).map { $0.source.id == source.id && _apxSame($0.format, format) } ?? false }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    write((e.locale == .autoupdatingCurrent || e.locale == .current ? format : format.locale(e.locale)).format(source.value(Date())), e, l)
  }
#if canImport(UIKit)
  override var narrower: [_ApxTextStorage] { format.allNarrower.map { _ApxTimeStorage(source, $0, write) } }
#endif
  /// Not more often than thirty times a second.
  override var next: Date? {
    let now = Date()
    guard let v = format.discreteInput(after: source.value(now)), let t = source.time(v, now) else { return nil }
    return max(t.addingTimeInterval(0.001), now.addingTimeInterval(1.0 / 30))
  }
}
extension Text {
  init(_apx s: _ApxTextStorage) { self.init(_apx: ""); storage = .other(s) }
  @_disfavoredOverload public init<F: FormatStyle>(_ input: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == AttributedString { self.init(_apx: _ApxAttributedFormat(input, format)) }
  public init<V, F: DiscreteFormatStyle>(_ source: TimeDataSource<V>, format: F) where F.FormatInput == V, F.FormatOutput == String { self.init(_apx: _ApxTimeStorage(source, format) { [_ApxTextRun(string: $0, look: $2)] }) }
  public init<V, F: DiscreteFormatStyle>(_ source: TimeDataSource<V>, format: F) where F.FormatInput == V, F.FormatOutput == AttributedString { self.init(_apx: _ApxTimeStorage(source, format) { words(of: $0, $1, $2) }) }
}
private func words(of a: AttributedString, _ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
#if canImport(UIKit)
  return _ApxAttributedStorage(a).runs(e, l)
#else
  return [_ApxTextRun(string: String(a.characters), look: l)]
#endif
}
final class _ApxAttributedFormat<F: FormatStyle>: _ApxTextStorage where F.FormatInput: Equatable, F.FormatOutput == AttributedString {
  let input: F.FormatInput, format: F
  init(_ i: F.FormatInput, _ f: F) { input = i; format = f }
#if canImport(UIKit)
  override var narrower: [_ApxTextStorage] { format.allNarrower.map { _ApxAttributedFormat(input, $0) } }
#endif
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxAttributedFormat<F>).map { _apxSame($0.input, input) && _apxSame($0.format, format) } ?? false }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    words(of: (e.locale == .autoupdatingCurrent || e.locale == .current ? format : format.locale(e.locale)).format(input), e, l)
  }
}

// MARK: The formats

public enum SystemFormatStyle {}
/// "1:23:45.67", cut to so many fields. Fractions count as one.
private struct Clock: Codable, Hashable, Sendable {
  var hours: Bool, fields: Int, precision: Duration, twoDigits: Bool, locale = Locale.autoupdatingCurrent
  /// The smallest thing that a clock of this length shows.
  func step(_ t: Duration) -> Duration {
    let before = hours && t >= .seconds(3600) ? 1 : 0
    if precision >= .seconds(60) || fields <= before + 1 { return max(precision, .seconds(60)) }
    if precision >= .seconds(1) || fields == before + 2 { return max(precision, .seconds(1)) }
    return precision
  }
  func string(_ t: Duration, up: Bool = false) -> String {
    var n = (t / step(t)).rounded(up ? .up : .down)
    // A thousandth of a step is an error of the arithmetic, not time.
    let near = (t / step(t)).rounded(); if abs(t / step(t) - near) < 0.001 { n = near }
    let t = step(t) * n, size = step(t), s = Int(t / .seconds(1) + 1e-6), h = hours ? s / 3600 : 0, m = hours ? s / 60 % 60 : s / 60
    let two = { (n: Int) in _apxDigits(n, 2, locale) }, one = { (n: Int) in _apxDigits(n, 1, locale) }
    if size >= .seconds(60), h == 0 || precision >= .seconds(60) {
      let units: Set<Duration.UnitsFormatStyle.Unit> = hours ? [.hours, .minutes] : [.minutes]
      return t.formatted(.units(allowed: units, width: .wide, maximumUnitCount: max(1, min(2, fields)), zeroValueUnits: .hide).locale(locale))
    }
    var out = h > 0 ? "\(size >= .seconds(60) || !twoDigits ? one(h) : two(h)):\(two(m))" : twoDigits ? two(m) : one(m)
    if size < .seconds(60) { out += ":" + two(s % 60) }
    if size < .seconds(1) {
      let digits = max(1, Int((-log10(size / .seconds(1)) - 1e-6).rounded(.up))), part = Int(((t / .seconds(1) - Double(s)) * pow(10, Double(digits))).rounded())
      out += (locale.decimalSeparator ?? ".") + _apxDigits(part, digits, locale)
    }
    return out
  }
}
extension Range where Bound == Date { fileprivate var length: Duration { .seconds(upperBound.timeIntervalSince(lowerBound)) } }
extension SystemFormatStyle {
  public struct Stopwatch: DiscreteFormatStyle, Hashable, Sendable {
    private let start: Date
    private var clock: Clock
    public init(startingAt startDate: Date, showsHours: Bool = true, maxFieldCount: Int = 4, maxPrecision: Duration = .milliseconds(10)) {
      start = startDate; clock = Clock(hours: showsHours, fields: maxFieldCount, precision: maxPrecision, twoDigits: true)
    }
    private func gone(_ d: Date) -> Duration { .seconds(max(0, d.timeIntervalSince(start))) }
    public func format(_ value: Date) -> AttributedString { AttributedString(clock.string(gone(value))) }
    public func locale(_ locale: Locale) -> Stopwatch { var s = self; s.clock.locale = locale; return s }
    public func discreteInput(after input: Date) -> Date? {
      if input < start { return start }
      let z = clock.step(gone(input)) / .seconds(1)
      return start.addingTimeInterval(((input.timeIntervalSince(start) / z + 1e-4).rounded(.down) + 1) * z)
    }
    public func discreteInput(before input: Date) -> Date? {
      if input <= start { return nil }
      let z = clock.step(gone(input)) / .seconds(1)
      return start.addingTimeInterval(((input.timeIntervalSince(start) / z - 1e-4).rounded(.down)) * z).addingTimeInterval(-0.0001)
    }
    public func input(after input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextUp) }
    public func input(before input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextDown) }
  }
  public struct Timer: DiscreteFormatStyle, Hashable, Sendable {
    private let range: Range<Date>, down: Bool
    private var clock: Clock
    public init(countingDownIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) {
      range = interval; down = true; clock = Clock(hours: showsHours, fields: maxFieldCount, precision: maxPrecision, twoDigits: false)
    }
    public init(countingUpIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) {
      range = interval; down = false; clock = Clock(hours: showsHours, fields: maxFieldCount, precision: maxPrecision, twoDigits: false)
    }
    private func shown(_ d: Date) -> Duration { .seconds(max(0, min(range.length / .seconds(1), down ? range.upperBound.timeIntervalSince(d) : d.timeIntervalSince(range.lowerBound)))) }
    /// UNDOCUMENTED: what is left is rounded up, so that a timer shows all of its time at first and 0:00 only when it is over.
    public func format(_ value: Date) -> AttributedString { AttributedString(clock.string(shown(value), up: down)) }
    public func locale(_ locale: Locale) -> Timer { var s = self; s.clock.locale = locale; return s }
    public func discreteInput(after input: Date) -> Date? {
      if input < range.lowerBound { return range.lowerBound }
      if input >= range.upperBound { return nil }
      let z = clock.step(shown(input)) / .seconds(1)
      let next = down ? range.upperBound.addingTimeInterval(-((range.upperBound.timeIntervalSince(input) / z - 1e-4).rounded(.up) - 1) * z) : range.lowerBound.addingTimeInterval(((input.timeIntervalSince(range.lowerBound) / z + 1e-4).rounded(.down) + 1) * z)
      return min(next, range.upperBound)
    }
    public func discreteInput(before input: Date) -> Date? {
      if input > range.upperBound { return range.upperBound }
      return input <= range.lowerBound ? nil : max(range.lowerBound, input.addingTimeInterval(-(clock.step(shown(input)) / .seconds(1))))
    }
    public func input(after input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextUp) }
    public func input(before input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextDown) }
  }
  public struct DateOffset: DiscreteFormatStyle, Hashable, Sendable {
    private let anchor: Date, allowed: Set<Date.ComponentsFormatStyle.Field>, sign: NumberFormatStyleConfiguration.SignDisplayStrategy
    private var locale = Locale.autoupdatingCurrent, calendar = Calendar.autoupdatingCurrent
    /// 0: in full, 1: abbreviated, 2: narrow.
    fileprivate var fields: Int, width = 0
    public init(to anchor: Date, allowedFields: Set<Date.ComponentsFormatStyle.Field> = [.year, .month, .week, .day, .hour, .minute, .second], maxFieldCount: Int = 2, sign: NumberFormatStyleConfiguration.SignDisplayStrategy = .automatic) {
      self.anchor = anchor; allowed = allowedFields; fields = maxFieldCount; self.sign = sign
    }
    private var isClock: Bool { allowed == [.minute, .second] && fields == 2 || allowed == [.hour, .minute, .second] && fields == 3 }
    public func format(_ value: Date) -> AttributedString {
      let away = value.timeIntervalSince(anchor), size = abs(away) + 1e-4, words: String
      if isClock { words = Clock(hours: allowed.contains(.hour), fields: fields, precision: .seconds(1), twoDigits: false, locale: locale).string(.seconds(size)) } else {
        let order: [Date.ComponentsFormatStyle.Field] = [.year, .month, .week, .day, .hour, .minute, .second], units: [Calendar.Component] = [.year, .month, .weekOfYear, .day, .hour, .minute, .second]
        let mine = order.indices.filter { allowed.contains(order[$0]) }
        let c = calendar.dateComponents(Set(mine.map { units[$0] }), from: min(anchor, value), to: max(anchor, value).addingTimeInterval(1e-4))
        let first = mine.firstIndex { (c.value(for: units[$0]) ?? 0) > 0 } ?? max(0, mine.count - 1)
        let shown = mine[first...].prefix(max(1, fields)).filter { (c.value(for: units[$0]) ?? 0) > 0 }
        let there = shown.isEmpty ? mine.suffix(1) : shown[...]
        words = there.map { name(order[$0], c.value(for: units[$0]) ?? 0) }.formatted(.list(type: .and, width: .narrow).locale(locale))
      }
      let isZero = size < 1
      let before = sign == .never || isZero && sign != .always(includingZero: true) ? "" : away < 0 ? "\u{2212}" : sign == .automatic ? "" : "+"
      return AttributedString(before + words)
    }
    /// One field in words: from a day that nothing special is about.
    private func name(_ f: Date.ComponentsFormatStyle.Field, _ n: Int) -> String {
      let units: [Date.ComponentsFormatStyle.Field: Duration.UnitsFormatStyle.Unit] = [.week: .weeks, .day: .days, .hour: .hours, .minute: .minutes, .second: .seconds]
      let long: [Date.ComponentsFormatStyle.Field: Double] = [.week: 604800, .day: 86400, .hour: 3600, .minute: 60, .second: 1]
      if let u = units[f], let s = long[f] { return Duration.seconds(s * Double(n)).formatted(.units(allowed: [u], width: width == 0 ? .wide : width == 1 ? .abbreviated : .narrow).locale(locale)) }
#if canImport(UIKit)
      var g = calendar, c = DateComponents()
      g.locale = locale
      if f == .year { c.year = n } else { c.month = n }
      let w = DateComponentsFormatter()
      w.calendar = g; w.unitsStyle = width == 0 ? .full : width == 1 ? .short : .abbreviated; w.allowedUnits = f == .year ? .year : .month
      if let s = w.string(from: c) { return s }
#endif
      return "\(n) \(f == .year ? "year" : "month")\(n == 1 ? "" : "s")"
    }
    public func locale(_ locale: Locale) -> DateOffset { var s = self; s.locale = locale; return s }
    public func calendar(_ calendar: Calendar) -> DateOffset { var s = self; s.calendar = calendar; return s }
    /// Whole seconds from the anchor: often enough for every field.
    public func discreteInput(after input: Date) -> Date? { anchor.addingTimeInterval((input.timeIntervalSince(anchor) + 1e-4).rounded(.down) + 1) }
    public func discreteInput(before input: Date) -> Date? { anchor.addingTimeInterval((input.timeIntervalSince(anchor) - 1e-4).rounded(.up) - 1) }
    public func input(after input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextUp) }
    public func input(before input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextDown) }
  }
  public struct DateReference: DiscreteFormatStyle, Hashable, Sendable {
    private let date: Date, allowed: Set<Date.RelativeFormatStyle.Field>, threshold: Date.RelativeFormatStyle.Field
    /// 0: in full, 1: abbreviated, 2: narrow.
    fileprivate var fields: Int, width = 0
    private var locale = Locale.autoupdatingCurrent, calendar = Calendar.autoupdatingCurrent
    public init(to date: Date, allowedFields: Set<Date.RelativeFormatStyle.Field> = [.year, .month, .day, .hour, .minute], maxFieldCount: Int = 2, thresholdField: Date.RelativeFormatStyle.Field = .day) {
      self.date = date; allowed = allowedFields; fields = maxFieldCount; threshold = thresholdField
    }
    /// UNDOCUMENTED but for the day: a field is good for as long as the next one takes.
    private var reach: Double {
      switch threshold { case .year: .infinity; case .month: 365 * 86400; case .week, .day: 30 * 86400; case .hour: 86400; case .minute: 3600; default: 60 }
    }
    public func format(_ value: Date) -> AttributedString {
      if abs(date.timeIntervalSince(value)) < reach {
        return AttributedString(Date.AnchoredRelativeFormatStyle(anchor: date, allowedFields: allowed, presentation: .named, unitsStyle: width == 0 ? .wide : width == 1 ? .abbreviated : .narrow, locale: locale, calendar: calendar).format(value))
      }
      var f = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
      // What it shares with the input goes from the front: the year, then the month.
      if calendar.component(.year, from: date) != calendar.component(.year, from: value) {
        f = f.year(); if fields > 1 { f = f.month(width == 0 ? .wide : .abbreviated) }; if fields > 2 { f = f.day() }
      } else { f = f.month(width == 0 ? .wide : .abbreviated); if fields > 1 { f = f.day().weekday(width == 0 ? .wide : .abbreviated) } }
      return AttributedString(f.format(date))
    }
    public func locale(_ locale: Locale) -> DateReference { var s = self; s.locale = locale; return s }
    public func calendar(_ calendar: Calendar) -> DateReference { var s = self; s.calendar = calendar; return s }
    /// Whole minutes from the date, or seconds where they count.
    private var step: Double { allowed.contains(.second) ? 1 : 60 }
    public func discreteInput(after input: Date) -> Date? { date.addingTimeInterval(((input.timeIntervalSince(date) / step + 1e-4).rounded(.down) + 1) * step) }
    public func discreteInput(before input: Date) -> Date? { date.addingTimeInterval(((input.timeIntervalSince(date) / step - 1e-4).rounded(.up) - 1) * step) }
    public func input(after input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextUp) }
    public func input(before input: Date) -> Date? { Date(timeIntervalSinceReferenceDate: input.timeIntervalSinceReferenceDate.nextDown) }
  }
}
#if canImport(UIKit)
/// Shorter words, and at last one field alone.
extension SystemFormatStyle.DateOffset: _ApxNarrows {
  var narrower: [Self] { var all = [1, 2].map { w in var s = self; s.width = w; return s }; if fields > 1 { var s = all[1]; s.fields = 1; all.append(s) }; return all }
}
extension SystemFormatStyle.DateReference: _ApxNarrows {
  var narrower: [Self] { var all = [1, 2].map { w in var s = self; s.width = w; return s }; if fields > 1 { var s = all[1]; s.fields = 1; all.append(s) }; return all }
}
#endif
extension FormatStyle where Self == SystemFormatStyle.Stopwatch {
  public static func stopwatch(startingAt startDate: Date, showsHours: Bool = true, maxFieldCount: Int = 4, maxPrecision: Duration = .milliseconds(10)) -> Self { Self(startingAt: startDate, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision) }
}
extension FormatStyle where Self == SystemFormatStyle.Timer {
  public static func timer(countingDownIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) -> Self { Self(countingDownIn: interval, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision) }
  public static func timer(countingUpIn interval: Range<Date>, showsHours: Bool = true, maxFieldCount: Int = 3, maxPrecision: Duration = .seconds(1)) -> Self { Self(countingUpIn: interval, showsHours: showsHours, maxFieldCount: maxFieldCount, maxPrecision: maxPrecision) }
}
extension FormatStyle where Self == SystemFormatStyle.DateOffset {
  public static func offset(to anchor: Date, allowedFields: Set<Date.ComponentsFormatStyle.Field> = [.year, .month, .week, .day, .hour, .minute, .second], maxFieldCount: Int = 2, sign: NumberFormatStyleConfiguration.SignDisplayStrategy = .automatic) -> Self { Self(to: anchor, allowedFields: allowedFields, maxFieldCount: maxFieldCount, sign: sign) }
}
extension FormatStyle where Self == SystemFormatStyle.DateReference {
  public static func reference(to date: Date, allowedFields: Set<Date.RelativeFormatStyle.Field> = [.year, .month, .day, .hour, .minute], maxFieldCount: Int = 2, thresholdField: Date.RelativeFormatStyle.Field = .day) -> Self { Self(to: date, allowedFields: allowedFields, maxFieldCount: maxFieldCount, thresholdField: thresholdField) }
}
