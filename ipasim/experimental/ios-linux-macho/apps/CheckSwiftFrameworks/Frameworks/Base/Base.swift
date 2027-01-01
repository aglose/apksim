// A framework that promises its interface and not its layouts (library evolution), as binary ones do: who uses it learns sizes,
// field offsets and vtables from it when it runs.
import Foundation

public struct Point { public var x: Double, y: Double; var hidden = [1, 2, 3]; public init(x: Double, y: Double) { self.x = x; self.y = y }
  public var sum: Int { hidden.reduce(0, +) } }
public enum Kind { case plain, tagged(String), far(Point) }
public protocol Drawable { associatedtype Ink = String; func draw() -> String; func ink() -> Ink; static var layers: Int { get } }
extension Drawable { public func draw() -> String { "default \(Self.layers)" }; public static var layers: Int { 1 } }
extension Drawable where Ink == String { public func ink() -> String { "black" } }

open class Node {
  public var name: String; var children: [Node] = []; public private(set) weak var parent: Node?
  public init(_ name: String) { self.name = name }
  open func title() -> String { "node \(name)" }
  open var weight: Int { 1 + children.reduce(0) { $0 + $1.weight } }
  public final func add(_ n: Node) { n.parent = self; children.append(n) }
  open class func make() -> Node { Node("made") }
  public nonisolated(unsafe) static var ended = 0
  deinit { Node.ended += 1 }
}
open class Control: NSObject {
  public var value = 7; public var label = "control"
  public required override init() { super.init() }
  @objc open func activate() -> Int { value }
  @objc open dynamic func press() -> Int { activate() * 2 }
  open func plain() -> String { label }
}
open class Holder<T> { public var held: T; public init(_ t: T) { held = t }; open func text() -> String { "\(held)" } }
public func describe<T: Drawable>(_ t: T) -> String { "\(T.self): \(t.draw()) in \(t.ink())" }
public func press(_ c: AnyObject) -> Int { (c as? Control)?.press() ?? -1 }
@inlinable public func twice<T>(_ t: T, _ f: (T) throws -> T) rethrows -> T { try f(f(t)) }
public struct Trouble: Error { public let code: Int }
public func risky(_ n: Int) throws -> Point { if n < 0 { throw Trouble(code: n) }; return Point(x: Double(n), y: 0) }
public actor Tally { var n = 0; public init() {}; public func add(_ by: Int) -> Int { n += by; return n } }
public func later(_ n: Int) async throws -> Int { await Task.yield(); if n == 0 { throw Trouble(code: 0) }; return n + 1 }
