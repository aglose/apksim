// The Swift language against the runner's standard library, compiled as a debug build does it. Each file is one subject.
nonisolated(unsafe) var passed = 0, failed = 0

func expect<T: Equatable>(_ got: @autoclosure () throws -> T, _ want: T, _ what: String = "", line: Int = #line, file: String = #fileID) {
  do {
    let value = try got()
    if value == want { passed += 1; return }
    print("FAIL \(file):\(line) \(what): got \(value), not \(want)")
  } catch {
    print("FAIL \(file):\(line) \(what): threw \(error)")
  }
  failed += 1
}

let subjects: [(String, () -> Void)] = [
  ("generics", generics), ("casts", casts), ("keypaths", keyPaths), ("codable", codable), ("strings", strings), ("numbers", numbers),
  ("collections", collections), ("errors", errors), ("closures", closures), ("reflection", reflection), ("references", references),
  ("resources", resources), ("printing", printing),
]
for (name, run) in subjects {
  let before = (passed, failed)
  run()
  print("\(failed == before.1 ? "PASS" : "FAIL") \(name) (\(passed - before.0) checks)")
}
print("DONE \(passed + failed) checks, \(failed) failed")
