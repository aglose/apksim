// From values to places: the kinds of scales, what their domains are, and the round steps of an axis.
import CoreGraphics
import Foundation
import SwiftUI

public struct ScaleType: Sendable {
  enum Kind: Equatable, Sendable { case category, date, linear, log, power(Double), symmetricLog(Double) }
  let kind: Kind
  public static var category: ScaleType { .init(kind: .category) }
  public static var date: ScaleType { .init(kind: .date) }
  public static var linear: ScaleType { .init(kind: .linear) }
  public static var log: ScaleType { .init(kind: .log) }
  public static func power(exponent: Double) -> ScaleType { .init(kind: .power(exponent)) }
  public static var squareRoot: ScaleType { .init(kind: .power(0.5)) }
  public static func symmetricLog(slopeAtZero: Double) -> ScaleType { .init(kind: .symmetricLog(slopeAtZero)) }
  public static var symmetricLog: ScaleType { .init(kind: .symmetricLog(1)) }              // UNDOCUMENTED: the slope
}
extension ScaleType.Kind {
  func bent(_ v: Double) -> Double {
    switch self {
    case .log: return v > 0 ? Foundation.log10(v) : .nan
    case .power(let e): return v < 0 ? -Foundation.pow(-v, e) : Foundation.pow(v, e)
    case .symmetricLog(let k): return (v < 0 ? -1 : 1) * Foundation.log(1 + abs(v * k))
    default: return v
    }
  }
  func straight(_ v: Double) -> Double {
    switch self {
    case .log: return Foundation.pow(10, v)
    case .power(let e): return v < 0 ? -Foundation.pow(-v, 1 / e) : Foundation.pow(v, 1 / e)
    case .symmetricLog(let k): return (v < 0 ? -1 : 1) * (Foundation.exp(abs(v)) - 1) / k
    default: return v
    }
  }
}

public enum _ApxDomain { case automatic(AutomaticScaleDomain), exact([_ApxDatum]) }
public protocol ScaleDomain { var _apxDomain: _ApxDomain { get } }
public struct AutomaticScaleDomain: ScaleDomain {
  var includesZero: Bool? = nil, reversed: Bool? = nil, modify: (([_ApxDatum]) -> [_ApxDatum])? = nil
  public var _apxDomain: _ApxDomain { .automatic(self) }
}
extension ScaleDomain where Self == AutomaticScaleDomain {
  public static var automatic: AutomaticScaleDomain { .init() }
  public static func automatic(includesZero: Bool? = nil, reversed: Bool? = nil) -> AutomaticScaleDomain { .init(includesZero: includesZero, reversed: reversed) }
  public static func automatic<DataValue: Plottable>(includesZero: Bool? = nil, reversed: Bool? = nil, dataType: DataValue.Type, modifyInferredDomain: @escaping (inout [DataValue]) -> Void) -> AutomaticScaleDomain {
    .init(includesZero: includesZero, reversed: reversed) { d in var v = d.compactMap { DataValue.make($0) }; modifyInferredDomain(&v); return v.map(\.datum) }
  }
}
extension ClosedRange: ScaleDomain where Bound: Plottable { public var _apxDomain: _ApxDomain { .exact([lowerBound.datum, upperBound.datum]) } }
extension Array: ScaleDomain where Element: Plottable { public var _apxDomain: _ApxDomain { .exact(map(\.datum)) } }

public protocol ScaleRange { associatedtype VisualValue }
/// Where an axis begins and ends: so far from the ends of the plot, or between two places of it.
public enum _ApxPlaces { case padding(CGFloat, CGFloat), points(CGFloat, CGFloat) }
public protocol PositionScaleRange: ScaleRange where VisualValue == CGFloat { var _apxPlaces: _ApxPlaces { get } }
public struct PlotDimensionScaleRange: PositionScaleRange {
  public typealias VisualValue = CGFloat
  var start: CGFloat = 0, end: CGFloat = 0
  public var _apxPlaces: _ApxPlaces { .padding(start, end) }
}
extension PositionScaleRange where Self == PlotDimensionScaleRange {
  public static var plotDimension: PlotDimensionScaleRange { .init() }
  public static func plotDimension(padding: CGFloat) -> PlotDimensionScaleRange { .init(start: padding, end: padding) }
  public static func plotDimension(startPadding: CGFloat = 0, endPadding: CGFloat = 0) -> PlotDimensionScaleRange { .init(start: startPadding, end: endPadding) }
}
extension ClosedRange: ScaleRange where Bound: BinaryFloatingPoint { public typealias VisualValue = Bound }
extension ClosedRange: PositionScaleRange where Bound == CGFloat { public var _apxPlaces: _ApxPlaces { .points(lowerBound, upperBound) } }
extension Array: ScaleRange { public typealias VisualValue = Element }
extension Array: PositionScaleRange where Element == CGFloat { public var _apxPlaces: _ApxPlaces { .points(first ?? 0, last ?? 0) } }
extension Gradient: ScaleRange { public typealias VisualValue = Color }
extension AnyGradient: ScaleRange { public typealias VisualValue = Color }

/// What an app said about a scale of places.
struct ScaleSaid { var domain: _ApxDomain?, places: _ApxPlaces?, type: ScaleType.Kind? }

// MARK: Steps

struct Steps {
  /// 1, 2, 2.5 or 5 times a power of ten: the one whose number of steps over the values is nearest to what is wanted, and of two such
  /// the one that covers less. UNDOCUMENTED; it gives the axes of the pictures in the documentation.
  static func nice(_ a: Double, _ b: Double, count: Int, atLeast: Double = 0) -> Double {
    let wide = b - a
    guard wide > 0, wide.isFinite else { return max(atLeast, 1) }
    let want = Double(max(1, count - 1)), e = floor(log10(wide / want))
    var best = (far: Double.infinity, cover: Double.infinity, step: wide)
    for p in [e - 1, e, e + 1, e + 2] {
      for m in [1, 2, 2.5, 5] where m != 2.5 || p >= 1 {
        let s = p < 0 ? m / pow(10, -p) : m * pow(10, p)
        if s < atLeast * (1 - 1e-9) { continue }
        // On both sides of zero a long step leaves much empty.
        let cover = (up(b, s) - down(a, s)), far = abs(log(cover / s / want)) + (a < 0 && b > 0 ? 2 * log(cover / wide) : 0)
        if far < best.far - 1e-9 || far < best.far + 1e-9 && cover < best.cover - 1e-9 * wide { best = (far, cover, s) }
      }
    }
    return best.far == .infinity ? atLeast : best.step
  }
  static func down(_ v: Double, _ s: Double) -> Double { Grid(s).at((v / s + 1e-9).rounded(.down)) }
  static func up(_ v: Double, _ s: Double) -> Double { Grid(s).at((v / s - 1e-9).rounded(.up)) }
  /// The multiples of the step from a to b.
  static func values(_ a: Double, _ b: Double, _ s: Double) -> [Double] { let g = Grid(s), r = g.range(a, b); return (0 ..< r.count).map { g.at(r.first + Double($0)) } }
  /// How many digits after the point it takes to write a number.
  static func digits(_ v: Double) -> Int {
    guard v != 0, v.isFinite else { return 0 }
    for n in 0 ..< 12 { let k = abs(v) * pow(10, Double(n)); if k.rounded() > 0, abs(k.rounded() - k) < 1e-6 * k { return n } }
    return v.magnitude < 1 ? 12 : 6
  }
}
/// The multiples of a step, written as people write them: three times 0.1 is 0.3.
struct Grid {
  let step: Double
  /// How many steps make 1, when that is a whole number; or else a power of ten that makes the step one.
  private let parts: Double, tens: Double
  init(_ s: Double) {
    let n = 1 / s, digits = Steps.digits(s)
    step = s
    parts = s < 1 && n.isFinite && abs(n - n.rounded()) < 1e-9 * n ? n.rounded() : 0
    tens = parts == 0 && digits > 0 ? pow(10, Double(digits)) : 0
  }
  func at(_ k: Double) -> Double {
    if parts > 0 { return k / parts }
    let v = k * step
    return tens > 0 && abs(v * tens) < 1e15 ? (v * tens).rounded() / tens : v
  }
  /// Those from a to b: the first, and how many. None where a number is so large that the next one is not one more.
  func range(_ a: Double, _ b: Double) -> (first: Double, count: Int) {
    guard step > 0, max(abs(a), abs(b)) / step < 1e15 else { return (0, 0) }
    let i = (a / step - 1e-9).rounded(.up), j = (b / step + 1e-9).rounded(.down)
    return (i, i > j ? 0 : Int(j - i) + 1)
  }
}

/// Every so many units of the calendar.
struct CalendarStep: Equatable { var component: Calendar.Component, count: Int
  static let all: [(CalendarStep, Double)] = {
    let counts: [(Calendar.Component, [Int])] = [(.second, [1, 5, 10, 15, 30]), (.minute, [1, 5, 10, 15, 30]), (.hour, [1, 2, 3, 6, 12]), (.day, [1, 2]), (.weekOfYear, [1, 2]),
                                                 (.month, [1, 3, 6]), (.year, [1, 2, 5, 10, 20, 50, 100])]
    return counts.flatMap { c, all in all.map { (CalendarStep(component: c, count: $0), length(c) * Double($0)) } }
  }()
  static func length(_ c: Calendar.Component) -> Double {
    switch c {
    case .nanosecond: return 1e-9
    case .second: return 1
    case .minute: return 60
    case .hour: return 3600
    case .day, .weekday, .weekdayOrdinal: return 86400
    case .weekOfMonth, .weekOfYear: return 604800
    case .month: return 2629800
    case .quarter: return 7889400
    default: return 31557600
    }
  }
  /// UNDOCUMENTED: the one whose number of marks is nearest to what is wanted, not shorter than a unit of the data.
  static func nice(_ a: Double, _ b: Double, count: Int, unit: Calendar.Component?) -> CalendarStep {
    let want = Double(max(1, count - 1)), least = unit.map(length) ?? 0
    return all.filter { $0.1 >= least * 0.99 }.min { abs(log((b - a) / $0.1 / want)) < abs(log((b - a) / $1.1 / want)) }?.0 ?? CalendarStep(component: .year, count: 100)
  }
  static let limit = 1e6
  /// More of them than anybody can look at.
  func isTooMany(_ a: Double, _ b: Double) -> Bool { !((b - a) / (CalendarStep.length(component) * Double(count)) < CalendarStep.limit) }
  /// From the first one at or after a to the last one at or before b; `out`: one more on each side when a or b is not one itself.
  func values(_ a: Double, _ b: Double, _ calendar: Calendar, out: (Bool, Bool) = (false, false)) -> [Double] {
    guard count > 0, !isTooMany(a, b) else { return [] }
    let unit: Calendar.Component = component == .weekOfMonth ? .weekOfYear : component == .weekday ? .day : component
    if unit == .hour || unit == .minute || unit == .second, case let s = CalendarStep.length(unit) * Double(count), 86400.truncatingRemainder(dividingBy: s) == 0 { return clock(s, a, b, calendar.timeZone, out) }
    let from = Date(timeIntervalSinceReferenceDate: a)
    // Counted from the start of the next larger unit: hours from midnight, months from January, years from 0.
    let larger: Calendar.Component? = unit == .second ? .minute : unit == .minute ? .hour : unit == .hour ? .day : unit == .day ? .month : unit == .month || unit == .quarter ? .year : nil
    var at: Date
    if unit == .year { let y = calendar.component(.year, from: from); at = calendar.date(from: DateComponents(year: y - (y % count + count) % count)) ?? from }
    else if unit == .weekOfYear { at = calendar.dateInterval(of: .weekOfYear, for: from)?.start ?? from }
    else { at = larger.flatMap { calendar.dateInterval(of: $0, for: from)?.start } ?? from }
    var v: [Double] = [], n = 0
    let origin = at
    while true {
      let t = at.timeIntervalSinceReferenceDate
      if t < a { if out.0 { v = [t] } } else { v.append(t) }
      if t > b { if !out.1 || v.count > 1 && v[v.count - 2] >= b { v.removeLast() }; break }
      n += 1
      guard let next = unit == .quarter ? calendar.date(byAdding: .month, value: 3 * count * n, to: origin) : calendar.date(byAdding: unit, value: count * n, to: origin), next > at else { break }
      at = next
    }
    if out.0, v.count > 1, v[1] == a { v.removeFirst() }
    return v
  }
  /// Steps that a day is a multiple of are those of the clock on the wall, also after the clock was changed. UNDOCUMENTED.
  private func clock(_ s: Double, _ a: Double, _ b: Double, _ zone: TimeZone, _ out: (Bool, Bool)) -> [Double] {
    func ahead(_ t: Double) -> Double { Double(zone.secondsFromGMT(for: Date(timeIntervalSinceReferenceDate: t))) }
    // One more step on both sides, and with a changed clock two may be as far apart as three hours.
    let first = a - (out.0 ? 2 * s + 10800 : 0), last = b + (out.1 ? 2 * s + 10800 : 0)
    var v: [Double] = [], at = first
    while at <= last {
      // As long as the clock is not changed, a day at a time.
      let k = ahead(at)
      var end = min(at + 86400, last + 1)
      if ahead(end) != k { var lo = at, hi = end; while hi - lo > 0.25 { let m = (lo + hi) / 2; if ahead(m) == k { lo = m } else { hi = m } }; end = hi.rounded() }
      var t = ((at + k) / s).rounded(.up) * s - k
      while t < end { if t <= last { v.append(t) }; t += s }
      at = end
    }
    let i = v.firstIndex { $0 >= a } ?? v.count, j = v.lastIndex { $0 <= b } ?? -1
    let from = out.0 && i > 0 && (i == v.count || v[i] > a) ? i - 1 : i, to = out.1 && j + 1 < v.count && (j < 0 || v[j] < b) ? j + 1 : j
    return from > to ? [] : Array(v[from ... to])
  }
}

// MARK: A scale of places

struct Scale {
  enum Kind: Equatable { case category, number(ScaleType.Kind), date }
  var kind: Kind
  var categories: [String] = [], index: [String: Int] = [:]
  /// The ends as the app gave them: the second is the smaller one of a reversed scale.
  var a = 0.0, b = 1.0
  var isReversed = false
  var places = _ApxPlaces.padding(0, 0)

  var type: ScaleType.Kind { if case .number(let k) = kind { return k }; return .linear }
  var ends: (Double, Double) { isReversed ? (b, a) : (a, b) }
  /// 0 at the start of the scale, 1 at its end.
  func fraction(_ n: Double) -> Double? {
    let (a, b) = ends, x = type.bent(a), y = type.bent(b), v = type.bent(n)
    guard v.isFinite, x.isFinite, y.isFinite else { return nil }
    return y == x ? 0.5 : (v - x) / (y - x)
  }
  func fraction(_ d: _ApxDatum) -> Double? { band(d).map { ($0.0 + $0.1) / 2 } }
  /// The part of the scale that a category has, or a point of it.
  func band(_ d: _ApxDatum) -> (Double, Double)? {
    if case .category(let s) = d {
      guard kind == .category, let i = index[s] else { return nil }
      let n = Double(categories.count), k = Double(isReversed ? categories.count - 1 - i : i)
      return (k / n, (k + 1) / n)
    }
    guard kind != .category, d.isDate == (kind == .date), let f = d.number.flatMap({ fraction($0) }) else { return nil }
    return (f, f)
  }
  func band(_ f: Field) -> (Double, Double)? {
    guard let p = band(f.datum) else { return nil }
    guard let e = f.end, let q = band(e) else { return p }
    return (min(p.0, q.0), max(p.1, q.1))
  }
  func datum(at f: Double) -> _ApxDatum? {
    if kind == .category {
      if categories.isEmpty || !(f >= -1e-9 && f <= 1 + 1e-9) { return nil }
      let i = min(categories.count - 1, max(0, Int(f * Double(categories.count))))
      return .category(categories[isReversed ? categories.count - 1 - i : i])
    }
    let (a, b) = ends, x = type.bent(a), y = type.bent(b), v = type.straight(x + (y - x) * f)
    return kind == .date ? .date(v) : .number(v)
  }
  /// With more space at its ends.
  func with(_ room: (CGFloat, CGFloat)) -> Scale {
    guard room.0 > 0 || room.1 > 0, case .padding(let a, let b) = places else { return self }
    var s = self
    s.places = .padding(a + room.0, b + room.1); return s
  }
  mutating func set(_ c: [String]) {
    categories = []; index = [:]
    for s in c where index[s] == nil { index[s] = categories.count; categories.append(s) }
  }
}
/// The scale in a plot that is so long. `flips`: it begins at the other end, as y does.
struct Ruler {
  var scale: Scale, length: CGFloat, flips: Bool, scroll: CGFloat = 0
  private var ends: (CGFloat, CGFloat) { switch scale.places { case .padding(let s, let e): return (s, length - e); case .points(let s, let e): return (s, e) } }
  func at(_ f: Double) -> CGFloat {
    let (s, e) = ends
    if flips, case .points = scale.places { return s + (e - s) * f - scroll }  // the app said where
    let p = s + (e - s) * f
    return (flips ? length - p : p) - scroll
  }
  func fraction(_ p: CGFloat) -> Double {
    let (s, e) = ends, p = p + scroll
    if flips, case .points = scale.places { return e == s ? 0 : Double((p - s) / (e - s)) }
    return e == s ? 0 : Double(((flips ? length - p : p) - s) / (e - s))
  }
  /// How long a part of the scale is.
  func size(_ f: Double) -> CGFloat { let (s, e) = ends; return abs(e - s) * abs(f) }
}
