// What a container with many rows works with: the content as sections of slots, made when they are asked for, and the lines that they stand in.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A place in the content: a row of a ForEach, or a view that the content names itself. It keeps its size while it is out of sight.
final class _ApxSlot {
  let source: _ApxRowSource?, wraps: [_ApxRowWrapper]
  var index: Int, id: AnyHashable
  /// Rows that it is in, the outermost first: how many wrappers were around their ForEach, and which row of it that is.
  var around: [(wraps: Int, index: Int)] = []
  /// Its row in the ForEach that a modifier is around, which can be one further out.
  func index(in wrapper: _ApxNode?) -> Int {
    guard let at = wraps.lastIndex(where: { $0 === wrapper }) else { return index }
    return around.first { $0.wraps >= wraps.count - at }?.index ?? index
  }
  /// The node that was made for it: all below belongs to this slot.
  private(set) var node: _ApxNode?
  private var items: [_ApxNode] = []
  /// Which reading of the elements this is.
  private(set) var stamp = -1
  /// How much it took along the axis, when it was measured last.
  var extent: CGFloat?
  /// nil: nobody has decided yet. Its views and its `onAppear` follow it.
  private var isShown: Bool?
  init(_ s: _ApxRowSource, _ i: Int, _ d: AnyHashable, _ w: [_ApxRowWrapper]) { source = s; index = i; id = d; wraps = w }
  init(_ n: _ApxNode, _ w: [_ApxRowWrapper]) { source = nil; index = 0; id = AnyHashable(ObjectIdentifier(n)); node = n; wraps = w }

  func make() -> _ApxNode {
    if let node, node.isAlive { return node }
    let n = source!.row(index)
    node = n; stamp = -1; isShown = true                       // a new view appears by itself
    return n
  }
  /// Its elements, each in the wrappers that modifiers around the ForEach make, and in what the container puts around it.
  func elements(_ now: Int, _ around: (_ApxNode, _ApxSlot) -> _ApxNode) -> [_ApxNode] {
    let n = make()
    if stamp == now { return items }
    stamp = now
    items = n.elements.map { e in around(wraps.reduce(e) { $1.wrap($0) }, self) }
    return items
  }
  var isMade: Bool { node?.isAlive ?? false }
  /// The view, the ForEach or a modifier around it that it was made of went.
  var isGone: Bool { wraps.contains { !$0.isAlive } || !(source?.isAlive ?? isMade) }
  /// Elements of before the change `now` are asked for anew when they are used again: until then it keeps none that went.
  func tidy(_ now: Int) { if stamp != now { items = [] }; if !isMade { node = nil } }
  func show(_ on: Bool) {
    guard on != isShown, let node, node.isAlive else { return }
    isShown = on; node.isHidden = !on
    (node as? _ApxAppearanceNode)?.isShown = on
    (node as? _ApxTaskNode)?.isShown = on
    _ApxAppearanceNode.show(on, below: node)
  }
}

final class _ApxRowSection {
  /// nil: rows that stand in no Section.
  private(set) weak var node: _ApxSectionNode?
  let wraps: [_ApxRowWrapper]
  var header: [_ApxSlot] = [], footer: [_ApxSlot] = [], rows: [_ApxSlot] = []
  /// Where it is along the axis: with its header and footer, and the header's own place.
  var start: CGFloat = 0, end: CGFloat = 0, headerExtent: CGFloat = 0, footerExtent: CGFloat = 0
  init(_ n: _ApxSectionNode?, _ w: [_ApxRowWrapper]) { node = n; wraps = w }
}

/// Reads the nodes of a content that was made with `rowsOnDemand`, and keeps the slots of what is still there.
final class _ApxRowReader {
  private(set) var sections: [_ApxRowSection] = []
  /// The source is kept: another one could stand at its address, and would have its rows.
  private struct Known { let source: _ApxRowSource, version: Int, wraps: [ObjectIdentifier]; let slots: [_ApxSlot] }
  private var sources: [ObjectIdentifier: Known] = [:], views: [ObjectIdentifier: _ApxSlot] = [:]
  private var nextSources: [ObjectIdentifier: Known] = [:], nextViews: [ObjectIdentifier: _ApxSlot] = [:]
  /// Those whose rows are sections, or have rows of their own.
  private var open: Set<ObjectIdentifier> = []
  /// Did the last reading find other rows than the one before?
  private(set) var isChanged = true
  private var isCut = false
  /// Headers and footers have no rows: a container that does not know sections takes them as rows.
  func read(_ content: [_ApxNode]) {
    names = [:]; pending = []
    sections = []; isIn = false; nextSources = [:]; nextViews = [:]; isChanged = isCut; isCut = false
    for n in content { read(n, []) }
    if nextViews.count != views.count { isChanged = true }
    sources = nextSources; views = nextViews; nextSources = [:]; nextViews = [:]
    open = open.filter { sources[$0] != nil }
  }
  /// Of rows that are out of sight, and of a container that is: it does not keep what went until they are seen again.
  func tidy(_ now: Int) {
    names = [:]
    for (k, s) in sources { if s.source.isAlive { for r in s.slots { r.tidy(now) } } else { sources[k] = nil; isCut = true } }
    for (k, s) in views { if s.isGone { views[k] = nil; isCut = true } else { s.tidy(now) } }
    for s in sections {
      s.header.removeAll(where: \.isGone); s.footer.removeAll(where: \.isGone); s.rows.removeAll(where: \.isGone)
    }
  }
  private var isIn = false
  /// Names that stand around several rows, or around the wrappers of one: each belongs to the first row inside.
  private var names: [AnyHashable: _ApxSlot] = [:], pending: [AnyHashable] = []
  private func first(_ s: _ApxSlot?) { if let s, !pending.isEmpty { for n in pending where names[n] == nil { names[n] = s }; pending = [] } }
  private var last: _ApxRowSection {
    if !isIn { sections.append(_ApxRowSection(nil, [])); isIn = true }
    return sections[sections.count - 1]
  }
  private var levels: [(wraps: Int, index: Int)] = []
  private func slot(_ n: _ApxNode, _ w: [_ApxRowWrapper]) -> _ApxSlot {
    let id = ObjectIdentifier(n)
    let s: _ApxSlot
    if let old = views[id], old.wraps.count == w.count, zip(old.wraps, w).allSatisfy({ $0 === $1 }) { s = old } else { s = _ApxSlot(n, w); isChanged = true }
    s.around = levels
    nextViews[id] = s; return s
  }
  private func read(_ n: _ApxNode, _ w: [_ApxRowWrapper]) {
    let around = pending.count
    defer { if pending.count > around { pending.removeSubrange(around...) } }
    var top = n                                                // a chain of nodes with one child each belongs to the row that it ends in
    while true {
      if let i = top as? _ApxNamed { pending.append(i.name) }
      if let s = top as? _ApxSectionNode { return section(s, w) }
      if let a = top as? _ApxSectionActionsNode {
        acting.append(Around(node: a, wraps: w)); read(a.children[0], w)
        if acting.last!.hasLoose || !acting.last!.hasSections { readActions(acting.count - 1) }
        acting.removeLast(); a.hasAll()
        return
      }
      if let s = top as? _ApxRowSource { return rows(s, w) }
      if let e = top as? _ApxRowWrapper, !isAlone(top) { for c in top.children { read(c, [e] + w) }; return }
      if top.children.count != 1 || top.elements.first === top { break }
      top = top.children[0]
    }
    if top.children.isEmpty || (top.elements.count == 1 && top.elements[0] === top) {
      if !n.elements.isEmpty { let s = slot(n, w); first(s); add([s]) }
    } else { for c in top.children { read(c, w) } }
  }
  /// One view, whatever is around it: its slot begins at the outermost modifier, whose `onAppear` or `task` goes with the row.
  private func isAlone(_ n: _ApxNode) -> Bool {
    if n is _ApxSectionNode || n is _ApxSectionActionsNode || n is _ApxRowSource { return false }
    if n.children.isEmpty || !(n is _ApxRowWrapper) && n.elements.first === n { return true }
    return n.children.count == 1 && isAlone(n.children[0])
  }
  /// The `sectionActions` around what is being read, the outermost first, up to the section that it is in.
  private struct Around { let node: _ApxSectionActionsNode, wraps: [_ApxRowWrapper]; var hasLoose = false, hasSections = false, runs = 0 }
  private var acting: [Around] = []
  private func add(_ s: [_ApxSlot]) {
    if s.isEmpty { return }
    last.rows.append(contentsOf: s)
    for i in acting.indices { acting[i].hasLoose = true }
  }
  /// Those of views without a section of their own: after them.
  private func readActions(_ i: Int) {
    let a = acting[i]; acting[i].hasLoose = false; acting[i].runs += 1
    readActions([a], nil)
  }
  /// UNDOCUMENTED: a section among the actions is one more, without these.
  private func readActions(_ all: [Around], _ s: _ApxNode?) {
    let was = acting; acting = []
    for a in all.reversed() { read(a.node.actions(of: s, loose: a.runs), a.wraps) }
    acting = was
  }
  private func section(_ s: _ApxSectionNode, _ w: [_ApxRowWrapper]) {
    for i in acting.indices.reversed() where acting[i].hasLoose { readActions(i) }
    for i in acting.indices { acting[i].hasSections = true }
    let made = _ApxRowSection(s, w), outside = acting
    sections.append(made); isIn = true
    made.header = plain(s.children[0], w); first(made.header.first)
    if s.showsRows { acting = []; read(s.children[1], w); readActions(outside, s); acting = outside }
    made.footer = plain(s.children[2], w)
    isIn = false
  }
  private func plain(_ n: _ApxNode, _ w: [_ApxRowWrapper]) -> [_ApxSlot] { n.elements.isEmpty ? [] : [slot(n, w)] }

  private func rows(_ s: _ApxRowSource, _ w: [_ApxRowWrapper]) {
    let id = ObjectIdentifier(s), known = sources[id]
    let wraps = w.map { ObjectIdentifier($0) }
    let slots: [_ApxSlot]
    if let known, known.version == s.rowsVersion, known.wraps == wraps { slots = known.slots } else {
      isChanged = true
      var old: [AnyHashable: _ApxSlot] = [:]
      if let known, known.wraps == wraps { for o in known.slots { old[o.id] = o } }
      slots = (0 ..< s.rowCount).map { i in
        let id = s.rowID(i)
        if let o = old[id] { o.index = i; return o }
        return _ApxSlot(s, i, id, w)
      }
    }
    nextSources[id] = Known(source: s, version: s.rowsVersion, wraps: wraps, slots: slots)
    // The first row tells what the rows are: a section each, more rows, or a row.
    if !open.contains(id), let first = slots.first, isStructure(first.make()) { open.insert(id) }
    for s in slots { s.around = levels }
    if open.contains(id) { for r in slots { levels.append((w.count, r.index)); read(r.make(), w); levels.removeLast() } } else { first(slots.first); add(slots) }
  }
  private func isStructure(_ n: _ApxNode) -> Bool {
    if n is _ApxSectionNode || n is _ApxSectionActionsNode || n is _ApxRowSource { return true }
    if n.elements.first === n { return false }
    return n.children.contains(where: isStructure)
  }
  /// A row that was made later, or has changed since, turned out to be more than one: the next reading opens its ForEach.
  func opens(_ s: _ApxSlot) -> Bool {
    guard let source = s.source, let n = s.node, !open.contains(ObjectIdentifier(source)), isStructure(n) else { return false }
    open.insert(ObjectIdentifier(source)); return true
  }
  func slot(named id: AnyHashable) -> _ApxSlot? {
    for s in sections {
      for r in s.header + s.rows + s.footer {
        if r.source != nil && r.id == id { return r }
        if r.isMade, _apxNamed(r.node!, id) { return r }
      }
    }
    return names[id]
  }
}
/// Is this node, or one in it that is no other container's, called so?
func _apxNamed(_ n: _ApxNode, _ id: AnyHashable) -> Bool {
  if let i = n as? _ApxNamed, i.name == id { return true }
  return n.children.contains { _apxNamed($0, id) }
}

// MARK: Section

public struct Section<Parent, Content, Footer> {
  var header: Parent, content: Content, footer: Footer, isExpanded: Binding<Bool>?
}
/// Its header, rows and footer one after the other, except in a container that knows sections.
final class _ApxSectionNode: _ApxNode {
  private var from: _ApxEnvironmentEntry?, dressed: EnvironmentValues?
  /// The context of header and footer: in a List they have a look of their own.
  func edge(_ cx: _ApxContext) -> _ApxContext {
    var c = cx.inside
    guard cx.rowsOnDemand, let look = cx.environment.listLook else { return c }
    if dressed == nil || from !== cx.environment.head {
      var e = cx.environment
      look.dress(&e)
      from = cx.environment.head; dressed = e
    }
    c.environment = dressed!; return c
  }
  var isExpanded: Binding<Bool>?, showsRows = true
}
extension Section: View where Parent: View, Content: View, Footer: View {
  public typealias Body = Never
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSectionNode ?? _ApxSectionNode(cx), was = n.children
    let shown = n.showsRows
    n.context = cx; n.isExpanded = v.isExpanded; n.showsRows = v.isExpanded?.wrappedValue ?? true
    let now = [Parent._apxNode(v.header, was.isEmpty ? nil : was[0], n.edge(cx)), Content._apxNode(v.content, was.isEmpty ? nil : was[1], cx),
               Footer._apxNode(v.footer, was.isEmpty ? nil : was[2], n.edge(cx))]
    if was.isEmpty || !zip(was, now).allSatisfy({ $0 === $1 }) { n.children = now; n.sizeChanged(); n.viewsChanged() } else if shown != n.showsRows { n.sizeChanged(); n.viewsChanged() }
    return n
  }
}
extension Section {
  public static func create(isExpanded: Binding<Bool>?, content: Content, header: Parent, footer: Footer) -> Section { Section(header: header, content: content, footer: footer, isExpanded: isExpanded) }
}
extension Section where Parent == Text, Content: View, Footer == EmptyView {
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) { self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: nil) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) { self.init(header: Text(title), content: content(), footer: EmptyView(), isExpanded: nil) }
  nonisolated public init(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) { self.init(header: Text(titleKey), content: content(), footer: EmptyView(), isExpanded: isExpanded) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) { self.init(header: Text(title), content: content(), footer: EmptyView(), isExpanded: isExpanded) }
}
extension Section where Parent: View, Content: View, Footer: View {
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) { self.init(header: header(), content: content(), footer: footer(), isExpanded: nil) }
  nonisolated public init(header: Parent, footer: Footer, @ViewBuilder content: () -> Content) { self.init(header: header, content: content(), footer: footer, isExpanded: nil) }
}
extension Section where Parent: View, Content: View, Footer == EmptyView {
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) { self.init(header: header(), content: content(), footer: EmptyView(), isExpanded: nil) }
  nonisolated public init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) { self.init(header: header(), content: content(), footer: EmptyView(), isExpanded: isExpanded) }
  nonisolated public init(header: Parent, @ViewBuilder content: () -> Content) { self.init(header: header, content: content(), footer: EmptyView(), isExpanded: nil) }
}
extension Section where Parent == EmptyView, Content: View, Footer: View {
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) { self.init(header: EmptyView(), content: content(), footer: footer(), isExpanded: nil) }
  public init(footer: Footer, @ViewBuilder content: () -> Content) { self.init(header: EmptyView(), content: content(), footer: footer, isExpanded: nil) }
}
extension Section where Parent == EmptyView, Content: View, Footer == EmptyView {
  public init(@ViewBuilder content: () -> Content) { self.init(header: EmptyView(), content: content(), footer: EmptyView(), isExpanded: nil) }
}
