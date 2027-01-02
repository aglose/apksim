// What an app compiled by Xcode takes for granted from the Swift libraries, in small groups that can fail one by one.
// Nothing here needs UIKit, so that the checks themselves can be tried anywhere: `swiftc Checks.swift main.swift`.
import Foundation

struct Failed: Error { let what: String }

final class Checker {
    private(set) var count = 0
    private(set) var failures: [String] = []

    func expect(_ ok: @autoclosure () -> Bool, _ what: String, line: Int = #line) {
        count += 1
        if !ok() { failures.append("\(what) (line \(line))") }
    }

    func equal<T: Equatable>(_ a: T, _ b: T, _ what: String, line: Int = #line) {
        count += 1
        if a != b { failures.append("\(what): \(a) is not \(b) (line \(line))") }
    }
}

typealias Group = (name: String, run: (Checker) async throws -> Void)

let groups: [Group] = [
    ("Numbers", numbers), ("Strings", strings), ("Collections", collections), ("Enums", enums), ("Protocols", protocols),
    ("Classes", classes), ("Generics", generics), ("Errors", errors), ("Closures", closures), ("Reflection", reflection),
    ("Codable", codable), ("Values", foundationValues), ("Async", asynchronous), ("Actors", actors), ("Streams", streams),
    ("Bridging", bridging),
]

@inline(never) func opaque<T>(_ value: T) -> T { value }  // the optimizer does not see through it

// MARK: Numbers

func numbers(_ c: Checker) {
    c.equal(opaque(7) / 2, 3, "division")
    c.equal(opaque(-7) % 4, -3, "remainder")
    c.equal(opaque(UInt8.max) &+ 1, 0, "wrapping addition")
    c.expect(opaque(Int.max).addingReportingOverflow(1).overflow, "overflow is reported")
    c.equal(Int(opaque("-42")) ?? 0, -42, "Int from a string")
    c.equal(Int(opaque("ff"), radix: 16) ?? 0, 255, "hexadecimal")
    c.expect(Int8(exactly: opaque(300)) == nil, "300 is no Int8")
    c.equal(String(opaque(255), radix: 2), "11111111", "binary")
    c.equal("\(opaque(0.1) + 0.2)", "0.30000000000000004", "a Double's text")
    c.equal("\(opaque(Float(1) / 3))", "0.33333334", "a Float's text")
    c.equal(Double(opaque("1e3")) ?? 0, 1000, "Double from a string")
    c.equal(opaque(2.5).rounded(.toNearestOrEven), 2, "rounding")
    c.equal(opaque(9.0).squareRoot(), 3, "square root")
    c.expect(opaque(Double.nan) != opaque(Double.nan), "NaN is not itself")
    c.equal(opaque(0b1011_0000).trailingZeroBitCount, 4, "trailing zero bits")
    c.equal((1...5).reduce(1, *), 120, "a product")
    c.equal(stride(from: 10, to: 0, by: -3).map { $0 }, [10, 7, 4, 1], "stride")
    c.equal(SIMD4<Float>(1, 2, 3, 4).sum(), 10, "a SIMD vector")
    let quotient = opaque(100).quotientAndRemainder(dividingBy: 7)
    c.expect(quotient == (14, 2), "tuples compare")
}

// MARK: Strings

func strings(_ c: Checker) {
    let flag = "e\u{301}\u{1F1EF}\u{1F1F5}\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}"
    c.equal(flag.count, 3, "characters are grapheme clusters")
    c.equal(flag.unicodeScalars.count, 9, "unicode scalars")
    c.equal(flag.utf8.count, 29, "UTF-8 bytes")
    c.expect("e\u{301}" == "\u{e9}", "canonical equivalence")
    c.equal("e\u{301}".hashValue, "\u{e9}".hashValue, "equal strings hash alike")
    c.equal("Stra\u{df}e".uppercased(), "STRASSE", "upper case")
    c.equal("a,b,,c".split(separator: ",").map(String.init), ["a", "b", "c"], "split")
    c.equal("a,b,,c".components(separatedBy: ","), ["a", "b", "", "c"], "components")
    var s = opaque("small")
    s += " and then a string that no longer fits into sixteen bytes"
    c.equal(s.count, 62, "a small string becomes a large one")
    s.replaceSubrange(s.startIndex..<s.index(s.startIndex, offsetBy: 5), with: "SMALL")
    c.expect(s.hasPrefix("SMALL and") && s.hasSuffix("bytes"), "prefix and suffix")
    c.equal(s.firstIndex(of: "a").map { s.distance(from: s.startIndex, to: $0) } ?? -1, 6, "firstIndex")
    c.equal(String(repeating: "ab", count: 3), "ababab", "repeating")
    c.equal(String("stressed".reversed()), "desserts", "reversed")
    c.equal("\("quoted")".debugDescription, "\"quoted\"", "debugDescription")
    c.equal("""
        two
          lines
        """, "two\n  lines", "a multi-line literal")
    c.equal(["b", "a", "C"].sorted(), ["C", "a", "b"], "string order")
    c.expect(Character("7").isNumber && Character("x").isLetter && Character(" ").isWhitespace, "character classes")
    c.equal("  x ".trimmingCharacters(in: .whitespaces), "x", "trimming")
    c.equal("one two one".replacingOccurrences(of: "one", with: "1"), "1 two 1", "replacing")
    c.equal(String(format: "%05.1f|%@|%d", 3.14159, "x" as NSString as CVarArg, 7), "003.1|x|7", "String(format:)")
    c.equal(String(data: Data([0x68, 0x69]), encoding: .utf8) ?? "", "hi", "a string from data")
    let sub = "hello world".dropFirst(6)
    c.equal(sub.uppercased(), "WORLD", "a substring")
}

// MARK: Collections

struct Point: Hashable, Comparable, CustomStringConvertible {
    var x, y: Int
    static func < (a: Point, b: Point) -> Bool { (a.x, a.y) < (b.x, b.y) }
    var description: String { "(\(x), \(y))" }
}

struct Countdown: Sequence, IteratorProtocol {
    var left: Int
    mutating func next() -> Int? {
        if left == 0 { return nil }
        defer { left -= 1 }
        return left
    }
}

struct Ring<Element>: RandomAccessCollection {
    let items: [Element]
    var startIndex: Int { 0 }
    var endIndex: Int { items.count * 2 }
    subscript(i: Int) -> Element { items[i % items.count] }
}

func collections(_ c: Checker) {
    var a = opaque([5, 3, 9, 1])
    let copy = a
    a.sort()
    a.append(contentsOf: [10, 11])
    c.equal(a, [1, 3, 5, 9, 10, 11], "sort and append")
    c.equal(copy, [5, 3, 9, 1], "copy on write")
    a.removeAll { $0 % 2 == 1 }
    c.equal(a, [10], "removeAll(where:)")
    c.equal(copy.lazy.filter { $0 > 2 }.map { $0 * 2 }.first ?? 0, 10, "lazy chains")
    c.equal(copy.enumerated().max { $0.element < $1.element }?.offset ?? -1, 2, "enumerated and max")
    c.equal(zip(["a", "b"], 1...).map { "\($0)\($1)" }, ["a1", "b2"], "zip with an open range")
    var d = Dictionary(uniqueKeysWithValues: (1...3).map { (Point(x: $0, y: -$0), "v\($0)") })
    d[Point(x: 2, y: -2)] = nil
    d[Point(x: 9, y: 9), default: ""] += "new"
    c.equal(d.count, 3, "dictionary entries")
    c.equal(d.keys.sorted().description, "[(1, -1), (3, -3), (9, 9)]", "keys in order")
    c.equal(Dictionary(grouping: 1...6) { $0 % 3 }[0] ?? [], [3, 6], "grouping")
    c.equal(d.mapValues(\.count).values.reduce(0, +), 7, "mapValues with a key path")
    let s: Set = [1, 2, 3], t: Set = [2, 3, 4]
    c.equal(s.intersection(t), [2, 3], "intersection")
    c.equal(s.symmetricDifference(t).sorted(), [1, 4], "symmetric difference")
    c.equal(Array(Countdown(left: 3)), [3, 2, 1], "an own sequence")
    let ring = Ring(items: ["x", "y"])
    c.equal(ring.reversed().joined(), "yxyx", "an own collection")
    c.equal(ring.dropFirst().prefix(2).map { $0 }, ["y", "x"], "slices of it")
    c.equal([[1], [2, 3]].flatMap { $0 }, [1, 2, 3], "flatMap")
    c.equal([1, 2, 3, 4, 5].split(whereSeparator: { $0 == 3 }).map(Array.init), [[1, 2], [4, 5]], "split")
    c.equal(["a": 1].merging(["a": 2, "b": 3]) { $0 + $1 }["a"] ?? 0, 3, "merging")
    c.equal([3, 1, 2].difference(from: [1, 2]).insertions.count, 1, "a difference")
}

// MARK: Enums

enum Shape: Equatable {
    case circle(radius: Double), rectangle(width: Double, height: Double), empty
    indirect case group([Shape], name: String?)

    var area: Double {
        switch self {
        case .circle(let r): return r * r * 3
        case let .rectangle(w, h): return w * h
        case .empty: return 0
        case .group(let shapes, _): return shapes.reduce(0) { $0 + $1.area }
        }
    }
}

enum Suit: String, CaseIterable { case clubs, diamonds, hearts, spades }
enum Priority: Int, Comparable {
    case low = 1, high = 10
    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

struct Options: OptionSet {
    let rawValue: Int
    static let bold = Options(rawValue: 1), italic = Options(rawValue: 2)
}

func enums(_ c: Checker) {
    let g = Shape.group([.circle(radius: 2), .rectangle(width: 2, height: 3), .empty], name: "g")
    c.equal(opaque(g).area, 18, "payloads")
    c.expect(opaque(g) == .group([.circle(radius: 2), .rectangle(width: 2, height: 3), .empty], name: "g"), "derived equality")
    c.equal(Suit.allCases.map(\.rawValue), ["clubs", "diamonds", "hearts", "spades"], "allCases and raw values")
    c.expect(Suit(rawValue: "hearts") == .hearts && Suit(rawValue: "x") == nil, "from a raw value")
    c.expect(Priority.low < .high, "an order of cases")
    c.equal("\(Shape.empty) \(Suit.clubs)", "empty clubs", "names of cases")
    let nested: Int?? = .some(nil)
    c.expect(nested != nil && nested! == nil, "an optional of an optional")
    let o: Options = [.bold, .italic]
    c.expect(o.contains(.bold) && o.subtracting(.bold) == .italic, "an option set")
    if case .group(let shapes, name: let name?) = g { c.equal("\(name)\(shapes.count)", "g3", "if case let") } else { c.expect(false, "if case let") }
}

// MARK: Protocols, classes, generics

protocol Animal {
    associatedtype Food
    var name: String { get }
    func eat(_ food: Food) -> String
}
extension Animal {
    func greet() -> String { "I am \(name)" }
}
struct Cow: Animal {
    let name = "Daisy"
    func eat(_ food: Int) -> String { "\(food) kg" }
}
struct Cat: Animal {
    var name: String
    func eat(_ food: String) -> String { food }
    func greet() -> String { "Miaow" }
}
protocol Named { var name: String { get } }
extension Cow: Named {}
extension Cat: Named {}
extension Array: Named where Element: Named { var name: String { map(\.name).joined(separator: "+") } }

func someAnimal() -> some Animal { Cow() }

func protocols(_ c: Checker) {
    let all: [any Named] = [Cow(), Cat(name: "Tom"), [Cat(name: "A"), Cat(name: "B")]]
    c.equal(all.map(\.name), ["Daisy", "Tom", "A+B"], "existentials and a conditional conformance")
    c.equal(someAnimal().greet(), "I am Daisy", "an opaque result")
    c.equal(all.compactMap { $0 as? Cat }.count, 1, "casts to a struct")
    c.expect((opaque(5) as Any) as? any Named == nil, "a cast that fails")
    c.expect(([Cow()] as Any) is any Named, "a cast to a conditional conformance")
    c.expect((["a"] as Any) as? any Named == nil, "a condition that does not hold")
    let h: [AnyHashable] = [1, "one", Point(x: 1, y: 2)]
    c.expect(h[0] == AnyHashable(1) && h[2] != AnyHashable(1), "AnyHashable")
    c.expect((Point(x: 1, y: 2) as Any) is any Comparable, "a cast to a protocol with Self")
}

class Base {
    static var alive = 0
    let id: Int
    init(id: Int) { self.id = id; Base.alive += 1 }
    convenience init() { self.init(id: 1) }
    deinit { Base.alive -= 1 }
    func title() -> String { "base \(id)" }
    class func make() -> Base { Base() }
}
final class Derived: Base {
    lazy var words = ["lazy", "\(id)"]
    var level = 0 { didSet { changes.append("\(oldValue)>\(level)") } }
    var changes: [String] = []
    weak var other: Derived?
    override func title() -> String { "derived, " + super.title() }
    override class func make() -> Base { Derived(id: 5) }
}
@propertyWrapper struct Clamped {
    private var value = 0
    let range: ClosedRange<Int>
    init(wrappedValue: Int, _ range: ClosedRange<Int>) { self.range = range; self.wrappedValue = wrappedValue }
    var wrappedValue: Int { get { value } set { value = min(max(newValue, range.lowerBound), range.upperBound) } }
    var projectedValue: String { "\(value) of \(range.upperBound)" }
}
struct Volume { @Clamped(0...11) var level = 5 }

func classes(_ c: Checker) {
    autoreleasing {
        let types: [Base.Type] = [Base.self, Derived.self]
        c.equal(types.map { $0.make().title() }, ["base 1", "derived, base 5"], "class methods and super")
        let d = Derived(id: 2)
        d.level = 3
        d.level += 1
        c.equal(d.changes, ["0>3", "3>4"], "didSet")
        c.equal(d.words, ["lazy", "2"], "lazy")
        do {
            let e = Derived(id: 3)
            d.other = e
            c.expect(d.other === e, "a weak reference")
        }
        c.expect(d.other == nil, "a weak reference to what is gone")
        c.expect((d as Base) is Derived && type(of: d as Base) == Derived.self, "the dynamic type")
    }
    c.equal(Base.alive, 0, "every object is gone")
    var v = Volume()
    v.level = 40
    c.equal("\(v.level) \(v.$level)", "11 11 of 11", "a property wrapper")
    var p = Point(x: 1, y: 2)
    let kp: WritableKeyPath<Point, Int> = \.y
    p[keyPath: kp] = 7
    c.equal(p[keyPath: \Point.y], 7, "a key path")
    c.equal(p[keyPath: (\Point.description).appending(path: \.count)], 6, "a longer key path")
}

func autoreleasing(_ body: () -> Void) {
#if canImport(ObjectiveC)
    autoreleasepool(invoking: body)
#else
    body()
#endif
}

struct Stack<Element> {
    private var items: [Element] = []
    mutating func push(_ e: Element) { items.append(e) }
    mutating func pop() -> Element? { items.popLast() }
}
extension Stack: Equatable where Element: Equatable {}
@resultBuilder enum Lines {
    static func buildBlock(_ parts: [String]...) -> [String] { parts.flatMap { $0 } }
    static func buildExpression(_ s: String) -> [String] { [s] }
    static func buildOptional(_ s: [String]?) -> [String] { s ?? [] }
    static func buildArray(_ s: [[String]]) -> [String] { s.flatMap { $0 } }
}
func text(@Lines _ lines: () -> [String]) -> String { lines().joined(separator: "/") }
func largest<S: Sequence>(_ s: S) -> S.Element? where S.Element: Comparable { s.max() }

func generics(_ c: Checker) {
    var s = Stack<Point>(), t = s
    s.push(Point(x: 1, y: 1))
    c.expect(s != t, "different stacks")
    t.push(Point(x: 1, y: 1))
    c.expect(s == t, "equal stacks")
    c.equal(s.pop()?.x ?? 0, 1, "pop")
    c.equal(largest(["a", "c", "b"]) ?? "", "c", "a constraint")
    c.equal(String(describing: type(of: s)), "Stack<Point>", "a generic type's name")
    c.equal(MemoryLayout<(Int8, Int32)>.size, 8, "the layout of a tuple")
    c.equal(MemoryLayout<Shape?>.size, MemoryLayout<Shape>.size, "an optional without a byte more")
    c.equal(text {
        "a"
        if opaque(true) { "b" }
        for i in 1...2 { "\(i)" }
    }, "a/b/1/2", "a result builder")
}

// MARK: Errors, closures, reflection

enum Trouble: Error, Equatable { case small, big(Int) }
struct Readable: LocalizedError { var errorDescription: String? { "It broke" } }

func errors(_ c: Checker) throws {
    func run(_ n: Int) throws -> Int { if n > 2 { throw Trouble.big(n) }; return n }
    c.equal(try? run(3), nil, "try?")
    c.equal(try run(2), 2, "no error")
    do { _ = try run(9); c.expect(false, "it throws") } catch Trouble.big(let n) { c.equal(n, 9, "catch with a pattern") }
    var order: [Int] = []
    func ordered() throws { defer { order.append(1) }; defer { order.append(2) }; throw Trouble.small }
    do { try ordered() } catch { c.expect(error as? Trouble == .small, "an error as its type") }
    c.equal(order, [2, 1], "defer")
    c.equal(Result { try run(5) }.map { $0 + 1 } == .failure(.big(5)), true, "Result")
    c.equal(try [1, 2].map(run), [1, 2], "rethrows")
    c.equal((Readable() as Error).localizedDescription, "It broke", "localizedDescription")
    c.equal((Trouble.big(1) as NSError).domain.hasSuffix("Trouble"), true, "an error as NSError")
    c.expect((URLError(.timedOut) as NSError).code == -1001, "URLError")
}
private func == (a: Result<Int, Error>, b: Result<Int, Trouble>) -> Bool {
    switch (a, b) {
    case (.success(let x), .success(let y)): return x == y
    case (.failure(let x), .failure(let y)): return x as? Trouble == y
    default: return false
    }
}

func closures(_ c: Checker) {
    func counter() -> () -> Int { var n = 0; return { n += 1; return n } }
    let one = counter(), two = counter()
    _ = one(); _ = one()
    c.equal([one(), two()], [3, 1], "captured variables")
    let add: (Int) -> (Int) -> Int = { a in { a + $0 } }
    c.equal([1, 2].map(add(10)), [11, 12], "currying")
    func apply<T>(_ x: T, _ f: (inout T) -> Void) -> T { var y = x; f(&y); return y }
    c.equal(apply([1]) { $0.append(2) }, [1, 2], "inout")
    func pack<each T>(_ v: repeat each T) -> Int { var n = 0; for _ in repeat each v { n += 1 }; return n }
    c.equal(pack(1, "two", 3.0), 3, "a parameter pack")
}

func reflection(_ c: Checker) {
    c.equal(Mirror(reflecting: Point(x: 4, y: 5)).children.map { "\($0.label ?? "?")=\($0.value)" }, ["x=4", "y=5"], "the fields of a struct")
    c.equal("\(Volume().level) \(Cat(name: "Tom"))", "5 Cat(name: \"Tom\")", "a struct's default text")
    c.equal(String(reflecting: Suit.hearts).hasSuffix("Suit.hearts"), true, "a case with its type")
    c.equal(Mirror(reflecting: Derived(id: 1)).superclassMirror?.children.first?.label ?? "", "id", "the fields of a superclass")
    c.equal(Mirror(reflecting: ["k": 1]).displayStyle == .dictionary, true, "a mirror of a dictionary")
    c.equal(String(describing: (1, "a")), "(1, \"a\")", "a tuple's text")
    c.equal("\(type(of: ["a": [1.5]]))", "Dictionary<String, Array<Double>>", "a dictionary's type")
    var out = ""
    dump(Point(x: 1, y: 2), to: &out)
    c.expect(out.contains("- x: 1") && out.contains("- y: 2"), "dump")
}

// MARK: Foundation

struct Station: Codable, Equatable {
    enum Kind: String, Codable { case bus, train }
    enum CodingKeys: String, CodingKey { case id, name, kind, opened = "opened_at", tags, position }
    struct Position: Codable, Equatable { var lat, lon: Double }
    var id: Int
    var name: String
    var kind: Kind
    var opened: Date
    var tags: [String]?
    var position: Position
}

func codable(_ c: Checker) throws {
    let json = """
        {"id": 7, "name": "Köln \\u2014 Süd", "kind": "train", "opened_at": "2001-02-03T04:05:06Z",
         "position": {"lat": 50.9, "lon": -7}, "ignored": [null, true]}
        """
    let d = JSONDecoder()
    d.dateDecodingStrategy = .iso8601
    var s = try d.decode(Station.self, from: Data(json.utf8))
    c.equal(s.name, "K\u{f6}ln \u{2014} S\u{fc}d", "a string with escapes")
    c.equal(s.opened.timeIntervalSince1970, 981_173_106, "an ISO date")
    c.expect(s.tags == nil && s.kind == .train && s.position.lon == -7, "the other fields")
    s.tags = ["a/b"]
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    e.dateEncodingStrategy = .secondsSince1970
    e.keyEncodingStrategy = .convertToSnakeCase
    c.equal(String(decoding: try e.encode(s.position), as: UTF8.self), "{\"lat\":50.9,\"lon\":-7}", "encoded")
    let whole = String(decoding: try e.encode(s), as: UTF8.self)
    c.expect(whole.contains("\"tags\":[\"a/b\"]"), "encoded with a list")
    let p = try PropertyListEncoder().encode([s])
    c.equal(try PropertyListDecoder().decode([Station].self, from: p), [s], "a property list and back")
    do {
        _ = try d.decode(Station.self, from: Data("{\"id\": \"x\"}".utf8))
        c.expect(false, "a wrong type is an error")
    } catch DecodingError.typeMismatch(let type, let context) {
        c.equal("\(type) \(context.codingPath.map(\.stringValue))", "Int [\"id\"]", "what was wrong and where")
    }
    do { _ = try d.decode([Int].self, from: Data("[1,".utf8)); c.expect(false, "cut off") } catch { c.expect(error is DecodingError, "cut off") }
}

func foundationValues(_ c: Checker) throws {
    var data = Data([1, 2, 3])
    data.append(contentsOf: [4, 5])
    c.equal(data[1...3].reduce(0) { $0 + Int($1) }, 9, "a slice of data")
    c.equal(data.base64EncodedString(), "AQIDBAU=", "base 64")
    c.equal(data.withUnsafeBytes { $0.load(fromByteOffset: 1, as: UInt8.self) }, 2, "bytes")
    let u = URL(string: "https://example.com/a/b.txt?q=1#f")!
    c.equal([u.host ?? "", u.lastPathComponent, u.pathExtension, u.query ?? ""], ["example.com", "b.txt", "txt", "q=1"], "parts of a URL")
    c.equal(URL(string: "../c", relativeTo: u)!.absoluteString, "https://example.com/c", "a relative URL")
    var parts = URLComponents(string: "https://example.com/s")!
    parts.queryItems = [URLQueryItem(name: "q", value: "a b&c")]
    c.equal(parts.string ?? "", "https://example.com/s?q=a%20b%26c", "query items")
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let day = calendar.date(from: DateComponents(year: 2024, month: 2, day: 28))!
    c.equal(calendar.dateComponents([.month, .day], from: calendar.date(byAdding: .day, value: 2, to: day)!).day ?? 0, 1, "a leap year")
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = TimeZone(secondsFromGMT: 0)
    f.dateFormat = "EEE yyyy-MM-dd HH:mm"
    c.equal(f.string(from: day), "Wed 2024-02-28 00:00", "a formatted date")
    c.equal(UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!.uuidString.count, 36, "a UUID")
    c.equal(IndexSet([1, 2, 3, 7]).rangeView.map(\.count), [3, 1], "an index set")
    c.equal(Decimal(string: "0.1")! + Decimal(string: "0.2")!, Decimal(string: "0.3")!, "decimals")
    c.equal(Measurement(value: 1, unit: UnitLength.kilometers).converted(to: .meters).value, 1000, "a measurement")
    c.equal(try NSRegularExpression(pattern: "\\d+").numberOfMatches(in: "a1b22", range: NSRange(location: 0, length: 5)), 2, "a regular expression")
    var name = PersonNameComponents()
    name.givenName = "Ada"
    c.equal(name.givenName ?? "", "Ada", "a name")
}

// MARK: Concurrency

func double(_ n: Int) async throws -> Int {
    try await Task.sleep(nanoseconds: UInt64(20 - n) * 1_000_000)
    return n * 2
}

func asynchronous(_ c: Checker) async throws {
    async let a = double(1), b = double(2)
    let sum = try await a + b
    c.equal(sum, 6, "async let")
    let all = try await withThrowingTaskGroup(of: Int.self) { group in
        for i in 1...8 { group.addTask { try await double(i) } }
        return try await group.reduce(into: Set()) { $0.insert($1) }
    }
    c.equal(all.sorted(), [2, 4, 6, 8, 10, 12, 14, 16], "a task group")
    let sleeping = Task { try await Task.sleep(nanoseconds: 60_000_000_000) }
    sleeping.cancel()
    do { try await sleeping.value; c.expect(false, "cancelled") } catch { c.expect(error is CancellationError, "cancelled") }
    let value: Int = await withCheckedContinuation { k in DispatchQueue.global().async { k.resume(returning: 42) } }
    c.equal(value, 42, "a continuation")
    c.equal(await Local.$name.withValue("inner") { await Task { Local.name }.value }, "inner", "a task-local value")
    c.equal(Local.name, "outer", "and outside")
    let main = await MainActor.run { Thread.isMainThread }
    c.expect(main, "the main actor is the main thread")
}
enum Local { @TaskLocal static var name = "outer" }

actor Account {
    private var balance = 0
    func add(_ n: Int) { balance += n }
    func total() -> Int { balance }
    nonisolated var label: String { "account" }
}

func actors(_ c: Checker) async {
    let account = Account()
    await withTaskGroup(of: Void.self) { group in
        for i in 1...200 { group.addTask { await account.add(i) } }
    }
    c.equal(await account.total(), 20_100, "an actor counts right")
    c.equal(account.label, "account", "nonisolated")
    let screen = await Screen()
    await screen.show("done")
    c.equal(await screen.text, "done", "a class on the main actor")
}
@MainActor final class Screen {
    private(set) var text = ""
    func show(_ s: String) { text = s }
}

func streams(_ c: Checker) async throws {
    let ticks = AsyncStream<Int> { k in
        Task { for i in 1...4 { k.yield(i); try? await Task.sleep(nanoseconds: 1_000_000) }; k.finish() }
    }
    var seen: [Int] = []
    for await t in ticks.filter({ $0 != 2 }).map({ $0 * 10 }) { seen.append(t) }
    c.equal(seen, [10, 30, 40], "an async stream")
    let failing = AsyncThrowingStream<Int, Error> { k in k.yield(1); k.finish(throwing: Trouble.small) }
    do { for try await _ in failing {}; c.expect(false, "a stream that fails") } catch { c.expect(error as? Trouble == .small, "a stream that fails") }
}

// MARK: Objective-C

#if canImport(ObjectiveC)
@objc protocol Greeter { @objc optional func greet(_ name: String) -> String }
class ObjCBase: NSObject, Greeter {
    @objc dynamic var volume = 1
    @objc func greet(_ name: String) -> String { "Hello, \(name)" }
    @objc func fail(_ why: String) throws { throw Trouble.small }
}
final class Holder: NSObject {
    var seen: [Int] = []
    var token: NSKeyValueObservation?
}

func bridging(_ c: Checker) {
    let a = ["b", "a"] as NSArray
    c.equal((a.sortedArray(using: #selector(NSString.compare(_:))) as? [String]) ?? [], ["a", "b"], "arrays go over and back")
    let d: NSDictionary = ["n": 1, "s": "x"]
    c.equal((d as? [String: Any])?["n"] as? Int ?? 0, 1, "a dictionary of anything")
    c.expect((NSNumber(value: true) as Any) as? Bool == true && NSNumber(value: 2.5) as? Double == 2.5, "numbers")
    c.equal(("n\u{e4}he" as NSString).length, 4, "a string's UTF-16 length")
    let o = ObjCBase()
    c.expect(o.responds(to: #selector(ObjCBase.greet(_:))), "a selector")
    c.equal(o.perform(#selector(ObjCBase.greet(_:)), with: "Ada")?.takeUnretainedValue() as? String ?? "", "Hello, Ada", "perform")
    c.equal((o as Greeter).greet?("Bo") ?? "", "Hello, Bo", "an optional method")
    let h = Holder()
    h.token = o.observe(\.volume, options: [.new]) { [unowned h] _, change in h.seen.append(change.newValue ?? 0) }
    o.volume = 7
    o.setValue(9, forKey: "volume")
    h.token = nil
    o.volume = 11
    c.equal(h.seen, [7, 9], "key-value observing")
    c.equal(NSStringFromClass(ObjCBase.self).hasSuffix(".ObjCBase"), true, "a Swift class's name")
    c.equal(o.value(forKeyPath: #keyPath(ObjCBase.volume)) as? Int ?? 0, 11, "#keyPath")
    let sorted = NSArray(array: [3, 1, 2]).sortedArray { a, b in (a as! NSNumber).compare(b as! NSNumber) } as? [Int]
    c.equal(sorted ?? [], [1, 2, 3], "a block")
    let n = NotificationCenter.default, name = Notification.Name("ping")
    var got = ""
    let token = n.addObserver(forName: name, object: nil, queue: nil) { got = $0.userInfo?["k"] as? String ?? "?" }
    n.post(name: name, object: o, userInfo: ["k": "v"])
    n.removeObserver(token)
    c.equal(got, "v", "a notification")
}
#else
func bridging(_ c: Checker) {}
#endif
