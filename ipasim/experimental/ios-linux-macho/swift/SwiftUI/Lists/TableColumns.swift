// The columns of a Table: what is in them, how wide they are, and what an app or a person may change of them. Names from the documentation only.
#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Ours: a column without its types.
public struct _ApxTableColumn {
  var label: AnyView, cell: (Any) -> AnyView
  /// Points. A column has one of these at least, or takes its part of what is left.
  var least: CGFloat?, ideal: CGFloat?, most: CGFloat?
  /// A SortComparator.
  var order: Any?
  var alignment = TableColumnAlignment.automatic, name: String?, visibility = Visibility.automatic
}

// Xcode records these requirements in a custom column's witness table. As with View,
// the runner reads the body directly and never asks Apple's graph to make content.
public struct _TableColumnInputs {}
public struct _TableColumnOutputs {}
public protocol TableColumnContent<TableRowValue, TableColumnSortComparator> {
  associatedtype TableRowValue: Identifiable
  associatedtype TableColumnSortComparator: SortComparator
  associatedtype TableColumnBody: TableColumnContent = Never
  var tableColumnBody: TableColumnBody { get }
  static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs
  static func _tableColumnCount(inputs: _TableColumnInputs) -> Int?
#if !APX_CLIENT
  var _apxColumns: [_ApxTableColumn] { get }
#endif
}
extension TableColumnContent where TableColumnBody == Never {
  public var tableColumnBody: Never { fatalError("Primitive column has no body") }
}
extension Never: TableColumnContent {
  public typealias TableColumnSortComparator = Never
}
extension TableColumnContent {
  public static func _makeContent(content: _GraphValue<Self>, inputs: _TableColumnInputs) -> _TableColumnOutputs { _apxNotRun("_makeContent") }
  public static func _tableColumnCount(inputs: _TableColumnInputs) -> Int? { nil }
#if !APX_CLIENT
  public var _apxColumns: [_ApxTableColumn] {
    if TableColumnBody.self != Never.self { return tableColumnBody._apxColumns }
    _apxGap("the type \(Self.self) of a table's column"); return []
  }
#endif
}
public struct TableColumn<RowValue: Identifiable, Sort: SortComparator, Content: View, Label: View>: TableColumnContent {
  public typealias TableRowValue = RowValue
  public typealias TableColumnSortComparator = Sort
  let label: Label, content: (RowValue) -> Content
  var order: Sort?, least: CGFloat?, ideal: CGFloat?, most: CGFloat?
  init(_ l: Label, _ o: Sort?, _ c: @escaping (RowValue) -> Content) { label = l; order = o; content = c }
  public var _apxColumns: [_ApxTableColumn] {
    let content = content
    return [_ApxTableColumn(label: AnyView(label), cell: { ($0 as? RowValue).map { AnyView(content($0)) } ?? AnyView(EmptyView()) }, least: least, ideal: ideal, most: most, order: order)]
  }
  @available(*, deprecated) nonisolated public func width() -> TableColumn { self }
  nonisolated public func width(_ width: CGFloat? = nil) -> TableColumn { var c = self; if let width { c.least = width; c.ideal = width; c.most = width }; return c }
  nonisolated public func width(min: CGFloat? = nil, ideal: CGFloat? = nil, max: CGFloat? = nil) -> TableColumn {
    var c = self
    c.least = min ?? c.least; c.ideal = ideal ?? c.ideal; c.most = max ?? c.most
    return c
  }
}
extension TableColumn where Sort == Never, Label == Text {
  public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(titleKey), nil, content) }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(title), nil, content) }
  @_disfavoredOverload public init(_ text: Text, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(text, nil, content) }
  public init(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, String>) where Content == Text { self.init(Text(titleKey), nil) { Text($0[keyPath: value]) } }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String>) where Content == Text { self.init(Text(title), nil) { Text($0[keyPath: value]) } }
  @_disfavoredOverload public init(_ text: Text, value: KeyPath<RowValue, String>) where Content == Text { self.init(text, nil) { Text($0[keyPath: value]) } }
}
/// Columns that a Table with a `sortOrder` can be sorted by, where it has headers to tap on.
extension TableColumn where Sort == KeyPathComparator<RowValue>, Label == Text {
  public init<V: Comparable>(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, V>, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(titleKey), KeyPathComparator(value), content) }
  @_disfavoredOverload public init<S: StringProtocol, V: Comparable>(_ title: S, value: KeyPath<RowValue, V>, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(title), KeyPathComparator(value), content) }
  @_disfavoredOverload public init<V: Comparable>(_ text: Text, value: KeyPath<RowValue, V>, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(text, KeyPathComparator(value), content) }
  public init(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard, @ViewBuilder content: @escaping (RowValue) -> Content) {
    self.init(Text(titleKey), KeyPathComparator(value, comparator: comparator), content)
  }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard, @ViewBuilder content: @escaping (RowValue) -> Content) {
    self.init(Text(title), KeyPathComparator(value, comparator: comparator), content)
  }
  public init(_ titleKey: LocalizedStringKey, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard) where Content == Text {
    self.init(Text(titleKey), KeyPathComparator(value, comparator: comparator)) { Text($0[keyPath: value]) }
  }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, value: KeyPath<RowValue, String>, comparator: String.StandardComparator = .localizedStandard) where Content == Text {
    self.init(Text(title), KeyPathComparator(value, comparator: comparator)) { Text($0[keyPath: value]) }
  }
}
extension TableColumn where Label == Text {
  public init(_ titleKey: LocalizedStringKey, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(titleKey), comparator, content) }
  @_disfavoredOverload public init<S: StringProtocol>(_ title: S, sortUsing comparator: Sort, @ViewBuilder content: @escaping (RowValue) -> Content) { self.init(Text(title), comparator, content) }
}

// MARK: Several

public struct TupleTableColumnContent<RowValue: Identifiable, Sort: SortComparator, T>: TableColumnContent {
  public typealias TableRowValue = RowValue
  public typealias TableColumnSortComparator = Sort
  public var value: T
  let all: [_ApxTableColumn]
  public var _apxColumns: [_ApxTableColumn] { all }
}
/// One for each element.
public struct TableColumnForEach<Data: RandomAccessCollection, ID: Hashable, RowValue, Sort, Content: TableColumnContent>: TableColumnContent where RowValue == Content.TableRowValue, Sort == Content.TableColumnSortComparator {
  public typealias TableRowValue = RowValue
  public typealias TableColumnSortComparator = Sort
  public var data: Data
  public var content: (Data.Element) -> Content
  nonisolated public init(_ data: Data, @TableColumnBuilder<TableRowValue, TableColumnSortComparator> content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { self.data = data; self.content = content }
  nonisolated public init(_ data: Data, id: KeyPath<Data.Element, ID>, @TableColumnBuilder<TableRowValue, TableColumnSortComparator> content: @escaping (Data.Element) -> Content) { self.data = data; self.content = content }
  public var _apxColumns: [_ApxTableColumn] { data.flatMap { content($0)._apxColumns } }
}
extension Group: TableColumnContent where Content: TableColumnContent {
  public typealias TableRowValue = Content.TableRowValue
  public typealias TableColumnSortComparator = Content.TableColumnSortComparator
  nonisolated public init<R, C>(@TableColumnBuilder<R, C> content: () -> Content) where R == Content.TableRowValue, C == Content.TableColumnSortComparator { self.init(_apx: content()) }
#if !APX_CLIENT
  public var _apxColumns: [_ApxTableColumn] { _apxContent._apxColumns }
#endif
}
extension Optional: TableColumnContent where Wrapped: TableColumnContent {
  public typealias TableRowValue = Wrapped.TableRowValue
  public typealias TableColumnSortComparator = Wrapped.TableColumnSortComparator
  public typealias TableColumnBody = Never
#if !APX_CLIENT
  public var _apxColumns: [_ApxTableColumn] { self?._apxColumns ?? [] }
#endif
}
extension _ConditionalContent: TableColumnContent where TrueContent: TableColumnContent, FalseContent: TableColumnContent, TrueContent.TableRowValue == FalseContent.TableRowValue, TrueContent.TableColumnSortComparator == FalseContent.TableColumnSortComparator {
  public typealias TableRowValue = TrueContent.TableRowValue
  public typealias TableColumnSortComparator = TrueContent.TableColumnSortComparator
  public typealias TableColumnBody = Never
#if !APX_CLIENT
  public var _apxColumns: [_ApxTableColumn] { switch storage { case .trueContent(let t): t._apxColumns; case .falseContent(let f): f._apxColumns } }
#endif
}
struct _ApxColumnsOnly<RowValue: Identifiable, Sort: SortComparator>: TableColumnContent {
  typealias TableRowValue = RowValue
  typealias TableColumnSortComparator = Sort
  let _apxColumns: [_ApxTableColumn]
}
@resultBuilder public struct TableColumnBuilder<RowValue: Identifiable, Sort: SortComparator> {
  public static func buildExpression<C: TableColumnContent>(_ column: C) -> C where C.TableRowValue == RowValue, C.TableColumnSortComparator == Sort { column }
  /// A column that nobody can sort by, in a table with an order.
  @_disfavoredOverload public static func buildExpression<C: TableColumnContent>(_ column: C) -> C where C.TableRowValue == RowValue, C.TableColumnSortComparator == Never { column }
  public static func buildBlock<C: TableColumnContent>(_ column: C) -> C where C.TableRowValue == RowValue { column }
  public static func buildBlock<C: TableColumnContent, each D: TableColumnContent>(_ c: C, _ d: repeat each D) -> TupleTableColumnContent<RowValue, Sort, (C, repeat each D)> where C.TableRowValue == RowValue {
    var all = c._apxColumns
    repeat all.append(contentsOf: (each d)._apxColumns)
    return TupleTableColumnContent(value: (c, repeat each d), all: all)
  }
  public static func buildIf<C: TableColumnContent>(_ content: C?) -> C? where RowValue == C.TableRowValue, C.TableColumnSortComparator == Sort { content }
  @_disfavoredOverload public static func buildIf<C: TableColumnContent>(_ content: C?) -> C? where RowValue == C.TableRowValue, C.TableColumnSortComparator == Never { content }
  public static func buildEither<T: TableColumnContent, F: TableColumnContent>(first: T) -> _ConditionalContent<T, F> where RowValue == T.TableRowValue, Sort == T.TableColumnSortComparator, T.TableColumnSortComparator == F.TableColumnSortComparator, T.TableRowValue == F.TableRowValue { _ConditionalContent(storage: .trueContent(first)) }
  public static func buildEither<T: TableColumnContent, F: TableColumnContent>(second: F) -> _ConditionalContent<T, F> where RowValue == T.TableRowValue, Sort == T.TableColumnSortComparator, T.TableColumnSortComparator == F.TableColumnSortComparator, T.TableRowValue == F.TableRowValue { _ConditionalContent(storage: .falseContent(second)) }
  public static func buildLimitedAvailability(_ content: any TableColumnContent<RowValue, Sort>) -> some TableColumnContent<RowValue, Sort> { _ApxColumnsOnly<RowValue, Sort>(_apxColumns: content._apxColumns) }
}

// MARK: What is said of a column

public struct TableColumnAlignment: Hashable, Sendable {
  enum Kind: Hashable, Sendable { case automatic, leading, center, trailing, numeric(Locale.NumberingSystem?) }
  let kind: Kind
  public static var automatic: TableColumnAlignment { .init(kind: .automatic) }
  public static var leading: TableColumnAlignment { .init(kind: .leading) }
  public static var center: TableColumnAlignment { .init(kind: .center) }
  public static var trailing: TableColumnAlignment { .init(kind: .trailing) }
  public static var numeric: TableColumnAlignment { .init(kind: .numeric(nil)) }
  public static func numeric(_ numberingSystem: Locale.NumberingSystem) -> TableColumnAlignment { .init(kind: .numeric(numberingSystem)) }
  /// Digits are written from the left in every script here, so that numbers end at the right on any screen. UNDOCUMENTED: which ones do not.
  func alignment(_ d: LayoutDirection) -> HorizontalAlignment {
    switch kind { case .automatic, .leading: .leading; case .center: .center; case .trailing: .trailing; case .numeric: d == .rightToLeft ? .leading : .trailing }
  }
}
public struct TableColumnCustomizationBehavior: SetAlgebra, Sendable {
  private var parts: Set<Int>
  public init() { parts = [] }
  private init(_ p: Set<Int>) { parts = p }
  public static var reorder: Self { .init([0]) }
  public static var resize: Self { .init([1]) }
  public static var visibility: Self { .init([2]) }
  public static var all: Self { .init([0, 1, 2]) }
  public typealias Element = TableColumnCustomizationBehavior
  public typealias ArrayLiteralElement = TableColumnCustomizationBehavior
  public init(arrayLiteral elements: Self...) { parts = elements.reduce(into: []) { $0.formUnion($1.parts) } }
  public func contains(_ m: Self) -> Bool { m.parts.isSubset(of: parts) }
  public func union(_ o: Self) -> Self { .init(parts.union(o.parts)) }
  public func intersection(_ o: Self) -> Self { .init(parts.intersection(o.parts)) }
  public func symmetricDifference(_ o: Self) -> Self { .init(parts.symmetricDifference(o.parts)) }
  @discardableResult public mutating func insert(_ m: Self) -> (inserted: Bool, memberAfterInsert: Self) { let had = contains(m); parts.formUnion(m.parts); return (!had, m) }
  @discardableResult public mutating func remove(_ m: Self) -> Self? { let had = parts.intersection(m.parts); parts.subtract(m.parts); return had.isEmpty ? nil : .init(had) }
  @discardableResult public mutating func update(with m: Self) -> Self? { let had = parts.intersection(m.parts); parts.formUnion(m.parts); return had.isEmpty ? nil : .init(had) }
  public mutating func formUnion(_ o: Self) { self = union(o) }
  public mutating func formIntersection(_ o: Self) { self = intersection(o) }
  public mutating func formSymmetricDifference(_ o: Self) { self = symmetricDifference(o) }
}
/// Which columns are seen. On iOS nobody can move one, so that there is no order to keep.
public struct TableColumnCustomization<RowValue: Identifiable>: Equatable, Codable, Sendable {
  var shown: [String: Bool] = [:]
  public init() {}
  public subscript(visibility id: String) -> Visibility {
    get { shown[id].map { $0 ? .visible : .hidden } ?? .automatic }
    set { shown[id] = newValue == .automatic ? nil : newValue == .visible }
  }
  public mutating func resetOrder() {}
  var written: String? { (try? JSONEncoder().encode(self)).flatMap { String(data: $0, encoding: .utf8) } }
  init?(written s: String) { guard let v = try? JSONDecoder().decode(Self.self, from: Foundation.Data(s.utf8)) else { return nil }; self = v }
}
struct _ApxChangedColumns<Base: TableColumnContent>: TableColumnContent {
  typealias TableRowValue = Base.TableRowValue
  typealias TableColumnSortComparator = Base.TableColumnSortComparator
  let base: Base, change: (inout _ApxTableColumn) -> Void
  var _apxColumns: [_ApxTableColumn] { base._apxColumns.map { var c = $0; change(&c); return c } }
}
extension TableColumnContent {
  public func alignment(_ alignment: TableColumnAlignment) -> some TableColumnContent<TableRowValue, TableColumnSortComparator> { _ApxChangedColumns(base: self) { $0.alignment = alignment } }
  public func customizationID(_ id: String) -> some TableColumnContent<TableRowValue, TableColumnSortComparator> { _ApxChangedColumns(base: self) { $0.name = id } }
  public func defaultVisibility(_ visibility: Visibility) -> some TableColumnContent<TableRowValue, TableColumnSortComparator> { _ApxChangedColumns(base: self) { $0.visibility = visibility } }
  /// As documented it does nothing on iOS.
  public func disabledCustomizationBehavior(_ behavior: TableColumnCustomizationBehavior) -> some TableColumnContent<TableRowValue, TableColumnSortComparator> { _ApxChangedColumns(base: self) { _ in } }
}
#endif
