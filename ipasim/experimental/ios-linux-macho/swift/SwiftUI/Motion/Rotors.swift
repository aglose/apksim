// Rotors: lists of places through which who does not see the screen steps. Their content is worked out here; the kit's rotor, which steps, asks it.
import Foundation
#if canImport(UIKit)
import CoreGraphics
import UIKit
#endif

/// One place. `id`: of the view that is meant, by `id(_:)` or by `accessibilityRotorEntry(id:in:)`; without one it is text of the rotor's own view.
public struct _ApxRotorItem {
  var label: Text?, id: AnyHashable?, namespace: Namespace.ID?, range: Range<String.Index>?, prepare: () -> Void = {}
}
public protocol AccessibilityRotorContent {
  associatedtype Body: AccessibilityRotorContent
  @AccessibilityRotorContentBuilder @MainActor(unsafe) var body: Body { get }
  static func _makeEntries(content: _GraphValue<Self>, inputs: _AccessibilityRotorEntryInputs) -> _AccessibilityRotorEntryOutputs
  static func _entryCount(inputs: _AccessibilityRotorEntryInputs) -> Int?
#if !APX_CLIENT
  func _apxPartItems() -> [_ApxRotorItem]
#endif
}
// The engine of Apple's that asks these is not here.
public struct _AccessibilityRotorEntryInputs { var a = 0 }
public struct _AccessibilityRotorEntryOutputs { var a = 0 }
extension AccessibilityRotorContent {
  public static func _makeEntries(content: _GraphValue<Self>, inputs: _AccessibilityRotorEntryInputs) -> _AccessibilityRotorEntryOutputs { _apxNotRun("AccessibilityRotorContent._makeEntries") }
  public static func _entryCount(inputs: _AccessibilityRotorEntryInputs) -> Int? { nil }
  public func _apxPartItems() -> [_ApxRotorItem] { Body.self == Never.self ? [] : body._apxPartItems() }
}
extension Never: AccessibilityRotorContent {}
extension AccessibilityRotorContent where Body == Never { public var body: Never { fatalError("\(Self.self) has no body") } }

public struct AccessibilityRotorEntry<ID: Hashable>: AccessibilityRotorContent {
  public typealias Body = Never
  let item: _ApxRotorItem
  private init(_ l: Text?, _ id: ID?, _ n: Namespace.ID?, _ r: Range<String.Index>?, _ p: @escaping () -> Void) { item = _ApxRotorItem(label: l, id: id.map { AnyHashable($0) }, namespace: n, range: r, prepare: p) }
  public func _apxPartItems() -> [_ApxRotorItem] { [item] }
  public init(_ label: Text, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(label, id, nil, textRange, prepare) }
  public init(_ label: Text, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(label, id, namespace, textRange, prepare) }
  public init(_ labelKey: LocalizedStringKey, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(Text(labelKey), id, nil, textRange, prepare) }
  public init(_ labelKey: LocalizedStringKey, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(Text(labelKey), id, namespace, textRange, prepare) }
  @_disfavoredOverload public init<S: StringProtocol>(_ label: S, id: ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(Text(label), id, nil, textRange, prepare) }
  @_disfavoredOverload public init<S: StringProtocol>(_ label: S, id: ID, in namespace: Namespace.ID, textRange: Range<String.Index>? = nil, prepare: @escaping () -> Void = {}) { self.init(Text(label), id, namespace, textRange, prepare) }
}
extension AccessibilityRotorEntry where ID == Never {
  public init(_ label: Text? = nil, textRange: Range<String.Index>, prepare: @escaping () -> Void = {}) { self.init(label, nil, nil, textRange, prepare) }
  public init(_ labelKey: LocalizedStringKey, textRange: Range<String.Index>, prepare: @escaping () -> Void = {}) { self.init(Text(labelKey), nil, nil, textRange, prepare) }
  @_disfavoredOverload public init<S: StringProtocol>(_ label: S, textRange: Range<String.Index>, prepare: @escaping () -> Void = {}) { self.init(Text(label), nil, nil, textRange, prepare) }
}
/// Several entries, or those of one of two branches.
public struct _ApxRotorList: AccessibilityRotorContent {
  public typealias Body = Never
  let items: [_ApxRotorItem]
  public func _apxPartItems() -> [_ApxRotorItem] { items }
}
extension ForEach: AccessibilityRotorContent where Content: AccessibilityRotorContent {
  public func _apxPartItems() -> [_ApxRotorItem] { data.flatMap { content($0)._apxPartItems() } }
}
extension ForEach where Content: AccessibilityRotorContent {
  public init(_ data: Data, id: KeyPath<Data.Element, ID>, @AccessibilityRotorContentBuilder content: @escaping (Data.Element) -> Content) { self = .create(data, id: id, content: content) }
  public init(_ data: Data, @AccessibilityRotorContentBuilder content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { self = .create(data, content: content) }
  public init(_ data: Data, @AccessibilityRotorContentBuilder content: @escaping (Data.Element) -> Content) where Data == Range<Int>, ID == Int { self = .create(data, content: content) }
}
extension Group: AccessibilityRotorContent where Content: AccessibilityRotorContent {
  public func _apxPartItems() -> [_ApxRotorItem] { content._apxPartItems() }
  public init(@AccessibilityRotorContentBuilder content: () -> Content) { self.content = content() }
}
extension Optional: AccessibilityRotorContent where Wrapped: AccessibilityRotorContent {
  public typealias Body = Never
  public func _apxPartItems() -> [_ApxRotorItem] { map { $0._apxPartItems() } ?? [] }
}
@resultBuilder public struct AccessibilityRotorContentBuilder {
  public static func buildExpression<C: AccessibilityRotorContent>(_ content: C) -> C { content }
  public static func buildBlock<C: AccessibilityRotorContent>(_ content: C) -> C { content }
  @_disfavoredOverload public static func buildBlock<each C: AccessibilityRotorContent>(_ content: repeat each C) -> _ApxRotorList {
    var all: [_ApxRotorItem] = []
    repeat all += (each content)._apxPartItems()
    return _ApxRotorList(items: all)
  }
  public static func buildIf<C: AccessibilityRotorContent>(_ content: C?) -> C? { content }
  public static func buildEither<C: AccessibilityRotorContent>(first: C) -> _ApxRotorList { _ApxRotorList(items: first._apxPartItems()) }
  public static func buildEither<C: AccessibilityRotorContent>(second: C) -> _ApxRotorList { _ApxRotorList(items: second._apxPartItems()) }
  public static func buildLimitedAvailability<C: AccessibilityRotorContent>(_ content: C) -> _ApxRotorList { _ApxRotorList(items: content._apxPartItems()) }
}
/// The next place that is there, from `now` or, without one, from the end that the way begins at.
func _apxRotorStep<T>(from now: Int?, forward: Bool, count: Int, _ there: (Int) -> T?) -> (Int, T)? {
  var i = now.map { forward ? $0 + 1 : $0 - 1 } ?? (forward ? 0 : count - 1)
  while i >= 0 && i < count { if let v = there(i) { return (i, v) }; i += forward ? 1 : -1 }
  return nil
}

public struct AccessibilitySystemRotor: Sendable {
  enum Kind: Sendable { case link, visitedLink, heading(Int), boldText, italicText, underlineText, misspelledWord, image, textField, table, list, landmark }
  let kind: Kind
  public static func links(visited: Bool) -> AccessibilitySystemRotor { AccessibilitySystemRotor(kind: visited ? .visitedLink : .link) }
  public static func headings(level: AccessibilityHeadingLevel) -> AccessibilitySystemRotor { AccessibilitySystemRotor(kind: .heading(Int(level.rawValue))) }
  public static let links = AccessibilitySystemRotor(kind: .link), headings = AccessibilitySystemRotor(kind: .heading(0)), boldText = AccessibilitySystemRotor(kind: .boldText), italicText = AccessibilitySystemRotor(kind: .italicText)
  public static let underlineText = AccessibilitySystemRotor(kind: .underlineText), misspelledWords = AccessibilitySystemRotor(kind: .misspelledWord), images = AccessibilitySystemRotor(kind: .image)
  public static let textFields = AccessibilitySystemRotor(kind: .textField), tables = AccessibilitySystemRotor(kind: .table), lists = AccessibilitySystemRotor(kind: .list), landmarks = AccessibilitySystemRotor(kind: .landmark)
}
@frozen public enum AccessibilityHeadingLevel: UInt, Sendable { case unspecified, h1, h2, h3, h4, h5, h6 }

#if canImport(UIKit)
extension AccessibilitySystemRotor {
  var type: UIAccessibilityCustomRotor.SystemRotorType {
    switch kind {
    case .link: return .link
    case .visitedLink: return .visitedLink
    case .heading(let n): return [.heading, .headingLevel1, .headingLevel2, .headingLevel3, .headingLevel4, .headingLevel5, .headingLevel6][n]
    case .boldText: return .boldText
    case .italicText: return .italicText
    case .underlineText: return .underlineText
    case .misspelledWord: return .misspelledWord
    case .image: return .image
    case .textField: return .textField
    case .table: return .table
    case .list: return .list
    case .landmark: return .landmark
    }
  }
}
/// The view that an entry's id and namespace name.
private struct _ApxRotorPlace: ViewModifier {
  typealias Body = Never
  let id: AnyHashable, namespace: Namespace.ID
  static func _apxNode<C: View>(_ m: Self, _ c: C, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode {
    let n = old as? _ApxRotorPlaceNode ?? _ApxRotorPlaceNode(cx)
    n.context = cx; n.id = m.id; n.namespace = m.namespace; n.only(c, cx); return n
  }
}
private final class _ApxRotorPlaceNode: _ApxNode { var id: AnyHashable?, namespace: Namespace.ID? }

/// Steps through the entries as they are when it is asked.
private final class _ApxRotorSearch {
  weak var node: _ApxNode?, view: UIView?
  let items: () -> [_ApxRotorItem]
  private var last: Int?
  private weak var shown: UIView?
  init(_ n: _ApxNode, _ v: UIView, _ i: @escaping () -> [_ApxRotorItem]) { node = n; view = v; items = i }
  func search(_ p: UIAccessibilityCustomRotorSearchPredicate) -> UIAccessibilityCustomRotorItemResult? {
    guard let node, node.isAlive else { return nil }
    let all = items(), now = p.currentItem.targetElement as? UIView, forward = p.searchDirection == .next
    // Several entries may be ranges in the same text: then the last answer says which one it was.
    let at = now.flatMap { v in v === shown && last.map { $0 < all.count } ?? false ? last : all.firstIndex { place(of: $0, node, scrolls: false) === v } }
    let found = _apxRotorStep(from: at, forward: forward, count: all.count) { i -> UIView? in all[i].prepare(); return place(of: all[i], node, scrolls: true) }
    guard let (i, v) = found else { return nil }
    last = i; shown = v
    return UIAccessibilityCustomRotorItemResult(targetElement: v, targetRange: all[i].range.flatMap { range($0, v) })
  }
  private func place(of i: _ApxRotorItem, _ node: _ApxNode, scrolls: Bool) -> UIView? {
    guard let id = i.id else { return view.map { text(in: $0) ?? $0 } }
    if let v = find(id, i.namespace, node) { return v }
    if !scrolls || i.namespace != nil { return nil }
    // As documented for an entry with the id of something in a scroll view: that scrolls to it.
    if !node.isAlive { return nil }
    var all: [_ApxScrollNode] = []
    node.context.host.visit { if let s = $0 as? _ApxScrollNode, s.place(of: id) != nil { all.append(s) } }
    if all.isEmpty { return nil }
    for s in all { s.go(.id(id), nil, Transaction()) }
    node.context.host.flush()
    return find(id, nil, node)
  }
  private func find(_ id: AnyHashable, _ s: Namespace.ID?, _ node: _ApxNode) -> UIView? {
    if !node.isAlive { return nil }                            // the app's `prepare` may have taken it away, and so may the scrolling
    var r: UIView?
    node.context.host.visit { n in
      if r != nil { return }
      if let s { if let m = n as? _ApxRotorPlaceNode, m.id == id, m.namespace == s { r = shows(m) } }
      else if (n as? _ApxNamed)?.name == id { r = shows(n) } else if let m = (n as? _ApxNamedRows)?.made(id) { r = shows(m) }
    }
    return r
  }
  private func shows(_ n: _ApxNode) -> UIView? {
    for e in n.elements { if let v = first(e) { return v } }
    return nil
  }
  private func first(_ n: _ApxNode) -> UIView? { n.view ?? n.children.lazy.compactMap { self.first($0) }.first }
  private func text(in v: UIView) -> UIView? { v is UITextInput ? v : v.subviews.lazy.compactMap { self.text(in: $0) }.first }
  private func range(_ r: Range<String.Index>, _ v: UIView) -> UITextRange? {
    guard let t = v as? UITextInput & UIView, let all = t.textRange(from: t.beginningOfDocument, to: t.endOfDocument), let s = t.text(in: all), r.upperBound <= s.endIndex else { return nil }
    let n = NSRange(r, in: s)
    guard let a = t.position(from: t.beginningOfDocument, offset: n.location), let b = t.position(from: a, offset: n.length) else { return nil }
    return t.textRange(from: a, to: b)
  }
}
extension View {
  nonisolated private func _apxRotor(_ name: Text?, _ system: AccessibilitySystemRotor?, _ items: @escaping () -> [_ApxRotorItem]) -> some View {
    _apxSaying { n, v in
      let s = _ApxRotorSearch(n, v, items), search: UIAccessibilityCustomRotor.Search = { s.search($0) }
      v.accessibilityCustomRotors = (v.accessibilityCustomRotors ?? []) + [system.map { UIAccessibilityCustomRotor(systemType: $0.type, itemSearch: search) } ?? UIAccessibilityCustomRotor(name: name?.string(n.context.environment) ?? "", itemSearch: search)]
    }
  }
  nonisolated private func _apxRotor<E, ID: Hashable>(_ name: Text?, _ system: AccessibilitySystemRotor?, _ entries: [E], _ id: KeyPath<E, ID>, _ label: KeyPath<E, String>) -> some View {
    _apxRotor(name, system) { entries.map { _ApxRotorItem(label: Text(verbatim: $0[keyPath: label]), id: AnyHashable($0[keyPath: id])) } }
  }
  nonisolated private func _apxRotor(_ name: Text?, _ system: AccessibilitySystemRotor?, _ ranges: [Range<String.Index>]) -> some View { _apxRotor(name, system) { ranges.map { _ApxRotorItem(range: $0) } } }

  nonisolated public func accessibilityRotor<C: AccessibilityRotorContent>(_ label: Text, @AccessibilityRotorContentBuilder entries: @escaping () -> C) -> some View { _apxRotor(label, nil) { entries()._apxPartItems() } }
  nonisolated public func accessibilityRotor<E: Identifiable>(_ label: Text, entries: [E], entryLabel: KeyPath<E, String>) -> some View { _apxRotor(label, nil, entries, \.id, entryLabel) }
  nonisolated public func accessibilityRotor<E, ID: Hashable>(_ label: Text, entries: [E], entryID: KeyPath<E, ID>, entryLabel: KeyPath<E, String>) -> some View { _apxRotor(label, nil, entries, entryID, entryLabel) }
  nonisolated public func accessibilityRotor(_ label: Text, textRanges: [Range<String.Index>]) -> some View { _apxRotor(label, nil, textRanges) }
  nonisolated public func accessibilityRotor<C: AccessibilityRotorContent>(_ labelKey: LocalizedStringKey, @AccessibilityRotorContentBuilder entries: @escaping () -> C) -> some View { _apxRotor(Text(labelKey), nil) { entries()._apxPartItems() } }
  nonisolated public func accessibilityRotor<E: Identifiable>(_ labelKey: LocalizedStringKey, entries: [E], entryLabel: KeyPath<E, String>) -> some View { _apxRotor(Text(labelKey), nil, entries, \.id, entryLabel) }
  nonisolated public func accessibilityRotor<E, ID: Hashable>(_ labelKey: LocalizedStringKey, entries: [E], entryID: KeyPath<E, ID>, entryLabel: KeyPath<E, String>) -> some View { _apxRotor(Text(labelKey), nil, entries, entryID, entryLabel) }
  nonisolated public func accessibilityRotor(_ labelKey: LocalizedStringKey, textRanges: [Range<String.Index>]) -> some View { _apxRotor(Text(labelKey), nil, textRanges) }
  @_disfavoredOverload nonisolated public func accessibilityRotor<S: StringProtocol, C: AccessibilityRotorContent>(_ label: S, @AccessibilityRotorContentBuilder entries: @escaping () -> C) -> some View { _apxRotor(Text(label), nil) { entries()._apxPartItems() } }
  @_disfavoredOverload nonisolated public func accessibilityRotor<S: StringProtocol, E: Identifiable>(_ label: S, entries: [E], entryLabel: KeyPath<E, String>) -> some View { _apxRotor(Text(label), nil, entries, \.id, entryLabel) }
  @_disfavoredOverload nonisolated public func accessibilityRotor<S: StringProtocol, E, ID: Hashable>(_ label: S, entries: [E], entryID: KeyPath<E, ID>, entryLabel: KeyPath<E, String>) -> some View { _apxRotor(Text(label), nil, entries, entryID, entryLabel) }
  @_disfavoredOverload nonisolated public func accessibilityRotor<S: StringProtocol>(_ label: S, textRanges: [Range<String.Index>]) -> some View { _apxRotor(Text(label), nil, textRanges) }
  nonisolated public func accessibilityRotor<C: AccessibilityRotorContent>(_ systemRotor: AccessibilitySystemRotor, @AccessibilityRotorContentBuilder entries: @escaping () -> C) -> some View { _apxRotor(nil, systemRotor) { entries()._apxPartItems() } }
  nonisolated public func accessibilityRotor<E: Identifiable>(_ systemRotor: AccessibilitySystemRotor, entries: [E], entryLabel: KeyPath<E, String>) -> some View { _apxRotor(nil, systemRotor, entries, \.id, entryLabel) }
  nonisolated public func accessibilityRotor<E, ID: Hashable>(_ systemRotor: AccessibilitySystemRotor, entries: [E], entryID: KeyPath<E, ID>, entryLabel: KeyPath<E, String>) -> some View { _apxRotor(nil, systemRotor, entries, entryID, entryLabel) }
  nonisolated public func accessibilityRotor(_ systemRotor: AccessibilitySystemRotor, textRanges: [Range<String.Index>]) -> some View { _apxRotor(nil, systemRotor, textRanges) }
  nonisolated public func accessibilityRotorEntry<ID: Hashable>(id: ID, in namespace: Namespace.ID) -> some View { modifier(_ApxRotorPlace(id: AnyHashable(id), namespace: namespace)) }
}
#endif
