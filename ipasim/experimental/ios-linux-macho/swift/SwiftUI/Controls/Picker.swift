// Picker: the options are the elements of its content, read from nodes that are not shown themselves, and the style says with what they are.
#if canImport(UIKit)
import CoreGraphics
import Foundation
import UIKit

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: View {
  public typealias Body = Never
  let selection: Binding<SelectionValue>, others: [Binding<SelectionValue>], label: Label, content: Content
  var current: AnyView?
  nonisolated init(_ s: Binding<SelectionValue>, _ l: Label, _ c: Content) { selection = s; others = []; label = l; content = c }
  nonisolated public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) { self.init(selection, label(), content()) }
  nonisolated public init(selection: Binding<SelectionValue>, label: Label, @ViewBuilder content: () -> Content) { self.init(selection, label, content()) }
  nonisolated public init<T: View>(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> T) {
    self.init(selection, label(), content()); current = AnyView(currentValueLabel())
  }
  /// Shows what all have; a choice sets all.
  nonisolated public init<C: RandomAccessCollection>(sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
    let all = sources.map { $0[keyPath: selection] }
    precondition(!all.isEmpty, "a Picker needs a source")
    self.selection = all[0]; others = Array(all.dropFirst()); self.label = label(); self.content = content()
  }
  public static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxPickerNode<SelectionValue> ?? _ApxPickerNode(cx)
    n.context = cx; n.isWaiting = false
    n.selection = v.selection; n.others = v.others; n.label = AnyView(v.label); n.current = v.current
    n.take(v.content); return n
  }
}
extension Picker where Label == Text {
  nonisolated public init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { self.init(selection, Text(titleKey), content()) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { self.init(selection, Text(title), content()) }
}
extension Picker where Label == SwiftUI.Label<Text, Image> {
  nonisolated public init(_ titleKey: LocalizedStringKey, systemImage: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { self.init(selection, SwiftUI.Label(titleKey, systemImage: systemImage), content()) }
  @_disfavoredOverload nonisolated public init<S: StringProtocol>(_ title: S, systemImage: String, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) { self.init(selection, SwiftUI.Label(title, systemImage: systemImage), content()) }
}

// MARK: Styles

public protocol PickerStyle {}
public struct DefaultPickerStyle: PickerStyle { nonisolated public init() {} }
public struct InlinePickerStyle: PickerStyle { nonisolated public init() {} }
public struct MenuPickerStyle: PickerStyle { nonisolated public init() {} }
public struct SegmentedPickerStyle: PickerStyle { nonisolated public init() {} }
public struct WheelPickerStyle: PickerStyle { nonisolated public init() {} }
public struct PaletteSelectionEffect: Equatable, Sendable {
  enum Kind: Equatable, Sendable { case automatic, custom, variant(SymbolVariants) }
  let kind: Kind
  public static var automatic: PaletteSelectionEffect { PaletteSelectionEffect(kind: .automatic) }
  public static var custom: PaletteSelectionEffect { PaletteSelectionEffect(kind: .custom) }
  public static func symbolVariant(_ variant: SymbolVariants) -> PaletteSelectionEffect { PaletteSelectionEffect(kind: .variant(variant)) }
}
extension View { nonisolated public func paletteSelectionEffect(_ effect: PaletteSelectionEffect) -> some View { environment(\.paletteEffect, effect) } }
public struct PalettePickerStyle: PickerStyle { nonisolated public init() {} }
public struct NavigationLinkPickerStyle: PickerStyle { nonisolated public init() {} }
extension PickerStyle where Self == DefaultPickerStyle { @inlinable nonisolated public static var automatic: DefaultPickerStyle { DefaultPickerStyle() } }
extension PickerStyle where Self == InlinePickerStyle { @inlinable nonisolated public static var inline: InlinePickerStyle { InlinePickerStyle() } }
extension PickerStyle where Self == MenuPickerStyle { @inlinable nonisolated public static var menu: MenuPickerStyle { MenuPickerStyle() } }
extension PickerStyle where Self == SegmentedPickerStyle { @inlinable nonisolated public static var segmented: SegmentedPickerStyle { SegmentedPickerStyle() } }
extension PickerStyle where Self == WheelPickerStyle { @inlinable nonisolated public static var wheel: WheelPickerStyle { WheelPickerStyle() } }
extension PickerStyle where Self == PalettePickerStyle { @inlinable nonisolated public static var palette: PalettePickerStyle { PalettePickerStyle() } }
extension PickerStyle where Self == NavigationLinkPickerStyle { @inlinable nonisolated public static var navigationLink: NavigationLinkPickerStyle { NavigationLinkPickerStyle() } }

/// Outside of a menu `automatic` is the menu and `palette` the segments.
enum _ApxPickerLook { case automatic, menu, palette, segments, wheel, inline, link }
extension EnvironmentValues {
  private enum Look {}
  private enum Effect {}
  var pickerLook: _ApxPickerLook { get { self[_ApxKey(Look.self, .automatic)] } set { self[_ApxKey(Look.self, .automatic)] = newValue } }
  var paletteEffect: PaletteSelectionEffect { get { self[_ApxKey(Effect.self, .automatic)] } set { self[_ApxKey(Effect.self, .automatic)] = newValue } }
}
extension View {
  nonisolated public func pickerStyle<S: PickerStyle>(_ style: S) -> some View {
    let look: _ApxPickerLook
    switch style {
    case is SegmentedPickerStyle: look = .segments
    case is PalettePickerStyle: look = .palette
    case is MenuPickerStyle: look = .menu
    case is WheelPickerStyle: look = .wheel
    case is InlinePickerStyle: look = .inline
    case is NavigationLinkPickerStyle: look = .link
    default: look = .automatic
    }
    return environment(\.pickerLook, look)
  }
}

// MARK: The node

extension _ApxNode {
  /// For an element: the id of the row in the nearest ForEach around it.
  func rowID(below top: _ApxNode? = nil) -> AnyHashable? {
    var x = self
    while true {
      if let w = x as? _ApxWrapper { x = w.inside; continue }
      guard let p = x.parent, p !== top else { return nil }
      if let r = p as? _ApxRowSource, let i = p.children.firstIndex(where: { $0 === x }) { return r.rowID(i) }
      x = p
    }
  }
}

/// One choice; the id is its place.
struct _ApxOption: Identifiable {
  let id: Int, node: _ApxNode, title: String, image: UIImage?, isEnabled: Bool
}
final class _ApxPickerNode<V: Hashable>: _ApxNode, _ApxActionNode {
  var selection: Binding<V>?, others: [Binding<V>] = [], label = AnyView(EmptyView()), current: AnyView?
  private let holder: _ApxNode
  private var isMaking = false
  override init(_ cx: _ApxContext) { holder = _ApxNode(cx); super.init(cx); holder.parent = self }
  func take<C: View>(_ c: C) {
    isMaking = true
    holder.context = context.inside; holder.only(c, context.inside)
    isMaking = false
    update()
  }
  override func dropped() { if !isWaiting && !isMaking { invalidate() } }          // another option, or another title of one
  override func end() { holder.end(); super.end() }

  /// The tag of an option; without one, the id of its row in a ForEach.
  private func value(_ n: _ApxNode) -> V? {
    if case .tagged(let v)? = n.trait(TagValueTraitKey<V>.self) { return v }
    return n.rowID(below: holder)?.base as? V
  }
  private func all() -> [(option: _ApxOption, value: V)] {
    holder.elements.compactMap { n in value(n).map { (n, $0) } }.enumerated().map { i, o in
      let (n, v) = o
      return (_ApxOption(id: i, node: n, title: _apxTitle(n), image: _apxPicture(n) as? UIImage, isEnabled: n.context.environment.isEnabled), v)
    }
  }
  private func choose(_ v: V) { selection?.wrappedValue = v; for b in others { b.wrappedValue = v } }
  /// The one that all the bindings have.
  private var chosen: V? { let v = selection?.wrappedValue; return others.allSatisfy { $0.wrappedValue == v } ? v : nil }

  override func update() {
    isMaking = true; defer { isMaking = false }
    let list = all()
    let v = _apxTracking(self) { chosen }
    let at = list.firstIndex { $0.value == v }
    let look = context.environment.pickerLook, row = context.rowsOnDemand
    let body = _ApxPickerBody(look: look, isRow: row, options: list.map(\.option), chosen: at, label: label, current: current,
                              choose: { [weak self] i in if let self, i < list.count { self.choose(list[i].value) } }, action: { [weak self] in self?.action ?? _ApxAction(title: "") })
    only(body, context)
  }
  var action: _ApxAction {
    let v = chosen
    let look = context.environment.pickerLook, e = context.environment
    var a = _ApxAction(title: children.first.flatMap(Self.name) ?? "", children: all().map { o in
      var a = _ApxAction(title: o.option.title, image: o.option.image, isOn: o.value == v, isEnabled: o.option.isEnabled, run: { [weak self] in self?.choose(o.value) })
      if look == .palette { _apxPalette(&a, o.option.node, e.paletteEffect, o.option.node.context.environment.tint == nil ? nil : o.option.node.context.environment.tintColorNow) }
      return a
    // Documented: as a menu it is a submenu within another one.
    }, isInline: look != .menu)
    a.isPalette = look == .palette
    return a
  }
  private static func name(_ n: _ApxNode) -> String? { if n is _ApxControlLabelNode { return _apxTitle(n) }; for c in n.children { if let s = name(c) { return s } }; return nil }
}

struct _ApxPickerBody: View {
  let look: _ApxPickerLook, isRow: Bool, options: [_ApxOption], chosen: Int?, label: AnyView, current: AnyView?, choose: (Int) -> Void, action: () -> _ApxAction
  @Environment(\.isEnabled) private var isEnabled
  @Environment(\.tintStyle) private var tint
  @Environment(\.labelsAreHidden) private var isHidden
  var body: some View {
    switch look {
    case .menu, .automatic:
      // UNDOCUMENTED: gray in a row, in the tint color elsewhere, and there without the label.
      let button = _ApxOpens(isPicker: true, menu: { _ApxMenuTree({ var a = action(); a.isInline = true; return [a] }, $0) }) { open in _ApxPress(action: open) { _ in value(isRow || !isEnabled ? AnyShapeStyle(Color.secondary) : tint) } }
      if isRow { _ApxControlRow(label) { button } } else { HStack(spacing: 0) { _ApxControlLabel(label: label, isHidden: true); button }.modifier(_ApxNamedControl()) }
    case .segments, .palette:
      HStack(spacing: 0) { _ApxControlLabel(label: label, isHidden: true); _ApxSegments(options: options, chosen: chosen, choose: choose) }.modifier(_ApxNamedControl())
    case .wheel: wheel
    case .inline:
      if isRow {
        if !isHidden { label }
        ForEach(options) { o in _ApxOptionRow(option: o, isOn: o.id == chosen) { choose(o.id) } }
      } else { wheel }
    case .link:
      NavigationLink { _ApxPickerPage(options: options, chosen: chosen, label: label, choose: choose) } label: {
        HStack(spacing: 8) { _ApxControlLabel(label: label, isHidden: isHidden); Spacer(minLength: 0); shown.foregroundStyle(.secondary) }
      }
    }
  }
  private var wheel: some View { HStack(spacing: 8) { _ApxControlLabel(label: label, isHidden: isHidden); _ApxWheel(options: options, chosen: chosen, choose: choose) }.modifier(_ApxNamedControl()) }
  private var shown: some View {
    Group {
      if let current { current } else if let chosen {
        let o = options[chosen]
        if o.title.isEmpty, let i = o.image { Image(uiImage: i) } else { Text(verbatim: o.title) }
      } else { Text(verbatim: "") }
    }
  }
  private func value(_ s: AnyShapeStyle) -> some View {
    HStack(spacing: 4) { shown; Image(systemName: "chevron.up.chevron.down").imageScale(.small) }.foregroundStyle(s)
  }
}
/// An option as a row with a checkmark.
struct _ApxOptionRow: View {
  let option: _ApxOption, isOn: Bool, choose: () -> Void
  var body: some View {
    Button(action: choose) {
      HStack(spacing: 8) {
        if option.title.isEmpty { _VariadicView_Children.Element(node: option.node) } else { Text(verbatim: option.title).foregroundStyle(.primary) }
        Spacer(minLength: 0)
        if isOn { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.tint) }
      }
    }.disabled(!option.isEnabled).accessibilityAddTraits(isOn ? .isSelected : [])
  }
}
/// Where the navigation link of a picker leads: goes back after the choice.
struct _ApxPickerPage: View {
  let options: [_ApxOption], chosen: Int?, label: AnyView, choose: (Int) -> Void
  @Environment(\.dismiss) private var dismiss
  var body: some View {
    List { ForEach(options) { o in _ApxOptionRow(option: o, isOn: o.id == chosen) { choose(o.id); dismiss() } } }
  }
}

// MARK: Segments

struct _ApxSegments: View {
  typealias Body = Never
  let options: [_ApxOption], chosen: Int?, choose: (Int) -> Void
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxSegmentsNode ?? _ApxSegmentsNode(v, cx)
    n.context = cx; n.value = v; n.setUp(); return n
  }
}
final class _ApxSegmentsNode: _ApxValueNode<UISegmentedControl> {
  var value: _ApxSegments
  init(_ v: _ApxSegments, _ cx: _ApxContext) {
    value = v; super.init(UISegmentedControl(items: []), cx)
    on(ui, .valueChanged, -10) { [weak self] in guard let self else { return }; self.value.choose(self.ui.selectedSegmentIndex); self.syncLater() }
  }
  func setUp() {
    let o = value.options
    var changed = false
    while ui.numberOfSegments > o.count { ui.removeSegment(at: ui.numberOfSegments - 1, animated: false); changed = true }
    for (i, x) in o.enumerated() {
      let picture = x.title.isEmpty ? x.image : nil
      if i >= ui.numberOfSegments {
        if let picture { ui.insertSegment(with: picture, at: i, animated: false) } else { ui.insertSegment(withTitle: x.title, at: i, animated: false) }
        changed = true
      } else if let picture { if ui.imageForSegment(at: i) !== picture { ui.setImage(picture, forSegmentAt: i); changed = true } } else if ui.titleForSegment(at: i) != x.title { ui.setTitle(x.title, forSegmentAt: i); changed = true }
      ui.setEnabled(x.isEnabled, forSegmentAt: i)
    }
    ui.isEnabled = context.environment.isEnabled
    if changed { sizeChanged() }
    sync()
  }
  override func sync() { let i = value.chosen ?? UISegmentedControl.noSegment; if ui.selectedSegmentIndex != i { ui.selectedSegmentIndex = i } }
  override func measure(_ p: ProposedViewSize) -> CGSize {
    let s = ui.intrinsicContentSize
    return CGSize(width: p.width.map { $0 == .infinity ? $0 : max($0, 0) } ?? s.width, height: s.height)
  }
}

// MARK: The wheel

struct _ApxWheel: View {
  typealias Body = Never
  let options: [_ApxOption], chosen: Int?, choose: (Int) -> Void
  static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxWheelNode ?? _ApxWheelNode(cx)
    n.context = cx; n.wheel.take(v); return n
  }
}
final class _ApxWheelNode: _ApxLeaf<UIPickerView> {
  let wheel = _ApxWheelSource()
  init(_ cx: _ApxContext) {
    super.init(UIPickerView(), cx)
    wheel.view = ui; wheel.node = self; ui.dataSource = wheel; ui.delegate = wheel
  }
  /// UNDOCUMENTED: the height, that of a UIPickerView; it is as wide as it is let.
  override func measure(_ p: ProposedViewSize) -> CGSize { CGSize(width: p.width ?? 320, height: min(p.height ?? 216, 216)) }
}
final class _ApxWheelSource: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
  private var value: _ApxWheel?
  weak var view: UIPickerView?
  weak var node: _ApxNode?
  func take(_ v: _ApxWheel) {
    let same = value.map { $0.options.map(\.title) == v.options.map(\.title) } ?? false
    value = v
    if !same { view?.reloadAllComponents() }
    view?.isUserInteractionEnabled = node?.context.environment.isEnabled ?? true
    show(animated: same)
  }
  private func show(animated: Bool) { if let i = value?.chosen, let view, view.selectedRow(inComponent: 0) != i { view.selectRow(i, inComponent: 0, animated: animated && view.window != nil) } }
  func numberOfComponents(in v: UIPickerView) -> Int { 1 }
  func pickerView(_ v: UIPickerView, numberOfRowsInComponent c: Int) -> Int { value?.options.count ?? 0 }
  func pickerView(_ v: UIPickerView, viewForRow r: Int, forComponent c: Int, reusing old: UIView?) -> UIView {
    let o = value!.options[r]
    if o.title.isEmpty, let i = o.image { let v = UIImageView(image: i); v.contentMode = .center; v.tintColor = .label; return v }
    let l = old as? UILabel ?? UILabel()
    l.text = o.title; l.textAlignment = .center; l.font = .systemFont(ofSize: 21); l.textColor = .label
    return l
  }
  func pickerView(_ v: UIPickerView, didSelectRow r: Int, inComponent c: Int) {
    value?.choose(r)
    node?.after(.change) { [weak self] in self?.show(animated: true) }
  }
}
#endif
