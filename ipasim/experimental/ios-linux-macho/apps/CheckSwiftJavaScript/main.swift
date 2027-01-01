import Foundation
import JavaScriptCore

var checks = 0, failed = 0
func check(_ good: Bool, _ what: String = "", line: Int = #line) {
  checks += 1
  if !good { failed += 1; print("FAIL line \(line) \(what)") }
}
func same(_ value: JSValue?, _ text: String, line: Int = #line) { check(value?.toString() == text, "\(value?.toString() ?? "nil"), not \(text)", line: line) }

@objc protocol CounterExports: JSExport {
  var count: Int { get set }
  var title: String { get }
  static func make(from: Int) -> Counter
  func add(_ n: Int, twice: Bool) -> Int
  func each(_ handler: JSValue)
  func numbers() -> [Int]
  func describe(_ options: [String: Any]) -> String
}
@objc class Counter: NSObject, CounterExports {
  dynamic var count = 0
  dynamic var title: String { "counter at \(count)" }
  static func make(from: Int) -> Counter { let c = Counter(); c.count = from; return c }
  func add(_ n: Int, twice: Bool) -> Int { count += twice ? 2 * n : n; return count }
  func each(_ handler: JSValue) { for i in 0..<count { handler.call(withArguments: [i]) } }
  func numbers() -> [Int] { Array(0..<count) }
  func describe(_ options: [String: Any]) -> String { options.keys.sorted().map { "\($0)=\(options[$0]!)" }.joined(separator: ",") }
}

func values() {
  let context: JSContext = JSContext()
  same(context.evaluateScript("[1, 2, 3].map(x => x * 2).join('-')"), "2-4-6")
  context.setObject(["a": 1, "b": ["x", "y"]], forKeyedSubscript: "data" as NSString)
  same(context.evaluateScript("data.b[1] + data.a"), "y1")
  let list = context.evaluateScript("[1, 'two', true]")!.toArray()!
  check(list.count == 3 && list[0] as? Int == 1 && list[1] as? String == "two" && list[2] as? Bool == true)
  let object = context.evaluateScript("({n: 1.5, inner: {k: 'v'}})")!.toDictionary() as! [String: Any]
  check(object["n"] as? Double == 1.5 && (object["inner"] as? [String: Any])?["k"] as? String == "v")
  let value = JSValue(object: ["k": "v"], in: context)!
  check(value.forProperty("k").isString && value.hasProperty("k") && value.objectForKeyedSubscript("none").isUndefined)
  value.setValue(5, forProperty: "five")
  check(value.forProperty("five").toInt32() == 5 && value.deleteProperty("five"))
  check(JSValue(newObjectIn: context).isObject && JSValue(newArrayIn: context).isArray && JSValue(undefinedIn: context).isUndefined && JSValue(nullIn: context).isNull)
  check(JSValue(int32: -4, in: context).toInt32() == -4 && JSValue(bool: true, in: context).toBool() && JSValue(double: 0.5, in: context).toDouble() == 0.5)
  check(JSValue(point: CGPoint(x: 3, y: 4), in: context).toPoint() == CGPoint(x: 3, y: 4) && JSValue(rect: CGRect(x: 1, y: 2, width: 3, height: 4), in: context).toRect().width == 3)
  check(JSValue(newRegularExpressionFromPattern: "a", flags: "g", in: context).isInstance(of: context.objectForKeyedSubscript("RegExp")!))
  check(JSValue(newBigIntFrom: Int64(7), in: context)!.compare(Int64(8)) == .lessThan && JSValue(newBigIntFrom: "12", in: context)!.toInt64() == 12)
  check(context.evaluateScript("null")!.toObject() is NSNull && context.evaluateScript("undefined")!.toObject() == nil)
  check(context.evaluateScript("({a: 1})")!.invokeMethod("hasOwnProperty", withArguments: ["a"]).toBool())
  check(context.globalObject.isEqual(to: context.evaluateScript("this")))
}
func functions() {
  let context: JSContext = JSContext()
  var messages: [String] = []
  let log: @convention(block) (String) -> Void = { messages.append($0) }
  context.setObject(log, forKeyedSubscript: "log" as NSString)
  let old: @convention(block) (JSValue, Int) -> Double = { $0.toDouble() + Double($1) }
  context.setObject(unsafeBitCast(old, to: AnyObject.self), forKeyedSubscript: "add" as NSString)
  context.evaluateScript("log('one'); log(add(1.5, 2)); log()")
  check(messages == ["one", "3.5", "undefined"], "\(messages)")
  var seen: String?
  context.exceptionHandler = { _, exception in seen = exception?.toString() }
  check(context.evaluateScript("missing.call()")!.isUndefined && seen?.hasPrefix("ReferenceError") == true, seen ?? "")
  let arguments: @convention(block) () -> Int = { JSContext.currentArguments().count + (JSContext.current() == nil ? 100 : 0) }
  context.setObject(arguments, forKeyedSubscript: "counts" as NSString)
  same(context.evaluateScript("counts(1, 2, 3)"), "3")
  let double = context.evaluateScript("(x) => x * 2")!
  same(double.call(withArguments: [21]), "42")
  check(context.objectForKeyedSubscript("Date").construct(withArguments: [1000]).toDate() == Date(timeIntervalSince1970: 1))
  let promise = JSValue(newPromiseIn: context) { resolve, _ in resolve?.call(withArguments: ["kept"]) }!
  promise.invokeMethod("then", withArguments: [unsafeBitCast(log, to: AnyObject.self)])
  check(messages.last == "kept")
}
func exports() {
  let context = JSContext(virtualMachine: JSVirtualMachine())!
  context.setObject(Counter.self, forKeyedSubscript: "Counter" as NSString)
  let counter = Counter()
  context.setObject(counter, forKeyedSubscript: "counter" as NSString)
  same(context.evaluateScript("counter.addTwice(3, true) + counter.title"), "6counter at 6")
  context.evaluateScript("counter.count = 3; var sum = 0; counter.each(n => sum += n)")
  check(counter.count == 3 && context.objectForKeyedSubscript("sum").toInt32() == 3)
  same(context.evaluateScript("counter.numbers().concat(9).join()"), "0,1,2,9")
  same(context.evaluateScript("counter.describe({b: 2, a: 'x'})"), "a=x,b=2")
  same(context.evaluateScript("Counter.makeFrom(8).count + ' ' + (Counter.makeFrom(1) instanceof Counter)"), "8 true")
  check(context.objectForKeyedSubscript("counter").toObject() as? Counter === counter && context.objectForKeyedSubscript("counter").toObjectOf(Counter.self) as? Counter === counter)
  let managed = JSManagedValue(value: context.evaluateScript("var kept = {}; kept"), andOwner: counter)!
  JSGarbageCollect(context.jsGlobalContextRef)
  check(managed.value.isObject)
}
func ends() {
  weak var context: JSContext?
  weak var object: Counter?
  autoreleasepool {
    let c = JSContext()!, o = Counter()
    context = c
    object = o
    c.setObject(o, forKeyedSubscript: "o" as NSString)
    c.evaluateScript("var closure = () => o; o.count = 4")
  }
  check(context == nil && object == nil)
}
autoreleasepool { values() }
autoreleasepool { functions() }
autoreleasepool { exports() }
ends()
print("DONE \(checks) checks, \(failed) failed")
