// What comes over the screen: sheets, covers, popovers. Each a page with a tree of its own that belongs to the node of its modifier.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

// MARK: Who is over what

/// One at a time over each controller. A second one waits until the first is gone, as on a phone.
enum _ApxPresenter {
  nonisolated(unsafe) private static var waiting: [(node: () -> _ApxNode?, tries: Int, run: (UIViewController) -> Void)] = []
  static func present(from n: _ApxNode, _ f: @escaping (UIViewController) -> Void) {
    if let c = free(n) { f(c); return }
    waiting.append(({ [weak n] in n }, 0, f))
    if screen(n)?.viewIfLoaded?.window == nil { later() }
  }
  static func forget(_ n: _ApxNode) { waiting.removeAll { $0.node() === n || $0.node() == nil } }
  /// Something went away: who waited may come.
  static func next() {
    let all = waiting
    waiting = []
    for w in all {
      guard let n = w.node(), n.isAlive else { continue }
      if let c = free(n) { w.run(c) } else { waiting.append(w) }
    }
  }
  /// The screen of the node is not in a window yet.
  private static func later() {
    _apxOnMain {
      waiting = waiting.compactMap { w in w.tries < 200 ? (w.node, w.tries + 1, w.run) : nil }
      next()
      if waiting.contains(where: { w in w.node().map { screen($0)?.viewIfLoaded?.window == nil } ?? false }) { later() }
    }
  }
  static func screen(_ n: _ApxNode) -> UIViewController? {
    var c = n.context.host.controller as? UIViewController ?? next(n.context.host.container)
    while let p = c?.parent { c = p }
    return c
  }
  private static func next(_ v: UIView?) -> UIViewController? { var r: UIResponder? = v; while let x = r { if let c = x as? UIViewController { return c }; r = x.next }; return nil }
  private static func free(_ n: _ApxNode) -> UIViewController? { screen(n).flatMap { $0.presentedViewController == nil && $0.viewIfLoaded?.window != nil && !$0.isBeingDismissed ? $0 : nil } }
}

// MARK: Sheet, cover, popover

struct _ApxSheetLook {
  var detents: Set<PresentationDetent>?, selection: Binding<PresentationDetent>?, indicator: Visibility?, isLocked = false, radius: CGFloat?, fill: AnyShapeStyle?, background: AnyView?
  var narrow: PresentationAdaptation?, interaction: PresentationBackgroundInteraction?, content: PresentationContentInteraction?, sizing: (any PresentationSizing)?
  mutating func add(_ o: _ApxSheetLook) {
    if detents == nil { detents = o.detents; selection = o.selection }
    indicator = indicator ?? o.indicator; isLocked = isLocked || o.isLocked; radius = radius ?? o.radius
    if fill == nil && background == nil { fill = o.fill; background = o.background }
    narrow = narrow ?? o.narrow; interaction = interaction ?? o.interaction; content = content ?? o.content; sizing = sizing ?? o.sizing
  }
}
enum _ApxSheetLookKey: PreferenceKey {
  static var defaultValue: _ApxSheetLook { _ApxSheetLook() }
  static func reduce(value: inout _ApxSheetLook, nextValue: () -> _ApxSheetLook) { value.add(nextValue()) }
}
struct _ApxSheetModifier: ViewModifier {
  typealias Body = Never
  enum Kind { case sheet, cover, popover }
  let kind: Kind, id: AnyHashable?, content: (() -> AnyView)?, ended: () -> Void, dismissed: (() -> Void)?, anchor: PopoverAttachmentAnchor?, edge: Edge?
  init(_ k: Kind, id: AnyHashable? = nil, _ c: (() -> AnyView)?, ended: @escaping () -> Void, dismissed: (() -> Void)? = nil, anchor: PopoverAttachmentAnchor? = nil, edge: Edge? = nil) {
    kind = k; self.id = id; content = c; self.ended = ended; self.dismissed = dismissed; self.anchor = anchor; self.edge = edge
  }
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSheetNode ?? _ApxSheetNode(cx)
    n.context = cx; n.modifier = m
    n.only(c, cx)
    n.changed(); return n
  }
}
struct _ApxCalled: View { let content: () -> AnyView; var body: some View { content() } }

final class _ApxSheetNode: _ApxNode {
  var modifier: _ApxSheetModifier!
  private var page: _ApxPageController?, id: AnyHashable?, opened = _ApxOpened(), isLeaving = false, isAsked = false, delegate: _ApxSheetDelegate?, onDismiss: (() -> Void)?, plate: _ApxBarView?
  override var trees: [_ApxHost] { page?.host.map { [$0] } ?? [] }
  /// What is over the screen stays there when the view that opened it is covered.
  override var shownTrees: [_ApxHost] { [] }

  func changed() {
    if page == nil && modifier.content == nil && !isAsked { return }
    context.host.after(.presentation) { [weak self] in if let self, self.isAlive { self.set() } }
  }
  private var environment: EnvironmentValues { opened.environment(self) { $0.presented { [weak self] in if let self, self.isAlive, self.modifier.content != nil { self.modifier.ended() } } } }
  private func set() {
    if isLeaving { return }                            // what then is asked for comes when it is gone
    if let page {
      if let c = modifier.content, modifier.id == id { page.show(AnyView(_ApxCalled(content: c)), environment); return }
      isLeaving = true
      (page.presentingViewController ?? page).dismiss(animated: true); return
    }
    if modifier.content == nil { isAsked = false; _ApxPresenter.forget(self); return }
    if isAsked { return }
    isAsked = true
    _ApxPresenter.present(from: self) { [weak self] in self?.present(on: $0) }
  }
  private func present(on c: UIViewController) {
    isAsked = false
    guard isAlive, let content = modifier.content else { return }
    let p = _ApxPageController(self), d = _ApxSheetDelegate()
    page = p; id = modifier.id; delegate = d; onDismiss = modifier.dismissed
    p.show(AnyView(_ApxCalled(content: content)), environment)
    p.make()
    d.selected = { [weak self] in self?.selected($0) }
    let look = p.host?.root?.preference(_ApxSheetLookKey.self) ?? _ApxSheetLook()
    switch modifier.kind {
    case .sheet: p.modalPresentationStyle = .pageSheet
    // One that shows what is behind it leaves that there.
    case .cover: p.modalPresentationStyle = look.fill == nil && look.background == nil ? .fullScreen : .overFullScreen
    case .popover:
      p.modalPresentationStyle = .popover
      p.sizingOptions = .preferredContentSize
      d.narrow = look.narrow?._apx.name
      point(p)
    }
    apply(p)
    p.changed = { [weak self, weak p] in if let self, let p { self.apply(p) } }
    p.gone = { [weak self, weak p] in if let self, let p, p === self.page { self.gone() } }
    if modifier.kind != .popover || c.traitCollection.horizontalSizeClass == .compact { p.presentationController?.delegate = d }
    c.present(p, animated: true)
  }
  private func point(_ p: _ApxPageController) {
    guard let pop = p.popoverPresentationController else { return }
    pop.delegate = delegate
    let (v, r) = _apxPlace(self)
    pop.sourceView = v; pop.sourceRect = r
    let e = context.environment, rtl = e.layoutDirection == .rightToLeft
    if case .point(let p)? = modifier.anchor { let u = e.seen(p); pop.sourceRect = CGRect(x: r.minX + r.width * u.x, y: r.minY + r.height * u.y, width: 1, height: 1) }
    switch modifier.edge { case .top?: pop.permittedArrowDirections = .up; case .bottom?: pop.permittedArrowDirections = .down; case .leading?: pop.permittedArrowDirections = rtl ? .right : .left; case .trailing?: pop.permittedArrowDirections = rtl ? .left : .right; case nil: pop.permittedArrowDirections = .any }
  }
  private func apply(_ p: _ApxPageController) {
    guard let root = p.host?.root else { return }
    let l = root.preference(_ApxSheetLookKey.self) ?? _ApxSheetLook()
    if p.isModalInPresentation != l.isLocked { p.isModalInPresentation = l.isLocked }
    let color = l.background != nil ? UIColor.clear : l.fill?.box.fill(root.context.environment, 0).uiColor ?? .systemBackground
    if p.view.backgroundColor != color { p.view.backgroundColor = color }
    if let b = l.background {
      let v = plate ?? _ApxBarView(rootView: b)
      if plate == nil { plate = v; v.isUserInteractionEnabled = false; v.layer.zPosition = -1; v.autoresizingMask = [.flexibleWidth, .flexibleHeight]; p.view.addSubview(v) }
      v.given = root.context.environment; v.rootView = b; v.frame = p.view.bounds
    }
    guard let s = p.sheetPresentationController, modifier.kind != .cover else { return }
    size(p, l.sizing)
    delegate?.names = [:]
    let all = (l.detents ?? [.large]).map { d -> UISheetPresentationController.Detent in let u = d.native; delegate?.names[u.identifier] = d; return u }
    let new = Set(all.map { $0.identifier })
    if Set(s.detents.map { $0.identifier }) != new { let f = { s.detents = all.sorted { a, _ in a.identifier == .medium } }; if p.viewIfLoaded?.window != nil { s.animateChanges(f) } else { f() } }
    if let b = l.selection, let i = delegate?.names.first(where: { $0.value == b.wrappedValue })?.key, s.selectedDetentIdentifier != i { if p.viewIfLoaded?.window != nil { s.animateChanges { s.selectedDetentIdentifier = i } } else { s.selectedDetentIdentifier = i } }
    selection = l.selection
    // UNDOCUMENTED: by itself the indicator is there when there is more than one height.
    s.prefersGrabberVisible = l.indicator == .visible || (l.indicator ?? .automatic) == .automatic && all.count > 1
    if s.preferredCornerRadius != l.radius { s.preferredCornerRadius = l.radius }
    s.prefersScrollingExpandsWhenScrolledToEdge = l.content?._apx.name != "scrolls"
    let free: UISheetPresentationController.Detent.Identifier?
    switch l.interaction?._apx.name {
    case "enabled": free = (l.interaction?._apx.arguments.first as? PresentationDetent).flatMap { d in delegate?.names.first { $0.value == d }?.key } ?? (all.contains { $0.identifier == .large } ? .large : all.first?.identifier)
    default: free = nil
    }
    if s.largestUndimmedDetentIdentifier != free { s.largestUndimmedDetentIdentifier = free }
  }
  /// Documented as of effect where a sheet does not fill the width.
  private func size(_ p: _ApxPageController, _ sizing: (any PresentationSizing)?) {
    guard modifier.kind == .sheet, let sizing, let h = p.host, let room = context.host.container?.window?.bounds.size, context.environment.horizontalSizeClass == .regular else { return }
    var c = PresentationSizingContext()
    c.last = p.preferredContentSize == .zero ? nil : p.preferredContentSize; c.room = room
    let to = sizing.proposedSize(for: PresentationSizingRoot { h.sizeThatFits($0) }, context: c)
    let ideal = to.width == nil || to.height == nil ? h.sizeThatFits(to) : .zero, z = CGSize(width: min(to.width ?? ideal.width, room.width), height: min(to.height ?? ideal.height, room.height))
    if p.preferredContentSize != z { p.preferredContentSize = z }
  }
  private var selection: Binding<PresentationDetent>?
  private func selected(_ i: UISheetPresentationController.Detent.Identifier?) { if let b = selection, let i, let d = delegate?.names[i], b.wrappedValue != d { b.wrappedValue = d } }

  /// It has left the screen: by the user, the app, or UIKit.
  private func gone() {
    let byUser = !isLeaving, f = onDismiss, h = page?.host
    page = nil; isLeaving = false; onDismiss = nil; plate = nil; delegate = nil
    if byUser && isAlive && modifier.content != nil { modifier.ended() }
    h?.end()
    f?()
    _ApxPresenter.next()
    // Asked for again while it was leaving, or for another item.
    if isAlive && !byUser && modifier.content != nil { set() }
  }
  /// Who waits for the screen is not in this view, which may be freed before the sheet is gone.
  override func end() {
    if isAlive {
      _ApxPresenter.forget(self)
      if let page, !isLeaving { isLeaving = true; let h = page.host; (page.presentingViewController ?? page).dismiss(animated: true) { h?.end(); _ApxPresenter.next() } }
    }
    super.end()
  }
}
final class _ApxSheetDelegate: NSObject, UISheetPresentationControllerDelegate, UIPopoverPresentationControllerDelegate {
  var names: [UISheetPresentationController.Detent.Identifier: PresentationDetent] = [:], selected: (UISheetPresentationController.Detent.Identifier?) -> Void = { _ in }, narrow: String?
  func sheetPresentationControllerDidChangeSelectedDetentIdentifier(_ s: UISheetPresentationController) { selected(s.selectedDetentIdentifier) }
  func adaptivePresentationStyle(for c: UIPresentationController, traitCollection: UITraitCollection) -> UIModalPresentationStyle {
    switch narrow { case "none", "popover": return .none; case "fullScreenCover": return .fullScreen; default: return .pageSheet }
  }
}
/// Where the view of a modifier is, for what points at it.
func _apxPlace(_ n: _ApxNode) -> (UIView?, CGRect) {
  let e = n.elements.first ?? n
  var a = e.above
  while let x = a, x.view == nil { a = x.above }
  let v = a?.view ?? n.context.host.container
  return (v, e.frame ?? v?.bounds ?? .zero)
}

extension View {
  nonisolated public func sheet<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(_ApxSheetModifier(.sheet, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, dismissed: onDismiss))
  }
  nonisolated public func sheet<I: Identifiable, C: View>(item: Binding<I?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (I) -> C) -> some View {
    modifier(_ApxSheetModifier(.sheet, id: item.wrappedValue.map { AnyHashable($0.id) }, item.wrappedValue.map { i in { AnyView(content(i)) } }, ended: { item.wrappedValue = nil }, dismissed: onDismiss))
  }
  nonisolated public func fullScreenCover<C: View>(isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(_ApxSheetModifier(.cover, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, dismissed: onDismiss))
  }
  nonisolated public func fullScreenCover<I: Identifiable, C: View>(item: Binding<I?>, onDismiss: (() -> Void)? = nil, @ViewBuilder content: @escaping (I) -> C) -> some View {
    modifier(_ApxSheetModifier(.cover, id: item.wrappedValue.map { AnyHashable($0.id) }, item.wrappedValue.map { i in { AnyView(content(i)) } }, ended: { item.wrappedValue = nil }, dismissed: onDismiss))
  }
  nonisolated public func popover<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(_ApxSheetModifier(.popover, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, anchor: attachmentAnchor, edge: arrowEdge))
  }
  nonisolated public func popover<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(_ApxSheetModifier(.popover, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, anchor: attachmentAnchor))
  }
  /// What newer SDKs make of the two above.
  nonisolated public func popoverCore<C: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdges: Edge.Set?, isDetachable: Bool, @ViewBuilder content: @escaping () -> C) -> some View {
    modifier(_ApxSheetModifier(.popover, isPresented.wrappedValue ? { AnyView(content()) } : nil, ended: { isPresented.wrappedValue = false }, anchor: attachmentAnchor, edge: arrowEdges.flatMap { s in Edge.allCases.first { s == Edge.Set($0) } }))
  }
  nonisolated public func popover<I: Identifiable, C: View>(item: Binding<I?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds), arrowEdge: Edge = .top, @ViewBuilder content: @escaping (I) -> C) -> some View {
    modifier(_ApxSheetModifier(.popover, id: item.wrappedValue.map { AnyHashable($0.id) }, item.wrappedValue.map { i in { AnyView(content(i)) } }, ended: { item.wrappedValue = nil }, anchor: attachmentAnchor, edge: arrowEdge))
  }
  nonisolated public func inspector<V: View>(isPresented: Binding<Bool>, @ViewBuilder content: () -> V) -> some View { modifier(_ApxInspector(isPresented: isPresented, inspector: content())) }

  nonisolated private func _apxSheet(_ f: @escaping (inout _ApxSheetLook) -> Void) -> ModifiedContent<Self, _PreferenceTransformModifier<_ApxSheetLookKey>> { modifier(_PreferenceTransformModifier(transform: f)) }
  nonisolated public func presentationSizing<S: PresentationSizing>(_ sizing: S) -> some View { _apxSheet { $0.sizing = sizing } }
  nonisolated public func presentationDetents(_ detents: Set<PresentationDetent>) -> some View { _apxSheet { $0.detents = detents; $0.selection = nil } }
  nonisolated public func presentationDetents(_ detents: Set<PresentationDetent>, selection: Binding<PresentationDetent>) -> some View { _apxSheet { $0.detents = detents.union([selection.wrappedValue]); $0.selection = selection } }
  nonisolated public func presentationDragIndicator(_ visibility: Visibility) -> some View { _apxSheet { $0.indicator = visibility } }
  nonisolated public func interactiveDismissDisabled(_ isDisabled: Bool = true) -> some View { _apxSheet { $0.isLocked = $0.isLocked || isDisabled } }
  nonisolated public func presentationCornerRadius(_ cornerRadius: CGFloat?) -> some View { _apxSheet { $0.radius = cornerRadius } }
  nonisolated public func presentationBackground<S: ShapeStyle>(_ style: S) -> some View { _apxSheet { $0.fill = AnyShapeStyle(style); $0.background = nil } }
  nonisolated public func presentationBackground<V: View>(alignment: Alignment = .center, @ViewBuilder content: () -> V) -> some View { let v = AnyView(content().frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)); return _apxSheet { $0.background = v; $0.fill = nil } }
  nonisolated public func presentationBackgroundInteraction(_ interaction: PresentationBackgroundInteraction) -> some View { _apxSheet { $0.interaction = interaction } }
  nonisolated public func presentationContentInteraction(_ behavior: PresentationContentInteraction) -> some View { _apxSheet { $0.content = behavior } }
  nonisolated public func presentationCompactAdaptation(_ adaptation: PresentationAdaptation) -> some View { _apxSheet { $0.narrow = adaptation } }
  /// A phone on its side has a small height, which this UIKit shows the same way.
  nonisolated public func presentationCompactAdaptation(horizontal h: PresentationAdaptation, vertical v: PresentationAdaptation) -> some View { _apxSheet { $0.narrow = h } }
}
private enum _ApxInspectorWidth: PreferenceKey { static var defaultValue: CGFloat? { nil }; static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) { value = value ?? nextValue() } }
extension View {
  /// The user cannot make it wider or narrower here, so that only the ideal width counts.
  nonisolated public func inspectorColumnWidth(_ width: CGFloat) -> some View { preference(key: _ApxInspectorWidth.self, value: width) }
  nonisolated public func inspectorColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View { preference(key: _ApxInspectorWidth.self, value: ideal) }
}
/// UNDOCUMENTED: where less than an iPhone's width would be left for the content, as in the last of three columns, the inspector lies over it.
private struct _ApxBeside: Layout {
  let width: CGFloat
  func sizeThatFits(proposal p: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { p.replacingUnspecifiedDimensions(by: CGSize(width: 320, height: 480)) }
  func placeSubviews(in r: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    let side = subviews.count > 1 ? min(width, r.width) : 0, room = r.width - side >= 200 ? r.width - side : r.width
    subviews.first?.place(at: r.origin, proposal: ProposedViewSize(width: room, height: r.height))
    if subviews.count > 1 { subviews[1].place(at: CGPoint(x: r.maxX - side, y: r.minY), proposal: ProposedViewSize(width: side, height: r.height)) }
  }
}
/// UNDOCUMENTED: 270 points at the side of a wide window; a sheet in a narrow one, as documented.
struct _ApxInspector<V: View>: ViewModifier {
  let isPresented: Binding<Bool>, inspector: V
  @Environment(\.horizontalSizeClass) private var width
  @State private var own: CGFloat?
  @State private var id = UUID()
  func body(content: Content) -> some View {
    let isWide = width == .regular, v = inspector
    _ApxBeside(width: own ?? 270) {
      content.frame(maxWidth: .infinity, maxHeight: .infinity)
      if isWide && isPresented.wrappedValue { v.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(uiColor: .systemBackground)).onPreferenceChange(_ApxInspectorWidth.self) { own = $0 } }
    }
    .sheet(isPresented: Binding(get: { !isWide && isPresented.wrappedValue }, set: { isPresented.wrappedValue = $0 })) { v }
    // For InspectorCommands.
    .onAppear { _ApxInspectors.all.append((id, isPresented)) }.onDisappear { _ApxInspectors.all.removeAll { $0.id == id } }
  }
}

// MARK: Heights

public protocol CustomPresentationDetent { static func height(in context: Context) -> CGFloat?; typealias Context = PresentationDetent.Context }
public struct PresentationDetent: Hashable, Sendable {
  enum Kind: Hashable { case medium, large, height(CGFloat), fraction(CGFloat), custom(ObjectIdentifier) }
  let kind: Kind
  public static var medium: PresentationDetent { PresentationDetent(kind: .medium) }
  public static var large: PresentationDetent { PresentationDetent(kind: .large) }
  public static func height(_ height: CGFloat) -> PresentationDetent { PresentationDetent(kind: .height(height)) }
  public static func fraction(_ fraction: CGFloat) -> PresentationDetent { PresentationDetent(kind: .fraction(fraction)) }
  public static func custom<D: CustomPresentationDetent>(_ type: D.Type) -> PresentationDetent { PresentationDetent(kind: .custom(ObjectIdentifier(type))) }
  @dynamicMemberLookup public struct Context {
    public let maxDetentValue: CGFloat
    let environment: EnvironmentValues
    public subscript<T>(dynamicMember keyPath: KeyPath<EnvironmentValues, T>) -> T { environment[keyPath: keyPath] }
  }
  var native: UISheetPresentationController.Detent {
    switch kind {
    case .medium: return .medium()
    case .large: return .large()
    case .height(let h): return .custom(identifier: .init("height \(h)")) { _ in h }
    case .fraction(let f): return .custom(identifier: .init("fraction \(f)")) { $0.maximumDetentValue * f }
    case .custom(let id):
      let t = unsafeBitCast(id, to: Any.Type.self)
      return .custom(identifier: .init("\(t)")) { c in
        var e = EnvironmentValues()
        e.take(c.containerTraitCollection)
        return (t as? any CustomPresentationDetent.Type)?.height(in: Context(maxDetentValue: c.maximumDetentValue, environment: e))
      }
    }
  }
}
public struct PresentationAdaptation: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension PresentationAdaptation {
  public static var popover: PresentationAdaptation { PresentationAdaptation(_apx: _ApxToken("popover")) }
  public static var automatic: PresentationAdaptation { PresentationAdaptation(_apx: _ApxToken("automatic")) }
  public static var none: PresentationAdaptation { PresentationAdaptation(_apx: _ApxToken("none")) }
  public static var sheet: PresentationAdaptation { PresentationAdaptation(_apx: _ApxToken("sheet")) }
  public static var fullScreenCover: PresentationAdaptation { PresentationAdaptation(_apx: _ApxToken("fullScreenCover")) }
}
public struct PresentationContentInteraction: _ApxTokened, Equatable { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension PresentationContentInteraction {
  public static var scrolls: PresentationContentInteraction { PresentationContentInteraction(_apx: _ApxToken("scrolls")) }
  public static var automatic: PresentationContentInteraction { PresentationContentInteraction(_apx: _ApxToken("automatic")) }
  public static var resizes: PresentationContentInteraction { PresentationContentInteraction(_apx: _ApxToken("resizes")) }
}
public struct PresentationBackgroundInteraction: _ApxTokened { public var _apx: _ApxToken; public init(_apx: _ApxToken) { self._apx = _apx } }
extension PresentationBackgroundInteraction {
  public static var automatic: PresentationBackgroundInteraction { PresentationBackgroundInteraction(_apx: _ApxToken("automatic")) }
  public static var enabled: PresentationBackgroundInteraction { PresentationBackgroundInteraction(_apx: _ApxToken("enabled")) }
  public static var disabled: PresentationBackgroundInteraction { PresentationBackgroundInteraction(_apx: _ApxToken("disabled")) }
}
extension PresentationBackgroundInteraction { public static func enabled(upThrough detent: PresentationDetent) -> PresentationBackgroundInteraction { PresentationBackgroundInteraction(_apx: _ApxToken("enabled", detent)) } }
public enum PopoverAttachmentAnchor { case rect(Anchor<CGRect>.Source), point(UnitPoint) }
#endif
