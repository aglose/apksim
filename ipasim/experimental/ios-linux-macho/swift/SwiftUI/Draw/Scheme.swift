// What a view asks of the window that it is in, and Liquid Glass.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

extension View {
  /// UNDOCUMENTED: of several, the last that changed.
  nonisolated public func preferredColorScheme(_ colorScheme: ColorScheme?) -> some View { preference(key: PreferredColorSchemeKey.self, value: colorScheme) }
}
struct _ApxPreferredScheme: ViewModifier {
  typealias Body = Never
  var scheme: ColorScheme?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxPreferredSchemeNode ?? _ApxPreferredSchemeNode(cx)
    n.context = cx
    if n !== old { _apxWritten(PreferredColorSchemeKey.self) }
    if n !== old || n.scheme != m.scheme { n.scheme = m.scheme; n.tell(m.scheme) }
    n.only(c, cx); return n
  }
}
final class _ApxPreferredSchemeNode: _ApxNode {
  var scheme: ColorScheme?
  private weak var told: UIViewController?
  func tell(_ s: ColorScheme?) {
    context.host.after(.presentation) { [weak self] in
      guard let self, self.isAlive else { return }
      // The nearest thing that is shown: a sheet, else the window.
      var c = self.controller
      while let x = c, let p = x.parent { c = p }
      self.told = c
      c?.overrideUserInterfaceStyle = s == nil ? .unspecified : s == .dark ? .dark : .light
      if c?.presentingViewController == nil { self.context.host.container?.window?.overrideUserInterfaceStyle = s == nil ? .unspecified : s == .dark ? .dark : .light }
    }
  }
  override func preference<P: PreferenceKey>(_ k: P.Type) -> P.Value? { k == PreferredColorSchemeKey.self ? (scheme as! P.Value) : super.preference(k) }
  private var controller: UIViewController? {
    var r: UIResponder? = context.host.container
    while let x = r { if let c = x as? UIViewController { return c }; r = x.next }
    return context.host.controller as? UIViewController
  }
  override func end() {
    if isAlive, scheme != nil {
      told?.overrideUserInterfaceStyle = .unspecified
      if told?.presentingViewController == nil { context.host.container?.window?.overrideUserInterfaceStyle = .unspecified }
    }
    super.end()
  }
}

/// UNDOCUMENTED: all of it. A material with a bright edge stands for the glass; nothing bends, moves or answers a touch.
public struct Glass: Equatable, Sendable {
  enum Kind { case regular, clear, identity }
  var kind: Kind, color: Color?, isInteractive = false
  public static var regular: Glass { Glass(kind: .regular, color: nil) }
  public static var clear: Glass { Glass(kind: .clear, color: nil) }
  public static var identity: Glass { Glass(kind: .identity, color: nil) }
  public func tint(_ color: Color?) -> Glass { var g = self; g.color = color; return g }
  public func interactive(_ isEnabled: Bool = true) -> Glass { var g = self; g.isInteractive = isEnabled; return g }
}
public struct DefaultGlassEffectShape: Shape {
  public init() {}
  public func path(in rect: CGRect) -> Path { Capsule().path(in: rect) }
}
extension View {
  nonisolated public func glassEffect<S: Shape>(_ glass: Glass = .regular, in shape: S = DefaultGlassEffectShape()) -> some View { modifier(_ApxGlassEffect(glass: glass, shape: shape)) }
}
struct _ApxGlassEffect<S: Shape>: ViewModifier {
  var glass: Glass, shape: S
  func body(content: Content) -> some View { content.background { _ApxGlassBack(glass: glass, shape: AnyShape(shape)) } }
}
#endif
