// List and Form: a scroll view whose rows are cells. Lazy.swift has the window, Cell.swift one row, Swipe.swift what is behind it.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct List<SelectionValue: Hashable, Content: View>: View {
  public typealias Body = Never
  var selection: Binding<Set<SelectionValue>>?, one: Binding<SelectionValue?>?, content: Content
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxListViewNode ?? _ApxListViewNode(cx), kind = cx.environment.listKind ?? .insetGrouped
    n.choice = v.choice
    n.show(v.content, _ApxListLook(kind: kind), cx); return n
  }
  private var choice: _ApxListChoice? {
    func value(_ e: _ApxNode, _ s: _ApxSlot) -> SelectionValue? {
      if case .tagged(let v)? = e.trait(TagValueTraitKey<SelectionValue>.self) { return v }
      if let v = _apxRowLinks(e, s).first?.value?.base as? SelectionValue { return v }
      return s.source == nil ? nil : s.id.base as? SelectionValue
    }
    if let selection {
      let now = selection.wrappedValue
      var c = _ApxListChoice(isMany: true, type: ObjectIdentifier(SelectionValue.self), all: { Array(now) }, value: { value($0, $1) }, has: { e, s in value(e, s).map(now.contains) ?? false }, can: { value($0, $1) != nil }) { e, s in
        guard let v = value(e, s) else { return }
        if selection.wrappedValue.contains(v) { selection.wrappedValue.remove(v) } else { selection.wrappedValue.insert(v) }
      }
      c.only = { e, s in if let v = value(e, s) { selection.wrappedValue = [v] } }
      return c
    }
    guard let one else { return nil }
    let now = one.wrappedValue
    return _ApxListChoice(isMany: false, type: ObjectIdentifier(SelectionValue.self), all: { now.map { [$0] } ?? [] }, value: { value($0, $1) }, has: { e, s in now != nil && value(e, s) == now }, can: { value($0, $1) != nil }) { e, s in if let v = value(e, s) { one.wrappedValue = v } }
  }
}
/// What can be selected, without its type.
struct _ApxListChoice {
  /// Of several that could be chosen this one alone.
  var only: ((_ApxNode, _ApxSlot) -> Void)? = nil
  let isMany: Bool, type: ObjectIdentifier, all: () -> [AnyHashable], value: (_ApxNode, _ApxSlot) -> AnyHashable?, has: (_ApxNode, _ApxSlot) -> Bool, can: (_ApxNode, _ApxSlot) -> Bool, tap: (_ApxNode, _ApxSlot) -> Void
}

extension List {
  nonisolated public init(selection: Binding<Set<SelectionValue>>?, @ViewBuilder content: () -> Content) { self.selection = selection; self.content = content() }
  public init(selection: Binding<SelectionValue?>?, @ViewBuilder content: () -> Content) { one = selection; self.content = content() }
  nonisolated public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, selection: Binding<SelectionValue?>?, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, Data.Element.ID, RowContent>, Data.Element: Identifiable { one = selection; content = ForEach(data, content: rowContent) }
  nonisolated public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, selection: Binding<Set<SelectionValue>>?, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, Data.Element.ID, RowContent>, Data.Element: Identifiable { self.selection = selection; content = ForEach(data, content: rowContent) }
  nonisolated public init<Data: RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<SelectionValue?>?, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, ID, RowContent> { one = selection; content = ForEach(data, id: id, content: rowContent) }
  nonisolated public init<Data: RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<Set<SelectionValue>>?, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, ID, RowContent> { self.selection = selection; content = ForEach(data, id: id, content: rowContent) }
}
extension List where SelectionValue == Never {
  public init(@ViewBuilder content: () -> Content) { self.content = content() }
  nonisolated public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, Data.Element.ID, RowContent>, Data.Element: Identifiable { content = ForEach(data, content: rowContent) }
  nonisolated public init<Data: RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, ID, RowContent> { content = ForEach(data, id: id, content: rowContent) }
  nonisolated public init<RowContent: View>(_ data: Range<Int>, @ViewBuilder rowContent: @escaping (Int) -> RowContent) where Content == ForEach<Range<Int>, Int, RowContent> { content = ForEach(data, content: rowContent) }
  /// A binding to a collection is one itself, and the first of these inits takes it.
  @_disfavoredOverload nonisolated public init<Data: MutableCollection & RandomAccessCollection, RowContent: View>(_ data: Binding<Data>, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<LazyMapSequence<Data.Indices, (Data.Index, Data.Element.ID)>, Data.Element.ID, RowContent>, Data.Element: Identifiable, Data.Index: Hashable { content = ForEach(data, content: rowContent) }
}

// MARK: Styles

public protocol ListStyle {
#if !APX_CLIENT
  static var _apxListKind: _ApxListKindBox { get }
#endif
}
/// The kinds, as a public requirement can name them.
public struct _ApxListKindBox { let kind: _ApxListLook.Kind? }
extension ListStyle { public static var _apxListKind: _ApxListKindBox { _apxGap("the list style \(Self.self)"); return _ApxListKindBox(kind: nil) } }
public struct DefaultListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: nil) } }
public struct PlainListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: .plain) } }
public struct GroupedListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: .grouped) } }
public struct InsetListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: .inset) } }
public struct InsetGroupedListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: .insetGrouped) } }
public struct SidebarListStyle: ListStyle { public init() {}; public static var _apxListKind: _ApxListKindBox { _ApxListKindBox(kind: .sidebar) } }
extension ListStyle where Self == DefaultListStyle { @inlinable public static var automatic: DefaultListStyle { DefaultListStyle() } }
extension ListStyle where Self == PlainListStyle { @inlinable public static var plain: PlainListStyle { PlainListStyle() } }
extension ListStyle where Self == GroupedListStyle { @inlinable public static var grouped: GroupedListStyle { GroupedListStyle() } }
extension ListStyle where Self == InsetListStyle { @inlinable public static var inset: InsetListStyle { InsetListStyle() } }
extension ListStyle where Self == InsetGroupedListStyle { @inlinable public static var insetGrouped: InsetGroupedListStyle { InsetGroupedListStyle() } }
extension ListStyle where Self == SidebarListStyle { @inlinable public static var sidebar: SidebarListStyle { SidebarListStyle() } }
extension View { public func listStyle<S: ListStyle>(_ style: S) -> some View { environment(\.listKind, S._apxListKind.kind) } }

// MARK: What rows say

public struct ListRowBackgroundTraitKey: _ViewTraitKey { public static var defaultValue: AnyView? { nil } }
public struct ListRowInsetsTraitKey: _ViewTraitKey { public static var defaultValue: EdgeInsets? { nil } }
public struct ListItemTintTraitKey: _ViewTraitKey { public static var defaultValue: ListItemTint? { nil } }
public struct ListSectionSpacingTraitKey: _ViewTraitKey { public static var defaultValue: ListSectionSpacing? { nil } }
public struct IsMoveDisabledTraitKey: _ViewTraitKey { public static var defaultValue: Bool { false } }
public struct IsDeleteDisabledTraitKey: _ViewTraitKey { public static var defaultValue: Bool { false } }
public struct IsSelectionEnabledTraitKey: _ViewTraitKey { public static var defaultValue: Bool { true } }
public struct OnDeleteTraitKey: _ViewTraitKey { public static var defaultValue: ((IndexSet) -> Void)? { nil } }
public struct OnMoveTraitKey: _ViewTraitKey { public static var defaultValue: ((IndexSet, Int) -> Void)? { nil } }
public struct ListItemTint: Sendable {
  enum Kind { case fixed(Color), preferred(Color), monochrome }
  let kind: Kind
  public static func fixed(_ tint: Color) -> ListItemTint { Self(kind: .fixed(tint)) }
  public static func preferred(_ tint: Color) -> ListItemTint { Self(kind: .preferred(tint)) }
  public static let monochrome = ListItemTint(kind: .monochrome)
}
/// Lines above and below a row: by edge, set by the modifier that is nearest to the row.
struct _ApxSeparators { var top: Visibility?, bottom: Visibility?, topTint: Color?, bottomTint: Color?
  func over(_ o: _ApxSeparators) -> _ApxSeparators { _ApxSeparators(top: top ?? o.top, bottom: bottom ?? o.bottom, topTint: topTint ?? o.topTint, bottomTint: bottomTint ?? o.bottomTint) }
}
enum _ApxSeparatorsKey: _ViewTraitKey { static var defaultValue: _ApxSeparators { .init() } }
enum _ApxSectionSeparatorsKey: _ViewTraitKey { static var defaultValue: _ApxSeparators { .init() } }
final class _ApxSeparatorsWrapper<K: _ViewTraitKey>: _ApxWrapper where K.Value == _ApxSeparators {
  var value = _ApxSeparators()
  override func trait<T: _ViewTraitKey>(_ k: T.Type) -> T.Value? {
    if k != K.self { return super.trait(k) }
    return ((super.trait(K.self) ?? .init()).over(value) as! T.Value)
  }
}
struct _ApxSeparatorsModifier<K: _ViewTraitKey>: ViewModifier where K.Value == _ApxSeparators {
  typealias Body = Never
  let value: _ApxSeparators
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxSeparatorsWrapper<K>>.make(m, c, old, cx, new: { _ApxSeparatorsWrapper($0, $1) }, tune: { w, m in w.value = m.value; w.sizeChanged() })
  }
}
extension View {
  public func listRowBackground<V: View>(_ view: V?) -> some View { _trait(ListRowBackgroundTraitKey.self, view.map { AnyView($0) }) }
  nonisolated public func listRowInsets(_ insets: EdgeInsets?) -> some View { _trait(ListRowInsetsTraitKey.self, insets) }
  public func listRowSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View {
    modifier(_ApxSeparatorsModifier<_ApxSeparatorsKey>(value: _ApxSeparators(top: edges.contains(.top) ? visibility : nil, bottom: edges.contains(.bottom) ? visibility : nil)))
  }
  nonisolated public func listRowSeparatorTint(_ color: Color?, edges: VerticalEdge.Set = .all) -> some View {
    modifier(_ApxSeparatorsModifier<_ApxSeparatorsKey>(value: _ApxSeparators(topTint: edges.contains(.top) ? color : nil, bottomTint: edges.contains(.bottom) ? color : nil)))
  }
  nonisolated public func listSectionSeparator(_ visibility: Visibility, edges: VerticalEdge.Set = .all) -> some View {
    modifier(_ApxSeparatorsModifier<_ApxSectionSeparatorsKey>(value: _ApxSeparators(top: edges.contains(.top) ? visibility : nil, bottom: edges.contains(.bottom) ? visibility : nil)))
  }
  nonisolated public func listSectionSeparatorTint(_ color: Color?, edges: VerticalEdge.Set = .all) -> some View {
    modifier(_ApxSeparatorsModifier<_ApxSectionSeparatorsKey>(value: _ApxSeparators(topTint: edges.contains(.top) ? color : nil, bottomTint: edges.contains(.bottom) ? color : nil)))
  }
  nonisolated public func listItemTint(_ tint: Color?) -> some View { _trait(ListItemTintTraitKey.self, tint.map { .fixed($0) }) }
  nonisolated public func listItemTint(_ tint: ListItemTint?) -> some View { _trait(ListItemTintTraitKey.self, tint) }
  nonisolated public func listRowSpacing(_ spacing: CGFloat?) -> some View { environment(\.listRowSpacing, spacing) }
  /// Around a list it holds for all its sections, on a section for that one.
  nonisolated public func listSectionSpacing(_ spacing: CGFloat) -> some View { listSectionSpacing(.custom(spacing)) }
  nonisolated public func listSectionSpacing(_ spacing: ListSectionSpacing) -> some View { _trait(ListSectionSpacingTraitKey.self, spacing).environment(\.listSectionSpacing, spacing) }
  nonisolated public func deleteDisabled(_ isDisabled: Bool) -> some View { _trait(IsDeleteDisabledTraitKey.self, isDisabled) }
  nonisolated public func moveDisabled(_ isDisabled: Bool) -> some View { _trait(IsMoveDisabledTraitKey.self, isDisabled) }
  nonisolated public func selectionDisabled(_ isDisabled: Bool = true) -> some View { _trait(IsSelectionEnabledTraitKey.self, !isDisabled) }
  nonisolated public func headerProminence(_ prominence: Prominence) -> some View { environment(\.headerProminence, prominence) }
}
extension ModifiedContent: DynamicViewContent where Content: DynamicViewContent, Modifier: ViewModifier {
  public typealias Data = Content.Data
  public var data: Content.Data { content.data }
}
extension DynamicViewContent {
  nonisolated public func onDelete(perform action: ((IndexSet) -> Void)?) -> some DynamicViewContent { modifier(_TraitWritingModifier<OnDeleteTraitKey>(value: action)) }
  public func onMove(perform action: ((IndexSet, Int) -> Void)?) -> some DynamicViewContent { modifier(_TraitWritingModifier<OnMoveTraitKey>(value: action)) }
}
// MARK: The list

final class _ApxListViewNode: _ApxScrollNode {
  private(set) var look = _ApxListLook()
  var choice: _ApxListChoice?
  private var isStale = true
  var rows: _ApxListRows? { children.first as? _ApxListRows }
  override var reachesSides: Bool { true }
  override var alone: _ApxNode? { children.first }
  private var hadChoice = false
  func show<C: View>(_ c: C, _ l: _ApxListLook, _ cx: _ApxContext) {
    context = cx
    // The app takes the selection back: with one column on the screen what it showed goes.
    let has = !(choice?.all().isEmpty ?? true)
    if hadChoice, !has, let f = cx.environment.columnEmptied { cx.host.after(.presentation, f) }
    hadChoice = has
    if l != look { look = l; restyled() }
    let n = rows ?? _ApxListRows(_ApxLazyLook(spacing: 0), cx.inside)
    let e = cx.environment
    let was = n.look
    n.look.spacing = e.listRowSpacing ?? 0
    n.look.pinned = l.kind == .plain || l.kind == .inset ? .sectionHeaders : []
    n.take(c, inside(cx))
    n.give()
    if children.isEmpty { children = [n]; sizeChanged(); n.viewsChanged() }
    if !_apxSame(was, n.look) { n.sizeChanged() }
    setUp(true)
    ui.paint(e.scrollBackground == .hidden ? nil : l.isGrouped ? .systemGroupedBackground : .systemBackground)
    n.dress()
  }
  override func tune(_ e: inout EnvironmentValues) {
    e.listLook = look
    e.linksAreRows = true
    if e.listKind != nil { e.listKind = nil }
    if e.swipeContainer != nil { e.swipeContainer = nil }
    if e.scrollBackground != .automatic { e.scrollBackground = .automatic }
  }
  /// A list takes what it is offered in both directions.
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width ?? 320, height: p.height ?? alone?.size(ProposedViewSize(width: p.width ?? 320, height: nil)).height ?? 0) }
}

final class _ApxListRows: _ApxRowsNode {
  var list: _ApxListViewNode { parent as! _ApxListViewNode }
  private var cells: [ObjectIdentifier: _ApxCellNode] = [:], edges: [ObjectIdentifier: _ApxListEdge] = [:]
  private var style: _ApxListLook { list.look }
  /// The row whose actions are open.
  weak var opened: _ApxCellNode?
  var isEditing: Bool { list.context.environment.editMode?.wrappedValue.isEditing ?? false }

  override func tracks(_ w: CGFloat?) -> [_ApxTrack] { let s = style.side, w = w ?? 320; return [_ApxTrack(at: s, width: max(0, w - 2 * s), alignment: nil)] }
  override func around(_ e: _ApxNode, _ s: _ApxSlot, _ part: _ApxPart) -> _ApxNode {
    let id = ObjectIdentifier(e)
    if part == .row {
      if let c = cells[id], c.inside === e { c.slot = s; return c }
      let c = _ApxCellNode(e, s, context.inside)
      c.parent = self; c.isNew = true; cells[id] = c; return c
    }
    if let c = edges[id], c.inside === e { return c }
    let c = _ApxListEdge(e, context.inside)
    c.parent = self; c.isHeader = part == .header; edges[id] = c; return c
  }
  /// What stands around the rows sees the environment that the list has now, not the one that it was made in.
  func give() { for c in cells.values { c.context = context.inside }; for c in edges.values { c.context = context.inside } }
  override func made(_ all: [Place]) {
    for (id, c) in cells where !c.inside.isAlive { c.end(); cells[id] = nil }
    for (id, c) in edges where !c.inside.isAlive { c.end(); edges[id] = nil }
  }
  override func end() { if isAlive { for c in cells.values { c.end() }; for c in edges.values { c.end() } }; super.end() }

  // MARK: Sections. UNDOCUMENTED: the distances

  private func margins(_ s: _ApxRowSection) -> _ApxEdgeLengths { (s.node?.context ?? context).environment.listSectionMargins }
  override func track(of s: _ApxRowSection, _ w: CGFloat?) -> _ApxTrack? {
    let m = margins(s)
    if m.leading == nil && m.trailing == nil { return nil }
    let from = m.leading ?? style.side
    return _ApxTrack(at: from, width: max(0, (w ?? 320) - from - (m.trailing ?? style.side)), alignment: nil)
  }
  /// The margin at the bottom of the section before, half of the usual distance if it has none.
  private var under: CGFloat?
  private func spacing(_ s: _ApxRowSection) -> CGFloat {
    // Asked for as what it is: what `parts` makes for a slot stays.
    let own = (s.rows.first ?? s.header.first).flatMap { $0.isMade && !$0.wraps.isEmpty ? parts($0, s.rows.isEmpty ? .header : .row).first?.trait(ListSectionSpacingTraitKey.self) : nil }
    return ((own ?? nil) ?? context.environment.listSectionSpacing)?.points ?? (style.isGrouped ? 35 : 0)
  }
  override func gap(before s: _ApxRowSection, isFirst: Bool) -> CGFloat {
    let over = margins(s).top
    if over != nil || !isFirst && under != nil { return (over ?? (isFirst ? 0 : spacing(s) / 2)) + (isFirst ? 0 : under ?? spacing(s) / 2) }
    if !style.isGrouped { return 0 }
    if isFirst { return s.header.isEmpty ? 20 : 12 }
    return s.header.isEmpty ? spacing(s) : max(0, spacing(s) - 17)
  }
  override func gap(after s: _ApxRowSection, isLast: Bool) -> CGFloat {
    under = margins(s).bottom
    return isLast ? under ?? (style.isGrouped ? 20 : 0) : 0
  }
  override func gap(afterHeader s: _ApxRowSection) -> CGFloat { 0 }
  override func gap(beforeFooter s: _ApxRowSection) -> CGFloat { 0 }

  // MARK: Rows

  override func showing(_ s: _ApxRowSection, _ row: Int, _ items: [_ApxNode]) {
    let alone = look.spacing > 0
    for (i, n) in items.enumerated() {
      guard let c = n as? _ApxCellNode else { continue }
      c.dress(self, isFirst: row == 0 && i == 0, isLast: row == s.rows.count - 1 && i == items.count - 1, isAlone: alone)
    }
  }
  private let index = _ApxListIndex()
  override func arranged(_ r: CGRect) { index.update(self, list.ui) }
  override func scrolled() { super.scrolled(); index.place(list.ui, context.environment.layoutDirection == .rightToLeft) }
  /// The selection or the edit mode may be another.
  func dress() { index.update(self, list.ui); for p in shown { (p.node as? _ApxCellNode)?.dress(self) } }

  // MARK: Moving a row

  private var moving: (slot: _ApxSlot, by: CGFloat, to: Int, height: CGFloat)?
  /// The rows of the same ForEach, which is what `onMove` counts.
  private func mates(_ s: _ApxSlot) -> [_ApxSlot] { reader.sections.first { $0.rows.contains { $0 === s } }?.rows.filter { $0.source === s.source } ?? [] }
  override func aside(_ s: _ApxSlot) -> CGFloat {
    guard let m = moving, s.source === m.slot.source else { return 0 }
    if s === m.slot { return m.by }
    let i = s.index, from = m.slot.index
    if i > from && i < m.to { return -m.height }
    if i < from && i >= m.to { return m.height }
    return 0
  }
  func move(_ c: _ApxCellNode, _ by: CGFloat, _ state: UIGestureRecognizer.State) {
    switch state {
    case .began: moving = (c.slot, 0, c.slot.index, c.frame?.height ?? 44); c.ui.superview?.bringSubviewToFront(c.ui); c.isLifted = true
    case .changed:
      guard let m = moving, let at = rect(of: m.slot) else { return }
      let y = at.midY + by
      var to = 0
      for s in mates(m.slot) { if s !== m.slot, let r = rect(of: s), y + (s.index > m.slot.index ? m.height : -m.height) / 2 > r.midY { to = s.index + 1 } }
      if to == m.slot.index + 1 { to = m.slot.index }
      moving!.by = by
      let other = to != m.to
      moving!.to = to
      if other { UIView.animate(withDuration: 0.2) { self.putAgain() } } else { putAgain() }
    case .ended:
      guard let m = moving else { return }
      moving = nil; c.isLifted = false
      let from = m.slot.index
      if m.to != from, m.to != from + 1, let f = c.trait(OnMoveTraitKey.self) ?? nil { withAnimation { f(IndexSet(integer: from), m.to) } }
      UIView.animate(withDuration: 0.2) { self.putAgain() }
    default:
      moving = nil; c.isLifted = false
      UIView.animate(withDuration: 0.2) { self.putAgain() }
    }
  }
}

extension UIView { func paint(_ c: UIColor?) { if backgroundColor != c { backgroundColor = c } } }   // the same one again would be a change of the screen
/// A header or footer.
final class _ApxListEdge: _ApxWrapper {
  private let ui = _ApxView()
  var isHeader = true
  override var view: _ApxView? { ui }
  private var look: _ApxListLook { inside.context.environment.listLook ?? _ApxListLook() }
  /// Within the margins of the section.
  private var insets: EdgeInsets {
    let m = inside.context.environment.listSectionMargins
    var i = (inside.trait(_ApxRowInsetsKey.self) ?? .init()).over((inside.trait(ListRowInsetsTraitKey.self) ?? nil) ?? (isHeader ? look.headerInsets : look.footerInsets))
    if let l = m.leading { i.leading += l - look.side }
    if let t = m.trailing { i.trailing += t - look.side }
    return i
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let i = insets, w = p.width ?? 320, h = inside.size(ProposedViewSize(width: max(0, w - i.leading - i.trailing), height: nil)).height
    return CGSize(width: w, height: h == 0 ? 0 : max(h + i.top + i.bottom, isHeader ? context.environment.defaultMinListHeaderHeight ?? 0 : 0))
  }
  override func arrange(_ r: CGRect) {
    setFrame(ui, r)
    let i = insets, rtl = context.environment.layoutDirection == .rightToLeft, p = ProposedViewSize(width: max(0, r.width - i.leading - i.trailing), height: nil), z = inside.size(p)
    // A fixed-width header or footer can ask for the whole list width. Share
    // the overflow between its two margins instead of shifting it off the edge.
    let leading = i.leading - max(0, z.width - (p.width ?? 0)) / 2
    inside.place(CGRect(x: rtl ? r.width - leading - z.width : leading, y: isHeader ? r.height - i.bottom - z.height : i.top, width: z.width, height: z.height), p)
    // One that stays in sight has rows going by behind it.
    ui.paint(isHeader && !look.isGrouped && context.environment.scrollBackground != .hidden ? .systemBackground : nil)
  }
}

// MARK: Form

public struct Form<Content: View>: View {
  public typealias Body = Never
  var content: Content
  public init(@ViewBuilder content: () -> Content) { self.content = content() }
  /// UNDOCUMENTED: on iPhone it is an inset grouped list, whatever `listStyle` around it says of others... but for `listStyle` itself, which works on it too.
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if let s = cx.environment.formStyling {
      let n = old as? _ApxFormNode ?? _ApxFormNode(cx)
      n.show(FormStyleConfiguration(content: .init(_apx: AnyView(v.content))), s, cx); return n
    }
    return _apxForm(v.content, old, cx)
  }
}
private func _apxForm<C: View>(_ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
  let n = old as? _ApxListViewNode ?? _ApxListViewNode(cx)
  n.choice = nil
  n.show(c, _ApxListLook(kind: cx.environment.listKind ?? .insetGrouped, isForm: true), cx); return n
}
/// A form in a style of the app's.
private final class _ApxFormNode: _ApxNode {
  private var configuration: FormStyleConfiguration?, styling: ((FormStyleConfiguration, _ApxNode) -> AnyView)?
  func show(_ c: FormStyleConfiguration, _ s: _ApxFormStyling, _ cx: _ApxContext) { context = cx; configuration = c; styling = s.body; update() }
  override func update() {
    guard let c = configuration, let styling else { return }
    var e = context.environment
    e.formStyling = nil
    var inner = context
    inner.environment = e
    only(_apxTracking(self) { styling(c, self) }, inner)
  }
}
final class _ApxFormStyling { let body: (FormStyleConfiguration, _ApxNode) -> AnyView; init(_ f: @escaping (FormStyleConfiguration, _ApxNode) -> AnyView) { body = f } }
extension EnvironmentValues { private enum Form_ {}; var formStyling: _ApxFormStyling? { get { self[_ApxKey(Form_.self, nil)] } set { self[_ApxKey(Form_.self, nil)] = newValue } } }
public struct FormStyleConfiguration {
  public struct Content: View { public typealias Body = Never; let _apx: AnyView; public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v._apx, old, cx) } }
  public let content: Content
}
/// What the two styles that iPhone has are made of.
struct _ApxPlainForm: View { let content: FormStyleConfiguration.Content; typealias Body = Never
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _apxForm(v.content, old, cx) }
}
public struct AutomaticFormStyle: FormStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxPlainForm(content: configuration.content) } }
public struct GroupedFormStyle: FormStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxPlainForm(content: configuration.content) } }
/// UNDOCUMENTED on iPhone: a column that does not scroll.
public struct ColumnsFormStyle: FormStyle { public init() {}; public func makeBody(configuration: Configuration) -> some View { VStack(alignment: .leading) { configuration.content } } }
extension FormStyle where Self == AutomaticFormStyle { public static var automatic: AutomaticFormStyle { AutomaticFormStyle() } }
extension FormStyle where Self == GroupedFormStyle { public static var grouped: GroupedFormStyle { GroupedFormStyle() } }
extension FormStyle where Self == ColumnsFormStyle { public static var columns: ColumnsFormStyle { ColumnsFormStyle() } }
private struct _ApxFormStyleModifier<S: FormStyle>: ViewModifier {
  typealias Body = Never
  let style: S
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEnvironmentNode.make(m, c, old, cx) { e in
      if S.self == AutomaticFormStyle.self || S.self == GroupedFormStyle.self { e.formStyling = nil; return }
      e.formStyling = _ApxFormStyling { c, n in var s = m.style; _apxAttachProperties(of: &s, n); return AnyView(s.makeBody(configuration: c)) }
    }
  }
}
extension View { public func formStyle<S: FormStyle>(_ style: S) -> some View { modifier(_ApxFormStyleModifier(style: style)) } }

// MARK: Edit mode

/// Around the content of a hosting view: the edit mode that an EditButton and the lists there share, where nothing around it has one.
struct _ApxEditRoot<Content: View>: View {
  typealias Body = Never
  let content: Content
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxEditNode<Content> ?? _ApxEditNode(v.content, cx)
    n.content = v.content; n.context = cx; n.update(); return n
  }
}
private final class _ApxEditNode<Content: View>: _ApxNode {
  var content: Content
  private let mode = _ApxEditBox()
  private var from: _ApxEnvironmentEntry?, was: EditMode?, inner: EnvironmentValues?
  init(_ c: Content, _ cx: _ApxContext) { content = c; super.init(cx); mode.changed = { [weak self] in self?.invalidate($0) } }
  override func update() {
    var cx = context
    if cx.environment.editMode == nil {
      if inner == nil || from !== cx.environment.head || was != mode.value {
        var e = cx.environment
        e.editMode = Binding(get: { [mode] in mode.value }, set: { [mode] v, t in mode.set(v, t) })
        inner = e; from = cx.environment.head; was = mode.value
      }
      cx.environment = inner!
    }
    only(content, cx)
  }
}
private final class _ApxEditBox { var value = EditMode.inactive, changed: (Transaction) -> Void = { _ in }; func set(_ v: EditMode, _ t: Transaction) { if v != value { value = v; changed(t) } } }

extension MutableCollection {
  /// The elements at `source` go before the one that is at `destination` now.
  public mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
    var rest: [Element] = [], moved: [Element] = [], at = 0
    for (i, e) in enumerated() { if source.contains(i) { moved.append(e) } else { rest.append(e); if i < destination { at += 1 } } }
    rest.insert(contentsOf: moved, at: at)
    var i = startIndex
    for e in rest { self[i] = e; formIndex(after: &i) }
  }
}
extension RangeReplaceableCollection where Self: MutableCollection {
  public mutating func remove(atOffsets offsets: IndexSet) {
    var out = Self()
    for (i, e) in enumerated() where !offsets.contains(i) { out.append(e) }
    self = out
  }
}
#endif
