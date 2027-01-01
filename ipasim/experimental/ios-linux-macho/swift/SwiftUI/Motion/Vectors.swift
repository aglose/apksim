// What can be animated: a value with a vector in it that can be added, taken away and made smaller.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol VectorArithmetic: AdditiveArithmetic {
  mutating func scale(by rhs: Double)
  var magnitudeSquared: Double { get }
}
extension VectorArithmetic {
  @_alwaysEmitIntoClient public func scaled(by k: Double) -> Self { var v = self; v.scale(by: k); return v }
  public mutating func interpolate(towards other: Self, amount: Double) { self = interpolated(towards: other, amount: amount) }
  public func interpolated(towards other: Self, amount: Double) -> Self { self + (other - self).scaled(by: amount) }
}
@frozen public struct EmptyAnimatableData: VectorArithmetic {
  @inlinable public init() {}
  @inlinable public static var zero: EmptyAnimatableData { EmptyAnimatableData() }
  @inlinable public static func += (lhs: inout EmptyAnimatableData, rhs: EmptyAnimatableData) {}
  @inlinable public static func -= (lhs: inout EmptyAnimatableData, rhs: EmptyAnimatableData) {}
  @inlinable public static func + (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData { lhs }
  @inlinable public static func - (lhs: EmptyAnimatableData, rhs: EmptyAnimatableData) -> EmptyAnimatableData { lhs }
  @inlinable public mutating func scale(by rhs: Double) {}
  @inlinable public var magnitudeSquared: Double { 0 }
  @inlinable public static func == (a: EmptyAnimatableData, b: EmptyAnimatableData) -> Bool { true }
}
@frozen public struct AnimatablePair<First: VectorArithmetic, Second: VectorArithmetic>: VectorArithmetic {  // LAYOUT: probed
  public var first: First
  public var second: Second
  @inlinable public init(_ first: First, _ second: Second) { self.first = first; self.second = second }
  @inlinable public static var zero: Self { .init(.zero, .zero) }
  @inlinable public static func + (a: Self, b: Self) -> Self { .init(a.first + b.first, a.second + b.second) }
  @inlinable public static func - (a: Self, b: Self) -> Self { .init(a.first - b.first, a.second - b.second) }
  @inlinable public mutating func scale(by rhs: Double) { first.scale(by: rhs); second.scale(by: rhs) }
  @inlinable public var magnitudeSquared: Double { first.magnitudeSquared + second.magnitudeSquared }
}
/// As many vectors as there are, in one.
@available(iOS 17, *) @frozen public struct AnimatableValues<each Value: VectorArithmetic>: VectorArithmetic {  // LAYOUT: guess
  public var value: (repeat each Value)
  @inlinable public init(_ value: repeat each Value) { self.value = (repeat each value) }
  public static var zero: Self { Self(repeat (each Value).zero) }
  public static func + (a: Self, b: Self) -> Self { Self(repeat (each a.value) + (each b.value)) }
  public static func - (a: Self, b: Self) -> Self { Self(repeat (each a.value) - (each b.value)) }
  public mutating func scale(by rhs: Double) { value = (repeat (each value).scaled(by: rhs)) }
  public var magnitudeSquared: Double { var m = 0.0; repeat (m += (each value).magnitudeSquared); return m }
  public static func == (a: Self, b: Self) -> Bool { var same = true; repeat (same = same && (each a.value) == (each b.value)); return same }
}

public protocol Animatable {
  associatedtype AnimatableData: VectorArithmetic = EmptyAnimatableData
  var animatableData: AnimatableData { get set }
  static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs)
}
extension Animatable { public static func _makeAnimatable(value: inout _GraphValue<Self>, inputs: _GraphInputs) {} }
extension Animatable where AnimatableData == EmptyAnimatableData {
  public var animatableData: EmptyAnimatableData { get { EmptyAnimatableData() } set {} }
}
extension Animatable where Self: VectorArithmetic { public var animatableData: Self { get { self } set { self = newValue } } }

extension Double: Animatable { public typealias AnimatableData = Double }
extension Float: Animatable { public typealias AnimatableData = Float }
extension CGFloat: Animatable { public typealias AnimatableData = CGFloat }
extension Double: VectorArithmetic { public mutating func scale(by rhs: Double) { self *= rhs }; public var magnitudeSquared: Double { self * self } }
extension Float: VectorArithmetic { public mutating func scale(by rhs: Double) { self *= Float(rhs) }; public var magnitudeSquared: Double { Double(self * self) } }
extension CGFloat: VectorArithmetic { public mutating func scale(by rhs: Double) { self = CGFloat(native * rhs) }; public var magnitudeSquared: Double { native * native } }

extension CGPoint: Animatable {
  public var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(x, y) } set { self = CGPoint(x: newValue.first, y: newValue.second) } }
}
extension CGSize: Animatable {
  public var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(width, height) } set { self = CGSize(width: newValue.first, height: newValue.second) } }
}
extension CGRect: Animatable {
  public var animatableData: AnimatablePair<CGPoint.AnimatableData, CGSize.AnimatableData> {
    get { .init(origin.animatableData, size.animatableData) }
    set { origin.animatableData = newValue.first; size.animatableData = newValue.second }
  }
}
extension UnitPoint: Animatable {
  public var animatableData: AnimatablePair<CGFloat, CGFloat> { get { .init(x, y) } set { self = UnitPoint(x: newValue.first, y: newValue.second) } }
}
extension EdgeInsets: Animatable {
  public var animatableData: AnimatablePair<CGFloat, AnimatablePair<CGFloat, AnimatablePair<CGFloat, CGFloat>>> {
    get { .init(top, .init(leading, .init(bottom, trailing))) }
    set { top = newValue.first; leading = newValue.second.first; bottom = newValue.second.second.first; trailing = newValue.second.second.second }
  }
}
/// Of before `ViewModifier & Animatable`, which is the same.
@MainActor @preconcurrency public protocol AnimatableModifier: Animatable, ViewModifier {}
