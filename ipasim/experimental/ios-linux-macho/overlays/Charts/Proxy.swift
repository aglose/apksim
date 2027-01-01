// What an app asks a chart that is on the screen, and where a chart that scrolls comes to rest.
import CoreGraphics
import Foundation
import SwiftUI

public struct ChartProxy {
  let info: PlotInfo?, size: CGSize
  /// Counted from the corner of the whole plot, also when only a part of it is seen.
  private var drawing: Drawing? { MainActor.assumeIsolated { info.map { Drawing($0.model, size) } } }

  public var plotSize: CGSize { guard let i = info else { return .zero }; let z = MainActor.assumeIsolated { i.model.zoom }; return CGSize(width: size.width * z.0, height: size.height * z.1) }
  public var plotAreaSize: CGSize { plotSize }
  public var plotFrame: Anchor<CGRect>? { info?.plot ?? info?.anchors?.info?.plot }
  public var plotContainerFrame: Anchor<CGRect>? { info?.container ?? info?.anchors?.info?.container }
  public var plotAreaFrame: Anchor<CGRect> { guard let p = plotFrame else { fatalError("ChartProxy.plotAreaFrame: there is no chart") }; return p }

  public func position<P: Plottable>(forX value: P) -> CGFloat? { MainActor.assumeIsolated { drawing?.x.flatMap { r in r.scale.fraction(value.datum).map(r.at) } } }
  public func position<P: Plottable>(forY value: P) -> CGFloat? { MainActor.assumeIsolated { drawing?.y.flatMap { r in r.scale.fraction(value.datum).map(r.at) } } }
  public func position<X: Plottable, Y: Plottable>(for point: (x: X, y: Y)) -> CGPoint? {
    guard let x = position(forX: point.x), let y = position(forY: point.y) else { return nil }
    return CGPoint(x: x, y: y)
  }
  private func range(_ r: Ruler?, _ d: _ApxDatum) -> ClosedRange<CGFloat>? { r.flatMap { r in r.scale.band(d).map { let a = r.at($0.0), b = r.at($0.1); return min(a, b) ... max(a, b) } } }
  public func positionRange<P: Plottable>(forX value: P) -> ClosedRange<CGFloat>? { MainActor.assumeIsolated { range(drawing?.x, value.datum) } }
  public func positionRange<P: Plottable>(forY value: P) -> ClosedRange<CGFloat>? { MainActor.assumeIsolated { range(drawing?.y, value.datum) } }
  public func positionRange<X: Plottable, Y: Plottable>(for point: (x: X, y: Y)) -> CGRect? {
    guard let x = positionRange(forX: point.x), let y = positionRange(forY: point.y) else { return nil }
    return CGRect(x: x.lowerBound, y: y.lowerBound, width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
  }

  private func datum(_ p: CGFloat, _ a: Axis, clamped: Bool = false) -> _ApxDatum? {
    MainActor.assumeIsolated {
      guard let d = drawing, let r = a == .horizontal ? d.x : d.y else { return nil }
      let f = r.fraction(p)
      return r.scale.datum(at: clamped ? max(0, min(1, f)) : f)
    }
  }
  public func value<P: Plottable>(atX position: CGFloat, as: P.Type = P.self) -> P? { datum(position, .horizontal).flatMap { P.make($0, rounds: true) } }
  public func value<P: Plottable>(atY position: CGFloat, as: P.Type = P.self) -> P? { datum(position, .vertical).flatMap { P.make($0, rounds: true) } }
  public func value<X: Plottable, Y: Plottable>(at position: CGPoint, as: (X, Y).Type = (X, Y).self) -> (X, Y)? {
    guard let x = value(atX: position.x, as: X.self), let y = value(atY: position.y, as: Y.self) else { return nil }
    return (x, y)
  }
  public func angle(at position: CGPoint) -> Angle {
    let z = plotSize, a = atan2(position.x - z.width / 2, z.height / 2 - position.y)
    return .radians(Double(a < 0 ? a + 2 * .pi : a))
  }
  /// The sum of the sectors up to the angle.
  public func value<P: Plottable>(atAngle angle: Angle, as: P.Type = P.self) -> P? {
    guard let m = info?.model, case let t = MainActor.assumeIsolated({ m.total }), t > 0 else { return nil }
    let r = angle.radians / (2 * .pi)
    return P.make(.number((r - r.rounded(.down)) * t), rounds: true)
  }

  // What the selections of the chart are told.
  private var config: Config? { info.map { i in MainActor.assumeIsolated { i.model.config } } }
  public func selectXValue(at xPosition: CGFloat) { config?.selectX?(datum(xPosition, .horizontal, clamped: true)) }
  public func selectYValue(at yPosition: CGFloat) { config?.selectY?(datum(yPosition, .vertical, clamped: true)) }
  public func selectAngleValue(at angle: Angle) { config?.selectAngle?((value(atAngle: angle, as: Double.self)).map { .number($0) }) }
  public func selectXRange(from: CGFloat, to: CGFloat) { config?.selectXs(pair(from, to, .horizontal)) }
  public func selectYRange(from: CGFloat, to: CGFloat) { config?.selectYs(pair(from, to, .vertical)) }
  private func pair(_ a: CGFloat, _ b: CGFloat, _ x: Axis) -> (_ApxDatum, _ApxDatum)? { guard let p = datum(a, x, clamped: true), let q = datum(b, x, clamped: true) else { return nil }; return (p, q) }
  func select(_ p: CGPoint) {
    selectXValue(at: p.x); selectYValue(at: p.y)
    if config?.selectAngle != nil { selectAngleValue(at: angle(at: p)) }
  }
  func unselect() { config?.selectX?(nil); config?.selectY?(nil); config?.selectAngle?(nil) }
  func range(_ a: CGPoint, _ b: CGPoint, isTap: Bool) {
    guard let c = config else { return }
    if isTap { c.selectXs(nil); c.selectYs(nil); return }
    if c.rangesX { selectXRange(from: a.x, to: b.x) }
    if c.rangesY { selectYRange(from: a.y, to: b.y) }
  }

  // The other scales.
  private func looks<T>(_ f: @MainActor (Model) -> T?) -> T? { info.flatMap { i in MainActor.assumeIsolated { f(i.model) } } }
  public func foregroundStyle<P: Plottable>(for value: P) -> AnyShapeStyle? { let d = value.datum; return looks { $0.colors?(d) } }
  public func symbol<P: Plottable>(for value: P) -> AnyChartSymbolShape? { let d = value.datum; return looks { $0.symbols?(d) } }
  public func symbolSize<P: Plottable>(for value: P) -> CGFloat? { let d = value.datum; return looks { $0.sizes?(d) } }
  public func lineStyle<P: Plottable>(for value: P) -> StrokeStyle? { let d = value.datum; return looks { $0.lines?(d) } }
  private func made<P: Plottable>(_ s: Scale?, _ v: [_ApxDatum], _ t: P.Type) -> [P] {
    guard let s else { return v.compactMap { P.make($0) } }
    if s.kind == .category { return (s.isReversed ? s.categories.reversed() : s.categories).compactMap { P.make(.category($0)) } }
    return [s.ends.0, s.ends.1].compactMap { P.make(s.kind == .date ? .date($0) : .number($0), rounds: true) }
  }
  public func xDomain<P: Plottable>(dataType: P.Type) -> [P] { looks { m in m.x.map { made($0, [], dataType) } } ?? [] }
  public func yDomain<P: Plottable>(dataType: P.Type) -> [P] {
    looks { m in m.y.map { s in s.kind == .category ? s.categories.compactMap { P.make(.category($0)) } : made(s, [], dataType) } } ?? []
  }
  public func foregroundStyleDomain<P: Plottable>(dataType: P.Type) -> [P] { looks { m in m.colors.map { made($0.scale, $0.values, dataType) } } ?? [] }
  public func symbolDomain<P: Plottable>(dataType: P.Type) -> [P] { looks { m in m.symbols.map { made($0.scale, $0.values, dataType) } } ?? [] }
  public func symbolSizeDomain<P: Plottable>(dataType: P.Type) -> [P] { looks { m in m.sizes.map { made($0.scale, $0.values, dataType) } } ?? [] }
  public func lineStyleDomain<P: Plottable>(dataType: P.Type) -> [P] { looks { m in m.lines.map { made($0.scale, $0.values, dataType) } } ?? [] }
}

/// The chart in a view, with the size of its plot, for what lies over or under it.
struct WithProxy<V: View>: View {
  let info: PlotInfo?, alignment: Alignment, content: (ChartProxy) -> V
  var body: some View {
    // Until the chart was laid out once there is nothing to ask, and apps write proxy.plotFrame!.
    if let info {
      GeometryReader { g in
        content(ChartProxy(info: info, size: info.container.map { g[$0].size } ?? .zero)).modifier(Back(direction: info.model.environment.layoutDirection)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
      }
    }
  }
}

// MARK: Where scrolling ends

@dynamicMemberLookup public struct ChartScrollTargetBehaviorContext {
  let context: ScrollTargetBehaviorContext
  public let chartProxy: ChartProxy
  public subscript<T>(dynamicMember keyPath: KeyPath<ScrollTargetBehaviorContext, T>) -> T { context[keyPath: keyPath] }
}
public protocol ChartScrollTargetBehavior: ScrollTargetBehavior {
  func updateTarget(_ target: inout ScrollTarget, context: ChartScrollTargetBehaviorContext)
}
extension ChartScrollTargetBehavior { public func updateTarget(_ target: inout ScrollTarget, context: ScrollTargetBehaviorContext) {} }

/// The pages are those of the scroll view, as without a chart.
extension PagingScrollTargetBehavior: ChartScrollTargetBehavior {
  public func updateTarget(_ target: inout ScrollTarget, context: ChartScrollTargetBehaviorContext) { updateTarget(&target, context: context.context) }
}
struct Resting: ScrollTargetBehavior {
  let model: Model, size: CGSize, anchors: Anchors
  func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
    let b = MainActor.assumeIsolated { model.config.behavior }
    b?.updateTarget(&target, context: ChartScrollTargetBehaviorContext(context: context, chartProxy: ChartProxy(info: PlotInfo(plot: nil, container: nil, model: model, scroll: .zero, anchors: anchors), size: size)))
  }
}
public struct ValueAlignedLimitBehavior: Sendable {
  enum Kind { case automatic, always, never }
  let kind: Kind
  public static var automatic: ValueAlignedLimitBehavior { .init(kind: .automatic) }
  public static var always: ValueAlignedLimitBehavior { .init(kind: .always) }
  public static var never: ValueAlignedLimitBehavior { .init(kind: .never) }
}
enum Aligned { case page, unit(Double), matching(DateComponents)
  /// The value nearest to v that the scroll may stop at.
  func near(_ v: Double, _ s: Scale, page: Double) -> Double {
    switch self {
    case .page: return !page.isFinite ? v : s.a + ((v - s.a) / page).rounded() * page
    case .unit(let u): return u > 0 ? (v / u).rounded() * u : v
    case .matching(let c):
      let at = Date(timeIntervalSinceReferenceDate: v), cal = c.calendar ?? .autoupdatingCurrent
      let all = [cal.nextDate(after: at.addingTimeInterval(-0.001), matching: c, matchingPolicy: .nextTime), cal.nextDate(after: at, matching: c, matchingPolicy: .nextTime, direction: .backward)].compactMap { $0?.timeIntervalSinceReferenceDate }
      return all.min { abs($0 - v) < abs($1 - v) } ?? v
    }
  }
}
public struct MajorValueAlignment<Value: Plottable> {
  let to: Aligned
  public static var page: MajorValueAlignment { .init(to: .page) }
  public static func unit(_ unit: Value) -> MajorValueAlignment where Value: Numeric { .init(to: .unit(unit.datum.number ?? 0)) }
  public static func matching(_ components: DateComponents) -> MajorValueAlignment where Value == Date { .init(to: .matching(components)) }
}
/// UNDOCUMENTED: the value nearest to where the scroll would stop comes to the start of what is seen, and after a scroll over more than
/// half a page the nearest major one; with a limit it goes no farther than one page, and automatic is a limit.
public struct ValueAlignedChartScrollTargetBehavior: ChartScrollTargetBehavior {
  let x: Aligned?, y: Aligned?, majorX: Aligned?, majorY: Aligned?, limit: ValueAlignedLimitBehavior
  public init(matching components: DateComponents, majorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .matching(components); y = .matching(components); majorX = majorAlignment?.to; majorY = majorAlignment?.to; limit = limitBehavior }
  public init<T: Plottable & Numeric>(unit: T, majorAlignment: MajorValueAlignment<T>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .unit(unit.datum.number ?? 0); y = x; majorX = majorAlignment?.to; majorY = majorAlignment?.to; limit = limitBehavior }
  public init(xMatching xComponents: DateComponents, yMatching yComponents: DateComponents, xMajorAlignment: MajorValueAlignment<Date>? = nil, yMajorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .matching(xComponents); y = .matching(yComponents); majorX = xMajorAlignment?.to; majorY = yMajorAlignment?.to; limit = limitBehavior }
  public init<Y: Plottable & Numeric>(xMatching xComponents: DateComponents, yUnit: Y, xMajorAlignment: MajorValueAlignment<Date>? = nil, yMajorAlignment: MajorValueAlignment<Y>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .matching(xComponents); y = .unit(yUnit.datum.number ?? 0); majorX = xMajorAlignment?.to; majorY = yMajorAlignment?.to; limit = limitBehavior }
  public init<X: Plottable & Numeric>(xUnit: X, yMatching yComponents: DateComponents, xMajorAlignment: MajorValueAlignment<X>? = nil, yMajorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .unit(xUnit.datum.number ?? 0); y = .matching(yComponents); majorX = xMajorAlignment?.to; majorY = yMajorAlignment?.to; limit = limitBehavior }
  public init<X: Plottable & Numeric, Y: Plottable & Numeric>(xUnit: X, yUnit: Y, xMajorAlignment: MajorValueAlignment<X>? = nil, yMajorAlignment: MajorValueAlignment<Y>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) { x = .unit(xUnit.datum.number ?? 0); y = .unit(yUnit.datum.number ?? 0); majorX = xMajorAlignment?.to; majorY = yMajorAlignment?.to; limit = limitBehavior }

  public func updateTarget(_ target: inout ScrollTarget, context: ChartScrollTargetBehaviorContext) {
    guard let m = context.chartProxy.info?.model else { return }
    MainActor.assumeIsolated {
      let d = Drawing(m, context.chartProxy.size), from = context.originalTarget.rect.origin, all = context.chartProxy.plotSize
      func one(_ r: Ruler?, _ to: CGFloat, _ from: CGFloat, _ long: CGFloat, _ whole: CGFloat, _ a: Aligned?, _ major: Aligned?, isEnd: Bool) -> CGFloat {
        guard let r, let a, whole > long else { return to }
        var to = to
        if limit.kind != .never { to = max(from - long, min(from + long, to)) }
        // At the end it stays there: nothing is left to align.
        if to <= 0.5 || to >= whole - long - 0.5 { return max(0, min(whole - long, to)) }
        if r.scale.kind == .category {
          guard case .unit(let u) = a, u > 0 else { return to }
          let step = whole / CGFloat(max(1, r.scale.categories.count)) * CGFloat(u)
          return max(0, min(whole - long, (to / step).rounded() * step))
        }
        let edge = isEnd ? to + long : to, (lo, hi) = (r.scale.a, r.scale.b), page = (hi - lo) * Double(long / whole)
        guard let v = r.scale.datum(at: r.fraction(edge))?.number else { return to }
        let far = abs(to - from) > long / 2, n = (far ? major : nil).map { $0.near(v, r.scale, page: page) } ?? a.near(v, r.scale, page: page)
        guard let f = r.scale.fraction(n) else { return to }
        return max(0, min(whole - long, r.at(f) - (isEnd ? long : 0)))
      }
      if context.axes.contains(.horizontal) { target.rect.origin.x = one(d.x, target.rect.minX, from.x, d.size.width, all.width, x, majorX, isEnd: d.isTurned) }
      if context.axes.contains(.vertical) { target.rect.origin.y = one(d.y, target.rect.minY, from.y, d.size.height, all.height, y, majorY, isEnd: d.y?.scale.kind != .category) }
    }
  }
}
extension ChartScrollTargetBehavior {
  public static func valueAligned(matching components: DateComponents, majorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(matching: components, majorAlignment: majorAlignment, limitBehavior: limitBehavior) }
  public static func valueAligned<P: Plottable & Numeric>(unit: P, majorAlignment: MajorValueAlignment<P>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(unit: unit, majorAlignment: majorAlignment, limitBehavior: limitBehavior) }
  public static func valueAligned(xMatching xComponents: DateComponents, yMatching yComponents: DateComponents, xMajorAlignment: MajorValueAlignment<Date>? = nil, yMajorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(xMatching: xComponents, yMatching: yComponents, xMajorAlignment: xMajorAlignment, yMajorAlignment: yMajorAlignment, limitBehavior: limitBehavior) }
  public static func valueAligned<Y: Plottable & Numeric>(xMatching xComponents: DateComponents, yUnit: Y, xMajorAlignment: MajorValueAlignment<Date>? = nil, yMajorAlignment: MajorValueAlignment<Y>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(xMatching: xComponents, yUnit: yUnit, xMajorAlignment: xMajorAlignment, yMajorAlignment: yMajorAlignment, limitBehavior: limitBehavior) }
  public static func valueAligned<X: Plottable & Numeric>(xUnit: X, yMatching yComponents: DateComponents, xMajorAlignment: MajorValueAlignment<X>? = nil, yMajorAlignment: MajorValueAlignment<Date>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(xUnit: xUnit, yMatching: yComponents, xMajorAlignment: xMajorAlignment, yMajorAlignment: yMajorAlignment, limitBehavior: limitBehavior) }
  public static func valueAligned<X: Plottable & Numeric, Y: Plottable & Numeric>(xUnit: X, yUnit: Y, xMajorAlignment: MajorValueAlignment<X>? = nil, yMajorAlignment: MajorValueAlignment<Y>? = nil, limitBehavior: ValueAlignedLimitBehavior = .automatic) -> ValueAlignedChartScrollTargetBehavior where Self == ValueAlignedChartScrollTargetBehavior { .init(xUnit: xUnit, yUnit: yUnit, xMajorAlignment: xMajorAlignment, yMajorAlignment: yMajorAlignment, limitBehavior: limitBehavior) }
}
