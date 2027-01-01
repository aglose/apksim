// RUN: %target-run-simple-swift
// REQUIRES: executable_test
import StdlibUnittest

let tests = TestSuite("Fixture")
tests.test("passes") { expectEqual(1, 1) }
tests.test("crashes") {
  expectCrashLater()
  fatalError("as announced")
}
tests.test("fails as known").xfail(.always("")).code { expectEqual(1, 2) }
runAllTests()
