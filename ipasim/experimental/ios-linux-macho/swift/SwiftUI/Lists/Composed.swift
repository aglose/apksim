// Views of rows and lists that are made of others: badges, OutlineGroup, ContentUnavailableView.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: badge

public struct BadgeProminence: Hashable, Sendable {
  enum Kind { case decreased, standard, increased }
  let kind: Kind
  public static let decreased = BadgeProminence(kind: .decreased), standard = BadgeProminence(kind: .standard), increased = BadgeProminence(kind: .increased)
}
extension EnvironmentValues { private enum Badge {}; public var badgeProminence: BadgeProminence { get { self[_ApxKey(Badge.self, .standard)] } set { self[_ApxKey(Badge.self, .standard)] = newValue } } }
extension View {
  nonisolated public func badgeProminence(_ prominence: BadgeProminence) -> some View { environment(\.badgeProminence, prominence) }
}

// MARK: Styles

/// A view of a style's configuration, whose content somebody else made.
struct _ApxGivenView: View { let view: AnyView; typealias Body = Never
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { AnyView._apxNode(v.view, old, cx) }
}
/// What the body of an app's style makes.
final class _ApxStyledNode: _ApxNode { var make: ((_ApxNode) -> AnyView)?; override func update() { only(_apxTracking(self) { make!(self) }, context) } }

// MARK: OutlineGroup

public struct OutlineSubgroupChildren: View { let _apx: AnyView; public var body: some View { _ApxGivenView(view: _apx) } }
/// A tree of data: an element with children is a DisclosureGroup, another one its row.
public struct OutlineGroup<Data: RandomAccessCollection, ID: Hashable, Parent, Leaf, Subgroup> {
  /// `root`: the one element that is above all others, and no `data` then.
  let root: Data.Element?, data: Data?, id: KeyPath<Data.Element, ID>, children: (Data.Element) -> Data?, row: (Data.Element) -> Leaf
}
extension OutlineGroup: View where Parent: View, Leaf: View, Subgroup: View {
  public var body: some View {
    if let root { one(root) }
    if let data { ForEach(data, id: id, content: one) }
  }
  @ViewBuilder private func one(_ e: Data.Element) -> some View {
    if let c = children(e) {
      DisclosureGroup(nil, row(e)) { OutlineSubgroupChildren(_apx: AnyView(OutlineGroup(root: nil, data: c, id: id, children: children, row: row))) }
    } else { row(e) }
  }
}
// The names of these say that the element is Identifiable by the extension, and not by the initializer.
extension OutlineGroup where ID == Data.Element.ID, Parent: View, Parent == Leaf, Subgroup == DisclosureGroup<Parent, OutlineSubgroupChildren>, Data.Element: Identifiable {
  public init<DataElement: Identifiable>(_ data: Data, children: KeyPath<DataElement, Data?>, @ViewBuilder content: @escaping (DataElement) -> Leaf) where ID == DataElement.ID, DataElement == Data.Element {
    self.init(root: nil, data: data, id: \.id, children: { $0[keyPath: children] }, row: content)
  }
  public init<DataElement: Identifiable>(_ root: DataElement, children: KeyPath<DataElement, Data?>, @ViewBuilder content: @escaping (DataElement) -> Leaf) where ID == DataElement.ID, DataElement == Data.Element {
    self.init(root: root, data: nil, id: \.id, children: { $0[keyPath: children] }, row: content)
  }
}
extension OutlineGroup where Parent: View, Parent == Leaf, Subgroup == DisclosureGroup<Parent, OutlineSubgroupChildren> {
  public init<DataElement>(_ data: Data, id: KeyPath<DataElement, ID>, children: KeyPath<DataElement, Data?>, @ViewBuilder content: @escaping (DataElement) -> Leaf) where DataElement == Data.Element {
    self.init(root: nil, data: data, id: id, children: { $0[keyPath: children] }, row: content)
  }
  public init<DataElement>(_ root: DataElement, id: KeyPath<DataElement, ID>, children: KeyPath<DataElement, Data?>, @ViewBuilder content: @escaping (DataElement) -> Leaf) where DataElement == Data.Element {
    self.init(root: root, data: nil, id: id, children: { $0[keyPath: children] }, row: content)
  }
}
extension List where SelectionValue == Never {
  public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, children: KeyPath<Data.Element, Data?>, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent)
    where Content == OutlineGroup<Data, Data.Element.ID, RowContent, RowContent, DisclosureGroup<RowContent, OutlineSubgroupChildren>>, Data.Element: Identifiable {
    self.init { OutlineGroup(data, children: children, content: rowContent) }
  }
}

// MARK: ContentUnavailableView

public struct ContentUnavailableView<Label: View, Description: View, Actions: View>: View {  // LAYOUT: apps ask the library for it
  var label: Label
  var description: Description
  var actions: Actions
  public init(@ViewBuilder label: () -> Label, @ViewBuilder description: () -> Description = { EmptyView() }, @ViewBuilder actions: () -> Actions = { EmptyView() }) { self.label = label(); self.description = description(); self.actions = actions() }
  /// UNDOCUMENTED: sizes and distances. It fills the space that it has.
  public var body: some View {
    VStack(spacing: 20) {
      VStack(spacing: 8) {
        _ApxUnavailableLabel(label: AnyView(label))
        description.font(.subheadline).foregroundStyle(Color.secondary)
      }
      actions
    }
    .multilineTextAlignment(.center).padding(.horizontal, 32)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}
/// The symbol above the title: a Label's own two parts are put there.
private struct _ApxUnavailableLabel: View { let label: AnyView; var body: some View { label.labelStyle(_ApxUnavailableStyle()) } }
private struct _ApxUnavailableStyle: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    VStack(spacing: 12) {
      configuration.icon.font(.system(size: 48)).foregroundStyle(Color.secondary)
      configuration.title.font(.title2.weight(.bold))
    }
  }
}
public struct SearchUnavailableContent {
  public struct Label: View { let text: String?; public var body: some View { SwiftUI.Label(title: { if let text, !text.isEmpty { Text("No Results for \u{201C}\(text)\u{201D}") } else { Text("No Results") } }, icon: { Image(systemName: "magnifyingglass") }) } }
  public struct Description: View { let text: String?; public var body: some View { Text("Check the spelling or try a new search.") } }
  public struct Actions: View { public var body: some View { EmptyView() } }
}
extension ContentUnavailableView where Label == SearchUnavailableContent.Label, Description == SearchUnavailableContent.Description, Actions == SearchUnavailableContent.Actions {
  public static var search: Self { Self(label: { Label(text: nil) }, description: { Description(text: nil) }, actions: { Actions() }) }
  public static func search(text: String) -> Self { Self(label: { Label(text: text) }, description: { Description(text: text) }, actions: { Actions() }) }
}
extension ContentUnavailableView where Label == SwiftUI.Label<Text, Image>, Description == Text?, Actions == EmptyView {
  nonisolated public init(_ title: LocalizedStringKey, systemImage name: String, description: Text? = nil) { label = SwiftUI.Label(title, systemImage: name); self.description = description; actions = EmptyView() }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage name: String, description: Text? = nil) { label = SwiftUI.Label(title, systemImage: name); self.description = description; actions = EmptyView() }
  nonisolated public init(_ title: LocalizedStringKey, image name: String, description: Text? = nil) { label = SwiftUI.Label(title, image: name); self.description = description; actions = EmptyView() }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, image name: String, description: Text? = nil) { label = SwiftUI.Label(title, image: name); self.description = description; actions = EmptyView() }
}
#endif
