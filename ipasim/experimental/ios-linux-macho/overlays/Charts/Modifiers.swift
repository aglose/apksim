// How marks look, and the modifiers that say it. As for views, the one nearest to the mark counts.
import CoreGraphics
import Foundation
import SwiftUI

enum Paint { case style(AnyShapeStyle, AnyHashable?), by(Field) }
enum LineLook { case style(StrokeStyle), by(Field) }
enum SymbolLook { case shape(AnyChartSymbolShape), view(AnyView), by(Field) }
enum SizeLook { case area(CGFloat), size(CGSize), by(Field) }
struct Shift: Equatable { var x0: CGFloat = 0, x1: CGFloat = 0, y0: CGFloat = 0, y1: CGFloat = 0 }

typealias Look = Shared<LookParts>
private let plain = Look(LookParts())
extension Shared where Parts == LookParts { init() { self = plain } }
struct LookParts {
  var paint: Paint?, line: LineLook?, symbol: SymbolLook?, size: SizeLook?
  var interpolation: InterpolationMethod?, corner: (radius: CGFloat, style: RoundedCornerStyle)?
  var opacity = 1.0, shift = Shift(), z = 0.0, isAligned = false
  var position: [(value: Field, axis: Axis?, span: MarkDimension)] = []
  /// Of the collector: annotations, masks, layers, from the outermost to the innermost.
  var groups: [Int] = []
  var label: Text?, value: Text?, identifier: String?, isHidden = false
}
/// What is done with some marks together.
struct Group {
  enum Kind { case annotation(Annotation), clip(AnyShape, FillStyle), mask(Collector), blur(CGFloat), shadow(Color, CGFloat, CGFloat, CGFloat), layer, fade(Double) }
  var kind: Kind
}
struct Annotation {
  var position: AnnotationPosition, alignment: Alignment, spacing: CGFloat?, overflow: AnnotationOverflowResolution?, content: (AnnotationContext) -> AnyView
}

struct Changed<C: ChartContent>: ChartContent {
  typealias Body = Never
  let content: C, change: @MainActor (inout Look, Collector) -> Void
  static func _collectChartContent(content: Self, inputs: _ChartContentCollectInputs) -> _ChartContentCollectOutputs {
    var i = inputs, c = content.change
    let into = i.into
    if i.each.isEmpty { c(&i.look, into) }
    else {  // a value for each element was said farther out: this one is nearer
      let n = into.groups.count
      var once = Look()
      c(&once, into)
      if into.groups.count > n { let g = once.groups; c = { l, _ in l.groups += g } }  // one group for all elements
      i.each.append { _, l in c(&l, into) }
    }
    return C._collectChartContent(content: content.content, inputs: i)
  }
}
extension ChartContent {
  func with(_ change: @escaping @MainActor (inout Look) -> Void) -> Changed<Self> { Changed(content: self) { l, _ in change(&l) } }
  func grouped(_ k: Group.Kind) -> Changed<Self> {
    Changed(content: self) { l, c in
      // What was made see-through with its shadow fades as one: the shadow is not seen through the mark.
      if case .shadow = k, l.opacity < 1 { l.groups.append(c.group(Group(kind: .fade(l.opacity)))); l.opacity = 1 }
      l.groups.append(c.group(Group(kind: k)))
    }
  }

  public func foregroundStyle<S: ShapeStyle>(_ style: S) -> some ChartContent { with { $0.paint = .style(AnyShapeStyle(style), (style as? any Hashable).map { AnyHashable($0) }) } }
  public func foregroundStyle<D: Plottable>(by value: PlottableValue<D>) -> some ChartContent { with { $0.paint = .by(value.field) } }
  public func opacity(_ value: Double) -> some ChartContent { with { $0.opacity *= value } }
  public func lineStyle(_ style: StrokeStyle) -> some ChartContent { with { $0.line = .style(style) } }
  public func lineStyle<D: Plottable>(by value: PlottableValue<D>) -> some ChartContent { with { $0.line = .by(value.field) } }
  public func interpolationMethod(_ method: InterpolationMethod) -> some ChartContent { with { $0.interpolation = method } }
  public func symbol<S: ChartSymbolShape>(_ symbol: S) -> some ChartContent { with { $0.symbol = .shape(AnyChartSymbolShape(symbol)) } }
  public func symbol<D: Plottable>(by value: PlottableValue<D>) -> some ChartContent { with { $0.symbol = .by(value.field) } }
  public func symbol<V: View>(@ViewBuilder symbol: () -> V) -> some ChartContent { let v = AnyView(symbol()); return with { $0.symbol = .view(v) } }
  public func symbolSize(_ size: CGSize) -> some ChartContent { with { $0.size = .size(size) } }
  public func symbolSize(_ area: CGFloat) -> some ChartContent { with { $0.size = .area(area) } }
  public func symbolSize<D: Plottable>(by value: PlottableValue<D>) -> some ChartContent { with { $0.size = .by(value.field) } }
  public func position<P: Plottable>(by value: PlottableValue<P>, axis: Axis? = nil, span: MarkDimension = .automatic) -> some ChartContent { with { $0.position.append((value.field, axis, span)) } }
  public func cornerRadius(_ radius: CGFloat, style: RoundedCornerStyle = .continuous) -> some ChartContent { with { $0.corner = (radius, style) } }
  public func alignsMarkStylesWithPlotArea(_ aligns: Bool = true) -> some ChartContent { with { $0.isAligned = aligns } }
  public func zIndex(_ value: Double) -> some ChartContent { with { $0.z = value } }

  public func offset(_ value: CGSize) -> some ChartContent { offset(xStart: value.width, xEnd: value.width, yStart: value.height, yEnd: value.height) }
  public func offset(x: CGFloat = 0, y: CGFloat = 0) -> some ChartContent { offset(xStart: x, xEnd: x, yStart: y, yEnd: y) }
  public func offset(x: CGFloat = 0, yStart: CGFloat = 0, yEnd: CGFloat = 0) -> some ChartContent { offset(xStart: x, xEnd: x, yStart: yStart, yEnd: yEnd) }
  public func offset(xStart: CGFloat = 0, xEnd: CGFloat = 0, y: CGFloat = 0) -> some ChartContent { offset(xStart: xStart, xEnd: xEnd, yStart: y, yEnd: y) }
  public func offset(xStart: CGFloat = 0, xEnd: CGFloat = 0, yStart: CGFloat = 0, yEnd: CGFloat = 0) -> some ChartContent {
    with { $0.shift.x0 += xStart; $0.shift.x1 += xEnd; $0.shift.y0 += yStart; $0.shift.y1 += yEnd }
  }

  public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) -> some ChartContent {
    let v = AnyView(content())
    return grouped(.annotation(Annotation(position: position, alignment: alignment, spacing: spacing, overflow: nil) { _ in v }))
  }
  public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: @escaping (AnnotationContext) -> C) -> some ChartContent {
    grouped(.annotation(Annotation(position: position, alignment: alignment, spacing: spacing, overflow: nil) { AnyView(content($0)) }))
  }
  public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, overflowResolution: AnnotationOverflowResolution, @ViewBuilder content: () -> C) -> some ChartContent {
    let v = AnyView(content())
    return grouped(.annotation(Annotation(position: position, alignment: alignment, spacing: spacing, overflow: overflowResolution) { _ in v }))
  }
  public func annotation<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment = .center, spacing: CGFloat? = nil, overflowResolution: AnnotationOverflowResolution, @ViewBuilder content: @escaping (AnnotationContext) -> C) -> some ChartContent {
    grouped(.annotation(Annotation(position: position, alignment: alignment, spacing: spacing, overflow: overflowResolution) { AnyView(content($0)) }))
  }

  public func clipShape(_ shape: some Shape, style: FillStyle = FillStyle()) -> some ChartContent { grouped(.clip(AnyShape(shape), style)) }
  public func mask<C: ChartContent>(@ChartContentBuilder content: () -> C) -> some ChartContent { grouped(.mask(collect(content()))) }
  public func blur(radius: CGFloat) -> some ChartContent { grouped(.blur(radius)) }
  public func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some ChartContent { grouped(.shadow(color, radius, x, y)) }
  public func compositingLayer() -> some ChartContent { grouped(.layer) }
  /// SwiftUI alone makes a `PlaceholderContentView`: the marks are shown without what the closure would do.
  public func compositingLayer<V: View>(@ViewBuilder style: (PlaceholderContentView<Self>) -> V) -> some ChartContent { gap("compositingLayer(style:)"); return grouped(.layer) }

  public func accessibilityLabel(_ label: Text) -> some ChartContent { with { $0.label = label } }
  public func accessibilityLabel(_ labelKey: LocalizedStringKey) -> some ChartContent { with { $0.label = Text(labelKey) } }
  @_disfavoredOverload public func accessibilityLabel<S: StringProtocol>(_ label: S) -> some ChartContent { with { $0.label = Text(label) } }
  @_disfavoredOverload public func accessibilityLabel(_ labelResource: LocalizedStringResource) -> some ChartContent { with { $0.label = Text(labelResource) } }
  public func accessibilityValue(_ valueDescription: Text) -> some ChartContent { with { $0.value = valueDescription } }
  public func accessibilityValue(_ valueKey: LocalizedStringKey) -> some ChartContent { with { $0.value = Text(valueKey) } }
  @_disfavoredOverload public func accessibilityValue<S: StringProtocol>(_ value: S) -> some ChartContent { with { $0.value = Text(value) } }
  @_disfavoredOverload public func accessibilityValue(_ valueResource: LocalizedStringResource) -> some ChartContent { with { $0.value = Text(valueResource) } }
  public func accessibilityHidden(_ hidden: Bool) -> some ChartContent { with { $0.isHidden = hidden } }
  public func accessibilityIdentifier(_ identifier: String) -> some ChartContent { with { $0.identifier = identifier } }
}

public struct AnnotationContext { public let targetSize: CGSize }
public struct AnnotationPosition: Equatable, Sendable {
  /// Beside the mark: -1 before or above, 1 after or below, 0 at its middle. Nil when the chart chooses.
  let side: SIMD2<Int>?
  init(_ x: Int, _ y: Int) { side = SIMD2(x, y) }
  init() { side = nil }
  public static let automatic = AnnotationPosition()
  public static let overlay = AnnotationPosition(0, 0)
  public static let top = AnnotationPosition(0, -1)
  public static let topLeading = AnnotationPosition(-1, -1)
  public static let topTrailing = AnnotationPosition(1, -1)
  public static let bottom = AnnotationPosition(0, 1)
  public static let bottomLeading = AnnotationPosition(-1, 1)
  public static let bottomTrailing = AnnotationPosition(1, 1)
  public static let leading = AnnotationPosition(-1, 0)
  public static let trailing = AnnotationPosition(1, 0)
}
public struct AnnotationOverflowResolution: Sendable {
  public struct Boundary: Sendable {
    enum Kind { case automatic, chart, plot }
    let kind: Kind
    public static let automatic = Boundary(kind: .automatic)
    public static let chart = Boundary(kind: .chart)
    public static let plot = Boundary(kind: .plot)
  }
  public struct Strategy: Sendable {
    enum Kind { case automatic, fit(Boundary), padScale, disabled }
    let kind: Kind
    var padsScale: Bool { if case .padScale = kind { true } else { false } }
    public static let automatic = Strategy(kind: .automatic)
    public static let fit = Strategy(kind: .fit(.automatic))
    public static func fit(to boundary: Boundary) -> Strategy { Strategy(kind: .fit(boundary)) }
    public static let padScale = Strategy(kind: .padScale)
    public static let disabled = Strategy(kind: .disabled)
  }
  var x: Strategy, y: Strategy
  public init(x: Strategy = .automatic, y: Strategy = .automatic) { self.x = x; self.y = y }
  public static let automatic = AnnotationOverflowResolution()
}
