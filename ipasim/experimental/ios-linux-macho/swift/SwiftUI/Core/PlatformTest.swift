// The world of the native tests: views are records, the screen is text, a turn of the main loop is a call.
#if !canImport(UIKit)
import Foundation

open class _ApxView {
  public init() {}
  public var frame = CGRect.zero { didSet { if frame != oldValue { framesSet += 1 } } }
  public var subviews: [_ApxView] = [], text = "", isEnabled = true, press: (() -> Void)?
  var scrolled = CGPoint.zero
  var zero: CGPoint { CGPoint(x: frame.origin.x - scrolled.x, y: frame.origin.y - scrolled.y) }
  public var opacity = 1.0, scale = 1.0, anchor = UnitPoint.center
  /// As a control of the kit has it: that of the screen, until it is told.
  public var direction = LayoutDirection.leftToRight
}
func _apxPassSafeArea(_ v: _ApxView) {}
func _apxTurn(_ v: _ApxView, _ d: LayoutDirection) { v.direction = d }
final class _ApxBox: _ApxView {
  func seat(_ s: CGSize) -> CGRect? { nil }
  func show(_ r: CGRect, opacity o: Double, scale s: Double, anchor: UnitPoint) { frame = r; opacity = o; scale = s; self.anchor = anchor }
}
final class _ApxLabel: _ApxLeaf<_ApxView> {
  init(_ cx: _ApxContext) { super.init(_ApxView(), cx) }
  private var whole: CGSize?, lines = Int.max
  override var sizeIsFixed: Bool { true }
  func setUp(_ e: EnvironmentValues) { lines = e.lineLimit ?? .max; sizeChanged() }
  func show(_ s: String) { if s != ui.text { ui.text = s; whole = nil; sizeChanged() } }
  /// A letter is 1 wide and high; what does not fit into the width wraps, letter by letter.
  override func measure(_ p: ProposedViewSize) -> CGSize {
    if let whole, (p.width ?? .infinity) >= whole.width { return whole }
    measured += 1
    let n = CGFloat(ui.text.count), w = p.width.map { max(1, $0.rounded(.down)) } ?? n
    if n <= w { whole = CGSize(width: n, height: 1) }
    return n <= w ? whole! : CGSize(width: w, height: min(CGFloat(lines), (n / w).rounded(.up)))
  }
}
final class _ApxControl: _ApxPressable {
  init(_ cx: _ApxContext) { super.init(_ApxView(), cx); ui.press = { [weak self] in if let self, self.ui.isEnabled { self.press() } } }
  override func enable(_ on: Bool) { ui.isEnabled = on }
}
nonisolated(unsafe) private var seconds = 0.0, frames = 0
func _apxEndlessly(_ f: () -> Void) { f() }
func _apxFrames(_ on: Bool, _ finite: Bool) {}
private final class Alarm { let at: Double, f: () -> Void; init(_ a: Double, _ g: @escaping () -> Void) { at = a; f = g } }
nonisolated(unsafe) private var alarms: [() -> Alarm?] = []
func _apxTimer(_ s: Double, _ f: @escaping () -> Void) -> AnyObject { let a = Alarm(seconds + s, f); alarms.append { [weak a] in a }; return a }
private func ring() {
  let all = alarms.compactMap { $0() }.sorted { $0.at < $1.at }
  alarms = all.filter { $0.at > seconds + 1e-6 }.map { a in { [weak a] in a } }
  for a in all where a.at <= seconds + 1e-6 { a.f() }
}
/// Bodies, sizes, places, turns and questions for a preference, as `_ApxCounted` has them.
nonisolated(unsafe) public var _apxCounts = [Int](repeating: 0, count: 5)
func _apxCount(_ w: _ApxCounted) { _apxCounts[Int(w.rawValue)] += 1 }
nonisolated(unsafe) public var measured = 0, synced = 0, framesSet = 0

/// The main loop of a window: apart from it, as the host keeps it and the window the host.
private final class Loop: _ApxHostPlatform {
  var next: (() -> Void)?
  func schedule(_ f: @escaping () -> Void) { next = f }
  func setSubviews(_ v: _ApxView, from old: [_ApxView], to new: [_ApxView]) { synced += 1; v.subviews = new }
  func inWindow(_ v: _ApxView, _ r: CGRect) -> CGRect { r }
  func still(_ body: () -> Void) { body() }
}
/// A screen of 40 by 100 letters with one tree in it.
public final class _ApxTestWindow {
  let v = _ApxView()
  public var host: _ApxHost!
  public var size = CGSize(width: 40, height: 100) { didSet { v.frame.size = size; host.boundsChanged() } }
  /// What of the screen is not safe: as with UIKit's hosting view the tree stands inside of it.
  public var insets = EdgeInsets() { didSet { v.frame.size = size; host.boundsChanged() } }
  private let loop = Loop()
  private var next: (() -> Void)? { get { loop.next } set { loop.next = newValue } }
  public private(set) var log: [String] = []
  public init<V: View>(_ root: V, _ env: EnvironmentValues = EnvironmentValues()) {
    v.frame.size = size
    host = _ApxHost(v, loop, bounds: { [unowned self] in CGRect(x: insets.leading, y: insets.top, width: size.width - insets.leading - insets.trailing, height: size.height - insets.top - insets.bottom) })
    host.outside = { [unowned self] in CGRect(origin: .zero, size: size) }
    host.set(root, env); turn()
  }
  public var isBusy: Bool { next != nil }
  /// The main loop until nothing is left, or `limit` turns.
  public func turn(_ limit: Int = 100) {
    for _ in 0 ..< limit {
      while !_apxMainQueue.isEmpty { _apxMainQueue.removeFirst()() }
      guard let f = next else { return }
      next = nil; f()
    }
  }
  /// Ends the tree, so that nothing in it moves any more.
  public func close() { host.end(); _ApxAnimator.shared.sweep(); _ApxAnimator.shared.wake() }
  /// Whether something is moving that comes to an end, and that much later, a frame every 0.1 s.
  public var isMoving: Bool { _ApxAnimator.shared.isFinite }
  public func wait(_ t: Double) {
    for _ in 0 ..< Int((t * 10).rounded()) { frames += 1; seconds = Double(frames) / 10; ring(); _ApxAnimator.shared.tick(seconds); turn() }
  }
  /// What is on the screen: a line each with its place and size; a button in brackets.
  public var screen: [String] {
    var out: [String] = []
    func go(_ v: _ApxView, _ x: CGFloat, _ y: CGFloat) {
      let x = x + v.frame.origin.x, y = y + v.frame.origin.y
      func n(_ f: CGFloat) -> String { f == f.rounded() ? "\(Int(f))" : "\(f)" }
      if v.press != nil { out.append("[\(words(v).joined(separator: " "))] at \(n(x)),\(n(y))"); return }
      if !v.text.isEmpty { out.append("\(v.text) at \(n(x)),\(n(y))") }
      for c in v.subviews { go(c, x, y) }
    }
    for c in v.subviews { go(c, v.frame.origin.x, v.frame.origin.y) }
    return out
  }
  fileprivate func words(_ v: _ApxView) -> [String] { (v.text.isEmpty ? [] : [v.text]) + v.subviews.flatMap(words) }
  /// Each text and button with the direction that its view has.
  public var directions: [String] {
    func go(_ v: _ApxView) -> [String] { let t = v.press != nil ? words(v).joined(separator: " ") : v.text; return (t.isEmpty ? [] : ["\(t) \(v.direction == .rightToLeft ? "right" : "left")"]) + (v.press == nil ? v.subviews.flatMap(go) : []) }
    return go(v)
  }
  /// Around which point of each view that is made smaller, from the left.
  public var anchors: [UnitPoint] { func go(_ v: _ApxView) -> [UnitPoint] { (v.scale != 1 ? [v.anchor] : []) + v.subviews.flatMap(go) }; return go(v) }
  /// The same without places.
  public var texts: [String] { words(v) }
  public func tap(_ t: String) {
    func go(_ v: _ApxView) -> _ApxView? { if v.press != nil && words(v).contains(t) { return v }; for c in v.subviews { if let r = go(c) { return r } }; return nil }
    guard let b = go(v) else { fatalError("no button \(t) in \(texts)") }
    measured = 0; synced = 0; framesSet = 0
    b.press!(); turn()
  }
  /// Puts a finger on that button and lifts it. The answer keeps the button, as a touch does, also when the window goes.
  public func hold(_ t: String) -> (Bool) -> Void {
    var found: _ApxControl?
    host.visit { n in if let c = n as? _ApxControl, words(c.ui).contains(t) { found = c } }
    guard let found else { fatalError("no button \(t) in \(texts)") }
    return { found.isPressed = $0 }
  }
  public func set<V: View>(_ r: V, _ env: EnvironmentValues = EnvironmentValues()) { host.set(r, env); turn() }
}

/// A scroll view for the tests, as Lists/ has one of UIKit's.
public struct _ApxTestScroll<Content: View>: View {
  public typealias Body = Never
  let height: CGFloat, content: Content
  public init(height: CGFloat, @ViewBuilder content: () -> Content) { self.height = height; self.content = content() }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxTestScroller ?? _ApxTestScroller(v.height, cx)
    n.context = cx; n.only(VStack(spacing: 0) { v.content }, cx.inside); return n
  }
}
public final class _ApxTestScroller: _ApxLeaf<_ApxView>, _ApxScroller {
  nonisolated(unsafe) public static weak var last: _ApxTestScroller?
  let height: CGFloat
  init(_ h: CGFloat, _ cx: _ApxContext) { height = h; super.init(_ApxView(), cx); Self.last = self }
  public func scroll(to y: CGFloat) { ui.scrolled.y = y; scrollMoved() }
  public var scrollAxes: Axis.Set { .vertical }
  public var containerSize: CGSize { CGSize(width: frame?.width ?? 0, height: height) }
  public var roomSize: CGSize { containerSize }
  public override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width ?? 10, height: height) }
  public override func arrange(_ r: CGRect) {
    super.arrange(r)
    let p = ProposedViewSize(width: r.width, height: nil)
    if let c = children.first { c.place(CGRect(origin: .zero, size: c.size(p)), p) }
  }
}

// MARK: Dragging: a finger that is a call, and items that are strings, as nothing here is Transferable

typealias _ApxDragView = _ApxView
final class _ApxDragHand {
  var isEnabled = true, course: _ApxDragCourse?
  init(_ w: _ApxDragWrapper) {}
  func stop() { if let c = course { course = nil; _apxOnMain { c.cancel() } } }
}
extension _ApxDropWrapper {
  func local(_ p: CGPoint) -> CGPoint { let r = frameInWindow ?? .zero; return CGPoint(x: p.x - r.minX, y: p.y - r.minY) }
  var room: CGSize { frameInWindow?.size ?? .zero }
  func isUnder(_ p: CGPoint, _ source: _ApxDragWrapper) -> Bool { source.isAlive && isAlive && source.context.host === context.host && frameInWindow?.contains(p) == true }
  func isInside(_ o: _ApxDropWrapper) -> Bool {
    var n = above
    while let x = n { if x === o { return true }; n = x.above }
    return false
  }
  /// Views here lie in the order in which they were made.
  func isInFront(of o: _ApxDropWrapper) -> Bool { let all = Self.all; return all.firstIndex { $0 === self } ?? 0 > all.firstIndex { $0 === o } ?? 0 }
}
/// Takes the innermost source around a text, in the middle of the text.
public final class _ApxTestDrag {
  private let window: _ApxTestWindow, hand: _ApxDragHand, course: _ApxDragCourse
  private var at: CGPoint
  /// nil: nothing there can be dragged.
  public init?(_ w: _ApxTestWindow, _ text: String) {
    var found: _ApxDragWrapper?
    w.host.visit { n in if let d = n as? _ApxDragWrapper, w.words(d.ui).contains(text) { found = d } }
    guard let found, let h = found.hand, h.isEnabled, let p = w.middle(of: text), let c = _ApxDragCourse(found, at: p) else { return nil }
    window = w; hand = h; course = c; at = p
    h.course = c
    c.move(to: p); w.turn()
  }
  public func move(to p: CGPoint) { at = p; course.move(to: p); window.turn() }
  public func move(to text: String) { guard let p = window.middle(of: text) else { fatalError("no text \(text) in \(window.texts)") }; move(to: p) }
  public func drop() { hand.course = nil; course.drop(at: at); window.turn() }
  public func cancel() { hand.course = nil; course.cancel(); window.turn() }
}
extension _ApxTestWindow {
  public func middle(of text: String) -> CGPoint? {
    func go(_ v: _ApxView, _ x: CGFloat, _ y: CGFloat) -> CGPoint? {
      let x = x + v.frame.origin.x, y = y + v.frame.origin.y
      if v.text == text { return CGPoint(x: x + v.frame.width / 2, y: y + v.frame.height / 2) }
      for c in v.subviews { if let p = go(c, x, y) { return p } }
      return nil
    }
    return go(v, 0, 0)
  }
}
extension View {
  nonisolated public func _apxTestDraggable<ID: Hashable>(_ item: String, id: ID, inContainer: Bool = false, _ space: Namespace.ID? = nil) -> some View {
    modifier(_ApxDragModifier(_ApxDragOffer(item: { _ApxDragged(value: item, id: AnyHashable(id)) }, asksContainer: inContainer, space: space)))
  }
  nonisolated public func _apxTestContainer<ID: Hashable>(_ type: ID.Type, in space: Namespace.ID? = nil, _ items: @escaping ([ID]) -> [(String, ID)]) -> some View {
    modifier(_ApxMark(mark: _ApxDragContainer(space: space, takes: { $0.base is ID }, items: { ids in items(ids.compactMap { $0.base as? ID }).map { _ApxDragged(value: $0.0, id: AnyHashable($0.1)) } })))
  }
  /// `later`: the items take a turn of the main loop to come.
  nonisolated public func _apxTestDestination(isEnabled: Bool = true, later: Bool = false, _ action: @escaping ([String], DropSession) -> Bool) -> some View {
    modifier(_ApxDropModifier(drop: _ApxDrop(accepts: { i in i.contains { $0.value is String } }, perform: { i, s, done in
      let all = i.compactMap { $0.value as? String }
      if later { _apxOnMain { _ = action(all, s); done() }; return true }
      let ok = action(all, s)
      done(); return ok
    }), isEnabled: isEnabled))
  }
}

func _apxIsMain() -> Bool { Thread.isMainThread }
nonisolated(unsafe) private var queued: [() -> Void] = []
/// What another thread asked the main one for: `turn` runs it.
nonisolated(unsafe) var _apxMainQueue: [() -> Void] {
  get { _apxLock.lock(); defer { _apxLock.unlock() }; return queued }
  set { _apxLock.lock(); queued = newValue; _apxLock.unlock() }
}
func _apxOnMain(_ f: @escaping () -> Void) { _apxLock.lock(); queued.append(f); _apxLock.unlock() }
/// The tests put a kind of their own in: no representable is without UIKit.
nonisolated(unsafe) public var _apxFamilyList: [(any View.Type) -> _ApxFamilies.Make?] = []
nonisolated(unsafe) public var _apxGaps: [String] = []
func _apxGapSink(_ s: String) { _apxGaps.append(s) }
func _apxNote(_ s: String) {}
#endif

/// Walks through the entries of a rotor as the kit's does, with those left out whose id is in `gone`.
public final class _ApxTestRotor {
  private let items: () -> [_ApxRotorItem], gone: Set<AnyHashable>
  private var at: Int?
  public init<C: AccessibilityRotorContent>(gone: Set<AnyHashable> = [], @AccessibilityRotorContentBuilder _ c: @escaping () -> C) { items = { c()._apxPartItems() }; self.gone = gone }
  public func step(_ forward: Bool) -> String? {
    let all = items()
    guard let (i, _) = _apxRotorStep(from: at, forward: forward, count: all.count, { i -> Bool? in all[i].prepare(); return all[i].id.map(gone.contains) ?? false ? nil : true }) else { return nil }
    at = i; return all[i].label?.string(EnvironmentValues()) ?? "-"
  }
}
