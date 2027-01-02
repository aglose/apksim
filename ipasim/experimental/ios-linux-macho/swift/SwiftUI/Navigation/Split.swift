// Columns side by side in a wide window, one after the other on a stack in a narrow one: NavigationSplitView, and NavigationView on an iPad.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

struct _ApxColumns {
  var sidebar: AnyView, content: AnyView?, detail: AnyView, visibility: Binding<NavigationSplitViewVisibility>? = nil, compact: Binding<NavigationSplitViewColumn>? = nil
}
public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
  public typealias Body = Never
  let visibility: Binding<NavigationSplitViewVisibility>?, compact: Binding<NavigationSplitViewColumn>?, sidebar: Sidebar, content: Content?, detail: Detail
  nonisolated init(_ v: Binding<NavigationSplitViewVisibility>?, _ k: Binding<NavigationSplitViewColumn>?, _ s: Sidebar, _ c: Content?, _ d: Detail) { visibility = v; compact = k; sidebar = s; content = c; detail = d }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxSplitNode.make(_ApxColumns(sidebar: AnyView(v.sidebar), content: v.content.map { AnyView($0) }, detail: AnyView(v.detail), visibility: v.visibility, compact: v.compact), old, cx)
  }
  nonisolated public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) { self.init(nil, nil, sidebar(), content(), detail()) }
  nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) { self.init(columnVisibility, nil, sidebar(), content(), detail()) }
  nonisolated public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) where Content == EmptyView { self.init(nil, nil, sidebar(), nil, detail()) }
  nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) where Content == EmptyView { self.init(columnVisibility, nil, sidebar(), nil, detail()) }
  nonisolated public init(preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) { self.init(nil, preferredCompactColumn, sidebar(), content(), detail()) }
  nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) {
    self.init(columnVisibility, preferredCompactColumn, sidebar(), content(), detail())
  }
  nonisolated public init(preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) where Content == EmptyView { self.init(nil, preferredCompactColumn, sidebar(), nil, detail()) }
  nonisolated public init(columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) where Content == EmptyView {
    self.init(columnVisibility, preferredCompactColumn, sidebar(), nil, detail())
  }
}
public struct NavigationSplitViewColumn: Hashable, Sendable {
  let place: Int
  public static let sidebar = NavigationSplitViewColumn(place: 0), content = NavigationSplitViewColumn(place: 1), detail = NavigationSplitViewColumn(place: 2)
}
public struct NavigationSplitViewVisibility: Codable, Equatable, Sendable {
  let name: String
  public static var automatic: NavigationSplitViewVisibility { NavigationSplitViewVisibility(name: "automatic") }
  public static var all: NavigationSplitViewVisibility { NavigationSplitViewVisibility(name: "all") }
  public static var doubleColumn: NavigationSplitViewVisibility { NavigationSplitViewVisibility(name: "doubleColumn") }
  public static var detailOnly: NavigationSplitViewVisibility { NavigationSplitViewVisibility(name: "detailOnly") }
}

final class _ApxSplitNode: _ApxContainerNode {
  private let isNarrow: Bool
  /// Narrow: one with the columns on it. Wide: one for each column.
  private let one: _ApxStack?, wide: _ApxSplitController?
  private var side: _ApxStack?, middle: _ApxStack?, main: _ApxStack?
  private var columns: _ApxColumns
  private var pushed: [Int: _ApxStack.Entry] = [:], compact: NavigationSplitViewColumn?

  private init(_ c: _ApxColumns, _ cx: _ApxContext) {
    columns = c
    isNarrow = cx.environment.horizontalSizeClass != .regular
    let nothing = _ApxNode(cx)
    if isNarrow { one = _ApxStack(nothing); wide = nil } else { one = nil; wide = _ApxSplitController(style: c.content == nil ? .doubleColumn : .tripleColumn) }
    super.init(cx)
    one?.owner = self; one?.root.owner = self
    if let wide {
      let s = _ApxStack(self), d = _ApxStack(self)
      side = s; main = d
      wide.setViewController(s.controller, for: .primary)
      if c.content != nil { let m = _ApxStack(self); middle = m; wide.setViewController(m.controller, for: .supplementary) }
      wide.setViewController(d.controller, for: .secondary)
      wide.delegate = wide
      wide.shown = { [weak self] in self?.displayed($0) }
    }
    enter()
  }
  static func make(_ c: _ApxColumns, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    // Another width is another tree. UNDOCUMENTED: a phone keeps the state of the columns then.
    let was = (old as? _ApxSplitNode).flatMap { $0.isNarrow == (cx.environment.horizontalSizeClass != .regular) && ($0.columns.content == nil) == (c.content == nil) ? $0 : nil }
    let n = was ?? _ApxSplitNode(c, cx)
    n.context = cx; n.columns = c; n.update(); return n
  }
  override var controller: UIViewController { one?.controller ?? wide! }
  override var page: _ApxPageController? { one?.top ?? main?.top }
  override var pages: [_ApxPageController] { [one, side, middle, main].compactMap { $0 }.flatMap(\.pages) }
  override var shownTrees: [_ApxHost] { isNarrow ? super.shownTrees : [side, middle, main].compactMap { $0?.top.host } }

  override func update() {
    let e = context.environment
    if let one {
      one.show(columns.sidebar, e) { [unowned self] in
        $0.columnChosen = { [weak self] in self?.open(self?.columns.content == nil ? 2 : 1) }
        $0.columnEmptied = { [weak self] in self?.close(after: 0) }
      }
      for (at, entry) in pushed { one.update(entry, view(at), self) }
      if let c = columns.compact?.wrappedValue, c != compact { compact = c; goTo(c.place) }
      return
    }
    let next = middle ?? main
    side!.show(columns.sidebar, e) { [unowned self] in $0.detail = _ApxStackRef(next); $0.columnChosen = { [weak self] in self?.chosen() } }
    if let middle { middle.show(columns.content!, e) { [unowned self] in $0.detail = _ApxStackRef(self.main); $0.columnChosen = { [weak self] in self?.chosen() } } }
    main!.show(columns.detail, e)
    show()
  }

  // MARK: Narrow

  private func view(_ at: Int) -> AnyView { at == 1 ? columns.content! : columns.detail }
  private func open(_ at: Int) {
    guard let one, pushed[at] == nil else { return }
    pushed[at] = one.push(view(at), from: self, tune: { [weak self] in if at == 1 { $0.columnChosen = { self?.open(2) }; $0.columnEmptied = { self?.close(after: 1) } } }) { [weak self] in
      guard let self else { return }
      self.pushed[at] = nil
      if let b = self.columns.compact { let c: NavigationSplitViewColumn = at == 2 && self.columns.content != nil ? .content : .sidebar; self.compact = c; if b.wrappedValue != c { b.wrappedValue = c } }
    }
    if let b = columns.compact { let c: NavigationSplitViewColumn = at == 1 ? .content : .detail; compact = c; if b.wrappedValue != c { b.wrappedValue = c } }
  }
  /// UNDOCUMENTED: that the page of a selection goes with it; the documentation says only that the selection decides on what the detail shows.
  private func close(after at: Int) {
    if let one, isAlive, let next = [1, 2].first(where: { $0 > at && pushed[$0] != nil }) { one.pop(pushed[next]!) }
  }
  private func goTo(_ at: Int) {
    context.host.after(.presentation) { [weak self] in
      guard let self, self.isAlive, let one = self.one else { return }
      for i in [1, 2] where i > at { if let e = self.pushed[i] { one.pop(e) } }
      if at >= 1 && self.columns.content != nil { self.open(1) }
      if at == 2 { self.open(2) }
    }
  }

  // MARK: Wide

  private var wanted: NavigationSplitViewVisibility?
  private func show() {
    guard let wide else { return }
    if let b = context.environment.splitBehavior, wide.preferredSplitBehavior != b { wide.preferredSplitBehavior = b }
    if let v = columns.visibility?.wrappedValue, v != wanted {
      wanted = v
      let three = middle != nil
      switch v.name {
      case "all": wide.preferredDisplayMode = three ? .twoBesideSecondary : .oneBesideSecondary
      case "doubleColumn": wide.preferredDisplayMode = .oneBesideSecondary
      case "detailOnly": wide.preferredDisplayMode = .secondaryOnly
      default: wide.preferredDisplayMode = .automatic
      }
    }
    for (s, isFirst) in [(side, true), (middle, false)] {
      s?.root.changed = { [weak s, weak wide] in
        guard let w = s?.root.bars.look.width, let wide else { return }
        if isFirst {
          if wide.preferredPrimaryColumnWidth != w.ideal { wide.preferredPrimaryColumnWidth = w.ideal; wide.minimumPrimaryColumnWidth = w.min ?? w.ideal; wide.maximumPrimaryColumnWidth = w.max ?? w.ideal }
        } else if wide.preferredSupplementaryColumnWidth != w.ideal {
          wide.preferredSupplementaryColumnWidth = w.ideal; wide.minimumSupplementaryColumnWidth = w.min ?? w.ideal; wide.maximumSupplementaryColumnWidth = w.max ?? w.ideal
        }
      }
    }
  }
  /// The user, or the turn of the screen, shows other columns.
  private func displayed(_ m: UISplitViewController.DisplayMode) {
    guard let b = columns.visibility else { return }
    let v: NavigationSplitViewVisibility
    switch m {
    case .secondaryOnly: v = .detailOnly
    case .oneBesideSecondary, .oneOverSecondary: v = middle == nil ? .all : .doubleColumn
    default: v = .all
    }
    if v != b.wrappedValue && !(b.wrappedValue == .automatic && v != .detailOnly) { wanted = v; b.wrappedValue = v }
  }
  /// A column that lies over the others goes when something was chosen in it.
  private func chosen() { if let wide, wide.displayMode == .oneOverSecondary || wide.displayMode == .twoOverSecondary { wide.hide(.primary) } }
}
final class _ApxSplitController: UISplitViewController, UISplitViewControllerDelegate {
  var shown: (UISplitViewController.DisplayMode) -> Void = { _ in }
  func splitViewController(_ svc: UISplitViewController, willChangeTo displayMode: UISplitViewController.DisplayMode) { shown(displayMode) }
}

// MARK: Style and widths

public struct NavigationSplitViewStyleConfiguration {}
public protocol NavigationSplitViewStyle {
  associatedtype Body: View
  @ViewBuilder @MainActor(unsafe) func makeBody(configuration: Configuration) -> Body
  typealias Configuration = NavigationSplitViewStyleConfiguration
}
public struct AutomaticNavigationSplitViewStyle: NavigationSplitViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
public struct BalancedNavigationSplitViewStyle: NavigationSplitViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
public struct ProminentDetailNavigationSplitViewStyle: NavigationSplitViewStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { EmptyView() } }
extension NavigationSplitViewStyle where Self == AutomaticNavigationSplitViewStyle { @inlinable nonisolated public static var automatic: AutomaticNavigationSplitViewStyle { AutomaticNavigationSplitViewStyle() } }
extension NavigationSplitViewStyle where Self == BalancedNavigationSplitViewStyle { @inlinable nonisolated public static var balanced: BalancedNavigationSplitViewStyle { BalancedNavigationSplitViewStyle() } }
extension NavigationSplitViewStyle where Self == ProminentDetailNavigationSplitViewStyle { @inlinable nonisolated public static var prominentDetail: ProminentDetailNavigationSplitViewStyle { ProminentDetailNavigationSplitViewStyle() } }
extension EnvironmentValues {
  private enum Behavior {}
  var splitBehavior: UISplitViewController.SplitBehavior? { get { self[_ApxKey(Behavior.self, nil)] } set { self[_ApxKey(Behavior.self, nil)] = newValue } }
}
struct _ApxSplitStyleModifier: ViewModifier {
  typealias Body = Never
  let behavior: Int
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0.splitBehavior = UISplitViewController.SplitBehavior(rawValue: numericCast(m.behavior)) } }
}
extension View {
  nonisolated public func navigationSplitViewStyle<S: NavigationSplitViewStyle>(_ style: S) -> some View {
    modifier(_ApxSplitStyleModifier(behavior: style is BalancedNavigationSplitViewStyle ? 1 : style is ProminentDetailNavigationSplitViewStyle ? 2 : 0))
  }
  nonisolated public func navigationSplitViewColumnWidth(_ width: CGFloat) -> some View { _apxLook { $0.width = _ApxColumnWidth(min: width, ideal: width, max: width) } }
  nonisolated public func navigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View { _apxLook { $0.width = _ApxColumnWidth(min: min, ideal: ideal, max: max) } }
}
#endif
