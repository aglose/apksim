// ScrollView: a view that moves its content, what modifiers around it ask of it, and how a row is found and brought into sight.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct ScrollView<Content: View>: View {
  public typealias Body = Never
  public var content: Content
  @usableFromInline var _apx: _ApxScrollView
  nonisolated public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) { self.content = content(); _apx = _ApxScrollView(axes, showsIndicators) }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxScrollNode ?? _ApxScrollNode(cx)
    n.take(v.content, axes: v._apx.axes, indicators: v._apx.showsIndicators, cx); return n
  }
}
@usableFromInline final class _ApxScrollView: _ApxComparable {
  let axes: Axis.Set, showsIndicators: Bool
  init(_ a: Axis.Set, _ s: Bool) { axes = a; showsIndicators = s }
  static func same(_ a: _ApxScrollView, _ b: _ApxScrollView) -> Bool { a.axes == b.axes && a.showsIndicators == b.showsIndicators }
}

/// A container in a scroll view that makes what is visible.
protocol _ApxScrolled: _ApxNode { func scrolled(); func barsMoved() }

/// What a modifier around a scroll view wants of it. It is the same object for as long as the modifier's node is there, so that what it is
/// told anew does not change the environment of all rows.
class _ApxScrollHook {
  weak var scroll: _ApxScrollNode?
  func entered(_ s: _ApxScrollNode) { scroll = s }
  func left() { scroll = nil }
  /// The content has its place, or has moved.
  func moved(_ s: _ApxScrollNode) {}
  /// A row in sight is to stay there when the data change: whether it is looked for from the end.
  var keeps: Bool? { nil }
  func phase(_ s: _ApxScrollNode, _ old: ScrollPhase, _ new: ScrollPhase) {}
  /// Where the content should come to rest: a behaviour may choose another place.
  func target(_ s: _ApxScrollNode, _ to: CGPoint, velocity: CGPoint) -> CGPoint { to }
}
final class _ApxScrollHookNode<H: _ApxScrollHook>: _ApxNode {
  let hook: H
  private var from: _ApxEnvironmentEntry?, inner: EnvironmentValues?
  init(_ h: H, _ cx: _ApxContext) { hook = h; super.init(cx) }
  static func make<C: View>(_ c: C, _ old: _ApxNode?, _ cx: _ApxContext, new: () -> H, tune: (H) -> Void) -> _ApxNode {
    let n = old as? _ApxScrollHookNode<H> ?? _ApxScrollHookNode(new(), cx)
    tune(n.hook)
    if n.inner == nil || n.from !== cx.environment.head {
      var e = cx.environment
      e.scrollHooks.append(n.hook)
      n.from = cx.environment.head; n.inner = e
    }
    n.context = cx
    var down = cx
    down.environment = n.inner!
    n.only(c, down); return n
  }
}

/// What has a value for the environment: settings of the scroll views below, also of those in others.
struct _ApxScrollMargins: Equatable { var content = EdgeInsets(), indicators = EdgeInsets() }
/// Where it begins, what stays in sight when the content grows, and where content stands that does not fill it.
struct _ApxScrollAnchors: Equatable { var start: UnitPoint?, growth: UnitPoint?, small: UnitPoint? }
extension EnvironmentValues {
  private enum Hooks {}
  private enum Margins {}
  private enum Anchor {}
  private enum Unclipped {}
  private enum Disabled {}
  private enum Vertical {}
  private enum Horizontal {}
  private enum Bounce {}
  private enum Keyboard {}
  private enum Background {}
  var scrollHooks: [_ApxScrollHook] { get { self[_ApxKey(Hooks.self, [])] } set { self[_ApxKey(Hooks.self, [])] = newValue } }
  var scrollMargins: _ApxScrollMargins { get { self[_ApxKey(Margins.self, .init())] } set { self[_ApxKey(Margins.self, .init())] = newValue } }
  var scrollAnchors: _ApxScrollAnchors { get { self[_ApxKey(Anchor.self, .init())] } set { self[_ApxKey(Anchor.self, .init())] = newValue } }
  var scrollIsUnclipped: Bool { get { self[_ApxKey(Unclipped.self, false)] } set { self[_ApxKey(Unclipped.self, false)] = newValue } }
  /// nil: a List has its own, `.hidden`: none.
  var scrollBackground: Visibility { get { self[_ApxKey(Background.self, .automatic)] } set { self[_ApxKey(Background.self, .automatic)] = newValue } }
  public var isScrollEnabled: Bool { get { !self[_ApxKey(Disabled.self, false)] } set { self[_ApxKey(Disabled.self, false)] = !newValue } }
  public var verticalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { self[_ApxKey(Vertical.self, .automatic)] } set { self[_ApxKey(Vertical.self, .automatic)] = newValue } }
  public var horizontalScrollIndicatorVisibility: ScrollIndicatorVisibility { get { self[_ApxKey(Horizontal.self, .automatic)] } set { self[_ApxKey(Horizontal.self, .automatic)] = newValue } }
  public var scrollDismissesKeyboardMode: ScrollDismissesKeyboardMode { get { self[_ApxKey(Keyboard.self, .automatic)] } set { self[_ApxKey(Keyboard.self, .automatic)] = newValue } }
  private enum BounceAcross {}
  public var verticalScrollBounceBehavior: ScrollBounceBehavior { get { self[_ApxKey(Bounce.self, .automatic)] } set { self[_ApxKey(Bounce.self, .automatic)] = newValue } }
  public var horizontalScrollBounceBehavior: ScrollBounceBehavior { get { self[_ApxKey(BounceAcross.self, .automatic)] } set { self[_ApxKey(BounceAcross.self, .automatic)] = newValue } }
}

class _ApxScrollNode: _ApxLeaf<_ApxScrollBox>, _ApxScroller {
  private(set) var axes: Axis.Set = .vertical
  private(set) var phase = ScrollPhase.idle
  private var hooks: [_ApxScrollHook] = [], rows: [_ApxWeakScrolled] = []
  private var from: _ApxEnvironmentEntry?, inner: EnvironmentValues?
  private(set) var isPlaced = false
  private var isShifting = false
  init(_ cx: _ApxContext) {
    super.init(_ApxScrollBox(), cx)
    // The view can outlive the node: a pull to refresh takes the list away under the finger.
    ui.moved = { [weak self] in self?.moved() }
    ui.changed = { [weak self] p in self?.change(p) }
    ui.target = { [weak self] to, v in
      guard let self, self.isAlive else { return to }
      self.velocity = CGVector(dx: v.x * 1000, dy: v.y * 1000); return self.hooks.reduce(to) { $1.target(self, $0, velocity: v) }
    }
    ui.barsMoved = { [weak self] in if let self, self.isAlive, self.isPlaced { for n in self.rows { n.node?.barsMoved() } } }
    ui.rested = { [weak self] in if let self, self.isAlive, self.wanted != nil { self.settle(animated: false) } }
  }
  /// Several views stand along the axis. UNDOCUMENTED: a horizontal one puts them side by side.
  func take<C: View>(_ c: C, axes: Axis.Set, indicators: Bool, _ cx: _ApxContext) {
    if axes != self.axes { self.axes = axes; sizeChanged() }
    context = cx
    let down = inside(cx)
    if axes == .horizontal { only(_ApxSideBySide(content: c), down) } else { only(_ApxRoot(content: c), down) }
    setUp(indicators)
  }
  /// What is asked of this scroll view is not for those in it.
  func inside(_ cx: _ApxContext) -> _ApxContext {
    let e = cx.environment
    if inner == nil || from !== e.head {
      for h in hooks where !e.scrollHooks.contains(where: { $0 === h }) { h.left() }
      for h in e.scrollHooks where h.scroll !== self { h.entered(self) }
      hooks = e.scrollHooks; from = e.head
      var i = e
      if !hooks.isEmpty { i.scrollHooks = [] }
      if e.scrollMargins != .init() { i.scrollMargins = .init() }
      if e.scrollAnchors != .init() { i.scrollAnchors = .init() }
      if e.refreshBox != nil { i.refreshBox = nil }
      tune(&i)
      inner = i
      sizeChanged()
    }
    var c = cx.inside
    c.environment = inner!; return c
  }
  /// The environment of the content is to be made again.
  func restyled() { inner = nil }
  /// The environment of the content.
  func tune(_ e: inout EnvironmentValues) {}
  func setUp(_ indicators: Bool) {
    let e = context.environment
    ui.show(vertical: indicators && !e.verticalScrollIndicatorVisibility.isHidden, horizontal: indicators && !e.horizontalScrollIndicatorVisibility.isHidden)
    ui.canScroll = e.isScrollEnabled
    ui.dismissesKeyboard(e.scrollDismissesKeyboardMode)
    ui.isClipped = !e.scrollIsUnclipped
    if ui.edged != e.scrollEdges { ui.edged = e.scrollEdges; ui.apply(edges: e.scrollEdges, e.layoutDirection) }
    if let r = e.refreshBox, axes.contains(.vertical) { ui.setRefresh { await r.run() } } else { ui.setRefresh(nil) }
    // UNDOCUMENTED: a view that scrolls down always gives way to the finger, one that scrolls across too.
    ui.bounces(vertical: axes.contains(.vertical) && !e.verticalScrollBounceBehavior.isBySize, horizontal: axes.contains(.horizontal) && !e.horizontalScrollBounceBehavior.isBySize)
  }
  func enter(_ n: _ApxScrolled) { rows.removeAll { $0.node == nil }; rows.append(_ApxWeakScrolled(node: n)) }
  func leave(_ n: _ApxScrolled) { rows.removeAll { $0.node == nil || $0.node === n } }
  override func end() { if isAlive { for h in hooks { h.left() }; ui.setRefresh(nil) }; super.end() }

  // MARK: Layout

  override var alone: _ApxNode? { children.first?.elements.first }
  private func ask(_ w: CGFloat?, _ h: CGFloat?) -> ProposedViewSize {
    let m = context.environment.scrollMargins.content
    return ProposedViewSize(width: axes.contains(.horizontal) ? nil : w.map { max(0, $0 - m.leading - m.trailing) }, height: axes.contains(.vertical) ? nil : h.map { max(0, $0 - m.top - m.bottom) })
  }
  /// UNDOCUMENTED: along its axes it takes what it is offered, across it is as large as its content.
  override func measure(_ p: ProposedViewSize) -> CGSize {
    if !isPlaced { let m = context.environment.scrollMargins.content, z = context.host.bounds().size; offered = CGSize(width: max(0, (p.width ?? z.width) - m.leading - m.trailing), height: max(0, (p.height ?? z.height) - m.top - m.bottom)) }
    if let w = p.width, w <= 0, axes == .vertical { return CGSize(width: 0, height: p.height ?? 0) }
    guard let c = alone else { return CGSize(width: p.width ?? 0, height: p.height ?? 0) }
    // The answer is to follow from the proposal alone, or a stack that asks for several goes back and forth between two layouts.
    if isPlaced {
      let r = room(for: p)
      if r != roomInSight { measured = r; lookBelow() }
    }
    defer { if measured != nil { measured = nil; lookBelow() } }
    let m = context.environment.scrollMargins.content, z = c.size(ask(p.width, p.height))
    let w = z.width + m.leading + m.trailing, h = z.height + m.top + m.bottom
    return CGSize(width: axes.contains(.horizontal) ? p.width ?? w : min(w, p.width ?? w), height: axes.contains(.vertical) ? p.height ?? h : min(h, p.height ?? h))
  }
  /// Before it has a place: the room that its content will have, as far as is known. Views as large as their container are measured with it.
  private var offered: CGSize?, seen: CGSize?, measured: CGSize?, spareRoom = CGSize.zero
  /// Across the axes what `p` offers, whatever the content makes of that; along them what is seen of the content.
  private func room(for p: ProposedViewSize) -> CGSize {
    let m = context.environment.scrollMargins.content, z = context.host.bounds().size, s = sight.size
    func offer(_ v: CGFloat?, _ all: CGFloat) -> CGFloat { v.map { $0.isFinite ? $0 : all } ?? all }
    return CGSize(width: axes.contains(.horizontal) ? s.width : max(0, offer(p.width, z.width) - m.leading - m.trailing), height: axes.contains(.vertical) ? s.height : max(0, offer(p.height, z.height) - m.top - m.bottom))
  }
  /// Tells the parts of this container that it has another size for now: they forget theirs, and nothing around the scroll view does.
  private func lookBelow() {
    absorbs = true; defer { absorbs = false }
    for (k, l) in context.host.lazies where context.host.lazies[k] != nil && l.scroller === self { l.look() }
  }
  private var roomInSight: CGSize { let s = sight.size; return CGSize(width: max(0, s.width + spareRoom.width), height: max(0, s.height + spareRoom.height)) }
  /// A List goes to the edges of the screen also beside the safe area.
  var reachesSides: Bool { false }
  /// What covers it beyond the safe area: the keyboard at the bottom, the views of `safeAreaInset` at any edge.
  private var covered = EdgeInsets()
  /// Where the frame touches the safe area's edge, the view goes on to the edge of the screen: its content scrolls under the bars.
  private func whole(_ r: CGRect) -> CGRect {
    covered = EdgeInsets()
    guard let c = context.host.container else { return r }
    let safe = context.host.bounds(), plain = context.host.withoutKeyboard?() ?? safe, all = CGRect(origin: .zero, size: c.frame.size)
    var o = CGPoint.zero, n = above, out = r
    let vertical = axes.contains(.vertical), horizontal = axes.contains(.horizontal), rtl = context.environment.layoutDirection == .rightToLeft
    while let x = n {
      if x is _ApxScrollNode { break }
      if let i = (x as? _ApxInsetWrapper)?.room {
        if vertical, abs(out.minY - i.content.minY) < 0.5 { let d = out.minY - i.all.minY; covered.top += d; out.origin.y -= d; out.size.height += d }
        if vertical, abs(out.maxY - i.content.maxY) < 0.5 { let d = i.all.maxY - out.maxY; covered.bottom += d; out.size.height += d }
        if horizontal, abs(out.minX - i.content.minX) < 0.5 { let d = out.minX - i.all.minX; if rtl { covered.trailing += d } else { covered.leading += d }; out.origin.x -= d; out.size.width += d }
        if horizontal, abs(out.maxX - i.content.maxX) < 0.5 { let d = i.all.maxX - out.maxX; if rtl { covered.leading += d } else { covered.trailing += d }; out.size.width += d }
      }
      var by = CGPoint.zero
      if let m = (x as? _ApxOffsetWrapper)?.offset { by.x -= m.width; by.y -= m.height }
      if x.view != nil, let f = x.frame { by.x += f.origin.x; by.y += f.origin.y }
      o.x += by.x; o.y += by.y; out = out.offsetBy(dx: by.x, dy: by.y); n = x.above
    }
    if n != nil { return out.offsetBy(dx: -o.x, dy: -o.y) }
    if vertical {
      if abs(out.minY - safe.minY) < 0.5 { out.size.height += out.minY - all.minY; out.origin.y = all.minY }
      // Under the keyboard too, and then it scrolls as far as that is high.
      if abs(out.maxY - safe.maxY) < 0.5 { out.size.height += all.maxY - out.maxY; covered.bottom += plain.maxY - safe.maxY } else if abs(out.maxY - plain.maxY) < 0.5 { out.size.height += all.maxY - out.maxY }
    }
    if horizontal || reachesSides {
      if abs(out.minX - safe.minX) < 0.5 { out.size.width += out.minX - all.minX; out.origin.x = all.minX }
      if abs(out.maxX - safe.maxX) < 0.5 { out.size.width += all.maxX - out.maxX }
    }
    return out.offsetBy(dx: -o.x, dy: -o.y)
  }
  /// It begins at the right.
  var isTurned: Bool { axes.contains(.horizontal) && context.environment.layoutDirection == .rightToLeft }
  override func arrange(_ r: CGRect) {
    let m = context.environment.scrollMargins, rtl = context.environment.layoutDirection == .rightToLeft
    let was = ui.contentSize, atEnd = isPlaced && rested, before = was.width - sight.maxX
    setFrame(ui, whole(r))
    moves = .zero
    var room = m
    func add(_ i: inout EdgeInsets) { i.top += covered.top; i.bottom += covered.bottom; i.leading += covered.leading; i.trailing += covered.trailing }
    add(&room.content); add(&room.indicators)
    ui.setMargins(room, mirrored: rtl)
    // Across its axes it is as large as its content, also larger than what it was offered. The content must not count with that: a part of it would be another one each time.
    let screen = context.host.bounds().size
    func spare(_ asked: CGFloat?, _ all: CGFloat, _ own: CGFloat) -> CGFloat { (asked.map { $0.isFinite ? $0 : all } ?? all) - own }
    spareRoom = CGSize(width: axes.contains(.horizontal) ? 0 : spare(asked.width, screen.width, r.width), height: axes.contains(.vertical) ? 0 : spare(asked.height, screen.height, r.height))
    if seen != roomInSight { seen = roomInSight; context.host.containerChanged() }
    guard let c = alone else { return }
    let p = ask(r.width, r.height), z = c.size(p), e = context.environment, anchor = e.scrollAnchors.small.map(e.seen)
    let free = CGSize(width: max(0, r.width - m.content.leading - m.content.trailing), height: max(0, r.height - m.content.top - m.content.bottom))
    var at = CGPoint.zero, all = z
    if !axes.contains(.horizontal) || z.width < free.width && (axes.contains(.vertical) || anchor != nil) { at.x = (free.width - z.width) * (anchor?.x ?? 0.5); all.width = free.width }
    if !axes.contains(.vertical) || z.height < free.height && (axes.contains(.horizontal) || anchor != nil) { at.y = (free.height - z.height) * (anchor?.y ?? 0.5); all.height = free.height }
    if isTurned && !axes.contains(.vertical) && anchor == nil && z.width < free.width { at.x = free.width - z.width; all.width = free.width }
    ui.setContentSize(all)
    if isTurned && isPlaced && abs(all.width - sight.maxX - before) > 0.01 {     // what is in sight stays as far from the beginning
      let s = sight
      isShifting = true
      ui.jump(to: CGPoint(x: offset(CGRect(x: all.width - before - s.width, y: s.minY, width: s.width, height: s.height), .topLeading).x, y: ui.offset.y))
      isShifting = false
    }
    c.place(CGRect(origin: at, size: z), p)
    if !isPlaced {
      isPlaced = true
      if let anchor = e.scrollAnchors.start, wanted == nil {
        let to = offset(CGRect(origin: .zero, size: all), e.seen(anchor)), stays = ui.offset == to
        ui.jump(to: to)
        if stays && isTurned { moved() }                         // no move tells the rows, which began at the right
      }
      else if rtl && axes.contains(.horizontal) && wanted == nil { ui.jump(to: offset(CGRect(origin: .zero, size: all), .topTrailing)) }
    } else if let anchor = e.scrollAnchors.growth, atEnd, anchor.y == 1 || anchor.x == 1, all != was || !isAtEnd, phase == .idle, wanted == nil, !ScrollContentOffsetAdjustmentBehavior.isOff { ui.jump(to: offset(CGRect(origin: .zero, size: all), e.seen(anchor))) }
    if wanted != nil { settle(animated: false) }
    rested = isAtEnd
    tell()
  }
  /// Whether it stood at its end when it was last looked at: bars and margins may have grown since.
  private var rested = false
  /// By how much `shift` moved it since the size of the content was set.
  private var moves = CGSize.zero
  private var isAtEnd: Bool {
    let o = CGPoint(x: ui.offset.x - moves.width, y: ui.offset.y - moves.height), e = offset(CGRect(origin: .zero, size: ui.contentSize), context.environment.seen(.bottomTrailing))
    return (!axes.contains(.vertical) || o.y >= e.y - 1) && (!axes.contains(.horizontal) || (isTurned ? o.x <= e.x + 1 : o.x >= e.x - 1))
  }

  // MARK: Moving

  var scrollAxes: Axis.Set { axes }
  var containerSize: CGSize { isPlaced ? sight.size : offered ?? context.host.bounds().size }
  var roomSize: CGSize { measured ?? (isPlaced ? roomInSight : containerSize) }
  private func moved() {
    if isShifting || !isAlive { return }
    rested = isAtEnd
    for n in rows { n.node?.scrolled() }
    scrollMoved()
    tell()
  }
  /// UNDOCUMENTED when it is told: after the update that belongs to the move, once for several.
  private func tell() {
    if hooks.isEmpty || isTelling { return }
    isTelling = true
    context.host.after(.preference) { [weak self] in
      guard let self else { return }
      self.isTelling = false
      if self.isAlive { for h in self.hooks { h.moved(self) } }
    }
  }
  private var isTelling = false
  /// Where it was when the finger came, and points per second at the end of a drag.
  private(set) var dragFrom = CGPoint.zero, velocity: CGVector?
  private func change(_ p: ScrollPhase) {
    if p == phase || !isAlive { return }
    if p == .interacting { dragFrom = ui.offset; velocity = nil; wanted = nil }        // the finger has it now: no way back to what the app asked for
    let was = phase
    phase = p
    for h in hooks { h.phase(self, was, p) }
  }
  /// With a position that names a view: whether it is looked for from the end.
  var keeps: Bool? { wanted == nil ? hooks.lazy.compactMap(\.keeps).first : nil }
  /// The content above what is in sight turned out to be larger or smaller by that much.
  func shift(_ by: CGFloat, vertical: Bool) {
    isShifting = true; defer { isShifting = false }
    if vertical { moves.height += by } else { moves.width += by }
    ui.shift(vertical ? CGPoint(x: 0, y: by) : CGPoint(x: by, y: 0))
  }
  /// What is visible of a container inside that stands at `at`, along an axis and in its own coordinates.
  func visible(from at: CGPoint, vertical: Bool) -> ClosedRange<CGFloat> {
    let z = isPlaced ? ui.frame.size : context.host.bounds().size
    guard axes.contains(vertical ? .vertical : .horizontal) else { return -1e9 ... 1e9 }
    let o = isPlaced ? ui.offset : CGPoint(x: 0, y: 0)
    let from = vertical ? o.y - at.y : o.x - at.x
    return from ... from + max(0, vertical ? z.height : z.width)
  }
  /// Of a node below, in the coordinates of the content.
  func origin(of n: _ApxNode) -> CGPoint {
    var at = n.frame?.origin ?? .zero, p = n.above
    while let x = p, x !== self { if x.view != nil, let f = x.frame { at.x += f.origin.x; at.y += f.origin.y }; p = x.above }
    return at
  }
  /// The insets with the left side for `leading`, as offsets count.
  var covers: EdgeInsets { let i = ui.insets; return context.environment.layoutDirection == .rightToLeft ? EdgeInsets(top: i.top, leading: i.trailing, bottom: i.bottom, trailing: i.leading) : i }
  /// What can be seen of the content: without what bars and margins cover.
  var sight: CGRect {
    let i = covers, o = ui.offset, z = ui.frame.size
    return CGRect(x: o.x + i.leading, y: o.y + i.top, width: max(0, z.width - i.leading - i.trailing), height: max(0, z.height - i.top - i.bottom))
  }
  var geometry: ScrollGeometry { ScrollGeometry(contentOffset: ui.offset, contentSize: ui.contentSize, contentInsets: ui.insets, containerSize: ui.frame.size) }
  /// The offset at which `r` stands in sight as `anchor` says, or with the least move.
  func offset(_ r: CGRect, _ anchor: UnitPoint?) -> CGPoint {
    let s = sight, i = covers, z = ui.contentSize
    var to = s.origin
    if let a = anchor { to = CGPoint(x: r.minX + r.width * a.x - s.width * a.x, y: r.minY + r.height * a.y - s.height * a.y) } else {
      if r.minX < s.minX || r.width > s.width { to.x = r.minX } else if r.maxX > s.maxX { to.x = r.maxX - s.width }
      if r.minY < s.minY || r.height > s.height { to.y = r.minY } else if r.maxY > s.maxY { to.y = r.maxY - s.height }
    }
    to.x = axes.contains(.horizontal) ? max(0, min(to.x, z.width - s.width)) : 0
    to.y = axes.contains(.vertical) ? max(0, min(to.y, z.height - s.height)) : 0
    return CGPoint(x: to.x - i.leading, y: to.y - i.top)
  }

  // MARK: Bringing a row into sight

  enum Goal { case id(AnyHashable), rect(CGRect), edge(Edge), point(CGPoint) }
  private(set) var wanted: (goal: Goal, anchor: UnitPoint?)?
  private var tries = 0
  /// A scroll that is going on goes on from the new place.
  private var keepsGoing = false
  /// After the update that is going on, in which the row may be made in the first place.
  func go(_ g: Goal, _ anchor: UnitPoint?, _ t: Transaction) {
    wanted = (g, anchor); tries = 0; keepsGoing = t.scrollPositionUpdatePreservesVelocity
    let animated = t.animation != nil && !t.disablesAnimations && isPlaced
    after(.presentation) { [weak self] in if let self, self.isAlive, self.isPlaced { self.settle(animated: animated) } }
  }
  private func settle(animated: Bool) {
    guard let w = wanted else { return }
    tries += 1
    guard let r = place(of: w.goal) else { if tries > 3 { wanted = nil }; return }
    var to = offset(r, w.anchor.map(context.environment.seen))
    if case .point = w.goal { to = offset(r, .topLeading) }
    let o = ui.offset
    if abs(to.x - o.x) < 0.5 && abs(to.y - o.y) < 0.5 { wanted = nil; return }
    if animated { ui.scroll(to: to); return }                   // rows on the way may have other sizes than expected: `rested` looks again
    if !keepsGoing { ui.halt() }
    ui.jump(to: to)
    if tries < 20, !context.host.needsLayout { settle(animated: false) } else if tries >= 20 { wanted = nil }
  }
  func place(of g: Goal) -> CGRect? {
    switch g {
    case .rect(let r): return r
    case .point(let p): return CGRect(x: p.x.isNaN ? sight.minX : p.x, y: p.y.isNaN ? sight.minY : p.y, width: 0, height: 0)
    case .edge(let e):
      let z = ui.contentSize
      switch e {
      case .top: return CGRect(x: sight.minX, y: 0, width: 0, height: 0)
      case .bottom: return CGRect(x: sight.minX, y: z.height, width: 0, height: 0)
      case .leading: return CGRect(x: isTurned ? z.width : 0, y: sight.minY, width: 0, height: 0)
      case .trailing: return CGRect(x: isTurned ? 0 : z.width, y: sight.minY, width: 0, height: 0)
      }
    case .id(let id): return place(of: id)
    }
  }
  func place(of id: AnyHashable) -> CGRect? {
    for n in rows { if let l = n.node as? _ApxRowsNode, let s = l.reader.slot(named: id), let r = l.rect(of: s) { return r.offsetBy(dx: origin(ofAbove: l).x, dy: origin(ofAbove: l).y) } }
    func find(_ n: _ApxNode) -> _ApxNode? {
      if let i = n as? _ApxNamed, i.name == id { return n }
      if let f = n as? _ApxNamedRows, let r = f.made(id) { return r }
      for c in n.children { if let r = find(c) { return r } }
      return nil
    }
    guard let n = children.first.flatMap(find) else { return nil }
    var all: CGRect?
    for e in n.elements where e.frame != nil { let r = CGRect(origin: origin(of: e), size: e.frame!.size); all = all?.union(r) ?? r }
    return all
  }
  func origin(ofAbove n: _ApxNode) -> CGPoint { let o = origin(of: n), f = n.frame?.origin ?? .zero; return CGPoint(x: o.x - f.x, y: o.y - f.y) }
}
struct _ApxWeakScrolled { weak var node: _ApxScrolled? }
/// A ForEach, for the row of an element that nothing else gives a name.
protocol _ApxNamedRows: _ApxNode {
  func made(_ id: AnyHashable) -> _ApxNode?
  /// Of a row that this node has made.
  func name(of row: _ApxNode) -> AnyHashable?
}

private struct _ApxSideBySide<Content: View>: View {
  var content: Content
  typealias Body = Never
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { _ApxLayoutNode.make(_ApxSideLayout(), v.content, old, cx) }
}
private struct _ApxSideLayout: Layout {
  func sizeThatFits(proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) -> CGSize { s.count == 1 ? s[0].sizeThatFits(p) : HStackLayout().sizeThatFits(proposal: p, subviews: s) }
  func placeSubviews(in b: CGRect, proposal p: ProposedViewSize, subviews s: Subviews, cache: inout ()) {
    if s.count == 1 { s[0].place(at: b.origin, proposal: p) } else { HStackLayout().placeSubviews(in: b, proposal: p, subviews: s) }
  }
}

// MARK: ScrollViewReader

@frozen public struct ScrollViewReader<Content: View>: View {                    // LAYOUT: probed
  public typealias Body = Never
  public var content: (ScrollViewProxy) -> Content
  @inlinable public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) { self.content = content }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxReaderNode<Content> ?? _ApxReaderNode(cx)
    n.context = cx; n.content = v.content
    n.update(); return n
  }
}
private final class _ApxReaderNode<Content: View>: _ApxNode {
  var content: ((ScrollViewProxy) -> Content)?
  override func update() {
    let proxy = ScrollViewProxy { [weak self] id, anchor in self?.go(id, anchor) }
    only(_apxTracking(self) { content!(proxy) }, context)
  }
  private func go(_ id: AnyHashable, _ anchor: UnitPoint?) {
    var all: [_ApxScrollNode] = []
    func look(_ n: _ApxNode) { if let s = n as? _ApxScrollNode { all.append(s) }; for c in n.children { look(c) } }
    look(self)
    let t = Transaction.current
    // One that has it now, else, as it may only come with the update that is going on, each looks after that.
    if let s = all.first(where: { $0.place(of: id) != nil }) { s.go(.id(id), anchor, t) } else { for s in all { s.go(.id(id), anchor, t) } }
  }
}
public struct ScrollViewProxy {
  let go: (AnyHashable, UnitPoint?) -> Void
  public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) { go(AnyHashable(id), anchor) }
}

// MARK: Types that tell and ask

public struct ScrollGeometry: Equatable, Sendable {
  public var contentOffset: CGPoint
  public var contentSize: CGSize
  public var contentInsets: EdgeInsets
  public var containerSize: CGSize
  public init(contentOffset: CGPoint, contentSize: CGSize, contentInsets: EdgeInsets, containerSize: CGSize) {
    self.contentOffset = contentOffset; self.contentSize = contentSize; self.contentInsets = contentInsets; self.containerSize = containerSize
  }
  /// Without the insets, as documented.
  public var bounds: CGRect { CGRect(origin: contentOffset, size: containerSize) }
  public var visibleRect: CGRect {
    CGRect(x: contentOffset.x + contentInsets.leading, y: contentOffset.y + contentInsets.top, width: max(0, containerSize.width - contentInsets.leading - contentInsets.trailing), height: max(0, containerSize.height - contentInsets.top - contentInsets.bottom))
  }
}
@frozen public enum ScrollPhase: Equatable, Sendable {
  case idle, tracking, interacting, decelerating, animating
  public var isScrolling: Bool { self != .idle }
}
public struct ScrollPhaseChangeContext {
  public var geometry: ScrollGeometry
  public var velocity: CGVector?
}
