// What can be plotted, and a value with its label. Inside, a value is a number, a point in time or the name of a category.
import CoreGraphics
import Foundation
import SwiftUI

@_silgen_name("apx_gap") private func apxGap(_ what: UnsafePointer<CChar>)
func gap(_ what: String) { apxGap("Charts: " + what) }

/// A value as a scale sees it.
public enum _ApxDatum: Hashable, Sendable {
  case number(Double), date(Double), category(String)
  var number: Double? { switch self { case .number(let n), .date(let n): return n; case .category: return nil } }
  var isCategory: Bool { if case .category = self { return true }; return false }
  var isDate: Bool { if case .date = self { return true }; return false }
  /// The same kind of value, at another number.
  func at(_ n: Double) -> _ApxDatum { isDate ? .date(n) : .number(n) }
}

public protocol Plottable {
  associatedtype PrimitivePlottable: PrimitivePlottableProtocol
  var primitivePlottable: PrimitivePlottable { get }
  init?(primitivePlottable: PrimitivePlottable)
}
public protocol PrimitivePlottableProtocol: Plottable where Self == Self.PrimitivePlottable {
  var _apxDatum: _ApxDatum { get }
  /// Nil when the value cannot be one of this type; `rounds`: the nearest one will do.
  static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Self?
}
extension Plottable where Self: RawRepresentable, RawValue == String {
  public var primitivePlottable: String { rawValue }
  public init?(primitivePlottable: String) { self.init(rawValue: primitivePlottable) }
}
extension Plottable {
  var datum: _ApxDatum { primitivePlottable._apxDatum }
  static func make(_ d: _ApxDatum, rounds: Bool = false) -> Self? { PrimitivePlottable._apxMake(d, rounds: rounds).flatMap(Self.init(primitivePlottable:)) }
}

// `Self` for a basic type.
extension String: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = String
  public var primitivePlottable: String { self }
  public init?(primitivePlottable: String) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .category(self) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> String? { if case .category(let s) = d { return s }; return nil }
}
extension Date: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Date
  public var primitivePlottable: Date { self }
  public init?(primitivePlottable: Date) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .date(timeIntervalSinceReferenceDate) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Date? { if case .date(let t) = d { return Date(timeIntervalSinceReferenceDate: t) }; return nil }
}
extension Decimal: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Decimal
  public var primitivePlottable: Decimal { self }
  public init?(primitivePlottable: Decimal) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(NSDecimalNumber(decimal: self).doubleValue) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Decimal? { if case .number(let n) = d, n.isFinite { return Decimal(n) }; return nil }
}
extension BinaryFloatingPoint {
  static func made(_ d: _ApxDatum) -> Self? { if case .number(let n) = d { return Self(n) }; return nil }
}
extension BinaryInteger {
  static func made(_ d: _ApxDatum, _ rounds: Bool) -> Self? { if case .number(let n) = d, n.isFinite { return Self(exactly: rounds ? n.rounded() : n) }; return nil }
}
extension Double: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Double
  public var primitivePlottable: Double { self }
  public init?(primitivePlottable: Double) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Double? { made(d) }
}
extension Float: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Float
  public var primitivePlottable: Float { self }
  public init?(primitivePlottable: Float) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Float? { made(d) }
}
extension Int: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Int
  public var primitivePlottable: Int { self }
  public init?(primitivePlottable: Int) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Int? { made(d, rounds) }
}
extension Int8: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Int8
  public var primitivePlottable: Int8 { self }
  public init?(primitivePlottable: Int8) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Int8? { made(d, rounds) }
}
extension Int16: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Int16
  public var primitivePlottable: Int16 { self }
  public init?(primitivePlottable: Int16) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Int16? { made(d, rounds) }
}
extension Int32: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Int32
  public var primitivePlottable: Int32 { self }
  public init?(primitivePlottable: Int32) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Int32? { made(d, rounds) }
}
extension Int64: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = Int64
  public var primitivePlottable: Int64 { self }
  public init?(primitivePlottable: Int64) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> Int64? { made(d, rounds) }
}
extension UInt: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = UInt
  public var primitivePlottable: UInt { self }
  public init?(primitivePlottable: UInt) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> UInt? { made(d, rounds) }
}
extension UInt8: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = UInt8
  public var primitivePlottable: UInt8 { self }
  public init?(primitivePlottable: UInt8) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> UInt8? { made(d, rounds) }
}
extension UInt16: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = UInt16
  public var primitivePlottable: UInt16 { self }
  public init?(primitivePlottable: UInt16) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> UInt16? { made(d, rounds) }
}
extension UInt32: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = UInt32
  public var primitivePlottable: UInt32 { self }
  public init?(primitivePlottable: UInt32) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> UInt32? { made(d, rounds) }
}
extension UInt64: Plottable, PrimitivePlottableProtocol {
  public typealias PrimitivePlottable = UInt64
  public var primitivePlottable: UInt64 { self }
  public init?(primitivePlottable: UInt64) { self = primitivePlottable }
  public var _apxDatum: _ApxDatum { .number(Double(self)) }
  public static func _apxMake(_ d: _ApxDatum, rounds: Bool) -> UInt64? { made(d, rounds) }
}

/// A unit of the calendar, which a date is anywhere in. An object, as nobody outside of Foundation knows how large a calendar is: every
/// value around one would be copied and looked at through its type.
final class DateUnit {
  let component: Calendar.Component, calendar: Calendar
  init(component: Calendar.Component, calendar: Calendar) { self.component = component; self.calendar = calendar }
}
/// A value too large to be copied at every step, as a chart has one for each of its marks: copies are one until one of them is changed.
@dynamicMemberLookup struct Shared<Parts> {
  private final class Box { @exclusivity(unchecked) var parts: Parts; init(_ p: Parts) { parts = p } }
  private var box: Box
  init(_ p: Parts) { box = Box(p) }
  subscript<V>(dynamicMember k: WritableKeyPath<Parts, V>) -> V {
    @inline(__always) get { box.parts[keyPath: k] }
    @inline(__always) _modify { if !isKnownUniquelyReferenced(&box) { box = Box(box.parts) }; yield &box.parts[keyPath: k] }
  }
  /// The same one, not only one that is alike.
  func isSame(_ other: Self) -> Bool { box === other.box }
}

/// A plotted value: a point of the scale, or a stretch of it for a bin or a date with a unit.
struct Field {
  var label: Text, datum: _ApxDatum, end: _ApxDatum? = nil, unit: DateUnit? = nil
  var numbers: [Double] { [datum.number, end?.number].compactMap { $0 } }
  init(_ l: Text, _ d: _ApxDatum, to e: _ApxDatum? = nil) { label = l; datum = d; end = e }
  /// UNDOCUMENTED: a unit that the calendar has no interval for is as if there were none.
  init(_ l: Text, _ d: _ApxDatum, unit: Calendar.Component, _ calendar: Calendar?) {
    label = l; datum = d
    let c = calendar ?? .autoupdatingCurrent
    if case .date(let t) = d, t.isFinite, let i = c.dateInterval(of: unit, for: Date(timeIntervalSinceReferenceDate: t)) {
      datum = .date(i.start.timeIntervalSinceReferenceDate); end = .date(i.end.timeIntervalSinceReferenceDate); self.unit = DateUnit(component: unit, calendar: c)
    }
  }
}

public struct ChartBinRange<Bound: Comparable> {
  public let lowerBound: Bound, upperBound: Bound
  let isLast: Bool
  init(_ a: Bound, _ b: Bound, isLast: Bool) { lowerBound = a; upperBound = b; self.isLast = isLast }
  public func contains(_ v: Bound) -> Bool { v >= lowerBound && (v < upperBound || isLast && v == upperBound) }
}
extension ChartBinRange: RangeExpression {
  /// As that of `a ..< b`, and of the last one that of `a ... b`.
  public func relative<C: Collection>(to collection: C) -> Range<Bound> where C.Index == Bound {
    isLast ? (lowerBound ... upperBound).relative(to: collection) : lowerBound ..< upperBound
  }
}
extension ChartBinRange: Sendable where Bound: Sendable {}

public struct PlottableValue<Value: Plottable> {
  let field: Field
  init(_ f: Field) { field = f }
  public static func value(_ labelKey: LocalizedStringKey, _ value: Value) -> PlottableValue { .init(Field(Text(labelKey), value.datum)) }
  @_disfavoredOverload public static func value<S: StringProtocol>(_ label: S, _ value: Value) -> PlottableValue { .init(Field(Text(label), value.datum)) }
  @_disfavoredOverload public static func value(_ label: Text, _ value: Value) -> PlottableValue { .init(Field(label, value.datum)) }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ value: Value) -> PlottableValue { .init(Field(Text(labelResource), value.datum)) }
}
// The conditions are on the functions, as programs name them so.
extension PlottableValue {
  public static func value(_ labelKey: LocalizedStringKey, _ range: Range<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(labelKey), range.lowerBound.datum, to: range.upperBound.datum)) }
  @_disfavoredOverload public static func value<S: StringProtocol>(_ label: S, _ range: Range<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(label), range.lowerBound.datum, to: range.upperBound.datum)) }
  public static func value(_ label: Text, _ range: Range<Value>) -> PlottableValue where Value: Comparable { .init(Field(label, range.lowerBound.datum, to: range.upperBound.datum)) }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ range: Range<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(labelResource), range.lowerBound.datum, to: range.upperBound.datum)) }
  public static func value(_ labelKey: LocalizedStringKey, _ range: ChartBinRange<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(labelKey), range.lowerBound.datum, to: range.upperBound.datum)) }
  @_disfavoredOverload public static func value<S: StringProtocol>(_ label: S, _ range: ChartBinRange<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(label), range.lowerBound.datum, to: range.upperBound.datum)) }
  public static func value(_ label: Text, _ range: ChartBinRange<Value>) -> PlottableValue where Value: Comparable { .init(Field(label, range.lowerBound.datum, to: range.upperBound.datum)) }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ range: ChartBinRange<Value>) -> PlottableValue where Value: Comparable { .init(Field(Text(labelResource), range.lowerBound.datum, to: range.upperBound.datum)) }
  public static func value(_ labelKey: LocalizedStringKey, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableValue where Value == Date { .init(Field(Text(labelKey), date._apxDatum, unit: unit, calendar)) }
  @_disfavoredOverload public static func value<S: StringProtocol>(_ label: S, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableValue where Value == Date { .init(Field(Text(label), date._apxDatum, unit: unit, calendar)) }
  public static func value(_ label: Text, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableValue where Value == Date { .init(Field(label, date._apxDatum, unit: unit, calendar)) }
  @_disfavoredOverload public static func value(_ labelResource: LocalizedStringResource, _ date: Date, unit: Calendar.Component, calendar: Calendar? = nil) -> PlottableValue where Value == Date { .init(Field(Text(labelResource), date._apxDatum, unit: unit, calendar)) }
}
