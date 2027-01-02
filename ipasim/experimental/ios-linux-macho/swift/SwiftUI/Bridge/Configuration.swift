// A SwiftUI view as the content of a cell of UIKit: `cell.contentConfiguration = UIHostingConfiguration { ... }`.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

/// Any content configuration's view of UIKit can hold it, not a cell's only.
public struct UIHostingConfiguration<Content: View, Background: View>: UIContentConfiguration {
  var content: Content, background: Background
  var insets: [(Edge.Set, EdgeInsets)] = [], least: (width: CGFloat?, height: CGFloat?) = (nil, nil)
  public func makeContentView() -> UIView & UIContentView { _ApxConfiguredView(self) }
  public func updated(for state: UIConfigurationState) -> UIHostingConfiguration<Content, Background> { self }

  public func margins(_ edges: Edge.Set = .all, _ length: CGFloat) -> UIHostingConfiguration<Content, Background> {
    margins(edges, EdgeInsets(top: length, leading: length, bottom: length, trailing: length))
  }
  public func margins(_ edges: Edge.Set = .all, _ insets: EdgeInsets) -> UIHostingConfiguration<Content, Background> {
    var c = self; c.insets.append((edges, insets)); return c
  }
  public func minSize(width: CGFloat? = nil, height: CGFloat? = nil) -> UIHostingConfiguration<Content, Background> {
    var c = self; c.least = (width, height); return c
  }
  public func minSize() -> UIHostingConfiguration<Content, Background> { minSize(width: nil, height: nil) }
  public func background<B: View>(@ViewBuilder content: () -> B) -> UIHostingConfiguration<Content, B> { with(content()) }
  public func background<S: ShapeStyle>(_ style: S) -> UIHostingConfiguration<Content, _UIHostingConfigurationBackgroundView<S>> {
    with(_UIHostingConfigurationBackgroundView(style: style))
  }
  private func with<B: View>(_ b: B) -> UIHostingConfiguration<Content, B> {
    UIHostingConfiguration<Content, B>(content: content, background: b, insets: insets, least: least)
  }
}
extension UIHostingConfiguration where Background == EmptyView {
  public init(@ViewBuilder content: () -> Content) { self.content = content(); self.background = EmptyView() }
}
public struct _UIHostingConfigurationBackgroundView<S: ShapeStyle>: View {
  var style: S
  public var body: some View { Rectangle().fill(style) }
}

/// What the hosting view shows: the content in its margins, the background behind all of it. A place that is larger than the content has it in
/// the middle, at the leading edge.
struct _ApxConfigured<Content: View, Background: View>: View {
  var content: Content, background: Background, margins: EdgeInsets, least: CGSize
  var body: some View {
    content.padding(margins)
      .frame(minWidth: least.width, maxWidth: .infinity, minHeight: least.height, maxHeight: .infinity, alignment: .leading)
      .background { background }
  }
}
final class _ApxConfiguredView<Content: View, Background: View>: UIView, UIContentView {
  private var value: UIHostingConfiguration<Content, Background>
  private let hosting: _UIHostingView<_ApxConfigured<Content, Background>>
  private var size: CGSize?

  init(_ c: UIHostingConfiguration<Content, Background>) {
    value = c
    hosting = _UIHostingView(rootView: _ApxConfigured(content: c.content, background: c.background, margins: EdgeInsets(), least: .zero))
    super.init(frame: .zero)
    preservesSuperviewLayoutMargins = true
    hosting.keepsToSafeArea = false
    addSubview(hosting)
    show()
    hosting.host.updated = { [weak self] in self?.updated() }
  }
  required init?(coder: NSCoder) { fatalError("made in code only") }

  var configuration: UIContentConfiguration {
    get { value }
    set { if let c = newValue as? UIHostingConfiguration<Content, Background> { value = c; show() } }
  }
  /// Those of the configuration, else those of the cell. UNDOCUMENTED: the least height of a row, 44.
  private var margins: EdgeInsets {
    let m = superview?.directionalLayoutMargins ?? directionalLayoutMargins
    var e = EdgeInsets(top: m.top, leading: m.leading, bottom: m.bottom, trailing: m.trailing)
    for (edges, i) in value.insets {
      if edges.contains(.top) { e.top = i.top }
      if edges.contains(.leading) { e.leading = i.leading }
      if edges.contains(.bottom) { e.bottom = i.bottom }
      if edges.contains(.trailing) { e.trailing = i.trailing }
    }
    return e
  }
  private var shownMargins: EdgeInsets?
  private func show() {
    let m = margins
    shownMargins = m
    hosting.rootView = _ApxConfigured(content: value.content, background: value.background, margins: m, least: CGSize(width: value.least.width ?? 0, height: value.least.height ?? 44))
  }
  private func showMargins() { if shownMargins != margins { show() } }
  override func didMoveToSuperview() { super.didMoveToSuperview(); showMargins() }
  override func layoutMarginsDidChange() { super.layoutMarginsDidChange(); setNeedsLayout() }
  override func layoutSubviews() {
    super.layoutSubviews()
    showMargins()
    hosting.frame = bounds
  }
  /// A change of state can need another height: the cell asks again.
  private func updated() {
    guard bounds.width > 0 else { return }
    let now = sizeThatFits(CGSize(width: bounds.width, height: 0)), was = size ?? bounds.size
    size = now
    if was.height != now.height {
      var v = superview
      let tell = Selector(("_apxContentSizeChanged"))
      while let x = v { if x.responds(to: tell) { x.perform(tell); return }; v = x.superview }
      invalidateIntrinsicContentSize()
    }
  }
  override func sizeThatFits(_ s: CGSize) -> CGSize {
    showMargins()
    hosting.make()
    let p = ProposedViewSize(width: s.width > 0 && s.width < 1e6 ? s.width : nil, height: nil)
    return hosting.host.sizeThatFits(p)
  }
  override var intrinsicContentSize: CGSize { sizeThatFits(.zero) }
  override func systemLayoutSizeFitting(_ s: CGSize) -> CGSize { sizeThatFits(s) }
  override func systemLayoutSizeFitting(_ s: CGSize, withHorizontalFittingPriority across: UILayoutPriority, verticalFittingPriority down: UILayoutPriority) -> CGSize {
    let fit = sizeThatFits(across == .required ? s : .zero)
    return CGSize(width: across == .required ? s.width : fit.width, height: down == .required && s.height > 0 ? s.height : fit.height)
  }
}

extension UIColor {
  /// A color of the environment as it is without one: asked for its values, it answers for the traits of the moment.
  public convenience init(_ color: Color) {
    let c = color.box.kind.fill(EnvironmentValues()).uiColor
    self.init(dynamicProvider: { c.resolvedColor(with: $0) })
  }
}
#endif
