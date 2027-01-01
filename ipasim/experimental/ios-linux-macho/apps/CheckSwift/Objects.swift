struct Secret: CustomReflectable { var customMirror: Mirror { Mirror(self, children: ["shown": 1], displayStyle: .struct) } }
func reflection() {
  let m = Mirror(reflecting: Pair(a: 1, b: "x")); expect(m.children.map { "\($0.label ?? "-")=\($0.value)" }, ["a=1", "b=x"]); expect("\(m.displayStyle!)", "struct")
  expect(Mirror(reflecting: Bird()).superclassMirror.map { "\($0.subjectType)" }, "Animal"); expect(Mirror(reflecting: (1, two: 2)).children.map(\.label), [".0", "two"])
  expect(Mirror(reflecting: Tree.node(.leaf, 1, .leaf)).children.first?.label, "node"); expect(Mirror(reflecting: Secret()).children.first?.label, "shown")
  expect(Mirror(reflecting: LabeledBox(3)).superclassMirror?.children.map { "\($0.label!) \($0.value)" }, ["value 3"])
  expect(Mirror(reflecting: ["k": 1]).children.count, 1); expect(Mirror(reflecting: Optional(5)).children.first?.value as? Int, 5)
  var out = ""; dump(Pair(a: [1, 2], b: Optional("z")), to: &out)
  expect(out, "▿ <[1, 2], Optional(\"z\")>\n  ▿ a: 2 elements\n    - 1\n    - 2\n  ▿ b: Optional(\"z\")\n    - some: \"z\"\n")
  expect("\(Customer.Level.allCases)", "[CheckSwift.Customer.Level.basic, CheckSwift.Customer.Level.gold]"); expect("\(Customer.Contact.phone(country: 1, number: "2"))", "phone(country: 1, number: \"2\")")
  expect("\(Animal())", "CheckSwift.Animal")
}

nonisolated(unsafe) var gone: [String] = []
class Parent { var name: String; var child: Child?; init(_ n: String) { name = n }; deinit { gone.append(name) } }
final class Child { weak var parent: Parent?; unowned var owner: Parent; unowned(unsafe) var raw: Parent; init(_ p: Parent) { parent = p; owner = p; raw = p }; deinit { gone.append("child") } }
func references() {
  gone = []
  var p: Parent? = Parent("p"); weak var watch = p; p!.child = Child(p!)
  expect(p!.child!.parent === p, true); expect(p!.child!.owner.name, "p"); expect(watch != nil, true)
  let child = p!.child!; p = nil
  expect(gone, ["p"]); expect(watch == nil, true); expect(child.parent == nil, true)
  var holder: [Weak<Parent>] = []; do { let q = Parent("q"); holder = (0..<100).map { _ in Weak(value: q) }; expect(holder.allSatisfy { $0.value === q }, true) }
  expect(holder.allSatisfy { $0.value == nil }, true); expect(gone, ["p", "q"])
  var once = Parent("r"); expect(isKnownUniquelyReferenced(&once), true); let other = once; expect(isKnownUniquelyReferenced(&once), false); _ = other
  let cycle = Parent("s"); let f = { [weak cycle] in cycle?.name ?? "none" }; expect(f(), "s"); expect(withExtendedLifetime(cycle) { f() }, "s")
  expect(ObjectIdentifier(once) == ObjectIdentifier(other), true); expect(Unmanaged.passRetained(once).takeRetainedValue() === once, true)
  final class Buffer: ManagedBuffer<Int, UInt8> { deinit { gone.append("buffer \(header)") } }
  do { let b = Buffer.create(minimumCapacity: 100) { _ in 7 }; b.withUnsafeMutablePointerToElements { $0.initialize(repeating: 1, count: 100) }; expect(b.capacity >= 100, true) }
  expect(gone.last, "buffer 7")
}
struct Weak<T: AnyObject> { weak var value: T? }

struct Handle: ~Copyable { let id: Int; init(_ i: Int) { id = i; gone.append("open \(i)") }; consuming func close() -> Int { let i = id; discard self; return i }; deinit { gone.append("close \(id)") } }
struct Late { static nonisolated(unsafe) var made = 0; static let shared: Int = { made += 1; return 5 }(); lazy var once: Int = { Late.made += 10; return 6 }() }
func resources() {
  gone = []
  do { let h = Handle(1); _ = h.id; let k = Handle(2), two = k.close(); expect(two, 2) }
  expect(gone, ["open 1", "open 2", "close 1"])
  expect(Late.made, 0); expect(Late.shared + Late.shared, 10); expect(Late.made, 1); var l = Late(); expect(l.once + l.once, 12); expect(Late.made, 11)
  let raw = UnsafeMutableRawPointer.allocate(byteCount: 64, alignment: 32); expect(Int(bitPattern: raw) % 32, 0); raw.storeBytes(of: 0x01020304, as: UInt32.self); expect(raw.load(as: UInt8.self), 4); raw.deallocate()
  expect(withUnsafeBytes(of: (1 as UInt16, 2 as UInt16)) { Array($0) }, [1, 0, 2, 0]); expect(MemoryLayout<SIMD8<Double>>.alignment, 16)
  if #available(iOS 16, *) { expect(true, true) } else { expect("iOS 16", "available") }
  if #available(iOS 99, *) { expect("iOS 99", "not available") }
  expect(CommandLine.arguments.count, 1); expect(CommandLine.arguments[0].hasSuffix("/CheckSwift"), true)
}

struct Stream: TextOutputStream { var text = ""; mutating func write(_ s: String) { text += s } }
func printing() {
  var s = Stream(); print("a", 1, [2.0], separator: "-", terminator: "!", to: &s); expect(s.text, "a-1-[2.0]!"); debugPrint("q\"\n", to: &s); expect(s.text, "a-1-[2.0]!\"q\\\"\\n\"\n")
  expect(String(describing: Optional("x")), "Optional(\"x\")"); expect("\(nil as Int?, default: "nothing")", "nothing"); expect("\((1, b: "2"))", "(1, b: \"2\")"); expect("\(1...3) \(0..<2)", "1...3 0..<2")
}
