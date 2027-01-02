// A program whose main is asynchronous, compiled for release: the main actor has the main thread, with no app around it. It uses
// the smaller libraries: regular expressions and their builder, distributed actors, and <float.h>'s names.
import Darwin
import Distributed
import RegexBuilder

nonisolated(unsafe) var passed = 0, failed = 0
func expect<T: Equatable>(_ got: T, _ want: T, line: Int = #line) {
  if got == want { passed += 1 } else { failed += 1; print("FAIL Main.swift:\(line): got \(got), not \(want)") }
}

distributed actor Greeter {
  typealias ActorSystem = LocalTestingDistributedActorSystem
  distributed func greet(_ name: String) -> String { "hello \(name)" }
}

@main struct Main {
  static func main() async throws {
    expect(pthread_main_np(), 1)
    try await Task.sleep(for: .milliseconds(5))
    expect(pthread_main_np(), 1)
    try regularExpressions()
    let system = LocalTestingDistributedActorSystem(), greeter = Greeter(actorSystem: system)
    expect(try await greeter.greet("you"), "hello you")
    expect(try Greeter.resolve(id: greeter.id, using: system) === greeter, true)
    expect(Double.greatestFiniteMagnitude == DBL_MAX, true)
    print("DONE \(passed + failed) checks, \(failed) failed")
  }

  static func regularExpressions() throws {
    let date = /(?<year>\d{4})-(?<month>\d{2})-(\d+)/
    let m = "on 2024-05-17, 2025-06-18".firstMatch(of: date)!
    expect(m.year, "2024"); expect(m.output.month, "05"); expect(m.output.3, "17")
    expect("on 2024-05-17, 2025-06-18".matches(of: date).map(\.output.year), ["2024", "2025"])
    expect("a1b22c".replacing(/\d+/) { "<\($0.output)>" }, "a<1>b<22>c")
    expect("one, two;three".split(separator: /[,;]\s*/).map(String.init), ["one", "two", "three"])
    expect("Straße ÉCOLE".contains(/école/.ignoresCase()), true); expect("ab\ncd".matches(of: /^\w+$/.anchorsMatchLineEndings()).count, 2)
    expect("aaa".firstMatch(of: /a+?/)?.output, "a"); expect("x=1".wholeMatch(of: /y=1/) == nil, true); expect("foobar".firstMatch(of: /foo(?=bar)/)?.output, "foo")
    let price = Regex { "$"; Capture { OneOrMore(.digit); Optionally { "."; Repeat(.digit, count: 2) } } transform: { Double($0)! }; ZeroOrMore(.whitespace); TryCapture { ChoiceOf { "each"; "total" } } transform: { $0.count } }
    let p = "it is $12.50 total".firstMatch(of: price)!
    expect(p.output.1, 12.5); expect(p.output.2, 5)
    let made = try Regex("([a-z]+)@([a-z.]+)")
    expect("me@example.org".firstMatch(of: made)?.output[2].substring, "example.org")
    do { _ = try Regex("(a"); expect("no error", "") } catch { expect("\(error)".isEmpty, false) }
  }
}
