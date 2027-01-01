// Generics, protocols and what a value turns out to be at run time.
protocol Shape { associatedtype Unit; var area: Double { get }; static var name: String { get }; func unit() -> Unit }
extension Shape { var twice: Double { area * 2 }; func describe() -> String { "\(Self.name) of \(area)" } }
struct Square: Shape, Equatable { var side: Double; var area: Double { side * side }; static var name: String { "square" }; func unit() -> Int { 4 } }
struct Circle: Shape { var radius: Double; var area: Double { 3 * radius * radius }; static let name = "circle"; func unit() -> String { "pi" } }
class Animal { var legs: Int { 4 }; func sound() -> String { "..." }; required init() {} }
final class Dog: Animal { override func sound() -> String { "woof" } }
class Bird: Animal { override var legs: Int { 2 } }
class Box<T> { var value: T; init(_ v: T) { value = v }; func map<U>(_ f: (T) -> U) -> Box<U> { Box<U>(f(value)) } }
final class LabeledBox<T: CustomStringConvertible>: Box<T> { var label: String { "box of \(value)" } }
struct Pair<A, B> { var a: A; var b: B; struct Inner<C> { var c: C; var types: String { "\(A.self) \(B.self) \(C.self)" } } }
extension Pair: Equatable where A: Equatable, B: Equatable {}
extension Pair: CustomStringConvertible where A: CustomStringConvertible { var description: String { "<\(a.description), \(b)>" } }
protocol Named { var name: String { get } }
protocol Greeter: AnyObject, Named { func greet() -> String }
extension Greeter { func greet() -> String { "hello from \(name)" } }
final class Person: Greeter, Hashable {
  let name: String
  init(_ n: String) { name = n }
  static func == (a: Person, b: Person) -> Bool { a.name == b.name }
  func hash(into h: inout Hasher) { h.combine(name) }
}
enum Tree<T> { case leaf; indirect case node(Tree, T, Tree) }
extension Tree where T: Comparable {
  func inserting(_ v: T) -> Tree {
    guard case let .node(l, x, r) = self else { return .node(.leaf, v, .leaf) }
    return v < x ? .node(l.inserting(v), x, r) : .node(l, x, r.inserting(v))
  }
  var sorted: [T] { if case let .node(l, x, r) = self { return l.sorted + [x] + r.sorted } else { return [] } }
}
func total<each S: Shape>(_ s: repeat each S) -> Double { var t = 0.0; repeat t += (each s).area; return t }
func smallest<C: Collection>(_ c: C) -> C.Element? where C.Element: Comparable { c.min() }
func some(_ n: Double) -> some Shape { Square(side: n) }

func generics() {
  expect(Square(side: 3).describe(), "square of 9.0")
  let shapes: [any Shape] = [Square(side: 1), Circle(radius: 1), some(2)]
  expect(shapes.map(\.area).reduce(0, +), 8)
  expect(shapes.map { $0.describe() }.joined(separator: ";"), "square of 1.0;circle of 3.0;square of 4.0")
  func opened<S: Shape>(_ s: S) -> String { "\(S.self) \(S.Unit.self) \(s.unit())" }
  expect(shapes.map { opened($0) }, ["Square Int 4", "Circle String pi", "Square Int 4"])
  expect(total(Square(side: 1), Circle(radius: 1), Square(side: 2)), 8, "parameter packs")
  expect(Box(20).map { "\($0 + 1)" }.map { Array($0) }.value, ["2", "1"])
  expect(LabeledBox([1, 2]).label, "box of [1, 2]")
  expect(Pair<Int, String>.Inner(c: 1.5).types, "Int String Double")
  expect(Pair(a: 1, b: "x"), Pair(a: 1, b: "x"))
  expect("\(Pair(a: 1, b: [2: true]))", "<1, [2: true]>")
  expect([5, 2, 8, 1].reduce(Tree<Int>.leaf) { $0.inserting($1) }.sorted, [1, 2, 5, 8])
  expect(smallest(["b", "a"][...]), "a")
  expect((MemoryLayout<Pair<Int8, Int64>>.size, MemoryLayout<Int?>.size, MemoryLayout<Person?>.size, MemoryLayout<any Shape>.size) == (16, 9, 8, 40), true)
  expect("\(type(of: Box(Pair(a: 1, b: "s"))))", "Box<Pair<Int, String>>")
  expect(String(reflecting: Pair<Int, [String: Bool?]>.Inner<Never>.self),
         "CheckSwift.Pair<Swift.Int, Swift.Dictionary<Swift.String, Swift.Optional<Swift.Bool>>>.Inner<Swift.Never>")
}

func casts() {
  let things: [Any] = [1, 2.5, "s", Square(side: 2), Dog(), Person("Ada"), [1, 2], ["a": 1], Optional<Int>.none as Any, (1, "t"), { 7 } as () -> Int]
  expect(things.compactMap { $0 as? Int }, [1])
  expect(things.compactMap { $0 as? [Int] }, [[1, 2]])
  expect(things.compactMap { ($0 as? any Shape)?.area }, [4])
  expect(things.compactMap { ($0 as? Animal)?.sound() }, ["woof"])
  expect(things.compactMap { ($0 as? any Greeter)?.greet() }, ["hello from Ada"])
  expect(things.compactMap { ($0 as? any Named)?.name }, ["Ada"])
  expect(things.compactMap { ($0 as? AnyHashable) }.count, 7, "hashable ones")
  expect(things.compactMap { ($0 as? (Int, String))?.1 }, ["t"])
  expect(things.compactMap { ($0 as? () -> Int)?() }, [7])
  expect(things.compactMap { ($0 as? any CustomStringConvertible)?.description }.prefix(3).joined(separator: ","), "1,2.5,s")
  let a: Animal = Dog()
  expect(a is Dog, true); expect(a is Bird, false); expect((a as? Bird) == nil, true); expect((a as! Dog).legs, 4)
  let kinds: [Animal.Type] = [Dog.self, Bird.self]
  expect(kinds.map { $0.init().legs }, [4, 2])
  expect(kinds.map { "\($0)" }, ["Dog", "Bird"])
  expect((Dog.self as Any) is Animal.Type, true); expect((Int.self as Any.Type) is any Named.Type, false)
  expect((["a": 1, "b": 2] as [String: Any]) as? [String: Int], ["a": 1, "b": 2])
  expect(([1, "x"] as [Any]) as? [Int], nil)
  expect(AnyHashable(1) == AnyHashable(1.0), true, "the same number")
  expect((AnyHashable(3 as Int8) as? Int8), 3)
  let nested: Int?? = .some(nil)
  expect((nested as Any) as? Int, nil)
  expect(_typeName(type(of: Optional(Person("x")) as Any), qualified: false), "Optional<Person>")
  expect(_typeByName("Si") == Int.self, true)
  expect("\(_typeByName("10CheckSwift6SquareV") ?? Never.self)", "Square")
}
