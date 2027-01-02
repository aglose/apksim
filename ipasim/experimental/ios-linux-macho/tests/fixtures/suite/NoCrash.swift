// RUN: %target-run-simple-swift
// REQUIRES: executable_test
import StdlibUnittest

let tests = TestSuite("Fixture")
tests.test("lives on") { expectCrashLater() }
runAllTests()
