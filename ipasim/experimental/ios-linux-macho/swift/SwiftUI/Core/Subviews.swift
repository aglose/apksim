// The views of a view: `Group(subviews:)`, `ForEach(subviews:)`, those of sections, and the values that a view gives its container.
import Foundation

public protocol ContainerValueKey {
  associatedtype Value
  static var defaultValue: Value { get }
}
public struct ContainerValues {
  private var values: [ObjectIdentifier: Any] = [:]
  var node: _ApxNode?
  init(_ n: _ApxNode? = nil) { if let n { self = n.trait(_ApxContainerTrait.self) ?? self; node = n } }
  public subscript<Key: ContainerValueKey>(key: Key.Type) -> Key.Value {
    get { values[ObjectIdentifier(key)].map { $0 as! Key.Value } ?? Key.defaultValue }
    set { values[ObjectIdentifier(key)] = newValue }
  }
  public func tag<V: Hashable>(for type: V.Type) -> V? { if case .tagged(let v)? = node?.trait(TagValueTraitKey<V>.self) { v } else { nil } }
  public func hasTag<V: Hashable>(_ tag: V) -> Bool { self.tag(for: V.self) == tag }
}
enum _ApxContainerTrait: _ViewTraitKey { static var defaultValue: ContainerValues { ContainerValues() } }
struct _ApxContainerModifier: ViewModifier {
  typealias Body = Never
  let write: (inout ContainerValues) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxContainerWrapper>.make(m, c, old, cx, new: { _ApxContainerWrapper($0, $1) }, tune: { $0.write = $1.write })
  }
}
final class _ApxContainerWrapper: _ApxWrapper {
  var write: (inout ContainerValues) -> Void = { _ in }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? {
    guard k == _ApxContainerTrait.self else { return super.trait(k) }
    var v = super.trait(_ApxContainerTrait.self) ?? ContainerValues()
    write(&v); return (v as! K.Value)
  }
}
extension View {
  nonisolated public func containerValue<V>(_ keyPath: WritableKeyPath<ContainerValues, V>, _ value: V) -> some View { modifier(_ApxContainerModifier { $0[keyPath: keyPath] = value }) }
}

public struct Subview: View, Identifiable {
  public typealias Body = Never
  public struct ID: Hashable, @unchecked Sendable { let node: ObjectIdentifier }
  let node: _ApxNode
  public var id: ID { ID(node: ObjectIdentifier(node)) }
  public var containerValues: ContainerValues { ContainerValues(node) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _VariadicView_Children.Element._apxNode(.init(node: v.node), old, cx) }
}
public struct SubviewsCollection: View, RandomAccessCollection {
  public typealias Body = Never
  public typealias SubSequence = SubviewsCollectionSlice
  let nodes: [_ApxNode]
  public var startIndex: Int { 0 }
  public var endIndex: Int { nodes.count }
  public subscript(index: Int) -> Subview { Subview(node: nodes[index]) }
  public subscript(bounds: Range<Int>) -> SubviewsCollectionSlice { SubviewsCollectionSlice(nodes: nodes[bounds]) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _VariadicView_Children._apxNode(.init(nodes: v.nodes), old, cx) }
}
public struct SubviewsCollectionSlice: View, RandomAccessCollection {
  public typealias Body = Never
  let nodes: ArraySlice<_ApxNode>
  public var startIndex: Int { nodes.startIndex }
  public var endIndex: Int { nodes.endIndex }
  public subscript(index: Int) -> Subview { Subview(node: nodes[index]) }
  public subscript(bounds: Range<Int>) -> SubviewsCollectionSlice { SubviewsCollectionSlice(nodes: nodes[bounds]) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _VariadicView_Children._apxNode(.init(nodes: Array(v.nodes)), old, cx) }
}
public struct SectionConfiguration: Identifiable {
  public struct ID: Hashable, @unchecked Sendable { let node: ObjectIdentifier }
  public let id: ID
  public let containerValues: ContainerValues
  public let header: SubviewsCollection, content: SubviewsCollection, footer: SubviewsCollection
  public internal(set) var actions = Actions(nodes: [])
}
/// Views that stand between sections are a section without header and footer, as documented.
public struct SectionCollection: RandomAccessCollection {
  var all: [SectionConfiguration] = []
  public var startIndex: Int { 0 }
  public var endIndex: Int { all.count }
  public subscript(index: Int) -> SectionConfiguration { all[index] }
  init(_ root: _ApxNode) {
    var loose: [_ApxNode] = [], owners: [_ApxNode?] = []
    func flush() {
      guard let f = loose.first else { return }
      all.append(SectionConfiguration(id: .init(node: ObjectIdentifier(f)), containerValues: ContainerValues(), header: .init(nodes: []), content: .init(nodes: loose), footer: .init(nodes: []))); owners.append(nil); loose = []
    }
    func hasSection(_ n: _ApxNode) -> Bool { n is _ApxSectionNode || n.children.contains(where: hasSection) }
    func walk(_ n: _ApxNode) {
      if let a = n as? _ApxSectionActionsNode, let c = n.children.first, hasSection(c) {
        flush()
        let first = all.count
        walk(c); flush()
        for i in first ..< all.count { all[i].actions = SectionConfiguration.Actions(nodes: all[i].actions.nodes + a.actions(of: owners[i], loose: i - first).elements) }
        a.hasAll()
        return
      }
      if n is _ApxSectionNode, n.children.count == 3 {
        flush()
        let p = n.children.map { SubviewsCollection(nodes: $0.elements) }
        all.append(SectionConfiguration(id: .init(node: ObjectIdentifier(n)), containerValues: ContainerValues(n), header: p[0], content: p[1], footer: p[2])); owners.append(n)
      } else if hasSection(n) { n.children.forEach(walk) } else { loose += n.elements }
    }
    walk(root); flush()
  }
}

// MARK: In a Group or a ForEach

struct _ApxSubviewsRoot<Result: View>: _VariadicView_MultiViewRoot {
  let make: (_VariadicView_Children) -> Result
  nonisolated init(_ f: @escaping (_VariadicView_Children) -> Result) { make = f }
  func body(children: _VariadicView_Children) -> Result { make(children) }
}
public struct GroupElementsOfContent<Subviews: View, Content: View>: View {
  public typealias Body = Never
  let subviews: Subviews, content: (SubviewsCollection) -> Content
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let make = v.content
    return _ApxSubviewsRoot<Content>._apxRoot(.init { make(SubviewsCollection(nodes: $0.nodes)) }, v.subviews, old, cx)
  }
}
public struct GroupSectionsOfContent<Sections: View, Content: View>: View {
  public typealias Body = Never
  let sections: Sections, content: (SectionCollection) -> Content
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let make = v.content
    return _ApxSubviewsRoot<Content>._apxRoot(.init { make($0.root.map(SectionCollection.init) ?? SectionCollection(_ApxNode(cx))) }, v.sections, old, cx)
  }
}
extension Group {
  nonisolated public init<Base: View, Result: View>(subviews view: Base, @ViewBuilder transform: @escaping (SubviewsCollection) -> Result) where Content == GroupElementsOfContent<Base, Result> {
    self.init(content: { GroupElementsOfContent(subviews: view, content: transform) })
  }
  nonisolated public init<Base: View, Result: View>(sections view: Base, @ViewBuilder transform: @escaping (SectionCollection) -> Result) where Content == GroupSectionsOfContent<Base, Result> {
    self.init(content: { GroupSectionsOfContent(sections: view, content: transform) })
  }
}

/// A ForEach whose elements are known only once the views of another one are: it shows this in place of its rows.
protocol _ApxLateElements { var _apxShown: AnyView { get } }
public struct ForEachSubviewCollection<Content>: RandomAccessCollection, _ApxLateElements {
  public struct Element: Identifiable { public let id: Subview.ID }
  let shown: AnyView
  var _apxShown: AnyView { shown }
  public var startIndex: Int { 0 }
  public var endIndex: Int { 0 }
  public subscript(index: Int) -> Element { preconditionFailure("ForEachSubviewCollection has no elements before it is shown") }
}
public struct ForEachSectionCollection<Content>: RandomAccessCollection, _ApxLateElements {
  public struct Element: Identifiable { public let id: SectionConfiguration.ID }
  let shown: AnyView
  var _apxShown: AnyView { shown }
  public var startIndex: Int { 0 }
  public var endIndex: Int { 0 }
  public subscript(index: Int) -> Element { preconditionFailure("ForEachSectionCollection has no elements before it is shown") }
}
extension ForEach where Content: View {
  public init<V: View>(subviews view: V, @ViewBuilder content: @escaping (Subview) -> Content) where Data == ForEachSubviewCollection<Content>, ID == Subview.ID {
    let shown = AnyView(Group(subviews: view) { ForEach<SubviewsCollection, Subview.ID, Content>($0, content: content) })
    self.init(data: .init(shown: shown), content: { _ in preconditionFailure() }, id: { $0.id })
  }
  public init<V: View>(sections view: V, @ViewBuilder content: @escaping (SectionConfiguration) -> Content) where Data == ForEachSectionCollection<Content>, ID == SectionConfiguration.ID {
    let shown = AnyView(Group(sections: view) { ForEach<SectionCollection, SectionConfiguration.ID, Content>($0, content: content) })
    self.init(data: .init(shown: shown), content: { _ in preconditionFailure() }, id: { $0.id })
  }
}
