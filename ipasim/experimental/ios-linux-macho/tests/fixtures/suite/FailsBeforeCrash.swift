// RUN: %target-run-simple-swift
// REQUIRES: executable_test
import StdlibUnittest

let tests = TestSuite("Fixture")
tests.test("fails") { expectEqual(1, 2) }
tests.test("crashes") {
  expectCrashLater()
  fatalError("as announced")
}
tests.test("passes") { expectEqual(1, 1) }
runAllTests()
