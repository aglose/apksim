// Classes, protocols and generics of one framework, subclassed and extended in another and in the app.
import Base
import Foundation
import Middle

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; print("FAIL main.swift:\(line): got \(got), not \(want)") }
}

final class Twig: Branch { var bugs = "two"; override func title() -> String { "twig, \(super.title()), \(bugs) bugs" }; override class func make() -> Node { Twig("own") } }
class Knob: Slider { var turn = 1.5; override func activate() -> Int { Int(turn * 2) + super.activate() }; override func plain() -> String { super.plain() + "!" } }
final class Dial<T>: Knob { var extra: T?; override func activate() -> Int { super.activate() + MemoryLayout<T>.size } }
final class Named: Holder<[String]> { var suffix = "?"; override func text() -> String { super.text() + suffix } }
struct Local: Drawable { var layersUsed = 2; static var layers: Int { 9 } }
struct Inked: Drawable { func draw() -> String { "ink" }; func ink() -> Int { 5 } }
extension Knob { @objc func addedInApp() -> Int { addedInMiddle() + 1 } }
extension Control { @objc func alsoAdded() -> Int { label.count } }

do {
  let root = Twig("root"), leaf = Node.make(); root.add(leaf); root.add(Twig.make())
  expect(root.title(), "twig, node root with 3, two bugs"); expect(root.weight, 4 + 1 + 4); expect(leaf.parent === root, true)
  expect("\(type(of: Twig.make())) \(type(of: leaf))", "Twig Node"); expect((root as Node) is Branch, true)
}
expect(Node.ended, 4)

let k = Knob()
expect(k.activate(), 13); expect(k.press(), 26); expect(press(k), 26); expect(k.plain(), "control!"); expect(k.steps + [k.value], [1, 2, 3, 7])
expect(k.addedInMiddle(), 107); expect(k.addedInApp(), 108); expect(k.alsoAdded(), 7); expect(k.turn, 1.5)
let d = Dial<Int16>(); d.extra = 3
expect(d.press(), 30); expect(press(d), 30); expect(d.extra, 3); expect(d.addedInApp(), 108)
let made: [Control.Type] = [Control.self, Slider.self, Knob.self, Dial<Int>.self]; expect(made.map { $0.init().activate() }, [7, 10, 13, 21])
expect(objc_getClass("CheckSwiftFrameworks.Knob") as? Knob.Type == Knob.self, true); expect(k.responds(to: "addedInApp"), true)
expect(Named(["a"]).text(), "[\"a\"]?"); expect((Named([]) as Any) is Holder<[String]>, true); expect((Named([]) as Any) is Holder<[Int]>, false)

expect(describe(Local()), "Local: default 9 in black"); expect(describe(Inked()), "Inked: ink in 5"); expect(describe(Point(x: 1, y: 2)), "Point: point 1.0,2.0 in black")
let any: [Any] = [Local(), Point(x: 0, y: 0), 5]; expect(any.map { $0 is any Drawable }, [true, true, false])
var p = Point(x: 1, y: 2); p.y += 5; expect(p.y, 7); expect(p.sum, 6); expect(p[keyPath: \.x], 1); expect(MemoryLayout<Point>.size, 24)
let kinds: [Kind] = [.plain, .tagged("t"), .far(p)]
expect(kinds.map { switch $0 { case .plain: "plain"; case .tagged(let s): s; case .far(let q): "\(q.y)"; @unknown default: "new" } }, ["plain", "t", "7.0"])
expect(twice(3) { $0 * 5 }, 75)
do { _ = try risky(-4); expect(0, 1) } catch let t as Trouble { expect(t.code, -4) } catch { expect("\(error)", "") }
expect(try risky(4).x, 4)
let tally = Tally(); for n in 1...10 { _ = await tally.add(n) }; expect(await tally.add(0), 55)
expect(try await later(4), 5); do { _ = try await later(0); expect(0, 1) } catch { expect((error as? Trouble)?.code, 0) }
knobs_in_objc()
print("DONE \(passed + failed) checks, \(failed) failed")

@_cdecl("expect_c") public func expectC(_ ok: Int32, _ what: UnsafePointer<CChar>) { if ok != 0 { passed += 1 } else { failed += 1; print("FAIL Knobs.m: \(String(cString: what))") } }
extension NSObject { func responds(to name: String) -> Bool { class_respondsToSelector(object_getClass(self), sel_registerName(name)) } }
