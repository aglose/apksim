// RUN: %target-run-simple-swift
// REQUIRES: executable_test
import StdlibUnittest

let tests = TestSuite("Fixture")
tests.test("lives on").xfail(.always("")).code { expectCrashLater() }
tests.test("passes") { expectEqual(1, 1) }
let more = TestSuite("More")
more.test("passes") { expectEqual(1, 2) }
runAllTests()
