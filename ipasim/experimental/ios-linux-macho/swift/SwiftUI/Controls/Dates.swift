// DatePicker, MultiDatePicker and ColorPicker.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct DatePickerComponents: OptionSet, Sendable {
  public let rawValue: UInt
  public init(rawValue: UInt) { self.rawValue = rawValue }
  public static let hourAndMinute = DatePickerComponents(rawValue: 1), date = DatePickerComponents(rawValue: 2)
}
public struct DatePicker<Label: View>: View {
  public typealias Components = DatePickerComponents
  let selection: Binding<Date>, from: Date?, to: Date?, components: DatePickerComponents, label: Label
  nonisolated init(_ s: Binding<Date>, _ f: Date?, _ t: Date?, _ c: DatePickerComponents, _ l: Label) { selection = s; from = f; to = t; components = c; label = l }
  nonisolated public init(selection: Binding<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date], @ViewBuilder label: () -> Label) { self.init(selection, nil, nil, displayedComponents, label()) }
  nonisolated public init(selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date], @ViewBuilder label: () -> Label) { self.init(selection, range.lowerBound, range.upperBound, displayedComponents, label()) }
  nonisolated public init(selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date], @ViewBuilder label: () -> Label) { self.init(selection, range.lowerBound, nil, displayedComponents, label()) }
  nonisolated public init(selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date], @ViewBuilder label: () -> Label) { self.init(selection, nil, range.upperBound, displayedComponents, label()) }
  public var body: some View {
    _ApxStyledControl(DatePickerStyleConfiguration(label: .init(_apx: AnyView(label)), selection: selection, minimumDate: from, maximumDate: to, displayedComponents: components)) {
      AnyView(DefaultDatePickerStyle().makeBody(configuration: $0))
    }
  }
}
extension DatePicker where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, nil, nil, displayedComponents, Text(titleKey)) }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, range.lowerBound, range.upperBound, displayedComponents, Text(titleKey)) }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, range.lowerBound, nil, displayedComponents, Text(titleKey)) }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, nil, range.upperBound, displayedComponents, Text(titleKey)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, nil, nil, displayedComponents, Text(title)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Date>, in range: ClosedRange<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, range.lowerBound, range.upperBound, displayedComponents, Text(title)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Date>, in range: PartialRangeFrom<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, range.lowerBound, nil, displayedComponents, Text(title)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Date>, in range: PartialRangeThrough<Date>, displayedComponents: DatePickerComponents = [.hourAndMinute, .date]) { self.init(selection, nil, range.upperBound, displayedComponents, Text(title)) }
}
extension DatePicker where Label == DatePickerStyleConfiguration.Label {
  /// In the body of a style: the picker itself, in the style around it.
  nonisolated public init(_ c: DatePickerStyleConfiguration) { self.init(c.$selection, c.minimumDate, c.maximumDate, c.displayedComponents, c.label) }
}

public struct DatePickerStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let label: Label
  @Binding public var selection: Date
  public var minimumDate: Date?
  public var maximumDate: Date?
  public var displayedComponents: DatePickerComponents
}
public protocol DatePickerStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = DatePickerStyleConfiguration
}
public struct DefaultDatePickerStyle: DatePickerStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { CompactDatePickerStyle().makeBody(configuration: configuration) } }
public struct CompactDatePickerStyle: DatePickerStyle { nonisolated public init() {}; public func makeBody(configuration c: Configuration) -> some View { _ApxControlRow(c.label) { _ApxDateWell(configuration: c, style: .compact) } } }
/// Documented: the label is not shown. It names the calendar.
public struct GraphicalDatePickerStyle: DatePickerStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View { VStack(spacing: 0) { _ApxControlLabel(label: c.label, isHidden: true); _ApxDateWell(configuration: c, style: .inline) }.modifier(_ApxNamedControl()) }
}
public struct WheelDatePickerStyle: DatePickerStyle { nonisolated public init() {}; public func makeBody(configuration c: Configuration) -> some View { _ApxControlRow(c.label) { _ApxDateWell(configuration: c, style: .wheels) } } }
extension DatePickerStyle where Self == DefaultDatePickerStyle { @inlinable nonisolated public static var automatic: DefaultDatePickerStyle { DefaultDatePickerStyle() } }
extension DatePickerStyle where Self == CompactDatePickerStyle { @inlinable nonisolated public static var compact: CompactDatePickerStyle { CompactDatePickerStyle() } }
extension DatePickerStyle where Self == GraphicalDatePickerStyle { @inlinable nonisolated public static var graphical: GraphicalDatePickerStyle { GraphicalDatePickerStyle() } }
extension DatePickerStyle where Self == WheelDatePickerStyle { @inlinable nonisolated public static var wheel: WheelDatePickerStyle { WheelDatePickerStyle() } }
extension View {
  nonisolated public func datePickerStyle<S: DatePickerStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, DatePickerStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}

struct _ApxDateWell: View {
  typealias Body = Never
  let configuration: DatePickerStyleConfiguration, style: UIDatePickerStyle
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxDatesNode ?? _ApxDatesNode(v, cx)
    n.context = cx; n.value = v; n.setUp(); return n
  }
}
final class _ApxDatesNode: _ApxValueNode<UIDatePicker> {
  var value: _ApxDateWell
  init(_ v: _ApxDateWell, _ cx: _ApxContext) {
    value = v; super.init(UIDatePicker(), cx)
    on(ui, .valueChanged, -10) { [weak self] in guard let self else { return }; self.value.configuration.$selection.write(self.ui.date); self.syncLater() }
  }
  func setUp() {
    let c = value.configuration, e = context.environment
    let mode: UIDatePicker.Mode = c.displayedComponents == .date ? .date : c.displayedComponents == .hourAndMinute ? .time : .dateAndTime
    if ui.datePickerMode != mode { ui.datePickerMode = mode; sizeChanged() }
    if ui.preferredDatePickerStyle != value.style { ui.preferredDatePickerStyle = value.style; sizeChanged() }
    if ui.minimumDate != c.minimumDate { ui.minimumDate = c.minimumDate }
    if ui.maximumDate != c.maximumDate { ui.maximumDate = c.maximumDate }
    if let l = e.ownLocale, ui.locale != l { ui.locale = l; sizeChanged() }
    if let c = e.ownCalendar, ui.calendar != c { ui.calendar = c; sizeChanged() }
    if let z = e.ownZone, ui.timeZone != z { ui.timeZone = z; sizeChanged() }
    ui.tintColor = e.tintColorNow; ui.isEnabled = e.isEnabled
    sync()
  }
  override func sync() { let d = value.configuration.selection; if ui.date != d { ui.setDate(d, animated: false); sizeChanged() } }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let s = ui.sizeThatFits(CGSize(width: p.width.map { min($0, 1e4) } ?? 320, height: 1e4))
    if value.style == .compact { return s }
    return CGSize(width: max(s.width, p.width.map { $0 == .infinity ? 0 : $0 } ?? 0), height: s.height)
  }
}

// MARK: MultiDatePicker

/// A month with its days as buttons. UNDOCUMENTED: that nothing but the month's own days is shown, and all distances.
public struct MultiDatePicker<Label: View>: View {
  let selection: Binding<Set<DateComponents>>, from: Date?, to: Date?, label: Label
  @State private var month = Date()
  nonisolated init(_ s: Binding<Set<DateComponents>>, _ f: Date?, _ t: Date?, _ l: Label) { selection = s; from = f; to = t; label = l }
  nonisolated public init(selection: Binding<Set<DateComponents>>, @ViewBuilder label: () -> Label) { self.init(selection, nil, nil, label()) }
  nonisolated public init(selection: Binding<Set<DateComponents>>, in bounds: Range<Date>, @ViewBuilder label: () -> Label) { self.init(selection, bounds.lowerBound, bounds.upperBound.addingTimeInterval(-1), label()) }
  nonisolated public init(selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>, @ViewBuilder label: () -> Label) { self.init(selection, bounds.lowerBound, nil, label()) }
  nonisolated public init(selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>, @ViewBuilder label: () -> Label) { self.init(selection, nil, bounds.upperBound.addingTimeInterval(-1), label()) }
  @Environment(\.fullCalendar) private var calendar
  /// The weeks of the month; nil: a day of another one.
  private var weeks: [[Int?]] {
    let c = calendar, first = c.date(from: c.dateComponents([.year, .month], from: month))!
    let before = (c.component(.weekday, from: first) - c.firstWeekday + 7) % 7, count = c.range(of: .day, in: .month, for: first)!.count
    let all = [Int?](repeating: nil, count: before) + (1...count).map { $0 }
    return stride(from: 0, to: all.count, by: 7).map { s in (0..<7).map { s + $0 < all.count ? all[s + $0] : nil } }
  }
  private func parts(_ day: Int) -> DateComponents { var d = calendar.dateComponents([.era, .year, .month], from: month); d.day = day; d.calendar = calendar; return d }
  private func isOn(_ day: Int) -> Bool {
    let p = parts(day)
    return selection.wrappedValue.contains { $0.year == p.year && $0.month == p.month && $0.day == day }
  }
  private func isAllowed(_ day: Int) -> Bool {
    guard let d = calendar.date(from: parts(day)), let next = calendar.date(byAdding: .day, value: 1, to: d) else { return false }
    return (from.map { next > $0 } ?? true) && (to.map { d <= $0 } ?? true)
  }
  private func toggle(_ day: Int) {
    let p = parts(day), same = selection.wrappedValue.filter { $0.year == p.year && $0.month == p.month && $0.day == day }
    if same.isEmpty { selection.wrappedValue.insert(p) } else { selection.wrappedValue.subtract(same) }
  }
  private func turn(_ by: Int) { month = calendar.date(byAdding: .month, value: by, to: month) ?? month }
  private var locale: Locale { calendar.locale ?? .current }
  /// The month and the year in the order that the locale has them.
  private var title: String {
    let f = DateFormatter()
    f.locale = locale; f.calendar = calendar; f.timeZone = calendar.timeZone; f.setLocalizedDateFormatFromTemplate("yMMMM")
    return f.string(from: month)
  }
  private var names: [String] { let s = calendar.shortStandaloneWeekdaySymbols, f = calendar.firstWeekday - 1; return Array(s[f...] + s[..<f]) }
  public var body: some View {
    VStack(spacing: 6) {
      HStack(spacing: 24) {
        _ApxControlLabel(label: label, isHidden: true)
        Text(verbatim: title).font(.headline)
        Spacer(minLength: 0)
        Button { turn(-1) } label: { Image(systemName: "chevron.backward") }.accessibilityLabel(Text("Previous Month"))
        Button { turn(1) } label: { Image(systemName: "chevron.forward") }.accessibilityLabel(Text("Next Month"))
      }
      HStack(spacing: 0) { ForEach(names, id: \.self) { Text(verbatim: $0.uppercased(with: locale)).lineLimit(1).minimumScaleFactor(0.5).font(.caption2).foregroundStyle(.secondary).frame(maxWidth: .infinity) } }
      ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
        HStack(spacing: 0) { ForEach(0..<7, id: \.self) { i in day(week[i]).frame(maxWidth: .infinity) } }
      }
    }
  }
  @ViewBuilder private func day(_ d: Int?) -> some View {
    if let d {
      let on = isOn(d)
      Button { toggle(d) } label: {
        Text(verbatim: _apxDigits(d, 1, locale)).lineLimit(1).minimumScaleFactor(0.4).font(on ? .body.weight(.semibold) : .body).foregroundStyle(on ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.primary)).frame(width: 40, height: 40)
          .modifier(_ApxPlate(style: AnyShapeStyle(TintShapeStyle()), opacity: on ? 0.15 : 0, corner: .circle))
      }.buttonStyle(PlainButtonStyle()).disabled(!isAllowed(d)).accessibilityAddTraits(on ? .isSelected : [])
    } else { Text(verbatim: " ").frame(width: 40, height: 40) }
  }
}
extension MultiDatePicker where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>) { self.init(selection, nil, nil, Text(titleKey)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>) { self.init(selection, nil, nil, Text(title)) }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: Range<Date>) { self.init(selection: selection, in: bounds) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: Range<Date>) { self.init(selection: selection, in: bounds) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>) { self.init(selection: selection, in: bounds) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeFrom<Date>) { self.init(selection: selection, in: bounds) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>) { self.init(selection: selection, in: bounds) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Set<DateComponents>>, in bounds: PartialRangeUpTo<Date>) { self.init(selection: selection, in: bounds) { Text(title) } }
}

// MARK: ColorPicker

/// Not frozen: apps take the value from its initializer by address.
public struct ColorPicker<Label: View>: View {
  var _apx: _ApxColorPicker<Label>
  nonisolated public init(selection: Binding<Color>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Label) {
    _apx = _ApxColorPicker(selection, supportsOpacity, label())
  }
  nonisolated public init(selection: Binding<CGColor>, supportsOpacity: Bool = true, @ViewBuilder label: () -> Label) {
    _apx = _ApxColorPicker(Binding(get: { Color(cgColor: selection.wrappedValue) }, set: { selection.wrappedValue = UIColor($0).cgColor }), supportsOpacity, label())
  }
  public var body: some View { _ApxControlRow(_apx.label) { _ApxWell(selection: _apx.selection, supportsOpacity: _apx.supportsOpacity) } }
}
extension ColorPicker where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<Color>, supportsOpacity: Bool = true) { self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<Color>, supportsOpacity: Bool = true) { self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<CGColor>, supportsOpacity: Bool = true) { self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<CGColor>, supportsOpacity: Bool = true) { self.init(selection: selection, supportsOpacity: supportsOpacity) { Text(title) } }
}
@usableFromInline final class _ApxColorPicker<Label> {
  let selection: Binding<Color>, supportsOpacity: Bool, label: Label
  init(_ s: Binding<Color>, _ o: Bool, _ l: Label) { selection = s; supportsOpacity = o; label = l }
}
struct _ApxWell: View {
  typealias Body = Never
  let selection: Binding<Color>, supportsOpacity: Bool
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxWellNode ?? _ApxWellNode(v, cx)
    n.context = cx; n.value = v; n.ui.supportsAlpha = v.supportsOpacity; n.ui.isEnabled = cx.environment.isEnabled
    n.sync(); return n
  }
}
final class _ApxWellNode: _ApxValueNode<UIColorWell> {
  var value: _ApxWell
  init(_ v: _ApxWell, _ cx: _ApxContext) {
    value = v; super.init(UIColorWell(frame: .zero), cx)
    on(ui, .valueChanged, -10) { [weak self] in guard let self else { return }; if let c = self.ui.selectedColor { self.value.selection.write(Color(uiColor: c)) }; self.syncLater() }
  }
  override func sync() { let c = value.selection.wrappedValue.box.kind.fill(context.environment).uiColor; if ui.selectedColor != c { ui.selectedColor = c } }
  override func measure(_ p: ProposedViewSize) -> CGSize { ui.intrinsicContentSize }
}
#endif
