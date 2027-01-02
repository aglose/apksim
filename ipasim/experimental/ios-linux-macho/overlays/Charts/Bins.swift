// Parts of a range that values are counted in.
import Foundation

/// The part that a value is in: before the first it is -1, after the last one more than the last. The end of the last part belongs to it.
private func bin<V: Comparable>(_ v: V, _ t: [V]) -> Int {
  guard let last = t.last else { return 0 }
  if v == last { return max(0, t.count - 2) }
  var a = 0, b = t.count
  while a < b { let m = (a + b) / 2; if t[m] <= v { a = m + 1 } else { b = m } }
  return a - 1
}
/// Scott's normal reference rule: 3.49 standard deviations by the cube root of the number, and at most 200 bins (documented).
private func bins(for v: [Double]) -> Int {
  guard v.count > 1, let a = v.min(), let b = v.max(), b > a else { return 1 }
  let m = v.reduce(0, +) / Double(v.count), s = (v.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(v.count - 1)).squareRoot()
  let n = ((b - a) / (3.49 * s / cbrt(Double(v.count)))).rounded(.up)
  return n > 1 ? Int(min(200, n)) : 1
}

public struct NumberBins<Value: Comparable & Numeric> {
  public private(set) var thresholds: [Value]
  public init(thresholds: [Value]) { self.thresholds = thresholds }
  public func index(for value: Value) -> Int { bin(value, thresholds) }
}
extension NumberBins: Equatable {}
extension NumberBins: Sendable where Value: Sendable {}
extension NumberBins: Collection {
  public typealias Element = ChartBinRange<Value>
  public typealias Index = Int
  public var startIndex: Int { 0 }
  public var endIndex: Int { Swift.max(0, thresholds.count - 1) }
  public func index(after i: Int) -> Int { i + 1 }
  public subscript(position: Int) -> ChartBinRange<Value> { ChartBinRange(thresholds[position], thresholds[position + 1], isLast: position == thresholds.count - 2) }
}
/// Round steps over all from a to b. The ends are never inside of it, however they were rounded: each value is in a bin.
private func round<V: Comparable>(_ a: V, _ b: V, _ count: Int, _ least: Double, _ number: (V) -> Double, _ make: (Double) -> V?) -> [V] {
  let x = number(a), y = number(b), s = Steps.nice(x, y, count: count + 1, atLeast: least), lo = Steps.down(x, s), hi = Swift.max(Steps.up(y, s), lo + s)
  // A round number that the type does not have gives way to the end of the values.
  var t = Steps.values(lo, hi, s).map { make($0) ?? ($0 < x ? a : b) }
  if t.count < 2 { return [a, b] }
  if t[0] > a { t[0] = a }
  if t[t.count - 1] < b { t[t.count - 1] = b }
  return t
}
extension NumberBins {
  public init(range: ClosedRange<Value>, count: Int) where Value: BinaryFloatingPoint { let n = Swift.max(1, count), a = range.lowerBound, b = range.upperBound; thresholds = (0 ... n).map { $0 == n ? b : a + (b - a) * Value($0) / Value(n) } }
  public init(size: Value, range: ClosedRange<Value>) where Value: BinaryFloatingPoint {
    var t = [range.lowerBound]
    if size > 0 { while t.last! < range.upperBound { t.append(range.lowerBound + size * Value(t.count)) } }
    thresholds = t
  }
  public init(range: ClosedRange<Value>, desiredCount: Int = 10, minimumStride: Value = 0) where Value: BinaryFloatingPoint { thresholds = round(range.lowerBound, range.upperBound, desiredCount, Double(minimumStride), { Double($0) }) { Value($0) } }
  public init(data: [Value], desiredCount: Int? = nil, minimumStride: Value = 0) where Value: BinaryFloatingPoint {
    let d = data.filter(\.isFinite)
    if let a = d.min(), let b = d.max() { self.init(range: a ... b, desiredCount: desiredCount ?? bins(for: d.map { Double($0) }), minimumStride: minimumStride) } else { self.init(thresholds: []) }
  }
}
/// a + b, or nil when the type has no such number.
private func sum<V: BinaryInteger>(_ a: V, _ b: V) -> V? {
  func one<F: FixedWidthInteger>(_ f: F) -> V? { let r = f.addingReportingOverflow(b as! F); return r.overflow ? nil : r.partialValue as? V }
  if let f = a as? any FixedWidthInteger { return one(f) }
  return a + b
}
extension NumberBins {
  /// UNDOCUMENTED: what a range of whole numbers cannot be divided into evenly are bins that differ by one; there are fewer than were asked
  /// for when there are not as many numbers.
  public init(range: ClosedRange<Value>, count: Int) where Value: BinaryInteger {
    let a = Int128(clamping: range.lowerBound), all = Int128(clamping: range.upperBound) - a, n = Int128(Swift.max(1, count))
    if all == 0 { thresholds = [range.lowerBound, sum(range.lowerBound, 1) ?? range.lowerBound]; return }
    let m = Swift.min(n, all)
    thresholds = (0 ... Int(m)).map { Value(a + all * Int128($0) / m) }
  }
  public init(size: Value, range: ClosedRange<Value>) where Value: BinaryInteger {
    var t = [range.lowerBound]
    if size > 0 { while t.last! < range.upperBound { t.append(sum(t.last!, size) ?? range.upperBound) } }
    thresholds = t
  }
  public init(range: ClosedRange<Value>, desiredCount: Int = 10, minimumStride: Value = 0) where Value: BinaryInteger { thresholds = round(range.lowerBound, range.upperBound, desiredCount, Swift.max(1, Double(minimumStride)), { Double($0) }) { Value(exactly: $0) } }
  public init(data: [Value], desiredCount: Int? = nil, minimumStride: Value = 0) where Value: BinaryInteger {
    if let a = data.min(), let b = data.max() { self.init(range: a ... b, desiredCount: desiredCount ?? bins(for: data.map { Double($0) }), minimumStride: minimumStride) } else { self.init(thresholds: []) }
  }
}

public struct DateBins: Equatable, Sendable {
  public private(set) var thresholds: [Date]
  public init(thresholds: [Date]) { self.thresholds = thresholds }
  public init(timeInterval: TimeInterval, range: ClosedRange<Date>) {
    var t = [range.lowerBound]
    if timeInterval > 0 { while t.last! < range.upperBound { t.append(range.lowerBound + timeInterval * Double(t.count)) } }
    thresholds = t
  }
  public init(unit: Calendar.Component, by stride: Int = 1, range: ClosedRange<Date>, calendar: Calendar = .autoupdatingCurrent) { self.init(CalendarStep(component: unit, count: Swift.max(1, stride)), range, calendar) }
  public init(range: ClosedRange<Date>, desiredCount: Int = 10, calendar: Calendar = .autoupdatingCurrent) {
    self.init(.nice(range.lowerBound.timeIntervalSinceReferenceDate, range.upperBound.timeIntervalSinceReferenceDate, count: desiredCount + 1, unit: nil), range, calendar)
  }
  public init(data: [Date], desiredCount: Int? = nil, calendar: Calendar = .autoupdatingCurrent) {
    guard let a = data.min(), let b = data.max() else { self.init(thresholds: []); return }
    self.init(range: a ... b, desiredCount: desiredCount ?? bins(for: data.map(\.timeIntervalSinceReferenceDate)), calendar: calendar)
  }
  private init(_ s: CalendarStep, _ r: ClosedRange<Date>, _ c: Calendar) {
    if s.isTooMany(r.lowerBound.timeIntervalSinceReferenceDate, r.upperBound.timeIntervalSinceReferenceDate) { gap("DateBins of more than a million parts"); self.init(thresholds: [r.lowerBound, r.upperBound]); return }
    var v = s.values(r.lowerBound.timeIntervalSinceReferenceDate, r.upperBound.timeIntervalSinceReferenceDate, c, out: (true, true)).map { Date(timeIntervalSinceReferenceDate: $0) }
    if v.count == 1, let n = c.date(byAdding: s.component, value: s.count, to: v[0]) { v.append(n) }
    self.init(thresholds: v)
  }
  public func index(for value: Date) -> Int { bin(value, thresholds) }
}
extension DateBins: Collection {
  public typealias Element = ChartBinRange<Date>
  public typealias Index = Int
  public var startIndex: Int { 0 }
  public var endIndex: Int { Swift.max(0, thresholds.count - 1) }
  public func index(after i: Int) -> Int { i + 1 }
  public subscript(position: Int) -> ChartBinRange<Date> { ChartBinRange(thresholds[position], thresholds[position + 1], isLast: position == thresholds.count - 2) }
}
