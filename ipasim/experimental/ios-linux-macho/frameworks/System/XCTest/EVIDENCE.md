# Evidence for the XCUITest interface

This inventory covers the new XCUIAutomation header, changes to the existing XCTest header,
and the names used in their implementations. It starts with the [clean-room rule](../../../swift/SwiftUI/DESIGN.md#2-clean-room-what-may-be-used).
The original author had seen Apple interface files. The replacement started from a tree with the affected declarations,
assertion implementation and two suspect literals removed. The replacement authors had seen neither those files nor the removed code.
The pre-existing XCTest interface is from the base branch.

## Repeating the observations

From `experimental/ios-linux-macho` on an arm64 Mac with Xcode 26.1, use a disposable iOS 26.1 simulator.
The device probe launches the sample app. It does not change the recording or either checked-in binary.

```sh
python3 ios_app/UITests/build.py --experiment --record "$DEVICE"
python3 ios_app/UITests/Experiments/check-values.py
ios_app/UITests/Experiments/run.sh

tmp=$(mktemp -d)
unzip -p fixtures/UITestAppUITests.zip '*/UITestAppUITests' > "$tmp/client"
nm -u "$tmp/client" | xcrun swift-demangle
otool -L "$tmp/client"
strings "$tmp/client" | grep -E 'WithCompletionHandler:|AndReturnError:|^XCUI'
```

* **Values** means `Experiments/OnDevice/Values.m`. The tests print the actual numbers, string contents,
  error codes, dictionary keys and caught exceptions. **Numbers** compiles an initializer for each local enumerator
  twice in a small client and compares only its integer constants. All 147 agree, including the base's waiter and error codes.
* **Calls** means `Experiments/run.sh`. For the arm64 iOS simulator it prints the type encodings of our variables in
  `types.m`, the imports of `Imports.swift` and `selectors.m`, and the argument types at call sites in `asserts.m`
  compiled as Objective-C and Objective-C++. On arm64 macOS the Objective-C++ client also runs with our stand-ins
  in `printer.m` and then in a real test (`apple.m`). One intentional failure interrupts the last part of `testEach`
  and six tests skip. The script checks this.
  There is no enumeration of runtime classes. Only the client objects and their own output are inspected.
* **Fixture** means the imports and names of the unmodified Xcode product above and the calls in `ios_app/UITests/Tests`.
  The simulator recording and the Linux comparison are described in [DESIGN.md](DESIGN.md). No Apple runner or framework is packed.

## XCUIAutomation

Links are Apple public documentation. Each row covers the members in our header belonging to that type, including the
Swift spellings. The Objective-C view supplies selector spellings. Memory ownership, nullability and importer attributes in
our declarations are implementation choices where the documentation leaves them open (UNDOCUMENTED). The header is a subset.

| Declarations | Evidence |
|---|---|
| All 83 [element types](https://developer.apple.com/documentation/xcuiautomation/xcuielement/elementtype), [size classes](https://developer.apple.com/documentation/xcuiautomation/xcuielement/sizeclass), [key modifiers](https://developer.apple.com/documentation/xcuiautomation/xcuielement/keymodifierflags) | Values, Numbers and Calls. The element numbers in UIKit's tree have the same meaning. |
| [Application state](https://developer.apple.com/documentation/xcuiautomation/xcuiapplication/state-swift.enum), [protected resources](https://developer.apple.com/documentation/xcuiautomation/xcuiprotectedresource), [audit options](https://developer.apple.com/documentation/xcuiautomation/xcuiaccessibilityaudittype), [appearance](https://developer.apple.com/documentation/xcuiautomation/xcuidevice/appearance-swift.enum) and [buttons](https://developer.apple.com/documentation/xcuiautomation/xcuidevice/button) | Values, Numbers and Calls. Resources have signed values, including negative ones. |
| All exported [attribute names](https://developer.apple.com/documentation/xcuiautomation/xcuielement/attributename), [keyboard keys](https://developer.apple.com/documentation/xcuiautomation/xcuikeyboardkey) and [gesture velocities](https://developer.apple.com/documentation/xcuiautomation/xcuigesturevelocity) | Values prints the strings with non-ASCII characters escaped, and default, fast and slow as −10, −30 and −20. Fixture imports delete, fast and slow. |
| [XCUIElementTypeQueryProvider](https://developer.apple.com/documentation/xcuiautomation/xcuielementtypequeryprovider) including every shorthand in APX_XCUI_QUERIES, firstMatch and disclosedChildRows | Public provider property list, paired by meaning with the measured element types. The macro and its order are local. |
| [XCUIElementQuery](https://developer.apple.com/documentation/xcuiautomation/xcuielementquery) | Every property, subscript, lookup, predicate, child and descendant selector. Fixture exercises both Swift and Objective-C clients. |
| [XCUIElementAttributes](https://developer.apple.com/documentation/xcuiautomation/xcuielementattributes), [XCUIElementSnapshot](https://developer.apple.com/documentation/xcuiautomation/xcuielementsnapshot) and [XCUIElementSnapshotProviding](https://developer.apple.com/documentation/xcuiautomation/xcuielementsnapshotproviding) | All attribute getters, children, dictionary and snapshot. Values also shows frame keys X, Y, Width, Height. System display and window IDs are omitted. |
| [XCUIElement](https://developer.apple.com/documentation/xcuiautomation/xcuielement) including ApxEvents | Queries, waits, gestures, coordinates, text, picker, slider, key and pointer methods. Categories are local file boundaries. |
| [XCUICoordinate](https://developer.apple.com/documentation/xcuiautomation/xcuicoordinate) | Referenced element, point, offset, tap, press, drag and pointer operations. |
| [XCUIScreen](https://developer.apple.com/documentation/xcuiautomation/xcuiscreen), [XCUIScreenshotProviding](https://developer.apple.com/documentation/xcuiautomation/xcuiscreenshotproviding) and [XCUIScreenshot](https://developer.apple.com/documentation/xcuiautomation/xcuiscreenshot) | Screen accessors, screenshot, image and PNG representation. Fixture testScreenshot uses both providers. |
| [XCUIApplication](https://developer.apple.com/documentation/xcuiautomation/xcuiapplication) | Constructors, arguments, environment, state, lifecycle, URLs, waits, reset and audit including XCUIAccessibilityAuditIssue. |
| [XCUIDevice](https://developer.apple.com/documentation/xcuiautomation/xcuidevice) | Shared instance, orientation, appearance, buttons, pointer support and the forward declarations for Siri and system. DeviceButtonTests exercises capability queries and Home. |
| [XCUILocation](https://developer.apple.com/documentation/xcuiautomation/xcuilocation), [initWithLocation:](https://developer.apple.com/documentation/xcuiautomation/xcuilocation/init(location:)), [location](https://developer.apple.com/documentation/xcuiautomation/xcuilocation/location), [debugDescription](https://developer.apple.com/documentation/xcuiautomation/xcuilocation/debugdescription), [XCUIDevice.location](https://developer.apple.com/documentation/xcuiautomation/xcuidevice/location) | Apple's public documentation gives the Objective-C identifiers (the initializer's Markdown page gives `c:objc(cs)XCUILocation(im)initWithLocation:`), Swift names, NSObject superclass, copy semantics of the wrapped CLLocation, optional read/write device proxy, and latitude, longitude and course. The existing fixture imports the class and sets the proxy in UnsupportedTests/testPlace. LocationTests adds reads, replacement, reset and a separate app observing the change. |
| [XCUIAccessibilityAuditIssue](https://developer.apple.com/documentation/xcuiautomation/xcuiaccessibilityauditissue) | Public properties `auditType`, `compactDescription`, `detailedDescription` and optional `element`. AccessibilityAuditTests reads all four. |
| [Swift audit method](https://developer.apple.com/documentation/xcuiautomation/xcuiapplication/performaccessibilityaudit%28for%3A_%3A%29.md) | The public Swift declaration and DocC symbol identify the throwing method, actor, default options and optional throwing handler. The symbol imported by the Xcode fixture matches the Swift overlay export. The Objective-C import name `_apxPerformAccessibilityAudit` is local. |

## XCTest

| Declarations and changes | Evidence |
|---|---|
| [XCTest](https://developer.apple.com/documentation/xctest/xctest) setup and teardown completion selectors | Calls imports `setUpWithCompletionHandler:` and `tearDownWithCompletionHandler:` in selectors.m. Fixture overrides async setup and synchronous teardown. |
| [XCTestCase](https://developer.apple.com/documentation/xctest/xctestcase) interruption monitor pair, predicate expectation and teardown block | Fixture exercises the interruption monitor and teardown block. Calls imports `expectationForPredicate:evaluatedWithObject:handler:` in selectors.m. The local refinement keeps the Objective-C method available to the Swift overloads. |
| [XCTNSPredicateExpectation](https://developer.apple.com/documentation/xctest/xctnspredicateexpectation) and XCPredicateExpectationHandler | Initializer, object, predicate, handler and block type. Fixture imports the class. |
| [XCTContext](https://developer.apple.com/documentation/xctest/xctcontext) and [XCTActivity](https://developer.apple.com/documentation/xctest/xctactivity) | Named block, activity name and attachment. Fixture imports the generic throwing runActivity and both throwing addTeardownBlock functions, including the async Sendable one. |
| [XCTAttachment](https://developer.apple.com/documentation/xctest/xctattachment) image and screenshot factories, quality and lifetime | Values, Numbers and Calls. Original, medium and low are 0, 1, 2. Keep always is 0, delete on success is 1. JPEG compression factors are UNDOCUMENTED approximations. |
| XCTIssueType and XCTestErrorDomain | Values and Numbers. Assertion 0, thrown error 1, uncaught exception 2, performance 3, system 4, unmatched expected failure 5. The domain printed by the client is com.apple.XCTestErrorDomain. |
| Swift accuracy overloads and both async XCTWaiter.fulfillment functions | Calls, specifically the demangled imports of Imports.swift. The floating-point equality overload is also imported by Fixture. |
| ApxXCTThrown, ApxXCTAwaits, ApxXCTSkipHere, nullable source file, all Apx and _apx helpers and categories in XCTestPrivate.h | Local bridge and bookkeeping between Tests.m, Results.m, the Swift overlay and the UI driver. They have no Apple counterpart required for linking. |

## Objective-C assertion ABI

The public [assertions](https://developer.apple.com/documentation/xctest) in our client compile to calls whose names
come from its undefined symbols. Fixture imports the four assertion helpers. The three Objective-C skip handlers
are observed in Calls only. For both languages, `check-calls.py` checks the fixed argument types of all seven helpers
at the client's LLVM call sites. The two format arguments and all source lines use 64 bits. The boolean arguments
use one bit in the IR. The corresponding choices of NSUInteger and BOOL in the implementation and printer are
inferred, as are pointer types and ownership. These UNDOCUMENTED details describe the tested arm64 targets only.
The selector names in the rest of the implementation come from the public types above.

| Import | What established its use |
|---|---|
| _XCTFailureFormat | Calls cases 0–30 and 35–55 print the pair of integers. First is fail 0, nil/not-nil 1–2, object comparisons 3–4, equality 5–6, accuracy 7–8, ordering 9–12, true/false 13–14, throws 15–17, no-throw 18–20. Second is ordinarily 0, 1 for an expression that raised, 2 or 3 for the observed exception checks. The formats follow the issue descriptions from apple.m. |
| _XCTDescriptionForValue | Calls prints the boxed value's encoding. testDescriptions records the rendering of booleans, integers, floating point and pointers. Other values fall back to the runner's description (UNDOCUMENTED). |
| _XCTGetCurrentExceptionReasonWithFallback | Calls passes a single null pointer in both languages. The pointee type and non-null behavior are unknown. We ignore the argument and use the active exception in runtime/eh.c. The generic fallback for a non-object exception is UNDOCUMENTED. |
| _XCTFailureHandler | Calls shows nil, the expected bit, C filename, source line, formatted condition and message with variadic arguments. Case 0 checks both an integer and an object. Fixture testFails checks the result. |
| _XCTSkipHandler, _XCTSkipHandlerForExpectedValue, _XCTSkipHandlerForException | Calls cases 31–34, 42–43 and 54 show file, line and optional message, preceded for conditional skips by expression and boolean or exception. apple.m records the resulting skip text. |
| _XCTSkipFailureException and _XCTestCaseInterruptionException | Calls imports both exception types and catches their instances. Values also catches a skip. Fixture imports the interruption type. |

## Other observations and limits

* Values catches **XCTElementQueryInvalidPredicate** for the key `hittable`. Snapshot errors have domain
  `com.apple.dt.xctest.ui-testing.error` and codes 10001 before launch, 10008 for no match and 10006 for multiple matches.
* **UNDOCUMENTED** — FocusTests asks only for the client-supplied KVC key `hasKeyboardFocus`. On iOS 26.1 the name and
  password fields start false, only the last tapped field is true, and Return clears both. The app stays false.
  The editable text view changes from false to true on tap. This is separate from `hasFocus` and ancestor typing.
  No public selector is added.
* **UNDOCUMENTED** — For non-view editors, the source was our own cross-platform app built for the arm64
  simulator and run on Linux. The app and test are outside this repository. To repeat the observation, use
  a form with three Compose text fields and Next actions. Log each non-view element's accessibility traits
  in `walkElement` in UIKit/core/UITestTree.m at each `xcui tree` request. Tap the first field, then advance
  twice with Next, taking a tree after each step. All three carried `0x800000040000` and the extra `0x200000`
  moved from the first field to the second and then the third. The shared responder took text. The app's
  five UI tests passed after mapping these traits. This is evidence for that client on this runner. Apple's
  classification of arbitrary non-view elements remains unverified. CheckUIKitCore supplies the
  bits explicitly to test the mapping and its negative cases.
* The fixture uses the SpringBoard bundle identifier for system alerts. Tree classifications, the BackButton identifier,
  the default alert action and gesture measurements come from the fixture observations described in DESIGN.md.
  Keyboard layout, gesture timing, synthesized failure text, retry counts, size classes and mappings for views the fixture
  does not show are UNDOCUMENTED approximations. The JSON flags, control commands, waits and limits are local conventions.
* Fixture imports the frameworks and Swift support library named by the loader. A missing symbol or method still goes
  through the ordinary gap mechanism. Neither a successful compile nor a matching selector proves behavior beyond the probes.
