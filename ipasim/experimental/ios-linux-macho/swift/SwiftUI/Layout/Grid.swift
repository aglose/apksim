// Grid: rows and columns that know all of their cells at once.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@frozen public struct Grid<Content: View>: View {                                // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var _tree: _VariadicView.Tree<GridLayout, Content>
  @inlinable nonisolated public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
    _tree = .init(root: GridLayout(alignment: alignment, horizontalSpacing: horizontalSpacing, verticalSpacing: verticalSpacing), content: content())
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(v._tree.root, v._tree.content, old, cx) }
}
extension GridLayout: _VariadicView_Root {}

/// Its views are the cells of one row. Outside of a Grid it is only a group.
public struct GridRow<Content: View>: View {
  public typealias Body = Never
  var alignment: VerticalAlignment?, content: Content
  nonisolated public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) { self.alignment = alignment; self.content = content() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let was = old as? _ApxGridRowNode, n = was ?? _ApxGridRowNode(cx)
    n.context = cx
    if n.row.alignment != v.alignment { n.row = _ApxGridRow(v.alignment) }
    n.only(v.content.modifier(_ApxGridRowModifier(row: n.row)), cx); return n
  }
}
final class _ApxGridRowNode: _ApxNode { var row = _ApxGridRow(nil) }
final class _ApxGridRow { let alignment: VerticalAlignment?; init(_ a: VerticalAlignment?) { alignment = a } }
/// Which row a cell belongs to; the inner one, should there be two.
enum _ApxGridRowKey: _ViewTraitKey { static var defaultValue: _ApxGridRow? { nil } }
private struct _ApxGridRowModifier: ViewModifier {
  typealias Body = Never
  var row: _ApxGridRow
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _TraitWritingModifier<_ApxGridRowKey>._apxNode(_TraitWritingModifier(value: m.row), c, old, cx)
  }
}

enum _ApxGridColumns: _ViewTraitKey { static var defaultValue: Int { 1 } }
enum _ApxGridCellAnchor: _ViewTraitKey { static var defaultValue: UnitPoint? { nil } }
enum _ApxGridUnsized: _ViewTraitKey { static var defaultValue: Axis.Set { [] } }
struct _ApxGridColumnAlignment: _ViewTraitKey { static var defaultValue: HorizontalAlignment? { nil } }
@frozen public struct _GridAlignmentModifier: ViewModifier {                     // LAYOUT: probed
  public typealias Body = Never
  @usableFromInline var alignment: HorizontalAlignment
  @usableFromInline init(alignment: HorizontalAlignment) { self.alignment = alignment }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _TraitWritingModifier<_ApxGridColumnAlignment>._apxNode(_TraitWritingModifier(value: m.alignment), c, old, cx)
  }
}
extension View {
  nonisolated public func gridCellColumns(_ count: Int) -> some View { modifier(_TraitWritingModifier<_ApxGridColumns>(value: count)) }
  nonisolated public func gridCellAnchor(_ anchor: UnitPoint) -> some View { modifier(_TraitWritingModifier<_ApxGridCellAnchor>(value: anchor)) }
  nonisolated public func gridCellUnsizedAxes(_ axes: Axis.Set) -> some View { modifier(_TraitWritingModifier<_ApxGridUnsized>(value: axes)) }
  @inlinable nonisolated public func gridColumnAlignment(_ guide: HorizontalAlignment) -> some View { modifier(_GridAlignmentModifier(alignment: guide)) }
}

/// Room for lines beside each other (columns, or rows): by turns to the one that can use it least, each an equal share of what is left.
func _apxShare(_ room: CGFloat?, _ gaps: CGFloat, _ count: Int, _ answer: (Int, CGFloat?) -> CGFloat) -> [CGFloat] {
  guard let room, room.isFinite else { return (0 ..< count).map { answer($0, room) } }
  let least = (0 ..< count).map { answer($0, 0) }, flexible = (0 ..< count).map { answer($0, .infinity) - least[$0] }
  var out = least, rest = room - gaps
  for (k, i) in (0 ..< count).sorted(by: { (flexible[$0], $0) < (flexible[$1], $1) }).enumerated() {
    out[i] = answer(i, max(0, rest / CGFloat(count - k))); rest -= out[i]
  }
  return out
}

/// The layout of a Grid, which AnyLayout and an app can use too.
@frozen public struct GridLayout: Layout, _ApxMergesGuides, _ApxCachesViews {                     // LAYOUT: probed
  public var alignment: Alignment
  public var horizontalSpacing: CGFloat?
  public var verticalSpacing: CGFloat?
  @inlinable public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) {
    self.alignment = alignment; self.horizontalSpacing = horizontalSpacing; self.verticalSpacing = verticalSpacing
  }
  struct Cell { let view: LayoutSubview, column: Int, span: Int, unsized: Axis.Set, anchor: UnitPoint? }
  struct Row { var cells: [Cell], alignment: VerticalAlignment? }
  public struct Cache { var rows: [Row] = [], columns = 0, alignments: [HorizontalAlignment?] = [], known: [_ApxAsked: ([CGFloat], [CGFloat])] = [:] }
  public func makeCache(subviews: Subviews) -> Cache {
    var c = Cache(), last: _ApxGridRow?
    for v in subviews {
      let row = v._trait(key: _ApxGridRowKey.self)
      if row == nil || row !== last { c.rows.append(Row(cells: [], alignment: row?.alignment)) }
      last = row
      let at = c.rows[c.rows.count - 1].cells.last.map { $0.column + $0.span } ?? 0
      let span = row == nil ? 0 : max(1, v._trait(key: _ApxGridColumns.self))          // 0: a view that is no cell takes the whole width
      c.rows[c.rows.count - 1].cells.append(Cell(view: v, column: at, span: span, unsized: v._trait(key: _ApxGridUnsized.self), anchor: v._trait(key: _ApxGridCellAnchor.self)))
      c.columns = max(c.columns, at + span)
    }
    if !c.rows.isEmpty { c.columns = max(1, c.columns) }
    c.alignments = Array(repeating: nil, count: c.columns)
    for r in c.rows { for x in r.cells where x.span > 0 { if let a = x.view._trait(key: _ApxGridColumnAlignment.self) { c.alignments[x.column] = c.alignments[x.column] ?? a } } }
    return c
  }
  private var across: CGFloat { horizontalSpacing ?? 8 }
  private var down: CGFloat { verticalSpacing ?? 8 }
  private func width(_ c: Cell, _ w: [CGFloat]) -> CGFloat {
    let s = c.span == 0 ? w[...] : w[c.column ..< c.column + c.span]
    return s.reduce(0, +) + across * CGFloat(max(0, s.count - 1))
  }
  /// Columns by their widest cell of one column, then cells over several, which widen all of theirs alike; then rows, whose cells know their width.
  private func solve(_ p: ProposedViewSize, _ c: inout Cache) -> (widths: [CGFloat], heights: [CGFloat]) {
    if let k = c.known[_ApxAsked(p)] { return k }
    let rows = c.rows, n = c.columns, gaps = across * CGFloat(max(0, n - 1))
    var single = Array(repeating: [Cell](), count: n), wide: [Cell] = []
    for r in rows { for x in r.cells where !x.unsized.contains(.horizontal) { if x.span == 1 { single[x.column].append(x) } else { wide.append(x) } } }
    var w = _apxShare(p.width, gaps, n) { i, room in single[i].reduce(0) { max($0, $1.view.sizeThatFits(ProposedViewSize(width: room, height: nil)).width) } }
    for x in wide {
      let have = width(x, w), first = x.span == 0 ? 0 : x.column, count = x.span == 0 ? n : x.span
      let more = x.view.sizeThatFits(ProposedViewSize(width: p.width.map { max(have, $0 - (width(Cell(view: x.view, column: 0, span: 0, unsized: [], anchor: nil), w) - have)) }, height: nil)).width - have
      if more > 0 && more.isFinite { for i in first ..< first + count { w[i] += more / CGFloat(count) } }
      if more == .infinity { for i in first ..< first + count { w[i] = .infinity } }
    }
    let h = _apxShare(p.height, down * CGFloat(max(0, rows.count - 1)), rows.count) { i, room in
      let v = rows[i].alignment ?? alignment.vertical
      var up: CGFloat = 0, low: CGFloat = 0
      for x in rows[i].cells where !x.unsized.contains(.vertical) {
        let d = x.view.dimensions(in: ProposedViewSize(width: width(x, w), height: room)), g = x.anchor == nil ? d[v] : 0
        up = max(up, g); low = max(low, d.height - g)
      }
      return up + low
    }
    c.known[_ApxAsked(p)] = (w, h); return (w, h)
  }
  public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
    let s = solve(proposal, &cache)
    return CGSize(width: s.widths.reduce(0, +) + across * CGFloat(max(0, s.widths.count - 1)), height: s.heights.reduce(0, +) + down * CGFloat(max(0, s.heights.count - 1)))
  }
  public func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
    let (w, h) = solve(proposal, &cache)
    var lefts: [CGFloat] = [], x = b.minX, y = b.minY
    for v in w { lefts.append(x); x += v + across }
    // The common guide of a column with an alignment of its own kind, of its cells of one column; of the others an edge or the middle, as the alignment has it.
    var guides = Array(repeating: CGFloat(0), count: w.count), needs = guides
    for r in cache.rows.indices { for c in cache.rows[r].cells where c.span == 1 && c.anchor == nil {
      let d = c.view.dimensions(in: ProposedViewSize(width: w[c.column], height: h[r])), g = d[cache.alignments[c.column] ?? alignment.horizontal]
      guides[c.column] = max(guides[c.column], g); needs[c.column] = max(needs[c.column], d.width - g)
    } }
    for r in cache.rows.indices {
      let row = cache.rows[r], v = row.alignment ?? alignment.vertical
      let all = row.cells.map { $0.view.dimensions(in: ProposedViewSize(width: width($0, w), height: h[r])) }
      let up = zip(row.cells, all).reduce(0) { $1.0.anchor == nil ? max($0, $1.1[v]) : $0 }, low = zip(row.cells, all).reduce(0) { $1.0.anchor == nil ? max($0, $1.1.height - $1.1[v]) : $0 }
      let rest = h[r] - up - low, box = ViewDimensions(node: nil, size: CGSize(width: 0, height: rest))
      for (c, d) in zip(row.cells, all) {
        let left = c.span == 0 ? b.minX : lefts[c.column], room = width(c, w), ask = ProposedViewSize(width: room, height: h[r])
        if let a = c.anchor { c.view.place(at: CGPoint(x: left + a.x * room, y: y + a.y * h[r]), anchor: a, proposal: ask); continue }
        let a = c.span == 0 ? alignment.horizontal : cache.alignments[c.column] ?? alignment.horizontal
        let slack = c.span == 1 ? room - guides[c.column] - needs[c.column] : 0
        let g = c.span == 1 ? guides[c.column] + ViewDimensions(node: nil, size: CGSize(width: slack, height: 0))[a] : ViewDimensions(node: nil, size: CGSize(width: room, height: 0))[a]
        c.view.place(at: CGPoint(x: left + g - d[a], y: y + up + box[v] - d[v]), proposal: ask)
      }
      y += h[r] + down
    }
  }
}
