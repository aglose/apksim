// Stacks of pages, and what pushes onto them. DESIGN.md, section 5.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: The stack

final class _ApxNavigationController: UINavigationController, UINavigationControllerDelegate {
  weak var stack: _ApxStack?
  /// At the first page of a stack that stands in a page of another one, whose bar is then hidden: back to there.
  var back: (() -> Void)?

  /// What the page says about the bars, once it is the one on top.
  func pageChanged(_ c: UIViewController) { if c === topViewController { showBars(c, viewIfLoaded?.window != nil) } }
  private func showBars(_ c: UIViewController, _ animated: Bool) {
    guard let l = (c as? _ApxPageController)?.bars.look else { return }
    let hidden = l.bars["navigationBar"] == .hidden || l.hasOwnStack
    if hidden != isNavigationBarHidden { setNavigationBarHidden(hidden, animated: animated) }
    let none = (c.toolbarItems ?? []).isEmpty || l.bars["bottomBar"] == .hidden
    if none != isToolbarHidden { setToolbarHidden(none, animated: animated) }
    let s: UIUserInterfaceStyle = l.schemes["navigationBar"].map { $0 == .dark ? .dark : .light } ?? .unspecified
    if navigationBar.overrideUserInterfaceStyle != s { navigationBar.overrideUserInterfaceStyle = s }
  }
  func navigationController(_ n: UINavigationController, willShow c: UIViewController, animated: Bool) {
    (c as? _ApxPageController)?.setShown(true)
    showBars(c, animated)
    // A swipe that is let go too early: nothing else tells of the page that stays.
    n.transitionCoordinator?.animate(alongsideTransition: nil) { [weak self] in
      guard $0.isCancelled, let self else { return }
      self.stack?.stayed()
      if let c = self.topViewController { self.showBars(c, false) }
    }
  }
  func navigationController(_ n: UINavigationController, didShow c: UIViewController, animated: Bool) { stack?.didShow() }
}

final class _ApxStack {
  final class Entry {
    let page: _ApxPageController
    /// In the path; nil: pushed by a view, which knows it.
    var value: AnyHashable?
    var ended: (() -> Void)?, isFromColumn = false, opened = _ApxOpened(), tune: (inout EnvironmentValues) -> Void = { _ in }
    init(_ p: _ApxPageController, _ v: AnyHashable?) { page = p; value = v }
  }
  let controller: _ApxNavigationController, root: _ApxPageController
  private(set) var entries: [Entry] = []
  weak var owner: _ApxNode?
  /// nil: the stack keeps the values itself.
  var path: _ApxPathAccess?
  private var own: [AnyHashable] = []
  private var destinations: [_ApxDestination] = [], outer: _ApxEnvironmentEntry?, inner: EnvironmentValues?
  /// Runs when the stack is another one, by the user or the app.
  var changed: (() -> Void)?

  init(_ o: _ApxNode) {
    owner = o
    root = _ApxPageController(o)
    controller = _ApxNavigationController(rootViewController: root)
    controller.navigationBar.prefersLargeTitles = true
    controller.delegate = controller
    controller.stack = self
  }
  var top: _ApxPageController { entries.last?.page ?? root }
  var pages: [_ApxPageController] { [root] + entries.map(\.page) }

  /// `tune` changes the environment of the first page only when `e` is another one.
  func show(_ v: AnyView, _ e: EnvironmentValues, _ tune: (inout EnvironmentValues) -> Void = { _ in }) {
    if inner == nil || outer !== e.head {
      var i = e
      i.navigation = _ApxStackRef(self); i.detail = nil; i.columnChosen = nil; i.columnEmptied = nil; i.linksAreRows = false; i.isInBar = false
      tune(&i)
      outer = e.head; inner = i
      // The back button, which is the kit's, too.
      if controller.navigationBar.tintColor != e.tintColorNow { controller.navigationBar.tintColor = e.tintColorNow }
    }
    root.show(v, inner!)
  }

  // MARK: Values

  private var values: [AnyHashable] { path?.values() ?? own }
  func append(_ v: AnyHashable) {
    if let path { if !path.append(v) { _apxWarn("a NavigationLink with a \(type(of: v.base)), which the path of the stack cannot hold") } } else { own.append(v) }
    sync()
  }
  /// Brings the pages to the path. UNDOCUMENTED: a page that a view pushed stays where it is as long as the values below it do.
  func sync() {
    let now = values
    var keep: [Entry] = [], i = 0
    for e in entries {
      if let v = e.value {
        guard i < now.count, now[i] == v else { break }
        // The same page, though the value may have changed in what its `==` leaves out.
        if !_apxSame(now[i], v) { e.value = now[i]; fill(e) }
        i += 1
      }
      keep.append(e)
    }
    if keep.count == entries.count && i == now.count { return }
    let gone = entries[keep.count...]
    entries = keep
    // Each page is made before the next: it may be the one that says what the next value shows.
    root.make()
    for v in now[i...] { let e = Entry(_ApxPageController(owner), v); entries.append(e); fill(e); e.page.make() }
    for e in gone { let f = e.ended; e.ended = nil; leaving.append(e.page); f?() }
    show()
  }
  private func environment(_ e: Entry, _ n: _ApxNode) -> EnvironmentValues {
    e.opened.environment(n) { [weak self, weak e] in
      $0.navigation = _ApxStackRef(self)
      $0.presented { if let self, let e { self.pop(e) } }
      e?.tune(&$0)
    }
  }
  private func isColumn(_ n: _ApxNode) -> Bool { n.context.environment.detail?.stack === self }
  private func fill(_ e: Entry) {
    guard let v = e.value else { return }
    if let d = destination(v), let c = d.make(v) { e.isFromColumn = isColumn(d.node); e.page.show(c, environment(e, d.node)) } else {
      _apxWarn("a value of \(type(of: v.base)) on a stack without a navigationDestination for it")
      guard let owner else { return }
      e.page.show(AnyView(Image(systemName: "exclamationmark.triangle")), environment(e, owner))
    }
  }

  // MARK: Destinations

  /// As documented, of several for one type the one nearest to the first page counts.
  private func destination(_ v: AnyHashable) -> _ApxDestination? {
    func depth(_ d: _ApxDestination) -> Int { pages.firstIndex { $0.host === d.node.context.host } ?? .max }
    let t = ObjectIdentifier(type(of: v.base))
    destinations.removeAll { $0.owner == nil }
    return destinations.filter { $0.type == t }.enumerated().min { (depth($0.element), $0.offset) < (depth($1.element), $1.offset) }?.element
  }
  func leads(_ v: AnyHashable) -> Bool { destination(v) != nil }
  func add(_ d: _ApxDestination) { if !destinations.contains(where: { $0 === d }) { destinations.append(d) }; refill(d) }
  func remove(_ d: _ApxDestination) { destinations.removeAll { $0 === d } }
  /// The closure of a destination is another one: it sees other values.
  private func refill(_ d: _ApxDestination) { for e in entries { if let v = e.value, ObjectIdentifier(type(of: v.base)) == d.type, destination(v) === d { fill(e) } } }

  // MARK: Pages that a view pushes

  func push(_ v: AnyView, from n: _ApxNode, tune: @escaping (inout EnvironmentValues) -> Void = { _ in }, ended: @escaping () -> Void) -> Entry {
    let e = Entry(_ApxPageController(n), nil)
    e.ended = ended; e.tune = tune; e.isFromColumn = isColumn(n)
    // On top of the page that the view stands in.
    if let i = entries.firstIndex(where: { $0.page.host === n.context.host }) { if i + 1 < entries.count { cut(i + 1) } } else if root.host === n.context.host, !entries.isEmpty { cut(0) }
    entries.append(e)
    update(e, v, n); e.page.make()
    show(); return e
  }
  func update(_ e: Entry, _ v: AnyView, _ n: _ApxNode) { e.page.show(v, environment(e, n)) }

  // MARK: Going back

  func pop(_ e: Entry) { if let i = entries.firstIndex(where: { $0 === e }) { cut(i); show() } }
  func popToRoot() { if !entries.isEmpty { cut(0); show() } }
  /// The entries from `i` on are gone: the path and the views that pushed them learn of it.
  private func cut(_ i: Int) {
    let gone = entries[i...], n = gone.lazy.filter { $0.value != nil }.count
    entries.removeSubrange(i...)
    if n > 0 { if let path { path.removeLast(n) } else { own.removeLast(min(n, own.count)) } }
    for e in gone { let f = e.ended; e.ended = nil; leaving.append(e.page); f?() }
  }
  /// Pages that are on their way out. Their views disappear when they are.
  private var leaving: [_ApxPageController] = []
  private func finish() { let all = leaving; leaving = []; for p in all { p.host?.end() } }
  /// A page that a link in another column opened stands in the place of the first one, without a way back to it. UNDOCUMENTED: at once.
  private var hidesRoot: Bool { entries.first?.isFromColumn ?? false }
  private func show() {
    let all: [UIViewController] = hidesRoot ? Array(pages.dropFirst()) : pages, wasTop = controller.viewControllers.last
    if controller.viewControllers != all { controller.setViewControllers(all, animated: controller.viewIfLoaded?.window != nil && controller.viewControllers.first === all.first) }
    // One that was made to be below another never appeared.
    for p in pages where p !== top && p.viewIfLoaded?.window == nil { p.setShown(false) }
    if controller.viewIfLoaded?.window == nil || wasTop === all.last { finish() }
    changed?()
    owner?.context.host.schedule(looking: true)
  }
  func stayed() { for p in pages { p.setShown(p === top) } }
  /// After a change on the screen, which the user may have made.
  func didShow() {
    let n = controller.viewControllers.count - (hidesRoot ? 0 : 1)
    if n >= 0, n < entries.count, controller.viewControllers.last === (n == 0 ? root : entries[n - 1].page) { cut(n); changed?(); owner?.context.host.schedule(looking: true) }
    stayed()
    finish()
  }
}

// MARK: Containers

class _ApxOneStackNode: _ApxContainerNode {
  private(set) var stack: _ApxStack!
  override init(_ cx: _ApxContext) {
    super.init(cx)
    stack = _ApxStack(self)
    // In a page of another stack, whose bar has the way back: this one takes its place.
    if let around = cx.environment.navigation?.stack, let e = around.entries.first(where: { $0.page.host === cx.host }) { stack.controller.back = { [weak around, weak e] in if let e { around?.pop(e) } } }
    enter()
  }
  override var controller: UIViewController { stack.controller }
  override var page: _ApxPageController? { stack.top }
  override var pages: [_ApxPageController] { stack.pages }
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? {
    if k == _ApxPageLookKey.self {
      var l = super.preference(k).map { $0 as! _ApxPageLook } ?? _ApxPageLook()
      l.hasOwnStack = true; return (l as! K.Value)
    }
    return super.preference(k)
  }
}

public struct NavigationStack<Data, Root: View>: View {
  public typealias Body = Never
  let path: _ApxPathAccess?, root: Root
  nonisolated public init(@ViewBuilder root: () -> Root) where Data == NavigationPath { path = nil; self.root = root() }
  nonisolated public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) where Data == NavigationPath { self.path = _ApxPathAccess(path); self.root = root() }
  nonisolated public init(path: Binding<Data>, @ViewBuilder root: () -> Root) where Data: MutableCollection, Data: RandomAccessCollection, Data: RangeReplaceableCollection, Data.Element: Hashable {
    self.path = _ApxPathAccess(path); self.root = root()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxStackNode ?? _ApxStackNode(cx)
    n.context = cx
    n.stack.path = v.path
    n.stack.show(AnyView(v.root), cx.environment)
    n.update(); return n
  }
}
final class _ApxStackNode: _ApxOneStackNode { override func update() { _apxTracking(self) { stack.sync() } } }

/// The older container. In a wide window its views are columns (Split.swift), else a stack that begins with the first.
public struct NavigationView<Content: View>: View {
  public typealias Body = Never
  let content: Content
  nonisolated public init(@ViewBuilder content: () -> Content) { self.content = content() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let parts = (v.content as? any _ApxTupleOfViews)?.parts ?? [AnyView(v.content)]
    if cx.environment.horizontalSizeClass == .regular && !cx.environment.navigationViewIsStack && UIDevice.current.userInterfaceIdiom == .pad {
      return _ApxSplitNode.make(_ApxColumns(sidebar: parts[0], content: parts.count > 2 ? parts[1] : nil, detail: parts.count > 1 ? parts.last! : AnyView(EmptyView())), old, cx)
    }
    let n = old as? _ApxStackNode ?? _ApxStackNode(cx)
    n.context = cx
    n.stack.show(parts[0], cx.environment); return n
  }
}
protocol _ApxTupleOfViews { var parts: [AnyView] { get } }
extension TupleView: _ApxTupleOfViews {
  var parts: [AnyView] {
    func any<V: View>(_: V.Type, _ p: UnsafeRawPointer) -> AnyView { AnyView(p.assumingMemoryBound(to: V.self).pointee) }
    return withUnsafeBytes(of: value) { b in _apxFields(T.self).compactMap { f in (f.type as? any View.Type).map { any($0, b.baseAddress! + f.offset) } } }
  }
}
extension EnvironmentValues {
  private enum Style {}
  /// `navigationViewStyle(.stack)`
  var navigationViewIsStack: Bool { get { self[_ApxKey(Style.self, false)] } set { self[_ApxKey(Style.self, false)] = newValue } }
}
public protocol NavigationViewStyle {}
public struct DefaultNavigationViewStyle: NavigationViewStyle { nonisolated public init() {} }
public struct StackNavigationViewStyle: NavigationViewStyle { nonisolated public init() {} }
public struct ColumnNavigationViewStyle: NavigationViewStyle { nonisolated public init() {} }
extension NavigationViewStyle where Self == DefaultNavigationViewStyle { @inlinable nonisolated public static var automatic: DefaultNavigationViewStyle { DefaultNavigationViewStyle() } }
extension NavigationViewStyle where Self == StackNavigationViewStyle { @inlinable nonisolated public static var stack: StackNavigationViewStyle { StackNavigationViewStyle() } }
extension NavigationViewStyle where Self == ColumnNavigationViewStyle { @inlinable nonisolated public static var columns: ColumnNavigationViewStyle { ColumnNavigationViewStyle() } }
struct _ApxNavigationViewStyleModifier: ViewModifier {
  typealias Body = Never
  let isStack: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0.navigationViewIsStack = m.isStack } }
}
extension View { nonisolated public func navigationViewStyle<S: NavigationViewStyle>(_ style: S) -> some View { modifier(_ApxNavigationViewStyleModifier(isStack: style is StackNavigationViewStyle)) } }

// MARK: Destinations

/// What a `navigationDestination(for:)` says, for as long as its view is there.
final class _ApxDestination {
  let type: ObjectIdentifier
  weak var owner: _ApxNode?
  var make: (AnyHashable) -> AnyView?
  var node: _ApxNode { owner! }
  init(_ t: Any.Type, _ n: _ApxNode, _ m: @escaping (AnyHashable) -> AnyView?) { type = ObjectIdentifier(t); owner = n; make = m }
}
/// Calls the app's closure in a body, so that what it reads makes it run again.
struct _ApxDestinationPage<D, C: View>: View { let value: D, content: (D) -> C; var body: some View { content(value) } }

struct _ApxDestinationModifier<D: Hashable, C: View>: ViewModifier {
  typealias Body = Never
  let content: (D) -> C
  static func _apxNode<V: View>(_ m: Self, _ c: V, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxDestinationNode ?? _ApxDestinationNode(cx)
    n.context = cx
    let f = m.content, make: (AnyHashable) -> AnyView? = { v in (v.base as? D).map { AnyView(_ApxDestinationPage(value: $0, content: f)) } }
    if let d = n.destination { d.make = make } else { n.destination = _ApxDestination(D.self, n, make) }
    n.only(c, cx)
    n.register(); return n
  }
}
final class _ApxDestinationNode: _ApxNode {
  var destination: _ApxDestination?
  private weak var stack: _ApxStack?
  func register() {
    let s = context.environment.detail?.stack ?? context.environment.navigation?.stack
    if s !== stack, let destination { stack?.remove(destination) }
    stack = s
    if let destination { s?.add(destination) }
  }
  override func end() { if let destination { stack?.remove(destination) }; super.end() }
}

/// A page that is there while a value of the app's says so.
final class _ApxPush {
  private weak var stack: _ApxStack?, entry: _ApxStack.Entry?
  private var id: AnyHashable?
  var isOpen: Bool { entry != nil }
  /// `ended`: the user went back, or somebody else took the page away.
  func set(_ v: AnyView?, id new: AnyHashable? = nil, from n: _ApxNode, ended: @escaping () -> Void) {
    if let e = entry, v == nil || id != new { e.ended = nil; stack?.pop(e); entry = nil }
    guard let v else { return }
    id = new
    if let e = entry { stack?.update(e, v, n); return }
    let env = n.context.environment
    guard let s = env.detail?.stack ?? env.navigation?.stack else { pushInUIKit(v, n); return }
    stack = s
    if s === env.detail?.stack { s.popToRoot() }
    entry = s.push(v, from: n) { [weak self] in self?.entry = nil; ended() }
    if s === env.detail?.stack { env.columnChosen?() }
  }
  /// In a UIHostingController that an app of UIKit's pushed itself.
  private func pushInUIKit(_ v: AnyView, _ n: _ApxNode) {
    guard let nav = (n.context.host.controller as? UIViewController)?.navigationController else { _apxWarn("a NavigationLink that is not in a stack"); return }
    let p = _ApxPageController(n)
    var e = EnvironmentValues.opened(from: n)
    e.presented { [weak nav, weak p] in if let nav, let p, nav.topViewController === p { nav.popViewController(animated: true) } }
    p.show(v, e); p.make()
    nav.pushViewController(p, animated: true)
  }
}
struct _ApxPushModifier: ViewModifier {
  typealias Body = Never
  let id: AnyHashable?, content: AnyView?, ended: () -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxPushNode ?? _ApxPushNode(cx)
    n.context = cx
    n.only(c, cx)
    if m.content != nil || n.push.isOpen { cx.host.after(.presentation) { [weak n] in if let n, n.isAlive { n.push.set(m.content, id: m.id, from: n, ended: m.ended) } } }
    return n
  }
}
final class _ApxPushNode: _ApxNode { let push = _ApxPush() }
extension View {
  nonisolated public func navigationDestination<D: Hashable, C: View>(for data: D.Type, @ViewBuilder destination: @escaping (D) -> C) -> some View { modifier(_ApxDestinationModifier(content: destination)) }
  nonisolated public func navigationDestination<V: View>(isPresented: Binding<Bool>, @ViewBuilder destination: () -> V) -> some View {
    modifier(_ApxPushModifier(id: nil, content: isPresented.wrappedValue ? AnyView(destination()) : nil, ended: { if isPresented.wrappedValue { isPresented.wrappedValue = false } }))
  }
  nonisolated public func navigationDestination<D: Hashable, C: View>(item: Binding<D?>, @ViewBuilder destination: @escaping (D) -> C) -> some View {
    modifier(_ApxPushModifier(id: item.wrappedValue.map { AnyHashable($0) }, content: item.wrappedValue.map { AnyView(_ApxDestinationPage(value: $0, content: destination)) }, ended: { if item.wrappedValue != nil { item.wrappedValue = nil } }))
  }
}

// MARK: NavigationLink

public struct NavigationLink<Label: View, Destination: View>: View {
  public typealias Body = Never
  let label: Label, destination: Destination?, value: AnyHashable?, isActive: Binding<Bool>?
  nonisolated init(_ l: Label, _ d: Destination?, _ v: AnyHashable? = nil, _ a: Binding<Bool>? = nil) { label = l; destination = d; value = v; isActive = a }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxLinkNode ?? _ApxLinkNode(cx)
    n.context = cx
    n.destination = v.destination.map { AnyView($0) }; n.value = v.value; n.isActive = v.isActive
    if cx.environment.linksAreRows { n.only(v.label, cx) } else {
      n.only(Button(action: { [weak n] in n?.follow() }) { v.label }.disabled(!n.leads), cx)
    }
    n.changed(); return n
  }
}
/// A link in a row of a list: the whole row is it.
protocol _ApxRowLink: _ApxNode {
  /// False: a link with a value that is nil.
  var leads: Bool { get }
  /// For a list with a selection, whose tag a link with a value is.
  var value: AnyHashable? { get }
  func follow()
}
final class _ApxLinkNode: _ApxNode, _ApxRowLink {
  var destination: AnyView?, value: AnyHashable?, isActive: Binding<Bool>?
  private let push = _ApxPush()
  private var isOpen = false
  var leads: Bool { (destination != nil || value != nil) && context.environment.isEnabled }

  func follow() {
    if let value {
      let e = context.environment
      guard let s = e.detail?.stack ?? e.navigation?.stack else { _apxWarn("a NavigationLink that is not in a stack"); return }
      // As on a phone, which says so too, a link to nowhere stays.
      if !s.leads(value) { _apxWarn("a NavigationLink with a \(type(of: value.base)), for which its stack has no navigationDestination"); return }
      if s === e.detail?.stack { s.popToRoot(); e.columnChosen?() }
      s.append(value); return
    }
    if let isActive { isActive.wrappedValue = true } else { isOpen = true; open() }
  }
  /// The link has another destination, or its binding another value.
  func changed() {
    if destination == nil { return }
    if let isActive { isOpen = isActive.wrappedValue }
    if isOpen || push.isOpen { context.host.after(.presentation) { [weak self] in if let self, self.isAlive { self.open() } } }
  }
  private func open() {
    push.set(isOpen ? destination : nil, from: self) { [weak self] in
      guard let self else { return }
      self.isOpen = false
      if let a = self.isActive, a.wrappedValue { a.wrappedValue = false }
    }
  }
  // UNDOCUMENTED: a link that goes away, as its row leaves the list, does not take its page with it.
}
extension NavigationLink {
  nonisolated public init(destination: Destination, @ViewBuilder label: () -> Label) { self.init(label(), destination) }
  nonisolated public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) { self.init(label(), destination()) }
  nonisolated public init(destination: Destination, isActive: Binding<Bool>, @ViewBuilder label: () -> Label) { self.init(label(), destination, nil, isActive) }
  nonisolated public init(isActive: Binding<Bool>, @ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) { self.init(label(), destination(), nil, isActive) }
  nonisolated public init<V: Hashable>(destination: Destination, tag: V, selection: Binding<V?>, @ViewBuilder label: () -> Label) { self.init(label(), destination, nil, _apxTagged(tag, selection)) }
  nonisolated public init<V: Hashable>(tag: V, selection: Binding<V?>, @ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) { self.init(label(), destination(), nil, _apxTagged(tag, selection)) }
}
private func _apxTagged<V: Hashable>(_ tag: V, _ s: Binding<V?>) -> Binding<Bool> {
  Binding(get: { s.wrappedValue == tag }, set: { if $0 { s.wrappedValue = tag } else if s.wrappedValue == tag { s.wrappedValue = nil } })
}
extension NavigationLink where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, destination: Destination) { self.init(Text(titleKey), destination) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, destination: Destination) { self.init(Text(title), destination) }
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder destination: () -> Destination) { self.init(Text(titleKey), destination()) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder destination: () -> Destination) { self.init(Text(title), destination()) }
  nonisolated public init(_ titleKey: LocalizedStringKey, destination: Destination, isActive: Binding<Bool>) { self.init(Text(titleKey), destination, nil, isActive) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, destination: Destination, isActive: Binding<Bool>) { self.init(Text(title), destination, nil, isActive) }
  nonisolated public init(_ titleKey: LocalizedStringKey, isActive: Binding<Bool>, @ViewBuilder destination: () -> Destination) { self.init(Text(titleKey), destination(), nil, isActive) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, isActive: Binding<Bool>, @ViewBuilder destination: () -> Destination) { self.init(Text(title), destination(), nil, isActive) }
  nonisolated public init<V: Hashable>(_ titleKey: LocalizedStringKey, destination: Destination, tag: V, selection: Binding<V?>) { self.init(Text(titleKey), destination, nil, _apxTagged(tag, selection)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V: Hashable>(_ title: S, destination: Destination, tag: V, selection: Binding<V?>) { self.init(Text(title), destination, nil, _apxTagged(tag, selection)) }
  nonisolated public init<V: Hashable>(_ titleKey: LocalizedStringKey, tag: V, selection: Binding<V?>, @ViewBuilder destination: () -> Destination) { self.init(Text(titleKey), destination(), nil, _apxTagged(tag, selection)) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, V: Hashable>(_ title: S, tag: V, selection: Binding<V?>, @ViewBuilder destination: () -> Destination) { self.init(Text(title), destination(), nil, _apxTagged(tag, selection)) }
}
extension NavigationLink where Destination == Never {
  nonisolated public init<P: Hashable>(value: P?, @ViewBuilder label: () -> Label) { self.init(label(), nil, value.map { AnyHashable($0) }) }
  nonisolated public init<P: Hashable & Decodable & Encodable>(value: P?, @ViewBuilder label: () -> Label) { self.init(label(), nil, value.map { AnyHashable($0) }) }
  nonisolated public init<P: Hashable>(_ titleKey: LocalizedStringKey, value: P?) where Label == Text { self.init(value: value) { Text(titleKey) } }
  nonisolated public init<P: Hashable & Codable>(_ titleKey: LocalizedStringKey, value: P?) where Label == Text { self.init(value: value) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, P: Hashable>(_ title: S, value: P?) where Label == Text { self.init(value: value) { Text(title) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol, P: Hashable & Codable>(_ title: S, value: P?) where Label == Text { self.init(value: value) { Text(title) } }
}
extension NavigationLink { nonisolated public func isDetailLink(_ isDetailLink: Bool) -> some View { modifier(_ApxDetailLink(isDetail: isDetailLink)) } }
/// In a column of a split view a link shows its page in the next one, unless it says that it does not.
struct _ApxDetailLink: ViewModifier {
  typealias Body = Never
  let isDetail: Bool
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { if !m.isDetail { $0.detail = nil } } }
}
#endif
