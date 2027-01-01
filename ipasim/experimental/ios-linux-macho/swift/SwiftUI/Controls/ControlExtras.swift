// Modifiers and types of iOS 17.5, 18 and 26 around controls, text input and hardware. What needs hardware or a service that is not here
// is accepted, and says so once.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: Writing Tools: there is no model here that could write

public struct WritingToolsBehavior: Hashable, Sendable {
  let name: String
  public static let automatic = WritingToolsBehavior(name: "automatic"), complete = WritingToolsBehavior(name: "complete"), limited = WritingToolsBehavior(name: "limited"), disabled = WritingToolsBehavior(name: "disabled")
}
extension EnvironmentValues {
  private enum Writing {}
  private enum Affinity {}
  private enum Thumb {}
  private enum Active {}
  private enum Variable {}
  private enum Detail {}
  public internal(set) var writingToolsBehavior: WritingToolsBehavior? { get { self[_ApxKey(Writing.self, nil)] } set { self[_ApxKey(Writing.self, nil)] = newValue } }
  public var textSelectionAffinity: TextSelectionAffinity { get { self[_ApxKey(Affinity.self, .automatic)] } set { self[_ApxKey(Affinity.self, .automatic)] = newValue } }
  var sliderThumbVisibility: Visibility { get { self[_ApxKey(Thumb.self, .automatic)] } set { self[_ApxKey(Thumb.self, .automatic)] = newValue } }
  public var materialActiveAppearance: MaterialActiveAppearance { get { self[_ApxKey(Active.self, .automatic)] } set { self[_ApxKey(Active.self, .automatic)] = newValue } }
  public var symbolVariableValueMode: SymbolVariableValueMode? { get { self[_ApxKey(Variable.self, nil)] } set { self[_ApxKey(Variable.self, nil)] = newValue } }
  /// By the documentation always true, but on a Mac.
  public var appearsActive: Bool { get { self[_ApxKey(Detail.self, true)] } set { self[_ApxKey(Detail.self, true)] = newValue } }
  public var supportsRemoteScenes: Bool { false }
  /// What a user who chose nothing has. UNDOCUMENTED: which that is for a squeeze.
  public var preferredPencilDoubleTapAction: PencilPreferredAction { .switchEraser }
  public var preferredPencilSqueezeAction: PencilPreferredAction { .showContextualPalette }
}
extension View {
  nonisolated public func writingToolsBehavior(_ behavior: WritingToolsBehavior) -> some View {
    _apxGapped(behavior == .complete || behavior == .limited ? "writingToolsBehavior(.\(behavior.name)): there are no Writing Tools" : nil).environment(\.writingToolsBehavior, behavior)
  }
  nonisolated public func writingToolsAffordanceVisibility(_ visibility: Visibility) -> some View { _apxGapped(visibility == .visible ? "writingToolsAffordanceVisibility(.visible): there are no Writing Tools" : nil) }
}

// MARK: Text input

/// Documented for tvOS, macOS and visionOS only. An app that has them for iOS too gets its field without them.
extension View {
  nonisolated public func textInputSuggestions<S: View>(@ViewBuilder _ suggestions: () -> S) -> some View { _apxGapped("View.textInputSuggestions") }
  nonisolated public func textInputSuggestions<Data: RandomAccessCollection, Content: View>(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) -> some View where Data.Element: Identifiable { _apxGapped("View.textInputSuggestions") }
  nonisolated public func textInputSuggestions<Data: RandomAccessCollection, ID: Hashable, Content: View>(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) -> some View { _apxGapped("View.textInputSuggestions") }
  nonisolated public func textInputCompletion(_ completion: String) -> some View { self }
  /// UIKit's fields here put the cursor where the text says, with no second place at the end of a line.
  nonisolated public func textSelectionAffinity(_ affinity: TextSelectionAffinity) -> some View { environment(\.textSelectionAffinity, affinity) }
}
public struct TextInputFormattingControlPlacement {
  public struct Set: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let contextMenu = Set(rawValue: 1), inputAssistant = Set(rawValue: 2), all: Set = [.contextMenu, .inputAssistant], `default`: Set = [.contextMenu, .inputAssistant]
  }
}

// MARK: Pencil: there is none, so neither of them ever happens

public struct PencilPreferredAction: Hashable, Sendable {
  let n: Int
  public static let ignore = PencilPreferredAction(n: 0), switchEraser = PencilPreferredAction(n: 1), switchPrevious = PencilPreferredAction(n: 2), showColorPalette = PencilPreferredAction(n: 3)
  public static let showInkAttributes = PencilPreferredAction(n: 4), showContextualPalette = PencilPreferredAction(n: 5), runSystemShortcut = PencilPreferredAction(n: 6)
}
public struct PencilHoverPose: Hashable, Sendable {
  public let location: CGPoint, anchor: UnitPoint, zDistance: CGFloat, altitude: Angle, azimuth: Angle, roll: Angle
  public static func == (a: Self, b: Self) -> Bool { a.location == b.location && a.anchor == b.anchor && a.zDistance == b.zDistance && a.altitude == b.altitude && a.azimuth == b.azimuth && a.roll == b.roll }
  public func hash(into h: inout Hasher) { h.combine(location.x); h.combine(location.y); h.combine(zDistance); h.combine(altitude); h.combine(azimuth); h.combine(roll) }
}
public struct PencilDoubleTapGestureValue: Hashable, Sendable { public let hoverPose: PencilHoverPose? }
public struct PencilSqueezeGestureValue: Hashable, Sendable { public let hoverPose: PencilHoverPose? }
@frozen public enum PencilSqueezeGesturePhase: Equatable, Sendable { case active(PencilSqueezeGestureValue), ended(PencilSqueezeGestureValue), failed }
extension View {
  nonisolated public func onPencilDoubleTap(perform action: @escaping (_ value: PencilDoubleTapGestureValue) -> Void) -> some View { _apxGapped("onPencilDoubleTap: there is no Apple Pencil") }
  nonisolated public func onPencilSqueeze(perform action: @escaping (_ phase: PencilSqueezeGesturePhase) -> Void) -> some View { _apxGapped("onPencilSqueeze: there is no Apple Pencil") }
}

// MARK: Other hardware, other platforms

public struct HandGestureShortcut: Equatable, Sendable { public static let primaryAction = HandGestureShortcut() }
public struct ScrollInputKind: Equatable, Sendable {
  let n: Int
  public static let handGestureShortcut = ScrollInputKind(n: 0), look = ScrollInputKind(n: 1)
  public static func look(axes: Axis.Set) -> ScrollInputKind { ScrollInputKind(n: 1) }
}
public struct ScrollInputBehavior: Equatable, Sendable {
  let n: Int
  public static let automatic = ScrollInputBehavior(n: 0), enabled = ScrollInputBehavior(n: 1), disabled = ScrollInputBehavior(n: 2)
}
extension View {
  /// Of a watch.
  nonisolated public func handGestureShortcut(_ shortcut: HandGestureShortcut, isEnabled: Bool = true) -> some View { self }
  /// Hands and eyes are no input of a phone.
  nonisolated public func scrollInputBehavior(_ behavior: ScrollInputBehavior, for input: ScrollInputKind) -> some View { self }
  /// Nobody drags the edge of a window that fills the screen.
  nonisolated public func onInteractiveResizeChange(_ action: @escaping (Bool) -> Void) -> some View { self }
  /// All windows of a phone are active.
  nonisolated public func materialActiveAppearance(_ appearance: MaterialActiveAppearance) -> some View { environment(\.materialActiveAppearance, appearance) }
  nonisolated public func allowsWindowActivationEvents() -> some View { self }
  nonisolated public func allowsWindowActivationEvents(_ value: Bool?) -> some View { self }
  nonisolated public func windowToolbarFullScreenVisibility(_ visibility: WindowToolbarFullScreenVisibility) -> some View { self }
  nonisolated public func assistiveAccessNavigationIcon(_ icon: Image) -> some View { self }
  nonisolated public func assistiveAccessNavigationIcon(systemImage: String) -> some View { self }
  nonisolated public func sliderThumbVisibility(_ visibility: Visibility) -> some View { environment(\.sliderThumbVisibility, visibility) }
  /// A name is for UIKit's delegates, which here do not ask for it.
  nonisolated public func gesture<T: Gesture>(_ gesture: T, name: String, isEnabled: Bool = true) -> some View { self.gesture(gesture, isEnabled: isEnabled) }
  nonisolated public func highPriorityGesture<T: Gesture>(_ gesture: T, name: String, isEnabled: Bool = true) -> some View { highPriorityGesture(gesture, isEnabled: isEnabled) }
  nonisolated public func simultaneousGesture<T: Gesture>(_ gesture: T, name: String, isEnabled: Bool = true) -> some View { simultaneousGesture(gesture, isEnabled: isEnabled) }
}
public struct WindowToolbarFullScreenVisibility: Sendable {
  let n: Int
  public static let automatic = WindowToolbarFullScreenVisibility(n: 0), visible = WindowToolbarFullScreenVisibility(n: 1), onHover = WindowToolbarFullScreenVisibility(n: 2)
}
extension View {
  @inlinable nonisolated public func symbolVariableValueMode(_ mode: SymbolVariableValueMode?) -> some View { environment(\.symbolVariableValueMode, mode) }
}
extension Image {
  public func symbolVariableValueMode(_ mode: SymbolVariableValueMode?) -> Image { with { $0.variableMode = mode } }
}

// MARK: Haptics of a press, a release and a choice

extension SensoryFeedback {
  /// UNDOCUMENTED: how each of them feels. A phone has the light tap of a button for all.
  public struct PressFeedback: Hashable, Sendable {
    let name: String
    public static let button = PressFeedback(name: "button"), buttonIconOnly = PressFeedback(name: "buttonIconOnly"), slider = PressFeedback(name: "slider"), tab = PressFeedback(name: "tab"), toggle = PressFeedback(name: "toggle")
  }
  public struct ReleaseFeedback: Hashable, Sendable { let name: String; public static let slider = ReleaseFeedback(name: "slider") }
  public struct SelectionFeedback: Hashable, Sendable {
    let name: String
    public static let minimum = SelectionFeedback(name: "minimum"), maximum = SelectionFeedback(name: "maximum"), on = SelectionFeedback(name: "on"), off = SelectionFeedback(name: "off")
  }
  public static func press(_ feedback: PressFeedback) -> SensoryFeedback { SensoryFeedback(kind: .impact(0, 1), name: "press.\(feedback.name)") }
  public static func release(_ feedback: ReleaseFeedback) -> SensoryFeedback { SensoryFeedback(kind: .impact(0, 0.5), name: "release.\(feedback.name)") }
  public static func selection(_ feedback: SelectionFeedback) -> SensoryFeedback { SensoryFeedback(kind: .selection, name: "selection.\(feedback.name)") }
}

// MARK: Fonts

extension Font {
  /// What a font depends on beside itself. For a custom font that resolves with it.
  public struct Context: Hashable, CustomDebugStringConvertible, Sendable { let size: DynamicTypeSize; public var debugDescription: String { "Font.Context(\(size))" } }
  /// The font that is shown for this one.
  public struct Resolved: Hashable {
    let look: Look, font: UIFont
    public var ctFont: CTFont { CTFontCreateWithName(font.fontName as CFString, font.pointSize, nil) }
    public var pointSize: CGFloat { font.pointSize }
    public var weight: Weight { look.weight }
    public var width: Width { look.width ?? .standard }
    public var leading: Leading { .standard }                 // there is no other here
    public var isBold: Bool { look.weight.value >= Weight.bold.value || font.fontDescriptor.symbolicTraits.contains(.traitBold) }
    public var isItalic: Bool { look.italic || font.fontDescriptor.symbolicTraits.contains(.traitItalic) }
    public var isMonospaced: Bool { look.monospaced || look.design == .monospaced }
    public var isSmallCaps: Bool { look.caps == .small }
    public var isLowercaseSmallCaps: Bool { look.caps == .lowercase }
    public var isUppercaseSmallCaps: Bool { look.caps == .uppercase }
  }
  public func resolve(in context: Context) -> Resolved { let l = look; return Resolved(look: l, font: l.uiFont(context.size)) }
}
extension EnvironmentValues { public var fontResolutionContext: Font.Context { Font.Context(size: dynamicTypeSize) } }

// MARK: Ticks of a slider

public struct SliderTick<V: BinaryFloatingPoint>: Identifiable, Comparable, SliderTickContent {
  public struct ID: Hashable { let value: V }
  public typealias Value = V
  let value: V, label: AnyView?
  nonisolated public init(_ value: V) { self.value = value; label = nil }
  nonisolated public init(_ value: V, @ViewBuilder label: () -> some View) { self.value = value; self.label = AnyView(label()) }
  nonisolated public init(_ titleKey: LocalizedStringKey, _ value: V) { self.init(value) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init(_ title: some StringProtocol, _ value: V) { self.init(value) { Text(title) } }
  public var id: ID { ID(value: value) }
  public static func == (a: Self, b: Self) -> Bool { a.value == b.value }
  public static func < (a: Self, b: Self) -> Bool { a.value < b.value }
  public var body: [SliderTick<V>] { [self] }
}
public protocol SliderTickContent<Value> {
  associatedtype Value: BinaryFloatingPoint
  associatedtype Body: RandomAccessCollection where Body.Element == SliderTick<Value>
  var body: Body { get }
}
@frozen public struct TupleSliderTickContent<V: BinaryFloatingPoint, T>: SliderTickContent {                     // LAYOUT: guess
  public typealias Value = V
  public typealias TicksCollection = [SliderTick<V>]
  public var body: TicksCollection
  @usableFromInline init(_ b: TicksCollection) { body = b }
}
public struct SliderTickContentForEach<Data: RandomAccessCollection, ID: Hashable, Content: SliderTickContent>: SliderTickContent {
  public typealias Value = Content.Value
  public let body: [SliderTick<Content.Value>]
  nonisolated public init<V>(_ data: Data, id: KeyPath<Data.Element, ID>, @SliderTickBuilder<V> content: @escaping (Data.Element) -> Content) where V == Data.Element, Data.Element == Content.Value { body = data.flatMap { Array(content($0).body) } }
  nonisolated public init<V: Identifiable>(_ data: Data, @SliderTickBuilder<V> content: @escaping (Data.Element) -> Content) where ID == V.ID, V == Data.Element, Data.Element == Content.Value { body = data.flatMap { Array(content($0).body) } }
}
extension Optional: SliderTickContent where Wrapped: SliderTickContent {
  public typealias Value = Wrapped.Value
  public var body: [SliderTick<Wrapped.Value>] { map { Array($0.body) } ?? [] }
}
extension _ConditionalContent: SliderTickContent where TrueContent: SliderTickContent, FalseContent: SliderTickContent, TrueContent.Value == FalseContent.Value {
  public typealias Value = TrueContent.Value
  public var body: [SliderTick<TrueContent.Value>] { switch storage { case .trueContent(let t): Array(t.body); case .falseContent(let f): Array(f.body) } }
}
@resultBuilder public struct SliderTickBuilder<V: BinaryFloatingPoint> {
  public static func buildBlock() -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>([]) }
  @inlinable public static func buildExpression(_ content: some SliderTickContent<V>) -> some SliderTickContent<V> { content }
  @inlinable public static func buildBlock(_ content: some SliderTickContent<V>) -> some SliderTickContent<V> { content }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>, _ c5: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body) + Array(c5.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>, _ c5: some SliderTickContent<V>, _ c6: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body) + Array(c5.body) + Array(c6.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>, _ c5: some SliderTickContent<V>, _ c6: some SliderTickContent<V>, _ c7: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body) + Array(c5.body) + Array(c6.body) + Array(c7.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>, _ c5: some SliderTickContent<V>, _ c6: some SliderTickContent<V>, _ c7: some SliderTickContent<V>, _ c8: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body) + Array(c5.body) + Array(c6.body) + Array(c7.body) + Array(c8.body)) }
  public static func buildBlock(_ c0: some SliderTickContent<V>, _ c1: some SliderTickContent<V>, _ c2: some SliderTickContent<V>, _ c3: some SliderTickContent<V>, _ c4: some SliderTickContent<V>, _ c5: some SliderTickContent<V>, _ c6: some SliderTickContent<V>, _ c7: some SliderTickContent<V>, _ c8: some SliderTickContent<V>, _ c9: some SliderTickContent<V>) -> some SliderTickContent<V> { TupleSliderTickContent<V, Void>(Array(c0.body) + Array(c1.body) + Array(c2.body) + Array(c3.body) + Array(c4.body) + Array(c5.body) + Array(c6.body) + Array(c7.body) + Array(c8.body) + Array(c9.body)) }
  @inlinable public static func buildIf<C: SliderTickContent>(_ content: C?) -> some SliderTickContent<V> where C.Value == V { content }
  public static func buildEither<T: SliderTickContent, F: SliderTickContent>(first: T) -> _ConditionalContent<T, F> where V == T.Value, T.Body == F.Body { _ConditionalContent(storage: .trueContent(first)) }
  public static func buildEither<T: SliderTickContent, F: SliderTickContent>(second: F) -> _ConditionalContent<T, F> where V == T.Value, T.Body == F.Body { _ConditionalContent(storage: .falseContent(second)) }
}
/// UNDOCUMENTED: the current label above the thumb, ticks with their labels below.
struct _ApxSliderDetails {
  let neutral: Double?, current: AnyView?, marks: [(position: CGFloat, label: AnyView?)]
  init<V: BinaryFloatingPoint>(_ bounds: ClosedRange<V>, _ start: V?, _ label: some View, _ ticks: [(Double, AnyView?)]) {
    let low = Double(bounds.lowerBound), high = Double(bounds.upperBound)
    func fraction(_ v: Double) -> Double { high > low ? min(1, max(0, (v - low) / (high - low))) : 0 }
    neutral = start.map { fraction(Double($0)) }
    current = label is EmptyView ? nil : AnyView(label)
    marks = ticks.compactMap { v, label in v >= low && v <= high ? (CGFloat(fraction(v)), label) : nil }
  }
  @MainActor var ticks: some View { _ApxSliderTicks(marks: marks) }
}
private struct _ApxSliderTicks: View {
  let marks: [(position: CGFloat, label: AnyView?)]
  @Environment(\.sliderThumbVisibility) private var thumb
  var body: some View {
    // UISlider's track starts at 2, its thumb at 1. A hidden thumb uses a zero-size image.
    _ApxSliderTickLayout(positions: marks.map { $0.position }, inset: thumb == .hidden ? 1 : 15) {
      ForEach(0..<marks.count, id: \.self) { i in
        VStack(spacing: 2) {
          Rectangle().fill(Color.secondary).frame(width: 1, height: 5)
          if let label = marks[i].label { label.font(.caption2) }
        }
      }
    }
    .allowsHitTesting(false)
  }
}
private struct _ApxSliderTickLayout: Layout {
  let positions: [CGFloat], inset: CGFloat
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    CGSize(width: p.width ?? 100, height: s.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    let edge = min(inset, b.width / 2)
    for (v, f) in zip(s, positions) {
      let x = edge + (b.width - 2 * edge) * f
      v.place(at: CGPoint(x: b.minX + x, y: b.minY), anchor: .top, proposal: .unspecified)
    }
  }
}
private func within<V: BinaryFloatingPoint>(_ b: Binding<V>, _ r: ClosedRange<V>?) -> Binding<V> { r.map { r in Binding(get: { b.wrappedValue }, set: { b.wrappedValue = min(max($0, r.lowerBound), r.upperBound) }) } ?? b }
extension Slider {
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
      @ViewBuilder minimumValueLabel: () -> ValueLabel = { EmptyView() }, @ViewBuilder maximumValueLabel: () -> ValueLabel = { EmptyView() }, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(within(value, enabledBounds), bounds, nil, label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged,
              details: _ApxSliderDetails(bounds, neutralValue, currentValueLabel(), []))
  }
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
      @ViewBuilder minimumValueLabel: () -> ValueLabel = { EmptyView() }, @ViewBuilder maximumValueLabel: () -> ValueLabel = { EmptyView() }, @SliderTickBuilder<V> ticks: () -> some SliderTickContent, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    let marks = ticks().body.map { (Double($0.value), $0.label) }
    self.init(within(value, enabledBounds), bounds, nil, label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged,
              details: _ApxSliderDetails(bounds, neutralValue, currentValueLabel(), marks))
  }
  // Avoid walking every step when no tick builder was supplied. Keep the
  // non-optional closure in the following overload for already compiled apps.
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
      @ViewBuilder minimumValueLabel: () -> ValueLabel = { EmptyView() }, @ViewBuilder maximumValueLabel: () -> ValueLabel = { EmptyView() }, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(within(value, enabledBounds), bounds, Double(step), label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged,
              details: _ApxSliderDetails(bounds, neutralValue, currentValueLabel(), []))
  }
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
      @ViewBuilder minimumValueLabel: () -> ValueLabel = { EmptyView() }, @ViewBuilder maximumValueLabel: () -> ValueLabel = { EmptyView() }, tick: (V) -> SliderTick<V>?, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    var marks: [(Double, AnyView?)] = []
    if step > 0 {
      // Bound the work for tiny increments, including steps too small to advance V.
      for (i, v) in stride(from: bounds.lowerBound, through: bounds.upperBound, by: step).enumerated() {
        if i == 4096 {
          // An app built elsewhere can pass its own default closure returning nil.
          if !marks.isEmpty { _apxGap("more than 4096 Slider steps for ticks") }
          break
        }
        if let mark = tick(v) { marks.append((Double(mark.value), mark.label)) }
      }
    }
    self.init(within(value, enabledBounds), bounds, Double(step), label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged,
              details: _ApxSliderDetails(bounds, neutralValue, currentValueLabel(), marks))
  }
}
#endif
