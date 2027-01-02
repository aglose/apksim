// Combine: each file is one subject.
var subjects: [(String, () -> Void)] = [
  ("subscribers", subscribers), ("sources", sources), ("single values", singles), ("operators", operators), ("combining", combining),
  ("subjects", subjectsOfCombine), ("sharing", sharing), ("time", time), ("printing", printing), ("objects", objects), ("threads", threads),
  ("async", async), ("memory", memory),
]
#if canImport(ObjectiveC)
subjects += [("Objective-C objects", objectiveCObjects), ("bridges", bridges)]
#endif
for (name, run) in subjects {
  let before = (passed, failed)
  run()
  print("\(failed == before.1 ? "PASS" : "FAIL") \(name) (\(passed - before.0) checks)")
}
print("DONE \(passed + failed) checks, \(failed) failed")
