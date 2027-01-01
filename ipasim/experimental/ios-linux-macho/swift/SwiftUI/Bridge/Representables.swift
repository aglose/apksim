// UIKit in SwiftUI: a view or a controller that the app makes, as a leaf of the tree.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

@_silgen_name("ApxViewTellSize") private func tellSize(_ v: UIView, _ told: @escaping @convention(block) () -> Void)
@_silgen_name("ApxViewHasConstraints") private func viewHasConstraints(_ v: UIView) -> Bool

public struct _LayoutTraits { var a = 0 }
public struct _ProposedSize { var a = 0 }
public struct _PlatformViewRepresentableLayoutOptions { var a = 0 }
public enum _IdentifiedViewTree { case empty }

@MainActor @preconcurrency public protocol UIViewRepresentable: View where Body == Never {
  associatedtype UIViewType: UIView
  associatedtype Coordinator = Void
  typealias Context = UIViewRepresentableContext<Self>
  func makeUIView(context: Context) -> UIViewType
  func updateUIView(_ uiView: UIViewType, context: Context)
  static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator)
  func makeCoordinator() -> Coordinator
  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize?
  // Apple's names, as in View.
  func _identifiedViewTree(in uiView: UIViewType) -> _IdentifiedViewTree
  func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: UIViewType)
  func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: UIViewType)
  static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs)
  static func _layoutOptions(_ provider: UIViewType) -> _PlatformViewRepresentableLayoutOptions
}
extension UIViewRepresentable where Coordinator == Void { public func makeCoordinator() {} }
extension UIViewRepresentable {
  public var body: Never { fatalError("\(Self.self) has no body") }
  public static func dismantleUIView(_ uiView: UIViewType, coordinator: Coordinator) {}
  public func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIViewType, context: Context) -> CGSize? { nil }
  public func _identifiedViewTree(in uiView: UIViewType) -> _IdentifiedViewTree { .empty }
  public func _overrideSizeThatFits(_ size: inout CGSize, in proposedSize: _ProposedSize, uiView: UIViewType) {}
  public func _overrideLayoutTraits(_ layoutTraits: inout _LayoutTraits, for uiView: UIViewType) {}
  public static func _modifyBridgedViewInputs(_ inputs: inout _ViewInputs) {}
  public static func _layoutOptions(_ provider: UIViewType) -> _PlatformViewRepresentableLayoutOptions { _PlatformViewRepresentableLayoutOptions() }
  nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { _apxNotRun("_makeView") }
  nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { _apxNotRun("_makeViewList") }
}
public struct UIViewRepresentableContext<Representable: UIViewRepresentable> {
  public let coordinator: Representable.Coordinator
  public internal(set) var transaction: Transaction
  public internal(set) var environment: EnvironmentValues
}

@MainActor @preconcurrency public protocol UIViewControllerRepresentable: View where Body == Never {
  associatedtype UIViewControllerType: UIViewController
  associatedtype Coordinator = Void
  typealias Context = UIViewControllerRepresentableContext<Self>
  func makeUIViewController(context: Context) -> UIViewControllerType
  func updateUIViewController(_ uiViewController: UIViewControllerType, context: Context)
  static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator)
  func makeCoordinator() -> Coordinator
  func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize?
  func _identifiedViewTree(in uiViewController: UIViewControllerType) -> _IdentifiedViewTree
  static func _layoutOptions(_ provider: UIViewControllerType) -> _PlatformViewRepresentableLayoutOptions
}
extension UIViewControllerRepresentable where Coordinator == Void { public func makeCoordinator() {} }
extension UIViewControllerRepresentable {
  public var body: Never { fatalError("\(Self.self) has no body") }
  public static func dismantleUIViewController(_ uiViewController: UIViewControllerType, coordinator: Coordinator) {}
  public func sizeThatFits(_ proposal: ProposedViewSize, uiViewController: UIViewControllerType, context: Context) -> CGSize? { nil }
  public func _identifiedViewTree(in uiViewController: UIViewControllerType) -> _IdentifiedViewTree { .empty }
  public static func _layoutOptions(_ provider: UIViewControllerType) -> _PlatformViewRepresentableLayoutOptions { _PlatformViewRepresentableLayoutOptions() }
  nonisolated public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs { _apxNotRun("_makeView") }
  nonisolated public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs { _apxNotRun("_makeViewList") }
}
public struct UIViewControllerRepresentableContext<Representable: UIViewControllerRepresentable> {
  public let coordinator: Representable.Coordinator
  public internal(set) var transaction: Transaction
  public internal(set) var environment: EnvironmentValues
}

// MARK: Nodes

let _apxFamilyList: [(any View.Type) -> _ApxFamilies.Make?] = [
  { if let t = $0 as? any UIViewRepresentable.Type { return viewFamily(t) }; return nil },
  { if let t = $0 as? any UIViewControllerRepresentable.Type { return controllerFamily(t) }; return nil },
]
private func viewFamily<R: UIViewRepresentable>(_: R.Type) -> _ApxFamilies.Make { { v, old, cx in _ApxRepresentableNode.make(_ApxViewBridge<R>.self, v as! R, old, cx) } }
private func controllerFamily<R: UIViewControllerRepresentable>(_: R.Type) -> _ApxFamilies.Make { { v, old, cx in _ApxRepresentableNode.make(_ApxControllerBridge<R>.self, v as! R, old, cx) } }

/// What the two protocols differ in.
protocol _ApxBridge {
  associatedtype Value
  associatedtype Made
  associatedtype Coordinator
  static func coordinator(_ v: Value) -> Coordinator
  static func make(_ v: Value, _ c: Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> Made
  static func update(_ v: Value, _ m: Made, _ c: Coordinator, _ t: Transaction, _ e: EnvironmentValues)
  static func size(_ v: Value, _ m: Made, _ p: ProposedViewSize, _ c: Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> CGSize?
  static func end(_ m: Made, _ c: Coordinator)
  static func view(_ m: Made) -> UIView
  static func enter(_ m: Made, _ n: _ApxNode)
}
enum _ApxViewBridge<R: UIViewRepresentable>: _ApxBridge {
  static func coordinator(_ v: R) -> R.Coordinator { v.makeCoordinator() }
  private static func context(_ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> R.Context { R.Context(coordinator: c, transaction: t, environment: e) }
  static func make(_ v: R, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> R.UIViewType { v.makeUIView(context: context(c, t, e)) }
  static func update(_ v: R, _ m: R.UIViewType, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) { v.updateUIView(m, context: context(c, t, e)) }
  static func size(_ v: R, _ m: R.UIViewType, _ p: ProposedViewSize, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> CGSize? { v.sizeThatFits(p, uiView: m, context: context(c, t, e)) }
  static func end(_ m: R.UIViewType, _ c: R.Coordinator) { R.dismantleUIView(m, coordinator: c) }
  static func view(_ m: R.UIViewType) -> UIView { m }
  static func enter(_ m: R.UIViewType, _ n: _ApxNode) {}
}
enum _ApxControllerBridge<R: UIViewControllerRepresentable>: _ApxBridge {
  static func coordinator(_ v: R) -> R.Coordinator { v.makeCoordinator() }
  private static func context(_ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> R.Context { R.Context(coordinator: c, transaction: t, environment: e) }
  static func make(_ v: R, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> R.UIViewControllerType { v.makeUIViewController(context: context(c, t, e)) }
  static func update(_ v: R, _ m: R.UIViewControllerType, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) { v.updateUIViewController(m, context: context(c, t, e)) }
  static func size(_ v: R, _ m: R.UIViewControllerType, _ p: ProposedViewSize, _ c: R.Coordinator, _ t: Transaction, _ e: EnvironmentValues) -> CGSize? { v.sizeThatFits(p, uiViewController: m, context: context(c, t, e)) }
  static func end(_ m: R.UIViewControllerType, _ c: R.Coordinator) {
    if m.parent != nil { m.willMove(toParent: nil); m.view.removeFromSuperview(); m.removeFromParent() }
    R.dismantleUIViewController(m, coordinator: c)
  }
  static func view(_ m: R.UIViewControllerType) -> UIView { m.view }
  static func enter(_ m: R.UIViewControllerType, _ n: _ApxNode) {
    guard let parent = n.context.host.controller as? UIViewController else { return }
    parent.addChild(m)
    n.context.host.after(.appear) { [weak m, weak parent] in if let m, let parent, m.parent === parent { m.didMove(toParent: parent) } }
  }
}

final class _ApxRepresentableNode<B: _ApxBridge>: _ApxNode {
  private var value: B.Value, attached: B.Value, made: B.Made?, coordinator: B.Coordinator?, transaction = Transaction(), scheme: ColorScheme?
  private var isAsking = false  // the app's code runs for the size: what it says meanwhile is part of the answer
  init(_ v: B.Value, _ cx: _ApxContext) { value = v; attached = v; super.init(cx) }
  static func make(_: B.Type, _ v: B.Value, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    if let n = old as? _ApxRepresentableNode<B> {
      if n.context.same(cx) && _apxSame(n.value, v) { return n }
      n.value = v; n.context = cx; n.isWaiting = false; n.update(); return n
    }
    let n = _ApxRepresentableNode<B>(v, cx)
    n.update(); return n
  }
  override func update() {
    let e = context.environment
    transaction = Transaction.current
    _apxTracking(self) {
      attached = value
      _apxAttachProperties(of: &attached, self)
      let v = attached
      if made == nil {
        let c = B.coordinator(v)
        coordinator = c; made = B.make(v, c, transaction, e)
        B.enter(made!, self)
        tellSize(B.view(made!)) { [weak self] in if let self, !isAsking { sizeChanged() } }
      }
      // A scheme of the app's for the views below goes with the view, as its colors are UIKit's.
      if e.ownScheme != scheme { scheme = e.ownScheme; B.view(made!).overrideUserInterfaceStyle = scheme.map { $0 == .dark ? .dark : .light } ?? .unspecified }
      B.update(v, made!, coordinator!, transaction, e)
    }
    sizeChanged()
  }
  override var elements: [_ApxNode] { [self] }
  override var view: _ApxView? { made.map(B.view) }
  override func trait<K: _ViewTraitKey>(_ k: K.Type) -> K.Value? { nil }
  override func arrange(_ r: CGRect) { if let v = view { setFrame(v, r) } }
  override func end() {
    if isAlive, let m = made, let c = coordinator { super.end(); B.end(m, c) } else { super.end() }
  }
  /// UNDOCUMENTED: with no size of the app's own, what the view wants (its intrinsic size), and beyond that the content priorities say
  /// how willing it is to be larger or smaller than that. A view without a size of its own takes what it is offered.
  override func measure(_ p: ProposedViewSize) -> CGSize {
    guard let m = made, let c = coordinator, let v = view else { return .zero }
    let was = isAsking
    isAsking = true
    defer { isAsking = was }
    if let s = B.size(attached, m, p, c, transaction, context.environment) { return s }
    if viewHasConstraints(v) {
      let tw: CGFloat, hp: UILayoutPriority
      if let w = p.width {
        if w.isFinite && w > 0 { tw = w; hp = UILayoutPriority(rawValue: 999) }
        else if w == .infinity { tw = UIView.layoutFittingExpandedSize.width; hp = .fittingSizeLevel }
        else { tw = 0; hp = .fittingSizeLevel }
      } else { tw = 0; hp = .fittingSizeLevel }
      let th: CGFloat
      if let h = p.height {
        if h.isFinite && h > 0 { th = h }
        else if h == .infinity { th = UIView.layoutFittingExpandedSize.height }
        else { th = 0 }
      } else { th = 0 }
      return v.systemLayoutSizeFitting(CGSize(width: tw, height: th), withHorizontalFittingPriority: hp, verticalFittingPriority: .fittingSizeLevel)
    }
    let own = v.intrinsicContentSize
    func side(_ p: CGFloat?, _ own: CGFloat, _ axis: NSLayoutConstraint.Axis) -> CGFloat {
      if own == UIView.noIntrinsicMetric { return p ?? 10 }
      guard let p else { return own }
      if p > own { return v.contentHuggingPriority(for: axis).rawValue >= UILayoutPriority.defaultHigh.rawValue ? own : p.isFinite ? p : own }
      return v.contentCompressionResistancePriority(for: axis).rawValue > UILayoutPriority.defaultHigh.rawValue ? own : p
    }
    return CGSize(width: side(p.width, own.width, .horizontal), height: side(p.height, own.height, .vertical))
  }
}
#endif
