---
description: "Run Espresso, Compose UI and UiAutomator test APKs without an emulator, on a Mac or in Linux CI with no KVM, with JUnit XML, shards and failure bundles."
title: "Run Espresso and Compose UI tests without an emulator"
---

<div class="page-hero" markdown>

# Run Android instrumented tests without an emulator

<p class="sim-lead">Run Compose UI, Espresso, ActivityScenario, and UiAutomator test APKs directly with <code>--instrument</code> — locally on macOS or headless in Linux CI containers, with no emulator and no KVM.</p>

<div class="sim-pills">
<span class="sim-pill">Same test APKs</span>
<span class="sim-pill">JUnit XML &amp; shards</span>
<span class="sim-pill">Per-failure bundles</span>
<span class="sim-pill">No KVM required</span>
</div>

</div>

<div class="stat-strip">
<div class="stat-card">
<div class="stat-value">4,107</div>
<div class="stat-label">Real app tests passing</div>
<div class="stat-note">100% agreement with API 34 CI emulators</div>
</div>
<div class="stat-card">
<div class="stat-value">4.7 min</div>
<div class="stat-label">On Apple Silicon Mac</div>
<div class="stat-note">vs. ~19 min on two CI emulators</div>
</div>
<div class="stat-card">
<div class="stat-value">8.3 min</div>
<div class="stat-label">In Linux Docker image</div>
<div class="stat-note">~55% fewer CI runner-minutes per PR</div>
</div>
<div class="stat-card">
<div class="stat-value">0</div>
<div class="stat-label">Emulator VMs needed</div>
<div class="stat-note">Runs on standard Ubuntu GitHub runners</div>
</div>
</div>

## Quick start

=== "Local run"

    ```bash
    # Run an entire test APK (prints standard am instrument output)
    apksim --instrument app-debug-androidTest.apk app-debug.apk

    # Filter by class or package with -e
    apksim --instrument app-debug-androidTest.apk -e class com.example.LoginTest app-debug.apk

    # Self-instrumenting library test APK (e.g. KMP androidDeviceTest): pass it twice
    apksim --instrument shared-androidTest.apk shared-androidTest.apk
    ```

=== "CI runner (`instrument.py`)"

    ```bash
    # Sharded run with JUnit XML and failure bundles
    scripts/instrument.py app-debug.apk app-debug-androidTest.apk \
      --shards 4 --xml junit.xml --bundles bundles/

    # One fresh process per test (like AndroidX Test Orchestrator)
    scripts/instrument.py app-debug.apk app-debug-androidTest.apk \
      --isolate -j 4 --xml junit.xml -- --device tablet
    ```

    Pass `-e` arguments (`class`, `notClass`, `package`, `notPackage`, `annotation`, `notAnnotation`) directly to `instrument.py`, and put extra `apksim` flags after `--`.

=== "GitHub Actions"

    ```yaml
    - name: Device tests on apksim
      run: |
        mkdir -p out
        cp app/build/outputs/apk/debug/*.apk app/build/outputs/apk/androidTest/debug/*.apk out/
        docker run --rm -v "$PWD/out:/work" --entrypoint instrument.py ghcr.io/aglose/apksim:latest \
          app-debug.apk app-debug-androidTest.apk --shards 4 --xml junit.xml --bundles bundles
    - uses: actions/upload-artifact@v4
      if: always()
      with:
        name: apksim-tests
        path: |
          out/junit.xml
          out/bundles
    ```

## Run Espresso tests without an emulator

An Espresso test in `src/androidTest` runs here from the APKs Gradle already builds. The path from a Gradle project to a result:

1. Build the app and its test APK, the two files `connectedAndroidTest` installs on a device:

    ```bash
    ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
    ```

    Gradle writes them to `app/build/outputs/apk/debug/` and `app/build/outputs/apk/androidTest/debug/`.

2. Run one test class. The test APK comes first, then the `-e` arguments, and the app APK last:

    ```bash
    apksim --instrument app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk \
      -e class com.example.LoginTest \
      app/build/outputs/apk/debug/app-debug.apk
    ```

    `-e class` also takes `Class#method` for one test and a comma-separated list. A name that matches no test fails the run and is listed as a failure, so a typo does not pass unnoticed. The [quick start](#quick-start) has the whole-APK run and the CI runner.

3. Read the result. Like `am instrument -w -r`, the run prints `INSTRUMENTATION_STATUS` blocks for each test's start and end, and exits 1 on any failure. A call to `Instrumentation.sendStatus` prints its own block with the bundle's keys and values and an `INSTRUMENTATION_STATUS_CODE` line. Use `--instrument` directly to collect these measurements. For JUnit XML, `scripts/instrument.py` with `--xml` requests just the runner's results (app APK first there). To watch the test, add [`--window`](#watching-a-run).

**Use Espresso 3.7.0 or newer.** apksim runs Android 17, which no longer has `InputManager.getInstance()`. Older versions of `espresso-core` call it and fail with a `NoSuchMethodException`, so set `androidx.test.espresso:espresso-core:3.7.0` in the app's `androidTest` dependencies.

**Compared with `connectedAndroidTest`:** the APKs are the same, but there is no device or emulator to boot, and nothing to install on one. Each test gets a fresh `Application` and data folder (with some runners, [each class](#what-the-tests-of-one-process-share)). Tests run the Robolectric way, not the device way: the test body runs on the main thread, on a simulated clock that skips idle time (`--realtime-clock` switches to real time). Calls that a device makes on the instrumentation thread still work from the body. These include `Instrumentation.sendKeyDownUpSync`, `sendStringSync`, `sendPointerSync` and the other `send*Sync` input methods, `waitForMonitor`, `CountDownLatch.await` and `Thread.sleep`: the main thread runs its queue while they wait, and input goes to the focused window, a dialog's included.

**Compared with Robolectric local tests:** those live in `src/test` and run your classes on the JVM as Gradle compiled them from source. This runs the built APKs: the app's DEX code as packaged, R8's output included, with its resources and manifest, and the tests you already have in `src/androidTest`.

For what is simulated, and when a real emulator is still the right tool, see [Limitations](limitations.md). In CI the same two APKs run in a container: [Run Android UI tests in Docker without KVM](linux-and-docker.md).

## Parallelism &amp; isolation

Choose how suites split across processes depending on your speed vs. isolation needs:

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Fastest · Default choice</div>
**Shards (`--shards N`)**

Splits tests across `N` concurrent processes into one XML report. Add `--timings prev.xml` to balance shards by measured duration instead of name hash, or `--shard I` for a CI matrix. `--workers N` hands out classes from one queue instead, so no process finishes long before the others ([test workers](workers.md)); from a suite's second run on it starts the longest classes first, by [the times it remembers](parallel.md#remembered-times). For either, `auto` picks the number for the machine or container, and `APKSIM_JOBS=auto` lets several runs share it ([parallel runs](parallel.md)). Several test APKs can run as one with `--suites FILE`: one budget, the longest first, one summary and one merged XML ([several suites in one run](parallel.md#several-suites-in-one-run)). Every run ends by [saying what bounded it](parallel.md#what-bounded-a-run): busy cores, memory, the longest test, and when it is clear, how many shards to try.

<div class="sim-card-link" markdown>[Parallel runs →](parallel.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Full isolation</div>
**Process per test (`--isolate -j N`)**

Matches AndroidX Test Orchestrator with `clearPackageData`. Pre-warmed standby test processes boot ahead of tests (`--prewarm`), cutting isolated wall time by 29–47%.

<div class="sim-card-link" markdown>[Pre-warmed pool →](test-pool.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Best of both</div>
**Class groups (`--group-size N`)**

Runs up to `N` tests of one class per process, then exits. Combine with `--isolate-classes REGEX` for stateful classes and `--retry-isolated N` to auto-retry failures in a clean process.

<div class="sim-card-link" markdown>[Parallel runs →](parallel.md)</div>
</div>
</div>

**First run on a machine:** before tests run in several processes (`--isolate`, `--shards`, `--workers`), `instrument.py` fills the two APKs' caches once (it prints `first run of these APKs here`), so the first tests don't each pay for it; `--prepare off` turns it off, and `apksim --prepare APP.apk TEST.apk` does it ahead. What to keep between CI jobs is in [Parallel runs](parallel.md#a-machines-first-run).

### What the tests of one process share

On the default engine, a run without `--isolate` is one process, as `am instrument` is on a device: test classes run in name order and a class's tests in JUnit's order, app statics carry over, and so do the system's limits on an app. Each test gets a fresh `Application`; the tests of a class with a third-party runner (TestParameterInjector, `MockitoJUnitRunner`) share one, and so do those of a `@RunWith(JUnit4::class)` class that has a `@BeforeClass`, `@AfterClass` or `@ClassRule`.

- **Class fixtures with `AndroidJUnit4`, `Parameterized` or no `@RunWith`:** each test's fresh `Application` comes after `@BeforeClass` and `@ClassRule` have run, so preferences, files and permissions they set up are gone by then (statics stay). Set those up in `@Before` or a `@Rule`, or run the class with `JUnit4`. `InstrumentationRegistry.getArguments()` works in `@BeforeClass` and `@ClassRule` too. If your own runner overrides `onCreate`, the fixtures of the first class in each process share its first test's `Application`: its `onCreate` runs before `@BeforeClass`, as on a device, and what your runner's `onCreate` stored reaches both.
- **Leaked registrations add up:** Android refuses an app its 100th outstanding network callback (`TooManyRequestsException`) and its 1001st broadcast receiver, whichever test asks for it. What a test class's own code leaves registered counts in the next tests here too. What the app's code leaves is not counted, because a leak cannot be told from a singleton that each test's fresh `Application` registers again. Within a test, all of it counts, and the 501st alarm and the 152nd job are refused as well.
- **Finding the app's leaks:** a run whose tests left half a limit or more ends with a line on stderr that says where they were registered. `--jvm -Dapksim.systemLimits=report` prints it for any number. `=strict` counts them across tests as a device would, but may also refuse a singleton that the `Application` does not hold.
- **Shards hide leaks:** each process starts at zero, so `--shards` and `--isolate` need more tests to reach a limit.
- **Turning it off:** `=test` counts each test alone, `=false` removes the limits.
- **Touch mode carries over:** touch mode belongs to the display, so a test that ends after a key (Tab, a typed character) leaves the next test's windows out of touch mode until something taps the screen, as on an emulator. The first test of a process starts in touch mode, like a freshly booted phone. Taps and keys sent through UiAutomator, `UiAutomation.injectInputEvent` or Espresso switch it for every window of the app, including dialogs and popups opened later. So does the app's own `requestInputMode(InputMode.Keyboard)`. Compose's `performTouchInput` and `performKeyInput` don't switch it, on a device either. A test that needs a known mode can set it with `Instrumentation.setInTouchMode` or `executeShellCommand("apksim touchmode on|off")`. Each `--isolate` process starts in touch mode, whatever the test before it left.

### Crash &amp; hang resilience

- **Crash recovery:** if a shared process dies mid-suite (native crash or stuck test), `instrument.py` marks the running test failed and continues the remaining tests in a fresh process.
- **Timeout watchdog (`--test-timeout SEC`):** default 900 s (`0` disables). Kills hung processes, captures a JUnit thread dump, and resumes the rest of the suite.
- **Test timeouts:** when a test's own JUnit timeout (`@Test(timeout)`, a `Timeout` rule) fires, its report names each open window's owner (which activity, dialog, popup or toast, and its state).
- **No leftovers between tests:** in a shared process (a shard or a `--group-size` group), the activities a test left open are finished and destroyed and their windows removed before the next test, as AndroidJUnitRunner does on a device. The process also keeps one `ActivityLifecycleMonitor`, as a device does, so a view or monitor a test holds on to sees later tests' activities. (`-Dapksim.finishLeftOpenActivities=false` turns both off.)

## What works

<div class="beam-security" markdown>
<div class="beam-sec-col" markdown>
<div class="sim-card-label">Supported out of the box</div>

- **Frameworks:** Compose UI (`createComposeRule`, `createAndroidComposeRule`), Espresso, `ActivityScenario`, UiAutomator, AndroidX Test rules, Hilt, a custom `AndroidJUnitRunner` (the tests get its instance from `InstrumentationRegistry`; `newApplication`, `onCreate`, `onStart` and `finish` run), and any JUnit runner in `@RunWith` (`JUnit4`, `Parameterized`, `Suite`, TestParameterInjector, a suite's own).
- **Rendering:** Offscreen GLES 2.0/3.0, EGL14, and legacy EGL10 via ANGLE/Metal (macOS, with [`apksim gles install`](installation.md#flutter-apps-on-a-mac) or the Android SDK's emulator) or Mesa (Linux).
- **Device environment:** `ANDROID_ID`, granted normal permissions, AndroidX Startup providers, validated network, test APK assets, `--start-activities`, and `UiAutomation` shell commands (`settings`, `getprop`, `logcat`, `am broadcast`).
- **Clock modes:** Robolectric-style simulated clock by default (skips idle time); pass `--realtime-clock` for UI with real-time delays or timeouts.
</div>
<div class="beam-sec-col" markdown>
<div class="sim-card-label">Good to know</div>

- **Runtime permissions** start denied, as after a plain `adb install`. Android Gradle's connected tests may install with `-g`, which grants them all: `instrument.py --grant-permissions` (`apksim --permissions grant`) does the same, so the suite takes the path it took there.
- **Match CI emulators:** pass `--timezone` and `--device tablet` after `--` to mirror your existing emulator config.
- **Mockito on the default engine:** `--mock-maker auto` (default) swaps ART mock makers (`dexmaker`/`mockito-android`) for Mockito's JVM subclass maker automatically.
- **MockK and inline mocks on the default engine:** `mockk-android`'s final-class, `mockkObject`, `mockkStatic` and `mockkConstructor` mocks, Mockito's inline mock maker, and a test's own `ByteBuddyAgent.install()` get a Java agent that apksim loads in the test process the first time one asks (under 0.1 s, once per process). Nothing to set up.
- **Mocks with `--engine art` on the development branch:** Mockito, Dexmaker and MockK use the mock makers in the test APK. Leave out `--mock-maker`. A method already running when it is mocked finishes with its original code.
- **Not supported:** multi-process tests waiting on another process, and `adb shell am instrument` of external test APKs.
</div>
</div>

## Watching a run

Test runs are headless. On a Mac, add `--window MODE` (`canvas` for the menu bar, `front`, `nofocus`, `background`, `minimized`, `hidden`) to `apksim --instrument` to watch the tests in a window titled with the running test. The window only watches: the tests see the same headless device either way, input to the window is ignored, and its frames are what the app's windows drew themselves (no view is drawn again for it), so results do not change. The window keeps the device's size.

```bash
./apksim --window nofocus --instrument app-debug-androidTest.apk app-debug.apk
```

## Failure bundles

Give `instrument.py` dedicated directories for `--bundles`, `--record-dir` and `--coverage`. Keep `--xml` and
`--test-outputs` outside them. If the runner cannot verify the previous output, it exits 2 before launching tests.
Choose a fresh directory or [reuse unchanged results from a completed run](ci-bundles.md).

Pass `--bundles out/bundles` to automatically capture a self-contained diagnostic folder (`out/bundles/<class>/<method>-<hash>/`) for every failing test — at zero cost to passing tests:

| File | What it contains |
|---|---|
| `screen.png`, `nodes.txt` | Screen capture and accessibility tree at the moment of failure |
| `failure.txt` | Stack trace, device settings, process test count, and capture point |
| `logcat.txt` | App logs scoped strictly to that test |
| `threads.txt`, `looper.txt` | All thread stacks and queued main-looper messages |
| `repro.sh` | Standalone script that reruns that single test with identical options |
| `process.txt` | Exit status and stderr tail if the process crashed |

Open `out/bundles/index.html` to browse every failure with thumbnails, or drop a zipped bundle into the [Trace Viewer](trace-viewer.md). Pass `-- --bundles-redact REGEX` to blank sensitive values from text logs before uploading CI artifacts (screenshots and `repro.sh` are not redacted).

Each run also writes `out/bundles/index.json`, keyed by test, shard (`--shard-label`) and attempt, with links to each file and a `partial` flag for a test whose process died. [CI failure dashboards](ci-bundles.md) merges the shards' indexes and has a workflow that keeps the evidence when tests fail.

## More CI tools

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Impact analysis</div>
**Affected tests**

Run only tests reachable from changed Kotlin/Java files using zero-overhead class probes (`--record-deps`, `--affected-by`).

<div class="sim-card-link" markdown>[Affected tests →](affected-tests.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Quality</div>
**Coverage &amp; flake hunter**

Export JaCoCo/LCOV/HTML coverage without rebuilding (`--coverage`), or pinpoint order vs. timing flakes (`flake-hunt.py`).

<div class="sim-card-link" markdown>[Coverage](coverage.md) · [Flake hunter](flake-hunt.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Visual testing</div>
**Screenshot goldens**

Capture deterministic golden screenshots across device, dark mode, locale, and font-scale matrices.

<div class="sim-card-link" markdown>[Screenshot tests →](screenshot-tests.md)</div>
</div>
</div>
