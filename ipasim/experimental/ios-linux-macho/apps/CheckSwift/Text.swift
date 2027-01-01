func strings() {
  let s = "Cafe\u{301} 👩‍👩‍👧‍👦 🇩🇪 naïve"
  expect(s.count, 14); expect(s.unicodeScalars.count, 22); expect(s.utf16.count, 28); expect(s.utf8.count, 48)
  expect(s == "Café 👩‍👩‍👧‍👦 🇩🇪 naïve", true, "canonical equivalence")
  expect(Set(["e\u{301}", "é"]).count, 1)
  expect(s.uppercased(), "CAFÉ 👩‍👩‍👧‍👦 🇩🇪 NAÏVE"); expect("ẞIſ".lowercased(), "ßis".replacingLast("s", "ſ"))
  expect(String(s.reversed().prefix(5)), "evïan"); expect(s.firstIndex(of: "🇩🇪").map { s.distance(from: s.startIndex, to: $0) }, 7)
  expect("a,b,,c".split(separator: ",").map(String.init), ["a", "b", "c"])
  expect("a,b,,c".split(separator: ",", omittingEmptySubsequences: false).count, 4)
  expect("apple" < "banana", true); expect("Z" < "a", true); expect("ab".hasPrefix("a"), true); expect("ab".hasSuffix("cab"), false)
  expect("\("x")\(1 + 1)\("y" as Character)", "x2y"); expect("""
    two
      lines \
    joined
    """, "two\n  lines joined"); expect(#"raw \n \#(1)"#, "raw \\n 1")
  var m = "short"; m.append(contentsOf: String(repeating: "-long", count: 40)); m.removeSubrange(m.startIndex..<m.index(m.startIndex, offsetBy: 6))
  expect(m.count, 199); expect(m.hasPrefix("long-long"), true)
  expect(Character("é").unicodeScalars.count, 1); expect(Character("7").wholeNumberValue, 7); expect(Character("Ω").isUppercase, true)
  expect(("½" as Unicode.Scalar).properties.numericType == .numeric, true); expect(("á" as Unicode.Scalar).properties.name, "LATIN SMALL LETTER A WITH ACUTE")
  expect(String(decoding: [0x68, 0xff, 0x69] as [UInt8], as: UTF8.self), "h\u{fffd}i"); expect(String(validating: [0xff] as [UInt8], as: UTF8.self), nil)
  expect(s.utf8.withContiguousStorageIfAvailable { $0.count }, 48)
  expect(String(255, radix: 16, uppercase: true), "FF"); expect(Int("7f", radix: 16), 127); expect(Int("x"), nil); expect(Double("1e-3"), 0.001)
  expect("hello world".withCString { p in (0..<11).filter { p[$0] == 111 }.count }, 2)
  expect(Substring("abc").dropFirst().description, "bc"); expect("\u{1F1E9}\u{1F1EA}\u{1F1EB}".count, 2)
}
extension String { func replacingLast(_ a: Character, _ b: Character) -> String { last == a ? String(dropLast()) + String(b) : self } }

func numbers() {
  expect(Int.max.addingReportingOverflow(1).overflow, true); expect(Int8(truncatingIfNeeded: 300), 44); expect(Int8(exactly: 300), nil)
  expect(UInt64.max.multipliedFullWidth(by: 3).high, 2); expect((-7).quotientAndRemainder(dividingBy: 2).remainder, -1)
  expect(0.1 + 0.2 == 0.3, false); expect("\(0.1 + 0.2)", "0.30000000000000004"); expect("\(1e100) \(Float(0.1)) \(-0.0) \(Double.nan) \(5e-324)", "1e+100 0.1 -0.0 nan 5e-324")
  expect((2.5).rounded(), 3); expect((2.5).rounded(.toNearestOrEven), 2); expect((9.0).squareRoot(), 3); expect(Double.pi.significandWidth, 49)
  expect(Int(3.99), 3); expect(Int(exactly: 3.5), nil); expect(0b1011.nonzeroBitCount, 3); expect((1 as Int32).leadingZeroBitCount, 31)
  expect(stride(from: 1.0, through: 2.0, by: 0.25).map { $0 }, [1, 1.25, 1.5, 1.75, 2])
  let v = SIMD4<Float>(1, 2, 3, 4) * 2 + SIMD4(repeating: 1); expect(v.sum(), 24); expect(v[3], 9); expect((v .> 4).description, "SIMDMask<SIMD4<Int32>>(false, true, true, true)")
  expect(Int128.max.description, "170141183460469231731687303715884105727")
  var g: any RandomNumberGenerator = SystemRandomNumberGenerator(); expect((0..<100).allSatisfy { _ in (1...6).contains(Int.random(in: 1...6, using: &g)) }, true)
  expect(Duration.seconds(90) / 2 == .seconds(45), true); expect("\(Duration.milliseconds(1500))", "1.5 seconds")
}

func collections() {
  var d = Dictionary(uniqueKeysWithValues: (0..<1000).map { ("key \($0)", $0) })
  expect(d.count, 1000); expect(d["key 777"], 777); d["key 777"] = nil; expect(d["key 777"], nil); d["new", default: 5] += 1; expect(d["new"], 6)
  expect(d.values.reduce(0, +), 499500 - 777 + 6); expect(d.filter { $0.value < 3 }.keys.sorted(), ["key 0", "key 1", "key 2"])
  expect(Dictionary(grouping: ["apple", "avocado", "bean"]) { $0.first! }.mapValues(\.count), ["a": 2, "b": 1])
  expect(["a": 1].merging(["a": 2, "b": 3]) { $0 + $1 }, ["a": 3, "b": 3])
  var a = Array(1...10); a.swapAt(0, 9); a.removeAll { $0 % 2 == 0 }; a.insert(contentsOf: [100, 101], at: 1); expect(a, [100, 101, 3, 5, 7, 9, 1].moving(3))
  let copy = a; a[0] = -1; expect(copy[0], 3); expect(a.sorted(by: >).first, 101); expect(a[1...2].startIndex, 1)
  expect(Set([1, 2, 3]).symmetricDifference([3, 4]).sorted(), [1, 2, 4]); expect(Set(1...3).isSuperset(of: [2]), true)
  expect(zip("abc", 1...).map { "\($0)\($1)" }, ["a1", "b2", "c3"]); expect([[1], [2, 3]].flatMap { $0 }, [1, 2, 3])
  expect(sequence(first: 1) { $0 < 50 ? $0 * 3 : nil }.map { $0 }, [1, 3, 9, 27, 81]); expect((1...3).lazy.map { $0 * 2 }.filter { $0 > 2 }.first, 4)
  expect([3, 1, 2].enumerated().max { $0.element < $1.element }?.offset, 0); expect(Array("hello").difference(from: Array("help")).count, 3)
  expect((1...100).reversed().first { $0 % 7 == 0 }, 98); expect([1, 2, 3, 4].partitioned { $0 > 2 }, 2); expect(CollectionOfOne(5).count, 1)
  expect(Array(unsafeUninitializedCapacity: 3) { b, n in b[0] = 9; n = 1 }, [9]); expect(ContiguousArray([1, 2]).withUnsafeBytes { $0.count }, 16)
  var big = (0..<5000).map { ($0 * 7919) % 5003 }; big.sort(); expect(zip(big, big.dropFirst()).allSatisfy { $0 <= $1 }, true)
  expect([1, 2, 3].description, "[1, 2, 3]"); expect(["k": [1]].debugDescription, "[\"k\": [1]]")
}
extension Array { func moving(_ n: Int) -> [Element] { var c = self; let x = c.remove(at: 2); c.insert(x, at: 0); return c }
  func partitioned(_ p: (Element) -> Bool) -> Int { var c = self; return c.partition(by: p) } }

enum Failure: Error, Equatable { case small, big(Int); struct Detail: Error { let text: String } }
func risky(_ n: Int) throws -> Int { if n == 0 { throw Failure.small }; if n > 9 { throw Failure.big(n) }; if n < 0 { throw Failure.Detail(text: "\(n)") }; return n }
func typed(_ n: Int) throws(Failure) -> Int { if n > 1 { throw .big(n) }; return n }
func errors() {
  func outcome(_ n: Int) -> String {
    do { return "\(try risky(n))" } catch Failure.small { return "small" } catch Failure.big(let k) where k > 50 { return "huge" }
    catch let e as Failure { return "\(e)" } catch { return "other \(error)" }
  }
  expect([1, 0, 99, 10, -1].map(outcome), ["1", "small", "huge", "big(10)", "other Detail(text: \"-1\")"])
  expect(try? risky(0), nil); expect(Result { try risky(12) }.mapError { $0 as! Failure }, .failure(.big(12))); expect(Result { try risky(3) }.map { $0 * 2 }.flatMap { .success($0) as Result<Int, any Error> }.success, 6)
  var log: [String] = []
  func cleanup() throws { defer { log.append("deferred") }; log.append("before"); _ = try risky(0); log.append("never") }
  do { try cleanup() } catch { log.append("caught") }
  expect(log, ["before", "deferred", "caught"]); expect((try? [1, 2, 0, 3].map(risky)) == nil, true)
  do { _ = try typed(4) } catch { let f: Failure = error; expect(f, .big(4)) }
  let e: any Error = Failure.Detail(text: "x"); expect((e as? Failure.Detail)?.text, "x"); expect(e as? Failure, nil)
}
extension Result { var success: Success? { if case .success(let v) = self { v } else { nil } } }

func closures() {
  func counter() -> (inc: () -> Int, reset: () -> Void) { var n = 0; return ({ n += 1; return n }, { n = 0 }) }
  let c = counter(); _ = c.inc(); expect(c.inc(), 2); c.reset(); expect(c.inc(), 1)
  func compose<A, B, C>(_ f: @escaping (A) -> B, _ g: @escaping (B) -> C) -> (A) -> C { { g(f($0)) } }
  expect(compose({ (n: Int) in "\(n)" }, { $0.count })(12345), 5)
  let fs = (0..<3).map { i in { (x: Double) in x * Double(i) } }; expect(fs.map { $0(1.5) }, [0, 1.5, 3])
  func apply(_ f: (inout [Int], Int) throws -> Void) rethrows -> [Int] { var a = [1]; try f(&a, 2); return a }; expect(apply { $0.append($1) }, [1, 2])
  expect("abc".map { $0.uppercased() }.joined(), "ABC"); let method = Square.describe; expect(method(Square(side: 1))(), "square of 1.0")
  var stack: [() -> String] = []; for w in ["x", "y"] { stack.append { w + w } }; expect(stack.map { $0() }, ["xx", "yy"])
  let many: (Int, Int, Int, Int, Int, Int, Int, Int, Int, Double, String) -> String = { "\($0 + $1 + $2 + $3 + $4 + $5 + $6 + $7 + $8) \($9) \($10)" }; expect(many(1, 2, 3, 4, 5, 6, 7, 8, 9, 0.5, "z"), "45 0.5 z")
  struct Big { var a = 1, b = 2, c = 3, d = 4, e = 5.0, f = "six" }; func big() -> Big { Big() }; expect(big().f + "\(big().e)", "six5.0")
}
\n