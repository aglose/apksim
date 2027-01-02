// Swift classes that Objective-C sees, and the other way round.
import Foundation
@_spi(Foundation) import Swift

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; print("FAIL main.swift:\(line): got \(got), not \(want)") }
}
@_cdecl("expect_c") public func expectC(_ ok: Int32, _ what: UnsafePointer<CChar>) {
  if ok != 0 { passed += 1 } else { failed += 1; print("FAIL Old.m: \(String(cString: what))") }
}

@objc public protocol Talker { func talk() -> Int; @objc optional func whisper() -> Int }
struct Payload { var text = "payload"; var list = [1, 2, 3] }

public class Robot: OldAnimal, Talker, OldDelegate {
  var payload = Payload()              // fields that Objective-C cannot see, before and after one that it can
  @objc public private(set) var number: Int32 = 9
  @objc public var serial: Int
  @objc public dynamic var level = 0
  @objc public var onEnd: (() -> Void)?
  nonisolated(unsafe) static var alive = 0
  @objc public init(serial: Int) { self.serial = serial; super.init(legs: 2); Robot.alive += 1 }
  deinit { Robot.alive -= 1; onEnd?() }
  @objc public class func count() -> Int { alive }
  @objc public class func make(_ n: Int) -> NSArray { let a = NSMutableArray(); for i in 0..<n { a.add(Robot(serial: i)) }; return a }
  public override func noise() -> Int32 { super.noise() * 10 }
  public func talk() -> Int { serial * 2 }
  public func value(for n: Int) -> Int { n + serial }
  @objc public func describe(times: Int) -> Int { payload.list.reduce(0) { $0 * 10 + $1 } }
  func hidden() {}
  @objc public func raiseFromSwift() { level += 1 }
}
final class Cyborg: Robot { var extra = "more"; override func noise() -> Int32 { super.noise() + 1 }; func whisper() -> Int { 1 } }
@objc(SwiftNamed) public class Renamed: NSObject { @objc public var x = 1.5 }
class Crate<T>: NSObject { var item: T; init(_ i: T) { item = i }; @objc func open() -> Int { MemoryLayout<T>.size } }
class Native { var name = "native"; deinit { ended += 1 } }
nonisolated(unsafe) var ended = 0
extension OldAnimal { @objc func addedInSwift() -> Int { Int(legs()) + age } }

do {
  let c = Cyborg(serial: 7)
  expect(c.noise(), 11); expect(c.twiceTheNoise(), 22); expect(c.legs(), 2); expect(c.payload.text + c.extra, "payloadmore")
  c.age = 3; expect(c.addedInSwift(), 5); expect(c.number, 9)
  c.delegate = c; expect(c.ask(10), 17); expect(c.talk(), 14)
  let t: any Talker = c; expect(t.whisper?(), 1)  // of a protocol for Objective-C, so the subclass has it for both
  expect(c as Any is any Talker, true)
  expect((c as Any) is any OldDelegate, true)
  var seen: [Int] = []; c.each { i, me in seen.append(i + ((me as? Cyborg) === c ? 10 : 0)) }; expect(seen, [10, 11, 12])
  let o: AnyObject = c; expect(o.talk?(), 14); expect((o as? Robot)?.serial, 7); expect(o is Renamed, false)
  expect("\(type(of: c))", "Cyborg"); expect(String(cString: object_getClassName(c)), "CheckSwiftObjC.Cyborg")
  weak var w: Cyborg? = c; expect(w === c, true); expect(c.isEqual(c), true)
  let a = NSMutableArray(); a.add(c); a.add(Payload()); a.add(5); expect(a.count, 3); expect((a[1] as? Payload)?.list, [1, 2, 3]); expect((a[0] as AnyObject) === c, true)
  a.remove(c)
}
expect(Robot.alive, 0)
expect(OldAnimal(legs: 6).twiceTheNoise(), 2)
do {
  let ints = Crate(5), texts = Crate("x")
  expect([ints.open(), texts.open()], [8, 16]); expect(ints.isKind(of: NSObject.self), true); expect(type(of: ints) == type(of: texts), false)
  expect(String(cString: object_getClassName(ints)), "_TtGC14CheckSwiftObjC5CrateSi_")
  expect(NSClassFromStringLike("CheckSwiftObjC.Renamed") == Renamed.self, true)
}
func NSClassFromStringLike(_ s: String) -> AnyClass? { objc_getClass(s) as? AnyClass }
do { let n = Native(); uses_native_object(n); expect(ended, 0) }
expect(ended, 1); expect(Robot.alive, 0)
do { weak var w: Native?; do { let n = Native(); w = n; objc_setAssociatedObject(n, "k", Native(), .OBJC_ASSOCIATION_RETAIN); expect(w != nil, true) }; expect(w == nil, true) }
expect(ended, 3)
_ = checks_in_objc()
enum Mishap: Error { case first, second }
do {  // by the functions of the library that Foundation's Swift side is made of
  let long = "a long string with more than fifteen byte" + "€"
  func o(_ s: String) -> AnyObject { s._bridgeToObjectiveCImpl() }
  takes_swift_values(o("smörg"), o(long), ["x", "y", "z"].map(o)._bridgeToObjectiveCImpl(), _bridgeErrorToNSError(Mishap.second))
  // And what Objective-C has, as Swift's.
  func string(_ which: Int32) -> String { objc_string(which)! }
  expect(string(0), "constant"); expect(string(7).count, 32); expect(string(7).utf8.count, 35); expect(string(7).hasSuffix("kurz"), true); expect(string(0) == string(0) + "", true)
  expect(objc_array()!.map { "\($0)" }, ["one", "two", "3"])
  let back: AnyObject = _bridgeErrorToNSError(Mishap.second); expect((back as? Mishap) == .second, true); expect((back as? any Error).map { "\($0)" }, "second")
}
// Objects whose class is made at run time, below a class of Swift's: as key-value observing does it, and by hand.
class Meter: NSObject {
  @objc dynamic var level = 0
  var name = "abc"
  func plain(_ a: Int) -> Int { a + level }
  func other() -> String { name + "!" }
}
final class SubMeter: Meter { override func plain(_ a: Int) -> Int { super.plain(a) * 2 } }
class Boxed<T>: NSObject { @objc dynamic var level = 0; var item: T; init(_ t: T) { item = t }; func get() -> T { item } }
@inline(never) func hide<T>(_ x: T) -> T { x }
do {
  let m: Meter = hide(SubMeter()); nonisolated(unsafe) var seen = 0
  let token = m.observe(\.level, options: .new) { _, change in seen += change.newValue ?? -100 }
  expect(String(cString: object_getClassName(m)) == String(cString: class_getName(SubMeter.self)), false)
  m.level = 5
  expect(seen, 5); expect(m.plain(1), 12); expect(m.other(), "abc!"); expect(type(of: m) == SubMeter.self, true); expect(m is SubMeter, true); expect("\(type(of: m))", "SubMeter")
  expect(Mirror(reflecting: m).superclassMirror?.children.count, 2)
  token.invalidate(); m.level = 6; expect(seen, 5); expect(m.plain(0), 12)
  let b = hide(Boxed("text")), t = b.observe(\.level) { _, _ in seen = 0 }
  b.level = 1; expect(seen, 0); expect(b.get(), "text"); b.item = "new"; expect(b.get(), "new"); expect((b as Any) is Boxed<String>, true); expect((b as Any) is Boxed<Int>, false)
  t.invalidate()

  let made = objc_allocateClassPair(SubMeter.self, "MadeMeter", 64)! as! NSObject.Type
  objc_registerClassPair(made)
  let extra = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "object_getIndexedIvars"), to: (@convention(c) (AnyObject) -> UnsafeMutableRawPointer).self)
  memset(extra(made), 0xff, 64)  // these bytes are after what Swift needs of the class
  let o = made.init() as! Meter
  o.level = 3; expect(o.plain(1), 8); expect(o.other(), "abc!"); expect(o.isKind(of: SubMeter.self), true)
}
// Errors that come out of Swift are the runtime's own objects, below NSError.
do {
  struct Shown: LocalizedError { var errorDescription: String? { "Shown" }; var failureReason: String? { "Because" } }
  struct Known: CustomNSError { static let errorDomain = "known"; var errorCode: Int { 7 }; var errorUserInfo: [String: Any] { ["a": 1, NSLocalizedDescriptionKey: "Text"] } }
  let shown: AnyObject = Shown() as NSError, known = Known() as NSError, plain = Mishap.second as NSError
  expect((shown as! NSError).localizedDescription, "Shown"); expect((shown as! NSError).localizedFailureReason, "Because")
  expect((Shown() as any Error).localizedDescription, "Shown")
  expect(known.domain, "known"); expect(known.code, 7); expect(known.userInfo["a"] as? Int, 1); expect(known.localizedDescription, "Text")
  expect(plain.domain, "CheckSwiftObjC.Mishap"); expect(plain.code, 1); expect(plain.localizedDescription.contains("CheckSwiftObjC.Mishap error 1"), true)
  expect(plain.isEqual(Mishap.second as NSError), true); expect(plain == Mishap.first as NSError, false); expect(plain.copy() as! NSError == plain, true)
  let wrapped = NSError(domain: "outer", code: 1, userInfo: [NSUnderlyingErrorKey: Mishap.first])
  expect(wrapped.underlyingErrors.first as? Mishap, .first)
}
print("DONE \(passed + failed) checks, \(failed) failed")
