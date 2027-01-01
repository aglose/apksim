// A page: a tree of its own in a view controller, for a screen of a stack, a tab, a sheet. What its views say about the bars and the sheet
// around it goes up as preferences, which the controller reads after each update.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import LinkPresentation
import UIKit

// MARK: What the views of a page say

/// A mistake of the app, as iOS writes one into its log: not a gap of ours.
func _apxWarn(_ what: String) { NSLog("%@", "SwiftUI: " + what) }

struct _ApxPageLook {
  var title: Text?, subtitle: Text?, display: String?, hidesBack: Bool?, hidesTitle: Bool?, hidesStatusBar: Bool?, hasOwnStack = false, width: _ApxColumnWidth?
  /// What the user may write another title into, what the page is about, what it is for, and whether the button of the sidebar is not wanted.
  var named: Binding<String>?, document: _ApxPageDocument?, role: String?, hidesSidebarToggle: Bool?
  /// The view that the page grows out of.
  var zoom: _ApxZoomName?
  /// By the name of the bar: "navigationBar", "tabBar", "bottomBar".
  var bars: [String: Visibility] = [:], backgrounds: [String: Visibility] = [:], fills: [String: AnyShapeStyle] = [:], schemes: [String: ColorScheme] = [:]

  /// UNDOCUMENTED: of two views beside each other the first one counts, of two around each other the outer one.
  mutating func add(_ o: _ApxPageLook) {
    if title == nil { title = o.title; named = o.named }
    document = document ?? o.document; role = role ?? o.role; hidesSidebarToggle = hidesSidebarToggle ?? o.hidesSidebarToggle
    subtitle = subtitle ?? o.subtitle; display = display ?? o.display; hidesBack = hidesBack ?? o.hidesBack; hidesTitle = hidesTitle ?? o.hidesTitle
    hidesStatusBar = hidesStatusBar ?? o.hidesStatusBar; hasOwnStack = hasOwnStack || o.hasOwnStack; width = width ?? o.width; zoom = zoom ?? o.zoom
    bars.merge(o.bars) { a, _ in a }; backgrounds.merge(o.backgrounds) { a, _ in a }; fills.merge(o.fills) { a, _ in a }; schemes.merge(o.schemes) { a, _ in a }
  }
  /// What a stack or a tab view hands on from the page that it shows: what is around it has these.
  var outside: _ApxPageLook {
    var l = _ApxPageLook()
    l.hidesStatusBar = hidesStatusBar; l.bars["tabBar"] = bars["tabBar"]; l.backgrounds["tabBar"] = backgrounds["tabBar"]; l.fills["tabBar"] = fills["tabBar"]; l.schemes["tabBar"] = schemes["tabBar"]
    return l
  }
}
struct _ApxColumnWidth: Equatable { var min: CGFloat?, ideal: CGFloat, max: CGFloat? }
enum _ApxPageLookKey: PreferenceKey {
  static var defaultValue: _ApxPageLook { _ApxPageLook() }
  static func reduce(value: inout _ApxPageLook, nextValue: () -> _ApxPageLook) { value.add(nextValue()) }
}
extension View {
  /// Changes what the page around this view shows.
  nonisolated func _apxLook(_ f: @escaping (inout _ApxPageLook) -> Void) -> ModifiedContent<Self, _PreferenceTransformModifier<_ApxPageLookKey>> { modifier(_PreferenceTransformModifier(transform: f)) }
}

// MARK: The controller

/// Shows what a page says in the bars that it stands in: also for a UIHostingController in an app's own UINavigationController.
final class _ApxPageBars {
  private(set) var look = _ApxPageLook()
  private var title: String?, entries: [_ApxBarEntry] = [], backgrounds = "", had = false

  func read(_ host: _ApxHost, _ c: UIViewController) {
    guard let root = host.root else { return }
    let was = look
    look = root.preference(_ApxPageLookKey.self) ?? _ApxPageLook()
    var bar = root.preference(_ApxToolbarKey.self) ?? []
    if bar.contains(where: { $0.search == .seat }) { bar.removeAll { $0.search == .spare } }
    if was.hidesStatusBar != look.hidesStatusBar { c.setNeedsStatusBarAppearanceUpdate() }
    if was.zoom != look.zoom {
      let name = look.zoom
      c.preferredTransition = name.map { n in .zoom(options: nil) { _ in _ApxZoomSources.find(n) } }
    }
    // A page that never said anything leaves the item to the app.
    if !had && look.title == nil && look.display == nil && look.hidesBack == nil && look.bars.isEmpty && look.backgrounds.isEmpty && look.fills.isEmpty && look.schemes.isEmpty && look.hidesTitle == nil && look.subtitle == nil && look.document == nil && look.role == nil && look.hidesSidebarToggle == nil && bar.isEmpty { return }
    had = true
    let e = root.context.environment, item = c.navigationItem
    let t = look.hidesTitle == true ? nil : look.title?.string(e)
    if t != title || item.title != t { title = t; item.title = t }
    let under = look.subtitle?.string(e)
    if item.subtitle != under { item.subtitle = under }
    renamer.title = look.named
    if (item.__renameDelegate === renamer) != (look.named != nil) { item.__renameDelegate = look.named == nil ? nil : renamer }
    if let d = look.document { shows(d, item, t, e, c) } else if document != nil { document = nil; item.documentProperties = nil }
    let style: UINavigationItem.ItemStyle = look.role == "browser" ? .browser : look.role == "editor" ? .editor : .navigator
    if item.style != style { item.style = style }
    if look.hidesSidebarToggle != was.hidesSidebarToggle, let s = c.splitViewController { s.displayModeButtonVisibility = look.hidesSidebarToggle == true ? .never : .automatic }
    // UNDOCUMENTED: a page without a title has no room for a large one.
    let mode: UINavigationItem.LargeTitleDisplayMode = look.display == "inline" || t == nil || t == "" ? .never : look.display == "large" || look.display == "inlineLarge" ? .always : .automatic
    if item.largeTitleDisplayMode != mode { item.largeTitleDisplayMode = mode }
    if item.hidesBackButton != (look.hidesBack ?? false) { item.hidesBackButton = look.hidesBack ?? false }
    if bar.count != entries.count || !zip(bar, entries).allSatisfy({ $0 === $1 }) { entries = bar; _apxShow(bar, in: c, e) }
    background(item, e)
    (c.navigationController as? _ApxNavigationController)?.pageChanged(c)
  }
  private let renamer = _ApxRenamer()
  private var document: _ApxPageDocument?
  /// What the head of the title menu says. Made again only for another document or title; what is done with it is asked of the one that the page has then.
  private func shows(_ d: _ApxPageDocument, _ item: UINavigationItem, _ t: String?, _ e: EnvironmentValues, _ c: UIViewController) {
    let was = document
    document = d
    if was != nil, was?.url == d.url, item.documentProperties?.metadata.title == d.title?.string(e) ?? d.url.map(\._apxFileTitle) ?? t { return }
    let p = d.url.map { UIDocumentProperties(url: $0) } ?? UIDocumentProperties(metadata: LPLinkMetadata())
    p.metadata.title = d.title?.string(e) ?? d.url.map(\._apxFileTitle) ?? t
    if let i = d.picture?(e) { p.metadata.imageProvider = NSItemProvider(object: i) }
    p.dragItemsProvider = { [weak self] _ in self?.document.map { [UIDragItem(itemProvider: $0.provider())] } ?? [] }
    p._apxShares = { [weak self, weak c] _ in
      guard let d = self?.document, let c else { return }
      Task { @MainActor in _apxShare(await d.load(), subject: item.title, from: c) }
    }
    item.documentProperties = p
  }
  private func background(_ item: UINavigationItem, _ e: EnvironmentValues) {
    let fill = look.fills["navigationBar"]?.box.fill(e, 0), v = look.backgrounds["navigationBar"]
    let now = "\(fill.map { "\($0.uiColor)" } ?? "") \(v.map { "\($0)" } ?? "")"
    if now == backgrounds { return }
    backgrounds = now
    if fill == nil && (v == nil || v == .automatic) { item.standardAppearance = nil; item.scrollEdgeAppearance = nil; item.compactAppearance = nil; return }
    let a = _apxBarAppearance(UINavigationBarAppearance(), fill, v)
    item.standardAppearance = a; item.compactAppearance = a
    // A color is behind the title only once something scrolls under it, unless the app wants it always.
    if v == .visible || v == .hidden { item.scrollEdgeAppearance = a } else { item.scrollEdgeAppearance = nil }
  }
}
/// Writes into the app's binding what the user writes into the title.
final class _ApxRenamer: NSObject, __UINavigationItemRenameDelegate {
  var title: Binding<String>?
  func navigationItem(_ item: UINavigationItem, didEndRenamingWithTitle t: String) { now(t) }
  @objc(_apxNavigationItem:isRenamedTo:) func renamed(_ item: UINavigationItem, _ t: String) { now(t) }
  private func now(_ t: String) { if let title, title.wrappedValue != t { title.wrappedValue = t } }
}
/// What `navigationDocument` says.
struct _ApxPageDocument {
  var url: URL? = nil, title: Text? = nil, picture: ((EnvironmentValues) -> UIImage?)? = nil, provider: () -> NSItemProvider, load: () async -> [Any]
}
extension URL { var _apxFileTitle: String { isFileURL ? deletingPathExtension().lastPathComponent : host ?? absoluteString } }
func _apxBarAppearance<A: UIBarAppearance>(_ a: A, _ fill: _ApxFill?, _ v: Visibility?) -> A {
  if v == .hidden { a.configureWithTransparentBackground() } else { a.configureWithDefaultBackground() }
  if v != .hidden, let fill { a.backgroundEffect = nil; a.backgroundColor = fill.uiColor }
  return a
}

/// A tree that belongs to a node of another one. The node keeps it, gives it views and an environment, and is told what may have changed.
final class _ApxPageController: UIHostingController<AnyView> {
  weak var owner: _ApxNode?
  /// What a sheet's content says about the sheet.
  var changed: (() -> Void)?
  /// It was over the screen and is no more, whoever took it away.
  var gone: (() -> Void)?
  private(set) var isShown = true
  init(_ o: _ApxNode?) { owner = o; super.init(rootView: AnyView(EmptyView())) }
  required init?(coder: NSCoder) { fatalError("made in code only") }

  func show(_ v: AnyView, _ e: EnvironmentValues) {
    if given.head !== e.head { given = e }
    rootView = v
  }
  /// Makes the tree now, so that what the page says is known before it is on the screen.
  func make() {
    guard let v = page else { return }
    // Laid out in no room at all, rows would be made for nothing. The container gives it its own size later.
    if v.bounds.isEmpty, let r = owner?.context.host.container?.bounds, !r.isEmpty { v.frame = r }
    v.host.owner = owner
    v.make()
    if let h = host { bars.read(h, self) }
    if !isShown, let r = host?.root { _ApxAppearanceNode.show(false, below: r) }
  }
  /// Another page covers it, or it comes back. A sheet over it does not count. UNDOCUMENTED: neither does a full screen cover.
  func setShown(_ s: Bool) {
    if s == isShown { return }
    isShown = s
    if let r = host?.root { _ApxAppearanceNode.show(s, below: r) }
  }
  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    if let gone, isBeingDismissed || presentingViewController == nil { self.gone = nil; gone() }
  }
  override func pageUpdated() {
    super.pageUpdated()
    changed?()
    if let o = owner, o.isAlive { o.context.host.schedule(looking: true) }     // a value for somebody outside may be another
  }
}

// MARK: Environment

/// The stack that a page stands in. Weak: the page's environment is a part of what the stack keeps.
final class _ApxStackRef { weak var stack: _ApxStack?; init(_ s: _ApxStack?) { stack = s } }
extension EnvironmentValues {
  private enum Navigation {}
  private enum Detail {}
  private enum Column {}
  private enum Emptied {}
  private enum Rows {}
  private enum Bar {}
  var navigation: _ApxStackRef? { get { self[_ApxKey(Navigation.self, nil)] } set { self[_ApxKey(Navigation.self, nil)] = newValue } }
  /// In a column of a split view: where its links lead.
  var detail: _ApxStackRef? { get { self[_ApxKey(Detail.self, nil)] } set { self[_ApxKey(Detail.self, nil)] = newValue } }
  /// A list with a selection in a column of a split view calls it when the user chose a row: with one column on the screen the next one comes.
  var columnChosen: (() -> Void)? { get { self[_ApxKey(Column.self, nil)] } set { self[_ApxKey(Column.self, nil)] = newValue } }
  /// The same when the app takes the selection of such a list back.
  var columnEmptied: (() -> Void)? { get { self[_ApxKey(Emptied.self, nil)] } set { self[_ApxKey(Emptied.self, nil)] = newValue } }
  /// A list sets it for its rows: a NavigationLink then shows its label alone, and the row that finds an `_ApxRowLink` in it follows it when
  /// it is chosen, and draws the arrow.
  var linksAreRows: Bool { get { self[_ApxKey(Rows.self, false)] } set { self[_ApxKey(Rows.self, false)] = newValue } }
  /// In a bar: a Label shows its icon only.
  var isInBar: Bool { get { self[_ApxKey(Bar.self, false)] } set { self[_ApxKey(Bar.self, false)] = newValue } }

  /// Of the environment at `node` what a page that is opened from there sees. UNDOCUMENTED: objects and values of the app's own keys as they
  /// are at the node, of SwiftUI's those that are about the whole screen. A font around the button is not one for the sheet.
  static func opened(from node: _ApxNode) -> EnvironmentValues {
    let here = node.context.environment
    var e = node.context.host.root?.context.environment ?? here, own: [(ObjectIdentifier, Any)] = [], seen: Set<ObjectIdentifier> = [], n = here.head
    while let x = n, x !== e.head {
      if seen.insert(x.key).inserted, _apxIsOfApp(x.key) { own.append((x.key, x.value)) }
      n = x.next
    }
    for (k, v) in own.reversed() { e.enter(k, v) }
    e.navigation = nil; e.detail = nil; e.columnChosen = nil; e.columnEmptied = nil; e.linksAreRows = false; e.isInBar = false
    e.tint = here.tint; e.openURL = here.openURL; e.layoutDirection = here.layoutDirection
    e.takeTimes(from: here)
    return e
  }
}
nonisolated(unsafe) private var ofApp: [ObjectIdentifier: Bool] = [:]
private func _apxIsOfApp(_ k: ObjectIdentifier) -> Bool {
  if let b = ofApp[k] { return b }
  let b = !String(reflecting: unsafeBitCast(k, to: Any.Type.self)).hasPrefix("SwiftUI.")
  ofApp[k] = b; return b
}
/// `opened`, and the same object again while nothing changed.
struct _ApxOpened {
  private var from: _ApxEnvironmentEntry?, base: _ApxEnvironmentEntry?, made: EnvironmentValues?
  mutating func environment(_ n: _ApxNode, _ f: (inout EnvironmentValues) -> Void) -> EnvironmentValues {
    let h = n.context.environment.head, b = n.context.host.root?.context.environment.head
    if let made, from === h, base === b { return made }
    var e = EnvironmentValues.opened(from: n)
    f(&e)
    from = h; base = b; made = e; return e
  }
}

public struct PresentationMode {
  public internal(set) var isPresented: Bool
  var end: () -> Void = {}
  public mutating func dismiss() { isPresented = false; end() }
}
public struct DismissAction { var end: () -> Void; public func callAsFunction() { end() } }
extension EnvironmentValues {
  private enum Presented {}
  private enum Dismiss {}
  private enum Mode {}
  public internal(set) var isPresented: Bool { get { self[_ApxKey(Presented.self, false)] } set { self[_ApxKey(Presented.self, false)] = newValue } }
  /// With nothing to dismiss it does nothing, as on a phone.
  public internal(set) var dismiss: DismissAction { get { self[_ApxKey(Dismiss.self, DismissAction(end: {}))] } set { self[_ApxKey(Dismiss.self, DismissAction(end: {}))] = newValue } }
  public internal(set) var presentationMode: Binding<PresentationMode> {
    get { self[_ApxKey(Mode.self, .constant(PresentationMode(isPresented: false)))] }
    set { self[_ApxKey(Mode.self, .constant(PresentationMode(isPresented: false)))] = newValue }
  }
  /// For a page that can go away.
  mutating func presented(_ end: @escaping () -> Void) {
    isPresented = true; dismiss = DismissAction(end: end)
    presentationMode = Binding(get: { PresentationMode(isPresented: true, end: end) }, set: { _ in })
  }
}

// MARK: Containers

/// A node whose view is a view controller's, which has pages of its own: a stack, tabs, columns. Such views go to the edges of the screen.
class _ApxContainerNode: _ApxNode {
  var controller: UIViewController { fatalError() }
  /// The one that the user sees, whose preferences are the container's.
  var page: _ApxPageController? { nil }
  var pages: [_ApxPageController] { [] }

  override var elements: [_ApxNode] { [self] }
  override var view: _ApxView? { controller.view }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width ?? 320, height: p.height ?? 480) }
  override func arrange(_ r: CGRect) { giveDirection(controller.view); controller.view.frame = _apxToEdges(self, r) }  // bars, tabs and the swipe back begin on that side
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? {
    if k == _ApxToolbarKey.self || k == _ApxTabItemKey.self { return nil }
    guard let v = page?.host?.root?.preference(k) else { return orLater(nil) }       // another page, another tree
    return k == _ApxPageLookKey.self ? ((v as! _ApxPageLook).outside as! K.Value) : v
  }
  override var trees: [_ApxHost] { pages.compactMap(\.host) }
  override var shownTrees: [_ApxHost] { page?.host.map { [$0] } ?? [] }

  func enter() {
    guard let parent = context.host.controller as? UIViewController else { return }
    let c = controller
    parent.addChild(c)
    context.host.after(.appear) { [weak c, weak parent] in if let c, let parent, c.parent === parent { c.didMove(toParent: parent) } }
  }
  override func end() {
    if isAlive {
      let c = controller, p = pages
      super.end()
      if c.parent != nil { c.willMove(toParent: nil); c.view.removeFromSuperview(); c.removeFromParent() }
      for x in p { x.host?.end() }
    } else { super.end() }
  }
}
/// `r` at the edge of the safe area goes on to the edge of the view.
func _apxToEdges(_ n: _ApxNode, _ r: CGRect) -> CGRect {
  guard let all = n.context.host.container?.bounds else { return r }
  var o = CGPoint.zero, a = n.above
  while let x = a { if x.view != nil, let f = x.frame { o.x += f.minX; o.y += f.minY }; a = x.above }
  let s = n.context.host.bounds(), g = r.offsetBy(dx: o.x, dy: o.y)
  let x0 = g.minX <= s.minX + 0.5 ? min(all.minX, g.minX) : g.minX, y0 = g.minY <= s.minY + 0.5 ? min(all.minY, g.minY) : g.minY
  let x1 = g.maxX >= s.maxX - 0.5 ? max(all.maxX, g.maxX) : g.maxX, y1 = g.maxY >= s.maxY - 0.5 ? max(all.maxY, g.maxY) : g.maxY
  return CGRect(x: x0 - o.x, y: y0 - o.y, width: x1 - x0, height: y1 - y0)
}
#endif
