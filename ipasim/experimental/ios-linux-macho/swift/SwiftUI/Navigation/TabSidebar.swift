// A TabView on an iPad: its tabs as the objects that UIKit has for the bar at the top and the sidebar, with the sections as groups of them.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// What a tab or a section says for an iPad.
struct _ApxTabForSide {
  var id: String?, placement: TabPlacement?, isCollapsed: Bool?
  /// By the placement that they are for; the automatic one stands for both.
  var behaviors: [AdaptableTabBarPlacement: TabCustomizationBehavior] = [:], visibilities: [AdaptableTabBarPlacement: Visibility] = [:]
  var actions: [AnyView] = [], menu: [AnyView] = [], swipes: [_ApxSwipe] = []
  func behavior(_ p: AdaptableTabBarPlacement) -> TabCustomizationBehavior { behaviors[p] ?? behaviors[.automatic] ?? .automatic }
  /// nil: automatic
  func isShown(_ p: AdaptableTabBarPlacement) -> Bool? { switch visibilities[p] ?? visibilities[.automatic] ?? .automatic { case .visible: true; case .hidden: false; default: nil } }
}
/// The tabs one after the other, as a bar at the bottom has them. What was said of a section counts for each of its tabs.
func _apxFlat(_ all: [_ApxTabItem], isWide: Bool) -> [_ApxTabItem] {
  all.flatMap { s -> [_ApxTabItem] in
    guard let inside = s.children else { return [s] }
    return _apxFlat(inside, isWide: isWide).map { t in
      var x = t
      for f in s.changes { f(&x) }
      x.side = t.side
      if isWide { x.onButton = t.onButton }       // there the section has a button of its own
      return x
    }
  }
}

final class _ApxTabSide: NSObject, UITabBarController.Sidebar.Delegate {
  private weak var node: _ApxTabsNode?
  private let bar: UITabBarController
  private struct Kept { let tab: UITab; var item: _ApxTabItem, menu: _ApxMenuTree? }
  private var kept: [AnyHashable: Kept] = [:], names: [AnyHashable: String] = [:], named = 0
  private(set) var isArranging = false
  init(_ n: _ApxTabsNode, _ b: UITabBarController) {
    node = n; bar = b
    super.init()
    b.setValue(true, forKey: "_apxFlat"); b.setValue(true, forKey: "_apxKeepsNothing")
    b.sidebar.delegate = self
  }
  /// The sections, with the views that stand for them.
  var sections: [_ApxTabItem] { kept.values.map(\.item).filter { $0.children != nil } }
  func view(of id: AnyHashable) -> UIView? {
    guard let t = kept[id]?.tab else { return nil }
    return bar.perform(NSSelectorFromString("_apxViewOfTab:"), with: t)?.takeUnretainedValue() as? UIView
  }
  func tab(_ id: AnyHashable) -> UITab? { kept[id]?.tab }
  /// Where the tabs stand now.
  var placement: TabBarPlacement {
    if bar.traitCollection.horizontalSizeClass != .regular { return .bottomBar }
    return bar.sidebar.isAvailable && !bar.sidebar.isHidden ? .sidebar : .topBar
  }

  // MARK: The tabs

  private func name(_ x: _ApxTabItem) -> String {
    if let n = x.side.id { return n }
    if let n = names[x.id] { return n }
    named += 1; names[x.id] = "tab \(named)"; return names[x.id]!  // never one that was there before
  }
  /// `found`: the tabs as the bar of a phone would have them, with what the bodies of their own views say.
  func show(_ all: [_ApxTabItem], found: [_ApxTabItem], pages: [AnyHashable: _ApxPageController], _ e: EnvironmentValues, _ x: _ApxTabExtras?) {
    let isAdaptable = e.tabStyle.isAdaptable
    bar.mode = isAdaptable ? .tabSidebar : .tabBar
    let place: UITabBarController.Sidebar.Placement = switch x?.find(\.placement) { case .sidebar?: .sidebar; case .tabBar?: .tabBar; default: .automatic }
    if bar.sidebar.preferredPlacement != place { bar.sidebar.preferredPlacement = place }
    let binding = isAdaptable ? x?.find(\.customization) : nil, custom = binding?.wrappedValue
    var next: [AnyHashable: Kept] = [:]
    let said = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    func make(_ all: [_ApxTabItem], _ depth: Int) -> [UITab] {
      var made: [UITab] = []
      for i in all where !i.isHidden && next[i.id] == nil {
        guard let t = one(i, depth) else { continue }
        made.append(t)
      }
      return made
    }
    func one(_ i: _ApxTabItem, _ depth: Int) -> UITab? {
      let n = name(i), old = kept[i.id].flatMap { $0.tab.identifier == n ? $0 : nil }, tab: UITab
      if let children = i.children {
        let l = node!.look(i.label, i.badge, i.isSearch, e, fills: false)
        let g = old?.tab as? UITabGroup ?? UITabGroup(title: l.title ?? "", image: l.image, identifier: n, children: [], viewControllerProvider: nil)
        next[i.id] = Kept(tab: g, item: i, menu: nil)
        let inside = make(children, depth + 1)
        if !g.children.elementsEqual(inside, by: ===) { g.children = inside }
        put(l, on: g)
        g.isCollapsedByDefault = i.side.isCollapsed ?? false
        // UNDOCUMENTED: a section below another one is a part of it.
        g.sidebarAppearance = depth == 0 ? .rootSection : .automatic
        var tree: _ApxMenuTree?
        if !i.side.actions.isEmpty {
          tree = _ApxMenuTree(_ApxTabParts(all: i.side.actions), node!)
          g.sidebarActions = tree.map { t in _ApxMenuTree.actions(t).compactMap { _ApxMenuTree.element($0, stays: false) as? UIAction } } ?? []
        } else if !g.sidebarActions.isEmpty { g.sidebarActions = [] }
        next[i.id]!.menu = tree
        tab = g
      } else {
        guard let p = pages[i.id] else { return nil }
        if let o = old?.tab { tab = o } else {
          let make: (UITab) -> UIViewController = { _ in p }
          tab = i.isSearchTab ? UISearchTab(title: "", image: nil, identifier: n, viewControllerProvider: make) : UITab(title: "", image: nil, identifier: n, viewControllerProvider: make)
        }
        next[i.id] = Kept(tab: tab, item: i, menu: nil)
        let s = said[i.id] ?? i
        put(node!.look(s.label, s.badge, i.isSearch, e, fills: false), on: tab)
        let f = p.tabBarItem!
        if let b = tab.value(forKey: "_apxItem") as? UITabBarItem { i.names.write(to: b, e); if b.badgeValue != f.badgeValue { tab.badgeValue = f.badgeValue } }
      }
      if tab.isEnabled == i.isDisabled { tab.isEnabled = !i.isDisabled }
      settle(tab, i, depth, custom)
      return tab
    }
    let roots = make(all, 0)
    kept = next
    let known = Set(next.values.map(\.tab.identifier))
    names = names.filter { next[$0.key] != nil || pages[$0.key] != nil || known.contains($0.value) }
    if !bar.tabs.elementsEqual(roots, by: ===) { bar.setTabs(roots, animated: false) }
    if !isArranging {
      // What the app has added since the user arranged the bar comes after it.
      if let n = custom?.barOrder { bar.setValue(custom!.barSeen ?? n, forKey: "_apxBarSeen") }
      let b = custom?.barOrder; if bar.value(forKey: "_apxBarNames") as? [String] != b { bar.setValue(b, forKey: "_apxBarNames") }
    }
    dress(x, e)
  }
  private func put(_ l: (title: String?, image: UIImage?, badge: String?), on t: UITab) {
    let title = l.title ?? ""
    if t.title != title { t.title = title }
    if t.image != l.image { t.image = l.image }
    if t.badgeValue != l.badge { t.badgeValue = l.badge }
  }
  /// Where it stands, and what the user may do with it.
  private func settle(_ t: UITab, _ i: _ApxTabItem, _ depth: Int, _ custom: TabViewCustomization?) {
    let s = i.side, isOpen = custom != nil && s.id != nil
    var p: UITab.Placement
    switch s.placement ?? (i.isSearchTab ? .pinned : .automatic) {
    case .pinned: p = .pinned
    case .sidebarOnly: p = .sidebarOnly
    default:
      // Without anything said, those at the top level are in the bar, and those of a section only when the user puts them there.
      let stands = s.isShown(.tabBar) ?? (depth == 0)
      if !isOpen { p = stands ? (depth == 0 ? .automatic : .fixed) : .sidebarOnly }
      else { p = switch s.behavior(.tabBar) { case .disabled: stands ? .fixed : .sidebarOnly; case .reorderable: stands ? .movable : .optional; default: stands ? .default : .optional } }
    }
    if t.preferredPlacement != p { t.preferredPlacement = p }
    let allows = isOpen && s.behavior(.sidebar) == .automatic
    if t.allowsHiding != allows { t.allowsHiding = allows }
    if !isArranging {
      let hides = isOpen ? custom!.isHidden(s.id!) ?? (s.isShown(.sidebar) == false) : s.isShown(.sidebar) == false
      if t.isHidden != hides { t.isHidden = hides }
    }
    guard let g = t as? UITabGroup else { return }
    let moves = isOpen && s.behavior(.sidebar) != .disabled
    if g.allowsReordering != moves { g.allowsReordering = moves }
    if !isArranging, isOpen, let id = s.id {
      let order = custom?[sectionID: id] ?? g.children.map(\.identifier)
      if g.displayOrderIdentifiers != order { g.displayOrderIdentifiers = order }
    }
  }

  // MARK: What is around them in the sidebar

  private var hasHeader = false, hasFooter = false, bottom: _ApxBarBelow?
  private func dress(_ x: _ApxTabExtras?, _ e: EnvironmentValues) {
    let s = bar.sidebar
    func content(_ v: AnyView?) -> (any UIContentConfiguration)? { v.map { v in UIHostingConfiguration { v.modifier(_ApxGivenEnvironment(e: e)) } } }
    if let h = x?.find(\.header) { s.headerContentConfiguration = content(h); hasHeader = true } else if hasHeader { s.headerContentConfiguration = nil; hasHeader = false }
    if let f = x?.find(\.footer) { s.footerContentConfiguration = content(f); hasFooter = true } else if hasFooter { s.footerContentConfiguration = nil; hasFooter = false }
    if let b = x?.find(\.bottom) {
      if bottom == nil { bottom = _ApxBarBelow(rootView: AnyView(EmptyView())); bottom!.host.owner = node }
      if bottom!.given.head !== e.head { bottom!.given = e }
      bottom!.rootView = b; bottom!.make(); bottom!.invalidateIntrinsicContentSize()
      if s.bottomBarView !== bottom { s.bottomBarView = bottom }
    } else if let b = bottom { s.bottomBarView = nil; b.host.end(); bottom = nil }
    let items = (x?.find(\.toolbar)?() ?? []).map(\.item), was = s.value(forKey: "_apxBarItems") as? [UIBarButtonItem] ?? []
    if !was.elementsEqual(items, by: ===) { s.setValue(items, forKey: "_apxBarItems") }
  }
  func end() { bottom?.host.end(); bottom = nil; kept = [:] }

  // MARK: What the user does

  private func item(_ t: UITab) -> _ApxTabItem? { kept.values.first { $0.tab === t }?.item }
  private func change(_ f: (inout TabViewCustomization) -> Void) {
    guard let b = node?.customization else { return }
    var c = b.wrappedValue
    f(&c)
    if c != b.wrappedValue { b.wrappedValue = c }
  }
  func begin() { isArranging = true }
  func done(_ toggled: [UITab]) { change { for t in toggled { $0[sidebarVisibility: t.identifier] = t.isHidden ? .hidden : .visible } } }
  func ordered(_ g: UITabGroup) { change { $0[section: g.identifier].tabOrder = g.displayOrderIdentifiers } }
  func finish() {
    isArranging = false
    if let names = bar.value(forKey: "_apxBarNames") as? [String] {
      change { c in
        if c.barOrder == names { return }
        c.barOrder = names; c.barSeen = bar.value(forKey: "_apxBarSeen") as? [String]
        for k in kept.values { if let id = k.item.side.id { c.stand(id, names.contains(id)) } }
      }
    }
    node?.invalidate()
  }
  func tabBarController(_ c: UITabBarController, sidebarVisibilityWillChange s: UITabBarController.Sidebar, animator: any UITabBarController.Sidebar.Animating) { node?.invalidate() }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, contextMenuConfigurationFor tab: UITab) -> UIContextMenuConfiguration? {
    guard let n = node, let i = item(tab), !i.side.menu.isEmpty else { return nil }
    let tree = _ApxMenuTree(_ApxTabParts(all: i.side.menu), n)
    return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in tree.menu }
  }
  private func swipes(_ tab: UITab, leading: Bool) -> UISwipeActionsConfiguration? {
    guard let n = node, let all = item(tab)?.side.swipes.filter({ $0.isLeading == leading }), !all.isEmpty else { return nil }
    let own = n.context.environment
    var found: [UIContextualAction] = []
    for s in all {
      let tree = AnyView._apxNode(s.content, nil, n.context)
      func go(_ x: _ApxNode) {
        guard let a = (x as? _ApxActionNode)?.action else { x.children.forEach(go); return }
        let e = x.context.environment, u = UIContextualAction(style: a.isDestructive ? .destructive : .normal, title: a.title) { _, _, done in a.run(); done(true) }
        u.image = a.image as? UIImage
        // As in a List: a tint around all of it is not one of the action.
        if let t = e.tint, !(own.tint.map { _apxSame($0, t) } ?? false) { u.backgroundColor = t.box.fill(e, 0).uiColor }
        found.append(u)
      }
      go(tree); tree.end()
    }
    if found.isEmpty { return nil }
    let c = UISwipeActionsConfiguration(actions: found)
    c.performsFirstActionWithFullSwipe = all[0].isFull; return c
  }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, leadingSwipeActionsConfigurationFor tab: UITab) -> UISwipeActionsConfiguration? { swipes(tab, leading: true) }
  func tabBarController(_ c: UITabBarController, sidebar: UITabBarController.Sidebar, trailingSwipeActionsConfigurationFor tab: UITab) -> UISwipeActionsConfiguration? { swipes(tab, leading: false) }
}

struct _ApxTabParts: View { let all: [AnyView]; var body: some View { ForEach(0 ..< all.count, id: \.self) { all[$0] } } }
/// A view in a tree that is not below the one that its environment is from.
struct _ApxGivenEnvironment: ViewModifier {
  typealias Body = Never
  let e: EnvironmentValues
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0 = m.e } }
}
/// What is pinned below the sidebar's list: as wide as that, and as high as it wants to be.
final class _ApxBarBelow: _UIHostingView<AnyView> {
  required init(rootView: AnyView) { super.init(rootView: rootView); keepsToSafeArea = false }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: sizeThatFits(CGSize(width: bounds.width > 0 ? bounds.width : 320, height: .infinity)).height) }
}

// MARK: What an app says about it

public struct TabSectionExpansion: Hashable, Sendable {
  let isCollapsed: Bool?
  public static var automatic: TabSectionExpansion { TabSectionExpansion(isCollapsed: nil) }
  public static var expanded: TabSectionExpansion { TabSectionExpansion(isCollapsed: false) }
  public static var collapsed: TabSectionExpansion { TabSectionExpansion(isCollapsed: true) }
}
extension TabContent {
  nonisolated func _apxAtSide(_ f: @escaping (inout _ApxTabForSide) -> Void) -> _ApxTabChange<Self> { _ApxTabChange(content: self) { f(&$0.side) } }
  public func customizationID(_ id: String) -> some TabContent<TabValue> { _apxAtSide { $0.id = id } }
  nonisolated public func tabPlacement(_ placement: TabPlacement) -> some TabContent<TabValue> { _apxAtSide { $0.placement = placement } }
  nonisolated public func customizationBehavior(_ behavior: TabCustomizationBehavior, for placements: AdaptableTabBarPlacement...) -> some TabContent<TabValue> {
    _apxAtSide { for p in placements.isEmpty ? [.automatic] : placements { $0.behaviors[p] = behavior } }
  }
  nonisolated public func defaultVisibility(_ visibility: Visibility, for placements: AdaptableTabBarPlacement...) -> some TabContent<TabValue> {
    _apxAtSide { for p in placements.isEmpty ? [.automatic] : placements { $0.visibilities[p] = visibility } }
  }
  nonisolated public func defaultSectionExpansion(_ expansion: TabSectionExpansion) -> some TabContent<TabValue> { _apxAtSide { $0.isCollapsed = expansion.isCollapsed } }
  nonisolated public func sectionActions<Content: View>(@ViewBuilder content: () -> Content) -> some TabContent<TabValue> { let v = AnyView(content()); return _apxAtSide { $0.actions.append(v) } }
  nonisolated public func contextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some TabContent<TabValue> { let v = AnyView(menuItems()); return _apxAtSide { $0.menu.append(v) } }
  nonisolated public func swipeActions<T: View>(edge: HorizontalEdge = .trailing, allowsFullSwipe: Bool = true, @ViewBuilder content: () -> T) -> some TabContent<TabValue> {
    let v = AnyView(content())
    return _apxAtSide { $0.swipes.append(_ApxSwipe(isLeading: edge == .leading, isFull: allowsFullSwipe, content: v)) }
  }
}
extension View {
  nonisolated public func tabViewCustomization(_ customization: Binding<TabViewCustomization>?) -> some View { modifier(_ApxTabExtrasModifier { $0.customization = customization }) }
  nonisolated public func defaultAdaptableTabBarPlacement(_ defaultPlacement: AdaptableTabBarPlacement = .automatic) -> some View { modifier(_ApxTabExtrasModifier { $0.placement = defaultPlacement }) }
  nonisolated public func tabViewSidebarHeader<Content: View>(@ViewBuilder content: () -> Content) -> some View { let v = AnyView(content()); return modifier(_ApxTabExtrasModifier { $0.header = v }) }
  nonisolated public func tabViewSidebarFooter<Content: View>(@ViewBuilder content: () -> Content) -> some View { let v = AnyView(content()); return modifier(_ApxTabExtrasModifier { $0.footer = v }) }
  nonisolated public func tabViewSidebarBottomBar<Content: View>(@ViewBuilder content: () -> Content) -> some View { let v = AnyView(content()); return modifier(_ApxTabExtrasModifier { $0.bottom = v }) }
  nonisolated public func contentToolbar<Content: View>(for placement: ContentToolbarPlacement, @ViewBuilder content: () -> Content) -> some View { modifier(_ApxSideToolbar(content: ToolbarItemGroup { content() })) }
  nonisolated public func contentToolbar<Content: ToolbarContent>(for placement: ContentToolbarPlacement, @ToolbarContentBuilder content: () -> Content) -> some View { modifier(_ApxSideToolbar(content: content())) }
  nonisolated public func contentToolbar<Content: CustomizableToolbarContent>(for placement: ContentToolbarPlacement, id: String, @ToolbarContentBuilder content: () -> Content) -> some View { modifier(_ApxSideToolbar(content: content())) }
}
/// The items for the bar over the sidebar's list.
struct _ApxSideToolbar<T: ToolbarContent>: ViewModifier {
  typealias Body = Never
  let content: T
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSideToolbarNode ?? _ApxSideToolbarNode(cx), was = n.part
    n.part = T._apxPartOfToolbar(m.content, was, cx)
    if let was, was !== n.part { was.end() }
    let bars = { [weak n] in n?.part?.bars ?? [] }
    n.extras.toolbar = bars
    n.show(c, cx); return n
  }
}
final class _ApxSideToolbarNode: _ApxTabExtrasNode {
  var part: _ApxPartNode?
  override var trees: [_ApxHost] { (part?.bars ?? []).map(\.view.host) }
  override func end() { if isAlive { part?.end(); part = nil }; super.end() }
}
#endif
