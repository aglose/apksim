# Instrumentation tests (`--instrument`), UiAutomator, bundles and movies

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Standalone ART instrumentation

AdbTests passes the launch settings, effective scales and simulated adb state to an isolated
instrumentation child over its standard input. The child validates the entire bounded message
before applying seeds. The parent does not send saved slot settings or subsequent guest writes.
AdbTest covers the protocol. On a Mac a signed test APK installed through adb passed the startup
identity and settings checks via am instrument.

The ART branches of `instrument.py` and `maestro.py` set `APKSIM_NO_DEFAULTS=1` for their children.
This keeps options such as `--anim-scale` in the user's defaults from breaking a headless ART run.

On Windows, `instrument.py --engine art` starts Java with `art_jdk.windows_launcher`. A timeout ends that
JVM directly without a SIGQUIT dump. Even a cold process takes its `-e` pairs on ART's UTF-8 pooled input
when there are any. Windows Java replaced a selector's non-ANSI characters with question marks, and
CreateProcess limits the whole command line to 32K. An idle pool member still gets empty input to retire.
`suitetimes.py` locks byte zero of the timing lock file with msvcrt. The shared job queue still requires Unix.
On Windows an exclusive delete-on-close file locks each output root. Directory handles prevent renames
during the walk. `art-output-check.py` checks reuse, interruption, retries and links to recordings. Run `python scripts/art-automation-check.py` for the manifest fixture, including
shards, isolated tests, workers and dependency selection. Windows skips the default engine and MCP.
`throughput.py` starts the Windows runner suspended to add it to a new job before its first child runs.
The job reports CPU and peak private committed memory. If job assignment is unavailable, elapsed time
and XML comparisons still work. `throughput-check.py` exercises a short-lived descendant.

For grouped and worker retries, instrument.py renames the previous ART failure bundle
within its class directory. A complete replacement or a passing retry retires the old
capture. TestBundles adds a fixed completion line after redaction. A placeholder or
truncated report cannot replace a complete capture. If the retry fails before the final
line, process.txt identifies the earlier evidence and records the new failure. The two
art-bundle scenarios in instrument-check.py cover both paths.

`--engine art --headless --instrument TEST.apk [-e KEY VALUE]... APP.apk` uses `InstrumentationRun` in
`art/src/dev/apksim/art`. It checks the test manifest's target package and searches the app's DEX before the
test APK's. `-e log true` lists without starting the app or executing test bodies. Custom runners and parameter
providers can still execute code to produce descriptions. Class and method selectors accept escaped commas in
parameter names. Shards use the signed hash of `method(class)`, with the remainder taken before the absolute
value. A missing selection is an error. A valid empty shard succeeds.

`GuestJUnit` asks Suite, Parameterized and custom JUnit runners in the APK for their own descriptions. It filters
a runner to the requested leaf and reports its real completion, failure or assumption through a RunNotifier.
For ordinary methods the APK's BlockJUnit4ClassRunner builds the Statement, including its rules. Small fixture
APKs that omit JUnit use the engine's assertion and fixture support and run on the main thread. With JUnit in
the APK, the instrumentation thread and the application's main looper run on separate host threads.
`InstrumentationApi.main` hands synchronous work to that looper, including launches and idle waits when there
is no activity yet. The registry supplies the target, arguments and a separate test context with the test APK's
resources. A runner subclass's newApplication, onCreate, onStart and finish run in the guest. AndroidX lifecycle monitors hear
the application and activity events, and ActivityScenario can launch helpers declared in the test manifest.

`InstrumentationApi` counts matching launches for class and intent-filter monitors. A blocking monitor can
supply a result without creating an activity. A blocked synchronous launch throws IllegalStateException.
Matching by class before resolution needs an explicit component. Waiting monitors also see implicit launches
at creation and resume. An instrumentation wait consumes the activity and removes the monitor, even on timeout.
`ActivityMonitorWaitTest` and `InstrumentationTest` cover both waits, hits, blocking and removal.

ART counts 99 network requests, 500 alarms, 151 jobs and 1,000 distinct broadcast receivers per guest.
A receiver follows the context it registered through, including activity and service wrappers. AndroidX
ActivityScenario's transient helper receivers stay outside the app quota so the runner can still close
a scenario at capacity. ART does not aggregate counts across fresh VMs or sibling processes.
`SystemLimitsTest` covers exhaustion and release. `AlarmTimeZoneTest` checks the API 37 executor listener
and cancellation through `dumpsys alarm`.

An instrumentation helper can temporarily cover an activity to finish it. For targets 28 and up
the ART engine defers state capture for such a cover until recreation. Other covers retain the normal
stop and save order. Activity contexts carry a display, and their local window manager can supply an
attached decor token to a panel. Application contexts cannot. StrictMode can report incorrect use of
a UI context. `penaltyDeath` raises a guest exception. Font conversion uses a piecewise curve at large
scales and the same curve in reverse for pixel conversions. Checked by `UiContextTest`, `ResourcesTest`,
`WindowsTest` and `LifecycleUpgradeTest`.

On wall-clock runs `waitForIdleSync` follows layouts that request another layout for at most 64 turns
or five seconds. A sleeping test thread leaves the main looper free, including `Thread.sleep(Duration)`
on JDK 17. Checked by `FramePacingTest`, `MainThreadSleepTest`, `RealTimeClockTest` and `IdleZooTest`.

The test context gets its own asset scope on first resource use. Its theme and nested drawable XML
resolve against the test APK even when the app has the same resource IDs. `InstrumentationTest` reloads
a vector after density changes. `RenderingUpgradeTest` checks the theme and vector paths.

Each ordinary test gets a fresh VM, including its statics. Ordinary class fixtures share a guest within the
class. Filtered custom runner leaves can repeat class setup. Arbitrary custom
runners, full Espresso and UiAutomator coverage, and per-method hard timeouts for fixture APKs without JUnit
remain incomplete. Use a process timeout. The raw result stream uses am instrument status codes. A test failure
exits 1 and an invalid target or selector exits 2.

`InstrumentationTest` runs the manifest and replaced-class fixture pairs, the deliberately mismatched process
variant and selection, listing and shard checks. With both Compose APKs built it also checks Suite, a runner
that repeats methods, parameter names with commas, the runner's application, an assumption and ActivityScenario.
The sample listing matched all 1,884 distinct default-runtime names in the verification build. A separate run of
20 selected tests passed 19 and skipped one on its declared assumption. Discovery alone does not establish
execution parity across the suite.

`TestBundles` writes the default engine's bundle from the same points. The body is the reflective call of the test
method (`GuestMember`), the Espresso handler is wrapped through `Espresso.BASE.failureHolder()`, and the runner's report
stands for the listener. The tree is read late for a handled failure, as an activity finishes. ART's bundle has no
deadline per part, `looper.txt` has no queued messages, and `logcat.txt` has no times or thread IDs.
If ActivityScenario has already hidden the decor, the deferred read traverses that still-attached
root only when the window itself hid it. Child visibility and the set of windows reported at failure
still apply. The two Espresso cases in bundle-check.py check the Compose text and the covered window.
During Activity.finish the main thread tries the capture lock once. If the Espresso handler holds it while
waiting for main, the body or teardown handles any pending tree. `InstrumentationTest` bounds this path at two
seconds with another thread holding the lock. If a redaction would alter `repro.sh`, the file contains only a notice
and exits 1. Never run a partly redacted shell command.
ART records whole options and their values during parsing. Replay skips saved defaults and keeps option-shaped
values in place so that removing worker and reporting options cannot turn a value into a sandbox opt-out.

`TestCoverage` reads the selected classes' lines from the DEX. The interpreter has no check for it. A covered method
(`Covered`) runs its own copy of the code, with the unused opcode 0x73 at each line's first instruction. At a mark the
interpreter counts the line, restores its instruction and puts the previous mark back. One copy per active
frame keeps memory linear in the method size. A line that loops to itself counts once until another line runs.
Covered methods are never compiled or inlined, and invocations count as they end. The universe holds every
line in the debug info.

`TestDependencies` uses the same interpreter marker at method entry. A frame goes straight back
to the original instructions after the first mark. Each selected class records its first hit in
an epoch, even when called on another guest thread. Discovery hits belong to all tests and class
fixture hits to every method in the suite. Keep each shared method's hits separate until teardown and
terminal status finish. Publish each record batch on fresh lines in one write. `scripts/art-automation-check.py`
checks that plain, isolated, sharded and recycled worker runs produce identical class sets, then selects a single affected test.
ART exit marks follow guest teardown, output publication and the runner footer. `Main` stops the
watchdog, flushes the streams and reports the exit code for the Python runner's early reaper.
The reaper checks a per-process ART tag after the footer to distinguish it from guest output.

ART's `TestMovies` captures already drawn windows after traversal. `MovieFrames` retains commands
per view, so a clean parent references a child's latest picture. The limit per guest is 65,536
commands and 16 million bitmap pixels. Replay runs no guest drawing code. Mutable image sources can
reflect later writes, including drawing still in progress through TextureView.lockCanvas. Tinted and
composite platform drawables, outlines, system bars, selection, drag and magnifier overlays may be
missing. A secure window suppresses the frame. Capture backs off for four times its cost and keeps
the final pending traversal before dismissal. `ArtMovie` encodes Motion-JPEG in memory one JPEG at a
time, repeats the last frame across gaps and writes the AVI index on close. The encoder also handles
MP4 requests through the documented AVI fallback. Run `scripts/record-check.py APP TEST OUT --engine art`
for failure retention, JUnit links and sidecars. `observer-gate.py` includes movies in the ART run.

`TestListeners` makes the listeners in the test's guest after the runner's onCreate, on the instrumentation thread.
Their descriptions carry the method's annotations. JUnit's own Result listener counts the events before
other listeners read the result. Its class initialization needs ObjectStreamClass.getFields in `GuestSerial`.
After teardown, the runner checks for unmatched replay requests before it sends the final callbacks and decides
whether to keep a bundle. With both Compose APKs built, `InstrumentationTest` checks a test that accepts HTTP 599.
`ReplayListener` must hear testFailure before testFinished and count one failure in Result for the same test that
the raw stream reports as failed. JUnit 4.13 also gets suite callbacks.
After the final callbacks for each test, the runner drains any new misses as listener failures. JUnit has
already counted that test, and the next test can share its guest. With two tests in one guest, the check
makes a request in the first testFinished or in testRunFinished. Both tests pass and the run fails in each case.

An ignored test starts no guest, so the next guest's listeners hear of it, or the last one's. A unit with only
ignored tests starts no listeners. A listener that throws or cannot be made fails the run. A broken listener
cancels instrumentation (shortMsg and INSTRUMENTATION_CODE 0), leaving the tests' own statuses intact.
The worker carries that count across units and reports it at EOF.
`instrument.py` reports a run failure even when a test also failed. A normal assertion failure alone still
finishes with code -1.

`TestStorageProvider` answers the storage authorities with host files (`Descriptors.openHostFile`), under
`cache/test-outputs` in the state folder by default. `TestFiles` checks each guest path component before
descending into it, including bundle class and method directories. File opens refuse symbolic links.
For parameterized JUnit names, Windows stores a colon as `%3A` and quotes the percent in a literal
`%3A`, `%3a` or `%25` first. The guest still reads and writes the original name.
Descriptors and streams use guest numbers. Duplicates share the open channel and its position, and guest
shutdown closes any left open. FileInputStream and FileOutputStream channels over regular descriptors
follow that same position. For Test Storage, `TestFileChannel` restricts access to both the stream
direction and the descriptor mode. Close and detach invalidate only that number's views. Mapping
takes a read-only snapshot and file locks are local to the open file and its duplicates.
`DescriptorChannelTest` exercises these rules through the provider. A Binder transfer snapshots the current append flag. Later changes are
local to each process. Transferring a native socket fails with IOException and leaves it open.
The host must keep the output directories stable during the run.

`--test-worker` runs units from stdin in the frames `TestWorker` reads. Each unit ends with APKSIM_UNIT,
then EOF retires the process with INSTRUMENTATION_CODE. Without that footer a clean worker can report a
spurious run failure. A test that ignores its timeout's interrupts for 10 s ends the process as on the default
engine. Before halting, ART stops child writers and removes temporary databases without taking SQLite
locks. The halt skips ordinary JVM shutdown hooks. `workers-check.py --engine art -n 1` compares the same 53 outcomes across single-process, recycled
and budgeted runs, including two deliberate process deaths, two assertion failures and replay.

`Launches` keeps the task of the test package's activities (ActivityScenario's helpers) apart from the app's when a start
clears the task. A second ActivityScenario still clears the first one's activity, as on a device. The default engine
leaves it, so `FailureBundleTest` starts its dialog activity with `startActivitySync`. The target Application's
callbacks exclude test-only helpers. A pending service bind retains the first intent per filter even if the
client unbinds before service creation. Thermal listeners get the initial NONE status on their executor.
ART has no thermal changes from the shell.

## Instrumentation tests (androidTest APKs)
`./apksim --instrument app-debug-androidTest.apk [-e KEY VALUE]... app-debug.apk` runs a test APK against the app as
`am instrument -w -r` would and prints its raw output (INSTRUMENTATION_STATUS blocks, exit 1 on any failure). As on a
device, the test APK's classes join the app's in one process: `AppClasses.installTest` serves them from `apksim:/test/`
after the app's (their class cache hints are `<package>.test.classes`). `Instrument` reads `<instrumentation>` from the
test manifest, finds the test classes (library packages are not searched), and runs each under `SimRunner`
(`@RunWith(AndroidJUnit4)` is pointed there by `android.junit.runner`). Tests run the Robolectric way, not the device
way: the test body on the main thread, Espresso/ActivityScenario through Robolectric's in-process `LocalUiController`
and `LocalActivityInvoker`, a simulated clock that jumps over idle time, and no window or Host loop. The
run's instrumentation is an instance of the class the manifest names (`SuiteRunner`, below), but the tests do not run in
its onStart. Its `newApplication` is asked ahead: when it is
not plain AndroidJUnitRunner, `RunnerApplication` first runs a probe test (with a plain Application, so the app's
onCreate does not run) that makes the runner and calls its newApplication with the manifest's class; the
Instrumentation shadow records the class it hands on to Instrumentation.newApplication and stops there, and every test
then gets that Application (`SimTestEnvironment` sets `Config.application`; Robolectric's global config is fixed
before the probe). If the runner's newApplication fails with the probe's context, the manifest's is kept, with a
line in the log; `--jvm -Dapksim.runnerApplication=false` skips the probe. The test app's `HarnessRunner` swaps in
`HarnessTestApplication` (`RunnerApplicationTest`). The runner's onCreate runs too, once a process at the first test's
setup, between the app's providers and its onCreate (`TestRunnerSetup.createRunner`), up to AndroidJUnitRunner's,
which keeps the arguments the runner passes on and returns instead of starting a run: the translator puts
`TestRunnerSetup.superOnCreate` at its start, so this also holds for a runner with a class between the two. The
listeners those arguments name (`listener`, which a report library's runner adds to) and any `-e listener` hear the
run through `TestRunnerSetup.LISTENERS`, as AndroidJUnitRunner registers them; they join at the first test, which they
hear started (tests ignored before it are replayed to them), and the arguments the runner passed on are the run's from
then on. Only a runner's own onCreate runs (AndroidJUnitRunner's would start a run), with the test APK's and the
target's contexts in place. Its own onStart follows, in the same way up to AndroidJUnitRunner's, where a device runs
the tests. `SuiteRunner.superOnStart` unwinds it from that method's start: inside it, its own try would catch that,
call `finish` before any test and return. A `finally` or a `catch (Throwable)` of the suite's around `super.onStart()`
does run then, ahead of the tests. `-Dapksim.runnerOnStart=false` leaves onStart out. Its own `finish` is called last,
after the results and the coverage are written, so one that hangs or ends the process loses neither. It is on the main
thread, in an environment of its own (`SuiteRunner.Finish`): the last test's is gone by then, and off the main thread
`runOnMainSync` and `waitForIdleSync` threw. So for a runner that has one the app starts once more in each process,
which with `--isolate` is once more per test. An app that cannot start twice in a process leaves `finish` uncalled,
with a line on stderr, and the run's status as it was. As in onStart, a `Future.get()` there for work posted to the
main thread never returns. `-Dapksim.runnerFinish=false` leaves finish out.
An argument that selects tests (`annotation`, `filter`,
`runnerBuilder` and the others), set by the onCreate, comes after the selection: a line on stderr names it. A listener that throws stops hearing the run and the run fails (exit
status), as JUnit drops a failing listener. A suite whose every test is ignored reaches no test setup, so its runner
and listeners are not set up. A class's `@ClassRule` and `@BeforeClass` run before its first test's setup, so
`SimRunner.configureSandbox` registers the run's arguments ahead of them (`TestRunnerSetup.registerArguments`): in the
first class of a process `InstrumentationRegistry.getArguments()` threw there (issue 1311). When that class has such
fixtures and the runner an onCreate of its own, the first test's environment is set up before them instead of after
(`SimRunner.setUpAhead`; Robolectric names that test, the first not ignored, as it configures the sandbox for the
class), so they get the arguments the onCreate passed on, and what it stored through the target context (preferences,
files, a kept applicationContext) reaches the fixtures and that test, with one Application.onCreate for both, under `--isolate` and in
workers too. If that setup fails, a `[apksim] setting up the first test ahead` line says so, the fixtures still run, and
the test fails with it; if the fixtures fail, the environment is torn down before the next class. Later tests, and
classes, get environments of their own as ever. A request the Application makes in a setup ahead of the fixtures comes before the
test's start, so `--network replay` does not fail the test for one it has no answer for (as in a `SimForeignRunner`), and
the Application's log lines there are not in that test's failure bundle. In that first class Application.onCreate now runs
before `@BeforeClass`, as on a device. JUnit has reported no test by then, so `Instrument.setUpAhead` names it on
stdout, `INSTRUMENTATION_APKSIM_AHEAD: <class>\t<method>` (escaped as the `APKSIM_DEPS` lines are), and prints the same line
without a name when the setup is over. `instrument.py` takes that test as the one running in between (`parse_all`): a
process that dies or hangs there fails it, and the rest run in a new process. One that dies later, in the fixtures, has no
test to blame, as ever (`instrument-check.py`, the *ahead* scenarios).
`ClassFixtureArgumentsTest` (ci-tests.sh and `exit-check.py`), `scripts/manifest-fixture-check.sh`.

`SuiteRunner` (issue 1869): `InstrumentationRegistry.getInstrumentation()` gives the tests one instance of the suite's
runner per process, as on a device, so a suite may cast it to its own class and use the fields and methods it added.
Before, they got Robolectric's `RoboMonitoringInstrumentation`, a new one for each test, and throwaway runners were made for
newApplication and for onCreate. Robolectric still makes its own for each test. Just before the test's
Application is made (`ShadowSimActivityThread`), the runner takes its place in the ActivityThread and the registry with a
copy of all its fields and its shadow's (`SuiteRunner.take`), so it starts each test in the state Robolectric's would, and
its overrides (`callActivityOnCreate` and the like) are called. Not in the probe: a runner that casts the Application in
`callApplicationOnCreate` threw there for the probe's plain one, and every test lost the runner's Application. Robolectric has
picked its own by then to start the Application with, which gives the place for the order of Android 17's
`ActivityThread.handleBindApplication`: newApplication, providers, the runner's onCreate, its `callApplicationOnCreate`
(`SuiteRunner.startApplication`). A runner may read in the last what it kept in onCreate. A runner's own `newActivity`
makes the activities, through a wrapper of the app's AppComponentFactory, which Robolectric and `ActivityController` ask;
they take only the class asked for or a subclass of it. At teardown Robolectric's is put back first, as Robolectric then calls `finish`. UiAutomator's `UiDevice` singleton lasts as
long as the instrumentation is the same object and holds the display manager of the test that made it:
`UiAutomatorTest#rotationTurnsTheDisplayAndTheApp` read the old display's size after another test. So at each test's setup the
one there gets the new display manager, and Robolectric's instrumentation for its own (`SuiteRunner.refreshDevice`), so that
`getInstance(instrumentation)` makes a new one. It must not be dropped: `UiObject`, `UiScrollable` and `getInstance()` then
threw in a suite that gets its device once, in `@BeforeClass` (`RunnerUiDeviceTest`). All this
needs the runner to be a `RoboMonitoringInstrumentation`, which Robolectric's `LocalActivityInvoker` casts to, so apksim
has its own `androidx.test.runner.MonitoringInstrumentation` (and `ExposedInstrumentationApi`) that extends it, ahead of
the monitor library's on the class path; AndroidJUnitRunner stays the test APK's. Its `start()` does nothing, so no
runner starts a second run. `interceptActivityUsing` (ActivityTestRule's `SingleActivityFactory`) is not supported and
says so, where it was ignored silently. An instrumentation started over adb keeps its APK's own class.
A `@Parameters` method may ask for the runner too. It runs as the runners of the classes are made, when the probe has
already made a suite's own; in a listing (`-e log true`), or with plain AndroidJUnitRunner, apksim's
`InstrumentationRegistry` makes it when first asked (`SuiteRunner.wanted`, one plain environment), so a listing that does
not ask costs nothing. No app is up at that point: see "Not done" below. A runner that throws in its constructor, onCreate, onStart or
finish gives a `[apksim] ... failed:` line and the run fails (exit 1), though the tests run, where a device's
instrumentation crashes. One that does not extend androidx.test's classes is not used, with a line.
On ART `InstrumentationApi.make` constructs the runner in each guest and, new, in the one that lists the tests.
`newActivity`, `callApplicationOnCreate`, the `callActivityOn...` methods, onStart and finish go through a suite's own
runner there too, in the same order (`Framework.create` and `startApplication`)
(finish once per guest, as a guest is a process of its own). `RunnerInstanceTest` and `RunnerParametersTest` run on both
engines; `exit-check.py` has the runners that throw.
A `@Parameters` method may also start the app and ask it for the names of the tests, as Patrol's does (issue 1886). On a
device the app runs before any test class is looked at. On ART the guest that lists the tests has none until
`getTargetContext()` is asked for it (`InstrumentationApi.target`, null before that). Then it starts there as for a test, in
the same order (`AppStart` in `InstrumentationRun.runOnce`), with the runner's onStart, and its `finish` once the list is
made. So the list runs on the instrumentation thread and the main looper beside it, as in a test. A list that does not ask
for the app costs what it did (30 interleaved listings of the test app's 2,314 tests: 0.28 s, 0.29 s before). Another thread
than the instrumentation's still gets null there. JUnit makes a class's runner, and so its list, again in front of each
test. A device's orchestrator does the same, with a process for the list and one for each test. So each test of a class that
started an activity for its list gets a guest of its own (`Suite.startsApp`); in a shared one the second list would
find the first one's server on its port. What a guest opened on a port of the host (`GuestNet`'s `LISTENS`, and a
`DatagramSocket` made with a port) closes with it (`GuestThreads.track`), as with a process: before, the
listing's server kept its port, and its thread went on to answer for an app that was gone. `OwnTestsActivityTest` (`-e ownTests
PORT`) is the fixture, run by `InstrumentationTest`; `GuestNetworkParityTest` has the ports. Patrol itself was not run. With
`--no-network` ART refuses a server on localhost too, so such a suite needs a network, and two processes at once (`--isolate
-j 2`) want the same port of the host: the second's app ends with a `BindException`.
On the default engine no app runs while the tests are listed. `SuiteRunner.noAppYet` says that, and names `--engine art`,
where a start of an activity came to nothing and the class waited for ever, and where `ActivityScenario.launch` failed with
Robolectric's words about its looper. Those come from `waitForIdleSync`, which it calls first and which fails there by itself
too. A class that starts an activity for its list and waits for nothing passed before and fails now: whether it will wait
cannot be told at the start. To run the app here would take a test thread beside the main thread, and one app for the list
and its test: the test body is on the main thread, and every test makes an Application of its own. `exit-check.py` has the
message.
Not done: a runner's `onException`, `callActivityOnNewIntent`, `callActivityOnPostCreate`
(ART does call this one) and `callActivityOnPictureInPictureRequested` are not called. On ART its `execStartActivity` and
`execStartActivities` are not either, as starts do not go through the instrumentation there. On the default engine a runner's
`newApplication` ends at its super call, so it cannot keep the Application it gets. There its onStart is on the app's main
thread, like the tests, where a device and ART have it on the instrumentation's. A latch and `runBlocking` with
`Dispatchers.Main` work in it, as in a test (the main queue runs meanwhile), but a `Future.get()` for work posted to the main
thread never returns, with no message, and `Looper.prepare()` throws. `--jvm -Dapksim.runnerOnStart=false` leaves such
an onStart out.

ART's `InstrumentationRun` uses the test APK's own JUnit when present. Without it, one static
`ExternalResource` field can wrap the class fixtures. Start it after the run's arguments are
registered and before `@BeforeClass`, close it after `@AfterClass` even when setup fails, and
skip both hooks during listing. `InstrumentationTest` runs the manifest suite with `-e fixture given`
and checks that a wrong argument fails in both the body and teardown.
Robolectric resets its providers before JUnit reports a test's end, so the Test Storage provider
(`SimTestStorage`: test_outputfiles, test_runfiles, internal_use and testargs, files under `--test-outputs DIR`,
default `cache/test-outputs` in the state folder) is registered again before each listener call. The test app's
`HarnessRunner` adds `RecordingListener` (`RunnerListenersTest`). When `ApkAot` reruns a test to train a cache for the
APK pair, `SimTestStorage` uses the recording's private slot directory before consulting either output property.
This keeps the test and its listeners from overwriting the original reports, even with inherited JVM options.

`Instrumentation.sendStatus` (issue 1271) writes the test's own blocks to the same stream, with the same formatting as
an adb server's `am instrument -r` (`LiveInstrumentation.rawStatus`). The framework drops them without a watcher.
`TestRunnerSetup.watcher` supplies one both to the runner's `init` and to the instrumentation Robolectric makes for
each test. `RawListener` keeps a report from another thread out of the middle of a test's block. Only the JUnit run
has a reporter. `instrument.py` asks for just the runner's blocks (`-Dapksim.runnerStatusOnly=true`), since a measurement
can use the very same keys and status code as a result. `exit-check.py` checks a multiline report from `RunnerListenersTest`.

`-e class a.B#m,a.C`, `notClass`, `package`, `notPackage`, `annotation`, `notAnnotation`, `log true` (list only) work (`Class#method` also selects every parameter of a Parameterized `method[...]`, as androidx's MethodFilter strips the suffix; `Class#method[A]` stays exact; in `class`/`notClass`, `\,` is
a comma inside a name and `\\` a backslash, for Parameterized's `test[0: x, y]`: an apksim extension, which
`instrument.py` writes when it names tests; any other backslash is literal), and every `-e` reaches
`InstrumentationRegistry.getArguments()`. `annotation` and `notAnnotation` are comma lists of annotation class names,
read as androidx's `TestRequestBuilder` reads them (issue 1308): a test must carry every `annotation` and no
`notAnnotation`, on its method or its class (an `@Inherited` one on a superclass counts); a name that is no loadable
class is logged on stderr and ignored (so such an `annotation` alone runs everything, as on a device; `instrument.py`
does not show that line for a passing process); and a run they leave empty is `OK (0 tests)` (`instrument.py` exits 1
for it, as for any run of no tests outside a shard). So is a run that finds no class (`-e package no.such`), with any
filter but `class`/`notClass`, as androidx's `LenientFilterRequest` leaves a device. The filters judge a suite, and a
class no runner can be made for, by its tests, as androidx's `AbstractFilter` does, so `notClass`, `annotation`,
`notAnnotation` or a shard that exclude it take its `initializationError` with it. A `class` that names one of
its methods (`Class#method`) keeps that error, as androidx's method filter does, so the class still
fails (`--isolate` and balanced shards leave it out of their listing, as for `-e class` of the whole class). A
`notClass` that leaves nothing of what `class` names fails with JUnit's "No tests found", with or without an annotation filter.
`instrument.py` then exits 1 and says `no test matches` with the arguments: under `--isolate` its listing drops that
entry and does not take it for a left-out class error, and under `--workers` the listing is empty (with `--shards` as
well, an empty listing passes, as an empty shard does). `size`, `filter`, `tests_regex`, `testFile`, `notTestFile` and `runnerBuilder`
are not supported and are named on stderr as filtering nothing; the built-in `@Suppress`, `@SdkSuppress` and
`@RequiresDevice` filters are not done; `--device tablet` is 2560x1600 at density 2, the emulator's Nexus 10.
A name of `-e class` that matches no test is
one failed test saying so, first in the run or the listing (`Instrument.Unmatched`), and `instrument.py` fails it once in
every mode (`listed_tests`, `unmatched_once`); a test that `notClass`, a shard, `package` or `notPackage` leaves out is
not missing, nor is one that `annotation` or `notAnnotation` drops, the class of a runner that cannot filter (its tests
may be named after another class), or a method of a class that has only its `initializationError`. Under `--suites` each suite leaves the
names it did not match to the run of them all (`left_to_suites`, `suites.nowhere`), which fails those no suite matched and counts each
once in the merged XML; a suite that matched none of its names fails too. A name `instrument.py` made for a unit or a rerun is never left to them. An `@Ignore`d class is one
test without a method, so `Class#method` of it, whatever the method, reports that skip.
Each test gets a fresh Application and data folder (the app's persistent data is not used; the classes of a
`SimForeignRunner`, below, get one per class), but app statics carry over within a process. `scripts/instrument.py APP TEST [--isolate] [-j N|auto] [--shards N|auto [--timings XML] [--shard I]]
[--xml FILE] [--record-deps FILE | --affected-by FILE --changed PATH...|--diff REV] [--test-timeout SEC]
[--order interleave|longest-first|suite] [--exit-marks] [--reap-early SEC] [--run-ignored] [-- APKSIM_OPTS]` runs a
suite and writes JUnit XML (with each test's time, from when its output arrived); `--isolate` gives every test its own
process, as the AndroidX Test Orchestrator with `clearPackageData` does, except that a test `@Ignore`'d on its method or
class is reported ignored without one (its listing passes `-e apksimListIgnored true`, which makes `Instrument`'s `-e log
true` listing report such tests ignored rather than passed; an assumption's skip still needs its process;
`--run-ignored` gives them one, as the Orchestrator does; the app's runner listeners hear of them neither way, as a
process whose every test is ignored sets none up; issue 205); `--shards N` splits the suite over N processes
at once with AndroidJUnitRunner's `-e numShards N -e shardIndex I`, which `Instrument` takes as a device's runner does
(a test's shard is `abs(description.hashCode() % N)`, AndroidJUnitRunner's `abs(hash) % N` except for a hash of
`Integer.MIN_VALUE`, which matched no shard there; an empty shard is a run of no tests); with `--timings XML` (an
earlier run's JUnit XML) the shards are balanced by measured time instead, longest first, each named with `-e class`,
and `--shard I` runs only one of them (a CI matrix); with `--isolate` the tests' start order is `--order` (default
`interleave`: the longest and shortest remaining alternate, so a machine's heaviest tests do not all start together and
push one another past a `Timeout`; `longest-first` was the old order; docs/affected-tests.md). `--exit-marks`
(`-Dapksim.exitMarks=true`) prints under each isolated test where its process's exit went (`exit marks`: profile,
class cache, scratch removal, the non-daemon threads left; `halt marks` from `Standby.halt`: net flush, next standby,
cache sweep; after them a test run leaves with `_exit`, `Standby.leave`, not through the JVM's exit, which slept up to
0.4 s: perf-plan.md "Test processes, 2026-12-20"; `--jvm -Dapksim.quickExit=false` for the JVM's, set by the launcher,
just before it starts the JVM, for options that print or write as the JVM ends wherever they came from (`--jvm`, `--debug`, `JAVA_TOOL_OPTIONS`), `ApkAot`'s
recording runs included; `TestPool.endUnused` leaves the same way; `leaving with ...` names the exit taken, checked
by `scripts/exit-check.py`), and makes apksim print `APKSIM_EXIT: STATUS` right after `INSTRUMENTATION_CODE`; `--isolate --reap-early
SEC` takes that line as the process's end, frees its `-j` slot and finishes the teardown in the background, killing the
process group after SEC s; `--isolate --group-size N [--group-seconds T] [--isolate-classes REGEX] [--retry-isolated N]`
runs up to N tests of a class per process (a group also ends at T s of `--timings` time), keeps classes matching REGEX on a
process per test, runs a test that failed in a shared process again alone (last attempt wins, `apksim.retried` in the XML),
always gives a group's never-started tests a process each, and every entry gets its process's CPU seconds
(`apksim.cpu_seconds`, from `os.wait4`; docs/parallel.md "Groups"; `instrument-check.py`'s `group*` scenarios) and its peak
resident memory (`apksim.peak_rss_mb`) (reap-early is off by default; everything a test leaves, bundles, recordings, outputs, listeners, is
written before it; only the class cache save, scratch removal and cache sweep come after). `--isolate` keeps `--prewarm`
(2 x `-j`, or N) processes booted ahead (`TestPool`, launcher `--pooled`: boots the sandbox through a probe with no runner, then reads its test's
`-e` pairs on stdin), one test each as before; `--prewarm off` starts each cold (docs/test-pool.md).
`--workers N` (`scripts/workers.py`, which instrument.py passes itself to: it runs as `__main__`; launcher
`--test-worker`, `TestWorker`; docs/workers.md) keeps N processes up, each handed the next unit (a class or a slice of
one) when it finishes one. stdin holds frames (`UNIT <nonce> <number> <length>` and `KEY NUL VALUE NUL` pairs), stdout gets
`APKSIM_UNIT: <nonce> <number> <CPU ms at its start> <CPU ms at its end>` after each unit. One JUnit run spans the process: `TestWorker.Queue` is a Runner whose
children are the units, so the run's listeners, the runner's onCreate and newApplication, `SystemLimits.runEnded` and the coverage
dump happen once a process, and `Description` grows as units come. `RawListener.expect` makes numtests/current count per
unit, so instrument.py's `incomplete()` reads a unit's output as it reads a process's. The first process lists the suite (`log true`
in a frame, never as a property: `Bundles.ON` and `TestRecorder` read that property once) after its warm-up, since making
runners parses annotations, which must not happen before the sandbox is set up (see `isTestClass`). `--recycle-tests`
and `--recycle-seconds` are instrument.py's doing: it closes a process's stdin and gives its worker the next one, booted
ahead. For accounting.py a process's turn in its worker's slot (`Worker.turn`, `leave`) runs
from its first unit to its exit or its retirement, the listing a turn of its own; `Worker.end` reaps through `core.wait_cpu` and closes
the pipes at once (a recycling run goes through hundreds of processes), and `Run.started` holds only processes not ended yet.
`--replay-worker XML CLASS#METHOD` runs a test after the tests its process ran before it. `workers.plan` cuts the
suite for `--shards N --shard I` by N only (never by `--workers`, which may differ between machines: tests then fell out of every
share) and cuts the share again for the workers here. Listed `initializationError`s are kept (`workers.check` sets
`keep_class_errors`): the listing and the units use the same runners (`ErrorReportingRunner`), so each fails as in one process.
Where processes run tests at once (`--isolate` with `-j` over 1, `--shards`, `--workers` over 1), `--prepare on` (the default) fills the
APKs' caches once first with apksim's `--prepare`: in the listing process with `--isolate`, else in one of its own; with
`--workers` in the first worker (`--test-worker --prepare`: `Prepare.beside` from its start, `Prepare.await` before its
listing's end line, and `Bundles.repro` leaves the option out: with it the launch would run nothing). For accounting.py a fill is a listing turn, so it comes before the tests and is in the floor
(docs/parallel.md "A machine's first run", translator-and-caches.md `Prepare`; `instrument-check.py`'s `prepare-*`).
`-j auto`, `--shards auto` and `--workers auto` (`size_run`, before `workers.check` and `prepares` read the numbers) take their numbers from `scripts/capacity.py`: `machine()` (affinity, cgroup v2
and v1 limits up to the visible root, sysctl's core kinds and `kern.memorystatus_level`; all through injectable paths),
`shards()` and `jobs()` (the constants at the top are measured: docs/parallel.md "Sized to the machine"), each returning
the reason that is printed. Without `-j` it is `default_jobs()`, `min(4, cores // 3)` of the host, as before: `auto` as the default was
tried and taken back, since only a 12-core Mac was measured. With a container launcher in `--apksim`
`tests_machine` asks the engine instead (`engine_machine`: `docker info`). `APKSIM_JOBS=N|auto` is one budget of processes for every instrument.py whose state folder (or
`APKSIM_JOBS_DIR`) is the same: `apksim()` runs `run_apksim()` on a slot of `GATES[0]`, so every process goes through
that one place, and `Pool._start` boots ahead only on `try_take(spare=1)`, holding a place in `GATES[1]` (`jobs/pool`) until
the hand-over (`slots_ahead`, which `workers.Run.top_up` uses too). With `--workers` the slot is the worker's, not the process's (`Run.hold`, `let_go`): taken before
it takes a unit, so that no unit waits with it, kept over its processes, and given up when the queue is empty; `take(wanted=)` ends a wait whose queue has been
emptied (`wanted` runs under the gate's lock and takes none, as `top_up` calls the gate under `Run.lock`). `ACCOUNT.waited` gets every wait: `accounting.py`
counts it apart from busy and idle, as work in hand for the tail, and takes it out of the floor. `capacity.Gate` is the interface: `take(slots, memory)` waits first come first served, `try_take` never
waits nor passes a waiter, `Slot.release()`; weights may be fractions; with a folder it works over processes: each held
slot and each waiting run is a `claim-N` file its owner keeps `flock`ed, its weight or ticket in it, all read and
written under the `lock` file, so a killed owner's claim is free at once and no PID is read. A waiter touches its
claim at each look; one not touched for 5 s (`ASLEEP`: a suspended run) is passed, and keeps its ticket (not one stopped while it
holds `lock`, 0.1 ms of every look). `budget()` and
`pool_gate()` size from the memory in all, never what is free, or runs started one after another would get different Ns
and the smallest, first in line, would hold up the rest. A blocking `flock` as the queue
was tried first: on macOS a process that releases and asks again often passes those already waiting (one ran four times
in a row past five waiters), hence the tickets; the price is that the first in line looks every 50 ms (~1% of a core).
Never `take()` while holding a slot. `scripts/capacity-check.py` (CI) checks all of it without a JVM, and
`instrument-check.py`'s `auto-*` and `jobs-*` scenarios its use.

Remembered times (`scripts/suitetimes.py`; docs/parallel.md "Remembered times"): `remember()` adds a run's times to
`STATE/timings/TESTPACKAGE-HASH.times.json` just before `what_bounded`, and `recalled()` gives them to `workers.plan`
once the suite is listed, as `--timings` would (`--isolate` was tried too: no gain). It returns nothing with
`--shards N --shard I` (each machine's record differs), with any `--timings XML` (one without times pins the plan too), and below
`KNOWN_SHARE` of the tests (with few known, the median that stands for the rest cut units of a hundred tests). `remember()`
returns whether `recalled()` would then plan the same run, so that the block at the end promises it only where it is so.
`size_run` does not use them: it runs before the listing, and a record of ten tests would size the whole suite. "alone"
figures are the test's own seconds (`PHASES`, or the report's for a plain process that ran one test), and `ALONE_SECONDS`
is added where a process of its own is planned. Runs with probes or movies do not update the record.
`flake-hunt.py` passes `--timings off` and `throughput.py` sets `APKSIM_TIMINGS=off` for each run.
`workers-check.py` passes `--timings off` too: it compares results, and a cut by time can part a class's dependent tests. The package names come from
`subsystem-audit.py`'s manifest reader (5-13 ms for both APKs). `instrument-check.py remembered` checks all of it.

Several suites (`scripts/suites.py`; docs/parallel.md "Several suites in one run"): `instrument.py --suites FILE` hands
over to `suites.main` before its own parsing. Each line is parsed and checked with instrument.py's own `options()` and
`check_options()` (`auto` stood in for by 2), the options after `--` against `launch-options.tsv` (shipped beside it for
that). The suites run as child `instrument.py`s with `APKSIM_JOBS=N` and `APKSIM_JOBS_DIR` set to one folder, so the
existing `capacity.Gate` is the shared budget, and `--suite-report FILE` (hidden) makes each leave its counts, failed
tests, units and `Account.figures()` there instead of printing what bounded it; `Account.absorb` adds them up. The merged
XML is put together as text (a failure's message may hold what a parser refuses), with bundle and recording paths made
relative to the merged file. `prepare_reports` checks generated names and clears stale XML before starting children.
`BundleIndex` locks the local bundle root before XML cleanup and checks just its own `index.html`. The HTML comment
binds a digest of the page to the directory and file identities and file mode. The check catches edits and copies.
It assumes cooperating writers. Publication rechecks the destination, then links an exclusive sibling into a free
name or atomically replaces a verified page. A failure to publish fails the run. The suites index links a bundle
page only for a suite that returned a report this time. A refused child can leave an older page on disk.
Remembered times can order suites but may be partial, so only explicit timings can limit their width. `suites-check.py` checks it against instrument-check.py's stand-in.

`scripts/flake-hunt.py` reruns chosen tests under shuffled order (`-e apksimOrder`), isolation, CPU load and
`--realtime-clock`, and reduces order-dependent failures to their culprits by ddmin (docs/flake-hunt.md). `--record-deps FILE` records which of the app's and tests'
classes each test runs code of (`-Dapksim.deps=true`: the translator adds a probe to every method of the app's
packages, `dex/Probes`, and Instrument's `DepsListener` reports each test's classes on stdout), and `--affected-by FILE
--changed PATH...|--diff REV` runs only the tests that reached a class compiled from a changed `.kt`/`.java` file (by
DEX source file, package and Kotlin's SMAP), and the whole suite for any other change (docs/affected-tests.md). Test
runs stop the JIT at C1 (the launcher adds `-XX:TieredStopAtLevel=1` for `--instrument`, before `--jvm` options): ~40% less CPU at the same
wall time on a large app's suites, and no cliff when more processes run than there are cores (docs/parallel.md). Without it, a process that ends before every test has a result (a native crash or abort, or
the Timeout watchdog below) does not end the run: the test that was running is reported failed with the exit status
and the stderr tail (with none running, a failed "(run)" entry is, so the run still fails), the suite is listed (`-e log true`, the run's own `-e` arguments, only once a process has died),
and the tests with no result run in a new process, as `-e class` (whole classes where none of their tests ran, else
Class#method, chunked under Linux's 128 KB argument limit) with the other `-e` arguments kept. No test runs twice; a
new process that adds no result (a crash at startup) ends the run, the rest reported failed as not run.
`--test-timeout SEC` (default 900, 0 for none) handles a hang the same way: a process that goes SEC s without a test
starting or ending (stuck in teardown, or out of the watchdog's sight) gets a SIGQUIT (the JVM's thread dump: the
stacks of the threads in JUnit code go in the failure) and then SIGKILL to its process group (each process gets a
session of its own, so instrument.py forwards Ctrl-C/SIGTERM itself: a process starts and is noted for that under one
lock, and none starts once a stop has begun; `repeat_signals` sends a signal to the main thread again until its
handler has run, as Python leaves one that comes just before a blocking wait until that wait ends, issue 1284), and with `--apksim "docker|podman run ..."` a `docker rm -f` (by a
`--cidfile` instrument.py adds: SIGKILL to the client leaves the container running; the ID is read before the client is
killed and the client killed before `rm -f`, and a client that dies of any signal has its container removed too; each
process gets a cidfile of its own, as docker refuses one that exists, so a `--cidfile` in `--apksim` is taken out and
gets the ID of the last container to end); the test
fails "timed out after SEC s" with the dump's JUnit threads first (each whole from its header down, cut at the
bottom), then the stderr tail, which starts at a stack's header rather than inside it; a stack at the end of stderr
need not be where the process is stuck (issue 115's was CloseGuard reporting, at a GC, a descriptor a listener's
executeShellCommand returned and never closed), and with `--bundles` gets process.txt. Test runs launch cold, so
the process is the JVM itself (the launcher execs it), never a standby's client.
`ProcessDeathTest` checks it with `-e crashOnPurpose true` (otherwise its two crashing tests are skipped): one halts
the process, one ignores interrupts past its timeout, and the tests after each still pass; with `-e hangOnPurpose
true` one more hangs with nothing to end it but `--test-timeout`. `instrument-check.py` covers both against a stand-in
(hangs one process, sharded, isolated, through a stand-in docker, and Ctrl-C, also while a process starts).
In `interrupt-pool` both slots stay occupied so one cannot use up the pool while the other hangs. The check sends
one SIGINT once it sees both tests, the hung test's child, both replacements registered and a spare holding a
shared lock while it reads stdin. It requires exit 130, no XML and every recorded process gone. If either test
starts cold, readiness fails and cleanup includes its process group even though the pool never recorded it.
**What bounded a run** (`scripts/accounting.py`, docs/parallel.md "What bounded a run"): `instrument.py` tells its
`ACCOUNT` about each process started (`spawn`), each turn in a slot (`apksim()`, or `Worker.leave` in workers.py, with the tests' start and end marks it
already had) and each reap (`wait_cpu`, the one place that waits for a process, the pool's leftovers and
`--reap-early`'s killed ones too, so none is counted twice or missed; one the watchdog's `send_signal` reaped first counts
as `uncounted`). On a Mac `peek` reads the peak footprint of a process that has ended and not been reaped yet (`waitid` with
`WNOWAIT`, then `proc_pid_rusage`): `ru_maxrss` alone understates it under memory pressure, 701 against 915 MB for one
shard of the test app. The machine's counters (`host_statistics`; `/proc/stat`, `/proc/vmstat`, or the files of the cgroup
that sets the quota or the memory limit) are read at each process's end, 2 µs on a Mac, which also gives the middle of the run
without the listing and the tail. `limit()` names the limit and returns None when unsure; its thresholds are constants or
beside their use. An error in a hook or in the report is one warning at the end instead of the block, never a failed run
(`accounting.observes`). The account keeps a small record per process, on the `Popen` and in its own list, never the
`Popen`: that would hold its two pipes open until the end, and a Mac's usual limit of 256 files is then reached at about 126
isolated tests. `/proc/stat` is summed over the CPUs in the affinity mask only. New code that waits for a test process must go
through `wait_cpu`. Checked by `instrument-check.py`: every scenario (processes counted once, no figures for docker's
client, `exec-docker`), `descriptors` (100 processes with at most 128 files open), `account`, `account-reap` (the CPU burnt against the CPU reported) and `limits` (made-up runs, and a container's
files read on any system).
**Failure bundles** (`--bundles DIR`, also `instrument.py --bundles DIR`; `Bundles`, docs/plan.md phase 5): each
failing test leaves `DIR/<class>/<method>-<8 hex of SHA-256("class#method")>/` with `failure.txt` (stack, settings,
which capture point wrote it, how long each part took), `screen.png` (every window, drawn as UiAutomation's screenshot
is), `windows.txt` (every window, those accessibility leaves out marked `covered`), `nodes.txt` (as the `nodes`
command: what UiAutomator could reach), `logcat.txt` (that test's lines only: `AdbLog` is installed
for the run), `threads.txt`, `looper.txt` (the main queue and androidx.test's activity stages) and `repro.sh` (the
launch narrowed to `-e class` that test, from `-Dapksim.argv`). Where it captures matters: listeners hear of a
failure after `@After` and rules have closed the activity, so `SimRunner`'s helper runner wraps `methodInvoker`
(the body), the handler Espresso has at the start of each body is wrapped through its holder (`Espresso.BASE
.failureHolder()`: the wrapper captures, then hands the failure to that handler, so a test's own still decides; a
scenario closed by `use {}` is gone by the time the exception leaves the body; a test that catches an Espresso failure
and passes loses its bundle), the listener takes the rest (@Before/@After/rule failures, classes that run in
a `SimForeignRunner`; with `--bundles-on all` it rewrites a body's "passed" bundle when teardown then fails), and
`FailOnTimeout`'s watchdog writes the failure, threads and log before it ends the process. A capture must not change
what the test does next, and reading the tree does: Compose's node provider adds a child view (AndroidViewsHandler) to
the AndroidComposeView and builds its accessibility caches, and a test polling past a handled Espresso failure then
failed (#73; `FailureBundleHandledTest`). So the Espresso handler's capture leaves `nodes.txt` for later (`nodesPending`:
a placeholder until then) and reads it once that screen cannot matter: when the failure leaves the body, as an activity
finishes (`ShadowSimActivity.finish`, before it: that activity's captured windows only, e.g. a `use {}` scenario
closing, as another shown below stays in use), or at the listener; each read is appended with a line saying when and
whose windows, until every captured window is read (`pendingRoots`), and failure.txt's parts get its time. Body and listener captures read it at once. A capture never runs the
main queue or moves the clock (uptime is read through `ApksimClock`, not SystemClock, which `--realtime-clock` would
advance); a part past its deadline (screen 2 s, others 5 s) has its thread interrupted and is skipped in later bundles;
a test's first 2,500 log lines are kept as they arrive (`AdbLog.keepHead`), past the ring's 20,000. A bundle's folder is
emptied before it is written. `--bundles-on all`, `--bundles-max N` (default 50 full bundles a process),
`--bundles-redact REGEX` (instrument.py applies it to process.txt and index.html's previews too, with Python's re:
`\Q...\E` is translated, other syntax must be what both read, and one Python cannot read stops the run before it
starts). A bundle follows the test's outcome: a different exception ending the test after a handled one rewrites it
(Espresso's handler throws its own exception for what it got, which counts as the same failure); with
`--bundles-on all` a test that passed, including one whose class has its own runner or whose body threw what
`@Test(expected)` expected, ends with a bundle that says passed.
**Test movies** (`--record failed|all --record-dir DIR [--record-size WxH] [--record-fps N]`, also `instrument.py`, which
links them from the JUnit XML like bundles; `TestRecorder`, `scripts/record-check.py`, issue 132): Motion-JPEG
`DIR/<class>/<method>-<hash>.avi` (`MjpegRecorder`, so headless and in the Linux image too), kept for a failed test (all
with `all`) and deleted otherwise. A test run has no display loop, so `ShadowSimViewRootImpl` offers a frame after each
window draw and `TestRecorder` rasterizes the windows' own recordings of that draw (`Bundles.screenBitmapDrawn`, below) at most N (default 15) times a second of
real time (each frame due an interval after the last capture ended and at least 4x its cost later, so a slow draw never starves the main looper: issue 360; `scripts/record-check.py` checks it with `-Dapksim.record.captureDelayMs`), fitted into WxH (default 1280x720, never up); the writer repeats the last frame, so a movie runs in real time
(the simulated clock's idle jumps do not show), and a test that never shows a window has none. A recording must never
fail a test (issue 144: a capture taken inside `ViewRootImpl.performDraw` through HWUI's `HardwareRenderingScreenshot`
never returned from `nSyncAndDrawFrame`), so a frame is taken from a main-thread message posted after the window's draw
(never inside one: `ShadowSimViewRootImpl.drawing`), and a frame slower than 2 s ends that test's movie with a line on stderr.
Nor may it change what the test sees (issue 881): until then a frame drew every window again on a CPU canvas
(`Bundles.screenBitmap(true)`), so each view's onDraw and computeScroll ran once more per frame, and a view that counts
or moves there saw more draws when watched (`WindowDrawTest.viewsDrawOnlyInWindowDraws`: 20 draws for 10 invalidates
with `--window`, 10 without). Now, while a movie or the viewer is on, `ShadowSimViewRootImpl.record` keeps the display
list each window draw records (it is otherwise discarded), and a frame rasterizes those lists through HWUI
(`Bundles.raster`: a HardwareRenderer on an ImageReader, as a bundle's screen.png is taken, from the posted message,
outside any draw); no view is drawn by the recorder, and elevation shadows now show. A frame still owed when an activity
pauses (before its stop and destroy drop its views' display lists; `ShadowSimInstrumentation.callActivityOnPause`) or a
window is removed (`ShadowSimViewRootImpl.die`) is taken then (`TestRecorder.windowGoing`), or a test rule closing its
activity lost the test's last drawn screen. A frame shows what the windows last drew: a change a test makes and
checks without the window drawing it before the test ends (a Compose assertion needs layout, not a draw) is not in it.
`--record-format mp4` (issue 454, `Mp4Recorder`) writes `<method>-<hash>.mp4` instead: the frames and real-time pacing of the
AVI, encoded by `H264Encoder` (VideoToolbox, OpenH264 in the image), as avc1 with `moov` before `mdat`, in `.part` while it
runs and put together at the end, so a dead process leaves no .mp4. A frame the encoder drops extends the previous one's
duration (stts has runs). In the image the encoder budgets by the time between frames (serve-and-beam.md "Linux encoder"): since 2026-12-15 a movie uses about 0.75x its `kbps` rather than 0.25x, 2.3x the bytes, sharper. With no encoder (Linux without libopenh264) apksim says so once on stderr and writes the AVI;
`instrument.py` links whichever exists. Each kept movie has a sidecar `<method>-<hash>.json` (`start_epoch_ms` of its first
frame, `duration_ms`, `fps`, `width`, `height`, `format`), and the JUnit XML a property `apksim.recording.startEpochMs`
(`scripts/record-check.py` checks both formats). Not done: `adb shell screenrecord` in test runs; a process that dies mid-test leaves an
unfinished (index-less) AVI.
**Watching a test run** (`--window MODE` with `--instrument`, issue 881; Mac): a test run is headless, and `--window`
was ignored there. Now a `--window` typed on the command line (`TYPED_WINDOW`, set by the option parser when fewer
arguments are left than were typed, `TYPED_ARGS`: saved options go in front; not `APKSIM_WINDOW`, which every launch
reads, nor a saved option, which would open a window in every shard of `instrument.py`, nor `--window` as an argument's
value, `-e NAME --window`) goes as
`-Dapksim.testWindow`, and `Main` opens a window (`SimWindow.openViewer`, titled per test as `Class#method` by
`TestRecorder.testStarted`) that only watches: `SimWindow.headless` stays true, so the display, insets, bars, the
keyboard and input a test sees are those of a headless run, and the window's input is dropped (`viewerFrame` drains it;
closing the window or Cmd+Q ends nothing). The window cannot be resized by its edges (`nativeOpenFixed`: a resize had
`viewerFrame` call `nativeResize` on the test's thread, which reallocates the IOSurfaces and waits on Cocoa); the menu's
zoom stays Cocoa's. Its frames are the test movie's (`TestRecorder.LIVE`: the windows' own draws rasterized, at most
`--record-fps` times a second with the same back-off, fitted into the window, letterboxed after a rotation), with or without `--record`; a slow frame stops the window's frames for that test with a line on
stderr, as for a movie; the window's own failure costs the movie nothing (its own try). Not with `-Dapksim.instrument.log` (listing runs), nor off a Mac (a line on stderr says the run
stays headless). Checked: `scripts/observer-gate.py --window background` on the whole test app's suite gave the same
460 tests and outcomes; a window-only run of the suite matched; `scripts/record-check.py` still passes; and
`scripts/test-window-check.py` saves the window's own pixels after each test (`-Dapksim.testWindow.shots=DIR`,
`Class#method.ppm`, the `wshot` capture, a binary PPM) and checks that each has at least 16 colours on a sample grid, that
two tests ending on different screens (Home, Trips) left different pictures and that most pictures differ (a frozen
window fails), and that neither a saved `--window` nor one typed as an argument's value opens the window. Not done: a window in `instrument.py`'s shards (each shard would
open one).

**Output reuse** (`instrument.py`, docs/ci-bundles.md). Before any process starts, `prepare_outputs` locks every
local bundle, recording and coverage directory and checks all of them before clearing any. The JVM itself empties
a test's old bundle, and an old movie or coverage file can enter the new reports even if nothing overwrites it.
Use a dedicated empty directory or the unchanged output of a completed run. `finish_outputs` records a digest in
`.apksim-instrument` of the directory identity, output types and generated entries (names, identity and mode, plus
size and change and modification times for files, without reading movie bytes). Directory times and sizes can
change when Finder writes `.DS_Store`. Leave single-link regular Finder files at root and class level, carrying
verified class folder identities across filtered runs. Refuse them inside a bundle because the JVM empties it.
Leave regular `CoverageDump.put` temporary files out of the inventory and the merge. No paths come from the receipt.
Cleanup rechecks entries relative to open directories without
following links. A missing or changed receipt, extra files or an interrupted run with partial output require a new
directory. The lock is advisory and coordinates cooperating runners. `scripts/bundle-index-check.py` uses a stand-in to
check reuse after failed and passing runs, mounted paths, interruption, links, a busy folder and unrelated files.

`instrument.py` also writes `DIR/index.json` (`write_index_json`: keyed by test, shard label and attempt, file links, `partial`/`missing` for a process that died, messages redacted; `scripts/bundle-index.py` merges shards', docs/ci-bundles.md, `scripts/bundle-index-check.py`), adds `process.txt` for a test whose process died, links bundles from the XML (a property, and
`[[ATTACHMENT|...]]` in `system-out`) and writes `DIR/index.html`; with `--apksim` it reads them from
`--bundles-local`. The sandbox allows writes to DIR. As root (the image) the folders are made writable by everyone,
for the host's `instrument.py`. `scripts/bundle-check.py` (CI) checks it with the test app's `FailureBundle*Test`
classes, which fail only with `-e failOnPurpose true` (`watchdog` for the one that ends the process). `scripts/observer-gate.py` (CI) runs a suite plain and with every observer on (bundles of all tests, movies, `--rec net,db`, coverage) and fails when a test's outcome or the set of tests differs: an observer must never change what it observes. Two things this needed in `SimRunner`: one shared injector (so one sandbox: a second
sandbox brought a second main thread to a main Looper already bound to the first), and `SimTestEnvironment`, whose
reset between tests asks the JVM's loader which classes are loaded (Robolectric casts its own loader to
`ClassTracker`, which `FlatLoader` bypasses). That reset puts `android.media.MediaRouter.sStatic` back after Robolectric's
made it null: androidx's `MediaRouter`, a static of the app's, uses the routes in it from test to test and threw a
NullPointerException in the second one (`MediaRoutesLastTest`). Every test runs on API 37 whatever the APK targets (`SimRunner.OneSdk`:
Robolectric otherwise picks the manifest's targetSdk, and an app targeting 38 had no tests left to run). Test classes
are found from their class bytes (ASM), not reflection: that runs before the sandbox exists, and parsing an annotation
whose default is a framework enum initialized that class without it, breaking it for the run. A library's test APK
(KMP `androidDeviceTest`, which instruments itself) is passed as both: `--instrument X-androidTest.apk X-androidTest.apk`
(no launcher activity needed in a test run). The test app's `src/androidTest` (Compose rule, Espresso, UiAutomator, an
animation clock check, a translator check and offscreen GLES) is the check:
`./gradlew :app:assembleDebug :app:assembleDebugAndroidTest`; CI runs it in the Linux image. The translator's own
regression check is `scripts/check-translator.sh` (CI too): `testapks/translator-fixture` is plain Java built with R8
(`fixture.dex`) and with D8 in debug mode (`fixture-d8-debug.dex`), whose register reuse produced the two liveness
miscompilations (an int returned in a synchronized block's lock register; a return shared by paths inside and outside
a lock's catch-all range); it translates them and runs them on a plain JVM. `multidex/` (from `src-multi`) is one app over two DEX
files, a class in `classes.dex` making a super call to a default method that only its superclass in `classes2.dex`
reaches (issue 522): the translator asks the whole app for superclasses and interfaces (`dex/Hierarchy`, AppClasses'
across every DEX file and the test APK's; the class cache keeps each answer used as 14 bits of a hash in two
one-byte entries, under a `NUL class NUL method` key and the same key with a trailing NUL (`AppClasses.shapeAnswer`), so a pack still depends on other DEX files only through recorded answers). It also has React
Native's `createTimer` in `classes.dex` with its renamed clock and a stand-in `android.os.SystemClock` in `classes2.dex` (issue 1603),
which `scripts/TimerClockCacheCheck.java` reads too. Its `build.sh` rebuilds the committed
`.dex` files. When the translator miscompiles a new shape, add it there and check it fails before the fix.
The native loader's is `testapks/loader-fixture` (`loaderfixture.c`, built with the NDK by its `build.sh` into the
test app's `jniLibs` for arm64-v8a and x86_64; the `.so` files are committed so the test app needs no NDK), run by
`NativeLoaderTest` in the suite, so on the Mac and in both Linux images: the nonzero stack guard through the thread pointer,
a relocated string table after RELRO read on a native thread, fortified memchr,
TLS on several threads with registers live across the access (TLSDESC on arm64), barriers (reused, destroyed at once), mutexes and condition
variables at 4 mod 8 (boxed on both Linux architectures), unnamed semaphores at 4 mod 8 (`sem`: a wait that blocks until
another thread posts, timed waits), thread attributes with `pthread_getattr_np` and an app-supplied stack, setjmp/longjmp into bionic's jmp_buf, and
what Flutter's engine and Dart need first (`pipe2`, `eventfd`, epoll level-triggered, edge-triggered and one-shot, system
properties, CPU affinity; libandroid's asset calls, `assets`; native.md), ioctl's FIOCLEX with a stale third
argument, bionic-only fortify calls, h_errno and ATrace (`ioctl`, `bionicExtras`), overloads bound by their long JNI
names with a nested class in the signature (`overloaded`), bionic's structs (guard bytes after each), flags, signal and
resource numbers, multibyte and variadic functions and dlopen's failures (`libcfixture.c`, `LoaderFixture.checkLibc`), the processors' files and the kernel's others,
`process_vm_readv` and `nftw` (`processorfixture.c`), `<fts.h>` (`ftsfixture.c`), which library's `JNI_OnLoad` runs when the loaded one has none (`onloaddepsfixture.c`), what a `JNI_OnLoad` that fails does to the load (`onloadresultfixture.c`),
imports nothing implements and GL in Java's context (`missingfixture.c`, `glesfixture.c`, a library of their own), inotify (`inotifyfixture.c`, its own library, run by `InotifyTest`), native EGL and windows (`eglfixture.c`, its own library, run by `NativeEglTest`: skipped
on a Mac without a GLES library, never in the Linux images), JNI `IsAssignableFrom`'s argument order (`assignable`), JNI's UTF calls and `ThrowNew` (`utffixture.c`), and `onloadfixture.c`'s pair (a library loaded
first as another's DT_NEEDED, then by the app: its JNI_OnLoad must run; `nativeLibraryDir` and `mapLibraryName` as
Android's). It is
built for API 29, so it also has Android's own RELR tags (`DT_ANDROID_RELR`, which the NDK writes for API 28-29
libraries); the loader once skipped them and called an unrelocated initialiser. Beside it, `pagefixture.c` builds two
libraries linked for 4 KB pages: `libpagefixture4k.so` (code and RELRO on one 16 KB page: must load and run on the
Mac) and `libpagefixturenorelro.so` (`-z norelro`: code and writable data on one page: refused on the Mac by default,
moved with `--move-shared-data`), checked by `NativeLoaderTest` too (the move tests run on the Mac only with the switch,
whose property the test reads; the refusal test only without it) (relocated pointers, .data, .bss, an exported variable through the GOT and
dlsym, a load (literal) and an adr in assembly, and through dl_iterate_phdr: .data's PT_LOAD, PT_DYNAMIC, DT_PLTGOT's
live GOT and the symbol's st_value); `pagefixturefar.c` (moved data out of an adr's reach: an UnsatisfiedLinkError
naming the entry on every try) and `pagefixturecxx.cpp` (a C++ exception caught with its personality slot moved).
`build.sh` checks each still has code and data on one 16 KB page (issue 137). When the loader or a bionic
shim gets a new case wrong, add it there; a device passes every check.
UiAutomator works (`ShadowSimUiAutomation`): getWindows lists the windows `AccessibleWindows` reports (under a
Dialog, only the dialog, as on a device: issue 97), getRootInActiveWindow the topmost focusable one. Each window gets an
accessibility window id (`AttachInfo.mAccessibilityWindowId`, which the system assigns on a device): a node's
equals/hashCode include it, and without it every window's root was equal to every other's, so UiDevice (which keeps
the roots in a set) searched only the active window. Node bounds are on the screen for a window not at 0,0 (a
centred dialog): AccessibilityInteractionController takes the window's position off each node and applies the
window-to-screen matrix the accessibility service gives (`ShadowSimAccessibilityManager.getWindowTransformationSpec`;
Robolectric's is the identity, so a dialog's nodes sat at the top left and clicks missed). Each window's root node is
linked to its views with
`setQueryFromAppProcessEnabled` (API 34), so UiAutomator walks the real view and Compose tree through the framework's
AccessibilityInteractionController (By.text/desc/res with testTagsAsResourceId, clicks and gestures by injection,
setOrientation* as a real configuration change, waitForIdle advancing the simulated clock frame by frame until the
UI is quiet, for its quiet time at most: an open Compose Popup polls its position every frame, and with Robolectric's
unpaused Choreographer that frame loop never let the looper idle). UiAutomator waits for a Choreographer frame after each step of `UiDevice.swipe`/`drag`, `UiObject.swipe*`, `UiScrollable` and multi-pointer gestures (`InteractionController.waitForNextFrame`: a post to the main looper, then `latch.await(5 s)`); on the main thread that post never ran and each step waited out 5 s (a 20-step swipe took 100 s), so the translator sends that await to `TestActivities.awaitFrame`, which runs the main queue one task at a time until the frame has been drawn, checking the latch and timeout between tasks (an open Popup's frame loop never let `idle()` return) (`UiAutomatorTest.swipeScrollsTheListWithoutWaitingForFrames`, `PopupTouchTest.aSwipeWithAPopupOpenWaitsOnlyForFrames`). With `--realtime-clock` those steps take real time, so on a machine with no core to spare a list may not fling: to Compose, 40 ms without a step just before the lift means that the finger stopped, as on a device. Of 24 traced runs at 0.6 of a core 19 left the list at item 2, each with such a gap; the first of the two tests wanted more than item 3 (7 of 20 other runs there passed), and with `-e realtimeClock true` asks only that the list moved. No accessibility event stream: executeAndWaitForEvent reports, after the action settles, a
TYPE_VIEW_SCROLLED for each view whose scroll state changed (filled by the view's own onInitializeAccessibilityEvent:
scrollY/maxScrollY, or from/to/item count; changed means those or its first child's position, as a list moves its
children and a swipe within a tall item changes no index; sealed, its source the view, on the window's in-process
connection, so a filter's `getSource()` is that view's node, as a service receives it), then a window change; other
filters time out. UiAutomator's scroll, fling
and scrollUntil read the end from that scroll event (`Until.scrollFinished`); without it scrollUntil took each swipe
for a null scroll and gave up after five (`UiAutomatorConformanceTest`). Compose scrolling has no such view state, so
it gets none. With `--realtime-clock` the idle wait (`settle`) runs what comes due for its quiet time and stops once
nothing is scheduled within 50 ms, so a window just shown has its first layout before a query. `TestActivities` does the system server's part that Host's stack does otherwise: BACK goes to
the window's back callback as ViewRootImpl would (Robolectric injects past it), back on a launcher task's root moves it
to the background, finish() pauses/stops/destroys and resumes the one below, and a start for a running
singleTask/singleTop activity is delivered to its onNewIntent. More of a device's behaviour that a test run needs
(each found by a suite that passed on the emulator and failed here):
- An activity is paused, stopped and destroyed once each, in that order, however apksim's finishing and a controller
  meet (Robolectric's `ActivityScenario.close`/`moveToState(DESTROYED)`, `recreate`, a Robolectric-style test's own
  `ActivityController`). `ActivityScenario.close` calls `activity.finish()` itself and then drives pause, stop and
  destroy; finish() posts apksim's side of it (`TestActivities.finished`). A main-thread park inside onPause or onStop
  (a logger's `trySendBlocking`, `runBlocking`; see the parks below) runs the main queue in a test run, so that post
  ran inside the scenario's stop, destroyed the activity before it was stopped, and the scenario then destroyed it
  again: `NullPointerException ... "this.mHost" is null` in `FragmentManagerImpl.ensureExecReady` from
  `ActivityScenario.close`, in a third to half of the runs of a suite's test (traced: `finished` under
  `parkNanos` under the app's `onStop` under `ActivityController.stop` under `LocalActivityInvoker.finishActivity`).
  On a device such work is a message of its own, which never runs inside a lifecycle callback. Now apksim's copy of
  `ActivityController` counts its transitions (each lifecycle step, and `visible`/`windowFocusChanged` with their
  idles, as handleResumeActivity shows the window in the launch's message), and `ActivityController.whenSettled`
  holds the system's side of a finish (`finish`, `finishAndRemoveTask`, `AppTask.finishAndRemoveTask`), of
  `recreate()` (Robolectric's posted one, now also dropped once the activity is destroyed, where it threw "destroyed
  already"), of a start delivered to a running activity and of back on a launcher root until no transition is in
  progress, then posts it; one that finds the activity destroyed by a controller does nothing. The controller's
  pause, stop and destroy do nothing to a destroyed activity. A finish() in onResume therefore pauses the activity
  after its launch has shown and focused it, not inside onResume (before, the launch's focus step found no window:
  "No activity"). `Activity.finishAndRemoveTask` now destroys the caller as finish() does (Robolectric's only marked
  it finishing, so it stayed RESUMED until the test ended). `FinishLifecycleTest` (each case parks in a callback; four
  of the five about finishing failed before, and all five pass here and on an API 36 emulator; the three for `recreate()`, a start for the running
  activity and back fail with `whenSettled` running its work at once, and have not run on an emulator). A `recreate()`
  of a finishing activity does nothing, as in ActivityThread's `scheduleRelaunchActivityIfPossible`. `finishAffinity`
  destroys each activity it ends the same way (storage-and-device.md, `AppTasks`).
  `LifecycleOrderTest` (`--start-activities`, and on ART) has an activity finish, start others or make itself again in
  each callback: host.md, "Callbacks once and in order".
- Compose's test clock posts to the UI thread behind what is queued there on a device; here the test is on the main
  thread, so the translator calls `TestActivities.beforeUiThreadAction` before Compose's `runOnUiThread`, which runs
  the main queue first (GlobalSnapshotManager's apply). Without it, with autoAdvance off, a state set in runOnIdle
  never reached the composition. The looper stays PAUSED: Compose's Robolectric idling needs it
  (INSTRUMENTATION_TEST mode made it call Espresso.onIdle on the main thread; a device fingerprint made it wait for
  draw passes that never come).
- The Compose rule's idling resource is noted where the translator sees `RobolectricIdlingStrategy`'s constructor, so
  Espresso's waits also wait for Compose (`TestActivities.composeIdling`). ui-test 1.12 gave that constructor a third
  argument; until both shapes were matched, `ComposeEspressoIdleTest` failed on Compose 1.12.
- `Thread.sleep` (by `long`s or a `Duration`) and `TimeUnit.sleep` in app and test code are translated to
  `TestActivities.sleep`: in a test run, on the main thread and outside a message dispatch, it runs the main queue's
  due messages while sleeping (the clock does not move), as a
  device's main thread would run beside the test thread. A journey polling its fake server for a request that a
  Dispatchers.Main coroutine had not sent yet otherwise waited out its timeout (`MainThreadSleepTest`). Work Compose's
  test library hands to `runOnUiThread` (its clock's frames, runOnIdle) counts as a dispatch, as it is a main-thread
  message on a device: a composable's `runBlocking` in a frame the clock stepped ran a window frame from inside the
  measure, which Compose refused ("performMeasureAndLayout called during measure layout", `ComposeBlockingReadTest`).
- JUnit's `Timeout` rule (and `@Test(timeout)` in plain JUnit runners) runs the test on a thread of its own, and
  Robolectric refuses to drive the main looper from there ("Main looper can only be controlled from its thread in
  PAUSED mode"). apksim.jar comes first on the class path with its own `FailOnTimeout` (JUnit 4.13's API): the test
  stays on the main thread and a watchdog interrupts it when the time is up (`TimeoutRuleTest`). A test still running
  10 s later, ignoring interrupts, ends the process with its stack (a device abandons its thread and goes on; here it
  holds the main thread): `instrument.py` reports that test failed and runs the rest in a new process.
  The timeout failure carries a suppressed report (`TimeoutDiagnostics`, issue 604, read on a daemon thread waited for
  at most 1.5 s so a lock cannot stall the watchdog; the halt message has it too): the main looper thread's stack when it
  is not the timed-out one, each window root's owner (`activity C@id, resumed`, `dialog of C@id, stopped`, `popup of
  ...`, `toast of ...`; issue 735), has-window-focus and is-layout-requested, and the names of Espresso's registered
  idling resources, not asked if idle (their code must not run off the test thread).
- After each test (`SimRunner.afterTest`, after its rules and @After, before Robolectric's reset), the activities it
  left alive are finished, paused, stopped and destroyed, top first, and their windows (leaked dialogs and popups too)
  removed (`TestActivities.finishLeftOpen`; issue 735), as AndroidJUnitRunner's `ActivityFinisherRunListener` and
  ActivityThread do: the alive ones are those with a window and those androidx.test's lifecycle monitor has in any
  stage but DESTROYED. Robolectric's reset only forgot them, so in a shared process (`--group-size`, a shard) their
  ViewModels, lifecycle observers and process-lifecycle counts lived on into the next test, and a group of a
  parameterized class whose tests leave a started activity open hung on its third test in `RootViewPicker`. The main
  queue's due tasks then run (`runDue`, at most 500 ms, with a line on stderr when that is hit): without that, the detached Compose views' posted work was dropped
  by the reset and later tests' Compose screens stood still (seen as UiAutomatorTest and a Compose animation test
  failing after `LeftOpenActivityTest`, each passing alone). App code that throws there (a lifecycle callback, a
  posted task) is logged and the test's outcome stands. `-Dapksim.finishLeftOpenActivities=false` turns it off. `LeftOpenActivityTest` checks it.
- The process has one `ActivityLifecycleMonitor`, as on a device (`TestActivities.oneLifecycleMonitor`, issue 758).
  Robolectric makes an instrumentation and a monitor per test, so what held the first test's monitor (a
  `ViewInteraction` kept in a page object or a companion: its `RootViewPicker` holds it) saw no later test's
  activities. While left-open activities stayed RESUMED in the old monitor such a check still passed; once they were
  destroyed after their test (above, 0.81) it failed with "No activities found" after 30 s or so, in every test of a
  group but the first. Each later test's instrumentation now signals the first monitor (from its onCreate, before the
  Application is made), after marking destroyed there anything a teardown could not destroy. `finishLeftOpenActivities=false`
  keeps a monitor per test. The intent and application monitors are still per test. Differences left: the monitor's
  callbacks that each test's new Application adds are not replaced, so while an earlier one is still reachable it
  hears later tests' activities too (a device has one Application); and a failure bundle's "activities by stage" can
  list earlier tests' DESTROYED activities until they are collected. `LeftOpenActivityTest` and
  `LeftUndestroyedActivityTest` (a teardown that throws) check it.
- `UiAutomation.executeShellCommand` (UiDevice's too) runs apksim's adb shell (`AdbShell`) in the process, to the end,
  and returns what it printed: `getprop`, `settings put global animator_duration_scale 0` (as `animscale`: Views and
  Compose both follow it), `touch`/`ls`/`rm` in /sdcard, `logcat -c`/`-d` (the log is kept from the first `logcat` a
  test asks for), `am`, `pm`. On the main thread a command runs at once, not through the Host loop, and in a test run
  the control commands it reaches are animscale, fontscale, network, bars, timezone, bluetooth, thermal, compat, camera and gaps
  (`ShellCommandTest`, `ThermalTest`), and `pm grant|revoke PKG PERMISSION` (Robolectric's granted set, reset at the next
  test's setup; `CameraTest`).
- The framework's wall clock is the real one (`SimRunner.WallClock`): Robolectric pointed System.currentTimeMillis
  in framework code at its uptime clock, so the framework thought it was 1970 while the app's own code and the JDK
  knew the date (DateUtils.isToday(now) was false). The uptime clock stays simulated, and the wall clock does not jump
  when it skips idle time. `--timezone ZONE` sets the zone at each test's setup (`TimeZones`, as in running
  instances), and a test's `executeShellCommand("apksim timezone ZONE")` changes it until the next setup
  (`WallClockTest` with `-e timezone ZONE`).
- `--realtime-clock` (opt-in, test runs only; `RealTimeClock`): the simulated clock follows real time instead of
  skipping idle time, for suites written for a device whose timed UI must last (a banner that closes itself after
  5 s). By default Robolectric's Choreographer is not paused in a test run, so each frame asked for moves the clock
  15 ms and runs at once, and one Espresso check ran every frame of a running animation, closing the banner first.
  An app whose Application starts an endless frame callback (a performance SDK's frame-rate monitor) can be tested with
  the switch only: without it the setup's `setQualifiers` never returns, before the first test, nor would any later
  `idle()` (issue 1149; not solved for the default clock).
  With the switch the Choreographer is paused as Host runs it, each frame asked for queues an asynchronous vsync
  message (`ShadowRealTimeDisplayEventReceiver`), a main-thread clock read moves the clock up to real time
  (`ShadowRealTimeSystemClock`), a looper held by a traversal's sync barrier waits up to 100 ms for that frame
  (Espresso posts its check behind the barrier, drains, then blocks on it: without the wait it never ran) until
  12 barriers or more have come over 250 ms or longer with the looper never idle between them (an endless animation),
  after which a barrier with nothing due behind it counts as idle. Time alone let a few slow frames on a busy machine
  count as one, and a launch's idle ended before its first layout (`RealTimeClockTest#anIdleWaitsForAFewSlowFrames`).
  Only an idle looper (nothing due, no barrier) starts the count again: a message at the head between frames does not,
  nor work due behind one barrier (issue 131: a 16 ms ticker made an Espresso swipe's nested idle wait
  frame after frame until the test's timeout; `RealTimeSwipeTest`), nor a long frame
  (`#anIdleEndsDuringAnAnimationWithLongFrames`). After a streak has ended an idle, over 100 ms without another look
  does too, since a sleep or a latch's wait runs the queue without this look
  (`#anIdleWaitsForALayoutAfterAnAnimationHasStopped`), and
  that wait comes before the looper peeks at its queue (`ShadowRealTimeTestLooperManager`), not in the clock read after
  the peek, where a worker's message posted between the two ended the idle without the frame and a launch had no view
  root (issue 944; `RealTimeClockTest#aLaunchWaitsForItsFirstFrameWhileAWorkerAnswers`), and
  anything moving the clock past real time (idleFor, SystemClock.sleep) waits for it. Off, nothing is registered.
  Both `uptimeMillis` and `uptimeNanos` report the same advancing uptime to workers without moving the
  main thread's clock. Previously a worker reading nanoseconds between frames saw the last simulated tick,
  making a React Native timer due too early (`ReactTimerTest` with `-e realtimeClock true`, issue 1055).
  The test app's suite takes 13 s with it against 5.6 s (`RealTimeClockTest`, run with `-e realtimeClock true`).
  Short waits (`waitOutBarrier`, the wait for real time after `idleFor`, `pumpFor`'s steps) sleep only up to a margin
  before their deadline and spin the rest (`RealTimeClock.waitUntil`) where the OS overshoots sleeps: macOS VM CI
  runners woke a 16 ms sleep ~115 ms late, so a tap's idle took seconds (issue 201). `--precise-waits on|off|auto`
  (default auto: five 5 ms sleeps probed on first use; margin 4x the median overshoot, 200 ms at most, none under
  3 ms; one stderr line says so). Costs a core while a main thread waits. `-Dapksim.barrierStreakMs=N` sets the
  250 ms streak (issue 215): a DrawerLayout settling through ViewDragHelper's Scroller (no animator) looks like an
  endless animation for that long, so an Espresso click right after `openDrawer` acted mid-slide and missed
  (`DrawerSettleTest` on `apksim://drawer`, `-e drawerRepro true -e realtimeClock true`: fails at 250, passes at 500
  and 1000 with `RealTimeSwipeTest` still passing; the default is unchanged, and spotting a running Scroller is not done).
  Not done: during an endless animation, `waitForIdleSync` does not wait for a layout asked for between its frames (a
  device's does not return at all while a view asks for its next frame as it draws).
- **System limits** (`SystemLimits`, `ShadowSimJobScheduler`, `TimeZones.ShadowSimAlarmManager`): what the system server
  lets one app have registered, with AOSP's numbers and exceptions (read in android16-release). Robolectric's services
  keep whatever they get, so a suite that left one default-network callback a test passed here and had its process
  killed on an emulator near its 100th test.
  - Jobs: one list, by namespace, shared by the JobScheduler of every context, as the system server keeps it
    (Robolectric's has a list per scheduler object). `forNamespace`, `getPendingJobsInAllNamespaces` and
    `cancelInAllNamespaces` read it, and the cap counts over all namespaces. Not done: `BackgroundWork` runs only the
    default namespace's jobs.
  - Network requests: 99 outstanding per uid, the 100th throws `ConnectivityManager.TooManyRequestsException` in the
    caller (`MAX_NETWORK_REQUESTS_PER_UID` is 100, and the service passes its counter 100 - 1). registerNetworkCallback
    (a callback or a PendingIntent), registerDefaultNetworkCallback, registerBestMatchingNetworkCallback and
    requestNetwork count together, a callback registered twice counts twice, and unregistering it or its timeout
    (onUnavailable) releases it.
  - Receivers: 1000 a process, the next throws IllegalStateException "Too many receivers" (`BroadcastController`). Several
    filters of one receiver are one. One registered through an activity or a service goes when that is destroyed (`LoadedApk.removeContextRegistrations`),
    whatever it captures. They all share the Application's base context here, so apksim's copy of `ShadowContextWrapper`
    remembers which one a registerReceiver came through; a call straight on that base (`activity.baseContext`) is not
    counted, since nothing says whose it is.
  - Alarms: 500 a uid, then IllegalStateException for every set, a replacement too. Jobs: 151 (`MAX_JOBS_PER_APP` is 150,
    compared with `>` before the new one is added), then IllegalStateException for every schedule; `enqueue` to a job
    whose JobInfo is unchanged is none.
  Network requests and receivers count **across the tests of one process** where apksim can be sure a device would have
  them all. The hard part is that each test gets a fresh Application, where a device has one: what an app-wide object
  registers once a process it registers here once a test, and the heap looks the same when the app's code leaks one a
  test. So `testEnded` (SimRunner.resetState, before Robolectric forgets them) sorts what the test left registered:
  - Counted on: a call the test class made itself (its own code, a class nested in it or a base class of it is the
    innermost APK frame, `ContextCompat` aside), unless the next line applies, an activity is still alive, or a looper
    has a task due that may yet unregister.
  - Goes with the Application: made during its startup (attachBaseContext, providers, onCreate), or still held by it.
    Held: the callback, something it captures, or an object of a class whose code was on the stack is reachable from the
    Application's fields, its class's statics, its lifecycle and component callbacks or what its startup registered,
    through the APK's own objects and the JDK's containers. Fields are read, no app code runs; past 200,000 objects nothing
    is counted. System managers, handlers, contexts, Kotlin objects and coroutine dispatchers a callback captures say nothing.
  - Not counted, but reported: everything else, so every leak of the app's or a library's own code, a test rule's, or a
    helper's outside the test class. It may as well be a singleton that only a static, a thread or the system holds
    (a DI container's, one `ProcessLifecycleOwner` observes). `--jvm -Dapksim.systemLimits=strict` counts these too, and
    then such a singleton can be refused wrongly.
  - Neither: framework-class receivers (Robolectric remakes the framework's singletons for each test), receivers
    registered through an activity or a service, and a PendingIntent's request.
  At the limit stderr says where the registrations came from and in which test first; a run whose tests left half a limit
  or more, counted or not, says so as it ends (`instrument.py` passes both on, passing runs included), and
  `=report` says it whatever the number. `=test` counts each test alone, `=false` turns all four limits off. Checked:
  `SystemLimitsTest`, `LeakedCallbacksTest` (three tests leaking 40 each, the third is refused), `ApplicationCallbacksTest`
  and `ApplicationCallbacksInATestTest` (three tests sharing an Application-held singleton's 40, none is, in strict mode
  either) and `LeakedAppCallbacksTest` (`-e limits strict`: the app's own leak, refused; `-e limits leave`: reported),
  written as a device behaves but not run on one.
  Missed: a test's own callback that captures something the Application holds. Not done: alarms and jobs across tests
  (a device would have fired or run some meanwhile), the 128 sensor listeners (a SensorManager's own, and a device
  gives each activity one where apksim's activities share the application's, so an app whose recreated activity leaks
  a listener would be refused here alone), 50 telephony callbacks a process, 3000 service connections, the 50
  notifications a package (the rest are dropped, not refused), PendingIntents for requestNetwork,
  ConnectivityDiagnostics callbacks. ContentService only logs at 1000 observers of one URI; LocationManager has no
  cap.
- **Permission requests nobody has to answer** are answered in a test run, as the framework or the system's dialog does
  without showing anything (`ShadowSimActivity.requestPermissions`, a framework Fragment's in `Permissions.asked`, `InstallState.answerWithoutDialog`): the app has every
  permission asked for, the manifest lacks the others (denied), or `--permissions deny`. Robolectric only recorded
  requests, so under `--permissions grant` an app that asks anyway waited for ever. One a device would show a dialog for
  still waits. The app's own `PackageInfo.requestedPermissionsFlags` and `PackageManager.checkPermission` answer from the
  set `checkSelfPermission` reads (`ShadowSimPackageManager`; Robolectric said granted for anything in the manifest).
  Not matched: without the permission, LocationManager still answers (docs/conformance.md), where a device throws. `InstallPermissionsTest`, also with `--grant-permissions
  -e permissions grant`.
- **Telephony, Bluetooth and a few other permission checks** (issue 955): Robolectric's telephony, telecom, subscription
  and carrier-config shadows read static flags that default to granted. Those flags sync lazily when a telephony shadow
  first loads (`<clinit>` -> `PermissionGuards.telephonyShadowsReady`), re-sync once loaded at install / test setup
  (`InstallState` -> `PermissionGuards.syncTelephony`), and follow each grant or revoke of a telephony permission
  (`ShadowContextWrapper` / `ShadowSimUiAutomation`). The setters write static fields, so a grant of an unrelated
  permission does not look up TelephonyManager and the other services, and install does not load those shadows until the
  app uses them. `TelephonyManager.getLine1Number` wants READ_PHONE_NUMBERS (READ_SMS, or READ_PHONE_STATE below target
  30). `getDataNetworkType`, `getVoiceNetworkType`, and (from target 30) `getNetworkType` also accept
  READ_BASIC_PHONE_STATE (`getNetworkType` returns `NETWORK_TYPE_UNKNOWN` at target 29 without permission and needs no
  permission below 29). `getCallState` and `getCallStateForSubscription` need no permission below target 31,
  `TelecomManager.getPhoneAccount` wants READ_PHONE_NUMBERS from target 31 and no permission below 31, and `placeCall`
  accepts CALL_PHONE, or MANAGE_OWN_CALLS when `EXTRA_PHONE_ACCOUNT_HANDLE` names a self-managed `PhoneAccount` owned by
  the caller. BluetoothAdapter getters a device guards (`getName`, `getBondedDevices`, `getScanMode`,
  `isDiscovering`...) check BLUETOOTH_CONNECT or BLUETOOTH_SCAN beside `Ble`'s checks. The same for
  `BiometricManager.canAuthenticate` (USE_BIOMETRIC), `DevicePolicyManager.getPasswordComplexity`
  (REQUEST_PASSWORD_COMPLEXITY), `E2eeContactKeysManager` (READ_CONTACTS) and
  `AdvancedProtectionManager` (QUERY_ADVANCED_PROTECTION_MODE). `PermissionGuardsTest`, `Target28Test`.
- **Notifications and exact alarms by permission**, in running instances too: `ShadowSimNotificationManager`
  answers `areNotificationsEnabled` and `getImportance` by the rule notifications are shown by (`Notifications.allowed`: POST_NOTIFICATIONS
  from target 33), `canUseFullScreenIntent` by its permission and app op, and a device's default policy instead of null.
  `TimeZones.ShadowSimAlarmManager.canScheduleExactAlarms` is AlarmManagerService's rule: true below target 31, with
  USE_EXACT_ALARM from 33, else by SCHEDULE_EXACT_ALARM's app op (unset: granted only below 33). A suite that counted on
  notifications being enabled without the permission has to grant it, as on a device (`--grant-permissions`). What a test sets on
  the shadows wins, with one exception: `ShadowAlarmManager.setCanScheduleExactAlarms(false)` is also Robolectric's
  initial value, so an app that holds the permission still may; set the app op instead. Not done: a notification posted without the permission is
  still in `getActiveNotifications`, and `setExact` without access does not throw. `DeviceDefaultsTest`.
- **Other answers that are a device's now and were Robolectric's before**, which a suite may have counted on: `Process.myPid()` and `Os.getpid()` are
  the real pid (0 before); the alarm and voice-call streams' lowest volume is 1, so `setStreamVolume(STREAM_ALARM, 0)` reads back 1;
  `setRingerMode` sends the sticky RINGER_MODE_CHANGED; `StatFs` throws for a path that does not exist.
- `robolectric.windowManager.useRequestedSize`: a window gets the size it asks for, so a Compose Dialog
  (WRAP_CONTENT) is not measured at its width and then at the display's on every traversal (it never got idle).
  Running instances set it too (`SimRunner`'s static block, issue 506): a dialog-themed activity's WRAP_CONTENT window
  had the display's frame, so it was remeasured at the display's width, got a status bar inset of its own and ended up
  shorter than on a device (`apksim://floating-tall`: 640x1686 at 91,48 as on the API 36 emulator, was 822x1638 at
  0,72; `apksim://floating` 640 wide, was 822). `--jvm -Drobolectric.windowManager.useRequestedSize=false` (cold)
  keeps the old frames. Not matched yet: a floating window that hides the bars itself stays inside them (the emulator
  gives it the whole display).
- Processes started together share one per-APK cache folder (`work/cache/<apk name>-<content key>`, `ApkCache`):
  `ElfLoader` extracts each `.so` to a per-process temporary file and renames it into place (and skips it by the
  entry's CRC, kept in `<name>.so.crc`), and `AppInfo` writes the manifest the same way. Copying in place let one of
  four `--isolate` processes load a library another was rewriting (`NoClassDefFoundError` for a bundled SQLite
  driver's native library, on the first test after a rebuild).
- The framework's 8 dp touch slop (`Host.useDeviceGestureThresholds`), JniConstants warmed on the main thread (Coil's
  ImageDecoder on a worker aborted the process; running instances too since issue 945, where `apksim serve`'s first
  frame did), and receivers registered before a test's reset can be unregistered
  (WebRTC's NetworkMonitor, a static, aborted at teardown otherwise).
- Before Application.onCreate, as installing and ActivityThread do (`InstallState`, in running instances too: see
  "Simulator features"): `Settings.Secure.ANDROID_ID` is set
  (Robolectric leaves it null), every requested permission of protection level normal is granted (runtime ones too
  with `--permissions grant`, `instrument.py --grant-permissions`; signature, privileged and internal ones stay denied unless the app defines them, with
  the framework's levels read from its own manifest, which Robolectric's package manager lacks), and the app's content
  providers are created, highest initOrder first (AndroidX Startup's initializers run; not for the runner probe's
  plain Application; a provider that fails fails the test's setup, as it crashes a device's app start, unless
  `-Dapksim.providerFailures=log`). A provider that came up earlier in the process and refuses a later install (LeakCanary's
  installer checks a static; a device's process creates providers once) is only logged, once per class
  (a RuntimeException of `onCreate` only, not of its constructor; an explicit `-Dapksim.providerFailures=fail` fails it; issue 353; the test app's
  `OnceOnlyProvider`, `OnceOnlyProviderTest`). Providers declared with another `android:process` are registered as
  `null` in `ShadowContentResolver` so they are never lazily created in the app's main process on first use
  (issue 799; `OtherProcessProvider`, `ContentProviderStartupTest`). Which process is the app's comes from its
  ApplicationInfo, and from the package's name if that says nothing (issue 896). A provider is made by the app's
  `AppComponentFactory.instantiateProvider`, as ActivityThread makes it.
- What installing fills in of the parsed manifest (`ShadowSimPackageParser.addInstalled`, as PackageManagerService does;
  running instances too): the application's process name (its `android:process`, else the package), that of every
  component which names none, and FLAG_INSTALLED. Robolectric sets them on the ApplicationInfo it gives the package
  manager, which is a copy when the application has `<meta-data>`, so the app's own `getApplicationInfo()` had
  `processName` null (issue 896: providers of other processes were created in the app's) and no FLAG_INSTALLED. The
  copy in turn had a device's `/data/user_de/0/PACKAGE` as its device-protected folder, which the app's had not
  (`ShadowSimPackageManager.shareStorage`). `Application.getProcessName()`, `Process.myProcessName()` (empty before) and
  `getRunningAppProcesses()` name the application's process (`AppCallbacks.ShadowSimApplication.callAttach`,
  `InstallState.nameRunningProcess`). `scripts/manifest-fixture-check.sh`, in a running instance and a test run.
- What each kind of component declared in another process gets (one process per app, open-work.md): activities
  (`Host.start`, `TestActivities`), started services and jobs (`BackgroundWork`), bound services (`BoundServices`) and
  manifest receivers (made and registered by Robolectric before Application.onCreate) all run in the app's process and
  do not look at `processName`; only providers do, and are not made. All but a provider Robolectric makes late (one that failed at startup) go
  through the app's AppComponentFactory.
- Before Application.onCreate, too: `--network-profile offline` still holds through `InstallState` (`NetConnectivity.networksReplaced`). The host's network is connected and VALIDATED (`HostNetworks`), as an app checks. A WebView provider is installed, as on a
  Google APIs emulator image (`InstallState.standInWebView`, issue 874): `com.google.android.webview` (130.0.6723.102,
  a system app) in the package manager and as `WebView.getCurrentWebViewPackage()` (Robolectric's `ShadowWebView`
  answers null until told; `WebViewShadows` asks the update service), since apps read its version at startup for diagnostics and one that did not catch the
  NameNotFoundException stopped there. Google's provider rather than the AOSP images' `com.android.webview`: the
  comparison AVDs are Google APIs images and the stand-in browser is Chrome; `com.android.webview` is not there, as on
  those images. `WebViewUpdateService` registers the same package with `webviewupdate` for preloaders calling
  `WebViewFactory.getWebViewContextAndSetProvider`. The library name is metadata for the framework package check.
  The provider is fixed and no Chromium library is loaded; pages are webview.md's. `WebViewProviderTest` checks the public package queries
  on both runtimes and exercises the hidden preload method only on apksim.
- Room's "Cannot access database on the main thread" check counts the test body as the instrumentation thread it is
  on a device: the translator sends `RoomDatabase`'s `Looper.getThread()` (Room 2.6+) or `ArchTaskExecutor.isMainThread()`
  (older) to `TestActivities.roomMainThread`/`roomIsMainThread`, which answer "not main" only for the test's own code
  (under JUnit's `FrameworkMethod`) outside any dispatch, `runOnMainSync`, `ActivityScenario.onActivity`,
  `Activity.runOnUiThread` or lifecycle call (`Instrumentation.call*`, a provider's `attachInfo`), so the app's
  startup, `onActivity`/`onFragment`/`runOnUiThread` blocks and the callbacks of an activity the body launches still
  throw, as on a device. A device test calling a blocking DAO method from its body failed here (`RoomConformanceTest`). Work an Espresso action runs inline from the
  body passes where a device would throw. Only an unminified `RoomDatabase` is matched (a test calling an R8 app's Room
  keeps Room's own check); `-Dapksim.roomTestBody=false` turns it off.
- StrictMode's incorrect-context check (`detectIncorrectContextUse`) passes for a context whose wrapper chain holds an Activity or a DecorContext (`TestActivities.ShadowSimStrictMode`, running instances too): a device's activity base is an activity-type ContextImpl, Robolectric's is the application's, so every View logged a violation (issue 341). Only the two StrictMode checks: `Context.isUiContext()` on an activity still answers false, and shadowing `ContextWrapper` for it throws ClassCastException (a superclass shadow must be the base of ShadowActivity's chain). `UiContextTest`.
- `Activity.getDisplay()` answers the default display, the one `getWindowManager().getDefaultDisplay()` gives (running instances too): the same shared base made `ContextImpl.getDisplay()` throw UnsupportedOperationException ("not associated with one"), as for a service (issue 810). `TestActivities.ShadowSimContextImpl.getDisplay` returns `getDisplayNoVerify()` when the ContextImpl is the application's base and calls the real method otherwise, so package, configuration and attribution contexts made from it keep the check (`UiContextTest` checks they still throw, and that a display context answers its display). The shadow cannot see which wrapper asked, so the Application's and a Service's `getDisplay()` (Robolectric attaches services to the same base) answer the display too where a device throws; giving each activity an activity-type ContextImpl (`robolectric.createActivityContexts`) would be exact, but changes per-activity Resources and configuration changes. `UiContextTest`.
- `getInstrumentation().getContext()` is the test APK's own context (its package and assets: JSON fixtures), through
  the translator (`TestActivities.instrumentationContext`) and, on the suite's own runner type,
  `MonitoringInstrumentation.getContext`, which gives Robolectric's own code the app's.
- Every runner a class names in `@RunWith` runs inside a test environment, as every runner on a device runs inside the
  instrumentation (`SimRunnerBuilder`, androidx's AndroidRunnerBuilder here; issue 1206). Only a SimRunner sets one
  up, so a class left to JUnit's own runner saw what was there from before: the plain `android.app.Application` of
  RunnerApplication's probe, where Hilt's rule, built with the test, wants the HiltTestApplication the suite's
  `newApplication` asks for, or an earlier test's leftovers. Suites with `@RunWith(AndroidJUnit4::class)` (either
  package's), or no `@RunWith`, never met it. JUnit's plain runners (`JUnit4`, `BlockJUnit4ClassRunner`) and
  androidx.test's `AndroidJUnit4ClassRunner`, named directly, now are SimRunners. A runner apksim does not know
  (TestParameterInjector, MockitoJUnitRunner, a suite's own) runs the whole class in one environment made for it
  (`SimForeignRunner`), so the class's tests share an Application and its data, as on a device; the activities each
  leaves open are finished after it. So does a class naming one of the plain runners that has a `@BeforeClass`,
  `@AfterClass` or `@ClassRule`: a SimRunner runs those before it makes the first test's environment, so the tests
  would not find what they stored, and the Application they saw was the one left from before. One that makes
  SimRunners itself (a runner over androidx.test.ext.junit's `AndroidJUnit4`) is left alone, or gets its tests run in
  the environment there is when it makes them only as it runs. The classes of a `@RunWith(Suite.class)` or Enclosed
  get their runners by the same rules, and a class no runner can be made for is one `initializationError`, where a
  class without `@RunWith` ended the run. `OtherRunnersTest`, `scripts/check-instrument-runners.sh`; checked by hand
  with Hilt 2.61's own rule under `JUnit4`, `BlockJUnit4ClassRunner`, TestParameterInjector and MockitoJUnitRunner.
  Not yet: the `@BeforeClass`, `@AfterClass` and `@ClassRule` of a class with `AndroidJUnit4`, `Parameterized` or no
  `@RunWith` (SimRunners, as ever: each test has an environment of its own) and of a `@RunWith(Suite.class)` itself run outside
  the tests' environments, so preferences, files or permissions they set up are gone when the tests run, and
  `ApplicationProvider` may answer an earlier test's Application or, before the first, the plain one; statics carry
  over. They do get the run's arguments (`getArguments()`, issue 1311), except a `@RunWith(Suite.class)`'s own and
  `@BeforeParam` before the first test's environment. `getInstrumentation()` still throws there before the first
  environment. The first class of a process whose runner has an onCreate of its own is the exception: its fixtures run in the
  first test's environment ("Instrumentation tests" above), so that test, and only that one, finds what they stored. `-e class` with a suite's name selects none of its classes' tests (the name matches no test), and JUnit 3 classes are found only
  through a suite.
- JUnit's `@RunWith(Parameterized)` runs inside the test environment, each parameter set as a SimRunner child
  (`SimParameterized`), so a constructor can read the instrumentation's arguments. `@Parameters` is called once;
  `@BeforeParam`/`@AfterParam` run around each set. Not yet: `@Parameters` itself runs before the test environment
  exists (a factory reading the instrumentation's arguments or the app's resources fails), class fixtures run once
  per set rather than once, and the test APK's context is published after the Application's onCreate (an Application
  or provider calling getInstrumentation().getContext() at startup gets the app's).
- bindService to a service no installed app has returns false and never calls back, in running instances too (see
  "Bound services"). `LockSupport.parkNanos` on the main thread in a test run
  (`runBlocking`'s event loop) runs the main queue meanwhile, the clock following real time, where `Thread.sleep` does;
  so does `CountDownLatch.await` (`TestActivities.await`: a test waiting for a post or a listener on the main thread
  timed out, `LatchConformanceTest`). All three run the queue's due tasks one at a time (`runDue`), checking the
  latch, an interrupt and the deadline between them, not `ShadowLooper.idle()`: an endless frame loop (a Compose
  Popup, an animation that never ends) never lets that return with Robolectric's unpaused Choreographer, nor a
  Runnable that posts itself again in either clock mode, and a wait or sleep under one never ended.
- `Instrumentation.sendKeySync`, `sendKeyDownUpSync`, `sendCharacterSync`, `sendStringSync`, `sendPointerSync` and
  `sendTrackballEventSync` from the test body deliver the event and return once the app has handled it, as a device's
  WAIT_FOR_FINISH injection does (`TestActivities.ShadowSimInstrumentation`, `InstrumentationInputTest`). Before, the
  framework's `validateNotAppThread` threw ("can not be called from the main application thread"), since the body is on
  the main thread, and from a test's own thread Robolectric's input manager dropped the event. Keys and trackball moves
  go to the focused window (a dialog's), a touch to the window under it, through the same path as
  `UiAutomation.injectInputEvent` (`ShadowSimUiAutomation.deliver`, without connecting UiAutomation), so touch mode
  switches as ViewRootImpl's early stage does: a typing or navigation key leaves it, a touch down enters it, Back leaves
  it alone. On the main thread the call then runs what the handling queued for now, up to a marker
  (`TestActivities.runInputWork`: a View's click posted on its up; with `--realtime-clock` it waits for the frame whose
  traversal barrier holds the marker, or a dialog just shown stayed at 0x0 and Back went under it), as a device's main
  thread does while its test thread goes on. "The body" is `TestActivities.onInstrumentationThread`: the main thread outside a dispatch and outside work a
  device runs there (runOnMainSync, onActivity, runOnUiThread, lifecycle calls), so a call from inside those still
  throws, as on a device; unlike Room's check it does not need JUnit's frame (a rule's code counts). From another thread
  of a test run the work is posted to the main looper and waited for (`onMainPosted`: Robolectric's
  `runOnMainSyncNoIdle` runs it on the calling thread in a test run, where `getViewRoots` then threw). A body that waits
  for that thread in `Thread.join` or an untimed `Future.get` holds the main thread, so neither went on: after 30 s
  (`-Dapksim.inputTimeout=MS`) the call throws with the main thread's stack, but only when the main thread is in a wait
  with no end and has not started on the event, so a slow handler or a busy main thread is still waited for. Keys go to
  `Host.keyTarget`'s window, as touch mode and trackball moves do: Robolectric's choice gave them to a dialog hidden with
  `Dialog.hide`. A window added but not laid out yet (a dialog shown right before the key) is laid out first
  (`ShadowSimUiAutomation.keyWindow`), or the key would go to the one below. Not covered: Espresso's own keys
  (LocalUiController calls Robolectric's injection directly), and touches, which a hidden dialog's window still
  takes. In a running instance (a live `am instrument`, whose body has its own thread) the events take the Host's input queue, as
  UiAutomation's do. Not done: a trackball move no view takes is not turned into D-pad keys (ViewRootImpl's synthetic
  stage), an open soft keyboard does not see keys first, and `invokeContextMenuAction` (deprecated; a D-pad long press)
  still throws from the body. `Instrumentation.waitForMonitor` and `waitForMonitorWithTimeout` (ActivityMonitor's
  waits, `ShadowSimActivityMonitor`) run the main queue while they wait, the clock following real time, as `await` does:
  with `--start-activities` the activity an app starts comes up in a message of its own, which a wait in the body held
  back (the timed wait gave null, the other never returned; `ActivityMonitorWaitTest`). `runOnMainSync`,
  `waitForIdleSync` and `startActivitySync` are Robolectric's (RoboMonitoringInstrumentation, ShadowInstrumentation),
  which run on the main thread. A monitor's `getHits()` stays 0 (Robolectric's execStartActivity does not count
  monitors); its activity is matched when created.
- Views draw after each traversal (`ShadowSimViewRootImpl`: recorded into a display list that is dropped, or kept for a test movie's frames, so
  View.computeScroll runs and Scroller-driven moves finish), a focusable window on top (a dialog) takes the window
  focus (`ShadowSimWindowManagerImpl`: Espresso looks in the focused window; in running instances too), and when the
  focused window goes, the topmost window left gets it, never one on its way out: one whose removal is under way (an
  app can close another window from inside it, a detach callback) or one that is dying (removed in its own traversal,
  it stays in WindowManagerGlobal's views until its die message runs). Either took the focus with it (issue 1090: a
  menu popup under two dialogs, all closed together). And Espresso's
  loopMainThreadUntilIdle also waits for the Compose rule's idling resource, as it is registered on a device.
- Touch mode is the display's, as on a device (`TouchMode`; control-commands.md `touchmode`): injected taps (UiDevice,
  UiAutomation, Espresso) enter it and injected keys leave it for every window, a window the app switches itself
  (Compose's requestInputMode(Keyboard)) switches the others and later ones (a dialog), `Instrumentation.setInTouchMode`
  reaches open windows, and a test starts in the mode the previous test of its process left. Before, injected input
  switched nothing and every test started in touch mode, so a suite of Compose keyboard-focus tests that passed on an
  emulator (where earlier tests had left it) failed: a clickable takes `RequestFocus` only out of touch mode since
  Compose 1.8. Compose's performTouchInput/performKeyInput switch nothing on a device either (checked).
- Compose lazy layouts prefetch: after a scroll the item past the viewport is composed and measured in idle time, as
  on a device (a suite counted a second "loading more" row only one of which was on screen). Compose picks a
  scheduler that does nothing when `Build.FINGERPRINT` is "robolectric" (`PrefetchScheduler_androidKt`); the
  translator sends that one read to `TestActivities.prefetchFingerprint`, so test runs get Compose's own
  `AndroidPrefetchScheduler` (view posts; `drawingTime` is 0 here, so every run counts as an idle frame, and a request
  past the first in a run waits for the next Choreographer frame). FINGERPRINT itself stays (`LazyPrefetchTest`).
  Running instances keep Compose's choice, so they do not prefetch (not yet measured for frame pacing).
- `--start-activities` (opt-in, `-Dapksim.startActivities`): a start of one of the app's activities that no running
  one takes launches it, as ActivityThread does (the one below is paused, then stopped), and NEW_TASK | CLEAR_TASK
  finishes the task's others; by default Robolectric only records the start, which Robolectric-style suites check.
  The stopped activity's window is hidden until it comes back (also for back on a launcher root, which sends the task
  to the background), so UiAutomator, UiAutomation's windows and screenshots, and failure bundles see only the top
  one, and gets the window focus back when it returns (`StackWindowsTest`). UiDevice rotation puts the windows back
  in the stack's order afterwards (a recreated activity's window is added last) and the focus on the top one.
  Robolectric's own stops (ActivityScenario.moveToState) leave windows as they were, and any resume shows a hidden
  window again with the focus (`ShadowSimInstrumentation.callActivityOnResume`), so `moveToState(RESUMED)` after one
  of apksim's stops brings the screen back.
  Not yet: a start for a result (startActivityForResult, ActivityResultContracts) is still only recorded, so a flow
  that waits for the started activity's result needs the test to supply it, as with Robolectric.
- Mockito (`MockMakers`, `--mock-maker MODE`, `-Dapksim.mockMaker`): a test APK's
  `mockito-extensions/org.mockito.plugins.MockMaker` names a maker for ART (mockito-android's, dexmaker's), whose first
  mock threw "Plugins.registry is null" here; `AppClasses` serves that resource through MockMakers. `auto` (default)
  swaps an ART maker for `mock-maker-subclass` (translated classes are JVM classes), `keep` leaves it, `subclass` or
  `inline` force Mockito's, anything else is used as given. `inline` (or `withSettings().mockMaker(MockMakers.INLINE)`
  for one mock) mocks final classes of the APK too (`MockitoTest`), through the agent below.
- Inline mocking (MockK, Mockito's inline maker, `ByteBuddyAgent.install()`; `JvmAgent`, `net.bytebuddy.agent.Installer`):
  on apksim mockk-android takes MockK's JVM path (`java.vendor` has no "android"), whose `JvmMockKGateway.<clinit>` asks
  Byte Buddy for an `Instrumentation`; that threw "Could not self-attach to current VM using external process"
  (ExceptionInInitializerError in every test that mocked). Byte Buddy attaches from a separate `java` whose attacher
  class it writes from the APK's: a translated class without stack map frames, which that JVM refused (VerifyError);
  attaching in-process needs `-Djdk.attach.allowAttachSelf` and the `jdk.attach` module, which the Linux image's JRE
  lacks. `ByteBuddyAgent.install()` first asks the system class loader for `net.bytebuddy.agent.Installer`; apksim.jar
  has its own, ahead of the APK's, whose `getInstrumentation()` loads `JvmAgent` as a Java agent in the running JVM with
  the `JVMTI.agent_load` diagnostic command (the platform MBean server; no socket, signal or attach module), the first
  time a test asks: ~40-95 ms, once per process, nothing for processes that never mock. The agent's jar is quoted in that
  command, whose arguments the JVM splits at spaces: an installed apksim's temporary folder on a Mac is under
  "Application Support", where every mock failed with the old error (`scripts/ci-tests.sh` runs `MockkTest` so). Test runs get
  `-XX:+EnableDynamicAgentLoading` (the launcher), so the JDK prints no warning. The agent is loaded twice: Byte Buddy
  gets the first Instrumentation, and the second's only transformer (`JvmAgent.Frames`) computes the stack map frames
  of every retransformed class, after every other transformer (the JVM calls retransforming agents in the order they
  were loaded). The JVM verifies a redefined class whatever `-XX:-BytecodeVerificationRemote` says, the boot loader's
  too (MockK's object mocks retransform java.lang.Object), and neither translated classes nor the advice Byte Buddy
  inlines from the mocking library's (translated) classes have frames. The advice's writes to its parameters
  (`returned = callable.call()`, the stubbed answer) reach the advised method only because the translator keeps
  the parameters an advice may write in their own slots (translator-and-caches.md, "Byte Buddy advice"); before that,
  every stub answered null, as it still does with a test APK dexed by D8 `--release`, which drops that write.
  `MockkTest` (final class of the app, suspend function, a suspending operator called from a coroutine
  the main thread starts, `mockkObject`, `mockkStatic`, `mockkConstructor`, `ByteBuddyAgent.install()`).
  Checked by a trace: self-attach failing, then a VerifyError from `retransformClasses` (frames), then null answers
  (the advice's parameter copy). Not done: a JVM started without `jdk.management` (none apksim ships) gets no agent and
  the old error, after `[apksim] Java agent not loaded: ...`; an agent another library loads after apksim's runs after
  the frames pass, so its classes keep no frames; a live `am instrument` through `--adb` in a running instance (not a
  test run) loads it too but prints the JDK's dynamic-agent warning.
- **ART: mocks** (`GuestMocks`). The ART libraries take their device path there, and nothing of an APK is swapped, so
  `--mock-maker` does not apply. Mockito's maker and Dexmaker write DEX files that the engine loads: a class that a
  `DexFile` defines in the app's own loader joins the app's path (`GuestLoaders.define`), one named into a platform
  package belongs to its loader (`GuestDex.descriptor`). They needed what `MockingLibraryNeedsTest` lists: the test
  APK's Java resources in the app's loader, `InstrumentationRegistry` as the APK's own class, which `publish` fills in
  (Mockito asks it by reflection), POSIX permissions (a DEX file must not be writable), `StackWalker`
  (`GuestStackWalker`), and a boot class loader that is not null. Dexmaker finds its folder by a device's random
  install path, which this engine has not: test runs set `dexmaker.dexcache`.
  MockK's inline mocks attach a JVMTI agent that puts a question ahead of each method of a class. `GuestMocks` answers the
  agent's natives and asks MockK's dispatcher itself. An app's method carries it as `DexMethod.advised`: `run()` asks, then
  goes on with `original()`. Compiled code reads a method's `entry` at each call, so swapping that is enough, but for
  callers that have the method inlined: `Jit.takers` knows them in test runs, and `replaced` has them compiled again.
  Dexmaker's two inline agents (instance and static methods) go the same way with a dispatcher of their own
  (`GuestMocks.Library`): `DexmakerInlineTest`, in a test APK of its own (test-app.md).
  Classes the engine implements itself have no code to change: `Vm.dispatch` asks when the call's name and descriptor
  belong to a changed class (`GuestMocks.asks`), and calls with direct code lose it then (`Jit.unhost`). A run that
  mocks no platform class pays a null check. Checked with `MockkTest`, `MockitoTest`, `PlatformMocksTest` (a Context,
  an Intent, a final Bitmap, a View, `Uri.parse`) and methods that are hot before they are mocked, on both engines.
  Not done: a call that runs already as its method is mocked finishes on the code it has (a loop of the test method itself, once
  compiled, goes on with what was inlined into it); `java.lang.Object`'s own methods are not asked about (equality of a mock is identity anyway; its
  `toString` is the plain one), calls of the library that the compiler has as instructions, and calls that the engine
  makes in its own Java code.
- Kotlin's metadata: a test process keeps every APK's `@kotlin.Metadata`, which launches of an app that does not read it
  leave out (translator-and-caches.md, "Kotlin's metadata"): MockK, which brings kotlin-reflect in the test APK only,
  tells an app's suspend function by it, and failed every `coEvery` on one with a concrete argument ("no answer found",
  the continuation matched with `eq`). `MockkTest.aSuspendFunctionOfTheAppIsStubbed`, `theAppsClassesKeepKotlinMetadata`.
- In app code everywhere (the translator): `KeyStore.getDefaultType()` is "BKS", Android's, with Bouncy Castle added
  after the JDK's providers (`KeyStores`), and AES/GCM set up again with the same key and IV is allowed, as Android's
  provider allows it (`Ciphers`: unsafe, but what the app gets on a device); PKCS #5 v1.5's password-based ciphers and
  their key factories (`PBEWithMD5AndDES` and the like) are Bouncy Castle's, which takes a salt of any length where the JDK's
  takes 8 bytes (`Ciphers`; a name in OID form is not looked for); `SimpleDateFormat` takes Android's pattern letter `c`
  (`DatePatterns`, which also leaves `b` and `B` out, as Android writes nothing for them; a pattern that framework code or reflection passes is not changed); `android.net.ssl.SSLSockets` supports
  the JDK's TLS sockets, so OkHttp's Android platform sets ALPN and offers HTTP/2 (`ShadowSimSSLSockets`);
  `android.net.http.X509TrustManagerExtensions` wraps the JDK's default trust manager, which the framework's refused
  (IllegalArgumentException: it wants Conscrypt's or a `checkServerTrusted(chain, authType, host)` overload; #815):
  a trust manager with that overload is called through it, as on a device (made accessible first: ART's reflection
  calls a public method of a private class, the JVM's refuses), any other is checked with the 2-argument
  check. For a generic authType such as `TLS` the default JDK trust manager reports an unknown type.
  Retry through that same validator with the leaf key's exchange name, including RSA key encipherment
  for a key restricted to it (#920). The same retry follows "KeyUsage does not allow ...": Chromium names `RSA` for every
  server, which the JDK's refuses for a signing-only certificate and Conscrypt does not. The result is the chain from the leaf to the trust anchor, as Conscrypt returns it (pinning code hashes
  it), built with the JDK's PKIX builder over the accepted issuers (`ShadowSimX509TrustManagerExtensions`,
  `TrustManagerExtensionsTest`). Not done: no network security config (the host changes nothing, every host has the
  same trust configuration), no OCSP or certificate transparency checks, no user CAs (`isUserAddedCertificate` is
  false).
**The UiAutomator engine** (`--uia engine`, `-Dapksim.uia=engine`; a prototype, off by default: `--uia classic` is
everything above; docs/uiautomator-engine.md has the design, the measurements and what is not done). `Uia` decides
what UiAutomator otherwise waits for: an idle wait runs the main queue until nothing is due soon, or frames keep
coming while a hash of the accessibility tree (`UiaTree`) has stood still for 250 ms of the app's time, or a tree
still moving has had 1000 ms; with `--realtime-clock` its own waits fast-forward (`RealTimeClock.fastForward`: the
clock moves to the next frame or message without the wall-clock wait, real time's base moved back by what was
skipped), which covers idle waits, the frame wait after a swipe's step and the sleeps UiAutomator paces gestures with
(the translator sends `SystemClock.sleep` in `androidx/test/uiautomator/` classes to `Uia.sleep` with its kind,
gesture or poll; without the engine that is the sleep itself, but for a poll while a WebView's page is at work: webview.md, "The tree"); from a test's first use of UiAutomation
AccessibilityManager is enabled with no service listed, as on a device, and the events views send reach
UiAutomation's listener and executeAndWaitForEvent's filter, the synthesized ones remaining as the fallback; and with
the default clock a poll's sleep gives the app's other threads real time while they are at work (`UiaWorkers`), where
a wait's whole timeout used to pass in a few real milliseconds. The test app's UiAutomator tests with
`--realtime-clock`: 42.1 s classic (19 tests), 8.8 s with the engine (23); the suite's 342 tests pass with it on either
clock. `UiaEngineTest` (CI runs it and the other
UiAutomator tests with `--uia engine -e uiaEngine true`, on both clocks) checks it, and passes on the API 36 emulator.
`-Dapksim.uia.trace=true` prints each idle wait, sleep and event.

**Adaptive queries** (`--uia adaptive`, test runs only) use the engine above. `Instrument.RawListener` starts
and finishes `UiaAdaptive` for each JUnit test. The action index counts injected down events. After a full
steady wait with only frames left, another query compares live fingerprints twice, draining due Compose
dispatcher posts first. A changed tree drops confidence, including after an event without input. Both
UiAutomation and Instrumentation input invalidate the shortcut in `deliver`. Pending delayed work, including
Choreographer's schedule-callback message, and framework animators keep the full wait.
`executeAndWaitForEvent` never takes this shortcut. A 512-byte score file in the APK cache is keyed by the
test APK's `ApkCache.key` and a hash of display name, qualifiers and clock. Concurrent writers replace it
atomically, so a hint may be lost. No tree or UI text goes into the file. Real-time AndroidX WaitMixin polls
can wake through `TestActivities.pumpUntil` on an accessibility event when the queue is quiet. During
animation the next check could fast-forward through a worker's entire budget. An interrupt keeps the
ordinary sleep semantics. Only an explicitly selected custom
retry method (`-Dapksim.uia.pollMethod=package.Driver#method`, including Kotlin value-class mangling)
can shorten its own main-thread sleeps. `UiaAdaptiveTest` checks repeated queries, delayed changes,
Instrumentation input, poll wakeups, the named method and a profile reloaded in a second process. See docs/uiautomator-engine.md for limits.

Not supported yet: `adb shell am instrument` of a test APK (only of a self-targeting instrumentation, see "adb device"), shell commands that need another process or the Host loop (input, screencap, `am instrument`), and
test-services shell calls. A test that reaches a
server compiled into the app reaches it from here when the Mac is on that network, where an emulator does not;
`--no-network` keeps only localhost (127.0.0.1 and ::1).
The device-difference probe catches framework getters that answer null, a default or an exception where a device gives a real value. One source (`testapks/composeapp/probe/src/shared`, package `dev.apksim.probe`: `DeviceProbe` runs each getter with a 3 s limit on a worker thread that ends, its Looper quit, before the probe returns (a live one keeps `SystemLimits.settled` false), `CommonGetters` the 294 hand-written ones, `Sweep` every system service's getters without arguments and those of the objects an app goes on to, from `SweepList`, which `scripts/gen-probe-sweep.py` writes from android.jar) runs in three contexts: `test` (`DeviceProbeTest#probe`, test app androidTest, skipped without `-e deviceProbe true`, which the scripts pass), and `app` and `activity` (the `:probe` module's app in a running instance, headless, which prints its values and exits). `scripts/gen-device-probe.py -s SERIAL APP TEST PROBE --reboot` makes `testapks/composeapp/device-probe-api37.tsv` (KEY, CONTEXTS, VALUE) from an API 37 emulator with a navigation bar (`hw.mainKeys=no` in the AVD's config.ini, refused without; it installs and uninstalls the three; runs that disagree write nothing), and `scripts/device-probe-check.py APP TEST PROBE [--apksim CMD]` compares apksim's runs with it, null and exceptions first: exit 1 for a difference not in `device-probe-known.tsv` (KEY, CONTEXTS, apksim's value, reason `(a)` can crash or mislead / `(b)` cosmetic or by design) and for a known one that no longer differs, so fixing one means deleting its line or the context it fixed. `device_probe.py` is what the two scripts share. CI's `options` leg runs it in the image (locally under Rosetta about 11 s). docs/conformance.md "Device-difference probe" lists today's differences (332 of 2,154 keys, 55 null or an exception); add a probe there when a getter bites an app.

## Code notes
- `Instrument`, `TestActivities`, `ShadowSimUiAutomation`: `--instrument` test runs, the system server's part of
  them, and UiAutomator (see "Instrumentation tests"). `Bundles`: failure bundles in test runs (`--bundles DIR`).
  `AccessibleWindows`: which windows accessibility reports (UiAutomation, `uiautomator dump`, `nodes`, bundles'
  nodes.txt), as the window manager computes them: top down, a window is left out once touch-modal windows above it
  (any Dialog, a dialog-themed activity, a focusable popup: their touchable region is the whole task) or their frames
  leave none of it uncovered, unless it has the focus. AOSP's `AccessibilityController.computeWindowsForAccessibility`
  (Android SDK sources, `android-33/com/android/server/wm`), down to its bounding-box test (`Region.quickReject`:
  a window inside a hole of what is left still counts, as there). Touch input does not use it (`Host.isTouchThrough`).
  `AccessibleWindows.stack()` is the one window order: WindowManagerGlobal's, in which windows were added, except that
  a sub-window (PopupWindow, attached dialog; `Host.stackSubWindows`, issue 613) sits just above its parent window
  (below it for the media types, by sublayer) and under windows added on top of the parent later, as Host
  draws them and sends touches down; every window list (UiAutomation, dump, `nodes`, bundles) uses it. Sorting by
  window type put a popup opened before a dialog above the dialog. One activity's own window is under its dialogs whichever
  was added first (ActivityRecord's rule): a dialog shown in onCreate or onResume was hidden behind it, without the focus. Test app: `apksim://dialogs?open=popupfull|fullpopup`.

## ART test input

`InputEventTest` exercises the hidden display ID accessors that UiAutomator looks up by
reflection. MotionEvent and KeyEvent preserve display IDs on copies. The metadata does
not create a second input target. TestInput still dispatches to one display.

`UiAutomation` collects events while the command runs and applies the caller's filter. The
guest reports the event source across snapshots and rejects actions on a detached view.
`WindowsTest` checks identity, stale actions and filter timeouts. The AndroidX checks cover
modal and nonmodal dialogs, popup ordering, toasts, gestures and delayed accessibility events.
Activity visibility tracks lifecycle and the caller's setVisible independently. A fully obscured
virtual scroll item cannot receive a tap through a higher clickable sibling. A filter wait that
loses events after the 1,024-event prefix reports overflow if nothing matched in that prefix.
`Text.editKey` uses the text locale's word iterator for Ctrl with Left or Right. Shift keeps the
selection anchor. The JDK and Android ICU can choose different boundaries.

**ART: tests share an app, and one that fails there gets its own.** `InstrumentationRun` keeps the guest from test to test and
class to class: starting an app for each took over half of a large app's run. After each test `leave` closes its activities; a guest is
replaced when that fails, when a heap pool is over half full after a collection, and for a class with class fixtures
(their static state starts and ends with the class). `LeftBehindTest` covers both kinds and a test that always fails. What an earlier test left behind must fail no test, so a failure in a
used guest is not told: the test runs once more in a new one ("failed after other tests or skipped time: again in an app of its
own, in real time"). The same goes for a failure after skipped time (below), which a worker thread may have needed. A test
that passes only because of an earlier one is not found, as on a phone. Runtime
permissions go back to what they were before the first test (`Permissions.keep`), as on the default engine: a test that asks for
one that an earlier test was given would skip itself, and a skipped test is not run again. A guest for each test stays with `-e apksimFreshApp true`,
with dependency records, service plugins, a network replay and declared processes. The sample's 2,090 tests have the same results
either way, with 5 run again, for 236 CPU seconds instead of 362.

**ART: the test clock skips idle time** (`Framework.skipsIdle`, off with `--realtime-clock` and with declared processes, which share
an uptime). Uptime is `System.nanoTime` plus what was skipped, so it runs on by itself and jumps only where a test waits:
`TestLooperManager.next` (Espresso and Compose) goes to the next message if that is due within a second (their own timeouts lie
further ahead), a frame that a test on the main thread waits for is due at once, and `SystemClock.sleep` on the test's thread goes from one
due thing to the next, on any looper, until its time is over. A sleep on the main thread skips all of it; any other thread waits for
the time to come. UiAutomator's own polls (`WaitMixin`, `UiObject`) sleep for real, since they wait for the app's workers
(`UiaEngineTest#aWaitGivesAWorkerTheTimeItNeeds`). While the test's thread computes or sits in a latch, time is real: an
animation does not run ahead of it. No time is skipped where a failed test has no second run (a class with class fixtures, a replay,
dependency records, service plugins). A crash of the app during a skipped sleep fails the test even if the test catches everything. `SkippedTimeTest`, both engines; `BleTest`'s 40 s wait takes 5 s.
With both, a large app's three suites went from 73, 243 and 437 s to 36, 44 and 187 s (the default engine: 9, 20 and 76 s; what
is left is the engine's own work in a new process, not waiting).

**ART: nothing left of a finished guest.** A run makes many `Vm`s in one process, so whatever
keeps a finished one fills the heap: the sample's suite ran out about every 110 tests, and its process started again. Four
things kept them. Compiled methods were `ClassOption.STRONG` hidden classes, which live as long as the engine and whose constants
name the guest (`CallShapes.lasting` is false in a test run, as it was in a standby). The main thread's `GuestStack` frames
were in a thread local (weak now). The JDK's cleaner has a single-thread executor until its `shutdown()` is called, which
`shutdownNow()` is not. And the main thread's state in the ARM64 libraries' runtime (`ArmRuntime.State`) was in a thread local,
which showed only with an app whose tests run native code: a large app's processes ran out of 544 MB after 25 tests (weak now;
12 tests leave 109 MB of heap where they left 1.1 GB; `HostArmTest`). After 100 tests 32 to 43 MB are in use, where 60 tests had left 329 MB, and no process ends
early any more (15 did, in 20 minutes with four shards; eight shards now take under 3). To find the next one: a heap dump shows no path to a guest that only a
class holds (its loader, class data and compiled code are not in it), so compare `GC.class_histogram`'s `dev.apksim.art.Vm`
with what the dump reaches. `scripts/art-suite-check.py` fails when a process dies.

**An APK that tests itself** (a library's test APK, whose `<instrumentation>` targets its own package) is given as both the app and the
test APK, by one path or as two copies. ART adds its DEX files once: twice, each class was a duplicate and no test was found
(`manifest-fixture-self-test.apk` in `InstrumentationTest`).

With the debug Compose APKs built, `python3 scripts/art-guest-check.py` checks the identity and
outcome of each selected AndroidX test and verifies a child process starts for the remote provider.
On Apple Silicon use `--graphics --descriptors --webview` for translated GLES, file ownership and offline WebKit
with the trusted sample. Each group runs headlessly with networking disabled.
Add `--art-install DIR` to run the selection against a packaged launcher and bundled Java
with a temporary home, outside the checkout. The runner checks ART's startup message
as well as the identity of every passing test.

Small fixture suites sharing the UI thread wait at most one display interval for a pending
traversal in `InstrumentationApi.idle`. A TextureView listener may otherwise never get the first surface
before its caller waits for a render thread. A packaged JUnit runner has a separate test
thread, so the main loop can draw at the next vsync. Run all five replaced-class fixture
tests together to exercise the transition between views.

At the end of a declared-process guest, stop admitting Binder callbacks, interrupt running
calls and wait for them and the process queues to drain. If that fails, retire the worker
even when a failing listener suppressed the shutdown exception. `ArtPipeTransferTest`
covers callbacks after disconnection and `InstrumentationTest` checks the combined failure.

TestInput hands input from the instrumentation thread to the UI queue. A synchronous injection
from the main thread throws to avoid a self-wait. The focused window gets key events, the virtual
keyboard maps strings, and screen coordinates pass through the same per-window touch dispatcher
as control gestures. UiAutomation shares this dispatcher, the permission manager and the guest
ADB command parser. Shell output uses a guest descriptor. Only the simulated settings tables are
writable. No host process is spawned to interpret a test command.

On ART, `Keys` names Android 17's key codes and shares the virtual US keyboard map with
`KeyMap` and `Text`. Num Lock affects typing a digit or decimal point, but a number field can
still match its label. Backspace in an EditText and the keyboard's `key DEL` count a joined emoji
or flag as one character. Explicit InputConnection deletes still count the units the caller asked for.
An editor hands the IME a plain-text snapshot around the initial selection (up to 2,048 UTF-16 units,
omitted for password input types). A single-line editor passes its configured action to the Enter
listener on key down and, if consumed, key up. An IME action has no key event.

`Motion.split` keeps the chosen pointers' historical samples in window coordinates so that each
child gets the same transform for past and current positions. ScrollView and HorizontalScrollView
delay the pressed state until the tap timeout. A handled long click requests the long-press haptic
unless its listener opts out. This calls the virtual vibrator only. Checked with `InputUpgradeTest`
on both engines and ART's `InputEventTest` and `TextTest`.

GuestLoaders reads service provider declarations from the target and test APKs in DEX order,
deduplicating provider names. This matters for coroutine tests. A TestLooperManager holds
the main message queue for Espresso. It can take, execute and recycle real messages while
normal dispatch waits. A view traversal is still due between messages. Secondary loopers
cannot be acquired. UiAutomation builds its accessibility tree from the shown windows
and their virtual providers, dispatches input and can rotate the single display. A hidden
dialog keeps its decor attached and gives window focus back to the activity.
InstrumentationTest exercises these paths when both Compose APKs are available. The simple
event listener does not reproduce the system accessibility service's entire event stream.

`Instrumentation.runOnMainSync` is a message at the back of the main queue on ART too, unless the test holds the queue
(`TestLooperManager`). It ran at once, ahead of what was queued: Compose steps its test clock in it, and a state the test had just
written was told to Compose after the step (`ComposeBlockingReadTest`).

## Standalone ART permission tests

UiAutomation verifies the target package and applies normal or dangerous permission changes
inside its test VM. A declared runtime permission follows the ordinary grant set. Other
test overrides are private to Permissions.check and never go to a data slot. The UiAutomation shell
can also revoke and restore a declared normal permission there, including BLUETOOTH and BLUETOOTH_ADMIN
in the target-28 build (`BleTest`). The external
`permission` command still requires declared runtime permissions. Telephony checks each call
against current grants, including accesses on concurrent threads. The kit supplies separate
no-SIM snapshots for ServiceState and SignalStrength and the matching sticky SIM broadcast.
Notification policy reads return snapshots without granting policy access. NotificationPolicyTest
checks protected mutations and atomic rejection when deleting a group with an active foreground service.
