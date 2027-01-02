// Slider, ProgressView and Gauge: a number between two bounds.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: Slider

/// `V` as a Double, and back into the bounds.
private func number<V: BinaryFloatingPoint>(_ b: Binding<V>) -> Binding<Double> { Binding(get: { Double(b.wrappedValue) }, set: { b.wrappedValue = V($0) }) }
private func range<V: BinaryFloatingPoint>(_ r: ClosedRange<V>) -> ClosedRange<Double> { Double(r.lowerBound)...Double(r.upperBound) }

public struct Slider<Label: View, ValueLabel: View>: View {
  let value: Binding<Double>, bounds: ClosedRange<Double>, step: Double?, label: Label?, minimum: ValueLabel?, maximum: ValueLabel?, onEditingChanged: (Bool) -> Void
  let details: _ApxSliderDetails?
  nonisolated init(_ v: Binding<Double>, _ b: ClosedRange<Double>, _ s: Double?, _ l: Label?, _ min: ValueLabel?, _ max: ValueLabel?, _ e: @escaping (Bool) -> Void, _ details: _ApxSliderDetails? = nil) {
    value = v; bounds = b; step = s; label = l; minimum = min; maximum = max; onEditingChanged = e
    self.details = details
  }
  nonisolated init<V: BinaryFloatingPoint>(_ v: Binding<V>, _ b: ClosedRange<V>, _ s: Double?, _ l: Label, _ min: ValueLabel, _ max: ValueLabel, _ e: @escaping (Bool) -> Void, details: _ApxSliderDetails) {
    self.init(number(v), range(b), s, l, min, max, e, details)
  }
  /// The label names the slider and is not shown. UNDOCUMENTED: the room between the slider and the labels of its ends.
  public var body: some View {
    HStack(spacing: 8) {
      if let label { _ApxControlLabel(label: label, isHidden: true) }
      if let minimum { minimum }
      let track = _ApxSlider(value: value, bounds: bounds, step: step, neutral: details?.neutral, editing: onEditingChanged)
      if let details {
        VStack(spacing: 0) {
          if let current = details.current { current.font(.caption) }
          track
          if !details.marks.isEmpty { details.ticks }
        }
      } else { track }
      if let maximum { maximum }
    }.modifier(_ApxNamedControl())
  }
}
// The order of the arguments that apps name; where a condition stands, on the extension or on the function, is part of the name.
extension Slider {
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, minimumValueLabel: ValueLabel, maximumValueLabel: ValueLabel, @ViewBuilder label: () -> Label) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), nil, label(), minimumValueLabel, maximumValueLabel, onEditingChanged)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, minimumValueLabel: ValueLabel, maximumValueLabel: ValueLabel, @ViewBuilder label: () -> Label) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), Double(step), label(), minimumValueLabel, maximumValueLabel, onEditingChanged)
  }
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint, ValueLabel == EmptyView {
    self.init(number(value), range(bounds), nil, label(), nil, nil, onEditingChanged)
  }
  @_disfavoredOverload nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint, ValueLabel == EmptyView {
    self.init(number(value), range(bounds), Double(step), label(), nil, nil, onEditingChanged)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder minimumValueLabel: () -> ValueLabel, @ViewBuilder maximumValueLabel: () -> ValueLabel, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), nil, label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, @ViewBuilder label: () -> Label, @ViewBuilder minimumValueLabel: () -> ValueLabel, @ViewBuilder maximumValueLabel: () -> ValueLabel, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), Double(step), label(), minimumValueLabel(), maximumValueLabel(), onEditingChanged)
  }
}
extension Slider where ValueLabel == EmptyView {
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), nil, label(), nil, nil, onEditingChanged)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }, @ViewBuilder label: () -> Label) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), Double(step), label(), nil, nil, onEditingChanged)
  }
}
extension Slider where Label == EmptyView, ValueLabel == EmptyView {
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V> = 0...1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), nil, nil, nil, nil, onEditingChanged)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1, onEditingChanged: @escaping (Bool) -> Void = { _ in }) where V.Stride: BinaryFloatingPoint {
    self.init(number(value), range(bounds), Double(step), nil, nil, nil, onEditingChanged)
  }
}

struct _ApxSlider: View {
  typealias Body = Never
  let value: Binding<Double>, bounds: ClosedRange<Double>, step: Double?, neutral: Double?, editing: (Bool) -> Void
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSliderNode ?? _ApxSliderNode(v, cx), e = cx.environment
    n.context = cx; n.value = v
    n.ui.isEnabled = e.isEnabled; n.ui.track(v.neutral, tint: e.tintColorNow)
    n.setThumb(e.sliderThumbVisibility != .hidden)
    if v.bounds.upperBound <= v.bounds.lowerBound { _apxGap("a Slider whose bounds are the same") }
    n.sync(); return n
  }
}
/// UISlider counts in Float: here it only goes from 0 to 1, and the value is counted in Double.
final class _ApxSliderNode: _ApxValueNode<_ApxSliderControl> {
  var value: _ApxSlider
  private var isHeld = false
  init(_ v: _ApxSlider, _ cx: _ApxContext) {
    value = v; super.init(_ApxSliderControl(frame: .zero), cx)
    on(ui, .touchDown, -10) { [weak self] in self?.hold(true) }
    on(ui, .valueChanged, -11) { [weak self] in self?.moved() }
    on(ui, [.touchUpInside, .touchUpOutside, .touchCancel], -12) { [weak self] in self?.hold(false) }
  }
  private var hasThumb = true
  func setThumb(_ on: Bool) { if on != hasThumb { hasThumb = on; ui.setThumbImage(on ? nil : UIImage(), for: .normal) } }
  private var length: Double { value.bounds.upperBound - value.bounds.lowerBound }
  private func hold(_ on: Bool) { if on == isHeld { return }; isHeld = on; value.editing(on); if !on { syncLater() } }
  private func moved() {
    let b = value.bounds
    var v = b.lowerBound + Double(ui.value) * length
    if let s = value.step, s > 0 { v = min(b.lowerBound + ((v - b.lowerBound) / s).rounded() * s, b.lowerBound + (length / s).rounded(.down) * s) }
    v = min(max(v, b.lowerBound), b.upperBound)
    if v != value.value.wrappedValue { value.value.write(v) }
    syncLater()
  }
  override func sync() {
    let v = value.value.wrappedValue, f = length > 0 ? Float(min(max((v - value.bounds.lowerBound) / length, 0), 1)) : 0
    // Without steps the thumb stays under the finger, whatever the rounding of the app's type is.
    if isHeld && value.step == nil && abs(ui.value - f) < 1e-3 { return }
    if ui.value != f { ui.setValue(f, animated: false) }
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let s = ui.intrinsicContentSize
    return CGSize(width: p.width.map { $0 == .infinity ? $0 : max($0, 0) } ?? 100, height: s.height > 0 ? s.height : 34)
  }
}

/// A neutral value starts the fill at a second thumb position. Keep the kit's
/// own thumb and tracking, including its mirroring and hidden-thumb geometry.
final class _ApxSliderControl: UISlider {
  private var neutral: Float?
  private var savedMaximumTint: UIColor?
  private var maximumHidden = false
  private var strip: UIView?, fill: UIView?

  // Setting even a clear tint before the first window would suppress UIAppearance.
  // Mask the built-in track only after the window has supplied its tint.
  private func updateMaximumTrack() {
    let hide = neutral != nil && window != nil
    guard hide != maximumHidden else { return }
    maximumHidden = hide
    if hide {
      savedMaximumTint = maximumTrackTintColor
      maximumTrackTintColor = .clear
    } else {
      maximumTrackTintColor = savedMaximumTint
      savedMaximumTint = nil
    }
  }
  override func didMoveToWindow() {
    super.didMoveToWindow()
    updateMaximumTrack()
  }
  func track(_ start: Double?, tint: UIColor) {
    defer { updateMaximumTrack() }
    guard let start else {
      if let strip {
        neutral = nil; strip.removeFromSuperview(); self.strip = nil; fill = nil
      }
      minimumTrackTintColor = tint
      return
    }
    if strip == nil {
      let line = UIView(), part = UIView()
      line.isUserInteractionEnabled = false; line.backgroundColor = .systemFill
      line.layer.cornerRadius = 2; part.layer.cornerRadius = 2
      line.addSubview(part); insertSubview(line, at: 0)
      strip = line; fill = part
    }
    minimumTrackTintColor = .clear
    neutral = Float(start); fill?.backgroundColor = tint; setNeedsLayout()
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    guard let neutral, let strip, let fill else { return }
    let line = trackRect(forBounds: bounds)
    let from = thumbRect(forBounds: bounds, trackRect: line, value: neutral).midX
    let to = thumbRect(forBounds: bounds, trackRect: line, value: value).midX
    strip.frame = line
    fill.frame = CGRect(x: min(from, to) - line.minX, y: 0, width: abs(from - to), height: line.height)
  }
}

// MARK: ProgressView

public struct ProgressViewStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct CurrentValueLabel: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public let fractionCompleted: Double?
  public var label: Label?
  public var currentValueLabel: CurrentValueLabel?
}
public protocol ProgressViewStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = ProgressViewStyleConfiguration
}
public struct ProgressView<Label: View, CurrentValueLabel: View>: View {
  let fraction: Double?, label: Label?, currentValueLabel: CurrentValueLabel?
  var interval: ClosedRange<Date>?, countsDown = false, progress: Progress?
  nonisolated init(_ f: Double?, _ l: Label?, _ c: CurrentValueLabel?) { fraction = f.map { min(max($0, 0), 1) }; label = l; currentValueLabel = c }
  public var body: some View {
    if let interval {
      _ApxEverySecond(until: interval.upperBound) { now in
        let all = interval.upperBound.timeIntervalSince(interval.lowerBound), gone = all > 0 ? min(max(now.timeIntervalSince(interval.lowerBound) / all, 0), 1) : 1
        styled(countsDown ? 1 - gone : gone)
      }
    } else if let progress {
      _ApxProgressWatch(progress: progress) { styled($0) }
    } else { styled(fraction) }
  }
  private func styled(_ f: Double?) -> some View {
    let own = label.map { AnyView($0) } ?? progress.map { AnyView(Text($0.localizedDescription ?? "")) }
    let value = currentValueLabel.map { AnyView($0) } ?? progress.map { AnyView(Text($0.localizedAdditionalDescription ?? "")) }
    return _ApxStyledControl(ProgressViewStyleConfiguration(fractionCompleted: f, label: own.map { .init(_apx: $0) }, currentValueLabel: value.map { .init(_apx: $0) })) {
      AnyView(DefaultProgressViewStyle().makeBody(configuration: $0))
    }
  }
}
private func fraction<V: BinaryFloatingPoint>(_ v: V?, _ total: V) -> Double? { v.map { total > 0 ? Double($0 / total) : 0 } }
extension ProgressView {
  nonisolated public init<V: BinaryFloatingPoint>(value: V?, total: V = 1.0) where Label == EmptyView, CurrentValueLabel == EmptyView { self.init(SwiftUI.fraction(value, total), nil, nil) }
  nonisolated public init<V: BinaryFloatingPoint>(value: V?, total: V = 1.0, @ViewBuilder label: () -> Label) where CurrentValueLabel == EmptyView { self.init(SwiftUI.fraction(value, total), label(), nil) }
  nonisolated public init<V: BinaryFloatingPoint>(value: V?, total: V = 1.0, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel) { self.init(SwiftUI.fraction(value, total), label(), currentValueLabel()) }
  nonisolated public init<V: BinaryFloatingPoint>(_ titleKey: LocalizedStringKey, value: V?, total: V = 1.0) where Label == Text, CurrentValueLabel == EmptyView { self.init(SwiftUI.fraction(value, total), Text(titleKey), nil) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V: BinaryFloatingPoint>(_ title: S, value: V?, total: V = 1.0) where Label == Text, CurrentValueLabel == EmptyView { self.init(SwiftUI.fraction(value, total), Text(title), nil) }
  nonisolated public init(timerInterval: ClosedRange<Date>, countsDown: Bool = true, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel) {
    self.init(nil, label(), currentValueLabel()); interval = timerInterval; self.countsDown = countsDown
  }
}
// The names that an app built by Xcode looks for say where the conditions stand: for these two on the extension, for the others on the initializer.
extension ProgressView where CurrentValueLabel == DefaultDateProgressLabel {
  nonisolated public init(timerInterval: ClosedRange<Date>, countsDown: Bool = true, @ViewBuilder label: () -> Label) {
    self.init(nil, label(), DefaultDateProgressLabel(interval: timerInterval, countsDown: countsDown)); interval = timerInterval; self.countsDown = countsDown
  }
}
extension ProgressView where Label == EmptyView, CurrentValueLabel == DefaultDateProgressLabel {
  nonisolated public init(timerInterval: ClosedRange<Date>, countsDown: Bool = true) {
    self.init(nil, nil, DefaultDateProgressLabel(interval: timerInterval, countsDown: countsDown)); interval = timerInterval; self.countsDown = countsDown
  }
}
extension ProgressView where CurrentValueLabel == EmptyView {
  nonisolated public init() where Label == EmptyView { self.init(nil, nil, nil) }
  nonisolated public init(@ViewBuilder label: () -> Label) { self.init(nil, label(), nil) }
  nonisolated public init(_ titleKey: LocalizedStringKey) where Label == Text { self.init(nil, Text(titleKey), nil) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S) where Label == Text { self.init(nil, Text(title), nil) }
}
extension ProgressView {
  /// What it says is what the Progress says of itself (`styled`).
  nonisolated public init(_ progress: Progress) where Label == EmptyView, CurrentValueLabel == EmptyView { self.init(nil, nil, nil); self.progress = progress }
  /// In the body of a style: the view itself, in the style around it.
  nonisolated public init(_ configuration: ProgressViewStyleConfiguration) where Label == ProgressViewStyleConfiguration.Label, CurrentValueLabel == ProgressViewStyleConfiguration.CurrentValueLabel { self.init(configuration.fractionCompleted, configuration.label, configuration.currentValueLabel) }
}
/// The time that is left, or that has passed.
public struct DefaultDateProgressLabel: View {
  let interval: ClosedRange<Date>, countsDown: Bool
  @Environment(\.locale) private var locale
  public var body: some View {
    _ApxEverySecond(until: interval.upperBound) { now in
      let at = min(max(now, interval.lowerBound), interval.upperBound)
      let s = Int((countsDown ? interval.upperBound.timeIntervalSince(at) : at.timeIntervalSince(interval.lowerBound)).rounded(countsDown ? .up : .down))
      let tail = _apxDigits(s % 60, 2, locale)
      Text(verbatim: s >= 3600 ? "\(_apxDigits(s / 3600, 1, locale)):\(_apxDigits(s / 60 % 60, 2, locale)):\(tail)" : "\(_apxDigits(s / 60, 1, locale)):\(tail)").monospacedDigit()
    }
  }
}
/// Made again with the time each second until the end.
struct _ApxEverySecond<C: View>: View {
  typealias Body = Never
  let until: Date, content: (Date) -> C
  init(until: Date, @ViewBuilder content: @escaping (Date) -> C) { self.until = until; self.content = content }
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSecondNode<C> ?? _ApxSecondNode(v, cx)
    n.context = cx; n.value = v; n.update(); return n
  }
}
final class _ApxSecondNode<C: View>: _ApxNode, _ApxTellsTime {
  var value: _ApxEverySecond<C>
  private var timer: Timer?
  init(_ v: _ApxEverySecond<C>, _ cx: _ApxContext) { value = v; super.init(cx); _ApxClock.watch(self) }
  func clockWasSet() { invalidate(Transaction()) }
  override func update() {
    only(_apxTracking(self) { value.content(Date()) }, context)
    if timer == nil && Date() < value.until {
      let t = Timer(timeInterval: 1, repeats: true) { [weak self] t in
        guard let self, self.isAlive else { t.invalidate(); return }
        self.invalidate(Transaction())
        if Date() >= self.value.until { t.invalidate(); self.timer = nil }
      }
      timer = t; RunLoop.main.add(t, forMode: .common)
    }
  }
  override func end() { _ApxClock.forget(self); timer?.invalidate(); timer = nil; super.end() }
}
struct _ApxProgressWatch<C: View>: View {
  let progress: Progress, content: (Double?) -> C
  @State private var fraction: Double?
  @State private var watch: NSKeyValueObservation?
  init(progress: Progress, @ViewBuilder content: @escaping (Double?) -> C) { self.progress = progress; self.content = content }
  var body: some View {
    content(fraction ?? (progress.isIndeterminate ? nil : progress.fractionCompleted)).onAppear {
      watch = progress.observe(\.fractionCompleted) { p, _ in let f = p.fractionCompleted; DispatchQueue.main.async { fraction = f } }
    }.onDisappear { watch = nil }
  }
}

public struct DefaultProgressViewStyle: ProgressViewStyle {
  nonisolated public init() {}
  public func makeBody(configuration: Configuration) -> some View {
    if configuration.fractionCompleted == nil { CircularProgressViewStyle().makeBody(configuration: configuration) } else { LinearProgressViewStyle().makeBody(configuration: configuration) }
  }
}
public struct LinearProgressViewStyle: ProgressViewStyle {
  let tint: Color?
  nonisolated public init() { tint = nil }
  nonisolated public init(tint: Color) { self.tint = tint }
  /// UNDOCUMENTED: without a value it is the spinner on iOS.
  public func makeBody(configuration c: Configuration) -> some View {
    if let f = c.fractionCompleted {
      VStack(alignment: .leading, spacing: 4) {
        c.label
        _ApxBar(fraction: f, tint: tint)
        c.currentValueLabel.font(.caption).foregroundStyle(.secondary)
      }
    } else { CircularProgressViewStyle(maybe: tint).makeBody(configuration: c) }
  }
}
public struct CircularProgressViewStyle: ProgressViewStyle {
  let tint: Color?
  nonisolated public init() { tint = nil }
  nonisolated public init(tint: Color) { self.tint = tint }
  nonisolated init(maybe t: Color?) { tint = t }
  /// Documented: on iOS it turns, and does not show the value.
  public func makeBody(configuration c: Configuration) -> some View {
    VStack(spacing: 8) { _ApxSpinner(tint: tint); c.label.foregroundStyle(.secondary) }
  }
}
extension ProgressViewStyle where Self == DefaultProgressViewStyle { @inlinable nonisolated public static var automatic: DefaultProgressViewStyle { DefaultProgressViewStyle() } }
extension ProgressViewStyle where Self == LinearProgressViewStyle { @inlinable nonisolated public static var linear: LinearProgressViewStyle { LinearProgressViewStyle() } }
extension ProgressViewStyle where Self == CircularProgressViewStyle { @inlinable nonisolated public static var circular: CircularProgressViewStyle { CircularProgressViewStyle() } }
extension View {
  nonisolated public func progressViewStyle<S: ProgressViewStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, ProgressViewStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}

struct _ApxBar: View {
  typealias Body = Never
  let fraction: Double, tint: Color?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxBarNode ?? _ApxBarNode(UIProgressView(progressViewStyle: .default), cx), e = cx.environment
    n.context = cx
    n.ui.progressTintColor = v.tint.map { $0.box.kind.fill(e).uiColor } ?? e.tintColorNow
    let f = Float(v.fraction)
    if n.ui.progress != f { n.ui.setProgress(f, animated: n.ui.window != nil && Transaction.current.animation != nil) }
    return n
  }
}
final class _ApxBarNode: _ApxLeaf<UIProgressView> {
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width.map { $0 == .infinity ? $0 : max($0, 0) } ?? 100, height: 4) }
}
struct _ApxSpinner: View {
  typealias Body = Never
  let tint: Color?
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSpinnerNode ?? _ApxSpinnerNode(UIActivityIndicatorView(style: .medium), cx), e = cx.environment
    n.context = cx
    let style: UIActivityIndicatorView.Style = e.controlSize == .large || e.controlSize == .extraLarge ? .large : .medium
    if n.ui.style != style { n.ui.style = style; n.sizeChanged() }
    // The tint of an app's accent does not color it, only one that is set for it.
    n.ui.color = v.tint.map { $0.box.kind.fill(e).uiColor } ?? e.tint.map { $0.box.fill(e, 0).uiColor } ?? .secondaryLabel
    if !n.ui.isAnimating { n.ui.startAnimating() }
    return n
  }
}
final class _ApxSpinnerNode: _ApxLeaf<UIActivityIndicatorView> {
  override func measure(_ p: ProposedViewSize) -> CGSize { ui.intrinsicContentSize }
}

// MARK: Gauge

public struct GaugeStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct CurrentValueLabel: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct MinimumValueLabel: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct MaximumValueLabel: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct MarkedValueLabel: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  /// From 0 to 1.
  public var value: Double
  public var label: Label
  public var currentValueLabel: CurrentValueLabel?
  public var minimumValueLabel: MinimumValueLabel?
  public var maximumValueLabel: MaximumValueLabel?
}
public protocol GaugeStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = GaugeStyleConfiguration
}
public struct Gauge<Label: View, CurrentValueLabel: View, BoundsLabel: View, MarkedValueLabels: View>: View {
  let value: Double, label: Label, current: CurrentValueLabel?, minimum: BoundsLabel?, maximum: BoundsLabel?
  nonisolated init<V: BinaryFloatingPoint>(_ v: V, _ b: ClosedRange<V>, _ l: Label, _ c: CurrentValueLabel?, _ min: BoundsLabel?, _ max: BoundsLabel?) {
    let all = Double(b.upperBound - b.lowerBound)
    value = all > 0 ? Swift.min(Swift.max(Double(v - b.lowerBound) / all, 0), 1) : 0
    label = l; current = c; minimum = min; maximum = max
  }
  public var body: some View {
    _ApxStyledControl(GaugeStyleConfiguration(value: value, label: .init(_apx: AnyView(label)), currentValueLabel: current.map { .init(_apx: AnyView($0)) },
                                       minimumValueLabel: minimum.map { .init(_apx: AnyView($0)) }, maximumValueLabel: maximum.map { .init(_apx: AnyView($0)) })) {
      AnyView(DefaultGaugeStyle().makeBody(configuration: $0))
    }
  }
}
extension Gauge {
  nonisolated public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label) where CurrentValueLabel == EmptyView, BoundsLabel == EmptyView, MarkedValueLabels == EmptyView { self.init(value, bounds, label(), nil, nil, nil) }
  nonisolated public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel) where BoundsLabel == EmptyView, MarkedValueLabels == EmptyView { self.init(value, bounds, label(), currentValueLabel(), nil, nil) }
  nonisolated public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel, @ViewBuilder minimumValueLabel: () -> BoundsLabel, @ViewBuilder maximumValueLabel: () -> BoundsLabel) where MarkedValueLabels == EmptyView {
    self.init(value, bounds, label(), currentValueLabel(), minimumValueLabel(), maximumValueLabel())
  }
  /// The marks are shown nowhere: a GaugeStyleConfiguration has none, so no style can.
  nonisolated public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel, @ViewBuilder markedValueLabels: () -> MarkedValueLabels) where BoundsLabel == EmptyView {
    self.init(value, bounds, label(), currentValueLabel(), nil, nil)
  }
  nonisolated public init<V: BinaryFloatingPoint>(value: V, in bounds: ClosedRange<V> = 0...1, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> CurrentValueLabel, @ViewBuilder minimumValueLabel: () -> BoundsLabel, @ViewBuilder maximumValueLabel: () -> BoundsLabel, @ViewBuilder markedValueLabels: () -> MarkedValueLabels) {
    self.init(value, bounds, label(), currentValueLabel(), minimumValueLabel(), maximumValueLabel())
  }
}
/// The gauges of iOS, whose bar fills.
public struct DefaultGaugeStyle: GaugeStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { LinearCapacityGaugeStyle().makeBody(configuration: configuration) } }
/// UNDOCUMENTED: the sizes and distances of all of them.
public struct LinearCapacityGaugeStyle: GaugeStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View {
    VStack(spacing: 4) {
      c.label
      HStack(spacing: 8) { c.minimumValueLabel; _ApxGaugeBar(value: c.value, isFilled: true); c.maximumValueLabel }
      c.currentValueLabel
    }
  }
}
public struct AccessoryLinearGaugeStyle: GaugeStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View { HStack(spacing: 6) { c.minimumValueLabel ?? c.currentValueLabel.map { .init(_apx: AnyView($0)) }; _ApxGaugeBar(value: c.value, isFilled: false); c.maximumValueLabel }.font(.caption) }
}
public struct AccessoryLinearCapacityGaugeStyle: GaugeStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View {
    VStack(alignment: .leading, spacing: 2) { c.label; HStack(spacing: 6) { c.minimumValueLabel; _ApxGaugeBar(value: c.value, isFilled: true); c.maximumValueLabel }; c.currentValueLabel }.font(.caption)
  }
}
public struct AccessoryCircularGaugeStyle: GaugeStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View {
    _ApxDial(value: c.value, isFull: false).overlay { VStack(spacing: 0) { c.currentValueLabel.font(.title3); if c.minimumValueLabel == nil { c.label.font(.caption2) } } }
      .overlay(alignment: .bottom) { HStack(spacing: 4) { c.minimumValueLabel; c.maximumValueLabel }.font(.caption2) }
  }
}
public struct AccessoryCircularCapacityGaugeStyle: GaugeStyle {
  nonisolated public init() {}
  public func makeBody(configuration c: Configuration) -> some View {
    _ApxDial(value: c.value, isFull: true).overlay { if let v = c.currentValueLabel { v.font(.title3) } else { c.label.font(.caption2) } }
  }
}
extension GaugeStyle where Self == DefaultGaugeStyle { @inlinable nonisolated public static var automatic: DefaultGaugeStyle { DefaultGaugeStyle() } }
extension GaugeStyle where Self == LinearCapacityGaugeStyle { @inlinable nonisolated public static var linearCapacity: LinearCapacityGaugeStyle { LinearCapacityGaugeStyle() } }
extension GaugeStyle where Self == AccessoryLinearGaugeStyle { @inlinable nonisolated public static var accessoryLinear: AccessoryLinearGaugeStyle { AccessoryLinearGaugeStyle() } }
extension GaugeStyle where Self == AccessoryLinearCapacityGaugeStyle { @inlinable nonisolated public static var accessoryLinearCapacity: AccessoryLinearCapacityGaugeStyle { AccessoryLinearCapacityGaugeStyle() } }
extension GaugeStyle where Self == AccessoryCircularGaugeStyle { @inlinable nonisolated public static var accessoryCircular: AccessoryCircularGaugeStyle { AccessoryCircularGaugeStyle() } }
extension GaugeStyle where Self == AccessoryCircularCapacityGaugeStyle { @inlinable nonisolated public static var accessoryCircularCapacity: AccessoryCircularCapacityGaugeStyle { AccessoryCircularCapacityGaugeStyle() } }
extension View {
  nonisolated public func gaugeStyle<S: GaugeStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, GaugeStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
}

/// A line that is filled up to the value, or has a dot there.
struct _ApxGaugeBar: View {
  typealias Body = Never
  let value: Double, isFilled: Bool
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxGaugeBarNode ?? _ApxGaugeBarNode(_ApxGaugeBarView(), cx)
    n.context = cx; n.ui.show(v.value, v.isFilled, cx.environment.tintColorNow); return n
  }
}
final class _ApxGaugeBarNode: _ApxLeaf<_ApxGaugeBarView> {
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width.map { $0 == .infinity ? $0 : max($0, 0) } ?? 100, height: 6) }
}
final class _ApxGaugeBarView: UIView {
  private let part = UIView()
  private var value = 0.0, isFilled = true
  init() { super.init(frame: .zero); addSubview(part); isAccessibilityElement = false }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  func show(_ v: Double, _ f: Bool, _ c: UIColor) {
    value = v; isFilled = f
    backgroundColor = f ? .tertiarySystemFill : c; part.backgroundColor = f ? c : .systemBackground
    part.layer.borderWidth = f ? 0 : 2; part.layer.borderColor = c.cgColor
    setNeedsLayout()
  }
  override func layoutSubviews() {
    super.layoutSubviews()
    let h = bounds.height, d = h + 4
    layer.cornerRadius = h / 2; part.layer.cornerRadius = (isFilled ? h : d) / 2
    part.frame = isFilled ? CGRect(x: 0, y: 0, width: value > 0 ? max(h, bounds.width * value) : 0, height: h) : CGRect(x: (bounds.width - d) * value, y: -2, width: d, height: d)
    if effectiveUserInterfaceLayoutDirection == .rightToLeft { part.frame.origin.x = bounds.width - part.frame.maxX }
  }
}
/// A ring, whole or open at the bottom.
struct _ApxDial: View {
  typealias Body = Never
  let value: Double, isFull: Bool
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxDialNode ?? _ApxDialNode(_ApxDialView(), cx)
    n.context = cx; n.ui.show(v.value, v.isFull, cx.environment.tintColorNow); return n
  }
}
final class _ApxDialNode: _ApxLeaf<_ApxDialView> { override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: 58, height: 58) } }
final class _ApxDialView: UIView {
  private let back = CAShapeLayer(), front = CAShapeLayer()
  private var value = 0.0, isFull = true, color = UIColor.tintColor
  init() {
    super.init(frame: .zero)
    for l in [back, front] { l.fillColor = nil; l.lineWidth = 6; l.lineCap = .round; layer.addSublayer(l) }
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  func show(_ v: Double, _ f: Bool, _ c: UIColor) { value = v; isFull = f; color = c; setNeedsLayout() }
  override func layoutSubviews() {
    super.layoutSubviews()
    let c = CGPoint(x: bounds.midX, y: bounds.midY), r = min(bounds.width, bounds.height) / 2 - 3
    let from: CGFloat = isFull ? -.pi / 2 : .pi * 0.75, all: CGFloat = isFull ? 2 * .pi : 1.5 * .pi
    back.path = UIBezierPath(arcCenter: c, radius: r, startAngle: from, endAngle: from + all, clockwise: true).cgPath
    if isFull {
      back.strokeColor = color.withAlphaComponent(0.3).cgColor; front.strokeColor = color.cgColor
      front.path = value > 0 ? UIBezierPath(arcCenter: c, radius: r, startAngle: from, endAngle: from + all * value, clockwise: true).cgPath : nil
    } else {
      back.strokeColor = color.cgColor; front.strokeColor = UIColor.label.cgColor
      // The dot at the value. UNDOCUMENTED from right to left: that it begins where the label for the least one is.
      let a = from + all * (effectiveUserInterfaceLayoutDirection == .rightToLeft ? 1 - value : value)
      front.path = UIBezierPath(arcCenter: c, radius: r, startAngle: a - 0.01, endAngle: a + 0.01, clockwise: true).cgPath
    }
  }
}
#endif
