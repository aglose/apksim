// What is said about a chart from outside of it, also for all charts in a view.
import CoreGraphics
import Foundation
import SwiftUI

extension View {
  nonisolated func charts(_ change: @escaping (inout Config) -> Void) -> some View { transformEnvironment(\.chart, transform: change) }

  // MARK: Axes

  nonisolated public func chartXAxis(_ visibility: Visibility) -> some View { charts { $0.xHidden = visibility == .hidden } }
  nonisolated public func chartXAxis<Content: AxisContent>(@AxisContentBuilder content: () -> Content) -> some View { let c = content()._apxSets.all; return charts { $0.xAxis = c } }
  nonisolated public func chartXAxisStyle<Content: View>(@ViewBuilder content: @escaping (ChartAxisContent) -> Content) -> some View { charts { $0.xStyle = { AnyView(content($0)) } } }
  nonisolated public func chartXAxisLabel(_ labelKey: LocalizedStringKey, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(labelKey)); return charts { $0.xTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  @_disfavoredOverload nonisolated public func chartXAxisLabel<S: StringProtocol>(_ label: S, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(label)); return charts { $0.xTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  @_disfavoredOverload nonisolated public func chartXAxisLabel(_ labelResource: LocalizedStringResource, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(labelResource)); return charts { $0.xTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  nonisolated public func chartXAxisLabel<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) -> some View { let v = AnyView(content()); return charts { $0.xTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  nonisolated public func chartXScale<Domain: ScaleDomain, Range: PositionScaleRange>(domain: Domain, range: Range, type: ScaleType? = nil) -> some View { let d = domain._apxDomain, r = range._apxPlaces; return charts { $0.x.domain = d; $0.x.places = r; $0.x.type = type?.kind ?? $0.x.type } }
  nonisolated public func chartXScale<Domain: ScaleDomain>(domain: Domain, type: ScaleType? = nil) -> some View { let d = domain._apxDomain; return charts { $0.x.domain = d; $0.x.type = type?.kind ?? $0.x.type } }
  nonisolated public func chartXScale<Range: PositionScaleRange>(range: Range, type: ScaleType? = nil) -> some View { let r = range._apxPlaces; return charts { $0.x.places = r; $0.x.type = type?.kind ?? $0.x.type } }
  nonisolated public func chartXScale(type: ScaleType? = nil) -> some View { charts { $0.x.type = type?.kind ?? $0.x.type } }
  nonisolated public func chartXVisibleDomain<P: Plottable & Numeric>(length: P) -> some View { let n = length.datum.number; return charts { $0.xScroll.visible = n } }
  nonisolated public func chartScrollPosition(initialX: some Plottable) -> some View { let d = initialX.datum; return charts { $0.xScroll.initial = d } }
  public func chartScrollPosition<P: Plottable>(x: Binding<P>) -> some View { let now = x.wrappedValue.datum; return charts { $0.xScroll.now = now; $0.xScroll.tell = { d in guard let v = P.make(d, rounds: true) else { return nil }; if v.datum != x.wrappedValue.datum { x.wrappedValue = v }; return v.datum } } }
  public func chartXSelection<P: Plottable>(value: Binding<P?>) -> some View { charts { $0.selectX = { d in let v = d.flatMap { P.make($0, rounds: true) }; if v?.datum != value.wrappedValue?.datum { value.wrappedValue = v } } } }
  public func chartXSelection<P: Plottable & Comparable>(range: Binding<ClosedRange<P>?>) -> some View {
    charts {
      $0.rangesX = true
      $0.selectXs = { d in
        guard let d, let a = P.make(d.0, rounds: true), let b = P.make(d.1, rounds: true) else { if range.wrappedValue != nil { range.wrappedValue = nil }; return }
        let r = min(a, b) ... max(a, b)
        if range.wrappedValue != r { range.wrappedValue = r }
      }
    }
  }
  nonisolated public func chartYAxis(_ visibility: Visibility) -> some View { charts { $0.yHidden = visibility == .hidden } }
  nonisolated public func chartYAxis<Content: AxisContent>(@AxisContentBuilder content: () -> Content) -> some View { let c = content()._apxSets.all; return charts { $0.yAxis = c } }
  nonisolated public func chartYAxisStyle<Content: View>(@ViewBuilder content: @escaping (ChartAxisContent) -> Content) -> some View { charts { $0.yStyle = { AnyView(content($0)) } } }
  nonisolated public func chartYAxisLabel(_ labelKey: LocalizedStringKey, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(labelKey)); return charts { $0.yTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  @_disfavoredOverload nonisolated public func chartYAxisLabel<S: StringProtocol>(_ label: S, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(label)); return charts { $0.yTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  @_disfavoredOverload nonisolated public func chartYAxisLabel(_ labelResource: LocalizedStringResource, position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { let v = AnyView(Text(labelResource)); return charts { $0.yTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  nonisolated public func chartYAxisLabel<C: View>(position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> C) -> some View { let v = AnyView(content()); return charts { $0.yTitles.append(.init(view: v, position: position, alignment: alignment, spacing: spacing)) } }
  nonisolated public func chartYScale<Domain: ScaleDomain, Range: PositionScaleRange>(domain: Domain, range: Range, type: ScaleType? = nil) -> some View { let d = domain._apxDomain, r = range._apxPlaces; return charts { $0.y.domain = d; $0.y.places = r; $0.y.type = type?.kind ?? $0.y.type } }
  nonisolated public func chartYScale<Domain: ScaleDomain>(domain: Domain, type: ScaleType? = nil) -> some View { let d = domain._apxDomain; return charts { $0.y.domain = d; $0.y.type = type?.kind ?? $0.y.type } }
  nonisolated public func chartYScale<Range: PositionScaleRange>(range: Range, type: ScaleType? = nil) -> some View { let r = range._apxPlaces; return charts { $0.y.places = r; $0.y.type = type?.kind ?? $0.y.type } }
  nonisolated public func chartYScale(type: ScaleType? = nil) -> some View { charts { $0.y.type = type?.kind ?? $0.y.type } }
  nonisolated public func chartYVisibleDomain<P: Plottable & Numeric>(length: P) -> some View { let n = length.datum.number; return charts { $0.yScroll.visible = n } }
  nonisolated public func chartScrollPosition(initialY: some Plottable) -> some View { let d = initialY.datum; return charts { $0.yScroll.initial = d } }
  public func chartScrollPosition<P: Plottable>(y: Binding<P>) -> some View { let now = y.wrappedValue.datum; return charts { $0.yScroll.now = now; $0.yScroll.tell = { d in guard let v = P.make(d, rounds: true) else { return nil }; if v.datum != y.wrappedValue.datum { y.wrappedValue = v }; return v.datum } } }
  public func chartYSelection<P: Plottable>(value: Binding<P?>) -> some View { charts { $0.selectY = { d in let v = d.flatMap { P.make($0, rounds: true) }; if v?.datum != value.wrappedValue?.datum { value.wrappedValue = v } } } }
  public func chartYSelection<P: Plottable & Comparable>(range: Binding<ClosedRange<P>?>) -> some View {
    charts {
      $0.rangesY = true
      $0.selectYs = { d in
        guard let d, let a = P.make(d.0, rounds: true), let b = P.make(d.1, rounds: true) else { if range.wrappedValue != nil { range.wrappedValue = nil }; return }
        let r = min(a, b) ... max(a, b)
        if range.wrappedValue != r { range.wrappedValue = r }
      }
    }
  }

  nonisolated public func chartScrollableAxes(_ axes: Axis.Set) -> some View { charts { $0.scrolls = axes } }
  nonisolated public func chartScrollTargetBehavior(_ behavior: some ChartScrollTargetBehavior) -> some View { charts { $0.behavior = behavior } }
  public func chartAngleSelection<P: Plottable>(value: Binding<P?>) -> some View { charts { $0.selectAngle = { d in let v = d.flatMap { P.make($0, rounds: true) }; if v?.datum != value.wrappedValue?.datum { value.wrappedValue = v } } } }
  nonisolated public func chartGesture(_ gesture: @escaping (ChartProxy) -> some Gesture) -> some View { charts { $0.gesture = { p, v in AnyView(v.gesture(gesture(p))) } } }

  // MARK: Around and over the plot

  nonisolated public func chartPlotStyle<Content: View>(@ViewBuilder content: @escaping (ChartPlotContent) -> Content) -> some View { charts { $0.plotStyle = { AnyView(content($0)) } } }
  public func chartOverlay<V: View>(alignment: Alignment = .center, @ViewBuilder content: @escaping (ChartProxy) -> V) -> some View { overlayPreferenceValue(PlotKey.self) { WithProxy(info: $0, alignment: alignment, content: content) } }
  public func chartBackground<V: View>(alignment: Alignment = .center, @ViewBuilder content: @escaping (ChartProxy) -> V) -> some View { backgroundPreferenceValue(PlotKey.self) { WithProxy(info: $0, alignment: alignment, content: content) } }
  nonisolated public func chartLegend(_ visibility: Visibility) -> some View { charts { $0.legend.visibility = visibility } }
  nonisolated public func chartLegend(position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil) -> some View { charts { $0.legend.position = position; $0.legend.alignment = alignment; $0.legend.spacing = spacing } }
  nonisolated public func chartLegend<Content: View>(position: AnnotationPosition = .automatic, alignment: Alignment? = nil, spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) -> some View { let v = AnyView(content()); return charts { $0.legend = .init(position: position, alignment: alignment, spacing: spacing, view: v) } }

  // MARK: Colors, symbols, lines and sizes

  nonisolated public func chartForegroundStyleScale<DataValue: Plottable, S: ShapeStyle>(_ mapping: KeyValuePairs<DataValue, S>) -> some View {
    var d: [_ApxDatum] = [], to: [_ApxDatum: S] = [:]
    for (k, v) in mapping { if to[k.datum] == nil { d.append(k.datum) }; to[k.datum] = v }
    return charts { [d, to] in $0.colors = VisualSaid(map: { to[$0].map { AnyShapeStyle($0) } }, mapped: d) }
  }
  nonisolated public func chartForegroundStyleScale<Domain: Collection, S: ShapeStyle>(domain: Domain, mapping: @escaping (Domain.Element) -> S) -> some View where Domain.Element: Plottable { let d = domain.map(\.datum); return charts { $0.colors = VisualSaid(map: { Domain.Element.make($0).map { AnyShapeStyle(mapping($0)) } }, mapped: d) } }
  nonisolated public func chartForegroundStyleScale<DataValue: Plottable, S: ShapeStyle>(mapping: @escaping (DataValue) -> S) -> some View { charts { $0.colors.map = { DataValue.make($0).map { AnyShapeStyle(mapping($0)) } } } }
  nonisolated public func chartForegroundStyleScale<Domain: ScaleDomain, Range: ScaleRange>(domain: Domain, range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue: ShapeStyle { let d = domain._apxDomain; return charts { $0.colors.domain = d; $0.colors.type = type?.kind ?? $0.colors.type; $0.colors.colors = visuals(range) as? [Color]; $0.colors.range = visuals(range).map { AnyShapeStyle($0) } } }
  nonisolated public func chartForegroundStyleScale<Domain: ScaleDomain>(domain: Domain, type: ScaleType? = nil) -> some View { let d = domain._apxDomain; return charts { $0.colors.domain = d; $0.colors.type = type?.kind ?? $0.colors.type; } }
  nonisolated public func chartForegroundStyleScale<Range: ScaleRange>(range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue: ShapeStyle { charts { $0.colors.type = type?.kind ?? $0.colors.type; $0.colors.colors = visuals(range) as? [Color]; $0.colors.range = visuals(range).map { AnyShapeStyle($0) } } }
  nonisolated public func chartForegroundStyleScale(type: ScaleType? = nil) -> some View { charts { $0.colors.type = type?.kind ?? $0.colors.type; } }
  nonisolated public func chartSymbolScale<DataValue: Plottable, S: ChartSymbolShape>(_ mapping: KeyValuePairs<DataValue, S>) -> some View {
    var d: [_ApxDatum] = [], to: [_ApxDatum: S] = [:]
    for (k, v) in mapping { if to[k.datum] == nil { d.append(k.datum) }; to[k.datum] = v }
    return charts { [d, to] in $0.symbols = VisualSaid(map: { to[$0].map { AnyChartSymbolShape($0) } }, mapped: d) }
  }
  nonisolated public func chartSymbolScale<Domain: Collection, S: ChartSymbolShape>(domain: Domain, mapping: @escaping (Domain.Element) -> S) -> some View where Domain.Element: Plottable { let d = domain.map(\.datum); return charts { $0.symbols = VisualSaid(map: { Domain.Element.make($0).map { AnyChartSymbolShape(mapping($0)) } }, mapped: d) } }
  nonisolated public func chartSymbolScale<DataValue: Plottable, S: ChartSymbolShape>(mapping: @escaping (DataValue) -> S) -> some View { charts { $0.symbols.map = { DataValue.make($0).map { AnyChartSymbolShape(mapping($0)) } } } }
  nonisolated public func chartSymbolScale<Domain: ScaleDomain, Range: ScaleRange>(domain: Domain, range: Range) -> some View where Range.VisualValue: ChartSymbolShape { let d = domain._apxDomain; return charts { $0.symbols.domain = d; $0.symbols.range = visuals(range).map { AnyChartSymbolShape($0) } } }
  nonisolated public func chartSymbolScale<Domain: ScaleDomain>(domain: Domain) -> some View { let d = domain._apxDomain; return charts { $0.symbols.domain = d; } }
  nonisolated public func chartSymbolScale<Range: ScaleRange>(range: Range) -> some View where Range.VisualValue: ChartSymbolShape { charts { $0.symbols.range = visuals(range).map { AnyChartSymbolShape($0) } } }
  @_disfavoredOverload nonisolated public func chartSymbolScale<DataValue: Plottable>(_ mapping: KeyValuePairs<DataValue, any ChartSymbolShape>) -> some View {
    var d: [_ApxDatum] = [], to: [_ApxDatum: AnyChartSymbolShape] = [:]
    for (k, v) in mapping { if to[k.datum] == nil { d.append(k.datum) }; to[k.datum] = AnyChartSymbolShape(v) }
    return charts { [d, to] in $0.symbols = VisualSaid(map: { to[$0] }, mapped: d) }
  }
  @_disfavoredOverload nonisolated public func chartSymbolScale<Domain: ScaleDomain>(domain: Domain, range: [any ChartSymbolShape]) -> some View { let d = domain._apxDomain; return charts { $0.symbols.domain = d; $0.symbols.range = range.map { AnyChartSymbolShape($0) } } }
  @_disfavoredOverload nonisolated public func chartSymbolScale(range: [any ChartSymbolShape]) -> some View { charts { $0.symbols.range = range.map { AnyChartSymbolShape($0) } } }
  nonisolated public func chartLineStyleScale<DataValue: Plottable>(_ mapping: KeyValuePairs<DataValue, StrokeStyle>) -> some View {
    var d: [_ApxDatum] = [], to: [_ApxDatum: StrokeStyle] = [:]
    for (k, v) in mapping { if to[k.datum] == nil { d.append(k.datum) }; to[k.datum] = v }
    return charts { [d, to] in $0.lines = VisualSaid(map: { to[$0].map { $0 } }, mapped: d) }
  }
  nonisolated public func chartLineStyleScale<Domain: Collection>(domain: Domain, mapping: @escaping (Domain.Element) -> StrokeStyle) -> some View where Domain.Element: Plottable { let d = domain.map(\.datum); return charts { $0.lines = VisualSaid(map: { Domain.Element.make($0).map { mapping($0) } }, mapped: d) } }
  nonisolated public func chartLineStyleScale<DataValue: Plottable>(mapping: @escaping (DataValue) -> StrokeStyle) -> some View { charts { $0.lines.map = { DataValue.make($0).map { mapping($0) } } } }
  nonisolated public func chartLineStyleScale<Domain: ScaleDomain, Range: ScaleRange>(domain: Domain, range: Range) -> some View where Range.VisualValue == StrokeStyle { let d = domain._apxDomain; return charts { $0.lines.domain = d; $0.lines.range = visuals(range).map { $0 } } }
  nonisolated public func chartLineStyleScale<Domain: ScaleDomain>(domain: Domain) -> some View { let d = domain._apxDomain; return charts { $0.lines.domain = d; } }
  nonisolated public func chartLineStyleScale<Range: ScaleRange>(range: Range) -> some View where Range.VisualValue == StrokeStyle { charts { $0.lines.range = visuals(range).map { $0 } } }
  nonisolated public func chartSymbolSizeScale<DataValue: Plottable>(_ mapping: KeyValuePairs<DataValue, CGFloat>) -> some View {
    var d: [_ApxDatum] = [], to: [_ApxDatum: CGFloat] = [:]
    for (k, v) in mapping { if to[k.datum] == nil { d.append(k.datum) }; to[k.datum] = v }
    return charts { [d, to] in $0.sizes = VisualSaid(map: { to[$0].map { $0 } }, mapped: d) }
  }
  nonisolated public func chartSymbolSizeScale<Domain: Collection>(domain: Domain, mapping: @escaping (Domain.Element) -> CGFloat) -> some View where Domain.Element: Plottable { let d = domain.map(\.datum); return charts { $0.sizes = VisualSaid(map: { Domain.Element.make($0).map { mapping($0) } }, mapped: d) } }
  nonisolated public func chartSymbolSizeScale<DataValue: Plottable>(mapping: @escaping (DataValue) -> CGFloat) -> some View { charts { $0.sizes.map = { DataValue.make($0).map { mapping($0) } } } }
  nonisolated public func chartSymbolSizeScale<Domain: ScaleDomain, Range: ScaleRange>(domain: Domain, range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue == CGFloat { let d = domain._apxDomain; return charts { $0.sizes.domain = d; $0.sizes.type = type?.kind ?? $0.sizes.type; $0.sizes.range = visuals(range).map { $0 } } }
  nonisolated public func chartSymbolSizeScale<Domain: ScaleDomain>(domain: Domain, type: ScaleType? = nil) -> some View { let d = domain._apxDomain; return charts { $0.sizes.domain = d; $0.sizes.type = type?.kind ?? $0.sizes.type; } }
  nonisolated public func chartSymbolSizeScale<Range: ScaleRange>(range: Range, type: ScaleType? = nil) -> some View where Range.VisualValue == CGFloat { charts { $0.sizes.type = type?.kind ?? $0.sizes.type; $0.sizes.range = visuals(range).map { $0 } } }
  nonisolated public func chartSymbolSizeScale(type: ScaleType? = nil) -> some View { charts { $0.sizes.type = type?.kind ?? $0.sizes.type; } }
}
/// The results of a range: those of an array, the colors of a gradient, or the two ends.
private func visuals<R: ScaleRange>(_ r: R) -> [R.VisualValue] {
  if let a = r as? [R.VisualValue] { return a }
  if let g = r as? Gradient ?? (r as? AnyGradient)?._apxGradient { return g.stops.map(\.color) as? [R.VisualValue] ?? [] }
  if let c = r as? ClosedRange<CGFloat> { return [c.lowerBound, c.upperBound] as? [R.VisualValue] ?? [] }
  gap("a scale's range of the type \(R.self)")
  return []
}
