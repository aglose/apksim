#!/bin/bash
# On an arm64 Mac with Xcode. Print only diagnostics for our sources. Inspect only our own objects.
set -euo pipefail
cd "$(dirname "$0")"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
frameworks="$(xcode-select -p)/Platforms/MacOSX.platform/Developer/Library/Frameworks"
compile() {
  xcrun clang -fno-caret-diagnostics -fobjc-arc -F"$frameworks" "$@" 2> >(grep -E '^(apple|asserts|printer)\.m:' >&2)
}
xcrun --sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fno-caret-diagnostics -fobjc-arc -fmodules \
  -F"$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer/Library/Frameworks" -S -emit-llvm types.m -o - \
  2> >(grep '^types.m:' >&2) | grep -E '^@type_|^@[^ ]* = .*\[2 x i8\]'
platform="$(xcode-select -p)/Platforms/iPhoneSimulator.platform/Developer"
xcrun --sdk iphonesimulator swiftc -target arm64-apple-ios17.0-simulator -Xcc -fno-caret-diagnostics \
  -F"$platform/Library/Frameworks" -I"$platform/usr/lib" -parse-as-library -c Imports.swift -o "$out/imports.o" \
  2> >(grep '^Imports.swift:' >&2)
nm -u "$out/imports.o" | xcrun swift-demangle | grep XCTest
simulator() {
  xcrun --sdk iphonesimulator clang -target arm64-apple-ios17.0-simulator -fno-caret-diagnostics -fobjc-arc -fmodules \
    -fno-autolink -F"$platform/Library/Frameworks" "$@" 2> >(grep -E '^(asserts|selectors)\.m:' >&2)
}
simulator -Werror=objc-method-access -c selectors.m -o "$out/selectors.o"
for selector in setUpWithCompletionHandler: tearDownWithCompletionHandler: expectationForPredicate:evaluatedWithObject:handler:; do
  nm -u "$out/selectors.o" | grep -F "objc_msgSend\$$selector"
done
for lang in objective-c objective-c++; do
  simulator -x "$lang" -S -emit-llvm asserts.m -o - | python3 check-calls.py
done
compile -x objective-c++ -fmodules -fno-autolink -c asserts.m -o "$out/calls.o"
nm -u "$out/calls.o" | grep XCT
compile printer.m "$out/calls.o" -lc++ -framework Foundation -o "$out/printer"
"$out/printer"
mkdir "$out/Probe.xctest"
compile -bundle apple.m "$out/calls.o" -lc++ -framework XCTest -framework Foundation -Wl,-rpath,"$frameworks" -o "$out/Probe.xctest/Probe"
# Deliberate failures and skips. The observations come from our override and our own catch blocks.
status=0
xcrun xctest "$out/Probe.xctest" > "$out/results" 2>&1 || status=$?
cat "$out/results"
test "$status" = 1
grep -q '^a failure that ends the test: _XCTestCaseInterruptionException' "$out/results"
grep -q 'Executed 8 tests, with 6 tests skipped and 1 failure' "$out/results"
