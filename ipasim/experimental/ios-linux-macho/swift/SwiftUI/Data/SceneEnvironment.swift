// The environment of a scene, which its views begin with.
import Combine
import Foundation
import Observation

struct _ApxSceneEnvironment<S: Scene>: Scene {
  typealias Body = Never
  let scene: S, change: (inout EnvironmentValues) -> Void
  static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old ?? _ApxPartNode(cx)
    n.context = cx
    // The same object as long as nothing in it changed: then nothing below runs again.
    var down = cx
    let now = n.children.first?.context.environment
    s.change(&down.environment)
    if let now, now.isOneStep(down.environment, from: cx.environment, was: n.slots.context.environment) { down.environment = now }
    n.slots.context.environment = cx.environment
    n.children = [S._apxPart(s.scene, n.children.first, down)]; return n
  }
}
extension EnvironmentValues {
  /// Is `new`, one entry on top of `base`, what this one is on top of `was`?
  fileprivate func isOneStep(_ new: EnvironmentValues, from base: EnvironmentValues, was: EnvironmentValues) -> Bool {
    guard base.head === was.head, let a = head, let b = new.head, a !== b, a.key == b.key, a.next === base.head, b.next === base.head else { return head === new.head }
    return _apxSameValue(a.value, b.value)
  }
}
private func _apxSameValue(_ a: Any, _ b: Any) -> Bool {
  func one<T>(_ x: T) -> Bool { (b as? T).map { _apxSame(x, $0) } ?? false }
  return _openExistential(a, do: one)
}
extension Scene {
  @available(iOS 17, *)
  nonisolated public func environment<V>(_ keyPath: WritableKeyPath<EnvironmentValues, V>, _ value: V) -> some Scene { _ApxSceneEnvironment(scene: self) { $0[keyPath: keyPath] = value } }
  @available(iOS 17, *)
  nonisolated public func environment<T: AnyObject & Observable>(_ object: T?) -> some Scene { _ApxSceneEnvironment(scene: self) { $0[object: _ApxObjectKey<T>()] = object } }
  @available(iOS 17, *)
  nonisolated public func environmentObject<T: ObservableObject>(_ object: T) -> some Scene { _ApxSceneEnvironment(scene: self) { $0[object: _ApxObjectKey<T>()] = object } }
}
