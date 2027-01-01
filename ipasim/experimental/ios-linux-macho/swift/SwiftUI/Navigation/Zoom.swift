// `navigationTransition(.zoom)`: the page says which view it grows out of, and that view is found when the page comes and again when it goes.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public protocol NavigationTransition {}
public struct AutomaticNavigationTransition: NavigationTransition { public init() {} }
public struct ZoomNavigationTransition: NavigationTransition { let id: AnyHashable, namespace: Namespace.ID }
extension NavigationTransition where Self == AutomaticNavigationTransition { @inlinable public static var automatic: AutomaticNavigationTransition { AutomaticNavigationTransition() } }
extension NavigationTransition where Self == ZoomNavigationTransition { public static func zoom<T: Hashable>(sourceID: T, in namespace: Namespace.ID) -> ZoomNavigationTransition { ZoomNavigationTransition(id: sourceID, namespace: namespace) } }

struct _ApxZoomName: Hashable { let id: AnyHashable, namespace: Namespace.ID }
/// The views of all pages that a zoom can begin at. A namespace is of one app's view, so its names are of the whole app.
enum _ApxZoomSources {
  private struct Weak { weak var view: UIView? }
  nonisolated(unsafe) private static var all: [_ApxZoomName: [Weak]] = [:]
  static func add(_ v: UIView, _ n: _ApxZoomName) { remove(v, n); all[n, default: []].append(Weak(view: v)) }
  static func remove(_ v: UIView, _ n: _ApxZoomName) {
    guard var l = all[n] else { return }
    l.removeAll { $0.view == nil || $0.view === v }
    all[n] = l.isEmpty ? nil : l
  }
  /// The last one that is in a window.
  static func find(_ n: _ApxZoomName) -> UIView? { let l = all[n]?.compactMap(\.view) ?? []; return l.last { $0.window != nil } ?? l.last }
}
struct _ApxZoomSourceModifier: ViewModifier {
  typealias Body = Never
  let name: _ApxZoomName, look: _ApxZoomLook
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxZoomSourceWrapper>.make(m, c, old, cx, new: { _ApxZoomSourceWrapper($0, $1) }, tune: { w, m in w.set(m.name, m.look) })
  }
}
final class _ApxZoomSourceWrapper: _ApxWrapper {
  private let area = UIView()
  private var name: _ApxZoomName?
  override var view: _ApxView? { area }
  func set(_ n: _ApxZoomName, _ l: _ApxZoomLook) {
    if n != name { if let name { _ApxZoomSources.remove(area, name) }; name = n; _ApxZoomSources.add(area, n) }
    if area.layer.cornerRadius != l.radius { area.layer.cornerRadius = l.radius }
  }
  override func end() { if let name { _ApxZoomSources.remove(area, name) }; name = nil; super.end() }
}
/// What `configuration` says of the source. Its shape is that of the page on its way.
struct _ApxZoomLook: Equatable { var radius: CGFloat = 0 }

extension View {
  nonisolated public func navigationTransition<T: NavigationTransition>(_ style: T) -> some View {
    let z = style as? ZoomNavigationTransition
    return _apxLook { $0.zoom = $0.zoom ?? z.map { _ApxZoomName(id: $0.id, namespace: $0.namespace) } }
  }
  nonisolated public func matchedTransitionSource<T: Hashable>(id: T, in namespace: Namespace.ID) -> some View { modifier(_ApxZoomSourceModifier(name: _ApxZoomName(id: AnyHashable(id), namespace: namespace), look: _ApxZoomLook())) }
}

public protocol MatchedTransitionSourceConfiguration: Sendable {
#if !APX_CLIENT
  static func _apxLook(_ c: Self) -> _ApxSourceLook
#endif
}
extension MatchedTransitionSourceConfiguration { public static func _apxLook(_ c: Self) -> _ApxSourceLook { _ApxSourceLook(look: _ApxZoomLook()) } }
/// In a form that a protocol of the library can name.
public struct _ApxSourceLook: Sendable { var look: _ApxZoomLook }
public struct EmptyMatchedTransitionSourceConfiguration: MatchedTransitionSourceConfiguration {}
struct _ApxSourceConfiguration: MatchedTransitionSourceConfiguration {
  let look: _ApxZoomLook
  static func _apxLook(_ c: Self) -> _ApxSourceLook { _ApxSourceLook(look: c.look) }
}
extension MatchedTransitionSourceConfiguration {
  /// A background and a shadow would show between the source and the page while it zooms. Here the page itself is all that moves.
  public func background(_ style: Color) -> some MatchedTransitionSourceConfiguration { self }
  public func clipShape(_ shape: RoundedRectangle) -> some MatchedTransitionSourceConfiguration { var l = Self._apxLook(self).look; l.radius = shape.cornerSize.width; return _ApxSourceConfiguration(look: l) }
  public func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0) -> some MatchedTransitionSourceConfiguration { self }
}
extension View {
  nonisolated public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID, configuration: (EmptyMatchedTransitionSourceConfiguration) -> some MatchedTransitionSourceConfiguration) -> some View {
    func look<C: MatchedTransitionSourceConfiguration>(_ c: C) -> _ApxZoomLook { C._apxLook(c).look }
    return modifier(_ApxZoomSourceModifier(name: _ApxZoomName(id: AnyHashable(id), namespace: namespace), look: look(configuration(EmptyMatchedTransitionSourceConfiguration()))))
  }
}
#endif
