// A search field in a toolbar: `DefaultToolbarItem(kind: .search)` says where, `searchToolbarBehavior` whether it is a button until it is used.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct SearchToolbarBehavior: Hashable, Sendable {
  let minimizes: Bool
  public static var automatic: SearchToolbarBehavior { SearchToolbarBehavior(minimizes: false) }
  public static var minimize: SearchToolbarBehavior { SearchToolbarBehavior(minimizes: true) }
}
extension ToolbarDefaultItemKind { public static var search: ToolbarDefaultItemKind { ToolbarDefaultItemKind(_apx: _ApxToken("search")) } }
public struct DefaultToolbarItem: ToolbarContent {
  public typealias Body = Never
  let kind: ToolbarDefaultItemKind, placement: ToolbarItemPlacement
  nonisolated public init(kind: ToolbarDefaultItemKind, placement: ToolbarItemPlacement = .automatic) { self.kind = kind; self.placement = placement }
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    if s.kind._apx.name == "search" { let n = _ApxBarPart.make(s.placement, AnyView(_ApxToolbarSearch()), old, cx); n.bars.first?.search = .seat; return n }
    if s.kind._apx.name == "sidebarToggle" {
      let n = _ApxBarPart.make(s.placement, AnyView(EmptyView()), old, cx)
      n.bars.first?.isSidebarToggle = true; return n
    }
    // The title has its place already.
    if s.kind._apx.name != "title" { _apxGap("DefaultToolbarItem(kind: .\(s.kind._apx.name))") }
    let n = old as? _ApxPartList ?? _ApxPartList(cx)
    n.context = cx; return n
  }
}
extension View {
  nonisolated public func searchToolbarBehavior(_ behavior: SearchToolbarBehavior) -> some View { modifier(_ApxSearchExtraModifier { $0.minimizes = behavior.minimizes }).toolbar { if behavior.minimizes { _ApxSpareSearch() } } }
  nonisolated public func searchSelection(_ selection: Binding<TextSelection?>) -> some View { modifier(_ApxSearchExtraModifier { $0.selection = selection }) }
  nonisolated public func searchFocused<V: Hashable>(_ binding: FocusState<V>.Binding, equals value: V) -> some View {
    modifier(_ApxSearchExtraModifier {
      $0.focus = ({ binding.wrappedValue == value }, { on in
        if let b = binding._binding.location as? _ApxFocusBox<V> { b.moved(value, on) } else if on { binding.wrappedValue = value }
      })
    })
  }
}

/// The button for a field that no item of a toolbar has. UNDOCUMENTED: that it is at the top, where the field would be else.
struct _ApxSpareSearch: ToolbarContent {
  typealias Body = Never
  static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = _ApxBarPart.make(.topBarTrailing, AnyView(_ApxToolbarSearch(isSpare: true)), old, cx)
    n.bars.first?.search = .spare; return n
  }
}
struct _ApxToolbarSearch: View {
  typealias Body = Never
  var isSpare = false
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode { let n = old as? _ApxToolbarSearchNode ?? _ApxToolbarSearchNode(cx); n.context = cx; n.isSpare = v.isSpare; n.find(); return n }
}
final class _ApxToolbarSearchView: UIView {
  let button = UIButton(type: .system)
  var bar: UISearchBar?
  override func layoutSubviews() { super.layoutSubviews(); button.frame = bounds; bar?.frame = bounds }
}
/// The place of the field of the search on this page.
final class _ApxToolbarSearchNode: _ApxLeaf<_ApxToolbarSearchView> {
  private weak var search: _ApxSearchNode?
  var isSpare = false
  init(_ cx: _ApxContext) {
    super.init(_ApxToolbarSearchView(frame: .zero), cx)
    ui.button.setImage(UIImage(systemName: "magnifyingglass"), for: .normal)
    ui.button.accessibilityLabel = "Search"
    ui.button.addAction(UIAction { [weak self] _ in self?.search?.present() }, for: .touchUpInside)
    ui.addSubview(ui.button)
  }
  func find() {
    context.host.after(.presentation) { [weak self] in
      guard let self, self.isAlive, self.search?.isAlive != true, let page = (self.context.host.controller as? _ApxPageController)?.host?.root, let s = _apxSearch(of: page, page) else { return }
      self.search = s; s.sit(in: self)
    }
  }
  private var isButton = false
  func show(_ b: UISearchBar, isButton now: Bool) {
    if ui.bar !== b { ui.bar?.removeFromSuperview(); ui.bar = b; ui.addSubview(b); ui.setNeedsLayout() }
    b.isHidden = now; ui.button.isHidden = !now
    if now != isButton { isButton = now; sizeChanged() }
  }
  /// UNDOCUMENTED: the width that it would like to have.
  override func measure(_ p: ProposedViewSize) -> CGSize { isButton ? CGSize(width: 44, height: 44) : CGSize(width: p.width.map { $0 == .infinity ? $0 : max(44, $0) } ?? 200, height: 44) }
  override func end() { if isAlive { search?.leave(self) }; super.end() }
}
#endif
