// The machines of Gestures.swift within the kit: one recognizer for each gesture modifier, on a view around the content that nobody sees.
// Between recognizers the kit decides, so that scroll views, controls and an app's own recognizers take part. DESIGN.md, 4.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass

// Timers by the clock of the touches: a `drag` of the runner's control port goes faster than time does.
@_silgen_name("ApxTouchTimerStart") private func touchTimerStart(_ s: Double, _ f: @escaping @convention(block) () -> Void) -> OpaquePointer
@_silgen_name("ApxTouchTimerStop") private func touchTimerStop(_ t: UnsafeMutablePointer<OpaquePointer?>)
@_silgen_name("ApxTouchNow") private func touchNow() -> Double

/// Whether a touch at a point hits something that is drawn. UNDOCUMENTED: a picture or text counts with the whole of its frame.
func _apxDraws(_ v: UIView, at p: CGPoint) -> Bool {
  if v.isHidden || v.alpha < 0.01 { return false }
  // Whatever is put into them to paint them.
  if v is _ApxTextLabel || v is _ApxImageView { return v.bounds.contains(p) }
  if !v.isUserInteractionEnabled && !v.subviews.isEmpty { return false }
  if let s = v as? _ApxShapeView { return s.contains(p) }
  if v.subviews.isEmpty { return !(v is _ApxBox) && v.bounds.contains(p) }
  return v.layer.backgroundColor.map { $0.alpha > 0 } == true && v.bounds.contains(p) || v.subviews.contains { _apxDraws($0, at: v.convert(p, to: $0)) }
}
/// `contentShape`: the area that takes touches, whatever is drawn.
final class _ApxShapeView: _ApxBox {
  var path: (CGRect) -> CGPath = { CGPath(rect: $0, transform: nil) }, isEvenOdd = false
  func contains(_ p: CGPoint) -> Bool { path(bounds).contains(p, using: isEvenOdd ? .evenOdd : .winding, transform: .identity) }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if isHidden || alpha < 0.01 || !isUserInteractionEnabled || !contains(point) { return nil }
    return super.hitTest(point, with: event) ?? self
  }
}
/// The view that a gesture belongs to.
final class _ApxTouchView: _ApxBox {
  var subviewsTakePart = true
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if isHidden || alpha < 0.01 || !isUserInteractionEnabled { return nil }
    let deeper = super.hitTest(point, with: event)
    if deeper != nil { return subviewsTakePart ? deeper : self }
    return subviews.contains { _apxDraws($0, at: convert(point, to: $0)) } ? self : nil
  }
}

enum _ApxRank { case normal, high, simultaneous }
protocol _ApxAnyMachine: AnyObject {
  var stage: _ApxStage { get }
  var isTentative: Bool { get }
  var due: Double? { get }
  var taps: Int { get }
  var isByMovement: Bool { get }
  var isDone: Bool { get }
  func feed(_ f: _ApxFingers)
  func reset()
}
extension _ApxMachine: _ApxAnyMachine {}

final class _ApxRecognizer: UIGestureRecognizer {
  weak var node: _ApxNode?
  var machine: (any _ApxAnyMachine)?, rank = _ApxRank.normal
  private var fingers: [_ApxFinger] = [], timer: OpaquePointer?, says: [() -> Void] = [], isAllowed = false, asked = false, endsLater = false
  init() { super.init(target: nil, action: nil); addTarget(self, action: #selector(allowed)) }
  deinit { stopTimer() }
  private func stopTimer() { if timer != nil { touchTimerStop(&timer) } }

  func say(_ tentative: Bool, _ f: @escaping () -> Void) { if tentative || isAllowed { f() } else { says.append(f) } }
  /// The kit's word: nobody else wants the touches.
  @objc private func allowed() {
    guard state == .began || state == .ended || state == .changed else { return }
    isAllowed = true
    let all = says
    says = []
    for f in all { f() }
    if endsLater && state != .ended { endsLater = false; state = .ended }
  }
  private func feed() {
    guard let m = machine else { state = .failed; return }
    stopTimer()
    // The kit's timer can be a millisecond early; what was asked for then is due.
    let now = touchNow(), time = m.due.map { $0 > now && $0 - now < 0.002 ? $0 : now } ?? now
    m.feed(_ApxFingers(fingers, time) { [weak self] p, s in self?.place(p, s) ?? p })
    for i in fingers.indices { fingers[i].isNew = false }
    fingers.removeAll { $0.isUp }
    switch m.stage {
    case .failed: state = isAllowed ? .cancelled : .failed
    case .ended:
      if isAllowed || !asked { asked = true; state = .ended } else { endsLater = true }
    case .active where !m.isTentative: if !asked { asked = true; state = .began } else if isAllowed { state = .changed }
    default: break
    }
    if !m.isDone, let due = m.due {
      timer = touchTimerStart(max(0, due - touchNow())) { [weak self] in self?.timer = nil; self?.feed() }
    }
  }
  private func place(_ p: CGPoint, _ s: CoordinateSpace) -> CGPoint {
    switch s {
    case .local: return view?.convert(p, from: nil) ?? p
    case .global: return p
    case .named(let n):                                // UNDOCUMENTED: a space that is not there is the window, as for a GeometryProxy
      guard let o = node?.originInWindow(of: n) else { return p }
      return CGPoint(x: p.x - o.x, y: p.y - o.y)
    }
  }
  private func take(_ touches: Set<UITouch>, isNew: Bool = false, isUp: Bool = false) {
    for t in touches {
      let id = ObjectIdentifier(t), at = t.location(in: nil)
      if let i = fingers.firstIndex(where: { $0.id == id }) { fingers[i].at = at; fingers[i].isUp = isUp } else if isNew { fingers.append(_ApxFinger(id: id, down: at, at: at, isNew: true)) }
    }
    feed()
  }
  /// A control between the touch and this view is what the user means by a tap. `tap` on a container of buttons is for what is between them.
  private func isForControl(_ t: UITouch) -> Bool {
    var v = t.view
    while let x = v, x !== view { if let c = x as? UIControl, c.isEnabled { return true }; v = x.superview }
    return false
  }
  override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
    if fingers.isEmpty, rank == .normal, (machine?.taps ?? 0) > 0, touches.contains(where: isForControl) { state = .failed; return }
    take(touches, isNew: true)
  }
  override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) { take(touches) }
  override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { take(touches, isUp: true) }
  override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { state = isAllowed ? .cancelled : .failed }
  /// Asked by the runner's kit while no finger is down: whether another tap can come.
  @objc func _apxBetweenTouches() -> Bool { state == .possible && fingers.isEmpty && machine?.stage == .possible && machine?.due != nil }
  /// For the runner's `nodes`: what can be tapped.
  @objc func _apxIsTap() -> Bool { (machine?.taps ?? 0) > 0 }
  override func reset() {
    super.reset()
    stopTimer(); fingers = []; says = []; isAllowed = false; asked = false; endsLater = false
    machine?.reset()
  }

  // MARK: Beside others. A gesture of a view inside comes before one of a view around it, unless that has priority.

  private func isInside(_ o: UIGestureRecognizer) -> Bool { guard let a = view, let b = o.view, a !== b else { return false }; return a.isDescendant(of: b) }
  private func isInside(_ o: UIGestureRecognizer, of v: UIView?) -> Bool { guard let v, let i = o.view else { return false }; return i.isDescendant(of: v) }
  override func canPrevent(_ o: UIGestureRecognizer) -> Bool { rank != .simultaneous && (o as? _ApxRecognizer)?.rank != .simultaneous }
  override func canBePrevented(by o: UIGestureRecognizer) -> Bool { rank != .simultaneous }
  override func shouldRequireFailure(of o: UIGestureRecognizer) -> Bool {
    // UNDOCUMENTED: a scroll view inside scrolls, and what is no scrolling is for the gesture around it. A finger that rests is nothing to wait for: a long press
    // is due while the scroll view could still scroll. Asked when the gesture has recognized something.
    if rank == .normal, machine?.isByMovement == true, let s = o.view as? UIScrollView, s.panGestureRecognizer === o, s !== view, isInside(o, of: view) { return true }
    guard let o = o as? _ApxRecognizer, rank != .simultaneous, o.rank != .simultaneous else { return false }
    if o.rank == .high && isInside(o) { return true }
    // One tap waits for the second of a double tap within: only then is it one.
    return rank == .normal && o.isInside(self) && (machine?.taps ?? 0) > 0 && (o.machine?.taps ?? 0) > (machine?.taps ?? 0)
  }
}

final class _ApxGestureWrapper: _ApxWrapper {
  let ui = _ApxTouchView(), recognizer = _ApxRecognizer()
  override init(_ e: _ApxNode, _ cx: _ApxContext) { super.init(e, cx); ui.addGestureRecognizer(recognizer) }
  override var view: _ApxView? { ui }
  override func end() { if isAlive { recognizer.isEnabled = false; ui.removeGestureRecognizer(recognizer) }; super.end() }
  func set<G: Gesture>(_ g: G, _ rank: _ApxRank, _ mask: GestureMask) {
    let r = recognizer, m = G._apxGesture(g, r.machine, self, 0)
    if m !== r.machine {
      m.link { [weak r] t, f in r?.say(t, f) }
      if r.state != .possible { r.isEnabled = false }
      r.machine = m; r.node = self
    }
    r.rank = rank; r.cancelsTouchesInView = rank != .simultaneous; r.delaysTouchesEnded = rank != .simultaneous
    r.isEnabled = mask.contains(.gesture) && context.environment.isEnabled
    ui.subviewsTakePart = mask.contains(.subviews)
  }
}
public struct _ApxGestureModifier<G: Gesture>: ViewModifier {
  public typealias Body = Never
  var gesture: G, rank: _ApxRank, mask: GestureMask
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxGestureWrapper>.make(m, c, old, cx, new: { _ApxGestureWrapper($0, $1) }, tune: { w, m in w.set(m.gesture, m.rank, m.mask) })
  }
}
extension View {
  nonisolated public func gesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View { modifier(_ApxGestureModifier(gesture: gesture, rank: .normal, mask: mask)) }
  nonisolated public func highPriorityGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View { modifier(_ApxGestureModifier(gesture: gesture, rank: .high, mask: mask)) }
  nonisolated public func simultaneousGesture<T: Gesture>(_ gesture: T, including mask: GestureMask = .all) -> some View { modifier(_ApxGestureModifier(gesture: gesture, rank: .simultaneous, mask: mask)) }
  nonisolated public func gesture<T: Gesture>(_ gesture: T, isEnabled: Bool) -> some View { self.gesture(gesture, including: isEnabled ? .all : .subviews) }
  nonisolated public func highPriorityGesture<T: Gesture>(_ gesture: T, isEnabled: Bool) -> some View { highPriorityGesture(gesture, including: isEnabled ? .all : .subviews) }
  nonisolated public func simultaneousGesture<T: Gesture>(_ gesture: T, isEnabled: Bool) -> some View { simultaneousGesture(gesture, including: isEnabled ? .all : .subviews) }
  nonisolated public func onTapGesture(count: Int = 1, perform action: @escaping () -> Void) -> some View { gesture(TapGesture(count: count).onEnded { action() }) }
  nonisolated public func onTapGesture(count: Int = 1, coordinateSpace: some CoordinateSpaceProtocol = .local, perform action: @escaping (CGPoint) -> Void) -> some View {
    gesture(SpatialTapGesture(count: count, coordinateSpace: coordinateSpace).onEnded { action($0.location) })
  }
  nonisolated public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, perform action: @escaping () -> Void, onPressingChanged: ((Bool) -> Void)? = nil) -> some View {
    modifier(_ApxPressModifier(minimumDuration: minimumDuration, maximumDistance: maximumDistance, pressing: onPressingChanged, action: action))
  }
  @_disfavoredOverload nonisolated public func onLongPressGesture(minimumDuration: Double = 0.5, maximumDistance: CGFloat = 10, pressing: ((Bool) -> Void)? = nil, perform action: @escaping () -> Void) -> some View {
    modifier(_ApxPressModifier(minimumDuration: minimumDuration, maximumDistance: maximumDistance, pressing: pressing, action: action))
  }
}
struct _ApxPressModifier: ViewModifier {
  var minimumDuration: Double, maximumDistance: CGFloat, pressing: ((Bool) -> Void)?, action: () -> Void
  @GestureState private var isPressing = false
  func body(content: Content) -> some View {
    content.gesture(LongPressGesture(minimumDuration: minimumDuration, maximumDistance: maximumDistance).updating($isPressing) { v, s, _ in s = v }.onEnded { _ in action() })
      .onChange(of: isPressing) { _, on in pressing?(on) }
  }
}

// MARK: What takes touches at all

@frozen public struct _AllowsHitTestingModifier: ViewModifier {                  // LAYOUT: probed
  public typealias Body = Never
  public var allowsHitTesting: Bool
  @inlinable public init(allowsHitTesting: Bool) { self.allowsHitTesting = allowsHitTesting }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxBoxWrapper>.make(m, c, old, cx, new: { _ApxBoxWrapper($0, $1) }, tune: { w, m in w.ui.isUserInteractionEnabled = m.allowsHitTesting })
  }
}
public struct ContentShapeKinds: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let interaction = ContentShapeKinds(rawValue: 1), dragPreview = ContentShapeKinds(rawValue: 2), contextMenuPreview = ContentShapeKinds(rawValue: 4)
  public static let hoverEffect = ContentShapeKinds(rawValue: 8), accessibility = ContentShapeKinds(rawValue: 16)
}
final class _ApxShapeWrapper: _ApxWrapper {
  let ui = _ApxShapeView()
  override var view: _ApxView? { ui }
}
@frozen public struct _ContentShapeModifier<ContentShape: Shape>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var shape: ContentShape
  public var eoFill: Bool
  @inlinable public init(shape: ContentShape, eoFill: Bool = false) { self.shape = shape; self.eoFill = eoFill }
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxShapeWrapper>.make(m, c, old, cx, new: { _ApxShapeWrapper($0, $1) }, tune: { w, m in
      w.ui.path = { m.shape.path(in: $0).cgPath }; w.ui.isEvenOdd = m.eoFill
    })
  }
}
/// UNDOCUMENTED: the other kinds have no part in what can be seen here: there are no previews of menus and drags, and no pointer.
@frozen public struct _ContentShapeKindModifier<ContentShape: Shape>: ViewModifier { // LAYOUT: probed
  public typealias Body = Never
  public var shape: ContentShape
  public var eoFill: Bool
  public var kind: ContentShapeKinds
  public static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if m.kind.contains(.interaction) { return _ContentShapeModifier._apxNode(_ContentShapeModifier(shape: m.shape, eoFill: m.eoFill), c, old, cx) }
    return C._apxNode(c, old, cx)
  }
}
extension View {
  @inlinable nonisolated public func contentShape<S: Shape>(_ shape: S, eoFill: Bool = false) -> some View { modifier(_ContentShapeModifier(shape: shape, eoFill: eoFill)) }
  nonisolated public func contentShape<S: Shape>(_ kind: ContentShapeKinds, _ shape: S, eoFill: Bool = false) -> some View { modifier(_ContentShapeKindModifier(shape: shape, eoFill: eoFill, kind: kind)) }
  @inlinable nonisolated public func allowsHitTesting(_ enabled: Bool) -> some View { modifier(_AllowsHitTestingModifier(allowsHitTesting: enabled)) }
}

// MARK: A recognizer of the app's

public struct UIGestureRecognizerRepresentableCoordinateSpaceConverter {
  /// The coordinator gets the converter first, and the recognizer is made with the coordinator.
  final class Box { weak var recognizer: UIGestureRecognizer?, node: _ApxNode? }
  let box = Box()
  private var recognizer: UIGestureRecognizer? { box.recognizer }
  private func to(_ p: CGPoint, _ s: CoordinateSpace, from v: UIView?, isGlobal: Bool = false) -> CGPoint {
    if isGlobal, s == .local { return recognizer?.view?.convert(p, from: nil) ?? p }
    if case .named(let n) = s {                        // UNDOCUMENTED: a space that is not there is the window
      let p = v?.convert(p, to: nil) ?? p
      return box.node?.originInWindow(of: n).map { CGPoint(x: p.x - $0.x, y: p.y - $0.y) } ?? p
    }
    return s == .global ? v?.convert(p, to: nil) ?? p : v?.convert(p, to: recognizer?.view) ?? p
  }
  public func location(in space: some CoordinateSpaceProtocol) -> CGPoint { to(recognizer?.location(in: recognizer?.view) ?? .zero, space.coordinateSpace, from: recognizer?.view) }
  public var localLocation: CGPoint { location(in: .local) }
  public var localTranslation: CGPoint? { (recognizer as? UIPanGestureRecognizer)?.translation(in: recognizer?.view) }
  public var localVelocity: CGPoint? { (recognizer as? UIPanGestureRecognizer)?.velocity(in: recognizer?.view) }
  public func translation(in space: some CoordinateSpaceProtocol) -> CGPoint? { (recognizer as? UIPanGestureRecognizer)?.translation(in: space.coordinateSpace == .global ? nil : recognizer?.view) }
  public func velocity(in space: some CoordinateSpaceProtocol) -> CGPoint? { (recognizer as? UIPanGestureRecognizer)?.velocity(in: space.coordinateSpace == .global ? nil : recognizer?.view) }
  public func convert(globalPoint: CGPoint, to space: some CoordinateSpaceProtocol = .local) -> CGPoint { to(globalPoint, space.coordinateSpace, from: nil, isGlobal: true) }
  public func convert(localPoint: CGPoint, to space: some CoordinateSpaceProtocol = .local) -> CGPoint { to(localPoint, space.coordinateSpace, from: recognizer?.view) }
}
@MainActor @preconcurrency public protocol UIGestureRecognizerRepresentable {
  associatedtype UIGestureRecognizerType: UIGestureRecognizer
  associatedtype Coordinator = Void
  typealias Context = UIGestureRecognizerRepresentableContext<Self>
  typealias CoordinateSpaceConverter = UIGestureRecognizerRepresentableCoordinateSpaceConverter
  func makeUIGestureRecognizer(context: Context) -> UIGestureRecognizerType
  func handleUIGestureRecognizerAction(_ recognizer: UIGestureRecognizerType, context: Context)
  func updateUIGestureRecognizer(_ recognizer: UIGestureRecognizerType, context: Context)
  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator
}
extension UIGestureRecognizerRepresentable where Coordinator == Void { public func makeCoordinator(converter: CoordinateSpaceConverter) {} }
extension UIGestureRecognizerRepresentable {
  public func handleUIGestureRecognizerAction(_ recognizer: UIGestureRecognizerType, context: Context) {}
  public func updateUIGestureRecognizer(_ recognizer: UIGestureRecognizerType, context: Context) {}
}
public struct UIGestureRecognizerRepresentableContext<Representable: UIGestureRecognizerRepresentable> {
  public let coordinator: Representable.Coordinator
  public let converter: UIGestureRecognizerRepresentableCoordinateSpaceConverter
}
final class _ApxKitGestureWrapper<R: UIGestureRecognizerRepresentable>: _ApxWrapper {
  let ui = _ApxTouchView()
  private var value: R?, coordinator: R.Coordinator?, recognizer: R.UIGestureRecognizerType?, target: Target?
  private final class Target: NSObject { var run: () -> Void = {}; @objc func fire() { run() } }
  override var view: _ApxView? { ui }
  private let converter = UIGestureRecognizerRepresentableCoordinateSpaceConverter()
  private var cx: R.Context { .init(coordinator: coordinator!, converter: converter) }
  func set(_ r: R) {
    MainActor.assumeIsolated {
      var r = r
      _apxTracking(self) {
        asWritten = r
        _apxAttachProperties(of: &r, self)
        value = r
        if recognizer == nil {
          coordinator = r.makeCoordinator(converter: converter)
          let g = r.makeUIGestureRecognizer(context: cx), t = Target()
          recognizer = g; target = t; converter.box.recognizer = g; converter.box.node = self
          t.run = { [weak self] in MainActor.assumeIsolated { if let self, let v = self.value, let g = self.recognizer { v.handleUIGestureRecognizerAction(g, context: self.cx) } } }
          g.addTarget(t, action: #selector(Target.fire)); ui.addGestureRecognizer(g)
        }
        r.updateUIGestureRecognizer(recognizer!, context: cx)
      }
    }
  }
  /// As the modifier has it, without what is attached to `value`.
  private var asWritten: R?
  override func update() { if let asWritten { set(asWritten) } }
  override func end() { if isAlive, let g = recognizer { ui.removeGestureRecognizer(g) }; super.end() }
}
struct _ApxKitGestureModifier<R: UIGestureRecognizerRepresentable>: ViewModifier {
  typealias Body = Never
  var gesture: R
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    _ApxEachNode<Self, _ApxKitGestureWrapper<R>>.make(m, c, old, cx, new: { _ApxKitGestureWrapper($0, $1) }, tune: { w, m in w.set(m.gesture) })
  }
}
extension View { nonisolated public func gesture<R: UIGestureRecognizerRepresentable>(_ representable: R) -> some View { modifier(_ApxKitGestureModifier(gesture: representable)) } }
#endif
