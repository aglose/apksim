// The values that a stack shows, one on top of the other: a path of the app's, or the stack's own.
import Foundation

public struct NavigationPath: Equatable {
  var items: [AnyHashable] = []
  public init() {}
  public init<S: Sequence>(_ elements: S) where S.Element: Hashable { items = elements.map { AnyHashable($0) } }
  public init<S: Sequence>(_ elements: S) where S.Element: Hashable & Decodable & Encodable { items = elements.map { AnyHashable($0) } }
  public init(_ codable: CodableRepresentation) { items = codable.items }
  public var count: Int { items.count }
  public var isEmpty: Bool { items.isEmpty }
  public mutating func append<V: Hashable>(_ value: V) { items.append((value as? AnyHashable) ?? AnyHashable(value)) }
  public mutating func append<V: Hashable & Decodable & Encodable>(_ value: V) { items.append((value as? AnyHashable) ?? AnyHashable(value)) }
  public mutating func removeLast(_ k: Int = 1) { items.removeLast(k) }
  /// nil when a value on the path cannot be encoded.
  public var codable: CodableRepresentation? { items.allSatisfy { $0.base is any Codable } ? CodableRepresentation(items: items) : nil }

  /// UNDOCUMENTED: a list of the type's name and the value as JSON, the last one first.
  public struct CodableRepresentation: Codable, Equatable {
    var items: [AnyHashable]
    init(items: [AnyHashable]) { self.items = items }
    public init(from decoder: Decoder) throws {
      var c = try decoder.unkeyedContainer(), all: [AnyHashable] = []
      while !c.isAtEnd {
        let name = try c.decode(String.self), json = try c.decode(String.self)
        guard let t = _typeByName(name) as? any (Decodable & Hashable).Type else {
          throw DecodingError.dataCorruptedError(in: c, debugDescription: "\(name) is not a type that a NavigationPath can hold")
        }
        func value<T: Decodable & Hashable>(_: T.Type) throws -> AnyHashable { AnyHashable(try JSONDecoder().decode(T.self, from: Data(json.utf8))) }
        all.append(try value(t))
      }
      items = all.reversed()
    }
    public func encode(to encoder: Encoder) throws {
      var c = encoder.unkeyedContainer()
      for i in items.reversed() {
        guard let v = i.base as? any Encodable, let name = _mangledTypeName(type(of: i.base)) else {
          throw EncodingError.invalidValue(i.base, EncodingError.Context(codingPath: c.codingPath, debugDescription: "a value of the path that cannot be encoded"))
        }
        try c.encode(name)
        try c.encode(String(decoding: try JSONEncoder().encode(v), as: UTF8.self))
      }
    }
  }
}

/// A path of whatever type the app has.
struct _ApxPathAccess {
  let values: () -> [AnyHashable], append: (AnyHashable) -> Bool, removeLast: (Int) -> Void
  init(_ b: Binding<NavigationPath>) {
    values = { b.wrappedValue.items }
    append = { b.wrappedValue.items.append($0); return true }
    removeLast = { b.wrappedValue.items.removeLast(min($0, b.wrappedValue.items.count)) }
  }
  init<D: MutableCollection & RandomAccessCollection & RangeReplaceableCollection>(_ b: Binding<D>) where D.Element: Hashable {
    values = { b.wrappedValue.map { AnyHashable($0) } }
    append = { v in guard let v = v.base as? D.Element ?? v as? D.Element else { return false }; b.wrappedValue.append(v); return true }
    removeLast = { b.wrappedValue.removeLast(Swift.min($0, b.wrappedValue.count)) }
  }
}
extension NavigationPath: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { _apxSame(a.items, b.items) } }
extension NavigationPath.CodableRepresentation: _ApxComparable { static func same(_ a: Self, _ b: Self) -> Bool { _apxSame(a.items, b.items) } }
