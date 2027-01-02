# UI tests (XCUITest) on Linux

[Sources, ABI probes and clean-room boundaries](EVIDENCE.md)

`apksim-ios-linux --xcuitest TESTS APP` runs a UI test bundle that Xcode built, as it is, against its app. This says how, and why it
is so. What works and what does not is listed in [../../../README.md](../../../README.md).

## Two processes

On a phone the tests run in an app of their own (NAME-Runner.app), and the app under test is another process that they only see from
outside. Tests are written for that: `launch()` starts a new process, a crash of the app does not end the tests, `launchEnvironment`
is the app's alone, and no test can reach into the app. So here too:

    apksim-ios-linux --xcuitest T.xctest App.ipa          the tests: loads T.xctest into the kit, and runs its XCTestCases
      └─ apksim-ios-linux --under-test FDS App.ipa -- ARGS  the app under test: a new process for each launch()

- The first process shows nothing. It gets the test bundle as its app, as `--xctest` does, so that finding, filtering, observing and
  reporting tests is the code that was there (Tests.m, Results.m).
- runtime/uitest.c starts the second with the runner's own executable, the device options of the first, and one data container per
  bundle identifier, and forwards its log. It ends with the first (PR_SET_PDEATHSIG), however that ends.
- They talk with the commands of the control channel, which every tool uses already, and not in a second protocol. One command was missing: `xcui`
  (UIKit/core/UITestTree.m), which gives what a UI test sees. Text in it is JSON, so that every label survives it.
- These commands read the screen and write files, and a port on this machine is open to all its users. So they go over a pair of sockets that the
  second process inherits, and there is no port, unless `--control auto` asks for one as well (`--control-token-file` goes with it).
- The first thing that comes back is the lock on the data container. The tests hold it until they end, and hand it to each launch: else another run of
  the same app could take the container between two of them.

Of the runner app that Xcode makes only the `.xctest` is used. Its program and the frameworks in it are Apple's: they are never
loaded, and the fixture in this repo does not have them.

## What a test sees: the snapshot

`xcui tree` answers with a tree of elements: type, identifier, label, value, placeholder, frame in points, enabled, selected, whether it is
typed into, and a number. It is made from the views and from the accessibility elements of the app, in the order of the tree. The number stands
for the view or element until the next `tree`: `xcui hittable N` and `xcui hit N` ask about the very same thing.

Apple documents the types and the attributes, and not which view becomes what. That was observed: the fixture (ios_app/UITests) was asked
for `snapshot()` on every page of it on Apple's simulator, and the table in UITestTree.m follows what came back. Where the fixture
says nothing the choice is marked UNDOCUMENTED there.

Some of what was observed is not what one would think: a query finds what is behind a sheet or an alert (`exists`, and not `isHittable`), and `snapshot()` leaves
it out; a table has all its rows,
also those that never were on the screen (its data source is asked for them), and a collection only those that it shows; an empty text field
has its placeholder for a `value`.

System windows (a permission alert) are not the app's. `xcui system` has them, and `XCUIApplication(bundleIdentifier:
"com.apple.springboard")` is a view of that tree. Register other apps explicitly with `--xcui-app`.
Each bundle has its own data container and lock. The host runs one app at a time, so a switch requires terminating
the first app within a test. Before the next test starts, the runner ends any remaining companion after the previous
test's failure screenshot and crash report. A query keeps its owning app even after a switch. A control with the same name in the new app cannot satisfy it.

## Queries

A query is a list of steps (descendants or children of a type; matching; containing) from the application, and an element a query and how
to pick from it (the only one, an index, the first match). Nothing is looked up when they are made: each access takes a new snapshot and
walks it. An access that needs an element which is not there fails the test with the query in words, as Apple's does; `exists`,
`waitForExistence` and `isHittable` say no instead, and `count` is 0. When the app does not run the first three still say no, and
`count` and `allElementsBoundByIndex` fail, as what is not known is not 0. An element that several match is a failure too, unless `firstMatch` or
an index picked it.

The matches come level by level, those nearest to the application first: `app.buttons` has the tabs before the buttons of the page. A missing element is
looked for three times, a second apart.

## Events

The app draws and moves while a gesture is played: the command comes back when the gesture is over. Before each event, and after it, the
test waits until the app is quiet (`settle`), at most a few seconds, as an app with an endless animation never is. An element that is off
the screen is scrolled to before it is touched, as is documented.

Swipes are played as the fixture's canvas felt them on the simulator: 200 points through the middle of the element, or less in a smaller one, at three speeds
(XCUIEvents.m). A list goes as far as there. The keyboard takes the space reserved by the layout.
`KeyboardProbe` in ios_app/UITests/Experiments/OnDevice records which keys are buttons, their labels and identifiers,
and how the letters change after Shift. The runner supplies a logical English keyboard with approximate key rectangles.
Both a key tap and a tap at its center edit the current responder. There are no keyboard pixels in screenshots.

## Accessibility audits

The driver audits one snapshot. An issue handler may query the element, ignore an issue by returning true,
or throw an error. The Swift overlay relays the error after the synchronous Objective-C walk and stops
calling the handler. Unhandled findings fail the test. Unsupported audit options fail even when mixed
with supported ones, before examining any element.

The heuristics are UNDOCUMENTED. The driver checks visible accessibility elements for missing spoken
descriptions and compares enabled controls with a 28 by 28 point minimum. An identifier alone cannot
name a control for VoiceOver. Frame dimensions cannot reveal a custom hit area.

## Device settings

Only Home is present on the virtual device. A capability query for an absent button returns false. A press fails explicitly.
A [simulated location](https://developer.apple.com/documentation/xcode/simulating-location-in-tests) overrides the launch fix
until cleared. The driver keeps the original location object. The app receives the coordinates and motion fields through the
location command and uses a fresh timestamp for the simulated fix. Authorization and delegate callbacks go through Core Location.

## Interruptions

An app in the background is brought to the front before an event. Then the test looks whether an alert of the system is up, or one of the app itself over the element
(an event at a coordinate does not ask for that one). The monitors get it, the last added first, until one returns true. What none of them
handles is answered as Apple's does: with Cancel where the alert has it, and else with what the alert asks for ("Allow"). Then the event goes on.
An event in the system's own alert (`com.apple.springboard`) is the test's answer, and none of this happens.

## Nothing passes silently

- What is not implemented is declared all the same, so that the bundle loads; a call records a failure that names it, and a gap.
- A class or function that is not even declared is a gap by the loader's own rule. A gap that a test's process meets while a test runs
  fails that test, by name. Gaps of the app are the app's: they are in the log, as always.
- An app that ends by itself fails the test that it ran in, with its status, whatever the test looked at, and also when it launches the app again. This is
  stricter than what was observed: Apple's looked for a crash report, and passed the test. Here a crash can be a fault of the runner, which has to be seen.
- A failure ends a test that does not go on after failures by throwing an exception, as Apple's does; a query or an event that fails ends every test. An
  exception must not go through an async function of Swift, a block of the main queue or a timer. They all run from a run loop, so a failure in one of
  them, or on another thread, is remembered, that code goes on, and the test ends when the loop is over that it waits in (Tests.m, `stopHere`). A worker can finish before the
  wait enters the loop, so the test also checks for a pending failure when the waiter returns. An `async` test, `setUp`,
  `tearDown` or teardown block goes on to its end and has failed. All of this was observed.
- An observer that fails fails the test that it is told of, and its code goes on. A query that fails before a test ends that test before its `setUp`, as observed.
  After a test Apple's process ends with an exception; here the other tests run.
- A run in which no test was found or selected ends with status 1. So does a run where every selected test skipped
  at runtime. The report keeps the individual skips. Finish observers run before the verdict and attachment cleanup.
- A launch needs a reply from the app’s main thread. A responsive app can still be animating.
  `tests/xcui_launch.py` checks a hang and a crash before the first query.
- The runner opens regular reports before loading the bundle. If an initializer exits early, even with status 0,
  the command fails and the report records an error. Each case’s totals and XML use the same snapshot of its issues.
- A run that ends in the middle of a test, by a crash, `--timeout`, a signal or `exit(0)`, is no success, and the JUnit report has the tests until then and why
  the last one did not end, with what went wrong in the classes around it (runtime/results.c). It has another name (`.part`) until it is whole. A process that hangs while it ends is ended ten seconds later (main.c, `end_within`).
- `tests/fixtures/UITestApp.py` compares every test of the fixture with what became of it on Apple's simulator, with those that must fail, each for the reason that it is about.

## The device

`XCUIDevice` is there without the app, and stays as it is from launch to launch: what a test sets goes to the app that runs, and with the options of
every later launch. An authorization that is reset while the app does not run is reset when it launches, whether that app asks or not. What `--permissions` says goes to the first launch only, as the app's data keeps it.

## Text input outside the view hierarchy

A cross-platform app can expose a separate accessibility element for each editor and use a shared input
view to handle keystrokes. In our own simulator build running on arm64 Linux (see EVIDENCE.md),
three editors each carried traits `0x800000040000`.
After a tap, bit `0x200000` appeared on that editor. On each of two presses of Next it moved to the next
editor. The responder handled text throughout. These bits are UNDOCUMENTED. Only elements with the observed
pair of traits and no more specific role are treated as text views. Reporting focus also requires a live
responder that takes text. CheckUIKitCore checks the combination, each half alone and resignation.
