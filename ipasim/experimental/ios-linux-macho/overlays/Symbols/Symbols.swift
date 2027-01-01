// The module Symbols: the names of the effects of SF Symbols. SwiftUI moves its images by them; the rest says as a gap that it does not.
import Foundation

public struct SymbolEffectConfiguration: Hashable, Sendable {
  let name: String
  var details: [String] = []
  /// For SwiftUI.
  public var _apxName: String { name }
  public var _apxDetails: [String] { details }
}
public protocol SymbolEffect: Hashable, Sendable { var configuration: SymbolEffectConfiguration { get } }
public protocol DiscreteSymbolEffect {}
public protocol IndefiniteSymbolEffect {}
public protocol TransitionSymbolEffect {}
public protocol ContentTransitionSymbolEffect {}

/// How often and how fast.
public struct SymbolEffectOptions: Hashable, Sendable {
  enum Repeating: Hashable, Sendable { case byDefault, never, forEver, times(Int?, delay: Double?) }
  var speed = 1.0, again = Repeating.byDefault
  public static var `default`: SymbolEffectOptions { SymbolEffectOptions() }
  public static var repeating: SymbolEffectOptions { `default`.repeating }
  public static var nonRepeating: SymbolEffectOptions { `default`.nonRepeating }
  public static func `repeat`(_ count: Int?) -> SymbolEffectOptions { `default`.repeat(count) }
  public static func speed(_ speed: Double) -> SymbolEffectOptions { `default`.speed(speed) }
  public var repeating: SymbolEffectOptions { with { $0.again = .forEver } }
  public var nonRepeating: SymbolEffectOptions { with { $0.again = .never } }
  public func `repeat`(_ count: Int?) -> SymbolEffectOptions { with { $0.again = count.map { .times($0, delay: nil) } ?? .forEver } }
  public func speed(_ speed: Double) -> SymbolEffectOptions { with { $0.speed = speed } }
  public var _apxSpeed: Double { speed }
  /// nil: as is usual for the effect.
  public var _apxRepeat: (forEver: Bool?, count: Int?, delay: Double) {
    switch again { case .byDefault: (nil, nil, 0); case .never: (false, 1, 0); case .forEver: (true, nil, 0); case .times(let n, let d): (n == nil, n, d ?? 0) }
  }
  private func with(_ f: (inout SymbolEffectOptions) -> Void) -> SymbolEffectOptions { var o = self; f(&o); return o }

  public struct RepeatBehavior: Sendable {
    let kind: Repeating
    public static var periodic: RepeatBehavior { periodic() }
    public static func periodic(_ count: Int? = nil, delay: Double? = nil) -> RepeatBehavior { RepeatBehavior(kind: .times(count, delay: delay)) }
    public static var continuous: RepeatBehavior { RepeatBehavior(kind: .forEver) }
  }
  public static func `repeat`(_ behavior: RepeatBehavior) -> SymbolEffectOptions { `default`.repeat(behavior) }
  public func `repeat`(_ behavior: RepeatBehavior) -> SymbolEffectOptions { with { $0.again = behavior.kind } }
}

/// What all effects are: a name and what was chosen of its variants.
private func more(_ c: SymbolEffectConfiguration, _ s: String) -> SymbolEffectConfiguration { SymbolEffectConfiguration(name: c.name, details: c.details + [s]) }

public struct AutomaticSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect, TransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "automatic")
  public init() {}
}
public struct AppearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "appear")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var up: AppearSymbolEffect { with("up") }
  public var down: AppearSymbolEffect { with("down") }
  public var byLayer: AppearSymbolEffect { with("byLayer") }
  public var wholeSymbol: AppearSymbolEffect { with("wholeSymbol") }
}
public struct DisappearSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "disappear")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var up: DisappearSymbolEffect { with("up") }
  public var down: DisappearSymbolEffect { with("down") }
  public var byLayer: DisappearSymbolEffect { with("byLayer") }
  public var wholeSymbol: DisappearSymbolEffect { with("wholeSymbol") }
}
public struct BounceSymbolEffect: SymbolEffect, DiscreteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "bounce")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var up: BounceSymbolEffect { with("up") }
  public var down: BounceSymbolEffect { with("down") }
  public var byLayer: BounceSymbolEffect { with("byLayer") }
  public var wholeSymbol: BounceSymbolEffect { with("wholeSymbol") }
}
@available(iOS 18, *) extension BounceSymbolEffect: IndefiniteSymbolEffect {}
public struct PulseSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "pulse")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var byLayer: PulseSymbolEffect { with("byLayer") }
  public var wholeSymbol: PulseSymbolEffect { with("wholeSymbol") }
}
public struct ScaleSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "scale")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var up: ScaleSymbolEffect { with("up") }
  public var down: ScaleSymbolEffect { with("down") }
  public var byLayer: ScaleSymbolEffect { with("byLayer") }
  public var wholeSymbol: ScaleSymbolEffect { with("wholeSymbol") }
}
public struct VariableColorSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "variableColor")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var iterative: VariableColorSymbolEffect { with("iterative") }
  public var cumulative: VariableColorSymbolEffect { with("cumulative") }
  public var reversing: VariableColorSymbolEffect { with("reversing") }
  public var nonReversing: VariableColorSymbolEffect { with("nonReversing") }
  public var hideInactiveLayers: VariableColorSymbolEffect { with("hideInactiveLayers") }
  public var dimInactiveLayers: VariableColorSymbolEffect { with("dimInactiveLayers") }
}
public struct ReplaceSymbolEffect: SymbolEffect, ContentTransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "replace")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var downUp: ReplaceSymbolEffect { with("downUp") }
  public var upUp: ReplaceSymbolEffect { with("upUp") }
  public var offUp: ReplaceSymbolEffect { with("offUp") }
  public var byLayer: ReplaceSymbolEffect { with("byLayer") }
  public var wholeSymbol: ReplaceSymbolEffect { with("wholeSymbol") }

  @available(iOS 18, *) public struct MagicReplace: SymbolEffect, ContentTransitionSymbolEffect, Hashable, Sendable {
    public let configuration: SymbolEffectConfiguration
  }
  @available(iOS 18, *) public func magic(fallback: ReplaceSymbolEffect) -> MagicReplace {
    MagicReplace(configuration: SymbolEffectConfiguration(name: "magic", details: configuration.details + ["or"] + fallback.configuration.details))
  }
}
@available(iOS 18, *) public struct WiggleSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "wiggle")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var clockwise: WiggleSymbolEffect { with("clockwise") }
  public var counterClockwise: WiggleSymbolEffect { with("counterClockwise") }
  public var left: WiggleSymbolEffect { with("left") }
  public var right: WiggleSymbolEffect { with("right") }
  public var up: WiggleSymbolEffect { with("up") }
  public var down: WiggleSymbolEffect { with("down") }
  public var forward: WiggleSymbolEffect { with("forward") }
  public var backward: WiggleSymbolEffect { with("backward") }
  public func custom(angle: Double) -> WiggleSymbolEffect { with("angle \(angle)") }
  public var byLayer: WiggleSymbolEffect { with("byLayer") }
  public var wholeSymbol: WiggleSymbolEffect { with("wholeSymbol") }
}
@available(iOS 18, *) public struct BreatheSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "breathe")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var pulse: BreatheSymbolEffect { with("pulse") }
  public var plain: BreatheSymbolEffect { with("plain") }
  public var byLayer: BreatheSymbolEffect { with("byLayer") }
  public var wholeSymbol: BreatheSymbolEffect { with("wholeSymbol") }
}
@available(iOS 18, *) public struct RotateSymbolEffect: SymbolEffect, DiscreteSymbolEffect, IndefiniteSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "rotate")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var clockwise: RotateSymbolEffect { with("clockwise") }
  public var counterClockwise: RotateSymbolEffect { with("counterClockwise") }
  public var byLayer: RotateSymbolEffect { with("byLayer") }
  public var wholeSymbol: RotateSymbolEffect { with("wholeSymbol") }
}

/// A symbol is drawn line by line: here it fades, as one that appears does.
@available(iOS 26, *) public struct DrawOnSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "drawOn")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var byLayer: DrawOnSymbolEffect { with("byLayer") }
  public var individually: DrawOnSymbolEffect { with("individually") }
  public var wholeSymbol: DrawOnSymbolEffect { with("wholeSymbol") }
}
@available(iOS 26, *) public struct DrawOffSymbolEffect: SymbolEffect, IndefiniteSymbolEffect, TransitionSymbolEffect, Hashable, Sendable {
  public private(set) var configuration = SymbolEffectConfiguration(name: "drawOff")
  public init() {}
  func with(_ s: String) -> Self { var e = self; e.configuration = more(configuration, s); return e }
  public var byLayer: DrawOffSymbolEffect { with("byLayer") }
  public var individually: DrawOffSymbolEffect { with("individually") }
  public var nonReversed: DrawOffSymbolEffect { with("nonReversed") }
  public var reversed: DrawOffSymbolEffect { with("reversed") }
  public var wholeSymbol: DrawOffSymbolEffect { with("wholeSymbol") }
}

extension SymbolEffect where Self == AutomaticSymbolEffect { public static var automatic: AutomaticSymbolEffect { .init() } }
extension SymbolEffect where Self == AppearSymbolEffect { public static var appear: AppearSymbolEffect { .init() } }
extension SymbolEffect where Self == DisappearSymbolEffect { public static var disappear: DisappearSymbolEffect { .init() } }
extension SymbolEffect where Self == BounceSymbolEffect { public static var bounce: BounceSymbolEffect { .init() } }
extension SymbolEffect where Self == PulseSymbolEffect { public static var pulse: PulseSymbolEffect { .init() } }
extension SymbolEffect where Self == ScaleSymbolEffect { public static var scale: ScaleSymbolEffect { .init() } }
extension SymbolEffect where Self == VariableColorSymbolEffect { public static var variableColor: VariableColorSymbolEffect { .init() } }
extension SymbolEffect where Self == ReplaceSymbolEffect { public static var replace: ReplaceSymbolEffect { .init() } }
@available(iOS 18, *) extension SymbolEffect where Self == WiggleSymbolEffect { public static var wiggle: WiggleSymbolEffect { .init() } }
@available(iOS 18, *) extension SymbolEffect where Self == BreatheSymbolEffect { public static var breathe: BreatheSymbolEffect { .init() } }
@available(iOS 18, *) extension SymbolEffect where Self == RotateSymbolEffect { public static var rotate: RotateSymbolEffect { .init() } }
@available(iOS 26, *) extension SymbolEffect where Self == DrawOnSymbolEffect { public static var drawOn: DrawOnSymbolEffect { .init() } }
@available(iOS 26, *) extension SymbolEffect where Self == DrawOffSymbolEffect { public static var drawOff: DrawOffSymbolEffect { .init() } }
