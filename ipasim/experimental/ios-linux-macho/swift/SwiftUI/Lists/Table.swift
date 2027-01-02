// Table. On an iPhone, and where there is little room, it is a list of the first column without headers, as documented; else it has all its columns.
// No app that was looked at imports it, so its names are from the documentation only.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit
import UniformTypeIdentifiers

public struct Table<Value, Rows: TableRowContent, Columns: TableColumnContent>: View where Value == Rows.TableRowValue, Columns.TableRowValue == Value {
  enum Choice { case none, one(Binding<Value.ID?>), some(Binding<Set<Value.ID>>) }
  let columns: [_ApxTableColumn], rows: _ApxTableRows, choice: Choice, sort: _ApxTableSort?, customization: Binding<TableColumnCustomization<Value>>?
  nonisolated init(_ c: [_ApxTableColumn], _ r: _ApxTableRows, _ p: Choice, _ s: _ApxTableSort?, _ u: Binding<TableColumnCustomization<Value>>?) { columns = c; rows = r; choice = p; sort = s; customization = u }
  public var body: some View {
    let shown = columns.filter { c in
      let set = c.name.flatMap { customization?.wrappedValue[visibility: $0] } ?? .automatic
      return (set == .automatic ? c.visibility : set) != .hidden
    }
    switch choice {
    case .none: _ApxTableView(columns: shown, rows: rows, sort: sort) { r in AnyView(List { r }) }
    case .one(let b): _ApxTableView(columns: shown, rows: rows, sort: sort) { r in AnyView(List(selection: b) { r }) }
    case .some(let b): _ApxTableView(columns: shown, rows: rows, sort: sort) { r in AnyView(List(selection: b) { r }) }
    }
  }
}
extension Table {
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .none, nil, nil)
  }
  nonisolated public init(of valueType: Value.Type, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .none, nil, nil)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .none, nil, columnCustomization)
  }
  nonisolated public init(of valueType: Value.Type, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .none, nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .none, nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Value.ID?>, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .one(selection), nil, nil)
  }
  nonisolated public init(of valueType: Value.Type, selection: Binding<Value.ID?>, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .one(selection), nil, nil)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Value.ID?>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .one(selection), nil, columnCustomization)
  }
  nonisolated public init(of valueType: Value.Type, selection: Binding<Value.ID?>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .one(selection), nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Value.ID?>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .one(selection), nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Set<Value.ID>>, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .some(selection), nil, nil)
  }
  nonisolated public init(of valueType: Value.Type, selection: Binding<Set<Value.ID>>, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .some(selection), nil, nil)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, selection: Binding<Set<Value.ID>>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .some(selection), nil, columnCustomization)
  }
  nonisolated public init(of valueType: Value.Type, selection: Binding<Set<Value.ID>>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Never> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .some(selection), nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Set<Value.ID>>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Never> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .some(selection), nil, columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .none, _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .none, _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .none, _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .none, _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, children: KeyPath<Value, Data?>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .none, _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .one(selection), _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .one(selection), _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .one(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .one(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Value.ID?>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .one(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .some(selection), _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .some(selection), _ApxTableSort(sortOrder), nil)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableForEachContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, TableForEachContent<Data>(data: data)._apxAll, .some(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Sort: SortComparator>(of valueType: Value.Type = Value.self, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>, @TableColumnBuilder<Value, Sort> columns: () -> Columns, @TableRowBuilder<Value> rows: () -> Rows) where Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(rows()), .some(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
  nonisolated public init<Data: RandomAccessCollection, Sort: SortComparator>(_ data: Data, children: KeyPath<Value, Data?>, selection: Binding<Set<Value.ID>>, sortOrder: Binding<[Sort]>, columnCustomization: Binding<TableColumnCustomization<Value>>? = nil, @TableColumnBuilder<Value, Sort> columns: () -> Columns) where Rows == TableOutlineGroupContent<Data>, Columns.TableRowValue == Data.Element, Columns.TableRowValue == Sort.Compared {
    self.init(columns()._apxColumns, _ApxTableRows(TableOutlineGroupContent<Data>(data: data, children: children)), .some(selection), _ApxTableSort(sortOrder), columnCustomization)
  }
}

/// The rows, which are made when they are seen where each element of some data is one.
struct _ApxTableRows {
  let all: AnyRandomAccessCollection<_ApxTableRow>, isFlat: Bool
  init(flat: AnyRandomAccessCollection<_ApxTableRow>) { all = flat; isFlat = true }
  init<R: TableRowContent>(_ r: R) { all = AnyRandomAccessCollection(R._apxPartRows(r)); isFlat = false }
  /// With what is under those that are open.
  func open(_ has: Set<AnyHashable>) -> AnyRandomAccessCollection<_ApxTableRow> {
    if isFlat || !all.contains(where: { $0.under != nil }) { return all }
    var out: [_ApxTableRow] = []
    func add(_ r: _ApxTableRow, _ level: Int) {
      var r = r
      r.level += level; out.append(r)
      if let under = r.under, r.isOpen(has) { for x in under() { add(x, r.level + 1) } }
    }
    for r in all { add(r, 0) }
    return AnyRandomAccessCollection(out)
  }
}
/// `sortOrder` without its type.
struct _ApxTableSort {
  /// How the rows are sorted by a column now, if by that one first; and whether they can be.
  let now: (_ApxTableColumn) -> SortOrder?, can: (_ApxTableColumn) -> Bool, tap: (_ApxTableColumn) -> Void
  init<S: SortComparator>(_ b: Binding<[S]>) {
    func isSame(_ x: S, _ y: S) -> Bool { var x = x; x.order = y.order; return x == y }
    now = { c in guard let o = c.order as? S, let f = b.wrappedValue.first, isSame(o, f) else { return nil }; return f.order }
    can = { $0.order is S }
    // The other way round if it is the first already. UNDOCUMENTED: what was first is the second then, by which rows with the same value are sorted.
    tap = { c in
      guard var o = c.order as? S else { return }
      var all = b.wrappedValue
      if let f = all.first, isSame(o, f) { o.order = f.order == .forward ? .reverse : .forward }
      all.removeAll { isSame($0, o) }
      b.wrappedValue = [o] + all
    }
  }
}
private struct _ApxTableView: View {
  let columns: [_ApxTableColumn], rows: _ApxTableRows, sort: _ApxTableSort?, list: (AnyView) -> AnyView
  @State private var open: Set<AnyHashable> = []
  @Environment(\.horizontalSizeClass) private var width
  @Environment(\.tableHeaders) private var headers
  var body: some View {
    let isWide = width == .regular && UIDevice.current.userInterfaceIdiom == .pad, seen = isWide ? columns : Array(columns.prefix(1)), now = rows.open(open)
    let toggle: (_ApxTableRow) -> Void = { r in withAnimation { if let b = r.expansion { b.wrappedValue.toggle() } else if open.remove(r.id) == nil { open.insert(r.id) } } }
    let content = _ApxInserted(rows: now, isFlat: rows.isFlat) { r in _ApxTableRowView(row: r, columns: seen, isWide: isWide, isOpen: r.isOpen(open), toggle: toggle) }
    if isWide {
      list(AnyView(content)).listStyle(.plain).safeAreaInset(edge: .top, spacing: 0) { if headers != .hidden { _ApxTableHeader(columns: seen, sort: sort) } }
    } else { list(AnyView(content)) }
  }
}
/// The rows, and what is dropped between them.
private struct _ApxInserted<Row: View>: View {
  /// `isFlat`: rows of data, made when they are seen, that take no drops.
  let rows: AnyRandomAccessCollection<_ApxTableRow>, isFlat: Bool, row: (_ApxTableRow) -> Row
  private func at(_ i: Int) -> _ApxTableRow { rows[rows.index(rows.startIndex, offsetBy: i)] }
  var body: some View {
    let types = isFlat ? [] : rows.reduce(into: [UTType]()) { all, r in for t in r.insert?.types ?? [] where !all.contains(t) { all.append(t) } }
    if !types.isEmpty {
      ForEach(rows, content: row).onInsert(of: types) { n, items in
        // Of the rows that the drop is beside: those below it, or else those above.
        func takes(_ r: _ApxTableRow) -> (_ApxTableInsert, [NSItemProvider])? {
          guard let i = r.insert else { return nil }
          let some = items.filter { p in i.types.contains { p.hasItemConformingToTypeIdentifier($0.identifier) } }
          return some.isEmpty ? nil : (i, some)
        }
        if n < rows.count, let (i, some) = takes(at(n)) { i.action(at(n).number, some) } else if n > 0, let (i, some) = takes(at(n - 1)) { i.action(at(n - 1).number + 1, some) }
      }
    } else { ForEach(rows, content: row) }
  }
}
/// UNDOCUMENTED: the sizes and distances of all of a table.
private let _apxRoom: CGFloat = 16
private struct _ApxTableHeader: View {
  let columns: [_ApxTableColumn], sort: _ApxTableSort?
  @Environment(\.layoutDirection) private var direction
  var body: some View {
    VStack(spacing: 0) {
      _ApxColumnsLayout(columns: columns, direction: direction) {
        ForEach(columns.indices, id: \.self) { i in
          let c = columns[i], now = sort?.now(c)
          if let sort, sort.can(c) {
            Button { sort.tap(c) } label: { HStack(spacing: 4) { c.label; if let now { Image(systemName: now == .forward ? "chevron.up" : "chevron.down").imageScale(.small).accessibilityHidden(true) } } }
              .buttonStyle(.plain).accessibilityValue(now == nil ? "" : now == .forward ? "ascending" : "descending")
          } else { c.label }
        }
      }
      .font(.subheadline.weight(.semibold)).lineLimit(1).padding(.horizontal, _apxRoom).padding(.vertical, 8)
      Divider()
    }
    .background(.bar)
  }
}
private struct _ApxTableRowView: View {
  let row: _ApxTableRow, columns: [_ApxTableColumn], isWide: Bool, isOpen: Bool, toggle: (_ApxTableRow) -> Void
  @Environment(\.layoutDirection) private var direction
  var body: some View {
    if let h = row.heading { h.font(.headline).foregroundStyle(.secondary).selectionDisabled() } else if let v = row.value {
      if isWide {
        row.look(AnyView(_ApxColumnsLayout(columns: columns, direction: direction) {
          ForEach(columns.indices, id: \.self) { i in if i == 0 { first(v) } else { cell(i, v) } }
        }.listRowInsets(EdgeInsets(top: 8, leading: _apxRoom, bottom: 8, trailing: _apxRoom))))
      } else { row.look(AnyView(first(v))) }
    }
  }
  /// One view, whatever the app has in it.
  private func cell(_ i: Int, _ v: Any) -> some View { HStack(spacing: 0) { columns[i].cell(v) } }
  /// With what opens and closes the row, below which others are.
  @ViewBuilder private func first(_ v: Any) -> some View {
    if row.level > 0 || row.under != nil {
      HStack(spacing: 6) {
        if row.under != nil {
          Button { toggle(row) } label: { Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(.tint).rotationEffect(.degrees(isOpen ? (direction == .rightToLeft ? -90 : 90) : 0)).frame(width: 20) }
            .buttonStyle(.plain).accessibilityLabel(isOpen ? "Collapse" : "Expand")
        } else { Color.clear.frame(width: 20, height: 1) }
        if !columns.isEmpty { cell(0, v) }
      }.padding(.leading, CGFloat(row.level) * 20)
    } else if !columns.isEmpty { if isWide { cell(0, v) } else { columns[0].cell(v) } }
  }
}
/// One beside the other, each as wide as its column in every row.
struct _ApxColumnsLayout: Layout {
  let columns: [_ApxTableColumn], direction: LayoutDirection
  private let gap: CGFloat = 12
  /// First what each has to have; what is left goes to all in equal parts, but for those that are full. A column with an ideal width and no other
  /// one takes no more than that as long as others do.
  static func widths(_ c: [_ApxTableColumn], _ all: CGFloat) -> [CGFloat] {
    var w = c.map { max($0.least ?? 0, 0) }, open = Set(c.indices)
    func most(_ i: Int, _ firm: Bool) -> CGFloat { max(w[i], c[i].most ?? (firm ? c[i].ideal ?? .infinity : .infinity)) }
    // Water that rises: the narrowest come up first.
    for firm in [true, false] {
      open = Set(c.indices)
      while true {
        let left = all - w.reduce(0, +)
        open = open.filter { w[$0] < most($0, firm) - 0.01 }
        guard left > 0.01, let low = open.map({ w[$0] }).min() else { break }
        let at = open.filter { w[$0] <= low + 0.01 }, next = open.map { w[$0] }.filter { $0 > low + 0.01 }.min() ?? .infinity
        let stop = at.map { most($0, firm) }.min()!, up = min(left / CGFloat(at.count), min(next, stop) - low)
        for i in at { w[i] += up }
      }
    }
    return w
  }
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize {
    let room = gap * CGFloat(max(0, columns.count - 1))
    guard let all = p.width, all.isFinite else {
      let w = zip(s, columns).map { max($1.least ?? 0, $1.ideal ?? $0.sizeThatFits(.unspecified).width) }
      return CGSize(width: w.reduce(room, +), height: s.map { $0.sizeThatFits(.unspecified).height }.max() ?? 0)
    }
    return CGSize(width: all, height: zip(s, Self.widths(columns, all - room)).map { $0.sizeThatFits(ProposedViewSize(width: $1, height: nil)).height }.max() ?? 0)
  }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    var x = b.minX
    for (i, w) in Self.widths(columns, b.width - gap * CGFloat(max(0, columns.count - 1))).enumerated() where i < s.count {
      let (at, anchor): (CGFloat, UnitPoint) = switch columns[i].alignment.alignment(direction) { case .center: (x + w / 2, .center); case .trailing: (x + w, .trailing); default: (x, .leading) }
      s[i].place(at: CGPoint(x: at, y: b.midY), anchor: anchor, proposal: ProposedViewSize(width: w, height: nil))
      x += w + gap
    }
  }
}

// MARK: How it looks

extension EnvironmentValues {
  private enum Headers {}
  var tableHeaders: Visibility { get { self[_ApxKey(Headers.self, .automatic)] } set { self[_ApxKey(Headers.self, .automatic)] = newValue } }
}
public struct TableStyleConfiguration { let _apx: AnyView }
@MainActor @preconcurrency public protocol TableStyle {
  associatedtype Body: View
  @ViewBuilder func makeBody(configuration: Configuration) -> Body
  typealias Configuration = TableStyleConfiguration
}
public struct AutomaticTableStyle: TableStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration._apx } }
public struct InsetTableStyle: TableStyle { nonisolated public init() {}; public func makeBody(configuration: Configuration) -> some View { configuration._apx } }
extension TableStyle where Self == AutomaticTableStyle { public static var automatic: AutomaticTableStyle { .init() } }
extension TableStyle where Self == InsetTableStyle { public static var inset: InsetTableStyle { .init() } }
extension View {
  /// The styles of iOS all look the same. UNDOCUMENTED: that they do.
  nonisolated public func tableStyle<S: TableStyle>(_ style: S) -> some View { self }
  nonisolated public func tableColumnHeaders(_ visibility: Visibility) -> some View { environment(\.tableHeaders, visibility) }
}
#endif
