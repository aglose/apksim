// A framework that the app is linked with and that the runner does not have.
import Foundation

public struct Reading { public var value: Int; public init(value: Int) { self.value = value } }
public protocol Sensor { func read() -> Reading; func reset() }
extension Sensor { public func reset() {} }
open class Station: NSObject { open var name = "station"; open func report() -> String { name } }
public final class Center {
  public init() {}
  public var limit = 5
  public static func prepare(limit: Int) {}
  public static func current() -> Center { Center() }
  public func fetch() async throws -> Int { 1 }
}
public func makeNothing(_ done: @escaping (Int) -> Void) {}
public func makeNumber() -> Int { 5 }
