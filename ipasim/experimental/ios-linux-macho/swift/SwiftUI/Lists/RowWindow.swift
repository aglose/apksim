// The container with a window: the rows near what is visible, in lines, with their sections' headers and footers. Lazy stacks, grids and List.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A length along the axis of a container, and one across it.
struct _ApxLine {
  let vertical: Bool
  func along(_ s: CGSize) -> CGFloat { vertical ? s.height : s.width }
  func across(_ s: CGSize) -> CGFloat { vertical ? s.width : s.height }
  func size(_ along: CGFloat, _ across: CGFloat) -> CGSize { vertical ? CGSize(width: across, height: along) : CGSize(width: along, height: across) }
  func rect(_ at: CGFloat, _ x: CGFloat, _ s: CGSize) -> CGRect { CGRect(origin: vertical ? CGPoint(x: x, y: at) : CGPoint(x: at, y: x), size: s) }
  func ask(_ across: CGFloat?) -> ProposedViewSize { vertical ? ProposedViewSize(width: across, height: nil) : ProposedViewSize(width: nil, height: across) }
}

/// One of a grid's columns, or the only one of a stack.
struct _ApxTrack: Equatable { var at: CGFloat, width: CGFloat, alignment: Alignment? }

/// What a container says about its content, apart from the rows themselves.
struct _ApxLazyLook {
  var vertical = true, horizontal = HorizontalAlignment.center, across = VerticalAlignment.center, spacing: CGFloat = 8, pinned: PinnedScrollableViews = [], items: [GridItem] = []
}

/// What a container puts around an element of its content, and for what it stands there.
enum _ApxPart { case row, header, footer }

class _ApxRowsNode: _ApxNode, _ApxScrolled {
  struct Place { let node: _ApxNode, slot: _ApxSlot; var rect: CGRect; let ask: ProposedViewSize, isHead: Bool }
  var look: _ApxLazyLook
  let reader = _ApxRowReader()
  weak var scroll: _ApxScrollNode?
  /// Another number with every change below: elements that a row had before may be others.
  private var stamp = 0
  private var isRead = false, average: CGFloat?, width: CGFloat?, total: CGSize?, size = CGSize.zero
  private(set) var shown: [Place] = []
  private var shownSlots: [_ApxSlot] = [], pinned: [_ApxRowSection] = []
  /// The part along the axis in which every line has been made.
  private var made: ClosedRange<CGFloat> = 0 ... 0
  var line: _ApxLine { _ApxLine(vertical: look.vertical) }

  init(_ l: _ApxLazyLook, _ cx: _ApxContext) { look = l; super.init(cx) }
  override var elements: [_ApxNode] { [self] }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  override var drawn: [_ApxNode] {
    let there = (pinned.isEmpty ? shown : shown.filter { !$0.isHead } + shown.filter(\.isHead)).map(\.node)
    return total == nil ? there.filter(\.isAlive) : there       // no layout came here since the change
  }
  override func dropped() {
    stamp += 1; isRead = false; total = nil
    if !isUntidy && !isNew { isUntidy = true; after(.disappear) { [weak self] in self?.tidy() } }
  }
  private var isUntidy = false
  /// After the layout, which did not come to rows out of sight, and to none at all where nobody sees this node: what went is not kept until one does.
  private func tidy() {
    isUntidy = false
    if !isAlive { return }
    reader.tidy(stamp)
    if total != nil { return }
    pinned.removeAll { $0.header.isEmpty }
    shownSlots.removeAll(where: \.isGone); shown.removeAll { $0.slot.isGone }
    made(shown)
    shown.removeAll { !$0.node.isAlive }
  }
  override func end() { scroll?.leave(self); super.end() }
  func take<C: View>(_ c: C, _ cx: _ApxContext) {
    context = cx
    var rows = cx
    rows.rowsOnDemand = true
    only(c, rows)
  }

  // MARK: What a List does differently

  func around(_ e: _ApxNode, _ s: _ApxSlot, _ part: _ApxPart) -> _ApxNode { e }
  func gap(before s: _ApxRowSection, isFirst: Bool) -> CGFloat { isFirst ? 0 : look.spacing }
  /// One that is not as wide as the others.
  func track(of s: _ApxRowSection, _ w: CGFloat?) -> _ApxTrack? { nil }
  func gap(after s: _ApxRowSection, isLast: Bool) -> CGFloat { 0 }
  func gap(afterHeader s: _ApxRowSection) -> CGFloat { look.spacing }
  func gap(beforeFooter s: _ApxRowSection) -> CGFloat { look.spacing }
  /// The elements of a row that is shown, before they are measured.
  func showing(_ s: _ApxRowSection, _ row: Int, _ items: [_ApxNode]) {}
  /// All lines have been gone through: elements that are gone can be forgotten.
  func made(_ all: [Place]) {}
  func arranged(_ r: CGRect) {}

  // MARK: The lines

  func tracks(_ w: CGFloat?) -> [_ApxTrack] {
    guard let w, !look.items.isEmpty else { return [_ApxTrack(at: 0, width: w ?? .nan, alignment: nil)] }
    return _apxTracks(look.items, w, look.vertical ? look.horizontal : nil)
  }
  func parts(_ s: _ApxSlot, _ p: _ApxPart) -> [_ApxNode] { s.elements(stamp) { [unowned self] in self.around($0, $1, p) } }
  /// Where it was in the scroll view, which has not moved since: while it is measured after a change it has no place.
  private var seat: (at: CGPoint, width: CGFloat)?
  /// From the leading side, as all is counted here; only `put` and `rect` turn it round for a layout from right to left.
  func visible() -> ClosedRange<CGFloat> {
    guard let scroll else { return -1e9 ... 1e9 }
    if let r = frame { seat = (scroll.origin(of: self), r.width) }
    let v = scroll.visible(from: seat?.at ?? .zero, vertical: look.vertical)
    guard !look.vertical, scroll.isTurned, scroll.isPlaced, let w = seat?.width else { return v }
    return w - v.upperBound ... w - v.lowerBound
  }

  /// Goes through all lines, and makes and measures those that are visible. The others count with the size that they had, or the average.
  private func pass(_ w: CGFloat?) {
    let isNew = !isRead
    if !isRead { isRead = true; reader.read(children) }
    let kept = isNew && reader.isChanged ? standing : nil
    let anchors = reader.isChanged ? [] : shown
    var tries = 0
    while !lines(w) && tries < 100 { tries += 1; reader.read(children) }
    // What was measured for the first time above the edge has another size than it counted with: what is in sight stays where it is.
    let l = line, top = visible().lowerBound
    if isNew && ScrollContentOffsetAdjustmentBehavior.isOff { return }
    if let kept, let now = start(of: kept.slot) { if abs(now - kept.at) > 0.01 { scroll?.shift(l.vertical || scroll?.isTurned != true ? now - kept.at : kept.at - now, vertical: l.vertical) } }
    else if scroll != nil, frame != nil, let was = anchors.first(where: { !$0.isHead && l.along(CGSize(width: $0.rect.maxX, height: $0.rect.maxY)) > top }),
       let now = shown.first(where: { $0.node === was.node }) {
      let by = l.vertical ? now.rect.minY - was.rect.minY : now.rect.minX - was.rect.minX
      if by != 0 { scroll?.shift(!l.vertical && scroll?.isTurned == true ? -by : by, vertical: l.vertical) }
    }
  }
  /// As documented, a scroll view with a position keeps the view that it names in sight when the data change. UNDOCUMENTED: it stays exactly where it was.
  private var standing: (slot: _ApxSlot, at: CGFloat)? {
    guard let scroll, seat != nil, let end = scroll.keeps else { return nil }
    let l = line, see = visible(), seen = shown.filter { !$0.isHead && (l.vertical ? $0.rect.maxY > see.lowerBound && $0.rect.minY < see.upperBound : $0.rect.maxX > see.lowerBound && $0.rect.minX < see.upperBound) }
    // Of the rows in sight the last or the first one that is still there.
    let there = Set(reader.sections.flatMap(\.rows).map(ObjectIdentifier.init))
    guard let p = (end ? seen.reversed() : seen).first(where: { there.contains(ObjectIdentifier($0.slot)) }) else { return nil }
    return (p.slot, l.vertical ? p.rect.minY : p.rect.minX)
  }
  private func start(of slot: _ApxSlot) -> CGFloat? {
    let l = line, n = tracks(width).count, usual = average ?? 44
    if let p = shown.first(where: { $0.slot === slot && !$0.isHead }) { return l.vertical ? p.rect.minY : p.rect.minX }
    for s in reader.sections {
      var at = s.start + s.headerExtent, isFirst = true
      for i in stride(from: 0, to: s.rows.count, by: n) {
        let some = s.rows[i ..< min(i + n, s.rows.count)]
        if some.allSatisfy({ $0.extent == 0 }) { continue }
        at += isFirst ? (s.headerExtent > 0 ? gap(afterHeader: s) : 0) : look.spacing
        isFirst = false
        if some.contains(where: { $0 === slot }) { return at }
        at += some.map { $0.extent ?? usual }.max()!
      }
    }
    return nil
  }
  /// false: a row was more than one, so the content has to be read again.
  private func lines(_ w: CGFloat?) -> Bool {
    let l = line, see = visible(), lo = see.lowerBound, hi = see.upperBound, usualTracks = tracks(w), n = usualTracks.count
    let usualAsk = usualTracks.map { l.ask($0.width.isNaN ? nil : $0.width) }, usual = average ?? 44
    var next: [Place] = [], slots: [_ApxSlot] = [], at: CGFloat = 0, widest: CGFloat = 0, sum: CGFloat = 0, count = 0
    var from: CGFloat = -1e9, to: CGFloat = 1e9, stick: [_ApxRowSection] = []
    func band(_ s: [_ApxSlot], _ p: _ApxPart) -> (places: [Place], extent: CGFloat) {
      var out: [Place] = [], h: CGFloat = 0
      let whole = l.ask(w)
      for s in s {
        for e in parts(s, p) {
          let z = e.size(whole)
          out.append(Place(node: e, slot: s, rect: l.rect(h, across(e, z, w ?? l.across(z), nil), z), ask: whole, isHead: p == .header && pins))
          h += l.along(z); widest = max(widest, l.across(z))
        }
      }
      return (out, h)
    }
    func add(_ p: [Place], _ y: CGFloat) {
      for var p in p {
        p.rect = l.vertical ? p.rect.offsetBy(dx: 0, dy: y) : p.rect.offsetBy(dx: y, dy: 0)
        next.append(p)
        if slots.last !== p.slot { slots.append(p.slot) }
      }
    }
    for (number, s) in reader.sections.enumerated() {
      let own = track(of: s, w), tracks = own.map { [$0] } ?? usualTracks, ask = own.map { [l.ask($0.width)] } ?? usualAsk
      at += gap(before: s, isFirst: number == 0)
      s.start = at
      let head = band(s.header, .header)
      s.headerExtent = head.extent; at += head.extent
      var isFirst = true, i = 0
      while i < s.rows.count {
        let y = at + (isFirst ? (head.extent > 0 ? gap(afterHeader: s) : 0) : look.spacing), begin = i
        i = min(i + n, s.rows.count)
        let known = s.rows[begin ..< i], expect = known.map { $0.extent ?? usual }.max()!
        if y > hi || y + expect < lo {
          if known.allSatisfy({ $0.extent == 0 }) { continue }
          at = y + expect; isFirst = false
          if y > hi { to = min(to, y) } else { from = max(from, at) }
          continue
        }
        i = begin
        var cells: [(node: _ApxNode, slot: _ApxSlot)] = []
        while i < s.rows.count && cells.count < n {
          let r = s.rows[i], before = r.stamp, e = parts(r, .row)
          if before != r.stamp && reader.opens(r) { return false }
          if e.isEmpty { r.extent = 0; if !slots.contains(where: { $0 === r }) { slots.append(r) } }
          showing(s, i, e)
          cells += e.map { ($0, r) }; i += 1
        }
        if cells.isEmpty { continue }
        // One slot with more elements than there are tracks makes several lines.
        var top = y, h: CGFloat = 0, start = 0
        while start < cells.count {
          let end = min(start + n, cells.count)
          if start > 0 { top += h + look.spacing }
          h = (start ..< end).map { l.along(cells[$0].node.size(ask[$0 - start])) }.max()!
          for k in start ..< end {
            let e = cells[k].node, t = tracks[k - start], z = e.size(ask[k - start])
            let place = l.rect(top + down(e, z, h, t.alignment), t.at + across(e, z, t.width.isNaN ? l.across(z) : t.width, t.alignment), z)
            next.append(Place(node: e, slot: cells[k].slot, rect: place, ask: ask[k - start], isHead: false))
            if slots.last !== cells[k].slot { slots.append(cells[k].slot) }
            cells[k].slot.extent = top + h - y
            widest = max(widest, l.across(z))
          }
          start = end
        }
        at = top + h; isFirst = false
        sum += at - y; count += 1
      }
      let foot = band(s.footer, .footer)
      s.footerExtent = foot.extent
      if foot.extent > 0 {
        at += isFirst && head.extent == 0 ? 0 : gap(beforeFooter: s)
        if at > hi { to = min(to, at) } else if at + foot.extent < lo { from = max(from, at + foot.extent) } else { add(foot.places, at) }
        at += foot.extent
      }
      s.end = at
      let sticks = pins && head.extent > 0
      let headEnd = sticks ? s.end : s.start + head.extent
      if s.start > hi { to = min(to, s.start) } else if headEnd < lo { from = max(from, headEnd) } else { add(head.places, s.start); if sticks { stick.append(s) } }
      at += gap(after: s, isLast: number == reader.sections.count - 1)
    }
    if average == nil && count > 0 { average = sum / CGFloat(count) }
    let isOther = next.count != shown.count || !zip(next, shown).allSatisfy { $0.node === $1.node }
    let now = Set(slots.map(ObjectIdentifier.init))
    for s in shownSlots where !now.contains(ObjectIdentifier(s)) { s.show(false) }
    if reader.isChanged { for s in reader.sections { for r in s.header + s.rows + s.footer where r.isMade && !now.contains(ObjectIdentifier(r)) { r.show(false) } } }
    for s in slots { s.show(true) }
    shown = next; shownSlots = slots; pinned = stick
    made = from ... max(from, to); width = w; size = l.size(at, w ?? widest); total = size
    if isOther { viewsChanged(); made(next) }
    return true
  }
  /// From the leading side of a track to an element in it.
  private func across(_ e: _ApxNode, _ z: CGSize, _ w: CGFloat, _ a: Alignment?) -> CGFloat {
    let l = line, d = ViewDimensions(node: e, size: z), own = ViewDimensions(node: nil, size: l.size(l.along(z), w)), isGrid = !look.items.isEmpty
    if l.vertical { let g = a?.horizontal ?? (isGrid ? .center : look.horizontal); return own[g] - d[g] }
    let g = a?.vertical ?? (isGrid ? .center : look.across); return own[g] - d[g]
  }
  /// From the start of its line, which another view of the grid may make longer.
  private func down(_ e: _ApxNode, _ z: CGSize, _ h: CGFloat, _ a: Alignment?) -> CGFloat {
    let l = line
    if l.along(z) == h { return 0 }
    let d = ViewDimensions(node: e, size: z), own = ViewDimensions(node: nil, size: l.size(h, l.across(z)))
    if l.vertical { let g = a?.vertical ?? .center; return own[g] - d[g] }
    let g = a?.horizontal ?? .center; return own[g] - d[g]
  }
  /// Headers stay in sight while their section is.
  var pins: Bool { look.pinned.contains(.sectionHeaders) && scroll != nil }

  // MARK: The node's own

  override func measure(_ p: ProposedViewSize) -> CGSize {
    let w = line.vertical ? p.width : p.height
    if let w, w <= 0 || !w.isFinite { return line.size(total.map(line.along) ?? 0, w) }      // a stack asks how flexible it is: as wide as you like
    if let total, width == w { return total }
    findScroll(); pass(w)
    return size
  }
  override func arrange(_ r: CGRect) {
    findScroll()
    let w = line.across(r.size), see = visible()
    if w <= 0 { return }                                       // not on the screen yet
    if total == nil || width != w || see.lowerBound < made.lowerBound || see.upperBound > made.upperBound { pass(w) }
    let now = size
    put(r)
    // Two sums of the same heights need not be the same number.
    if abs(line.along(now) - line.along(r.size)) > 0.01 { sizeChanged() }
  }
  private func put(_ r: CGRect) {
    // UNDOCUMENTED: a pinned header stands below the bars and margins that cover the scroll view.
    let l = line, top = visible().lowerBound + (scroll.map { l.vertical ? $0.ui.barred : $0.isTurned ? $0.covers.trailing : $0.covers.leading } ?? 0)
    var by: [ObjectIdentifier: CGFloat] = [:]                  // of the headers at the edge: the end of the section takes its header along
    for s in pinned where s.start < top { for h in s.header { by[ObjectIdentifier(h)] = min(top, s.end - s.headerExtent) - s.start } }
    let mirrored = context.environment.layoutDirection == .rightToLeft
    for p in shown {
      var f = p.rect
      if p.isHead, let by = by[ObjectIdentifier(p.slot)] { if l.vertical { f.origin.y += by } else { f.origin.x += by } }
      if mirrored { f.origin.x = r.width - f.maxX }
      f.origin.y += aside(p.slot)
      p.node.place(f.offsetBy(dx: r.origin.x, dy: r.origin.y), p.ask)
    }
    arranged(r)
  }
  func barsMoved() { if !pinned.isEmpty { putAgain() } }
  func putAgain() { if let r = frame, total != nil { put(r) } }
  /// A line that is being moved, or makes room for one.
  func aside(_ s: _ApxSlot) -> CGFloat { 0 }
  func scrolled() {
    guard let r = frame, total != nil else { return }
    let was = size
    let see = visible()
    if see.lowerBound < made.lowerBound || see.upperBound > made.upperBound {
      pass(width)
      if size != was { sizeChanged() }
      put(r)
    } else if !pinned.isEmpty { put(r) }
  }
  private func findScroll() {
    if let scroll, scroll.isAlive { return }
    var n: _ApxNode? = above
    while let x = n { if let s = x as? _ApxScrollNode { scroll = s; s.enter(self); return }; n = x.above }
  }

  var hasRows: Bool { if !isRead { isRead = true; reader.read(children) }; return reader.sections.contains { !$0.rows.isEmpty } }

  // MARK: Finding a row

  /// Where each line of rows begins along the axis, in the coordinates of the view above: from right to left that is its right edge.
  var lineStarts: [CGFloat] {
    guard let r = frame else { return [] }
    let n = tracks(width).count, usual = average ?? 44, from = line.vertical ? r.minY : r.minX, isTurned = !line.vertical && context.environment.layoutDirection == .rightToLeft
    var out: [CGFloat] = []
    for s in reader.sections {
      var at = s.start + s.headerExtent, isFirst = true
      for i in stride(from: 0, to: s.rows.count, by: n) {
        let some = s.rows[i ..< min(i + n, s.rows.count)]
        if some.allSatisfy({ $0.extent == 0 }) { continue }
        at += isFirst ? (s.headerExtent > 0 ? gap(afterHeader: s) : 0) : look.spacing
        isFirst = false; out.append(isTurned ? r.maxX - at : from + at); at += some.map { $0.extent ?? usual }.max()!
      }
    }
    return out
  }

  /// Where a row is, or would be by what is known now, in the coordinates of the view above.
  func rect(of slot: _ApxSlot) -> CGRect? {
    guard let r = frame else { return nil }
    let total = size, isTurned = context.environment.layoutDirection == .rightToLeft
    func placed(_ f: CGRect) -> CGRect { f.offsetBy(dx: r.origin.x + (isTurned ? r.width - f.maxX - f.minX : 0), dy: r.origin.y) }
    if let p = shown.first(where: { $0.slot === slot && !$0.isHead }) { return placed(p.rect) }
    let l = line, n = tracks(width).count, usual = average ?? 44
    func found(_ y: CGFloat, _ h: CGFloat) -> CGRect { placed(l.rect(y, 0, l.size(h, l.across(total)))) }
    for s in reader.sections {
      if s.header.contains(where: { $0 === slot }) { return found(s.start, s.headerExtent) }
      if s.footer.contains(where: { $0 === slot }) { return found(s.end - s.footerExtent, s.footerExtent) }
      var at = s.start + s.headerExtent, isFirst = true, i = 0
      while i < s.rows.count {
        let some = s.rows[i ..< min(i + n, s.rows.count)], h = some.map { $0.extent ?? usual }.max()!
        i += n
        if some.allSatisfy({ $0.extent == 0 }) { continue }
        at += isFirst ? (s.headerExtent > 0 ? gap(afterHeader: s) : 0) : look.spacing
        isFirst = false
        if some.contains(where: { $0 === slot }) { return found(at, h) }
        at += h
      }
    }
    return nil
  }
}
