// searchable: a search field in the navigation bar of the page that the view is on, or above the view where there is none.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct SearchFieldPlacement: Sendable {
  public struct NavigationBarDrawerDisplayMode: Sendable { let isAlways: Bool
    public static let automatic = NavigationBarDrawerDisplayMode(isAlways: false), always = NavigationBarDrawerDisplayMode(isAlways: true)
  }
  enum Kind { case automatic, toolbar, sidebar, drawer(always: Bool) }
  let kind: Kind
  public static let automatic = SearchFieldPlacement(kind: .automatic), toolbar = SearchFieldPlacement(kind: .toolbar), sidebar = SearchFieldPlacement(kind: .sidebar), toolbarPrincipal = SearchFieldPlacement(kind: .toolbar)
  public static let navigationBarDrawer = SearchFieldPlacement(kind: .drawer(always: false))
  public static func navigationBarDrawer(displayMode: NavigationBarDrawerDisplayMode) -> SearchFieldPlacement { SearchFieldPlacement(kind: .drawer(always: displayMode.isAlways)) }
  /// UNDOCUMENTED: the automatic one goes away with the title when the list scrolls.
  var isAlways: Bool { if case .drawer(let a) = kind { return a }; return false }
}
public struct SearchPresentationToolbarBehavior: Sendable {
  let avoids: Bool
  public static var automatic: SearchPresentationToolbarBehavior { Self(avoids: false) }
  public static var avoidHidingContent: SearchPresentationToolbarBehavior { Self(avoids: true) }
}
public struct SearchScopeActivation: Sendable {
  enum Kind { case automatic, onTextEntry, onSearchPresentation }
  let kind: Kind
  public static var automatic: SearchScopeActivation { Self(kind: .automatic) }
  public static var onTextEntry: SearchScopeActivation { Self(kind: .onTextEntry) }
  public static var onSearchPresentation: SearchScopeActivation { Self(kind: .onSearchPresentation) }
}
public struct DismissSearchAction { let end: () -> Void; public func callAsFunction() { end() } }
extension EnvironmentValues {
  private enum Searching {}
  private enum Dismiss {}
  private enum Extras {}
  private enum Completes {}
  public internal(set) var isSearching: Bool { get { self[_ApxKey(Searching.self, false)] } set { self[_ApxKey(Searching.self, false)] = newValue } }
  public internal(set) var dismissSearch: DismissSearchAction { get { self[_ApxKey(Dismiss.self, DismissSearchAction(end: {}))] } set { self[_ApxKey(Dismiss.self, DismissSearchAction(end: {}))] = newValue } }
  /// What modifiers around `searchable` add to it, the innermost first.
  var searchExtras: [_ApxSearchExtra] { get { self[_ApxKey(Extras.self, [])] } set { self[_ApxKey(Extras.self, [])] = newValue } }
  /// In a list of suggestions: puts a text into the field.
  var completesSearch: _ApxCompletion? { get { self[_ApxKey(Completes.self, nil)] } set { self[_ApxKey(Completes.self, nil)] = newValue } }
}
final class _ApxCompletion {
  let run: (String) -> Void, token: (Any) -> Void
  init(_ f: @escaping (String) -> Void, token t: @escaping (Any) -> Void) { run = f; token = t }
}

/// Suggestions, scopes and focus, each from a modifier of its own. The same object while that is there.
final class _ApxSearchExtra {
  var suggestions: AnyView?, scopes: AnyView?, scope: (get: () -> AnyHashable, set: (AnyHashable) -> Void)?, activation = SearchScopeActivation.automatic, focus: (get: () -> Bool, set: (Bool) -> Void)?, avoids = false, hides = false, minimizes = false, selection: Binding<TextSelection?>?
  weak var node: _ApxSearchNode?
}
private final class _ApxSearchExtraNode: _ApxNode { let extra = _ApxSearchExtra(); var from: _ApxEnvironmentEntry?, inner: EnvironmentValues? }
struct _ApxSearchExtraModifier: ViewModifier {
  typealias Body = Never
  let tune: (_ApxSearchExtra) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSearchExtraNode ?? _ApxSearchExtraNode(cx)
    m.tune(n.extra); n.context = cx
    if n.inner == nil || n.from !== cx.environment.head { var e = cx.environment; e.searchExtras = [n.extra] + e.searchExtras; n.inner = e; n.from = cx.environment.head }
    var down = cx
    down.environment = n.inner!
    n.only(c, down)
    n.extra.node?.extrasChanged()
    return n
  }
}

struct _ApxSearchModifier: ViewModifier {
  typealias Body = Never
  let text: Binding<String>, isPresented: Binding<Bool>?, placement: SearchFieldPlacement, prompt: Text?
  var tokens: _ApxSearchTokens? = nil
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSearchNode ?? _ApxSearchNode(cx)
    n.tokens = m.tokens
    n.show(c, m.text, m.isPresented, m.placement, m.prompt?.string(cx.environment), cx); return n
  }
}
/// The content, above it a field if there is no navigation bar, and over it the suggestions.
final class _ApxSearchNode: _ApxNode {
  private var text: Binding<String>?, isPresented: Binding<Bool>?, placement = SearchFieldPlacement.automatic, prompt = "Search"
  fileprivate(set) var tokens: _ApxSearchTokens?
  private let driver = _ApxSearchDriver()
  private weak var item: UINavigationItem?
  private var bar: UISearchBar?, from: _ApxEnvironmentEntry?, inner: EnvironmentValues?, wasActive = false, isActive = false, content: ((_ApxNode?, _ApxContext) -> _ApxNode)?, over: _ApxNode?

  override init(_ cx: _ApxContext) {
    super.init(cx)
    driver.typed = { [weak self] t in guard let self else { return }; self.say(t); self.extrasChanged() }
    driver.tokened = { [weak self] left in self?.tokens?.keep(left) }
    driver.selected = { [weak self] f in self?.selected(f) }
    driver.activated = { [weak self] on in self?.activate(on) }
    driver.submitted = { [weak self] in self?.context.environment.submits?.run(.search) }
    driver.scoped = { [weak self] i in if let self, i < self.scopes.count { self.scoping?.scope?.set(self.scopes[i].value) } }
  }
  func show<C: View>(_ c: C, _ t: Binding<String>, _ p: Binding<Bool>?, _ place: SearchFieldPlacement, _ prompt_: String?, _ cx: _ApxContext) {
    context = cx; text = t; isPresented = p; placement = place; prompt = prompt_ ?? "Search"
    content = { C._apxNode(c, $0, $1) }
    for e in cx.environment.searchExtras { e.node = self }
    update(); extrasChanged()
    context.host.after(.appear) { [weak self] in if let self, self.isAlive { self.attach(); self.sync() } }
  }
  override func update() {
    if inner == nil || from !== context.environment.head || wasActive != isActive {
      var e = context.environment
      e.isSearching = isActive; e.dismissSearch = DismissSearchAction { [weak self] in self?.driver.dismiss() }
      if !e.searchExtras.isEmpty { e.searchExtras = [] }
      inner = e; from = context.environment.head; wasActive = isActive
    }
    var down = context
    down.environment = inner!
    let was = children.first, k = content!(was, down)
    if k !== was { children = [k]; sizeChanged(); viewsChanged() }
  }
  /// Of a search tab: what goes on once the user is done.
  var dismissed: (() -> Void)?
  func present() { if !isActive { driver.present() } }
  /// The app's text. A selection that was in the one before and is beyond the end of this goes first: its indices would end an app that asks about them.
  private func say(_ t: String) {
    guard let text, text.wrappedValue != t else { return }
    if let s = extras.first(where: { $0.selection != nil })?.selection, let now = s.wrappedValue, now.range(in: t) == nil || !isActive { chosen = nil; s.wrappedValue = nil }
    text.wrappedValue = t
  }
  private func activate(_ on: Bool) {
    if on == isActive { return }
    isActive = on
    if !on, let f = dismissed { dismissed = nil; after(.presentation, f) }
    if let p = isPresented, p.wrappedValue != on { p.wrappedValue = on }
    if let f = extras.first(where: { $0.focus != nil })?.focus, f.get() != on { f.set(on) }
    if !on { say("") }
    if !on { tokens?.keep([]) }                                  // UNDOCUMENTED: cancelling takes the tokens along with the text
    invalidate(); extrasChanged()
  }

  // MARK: Where the field is

  /// The page that this view is on, or for one around a whole stack the page that is in front there.
  private var page: UIViewController? {
    guard let c = context.host.controller as? UIViewController else { return nil }
    if c.navigationController != nil { return c }
    func stack(_ c: UIViewController) -> UINavigationController? { (c as? UINavigationController) ?? c.children.lazy.compactMap(stack).first }
    return stack(c)?.topViewController
  }
  /// The item of a toolbar that has the field, if one does.
  private weak var seat: _ApxToolbarSearchNode?, spare: _ApxToolbarSearchNode?
  private var isSeated: Bool { seat?.isAlive == true }
  func sit(in s: _ApxToolbarSearchNode) {
    if s.isSpare { spare = s; if seat != nil { return } }       // the bar shows the app's own item then, and not this one
    seat = s; attach(); sync()
  }
  func leave(_ s: _ApxToolbarSearchNode) {
    guard seat === s else { return }
    seat = spare === s || spare?.isAlive != true ? nil : spare; bar?.removeFromSuperview(); bar = nil; item = nil
    after(.presentation) { [weak self] in if let self, self.isAlive { self.attach(); self.sync() } }
  }
  private func newBar() -> UISearchBar {
    let b = UISearchBar()
    b.searchBarStyle = .minimal; b.delegate = driver
    bar = b; driver.bar = b; barLeaf = nil
    sizeChanged(); viewsChanged(); return b
  }
  private func attach() {
    if isSeated {
      if item?.searchController === driver.controller { item?.searchController = nil }
      if bar == nil { _ = newBar() }
      return
    }
    let now = page?.navigationItem
    if let now, now === item, now.searchController === driver.controller { return }
    if item?.searchController === driver.controller { item?.searchController = nil }
    item = now
    if let now {
      if bar != nil { bar = nil; sizeChanged(); viewsChanged() }
      now.searchController = driver.controller
    } else if bar == nil {
      _ = newBar()
    }
  }
  private func sync() {
    if !isAlive { return }                                     // the app was just told of a choice, and may have left the page
    if let item, item.hidesSearchBarWhenScrolling == placement.isAlways { item.hidesSearchBarWhenScrolling = !placement.isAlways }
    let b = bar ?? driver.controller.searchBar, minimizes = extras.contains { $0.minimizes }
    if isSeated, let seat { seat.show(b, isButton: minimizes && !isActive) }
    if b.placeholder != prompt { b.placeholder = prompt }
    if let t = text?.wrappedValue, b.text ?? "" != t { driver.isSetting = true; b.text = t; driver.isSetting = false }
    tokens?.show(in: b.searchTextField, context.inside)
    let hides = !extras.contains { $0.avoids }
    if driver.controller.hidesNavigationBarDuringPresentation != hides { driver.controller.hidesNavigationBarDuringPresentation = hides }
    let want = isPresented?.wrappedValue ?? extras.first { $0.focus != nil }?.focus?.get()
    if let want, want != wanted { wanted = want; if want != isActive { if want { driver.present() } else { driver.dismiss() } } }
    if !isAlive { return }                                     // the app is told of both at once
    sync(scopes: b); sync(selection: b)
  }
  /// What the app's binding held when it was last looked at or written.
  private var chosen: TextSelection?
  /// The user typed, or moved the cursor. What the app has chosen since comes first: `sync` shows it.
  private func selected(_ f: UITextField) {
    guard isAlive, let s = extras.first(where: { $0.selection != nil })?.selection, s.wrappedValue == chosen, let t = f.selectedTextRange else { return }
    let r = NSRange(location: f.offset(from: f.beginningOfDocument, to: t.start), length: f.offset(from: t.start, to: t.end))
    guard let r = Range(r, in: f.text ?? "") else { return }
    let new = TextSelection(range: r)
    if new != chosen { chosen = new; s.wrappedValue = new }
  }
  /// The app's selection when it has chosen another one: only then, as the user goes on from there.
  private func sync(selection b: UISearchBar) {
    guard let s = extras.first(where: { $0.selection != nil })?.selection, isActive, s.wrappedValue != chosen else { return }
    chosen = s.wrappedValue
    let f = b.searchTextField, now = f.text ?? ""
    if let r = s.wrappedValue?.range(in: now), let from = f.position(from: f.beginningOfDocument, offset: r.location), let to = f.position(from: from, offset: r.length), f.selectedTextRange != f.textRange(from: from, to: to) { f.selectedTextRange = f.textRange(from: from, to: to) }
  }
  private var wanted = false                                    // what the app's binding said last: a change of it counts
  private var extras: [_ApxSearchExtra] { context.environment.searchExtras }
  private var scoping: _ApxSearchExtra? { extras.first { $0.scopes != nil } }
  private var scopes: [(value: AnyHashable, title: String)] = []
  private func sync(scopes b: UISearchBar) {
    guard let s = scoping, let v = s.scopes else { return }
    let tree = AnyView._apxNode(v, nil, context.inside)
    // As in a Picker the id of a row is the tag of one that has none.
    scopes = tree.elements.compactMap { e in ((e as? _ApxAnyTagged)?.anyTag ?? e.rowID().map(_apxPlain)).map { ($0, _apxTitleOf(element: (e as? _ApxWrapper)?.element ?? e)) } }
    tree.end()
    let titles = scopes.map(\.title)
    if b.scopeButtonTitles ?? [] != titles { b.scopeButtonTitles = titles }
    let on = switch s.activation.kind { case .onTextEntry: isActive && !(b.text ?? "").isEmpty; case .automatic, .onSearchPresentation: isActive }
    if b.showsScopeBar != on { b.showsScopeBar = on; if b === bar { sizeChanged() } }
    if let i = scopes.firstIndex(where: { $0.value == s.scope.map { _apxPlain($0.get()) } }), b.selectedScopeButtonIndex != i { b.selectedScopeButtonIndex = i }
  }
  /// Suggestions stand over the content while the field is used, if there are any.
  func extrasChanged() {
    if !isAlive { return }
    let v = isActive && !extras.contains(where: \.hides) ? extras.first { $0.suggestions != nil }?.suggestions : nil, was = over
    if let v {
      var cx = context.inside
      cx.environment.searchExtras = []
      cx.environment.completesSearch = _ApxCompletion { [weak self] t in self?.say(t); self?.sync() } token: { [weak self] t in
        guard let self else { return }
        if self.tokens?.add(t) ?? false { self.say(""); self.sync() }
      }
      let n = _ApxSuggestions._apxNode(_ApxSuggestions(content: v), was, cx)
      n.parent = self; over = n
      func rows(_ n: _ApxNode) -> _ApxRowsNode? { (n as? _ApxRowsNode) ?? n.children.lazy.compactMap(rows).first }
      if !(rows(n)?.hasRows ?? false) { over = nil; n.end() }
    } else { over = nil }
    if over !== was { was?.end(); sizeChanged(); viewsChanged() }
    context.host.after(.presentation) { [weak self] in if let self, self.isAlive { self.sync() } }
  }
  override func end() {
    if isAlive { if item?.searchController === driver.controller { item?.searchController = nil }; over?.end() }
    super.end()
  }

  // MARK: The node: as the content is, unless something stands over or above it

  override var elements: [_ApxNode] { (bar == nil || isSeated) && over == nil ? super.elements : [self] }
  override var drawn: [_ApxNode] { [barNode].compactMap { $0 } + super.drawn + [over].compactMap { $0 } }
  private var barNode: _ApxNode? { (isSeated ? nil : bar).map { b in barLeaf ?? { let l = _ApxLeaf<_ApxView>(b, context); l.parent = self; barLeaf = l; return l }() } }
  private var barLeaf: _ApxNode?
  private var top: CGFloat { (isSeated ? nil : bar).map { max(52, $0.sizeThatFits(CGSize(width: 320, height: 1000)).height) } ?? 0 }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let z = children[0].elements.first?.size(ProposedViewSize(width: p.width, height: p.height.map { max(0, $0 - top) })) ?? .zero
    return CGSize(width: p.width ?? z.width, height: p.height ?? z.height + top)
  }
  override func arrange(_ r: CGRect) {
    barNode?.place(CGRect(x: r.minX, y: r.minY, width: r.width, height: top))
    let room = CGRect(x: r.minX, y: r.minY + top, width: r.width, height: max(0, r.height - top))
    for e in children[0].elements { let z = e.size(ProposedViewSize(room.size)); e.place(CGRect(x: room.midX - z.width / 2, y: room.midY - z.height / 2, width: z.width, height: z.height), ProposedViewSize(room.size)) }
    over?.elements.first?.place(room)
  }
}
private struct _ApxSuggestions: View { let content: AnyView; var body: some View { List { content }.listStyle(PlainListStyle()) } }
extension _ApxWrapper {
  /// Without any wrapper.
  var element: _ApxNode { var n = inside; while let w = n as? _ApxWrapper { n = w.inside }; return n }
}
/// The element of a Text is its label, below the node that knows the words.
private func _apxTitleOf(element e: _ApxNode) -> String { let t = _apxTitle(e); return t.isEmpty ? e.parent.map(_apxTitle) ?? "" : t }
/// The value of a `tag`, whatever its type.
protocol _ApxAnyTagged: _ApxNode { var anyTag: AnyHashable? { get } }
extension _ApxTagWrapper: _ApxAnyTagged { var anyTag: AnyHashable? { value.map(_apxPlain) } }

private final class _ApxSearchDriver: NSObject, UISearchResultsUpdating, UISearchControllerDelegate, UISearchBarDelegate {
  var typed: (String) -> Void = { _ in }, activated: (Bool) -> Void = { _ in }, scoped: (Int) -> Void = { _ in }, submitted: () -> Void = {}, tokened: ([AnyHashable]) -> Void = { _ in }, selected: (UITextField) -> Void = { _ in }, isSetting = false
  weak var bar: UISearchBar?
  lazy var controller: UISearchController = {
    let c = UISearchController(searchResultsController: nil)
    c.obscuresBackgroundDuringPresentation = false
    c.searchResultsUpdater = self; c.delegate = self; c.searchBar.delegate = self
    return c
  }()
  func present() { if let bar { bar.isHidden = false; bar.becomeFirstResponder() } else { controller.isActive = true; controller.searchBar.becomeFirstResponder() } }
  func dismiss() { if let bar { searchBarCancelButtonClicked(bar) } else { controller.isActive = false } }
  func updateSearchResults(for c: UISearchController) { if !isSetting { left(c.searchBar); typed(c.searchBar.text ?? "") } }
  private func left(_ b: UISearchBar) { tokened(b.searchTextField.tokens.compactMap { $0.representedObject as? AnyHashable }) }
  func willPresentSearchController(_ c: UISearchController) { activated(true) }
  func didDismissSearchController(_ c: UISearchController) { activated(false) }
  func searchBarTextDidBeginEditing(_ b: UISearchBar) { if b === bar { b.setShowsCancelButton(true, animated: true); activated(true) } }
  func searchBar(_ b: UISearchBar, textDidChange t: String) { if b === bar && !isSetting { left(b); typed(t) } }
  func searchBarCancelButtonClicked(_ b: UISearchBar) { if b === bar { b.text = ""; b.setShowsCancelButton(false, animated: true); b.resignFirstResponder(); activated(false) } }
  /// UIKit has nothing for this: the runner's search bar tells it.
  @objc func _apxSearchBarDidChangeSelection(_ b: UISearchBar) { selected(b.searchTextField) }
  func searchBarSearchButtonClicked(_ b: UISearchBar) { b.resignFirstResponder(); submitted() }
  func searchBar(_ b: UISearchBar, selectedScopeButtonIndexDidChange i: Int) { scoped(i) }
}

extension View {
  nonisolated public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: prompt)) }
  nonisolated public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt))) }
  @_disfavoredOverload nonisolated public func searchable<S: StringProtocol>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: S) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: nil, placement: placement, prompt: Text(prompt))) }
  public func searchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: prompt)) }
  public func searchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt))) }
  @_disfavoredOverload public func searchable<S: StringProtocol>(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: S) -> some View { modifier(_ApxSearchModifier(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt))) }
  nonisolated public func searchable<S: View>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil, @ViewBuilder suggestions: () -> S) -> some View { searchable(text: text, placement: placement, prompt: prompt).searchSuggestions(suggestions) }
  nonisolated public func searchable<S: View>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey, @ViewBuilder suggestions: () -> S) -> some View { searchable(text: text, placement: placement, prompt: prompt).searchSuggestions(suggestions) }
  @_disfavoredOverload nonisolated public func searchable<V: View, S: StringProtocol>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: S, @ViewBuilder suggestions: () -> V) -> some View { searchable(text: text, placement: placement, prompt: prompt).searchSuggestions(suggestions) }
  nonisolated public func searchSuggestions<S: View>(@ViewBuilder _ suggestions: () -> S) -> some View { let v = AnyView(suggestions()); return modifier(_ApxSearchExtraModifier { $0.suggestions = v }) }
  nonisolated func _apxHidingSuggestions(_ hides: Bool) -> some View { modifier(_ApxSearchExtraModifier { $0.hides = hides }) }
  nonisolated public func searchCompletion(_ completion: String) -> some View { modifier(_ApxCompletionModifier(text: completion)) }
  nonisolated public func searchScopes<V: Hashable, S: View>(_ scope: Binding<V>, @ViewBuilder scopes: () -> S) -> some View { searchScopes(scope, activation: .automatic, scopes) }
  nonisolated public func searchScopes<V: Hashable, S: View>(_ scope: Binding<V>, activation: SearchScopeActivation, @ViewBuilder _ scopes: () -> S) -> some View {
    let v = AnyView(scopes())
    return modifier(_ApxSearchExtraModifier { $0.scopes = v; $0.activation = activation; $0.scope = ({ AnyHashable(scope.wrappedValue) }, { if let x = $0.base as? V { scope.wrappedValue = x } }) })
  }
  public func searchFocused(_ binding: FocusState<Bool>.Binding) -> some View { modifier(_ApxSearchExtraModifier { $0.focus = ({ binding.wrappedValue }, { binding.wrappedValue = $0 }) }) }
  public func searchPresentationToolbarBehavior(_ behavior: SearchPresentationToolbarBehavior) -> some View { modifier(_ApxSearchExtraModifier { $0.avoids = behavior.avoids }) }
}
/// A suggestion that is tapped puts its text into the field.
private struct _ApxCompletionModifier: ViewModifier {
  let text: String
  @Environment(\.completesSearch) private var completes
  func body(content: Content) -> some View { Button(action: { completes?.run(text) }) { content }.buttonStyle(_ApxSuggestionStyle()) }
}
struct _ApxSuggestionStyle: PrimitiveButtonStyle { func makeBody(configuration: Configuration) -> some View { _ApxLookButton(configuration: configuration, look: _ApxButtonLook(isPlain: true)) } }
#endif
