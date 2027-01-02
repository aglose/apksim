// Text of an AttributedString and of a formatted value, and SwiftUI's attributes. Foundation finds the scope by its symbol.
#if canImport(UIKit)
import CoreGraphics
import DeveloperToolsSupport
import Foundation
import UIKit

extension AttributeScopes {
  public var swiftUI: SwiftUIAttributes.Type { SwiftUIAttributes.self }
  /// Not here: Accessibility's attributes, whose framework has no Swift side yet.
  public struct SwiftUIAttributes: AttributeScope {
    public let font: FontAttribute
    public let foregroundColor: ForegroundColorAttribute
    public let backgroundColor: BackgroundColorAttribute
    public let strikethroughStyle: StrikethroughStyleAttribute
    public let underlineStyle: UnderlineStyleAttribute
    public let kern: KerningAttribute
    public let tracking: TrackingAttribute
    public let baselineOffset: BaselineOffsetAttribute
    public let lineHeight: CoreTextAttributes.LineHeightAttribute
    public let alignment: CoreTextAttributes.TextAlignmentAttribute
    public let uiKit: UIKitAttributes
    public let foundation: FoundationAttributes
  }
}
extension AttributeDynamicLookup {
  public subscript<T: AttributedStringKey>(dynamicMember keyPath: KeyPath<AttributeScopes.SwiftUIAttributes, T>) -> T { self[T.self] }
}
/// UNDOCUMENTED: the names of the keys, which a program sees in `AttributedString.description` and as keys of an NSAttributedString.
extension AttributeScopes.SwiftUIAttributes {
  @frozen public enum FontAttribute: AttributedStringKey { public typealias Value = Font; public static let name = "SwiftUI.Font" }
  @frozen public enum ForegroundColorAttribute: AttributedStringKey { public typealias Value = Color; public static let name = "SwiftUI.ForegroundColor" }
  @frozen public enum BackgroundColorAttribute: AttributedStringKey { public typealias Value = Color; public static let name = "SwiftUI.BackgroundColor" }
  @frozen public enum StrikethroughStyleAttribute: AttributedStringKey { public typealias Value = Text.LineStyle; public static let name = "SwiftUI.StrikethroughStyle" }
  @frozen public enum UnderlineStyleAttribute: AttributedStringKey { public typealias Value = Text.LineStyle; public static let name = "SwiftUI.UnderlineStyle" }
  @frozen public enum KerningAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.Kern" }
  @frozen public enum TrackingAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.Tracking" }
  @frozen public enum BaselineOffsetAttribute: AttributedStringKey { public typealias Value = CGFloat; public static let name = "SwiftUI.BaselineOffset" }
}

final class _ApxAttributedStorage: _ApxTextStorage {
  let text: AttributedString
  init(_ s: AttributedString) { text = s }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxAttributedStorage)?.text == text }
  override func runs(_ e: EnvironmentValues, _ outer: _ApxTextLook) -> [_ApxTextRun] {
    typealias Ours = AttributeScopes.SwiftUIAttributes
    typealias Kit = AttributeScopes.UIKitAttributes
    return text.runs.map { r in
      var l = outer
      if let f = r[Kit.FontAttribute.self] { l.font = Font(f).look; l.more = _ApxFontChanges() }
      if let c = r[Kit.ForegroundColorAttribute.self] { l.fill = .native(c) }
      if let c = r[Kit.BackgroundColorAttribute.self] { l.background = .native(c) }
      if let k = r[Kit.KernAttribute.self] ?? r[Kit.TrackingAttribute.self] { l.kerning = k }
      if let b = r[Kit.BaselineOffsetAttribute.self] { l.baseline = b }
      if let u = r[Kit.UnderlineStyleAttribute.self] { l.underline = Text.LineStyle(nsUnderlineStyle: u) }
      if let s = r[Kit.StrikethroughStyleAttribute.self] { l.strikethrough = Text.LineStyle(nsUnderlineStyle: s) }
      if let u = r.link { l.fill = e.tintStyle.box.fill(e, 0); l.link = u }
      if let f = r[Ours.FontAttribute.self] { l.font = f.look; l.more = _ApxFontChanges() }
      if let c = r[Ours.ForegroundColorAttribute.self] { l.fill = c.box.kind.fill(e) }
      if let c = r[Ours.BackgroundColorAttribute.self] { l.background = c.box.kind.fill(e) }
      if let u = r[Ours.UnderlineStyleAttribute.self] { l.underline = u }
      if let s = r[Ours.StrikethroughStyleAttribute.self] { l.strikethrough = s }
      if let k = r[Ours.KerningAttribute.self] ?? r[Ours.TrackingAttribute.self] { l.kerning = k }
      if let b = r[Ours.BaselineOffsetAttribute.self] { l.baseline = b }
      if let h = r[AttributeScopes.CoreTextAttributes.LineHeightAttribute.self] { l.lineHeight = h }
      if let a = r[AttributeScopes.CoreTextAttributes.TextAlignmentAttribute.self] { l.alignment = a }
      if let i = r.inlinePresentationIntent {
        if i.contains(.stronglyEmphasized) { l.more.weight = .bold }
        if i.contains(.emphasized) { l.more.italic = true }
        if i.contains(.strikethrough) { l.strikethrough = .single }
        if i.contains(.code) { l.more.monospaced = true }
      }
      return _ApxTextRun(string: String(text[r.range].characters), look: l)
    }
  }
}
/// A value with its format, which is asked again when the locale is another.
final class _ApxFormatStorage<F: FormatStyle>: _ApxTextStorage where F.FormatInput: Equatable, F.FormatOutput == String {
  let input: F.FormatInput, format: F
  init(_ i: F.FormatInput, _ f: F) { input = i; format = f }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxFormatStorage<F>).map { _apxSame($0.input, input) && _apxSame($0.format, format) } ?? false }
  override var narrower: [_ApxTextStorage] { format.allNarrower.map { _ApxFormatStorage(input, $0) } }
  /// The format's own locale counts unless the environment has another than the program.
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    [_ApxTextRun(string: (e.locale == .autoupdatingCurrent || e.locale == .current ? format : format.locale(e.locale)).format(input), look: l)]
  }
}
final class _ApxResourceStorage: _ApxTextStorage {
  let resource: LocalizedStringResource
  init(_ r: LocalizedStringResource) { resource = r }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxResourceStorage)?.resource == resource }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    var r = resource
    if let own = e.ownLocale { r.locale = own }
    return _ApxAttributedStorage(AttributedString(localized: r)).runs(e, l)
  }
}
extension Text {
  public struct DateStyle: Equatable, Sendable {
    enum Kind { case time, date, relative, offset, timer }
    let kind: Kind
    public static let time = DateStyle(kind: .time)
    public static let date = DateStyle(kind: .date)
    public static let relative = DateStyle(kind: .relative)
    public static let offset = DateStyle(kind: .offset)
    public static let timer = DateStyle(kind: .timer)
  }
}
/// UNDOCUMENTED: how long a date is written, and how long the words of a time from now are; the documentation has "2 hours, 23 minutes".
final class _ApxDateStorage: _ApxTextStorage {
  let date: Date, style: Text.DateStyle
  init(_ d: Date, _ s: Text.DateStyle) { date = d; style = s }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxDateStorage).map { $0.date == date && $0.style == style } ?? false }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] { [_ApxTextRun(string: string(e), look: l)] }
  override var next: Date? { style == .date || style == .time ? nil : _apxNextSecond(from: date) }
  private func string(_ e: EnvironmentValues) -> String {
    let l = e.locale, left = date.timeIntervalSinceNow, s = Int(abs(left).rounded())
    switch style.kind {
    case .date, .time:
      let f = DateFormatter()
      f.calendar = e.fullCalendar; f.timeZone = e.timeZone
      f.locale = l; f.dateStyle = style == .date ? .long : .none; f.timeStyle = style == .time ? .short : .none
      return f.string(from: date)
    case .timer: return _apxClock(s, hours: true)
    case .relative: return words(s, 2, e)
    case .offset: return (left >= 0 ? "+" : "-") + words(s, 1, e)
    }
  }
  /// From a month on in years and months, as the documentation has "1 year, 1 month".
  private func words(_ s: Int, _ n: Int, _ e: EnvironmentValues) -> String {
    let l = e.locale, c = e.fullCalendar, now = Date()
    if s >= 28 * 86400 {
      let d = c.dateComponents([.year, .month], from: min(date, now), to: max(date, now))
      if (d.year ?? 0) > 0 || (d.month ?? 0) > 0 {
        let f = DateComponentsFormatter()
        f.calendar = c; f.unitsStyle = .full; f.allowedUnits = [.year, .month]; f.maximumUnitCount = n; f.zeroFormattingBehavior = .dropAll
        if let t = f.string(from: d) { return t }
      }
    }
    return Duration.seconds(s).formatted(.units(allowed: [.weeks, .days, .hours, .minutes, .seconds], width: .wide, maximumUnitCount: n, fractionalPart: .hide(rounded: .down)).locale(l))
  }
}
/// The next time that is whole seconds from `d`, a little after it.
func _apxNextSecond(from d: Date) -> Date {
  let now = Date(), part = now.timeIntervalSince(d) + 0.5
  return now.addingTimeInterval(1 - (part - part.rounded(.down)) + 0.01)
}
func _apxClock(_ s: Int, hours: Bool) -> String {
  let two = { (n: Int) in n < 10 ? "0\(n)" : "\(n)" }
  return s >= 3600 && hours ? "\(s / 3600):\(two(s / 60 % 60)):\(two(s % 60))" : "\(s / 60):\(two(s % 60))"
}
/// The time in an interval that is left, or gone, until it ends or stops.
final class _ApxTimerStorage: _ApxTextStorage {
  let range: ClosedRange<Date>, pause: Date?, down: Bool, hours: Bool
  init(_ r: ClosedRange<Date>, _ p: Date?, _ d: Bool, _ h: Bool) { range = r; pause = p; down = d; hours = h }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxTimerStorage).map { $0.range == range && $0.pause == pause && $0.down == down && $0.hours == hours } ?? false }
  override var next: Date? {
    let now = Date()
    if now >= range.upperBound || pause.map({ now >= $0 }) == true { return nil }
    return now < range.lowerBound ? range.lowerBound : _apxNextSecond(from: range.lowerBound)
  }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    let now = max(range.lowerBound, min(range.upperBound, min(Date(), pause ?? .distantFuture)))
    return [_ApxTextRun(string: _apxClock(Int((down ? range.upperBound.timeIntervalSince(now) : now.timeIntervalSince(range.lowerBound)).rounded()), hours: hours), look: l)]
  }
}
/// From one time to another, as short as the locale lets it be.
final class _ApxIntervalStorage: _ApxTextStorage {
  let from: Date, to: Date
  init(_ a: Date, _ b: Date) { from = a; to = b }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxIntervalStorage).map { $0.from == from && $0.to == to } ?? false }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    let f = DateIntervalFormatter()
    f.calendar = e.fullCalendar; f.timeZone = e.timeZone
    f.locale = e.locale; f.dateStyle = e.fullCalendar.isDate(from, inSameDayAs: to) ? .none : .medium; f.timeStyle = .short
    return [_ApxTextRun(string: f.string(from: from, to: to), look: l)]
  }
}
/// A value that a Formatter of the app's writes, each time that it is shown.
final class _ApxFormatterStorage: _ApxTextStorage {
  let value: Any, object: NSObject?, formatter: Formatter
  init(_ v: Any, _ f: Formatter) { value = v; object = v as? NSObject; formatter = f }
  override func isSame(_ o: _ApxTextStorage) -> Bool { (o as? _ApxFormatterStorage).map { $0.formatter === formatter && object != nil && _apxSame($0.object, object) } ?? false }
  override func runs(_ e: EnvironmentValues, _ l: _ApxTextLook) -> [_ApxTextRun] {
    let s = formatter.string(for: value)
    if s == nil { _apxGap("a Text whose \(type(of: formatter)) has no string for its \(type(of: value))") }
    return [_ApxTextRun(string: s ?? "", look: l)]
  }
}

extension Text {
  /// Disfavoured, as this type can be made of a literal as well: `Text("Hello")` is a key.
  @_disfavoredOverload public init(_ attributedContent: AttributedString) { self.init(_apx: _ApxAttributedStorage(attributedContent)) }
  public init<F: FormatStyle>(_ input: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { self.init(_apx: _ApxFormatStorage(input, format)) }
  @available(iOS 16, *) @_disfavoredOverload public init(_ resource: LocalizedStringResource) { self.init(_apx: _ApxResourceStorage(resource)) }
  public init(_ date: Date, style: DateStyle) { self.init(_apx: _ApxDateStorage(date, style)) }
  public init(timerInterval: ClosedRange<Date>, pauseTime: Date? = nil, countsDown: Bool = true, showsHours: Bool = true) { self.init(_apx: _ApxTimerStorage(timerInterval, pauseTime, countsDown, showsHours)) }
  public init(_ dates: ClosedRange<Date>) { self.init(_apx: _ApxIntervalStorage(dates.lowerBound, dates.upperBound)) }
  public init(_ interval: DateInterval) { self.init(_apx: _ApxIntervalStorage(interval.start, interval.end)) }
  public init<Subject: ReferenceConvertible>(_ subject: Subject, formatter: Formatter) { self.init(_apx: _ApxFormatterStorage(subject, formatter)) }
  public init<Subject: NSObject>(_ subject: Subject, formatter: Formatter) { self.init(_apx: _ApxFormatterStorage(subject, formatter)) }
}
/// Each is a text in the text: "%@" in the key.
extension LocalizedStringKey.StringInterpolation {
  public mutating func appendInterpolation(_ attributedString: AttributedString) { appendInterpolation(Text(attributedString)) }
  @available(iOS 16, *) public mutating func appendInterpolation(_ resource: LocalizedStringResource) { appendInterpolation(Text(resource)) }
  public mutating func appendInterpolation<F: FormatStyle>(_ input: F.FormatInput, format: F) where F.FormatInput: Equatable, F.FormatOutput == String { appendInterpolation(Text(input, format: format)) }
  public mutating func appendInterpolation(_ date: Date, style: Text.DateStyle) { appendInterpolation(Text(date, style: style)) }
  public mutating func appendInterpolation(_ dates: ClosedRange<Date>) { appendInterpolation(Text(dates)) }
  public mutating func appendInterpolation(_ interval: DateInterval) { appendInterpolation(Text(interval)) }
  public mutating func appendInterpolation<Subject: ReferenceConvertible>(_ subject: Subject, formatter: Formatter? = nil) {
    appendInterpolation(formatter.map { Text(subject, formatter: $0) } ?? Text(verbatim: subject.description))
  }
  public mutating func appendInterpolation<Subject: NSObject>(_ subject: Subject, formatter: Formatter? = nil) {
    appendInterpolation(formatter.map { Text(subject, formatter: $0) } ?? Text(verbatim: subject.description))
  }
}

extension Text.LineStyle {
  public init?(nsUnderlineStyle: NSUnderlineStyle) {
    if nsUnderlineStyle.isEmpty { return nil }
    let r = nsUnderlineStyle.rawValue & 0x700
    self.init(pattern: r == NSUnderlineStyle.patternDot.rawValue ? .dot : r == NSUnderlineStyle.patternDash.rawValue ? .dash : r == NSUnderlineStyle.patternDashDot.rawValue ? .dashDot : r == NSUnderlineStyle.patternDashDotDot.rawValue ? .dashDotDot : .solid)
  }
}
extension Color { public init(_ resource: ColorResource) { self.init(resource._apx.name, bundle: resource._apx.bundle) } }
extension Image { public init(_ resource: ImageResource) { self.init(resource._apx.name, bundle: resource._apx.bundle) } }
#endif
