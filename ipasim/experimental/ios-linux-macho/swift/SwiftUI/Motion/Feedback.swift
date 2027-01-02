// What is felt, and what a pointer or another app would see: haptics, hover, the activity of the user.
#if canImport(UIKit)
import Foundation
import UIKit

/// Goes to the generators of the kit, which on this machine have nothing to shake.
public struct SensoryFeedback: Equatable, Sendable {
  public struct Weight: Equatable, Sendable { let n: Int; public static let light = Weight(n: 0), medium = Weight(n: 1), heavy = Weight(n: 2) }
  public struct Flexibility: Equatable, Sendable { let n: Int; public static let soft = Flexibility(n: 3), solid = Flexibility(n: 1), rigid = Flexibility(n: 4) }
  enum Kind: Equatable, Sendable { case notification(Int), selection, impact(Int, Double), none }
  let kind: Kind, name: String
  public static let success = SensoryFeedback(kind: .notification(0), name: "success"), warning = SensoryFeedback(kind: .notification(1), name: "warning"), error = SensoryFeedback(kind: .notification(2), name: "error")
  public static let selection = SensoryFeedback(kind: .selection, name: "selection"), impact = SensoryFeedback(kind: .impact(1, 1), name: "impact")
  /// For other machines than a phone, by the documentation.
  public static let increase = SensoryFeedback(kind: .none, name: "increase"), decrease = SensoryFeedback(kind: .none, name: "decrease"), start = SensoryFeedback(kind: .none, name: "start"), stop = SensoryFeedback(kind: .none, name: "stop")
  public static let alignment = SensoryFeedback(kind: .none, name: "alignment"), levelChange = SensoryFeedback(kind: .none, name: "levelChange"), pathComplete = SensoryFeedback(kind: .none, name: "pathComplete")
  public static func impact(weight: Weight = .medium, intensity: Double = 1) -> SensoryFeedback { .init(kind: .impact(weight.n, intensity), name: "impact") }
  public static func impact(flexibility: Flexibility, intensity: Double = 1) -> SensoryFeedback { .init(kind: .impact(flexibility.n, intensity), name: "impact") }
  func play() {
    MainActor.assumeIsolated {
      switch kind {
      case .notification(let n): UINotificationFeedbackGenerator().notificationOccurred(UINotificationFeedbackGenerator.FeedbackType(rawValue: n)!)
      case .selection: UISelectionFeedbackGenerator().selectionChanged()
      case .impact(let n, let i): UIImpactFeedbackGenerator(style: UIImpactFeedbackGenerator.FeedbackStyle(rawValue: n)!).impactOccurred(intensity: CGFloat(i))
      case .none: break
      }
    }
  }
}
extension View {
  nonisolated public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T) -> some View { onChange(of: trigger) { _, _ in feedback.play() } }
  nonisolated public func sensoryFeedback<T: Equatable>(_ feedback: SensoryFeedback, trigger: T, condition: @escaping (_ oldValue: T, _ newValue: T) -> Bool) -> some View { onChange(of: trigger) { a, b in if condition(a, b) { feedback.play() } } }
  nonisolated public func sensoryFeedback<T: Equatable>(trigger: T, _ feedback: @escaping (_ oldValue: T, _ newValue: T) -> SensoryFeedback?) -> some View { onChange(of: trigger) { a, b in feedback(a, b)?.play() } }
}

// MARK: Hover. Nothing hovers over the screen of a phone: the actions are never called there either.

@frozen public enum HoverPhase: Equatable, Sendable { case active(CGPoint), ended }
@frozen public struct _HoverRegionModifier: ViewModifier {                       // LAYOUT: probed
  public typealias Body = Never
  public let callback: (Bool) -> Void
  @inlinable public init(_ callback: @escaping (Bool) -> Void) { self.callback = callback }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { C._apxNode(c, old, cx) }
}
public struct HoverEffect: Sendable { let n: Int; public static let automatic = HoverEffect(n: 0), highlight = HoverEffect(n: 1), lift = HoverEffect(n: 2) }
extension View {
  @inlinable nonisolated public func onHover(perform action: @escaping (Bool) -> Void) -> some View { modifier(_HoverRegionModifier(action)) }
  nonisolated public func onContinuousHover(coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping (HoverPhase) -> Void) -> some View { self }
  nonisolated public func hoverEffect(_ effect: HoverEffect = .automatic) -> some View { self }
  nonisolated public func hoverEffect(_ effect: HoverEffect = .automatic, isEnabled: Bool = true) -> some View { self }
  /// There is no pointer that could be over a view: an effect never becomes active.
  nonisolated public func hoverEffect<E: CustomHoverEffect>(_ effect: E, isEnabled: Bool = true) -> some View { self }
  nonisolated public func hoverEffectDisabled(_ disabled: Bool = true) -> some View { self }
}

// MARK: The activity of the user

final class _ApxActivityNode: _ApxNode {
  var type = "", update: (NSUserActivity) -> Void = { _ in }, isActive = false
  private var activity: NSUserActivity?
  func show() {
    guard isAlive, isActive else { activity?.invalidate(); activity = nil; return }
    if activity?.activityType != type { activity?.invalidate(); activity = NSUserActivity(activityType: type) }
    update(activity!); activity!.becomeCurrent()
  }
  override func end() { super.end(); activity?.invalidate(); activity = nil }
}
struct _ApxActivityModifier: ViewModifier {
  typealias Body = Never
  var type: String, isActive: Bool, update: (NSUserActivity) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxActivityNode ?? _ApxActivityNode(cx)
    n.context = cx; n.type = m.type; n.isActive = m.isActive; n.update = m.update
    n.only(c, cx); cx.host.after(.appear) { [weak n] in n?.show() }; return n
  }
}
extension View {
  nonisolated public func userActivity(_ activityType: String, isActive: Bool = true, _ update: @escaping (NSUserActivity) -> Void) -> some View { modifier(_ApxActivityModifier(type: activityType, isActive: isActive, update: update)) }
  nonisolated public func userActivity<P>(_ activityType: String, element: P?, _ update: @escaping (P, NSUserActivity) -> Void) -> some View {
    modifier(_ApxActivityModifier(type: activityType, isActive: element != nil, update: { a in if let element { update(element, a) } }))
  }
}
extension CustomHoverEffect where Self == HighlightHoverEffect { public static var highlight: HighlightHoverEffect { HighlightHoverEffect() } }
#endif
