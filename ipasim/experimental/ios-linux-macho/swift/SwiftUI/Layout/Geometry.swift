// Axes, edges, points and alignment guides.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

@frozen public enum Axis: Int8, CaseIterable, Sendable {
  case horizontal, vertical
  @frozen public struct Set: OptionSet, Sendable {
    public typealias Element = Axis.Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public static let horizontal = Set(rawValue: 1)
    public static let vertical = Set(rawValue: 2)
  }
}
@frozen public enum Edge: Int8, CaseIterable, Sendable {
  case top, leading, bottom, trailing
  @frozen public struct Set: OptionSet, Sendable {
    public typealias Element = Edge.Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public init(_ e: Edge) { rawValue = 1 << e.rawValue }
    public static let top = Set(.top)
    public static let leading = Set(.leading)
    public static let bottom = Set(.bottom)
    public static let trailing = Set(.trailing)
    public static let all = Set(rawValue: 15)
    public static let horizontal = Set(rawValue: 10)
    public static let vertical = Set(rawValue: 5)
  }
}
@frozen public enum HorizontalEdge: Int8, CaseIterable, Codable, Sendable {
  case leading, trailing
  @frozen public struct Set: OptionSet, Sendable {
    public typealias Element = HorizontalEdge.Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public init(_ edge: HorizontalEdge) { rawValue = 1 << edge.rawValue }
    public static let leading = Set(.leading)
    public static let trailing = Set(.trailing)
    public static let all = Set(rawValue: 3)
  }
}
@frozen public enum VerticalEdge: Int8, CaseIterable, Codable, Sendable {
  case top, bottom
  @frozen public struct Set: OptionSet, Sendable {
    public typealias Element = VerticalEdge.Set
    public let rawValue: Int8
    public init(rawValue: Int8) { self.rawValue = rawValue }
    public init(_ edge: VerticalEdge) { rawValue = 1 << edge.rawValue }
    public static let top = Set(.top)
    public static let bottom = Set(.bottom)
    public static let all = Set(rawValue: 3)
  }
}
@frozen public struct EdgeInsets: Equatable, Sendable {
  public var top: CGFloat
  public var leading: CGFloat
  public var bottom: CGFloat
  public var trailing: CGFloat
  @inlinable public init(top: CGFloat, leading: CGFloat, bottom: CGFloat, trailing: CGFloat) { self.top = top; self.leading = leading; self.bottom = bottom; self.trailing = trailing }
  @inlinable public init() { self.init(top: 0, leading: 0, bottom: 0, trailing: 0) }
  public init(_all all: CGFloat) { self.init(top: all, leading: all, bottom: all, trailing: all) }
}
@frozen public struct UnitPoint: Hashable, Codable, Sendable {
  public var x: CGFloat
  public var y: CGFloat
  @inlinable public init() { self.init(x: 0, y: 0) }
  @inlinable public init(x: CGFloat, y: CGFloat) { self.x = x; self.y = y }
  public static let zero = UnitPoint()
  public static let center = UnitPoint(x: 0.5, y: 0.5)
  public static let leading = UnitPoint(x: 0, y: 0.5)
  public static let trailing = UnitPoint(x: 1, y: 0.5)
  public static let top = UnitPoint(x: 0.5, y: 0)
  public static let bottom = UnitPoint(x: 0.5, y: 1)
  public static let topLeading = UnitPoint(x: 0, y: 0)
  public static let topTrailing = UnitPoint(x: 1, y: 0)
  public static let bottomLeading = UnitPoint(x: 0, y: 1)
  public static let bottomTrailing = UnitPoint(x: 1, y: 1)
}

// MARK: Alignment

public protocol AlignmentID { static func defaultValue(in context: ViewDimensions) -> CGFloat }
/// What `_ApxNode.guide` is asked for.
public enum _ApxGuide { case horizontal(any AlignmentID.Type), vertical(any AlignmentID.Type) }

/// A type with its conformance takes two words, and an alignment in an app has room for one that is no reference (LayoutProbe): the
/// address of an entry that stays for good, one for each type.
@frozen @usableFromInline struct _ApxAlignmentKey: Equatable, @unchecked Sendable {
  private final class Entry { let id: any AlignmentID.Type; init(_ i: any AlignmentID.Type) { id = i } }
  nonisolated(unsafe) private static var known: [ObjectIdentifier: UInt] = [:]
  /// The lowest bit is 1 in a vertical one: `alignmentGuide` in an app hands on nothing but this word.
  @usableFromInline let bits: UInt
  init(bits: UInt) { self.bits = bits }
  init(_ id: any AlignmentID.Type, vertical: Bool) {
    let axis: UInt = vertical ? 1 : 0
    _apxLock.lock(); defer { _apxLock.unlock() }
    if let b = Self.known[ObjectIdentifier(id)] { bits = b | axis; return }
    let b = UInt(bitPattern: Unmanaged.passRetained(Entry(id)).toOpaque())
    Self.known[ObjectIdentifier(id)] = b
    bits = b | axis
  }
  var isVertical: Bool { bits & 1 == 1 }
  var id: any AlignmentID.Type { Unmanaged<Entry>.fromOpaque(UnsafeRawPointer(bitPattern: bits & ~1)!).takeUnretainedValue().id }
}
@frozen public struct HorizontalAlignment: Equatable, Sendable {
  @usableFromInline let key: _ApxAlignmentKey
  @inlinable public var _apxKey: Int { Int(bitPattern: key.bits) }
  var id: any AlignmentID.Type { key.id }
  public init(_ id: any AlignmentID.Type) { key = _ApxAlignmentKey(id, vertical: false) }
  private enum Leading: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { 0 } }
  private enum Center: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.width / 2 } }
  private enum Trailing: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.width } }
  private enum SeparatorLeading: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { 0 } }
  private enum SeparatorTrailing: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.width } }
  public static let leading = HorizontalAlignment(Leading.self)
  public static let center = HorizontalAlignment(Center.self)
  public static let trailing = HorizontalAlignment(Trailing.self)
  public static let listRowSeparatorLeading = HorizontalAlignment(SeparatorLeading.self)
  public static let listRowSeparatorTrailing = HorizontalAlignment(SeparatorTrailing.self)
}
@frozen public struct VerticalAlignment: Equatable, Sendable {
  @usableFromInline let key: _ApxAlignmentKey
  @inlinable public var _apxKey: Int { Int(bitPattern: key.bits) }
  var id: any AlignmentID.Type { key.id }
  public init(_ id: any AlignmentID.Type) { key = _ApxAlignmentKey(id, vertical: true) }
  private enum Top: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { 0 } }
  private enum Center: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height / 2 } }
  private enum Bottom: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height } }
  enum FirstBaseline: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height } }
  enum LastBaseline: AlignmentID { static func defaultValue(in d: ViewDimensions) -> CGFloat { d.height } }
  public static let top = VerticalAlignment(Top.self)
  public static let center = VerticalAlignment(Center.self)
  public static let bottom = VerticalAlignment(Bottom.self)
  public static let firstTextBaseline = VerticalAlignment(FirstBaseline.self)
  public static let lastTextBaseline = VerticalAlignment(LastBaseline.self)
}
@frozen public struct Alignment: Equatable, Sendable {
  public var horizontal: HorizontalAlignment
  public var vertical: VerticalAlignment
  @inlinable public init(horizontal: HorizontalAlignment, vertical: VerticalAlignment) { self.horizontal = horizontal; self.vertical = vertical }
  public static let center = Alignment(horizontal: .center, vertical: .center)
  public static let leading = Alignment(horizontal: .leading, vertical: .center)
  public static let trailing = Alignment(horizontal: .trailing, vertical: .center)
  public static let top = Alignment(horizontal: .center, vertical: .top)
  public static let bottom = Alignment(horizontal: .center, vertical: .bottom)
  public static let topLeading = Alignment(horizontal: .leading, vertical: .top)
  public static let topTrailing = Alignment(horizontal: .trailing, vertical: .top)
  public static let bottomLeading = Alignment(horizontal: .leading, vertical: .bottom)
  public static let bottomTrailing = Alignment(horizontal: .trailing, vertical: .bottom)
  public static let centerFirstTextBaseline = Alignment(horizontal: .center, vertical: .firstTextBaseline)
  public static let centerLastTextBaseline = Alignment(horizontal: .center, vertical: .lastTextBaseline)
  public static let leadingFirstTextBaseline = Alignment(horizontal: .leading, vertical: .firstTextBaseline)
  public static let leadingLastTextBaseline = Alignment(horizontal: .leading, vertical: .lastTextBaseline)
  public static let trailingFirstTextBaseline = Alignment(horizontal: .trailing, vertical: .firstTextBaseline)
  public static let trailingLastTextBaseline = Alignment(horizontal: .trailing, vertical: .lastTextBaseline)
}

/// The size of a view and where its guides are in it. Without a node: a container's own.
public struct ViewDimensions: Equatable {
  let node: _ApxNode?, size: CGSize
  init(node: _ApxNode?, size: CGSize) { self.node = node; self.size = size }
  public var width: CGFloat { size.width }
  public var height: CGFloat { size.height }
  public subscript(guide: HorizontalAlignment) -> CGFloat { self[explicit: guide] ?? guide.id.defaultValue(in: self) }
  public subscript(guide: VerticalAlignment) -> CGFloat { self[explicit: guide] ?? guide.id.defaultValue(in: self) }
  public subscript(explicit guide: HorizontalAlignment) -> CGFloat? { node?.guide(.horizontal(guide.id), self) }
  public subscript(explicit guide: VerticalAlignment) -> CGFloat? { node?.guide(.vertical(guide.id), self) }
  public static func == (a: ViewDimensions, b: ViewDimensions) -> Bool { a.node === b.node && a.size == b.size }
}
extension Alignment {
  /// Where a view of these dimensions goes in a box of `size` at the origin.
  func origin(of d: ViewDimensions, in size: CGSize) -> CGPoint {
    let own = ViewDimensions(node: nil, size: size)
    return CGPoint(x: own[horizontal] - d[horizontal], y: own[vertical] - d[vertical])
  }
}
