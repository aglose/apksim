// Types for keys of a keyboard and for those who read the screen aloud, which apps name. What uses them is a gap that says so.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import Symbols
import UIKit

public struct KeyPress: Sendable {
  public struct Phases: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let down = Phases(rawValue: 1), `repeat` = Phases(rawValue: 2), up = Phases(rawValue: 4), all: Phases = [.down, .repeat, .up]
  }
  public enum Result: Sendable { case handled, ignored }
  public let phase: Phases, key: KeyEquivalent, characters: String, modifiers: EventModifiers
}

public struct SpringLoadingBehavior: Hashable, Sendable { let n: Int; public static let automatic = SpringLoadingBehavior(n: 0), enabled = SpringLoadingBehavior(n: 1), disabled = SpringLoadingBehavior(n: 2) }

public struct AccessibilityTechnologies: SetAlgebra, Sendable {
  var bits = 0
  public init() {}
  init(_ b: Int) { bits = b }
  public static let voiceOver = AccessibilityTechnologies(1), switchControl = AccessibilityTechnologies(2)
  public init(arrayLiteral e: AccessibilityTechnologies...) { bits = e.reduce(0) { $0 | $1.bits } }
  public func contains(_ m: AccessibilityTechnologies) -> Bool { bits & m.bits == m.bits }
  public func union(_ o: AccessibilityTechnologies) -> AccessibilityTechnologies { .init(bits | o.bits) }
  public func intersection(_ o: AccessibilityTechnologies) -> AccessibilityTechnologies { .init(bits & o.bits) }
  public func symmetricDifference(_ o: AccessibilityTechnologies) -> AccessibilityTechnologies { .init(bits ^ o.bits) }
  @discardableResult public mutating func insert(_ m: AccessibilityTechnologies) -> (inserted: Bool, memberAfterInsert: AccessibilityTechnologies) { let had = contains(m); bits |= m.bits; return (!had, m) }
  @discardableResult public mutating func remove(_ m: AccessibilityTechnologies) -> AccessibilityTechnologies? { let r = bits & m.bits; bits &= ~m.bits; return r == 0 ? nil : .init(r) }
  @discardableResult public mutating func update(with m: AccessibilityTechnologies) -> AccessibilityTechnologies? { let r = bits & m.bits; bits |= m.bits; return r == 0 ? nil : .init(r) }
  public mutating func formUnion(_ o: AccessibilityTechnologies) { bits |= o.bits }
  public mutating func formIntersection(_ o: AccessibilityTechnologies) { bits &= o.bits }
  public mutating func formSymmetricDifference(_ o: AccessibilityTechnologies) { bits ^= o.bits }
}
public struct AccessibilityTextContentType: Sendable {
  let n: Int
  public static let plain = AccessibilityTextContentType(n: 0), console = AccessibilityTextContentType(n: 1), fileSystem = AccessibilityTextContentType(n: 2), messaging = AccessibilityTextContentType(n: 3)
  public static let narrative = AccessibilityTextContentType(n: 4), sourceCode = AccessibilityTextContentType(n: 5), spreadsheet = AccessibilityTextContentType(n: 6), wordProcessing = AccessibilityTextContentType(n: 7)
}
public struct AccessibilityCustomContentKey: Equatable, Sendable {
  let label: Text, id: String
  public init(_ label: Text, id: String) { self.label = label; self.id = id }
  public init(_ labelKey: LocalizedStringKey, id: String) { self.init(Text(labelKey), id: id) }
  public init(_ labelKey: LocalizedStringKey) { label = Text(labelKey); id = label.string(EnvironmentValues()) }
}

@frozen public enum AccessibilityLabeledPairRole: Hashable, Sendable { case label, content }
public struct AccessibilityDirectTouchOptions: OptionSet, Sendable {
  public let rawValue: UInt
  public init(rawValue: UInt) { self.rawValue = rawValue }
  public static let silentOnTouch = AccessibilityDirectTouchOptions(rawValue: 1), requiresActivation = AccessibilityDirectTouchOptions(rawValue: 2)
}
extension View {
  /// How a reader or a filter of the system treats the view, none of which is here.
  nonisolated public func accessibilityRespondsToUserInteraction(_ responds: Bool = true) -> some View { self }
  nonisolated public func accessibilityIgnoresInvertColors(_ active: Bool = true) -> some View { self }
  nonisolated public func accessibilityDirectTouch(_ isDirectTouchArea: Bool = true, options: AccessibilityDirectTouchOptions = []) -> some View { self }
  nonisolated public func accessibilityLinkedGroup<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View { self }
}

/// Documented: only the symbols in the view come and go with it. UNDOCUMENTED: they all fade, whichever effect it is.
public struct SymbolEffectTransition: Transition {
  let options: SymbolEffectOptions
  public static var properties: TransitionProperties { TransitionProperties(hasMotion: false) }
  public init<T: SymbolEffect & TransitionSymbolEffect>(effect: T, options: SymbolEffectOptions) { self.options = options }
  public func body(content: Content, phase: TransitionPhase) -> some View { content.symbolEffect(.disappear, options: options, isActive: !phase.isIdentity) }
}
extension Transition where Self == SymbolEffectTransition {
  public static var symbolEffect: SymbolEffectTransition { symbolEffect(.automatic) }
  public static func symbolEffect<T: SymbolEffect & TransitionSymbolEffect>(_ effect: T, options: SymbolEffectOptions = .default) -> SymbolEffectTransition { SymbolEffectTransition(effect: effect, options: options) }
}
#endif
