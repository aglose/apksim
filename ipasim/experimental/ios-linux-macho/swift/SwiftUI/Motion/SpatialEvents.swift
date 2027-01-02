// SpatialEventGesture: all fingers on a view, one by one.
#if canImport(UIKit)
import CoreGraphics
import Foundation

public struct SpatialEventCollection: Collection, Equatable {
  public struct Event: Identifiable, Equatable {
    public struct ID: Hashable, Sendable { let finger: ObjectIdentifier }
    /// There are fingers only: a mouse is one too.
    public enum Kind: Hashable, Sendable { case touch, directPinch, indirectPinch, pointer }
    public enum Phase: Hashable, Sendable { case active, ended, cancelled }
    public let id: ID
    public var timestamp: TimeInterval
    public var kind: Kind
    public var phase: Phase
    public var modifierKeys: EventModifiers
    public var location: CGPoint
  }
  public struct Index: Comparable, Hashable { let n: Int; public static func < (a: Index, b: Index) -> Bool { a.n < b.n } }
  var all: [Event] = []
  public var startIndex: Index { Index(n: 0) }
  public var endIndex: Index { Index(n: all.count) }
  public func index(after i: Index) -> Index { Index(n: i.n + 1) }
  public subscript(position: Index) -> Event { all[position.n] }
  public subscript(index: Event.ID) -> Event? { all.first { $0.id == index } }
}
/// Active while a finger is down, with those that are, and those that just left once more.
public struct SpatialEventGesture: Gesture {
  public typealias Value = SpatialEventCollection
  public typealias Body = Never
  public let coordinateSpace: CoordinateSpace
  public init(coordinateSpace: any CoordinateSpaceProtocol = .local) { self.coordinateSpace = coordinateSpace.coordinateSpace }
  public static func _apxGesture(_ g: Self, _ old: AnyObject?, _ n: _ApxNode, _ at: Int) -> _ApxMachine<SpatialEventCollection> { let m = old as? _ApxSpatial ?? _ApxSpatial(); m.space = g.coordinateSpace; return m }
}
private final class _ApxSpatial: _ApxMachine<SpatialEventCollection> {
  var space = CoordinateSpace.local
  override func feed(_ f: _ApxFingers) {
    if isDone || f.all.isEmpty { return }
    set(.init(all: f.all.map { .init(id: .init(finger: $0.id), timestamp: f.time, kind: .touch, phase: $0.isUp ? .ended : .active, modifierKeys: [], location: f.place($0.at, space)) }), f.down.isEmpty ? .ended : .active)
  }
}
#endif
