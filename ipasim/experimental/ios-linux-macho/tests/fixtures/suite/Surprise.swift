// RUN: %target-run-simple-swift
// REQUIRES: executable_test
import StdlibUnittest

let tests = TestSuite("Fixture")
tests.test("passes too").xfail(.always("")).code { expectEqual(1, 1) }
tests.test("passes") { expectEqual(1, 1) }
runAllTests()
