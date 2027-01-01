// The scroll view under a ScrollView or List: the kit's, or in the native tests a record that is moved by hand.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit

@_silgen_name("apx_vc_visible_top") private func visibleTop(_ s: UIScrollView) -> Double
final class _ApxScrollBox: UIScrollView, UIScrollViewDelegate {
  var moved: () -> Void = {}, changed: (ScrollPhase) -> Void = { _ in }, target: (CGPoint, CGPoint) -> CGPoint = { t, _ in t }, rested: () -> Void = {}, insetsChanged: () -> Void = {}, barsMoved: () -> Void = {}
  private var refresh: (() async -> Void)?, isRightToLeft = false
  init() {
    super.init(frame: .zero)
    delegate = self
    contentInsetAdjustmentBehavior = .always
    backgroundColor = nil
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }
  /// A drag may begin on a button; a slider keeps its own.
  override func touchesShouldCancel(in v: UIView) -> Bool { !(v is UISlider) }

  func show(vertical: Bool, horizontal: Bool) {
    if showsVerticalScrollIndicator != vertical { showsVerticalScrollIndicator = vertical }
    if showsHorizontalScrollIndicator != horizontal { showsHorizontalScrollIndicator = horizontal }
  }
  var edged: [Edge: _ApxScrollEdge] = [:]
  var canScroll: Bool { get { isScrollEnabled } set { if isScrollEnabled != newValue { isScrollEnabled = newValue } } }
  var isClipped: Bool { get { clipsToBounds } set { if clipsToBounds != newValue { clipsToBounds = newValue } } }
  func bounces(vertical: Bool, horizontal: Bool) {
    if alwaysBounceVertical != vertical { alwaysBounceVertical = vertical }
    if alwaysBounceHorizontal != horizontal { alwaysBounceHorizontal = horizontal }
  }
  func dismissesKeyboard(_ m: ScrollDismissesKeyboardMode) {
    switch m {
    case .immediately: keyboardDismissMode = .onDrag
    case .interactively: keyboardDismissMode = .interactive
    case .never: keyboardDismissMode = .none
    // UNDOCUMENTED "depending on the surrounding context": what a UIScrollView does by itself.
    default: keyboardDismissMode = .none
    }
  }
  private func edges(_ e: EdgeInsets, _ mirrored: Bool) -> UIEdgeInsets { UIEdgeInsets(top: e.top, left: mirrored ? e.trailing : e.leading, bottom: e.bottom, right: mirrored ? e.leading : e.trailing) }
  func setMargins(_ m: _ApxScrollMargins, mirrored: Bool) {
    isRightToLeft = mirrored
    if isRefreshing { return }                                 // the room for the spinner is in the inset now
    let c = edges(m.content, mirrored), b = edges(m.indicators, mirrored)
    if contentInset != c {
      let was = adjustedContentInset, o = contentOffset
      contentInset = c
      if o.y <= -was.top + 0.5 && o.x <= -was.left + 0.5 && !isDragging { contentOffset = CGPoint(x: -adjustedContentInset.left, y: -adjustedContentInset.top) }
      else if c.bottom < was.bottom, !isDragging {              // the keyboard went: no more room below the content than there is
        let i = adjustedContentInset, end = max(-i.top, contentSize.height + i.bottom - bounds.height)
        if contentOffset.y > end { contentOffset.y = end }
      }
    }
    if verticalScrollIndicatorInsets != b { verticalScrollIndicatorInsets = b; horizontalScrollIndicatorInsets = b }
  }
  func setContentSize(_ s: CGSize) { if contentSize != s { contentSize = s } }
  var insets: EdgeInsets {
    let i = adjustedContentInset
    return EdgeInsets(top: i.top, leading: isRightToLeft ? i.right : i.left, bottom: i.bottom, trailing: isRightToLeft ? i.left : i.right)
  }
  var offset: CGPoint { contentOffset }
  /// What the bars cover now: less than the inset while a large title is folded in.
  var barred: CGFloat { visibleTop(self) }
  private var wasBarred: CGFloat = 0
  override func layoutSubviews() {
    super.layoutSubviews()
    let b = barred
    if b != wasBarred { wasBarred = b; barsMoved() }
  }
  func jump(to p: CGPoint) { if contentOffset != p { contentOffset = p } }
  /// The content has grown by as much, or will have in a moment: a scroll that is still going on must not turn back at the old end.
  func shift(_ d: CGPoint) {
    let z = contentSize
    if d.x > 0 || d.y > 0 { contentSize = CGSize(width: z.width + max(0, d.x), height: z.height + max(0, d.y)) }
    contentOffset = CGPoint(x: contentOffset.x + d.x, y: contentOffset.y + d.y)
  }
  func flash() { flashScrollIndicators() }
  func halt() { if isDecelerating { setContentOffset(contentOffset, animated: false); changed(.idle) } }
  func scroll(to p: CGPoint) {
    if contentOffset == p { return }
    changed(.animating); setContentOffset(p, animated: true)
  }

  // MARK: Pull to refresh

  private var isRefreshing: Bool { refreshControl?.isRefreshing ?? false }
  func setRefresh(_ f: (() async -> Void)?) {
    refresh = f
    if (f != nil) == (refreshControl != nil) { return }
    if f == nil { refreshControl = nil; return }
    let c = UIRefreshControl()
    c.addTarget(self, action: #selector(pulled), for: .valueChanged)
    refreshControl = c
  }
  @objc private func pulled() {
    guard let refresh else { return }
    Task { @MainActor [weak self] in
      await refresh()
      self?.refreshControl?.endRefreshing()
    }
  }

  // MARK: The delegate

  func scrollViewDidScroll(_ s: UIScrollView) { moved() }
  func scrollViewDidChangeAdjustedContentInset(_ s: UIScrollView) { insetsChanged() }
  func scrollViewWillBeginDragging(_ s: UIScrollView) { changed(.interacting) }
  func scrollViewWillEndDragging(_ s: UIScrollView, withVelocity v: CGPoint, targetContentOffset t: UnsafeMutablePointer<CGPoint>) { t.pointee = target(t.pointee, v) }
  func scrollViewDidEndDragging(_ s: UIScrollView, willDecelerate more: Bool) { changed(more ? .decelerating : .idle); if !more { rested() } }
  func scrollViewDidEndDecelerating(_ s: UIScrollView) { changed(.idle); rested() }
  func scrollViewDidEndScrollingAnimation(_ s: UIScrollView) { changed(.idle); rested() }
}
#else
public struct CGVector: Equatable { public var dx: CGFloat = 0, dy: CGFloat = 0; public static let zero = CGVector() }
final class _ApxScrollBox: _ApxView {
  var moved: () -> Void = {}, changed: (ScrollPhase) -> Void = { _ in }, target: (CGPoint, CGPoint) -> CGPoint = { t, _ in t }, rested: () -> Void = {}, insetsChanged: () -> Void = {}, barsMoved: () -> Void = {}
  var canScroll = true, isClipped = true, contentSize = CGSize.zero, insets = EdgeInsets(), offset = CGPoint.zero, refresh: (() async -> Void)?
  var edged: [Edge: _ApxScrollEdge] = [:]
  func apply(edges: [Edge: _ApxScrollEdge], _ d: LayoutDirection) {}
  func show(vertical: Bool, horizontal: Bool) {}
  func bounces(vertical: Bool, horizontal: Bool) {}
  func dismissesKeyboard(_ m: ScrollDismissesKeyboardMode) {}
  func setMargins(_ m: _ApxScrollMargins, mirrored: Bool) {
    let was = insets; insets = m.content
    if was != insets { offset = CGPoint(x: offset.x + was.leading - insets.leading, y: offset.y + was.top - insets.top) }
  }
  func setContentSize(_ s: CGSize) { contentSize = s }
  func setRefresh(_ f: (() async -> Void)?) { refresh = f }
  func jump(to p: CGPoint) { if p != offset { offset = p; moved() } }
  func shift(_ d: CGPoint) { offset = CGPoint(x: offset.x + d.x, y: offset.y + d.y); moved() }
  func flash() {}
  func halt() {}
  var barred: CGFloat { insets.top }
  /// Without the kit's animation it is there at once, unless a test stops it on its way.
  nonisolated(unsafe) static var stops = false
  func scroll(to p: CGPoint) {
    changed(.animating)
    if Self.stops { jump(to: CGPoint(x: (offset.x + p.x) / 2, y: (offset.y + p.y) / 2)); return }
    jump(to: p); changed(.idle); rested()
  }
}
extension _ApxTestWindow {
  /// Animated scrolls come half the way, and stay there until `drag`.
  public static var scrollsStop: Bool { get { _ApxScrollBox.stops } set { _ApxScrollBox.stops = newValue } }
  /// A finger moves the content of the first scroll view, and lets go.
  public func drag(_ by: CGFloat) {
    func find(_ v: _ApxView) -> _ApxScrollBox? { v as? _ApxScrollBox ?? v.subviews.lazy.compactMap(find).first }
    guard let b = find(v) else { return }
    b.changed(.interacting); b.jump(to: CGPoint(x: b.offset.x, y: b.offset.y - by)); b.changed(.idle); b.rested(); turn()
  }
}
#endif
