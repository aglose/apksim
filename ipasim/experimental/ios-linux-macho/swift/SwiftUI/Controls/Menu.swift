// Menu and contextMenu: UIKit's menus, whose actions are read from the nodes of the content at the moment they open.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

@_silgen_name("apx_show_menu_ordered") private func showMenu(_ menu: UnsafeMutableRawPointer, _ source: UnsafeMutableRawPointer, _ order: Int, _ chosen: @convention(block) (AnyObject) -> Void)

public struct Menu<Label: View, Content: View>: View {
  let label: Label, content: Content, primaryAction: (() -> Void)?
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.content = content(); self.label = label(); primaryAction = nil }
  nonisolated public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, primaryAction: @escaping () -> Void) { self.content = content(); self.label = label(); self.primaryAction = primaryAction }
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) where Label == Text { self.init(content: content) { Text(titleKey) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) where Label == Text { self.init(content: content) { Text(title) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content, primaryAction: @escaping () -> Void) where Label == Text { self.init(content: content, label: { Text(titleKey) }, primaryAction: primaryAction) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content, primaryAction: @escaping () -> Void) where Label == Text { self.init(content: content, label: { Text(title) }, primaryAction: primaryAction) }
  public var body: some View {
    _ApxStyledControl(MenuStyleConfiguration(label: .init(_apx: AnyView(label)), content: .init(_apx: AnyView(content)), primary: primaryAction), action: { [content, primaryAction] n in
      let t = _ApxMenuTree(content, n)
      var a = _ApxAction(title: _apxTitle(n), image: _apxPicture(n), isEnabled: n.context.environment.isEnabled, children: _ApxMenuTree.actions(t), run: primaryAction ?? {})
      a.elements = { _ApxMenuTree.elements(t.root, keeping: t) }
      return a
    }) { AnyView(DefaultMenuStyle().makeBody(configuration: $0)) }
  }
}
extension Menu where Label == SwiftUI.Label<Text, Image> {
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) { self.init(content: content) { SwiftUI.Label(titleKey, systemImage: systemImage) } }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content) { self.init(content: content) { SwiftUI.Label(title, systemImage: systemImage) } }
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content, primaryAction: @escaping () -> Void) { self.init(content: content, label: { SwiftUI.Label(titleKey, systemImage: systemImage) }, primaryAction: primaryAction) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content, primaryAction: @escaping () -> Void) { self.init(content: content, label: { SwiftUI.Label(title, systemImage: systemImage) }, primaryAction: primaryAction) }
}
extension Menu where Label == MenuStyleConfiguration.Label, Content == MenuStyleConfiguration.Content {
  /// In the body of a style: the menu itself, in the style around it.
  nonisolated public init(_ configuration: MenuStyleConfiguration) { label = configuration.label; content = configuration.content; primaryAction = configuration.primary }
}

// MARK: Styles

public struct MenuStyleConfiguration {
  public struct Label: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  public struct Content: _ApxGiven { public typealias Body = Never; public let _apx: AnyView }
  let label: Label, content: Content, primary: (() -> Void)?
}
public protocol MenuStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = MenuStyleConfiguration
}
/// The label as a button, in the style that buttons have there. The styles that come with it are the same on iOS.
struct _ApxMenuButton: View {
  let configuration: MenuStyleConfiguration
  @Environment(\.menuIndicatorVisibility) private var indicator
  var body: some View {
    let c = configuration
    _ApxOpens(longPress: c.primary != nil, menu: { _ApxMenuTree(c.content, $0) }) { open in
      Button(action: c.primary ?? open) {
        if indicator == .visible { HStack(spacing: 4) { c.label; Image(systemName: "chevron.down").imageScale(.small) } } else { c.label }
      }
    }
  }
}
public struct DefaultMenuStyle: MenuStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxMenuButton(configuration: configuration) } }
public struct ButtonMenuStyle: MenuStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxMenuButton(configuration: configuration) } }
public struct BorderlessButtonMenuStyle: MenuStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { _ApxMenuButton(configuration: configuration).buttonStyle(BorderlessButtonStyle()) } }
extension MenuStyle where Self == DefaultMenuStyle { @inlinable nonisolated public static var automatic: DefaultMenuStyle { DefaultMenuStyle() } }
extension MenuStyle where Self == ButtonMenuStyle { @inlinable nonisolated public static var button: ButtonMenuStyle { ButtonMenuStyle() } }
extension MenuStyle where Self == BorderlessButtonMenuStyle { @inlinable nonisolated public static var borderlessButton: BorderlessButtonMenuStyle { BorderlessButtonMenuStyle() } }

public struct MenuOrder: Hashable, Sendable {
  let kind: Int
  public static var automatic: MenuOrder { MenuOrder(kind: 0) }
  public static var priority: MenuOrder { MenuOrder(kind: 1) }
  public static var fixed: MenuOrder { MenuOrder(kind: 2) }
}
public struct MenuActionDismissBehavior: Equatable, Sendable {
  let kind: Int
  public static let automatic = MenuActionDismissBehavior(kind: 0), enabled = MenuActionDismissBehavior(kind: 1), disabled = MenuActionDismissBehavior(kind: 2)
}
extension EnvironmentValues {
  private enum Indicator {}
  private enum Order {}
  public var menuIndicatorVisibility: Visibility { get { self[_ApxKey(Indicator.self, .automatic)] } set { self[_ApxKey(Indicator.self, .automatic)] = newValue } }
  private enum Stays {}
  var menuStays: Bool { get { self[_ApxKey(Stays.self, false)] } set { self[_ApxKey(Stays.self, false)] = newValue } }
  public var menuOrder: MenuOrder { get { self[_ApxKey(Order.self, .automatic)] } set { self[_ApxKey(Order.self, .automatic)] = newValue } }
}
extension View {
  nonisolated public func menuStyle<S: MenuStyle>(_ style: S) -> some View { modifier(_ApxStyleModifier<S, MenuStyleConfiguration>(style: style) { AnyView($0.makeBody(configuration: $1)) }) }
  nonisolated public func menuIndicator(_ visibility: Visibility) -> some View { environment(\.menuIndicatorVisibility, visibility) }
  nonisolated public func menuOrder(_ order: MenuOrder) -> some View { environment(\.menuOrder, order) }
  nonisolated public func menuActionDismissBehavior(_ behavior: MenuActionDismissBehavior) -> some View { environment(\.menuStays, behavior == .disabled) }
}

// MARK: The content as UIKit's menu

/// The nodes of the content while its menu is open.
final class _ApxMenuTree {
  let root: _ApxNode, make: () -> [UIMenuElement]
  /// UIKit keeps the actions, and the tree with them, for as long as it likes: the nodes end with the one that shows the menu, while there is a host.
  private weak var shownBy: _ApxNode?
  private let slot: Int
  nonisolated(unsafe) private static var last = 0
  private static func tie(_ r: _ApxNode, _ n: _ApxNode) -> Int { last += 1; n.slots[-1000 - last] = _ApxAtEnd { [weak r] in r?.end() }; return -1000 - last }
  init<C: View>(_ c: C, _ n: _ApxNode) {
    let r = _ApxNode(n.context.inside)
    r.only(c, n.context.inside)
    root = r; make = { _ApxMenuTree.elements(r) }; shownBy = n; slot = _ApxMenuTree.tie(r, n)
  }
  init(_ a: @escaping () -> [_ApxAction], _ n: _ApxNode) { root = _ApxNode(n.context); make = { a().flatMap { $0.isInline ? $0.children : [$0] }.map { _ApxMenuTree.element($0, stays: false) } }; shownBy = n; slot = _ApxMenuTree.tie(root, n) }
  deinit { root.end(); if let n = shownBy, n.isAlive { n.slots[slot] = nil } }
  var order: UIContextMenuConfiguration.ElementOrder { switch shownBy?.context.environment.menuOrder { case .priority?: .priority; case .fixed?: .fixed; default: .automatic } }
  var menu: UIMenu { UIMenu(title: "", children: make()) }

  static func actions(_ t: _ApxMenuTree) -> [_ApxAction] { all(t.root).map { keep($0, t) } }
  /// Each knows by itself whether the menu stays, for in a submenu another can hold.
  private static func all(_ n: _ApxNode) -> [_ApxAction] {
    guard let x = n as? _ApxActionNode else { return n.children.flatMap(all) }
    var a = x.action
    if a.stays == nil { a.stays = n.context.environment.menuStays }
    return [a]
  }
  /// What an action does may need the nodes.
  private static func keep(_ a: _ApxAction, _ t: _ApxMenuTree) -> _ApxAction {
    var a = a
    let run = a.run
    a.run = { withExtendedLifetime(t, run) }; a.children = a.children.map { keep($0, t) }; return a
  }
  /// `stays`: the menu is still there when the action is done, with the words that it had.
  static func element(_ a: _ApxAction, stays: Bool, keeping: AnyObject? = nil) -> UIMenuElement {
    let stays = a.stays ?? stays
    let image = a.image as? UIImage
    if !a.children.isEmpty {
      var o: UIMenu.Options = a.isInline ? .displayInline : []
      if a.isPalette { o.insert(.displayAsPalette) }
      return UIMenu(title: a.title, image: image, identifier: nil, options: o, children: a.elements.map { $0() as! [UIMenuElement] } ?? a.children.map { element($0, stays: stays, keeping: keeping) })
    }
    let u = UIAction(title: a.title, image: image) { _ in withExtendedLifetime(keeping, a.run) }
    u._apxSelectedImage = a.chosenImage as? UIImage
    if a.isDestructive { u.attributes.insert(.destructive) }
    if !a.isEnabled { u.attributes.insert(.disabled) }
    if a.isOn == true { u.state = .on }
    if stays { u.attributes.insert(.keepsMenuPresented) }
    return u
  }
  /// The controls of a palette, each with its own color and with what its group says of a chosen one.
  private static func inside(_ g: _ApxNode) -> [_ApxAction] {
    var out: [_ApxAction] = []
    func walk(_ n: _ApxNode) {
      guard let x = n as? _ApxActionNode else { n.children.forEach(walk); return }
      var a = x.action
      if a.isInline && !a.children.isEmpty { out += a.children; return }
      let e = n.context.environment
      _apxPalette(&a, n, e.paletteEffect, e.tint == nil ? nil : e.tintColorNow)
      if a.stays == nil { a.stays = e.menuStays }
      out.append(a)
    }
    g.children.forEach(walk); return out
  }
  /// A divider begins a new group, and a section is one with its header as the title. Their nodes are of other parts of the module.
  static func elements(_ n: _ApxNode, below: Bool = false, keeping: AnyObject? = nil) -> [UIMenuElement] {
    var groups: [[UIMenuElement]] = [[]]
    func walk(_ n: _ApxNode) {
      if let a = n as? _ApxActionNode { groups[groups.count - 1].append(element(a.action, stays: a.context.environment.menuStays, keeping: keeping)); return }
      if let g = n as? _ApxStyledControlNode<ControlGroupStyleConfiguration>, let l = _apxLine(g) {
        // A palette's pictures have the tint of each control, and the effect of the group.
        var all = l.isPalette ? inside(g).map { element($0, stays: g.context.environment.menuStays, keeping: keeping) } : elements(g, below: true, keeping: keeping)
        if all.count == 1, let m = all[0] as? UIMenu, m.options.contains(.displayInline) { all = m.children }
        let m = UIMenu(title: "", options: l.isPalette ? [.displayInline, .displayAsPalette] : .displayInline, children: all)
        if !l.isPalette { m.preferredElementSize = .medium }
        groups[groups.count - 1].append(m); return
      }
      let name = "\(type(of: n))"
      if name.hasPrefix("_ApxDividerNode") { groups.append([]); return }
      if name.hasPrefix("_ApxSectionNode"), n.children.count == 3 {
        groups[groups.count - 1].append(UIMenu(title: _apxTitle(n.children[0]), options: .displayInline, children: elements(n.children[1], keeping: keeping))); return
      }
      if n is _ApxTextNode { let u = UIAction(title: _apxTitle(n)) { _ in }; u.attributes = .disabled; groups[groups.count - 1].append(u); return }
      for c in n.children { walk(c) }
    }
    if below { n.children.forEach(walk) } else { walk(n) }
    groups.removeAll(where: \.isEmpty)
    return groups.count < 2 ? groups.first ?? [] : groups.map { UIMenu(title: "", options: .displayInline, children: $0) }
  }
}

private struct _ApxMenuLine { let isPalette: Bool }
/// How a group of controls stands in a menu: side by side, unless its style makes a menu of its own or is the app's.
private func _apxLine(_ g: _ApxStyledControlNode<ControlGroupStyleConfiguration>) -> _ApxMenuLine? {
  switch g.context.environment[styling: ControlGroupStyleConfiguration.self] {
  case nil, is _ApxStylingOf<AutomaticControlGroupStyle, ControlGroupStyleConfiguration>, is _ApxStylingOf<NavigationControlGroupStyle, ControlGroupStyleConfiguration>: return _ApxMenuLine(isPalette: false)
  case is _ApxStylingOf<PaletteControlGroupStyle, ControlGroupStyleConfiguration>: return _ApxMenuLine(isPalette: true)
  default: return nil
  }
}
/// Gives an item of a palette its color, and what it looks like when it is chosen.
func _apxPalette(_ a: inout _ApxAction, _ n: _ApxNode, _ effect: PaletteSelectionEffect, _ tint: UIColor?) {
  func colored(_ i: AnyObject?) -> UIImage? { (i as? UIImage).map { i in tint.map { i.isTinted ? i.withTintColor($0, renderingMode: .alwaysOriginal) : i } ?? i } }
  a.image = colored(a.image)
  switch effect.kind {
  case .automatic: break
  case .custom: a.chosenImage = a.image
  case .variant(let v): a.chosenImage = colored(_apxPicture(n, as: v)) ?? a.image
  }
}

/// A button, made with what opens the menu at it.
struct _ApxOpens<L: View>: View {
  typealias Body = Never
  let isPicker: Bool, longPress: Bool, menu: (_ApxNode) -> _ApxMenuTree, label: (@escaping () -> Void) -> L
  init(isPicker: Bool = false, longPress: Bool = false, menu: @escaping (_ApxNode) -> _ApxMenuTree, @ViewBuilder label: @escaping (@escaping () -> Void) -> L) { self.isPicker = isPicker; self.longPress = longPress; self.menu = menu; self.label = label }
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxOpensNode ?? _ApxOpensNode(cx)
    n.context = cx; n.menu = v.menu; n.isPicker = v.isPicker
    n.only(v.label { [weak n] in n?.open() }, cx)
    n.takeLongPress(v.longPress); return n
  }
}
final class _ApxOpensNode: _ApxNode {
  var menu: ((_ApxNode) -> _ApxMenuTree)?, isPicker = false
  private var tree: _ApxMenuTree?, interaction: _ApxMenuInteraction?
  private var source: UIView? { var v: [UIView] = []; collect(&v); return v.first }
  func open() {
    guard isAlive, context.environment.isEnabled, let t = menu?(self), let v = source, v.window != nil else { return }
    tree = t
    withExtendedLifetime(t.menu) { m in showMenu(Unmanaged.passUnretained(m).toOpaque(), Unmanaged.passUnretained(v).toOpaque(), isPicker ? 2 : t.order.rawValue) { _ in } }
  }
  func takeLongPress(_ on: Bool) {
    if !on { interaction?.remove(); interaction = nil; return }
    if interaction != nil { return }
    let i = _ApxMenuInteraction { [weak self] in guard let self, self.isAlive, self.context.environment.isEnabled else { return nil }; self.tree = self.menu?(self); return self.tree }
    interaction = i
    context.host.after(.appear) { [weak self] in if let self, self.isAlive { self.source?.addInteraction(i.interaction) } }
  }
  override func end() { interaction?.remove(); interaction = nil; tree = nil; super.end() }
}
/// Asks for the menu when the finger has been down long enough.
final class _ApxMenuInteraction: NSObject, UIContextMenuInteractionDelegate {
  private let tree: () -> _ApxMenuTree?
  /// Where the finger is, in the view that has the interaction.
  private(set) var at = CGPoint.zero
  var preview: (() -> UIViewController?)?
  private(set) lazy var interaction = UIContextMenuInteraction(delegate: self)
  init(_ t: @escaping () -> _ApxMenuTree?) { tree = t }
  /// UNDOCUMENTED: a menu that is open goes with the view that it was for.
  func remove() { interaction.dismissMenu(); interaction.view?.removeInteraction(interaction) }
  func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation p: CGPoint) -> UIContextMenuConfiguration? {
    at = p
    guard let t = tree() else { return nil }
    let m = t.menu
    if m.children.isEmpty { return nil }                                         // documented: an empty menu turns it off
    let c = UIContextMenuConfiguration(identifier: nil, previewProvider: preview, actionProvider: { _ in m })
    c.preferredMenuElementOrder = t.order
    return c
  }
}

// MARK: contextMenu

public struct ContextMenu<MenuItems: View> {
  let items: MenuItems
  nonisolated public init(@ViewBuilder menuItems: () -> MenuItems) { items = menuItems() }
}
struct _ApxContextMenuModifier<M: View, P: View>: ViewModifier {
  typealias Body = Never
  let items: M?, preview: P?
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxContextMenuWrapper>.make(m, c, old, cx, new: { _ApxContextMenuWrapper($0, $1) }, tune: { w, m in
      w.tree = { [weak w] in w.flatMap { w in m.items.map { _ApxMenuTree($0, w) } } }
      w.preview = m.preview.map { p in { UIHostingController(rootView: p) } }
    })
  }
}
final class _ApxContextMenuWrapper: _ApxWrapper {
  var tree: () -> _ApxMenuTree? = { nil }
  var preview: (() -> UIViewController)? { didSet { interaction?.preview = preview.map { p in { p() } } } }
  private var interaction: _ApxMenuInteraction?, open: _ApxMenuTree?
  private let area = UIView()
  override var view: _ApxView? { area }
  override init(_ e: _ApxNode, _ cx: _ApxContext) {
    super.init(e, cx)
    let i = _ApxMenuInteraction { [weak self] in guard let self, self.isAlive, self.context.environment.isEnabled else { return nil }; self.open = self.tree(); return self.open }
    interaction = i; area.addInteraction(i.interaction)
  }
  override func end() { interaction?.remove(); interaction = nil; super.end() }
}
extension View {
  nonisolated public func contextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some View { modifier(_ApxContextMenuModifier<M, EmptyView>(items: menuItems(), preview: nil)) }
  nonisolated public func contextMenu<M: View, P: View>(@ViewBuilder menuItems: () -> M, @ViewBuilder preview: () -> P) -> some View { modifier(_ApxContextMenuModifier(items: menuItems(), preview: preview())) }
  nonisolated public func contextMenu<M: View>(_ contextMenu: ContextMenu<M>?) -> some View { modifier(_ApxContextMenuModifier<M, EmptyView>(items: contextMenu?.items, preview: nil)) }
}
#endif
