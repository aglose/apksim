// Toolbars: a tree of items of the app's, each a view in a bar. DESIGN.md, sections 4 and 5.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public protocol ToolbarContent {
  associatedtype Body: ToolbarContent
  @ToolbarContentBuilder @MainActor(unsafe) var body: Body { get }
  static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs
  static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList)
#if !APX_CLIENT
  static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode
#endif
}
extension ToolbarContent {
  public static func _makeToolbar(content: _GraphValue<Self>, inputs: _ToolbarInputs) -> _ToolbarOutputs { _apxNotRun("ToolbarContent._makeToolbar") }
  public static func _makeContent(content: _GraphValue<Self>, inputs: _GraphInputs, resolved: inout _ToolbarItemList) {}
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxToolbarPart<Self> ?? _ApxToolbarPart(s, cx)
    n.context = cx; n.slots.context = cx; n.value = s
    if Body.self == Never.self { _apxGap("the toolbar content \(Self.self)"); return n }
    n.run = { [unowned n] in
      var s = n.value
      n.set([Body._apxPartOfToolbar(_apxTracking(n.slots) { _apxAttachProperties(of: &s, n.slots); return s.body }, n.children.first, n.context)])
    }
    n.run()
    n.changed = { [weak n] in n?.run(); n?.context.host.schedule(looking: true) }   // its slots can wait in the host's queue when it is gone
    return n
  }
}
extension ToolbarContent where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
extension Never: ToolbarContent {}
public protocol CustomizableToolbarContent: ToolbarContent where Body: CustomizableToolbarContent {}
extension Never: CustomizableToolbarContent {}

final class _ApxToolbarPart<C>: _ApxPartNode { var value: C, run: () -> Void = {}; init(_ v: C, _ cx: _ApxContext) { value = v; super.init(cx) } }
extension _ApxPartNode {
  func set(_ new: [_ApxPartNode]) { let was = children; children = new; for c in was where !new.contains(where: { $0 === c }) { c.end() } }
  var bars: [_ApxBarEntry] { (self as? _ApxBarPart).map { [$0.entry] } ?? children.flatMap(\.bars) }
}
/// Several parts by their place. `type`: another one there begins anew.
final class _ApxPartList: _ApxPartNode { var first: Bool? }

// MARK: What stands in a toolbar

public struct ToolbarItem<ID, Content: View>: ToolbarContent {
  public typealias Body = Never
  public let id: ID
  let placement: ToolbarItemPlacement, content: Content, isShown: Bool
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _ApxBarPart.make(s.placement, AnyView(s.content), old, cx) }
}
extension ToolbarItem where ID == () {
  nonisolated public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) { id = (); self.placement = placement; self.content = content(); isShown = true }
}
extension ToolbarItem: CustomizableToolbarContent where ID == String {
  /// UNDOCUMENTED: a phone has no way to customize a toolbar, and shows the items that are not hidden at first.
  nonisolated public init(id: String, placement: ToolbarItemPlacement = .automatic, showsByDefault: Bool = true, @ViewBuilder content: () -> Content) { self.id = id; self.placement = placement; self.content = content(); isShown = showsByDefault }
}
extension ToolbarItem: Identifiable where ID: Hashable {}
public struct ToolbarItemGroup<Content: View>: ToolbarContent {
  public typealias Body = Never
  let placement: ToolbarItemPlacement, content: Content
  nonisolated public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) { self.placement = placement; self.content = content() }
  nonisolated public init<C: View, L: View>(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> C, @ViewBuilder label: () -> L) where Content == LabeledToolbarItemGroupContent<C, L> {
    self.placement = placement; self.content = LabeledToolbarItemGroupContent(content: content(), label: label())
  }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _ApxBarPart.make(s.placement, AnyView(s.content), old, cx) }
}
/// Where there is room for the content a phone shows it, and never the label.
public struct LabeledToolbarItemGroupContent<Content: View, Label: View>: View { let content: Content, label: Label; public var body: some View { content } }
/// The title of the page, which opens the menu. Without content: what is there without it, Rename.
public struct ToolbarTitleMenu<Content: View>: CustomizableToolbarContent {
  public typealias Body = Never
  let content: Content
  nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
  nonisolated public init() where Content == EmptyView { content = EmptyView() }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _ApxBarPart.make(ToolbarItemPlacement(_apx: _ApxToken("titleMenu")), AnyView(s.content), old, cx) }
}
/// What always stands in the menu that takes in what the bar has no room for: here that of `.secondaryAction`.
public struct ToolbarOverflowMenu<Content: View>: ToolbarContent {
  public typealias Body = Never
  let content: Content
  nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _ApxBarPart.make(.secondaryAction, AnyView(s.content), old, cx) }
}
/// Which items go into the overflow menu first when the bar is full. The bar here gives each its room and moves none.
public struct ToolbarItemVisibilityPriority: Hashable, Sendable {
  let level: Int
  public static let automatic = ToolbarItemVisibilityPriority(level: 0), low = ToolbarItemVisibilityPriority(level: -100), high = ToolbarItemVisibilityPriority(level: 100)
  init(level: Int) { self.level = level }
  public init(higherThan other: ToolbarItemVisibilityPriority) { level = other.level + 1 }
  public init(lowerThan other: ToolbarItemVisibilityPriority) { level = other.level - 1 }
}
/// For a device that has a bar at its side. All bars here are horizontal, and an item of any kind can stand there.
public struct ToolbarItemAxisBehavior: Hashable, Sendable {
  let n: Int
  public static let automatic = ToolbarItemAxisBehavior(n: 0), horizontalOnly = ToolbarItemAxisBehavior(n: 1), verticalPreferred = ToolbarItemAxisBehavior(n: 2)
}
extension EnvironmentValues { public var toolbarVerticalEdge: HorizontalEdge? { nil } }
public struct ToolbarSpacer: CustomizableToolbarContent {
  public typealias Body = Never
  let sizing: SpacerSizing, placement: ToolbarItemPlacement
  public init(_ sizing: SpacerSizing = .flexible, placement: ToolbarItemPlacement = .automatic) { self.sizing = sizing; self.placement = placement }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    _ApxBarPart.make(s.placement, s.sizing._apx == SpacerSizing.fixed._apx ? AnyView(Color.clear.frame(width: 8, height: 1)) : AnyView(Spacer()), old, cx)
  }
}
public struct TupleToolbarContent<T>: ToolbarContent, CustomizableToolbarContent {
  public typealias Body = Never
  let value: T
  public init(_ value: T) { self.value = value }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _apxToolbarParts(s.value, old, cx) }
}
func _apxToolbarParts<T>(_ v: T, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
  let n = old as? _ApxPartList ?? _ApxPartList(cx)
  func one<C: ToolbarContent>(_: C.Type, _ p: UnsafeRawPointer, _ old: _ApxPartNode?) -> _ApxPartNode { C._apxPartOfToolbar(p.assumingMemoryBound(to: C.self).pointee, old, cx) }
  n.context = cx
  n.set(withUnsafeBytes(of: v) { b in
    _apxFields(T.self).enumerated().map { i, f in
      guard let t = f.type as? any ToolbarContent.Type else { fatalError("a toolbar of \(T.self), which are not all toolbar content") }
      return one(t, b.baseAddress! + f.offset, i < n.children.count ? n.children[i] : nil)
    }
  })
  return n
}
@frozen public struct LimitedAvailabilityToolbarContent: ToolbarContent, CustomizableToolbarContent {       // LAYOUT: guess
  public typealias Body = Never
  @usableFromInline final class Storage { let content: any ToolbarContent; init(_ c: any ToolbarContent) { content = c } }
  @usableFromInline var storage: Storage
  public init<T: ToolbarContent>(erasing content: T) { storage = Storage(content) }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    func one<C: ToolbarContent>(_ c: C) -> _ApxPartNode { C._apxPartOfToolbar(c, old, cx) }
    return one(s.storage.content)
  }
}
extension Group: ToolbarContent where Content: ToolbarContent {
  public init(@ToolbarContentBuilder content: () -> Content) { self.init(_apx: content()) }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { Content._apxPartOfToolbar(s.content, old, cx) }
}
/// For the content of maps too, which is not a view.
extension Group { public init(_apx c: Content) { content = c }; public var _apxContent: Content { content } }
extension Group: CustomizableToolbarContent where Content: CustomizableToolbarContent {}
extension Optional: ToolbarContent where Wrapped: ToolbarContent {
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxPartList ?? _ApxPartList(cx)
    n.context = cx; n.set(s.map { [Wrapped._apxPartOfToolbar($0, n.children.first, cx)] } ?? []); return n
  }
}
extension Optional: CustomizableToolbarContent where Wrapped: CustomizableToolbarContent {}
extension _ConditionalContent: ToolbarContent where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxPartList ?? _ApxPartList(cx), was = n.children.first
    n.context = cx
    switch s.storage {
    case .trueContent(let t): let same = n.first == true; n.first = true; n.set([TrueContent._apxPartOfToolbar(t, same ? was : nil, cx)])
    case .falseContent(let f): let same = n.first == false; n.first = false; n.set([FalseContent._apxPartOfToolbar(f, same ? was : nil, cx)])
    }
    return n
  }
}
extension _ConditionalContent: CustomizableToolbarContent where TrueContent: CustomizableToolbarContent, FalseContent: CustomizableToolbarContent {}

extension ToolbarContentBuilder {
  public static func buildBlock<C: ToolbarContent>(_ content: C) -> some ToolbarContent { content }
  public static func buildIf<C: ToolbarContent>(_ content: C?) -> C? { content }
  public static func buildEither<T: ToolbarContent, F: ToolbarContent>(first: T) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .trueContent(first)) }
  public static func buildEither<T: ToolbarContent, F: ToolbarContent>(second: F) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .falseContent(second)) }
}
extension ToolbarContentBuilder {
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent>(_ c0: C0, _ c1: C1) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent, C8: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7, c8)) }
  public static func buildBlock<C0: ToolbarContent, C1: ToolbarContent, C2: ToolbarContent, C3: ToolbarContent, C4: ToolbarContent, C5: ToolbarContent, C6: ToolbarContent, C7: ToolbarContent, C8: ToolbarContent, C9: ToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> some ToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7, c8, c9)) }
}
extension ToolbarContentBuilder {
  /// Of items that all have a name: what `toolbar(id:)` takes.
  public static func buildBlock<C: CustomizableToolbarContent>(_ content: C) -> some CustomizableToolbarContent { content }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent>(_ c0: C0, _ c1: C1) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent, C8: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7, c8)) }
  public static func buildBlock<C0: CustomizableToolbarContent, C1: CustomizableToolbarContent, C2: CustomizableToolbarContent, C3: CustomizableToolbarContent, C4: CustomizableToolbarContent, C5: CustomizableToolbarContent, C6: CustomizableToolbarContent, C7: CustomizableToolbarContent, C8: CustomizableToolbarContent, C9: CustomizableToolbarContent>(_ c0: C0, _ c1: C1, _ c2: C2, _ c3: C3, _ c4: C4, _ c5: C5, _ c6: C6, _ c7: C7, _ c8: C8, _ c9: C9) -> some CustomizableToolbarContent { _ApxToolbarTuple(content: (c0, c1, c2, c3, c4, c5, c6, c7, c8, c9)) }
}
/// Several toolbar items, as one of more than one parameter gives them.
struct _ApxToolbarTuple<T>: CustomizableToolbarContent {
  typealias Body = Never
  let content: T
  static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { _apxToolbarParts(s.content, old, cx) }
}
extension ToolbarContent {
  /// UNDOCUMENTED: the bars here have no glass, so there is nothing to hide.
  public func sharedBackgroundVisibility(_ visibility: Visibility) -> some ToolbarContent { self }
  public func visibilityPriority(_ priority: ToolbarItemVisibilityPriority) -> some ToolbarContent { self }
  nonisolated public func axisBehavior(_ behavior: ToolbarItemAxisBehavior) -> some ToolbarContent { self }
  nonisolated public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID) -> some ToolbarContent { _ApxSourceItems(content: self, name: _ApxZoomName(id: AnyHashable(id), namespace: namespace)) }
}
extension CustomizableToolbarContent {
  nonisolated public func sharedBackgroundVisibility(_ visibility: Visibility) -> some CustomizableToolbarContent { self }
  public func visibilityPriority(_ priority: ToolbarItemVisibilityPriority) -> some CustomizableToolbarContent { self }
  nonisolated public func axisBehavior(_ behavior: ToolbarItemAxisBehavior) -> some CustomizableToolbarContent { self }
  nonisolated public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID) -> some CustomizableToolbarContent { _ApxSourceItems(content: self, name: _ApxZoomName(id: AnyHashable(id), namespace: namespace)) }
}
/// Items that a page can grow out of: the first of them is the one.
struct _ApxSourceItems<T: ToolbarContent>: CustomizableToolbarContent {
  typealias Body = Never
  let content: T, name: _ApxZoomName
  static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxSourcePart ?? _ApxSourcePart(cx)
    n.context = cx
    n.set([T._apxPartOfToolbar(s.content, n.children.first, cx)])
    n.take(s.name); return n
  }
}
final class _ApxSourcePart: _ApxPartNode {
  private weak var view: UIView?
  private var name: _ApxZoomName?
  func take(_ n: _ApxZoomName?) {
    let v = n == nil ? nil : bars.first?.view
    if v === view && n == name { return }
    if let view, let name { _ApxZoomSources.remove(view, name) }
    view = v; name = n
    if let v, let n { _ApxZoomSources.add(v, n) }
  }
  override func end() { take(nil); super.end() }
}

// MARK: Modifiers

enum _ApxToolbarKey: PreferenceKey {
  static var defaultValue: [_ApxBarEntry] { [] }
  static func reduce(value: inout [_ApxBarEntry], nextValue: () -> [_ApxBarEntry]) { value += nextValue() }
}
struct _ApxToolbarModifier<T: ToolbarContent>: ViewModifier {
  typealias Body = Never
  let content: T
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxToolbarNode ?? _ApxToolbarNode(cx)
    n.context = cx
    n.only(c, cx)
    let was = n.part
    n.part = T._apxPartOfToolbar(m.content, was, cx)
    if let was, was !== n.part { was.end() }
    cx.host.schedule(looking: true); return n
  }
}
final class _ApxToolbarNode: _ApxNode {
  var part: _ApxPartNode?
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? {
    if k != _ApxToolbarKey.self { return super.preference(k) }
    return ((super.preference(_ApxToolbarKey.self) ?? []) + (part?.bars ?? []) as! K.Value)
  }
  override var trees: [_ApxHost] { (part?.bars ?? []).map(\.view.host) }
  override func end() { if isAlive { part?.end(); part = nil }; super.end() }
}
extension View {
  nonisolated public func toolbar<C: ToolbarContent>(@ToolbarContentBuilder content: () -> C) -> some View { modifier(_ApxToolbarModifier(content: content())) }
  @_disfavoredOverload nonisolated public func toolbar<C: View>(@ViewBuilder content: () -> C) -> some View { modifier(_ApxToolbarModifier(content: ToolbarItemGroup { content() })) }
  nonisolated public func toolbar<C: CustomizableToolbarContent>(id: String, @ToolbarContentBuilder content: () -> C) -> some View { modifier(_ApxToolbarModifier(content: content())) }
  nonisolated public func toolbarTitleMenu<C: View>(@ViewBuilder content: () -> C) -> some View { modifier(_ApxToolbarModifier(content: ToolbarTitleMenu(content: content))) }
  nonisolated public func toolbarOverflowMenu<C: View>(@ViewBuilder content: () -> C) -> some View { modifier(_ApxToolbarModifier(content: ToolbarOverflowMenu(content: content))) }
  nonisolated public func navigationBarItems<L: View, T: View>(leading: L, trailing: T) -> some View {
    modifier(_ApxToolbarModifier(content: _ApxToolbarTuple(content: (ToolbarItem(placement: .navigationBarLeading) { leading }, ToolbarItem(placement: .navigationBarTrailing) { trailing }))))
  }
  nonisolated public func navigationBarItems<L: View>(leading: L) -> some View { modifier(_ApxToolbarModifier(content: ToolbarItem(placement: .navigationBarLeading) { leading })) }
  nonisolated public func navigationBarItems<T: View>(trailing: T) -> some View { modifier(_ApxToolbarModifier(content: ToolbarItem(placement: .navigationBarTrailing) { trailing })) }
}

// MARK: Items in bars

/// One item or group: its views in a tree of their own, which stands in the bar.
final class _ApxBarEntry {
  let view: _ApxBarView
  private(set) var placement = "", content = AnyView(EmptyView()), node: _ApxNode
  private var from: _ApxEnvironmentEntry?, inner: EnvironmentValues?
  private lazy var own = UIBarButtonItem(customView: view)
  /// It stands for the button of the sidebar, wherever the app wants that.
  var isSidebarToggle = false
  /// It has the field of a search, or would have it if no other item did.
  enum Search { case seat, spare }
  var search: Search?
  var item: UIBarButtonItem { isSidebarToggle ? (view.host.controller as? UIViewController)?.splitViewController?.displayModeButtonItem ?? own : own }
  /// The row that it stands in shows it again.
  var changed: (() -> Void)?
  init(_ n: _ApxNode) { node = n; view = _ApxBarView(rootView: AnyView(EmptyView())); view.setUp(n) }

  func show(_ p: String, _ c: AnyView, _ cx: _ApxContext) {
    placement = p; content = c
    if inner == nil || from !== cx.environment.head {
      var e = cx.environment
      e.isInBar = true; e.font = p == "confirmationAction" ? .headline : .body; e.imageScale = .large
      // In the menu under the title it is the title that a RenameButton changes, unless the app says otherwise.
      if p == "titleMenu", e.rename == nil { e.rename = RenameAction { [weak c = cx.host.controller as? UIViewController] in c?.navigationController?.rename(nil) } }
      from = cx.environment.head; inner = e
    }
    view.host.controller = cx.host.controller
    // The items of the bar at the bottom are one row there, which has the spacers among them.
    if placement != "bottomBar" && placement != "status" && placement != "keyboard" { view.show(AnyView(_ApxBarRow(content: c)), inner!) } else { changed?() }
  }
  var environment: EnvironmentValues { inner! }
}
struct _ApxBarRow: View { let content: AnyView; var body: some View { HStack(spacing: 16) { content }.fixedSize() } }
final class _ApxBarPart: _ApxPartNode {
  private(set) lazy var entry = _ApxBarEntry(slots)
  static func make(_ p: ToolbarItemPlacement, _ v: AnyView, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxBarPart ?? _ApxBarPart(cx)
    n.context = cx; n.slots.context = cx
    n.entry.show(p._apx.name, v, cx); return n
  }
  override func end() { entry.view.host.end(); super.end() }
}
/// A view of ours in a bar, as large as its content. A touch close to it is one on it: bars are for fingers.
final class _ApxBarView: _UIHostingView<AnyView> {
  required init(rootView: AnyView) { super.init(rootView: rootView); keepsToSafeArea = false }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  /// The width that it gets from outside, as the row at the bottom does.
  var width: CGFloat? { didSet { if width != oldValue { fit() } } }
  func setUp(_ n: _ApxNode) { host.owner = n; host.updated = { [weak self] in self?.fit() } }
  func show(_ v: AnyView, _ e: EnvironmentValues) {
    if given.head !== e.head { given = e }
    rootView = v
    fit()
  }
  private var fitted: CGSize?
  private func fit() {
    var s = sizeThatFits(CGSize(width: width ?? .infinity, height: 44))
    if width == nil { s = sizeThatFits(.zero) == s ? s : host.sizeThatFits(.unspecified) } else { s = CGSize(width: width!, height: max(s.height, 44)) }
    if bounds.size != s { bounds.size = s }                     // the bar may have made it smaller since, and is not asked again for the same
    if s == fitted { return }
    fitted = s
    superview?.setNeedsLayout(); superview?.superview?.setNeedsLayout()
  }
  override var intrinsicContentSize: CGSize { fitted ?? bounds.size }
  override func point(inside p: CGPoint, with event: UIEvent?) -> Bool { bounds.insetBy(dx: min(0, (bounds.width - 44) / 2) - 4, dy: min(0, (bounds.height - 44) / 2)).contains(p) }
  override func hitTest(_ p: CGPoint, with event: UIEvent?) -> UIView? {
    guard let v = super.hitTest(p, with: event) else { return nil }
    if v !== self { return v }
    var all: [UIControl] = []
    func look(_ v: UIView) { for s in v.subviews where !s.isHidden { if let c = s as? UIControl { if c.isEnabled { all.append(c) } } else { look(s) } } }
    look(self)
    func distance(_ c: UIControl) -> CGFloat { let r = c.convert(c.bounds, to: self); return hypot(max(r.minX - p.x, 0, p.x - r.maxX), max(r.minY - p.y, 0, p.y - r.maxY)) }
    return all.min { distance($0) < distance($1) } ?? v
  }
}

/// Puts the items of a page where a phone has them.
func _apxShow(_ all: [_ApxBarEntry], in c: UIViewController, _ e: EnvironmentValues) {
  var leading: [UIBarButtonItem] = [], trailing: [UIBarButtonItem] = [], bottom: [_ApxBarEntry] = [], keyboard: [_ApxBarEntry] = [], more: [_ApxBarEntry] = [], title: UIView?, titleMenu: _ApxBarEntry?, under: UIView?, underLarge: UIView?
  if let back = (c.navigationController as? _ApxNavigationController)?.back, c.navigationController?.viewControllers.first === c {
    let b = UIBarButtonItem(image: UIImage(systemName: "chevron.backward"), primaryAction: UIAction { _ in back() })
    b.accessibilityLabel = "Back"; leading.append(b)
  }
  for i in all {
    switch i.placement {
    case "cancellationAction", "navigation", "navigationBarLeading", "topBarLeading": leading.append(i.item)
    case "principal", "title", "largeTitle": title = i.view
    case "titleMenu": titleMenu = titleMenu ?? i
    case "bottomBar", "status": bottom.append(i)
    case "keyboard": keyboard.append(i)
    case "secondaryAction": more.append(i)
    case "subtitle": under = i.view
    case "largeSubtitle": underLarge = i.view
    default: trailing.append(i.item)                     // UNDOCUMENTED: what is automatic is on the trailing side
    }
  }
  func menu(_ of: [_ApxBarEntry]) -> UIMenu { UIMenu(title: "", children: [UIDeferredMenuElement.uncached { done in done(of.flatMap { e in e.view.host.root.map { _ApxMenuTree.elements($0) } ?? [] }) }]) }
  if !more.isEmpty {
    let b = UIBarButtonItem(title: nil, image: UIImage(systemName: "ellipsis.circle"), primaryAction: nil, menu: menu(more))
    b.accessibilityLabel = "More"; trailing.append(b)
  }
  let item = c.navigationItem
  if let titleMenu {
    item.titleMenuProvider = { [weak titleMenu] suggested in let own = titleMenu?.view.host.root.map { _ApxMenuTree.elements($0) } ?? []; return UIMenu(children: own.isEmpty ? suggested : own) }
  } else if item.titleMenuProvider != nil { item.titleMenuProvider = nil }
  item.leftItemsSupplementBackButton = true
  item.leftBarButtonItems = leading
  item.rightBarButtonItems = trailing.reversed()
  item.titleView = title
  if item.subtitleView !== under { item.subtitleView = under }
  if item.largeSubtitleView !== underLarge { item.largeSubtitleView = underLarge }
  let row = bottom.isEmpty ? nil : _ApxRowOfBar.of(c, 0, bottom)
  c.setToolbarItems(row.map { [UIBarButtonItem(customView: $0)] }, animated: false)
  _ApxKeyboardBar.of(c)?.row = keyboard.isEmpty ? nil : _ApxRowOfBar.of(c, 1, keyboard)
}
/// The items at the bottom, or over the keyboard: one row over the whole width. UNDOCUMENTED: what does not fill it is in the middle.
enum _ApxRowOfBar {
  static func of(_ c: UIViewController, _ kind: Int, _ all: [_ApxBarEntry]) -> _ApxBarView {
    let v = _ApxBarView(rootView: AnyView(EmptyView()))
    v.setUp(all[0].node)
    v.host.controller = c
    v.width = (c.viewIfLoaded?.bounds.width).flatMap { $0 > 0 ? $0 - 32 : nil } ?? UIScreen.main.bounds.width - 32
    struct Weak { weak var it: _ApxBarEntry? }
    let entries = all.map(Weak.init)                           // each entry keeps this closure
    let show = { [weak v] in let all = entries.compactMap(\.it); if let v, let first = all.first { v.show(AnyView(_ApxRowContent(all: all.map(\.content))), first.environment) } }
    for i in all { i.changed = show }
    show()
    return v
  }
}
struct _ApxRowContent: View {
  let all: [AnyView]
  var body: some View { HStack(spacing: 16) { ForEach(Array(all.indices), id: \.self) { all[$0] } }.frame(maxWidth: .infinity) }
}
/// Gives the fields of a page a bar over the keyboard. A field of the app's own (UIKit in SwiftUI) that brings something for that place keeps it.
final class _ApxKeyboardBar {
  private final class Bar: UIToolbar {}
  nonisolated(unsafe) private static var key: UInt8 = 0
  private weak var page: UIViewController?
  private let bar = Bar(frame: CGRect(x: 0, y: 0, width: 320, height: 44))
  private var watch: [NSObjectProtocol] = []
  var row: _ApxBarView? { didSet { bar.items = row.map { [UIBarButtonItem(customView: $0)] } } }
  static func of(_ c: UIViewController) -> _ApxKeyboardBar? {
    if let b = objc_getAssociatedObject(c, &key) as? _ApxKeyboardBar { return b }
    let b = _ApxKeyboardBar(c)
    objc_setAssociatedObject(c, &key, b, .OBJC_ASSOCIATION_RETAIN_NONATOMIC); return b
  }
  private init(_ c: UIViewController) {
    page = c
    for n in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
      watch.append(NotificationCenter.default.addObserver(forName: n, object: nil, queue: nil) { [weak self] in self?.began($0.object as? UIView) })
    }
  }
  deinit { for w in watch { NotificationCenter.default.removeObserver(w) } }
  private func began(_ v: UIView?) {
    guard let v, let own = page?.viewIfLoaded, v.isDescendant(of: own) else { return }
    let new = row == nil ? nil : bar, old = v.inputAccessoryView
    if old === new || old != nil && !(old is Bar) && !(new != nil && old is _ApxFormatBar) || new == nil && old !== bar { return }
    bar.frame.size.width = own.bounds.width
    if let f = v as? UITextField { f.inputAccessoryView = new } else if let t = v as? UITextView { t.inputAccessoryView = new }
    v.reloadInputViews()
  }
}

/// A label in a bar: its icon, with the title for those who cannot see it.
struct _ApxBarLabel<Title: View, Icon: View>: View {
  let title: Title, icon: Icon
  @Environment(\.isInBar) private var isInBar
  var body: some View { if isInBar { _ApxIconOnly(title: title, icon: icon) } else { _ApxIconAndTitle(icon: icon, title: title) } }
}
struct _ApxIconOnly<Title: View, Icon: View>: View {
  typealias Body = Never
  let title: Title, icon: Icon
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxIconNode ?? _ApxIconNode(cx), was = n.children
    n.context = cx
    n.children = [Icon._apxNode(v.icon, was.first, cx), Title._apxNode(v.title, was.last, cx)]
    if was.isEmpty { n.sizeChanged(); n.viewsChanged() }
    n.name(); return n
  }
}
final class _ApxIconNode: _ApxNode {
  override var elements: [_ApxNode] { let i = children.first?.elements ?? []; return i.isEmpty ? children.last?.elements ?? [] : i }
  override var drawn: [_ApxNode] { let i = children.first?.elements ?? []; return i.isEmpty ? [children[1]] : [children[0]] }
  func name() {
    guard let v = children.first?.elements.first?.view, let t = children.last.map(_apxTitle), !t.isEmpty else { return }
    v.isAccessibilityElement = true; v.accessibilityLabel = t
  }
}

// MARK: Names

public struct ToolbarItemPlacement: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension ToolbarItemPlacement {
  public static var primaryAction: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("primaryAction")) }
  public static var topBarLeading: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("topBarLeading")) }
  public static var topBarTrailing: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("topBarTrailing")) }
  /// Never moved into the overflow menu, as no item is here.
  public static var topBarPinnedTrailing: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("topBarPinnedTrailing")) }
  public static var secondaryAction: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("secondaryAction")) }
  public static var destructiveAction: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("destructiveAction")) }
  public static var cancellationAction: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("cancellationAction")) }
  public static var confirmationAction: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("confirmationAction")) }
  public static var navigationBarLeading: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("navigationBarLeading")) }
  public static var navigationBarTrailing: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("navigationBarTrailing")) }
  public static var keyboard: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("keyboard")) }
  public static var automatic: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("automatic")) }
  public static var bottomBar: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("bottomBar")) }
  public static var principal: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("principal")) }
  public static var title: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("title")) }
  public static var largeTitle: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("largeTitle")) }
  public static var subtitle: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("subtitle")) }
  public static var largeSubtitle: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("largeSubtitle")) }
  public static var navigation: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("navigation")) }
  public static var status: ToolbarItemPlacement { ToolbarItemPlacement(_apx: _ApxToken("status")) }
}
public struct SpacerSizing: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension SpacerSizing {
  public static var fixed: SpacerSizing { SpacerSizing(_apx: _ApxToken("fixed")) }
  public static var flexible: SpacerSizing { SpacerSizing(_apx: _ApxToken("flexible")) }
}
#endif
