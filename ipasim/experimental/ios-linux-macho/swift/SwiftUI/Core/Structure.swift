// Views that are only structure: nothing here draws or takes room.
import Foundation

@resultBuilder public struct ViewBuilder {
  @inlinable nonisolated public static func buildExpression<Content: View>(_ content: Content) -> Content { content }
  @inlinable nonisolated public static func buildBlock() -> EmptyView { EmptyView() }
  @inlinable nonisolated public static func buildBlock<Content: View>(_ content: Content) -> Content { content }
  @_disfavoredOverload @inlinable nonisolated public static func buildBlock<each Content: View>(_ content: repeat each Content) -> TupleView<(repeat each Content)> { TupleView((repeat each content)) }
  @inlinable nonisolated public static func buildIf<Content: View>(_ content: Content?) -> Content? { content }
  @inlinable nonisolated public static func buildEither<TrueContent: View, FalseContent: View>(first: TrueContent) -> _ConditionalContent<TrueContent, FalseContent> { .init(storage: .trueContent(first)) }
  @inlinable nonisolated public static func buildEither<TrueContent: View, FalseContent: View>(second: FalseContent) -> _ConditionalContent<TrueContent, FalseContent> { .init(storage: .falseContent(second)) }
  @inlinable nonisolated public static func buildLimitedAvailability<Content: View>(_ content: Content) -> AnyView { AnyView(content) }
}

@frozen public struct EmptyView: View {
  public typealias Body = Never
  /// By itself: a view, commands and toolbar content each have one for those without a body.
  public var body: Never { fatalError("EmptyView has no body") }
  @inlinable nonisolated public init() {}
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { let n = old as? _ApxListNode ?? _ApxListNode(cx); n.context = cx; return n }
}

@frozen public struct TupleView<T>: View {
  public typealias Body = Never
  public var value: T
  @inlinable nonisolated public init(_ value: T) { self.value = value }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxListNode ?? _ApxListNode(cx)
    n.context = cx
    n.set(withUnsafeBytes(of: v.value) { b in
      _apxFields(T.self).enumerated().map { i, f in
        guard let t = f.type as? any View.Type else { fatalError("a TupleView of \(T.self), which are not all views") }
        return _apxMake(t, b.baseAddress! + f.offset, i < n.children.count ? n.children[i] : nil, cx)
      }
    })
    return n
  }
}

@frozen public struct _ConditionalContent<TrueContent, FalseContent> {
  @frozen public enum Storage { case trueContent(TrueContent), falseContent(FalseContent) }
  public let storage: Storage
}
final class _ApxBranchNode: _ApxListNode { var first = true }
extension _ConditionalContent: View where TrueContent: View, FalseContent: View {
  public typealias Body = Never
  @usableFromInline nonisolated init(storage: Storage) { self.storage = storage }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxBranchNode ?? _ApxBranchNode(cx), was = n.children.first
    n.context = cx
    switch v.storage {
    case .trueContent(let t): let same = n.first; n.first = true; n.set([TrueContent._apxNode(t, same ? was : nil, cx)])
    case .falseContent(let f): let same = !n.first; n.first = false; n.set([FalseContent._apxNode(f, same ? was : nil, cx)])
    }
    return n
  }
}
extension Optional: View where Wrapped: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxListNode ?? _ApxListNode(cx)
    n.context = cx; n.set(v.map { [Wrapped._apxNode($0, n.children.first, cx)] } ?? [])
    return n
  }
}

@frozen public struct Group<Content> {                                           // LAYOUT: probed
  @usableFromInline var content: Content
}
extension Group: View where Content: View {
  public typealias Body = Never
  @inlinable nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { Content._apxNode(v.content, old, cx) }
}

@frozen public struct AnyView: View {                                            // LAYOUT: probed
  public typealias Body = Never
  let box: _ApxAnyBox
  nonisolated public init<V: View>(_ view: V) { box = (view as? AnyView)?.box ?? _ApxViewBox(view) }
  nonisolated public init<V: View>(erasing view: V) { self.init(view) }
  nonisolated public init?(_fromValue value: Any) {
    guard let v = value as? any View else { return nil }
    self.init(v)
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxAnyNode ?? _ApxAnyNode(cx), same = n.type == v.box.type
    n.context = cx; n.type = v.box.type
    n.set([v.box.node(same ? n.children.first : nil, cx)])
    return n
  }
}
@usableFromInline class _ApxAnyBox {
  var type: Any.Type { fatalError() }
  func node(_ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { fatalError() }
}
final class _ApxViewBox<V: View>: _ApxAnyBox {
  let view: V
  init(_ v: V) { view = v }
  override var type: Any.Type { V.self }
  override func node(_ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { V._apxNode(view, old, cx) }
}
final class _ApxAnyNode: _ApxListNode { var type: Any.Type? }

// MARK: ForEach

public protocol DynamicViewContent: View { associatedtype Data: Collection; var data: Data { get } }
public struct ForEach<Data: RandomAccessCollection, ID: Hashable, Content> {
  public var data: Data
  public var content: (Data.Element) -> Content
  let id: (Data.Element) -> ID
}
extension ForEach {
  /// For the content of charts, which is not a view.
  public func _apxID(_ e: Data.Element) -> ID { id(e) }
  public static func create(_ data: Data, id: KeyPath<Data.Element, ID>, content: @escaping (Data.Element) -> Content) -> ForEach { ForEach(data: data, content: content, id: { $0[keyPath: id] }) }
}
extension ForEach where ID == Data.Element.ID, Data.Element: Identifiable {
  public static func create(_ data: Data, content: @escaping (Data.Element) -> Content) -> ForEach { ForEach(data: data, content: content, id: { $0.id }) }
}
extension ForEach where Data == Range<Int>, ID == Int {
  public static func create(_ data: Range<Int>, content: @escaping (Int) -> Content) -> ForEach { ForEach(data: data, content: content, id: { $0 }) }
}
extension ForEach where Content: View {
  nonisolated public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder content: @escaping (Data.Element) -> Content) { self.init(data: data, content: content, id: { $0[keyPath: id] }) }
}
extension ForEach where ID == Data.Element.ID, Content: View, Data.Element: Identifiable {
  nonisolated public init(_ data: Data, @ViewBuilder content: @escaping (Data.Element) -> Content) { self.init(data: data, content: content, id: { $0.id }) }
}
extension ForEach where Data == Range<Int>, ID == Int, Content: View {
  nonisolated public init(_ data: Range<Int>, @ViewBuilder content: @escaping (Int) -> Content) { self.init(data: data, content: content, id: { $0 }) }
}
extension ForEach where Content: View {
  /// Rows that write to the collection behind a binding: `ForEach($items) { $item in }`.
  @_disfavoredOverload public init<C: MutableCollection & RandomAccessCollection>(_ data: Binding<C>, id: KeyPath<C.Element, ID>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == LazyMapSequence<C.Indices, (C.Index, ID)>, C.Index: Hashable {
    let all = data.wrappedValue
    self.init(data: all.indices.lazy.map { ($0, all[$0][keyPath: id]) }, content: { content(data[$0.0]) }, id: { $0.1 })
  }
  @_disfavoredOverload public init<C: MutableCollection & RandomAccessCollection>(_ data: Binding<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> Content) where Data == LazyMapSequence<C.Indices, (C.Index, ID)>, C.Element: Identifiable, C.Element.ID == ID, C.Index: Hashable {
    self.init(data, id: \.id, content: content)
  }
}
extension ForEach: View where Content: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if let late = v.data as? any _ApxLateElements { return AnyView._apxNode(late._apxShown, old, cx) }
    let n = old as? _ApxForEachNode<Data, ID, Content> ?? _ApxForEachNode(v, cx)
    n.take(v, cx); return n
  }
}
extension ForEach: DynamicViewContent where Content: View {}

/// Makes all rows, or in a container that asks for them (`rowsOnDemand`) those that it has asked for.
/// UNDOCUMENTED: of two elements with the same id only the first is shown, and a gap says so.
final class _ApxForEachNode<Data: RandomAccessCollection, ID: Hashable, Content: View>: _ApxListNode, _ApxRowSource, _ApxNamedRows {
  private var value: ForEach<Data, ID, Content>, all: [(id: ID, at: Data.Index)] = [], made: [ID: _ApxNode] = [:]
  /// What the content of rows that were asked for later has read; that of the others is watched together, as `_apxTracking` does it.
  private var later: [ID: _ApxRun] = [:]
  init(_ v: ForEach<Data, ID, Content>, _ cx: _ApxContext) { value = v; super.init(cx) }
  func take(_ v: ForEach<Data, ID, Content>, _ cx: _ApxContext) {
    value = v; context = cx; isWaiting = false; update()
  }
  /// Runs the content of all rows again. A row that gets the same value is skipped below. The app's closures run first and the nodes are
  /// made then, so that what the bodies of the rows read is theirs alone.
  override func update() {
    rowsVersion += 1
    let rows = _apxTracking(self, contents)
    var next: [ID: _ApxNode] = [:]
    let nodes = rows.map { r in let n = Content._apxNode(r.content, made[r.id], context); next[r.id] = n; return n }
    made = next; later = [:]
    set(nodes)
    if context.rowsOnDemand { sizeChanged() }            // the number of rows may be another
  }
  private func contents() -> [(id: ID, content: Content)] {
    let v = value
    all = []; all.reserveCapacity(v.data.count)
    var seen: Set<ID> = []
    for i in v.data.indices {
      let id = v.id(v.data[i])
      if seen.insert(id).inserted { all.append((id, i)) } else { _apxGap("two elements of a ForEach with the id \(id)") }
    }
    return all.filter { !context.rowsOnDemand || made[$0.id] != nil }.map { ($0.id, v.content(v.data[$0.at])) }
  }
  private(set) var rowsVersion = 0
  var rowCount: Int { all.count }
  func rowID(_ i: Int) -> AnyHashable { AnyHashable(all[i].id) }
  func row(_ i: Int) -> _ApxNode {
    let r = all[i]
    if let n = made[r.id] { return n }
    let run = _ApxRun(self), n = Content._apxNode(run.read { value.content(value.data[r.at]) }, nil, context)
    later[r.id] = run; made[r.id] = n; children.append(n); return n
  }
  func made(_ id: AnyHashable) -> _ApxNode? { (id.base as? ID).flatMap { made[$0] } }
  func name(of row: _ApxNode) -> AnyHashable? { made.first { $0.value === row }.map { AnyHashable($0.key) } }
  func forget(_ i: Int) { later[all[i].id] = nil; if let n = made.removeValue(forKey: all[i].id) { children.removeAll { $0 === n } } }
}

/// What a container with many rows reads instead of `elements`: ForEach and Section answer for theirs. A node with a fixed number of
/// elements is one row each.
public protocol _ApxRowSource: _ApxNode {
  var rowCount: Int { get }
  /// Another number whenever the rows may be others.
  var rowsVersion: Int { get }
  func rowID(_ i: Int) -> AnyHashable
  /// Makes it, or finds the one made before.
  func row(_ i: Int) -> _ApxNode
  /// It has left the screen and is ended. A container that wants to keep a row's state does not call this.
  func forget(_ i: Int)
}

// MARK: Identity and equality

/// `id(_:)`: with another id it is another view, whose state begins anew.
@frozen public struct IDView<Content: View, ID: Hashable>: View {                 // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var content: Content
  @usableFromInline var id: ID
  @inlinable nonisolated public init(_ content: Content, id: ID) { self.content = content; self.id = id }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxIDNode<ID> ?? _ApxIDNode(v.id, cx), same = n.id == v.id
    n.context = cx; n.id = v.id
    n.set([Content._apxNode(v.content, same ? n.children.first : nil, cx)]); return n
  }
}
/// A ScrollViewReader finds a view by it.
public protocol _ApxNamed: _ApxNode { var name: AnyHashable { get } }
final class _ApxIDNode<ID: Hashable>: _ApxListNode, _ApxNamed {
  var id: ID
  init(_ i: ID, _ cx: _ApxContext) { id = i; super.init(cx) }
  var name: AnyHashable { AnyHashable(id) }
}
extension View {
  @inlinable nonisolated public func id<ID: Hashable>(_ id: ID) -> some View { IDView(self, id: id) }
}

/// `equatable()`: its body runs again when `==` says that it is another value, whatever its fields hold.
@frozen public struct EquatableView<Content: View & Equatable>: View {            // LAYOUT: probed
  public typealias Body = Never
  public var content: Content
  @inlinable nonisolated public init(content: Content) { self.content = content }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxEquatableNode<Content> ?? _ApxEquatableNode(cx)
    if let was = n.last, was == v.content, n.context.same(cx) { return n }
    n.last = v.content; n.context = cx; n.only(v.content, cx); return n
  }
}
final class _ApxEquatableNode<Content: View & Equatable>: _ApxNode { var last: Content? }
extension View where Self: Equatable { @inlinable nonisolated public func equatable() -> EquatableView<Self> { EquatableView(content: self) } }

// MARK: Traits: what a view tells the container that it stands in

public protocol _ViewTraitKey { associatedtype Value; static var defaultValue: Value { get } }
@frozen public struct _TraitWritingModifier<Trait: _ViewTraitKey>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public let value: Trait.Value
  @inlinable public init(value: Trait.Value) { self.value = value }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxTraitWrapper<Trait>>.make(m, c, old, cx, new: { _ApxTraitWrapper($0, $1) }, tune: { w, m in if let v = w.value, _apxSame(v, m.value) { return }; w.value = m.value; w.sizeChanged() })
  }
}
/// UNDOCUMENTED: of the same trait set twice the outer one counts.
final class _ApxTraitWrapper<Trait: _ViewTraitKey>: _ApxWrapper {
  var value: Trait.Value?
  override var isSpacer: Bool { inside.isSpacer }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { k == Trait.self ? value as! K.Value? : super.trait(k) }
}
extension View {
  @inlinable nonisolated public func _trait<K: _ViewTraitKey>(_ key: K.Type, _ value: K.Value) -> some View { modifier(_TraitWritingModifier<K>(value: value)) }
  @inlinable nonisolated public func zIndex(_ value: Double) -> some View { _trait(ZIndexTraitKey.self, value) }
}
public struct ZIndexTraitKey: _ViewTraitKey { public static var defaultValue: Double { 0 } }
/// `tag(_:)`: what a Picker, TabView or List selects by.
public struct TagValueTraitKey<V: Hashable>: _ViewTraitKey {
  @frozen public enum Value { case untagged, tagged(V) }
  public static var defaultValue: Value { .untagged }
}
/// A tag, and unless told not to one of its optional too, so that `selection: Binding<Int?>` finds `tag(11)`. Xcode 16 writes the two
/// traits into the app itself, Xcode 26 this (LayoutProbe).
@frozen public struct _TagTraitWritingModifier<Tag: Hashable>: ViewModifier {
  public typealias Body = Never
  public let value: Tag
  public let includeOptional: Bool
  @inlinable public init(value: Tag, includeOptional: Bool) { self.value = value; self.includeOptional = includeOptional }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxTagWrapper<Tag>>.make(m, c, old, cx, new: { _ApxTagWrapper($0, $1) }, tune: { w, m in if w.value == m.value, w.optional == m.includeOptional { return }; w.value = m.value; w.optional = m.includeOptional; w.sizeChanged() })
  }
}
final class _ApxTagWrapper<Tag: Hashable>: _ApxWrapper {
  var value: Tag?, optional = true
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? {
    if k == TagValueTraitKey<Tag>.self, let value { return (TagValueTraitKey<Tag>.Value.tagged(value) as! K.Value) }
    if k == TagValueTraitKey<Tag?>.self, optional, let value { return (TagValueTraitKey<Tag?>.Value.tagged(value) as! K.Value) }
    return super.trait(k)
  }
}
extension View {
  /// What the SDKs before 16 had, and an app that calls it knows the type of the result.
  @_disfavoredOverload @inlinable nonisolated public func tag<V: Hashable>(_ tag: V) -> some View { modifier(_TraitWritingModifier<TagValueTraitKey<V>>(value: .tagged(tag))) }
  nonisolated public func tag<V: Hashable>(_ tag: V, includeOptional: Bool = true) -> some View { modifier(_TagTraitWritingModifier(value: tag, includeOptional: includeOptional)) }
}
