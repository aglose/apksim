struct Address: Codable, Equatable { var street: String; var number: Int?; var tags: [String: [Double]] }
struct Customer: Codable, Equatable {
  enum Level: String, Codable, CaseIterable { case basic, gold }
  enum Contact: Codable, Equatable { case mail(String), phone(country: Int, number: String), none }
  var name: String, level: Level, address: Address, contacts: [Contact]
  @Clamped(0...10) var stars = 3
  enum CodingKeys: String, CodingKey { case name = "full_name", level, address, contacts }
}
@propertyWrapper struct Clamped<T: Comparable>: Equatable {
  private var value: T; let range: ClosedRange<T>
  init(wrappedValue: T, _ r: ClosedRange<T>) { range = r; value = min(max(wrappedValue, r.lowerBound), r.upperBound) }
  var wrappedValue: T { get { value } set { value = min(max(newValue, range.lowerBound), range.upperBound) } }
  var projectedValue: String { "\(value) of \(range)" }
}
@dynamicMemberLookup struct Lens<Root> {
  var root: Root
  subscript<T>(dynamicMember path: WritableKeyPath<Root, T>) -> T { get { root[keyPath: path] } set { root[keyPath: path] = newValue } }
}

func keyPaths() {
  var c = Customer(name: "Ada", level: .gold, address: Address(street: "Main", number: 7, tags: ["x": [1, 2]]), contacts: [.none])
  let street = \Customer.address.street, number = \Customer.address.number
  expect(c[keyPath: street], "Main")
  c[keyPath: street] = "Side"
  expect(c.address.street, "Side")
  expect(c[keyPath: \.address.number!], 7); expect(c[keyPath: \.address.number?.description.count], 1)
  expect((\Customer.address).appending(path: \.street) == street, true)
  expect(c[keyPath: \.address.tags["x"]![1]], 2)
  let any: [AnyKeyPath] = [street, number, \Customer.name.count, \[Int].first, \String.self]
  expect(any.map { "\(type(of: $0).rootType)" }, ["Customer", "Customer", "Customer", "Array<Int>", "String"])
  expect(any.compactMap { c[keyPath: $0] as? String }, ["Side"])
  expect(Set(any).count, 5)
  expect(["bb", "a"].map(\.count), [2, 1])
  let boxed = Box([1, 2, 3])
  boxed[keyPath: \Box<[Int]>.value[1]] = 20
  expect(boxed.value, [1, 20, 3])
  expect((\Person.name as AnyKeyPath) is ReferenceWritableKeyPath<Person, String>, false)
  var lens = Lens(root: c)
  lens.address.street = "Lens"
  expect(lens.root.address.street, "Lens")
  expect("\(\Customer.address.street)", "\\Customer.address.street")
  c.stars = 99
  expect(c.stars, 10); expect(c.$stars, "10 of 0...10")
}

// A coder without Foundation: to a tree of dictionaries, arrays and plain values, and back.
indirect enum Node: Equatable { case object([String: Node]), list([Node]), value(String), null }
final class Slot { var node: Node = .null; var children: [(String?, Slot)] = []; var kind = 0
  func built() -> Node { kind == 1 ? .object(Dictionary(children.map { ($0.0!, $0.1.built()) }) { $1 }) : kind == 2 ? .list(children.map { $0.1.built() }) : node }
  func child(_ key: String?) -> Slot { let s = Slot(); children.append((key, s)); return s }
}
struct TreeEncoder: Encoder, SingleValueEncodingContainer, UnkeyedEncodingContainer {
  var slot = Slot(), codingPath: [any CodingKey] = [], userInfo: [CodingUserInfoKey: Any] = [:], list = false
  var count: Int { slot.children.count }
  struct Keyed<K: CodingKey>: KeyedEncodingContainerProtocol {
    var slot: Slot, codingPath: [any CodingKey] = []
    mutating func encodeNil(forKey k: K) { _ = slot.child(k.stringValue) }
    mutating func encode<T: Encodable>(_ v: T, forKey k: K) throws { try TreeEncoder.put(v, slot.child(k.stringValue), codingPath + [k]) }
    mutating func nestedContainer<N: CodingKey>(keyedBy: N.Type, forKey k: K) -> KeyedEncodingContainer<N> {
      let s = slot.child(k.stringValue); s.kind = 1; return KeyedEncodingContainer(Keyed<N>(slot: s)) }
    mutating func nestedUnkeyedContainer(forKey k: K) -> any UnkeyedEncodingContainer { let s = slot.child(k.stringValue); s.kind = 2; return TreeEncoder(slot: s, list: true) }
    mutating func superEncoder() -> any Encoder { TreeEncoder(slot: slot.child("super")) }
    mutating func superEncoder(forKey k: K) -> any Encoder { TreeEncoder(slot: slot.child(k.stringValue)) }
  }
  static func put<T: Encodable>(_ v: T, _ s: Slot, _ path: [any CodingKey]) throws {
    if let p = v as? any LosslessStringConvertible { s.node = .value(p.description) } else { try v.encode(to: TreeEncoder(slot: s, codingPath: path)) }
  }
  func container<K: CodingKey>(keyedBy: K.Type) -> KeyedEncodingContainer<K> { slot.kind = 1; return KeyedEncodingContainer(Keyed<K>(slot: slot, codingPath: codingPath)) }
  func unkeyedContainer() -> any UnkeyedEncodingContainer { slot.kind = 2; return TreeEncoder(slot: slot, list: true) }
  func singleValueContainer() -> any SingleValueEncodingContainer { self }
  mutating func encodeNil() { if list { _ = slot.child(nil) } }
  mutating func encode<T: Encodable>(_ v: T) throws { try TreeEncoder.put(v, list ? slot.child(nil) : slot, codingPath) }
  mutating func nestedContainer<N: CodingKey>(keyedBy: N.Type) -> KeyedEncodingContainer<N> { let s = slot.child(nil); s.kind = 1; return KeyedEncodingContainer(Keyed<N>(slot: s)) }
  mutating func nestedUnkeyedContainer() -> any UnkeyedEncodingContainer { let s = slot.child(nil); s.kind = 2; return TreeEncoder(slot: s, list: true) }
  mutating func superEncoder() -> any Encoder { TreeEncoder(slot: slot.child(nil)) }
}
struct TreeDecoder: Decoder, UnkeyedDecodingContainer {
  struct Single: SingleValueDecodingContainer {
    var node: Node, codingPath: [any CodingKey]
    func decodeNil() -> Bool { node == .null }
    func decode<T: Decodable>(_ t: T.Type) throws -> T { try TreeDecoder.get(t, node, codingPath) }
  }
  var node: Node, codingPath: [any CodingKey] = [], userInfo: [CodingUserInfoKey: Any] = [:], currentIndex = 0
  var items: [Node] { if case let .list(l) = node { return l } else { return [] } }
  var count: Int? { items.count }; var isAtEnd: Bool { currentIndex >= items.count }
  func wrong(_ type: Any.Type) -> DecodingError { .typeMismatch(type, .init(codingPath: codingPath, debugDescription: "found \(node)")) }
  static func get<T: Decodable>(_ type: T.Type, _ n: Node, _ path: [any CodingKey]) throws -> T {
    let d = TreeDecoder(node: n, codingPath: path)
    if let plain = type as? any LosslessStringConvertible.Type {
      guard case let .value(s) = n, let v = plain.init(s) as? T else { throw d.wrong(type) }
      return v
    }
    return try T(from: d)
  }
  struct Keyed<K: CodingKey>: KeyedDecodingContainerProtocol {
    var object: [String: Node], codingPath: [any CodingKey]
    var allKeys: [K] { object.keys.compactMap { K(stringValue: $0) } }
    func contains(_ k: K) -> Bool { object[k.stringValue] != nil }
    func need(_ k: K) throws -> Node {
      guard let n = object[k.stringValue] else { throw DecodingError.keyNotFound(k, .init(codingPath: codingPath, debugDescription: "no \(k.stringValue)")) }
      return n
    }
    func decodeNil(forKey k: K) throws -> Bool { try need(k) == .null }
    func decode<T: Decodable>(_ t: T.Type, forKey k: K) throws -> T { try TreeDecoder.get(t, need(k), codingPath + [k]) }
    func nestedContainer<N: CodingKey>(keyedBy: N.Type, forKey k: K) throws -> KeyedDecodingContainer<N> { try TreeDecoder(node: need(k)).container(keyedBy: N.self) }
    func nestedUnkeyedContainer(forKey k: K) throws -> any UnkeyedDecodingContainer { TreeDecoder(node: try need(k)) }
    func superDecoder() throws -> any Decoder { TreeDecoder(node: object["super"] ?? .null) }
    func superDecoder(forKey k: K) throws -> any Decoder { TreeDecoder(node: try need(k)) }
  }
  func container<K: CodingKey>(keyedBy: K.Type) throws -> KeyedDecodingContainer<K> {
    guard case let .object(o) = node else { throw wrong([String: Any].self) }
    return KeyedDecodingContainer(Keyed<K>(object: o, codingPath: codingPath))
  }
  func unkeyedContainer() throws -> any UnkeyedDecodingContainer { if case .list = node { return self }; throw wrong([Any].self) }
  func singleValueContainer() -> any SingleValueDecodingContainer { Single(node: node, codingPath: codingPath) }
  mutating func next() -> Node { defer { currentIndex += 1 }; return items[currentIndex] }
  mutating func decodeNil() throws -> Bool { if items[currentIndex] == .null { currentIndex += 1; return true }; return false }
  mutating func decode<T: Decodable>(_ t: T.Type) throws -> T { try TreeDecoder.get(t, next(), codingPath) }
  mutating func nestedContainer<N: CodingKey>(keyedBy: N.Type) throws -> KeyedDecodingContainer<N> { try TreeDecoder(node: next()).container(keyedBy: N.self) }
  mutating func nestedUnkeyedContainer() throws -> any UnkeyedDecodingContainer { TreeDecoder(node: next()) }
  mutating func superDecoder() throws -> any Decoder { TreeDecoder(node: next()) }
}

func codable() {
  let c = Customer(name: "Ada", level: .gold, address: Address(street: "Main", number: nil, tags: ["x": [1, 2.5]]),
                   contacts: [.mail("a@b"), .phone(country: 44, number: "123"), .none])
  let slot = Slot()
  do {
    try c.encode(to: TreeEncoder(slot: slot))
    let tree = slot.built()
    guard case let .object(o) = tree else { expect("no object", ""); return }
    expect(o["full_name"], .value("Ada")); expect(o["stars"], nil)
    expect(o["contacts"], .list([.object(["mail": .object(["_0": .value("a@b")])]),
                                 .object(["phone": .object(["country": .value("44"), "number": .value("123")])]), .object(["none": .object([:])])]))
    expect(try Customer(from: TreeDecoder(node: tree)), c)
    var broken = o
    broken["address"] = .object(["street": .value("x"), "number": .value("seven"), "tags": .object([:])])
    do { _ = try Customer(from: TreeDecoder(node: .object(broken))); expect("no error", "") }
    catch DecodingError.typeMismatch(let type, let context) { expect("\(type) at \(context.codingPath.map(\.stringValue))", "Int at [\"address\", \"number\"]") }
    broken["address"] = nil
    do { _ = try Customer(from: TreeDecoder(node: .object(broken))); expect("no error", "") }
    catch DecodingError.keyNotFound(let key, _) { expect(key.stringValue, "address") }
  } catch { expect("\(error)", "") }
}
