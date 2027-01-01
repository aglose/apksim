// View and ViewModifier, and how the engine enters one. DESIGN.md, sections 3.2 and 4.
// Our own requirements stand behind `#if !APX_CLIENT`: Xcode's module does not have them, so the module file that test apps are
// compiled against does not either: there `_apxNode` is a function of the extension, and an app cannot name it. Each has exactly one
// default, in the extension of the very protocol: an app's type always gets it.
import Foundation

@MainActor @preconcurrency public protocol View {
  associatedtype Body: View
  @ViewBuilder var body: Body { get }
  // Apple's names. An app's witness table lists them, so they have to exist; nothing here calls them.
  nonisolated static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs
  nonisolated static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs
  nonisolated static func _viewListCount(inputs: _ViewListCountInputs) -> Int?
#if !APX_CLIENT
  /// Ours, and the only way in. Makes a node, or brings `old` to a new value and returns it.
  nonisolated static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode
#endif
}
extension View {
  nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { _apxNotRun("_makeView") }
  nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { _apxNotRun("_makeViewList") }
  nonisolated public static func _viewListCount(inputs: _ViewListCountInputs) -> Int? { nil }
  nonisolated public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if Body.self == Never.self { return _ApxFamilies.node(v, old, cx) }        // a representable of the app, not a view with a body
    if let n = old as? _ApxBodyNode<Self> { n.take(v, cx); return n }
    let n = _ApxBodyNode(v, cx); n.update(); return n
  }
}
/// Only an app that implements one of Apple's hidden requirements itself and calls the default from it comes here.
func _apxNotRun(_ what: String) -> Never { fatalError("SwiftUI's \(what) is not what this SwiftUI runs") }

extension Never: View {}
extension Never { public var body: Never { fatalError("Never has no body") } }
extension View where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }

// The engine of Apple's that these belong to is not here: they are types without a use.
public struct _GraphValue<Value> { var a = 0; public subscript<U>(keyPath: KeyPath<Value, U>) -> _GraphValue<U> { _GraphValue<U>() } }
public struct _Graph { var a = 0 }
public struct _GraphInputs { var a = 0 }
public struct _ViewInputs { var a = 0 }
public struct _ViewOutputs { var a = 0 }
public struct _ViewListInputs { var a = 0 }
public struct _ViewListOutputs { var a = 0 }
public struct _ViewListCountInputs { var a = 0 }
public struct _SceneInputs { var a = 0 }
public struct _SceneOutputs { var a = 0 }

/// The kinds of view without a body that an app can declare itself. Shapes are not one: `Shape.body` is a `_ShapeView`.
public enum _ApxFamilies {
  public typealias Make = (Any, _ApxNode?, _ApxContext) -> _ApxNode
  nonisolated(unsafe) private static var known: [ObjectIdentifier: Make] = [:]   // the cast searches all conformances, so once for a type
  static func node<V: View>(_ v: V, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let id = ObjectIdentifier(V.self)
    if let m = known[id] { return m(v, old, cx) }
    for k in _apxFamilyList { if let m = k(V.self) { known[id] = m; return m(v, old, cx) } }
    _apxGap("a view without a body, \(V.self)")
    known[id] = { _, old, cx in old ?? _ApxNode(cx) }
    return _ApxNode(cx)
  }
}

/// A view with a body.
public final class _ApxBodyNode<V: View>: _ApxNode {
  /// As the parent gave it. Properties are attached to a copy: an attached @Environment holds a value and no key any more.
  var value: V
  /// The same on its way there: an `Animatable` view whose change is animated.
  private var now: V
  init(_ v: V, _ cx: _ApxContext) { value = v; now = v; super.init(cx) }
  func take(_ v: V, _ cx: _ApxContext) {
    if context.same(cx) && _apxSame(value, v) { return }     // nothing below can have changed by this either; `EquatableView` is what asks for `==`
    let was = value
    value = v; context = cx; isWaiting = false
    if !_apxAnimate(self, _ApxRunKey.value, from: was, to: v, { [unowned self] v in now = v; update() }) { now = v; update() }
  }
  public override func update() {
    var v = now
    _apxCount(.bodies)
    only(_apxTracking(self) { _apxAttachProperties(of: &v, self); return v.body }, context)
  }
}
func _apxMake<V: View>(_ t: V.Type, _ at: UnsafeRawPointer, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
  V._apxNode(at.assumingMemoryBound(to: V.self).pointee, old, cx)
}

// MARK: Modifiers

@MainActor @preconcurrency public protocol ViewModifier {
  associatedtype Body: View
  @ViewBuilder func body(content: Content) -> Body
  typealias Content = _ViewModifier_Content<Self>
  nonisolated static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs
  nonisolated static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs
  nonisolated static func _viewListCount(inputs: _ViewListCountInputs, body: (_ViewListCountInputs) -> Int?) -> Int?
#if !APX_CLIENT
  nonisolated static func _apxNode<C: View>(_ m: Self, _ content: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode
#endif
}
extension ViewModifier where Body == Never { public func body(content: Content) -> Never { fatalError("\(Self.self) has no body") } }
extension ViewModifier {
  nonisolated public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping (_Graph, _ViewInputs) -> _ViewOutputs) -> _ViewOutputs { _apxNotRun("_makeView") }
  nonisolated public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping (_Graph, _ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs { _apxNotRun("_makeViewList") }
  nonisolated public static func _viewListCount(inputs: _ViewListCountInputs, body: (_ViewListCountInputs) -> Int?) -> Int? { nil }
  nonisolated public static func _apxNode<C: View>(_ m: Self, _ content: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if Body.self == Never.self {
#if canImport(UIKit)
      if let e = m as? any GeometryEffect { return _ApxEffect.node(of: e, content, old, cx) }
#endif
      _apxGap("a modifier without a body, \(Self.self)"); return C._apxNode(content, old, cx)
    }
    let c = _ViewModifier_Content<Self>(content)
    if let n = old as? _ApxModifierNode<Self> { n.take(m, c, cx); return n }
    let n = _ApxModifierNode(m, c, cx); n.update(); return n
  }
}

/// The place in a modifier's body where the content goes. Equal to the last one when the content is.
public struct _ViewModifier_Content<Modifier: ViewModifier>: View {
  public typealias Body = Never
  let box: Box
  final class Box {
    let make: (_ApxNode?, _ApxContext) -> _ApxNode, same: (Box) -> Bool, value: Any
    init<C: View>(_ c: C) {
      value = c
      make = { C._apxNode(c, $0, $1) }
      same = { ($0.value as? C).map { _apxSame($0, c) } ?? false }
    }
  }
  init<C: View>(_ c: C) { box = Box(c) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { v.box.make(old, cx) }
}
final class _ApxModifierNode<M: ViewModifier>: _ApxNode {
  var value: M, content: _ViewModifier_Content<M>
  private var now: M
  init(_ m: M, _ c: _ViewModifier_Content<M>, _ cx: _ApxContext) { value = m; now = m; content = c; super.init(cx) }
  func take(_ m: M, _ c: _ViewModifier_Content<M>, _ cx: _ApxContext) {
    let same = content.box.same(c.box)
    if same && context.same(cx) && _apxSame(value, m) { return }
    if !same { content = c }
    let was = value
    value = m; context = cx; isWaiting = false
    if !_apxAnimate(self, _ApxRunKey.value, from: was, to: m, { [unowned self] m in now = m; update() }) { now = m; update() }
  }
  override func update() {
    var m = now
    _apxCount(.bodies)
    only(_apxTracking(self) { _apxAttachProperties(of: &m, self); return m.body(content: content) }, context)
  }
}

@frozen public struct ModifiedContent<Content, Modifier> {
  public var content: Content
  public var modifier: Modifier
  @inlinable public init(content: Content, modifier: Modifier) { self.content = content; self.modifier = modifier }
}
extension ModifiedContent: Equatable where Content: Equatable, Modifier: Equatable {}
extension ModifiedContent: View where Content: View, Modifier: ViewModifier {
  public typealias Body = Never
  nonisolated public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { Modifier._apxNode(v.modifier, v.content, old, cx) }
}
/// Two modifiers as one: `a.concat(b)`.
extension ModifiedContent: ViewModifier where Content: ViewModifier, Modifier: ViewModifier {
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    Modifier._apxNode(m.modifier, ModifiedContent<C, Content>(content: c, modifier: m.content), old, cx)
  }
}
@frozen public struct EmptyModifier: ViewModifier {
  public static let identity = EmptyModifier()
  public typealias Body = Never
  @inlinable public init() {}
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { C._apxNode(c, old, cx) }
}
extension View {
  @inlinable nonisolated public func modifier<T>(_ modifier: T) -> ModifiedContent<Self, T> { ModifiedContent(content: self, modifier: modifier) }
}
extension ViewModifier {
  @inlinable nonisolated public func concat<T>(_ modifier: T) -> ModifiedContent<Self, T> { ModifiedContent(content: self, modifier: modifier) }
}
