// The runner's UIKit as the kernel's world.
#if canImport(UIKit)
import CoreGraphics
import Darwin
import Foundation
import UIKit

public typealias _ApxView = UIView
extension UIView {
  /// Where the zero of its own coordinates is in those of the view above: a scroll view moves it.
  var zero: CGPoint { let b = bounds, f = transform.isIdentity ? frame.origin : CGPoint(x: center.x - b.width / 2, y: center.y - b.height / 2); return CGPoint(x: f.x - b.origin.x, y: f.y - b.origin.y) }
}

// The runner's own functions, which are C: nothing but pointers, so Swift's calling convention is the same.
@_silgen_name("ApxCABeforeCommit") private func beforeCommit(_ f: @convention(c) (UnsafeMutableRawPointer?) -> Void, _ context: UnsafeMutableRawPointer?)
@_silgen_name("apx_main_async") private func mainAsync(_ f: @convention(c) (UnsafeMutableRawPointer?) -> Void, _ context: UnsafeMutableRawPointer?)
@_silgen_name("apx_gap") private func gap(_ what: UnsafePointer<CChar>)

@_silgen_name("apx_count") private func count(_ what: Int32)
func _apxCount(_ w: _ApxCounted) { count(w.rawValue) }

private final class Work { let run: () -> Void; init(_ f: @escaping () -> Void) { run = f } }
private func call(_ p: UnsafeMutableRawPointer?) { Unmanaged<Work>.fromOpaque(p!).takeRetainedValue().run() }

@_silgen_name("ApxViewSetDirection") private func setDirection(_ v: UIView, _ d: Int)
@_silgen_name("ApxViewPassSafeArea") private func passSafeArea(_ v: UIView)
/// What is in this view reaches out of it under the bars, and has the safe area that it would have without the view.
func _apxPassSafeArea(_ v: UIView) { passSafeArea(v) }
func _apxTurn(_ v: UIView, _ d: LayoutDirection) { setDirection(v, d == .rightToLeft ? 1 : 0) }
func _apxIsMain() -> Bool { pthread_main_np() != 0 }
func _apxOnMain(_ f: @escaping () -> Void) { mainAsync(call, Unmanaged.passRetained(Work(f)).toOpaque()) }
func _apxGapSink(_ s: String) { gap(s) }
/// A line of the runner's log.
func _apxNote(_ s: String) { fputs("[apksim] \(s)\n", stderr) }

final class _ApxUIKit: _ApxHostPlatform {
  static let shared = _ApxUIKit()
  /// Ahead of the kit's next commit, so that the layout, the display and the start of animations of a change are one frame, a touch
  /// that comes before it finds the screen changed, and `settle`, which waits for a scheduled commit, waits for this as well.
  func schedule(_ f: @escaping () -> Void) { beforeCommit(call, Unmanaged.passRetained(Work(f)).toOpaque()) }

  func setSubviews(_ v: UIView, from old: [UIView], to new: [UIView]) {
    let keep = Set(new.map(ObjectIdentifier.init))
    for s in old where !keep.contains(ObjectIdentifier(s)) && s.superview === v { s.removeFromSuperview() }
    // Views that the app put into a hosting view itself stay, in front of ours. A view that is in its place is not touched:
    // to be put in again would end its touches and animations.
    var there = v.subviews
    for (i, w) in new.enumerated() {
      if i < there.count && there[i] === w { continue }
      if i >= there.count && w.superview !== v { v.addSubview(w); there.append(w); continue }
      v.insertSubview(w, at: numericCast(i)); there = v.subviews
    }
  }
  func inWindow(_ v: UIView, _ r: CGRect) -> CGRect { v.window == nil ? r : v.convert(r, to: nil) }
  func still(_ body: () -> Void) { withoutActuallyEscaping(body) { b in UIView.performWithoutAnimation { b() } } }
}
/// The kit's display link, which runs on the runner's clock: a frame of ours is in the picture that is made for it.
/// `settle` does not wait for what `f` changes: a frame of something that has no end.
func _apxEndlessly(_ f: () -> Void) { changeEndlessly(1); f(); changeEndlessly(-1) }
@_silgen_name("ApxCAEndless") private func changeEndlessly(_ by: Int32)
private final class Frames: NSObject {
  static let shared = Frames()
  private var link: CADisplayLink?, finite = false
  func run(_ on: Bool, _ finite: Bool) {
    guard on else { link?.invalidate(); link = nil; return }
    if link == nil { link = CADisplayLink(target: self, selector: #selector(frame)); link!.add(to: .main, forMode: .common); self.finite = false }
    // `settle` waits for a link that says of itself that it comes to an end.
    if finite != self.finite { self.finite = finite; link!.setValue(finite, forKey: "apxFinite") }
  }
  @objc private func frame(_ l: CADisplayLink) { if finite { _ApxAnimator.shared.tick(l.timestamp) } else { _apxEndlessly { _ApxAnimator.shared.tick(l.timestamp) } } }
}
/// One call, in `s` seconds, unless what is returned is let go before.
func _apxTimer(_ s: Double, _ f: @escaping () -> Void) -> AnyObject { Alarm(s, f) }
private final class Alarm {
  private var timer: Timer?
  init(_ s: Double, _ f: @escaping () -> Void) { timer = Timer(timeInterval: s, repeats: false) { _ in f() }; RunLoop.main.add(timer!, forMode: .common) }
  deinit { timer?.invalidate() }
}
func _apxFrames(_ on: Bool, _ finite: Bool) { Frames.shared.run(on, finite) }

/// Not seen itself, and no obstacle for a touch: what is in it takes those that hit it, also outside of its bounds.
class _ApxBox: UIView {
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    if isHidden || alpha < 0.01 || !isUserInteractionEnabled { return nil }
    for v in subviews.reversed() { if let h = v.hitTest(convert(point, to: v), with: event) { return h } }
    return nil
  }
  /// Where a box of that size is in the window when nothing moves it.
  func seat(_ s: CGSize) -> CGRect? { superview.map { $0.convert(CGRect(origin: .zero, size: s), to: nil) } }
  func show(_ r: CGRect, opacity o: Double, scale s: Double, anchor: UnitPoint) {
    let a = CGPoint(x: (anchor.x - 0.5) * r.width * CGFloat(1 - s), y: (anchor.y - 0.5) * r.height * CGFloat(1 - s))
    bounds.size = r.size; center = CGPoint(x: r.midX + a.x, y: r.midY + a.y); alpha = CGFloat(o)
    transform = s == 1 ? .identity : CGAffineTransform(scaleX: CGFloat(s), y: CGFloat(s))
  }
}
final class _ApxLabel: _ApxLeaf<UILabel> {
  init(_ cx: _ApxContext) { super.init(_ApxTextLabel(), cx) }
  /// In one line, once it has been asked: most of what a stack proposes is wider.
  private var whole: CGSize?
  override var sizeIsFixed: Bool { true }
  func changed() { whole = nil; sizeChanged() }
  override func measure(_ p: ProposedViewSize) -> CGSize { (ui as! _ApxTextLabel).drawing?.size(p, TextProxy { [weak self] in self?.usual($0) ?? .zero }) ?? usual(p) }
  private func usual(_ p: ProposedViewSize) -> CGSize {
    if let whole, (p.width ?? .infinity) >= whole.width, (p.height ?? .infinity) >= whole.height { return whole }
    let most: CGFloat = 1e5, s = ui.sizeThatFits(CGSize(width: min(p.width ?? most, most), height: min(p.height ?? most, most)))
    if p.width ?? most >= most && p.height ?? most >= most { whole = s }
    return CGSize(width: min(s.width, p.width ?? most), height: s.height)
  }
  /// The lines of a text stand by its font; a view that has none stands on its lower edge.
  override func guide(_ k: _ApxGuide, _ d: ViewDimensions) -> CGFloat? {
    guard case .vertical(let id) = k, let f = ui.font else { return nil }
    if id == VerticalAlignment.FirstBaseline.self { return f.ascender + (ui as! _ApxTextLabel).rise }
    return id == VerticalAlignment.LastBaseline.self ? d.height + f.descender : nil
  }
}
/// Takes the touches of all that is in it.
final class _ApxButtonView: UIControl {
  var pressed: () -> Void = {}, highlight: (Bool) -> Void = { _ in }
  /// Whether a drag that waits over it presses it.
  var isSpring: () -> Bool = { false }
  init() { super.init(frame: .zero); addTarget(self, action: #selector(fire), for: .touchUpInside) }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  @objc private func fire() { pressed() }
  override var isHighlighted: Bool { didSet { if isHighlighted != oldValue { highlight(isHighlighted) } } }
  override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
    let v = super.hitTest(point, with: event)
    return v == nil || v is UIControl ? v : self
  }
}
final class _ApxControl: _ApxPressable {
  init(_ cx: _ApxContext) {
    super.init(_ApxButtonView(), cx)
    let b = ui as! _ApxButtonView
    b.pressed = { [weak self] in self?.press() }
    b.highlight = { [weak self] in self?.isPressed = $0 }
    b.isSpring = { [weak self] in self?.context.environment.springLoadingBehavior == .enabled }
  }
  override func enable(_ on: Bool) { (ui as! UIControl).isEnabled = on }
}
#endif
