// What a TabView with a sidebar lets the user arrange. A phone has no sidebar: there the bar stays as the app wrote it, as documented for
// all that is not the `sidebarAdaptable` style of an iPad (TabSidebar.swift).
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers
import CoreTransferable

public struct AdaptableTabBarPlacement: Hashable, Sendable {
  let n: Int
  public static let automatic = AdaptableTabBarPlacement(n: 0), sidebar = AdaptableTabBarPlacement(n: 1), tabBar = AdaptableTabBarPlacement(n: 2)
}
public struct TabBarPlacement: Hashable, Sendable {
  let n: Int
  public static let topBar = TabBarPlacement(n: 0), bottomBar = TabBarPlacement(n: 1), sidebar = TabBarPlacement(n: 2), ornament = TabBarPlacement(n: 3), pageIndicator = TabBarPlacement(n: 4)
}
public struct TabPlacement: Hashable, Sendable {
  let n: Int
  public static let automatic = TabPlacement(n: 0), pinned = TabPlacement(n: 1), sidebarOnly = TabPlacement(n: 2)
}
public struct TabCustomizationBehavior: Equatable, Sendable {
  let n: Int
  public static var automatic: TabCustomizationBehavior { TabCustomizationBehavior(n: 0) }
  public static var reorderable: TabCustomizationBehavior { TabCustomizationBehavior(n: 1) }
  public static var disabled: TabCustomizationBehavior { TabCustomizationBehavior(n: 2) }
}
public struct TabSearchActivation: Hashable, Sendable {
  let followsTab: Bool
  public static var automatic: TabSearchActivation { TabSearchActivation(followsTab: false) }
  public static var searchTabSelection: TabSearchActivation { TabSearchActivation(followsTab: true) }
}
public struct ContentToolbarPlacement: Hashable, Sendable { public static let tabViewSidebar = ContentToolbarPlacement() }

/// What the user changed, which an app keeps. UNDOCUMENTED: how it is written.
public struct TabViewCustomization: Equatable, Codable, Sendable {
  public struct SectionCustomization: Sendable {
    public internal(set) var tabOrder: [String]?
    public mutating func resetTabOrder() { tabOrder = nil }
  }
  public struct TabCustomization: Sendable {
    var sidebar = Bool?.none, bar = Bool?.none
    public var sidebarVisibility: Visibility { get { visibility(sidebar) } set { sidebar = isShown(newValue) } }
    public var tabBarVisibility: Visibility { visibility(bar) }
  }
  private var orders: [String: [String]] = [:], sidebar: [String: Bool] = [:], bar: [String: Bool] = [:]
  /// The tabs that the user put into the bar at the top, in their order. nil: that was left as it is.
  private(set) var barNames: [String]?
  var barOrder: [String]? { get { barNames } set { barNames = newValue } }
  /// Those that there were then.
  var barSeen: [String]?
  func isHidden(_ id: String) -> Bool? { sidebar[id].map { !$0 } }
  mutating func stand(_ id: String, _ s: Bool) { bar[id] = s }
  public init() {}
  public mutating func resetSectionOrder() { orders = [:] }
  public mutating func resetSectionOrder(for sectionID: String) { orders[sectionID] = nil }
  public mutating func resetVisibility() { sidebar = [:]; bar = [:]; barNames = nil; barSeen = nil }
  public subscript(sectionID id: String) -> [String]? { orders[id] }
  public subscript(sidebarVisibility id: String) -> Visibility { get { visibility(sidebar[id]) } set { sidebar[id] = isShown(newValue) } }
  public subscript(section id: String) -> SectionCustomization { get { SectionCustomization(tabOrder: orders[id]) } set { orders[id] = newValue.tabOrder } }
  public subscript(tab id: String) -> TabCustomization { get { TabCustomization(sidebar: sidebar[id], bar: bar[id]) } set { sidebar[id] = newValue.sidebar; bar[id] = newValue.bar } }
}
private func visibility(_ b: Bool?) -> Visibility { b.map { $0 ? .visible : .hidden } ?? .automatic }
private func isShown(_ v: Visibility) -> Bool? { v == .automatic ? nil : v == .visible }
extension TabViewCustomization {
  var written: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }
  init?(written s: String) { guard let v = try? JSONDecoder().decode(Self.self, from: Data(s.utf8)) else { return nil }; self = v }
}

extension EnvironmentValues {
  private enum Placement {}
  private enum Searching {}
  public internal(set) var tabBarPlacement: TabBarPlacement? { get { self[_ApxKey(Placement.self, nil)] } set { self[_ApxKey(Placement.self, nil)] = newValue } }
  /// Only a sidebar shows the tabs of a section below its title.
  public var isTabBarShowingSections: Bool { tabBarPlacement == .sidebar }
  var tabSearchActivation: TabSearchActivation { get { self[_ApxKey(Searching.self, .automatic)] } set { self[_ApxKey(Searching.self, .automatic)] = newValue } }
}
/// The environment inside a TabView, made anew only when the one around it is another.
struct _ApxTabInside {
  private var from: _ApxEnvironmentEntry?, at: TabBarPlacement?, made: EnvironmentValues?
  mutating func of(_ e: EnvironmentValues, _ p: TabBarPlacement) -> EnvironmentValues {
    if let made, from === e.head, at == p { return made }
    var i = e
    i.tabBarPlacement = p; i.tabExtras = nil; i.tabBarMinimizing = .automatic; i.pageIndexPlate = "automatic"; from = e.head; at = p; made = i; return i
  }
}

extension View {
  nonisolated public func tabViewSearchActivation(_ activation: TabSearchActivation) -> some View { environment(\.tabSearchActivation, activation) }
}

// MARK: Tabs

/// Tabs whose type is not known.
public struct AnyTabContent<SelectionValue: Hashable>: TabContent {
  public typealias TabValue = SelectionValue
  public typealias Body = Never
  let content: any TabContent
  nonisolated public init<T: TabContent>(_ tabContent: T) where SelectionValue == T.TabValue { content = tabContent }
  public var _identifiedView: some View { _ApxTabView(tab: self) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) {
    func one<T: TabContent>(_ t: T) { T._apxPartOfTabs(t, at + [AnyHashable(ObjectIdentifier(T.self))], &out, n) }
    one(s.content)
  }
}
extension TabContentBuilder {
  @inlinable public static func buildLimitedAvailability<T: TabContent>(_ content: T) -> AnyTabContent<T.TabValue> { AnyTabContent(content) }
}
extension Group: TabContent where Content: TabContent {
  public typealias TabValue = Content.TabValue
  public var _identifiedView: Group<Content._IdentifiedView> { Group<Content._IdentifiedView>(_apx: content._identifiedView) }
  public static func _apxPartOfTabs(_ s: Self, _ at: [AnyHashable], _ out: inout [_ApxTabItem_], _ n: _ApxNode) { Content._apxPartOfTabs(s.content, at, &out, n) }
  nonisolated public init<V: Hashable>(@TabContentBuilder<V> content: () -> Content) where V == Content.TabValue { self.init(_apx: content()) }
}
extension TabSection where Content: TabContent, SelectionValue: Hashable {
  nonisolated public init(@TabContentBuilder<SelectionValue> content: () -> Content) where Header == EmptyView, Footer == EmptyView { self.content = content(); header = EmptyView() }
}
extension TabContent {
  /// What a view has as a modifier goes to one that lies over the tab's button. Of several tabs each gets its own.
  nonisolated func _apxOnButton(_ f: @escaping (AnyView) -> AnyView) -> some TabContent<TabValue> { _ApxTabChange(content: self) { $0.onButton.append(f) } }
  public func draggable<T: Transferable>(_ payload: @autoclosure @escaping () -> T) -> some TabContent<TabValue> { _apxOnButton { AnyView($0.draggable(payload())) } }
  public func dropDestination<T: Transferable>(for payloadType: T.Type = T.self, action: @escaping ([T]) -> Void) -> some TabContent<TabValue> { _apxOnButton { AnyView($0.dropDestination(for: T.self) { got, _ in action(got); return true }) } }
  nonisolated public func springLoadingBehavior(_ behavior: SpringLoadingBehavior) -> some TabContent<TabValue> { _ApxTabChange(content: self) { $0.isSpring = behavior == .enabled } }
  nonisolated public func popover<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil, @ViewBuilder content: @escaping () -> Content) -> some TabContent<TabValue> {
    _apxOnButton { AnyView($0.modifier(_ApxSheetModifier(.popover, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, anchor: attachmentAnchor, edge: arrowEdge))) }
  }
  nonisolated public func popover<Item: Identifiable, Content: View>(item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge? = nil, @ViewBuilder content: @escaping (Item) -> Content) -> some TabContent<TabValue> {
    _apxOnButton { AnyView($0.modifier(_ApxSheetModifier(.popover, id: item.wrappedValue.map { AnyHashable($0.id) }, item.wrappedValue.map { i in { AnyView(content(i)) } }, ended: { item.wrappedValue = nil }, anchor: attachmentAnchor, edge: arrowEdge))) }
  }

  nonisolated public func disabled(_ disabled: Bool) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if disabled { $0.isDisabled = true } } }
  nonisolated public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool = true) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if isEnabled { $0.names.identifier = identifier } } }
  nonisolated public func accessibilityLabel(_ label: Text, isEnabled: Bool = true) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if isEnabled { $0.names.label = label } } }
  nonisolated public func accessibilityLabel(_ labelKey: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityLabel(Text(labelKey), isEnabled: isEnabled) }
  @_disfavoredOverload nonisolated public func accessibilityLabel<S: StringProtocol>(_ label: S, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityLabel(Text(label), isEnabled: isEnabled) }
  nonisolated public func accessibilityValue(_ valueDescription: Text, isEnabled: Bool = true) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if isEnabled { $0.names.value = valueDescription } } }
  nonisolated public func accessibilityValue(_ valueKey: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityValue(Text(valueKey), isEnabled: isEnabled) }
  @_disfavoredOverload nonisolated public func accessibilityValue<S: StringProtocol>(_ value: S, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityValue(Text(value), isEnabled: isEnabled) }
  nonisolated public func accessibilityHint(_ hint: Text, isEnabled: Bool = true) -> some TabContent<TabValue> { _ApxTabChange(content: self) { if isEnabled { $0.names.hint = hint } } }
  nonisolated public func accessibilityHint(_ hintKey: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityHint(Text(hintKey), isEnabled: isEnabled) }
  @_disfavoredOverload nonisolated public func accessibilityHint<S: StringProtocol>(_ hint: S, isEnabled: Bool = true) -> some TabContent<TabValue> { accessibilityHint(Text(hint), isEnabled: isEnabled) }
  nonisolated public func accessibilityInputLabels(_ inputLabels: [Text], isEnabled: Bool = true) -> some TabContent<TabValue> { self }
  nonisolated public func accessibilityInputLabels(_ inputLabelKeys: [LocalizedStringKey], isEnabled: Bool = true) -> some TabContent<TabValue> { self }
  @_disfavoredOverload nonisolated public func accessibilityInputLabels<S: StringProtocol>(_ inputLabels: [S], isEnabled: Bool = true) -> some TabContent<TabValue> { self }
}
struct _ApxTabNames {
  var identifier: String?, label: Text?, value: Text?, hint: Text?
  func write(to i: UITabBarItem, _ e: EnvironmentValues) {
    if let identifier { i.accessibilityIdentifier = identifier }
    if let label { i.accessibilityLabel = label.string(e) }
    if let value { i.accessibilityValue = value.string(e) }
    if let hint { i.accessibilityHint = hint.string(e) }
  }
}
/// The search field of a tab, or of what is around the whole TabView.
func _apxSearch(of tabs: _ApxNode, _ page: _ApxNode?) -> _ApxSearchNode? {
  func inside(_ n: _ApxNode) -> _ApxSearchNode? {
    if let s = n as? _ApxSearchNode { return s }
    for c in n.children { if let s = inside(c) { return s } }
    return n.trees.lazy.compactMap { $0.root.flatMap(inside) }.first
  }
  if let s = page.flatMap(inside) { return s }
  var n = tabs.above
  while let x = n { if let s = x as? _ApxSearchNode { return s }; n = x.above }
  return nil
}
#endif
