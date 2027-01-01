// TabView: a bar with tabs, or pages to swipe through. What stands in it is told apart by its type before any of it becomes a node, so that a
// tab is made when the user first goes there.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

@_silgen_name("ApxSymbolAspect") private func symbolAspect(_ name: NSString) -> CGFloat  // 0: nothing draws it

// MARK: What is in one

struct _ApxTabItem {
  /// Its place among the others, and the id where a ForEach made it.
  var id: AnyHashable, tag: AnyHashable? = nil, view: AnyView, label: AnyView? = nil, badge: Text? = nil, isSearch = false
  /// `isHidden`: not in the bar, but its view keeps what it has.
  var isSearchTab = false, isDisabled = false, isHidden = false, names = _ApxTabNames()
  /// Modifiers for the button in the bar, the innermost first.
  var onButton: [(AnyView) -> AnyView] = [], isSpring = false
  /// Of a section, whose header is the label: its tabs, and what was said of all of them.
  var children: [_ApxTabItem]? = nil, changes: [(inout _ApxTabItem) -> Void] = [], side = _ApxTabForSide()
}
/// A view that is only structure around tabs. Called while the TabView is brought up to date, so what the app's closures read is watched.
protocol _ApxManyTabs { func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) }
private func _apxTabs(_ v: Any, _ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) {
  if let m = v as? _ApxManyTabs { m.tabs(at, &out, n); return }
  guard let w = v as? any View else { return }
  var i = _ApxTabItem(id: AnyHashable(at), view: AnyView(w)), x: Any = w
  // From the outside in, the outermost of a kind counts.
  while true {
    if let m = x as? _ApxModified {
      if i.tag == nil, let t = m.change as? _ApxTagged { i.tag = t.tagged }
      if i.label == nil, let l = m.change as? _ApxTabItemModifier { i.label = l.label }
      if i.badge == nil, let b = m.change as? _TraitWritingModifier<_ApxBadgeKey> { i.badge = b.value?.text }
      x = m.around
    } else if let a = x as? AnyView, let b = a.box as? _ApxBoxed { x = b.inside } else { break }
  }
  out.append(i)
}
protocol _ApxModified { var around: Any { get }; var change: Any { get } }
extension ModifiedContent: _ApxModified { var around: Any { content }; var change: Any { modifier } }
protocol _ApxBoxed { var inside: Any { get } }
extension _ApxViewBox: _ApxBoxed { var inside: Any { view } }
protocol _ApxTagged { var tagged: AnyHashable? { get } }
extension _TagTraitWritingModifier: _ApxTagged { var tagged: AnyHashable? { _apxPlain(value) } }
extension _TraitWritingModifier: _ApxTagged { var tagged: AnyHashable? { (value as? _ApxTagValue)?.tag } }
protocol _ApxTagValue { var tag: AnyHashable? { get } }
extension TagValueTraitKey.Value: _ApxTagValue { var tag: AnyHashable? { if case .tagged(let v) = self { return _apxPlain(v) }; return nil } }
/// `x` and an optional with x in it are the same tag.
private protocol _ApxMaybe { var some: Any? { get } }
extension Optional: _ApxMaybe { fileprivate var some: Any? { map { $0 } } }
func _apxPlain<V: Hashable>(_ v: V) -> AnyHashable {
  if let o = v as? _ApxMaybe { guard let s = o.some as? any Hashable else { return AnyHashable(v) }; return _apxPlain(s) }
  return (v as? AnyHashable) ?? AnyHashable(v)
}

extension TupleView: _ApxManyTabs { func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) { for (i, p) in parts.enumerated() { _apxTabs((p.box as! _ApxBoxed).inside, at + [i], &out, n) } } }
extension Group: _ApxManyTabs where Content: View { func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) { _apxTabs(content, at, &out, n) } }
extension Optional: _ApxManyTabs where Wrapped: View { func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) { if let v = self { _apxTabs(v, at, &out, n) } } }
extension _ConditionalContent: _ApxManyTabs where TrueContent: View, FalseContent: View {
  func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) { switch storage { case .trueContent(let v): _apxTabs(v, at + [true], &out, n); case .falseContent(let v): _apxTabs(v, at + [false], &out, n) } }
}
extension EmptyView: _ApxManyTabs { func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) {} }
extension ForEach: _ApxManyTabs where Content: View {
  func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) {
    for x in data {
      let i = id(x), first = out.count
      _apxTabs(content(x), at + [AnyHashable(i)], &out, n)
      // As in a Picker the id is the tag of a view that has none.
      if out.count == first + 1 && out[first].tag == nil { out[first].tag = _apxPlain(i) }
    }
  }
}

/// Text alone, for a tab that is a view of the app's own with a `tabItem` in its body: only its tree knows then.
enum _ApxTabItemKey: PreferenceKey {
  static var defaultValue: [AnyView] { [] }
  static func reduce(value: inout [AnyView], nextValue: () -> [AnyView]) { value += nextValue() }
}
struct _ApxTabItemModifier: ViewModifier {
  typealias Body = Never
  let label: AnyView
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _PreferenceWritingModifier<_ApxTabItemKey>._apxNode(.init(value: [m.label]), c, old, cx) }
}
extension View {
  nonisolated public func tabItem<V: View>(@ViewBuilder _ label: () -> V) -> some View { modifier(_ApxTabItemModifier(label: AnyView(label()))) }
}

// MARK: TabView

public struct TabView<SelectionValue: Hashable, Content: View>: View {
  public typealias Body = Never
  let selection: Binding<SelectionValue>?, content: Content
  nonisolated public init(selection: Binding<SelectionValue>?, @ViewBuilder content: () -> Content) { self.selection = selection; self.content = content() }
  nonisolated public init<C: TabContent>(selection: Binding<SelectionValue>, @TabContentBuilder<SelectionValue> content: () -> C) where Content == TabContentBuilder<SelectionValue>.Content<C> {
    self.selection = selection; self.content = TabContentBuilder<SelectionValue>.Content(content: content())
  }
  nonisolated public init<C: TabContent>(@TabContentBuilder<Never> content: () -> C) where SelectionValue == Never, Content == TabContentBuilder<Never>.Content<C> {
    selection = nil; self.content = TabContentBuilder<Never>.Content(content: content())
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let s = v.selection
    let make: (_ApxNode) -> _ApxTabs = { n in
      var items: [_ApxTabItem] = []
      if let c = v.content as? _ApxTabContents { c.items(&items, n) } else { _apxTabs(v.content, [], &items, n) }
      var t = _ApxTabs(items: items, selected: s.map { _apxPlain($0.wrappedValue) })
      if let s { t.select = { if let x = $0.base as? SelectionValue ?? $0 as? SelectionValue, x != s.wrappedValue { s.wrappedValue = x } } }
      t.tag = { n in
        guard case .tagged(let x)? = n.trait(TagValueTraitKey<SelectionValue>.self) else { return nil }
        return _apxPlain(x)
      }
      return t
    }
    if let p = cx.environment.tabStyle.page {
      let n = old as? _ApxPagesNode ?? _ApxPagesNode(cx)
      n.context = cx; n.index = p; n.isVertical = cx.environment.tabStyle.isVertical; n.make = make; n.update(); return n
    }
    let n = old as? _ApxTabsNode ?? _ApxTabsNode(cx)
    n.context = cx; n.make = make; n.update(); return n
  }
}
extension TabView where SelectionValue == Int { nonisolated public init(@ViewBuilder content: () -> Content) { selection = nil; self.content = content() } }
struct _ApxTabs {
  var items: [_ApxTabItem], selected: AnyHashable? = nil, select: ((AnyHashable) -> Void)? = nil, tag: (_ApxNode) -> AnyHashable? = { _ in nil }
}

final class _ApxTabPlate: _UIHostingView<AnyView> { var isSpring = false }
final class _ApxTabBarController: UITabBarController, UITabBarControllerDelegate {
  weak var node: _ApxTabsNode?
  func tabBarController(_ t: UITabBarController, shouldSelect c: UIViewController) -> Bool {
    // As on a phone the tab that is shown goes back to its first page.
    if !c.tabBarItem.isEnabled { return false }
    if c === selectedViewController { func look(_ c: UIViewController) { for x in c.children { if let n = x as? _ApxNavigationController { n.stack?.popToRoot() } else { look(x) } } }; look(c) }
    return true
  }
  func tabBarController(_ t: UITabBarController, didSelect c: UIViewController) { node?.selectedByUser() }
  override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); node?.arranged() }
  func tabBarControllerWillBeginEditing(_ t: UITabBarController) { node?.side?.begin() }
  func tabBarController(_ t: UITabBarController, visibilityDidChangeFor tabs: [UITab]) { node?.side?.done(tabs) }
  func tabBarController(_ t: UITabBarController, displayOrderDidChangeFor g: UITabGroup) { node?.side?.ordered(g) }
  func tabBarControllerDidEndEditing(_ t: UITabBarController) { node?.side?.finish() }
}
final class _ApxTabsNode: _ApxContainerNode {
  private let tabs = _ApxTabBarController()
  var make: ((_ApxNode) -> _ApxTabs)!
  private var inside = _ApxTabInside(), before = 0
  private var now = _ApxTabs(items: []), made: [AnyHashable: _ApxPageController] = [:], order: [_ApxPageController] = [], hasOwnView: Set<AnyHashable> = []
  override init(_ cx: _ApxContext) {
    super.init(cx)
    tabs.node = self; tabs.delegate = tabs
    if UIDevice.current.userInterfaceIdiom == .pad, #available(iOS 18, *) { side = _ApxTabSide(self, tabs) }
    enter()
  }
  /// On an iPad the tabs stand at the top or in a sidebar.
  private(set) var side: _ApxTabSide?
  var customization: Binding<TabViewCustomization>? { extras?.find(\.customization) }
  private var placement: TabBarPlacement { side?.placement ?? .bottomBar }
  private var shownAt: TabBarPlacement?
  /// The bar has been laid out. What the pages are told of its place may be another now.
  fileprivate func arranged() {
    if isAlive, let shownAt, shownAt != placement { invalidate() }
    dressButtons()
  }
  override var controller: UIViewController { tabs }
  override var page: _ApxPageController? { index < order.count ? order[index] : nil }
  override var pages: [_ApxPageController] { order }
  private var index = 0
  override func end() { if isAlive { for p in made.values where !order.contains(p) { p.host?.end() }; for v in plates.values { v.host.end() }; plates = [:]; accessory?.host.end(); accessory = nil; side?.end(); extras?.listen(nil) }; super.end() }

  override func update() {
    var t = _apxTracking(self) { make(self) }, next: [AnyHashable: _ApxPageController] = [:]
    let e = context.environment, at = placement, within = inside.of(e, at)
    shownAt = at
    let tree = t.items
    t.items = _apxFlat(tree, isWide: side != nil)
    for x in t.items where x.isHidden { if let p = made[x.id] { next[x.id] = p } }
    t.items.removeAll(where: \.isHidden)
    for (i, x) in t.items.enumerated() {
      if next[x.id] != nil { _apxWarn("two tabs of a TabView with one id"); continue }
      let p = made[x.id] ?? _ApxPageController(self)
      next[x.id] = p
      if made[x.id] == nil { p.setShown(false); p.changed = { [weak self, weak p] in if let self, let p, p === self.page { self.bar() } } }
      p.show(x.view, within)
      var label = x.label
      if label == nil {
        // It may be in the body of the tab's own view.
        p.make()
        if let r = p.host?.root {
          let l = r.preference(_ApxTabItemKey.self) ?? []
          label = l.first; t.items[i].label = label
          if l.count > 1 { _apxGap("a view with several tabs in its body, of which the first is shown") }
          if t.items[i].tag == nil, let f = r.children.first?.elements.first { t.items[i].tag = t.tag(f); if t.items[i].badge == nil { t.items[i].badge = f.trait(_ApxBadgeKey.self)??.text } }
        }
      }
      show(label, t.items[i].badge, x.isSearch, on: p.tabBarItem, e)
      if p.tabBarItem.isEnabled == x.isDisabled { p.tabBarItem.isEnabled = !x.isDisabled }
      x.names.write(to: p.tabBarItem, e)
    }
    for (id, p) in made where next[id] == nil && !order.contains(p) { p.host?.end() }      // it was hidden, so the bar does not have it
    now = t; made = next
    let all = t.items.compactMap { next[$0.id] }
    if all != order {
      let shown = page, gone = order.filter { !all.contains($0) }
      order = all
      if side == nil { tabs.setViewControllers(all, animated: false) }
      for p in gone { if made.values.contains(where: { $0 === p }) { p.setShown(false) } else { p.host?.end() } }
      if t.select == nil, let shown, let i = all.firstIndex(of: shown) { index = i }
      index = min(index, max(0, all.count - 1))
    }
    // UNDOCUMENTED: a selection that no tab has leaves the one that is shown.
    if let s = t.selected, let i = t.items.firstIndex(where: { $0.tag == s }) { index = i }
    side?.show(tree, found: t.items, pages: made, e, e.tabExtras)
    if order.isEmpty { return }
    if let side { if let t = side.tab(now.items[index].id), tabs.selectedTab !== t { tabs.selectedTab = t } }
    else if tabs.selectedIndex != index { tabs.selectedIndex = index }
    beside(within)
    shown()
  }
  private var accessory: _ApxAccessoryView?, extras: _ApxTabExtras?
  private func beside(_ e: EnvironmentValues) {
    let x = context.environment.tabExtras
    if x !== extras {
      extras?.listen(nil); extras = x
      x?.listen { [weak self] in if let self, self.isAlive { if self.side == nil { self.beside(self.inside.of(self.context.environment, .bottomBar)) } else { self.invalidate() } } }
    }
    let how: UITabBarController.MinimizeBehavior = switch context.environment.tabBarMinimizing._apx.name { case "onScrollDown": .onScrollDown; case "onScrollUp": .onScrollUp; case "never": .never; default: .automatic }
    if tabs.tabBarMinimizeBehavior != how { tabs.tabBarMinimizeBehavior = how }
    guard let v = x?.find(\.accessory) else {
      if let accessory { tabs.setBottomAccessory(nil, animated: tabs.viewIfLoaded?.window != nil); accessory.host.end(); self.accessory = nil }
      return
    }
    if let accessory { accessory.show(v, e); return }
    let a = _ApxAccessoryView(rootView: AnyView(EmptyView()))
    a.host.owner = self; a.host.controller = tabs; accessory = a
    a.show(v, e)
    tabs.setBottomAccessory(UITabAccessory(contentView: a), animated: tabs.viewIfLoaded?.window != nil)
  }
  private func shown() {
    for (i, p) in order.enumerated() where i != index { p.setShown(false) }
    page?.setShown(true)
    bar(); dressButtons()
    context.host.schedule(looking: true)
  }
  /// A view that nobody sees over each button whose tab has something for it. The touches are the button's.
  private var plates: [AnyHashable: _ApxTabPlate] = [:]
  fileprivate func dressButtons() {
    if !isAlive || tabs.viewIfLoaded?.window == nil { return }
    var next: [AnyHashable: _ApxTabPlate] = [:]
    for x in now.items + (side?.sections ?? []) where !x.onButton.isEmpty || x.isSpring {
      func below() -> UIView? { made[x.id].flatMap { tabs.tabBar.perform(NSSelectorFromString("_apxViewOf:"), with: $0.tabBarItem)?.takeUnretainedValue() as? UIView } }
      guard let b = side == nil ? below() : side!.view(of: x.id) else { continue }
      let v = plates[x.id] ?? _ApxTabPlate(rootView: AnyView(EmptyView()))
      next[x.id] = v; v.isSpring = x.isSpring
      if plates[x.id] == nil { v.keepsToSafeArea = false; v.isUserInteractionEnabled = false; v.accessibilityElementsHidden = true; v.host.owner = self }
      let e = context.environment
      if v.given.head !== e.head { v.given = e }
      if v.superview !== b { b.addSubview(v) }
      if v.frame != b.bounds { v.frame = b.bounds }
      v.rootView = x.onButton.reduce(AnyView(Color.clear)) { $1($0) }
      v.make()
      v.host.root.map { r in
        func look(_ n: _ApxNode) { (n as? _ApxDragWrapper)?.hand?.stand(in: b); n.below.forEach(look) }
        look(r)
      }
    }
    for (id, v) in plates where next[id] == nil { v.removeFromSuperview(); v.host.end() }
    plates = next
  }
  func selectedByUser() {
    guard let c = tabs.selectedViewController as? _ApxPageController, let i = order.firstIndex(of: c) else { return }
    if i != index { before = index }
    defer { search(i) }
    if let select = now.select {
      guard let tag = now.items[i].tag else { _apxWarn("a tab without a tag, in a TabView with a selection"); index = i; shown(); return }
      index = i
      select(tag); shown()
      invalidate()                                     // the app may have kept another one
    } else { index = i; shown() }
  }
  /// `tabViewSearchActivation(.searchTabSelection)`: the field comes with the tab, and without it the tab before comes back.
  private func search(_ i: Int) {
    guard context.environment.tabSearchActivation.followsTab, i < now.items.count, now.items[i].isSearchTab else { return }
    after(.presentation) { [weak self] in
      guard let self, self.isAlive, let s = _apxSearch(of: self, self.page?.host?.root) else { return }
      s.dismissed = { [weak self] in
        guard let self, self.isAlive, self.index == i, self.before < self.order.count else { return }
        if let side = self.side { self.tabs.selectedTab = side.tab(self.now.items[self.before].id) } else { self.tabs.selectedIndex = self.before }
        self.selectedByUser()
      }
      s.present()
    }
  }
  /// What the shown page says about the bar.
  private func bar() {
    guard let l = page?.host?.root?.preference(_ApxPageLookKey.self) else { return }
    let b = tabs.tabBar, hidden = l.bars["tabBar"] == .hidden
    if b.isHidden != hidden { b.isHidden = hidden; tabs.view.setNeedsLayout() }
    let s: UIUserInterfaceStyle = l.schemes["tabBar"].map { $0 == .dark ? .dark : .light } ?? .unspecified
    if b.overrideUserInterfaceStyle != s { b.overrideUserInterfaceStyle = s }
    let fill = l.fills["tabBar"]?.box.fill(context.environment, 0), v = l.backgrounds["tabBar"], new = "\(fill.map { "\($0.uiColor)" } ?? "") \(v.map { "\($0)" } ?? "")"
    if new != background {
      background = new
      if fill == nil && (v == nil || v == .automatic) { b.standardAppearance = UITabBarAppearance(); b.scrollEdgeAppearance = nil } else {
        let a = _apxBarAppearance(UITabBarAppearance(), fill, v)
        b.standardAppearance = a; b.scrollEdgeAppearance = v == .visible || v == .hidden ? a : nil
      }
    }
    let tint = context.environment.tintStyle.box.fill(context.environment, 0).uiColor
    if b.tintColor != tint { b.tintColor = tint }
  }
  private var background = " "

  /// `fills`: symbols are filled in a tab bar, as documented for `symbolVariants`, and have the bar's size. UNDOCUMENTED: not on an iPad.
  func look(_ label: AnyView?, _ badge: Text?, _ isSearch: Bool, _ e: EnvironmentValues, fills: Bool) -> (title: String?, image: UIImage?, badge: String?) {
    var title: String?, image: UIImage?
    if let label {
      let h = _ApxHiddenTree(self) {}
      h.show(label, e)
      if let r = h.root {
        title = _apxTitle(r)
        func look(_ n: _ApxNode) { if image == nil { if let v = n.view as? UIImageView { image = v.image } else { n.children.forEach(look) } } }
        look(r)
      }
      h.end()
    }
    if isSearch && (title ?? "").isEmpty { title = "Search" }
    if isSearch && image == nil { image = UIImage(systemName: "magnifyingglass") }
    if fills, let i = image, i.isSymbolImage, let n = i.value(forKey: "symbol") as? String { let f = n.hasSuffix(".fill") ? n : n + ".fill"; image = UIImage(systemName: symbolAspect(f as NSString) > 0 ? f : n) }
    return (title, image, badge?.string(e))
  }
  private func show(_ label: AnyView?, _ badge: Text?, _ isSearch: Bool, on item: UITabBarItem, _ e: EnvironmentValues) {
    let (title, image, b) = look(label, badge, isSearch, e, fills: true)
    if item.title != title { item.title = title }
    if let image, item.image != image, item.image == nil || item.image !== image { item.image = image }
    if item.badgeValue != b { item.badgeValue = b }
  }
}

// MARK: Pages

final class _ApxPagesView: UIView, UIScrollViewDelegate {
  let scroll = UIScrollView(), dots = UIPageControl()
  var moved: () -> Void = {}, arranged: () -> Void = {}, scrolled: () -> Void = {}, picked: (Int) -> Void = { _ in }
  init() {
    super.init(frame: .zero)
    scroll.isPagingEnabled = true; scroll.showsHorizontalScrollIndicator = false; scroll.showsVerticalScrollIndicator = false
    scroll.contentInsetAdjustmentBehavior = .never; scroll.delegate = self
    addSubview(scroll); addSubview(dots)
    dots.addAction(UIAction { [weak self] _ in if let self { self.picked(Int(self.dots.currentPage)) } }, for: .valueChanged)
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  override func layoutSubviews() { super.layoutSubviews(); arranged() }
  func scrollViewDidScroll(_ s: UIScrollView) { scrolled() }
  func scrollViewDidEndDecelerating(_ s: UIScrollView) { moved() }
  func scrollViewDidEndDragging(_ s: UIScrollView, willDecelerate d: Bool) { if !d { moved() } }
}
final class _ApxPagesNode: _ApxLeaf<_ApxPagesView> {
  var make: ((_ApxNode) -> _ApxTabs)!, index = "automatic", isVertical = false
  private var inside = _ApxTabInside()
  private var now = _ApxTabs(items: []), made: [AnyHashable: _UIHostingView<AnyView>] = [:], at = 0, wasLaidOut = false
  init(_ cx: _ApxContext) {
    super.init(_ApxPagesView(), cx)
    ui.moved = { [weak self] in self?.settled() }
    ui.arranged = { [weak self] in self?.layout() }
    ui.scrolled = { [weak self] in self?.fill() }
    ui.picked = { [weak self] i in self?.go(i, true); self?.tell() }
  }
  override var trees: [_ApxHost] { made.values.map(\.host) }
  override var shownTrees: [_ApxHost] { at < now.items.count ? made[now.items[at].id].map { [$0.host] } ?? [] : [] }
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width ?? 320, height: p.height ?? 320) }
  override func preference<K: PreferenceKey>(_ k: K.Type) -> K.Value? { k == _ApxTabItemKey.self ? nil : orLater(shownTrees.first?.root?.preference(k)) }

  override func update() {
    let was = at < now.items.count ? now.items[at].id : nil
    now = _apxTracking(self) { make(self) }
    let hidden = Set(now.items.filter(\.isHidden).map(\.id))
    now.items.removeAll(where: \.isHidden)
    if let s = now.selected { if let i = now.items.firstIndex(where: { $0.tag == s }), i != at || now.items[i].id != was { go(i, was != nil && now.items[i].id != was) } }
    else if let was, let i = now.items.firstIndex(where: { $0.id == was }), i != at { go(i, false) }
    at = min(at, max(0, now.items.count - 1))
    let there = Set(now.items.map(\.id))
    for (id, v) in made { v.isHidden = hidden.contains(id) }
    for (id, v) in made where !there.contains(id) && !hidden.contains(id) { v.removeFromSuperview(); v.host.end(); made[id] = nil }
    for x in now.items { if let v = made[x.id] { give(v, x) } }
    ui.dots.numberOfPages = now.items.count; ui.dots.currentPage = at
    let plate: UIPageControl.BackgroundStyle = switch context.environment.pageIndexPlate { case "always", "interactive": .prominent; case "never": .minimal; default: .automatic }
    if ui.dots.backgroundStyle != plate { ui.dots.backgroundStyle = plate }
    ui.dots.isHidden = index == "never" || isVertical || (index == "automatic" && now.items.count < 2)
    ui.setNeedsLayout()
  }
  private func give(_ v: _UIHostingView<AnyView>, _ x: _ApxTabItem) { let e = inside.of(context.environment, .pageIndicator); if v.given.head !== e.head { v.given = e }; v.rootView = x.view }
  private var step: CGFloat { isVertical ? ui.bounds.height : ui.bounds.width }
  /// UNDOCUMENTED: from right to left the next page comes from the left, as the text goes. The first one is at the far right then.
  private var isTurned: Bool { !isVertical && context.environment.layoutDirection == .rightToLeft }
  private var wasTurned = false
  /// Which one from the left, or from the top, the page `i` is, and the other way round.
  private func seat(_ i: Int) -> Int { isTurned ? now.items.count - 1 - i : i }
  private func offset(_ i: Int) -> CGPoint { let o = step * CGFloat(seat(i)); return isVertical ? CGPoint(x: 0, y: o) : CGPoint(x: o, y: 0) }
  private func layout() {
    if step <= 0 { return }
    let b = ui.bounds, n = CGFloat(now.items.count), content = isVertical ? CGSize(width: b.width, height: b.height * n) : CGSize(width: b.width * n, height: b.height)
    if ui.scroll.frame != b || ui.scroll.contentSize != content || !wasLaidOut || wasTurned != isTurned {
      wasTurned = isTurned
      ui.scroll.frame = b; ui.scroll.contentSize = content
      ui.scroll.contentOffset = offset(at)
      wasLaidOut = true
    }
    let d = ui.dots.sizeThatFits(b.size)
    ui.dots.frame = CGRect(x: (b.width - d.width) / 2, y: b.height - d.height, width: d.width, height: d.height)
    fill()
  }
  /// Makes the pages that can be seen, and keeps them.
  private func fill() {
    if step <= 0 || now.items.isEmpty { return }
    let o = (isVertical ? ui.scroll.contentOffset.y : ui.scroll.contentOffset.x) / step
    let first = max(0, Int(o.rounded(.down))), last = min(now.items.count - 1, Int(o.rounded(.up)))
    for (i, x) in now.items.enumerated() {
      let f = CGRect(origin: offset(i), size: ui.bounds.size)
      if let v = made[x.id] { if v.frame != f { v.frame = f }; continue }
      if seat(i) < first || seat(i) > last { continue }
      let v = _UIHostingView(rootView: x.view)
      v.keepsToSafeArea = false
      v.host.owner = self; v.host.controller = context.host.controller
      v.host.updated = { [weak self] in if let self, self.isAlive { self.context.host.schedule(looking: true) } }
      v.given = inside.of(context.environment, .pageIndicator); v.frame = f
      made[x.id] = v
      ui.scroll.addSubview(v)
    }
  }
  private func go(_ i: Int, _ animated: Bool) {
    if i == at && wasLaidOut { return }
    let was = at
    at = i
    if wasLaidOut { ui.scroll.setContentOffset(offset(i), animated: animated && ui.window != nil) }
    appear(was); ui.dots.currentPage = numericCast(i)
  }
  private func appear(_ was: Int) {
    if was != at, was < now.items.count, let r = made[now.items[was].id]?.host.root { _ApxAppearanceNode.show(false, below: r) }
    if at < now.items.count, let r = made[now.items[at].id]?.host.root { _ApxAppearanceNode.show(true, below: r) }
  }
  private func settled() {
    if step <= 0 { return }
    if now.items.isEmpty { return }
    let i = seat(min(max(0, Int(((isVertical ? ui.scroll.contentOffset.y : ui.scroll.contentOffset.x) / step).rounded())), now.items.count - 1)), was = at
    if i == at { return }
    at = i; appear(was); ui.dots.currentPage = numericCast(i); tell()
  }
  private func tell() { if at < now.items.count, let t = now.items[at].tag { now.select?(t) } }
  override func end() { if isAlive { for v in made.values { v.host.end() } }; super.end() }
}

// MARK: Styles

struct _ApxTabStyle: Equatable { var page: String?, isVertical = false, isAdaptable = false }
extension EnvironmentValues {
  private enum Style {}
  var tabStyle: _ApxTabStyle { get { self[_ApxKey(Style.self, _ApxTabStyle())] } set { self[_ApxKey(Style.self, _ApxTabStyle())] = newValue } }
}
struct _ApxTabStyleModifier: ViewModifier {
  typealias Body = Never
  let style: _ApxTabStyle
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0.tabStyle = m.style } }
}
public protocol TabViewStyle {}
public protocol IndexViewStyle {}
public struct DefaultTabViewStyle: TabViewStyle { nonisolated public init() {} }
public struct SidebarAdaptableTabViewStyle: TabViewStyle { nonisolated public init() {} }
public struct TabBarOnlyTabViewStyle: TabViewStyle { nonisolated public init() {} }
public struct VerticalPageTabViewStyle: TabViewStyle { nonisolated public init() {} }
public struct PageTabViewStyle: TabViewStyle {
  public struct IndexDisplayMode: Sendable {
    let name: String
    public static var automatic: IndexDisplayMode { IndexDisplayMode(name: "automatic") }
    public static var always: IndexDisplayMode { IndexDisplayMode(name: "always") }
    public static var never: IndexDisplayMode { IndexDisplayMode(name: "never") }
  }
  let mode: IndexDisplayMode
  nonisolated public init(indexDisplayMode: IndexDisplayMode = .automatic) { mode = indexDisplayMode }
}
public struct PageIndexViewStyle: IndexViewStyle {
  public struct BackgroundDisplayMode: Sendable {
    let name: String
    public static var automatic: BackgroundDisplayMode { BackgroundDisplayMode(name: "automatic") }
    public static var always: BackgroundDisplayMode { BackgroundDisplayMode(name: "always") }
    public static var interactive: BackgroundDisplayMode { BackgroundDisplayMode(name: "interactive") }
    public static var never: BackgroundDisplayMode { BackgroundDisplayMode(name: "never") }
  }
  let mode: BackgroundDisplayMode
  nonisolated public init(backgroundDisplayMode: BackgroundDisplayMode = .automatic) { mode = backgroundDisplayMode }
}
extension View {
  nonisolated public func tabViewStyle<S: TabViewStyle>(_ style: S) -> some View {
    let page = (style as? PageTabViewStyle)?.mode.name ?? (style is VerticalPageTabViewStyle ? "never" : nil)
    return modifier(_ApxTabStyleModifier(style: _ApxTabStyle(page: page, isVertical: style is VerticalPageTabViewStyle, isAdaptable: style is SidebarAdaptableTabViewStyle)))
  }
  nonisolated public func indexViewStyle<S: IndexViewStyle>(_ style: S) -> some View { environment(\.pageIndexPlate, (style as? PageIndexViewStyle)?.mode.name ?? "automatic") }
  nonisolated public func tabBarMinimizeBehavior(_ behavior: TabBarMinimizeBehavior) -> some View { environment(\.tabBarMinimizing, behavior) }
  nonisolated public func tabViewBottomAccessory<C: View>(@ViewBuilder content: () -> C) -> some View { let v = AnyView(content()); return modifier(_ApxTabExtrasModifier { $0.accessory = v }) }
  nonisolated public func tabViewBottomAccessory<C: View>(isEnabled: Bool = true, @ViewBuilder content: () -> C) -> some View { let v = isEnabled ? AnyView(content()) : nil; return modifier(_ApxTabExtrasModifier { $0.accessory = v }) }
}

// MARK: Beside the bar

/// What a TabView gets from the views around it, as one object, so that a new accessory is no new environment for all pages.
final class _ApxTabExtras {
  var accessory: AnyView?, header: AnyView?, footer: AnyView?, bottom: AnyView?, toolbar: (() -> [_ApxBarEntry])?
  var customization: Binding<TabViewCustomization>?, placement: AdaptableTabBarPlacement?
  /// What the modifiers further out say: of two for the same the inner one counts.
  var outer: _ApxTabExtras?
  func find<V>(_ k: KeyPath<_ApxTabExtras, V?>) -> V? { self[keyPath: k] ?? outer?.find(k) }
  func listen(_ f: (() -> Void)?) { changed = f; outer?.listen(f) }
  private(set) var changed: (() -> Void)?
}
extension EnvironmentValues {
  private enum Extras {}
  private enum Minimizing {}
  private enum Plate {}
  var tabExtras: _ApxTabExtras? { get { self[_ApxKey(Extras.self, nil)] } set { self[_ApxKey(Extras.self, nil)] = newValue } }
  var tabBarMinimizing: TabBarMinimizeBehavior { get { self[_ApxKey(Minimizing.self, .automatic)] } set { self[_ApxKey(Minimizing.self, .automatic)] = newValue } }
  /// The name of a `PageIndexViewStyle.BackgroundDisplayMode`.
  var pageIndexPlate: String { get { self[_ApxKey(Plate.self, "automatic")] } set { self[_ApxKey(Plate.self, "automatic")] = newValue } }
}
struct _ApxTabExtrasModifier: ViewModifier {
  typealias Body = Never
  let set: (_ApxTabExtras) -> Void
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxTabExtrasNode ?? _ApxTabExtrasNode(cx)
    m.set(n.extras); n.show(c, cx); return n
  }
}
class _ApxTabExtrasNode: _ApxNode {
  final let extras = _ApxTabExtras()
  final func show<C: View>(_ c: C, _ cx: _ApxContext) {
    context = cx
    if from !== cx.environment.head || inner == nil { from = cx.environment.head; var e = cx.environment; extras.outer = e.tabExtras; e.tabExtras = extras; inner = e }
    extras.changed?()
    var down = cx; down.environment = inner!
    only(c, down)
  }
  var from: _ApxEnvironmentEntry?, inner: EnvironmentValues?
}
/// The accessory's content. Where it stands comes as a trait of UIKit's, and is a value of the environment for the views in it.
final class _ApxAccessoryView: _UIHostingView<AnyView> {
  required init(rootView: AnyView) { super.init(rootView: rootView); keepsToSafeArea = false }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  private var around = EnvironmentValues()
  func show(_ v: AnyView, _ e: EnvironmentValues) { if around.head !== e.head { around = e; place() }; rootView = v }
  private func place() {
    var e = around
    switch traitCollection.tabAccessoryEnvironment { case .inline: e.tabViewBottomAccessoryPlacement = .inline; case .regular: e.tabViewBottomAccessoryPlacement = .expanded; default: break }
    now = traitCollection.tabAccessoryEnvironment; given = e
  }
  private var now = UITabAccessory.Environment.unspecified
  override func traitCollectionDidChange(_ old: UITraitCollection?) {
    if traitCollection.tabAccessoryEnvironment != now { place() }
    super.traitCollectionDidChange(old)
  }
}

// MARK: Tab, TabSection

public protocol TabContent<TabValue> {
  associatedtype TabValue: Hashable  // documented with `where TabValue == Body.TabValue`, which no witness table tells of and `Never` does not fulfil
  associatedtype Body: TabContent
  @MainActor(unsafe) var body: Body { get }
  associatedtype _IdentifiedView: View
  @MainActor(unsafe) var _identifiedView: _IdentifiedView { get }
#if !APX_CLIENT
  static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode)
#endif
}
/// A tab, in a form that a protocol of the library can name.
public struct _ApxTabItem_ { var item: _ApxTabItem }
extension TabContent {
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    if Body.self == Never.self { _apxGap("the tab content \(Self.self)"); return }
    var s = s
    _apxAttachProperties(of: &s, n, 0x10000 * (out.count + 1))
    Body._apxPartOfTabs(s.body, at, &out, n)
  }
}
extension TabContent where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }
/// What the builder that Xcode puts into an app makes of a tab: it hands on the `_identifiedView` of each and not the tab itself, so that view still
/// carries it. No tree has it in it. Where a structure has a fixed layout the app counts on the same structure of views: an optional tab gives an optional view.
struct _ApxTabView<T: TabContent>: View, _ApxManyTabs {
  let tab: T
  var body: some View { EmptyView() }
  func tabs(_ at: [AnyHashable], _ out: inout [_ApxTabItem], _ n: _ApxNode) { var all: [_ApxTabItem_] = []; T._apxPartOfTabs(tab, at, &all, n); out += all.map(\.item) }
}
extension Never: TabContent {
  public typealias TabValue = Never
  public var _identifiedView: EmptyView { fatalError() }
}
protocol _ApxTabContents { func items(_ out: inout [_ApxTabItem], _ n: _ApxNode) }
extension TabContentBuilder.Content: _ApxTabContents {
  func items(_ out: inout [_ApxTabItem], _ n: _ApxNode) { var all: [_ApxTabItem_] = []; C._apxPartOfTabs(content, [], &all, n); out += all.map(\.item) }
}

public struct DefaultTabLabel: View { let title: Text?, image: Image?; public var body: some View { if let image { image }; if let title { title } } }
public struct TabRole: Hashable, Sendable { public static var search: TabRole { TabRole() } }
public struct Tab<Value, Content, Label> { let value: Value?, role: TabRole?, content: Content, label: Label }
extension Tab: TabContent where Value: Hashable, Content: View, Label: View {
  public typealias TabValue = Value
  public typealias Body = Never
  public var _identifiedView: some View { _ApxTabView(tab: self) }
  nonisolated public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(value, role, content, label()) }
  nonisolated public init(value: Value, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(value, nil, content, label()) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    let d = s.label as? DefaultTabLabel, isEmpty = d.map { $0.title == nil && $0.image == nil } ?? (s.label is EmptyView)
    let v = s.value.map { _apxPlain($0) }
    out.append(_ApxTabItem_(item: _ApxTabItem(id: AnyHashable(at + [v ?? AnyHashable("")]), tag: v, view: AnyView(s.content), label: AnyView(s.label), badge: nil, isSearch: s.role == .search && isEmpty, isSearchTab: s.role == .search)))
  }
}
extension Tab {
  nonisolated private init(_ v: Value?, _ r: TabRole?, _ c: () -> Content, _ l: Label) { value = v; role = r; content = c(); label = l }
}
// The names of these say which of them are for a tab with a value and which for one without, and that the label is what the initializer makes of it.
extension Tab where Value: Hashable, Content: View, Label: View {
  nonisolated public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, role, content, DefaultTabLabel(title: nil, image: nil)) }
  nonisolated public init(value: Value, @ViewBuilder content: () -> Content) where Label == EmptyView { self.init(value, nil, content, EmptyView()) }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, nil, content, DefaultTabLabel(title: Text(titleKey), image: Image(systemName: systemImage))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, role, content, DefaultTabLabel(title: Text(titleKey), image: Image(systemName: systemImage))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, image: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, nil, content, DefaultTabLabel(title: Text(titleKey), image: Image(image))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, role, content, DefaultTabLabel(title: Text(titleKey), image: Image(image))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, nil, content, DefaultTabLabel(title: Text(title), image: Image(systemName: systemImage))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, role, content, DefaultTabLabel(title: Text(title), image: Image(systemName: systemImage))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, value: Value, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, nil, content, DefaultTabLabel(title: Text(title), image: Image(image))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(value, role, content, DefaultTabLabel(title: Text(title), image: Image(image))) }
}
extension Tab where Value == Never, Content: View, Label: View {
  nonisolated public init(role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(nil, role, content, label()) }
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(nil, nil, content, label()) }
  nonisolated public init(role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, role, content, DefaultTabLabel(title: nil, image: nil)) }
  nonisolated public init(@ViewBuilder content: () -> Content) where Label == EmptyView { self.init(nil, nil, content, EmptyView()) }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, nil, content, DefaultTabLabel(title: Text(titleKey), image: Image(systemName: systemImage))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, role, content, DefaultTabLabel(title: Text(titleKey), image: Image(systemName: systemImage))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, image: String, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, nil, content, DefaultTabLabel(title: Text(titleKey), image: Image(image))) }
  nonisolated public init(_ titleKey: LocalizedStringKey, image: String, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, role, content, DefaultTabLabel(title: Text(titleKey), image: Image(image))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, nil, content, DefaultTabLabel(title: Text(title), image: Image(systemName: systemImage))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, role, content, DefaultTabLabel(title: Text(title), image: Image(systemName: systemImage))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, nil, content, DefaultTabLabel(title: Text(title), image: Image(image))) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image: String, role: TabRole?, @ViewBuilder content: () -> Content) where Label == DefaultTabLabel { self.init(nil, role, content, DefaultTabLabel(title: Text(title), image: Image(image))) }
}
/// On a phone the tabs of a section stand in the bar like the others, and its header nowhere. On an iPad it is one button of the bar and a part of the
/// sidebar. UNDOCUMENTED: without a header its tabs stand in the bar of an iPad too, as nothing could be on the button.
public struct TabSection<Header, Content, Footer, SelectionValue> { let header: Header, content: Content }
extension TabSection: TabContent where Header: View, Content: TabContent, Footer: View, SelectionValue == Content.TabValue {
  public typealias TabValue = SelectionValue
  public typealias Body = Never
  public var _identifiedView: some View { _ApxTabView(tab: self) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    var all: [_ApxTabItem_] = []
    Content._apxPartOfTabs(s.content, at, &all, n)
    if s.header is EmptyView { out += all; return }
    out.append(_ApxTabItem_(item: _ApxTabItem(id: AnyHashable(at + ["section"]), view: AnyView(EmptyView()), label: AnyView(s.header), children: all.map(\.item))))
  }
}
extension TabSection where Content: TabContent, SelectionValue: Hashable {
  nonisolated public init(@TabContentBuilder<SelectionValue> content: () -> Content, @ViewBuilder header: () -> Header) where Header: View, Footer == EmptyView { self.content = content(); self.header = header() }
  nonisolated public init(_ titleKey: LocalizedStringKey, @TabContentBuilder<SelectionValue> content: () -> Content) where Header == Text, Footer == EmptyView { self.content = content(); header = Text(titleKey) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @TabContentBuilder<SelectionValue> content: () -> Content) where Header == Text, Footer == EmptyView { self.content = content(); header = Text(title) }
}

public struct _TupleTabContent<TabValue: Hashable, C>: TabContent {
  public typealias Body = Never
  let value: C
  public init(_ value: C) { self.value = value }
  public var _identifiedView: TupleView<C> { TupleView(value) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    var all: [_ApxTabItem] = []
    func one<V: View>(_: V.Type, _ p: UnsafeRawPointer, _ i: Int) { _apxTabs(p.assumingMemoryBound(to: V.self).pointee, at + [i], &all, n) }
    withUnsafeBytes(of: s.value) { b in
      for (i, f) in _apxFields(C.self).enumerated() {
        guard let t = f.type as? any View.Type else { fatalError("tabs of \(C.self), which are not all views of tabs") }
        one(t, b.baseAddress! + f.offset, i)
      }
    }
    out += all.map { _ApxTabItem_(item: $0) }
  }
}
extension ForEach: TabContent where Content: TabContent {
  public typealias TabValue = Content.TabValue
  public var _identifiedView: ForEach<Data, ID, Content._IdentifiedView> { ForEach<Data, ID, Content._IdentifiedView>(data: data, content: { [content] in content($0)._identifiedView }, id: id) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) { for x in s.data { Content._apxPartOfTabs(s.content(x), at + [AnyHashable(s.id(x))], &out, n) } }
  nonisolated public init<V: Hashable>(_ data: Data, id: KeyPath<Data.Element, ID>, @TabContentBuilder<V> content: @escaping (Data.Element) -> Content) where V == Content.TabValue { self.init(data: data, content: content, id: { $0[keyPath: id] }) }
  nonisolated public init<V: Hashable>(_ data: Data, @TabContentBuilder<V> content: @escaping (Data.Element) -> Content) where V == Content.TabValue, Data.Element: Identifiable, ID == Data.Element.ID { self.init(data: data, content: content, id: { $0.id }) }
}
extension Optional: TabContent where Wrapped: TabContent {
  public typealias TabValue = Wrapped.TabValue
  public var _identifiedView: Wrapped._IdentifiedView? { map { $0._identifiedView } }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) { if let s { Wrapped._apxPartOfTabs(s, at, &out, n) } }
}
extension _ConditionalContent: TabContent where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue {
  public typealias TabValue = TrueContent.TabValue
  public var _identifiedView: _ConditionalContent<TrueContent._IdentifiedView, FalseContent._IdentifiedView> {
    switch storage { case .trueContent(let v): .init(storage: .trueContent(v._identifiedView)); case .falseContent(let v): .init(storage: .falseContent(v._identifiedView)) }
  }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    switch s.storage { case .trueContent(let v): TrueContent._apxPartOfTabs(v, at + [true], &out, n); case .falseContent(let v): FalseContent._apxPartOfTabs(v, at + [false], &out, n) }
  }
}
@resultBuilder public struct TabContentBuilder<TabValue: Hashable> {
  public struct Content<C: TabContent>: View { public typealias Body = Never; let content: C }
  @inlinable public static func buildExpression<Content: TabContent>(_ content: Content) -> Content where Content.TabValue == TabValue { content }
  @inlinable public static func buildBlock<C: TabContent>(_ content: C) -> C where C.TabValue == TabValue { content }
  @_disfavoredOverload @inlinable public static func buildBlock<each C: TabContent>(_ content: repeat each C) -> _TupleTabContent<TabValue, (repeat (each C)._IdentifiedView)> { _TupleTabContent((repeat (each content)._identifiedView)) }
  @inlinable public static func buildIf<C: TabContent>(_ content: C?) -> C? where C.TabValue == TabValue { content }
  public static func buildEither<T: TabContent, F: TabContent>(first: T) -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue { _ConditionalContent(storage: .trueContent(first)) }
  public static func buildEither<T: TabContent, F: TabContent>(second: F) -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue { _ConditionalContent(storage: .falseContent(second)) }
}
/// A change to the tabs of some content.
struct _ApxTabChange<C: TabContent>: TabContent {
  typealias TabValue = C.TabValue
  typealias Body = Never
  let content: C, change: (inout _ApxTabItem) -> Void
  var _identifiedView: some View { _ApxTabView(tab: self) }
  static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    let first = out.count
    C._apxPartOfTabs(s.content, at, &out, n)
    if first < out.count { for i in first ..< out.count { s.change(&out[i].item); if out[i].item.children != nil { out[i].item.changes.append(s.change) } } }
  }
}
extension TabContent {
  public func badge(_ count: Int) -> some TabContent<TabValue> { badge(count == 0 ? nil : Text("\(count)")) }
  public func badge(_ label: Text?) -> some TabContent<TabValue> { _ApxTabChange(content: self) { $0.badge = label } }
  public func badge(_ key: LocalizedStringKey?) -> some TabContent<TabValue> { badge(key.map { Text($0) }) }
  @_disfavoredOverload public func badge<S: StringProtocol>(_ label: S?) -> some TabContent<TabValue> { badge(label.map { Text($0) }) }
  public func hidden(_ hidden: Bool = true) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if hidden { $0.isHidden = true } } }
}
public struct TabBarMinimizeBehavior: _ApxTokened, Hashable { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension TabBarMinimizeBehavior {
  public static var onScrollDown: TabBarMinimizeBehavior { TabBarMinimizeBehavior(_apx: _ApxToken("onScrollDown")) }
  public static var automatic: TabBarMinimizeBehavior { TabBarMinimizeBehavior(_apx: _ApxToken("automatic")) }
  public static var onScrollUp: TabBarMinimizeBehavior { TabBarMinimizeBehavior(_apx: _ApxToken("onScrollUp")) }
  public static var never: TabBarMinimizeBehavior { TabBarMinimizeBehavior(_apx: _ApxToken("never")) }
}
#endif
