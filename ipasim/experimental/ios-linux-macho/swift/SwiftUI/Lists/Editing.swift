// Lists that change the collection behind a binding (`editActions`), and what a list does for the rows that are selected.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct EditActions<Data>: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
}
extension EditActions where Data: MutableCollection { public static var move: EditActions<Data> { EditActions(rawValue: 1) } }
extension EditActions where Data: RangeReplaceableCollection { public static var delete: EditActions<Data> { EditActions(rawValue: 2) } }
extension EditActions where Data: MutableCollection, Data: RangeReplaceableCollection { public static var all: EditActions<Data> { [.move, .delete] } }

/// The places of a collection with the names of what is there.
public struct IndexedIdentifierCollection<Base: Collection, ID: Hashable>: Collection {
  public struct Element { let index: Base.Index, id: ID }
  public typealias Index = Base.Index
  let base: Base, id: KeyPath<Base.Element, ID>
  public var startIndex: Index { base.startIndex }
  public var endIndex: Index { base.endIndex }
  public subscript(position: Index) -> Element { Element(index: position, id: base[position][keyPath: id]) }
  public func index(after i: Index) -> Index { base.index(after: i) }
}
extension IndexedIdentifierCollection: BidirectionalCollection where Base: BidirectionalCollection { public func index(before i: Index) -> Index { base.index(before: i) } }
extension IndexedIdentifierCollection: RandomAccessCollection where Base: RandomAccessCollection {
  public func index(_ i: Index, offsetBy n: Int) -> Index { base.index(i, offsetBy: n) }
  public func distance(from a: Index, to b: Index) -> Int { base.distance(from: a, to: b) }
}

/// A row with what the user may do to it.
public struct EditableCollectionContent<Content, Data> {
  let content: Content, delete: ((IndexSet) -> Void)?, move: ((IndexSet, Int) -> Void)?
}
extension EditableCollectionContent: View where Content: View {
  public var body: some View { content._trait(OnDeleteTraitKey.self, delete)._trait(OnMoveTraitKey.self, move) }
}
extension ForEach {
  nonisolated public init<C: MutableCollection & RandomAccessCollection, R: View>(_ data: Binding<C>, id: KeyPath<C.Element, ID>, editActions: EditActions<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> R)
    where Data == IndexedIdentifierCollection<C, ID>, Content == EditableCollectionContent<R, C>, C.Index: Hashable {
    let delete: ((IndexSet) -> Void)? = !editActions.contains(EditActions(rawValue: 2)) ? nil : { gone in
      func without<X: RangeReplaceableCollection>(_ x: X) -> Any { var o = X(); for (i, e) in x.enumerated() where !gone.contains(i) { o.append(e) }; return o }
      if let r = data.wrappedValue as? any RangeReplaceableCollection { data.wrappedValue = without(r) as! C }
    }
    let move: ((IndexSet, Int) -> Void)? = !editActions.contains(EditActions(rawValue: 1)) ? nil : { data.wrappedValue.move(fromOffsets: $0, toOffset: $1) }
    self.init(data: IndexedIdentifierCollection(base: data.wrappedValue, id: id), content: { EditableCollectionContent(content: content(data[$0.index]), delete: delete, move: move) }, id: { $0.id })
  }
  nonisolated public init<C: MutableCollection & RandomAccessCollection, R: View>(_ data: Binding<C>, editActions: EditActions<C>, @ViewBuilder content: @escaping (Binding<C.Element>) -> R)
    where Data == IndexedIdentifierCollection<C, ID>, Content == EditableCollectionContent<R, C>, C.Element: Identifiable, ID == C.Element.ID, C.Index: Hashable { self.init(data, id: \.id, editActions: editActions, content: content) }
}
extension List {
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, RowContent: View>(_ data: Binding<Data>, editActions: EditActions<Data>, selection: Binding<Set<SelectionValue>>?, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<RowContent, Data>>, Data.Element: Identifiable, Data.Index: Hashable { self.init(_apx: ForEach(data, editActions: editActions, content: rowContent), selection) }
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, RowContent: View>(_ data: Binding<Data>, editActions: EditActions<Data>, selection: Binding<SelectionValue?>?, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<RowContent, Data>>, Data.Element: Identifiable, Data.Index: Hashable { self.init(_apx: ForEach(data, editActions: editActions, content: rowContent), nil, selection) }
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data>, selection: Binding<Set<SelectionValue>>?, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<RowContent, Data>>, Data.Index: Hashable { self.init(_apx: ForEach(data, id: id, editActions: editActions, content: rowContent), selection) }
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data>, selection: Binding<SelectionValue?>?, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<RowContent, Data>>, Data.Index: Hashable { self.init(_apx: ForEach(data, id: id, editActions: editActions, content: rowContent), nil, selection) }
  nonisolated init(_apx c: Content, _ many: Binding<Set<SelectionValue>>? = nil, _ one: Binding<SelectionValue?>? = nil) { selection = many; self.one = one; content = c }
}
extension List where SelectionValue == Never {
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, RowContent: View>(_ data: Binding<Data>, editActions: EditActions<Data>, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, Data.Element.ID>, Data.Element.ID, EditableCollectionContent<RowContent, Data>>, Data.Element: Identifiable, Data.Index: Hashable { self.init(_apx: ForEach(data, editActions: editActions, content: rowContent)) }
  nonisolated public init<Data: MutableCollection & RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Binding<Data>, id: KeyPath<Data.Element, ID>, editActions: EditActions<Data>, @ViewBuilder rowContent: @escaping (Binding<Data.Element>) -> RowContent)
    where Content == ForEach<IndexedIdentifierCollection<Data, ID>, ID, EditableCollectionContent<RowContent, Data>>, Data.Index: Hashable { self.init(_apx: ForEach(data, id: id, editActions: editActions, content: rowContent)) }
}

// MARK: contextMenu(forSelectionType:)

/// What a list around which it stands does with the values of its rows.
struct _ApxSelectionMenu {
  let type: ObjectIdentifier, menu: ([AnyHashable]) -> AnyView, primary: (([AnyHashable]) -> Void)?
}
extension EnvironmentValues {
  private enum Selected {}
  var selectionMenu: _ApxSelectionMenu? { get { self[_ApxKey(Selected.self, nil)] } set { self[_ApxKey(Selected.self, nil)] = newValue } }
}
private struct _ApxSelectionMenuModifier: ViewModifier {
  typealias Body = Never
  let menu: _ApxSelectionMenu
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxEnvironmentNode.make(m, c, old, cx) { $0.selectionMenu = m.menu } }
}
extension View {
  /// Of a row outside the selection it is for that one alone, of one in it for all that are selected. What it is for with no row under the
  /// finger (an empty set) is not shown here.
  nonisolated public func contextMenu<I: Hashable, M: View>(forSelectionType itemType: I.Type = I.self, @ViewBuilder menu: @escaping (Set<I>) -> M, primaryAction: ((Set<I>) -> Void)? = nil) -> some View {
    func set(_ a: [AnyHashable]) -> Set<I> { Set(a.compactMap { $0.base as? I }) }
    return modifier(_ApxSelectionMenuModifier(menu: _ApxSelectionMenu(type: ObjectIdentifier(I.self), menu: { AnyView(menu(set($0))) }, primary: primaryAction.map { f in { f(set($0)) } })))
  }
}
#endif
