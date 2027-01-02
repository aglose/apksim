// Scenes: WindowGroup, and the state that a scene can have. An app's scene goes on with its body, as a view does.
import Foundation
import Observation

@MainActor @preconcurrency public protocol Scene {
  associatedtype Body: Scene
  @SceneBuilder var body: Body { get }
  static func _makeScene(scene: _GraphValue<Self>, inputs: _SceneInputs) -> _SceneOutputs
#if !APX_CLIENT
  nonisolated static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode
#endif
}
extension Never: Scene {}
extension Scene where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Scene {
  public static func _makeScene(scene: _GraphValue<Self>, inputs: _SceneInputs) -> _SceneOutputs { _apxNotRun("Scene._makeScene") }
  nonisolated public static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxScenePart ?? _ApxScenePart(cx)
    n.context = cx; n.slots.context = cx
    if Body.self == Never.self { _apxGap("the scene \(Self.self)"); return n }
    n.run = { [unowned n] in
      var s = s
      n.children = [Body._apxPart(_apxTracking(n.slots) { _apxAttachProperties(of: &s, n.slots); return s.body }, n.children.first, n.context)]
    }
    n.run()
    n.changed = { [weak n] in n?.run() }                    // its slots can wait in the host's queue when it is gone
    return n
  }
}
final class _ApxScenePart: _ApxPartNode { var run: () -> Void = {} }

@resultBuilder public struct SceneBuilder {
  @inlinable public static func buildExpression<Content: Scene>(_ content: Content) -> Content { content }
  public static func buildBlock<Content: Scene>(_ content: Content) -> Content { content }
  public static func buildBlock<C0: Scene, C1: Scene>(_ c0: C0, _ c1: C1) -> some Scene { _ApxSceneList([.init(c0), .init(c1)]) }
  public static func buildBlock<C0: Scene, C1: Scene, C2: Scene>(_ c0: C0, _ c1: C1, _ c2: C2) -> some Scene { _ApxSceneList([.init(c0), .init(c1), .init(c2)]) }
  public static func buildBlock<C0: Scene, C1: Scene, C2: Scene, C3: Scene>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> some Scene { _ApxSceneList([.init(c0), .init(c1), .init(c2), .init(c3)]) }
}
struct _ApxAnyScene {
  let part: (_ApxPartNode?, _ApxContext) -> _ApxPartNode
  init<S: Scene>(_ s: S) { part = { S._apxPart(s, $0, $1) } }
}
struct _ApxSceneList: Scene {
  typealias Body = Never
  let scenes: [_ApxAnyScene]
  init(_ s: [_ApxAnyScene]) { scenes = s }
  static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old ?? _ApxPartNode(cx)
    n.children = s.scenes.enumerated().map { $1.part($0 < n.children.count ? n.children[$0] : nil, cx) }
    return n
  }
}

public struct WindowGroup<Content: View>: Scene {
  public typealias Body = Never
  let id: String?, title: Text?, content: () -> Content
  /// The names in apps say that this one does not keep the closure: it is run once, here.
  nonisolated public init(@ViewBuilder content: () -> Content) { id = nil; title = nil; let c = content(); self.content = { c } }
  nonisolated public init(id: String? = nil, title: Text? = nil, @ViewBuilder lazyContent: @escaping () -> Content) { self.id = id; self.title = title; content = lazyContent }
  @inlinable nonisolated public init(id: String, @ViewBuilder content: @escaping () -> Content) { self.init(id: id, title: nil, lazyContent: content) }
  @inlinable nonisolated public init(_ title: Text, id: String, @ViewBuilder content: @escaping () -> Content) { self.init(id: id, title: title, lazyContent: content) }
  @inlinable nonisolated public init(_ title: Text, @ViewBuilder content: @escaping () -> Content) { self.init(id: nil, title: title, lazyContent: content) }
  @inlinable nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping () -> Content) { self.init(id: nil, title: Text(titleKey), lazyContent: content) }
  @_disfavoredOverload @inlinable nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping () -> Content) { self.init(id: nil, title: Text(title), lazyContent: content) }
  public static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxWindowPart ?? _ApxWindowPart(cx)
    n.context = cx; n.id = s.id; n.value = (Content.self as? any _ApxPresents.Type)?.shownType
    n.content = { AnyView(_ApxWindowRoot(content: s.content)) }
    return n
  }
}
/// A window that shows a value. The first one of an app has none, or the one that the app gives for it.
public struct PresentedWindowContent<Data: Codable & Hashable, Content: View>: View, _ApxPresents {
  @State private var data: Data?
  let first: (() -> Data)?, content: (Binding<Data?>) -> Content
  init(_ f: (() -> Data)?, _ c: @escaping (Binding<Data?>) -> Content) { first = f; content = c; _data = State(initialValue: f?()) }
  public var body: some View { content($data) }
}
/// The type of the value that a window of this content shows.
protocol _ApxPresents { static var shownType: Any.Type { get } }
extension PresentedWindowContent { nonisolated static var shownType: Any.Type { Data.self } }
extension WindowGroup {
  nonisolated private init<D: Codable & Hashable, C: View>(_ id: String?, _ title: Text?, _ first: (() -> D)?, _ c: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(id: id, title: title, lazyContent: { PresentedWindowContent(first, c) }) }
  nonisolated public init<D: Codable & Hashable, C: View>(id: String, for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(id, nil, nil, content) }
  nonisolated public init<D: Codable & Hashable, C: View>(for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(nil, nil, nil, content) }
  nonisolated public init<D: Codable & Hashable, C: View>(_ titleKey: LocalizedStringKey, id: String, for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(id, Text(titleKey), nil, content) }
  nonisolated public init<D: Codable & Hashable, C: View>(_ titleKey: LocalizedStringKey, for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(nil, Text(titleKey), nil, content) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, D: Codable & Hashable, C: View>(_ title: S, id: String, for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D?>) -> C) where Content == PresentedWindowContent<D, C> { self.init(id, Text(title), nil, content) }
  nonisolated private init<D: Codable & Hashable, C: View>(_ id: String?, _ title: Text?, _ first: @escaping () -> D, given c: @escaping (Binding<D>) -> C) where Content == PresentedWindowContent<D, C> {
    self.init(id, title, first) { b in c(Binding(get: { b.wrappedValue ?? first() }, set: { b.wrappedValue = $0 })) }
  }
  nonisolated public init<D: Codable & Hashable, C: View>(id: String, for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D>) -> C, defaultValue: @escaping () -> D) where Content == PresentedWindowContent<D, C> { self.init(id, nil, defaultValue, given: content) }
  nonisolated public init<D: Codable & Hashable, C: View>(for type: D.Type = D.self, @ViewBuilder content: @escaping (Binding<D>) -> C, defaultValue: @escaping () -> D) where Content == PresentedWindowContent<D, C> { self.init(nil, nil, defaultValue, given: content) }
}
/// Calls the closure in a view's body: what it reads makes it run again.
#if canImport(UIKit)
struct _ApxWindowRoot<Content: View>: View { let content: () -> Content; var body: some View { content().modifier(_ApxCommandButtons()) } }
#else
struct _ApxWindowRoot<Content: View>: View { let content: () -> Content; var body: some View { content() } }
#endif
final class _ApxWindowPart: _ApxPartNode { var content: () -> AnyView = { AnyView(EmptyView()) }, id: String?, value: Any.Type? }
func _apxWindows(_ n: _ApxPartNode) -> [_ApxWindowPart] { if let w = n as? _ApxWindowPart { return [w] }; return n.children.flatMap(_apxWindows) }

public enum ScenePhase: Comparable, Sendable { case background, inactive, active }
/// The phase of the running app: an object, so that its change concerns the bodies that have read it and not every view.
final class _ApxScenePhase: Observable {
  private let registrar = ObservationRegistrar()
  private var value: ScenePhase
  var now: ScenePhase {
    get { registrar.access(self, keyPath: \.now); return value }
    set { registrar.withMutation(of: self, keyPath: \.now) { value = newValue } }
  }
  init(_ p: ScenePhase) { value = p }
}
extension EnvironmentValues {
  private enum Phase {}
  var phase: _ApxScenePhase? { get { entry(ObjectIdentifier(Phase.self)) as? _ApxScenePhase } set { if let newValue { enter(ObjectIdentifier(Phase.self), newValue) } } }
  public var scenePhase: ScenePhase {
    get { phase?.now ?? .background }
    set { if phase?.now != newValue { phase = _ApxScenePhase(newValue) } }
  }
}

// MARK: Modifiers of scenes

struct _ApxSceneChange<S: Scene, V: Equatable>: Scene {
  typealias Body = Never
  let scene: S, value: V, initial: Bool, action: (V, V) -> Void
  static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxSceneChangePart<V> ?? _ApxSceneChangePart(cx)
    n.context = cx
    if let was = n.value { if was != s.value { cx.host.after(.change) { s.action(was, s.value) } } } else if s.initial { cx.host.after(.change) { s.action(s.value, s.value) } }
    n.value = s.value
    n.children = [S._apxPart(s.scene, n.children.first, cx)]; return n
  }
}
final class _ApxSceneChangePart<V>: _ApxPartNode { var value: V? }
extension Scene {
  @available(iOS 17, *)
  nonisolated public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping (_ oldValue: V, _ newValue: V) -> Void) -> some Scene { _ApxSceneChange(scene: self, value: value, initial: initial, action: action) }
  @available(iOS 17, *)
  nonisolated public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping () -> Void) -> some Scene { _ApxSceneChange(scene: self, value: value, initial: initial, action: { _, _ in action() }) }
  @available(iOS, deprecated: 17.0)
  nonisolated public func onChange<V: Equatable>(of value: V, perform action: @escaping (_ newValue: V) -> Void) -> some Scene { _ApxSceneChange(scene: self, value: value, initial: false, action: { action($1) }) }
}
