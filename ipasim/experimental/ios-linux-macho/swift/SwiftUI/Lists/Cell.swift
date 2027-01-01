// One row of a List: the content in its insets on a plate, a line below, an arrow, a badge, and the controls of the edit mode.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

final class _ApxCellNode: _ApxWrapper, _ApxSwipeRow {
  var box: _ApxSwipeBox { ui }
  let ui = _ApxCellView()
  var slot: _ApxSlot
  private weak var rows: _ApxListRows?
  private var look = _ApxListLook(), isFirst = true, isLast = true, isAlone = false
  private var insets = EdgeInsets(), minimum: CGFloat = 44, isEditing = false, lead: CGFloat = 0
  private(set) var isSelected = false
  var canDelete = false, canMove = false
  private var link: _ApxRowLink?, badge: _ApxBadge?
  // The parts beside the content, each made when it is needed.
  private let plate = UIView(), line = UIView()
  /// Above the first row, for an app that wants one there.
  private var over: UIView?
  private var arrow: UIImageView?, badgeNode: _ApxNode?, background: _ApxNode?, mark: UIView?, handle: UIImageView?
  /// How far the row is moved aside for what is behind it.
  var shift: CGFloat = 0 { didSet { if shift != oldValue { lay() } } }
  var isLifted = false { didSet { ui.layer.shadowOpacity = isLifted ? 0.25 : 0; ui.layer.shadowRadius = 8; ui.clipsToBounds = !isLifted } }
  var isPressed = false { didSet { if isPressed != oldValue { paint() } } }

  init(_ e: _ApxNode, _ s: _ApxSlot, _ cx: _ApxContext) {
    slot = s
    super.init(e, cx)
    ui.clipsToBounds = true
    ui.row = self
    // The kernel orders the views of the content among themselves only.
    plate.layer.zPosition = -1; line.layer.zPosition = 1
    for v in [plate, line] { v.isUserInteractionEnabled = false; ui.addSubview(v) }
  }
  override var view: _ApxView? { ui }
  override var drawn: [_ApxNode] { [background, inside, badgeNode].compactMap { $0 } }

  // MARK: What it looks like

  func dress(_ r: _ApxListRows, isFirst f: Bool, isLast l: Bool, isAlone a: Bool) { isFirst = f; isLast = l; isAlone = a; dress(r) }
  func dress(_ r: _ApxListRows) {
    rows = r
    look = r.list.look
    let e = inside.context.environment, wasInsets = insets, wasLead = lead, hadLink = link != nil, wasMinimum = minimum, hadBadge = badge != nil, wasEditing = isEditing
    insets = (trait(_ApxRowInsetsKey.self) ?? .init()).over((trait(ListRowInsetsTraitKey.self) ?? nil) ?? look.insets)
    minimum = context.environment.defaultMinListRowHeight
    isEditing = r.isEditing
    canDelete = (trait(OnDeleteTraitKey.self) ?? nil) != nil && !(trait(IsDeleteDisabledTraitKey.self) ?? false)
    canMove = (trait(OnMoveTraitKey.self) ?? nil) != nil && !(trait(IsMoveDisabledTraitKey.self) ?? false)
    let choice = r.list.choice, can = (choice?.can(self, slot) ?? false) && (trait(IsSelectionEnabledTraitKey.self) ?? true)
    isSelected = can && choice!.has(self, slot)
    let picks = isEditing && can && choice!.isMany
    lead = isEditing && (picks || canDelete) ? 38 : 0
    link = _apxRowLinks(inside, slot).first
    badge = trait(_ApxBadgeKey.self) ?? nil
    setMark(picks ? (isSelected ? .on : .off) : isEditing && canDelete ? .delete : nil)
    setHandle(isEditing && canMove)
    setArrow(link != nil && link!.context.environment.navigationIndicatorVisibility != .hidden)
    setBadge(e)
    setBackground()
    ui.isAccessibilityElement = false
    ui.accessibilityTraits = isSelected ? .selected : []
    paint()
    if !isNew && (insets != wasInsets || lead != wasLead || hadLink != (link != nil) || minimum != wasMinimum || hadBadge != (badge != nil) || wasEditing != isEditing) { sizeChanged() }
    isNew = false
  }
  private func paint() {
    plate.paint(isPressed || isSelected && !(isEditing && rows?.list.choice?.isMany == true) ? .systemGray4 : isSelected ? .systemGray5
      : background != nil ? .clear : look.isGrouped ? .secondarySystemGroupedBackground : rows?.list.context.environment.scrollBackground == .hidden && !look.isGrouped ? .clear : .systemBackground)
    let radius = isAlone || isFirst || isLast ? look.radius : 0
    ui.layer.cornerRadius = radius
    ui.layer.maskedCorners = isAlone || isFirst && isLast ? [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
      : isFirst ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    let s = trait(_ApxSeparatorsKey.self) ?? .init(), whole = trait(_ApxSectionSeparatorsKey.self) ?? .init()
    let own = isLast && whole.bottom != nil ? whole.bottom : s.bottom
    line.isHidden = own == .hidden || isAlone || isLast && look.isGrouped && own != .visible || context.environment.listRowSeparatorIsHidden
    let tint = (isLast ? whole.bottomTint : nil) ?? s.bottomTint
    line.paint(tint.map { $0.box.kind.fill(context.environment).uiColor } ?? .separator)
    if s.top == .visible && isFirst && !context.environment.listRowSeparatorIsHidden {
      let v = over ?? { let v = UIView(); v.isUserInteractionEnabled = false; v.layer.zPosition = 1; ui.addSubview(v); over = v; return v }()
      v.paint((s.topTint ?? s.bottomTint).map { $0.box.kind.fill(context.environment).uiColor } ?? .separator)
      if !rect.isEmpty { lay() }
    } else if let v = over { v.removeFromSuperview(); over = nil }
  }
  private func setBackground() {
    let v = trait(ListRowBackgroundTraitKey.self) ?? nil, was = background
    background = v.map { let r = _ApxRoot._apxNode(_ApxRoot(content: $0), was, context); return r }
    children = background.map { [$0] } ?? []
    if background !== was { context.host.viewsChanged(self) }
  }
  private func setArrow(_ on: Bool) {
    if on == (arrow != nil) { return }
    if !on { arrow?.removeFromSuperview(); arrow = nil; return }
    let v = UIImageView(image: UIImage(systemName: "chevron.forward", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)))
    v.tintColor = .tertiaryLabel; v.contentMode = .center
    ui.addSubview(v); arrow = v
  }
  private func setBadge(_ e: EnvironmentValues) {
    let was = badgeNode
    badgeNode = badge.map { b in _ApxRoot._apxNode(_ApxRoot(content: b.text.foregroundStyle(Color.secondary)), was, context) }
    badgeNode?.wrapper = self
    if badgeNode !== was { was?.end(); context.host.viewsChanged(self) }
  }
  private enum Mark { case on, off, delete }
  private func setMark(_ m: Mark?) {
    guard let m else { mark?.removeFromSuperview(); mark = nil; return }
    let v = mark as? UIImageView ?? UIImageView()
    let (name, color): (String, UIColor) = switch m { case .on: ("checkmark.circle.fill", .tintColor); case .off: ("circle", .tertiaryLabel); case .delete: ("minus.circle.fill", .systemRed) }
    v.image = UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 20)); v.tintColor = color; v.contentMode = .center
    v.isUserInteractionEnabled = true
    v.isAccessibilityElement = m == .delete; v.accessibilityLabel = m == .delete ? "Remove" : nil
    if v.gestureRecognizers?.isEmpty ?? true { v.addGestureRecognizer(UITapGestureRecognizer(target: self.ui, action: #selector(_ApxCellView.marked))) }
    if mark == nil { ui.addSubview(v); mark = v }
  }
  private func setHandle(_ on: Bool) {
    if on == (handle != nil) { return }
    if !on { handle?.removeFromSuperview(); handle = nil; return }
    let v = UIImageView(image: UIImage(systemName: "line.3.horizontal", withConfiguration: UIImage.SymbolConfiguration(pointSize: 17)))
    v.tintColor = .tertiaryLabel; v.contentMode = .center; v.isUserInteractionEnabled = true
    v.isAccessibilityElement = true; v.accessibilityLabel = "Reorder"
    let g = UILongPressGestureRecognizer(target: ui, action: #selector(_ApxCellView.moved(_:)))
    g.minimumPressDuration = 0
    v.addGestureRecognizer(g)
    ui.addSubview(v); handle = v
  }

  // MARK: Layout

  private var trailing: CGFloat { insets.trailing + (arrow != nil ? 18 : 0) + (handle != nil ? 36 : 0) }
  private func badgeSize() -> CGSize { badgeNode?.size(.unspecified) ?? .zero }
  private func ask(_ w: CGFloat) -> ProposedViewSize {
    let b = badgeSize().width
    return ProposedViewSize(width: max(0, w - lead - insets.leading - trailing - (b > 0 ? b + 8 : 0)), height: nil)
  }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let w = p.width ?? 320, h = inside.size(ask(w)).height
    return CGSize(width: w, height: max(minimum, h + insets.top + insets.bottom))
  }
  private var rect = CGRect.zero
  override func arrange(_ r: CGRect) { setFrame(ui, r); rect = r; lay() }
  /// Everything inside, `shift` to the side. The actions behind it have the room that is left.
  private func lay() {
    let w = rect.width, h = rect.height, rtl = context.environment.layoutDirection == .rightToLeft
    func put(_ x: CGFloat, _ y: CGFloat, _ z: CGSize) -> CGRect { CGRect(x: (rtl ? w - x - z.width : x) + shift, y: y, width: z.width, height: z.height) }
    func set(_ v: UIView, _ f: CGRect) { if v.frame != f { if v.frame.isEmpty { UIView.performWithoutAnimation { v.frame = f } } else { v.frame = f } } }
    let p = ask(w), z = inside.size(p), y = max(insets.top, (h - z.height) / 2)
    let at = put(lead + insets.leading, y, z)
    inside.place(at, p)
    set(plate, CGRect(x: shift, y: 0, width: w, height: h))
    background?.place(CGRect(x: shift, y: 0, width: w, height: h))
    let d = ViewDimensions(node: inside, size: z), hair = 1 / max(1, ui.traitCollection.displayScale)
    let from = lead + insets.leading + max(0, d[explicit: .listRowSeparatorLeading] ?? 0), to = d[explicit: .listRowSeparatorTrailing].map { lead + insets.leading + $0 } ?? (look.isGrouped ? w : w - (look.kind == .plain ? 0 : insets.trailing))
    set(line, put(from, h - hair, CGSize(width: max(0, to - from), height: hair)))
    if let over { set(over, put(from, 0, CGSize(width: max(0, to - from), height: hair))) }
    var right = w - insets.trailing
    if let handle { set(handle, put(right - 28, 0, CGSize(width: 44, height: h))); right -= 36 }
    if let arrow { set(arrow, put(right - 10, 0, CGSize(width: 12, height: h))); right -= 18 }
    if let badgeNode { let b = badgeSize(); badgeNode.place(put(right - b.width, (h - b.height) / 2, b), .unspecified) }
    if let mark { set(mark, put(look.isRounded ? 12 : 8, 0, CGSize(width: 36, height: h))) }
    ui.actions?.lay(w, h, abs(shift))
  }

  // MARK: Taps

  /// What a tap on the row does: links, and buttons in it that have no style of their own. UNDOCUMENTED: all of them.
  private var buttons: [_ApxStyledButtonNode] {
    _apxInRow(inside, slot) { $0 is _ApxStyledButtonNode || $0 is _ApxRowLink }.compactMap { n in
      guard let b = n as? _ApxStyledButtonNode else { return nil }
      let e = b.context.environment; return e.buttonStyling == nil && e.isEnabled ? b : nil
    }
  }
  private var canPick: Bool {
    guard let c = rows?.list.choice, c.can(self, slot), trait(IsSelectionEnabledTraitKey.self) ?? true else { return false }
    // As documented for a split view, a tap chooses one row there although the selection holds several.
    return !c.isMany || isEditing || context.environment.columnChosen != nil
  }
  /// Of a `contextMenu(forSelectionType:)` around the list, if it is for the kind of values that the list has.
  private var selectionMenu: _ApxSelectionMenu? { rows?.list.context.environment.selectionMenu.flatMap { $0.type == rows?.list.choice?.type ? $0 : nil } }
  private var value: AnyHashable? { rows?.list.choice?.value(self, slot) }
  func menu() -> _ApxMenuTree? {
    guard let m = selectionMenu, let own = value, let c = rows?.list.choice else { return nil }
    return _ApxMenuTree(m.menu(isSelected ? c.all() : [own]), self)
  }
  var canTap: Bool { canPick || !isEditing && (selectionMenu?.primary != nil && value != nil || link?.leads ?? false || !buttons.isEmpty) }
  func tapped() {
    if canPick, let c = rows?.list.choice {
      if !isEditing, let only = c.only { only(self, slot) } else { c.tap(self, slot) }
      if !isEditing { context.environment.columnChosen?() }
    }
    if isEditing { return }
    if let m = selectionMenu, let p = m.primary, let own = value { p([own]); return }
    if let link, link.leads { link.follow() }
    for b in buttons { b.action.run() }
  }
  func marked() {
    if canPick { rows?.list.choice?.tap(self, slot) } else if canDelete { ui.open(leading: false) }
  }
  func delete() {
    guard let f = trait(OnDeleteTraitKey.self) ?? nil else { return }
    let i = slot.index
    withAnimation { f(IndexSet(integer: i)) }
  }
  func move(_ by: CGFloat, _ s: UIGestureRecognizer.State) { rows?.move(self, by, s) }
  /// One row at a time shows what is behind it.
  func opens(_ on: Bool) {
    guard let rows else { return }
    if on { if rows.opened !== self { rows.opened?.ui.close(); rows.opened = self } } else if rows.opened === self { rows.opened = nil }
  }
  override func end() { if isAlive { ui.close(animated: false); ui.closeMenu(); background?.end(); badgeNode?.end() }; super.end() }
}
/// The nodes of a kind that an element of a row is in, or that are in it. A button is above the view that is the element.
func _apxInRow(_ e: _ApxNode, _ s: _ApxSlot, _ isIt: (_ApxNode) -> Bool) -> [_ApxNode] {
  var n: _ApxNode? = e
  while let w = n as? _ApxWrapper { n = w.inside }
  while let x = n { if isIt(x) { return [x] }; if x === s.node { break }; n = x.parent }
  func below(_ n: _ApxNode) -> [_ApxNode] {
    if n is _ApxScrollNode { return [] }
    if isIt(n) { return [n] }
    return ((n as? _ApxWrapper).map { [$0.inside] } ?? []).flatMap(below) + n.children.flatMap(below)
  }
  return below(e)
}
private enum Indicator {}
extension EnvironmentValues {
  public var navigationIndicatorVisibility: Visibility { get { self[_ApxKey(Indicator.self, .automatic)] } set { self[_ApxKey(Indicator.self, .automatic)] = newValue } }
}
extension View {
  nonisolated public func navigationLinkIndicatorVisibility(_ visibility: Visibility) -> some View { environment(\.navigationIndicatorVisibility, visibility) }
}
func _apxRowLinks(_ e: _ApxNode, _ s: _ApxSlot) -> [_ApxRowLink] { _apxInRow(e, s) { $0 is _ApxRowLink } as! [_ApxRowLink] }
extension EnvironmentValues { private enum NoLines {}; var listRowSeparatorIsHidden: Bool { get { self[_ApxKey(NoLines.self, false)] } set { self[_ApxKey(NoLines.self, false)] = newValue } } }

final class _ApxCellView: _ApxSwipeBox {
  private var node: _ApxCellNode? { row as? _ApxCellNode }
  private var start = CGFloat(0)
  override init() {
    super.init()
    let m = _ApxMenuInteraction { [weak self] in self?.open = self?.node?.menu(); return self?.open }
    menu = m; addInteraction(m.interaction)
  }
  private var menu: _ApxMenuInteraction?, open: _ApxMenuTree?
  func closeMenu() { menu?.remove(); menu = nil; open = nil }
  required init?(coder: NSCoder) { fatalError("made in code only") }

  // A touch that no control in the row takes comes up to here.
  override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) {
    guard let node, node.shift == 0 else { return }
    if node.canTap { node.isPressed = true } else { super.touchesBegan(t, with: e) }
  }
  override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
    guard let node else { return }
    if node.shift != 0 { close(); return }
    guard node.isPressed else { super.touchesEnded(t, with: e); return }
    node.isPressed = false
    if let p = t.first?.location(in: self), bounds.insetBy(dx: -20, dy: -20).contains(p) { node.tapped() }
  }
  override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { node?.isPressed = false; super.touchesCancelled(t, with: e) }
  @objc func marked() { node?.marked() }
  @objc func moved(_ g: UILongPressGestureRecognizer) {
    let y = g.location(in: superview).y
    if g.state == .began { start = y }
    node?.move(y - start, g.state)
  }
}
#endif
