// `_VariadicView`: a root that gets its children as a collection. The stacks of apps hold one, so its name and layout count.
import Foundation

public protocol _VariadicView_Root {}
@MainActor @preconcurrency public protocol _VariadicView_ViewRoot: _VariadicView_Root {
  associatedtype Body: View
  @ViewBuilder func body(children: _VariadicView_Children) -> Body
#if !APX_CLIENT
  /// Ours: by default from `body(children:)`; a layout lays its content out.
  nonisolated static func _apxRoot<C: View>(_ r: Self, _ content: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode
#endif
}
/// The two kinds that apps write themselves: the body is one view, or the views of the container around it.
public protocol _VariadicView_UnaryViewRoot: _VariadicView_ViewRoot {}
public protocol _VariadicView_MultiViewRoot: _VariadicView_ViewRoot {}
extension _VariadicView_ViewRoot where Body == Never { public func body(children: _VariadicView.Children) -> Never { fatalError("\(Self.self) has no body") } }
extension _VariadicView_ViewRoot {
  nonisolated public static func _apxRoot<C: View>(_ r: Self, _ content: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxVariadicNode<Self> ?? _ApxVariadicNode(r, cx)
    n.root = r; n.context = cx
    n.take(content); return n
  }
}

public enum _VariadicView {
  public typealias Root = _VariadicView_Root
  public typealias ViewRoot = _VariadicView_ViewRoot
  @frozen public struct Tree<Root: _VariadicView_Root, Content> {                // LAYOUT: probed
    public var root: Root
    public var content: Content
    @inlinable public init(root: Root, content: Content) { self.root = root; self.content = content }
    @inlinable public init(_ root: Root, @ViewBuilder content: () -> Content) { self.root = root; self.content = content() }
  }
  public typealias Children = _VariadicView_Children
}
/// The elements of the content, each a view that can be put somewhere in the body.
public struct _VariadicView_Children: View, RandomAccessCollection {
  public typealias Body = Never
  let nodes: [_ApxNode]
  var root: _ApxNode?                    // of all of the content, which may have sections
  public struct Element: View, Identifiable {
    public typealias Body = Never
    let node: _ApxNode
    public var id: AnyHashable { AnyHashable(ObjectIdentifier(node)) }
    public func id<ID: Hashable>(as type: ID.Type = ID.self) -> ID? { _apxName(of: node)?.base as? ID }
    public subscript<Trait: _ViewTraitKey>(key: Trait.Type) -> Trait.Value { get { node.trait(key) ?? Trait.defaultValue } set { _apxGap("writing a trait of _VariadicView.Children") } }
    public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
      if let n = old as? _ApxGuestNode, n.inside === v.node { return n }
      return _ApxGuestNode(v.node, cx)
    }
  }
  public var startIndex: Int { 0 }
  public var endIndex: Int { nodes.count }
  public subscript(index: Int) -> Element { Element(node: nodes[index]) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { ForEach<_VariadicView_Children, AnyHashable, Element>._apxNode(ForEach(v) { $0 }, old, cx) }
}
extension _VariadicView.Tree: View where Root: _VariadicView_ViewRoot, Content: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { Root._apxRoot(v.root, v.content, old, cx) }
}
private func _apxName(of n: _ApxNode) -> AnyHashable? {
  var p: _ApxNode? = n
  while let x = p { if let i = x as? _ApxNamed { return i.name }; p = x.parent; if p is _ApxHolder { return nil } }
  return nil
}

/// Keeps the content's nodes, which the body then shows in places of its own.
private class _ApxHolder: _ApxNode {}
final class _ApxVariadicNode<R: _VariadicView_ViewRoot>: _ApxNode {
  var root: R
  private let holder: _ApxHolder
  init(_ r: R, _ cx: _ApxContext) { root = r; holder = _ApxHolder(cx); super.init(cx); holder.parent = self }
  func take<C: View>(_ c: C) { holder.context = context.inside; holder.only(c, context.inside); update() }
  override func dropped() { if !isWaiting && !isMaking { invalidate() } }       // the content may have other elements
  private var isMaking = false
  override func update() {
    isMaking = true; defer { isMaking = false }
    let children = _VariadicView.Children(nodes: holder.elements, root: holder)
    only(_apxTracking(self) { root.body(children: children) }, context)
  }
  override func end() { holder.end(); super.end() }
}
/// A node that lives elsewhere, shown here.
final class _ApxGuestNode: _ApxWrapper {
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? { orLater(inside.preference(k)) }       // what comes there does not tell this place
}

/// The `Root` of a Layout, which has no body: it lays the content out.
@frozen public struct _LayoutRoot<L: Layout>: _VariadicView_UnaryViewRoot {        // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var layout: L
  @inlinable init(_ layout: L) { self.layout = layout }
  nonisolated public static func _apxRoot<C: View>(_ r: Self, _ content: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(r.layout, content, old, cx) }
}
