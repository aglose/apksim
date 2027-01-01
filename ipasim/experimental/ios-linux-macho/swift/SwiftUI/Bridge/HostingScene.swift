// A scene of SwiftUI in an app of UIKit's: the delegate of the scene brings it (iOS 26). It runs as an app's own scenes do, in a tree of its own
// (App/App.swift), and the app's delegate gets all that UIKit tells one.
#if canImport(UIKit)
import Foundation
import UIKit

@MainActor @preconcurrency public protocol UIHostingSceneDelegate: UISceneDelegate {
  associatedtype RootScene: Scene
  @SceneBuilder static var rootScene: Self.RootScene { get }
}

/// The delegate's scene as the body of an app, which `_ApxAppTree` knows how to run.
struct _ApxHostedApp<D: UIHostingSceneDelegate>: App {
  typealias Body = D.RootScene
  nonisolated init() {}
  var body: D.RootScene { D.rootScene }
}
/// Runs the scene of this delegate from now on, for the windows that come.
func _apxHost<D: UIHostingSceneDelegate>(_ d: D) {
  let r = _ApxAppTree(_ApxHostedApp<D>())
  if let app = _ApxAppRunner.shared { r.phase = app.phase; r.hasBeenActive = app.hasBeenActive }
  _ApxAppRunner.hosted = r
  _ApxAppRunner.watch()                                        // an app of UIKit's has not begun to
}
/// For UIKit, which makes the delegate of a scene in an app that is not SwiftUI's: the class to make in place of `c`. Ours makes that one, shows its
/// scene and hands on what it answers to. A class that brings no scene is made as it is.
@_cdecl("apx_hosting_scene_delegate") public func _apxHostingSceneDelegate(_ c: AnyClass) -> AnyClass {
  guard c is any UIHostingSceneDelegate.Type else { return c }
  _ApxSceneDelegate.ownClass = c
  return _ApxSceneDelegate.self
}

/// The windows that a delegate's scene has. The one that is on the screen is asked, if it is this delegate's.
private func windows<D: UIHostingSceneDelegate>(_: D.Type) -> [_ApxWindowPart] {
  (_ApxAppRunner.hosted as? _ApxAppTree<_ApxHostedApp<D>> ?? _ApxAppTree(_ApxHostedApp<D>())).windows
}
// To ask for one more of its windows. nil where the delegate's scene has no such window. UNDOCUMENTED here: there is one scene on a phone, so the
// activation of any of them calls its error handler, and what a window would show is never looked at.
extension UISceneSessionActivationRequest {
  public init?<D: UIHostingSceneDelegate>(hostingDelegateClass: D.Type) {
    guard !windows(hostingDelegateClass).isEmpty else { return nil }
    self.init(role: .windowApplication)
  }
  public init?<D: UIHostingSceneDelegate>(hostingDelegateClass: D.Type, id: String) {
    guard windows(hostingDelegateClass).contains(where: { $0.id == id }) else { return nil }
    self.init(role: .windowApplication)
  }
  public init?<H: UIHostingSceneDelegate, D: Codable & Hashable>(hostingDelegateClass: H.Type, value: D) {
    guard windows(hostingDelegateClass).contains(where: { $0.value == D.self }) else { return nil }
    self.init(role: .windowApplication)
  }
  public init?<H: UIHostingSceneDelegate, D: Codable & Hashable>(hostingDelegateClass: H.Type, id: String, value: D) {
    guard windows(hostingDelegateClass).contains(where: { $0.id == id && $0.value == D.self }) else { return nil }
    self.init(role: .windowApplication)
  }
}
#endif
