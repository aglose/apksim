// SwiftUI in UIKit: a hosting view, and the controller that apps make and subclass.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// Where the keyboard is, with what stands on it. The views that make room for it are told of each change.
final class _ApxKeyboard {
  nonisolated(unsafe) static let shared = _ApxKeyboard()
  private(set) var frame = CGRect.null
  private let views = NSHashTable<UIView>.weakObjects()
  private init() {
    let c = NotificationCenter.default
    func on(_ n: Notification.Name, _ f: @escaping (CGRect) -> CGRect) {
      c.addObserver(forName: n, object: nil, queue: nil) { [weak self] m in
        self?.moved(f((m.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? .null))
      }
    }
    on(UIResponder.keyboardWillShowNotification) { $0 }
    on(UIResponder.keyboardWillHideNotification) { _ in .null }
  }
  func add(_ v: UIView & _ApxAvoidsKeyboard) { views.add(v) }
  private func moved(_ r: CGRect) {
    if r == frame { return }
    frame = r
    for v in views.allObjects { (v as! _ApxAvoidsKeyboard).keyboardMoved() }
  }
}
protocol _ApxAvoidsKeyboard: AnyObject { func keyboardMoved() }

open class _UIHostingView<Content: View>: UIView, _ApxAvoidsKeyboard {
  var _rootView: Content
  private(set) var host: _ApxHost!
  private var shown: (CGSize, UIEdgeInsets, CGFloat)?
  /// What a scene, a row or a page gives to its content.
  var given = EnvironmentValues() { didSet { shownEnvironment = nil; giveDirection() } }
  /// A page has the direction that the app set around where it was opened, also as a trait: a sheet stands in no view of ours that has it.
  private func giveDirection() { if _apxHasDirections && given.isOfPage { _apxTurn(self, given.layoutDirection) } }
  private var shownEnvironment: EnvironmentValues?
  var keepsToSafeArea = true { didSet { if keepsToSafeArea != oldValue { shown = nil; setNeedsLayout() } } }

  var keepsToKeyboard = true { didSet { if keepsToKeyboard != oldValue { shown = nil; setNeedsLayout() } } }

  public required init(rootView: Content) {
    _rootView = rootView
    super.init(frame: .zero)
    host = _ApxHost(self, _ApxUIKit.shared, bounds: { [weak self] in guard let self else { return .zero }; var r = self.content; r.size.height = max(0, r.height - self.keyboard); return r })
    host.outside = { [weak self] in guard let self else { return .zero }; return self.keepsToSafeArea ? self.bounds : self.content }
    host.withoutKeyboard = { [weak self] in self?.content ?? .zero }
    _ApxKeyboard.shared.add(self)
  }
  public required init?(coder: NSCoder) { fatalError("a _UIHostingView has no view to show when it comes out of a nib") }
  var rootView: Content { get { _rootView } set { _rootView = newValue; if shown != nil || host.root != nil { show() } } }

  private var content: CGRect {
    let b = bounds, i = keepsToSafeArea ? safeAreaInsets : .zero
    return CGRect(x: b.minX + i.left, y: b.minY + i.top, width: max(0, b.width - i.left - i.right), height: max(0, b.height - i.top - i.bottom))
  }
  /// How much of the content's bottom it covers. A view in another hosting view leaves the room to that one's content, and a row never makes any.
  private var keyboard: CGFloat {
    let k = _ApxKeyboard.shared.frame
    guard keepsToSafeArea, keepsToKeyboard, !k.isNull, let window else { return 0 }
    let r = convert(content, to: window), low = window.convert(k, from: nil).minY
    return r.maxY > low && r.minY < low ? r.maxY - low : 0
  }
  func keyboardMoved() {
    if window == nil { return }
    setNeedsLayout(); movedKeyboard = true
  }
  private var movedKeyboard = false
  private var environment: EnvironmentValues {
    if let shownEnvironment { return shownEnvironment }     // the same object, so that what is the same is skipped
    var e = given
    e.take(traitCollection)
    shownEnvironment = e; return e
  }
  func show() { host.set(_ApxEditRoot(content: _rootView), environment) }
  /// Makes the tree before the view is on the screen.
  func make() { start() }
  private func start() { if shown == nil && host.root == nil { show() } }
  open override func layoutSubviews() {
    super.layoutSubviews()
    let now = (bounds.size, safeAreaInsets, keyboard)
    if shown == nil { shown = now; show(); host.boundsChanged() } else if shown!.0 != now.0 || shown!.1 != now.1 || shown!.2 != now.2 { shown = now; host.boundsChanged() }
    if movedKeyboard { movedKeyboard = false; host.after(.presentation) { [weak self] in if let f = _apxFieldInUse, f.isAlive, f.context.host === self?.host { f.comeIntoSight() } } }
    host.flush()                                                // in the commit that this layout is a part of
  }
  open override func safeAreaInsetsDidChange() { super.safeAreaInsetsDidChange(); setNeedsLayout() }
  open override func traitCollectionDidChange(_ old: UITraitCollection?) {
    super.traitCollectionDidChange(old)
    if shownEnvironment != nil { shownEnvironment = nil; show() }
  }
  open override func sizeThatFits(_ size: CGSize) -> CGSize { start(); return host.sizeThatFits(ProposedViewSize(size)) }
  open override var intrinsicContentSize: CGSize { start(); return host.sizeThatFits(.unspecified) }
}
public struct UIHostingControllerSizingOptions: OptionSet, Sendable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }
  public static let preferredContentSize = UIHostingControllerSizingOptions(rawValue: 1)
  public static let intrinsicContentSize = UIHostingControllerSizingOptions(rawValue: 2)
}

open class UIHostingController<Content: View>: UIViewController {
  private var root: Content
  private var content: _UIHostingView<Content>? { viewIfLoaded as? _UIHostingView<Content> }
  var page: _UIHostingView<Content>? { loadViewIfNeeded(); return content }
  var host: _ApxHost? { content?.host }
  let bars = _ApxPageBars()
  /// See `_UIHostingView.given`.
  var given = EnvironmentValues() { didSet { content?.given = given } }

  public init(rootView: Content) { root = rootView; super.init(nibName: nil, bundle: nil) }
  public init?(coder aDecoder: NSCoder, rootView: Content) { root = rootView; super.init(coder: aDecoder) }
  @objc public required dynamic init?(coder aDecoder: NSCoder) { fatalError("init(coder:) must be implemented in a subclass and call super.init(coder:, rootView:)") }

  open var rootView: Content { get { root } set { root = newValue; content?.rootView = newValue } }
  open override func loadView() {
    let v = _UIHostingView(rootView: root)
    v.given = given
    v.backgroundColor = .systemBackground
    v.host.controller = self
    v.keepsToSafeArea = safeAreaRegions.contains(.container); v.keepsToKeyboard = safeAreaRegions.contains(.keyboard)
    v.host.updated = { [weak self] in self?.pageUpdated() }
    view = v
  }
  final public var safeAreaRegions: SafeAreaRegions = .all { didSet { content?.keepsToSafeArea = safeAreaRegions.contains(.container); content?.keepsToKeyboard = safeAreaRegions.contains(.keyboard) } }
  public var sizingOptions: UIHostingControllerSizingOptions = [] { didSet { pageUpdated() } }
  /// After each update of the screen.
  func pageUpdated() {
    guard let v = content else { return }
    bars.read(v.host, self)
    if sizingOptions.contains(.preferredContentSize) { let s = v.intrinsicContentSize; if s != preferredContentSize { preferredContentSize = s } }
    if sizingOptions.contains(.intrinsicContentSize) { v.invalidateIntrinsicContentSize() }
  }
  open override var prefersStatusBarHidden: Bool { bars.look.hidesStatusBar ?? super.prefersStatusBarHidden }
  public func sizeThatFits(in size: CGSize) -> CGSize { loadViewIfNeeded(); return content?.sizeThatFits(size) ?? .zero }
  @available(*, deprecated) public func _render(seconds: Double) { content?.layoutIfNeeded() }
}
#endif
