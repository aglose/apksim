#!/usr/bin/env python3
"""Read only calls in our assertion client, compiled for the arm64 simulator. Never inspect SDK declarations."""
import re
import sys

# Fixed arguments only. A message can have additional variadic arguments.
fixed = {
    "_XCTFailureFormat": "i64 i64",
    "_XCTDescriptionForValue": "ptr",
    "_XCTGetCurrentExceptionReasonWithFallback": "ptr",
    "_XCTFailureHandler": "ptr i1 ptr i64 ptr ptr",
    "_XCTSkipHandler": "ptr i64 ptr",
    "_XCTSkipHandlerForExpectedValue": "ptr i1 ptr i64 ptr",
    "_XCTSkipHandlerForException": "ptr ptr ptr i64 ptr",
}
seen = set()
for line in sys.stdin:
    call = re.search(r"\b(?:call|invoke) .*@(_XCT\w+)\((.*)\)", line)
    if not call or call[1] not in fixed:
        continue
    name, arguments = call.groups()
    expected = fixed[name].split()
    actual = [arg.split()[0] for arg in arguments.split(", ") if arg]
    if actual[:len(expected)] != expected:
        sys.exit(f"{name}: expected {expected}, got {actual}")
    if name == "_XCTGetCurrentExceptionReasonWithFallback" and not arguments.endswith(" null"):
        sys.exit(f"{name}: expected a null pointer")
    seen.add(name)
if seen != set(fixed):
    sys.exit(f"missing calls: {sorted(set(fixed) - seen)}")
for name, types in fixed.items():
    print(f"{name} {types}")
