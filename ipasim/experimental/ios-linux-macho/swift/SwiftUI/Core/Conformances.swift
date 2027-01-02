// Protocols that the documentation lists for types which are written elsewhere: what is a line or two for each. UNDOCUMENTED, unless said
// otherwise: the words of a description and the form a value is encoded in. The latter is ours alone, for what an app reads back itself.
#if canImport(UIKit)
import CoreTransferable
import Foundation
import Observation
import UIKit
import UniformTypeIdentifiers

// MARK: Codable. Those whose parts say it all are declared so where they are written.

/// By the name of a case.
private func encoded<T>(_ v: T, to e: any Encoder) throws { var c = e.singleValueContainer(); try c.encode("\(v)") }
private func decoded<T>(_ d: any Decoder, of all: [T]) throws -> T {
  let c = try d.singleValueContainer(), name = try c.decode(String.self)
  guard let v = all.first(where: { "\($0)" == name }) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "no \(T.self) is called \(name)") }
  return v
}
extension Font.TextStyle: Codable {
  public init(from decoder: any Decoder) throws { self = try decoded(decoder, of: Self.allCases) }
  public func encode(to encoder: any Encoder) throws { try encoded(self, to: encoder) }
}
extension Text.DateStyle: Codable {
  public init(from decoder: any Decoder) throws { kind = try decoded(decoder, of: [.time, .date, .relative, .offset, .timer]) }
  public func encode(to encoder: any Encoder) throws { try encoded(kind, to: encoder) }
}

// MARK: Descriptions

extension Axis: CustomStringConvertible { public var description: String { self == .horizontal ? "horizontal" : "vertical" } }
extension Color.ResolvedHDR: CustomStringConvertible { public var description: String { headroom.map { "\(color), headroom: \($0)" } ?? "\(color)" } }
extension DropProposal: CustomDebugStringConvertible { public var debugDescription: String { "DropProposal(operation: \(operation))" } }
extension KeyPress: CustomDebugStringConvertible {
  public var debugDescription: String { "KeyPress(phase: \(phase.debugDescription), key: \(String(reflecting: key.character)), characters: \(String(reflecting: characters)), modifiers: \(modifiers.rawValue))" }
}
extension KeyPress.Phases: CustomDebugStringConvertible {
  public var debugDescription: String { "[" + [(KeyPress.Phases.down, "down"), (.repeat, "repeat"), (.up, "up")].filter { contains($0.0) }.map(\.1).joined(separator: ", ") + "]" }
}
extension ScrollGeometry: CustomDebugStringConvertible {
  public var debugDescription: String { "ScrollGeometry(contentOffset: \(contentOffset), contentSize: \(contentSize), contentInsets: \(contentInsets), containerSize: \(containerSize))" }
}
extension ScrollPhase: CustomDebugStringConvertible {
  public var debugDescription: String {
    switch self { case .idle: "idle"; case .tracking: "tracking"; case .interacting: "interacting"; case .decelerating: "decelerating"; case .animating: "animating" }
  }
}
extension Animation: CustomReflectable { public var customMirror: Mirror { Mirror(self, children: ["base": base]) } }

// MARK: Comparing

extension ToolbarItemVisibilityPriority: Comparable { public static func < (a: Self, b: Self) -> Bool { a.level < b.level } }
extension SpatialEventCollection.Event: Hashable {
  public func hash(into h: inout Hasher) { h.combine(id); h.combine(timestamp); h.combine(kind); h.combine(phase); h.combine(modifierKeys.rawValue); h.combine(location.x); h.combine(location.y) }
}

// MARK: Colors and shapes

extension Color.ResolvedHDR: Animatable {
  /// The headroom is that of the end from the start: one of the two colors may have none.
  public var animatableData: Color.Resolved.AnimatableData { get { color.animatableData } set { color.animatableData = newValue } }
}
extension Color.ResolvedHDR: ShapeStyle {
  public typealias Resolved = Never
  /// The screen here shows nothing brighter than white.
  public static func _apxFill(_ s: Self, _ e: EnvironmentValues, level: Int) -> _ApxFill { Color.Resolved._apxFill(s.color, e, level: level) }
}
extension Color: Transferable {
  /// Its parts, as in no other environment than the usual one. UNDOCUMENTED: the type of the data, so no other program reads it.
  public static var transferRepresentation: some TransferRepresentation {
    DataRepresentation<Color>(contentType: _apxColorType, exporting: { c in try JSONEncoder().encode(c.resolve(in: EnvironmentValues())) },
                              importing: { d in Color(try JSONDecoder().decode(Color.Resolved.self, from: d)) })
  }
}
private let _apxColorType = UTType(exportedAs: "dev.apksim.swiftui.color")
/// As the button of a usual size draws it: the automatic one is a rounded rectangle, whose radius is that of the button.
extension ButtonBorderShape: InsettableShape {
  public func path(in rect: CGRect) -> Path {
    switch kind {
    case .automatic, .rounded(nil): RoundedRectangle(cornerRadius: 8).path(in: rect)
    case .rounded(let r?): RoundedRectangle(cornerRadius: r).path(in: rect)
    case .capsule: Capsule().path(in: rect)
    case .circle: Circle().path(in: rect)
    }
  }
  public func inset(by amount: CGFloat) -> some InsettableShape { _ApxBorderInset(shape: self, amount: amount) }
}
private struct _ApxBorderInset: InsettableShape {
  var shape: ButtonBorderShape, amount: CGFloat
  var animatableData: CGFloat { get { amount } set { amount = newValue } }
  func path(in rect: CGRect) -> Path {
    let r = rect.insetBy(dx: min(amount, rect.width / 2), dy: min(amount, rect.height / 2))
    switch shape.kind {
    case .automatic, .rounded(nil): return RoundedRectangle(cornerRadius: max(0, 8 - amount)).path(in: r)
    case .rounded(let c?): return RoundedRectangle(cornerRadius: max(0, c - amount)).path(in: r)
    default: return shape.path(in: r)
    }
  }
  func inset(by more: CGFloat) -> Self { Self(shape: shape, amount: amount + more) }
}

// MARK: ModifiedContent, whose two halves are both of the kind

extension ModifiedContent: Animatable where Content: Animatable, Modifier: Animatable {
  public var animatableData: AnimatablePair<Content.AnimatableData, Modifier.AnimatableData> {
    get { .init(content.animatableData, modifier.animatableData) }
    set { content.animatableData = newValue.first; modifier.animatableData = newValue.second }
  }
}
extension ModifiedContent: VisualEffect where Content: VisualEffect, Modifier: VisualEffect {
  public static func _apxPart(_ e: Self) -> [_ApxVisualStep] { Content._apxPart(e.content) + Modifier._apxPart(e.modifier) }
}
/// No pointer hovers over the screen of a phone, so that no effect of a hover is ever asked for.
extension ModifiedContent: HoverEffectContent where Content: HoverEffectContent, Modifier: HoverEffectContent {}
extension ModifiedContent: CustomHoverEffect where Content: CustomHoverEffect, Modifier: CustomHoverEffect { public typealias Body = Never }
extension HoverEffect: CustomHoverEffect { public typealias Body = Never }

// MARK: Content that is nothing, several or repeated

extension EmptyView: Commands {}
extension EmptyView: ToolbarContent {
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode { let n = old as? _ApxPartList ?? _ApxPartList(cx); n.context = cx; return n }
}
extension EmptyView: CustomizableToolbarContent {}
extension ToolbarOverflowMenu: CustomizableToolbarContent {}
extension TupleContent: Commands where repeat each Content: Commands {}
extension TupleContent: AccessibilityRotorContent where repeat each Content: AccessibilityRotorContent {
  public func _apxPartItems() -> [_ApxRotorItem] { var all: [_ApxRotorItem] = []; repeat all += (each content)._apxPartItems(); return all }
}
/// Items by the ids of their elements: one that moves keeps its state.
extension ForEach: ToolbarContent where Content: ToolbarContent {
  public static func _apxPartOfToolbar(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxPartEach<ID> ?? _ApxPartEach(cx), was = n.made
    n.context = cx; n.made = [:]
    var all: [_ApxPartNode] = []
    for e in s.data {
      let id = s.id(e)
      guard n.made[id] == nil else { _apxGap("two elements of a ForEach with the id \(id)"); continue }
      let part = Content._apxPartOfToolbar(s.content(e), was[id], cx)
      n.made[id] = part; all.append(part)
    }
    n.set(all); return n
  }
}
private final class _ApxPartEach<ID: Hashable>: _ApxPartNode { var made: [ID: _ApxPartNode] = [:] }
extension ForEach: CustomizableToolbarContent where Content: CustomizableToolbarContent {}
extension ForEach where Content: ToolbarContent {
  nonisolated public init(_ data: Data, id: KeyPath<Data.Element, ID>, @ToolbarContentBuilder content: @escaping (Data.Element) -> Content) { self = .create(data, id: id, content: content) }
  nonisolated public init(_ data: Data, @ToolbarContentBuilder content: @escaping (Data.Element) -> Content) where ID == Data.Element.ID, Data.Element: Identifiable { self = .create(data, content: content) }
}

// MARK: Reserved regions

/// The screen here has no hinge and nothing that covers a part of it: `GeometryProxy.reservedRegions` finds none, and nobody makes one.
extension ReservedRegion: Identifiable, Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public struct ID: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    let n: Int
    public var description: String { "\(n)" }
    public var debugDescription: String { "ReservedRegion.ID(\(n))" }
    public var customMirror: Mirror { Mirror(self, children: ["n": n]) }
  }
  public static func == (a: Self, b: Self) -> Bool { a.id == b.id && a.kind == b.kind && a.frame == b.frame && a.margins == b.margins && a.isActive == b.isActive }
  public func hash(into h: inout Hasher) { h.combine(id); h.combine(kind); h.combine(isActive) }
  public var description: String { "\(kind) at \(frame)" }
  public var debugDescription: String { "ReservedRegion(id: \(id), kind: \(kind), frame: \(frame), margins: \(margins), isActive: \(isActive))" }
  public var customMirror: Mirror { Mirror(self, children: ["id": id, "kind": kind, "frame": frame, "margins": margins, "isActive": isActive]) }
}
extension ReservedRegion.Kind: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  public var description: String { _apx.name }
  public var debugDescription: String { "ReservedRegion.Kind.\(_apx.name)" }
  public var customMirror: Mirror { Mirror(self, children: ["name": _apx.name]) }
}
extension ReservedRegion.QueryOptions: Hashable {}
#endif
