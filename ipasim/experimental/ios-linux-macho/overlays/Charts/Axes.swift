// What an app says about an axis: which values have marks, and what is drawn for each of them.
import CoreGraphics
import Foundation
import SwiftUI

public struct AxisMarkPosition: Sendable {
  enum Kind { case automatic, leading, trailing, top, bottom }
  let kind: Kind
  public static var automatic: AxisMarkPosition { .init(kind: .automatic) }
  public static var leading: AxisMarkPosition { .init(kind: .leading) }
  public static var trailing: AxisMarkPosition { .init(kind: .trailing) }
  public static var top: AxisMarkPosition { .init(kind: .top) }
  public static var bottom: AxisMarkPosition { .init(kind: .bottom) }
}
public struct AxisMarkPreset: Sendable {
  enum Kind { case automatic, aligned, extended, inset }
  let kind: Kind
  public static var automatic: AxisMarkPreset { .init(kind: .automatic) }
  public static var aligned: AxisMarkPreset { .init(kind: .aligned) }
  public static var extended: AxisMarkPreset { .init(kind: .extended) }
  public static var inset: AxisMarkPreset { .init(kind: .inset) }
}
public struct AxisMarkValues: Sendable {
  enum Kind { case automatic(Double?, Int?), stride(Double), calendar(Calendar.Component, Int, Calendar?), these([_ApxDatum]) }
  let kind: Kind
  /// Whether the scale goes on to the next mark.
  var low: Bool? = nil, high: Bool? = nil
  public static var automatic: AxisMarkValues { .init(kind: .automatic(nil, nil)) }
  public static func automatic(desiredCount: Int? = nil, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil) -> AxisMarkValues { .init(kind: .automatic(nil, desiredCount), low: roundLowerBound, high: roundUpperBound) }
  public static func automatic<P: BinaryFloatingPoint>(minimumStride: P, desiredCount: Int? = nil, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil) -> AxisMarkValues { .init(kind: .automatic(Double(minimumStride), desiredCount), low: roundLowerBound, high: roundUpperBound) }
  public static func stride<P: BinaryFloatingPoint>(by stepSize: P, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil) -> AxisMarkValues { .init(kind: .stride(Double(stepSize)), low: roundLowerBound, high: roundUpperBound) }
  public static func stride(by component: Calendar.Component, count: Int = 1, roundLowerBound: Bool? = nil, roundUpperBound: Bool? = nil, calendar: Calendar? = nil) -> AxisMarkValues { .init(kind: .calendar(component, count, calendar), low: roundLowerBound, high: roundUpperBound) }
}

/// The value that some marks of an axis are for.
public struct AxisValue: Sendable {
  public let index: Int, count: Int
  let datum: _ApxDatum
  public func `as`<P: Plottable>(_ type: P.Type) -> P? { P.make(datum) }
}

// MARK: The marks of one value

struct AxisPart {
  enum Kind { case grid, tick(AxisTick.Length.Kind), label(AxisLabel) }
  var kind: Kind, centered: Bool? = nil, stroke: StrokeStyle? = nil, style: AnyShapeStyle? = nil, font: Font? = nil, offset = CGSize.zero
}
struct AxisLabel {
  var view: AnyView? = nil, format: ((_ApxDatum, Locale) -> String?)? = nil
  var anchor: UnitPoint? = nil, alignment: Alignment? = nil, collision = AxisValueLabelCollisionResolution.Kind.automatic, offsets: Bool? = nil, orientation = AxisValueLabelOrientation.Kind.automatic, h: CGFloat? = nil, v: CGFloat? = nil
}
public protocol AxisMark { func _apxParts(_ value: AxisValue) -> _ApxAxisParts }
public struct _ApxAxisParts { var all: [AxisPart] = [] }

public struct AxisGridLine: AxisMark {
  let part: AxisPart
  public init(centered: Bool? = nil, stroke: StrokeStyle? = nil) { part = AxisPart(kind: .grid, centered: centered, stroke: stroke) }
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init(all: [part]) }
}
public struct AxisTick: AxisMark {
  public struct Length: Sendable {
    enum Kind { case automatic, label(CGFloat), longestLabel(CGFloat), points(CGFloat) }
    let kind: Kind
    public static var automatic: Length { .init(kind: .automatic) }
    public static var label: Length { .init(kind: .label(0)) }
    public static func label(extendPastBy: CGFloat = 0) -> Length { .init(kind: .label(extendPastBy)) }
    public static var longestLabel: Length { .init(kind: .longestLabel(0)) }
    public static func longestLabel(extendPastBy: CGFloat = 0) -> Length { .init(kind: .longestLabel(extendPastBy)) }
  }
  let part: AxisPart
  public init(centered: Bool? = nil, length: Length = .automatic, stroke: StrokeStyle? = nil) { part = AxisPart(kind: .tick(length.kind), centered: centered, stroke: stroke) }
  @_disfavoredOverload public init(centered: Bool? = nil, length: CGFloat, stroke: StrokeStyle? = nil) { part = AxisPart(kind: .tick(.points(length)), centered: centered, stroke: stroke) }
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init(all: [part]) }
}
public struct AxisValueLabelOrientation: Sendable {
  enum Kind { case automatic, horizontal, vertical, verticalReversed }
  let kind: Kind
  public static var automatic: AxisValueLabelOrientation { .init(kind: .automatic) }
  public static var horizontal: AxisValueLabelOrientation { .init(kind: .horizontal) }
  public static var vertical: AxisValueLabelOrientation { .init(kind: .vertical) }
  public static var verticalReversed: AxisValueLabelOrientation { .init(kind: .verticalReversed) }
}
public struct AxisValueLabelCollisionResolution: Sendable {
  enum Kind: Equatable { case automatic, greedy(Double, CGFloat?), truncate, disabled }
  let kind: Kind
  public static var automatic: AxisValueLabelCollisionResolution { .init(kind: .automatic) }
  public static var disabled: AxisValueLabelCollisionResolution { .init(kind: .disabled) }
  public static var truncate: AxisValueLabelCollisionResolution { .init(kind: .truncate) }
  public static var greedy: AxisValueLabelCollisionResolution { .init(kind: .greedy(0, nil)) }
  public static func greedy(priority: Double = 0, minimumSpacing: CGFloat? = nil) -> AxisValueLabelCollisionResolution { .init(kind: .greedy(priority, minimumSpacing)) }
}
public struct AxisValueLabel<Content: View>: AxisMark {
  let part: AxisPart
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init(all: [part]) }
  public init(_ titleKey: LocalizedStringKey, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) where Content == Text { part = AxisPart(kind: .label(AxisLabel(view: AnyView(Text(titleKey)), format: nil, anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
  @_disfavoredOverload public init(_ titleResource: LocalizedStringResource, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) where Content == Text { part = AxisPart(kind: .label(AxisLabel(view: AnyView(Text(titleResource)), format: nil, anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) where Content == Text { part = AxisPart(kind: .label(AxisLabel(view: AnyView(Text(title)), format: nil, anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
  public init(centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) where Content == Never { part = AxisPart(kind: .label(AxisLabel(view: nil, format: nil, anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
  public init(centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) { part = AxisPart(kind: .label(AxisLabel(view: AnyView(content()), format: nil, anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
  public init<Format: FormatStyle>(format: Format, centered: Bool? = nil, anchor: UnitPoint? = nil, multiLabelAlignment: Alignment? = nil, collisionResolution: AxisValueLabelCollisionResolution = .automatic, offsetsMarks: Bool? = nil, orientation: AxisValueLabelOrientation = .automatic, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) where Content == Never, Format.FormatInput: Plottable, Format.FormatOutput == String { part = AxisPart(kind: .label(AxisLabel(view: nil, format: formatter(format), anchor: anchor, alignment: multiLabelAlignment, collision: collisionResolution.kind, offsets: offsetsMarks, orientation: orientation.kind, h: horizontalSpacing, v: verticalSpacing)), centered: centered) }
}
func formatter<F: FormatStyle>(_ f: F) -> (_ApxDatum, Locale) -> String? where F.FormatInput: Plottable, F.FormatOutput == String {
  { d, _ in F.FormatInput.make(d, rounds: true).map(f.format) }
}

struct ChangedMark<M: AxisMark>: AxisMark {
  let mark: M, change: (inout AxisPart) -> Void
  func _apxParts(_ value: AxisValue) -> _ApxAxisParts { var p = mark._apxParts(value); for i in p.all.indices { change(&p.all[i]) }; return p }
}
extension AxisMark {
  public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some AxisMark { ChangedMark(mark: self) { if $0.style == nil { $0.style = AnyShapeStyle(style) } } }
  public func font(_ font: Font?) -> some AxisMark { ChangedMark(mark: self) { if $0.font == nil { $0.font = font } } }
  public func offset(_ offset: CGSize) -> some AxisMark { ChangedMark(mark: self) { $0.offset.width += offset.width; $0.offset.height += offset.height } }
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some AxisMark { offset(CGSize(width: x, height: y)) }
}
extension Never: AxisMark { public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init() } }
extension Optional: AxisMark where Wrapped: AxisMark { public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { self?._apxParts(value) ?? .init() } }
extension BuilderEmpty: AxisMark { public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init() } }
extension BuilderPair: AxisMark where First: AxisMark, Second: AxisMark { public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { .init(all: first._apxParts(value).all + second._apxParts(value).all) } }
extension BuilderTuple: AxisMark where repeat each T: AxisMark {
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { var p = _ApxAxisParts(); repeat p.all += (each content)._apxParts(value).all; return p }
}
extension BuilderConditional: AxisMark where TrueContent: AxisMark, FalseContent: AxisMark {
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { switch storage { case .trueContent(let c): return c._apxParts(value); case .falseContent(let c): return c._apxParts(value) } }
}
@frozen public struct AnyAxisMark: AxisMark {
  @usableFromInline let content: any AxisMark
  @inlinable public init(_ content: any AxisMark) { self.content = content }
  @inlinable public init(erasing content: some AxisMark) { self.content = content }
  public func _apxParts(_ value: AxisValue) -> _ApxAxisParts { content._apxParts(value) }
}
@resultBuilder public struct AxisMarkBuilder {
  @_alwaysEmitIntoClient public static func buildExpression<Content: AxisMark>(_ content: Content) -> Content { content }
  @_alwaysEmitIntoClient public static func buildBlock() -> some AxisMark { BuilderEmpty() }
  @_alwaysEmitIntoClient public static func buildBlock<T: AxisMark>(_ content: T) -> T { content }
  @_disfavoredOverload @_alwaysEmitIntoClient public static func buildBlock<each T: AxisMark>(_ content: repeat each T) -> some AxisMark { BuilderTuple(repeat each content) }
  @_alwaysEmitIntoClient public static func buildIf<T: AxisMark>(_ content: T?) -> T? { content }
  @_alwaysEmitIntoClient public static func buildEither<T1: AxisMark, T2: AxisMark>(first: T1) -> BuilderConditional<T1, T2> { .init(storage: .trueContent(first)) }
  @_alwaysEmitIntoClient public static func buildEither<T1: AxisMark, T2: AxisMark>(second: T2) -> BuilderConditional<T1, T2> { .init(storage: .falseContent(second)) }
  @_alwaysEmitIntoClient public static func buildLimitedAvailability<Content: AxisMark>(_ content: Content) -> AnyAxisMark { AnyAxisMark(erasing: content) }
}

// MARK: The marks of an axis

struct AxisSet {
  var values: AxisMarkValues, preset: AxisMarkPreset.Kind = .automatic, position: AxisMarkPosition.Kind = .automatic
  /// Nil for the ones that an axis has when nothing is said.
  var marks: ((AxisValue) -> [AxisPart])? = nil
  var stroke: StrokeStyle? = nil, format: ((_ApxDatum, Locale) -> String?)? = nil
}
public struct _ApxAxisSets { var all: [AxisSet] = [] }
public protocol AxisContent { var _apxSets: _ApxAxisSets { get } }
public struct AxisMarks<Content: AxisMark>: AxisContent {
  let set: AxisSet
  public var _apxSets: _ApxAxisSets { .init(all: [set]) }
  public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, @AxisMarkBuilder content: @escaping (AxisValue) -> Content) {
    set = AxisSet(values: values, preset: preset.kind, position: position.kind, marks: { content($0)._apxParts($0).all })
  }
  public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, @AxisMarkBuilder content: @escaping () -> Content) {
    set = AxisSet(values: values, preset: preset.kind, position: position.kind, marks: { content()._apxParts($0).all })
  }
  public init<Value: Plottable>(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Value], @AxisMarkBuilder content: @escaping (AxisValue) -> Content) {
    set = AxisSet(values: these(values), preset: preset.kind, position: position.kind, marks: { content($0)._apxParts($0).all })
  }
  public init<Value: Plottable>(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Value], @AxisMarkBuilder content: @escaping () -> Content) {
    set = AxisSet(values: these(values), preset: preset.kind, position: position.kind, marks: { content()._apxParts($0).all })
  }
  public init(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, stroke: StrokeStyle? = nil) where Content == Never {
    set = AxisSet(values: values, preset: preset.kind, position: position.kind, stroke: stroke)
  }
  public init<Value: Plottable>(preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Value], stroke: StrokeStyle? = nil) where Content == Never {
    set = AxisSet(values: these(values), preset: preset.kind, position: position.kind, stroke: stroke)
  }
  public init<Format: FormatStyle>(format: Format, preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: AxisMarkValues = .automatic, stroke: StrokeStyle? = nil) where Content == Never, Format.FormatInput: Plottable, Format.FormatOutput == String {
    set = AxisSet(values: values, preset: preset.kind, position: position.kind, stroke: stroke, format: formatter(format))
  }
  public init<Value: Plottable, Format: FormatStyle>(format: Format, preset: AxisMarkPreset = .automatic, position: AxisMarkPosition = .automatic, values: [Value], stroke: StrokeStyle? = nil) where Content == Never, Value == Format.FormatInput, Format.FormatOutput == String {
    set = AxisSet(values: these(values), preset: preset.kind, position: position.kind, stroke: stroke, format: formatter(format))
  }
}
private func these<V: Plottable>(_ v: [V]) -> AxisMarkValues { AxisMarkValues(kind: .these(v.map(\.datum))) }

struct LayeredAxis<C: AxisContent>: AxisContent { let content: C; var _apxSets: _ApxAxisSets { content._apxSets } }
extension AxisContent {
  /// Alone it changes nothing that can be seen.
  public func compositingLayer() -> some AxisContent { LayeredAxis(content: self) }
  public func compositingLayer<V: View>(@ViewBuilder style: (PlaceholderContentView<Self>) -> V) -> some AxisContent { gap("compositingLayer(style:) of an axis"); return LayeredAxis(content: self) }
}
extension Optional: AxisContent where Wrapped: AxisContent { public var _apxSets: _ApxAxisSets { self?._apxSets ?? .init() } }
extension BuilderEmpty: AxisContent { public var _apxSets: _ApxAxisSets { .init() } }
extension BuilderPair: AxisContent where First: AxisContent, Second: AxisContent { public var _apxSets: _ApxAxisSets { .init(all: first._apxSets.all + second._apxSets.all) } }
extension BuilderTuple: AxisContent where repeat each T: AxisContent {
  public var _apxSets: _ApxAxisSets { var s = _ApxAxisSets(); repeat s.all += (each content)._apxSets.all; return s }
}
extension BuilderConditional: AxisContent where TrueContent: AxisContent, FalseContent: AxisContent {
  public var _apxSets: _ApxAxisSets { switch storage { case .trueContent(let c): return c._apxSets; case .falseContent(let c): return c._apxSets } }
}
@frozen public struct AnyAxisContent: AxisContent {
  @usableFromInline let content: any AxisContent
  @inlinable public init(_ content: any AxisContent) { self.content = content }
  @inlinable public init(erasing content: some AxisContent) { self.content = content }
  public var _apxSets: _ApxAxisSets { content._apxSets }
}
@resultBuilder public struct AxisContentBuilder {
  @_alwaysEmitIntoClient public static func buildExpression<Content: AxisContent>(_ content: Content) -> Content { content }
  @_alwaysEmitIntoClient public static func buildBlock() -> some AxisContent { BuilderEmpty() }
  @_alwaysEmitIntoClient public static func buildBlock<T: AxisContent>(_ content: T) -> T { content }
  @_disfavoredOverload @_alwaysEmitIntoClient public static func buildBlock<each T: AxisContent>(_ content: repeat each T) -> some AxisContent { BuilderTuple(repeat each content) }
  @_alwaysEmitIntoClient public static func buildIf<T: AxisContent>(_ content: T?) -> T? { content }
  @_alwaysEmitIntoClient public static func buildEither<T1: AxisContent, T2: AxisContent>(first: T1) -> BuilderConditional<T1, T2> { .init(storage: .trueContent(first)) }
  @_alwaysEmitIntoClient public static func buildEither<T1: AxisContent, T2: AxisContent>(second: T2) -> BuilderConditional<T1, T2> { .init(storage: .falseContent(second)) }
  @_alwaysEmitIntoClient public static func buildLimitedAvailability<Content: AxisContent>(_ content: Content) -> AnyAxisContent { AnyAxisContent(erasing: content) }
}
