# Scripts, the docs folder, the documentation site and CI

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Layout notes
- Run Android builds and checks from `apksim/`. The repository entry point `bin/apksim` links to
  `apksim/apksim`. Installed releases keep their original flat layout. Git hooks, review automation,
  documentation and the website live at the repository root.
- Android workflows set the shell working directory to `apksim/`. Action inputs, cache keys, path
  filters and Git tree lookups still use repository-relative paths. For diffs across the move,
  `ci-changes.sh` and `ci-pr.py` accept both layouts. Compatibility reports use the tested commit's layout.
- On Windows with the JDK 22+ adapters, `scripts/art-check.py` runs `WindowsPdfTest` against WinRT.
  Set `APKSIM_TEST_ART_FFMPEG` to an FFmpeg executable with the libopus decoder to require
  the portable Opus path in an isolated copy of the jar. The Mac job does this when its runner has
  that decoder. `MediaCodecParityTest` also requires the portable AAC and H.264 paths when FFmpeg
  lists both AAC codecs and libx264, respectively. `MediaSamplesTest` checks codec discovery and
  `AudioMediaParityTest` runs playback and recording against the same portable jar.
- The ART job runs `scripts/art-guest-check.py --offline-child-only` after the sample suite.
  The default launch refuses child JNI. The separate run requires all eight method names to pass with
  `--translate-arm64 --no-network`. The installed release uses the same group under `--descriptors`.
- [Android parity](../device-parity.md) uses `scripts/device-parity.py` from a checkout. The OpenCalc APK
  and five steps are hash-pinned. Two fresh starts and two deliberately wrong fourth assertions are required
  on each side. A missing Android reference or an emulator without explicit opt-in leaves parity unassessed.
  `device-parity-check.py` (CI quick check) tests collection, device safeguards and offline comparison with stand-ins.
- `scripts/artemis-helper-check.py APP.apk` launches the Compose test app headless with `--adb auto`.
  The Linux app leg passes `--serial SERIAL` on the existing adb session after `adb-check.py`. A generated
  binary manifest exercises companion installation, authentication and replacement. Both runs mix
  adb typing with helper edits and check that a non-modal dialog protects the editor below it. The standalone run
  also checks password append refusal, sign-in HAR redaction against the local TLS fixture and a clear in
  the input journal. The shared serial has no fixture mapping. After the last chart snapshot and helper cleanup,
  restart the app and check for the Home counter. The next Perfetto check taps its button to capture a
  `Host.render` slice. On the chart that tap drew nothing. A stand-in fails
  cleanup commands to check the remaining restores, forward removal and shutdown of the owned child. See adb.md.
- `scripts/agent-device-check.py APP.apk` (about 20 s) runs agent-device, unmodified, against the Compose test app:
  open, snapshot, apps, fill, press, screenshot, orientation, relaunch, scroll, record and close. The image's `device` part runs it with
  `--serial` on an instance in a container, and skips it on arm64 runners, which have no adb. The release is pinned with its npm hash (`VERSION`, `INTEGRITY`): to move to a
  newer one, try it with `--agent-device FILE` first. Needs Node 22.12, the PATH's or the one in a runner's tool cache.
  ART is not in it: its adb refuses the helper agent-device installs (issue 1846).
- `scripts/check-temp-cleanup.py` (CI quick check) checks the EXIT traps in `check-train-status.sh`,
  `check-state-folders.sh`, `check-migrate-state.sh`, `check-sandbox-writes.sh`, `check-avd.sh` and
  `standby-folder-check.sh`. Keep `mktemp -d` in its own assignment under `set -e` and reject an empty
  result before `cd`. Bash can succeed at `cd ""`, making the checkout the target of `rm -rf`. The check
  copies only setup through the first trap into a disposable tree and records cleanup arguments with a
  stand-in `rm`. It stops if the first trap is missing or unrecognized. The standby check gets an empty
  APK and a stand-in launcher. Failed, empty and missing paths must stop before cleanup. A link must
  resolve to its physical directory even with a conflicting `CDPATH`. Use `cd -P` as well as `pwd -P` so a
  `..` after a link follows the same path as `mktemp`.
- `scripts/check-linux-vpn.sh` checks routing batches, validation, JDK and Conscrypt socket descriptors and, with
  TUN and NET_ADMIN, test reset. `scripts/vpn-live-check.sh` runs the VPN fixture in the Linux `device` lane,
  checking the relay's socket mark, DNS, routing, restart, warm launcher disconnect and reconnection (network.md).
  It reads each rule list and route query in full before matching. With `pipefail`, an early `grep -q` match can
  leave `ip` writing to a closed pipe and report a missing rule that was there.
- `scripts/special-access-check.py PORT` (app leg, access-fixture with `--permissions screen`) drives the two
  Settings lists and switches, declines and confirms accessibility, checks the app after Back and the size and focus
  of the PiP guide through recreation and process death, and cancels and accepts a runtime permission dialog.
  A second session in the same slot (`--restored`) checks both grants at launch.
- `python3 scripts/shared-jvm-check.py` (Mac, by hand) compares the keyboard and focus fixtures on one
  Host and on two. It builds a temporary local service plugin from `scripts/shared-jvm/` with the checkout's
  JDK and links test resources into temporary APKs with the local Android SDK's aapt2. With
  `--compose-clock COMPOSE_APK CLOCK_APK` it runs the supplied Compose sample and Clock 7.1 directly.
  On the first Home, `FixturePair` gets the guest APK from SystemLink. `AppClasses.isolated` and `LiveInstrumentation.Loader`
  load its code. `GuestPackage` parses the manifest and gives that package its own LoadedApk, Application,
  ContextImpls, AssetManager and Resources. Overriding the loader on LoadedApk covers the window's
  DecorContext too. A wrapper around the activity base alone left it using the JVM's loader. As in
  AndroidTestEnvironment, the test data directory is distinct from the two explicit protected storage
  directories. Using the credential directory as the default made preferences fail the user-unlocked check.
  ActivityController.of would attach the primary Application. Instead the plugin calls ActivityReflector
  with the guest context and Application before setup. The manifest's AppComponentFactory creates both
  the Application and the activity when present. Guest data lives in the instance's temporary folder.
  A directory reused across JVMs let Clock remember the previous run's tab. Check it starts fresh and
  let the input settle before going Home. Recheck the attach sequence and private Host stack on upgrades.
  Each Home delivers UI_HIDDEN synchronously after Host.arrange stops the current root. The plugin checks
  both roots are stopped and hidden and exchanges the sole controller on the stack with the parked one.
  For the first switch the driver sends Resume. On warm switches the plugin queues it at the front
  of the main looper. Home sets hiddenBy only after UI_HIDDEN returns, so a synchronous Resume in the
  callback would miss it. The queued operation checks the incoming root, records Host.frames and
  invokes the usual Resume control. The driver reads the marker from the new part of this JVM's log
  and waits for a later frame and the expected nodes. `--compare-switch` measures both ways on one
  Host per run, in driver, queued, queued, driver order. Outside timed switches, `memory moderate` asks
  `ContextCheck` to inspect both packages while one is stopped, including the hidden window's cached
  surface control. Each process must exit cleanly with no `VRI-cache` warnings. Only the two tested
  pairs with one activity each fit this arrangement. See [measurements and limits](../multi-app.md#two-fixtures-in-one-jvm).
- `--tiles --compose-clock COMPOSE_APK CLOCK_APK` on the same script selects `TiledDesktop`.
  It builds a third APK from `scripts/shared-jvm/notes/`. The primary activity's first resume posts
  guest setup to its decor. Each activity starts in a non-modal 395 × 680 window. Host picks the
  touched window and captures the gesture. A Window.Callback proxy lets DesktopWindow raise it
  on DOWN via Host.windowsInOrder, preserving the other two windows' relative order. Presses
  outside all three are consumed because Host otherwise falls back to the bottom window.
  The caption and resize grip draw on the decor overlay. Reserve caption space with content
  padding since DecorView rewrites margins on insets changes. Drag positions come from the frame
  at DOWN plus raw screen deltas, including UP. CANCEL restores the original frame. Updating
  Window attributes makes Android lay out the app again. Invalidate on moves too. Tile all
  restores the original columns independently of stacking order. Home stops and hides
  both guests with the primary. Restart destroys their controllers and reuses the guest Applications.
  Clock builds RemoteViews when stopped with its stopwatch running. That asks the primary Application
  for a package context, so register the guests with the package manager or Home crashes.
  GuestPackage gives each guest base context a JobScheduler namespace before attach. Otherwise
  BackgroundWork retries Clock's indexing job with the primary class loader every time it is due.
  Guest jobs remain pending. Recheck ContextImpl's service cache and the window callbacks on upgrades.
  `--window` checks the background Mac window, `--interactive` leaves it open for manual use.
  See [three live windows](../multi-app.md#three-live-windows-in-one-jvm).
- `python3 scripts/shared_jvm.py NEW_DIR --apps A.apk B.apk ...` copies two to six trusted APKs to
  fixed filenames and builds only the desktop plugin. It reuses the audit and compat manifest readers
  (including exported flags, launcher filter boundaries and required splits) and rejects duplicate
  packages before publishing the directory. TiledDesktop reads the ordered `apksim.peer.N` properties.
  GuestPackage selects an enabled, exported MAIN/LAUNCHER entry by priority, DEFAULT and manifest order.
  Keep an alias as the intent component and instantiate its target through the guest loader.
  DesktopWindow uses one or two rows, with the last row widened when needed. Tile all uses the initial
  input order, independent of subsequent focus changes. `python3 scripts/shared-jvm-check.py --apps`
  tests malformed inputs, a pair and six apps in the background shell. The alias fixture deliberately
  reuses the primary's class name and DEX, with a disabled higher-priority launcher. Add
  `--compose COMPOSE_APK` to exercise Compose as a guest in the pair. The script checks input,
  focus, Home, Recents, moving and resizing a second-row window, one JVM and exit.
- `python3 scripts/shared-jvm-check.py --stacks` compiles Steps once and uses aapt2 to link its
  manifest with three different package names. The class names and DEX are identical, as are
  request codes at the same depth. Check the exact contents of each stack, the active window,
  input through the background shell and the lifecycle phase at result delivery. Focus is
  posted, so wait for ViewRootImpl after a stop or restart. The test also finishes the primary
  root before both guests, then goes Home and returns to a guest child. See
  [shared JVM stacks](../multi-app.md#one-shared-task-in-the-mac-shell).
- `python3 scripts/shared-jvm-check.py --cross-app` compiles `scripts/shared-jvm/crossapp/`
  (`CrossApp`, `Worker`, `Forward`, `Board`, `Secret`) once and links three packages (Alpha, Beta,
  Gamma) with aapt2, then runs them in the background Mac shell. It exercises explicit and implicit
  cross-package launches across primary and guests, `getCallingPackage()` / `getCallingActivity()` /
  `getReferrer()`, post-`finish()` Parcel isolation of extras and results, a three-app nested chain,
  `FLAG_ACTIVITY_FORWARD_RESULT`, explicit and implicit non-exported refusals,
  `FLAG_ACTIVITY_NEW_TASK` / `singleTask` cross-slot raising with `onNewIntent` and empty-slot
  revival, window move/resize persistence across a child return, Back and committed predictive Back,
  Home and Recents mid-flight, `restart`, and idle footprint plus 12 timed cross-app round trips.
  `TiledDesktop` parses the primary APK alongside guests and guards `ExternalBinders.registerPackage`
  with `getPackageInfo` so `SystemLink` `<queries>` entries are not overwritten. See
  [shared task](../multi-app.md#one-shared-task-in-the-mac-shell).
- `python3 scripts/shared-jvm-check.py --ipc` compiles `scripts/shared-jvm/ipc/` (`IpcApp`) and
  links three packages (Alpha, Beta, Gamma) with aapt2, then checks in-JVM IPC and guest jobs in
  the background Mac shell: guest `ContentProvider` installation before `Application.onCreate()`,
  `EchoService` over `DesktopBinders` (distinct caller virtual UID, `clearCallingIdentity`/
  `restoreCallingIdentity`, 1,000-call microbenchmark printing idle MiB and mean µs/call,
  `FLAG_ONEWAY`, bidirectional callback `IBinder`, pipe `ParcelFileDescriptor`, `linkToDeath`),
  `PrivateService` `SecurityException`, services and activities behind normal, signature and system
  permissions (Alpha is signed with one key, Beta and Gamma with another), a custom Parcelable
  through provider `call` and an ordered broadcast's result, the owner of a binder sent in an Intent or a result, `startService`/`stopService`, `PublicProvider` and
  `PrivateProvider` (`SecurityException`, `grantUriPermission`, `revokeUriPermission`, cross-app
  Intent `FLAG_GRANT_READ_URI_PERMISSION`), broadcasts (`RECEIVER_EXPORTED` vs
  `RECEIVER_NOT_EXPORTED`, `setPackage`, manifest `<receiver>`), and guest `JobScheduler`
  (default and `sync` namespaces, which the service is told, automatic tick, `jobs` and `jobs run PKG ID`).
- `python3 scripts/shared-jvm-check.py --tasks` compiles `scripts/shared-jvm/tasks/` (`TasksApp`)
  and links two packages (Alpha, Beta), checking distinct `getTaskId()`, package-scoped
  `ActivityManager.getAppTasks()`, `documentLaunchMode` (`intoExisting` and `always`),
  `FLAG_ACTIVITY_NEW_DOCUMENT`, `FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_MULTIPLE_TASK`,
  `finishAndRemoveTask()`, distinct `android:taskAffinity`, `setExcludeFromRecents(true)`,
  `moveToFront()`, Back closing dynamic task roots, and real Mac shell per-task Recents (`tasks`,
  `recents-cards`, tap non-focused card to focus, swipe-up single task card to close only that
  task while siblings stay alive in the same JVM).
- `python3 scripts/shared-jvm-check.py --isolation` compiles `scripts/shared-jvm/isolation/`
  (`IsolationApp`) and links three packages (Alpha with `VIBRATE`, Beta, Gamma), checking
  distinct virtual UIDs in `[10000..19999]`, `getOpPackageName`, `getPackagesForUid`/
  `getNameForUid`, `checkSelfPermission`, cross-UID `checkCallingPermission`, and four Java
  crash containment scenarios in one surviving JVM (Beta main-thread crash with `DeathRecipient`
  + `onServiceDisconnected` + cross-app `startActivityForResult` cancellation + pending job
  teardown, `NEW_TASK` revival, `View.onDraw` Trap A/B sync-barrier recovery, and Gamma
  background-thread crash), a crash whose top frame is a class all three bring, a guest's `recreate()`, a start for a result and then the `finish()` by the first instance of a guest's screen that was made again twice, dark mode in every window, a device
  broadcast to receivers that are not exported (also after `restart`), an ordered broadcast through
  `goAsync()` receivers, and one Intent object started twice at a private activity,
  an aborted ordered broadcast, a zone change
  that each app's manifest receiver gets once, a guest whose launcher is a splash for a private screen, and a crash
  with library frames only.
- `python3 scripts/shared_jvm.py NEW_DIR COMPOSE_APK [CLOCK_APK]` prepares the Mac shell's explicit
  `--shared-jvm` directory from trusted local inputs. It checks the package names of the copied APKs
  with aapt2 before publishing the directory. Without Clock, the local Stopwatch activity ticks
  only while resumed and uses elapsedRealtime across Home. `scripts/shared-jvm-check.py --shell
  --compose COMPOSE_APK` builds in temporary storage, opens the dock icon in the real background shell
  and sends coordinates and text through it. The JVM port supplies windows, accessibility, raw pixels
  and restart. The latency sample waits for the shell's shown counter and the expected app nodes.
  `--tiles --compose COMPOSE_APK` runs the same APKs without the shell. See
  [shared task](../multi-app.md#one-shared-task-in-the-mac-shell).
- `python3 scripts/shell-standby-check.py APP.apk PEER.apk THIRD.apk` (Mac, by hand) opens three launchable
  fixtures in a background window with a private state folder. It checks the waiting JVMs at Home,
  after each handoff, and when a closed app reopens. Each app's PID must be one of the ready standbys.
- `scripts/headless-os.py` runs `apksim os --headless APP.apk PEER.apk [THIRD.apk]` (Mac release and Linux image).
  One asyncio loop reads SystemLink messages. It launches only the supplied paths and gives each instance
  the others' manifests with repeated `--peer`. Peers start on demand with `--no-activity`. Concurrent requests
  stagger launches until the previous child handles its first command, sends a system message or exits.
  Releasing on a system message lets an app in startup ask another for a provider. A peer with no port
  after 30 s is killed and reaped like a crashed peer. A stopped launcher in a local run cancelled one
  pending result after 30.08 s. The next launch worked and SIGTERM reaped all three JVMs in 0.40 s.
  Request tokens belong to one caller and one receiving process until a result, unbind or exit. Commands
  run in order per destination, except for provider replies on independent connections. A receiver can be
  waiting for a provider inside the preceding command. The apps exchange Binder transactions directly.
  `scripts/headless-os-routing-check.py` (quick checks) tests cancellation, lost acknowledgements, overlapping
  results, two callers using the same ID, broadcasts, cold launch order, timeouts, restarts and shutdown
  in memory. A restart invalidates the caller's routes even if its PID stays the same.
  `RemoteServices.Binding` unlinks its Binder death recipient on unbind or timeout. After six bind/unbind
  cycles the live JVM histogram showed six retained recipients before the fix and zero afterwards.
  `scripts/headless-os-check.py APP_DEBUG.apk PEER_DEBUG.apk` (by hand, the Compose app and its peer)
  checks discovery, a private bind, lazy startup, service calls and callbacks, files, provider access,
  broadcast URI grants, activity results, cancellation, peer death, a new bind and teardown. It prints
  the time from a tap to the UI reporting connection, the app's timed 10,000-call loop and memory samples.
  Append `testapks/result-fixture/result-fixture.apk` to ask a third app for a result while the first waits
  for the second. The check kills that third child and verifies the outer answer and binding survive.
  See [two apps](../multi-app.md#two-app-measurements) and [three apps](../multi-app.md#three-app-measurements).
  `crossapp-check.py` also starts a peer with `--no-activity` after a launch that populated its class hints.
  HotSpot's class-load log must show its MainActivity only after `system activate`, with the binding intact.
- `scripts/art-os-check.py` (by hand, both engines built and the Android SDK installed) builds
  the three CrossApp fixtures in a directory with spaces. Checks headless lazy startup, separate
  PIDs, nested results and extras, implicit launch, peer death, package visibility, a visible peer's flags on ART and its signature, a cold broadcast
  and activation in place. On a Mac it attaches the shell's IOSurface client to the first and
  third apps (`surfacewatch-check --still`). It opens no window.
- `scripts/build-art.sh` compiles the optional DEX engine from `art/src`, `Axml` and `DexFile`, separately
  from the runtime build. Both builds give javac `@art/src/runtime-sources.args` for the classes shared with the default engine,
  so a new dependency such as the frame stream or audio tap reaches Windows too. PowerShell passes the ART sources in a second file of relative paths
  so a deep checkout stays under the Windows command line limit. `scripts/art-jdk.sh` selects a JDK for Bash and the Unix checks in
  `scripts/art_jdk.py`. An explicit `APKSIM_JDK` wins. Otherwise prefer a compiler with the stable foreign
  API for SQLite. The Python launcher checks can use Windows PowerShell or pwsh on Windows.
  Outside `dev/` and jar metadata, only the XML adapters built from `art/src/org/apache/harmony/xml/`
  and their nested classes are allowed. Android exposes their names through the JAXP factories.
  `scripts/art-check.py` checks that jar, runs the instruction, framework, asset and
  guest file, worker, graphics and optional SQLite and Compose tests, then uses real APKs for control, authentication, screenshots, locale and failure cases.
  `testapks/platform-fixture` prints what platform classes answer (`expected.txt`) and the calls on its fragments (`parts.txt`, the
  default engine's log). `scripts/art-cycle-check.py` sends its `Cycle` activity home and back, ends its process and answers it, and swipes back in `Swipe`.
  `scripts/art-processes-check.py watchdog` builds the slow child fixture with SDK 36 and checks ANR ownership.
  On a Mac with `libartmetal.dylib`, `art-check.py` runs `GpuTest` and `GlesTest` against the software renderer, and `GlesTest open`,
  `surface` and `lost`, each a way back to software in a process of its own (without ANGLE's libraries GlesTest checks little and says so).
  By hand: `GpuBench` and `GlesBench` (frame times in software and on the GPU), and `scripts/art-vulkan-probe.sh` (rendering.md "Vulkan for the ART engine").
  `scripts/art-processes-check.py [quick]` checks `--processes declared` on ART (app-processes.md). `art-check.py` runs it on Unix with SQLite (JDK 22+).
  `art-check.py` also runs `testapks/manifest-fixture` and `result-fixture` against what a device logs.
  `cjk-signs-font.py` rebuilds ART's `NotoSansCJK-Signs.ttf` (card suits, sun, telephone and others that a phone takes from its Chinese font) with fontTools.
  With the sample's ARM64 EGL fixture and SQLite, `art-check.py` also checks the four quadrants of
  NativeSurfaceActivity's software TextureView. The separate native EGL producer uses the software display.
  When the probe app is built (`./gradlew :probe:assembleDebug` in testapks/composeapp), `art-check.py` compares its answers with
  `device-probe-api37.tsv`, but for the lines of `device-probe-art-known.tsv`; without it the step says SKIPPED.
  The quick checks run both scripts. `--compare N` adds N pairs of alternating cold headless launches per APK,
  after one unmeasured launch of each. It uses the hold time and judge from startup-gate.py and fails when
  the interpreter's median exceeds footprint-gate.json's idle allowance, including inconclusive increases.
  This local comparison needs both engines. `scripts/bench.py --engine art --headless` measures cold and warm launches
  (launch.md "ART standbys"), and `scripts/art-window-standby-check.py` those with a window, under Xvfb (by hand, `--docker` on a Mac). `scripts/bench.py --engine art --cold --mem` needs only the
  standalone build and starts the JAR directly on Windows. `--min-saving PERCENT` sets an additional minimum RSS reduction per screen.
  `--cycles` and `--compose-cycles` check recreation, navigation and Compose interactions. They fail
  on more than 32 MiB of idle growth after cooldown. See docs/art.md for the paired measurements.
- `scripts/art-frame-bench.py` measures what a frame of a scrolling app costs the main thread, by CPU time and by instructions (Mac),
  for one build or several in turn (`--jar JAR[,JVMOPTION...]`). It runs `art/bench/dev/apksim/art/FrameBench.java` in the engine's
  package, with a clock it steps itself (JDK 22+; by hand).
- `scripts/art-bench.py` measures the DEX engine: instructions per second on `testapks/vm-fixture`'s loops and time and
  instructions to an APK's first frame, alternating between builds given with `--jar`. The loops check their results.
  `testapks/vm-fixture/build.sh` rebuilds the fixture's DEX files and `expected.txt`, which is what a JVM prints for
  the same source. `VmTest` compares the engine with it interpreted, compiled and mixed.
- `scripts/art-arm64-check.py` verifies an ARM64-only APK through either launcher. On Linux x86-64,
  `--compare 3` compares identical DEX and libraries rebuilt for x86-64 with the default runtime.
  `--cycles 500` checks JNI call counts, guest memory and idle RSS. On an Apple silicon Mac it repeats the run with the
  libraries on the processor (`arm64Native=1`, no interpreted instruction), then checks that `--no-network` without
  `--translate-arm64` is refused and that a jar without `runtime/libartelf.dylib` beside it interprets. The Windows workflow runs 500 cycles,
  the issue checks and the tracked APK corpus on both JDKs. It pins the Python checks to the JDK that built the jar.
  `scripts/art-arm64-apks.py --fetch` is a separate trusted APK check. It downloads pinned GitHub
  releases to work/arm-corpus and verifies their hashes before running. With `--require-start`, a
  single-color screenshot fails even when the VM reports a frame. See docs/art-jni.md.
- `scripts/art-issues.py` launches the same reduced issue cases headlessly on either engine.
  `--case Guard` selects the bounded self-post check for #1455. `--native` on Linux builds a temporary
  copy of issues-fixture.apk with a parent ELF library and a dependency exporting the JNI methods.
  `--arm64` uses Zig 0.13 on Linux to cross-compile those libraries with target headers and
  no host libc, forces ARM64 interpretation and checks the native call counter.
  The checked-in APK contains no native code. `testapks/issues-fixture/build.sh` rebuilds it
  with SDK 36. The regular interpreter check also runs its four managed activities in FrameworkTest.
  `scripts/focus-check.py --engine art` repeats the existing phone and TV focus check on the interpreter.
- `scripts/art-corpus.py` runs tracked fixtures or local trusted APKs in fresh interpreter processes with `--no-native`,
  including the Phoenix helper. `--trusted-arm64` replaces it with `--translate-arm64` for the three native fixtures and
  the sample native surface only. `native_drivers` in `art-check.py` checks these arguments and the standby names in `bench.py`.
  `--pinned` selects named builds using `corpus.py`’s verified fetcher and cache.
  `--sample-activities` enumerates the binary manifest in the built APK. `--rounds N` flags inconsistent
  outcomes. `--jobs N` bounds simultaneous JVMs. `--require-all` also fails on known unsupported inputs and guest exceptions.
- `scripts/art-ready.py` is the readiness gate of the interpreter (docs/art-ready.md): each app of a set must draw what the
  default engine draws (`nodes` labels against a recording, and a picture with something on it), react to its script,
  survive two recreations and log nothing it lacks. `--record-reference` records the default engine on a Mac with its
  state in `work/ready-home`. The launcher protects `work/art-*` from writes, so using that prefix
  for reference state prevents the default engine from announcing its control port. Resolve pinned
  APK paths before launch because the asset loader rejects parent components. On macOS `--art-install DIR` runs the packaged ART launcher with
  fresh state and uses its writable `screenshots/` directory for control output. `--engine default` judges that engine by its own recording, which finds a script that
  does not repeat. `scripts/art-ready-check.py` tests it against a stand-in engine that is blank, dead, stuck, logs a
  missing call and so on (in the Windows workflow, about a minute). `scripts/art-ready-dev.json` is the public set.
  The thresholds were set from 39 recorded apps: least ink 1.2%, least detail 0.9%, two different apps at most 0.58
  `alike`. Not checked: colours, fonts, icons and positions.
- `scripts/art-jni-check.py` builds a JNI library for the host and runs `NativeTest` with `-Xcheck:jni`.
  On Linux `scripts/build-art-elf.sh` adds an optional bridge (native.md). With a trusted ComposeApp debug
  APK, `scripts/art-jni-check.py --compose` checks the original Android libraries against the checked-in copies
  and exercises them in place. Passed on Linux x86-64 with JDK 17 and 24, including file descriptors,
  registration overrides after a dependency load, JNI callbacks into Kotlin and repeated late registration.
  See docs/art-jni.md for limits.
- [Smoke tests](../smoke.md) use `scripts/smoke.py` and the launch, control and cleanup of `snapshot.Worker`.
  A run stages and hashes its inputs once and sets a temporary `APKSIM_HOME` for child processes. Each case
  has fresh data and its own deadline through shutdown. A frame, a PNG, a resumed activity and clean exit
  are required. An optional selector must be visible. Network access follows ordinary launches.
  `smoke-check.py` uses a stand-in to exercise unhappy paths and inspect the reports.
- [Saved layouts](../ui-inspection.md#save-an-interactive-layout) use `scripts/layout.py` from the launcher
  and from smoke. It pairs the tree and screenshot over control, checks the revision again and embeds the
  capture in `layout.html`. The generated page permits its own hashed script and style and no connections.
  `layout-check.py` tests a fake control socket and file handling. Add `--chrome PATH` for browser interaction.
- The MCP [screen read](serve-and-beam.md) has a stand-in check in `mcp-state-check.py` and a real journey in
  `mcp-check.py`. The three stand-in checks above run in `run-quick-checks.py`. They need no APK.
- `scripts/app_targets.py` holds the shared target classifier (`.apk`/`.apks`/`.xapk`/`.apkm` and split-APK folders vs
  `.ipa`/`.app`/`.app.zip` and iOS bundle directories), launcher lookup, and option tables used by both
  `scripts/appsim.py` (linked at `bin/appsim`) and `scripts/launch-both.py`. `bin/appsim` dispatches single-platform
  runs to `apksim/apksim` (`bin/apksim`) or `ipasim/ipasim` (`bin/ipasim`), routes `compat` by target type, forwards
  `both`, `mcp`, `drive` and `xctest`, and refuses mixed Android/iOS flags on a single-target launch; `scripts/appsim-cli-check.py`
  runs in `run-quick-checks.py` with no simulator or APK.
- `scripts/launch-both.py` launches an Android APK and an iOS bundle (via `ipasim/ipasim`) concurrently with
  independent control ports, optional `--metro` routing, and sibling teardown on failure or signal.
  `scripts/launch-both-check.py`, `ipasim/scripts/ios-launcher-check.py`, and `ipasim/scripts/ios-xctest-check.py`
  run in `run-quick-checks.py` with no simulator or APK. So does `ipasim/scripts/ios-parity-unit-check.py`,
  which checks the pixel and node comparisons and thresholds of `ipasim/scripts/ios-parity-check.py`.
  The live comparison needs a Mac with Xcode and the Linux runner in Docker (see `ipasim/README.md`).
- `apksim/scripts/check-root-scripts.py` (in `run-quick-checks.py`) checks git's tracked entries under repository-root
  `scripts/` against the allowlist of repository-wide tools so rebases or merges cannot leave new Android scripts at
  the root instead of `apksim/scripts/`.
- [Saved comparisons](../conformance.md#compare-saved-test-results-in-ci) use `scripts/conformance.py`
  to pair JUnit cases and produce Markdown and JSON. `--gate` requires every case to pass on both sides.
  `conformance-check.py` covers invalid, incomplete and failing reports without a device.
  See the [workflow plan](../workflow-plan.md) for what each check establishes and next steps.
- `scripts/check-activity-results.py` (the app part of ci-smoke, on the committed `testapks/result-fixture/result-fixture.apk`;
  `build.sh` there rebuilds it with Android SDK 36) checks nested result delivery, window focus (a late dialog's window
  hidden under a stopped activity), finish-time snapshots, intents used again after a start, and the calls that end several activities, in one task and in several, in a headless instance, and, not in a container, the order of another app's answer. See test-app.md, “Test APKs”.
- `scripts/critical-thunk-check.sh` (Linux, in the quick checks) calls the code that stands before a `@CriticalNative` method's function, for this architecture and, under qemu, arm64, and registers one with each allocation failing in turn (native.md).
- `scripts/aaudio-output-check.sh` (Mac, default output device) checks PCM16 and float callback output, mono and stereo
  channel masks, mute, pause, flush and restart. `scripts/aaudio-launch-check.sh` (Mac, built runtime, Android SDK 35,
  build-tools 36 and NDK r27) builds a small JNI APK and checks the SDK property, `dlopen` and `dlsym` on cold and
  warm launches with opposite `APKSIM_AAUDIO` settings in a private standby pool.
- `scripts/mixed-egl-check.sh` builds a small JNI APK that passes a Java window to a native render thread. It checks
  the pixels after a resize in a plain launch and with `--gles on`, and the stand-in with `--gles off`.
  `native-loader-check.sh` runs it on Macs with ANGLE, Android SDK 35, build-tools 36.0.0 and NDK r27 or `ANDROID_NDK_HOME`.
- `scripts/canvas-check.py APK` (Mac, `mac-native`, start with no other canvas open) starts three instances together.
  It first runs `canvas-preview-check.m` with offscreen windows on a private service. Checks portrait and landscape
  frames, skipping unchanged pictures, refusing direct requests by default, opt-in and disabled previews, malformed messages, service file recovery, Show, Hide,
  switching, Hide All, Close, session names and models from made-up Claude Code and Codex files, and teardown. With
  `--menu` it hosts the real menu for one APK launch from a made-up agent session, whose row it reads and closes. The APK runs check one menu, launch labels, offscreen `wshot`, a parked camera permission sheet and its indicator through
  host death and re-election, dismissal, a parked process restart and standalone and headless opt-outs.
- `scripts/window-input-check.py [APK]` (Mac, opens a background window; not in CI) sends the window 500 mouse events a
  second from an agent in the instance's JVM (`window-input-check.m`), so the pointer and the focus stay where they are.
  A drag's and a wheel's content must stop with the last event, two-finger moves must merge, and a drag let go at speed
  must fling on, also when the app stalls as the button goes up. Then what a recording holds: no touch for a click on the
  software keyboard, the distance between two taps in a stall, the DOWN after a checkpoint, and a flick's time; and a replay
  of the flick must end where it did.
- `scripts/check-adb-push.sh` (CI quick check) runs `AdbPushCheck.java` on in-memory sync streams. It checks an
  unrelated sibling, interrupted and malformed packets, failed rename, retry and overlapping pushes (adb.md).
- `scripts/check-adb-grep.sh` (CI quick check) runs `AdbGrepCheck.java` on the default engine's `grep` and `logcat -e`: what ends
  one whose pattern does not end in time, with one long line and with a million short ones, and that a slow reader does
  not end a `logcat -e` (adb.md "Patterns from outside").
- `scripts/check-handoff-restore.sh` (CI quick check, `HandoffRestoreCheck`) runs serve's WebSocket admission in memory
  with a synthetic local APK and cached URL. It checks failed unpack, busy starts, retry, one-use restore and cleanup.
  `node scripts/handoff-retry-check.cjs` (CI quick check) runs the page's fallback handlers with simulated sockets
  and time. A busy refusal offers a retry until expiry. Admission, cancellation and a different app drop the offer.
- `scripts/check-replay-art.sh` (CI quick check, `ReplayArtCheck`) has `ReplayPlan` unpack and `Replay` load a flight recording
  with the journal ART writes, and the same one as the default runtime writes it: the events, places, fingers and times must
  be those recorded, also up to a cutoff. It plays nothing.
- `scripts/check-beam-restart-recordings.sh` (CI quick check, `BeamRestartRecordingsCheck`) drives a beam `Session`
  against a fake instance process in temp directories to verify undownloaded recordings survive app restarts before
  `beamCaches()` discards the old PID tree, symlinks are refused, and concurrent `copyOut` callers coordinate safely.
- `scripts/check-host-links.sh` (CI quick check, `HostLinksCheck`) runs `HostLinks` on a plain JVM with a counter for the
  time, as an ordinary instance and as a beamed one: which links are told, wait or are dropped, for how long, and what
  the log says of each (never a path or a query). Also that Beam asks for no share menu or sign-in session (issue 1640).
- `scripts/check-window-times.sh` (CI, `run-quick-checks.py`) checks the times those touches get (`WindowTimes`) on a
  simulated clock, with random gestures and stalls.
- `scripts/`: `setup.sh` (one-time; fetches Temurin 24 with `fetch-jdk.sh` and the released test app with
  `fetch-testapp.sh` when there is no JDK 24 or Android SDK; retries Gradle `deps` on HTTP 429 after
  20 and 60 seconds, as hosted Mac runners can hit Maven Central’s rate limit), `jdk.sh` (sourced: finds the JDK 24 every build script
  uses; `build.sh` records it in `work/jdk.path` for the launcher), `build.sh` (Java → `work/apksim.jar`), `build-native.sh` (rebuilds only stale Mac native targets and multi-file `.o` units in parallel under a `work/native-build/lock` `flock`, tracking sources, `-MD -MF` transitive headers with mid-compile edit detection, compiler binary/version, macOS SDK path/version, tracked env vars and exact recipes under `work/native-build/`, sweeping orphaned `.tmp.<pid>` files and publishing atomically by rename into `work/runtime/` only when every target succeeds; supports `--clean` / `FORCE=1`, `-v` / `--verbose` (`APKSIM_NATIVE_VERBOSE=1`), `-j N`, and opt-in `APKSIM_NATIVE_CC`, `APKSIM_NATIVE_CFLAGS` and `APKSIM_NATIVE_LDFLAGS`; `build-native-check.py`, a CI quick check, covers unchanged, single-source, shared/transitive header, flag/SDK/compiler/recipe, mid-compile edit race, stale temp sweep, lock serialization, missing-output, `--clean`/`FORCE=1`, atomic rename, forced failure and clean-equivalence cases with a stand-in compiler everywhere plus real `clang` and `nm -gU` checks on macOS), `train.sh` (AOT cache; `check-train-status.sh`, a quick check, has its exit statuses),
  `check-apk-training.py` (quick check, runs the per-APK builder with a stand-in launcher to check slot isolation,
  restart, cache reuse and cleanup on interrupted and overlapping runs),
  `bench.py` (launch times, cold and warm; `--mem` adds footprints; `--load cores,2x` adds launches beside that many spinning processes, interleaved with quiet ones; `--headless`; in the Linux image `--cold` only, mounted at `/opt/apksim/scripts`), `compare.py` (`compare.py RUNS APK... [--cold] [--hold SEC] [--no-android-cli]`: the same APK headless on apksim and, when the user's own Android CLI is installed (`ANDROID_CLI_APKSIM=1 android apksim -- APK --headless --instance NAME`; flags and log lines taken from its own `help` output and log, checked against droidsim 0.1.0; a different build may change them), interleaved with the order alternating each run, after one unmeasured launch per tool; wall time from starting the launcher to each tool's own first-frame log line, read on this script's clock, and footprint `--hold` seconds (default 10) after it, with apksim's standby beside an instance; prints the load average and warns when the machine is busy. The Android CLI leg is skipped, apksim measured alone, when `android` is missing, has no `apksim` command or asks for input (its first-run download is never accepted for the user). Needs the Mac, not run in CI, run by hand before a release note quotes a comparison. The Android SDK License Agreement (https://developer.android.com/studio/terms, read 2026-12-16) has no benchmark, results-disclosure or confidentiality clause, so the README quotes this script's numbers; rerun it on a quiet machine before changing them), `beam-bench.py` (beamed sessions through an agent of its own, in a temporary state folder with a clone of the startup cache (or `--state`; it stops when the launcher would not use that cache, unless `--no-startup-cache`), as a trusted page: page start to first frame for a build the agent never saw, the same build again, and a second build of the same app with the same DEX files (`--mode new|same|sibling`); with the instance's own counts of classes translated ahead and saved; by hand), `startup-gate.py` (CI's startup-time gate: this build against an anchor
  release, interleaved; with `--config scripts/footprint-gate.json` the idle-footprint gate against another;
  docs/startup-gate.md), `test-cpu-gate.py` (CPU-seconds of a slice of the test app's suite, this build against an
  anchor release in turns: one process, isolated processes, a first run on an empty class cache; folders or `image:NAME`;
  on a Mac that counts them it judges instructions retired, which vary by 1-4% where CPU-seconds vary by 8-11%;
  docs/test-cpu-gate.md), `drive.py` (control channel client), `ctl.py` (find and drive running instances, app
  data), `fleet.py` (N headless instances driven through one script at once: results, readiness, memory; see
  docs/parallel.md), `throughput.py` (tests a minute, CPU-seconds a test, cores busy and peak memory of instrument.py
  over a grid of workers, shards, isolation and groups (a number, `-auto` or several sizes), arms interleaved as in `bench.py`; usable
  cores and memory from the affinity and the cgroup; `--wrap CMD` puts each run under a lock and starts the clock inside
  it, `--max-others CORES` leaves out runs beside a busy neighbour, `--table FILE...` pools `--json` files; tests that passed only when `--retry-isolated` ran them
  again are counted apart (`apksim.retried` in the XML). The JSON stores `outcomes_sha256` over sorted (class, method,
  outcome) triples including repeats. Only complete, successful runs matching the first arm without retries can win.
  A missing digest (older JSON) leaves the table readable but the arm out of the recommendations. A run of no
  tests exits 1, and a signal ends the run with its processes; shipped beside `instrument.py` on Mac and in the Linux
  image; `throughput-check.py` in CI's quick checks runs it and the real
  `instrument.py` against a stand-in apksim, and `.github/workflows/throughput.yml` on GitHub's runners, by hand; docs/parallel.md "Measuring a machine").
  `docs/ci-quickstart.md` links the app-side `docs/skills/apksim-ci/SKILL.md`, both example workflows, and the
  framework/platform onboarding guides under `docs/recipes/` (`README.md`, `compose.md`, `flutter.md`,
  `react-native.md`, `github-actions.md`, `gitlab-ci.md`, `circleci.md`, `other-ci.md`). Its nav
  entry puts it in the site's generated llms.txt when the release becomes latest. `docs/examples/device-tests.yml`
  starts with one process on Linux and optionally compares worker counts after the test gate. Its verify modes
  use `throughput.py --compare-xml` to check a fresh run and three runs with remembered timings against the
  reference by suite, class, method and outcome, including repeats. The docs job runs `ci-recipes-check.py`
  on both workflows, the skill, and every `docs/recipes/*.md` file (YAML, JSON, Bash syntax, relative links,
  and the runner options).
  `docs/examples/parallel-tests.yml` shows a multi-suite job on a hosted Mac, a persistent Mac or a Linux runner
  (docs/parallel.md "Runner recipes"). The experiment and the remaining measurements are in docs/throughput-plan.md.
  `snapshot-state-check.py` (quick checks) intercepts `snapshot.py` launches with synthetic slots, sign-in
  settings, startup caches and crashes. A direct run makes a private child of STATE its workers' `APKSIM_HOME`
  and `-Dapksim.cacheRoot`. `--fresh` clears slots under that child, while `Autofill.load` still uses the
  parent. Only the framework AOT files and framework cache entries are copied in. Background training is off.
  Shot/diff staging stays in a space-free temporary folder. Workers write straight to fresh report logs, even
  on failure (#952). The driver reads the port with `pread` on that file without moving the writer's offset.
  After shutdown, ordinary failures release the private cache too. A native dump or crash recording keeps it.
  The default report and crawl.py's shared Worker still use the caller's state.
  Other scripts include `scene.py` (a scene: roles with their own APK, device and options driven step by step,
  waiting on one another, against one shared fixture; `scene-check.sh` in CI; docs/scenes.md), `snapshot.py` (ci-smoke.sh keeps the instance logs from each pass as snapshot-*.log, #952; screenshot tests: screens × device/appearance/locale/fontscale matrix against
  goldens, HTML report, `--update`; see docs/snapshots.md), `visual-diff.py` (the pull request's visual diff against the default branch: `report`, `default-branch`, `guard`;
  `report` checks for overlapping inputs and linked destinations before clearing `changes/` or writing either summary.
  `visual-diff-check.py` checks input bytes and stale picture cleanup with a stand-in run; ci.yml's `visual-diff` job, and `.github/workflows/visual-diff.yml` for the goldens guard; docs/visual-diff.md), `instrument.py` (androidTest suites, JUnit XML;
  `--apksim CMD` runs the Linux image instead; `--test-timeout SEC` kills a process stuck SEC s on one test;
  `instrument-check.py` checks how it handles a process that dies or hangs,
  against a stand-in apksim), `accounting.py` (what instrument.py says bounded a run: docs/parallel.md, "What bounded a run"),
  `suitetimes.py` (the test times a suite's runs leave for the next: docs/parallel.md, "Remembered times"),
  `suites.py` (instrument.py `--suites FILE`: several suites in one run, one budget, one summary and XML: docs/parallel.md,
  "Several suites in one run"; `suites-check.py` in CI's quick checks, against instrument-check.py's stand-in apksim),
  `workers.py` (instrument.py `--workers`: processes that stay up and take classes from one
  queue, docs/workers.md; `workers-check.py` checks them on the test app), `affected.py` (instrument.py's test-impact recording and selection and its
  time-balanced shards, see docs/affected-tests.md; `affected-check.py` checks them on the test app, with files broken
  and rebuilt, in CI by a job of its own, `affected-apks`), `capacity.py` (the machine's usable cores and memory, what `-j auto` and `--shards auto` make of them, and
  the slots runs share with `APKSIM_JOBS`; `capacity-check.py` in CI's `instrument-checks`, made-up `/proc` and `/sys` trees and real
  processes), `affected-ci.py` (a pull request's affected-tests plan from the default branch's published map:
  `meta`, `plan` and `run`, falling back to the whole suite with a reason when the map is missing, foreign or stale;
  `affected-ci-check.py` checks it on a made-up repository in CI's quick checks; docs/examples/affected-tests.yml),
  `subsystem-audit.py APK...` (which device subsystems an APK refers to, against a status table at the top of the script:
  simulated / partial / in progress / missing and the option that drives each; references come from decoding every
  method's instructions and are counted for the app's own classes, its libraries and the manifest separately; also
  manifest attributes by resource id (and activity classes), `lib/*/*.so` imports, `--json`; a no-DEX APK is read
  from its manifest and libraries only; update the table when a stand-in lands;
  `subsystem-audit-check.py` in CI's quick checks, with `testapks/subsystem-audit-fixture`'s binary manifest),
  `first-use.py` times release acquisition through an asserted keyboard fixture tap (website/docs/installation.md).
  The manual first-use workflow runs the four routes. `first-use-check.py` checks the installer and
  benchmark offline in the quick suite.
  `compat-bench.py` checks pinned APK reports against an optional baseline and times uncached scans,
  cache fills and hits. `compat.py --profile` writes stage times on stderr and `--cache DIR` opts into reuse.
  `compat.py` (apksim compat, website/docs/devices-and-launch-options.md "Check an APK before launch"):
  reuse subsystem-audit's binary manifest reader, subsystem rules and status, read DEX type and method IDs
  instead of walking instructions, decode prototypes for candidate native methods and look up exact signatures.
  `stub-census.sh --update` also writes `scripts/compat-stubs.tsv` (public Android natives returning defaults,
  generated from unshadowed and registered-unbound rows, checked alongside the census). `so-imports.py` supplies
  the loader checks (native.md). `compat-check.py` checks the packaged report on the test app including loader-
  and bitmap-fixture in ci-smoke.sh's app leg and the installed Mac release check. Also checks split hints,
  absent ABI, missing DT_NEEDED libraries, missing imports and method overloads. The `native-activity`
  finding walks enabled `<activity>` entries and enabled `<activity-alias>` entries (targetActivity resolved
  the same way, with the alias's own launcher filter) through the DEX `class_defs` superclass chain,
  resolving relative names against the package, to `android.app.NativeActivity`; every enabled one is a
  partial finding (worded as the launcher when one is), and components disabled with a literal
  `android:enabled="false"` (or a disabled application) are ignored (resource-valued flags are not
  resolved). DEX files are read in Android's numeric `classes.dex`, `classes2.dex`, ... order and the
  first definition wins; `parse_axml(ends=True)` yields end tags, so launcher wording is decided only in
  the declaring component's subtree (an alias or a `queries`/top-level tag cannot claim the launcher one).
  The Mac release check
  passes its installed launcher for the extra APK cases. On a Mac the 55 MB Home Assistant APK in corpus.json took 0.58–0.79 s
  for a scan including process startup, the 123 MB mpv APK 0.11–0.17 s (three runs each).
  `coverage-check.py` (ci-smoke's replay leg, docs/coverage.md) gives each invocation a fresh directory under OUT
  so a rerun keeps previous reports. With `--local` the image gets its mount-relative path and `instrument.py` also
  gets its host path. Only the intentional repeat of the one-process suite reuses a report directory.
  `coverage-diff.py` / `coverage-diff-check.py` (changed lines of a PR against merged coverage; CI quick check on made-up
  files; docs/coverage.md "Changed lines"),
  `native-census.py` (CI quick check: every NDK symbol has a status in `scripts/native-census.tsv`, the shims' tables and the
  generated `native/native_census.h` agree with it, and no variadic or `va_list` function is taken from macOS; `--update`,
  `--compare`; native.md "The native census"), `gen-ndk-returns.py` (makes `scripts/ndk-variadics.tsv`, `native/ndk_returns.h` and `native/gles_abi.h` from an NDK), `native-stubs-check.py` (in
  `native-loader-check.sh`, so in `mac-native`; or by hand after `build-native.sh`: what the stubs of missing imports return, how a `gl*` one calls a real GLES, and which of the host's names are bound; native.md "missing_stub"),
  `gl-cache-check.sh` (in `native-loader-check.sh`; needs Metal, no ANGLE and no app, 25 s: the shaders ANGLE compiles, kept between launches: found again, damaged, cut off and full packs, launches that save at once, the library waited for compiled first; native.md "ANGLE's shaders"),
  `native-gl-check.py [APK] [--port N] [--require]` (by hand, on a Mac with ANGLE or in the Linux image: a SurfaceHolder's canvases, a view a Canvas and native code draw in one turn, then native code's EGL window on screen, `apksim://nativegl`: pixels, pace, rotation, back and again; "skipped" without a GLES library; native.md "Native EGL"),
  `baseline-profile.py` (Baseline Profiles in ART's text form: `check` against an APK's DEX files with a DEX reader of its own, `merge`, `compare`; ships
  with the release and the image) / `baseline-profile-check.py APP [--image I]` (`--record-profile` on the test app: rules against the DEX files, where the start
  ends, the same screens with and without recording, a restart and a System.exit, files that cannot be written, bad options, and the SDK's `profgen` when it is installed; `ci-smoke.sh`'s replay leg),
  `check-claude-hooks.py` (CI quick check: which commands `.claude/hooks/guard-command.py` refuses, in a throwaway
  repository: a squash without an author email, auto-merge, `pkill` on apksim's JVMs, and discarding uncommitted work in
  the main checkout but not in a linked worktree, dropping stashes. It reads the command's text, so `sh -c '...'` or a script passes it. A
  pull request that changes only `.claude/` skips the quick checks: run it by hand),
  `check-shipped-scripts.py` (CI quick check, by reading: every script the launcher runs is in the release, and in the Linux
  image or, at each place that runs it, behind `has_script`, which refuses; the image's list is
  `docker/scripts.list`; issue 1130),
  `notices.py` (CI quick check and the `changes` job: what the packages redistribute is in `licenses/`, with its text;
  releases-and-linux.md "Notices"),
  `check-launch-options.py` (CI quick check: every option the launcher parses has a row in `launch-options.tsv`, yes /
  server-only (the server adds it itself; a page cannot name it) / `no: REASON` for serve, beam (a surface of its own:
  its few `serve.beam` branches are named in the script) and mcp, matched by line against `Catalog.LAUNCH_OPTIONS`, what Session/Serve add and
  mcp.py's list; `no: undecided` only for the cells in `launch-options-undecided.txt`: decide a new option, do not add it
  there), `check-avd.sh` (CI quick check: `scripts/avd.sh` in a scratch home with a stand-in launcher, no Studio,
  SDK or JVM: install's files, refusals and write order, the device names against `DeviceProfile.java`/`Fold.java`, Studio's
  Start flags to launcher arguments, FATAL lines, Wipe Data, uninstall's pid check; see "adb device"), `check-exit-statuses.sh` (`--timeout` 124, the ANR watchdog 11 and what must not trip it, docs/exit-statuses.md, and why a library did not load in the exit line of a later crash, which ci-smoke's app leg checks too; the
  docker part is in `ci-smoke.sh`'s exit section),
  `second-touch-check.sh` (manual, `--engine art` too: SDK 35 and build-tools 36, headless pointer order, fingers that lift in any order, ignored contacts and, on the default runtime, a touch that Home ends and a refused event that leaves no trace in a recording),
  `check-translator.sh` (runs `FrameTimerClockCheck.java` for busy and idle projections, EnumLookupCheck.java for sibling and installed enum lookup, `ProtectedFieldCacheCheck.java` for a class that reads a sibling's protected field, translated and cached as a launch does, `TimerClockCacheCheck.java` for a cached React Native timer whose renamed clock's DEX file changed, then
  translates and runs `testapks/translator-fixture`, the `monitors-*` ones again with line numbers and D8's debug one with `--coverage`'s counters, see "Instrumentation tests"),
  `native-uptime-check.sh` (manual, macOS with Android SDK 35 and build-tools 36, checks Android process
  start times against the native clock, an Application.onCreate deadline and recovery after a 750 ms main-thread stall with the switch off and on),
  `worker-timer-check.sh` (manual, Android SDK 35 and build-tools 36: starts an APK headless and checks
  worker deadlines during a normal Host turn),
  `class-cache-key-check.py` (CI quick check: the translator and the classes the class cache's key covers use nothing
  outside it that could change a translation: another apksim class unless its `ALLOWED` table says why it cannot, a
  system property `ClassCache.open` adds no suffix for, a class or resource loaded by name; and, through
  `ClassCacheKeyCheck` on the built jar, that what the key leaves out outside `dev/apksim/` are same-kind copies of
  keyed jars' classes and that the key changes with the Android jar's name and the JDK's release;
  translator-and-caches.md),
  `dex-cache-check.sh` (ci.yml's `suites` leg; `APP TEST OUT [IMAGE]`: two launches of `DexLoadingTest` tests on one
  state folder, where the second translates no class the app loads at run time and a class a hot fix replaced stays
  replaced; a run that loads no code opens no cache for it; translator-and-caches.md "Code loaded at run time"),
  `check-class-cache-hints.sh` (CI quick check, `ClassCacheHintsCheck`: which load-hint lists `AppClasses.hintsUsable`
  takes, both rules at their bounds; a cache with no list of its own borrows the newest under another key by the
  list's own time, read only, its first save writes it, and its own list wins; opening sets its folder's and its
  list's times; a save's sweep drops lists unused for 14 days, links a day-old key folder's younger lists into the
  current one, keeping their time and never over one it has, and leaves a folder used within the day; the key is
  the same from a copy of the jar in another folder or with its entries reordered and re-timed; a process whose jar
  is renamed over keeps no classes (`ClassCache.JarNote`), for a change of time or of size alone),
  `check-baseline-profile.sh [APK...]` (CI quick check; the `minified` leg runs its other half, on the minified test app: `BaselineProfileCheck` encodes
  V010_P profiles as androidx.profileinstaller writes them and reads them back field for field, up to 255 DEX files
  and one of 65,536 methods; malformed files (other magics and versions, every cut of the file, its zlib stream and
  its body, sizes and counts past them, a body over 16 MB) must throw what `AppClasses.queueProfile` catches, in
  time, without allocating what they claim; each APK's profile must name its `classes*.dex` entries by zip CRC-32
  with indices inside their tables), `check-upload-digest.sh` (CI quick check, `CatalogDigestCheck`: `Catalog.upload`
  and its `TrailingDigest` store an upload as `uploads/<sha256>.apk` of the bytes sent, for sizes around the 256 KB
  buffers, with and without a length, in odd read sizes, with a body that pauses and a hash held behind; a wrong
  expected SHA-256 is refused with nothing stored; every failure leaves no `incoming-*.part` and no digest thread).
  Each of these three takes `--jar PATH`, for its own proof: a copy of the jar with one behaviour broken must fail
  it.
  `gpu-check.py PORT` (GPU rejection reasons and interval reset on a settled test app, ci-smoke app leg,
  or `--metal APP.apk` on a Mac for two isolated launches recording and reusing the Shader tab's pipeline, a
  `fast-drag` that must stay on the GPU, and unchanged pixels after evicting scaled bitmap copies),
  `input-order-check.py PORT [--limits]` (Back, keys and text before and after an `open` reach the screen they were sent to, Back on the root activity and in the three-button bar too, reads answered meanwhile; ci-smoke's app leg; `--limits`: the 5 s and 20 s waits instead, the first on `apksim://edittext?window=never`, which takes its window away before its first layout, on the `--sysfs` instance of the leg's shorter lane; the log line for text no window takes is in `crossapp-check.py`),
  `agent-controls-check.py PORT` (two clients, human takeover during typing, disconnect during a drag, lease takeover, cursor toggle, IME transfer to and from an editor and retention under a confirmation alert, independent event reads in ci-smoke's app leg),
  `control-echo-check.py` (CI quick check, no instance: `drive.py` and `ctl.py` against a fake control socket with a made-up string; the instance must get each command whole, and the clients print its length, not the text; control-commands.md),
  `check-control-failures.py` (CI quick check, reads the source: an `error: ` or `usage: ` answer of a control command that is not marked with `Answers.failed`; `--self-test` alone needs no source; control-commands.md),
  `service-plugin-check.sh` (Mac native CI and locally, JDK 24 after build.sh, optional ANDROID_JAR for SDK stubs):
  compile the example and a separate client, check invalid selections, bind and transact, close after a failed
  install, reset across all five manifest fixture tests, for plugins with `lasting=true` too, answer result-fixture's starts of another app's activity in a running app, in a test run and from a widget's settings, a control command over the port, from a test's shell and after `am force-stop`, system services in place of the ones there, and verify a plain launch loads no plugin classes (external-binders.md),
  `external-binders-check.sh [APK] [APKSIM_ROOT]` (runs `selftest external-binders` and `dev.apksim.ExternalBindersIsolationTest` in one JVM under `SimRunner`: lazy allocation, synthetic package merge, multi-service & rebind tokens, and instrumentation teardown isolation; in `ci-smoke.sh` app leg),
  `fused-location-pilot-check.sh [APK] [TEST_APK]` (manual source-checkout check for `--experimental-gms-location` #1011; not in `ci-smoke.sh` since the Docker image does not stage `work/experimental/`: out-of-JAR check, disabled baseline, fine/coarse-only/date-line/revoked/cleared/fresh-launch fixes, and `FusedLocationInstrumentTest` under `--instrument`),
  `permission-request-check.py PORT` (runtime permission requests of a framework Fragment and of an activity on `apksim://permissions`: noticed, asked in order, answered once, and across `recreate`, `process-death` and `restart`; ci-smoke's app leg),
  `replay-check.py --part basic` checks that typing replaces the selected range in a focused
  editor after both capture and restore, even when the app rebinds the text during resume.
  `mcp-check.py` also restores a checkpoint twice, checking saved and transient state, isolation,
  instance limits and deletion. `mcp-state-check.py` covers bundle contents and changed APKs.
  `mcp-check.py` (both MCP protocol eras, a test-app journey including a double tap and replacing a multiline note, viewport and focus checks, a stand-in that reveals a target between taps and counts settles, the agent controls across an app restart, process death with an unsaved draft and a saved back stack, errors and timeouts.
  `--bench` runs the server in process to count `Instance.cmd` calls without storing arguments.
  It measures each ComposeApp action and full screen read separately, docs/mcp.md),
  `webrtc-check.py PORT` (H.264 over a peer connection into the test app's `webrtc` module: frames decoded, the four
  colours and a moving square by pixels, then frames with a rotation, mirrored and cut to the layout in a TextureView, a
  SurfaceViewRenderer, a FrameListener's bitmap and an ImageReader, a SurfaceTexture's frames by their times, and with `--gles on`, by hand, in an encoder's Surface; ci-smoke's app leg; `--url` from a WHEP server, by hand),
  `wearable-pilot-check.sh [APK] [TEST_APK]` (manual source-checkout check for `--experimental-gms-wearable` #1026; not in `ci-smoke.sh` since the Docker image does not stage `work/experimental/`: out-of-JAR check, disabled baseline, unpaired error, 3-node targeted routing + `/sync today` path round-trip + broker-quit cleanup + socket rebind, two simultaneous parallel pairs, fresh launch, `WearableInstrumentTest` under `--instrument`, `PairedTest`, a watch run against a phone instance, and two connections with one node id, by `wearable-duplicate-node.py`),
  `frame-order-check.sh PORT [DIR]` (a frame's drawing comes before the messages it posted, and once, on `apksim://frame-order`, frame commit callbacks run once per registration, and a view or a Compose layer such a message moves is in every frame; ci-smoke's app leg),
  `flutter-engine-strings.py VERSION|FILE...` (whether a Flutter version's debug engine has the strings the loader changes for Dart's JIT, native.md "Flutter": downloads the engine, 12 to 190 MB; by hand, for a new Flutter release),
  `flutter-check.py [APK] [--launcher PATH] [--only CASE,...] [--list]` (Flutter apps with the APK's own engine, on `testapks/flutter-fixture`: a case per feature, each from the app's own lines, `shot`'s pixels and `nodes`; logs and pictures in `work/flutter-check`; by hand, about two minutes, on a Mac with ANGLE or in the Linux image with the checkout mounted, `--launcher /opt/apksim/apksim`, where the frame times are not judged and `text_pasted` is skipped; needs the APK from the fixture's `build.sh`; CI runs it in the image, `ci-smoke.sh`'s part `flutter`, "Flutter in CI" below),
  `flutter-run-check.py [APP.apk] [--out DIR]` (`flutter run` twice and `flutter attach` with the pinned SDK on the Flutter fixture: reload keeps the count, restart does not, by pixels; Mac, by hand, about two minutes).
  Each run prints and keeps its own `work/flutter-run-check/run-*` directory. An explicit DIR must be new or empty,
  outside the fixture and free of symlinks along its path. The check never clears earlier runs. It refuses links
  in the files it copies from the fixture. `flutter-run-output-check.py` exercises output handling with a fake
  build failure (CI quick check, no SDK or simulator).
  `test-window-check.py` (Mac, by hand: `--window` with `--instrument` shows each test's screen, issue 881), `maestro.py`, `maestro-lifecycle.yaml`, `maestro-text.yaml`, `maestro-link.yaml`, `maestro-launch.yaml`, `maestro-screenshot.yaml` (with `maestro-screenshot-check.py`, by hand), `maestro-toast.yaml` (with `maestro-toast-check.py`, by hand: a shown toast reaches the UiAutomation listener, as Maestro's `assertVisible` on its text needs; CI: the `ci-smoke.sh` app leg's `screenreader on` / `toast` step), `maestro-restart.yaml` (with `maestro-restart-check.py`, by hand: an app that restarts its own process with an alarm and exits, and the flow goes on against the new process; `maestro-restart-check.py --engine art APK` also runs `maestro-restart-tap.yaml` for an exit in a tap and the keyboard after relaunch; `maestro-link-check.py` covers the proxy's side in CI) and `maestro-containers.yaml` (with `maestro-containers-check.py`, by hand: layouts with `importantForAccessibility=no` stay visible to Maestro) and `maestro-check.yaml` (local Maestro lifecycle, typing, links after stopApp, one activity after launchApp, screenshots and direct adb tests, see adb.md), `maestro-link-check.py` (CI quick check: how maestro.py starts the app, and maestro.py with the app stopped, against a stand-in worker, no Maestro or adb), `maestro-lazy-launch-check.py` (with `maestro-lazy-launch.yaml`, `-link.yaml`, `-nolaunch.yaml`, `-gesture.yaml` and `-spinner.yaml`, and `maestro-restart.yaml`, by hand: a first frame once, the launcher activity not over an `openLink`, an app found by a flow that begins with a gesture, a spinner on the first screen at a launch, a link after `stopApp` and a restart), `check-maestro-driver.sh` (CI quick check: `MaestroDriver` binds the drivers of Maestro 2.13.0 and 2.14.0 on its own port and refuses unknown ones, no Maestro), `maestro-launcher-check.py` (CI quick check: the arguments `apksim maestro` passes, `--startup-cache` only with the install's own AOT cache, against a fake python3), `maestro-classes-check.py` (CI quick check: a maestro run leaves the launcher's cache/classes unchanged, keeps its APK's own folder between runs and gives another APK none of its packs, against a stand-in launcher, with the split-folder, unwritable-state and 14-day pruning cases; `check-class-cache-hints.sh` (CI quick check) has the launcher's `-D` options with a fake JVM, `ClassCacheMaestroCheck`'s folders, and `ClassCacheSeedCheck` (a seed read by a real ClassCache changes no file or time, and a SIGTERM stop saves); `check-sandbox-writes.sh` has the sandbox's side, on a Mac), `adb-check.py` (the adb device as a tool's on-device server uses it, and `logcat -v long -v epoch` and `-B` as Android Studio and liblog read them, see "adb device"; `--update APK UISERVER_APK [SERIAL]`: `adb install` of another build of the running app, in ci-smoke's app leg, and without SERIAL, by hand, on cold, warm and `--adb emulator` launches of its own with what is refused, a build that crashes as it starts and a restart that fails), `perfetto-check.py` (Perfetto tracing: `--trace`/`--trace-samples`, control `trace start`/`stop`, `adb shell perfetto` and `atrace`, validating emitted `.perfetto-trace` protobuf packets, slices, counters and callstack samples; each trace is stopped only once `stats` counts a frame drawn during it, and must hold that frame's `Host.render`: a `tap` is answered when it is queued, and a busy computer drew its frame up to 1.7 s after a fixed wait had ended, so the trace was rightly empty; `perfetto -t` ends by the clock, so one that ended before the frame is run again for twice as long, 16 s at most; in `ci-smoke.sh` app leg), `adb-emu-check.py` (`--adb emulator`: listed as `emulator-N`, `adb emu ping|avd|status|kill`, a wrong console token refused, the exit line; Mac, by hand; issue 879), `avd-check.py` (`apksim avd`, issue 878: install's files, Android Studio's own sdklib and EmulatorCommandBuilder and adblib console run against the AVD through `avd-studio-probe.java`, Start's command lines run as Studio runs them, Stop by `adb emu kill` and by SIGTERM, a second AVD, FATAL lines, a stale lock, Studio's Wipe Data, uninstall; all in a scratch HOME and SDK clone with a private adb server, and it fails if the real SDK or `~/.android/avd` changed; Mac, by hand), `video-check.py` (recorded
  video over `--control`: selftest on the H.264 fixture clip, `apksim://video`, no HEVC decoder listed; `--hevc` for an
  image built with it: the HEVC clip and the Settings clip; CI runs it in both Linux
  images from `ci-smoke.sh`), `multiapp-check.sh` (`apksim os`: two apps from the home screen, 120 fps in the window with the other in the background, gestures (home, recents, quick switch along the bar, Back from the edges, the drawer), predictive back, three-button navigation, the notification shade and quick settings, an icon moved on home, the weather line, cached icons, an app closed and reopened, a cross-app result that stays pending across a task switch and then arrives once, a service-only peer with no frames or feed until opened, the last activity releasing the watch and a fresh frame after reattaching, a smaller Recents preview including its Screenshot budget and full size on return, fresh frames after a gesture or card switch, the same PID and binding after repeated opens, cancellation on peer exit, cold provider and broadcast without UI, quit ends every app, SIGTERM ends one still starting, an HTTP request to the control port runs nothing; Mac only, by hand; `--parse-check` runs the nodes parsers on any host and is one of CI's quick checks; docs/multi-app.md), `surfacewatch-check.sh` (the shared-surface feed through `native/surfaceclient.m` on the test app: 120 fps, release protocol, rings, late attach; Mac only, by hand; docs/shared-surfaces.md), `choreographer-check.sh` (CI's quick checks: `native/alooper.c` compiled as it is, with a simulated clock and a stand-in for its Java side (`choreographer-check.c`): the vsyncs a native thread's AChoreographer runs at on 60 to 240 Hz displays and under a cap, and that such a thread is attached to the JVM once), `native-pace-check.py [APK] [--port N] [--case NAME]...` (by hand, on a Mac, about 40 s, `apksim://nativepace`: descriptor callbacks on the main thread within 1 ms at the median, AChoreographer's interval and frame age there and on a thread of native code's own, 120 Hz reported, `--max-fps 60`, a viewer's display of 60 and 240 Hz, the screen left before its checks began, frames that throw under `-Dapksim.crashes=log`, an unbuffered touch request that outlived its gesture; not in `mac-native`, whose shared runner its limits are too tight for: kept to the efficiency cores it failed four checks, its callbacks 157 ms apart, so nothing in CI covers these; native.md `alooper.c`), `swipe-check.py` (a timed swipe flings, a held press does not scroll; `ci-smoke.sh`), `ui-inspect-check.py` (the `ui` inspection on `apksim://inspect`: tree, provenance, ids, `since`, hit test, details, names, recomposition counts, attributes; `--minified` on the R8 build type, where Compose is read from accessibility; `ci-smoke.sh`, both, and the minified leg also checks that the build's baseline profile is found, parsed and matched to its DEX file at its first launch), `timer-check.py` (app timers
  against real time and onUserInteraction per input path, on the test app's `apksim://timer`; `--looper-only`, in CI smoke: a HandlerThread's timers on a still screen, and with `--hold-loop DEBUG_PORT` its messages to the main thread with the loop held where it decides to sleep on, `jdi/HoldLoop.java`), `idle-zoo-check.py` (`settle` against each source of "the app still has work" on `apksim://idle-zoo`, alone and in combinations, known failures in `idle-zoo-known.txt`; also against `--max-fps 10` with `--tag maxfps10`; by hand, not in CI), `bundle-index-check.py` (the bundle index and its merge, no apksim; CI quick check), `bundle-check.py` (failure
  bundles, see "Instrumentation tests"), `observer-gate.py` (a suite run plain and with every observer on, bundles
  of all tests, movies, the flight recorder's net and db channels and coverage, compared test by test: same tests, same
  outcomes, observed wall time within a factor (3); `--compare` runs the comparison on two XMLs; `--window MODE` adds the test-run window (issue 881) to the observed run; CI's `options` leg runs it alone on a
  subset: the UI-heavy classes and the FailureBundle* ones, run with `-e failOnPurpose true`; the whole test app's suite
  is 488 tests, 64 s plain on the Mac, and passes the gate),
  `beam-forget-check.py` (CI quick check, synthetic saves and builds in a temporary home, no agent or app:
  filtered `forget --all --builds`, open saves, the agent lock and `beam sweep`),
  `beam-check.py` (`apksim beam` and
  `serve --allow-beam` started and driven as a page would, docs/beam.md; `beam-exec-probe.java` is its probe of what a
  beamed app can start on the Mac, run by the launcher in the app's own sandbox profile), `beam-parity.py` (the app in its window
  against the same app beamed into Chrome, same input: new frames per display refresh, fps, CPU, latency),
  `beam-retention-check.py` (CI quick check, synthetic saves, builds and caches in a temporary home, no agent or
  app. Checks incomplete scans, expiry and cleanup after repair),
  `beam-attach-page-check.py` (a session moved to apksim's window and back into a tab by the page, in headless Chrome:
  offered on a new visit instead of a second start, the same process, Stop on one the window has; the protocol is
  `beam-check.py --only attach`. The check keeps the loopback permission separate from its temporary home so cleanup
  cannot mistake `prompt` for a folder in the working directory),
  `beam-page-check.py` (the page's start on this Mac in Chrome: Stop while the agent has not answered, a full agent's
  fallback to the server), `beam-size-check.py` (Fill mode and the simulator window as two views of one display, in
  Chrome), `beam-move-check.py` (a running session moved between the server and this Mac with no blank frame, and
  with its data, in Chrome), `beam-onboard-check.py` (`serve --offer-install`: the page's "Run it on your Mac" card
  drawn only when it should be (not in a browser without the loopback permission either), nothing the page hides
  drawn, `?install=0` and the server's default turning it off, no request to the agent's port
  before a click, and Continue waiting for an agent started meanwhile and moving the session there with its data, in
  Chrome), `beam-launchd-check.py` (the launchd agent's jobs and its socket-activated start and idle exit, with a
  stand-in for launchd; `--real` installs a test LaunchAgent), `beam-version-check.py` (a page switching the version,
  issue 768: upgrade, downgrade, refusals, busy, failed downloads, in a HOME of its own with stand-ins for launchd,
  `osascript` and GitHub; with an APK also switches before and after running sessions and their saves, with `--page` the
  built-in page's button in Chrome; run by hand on a Mac, CI has only `check-use.sh`),
  `render-cask.py` (renders `apksim`, `appsim`, and `ipasim` Homebrew casks from `packaging/homebrew/apksim.rb`) and
  `check-homebrew-cask.py` (quick check verifying all three rendered casks, `conflicts_with`, binary targets, and Ruby syntax),
  `gles.sh` (`apksim gles`: ANGLE from Google, native.md "Native EGL"), `gles-pin.py URL` (by hand: the lines it pins an emulator package with), `gles-check.py` (quick checks: the installer against a server of its own, the licence question in a terminal, damaged and refused
  downloads, the search compared with `Gl.libraryDir`; `--launch FLUTTER.apk DIR` by hand on a Mac: what a Flutter app and a native crash (`gaps-fixture`) say without a library, and that Flutter draws with an installed one cold, warm and beamed. The warm case needs normal memory pressure, as standbys quit above it: before it looked for the launcher's `cold launch:` line, it passed without one),
  `check-launch-config.sh` (the launcher's saved-options loader and `launch-config.sh`; `finder.sh` is Mac-only),
  `runner-hook-check.py` (CI quick check: the self-hosted runners' job-started hook, `runner-job-started.sh`, on 73 made-up events, forks, `main` and
  other jobs among them; a refusal must kill the process that stands for the runner's worker; about 5 s),
  `check-gnu-tools.sh` (CI quick check, issue 1113: GNU's tools ahead of macOS's in PATH, as with Homebrew coreutils'
  `gnubin`. Fails on a BSD-only call through PATH in any script, workflow or runtime class (`stat -f`, `cp -c`, `date -r`,
  `base64 -D`, `mktemp -t NAME`, `sed -i ''`...: name the system's tool, `/usr/bin/stat`, or use a form both take; by
  pattern, so not a command put together from variables), and runs the launcher's `apk_cds_info` with GNU-style
  stand-ins and with a `stat` that answers something else or a line too many. A pattern needs a line in the script's own
  list of BSD-only calls, or the check fails. `--shims DIR` writes the stand-ins, with which release.yml's
  package job trains the installed release and looks for a per-APK cache with a numeric name),
  `check-state-folders.sh` (CI quick check: where an installed release keeps its state, the one-time move out of `~/.apksim` that leaves droidsim's files, `APKSIM_HOME` and a checkout, on stand-in installs in a HOME of its own, a space in the Mac's path included; `--e2e APK` on a Mac also launches the APK from an installed release made of this checkout, cold and with a standby, and crashes it for the hook),
  `check-migrate-state.sh` (CI quick check: linked scratch, failed moves, partial copies, collisions and concurrent
  retries in disposable homes. A stand-in launch opens a test slot only after migration succeeds),
  `watch-round-check.py` (the device sensor loop in `ci-smoke.sh` compares default and raw watch screenshots pixel by pixel and checks identical phone PNGs),
  `skin-check.py` (`apksim skin` against a frame drawn with a known hole),
  `check-skins.sh` (CI quick check, `dev.apksim.skin.SkinsCheck`: `--force` backup/restore replacement under fault-injected moves and staged PNG/cover validation in a disposable store), `share-check.py` and `share-swarm.java` (a
  shared serve session's view-only link and many viewers at once, see "apksim serve"), `rec-check.py` (the flight recorder against the test app and the network fixture: every channel, a checkpoint read
  back, the saved bundle, a crash bundle), `crash-capture-check.py` (CI quick check in disposable JVMs, no APK or
  sockets, checks the last response in startup and running crash bundles and a standalone HAR, an earlier save
  finishing before exit 10 and the interrupt surviving in log-only mode),
  `replay-check.py` (ci-smoke replay leg, the test app with the
  fixture stopped, including comparisons at quiet and mid-touch cutoffs, a live tap after cancellation,
  the checkpoint boundary, invalid offsets, conflicting input mode and missing timestamps),
  `recording-isolation-check.py` (quick checks, stand-in launches and synthetic bundles). `rec-check.py` and
  `replay-check.py --secrets` use private `TMPDIR` and `APKSIM_HOME`, skip saved defaults and device profiles,
  and keep the caller's `HOME` for the Mac sandbox. Only `rec secrets` gets a temporary home. The three password
  recordings set `apksim.rec.seal` to the test public key through `_JAVA_OPTIONS`, which HotSpot reads after the
  launcher's options. The journal edit watches only the test's `APKSIM_HOME/replay`. Cleanup removes the temporary
  folder without asking the launcher to forget IDs. Explicit saves go under the private state for the Mac sandbox,
  then to OUT. The crash launch gets its own empty state for the default save in `screenshots/` so even a crash
  from an earlier stage of the check cannot count.
- The host's ABI in `attachBaseContext` (issue 1400): `check-device-abi.sh [APKSIM_ROOT]` (`dev.apksim.DeviceAbiCheck` in a test run and a running
  instance, alone and under `--build` and `--prop`; ci-smoke's app leg).
- System properties (issue 1627): `prop-check.py` (`--prop` and `setprop` at cold and warm launches and between the processes of a
  maestro run, without Maestro; the Mac by hand, and ci-smoke's device leg) and `maestro-prop.yaml` (with `maestro-prop-check.py`, by
  hand: `--prop` and a saved one at the first launch, a `setprop` kept by the next ones). `maestro-link-check.py` has the proxy's side.
- `takeover-check.py` (ci-smoke serve leg, token, inspector and cutoff refusals, a saved session replayed into
  Trips and a live rename in all three network modes. It runs inside the second server's container with
  `--state /opt/apksim/work` to check cleanup, an APK mismatch, refused checkpoint sizes and journal commands.
  By hand, `--chrome` checks the report and viewer, and `--short-idle` with `serve --idle 4` checks a longer
  replay and idle expiry after handoff),
  `replay-adb.py` (a flight recording replayed on a device over adb, shipped in
  releases; `replay-adb-check.py` checks the plan, consent, backup, restore and capture including cleanup
  failures with synthetic bundles and a stand-in adb, no device, CI quick checks), `device-profile-json-check.py` (JSON device profiles, the default profile, the `wear` and `auto` presets), `beam-device-check.py` (`apksim beam
  to-device` against a stand-in `adb` and a temporary state folder), `check-device-proxy.sh [APK[=yes|no]...]` (a device
  session's network inspector without a device, CI quick checks: the proxy driven by the JDK's HTTP client, the device's
  proxy setting put back on every end against `standin-adb.sh`, a stand-in `adb` with one device kept in a folder, and
  whether each APK trusts user CAs; docs/beam.md "The inspector on a device"; runs may overlap: none ends
  another's watchdog, which `check-proxy-watchdogs.sh`, a quick check too, looks at with two runs and a stand-in for a third's, issue 1177), `check-page-proxy.sh` (CI quick check, about 15 s, any
  host: `PageProxyCheck` drives `net/PageProxy`, the proxy WebView pages use, with the JDK's HTTP client and plain
  sockets against servers on this machine, in six processes: nothing on, recording and rules, replaying that recording
  with the servers gone, `--no-network`, requests read for an app that may answer them, the same with no server allowed, requests handed over without a connection (`fetched`); network.md "The page proxy"), `tabfiles-check.py` (a tab's file pushes and their
  refusals, and a recording saved and downloaded, against a running `apksim serve --allow-rec`), `kept-check.py` (kept
  sessions on a running `apksim serve --keep-max N`),
  `crawl.py` (explores an APK's screens breadth-first over the control channel: graph, replayable paths, a capture per
  screen per matrix combination, crashes, `--base` comparison of two builds, `--seed`/`--only` walks, `--record-deps` per-screen classes, sources and resources; each replay from the data the app had at its launch: an instance whose app wrote since is launched again on an emptied slot, `relaunches` in crawl.json, `--keep-app-state` for the old way; `--keep-data` with `-j N`, each instance on a clone of the prepared slot; `--autofill` signs each launch in with the app's saved sign-in and a start screen with a password field otherwise warns that the walk stays signed out (`signin` in crawl.json, which also records `timezone`: UTC); SIGTERM/SIGINT write what is known, `stopped`, exit 143; every crawl.json names `unexplored`, `partly_explored` and `cut_by`, and `--seed RUN --only-file IDS` goes on from there; docs/crawl.md; `crawl-select.py` picks the screens a PR's changed files can affect from a seed's per-screen deps (`crawl-select-check.py`; `crawl-diff-seed-check.py`: gone screens, `edge_changes` and unstable screens on a synthetic graph) and `--diff-seed SEED` walks only those, reusing the seed's other screens and writing a semantic `ui_diff` (docs/crawl.md; `--json` says why per screen (`screens`), `ignored`, `unplaced` (changed sources no screen ran), `full` (file and rule) and `diff_controls`; a constants-only file selects the screens of the files that mention its constants, a screen never explored is selected by any non-ignored change, so a baseline with one never answers `none`; a changed handler is only a `diff_controls: all` suggestion, and runtime `.txt`/`.md` content selects nothing); `crawl-check.py` checks it; a screen whose content changed when read again `--stable-ms` later, or that was reached while the app's requests failed (`network failures`), is `unstable` in crawl.json, and `--diff-seed`/`--base` list such pairs apart as `unstable`, not changed/new/gone (docs/crawl.md "Unstable screens", `apksim://unstable?mode=tick|fail`, `--no-stability-check`, `--fail-on-unstable`); a screen whose path no longer replays (live data) is `flaky` and its controls are still tried where the path leads now, docs/crawl.md "Screens whose replay is not exact", `crawl-replay-check.py` on a stand-in app; `--freeze-network` (one shared `OUT/network.har` via `--network-unmatched fetch:FILE`, clock pinned to start, `crawl-freeze-check.py`) and `--deterministic` (stop walking past routes that do not replay); screen ids ignore label length changes (`crawl-ids-check.py`); plain walks (no `--base`/`--sweep`) run on the GPU with `--max-fps 30 --audio off --anim-scale 0`, `-Dapksim.lazyRaster=true`, `-Dapksim.fastTransitions=true`, combined `ui-tree`, in-process `wait-tree`, `fast-drag`, `Settle.check` tree-quiet fast-exit, shared standby pool (`APKSIM_STANDBY_POOL=2`, 400 ms stagger), capped crawl JVM memory (`APKSIM_CRAWL_MEM=1`, `-Xms128m -Xmx512m`), async worker retirement on per-generation slots, WAL-incremental SQLite hashing, navigation-constant learning, screen-variant / sibling-template deduplication (`--no-dedup-variants`, `variant_aliases`, multi-window overlay guard, `--diff-seed` carried-destination protection), action-level work stealing, in-place / warm-`restart` reuse, and inline capture of the default combination: a ~169-screen app with `-j 6` and light captures, 8,762 s → 966 s, issue 623),
  `crawl-check.py` check 12 prepares a slot in a new temporary `APKSIM_HOME` and gives that folder to the
  two-worker walk. With standbys off, the launcher's PID names the scratch folder with `control.port`.
  The same connection must answer `ping` and identify the PID and slot in `stats` before it gets input or
  `quit`. The check compares the Slot screen's startup text and picture, the prepared files and this run's
  worker logs. `KeepRun` starts each child in a new session. `waitid(WNOWAIT)` reserves its PID until
  `ps` shows the leader and no live group members, including after TERM and KILL. If shutdown cannot be
  confirmed, the check fails and keeps the folder. On failure it saves exit codes and up to 20 known
  progress or error markers per child from the last 16 KiB of output in a new private temporary file.
  `crawl-driver-check.py` covers this local check with fake children and control replies in CI, including
  surviving workers, interruptions and permission failures. Docker and walk-only runs skip check 12.
  `crawl.py`'s `sqlite_tables` caches a path's result by device, inode, size, mtime and ctime of the main file,
  WAL and rollback journal. It streams SHA-256 for reuse across workers when it first sees a main file generation.
  Copies can differ on the last page alone, as can a checkpoint with no change to page one. A changed generation
  during a read discards the result and page map and retries through SQLite without caching. File metadata checks
  cannot freeze a live writer. A failed stat or ambiguous journal bypasses both caches. An empty TRUNCATE journal
  or a PERSIST journal of at least 512 bytes with all 28 header bytes zero permits path hits only, with no WAL
  alongside it. The first 12 bytes alone can still be zero during a write.
  `_sqlite_build_base` maps table and index B-tree pages to their owning tables via `sqlite_master`, including
  known bookkeeping trees such as `sqlite_sequence` whose rows are excluded. A WAL read error, page one or any
  unmapped page (including overflow) forces a full scan and cannot seed a shared base. `crawl-data-check.py`
  checks the scan counts for leftover journals and indexed and autoincrement inserts, diverging slots, a true
  copy, replacement before and during a read, stat and WAL failures and a BLOB edit before and after checkpoint.
  Checking a new clone costs a full main file read. The existing shared cache still clears in bulk over 64 entries.
  In a plain walk, `Instance.observe` confirms new destinations with `screen_sig` and the structural id even after
  a tree-quiet early exit. A visible progress bar keeps the bounded four-read loop going. For a known intermediate
  step `reach` uses `wait_waypoint(exact=True)` so a quiet loading screen does not immediately trigger the next tap.
  Patient fast replays settle after a waypoint match because the transition can still intercept input.
  Four long-lived workers timed out after 85–127 restarts in a five-worker signed-in APK walk. Isolated plain walks
  replace the process before the next replay after 64 restarts (`recycles` in `crawl.json`). Keep-state, active
  autofill, frozen network and dependency recording are excluded. `crawl-replay-check.py` covers replacement,
  a delayed list with and without host `wait-tree`, a pending transition, changing rows and a persistent spinner.
  It also checks the crash on Back seen in a worker log. A nonzero exit or crash during a speculative return
  gets a separate finding with the return step, keeping the forward edge intact.
  A second signed-in walk's failed replays had these causes, each with a case in `crawl-replay-check.py`, `crawl-ids-check.py`
  or `crawl-diff-seed-check.py`: a control-less popup counted as part of the screen (`own_windows`, `SCREEN_IDS` 3); a
  tap lost within ~150 ms of a list's rows appearing, though `settle ... tree 80` had answered (`ignored`, `tap_again`, `tap`; only the
  settle without `tree` sees the animation end); a screen found on data another replay wrote (`pristine`, stricter than
  `changed_files`, and `force_fresh`); a structure read before it was whole (`hold`, `early`); unlabeled bar buttons that
  made any two screens of an activity pass for one (`alike`); a stored path that stopped on an explored screen and had
  its transitions dropped (`reattach`, `cut_off`).
  A `--base` walk sometimes had the scrolled test-app list as a new or gone screen (#1593). Such a walk sends real-time drags,
  one move per loop turn. A stall during discovery's drag outlasted its `settle` (1.5 s, then 6 s since #1587), which answered
  `error: ...: input queued`. The tree was read anyway, so the alias was the list half way (rows cut elsewhere, another id), and
  the next replay of the same drag, seen where it ends (always the same offset: the points are fixed), matched no known screen.
  `settle_drag` waits again while the answer says "input queued", up to `DRAG_MAX_S`. `settle_step` is that wait at every place
  that scrolls. A drag given up leaves the screen `partly_explored` and `unlisted`, with a line in `incomplete`. `partly_explored` alone is
  not enough for a comparison: there the time ran out on controls that were all listed (`appmap.untried` finds those), here the list
  itself is short, and every control and route after the cut looked removed (or added, from a seed cut short), which made
  `--diff-seed` call the screen `changed`. `ui_diff`, `appmap.route_changes` and `far_screens` leave out only what the short side
  lacks; `unlisted()` in `crawl-replay-check.py` has both modes and both sides, `crawl-diff-seed-check.py` the two kinds of cut. `slow_drags` in `crawl-replay-check.py` has the case with no app. Not covered: a WebView still drawing its page
  hides "input queued" in the answer (`Host.busy`), so a drag there is waited for 6 s as before.
  In a seed diff, `explore_seeded` keeps the view from another selected path when the screen's own path
  failed or was never selected. `unread_seed` marks copied text and `unread_controls` marks missing control
  reads separately. `SeedCompare` still checks available text and pixels before reporting `unknown`.
  `crawl-diff-seed-check.py` covers both path orders and a crash between reading text and collecting controls.
  `pr-evidence.py` omits the no-change sentence for a walked unknown (`walk_comment_ok`).
  A walk with no failed control still had wrong transitions, found by trying a random sample again slowly from launch data: a tab
  that was left takes taps for 100-300 ms after it is gone from the tree (`layered`, `uncover`: a full settle, ~1 s in an app whose
  tab names pop up, so only after a move inside one activity); the replay that proves a new screen lost its own tap and
  recorded "does nothing"; the scroll that looks for more controls closed a dropdown, and the screen under it became an
  alias of the open one (`left`, `scrolled`). Together they made that app's walk about a quarter longer. `ui-tree fast` reuses `settle`'s tree for 15 ms only
  (`Host.SETTLED_TREE_NANOS`): a view made clickable draws no frame, so a tree kept until the next frame was wrong on a still screen.
  `crawl-cleanup-check.py` (synthetic slots and seeded walks) checks that `KeptSlot` reserves both directories
  exclusively and marks both under the slot lock before copying. A per-copy lock keeps the worker and cleanup
  apart within one process. A stopped copy can be swept later, even if the crawler exited during `cp`. On cleanup,
  the slot lock and marker stay until both folders are cleared. The walk keeps failed removals for another attempt
  and gives its workers a shared half second to release locks. `cleanup_marker` binds a copy to both directory
  identities. For in-place seeds it binds `.seed` to the staged `screens`, kept until `write_finished` succeeds.
  A separate seed's interrupted captures are read without moving them.
  `appmap.py` (`apksim map`, docs/app-map.md: crawl.py's `report.html`, a site folder with `embed.js`, or one file; `appmap.html` is the page, vanilla JS on a
  canvas, `appmap.woff2` its font, `appmap-font-OFL.txt` that font's licence. `map_data` turns crawl.json into one place per pair: `echoes` marks a changed screen whose differing areas lie, 85% of them, in those
  of a changed screen above it and whose words are the same (a dialog dims the edited screen behind it): only under a window smaller than the screen, or an overlay, and only
  for the screen directly behind, and no area of its own (`own_area`: a crawl lists the eight largest, so one missing from a full list may be the screen's behind it).
  `route_changes` compares two graphs, for the page (`moves_of`) and for crawl.py's `edge_changes` (`compare_edges`): every control tried has a transition, so one with none was
  not tried (`untried`) and is no difference. `far_screens` marks the new and gone screens a walk's limits may explain, and the page says so. Only PNGs inside the crawl's folder are read, and a page to share (`--site`, `--file`) has queries cut
  from links. `--site` writes over a folder only when it holds an earlier map, and removes only that map's own unused pictures. Pictures: `apksim map-images`, `serve/MapImages.java`, area-averages captures to 132 and 480 pixel JPEGs, 112 in 1.1 s; without a runtime the
  page reads the captures. The policy in the page allows its own script and style by hash, so an app's text cannot run. Layout: Flow is a tree packed from the leaves up over about 20 widths, lines
  never crossing a screen; Sheet is strips of siblings, wrapped. Galaxy (key 3, the default from 20 screens) cuts the tree in reading order,
  keeping small branches together. It assigns branches sectors, separates overlapping devices during layout and packs the clusters
  along 72 bearings. One canvas and one camera at all scales. A point becomes its picture once decoded, and a change mark travels
  to the corner. `pointAt` uses those positions. `explore` queues the branch's pictures and flies to it. The wheel and pinch keep
  the world point under the pointer. For a wide cluster, the camera lands
  on a match when filtering. The centre of even a small hub stays outside the change badge's click area.
  Galaxy uses each screen's widest capture and separates the devices by their diagonals before zooming.
  Switching displays keeps the camera in place. The inspector's Compare displays matches the appearance,
  locale and text scale when available and shows the actual captures from the chosen build. The other
  layouts are built on demand, image decoding shares six slots and only the two adjacent review stops are preloaded.
  The inspector leaves the map's geometry alone. `arrival` matches the incoming control and its
  enclosing row for captions, search and the outline. When the caption would be an English relative time or "Image",
  it takes the destination title or activity name instead. Keep the matched prefix for extracting the rest of the row
  and keep the action text for search. `tapOn` skips taps after scrolling, replay failures and mismatched captures.
  The inspector steps through the cluster in walk order or, with inline thumbnails, by greatest difference from the closest picture
  already seen (9 by 16 samples, highlighted first in Changes). The order never moves a screen on the graph. Checked zoom frame
  by frame in headless Chrome on the sample comparison and a 587-screen walk, opening all 18 clusters on the latter. A site's
  pictures are named by content, so a cached one never shows for another screen.
  `write_page` creates a random sibling with `open(..., "x")` (ordinary file permissions under the umask), closes it and
  atomically replaces the HTML. The old fixed `.part` could overwrite a file or a link's target.
  `appmap-check.py` checks both, a name collision, write and replace failures and two overlapping writers.
  Site assets are written separately. The same CI quick check has made-up crawls and headless
  Chrome: focus, history, phone, tablet and foldable pictures, a missing base capture, every control reachable
  at eight window sizes, fingers, an embedded map's scrolling and focus, the time of a frame at 600 screens
  and finding one change in 3,200 states. A stop while the page is made leaves the finished crawl.json (`write_finished`).
  The sample map on the site is `website/assets/app-map`, made by `apksim map DIR --site website/assets/app-map --no-full --title "Sample travel app"`
  from a comparison of the test app with an edit and `--matrix device=phone,pixel-10-pro-fold,galaxy-z-trifold,tablet`),
  `pr-evidence.py` (docs/bug-to-pr.md: a recorded bug to pull request evidence, shipped in releases and the image beside
  `crawl.py`: `baseline` (crawl.py `--record-deps` to `--depth`, crawl.py's `--max-depth`, going on from screens a budget
  left unexplored, counting the screens with no deps and why), `verify` (the recording replayed on a base and a new
  build side by side with `-Dapksim.networkTrace=true`: a pasteable verdict with the first divergence's label, pixels
  and region, read from the point's diff.png by crawl.py's `diff_regions`, and requests recorded against asked; exit 0
  for base matched and new diverged, or both matched with `--expect same`; a recording that ends in a crash (its manifest's `crash`) passes when the base
  crashes and the new build does not, and a base crash on any other recording is FAIL; no compared point, or a replay
  without a finished `report.json`, is no verdict, exit 2; unanswered requests are counted from the replay log's
  `network replay:` lines, and app text in the Markdown goes in code spans without query strings; the walks' `--data-slots` and `--fresh` after `--` are not given to
  a replay, which has its own slot), `diff` (`crawl-select.py --explored-only`
  by default, `--cautious` for its own default, then the `--seed --only-file --diff-seed` walk with the baseline's saved
  options), `comment` (Markdown, pictures copied under stable names, `--image-base URL`; a walk's section also names transitions added/removed/retargeted from `edge_changes`, drive.py commands that reach each new, gone or crashing screen, and an "incomplete" banner when a budget, signal or partly explored screen cut the walk, with a note on `gone` and `removed` that they may be unreached, issue 820; `unit_checks` in `pr-evidence-check.py` covers it; docs/bug-to-pr.md "Walking every pull request" has the two CI workflows) and `run` for all four;
  `--hermetic` (docs/ci-network-replay.md: unanswered requests or no network channel is INCONCLUSIVE, exit 2; a base that differs on a non-crash recording is labelled BASELINE NOT REPRODUCED; `redact` strips credentials and id-like path segments from what verify prints); `--base-option`/`--new-option` give one build its own launch options; `pr-evidence-check.py APP [OUT] [--image IMAGE]`
  checks it on the test app, the "fix" a `--feature android.hardware.bluetooth_le=false` launch whose line the Bluetooth
  screen shows, in `ci-smoke.sh`'s crawl part inside the image; a replay applies the flags a recording was made with
  over its own, so the recording is made without that flag; `pr-evidence-two-apks-check.py` (issue 1025, same lane) runs
  the offline two-APK check on `testapks/replay-fix-fixture` (`replay-fix-base.apk` vs `replay-fix-fixed.apk`, same
  throwaway signing key, distinct SHA-256), repeating `verify` twice and checking the diff region against the changed
  TextView bounds plus full `run`; `docs/skills/apksim-bug-to-pr/SKILL.md` is a Claude Code
  skill a user's repository copies),
  `playout-check.cjs` (Node, CI quick-checks job via `run-quick-checks.py`, serve.html's decoded queue under simulated network jitter,
  startup and idle feedback, a slower display, delayed stills, a hidden tab, clock changes, resizing and teardown),
  `report-isolation-check.cjs` (Node, CI quick-checks job via `run-quick-checks.py`, serve.html + report.html session switch
  isolation: canvas clearing and per-session frame ownership before screenshot capture, draft note and inspector detail reset,
  in-flight capture cancellation, and hosted vs Beam agent recording download routing),
  `shell-page-check.py` also verifies taking and releasing control in Chrome. `share-check.py` checks
  viewer refusals and `serve-check.py --rejoin-only` checks that a held session drops the old tab's claim.
  `serve-check.py` (a running `apksim serve` driven as a browser tab, see
  "apksim serve"; `check_still`: still frames, docs/serve.md "Stream"), `netem-check.py` (measures `apksim serve` VP9 and
  H.264 streams, adaptive vs pinned bitrate, across `tc netem` RTT/loss/bandwidth grids in two Docker containers on a
  bridge network, reusing `serve-check.py`'s client; by hand, not in CI; serve-and-beam.md "Internet links and warm
  standbys on Linux"), `standby-linux-bench.py` (benchmarks `apksim serve --warm-standby 1` vs `0` in Linux Docker
  images: interleaved cold vs warm first frame, standby idle RSS/PSS/cgroup memory and CPU, 2-4 concurrent sessions
  including tight cgroup memory limits, and pre-warmed cache volume mounts; by hand, not in CI), `still-frame-check.py PORT [--shots INSTANCE_DIR
  LOCAL_DIR]` (an instance's still frames: one after each settled screen, the PNG equal to `shot`, H.264 deltas after
  it, none for a stream that did not ask; ci-smoke's app part), `still-page-check.py URL [--no-shot]` (the page's
  still frames in Chrome: the canvas equal to `shot`, the H.264 page's PSNR beside it; Mac, by hand),
  `sound-check.py [LAUNCHER]` (MediaPlayer's tones in every format and SoundPool's, heard through `audiowatch`: pitch, length and level;
  media.md "Sound of MediaPlayer and SoundPool"; ci-smoke's app part), `blewatch-check.py [--engine apksim|art] [LAUNCHER]` (a program hears what an app does with BLE peripherals and
  answers for its own, and `ble-bridge.py` with a stand-in for bleak; docs/ble.md; ci-smoke's app part, the default engine), `ble-bridge.py NAME [PORT]` (a real BLE peripheral, through the computer's Bluetooth, for an app),
  `bluetooth-check.py PORT` (a serial Bluetooth device played by a program, for the test app; docs/bluetooth.md; ci-smoke's app part),
  `mic-check.py [--engine apksim|art] [LAUNCHER]` (what a program sends over
  `micwatch` is what an app's AudioRecord and MediaRecorder hear, on both engines unless one is named; media.md "Microphone"; ci-smoke's app part, the default engine),
  `camera-check.py [--engine apksim|art] [LAUNCHER]` (the same for pictures: what a program sends over `camerawatch` is what an
  app's cameras see, and `webcam.py`'s where there is an `ffmpeg`, which the image lacks; media.md "Camera"; ci-smoke's app part, the default engine), `webcam.py [PORT]` (the computer's camera, or a clip, for an app's cameras),
  `serve-audio-check.py URL APP_ID [--opus required] [--decode-exec CMD]` (a tab's sound, docs/serve.md "Sound": `u`
  messages for a tab that did not ask for Opus, `o` messages for one that did, their TOC bytes and 20 ms steps, the
  packets decoded with libopus, here or in the image through `--decode-exec "docker exec -i NAME"`, into the test app's
  clip's tone against the PCM tab's, no silence inside the decoded sound except at stream breaks corroborated by a
  parallel raw-PCM `audiowatch` on the same instance (gaps > 3 ms matched within 10/15 ms once the stream's lag from joined underruns is taken out, falling back to > 30 ms when
  the control port is unreachable; `--self-test` in CI's quick checks covers the matching and watcher paths), no packet at
  the tab past the page's 120 ms after its time (`--link-delay MS`: through a proxy holding each byte MS ms each way;
  by hand with 40), `audio codec
  pcm|opus`, and no `o` message once the server has answered a `t` sent after `audio codec pcm`, 12 times mid-sound;
  ci-smoke's serve leg), `audio-page-check.py URL` (the
  same in Chrome: what the page hands Web Audio for PCM and for Opus; by hand), `check-gles-race.sh` (threads
  that first use GLES at the same moment; by hand, on a Mac: 150 JVMs, about a minute), `check-opus-tap.sh` (CI quick checks,
  `OpusTapCheck`: `Resampler` on tones and `OpusTap.Stream` with a stand-in encoder: 20 ms packets timed from the first
  chunk less the lookahead, a jump moving the times without silence put in, the end of a sound sent padded once quiet
  and played, at most 66.5 ms after its time; `OpusTap`'s thread with stand-ins: an encoder's error closes the stream
  and the track goes on, a write queued after its track's release opens no encoder, a release behind a full queue is
  not dropped, and while another track's encoder is slow a stream goes on when its next write is queued, a stop or release
  keeps its place, and a track with nothing queued ends; `OpusEncoder` where work/runtime has it: mono and stereo, closed twice, used after closing), `restart-check.py APK` (an app restarting its own process is launched again, docs/restart.md: a plain
  launch cold and warm, the processors' files read before and after, a serve session and, on a Mac, a beam session with an agent and state folder of its own;
  `--serve-url URL` checks a running server's session only, which ci-smoke's serve leg runs), `test-aot-check.py` (by hand, test app: the startup cache of a pair of APKs for test processes, `APKSIM_TEST_AOT`: which processes leave lists, one build, which use it and which do not, and that a test process does not define the last launch's classes ahead, and `instrument.py --workers` with and without the cache, its first worker filling the APKs' caches: used, no list left; launch.md), `slot-check.sh` (a data slot's /sdcard and Settings across launches, periodic saves before exit including replacement and deletion with adb, `SlotDevice`, and `--data-file`), `class-cache-fill-check.sh` (`apksim --prepare`: two at once, one
  with nothing to do, a pack cut short, tests after it translating nothing, a listing while another process keeps the locks, a test APK's packs in the folder of its app's, and no class lost between test processes that save together; ci-smoke's device leg), `exit-check.py` (how a test run's process ends: with `_exit`, passing or failing (an Application or class fixtures that fail in an environment set up ahead of the fixtures too), a worker after its units, a worker or pooled process given nothing; through the JVM's exit with `--jvm -Xlog` or `--debug`, and, outside an image, with `JAVA_TOOL_OPTIONS`, with `-XX:+PerfDataSaveToFile`, whose file must be there, and for a run that records a startup cache, which must write its whole configuration; ci.yml's `options` leg, in the image), `native-loader-check.sh` (Mac, ci.yml's `mac-native` job: `native-tmpfile-check.c` (an anonymous stream without changing another thread's signal mask), `NativeLoaderTest`, `NativeBitmapTest`, `DexLoadingTest`, `ProcFilesTest`, `CaFolderTest`, `TimeZoneFileTest`, `InotifyTest`, `DescriptorOwnershipTest` and the `Os` tests, three shared memory tests in beam's sandbox, `NativeEglTest` (skipped without a GLES library), `native-stubs-check.py`, the loader tests again with `--move-shared-data`, `--skip-library` and `-Dapksim.nativeFallthrough=true`, two of them in a French locale, then `native-overflow-check.sh`; fails when a test was skipped in every run; ~10 s once built), `native-overflow-check.sh` (Mac, in `mac-native`: ELF code that overflows its stack on a Java thread and on a library thread ends with `exit 134: native crash: stack overflow (...)` naming the library, not a silent SIGILL; issue 876, native.md), `show-taps-check.py APK [--window] [--apksim COMMAND]` (Show taps against the test app's `apksim://taps`: off and `show_touches` unset at a fresh launch, `debug taps on|off|toggle` and the app reading 1/0 at once, taps and a long press reaching the app with it on, `--setting system:show_touches=1` turning it on and the next launch of the slot off again: ci-smoke's device leg, inside the image; `--window`, on a Mac, by hand: a spot around a held finger in `wshot` with it on and none with it off, none after the release, a second finger's spot that follows its moves, no spot flashing again where a lifted finger was on a later tap, none for the move of a finger that is not down, none left by a finger that lifts while the app is in the background, and never one in `shot`), `check-thread-priority.sh` (Mac, by hand: a headless instance's main, drawing and VM threads at a foreground app's priority, none with `-Dapksim.noBoost=true`; `ThreadQos`), `check-memory-pressure.sh` (`Host.Memory`: no collection during a launch or for pressure that was there before it, one for a rise afterwards; the level from a file), `standby-pool-check.sh` (`APKSIM_STANDBYS`: launches started together after a pool filled are all warm; ci-smoke's device part, in a container with `--init`), `standby-race-check.sh` (11 `--spawn-standby` 1 ms apart leave exactly one standby, its pid claimed and its socket answering: once a spawner's clean-up removed a fresh claim, two booted and the loser took the winner's socket with it; ci-smoke's device part), `standby-folder-check.sh` (a launch, cold or warm, from a folder the sandbox denies runs in `/`, from any other in the launch's own, and a command's relative path is looked up in the launch's; a Mac and an APK, in a temporary HOME; not in CI), `serve-standby-check.py` (`apksim serve --max 1`: a standby ready before the session opens, none while the only session runs, one again once it ends; ci-smoke's serve leg, beside a read-only `work/cache` launch that must exit 2 with its one-line message, cold and warm), `standby-memory-check.sh` (no standby into memory already short: serve starts none, a standby asked for declines before its warm-up and leaves no claim, and one boots once memory is back; the level from a file through `JAVA_TOOL_OPTIONS`; ci-smoke's device part), `app-processes-check.sh [APK]` (an app's `android:process` components with `--processes declared`, by the fixture in testapks/process-fixture: app-processes.md; ci-smoke's device part), `crossapp-check.py` (cross-app activities with the script as the system process, over `SystemLink`'s protocol: package visibility by `<queries>`, the test app's startActivityForResult answered and declined by the peer fixture, an activity that is not exported refused, a pick answered by the app's own picker and by the peer's; the peer's AIDL service bound and called with a callback and a one-way call, ParcelFileDescriptors handed each way with their offset, 10,000 calls timed (under 1 ms each), a service that is not exported refused, unbinding, the peer's content provider used from the test app (the main thread waiting for it, the caller's identity, a file, one that is not exported refused), an explicit broadcast with a URI grant answered by the peer's broadcast, and the binding's death when the peer ends; ci-smoke's device part, when the peer APK was built), `relaunch.sh PORT APK [LOG] [OPTIONS...]` (restarts the instance on PORT with the current build and waits for its first frame; OPTIONS go to apksim before the APK, `--window-x 900` without any; an argument starting with `-` is never the log; asks for a quit only when something listens, so a free port starts at once; an empty LOG is the default one; an apksim that exits before its first frame, such as for a mistyped option, fails at once with its last line, as the launcher stays the instance's process cold or warm; issue 1175; `check-relaunch.sh`, a stub apksim, no JVM, in `run-quick-checks.py`),
  `both.py`/`vshift.py` (emulator comparison),
  `device-probe-check.py APP TEST PROBE`, `gen-device-probe.py` and `gen-probe-sweep.py` (the device-difference probe against an API 37
  emulator's table, the table, and the probe's list of SDK getters; they share `device_probe.py`; instrumentation-tests.md, CI's `options` leg),
  `check-asset-list.sh` (CI quick checks, `AssetListCheck`: what `AssetManager.list` names, and that 200 listings do not walk the framework jar 200 times; robolectric-overrides.md),
  `prof.py` (summarise macOS `sample` output), `prof-tree.py FILE` (a launch's sampled Java stacks, `-Dapksim.profile.out`, as a tree; launch.md "Profiling a launch"), `so-imports.py` (native import audit), `prepare-runtime.sh`,
  `gen-gles-shadows.py` (writes `gl/ShadowSimGLES20/30` and `gles_jni/GLImpl`), `jdi/Trace.java` and `jdi/Ret.java` (breakpoints and return
  values over JDWP), `jdi/HoldLoop.java` (holds Host's loop where an idle sleep may go on, for `timer-check.py --hold-loop`), `jdi/Paste.java` (Cmd+V in a headless instance, for `flutter-check.py text_pasted`), `translate-class.java` (one class's translation, for javap), `translate-all.java` (every class of
  an APK: time per pass and a hash per class, to profile the translator and check a change leaves output identical),
  `interaction-bench.py` times reviewed journeys on either engine or both. It checks the JUnit
  step names and a known failing assertion before reporting a median (docs/corpus.md).
  `interaction-bench-check.py` exercises the driver offline in the quick checks.
  `rollback-bench.py` compares both suffixes from a fresh prefix with a manual MCP checkpoint and
  separate restores, without a cursor correction before the next digit (docs/agent-priorities.md).
  It records each PNG, exact positive and negative checks, ready time and idle footprint. A missing
  control invalidates the comparison. `rollback-bench-check.py` exercises it offline. The corresponding
  ART test, `RollbackTest` in `art-check.py`, restricts the guest to primitive DEX operations on
  a private array. Its optional `--measure` times state copies only and stays out of CI.
  `corpus.py` + `corpus.json` + `link-check.java` (the app corpus, offline half, docs/corpus.md: 50 open-source APKs
  by URL and SHA-256, never run; each class translated, the translated output's every invoke resolved as HotSpot would
  at its first run (IncompatibleClassChangeError, NoSuchMethodError, IllegalAccessError, AbstractMethodError: the shape
  of issues 275, 299, 522), and the arm64 libraries' imports no library, shim table or host provides; `--json`,
  `--imports-only` (no build), `--fail-on-new` and `--update-baseline` with `corpus-baseline.json`, `--selftest` runs the link check on `translator-fixture` with the translator's hierarchy
  knowledge removed, which must fail; a translator change that adds a shape the fixtures lack should add it there
  *and* be run through `corpus.py`; `.github/workflows/corpus.yml`, nightly, not required; the link check resolves
  against the runtime's whole class path ahead of the APK, as the launcher does, and `hidden by runtime` counts APK
  classes a runtime jar answers for instead), `corpus-run.py` (the launch half: each APK headless for 15 s, first frame
  or the failure's first line and its `kind` (vm, framework, native or other: regexes over the line and the trace's
  `Caused by:` lines, counted per run, the figure the gaps plan's ART question waits for; docs/corpus.md "Failure kinds"),
  the app's `gaps`; `--apksim` for the image; `--fail-on-drop` with
  `corpus-run-baseline.json`; the `launch` job, weekly, [dashboard](../compatibility-plan.md) and
  [community reports](../../CONTRIBUTING.md)),
  `relocate-libs.java` (run by `build.sh`: `work/runtime/lib`, the runtime's class path, from `work/lib` with the
  runtime's own libraries relocated under `apksim.relocated.`; translator-and-caches.md "The runtime's libraries"),
  `build-client.sh` (`work/dist/apksim-launcher.jar` from `client/`) and `client-check.sh` (on Apple Silicon, `--art-audio` runs `ArtAudioCheck` against the debug test app and checks two subscribers, mute, on and off with no window or speaker. Otherwise `client-check/ClientCheck.java` compiled against that jar alone. CI quick check with `--no-launch`, as that job has no native runtime: a launcher that is missing, ends at once or never answers, and, against a stand-in app (`FakeApp`), a crash or a `close` during a command, an app that ignores `quit`, and a program that ends without `close`, and sound that a slow caller loses; `client/examples/LiveView.java` compiles (it needs a screen, so nothing runs it). ci-smoke's app leg with `--image IMAGE`, against the image's launcher on its JRE: also ready, commands, a screenshot, live frames (the wire format, viewport, a slow reader, Home with a viewer and a viewer joining after Home, how a stream ends), the sound of a tone the self-test plays (every piece, in order, at its pitch), `quit`, `--timeout`'s 124, a bad APK, a launch too slow for its deadline, no process or file left. `--jar JAR LAUNCHER APK` builds nothing from `client/`: `ReleaseJarCheck` compiled against a release's jar launches, takes a screenshot and quits, in release.yml's `package` job),
  `library-fixture-check.sh` (CI quick check, and `--launch-only` in ci-smoke's app leg, which has no built checkout: `testapks/library-fixture`'s own
  Guava `Joiner` and Bouncy Castle provider are the ones its code gets, statically through `link-check.java` and by
  launching it; `bouncy-castle-check.java`, its static half's second step: the runtime's relocated Bouncy Castle loads all
  it registers by name, and no app's security provider is asked to hash classes),
  `device-conditions-check.py [LAUNCHER APP.apk]` (CI, beside the plugin check; starts its own instances of both engines: `battery`, a frozen `clock` and
  `debug rtl` on the test app; `FrozenClockTest` (`-e frozenClock`, a run of its own in `ci-tests.sh` and, with ART, after this one), `ForceRtlTest` and `BatteryTest` are the app's side),
  `focus-check.py` (by hand, starts its own instances: an arrow or Tab moves the focus between Views as a TV and as a
  phone, and not when a view takes the key, on `testapks/focus-fixture`; control-commands.md, `touchmode`),
  `navbar-check.py` (on a Mac only, by hand, starts its own instances: the scrim behind the navigation bar with buttons and none with
  gestures, also changed while the app runs, on `testapks/navbar-fixture`; control-commands.md, `bars`),
  `credentials-check.py` (by hand, starts its own instances, or `--serial` for a device: what Credential Manager answers without a provider, through the
  framework and through androidx, on `testapks/credentials-fixture`; storage-and-device.md, `EmptyServices`. Use a disposable
  device with no other installer running. Each run checks for the package across users, refuses replacement and reads
  logcat from the device time before launch without clearing it. Uninstall requires a confirmed install and an unchanged
  APK path. Checking and removing are separate commands. `credentials-device-check.py` exercises these guards with fake adb replies in CI quick checks),
  `known-gaps-check.py` (`--static` a CI quick check, the launches in ci-smoke's app leg and on the Mac: `testapks/gaps-fixture`'s
  ignored manifest declarations, first WebView page, SMS and recording, and native crashes say so, word for word as
  `apksim compat` does, and an app that meets none says nothing; a startup that ends on one suggests `--engine droidsim`; robolectric-overrides.md "Known gaps"),
  `xvfb-check.sh` (Linux, mounted as Xvfb only in the app leg's inspect container: one incomplete display
  number, then the real server's reply split before its newline. Check the diagnostic, stdout isolation and
  delivery of the newline, then the WebView callbacks and screenshot pixels as usual. The androidTest suites use Xvfb directly),
  `jsengine-check.py` (on a Mac only, in `mac-native`: androidx.javascriptengine's scripts, runaway ones ended, a linked launch with the peer APK, no simulator sandbox class loaded on the home screen; webview.md "androidx.javascriptengine"),
  `webview-check.py` (on a Mac only, not in CI: a page from memory and from an address in a WebView (`webview-fixture.py`: the servers, on this machine), its callbacks, script, bridge and pixels,
  cold and warm, its memory, where a page goes and what the app is asked and answers itself, loads that hang or replace each other,
  touches, scrolling, keys and typing in it by control commands, with the Mac's clipboard and
  secure keyboard entry left alone, that it reaches no listener without the INTERNET permission and only the proxy with `--no-network`, and that an app without a WebView loads nothing of it; webview.md),
  `crash-offer-check.py` (a CI quick check: what a crash report leaves out, who is asked after a crash, what the answers do,
  signals through `apksim-client offer`; `--apk APK` on a Mac, an app that crashes on the default engine only),
  `droidsim-engine.py` (`--engine droidsim`, run by the launcher and shipped with it; launch.md "Other engines") /
  `droidsim-engine-check.py` (`--offline [APK]`, a CI quick check, needs no JVM but for the hint's own check: a stand-in
  `android` in a scratch home, so option mapping, refusals, a missing or never-run CLI, the download question on a pty,
  the control channel and its token, exit statuses, and the startup hint's text in its three sources. Without
  `--offline` it drives the test app in the real droidsim, in an instance of its own; status 0 and a `skipped` line where the CLI or
  droidsim is not there already: it installs, downloads and accepts nothing. Not in CI),
  `screenreader-check.py` (by hand, starts its own instance: the stops of `testapks/reader-fixture`, in order, and a link activated;
  control-commands.md, `screenreader`),
  `split-fixture-check.sh` (ci-smoke's app leg, and the Mac: `testapks/split-fixture`'s archive repacked as `.xapk`,
  `.apkm` and a folder, each launched `--locale de-DE` to its first frame, the base alone refused, and with adb on the
  PATH `adb install-multiple` of the running set and of another build; a launch that fails prints the fixture's lines
  and the crash with its first stack lines; translator-and-caches.md "Split APKs"),
  `manifest-fixture-check.sh` (ci-smoke's app leg, and the Mac: 60 install, process, component, `<property>` and back-callback facts of
  `testapks/manifest-fixture` against its `expected.txt`, for two processes' names, five tests in a test
  run (four of facts, one that a `@ClassRule` and `@BeforeClass` get the run's arguments), and a provider's constructor
  that fails the second time failing the run),
  `check-launch-locale.sh` (the Mac and the image: `testapks/locale-fixture`, which logs its locale and a string in its
  Application's onCreate, launched with `--locale pt-BR`, `--locale pt` and `-Dapksim.locale`; the locale is in effect there; then the app's own
  locale, set by a launch (`-Dlocalefixture.setLocale`) and kept by the slot for the next, which wins over `--locale`),
  `check-live-locale.py` (ci-smoke's `fixtures` lane: the same fixture with `-Dlocalefixture.live=pt-BR+clear`, kept up, a live
  `locale fr-FR` keeps the app's own pt-BR and the app falls back to fr-FR when it clears it),
  `check-soft-keyboard.py` (ci-smoke's `fixtures` lane: `testapks/keyboard-fixture`, `keyboard show` raises the keyboard, the
  app's own hide takes it down for good),
  `check-picker-back.py` (ci-smoke's settle session: Back on the on-screen picker closes it, answers cancelled and releases
  its thumbnails, a `picker` event),
  `replaced-class-check.sh` (the same places: `testapks/replaced-class-fixture`, the framework's subclasses of classes whose
  shadow apksim replaces, GLSurfaceView with and without `--gles on`, an app's own EGL code at
  `--max-fps 10`, what a SurfaceView's callbacks hear and when, what views show of EGL's frames where there is a real GLES, a movie
  with each rotation upright in a SurfaceView and a TextureView, and a test run; robolectric-overrides.md "Replaced shadows"),
  `push-check.py` (ci-smoke's `device` part has its four launches on the default engine, `art-check.py` the two on ART, and by hand it does both; starts its own instances: what a push finds in front, behind the home and the lock screen and
  with no activity, where a tap on its notification leaves the app, what its icon does with an activity over a `singleTask` one, and which activities are over the lock screen (phone-home.md "The lock screen"), the last two on ART too, on `testapks/push-fixture`; control-commands.md, `notifications`),
  `kotlin-reflect-check.sh` (the same places: `testapks/kotlin-reflect-fixture`, an enum's primary constructor and its
  `@kotlin.Metadata` in a minified app, as built, in copies without what tells that the app reads it, and in two of those
  with a class of kotlin-metadata-jvm's name;
  translator-and-caches.md "Kotlin's metadata"),
  `key-back-check.sh` (ci-smoke's app leg, `app_key_back`, on the Linux image and on the Mac: `key BACK` closes the test app's place page through its predictive-back callback; host.md),
  `back-fixture-check.sh` (the same leg: `testapks/back-fixture`, an app not opted in with an AutoCompleteTextView's dropdown open: `back` and `key BACK` close the dropdown in onKeyPreIme and keep the activity, the second leaves it; an opted-in activity's back preview answers `target=activity`; the soft keyboard goes away on either key; host.md),
  `nativeactivity-check.py` (ci-smoke's app leg, and the Mac: `testapks/nativeactivity-fixture`'s no-DEX NativeActivity
  loads through the ELF loader, `ANativeActivity_onCreate` runs, callbacks arrive in order (including focus,
  content-rect, configuration, low-memory and saved state across a recreate), the window callbacks run on the
  main thread, the five activity helpers work, resize and redraw give the landscape dimensions and the pixels
  change with them. Home retires a window even through a Java Surface round trip, a pending post or collection
  with only the Java wrapper left. Its Canvas locks fail too. EGL14 delivers a green frame to a native window.
  EGL14, EGL10 and native EGL report `EGL_BAD_SURFACE` once per late swap. Creating a window on the old
  wrapper reports `EGL_BAD_NATIVE_WINDOW`. With both failures on one thread, only the newest error is returned.
  An event is waited for (10 s) after the command that causes it: the fixture has written it when the command answers,
  but `docker run` may pass it on later than the answer.
  The test also starts EGL from Java before a native parameter error and checks the green frame with a
  red pbuffer bound for reading. After a worker destroys that pbuffer, EGL14 swaps blue with both bindings
  intact. The reverse case uses a Java destroy and a native swap of yellow. The 43 checks include 13 EGL
  checks skipped on a Mac without EGL. `--skip-library` reports
  `getDlError`'s message instead of null; native.md),
  `api-refs.py` (which framework classes, methods and fields apksim.jar uses that another level's android-all jar lacks,
  and which shadow methods stop binding there; docs/api-levels.md),
  `stub-census.sh` (`stub-census.java`; CI's quick checks: `docs/stub-census.tsv`, every native method of the
  framework jar, 6,189 on API 37: `shadowed-by CLASS` 969 (an @Implements shadow of that class, apksim's before
  Robolectric's, has an @Implementation of that name and parameter types, SDK 37 in range, ShadowLegacy* ignored, a
  shadow superclass counted, `Object` parameters only for looseSignatures), `native-runtime` 889 (a ShadowNative* shadow
  method, or libandroid_runtime registers the name AND the class's exact shadow, apksim's if any, has
  `callNativeMethodsByDefault`), `registered-unbound` 40 (registered, no such shadow: Robolectric's instrumented `X`
  returns the default and `ShadowWrangler` calls `$$robo$$X$nativeBinding` only for such a shadow; proved in a test run:
  `android.graphics.Camera` kept an identity matrix and `YuvImage.compressToJpeg` returned false while Bitmap worked),
  `apksim-native` 20 (a class Robolectric does not instrument, whose methods `native/*.c` exports: ExpatParser's) or
  `unshadowed` 4,271 (a call returns the default). The registered names are `docs/stub-census-registered.txt`, from one
  launch's `-Xlog:jni+resolve=debug` by `--update-registered APK` on a Mac (by name: every overload counts). Last column:
  public/protected member of a public class or internal. No argument checks the table against `work/runtime/lib` and
  `work/apksim.jar`, `--update` rewrites it, `--summary` prints natives per package; a changed shadow in `runtime/`
  changes rows, so `--update` after one. A native is a `$$robo$$X$nativeBinding` method with the native flag. Not told:
  a native of a `callNativeMethodsByDefault` class that nothing registers, which throws UnsatisfiedLinkError.
  It also fails when a registered shadow breaks the chain: every framework class below one whose shadow apksim replaces
  must have a shadow that extends the replacement (`checkReplacements`, robolectric-overrides.md "Replaced shadows"); that half has no table),
  and when a framework method that runs here calls a method of `java.io.FileDescriptor` only ART has (`checkDescriptorCalls`,
  issue 1053; no table either), and when a shadow calls `RuntimeEnvironment.setQualifiers` and is neither
  `ShadowSimDisplayManagerGlobal` nor replaced (`checkQualifierCalls`, issue 1847: that call turns a wide display),
  `shadow-check.py` (on a Mac only, by hand, starts its own two instances: a blurred path shadow and a hardware layer that did not
  change are not drawn again, and look as stock HWUI draws them, on `testapks/shadow-fixture`; rendering.md "What HWUI's CPU pipeline drew again"),
  `picture-check.py` (the same way: after each step on `testapks/picture-fixture` the screen is what stock HWUI draws, and a
  TextureView's new picture was repainted alone where nothing else shows it), `kept-frame-check.py` (the same way, one instance of `testapks/glframe-fixture`, a TextureView
  drawn with EGL: headless with `-Dapksim.lazyRaster=true` its frames are kept and not read, and `shot`, `adb screencap`, a frame stream, `record` and
  `adb screenrecord` each get the current frame and leave the screen undrawn again; after a resize, a rotation, from the
  background, with `EGL_BUFFER_PRESERVED`, after the surface or the context was destroyed, and with OpenGL ES 1, which
  reads each frame),
  `hwui-patch-check.py` (CI quick check: the HWUI in `work/lib` is the build `native/hwuipatch.c` was checked against),
  `make-media.sh` (test clips), `make-signing-fixtures.sh` (the signed APKs of `VerifiedSigningInfoTest`, by apksigner; it prints the certificate digests the test needs), `make-split-fixtures.sh` (the base and split APKs of `PackageManagerCallsTest`, by aapt2 and apksigner, with a throw-away key), `docker-build.sh` and `ci-smoke.sh` (Linux image, CI; the image's build stage itself checks `libvtdecoder.so` on a clip per codec, media.md, and `libh264enc.so` with `native/linux/h264enc_bench.c --selftest`: keyframes only when asked, every frame decoding at once, the PSNR floor, the conversion against its reference, opening at 20000 and 100000 kbps, only JNI exports and no OpenH264 or FFmpeg linked; serve-and-beam.md "Linux encoder";
  `libvp9enc.so` with `vp9enc_check.c`; `libaudioenc.so` with `native/linux/opusenc_check.c`: a tone per channel decoded
  back with libopus within 0.5% of its pitch, 1 dB of its level and 30 dB SINAD, each packet's TOC, the rate on noise,
  `OPUSENC_MIN_SNR=99` failing, only JNI exports and no libopus linked; serve-and-beam.md "Opus"), `network-check.sh` and
  `network-fixture.py` (record, replay and conditions against the test app, see "Network"; with airplane mode: `network airplane-off` leaves the conditions when airplane mode is not on, and gives back the ones `offline` replaced), `package-release.sh`,
  `store-jars-check.py` (`store-jars.py`, which stores a release's jars uncompressed: bytes, order and dates kept, a signed or damaged jar refused),
  `sign-macos-check.py` (offline tests for ticket retries, header detection, submission failures, entitlements and what signing may take away),
  `sign-macos.py` and `notarize-release.sh` (Developer ID signing, notarization and verification, releases-and-linux.md),
  `release-local.sh` (a release's signing, draft and Homebrew cask on the owner's Mac; the same file, "Signing on the owner's Mac";
  its image tags come from the `release-images.yml` workflow, which it starts),
  `package-linux.sh`, `package-linux-check.sh` and its `package-linux-client.py` (the Linux tarball out of a built image, and
  a check of one, offline and with no JDK; `linux-tarballs.yml` and release.yml's `app` legs; releases-and-linux.md),
  `promote-release.py` (a tag's release from main's candidate: `promote`, `candidate`, and its steps `mac`, `image`,
  `index`, `tag`, `check-image`), `promote-release-check.py` (CI quick check: it on a fake registry that wants a
  token and redirects blob reads, made-up runs and a made-up tarball, and `INERT` against release.yml's `paths-ignore`
  on every file in the repository; no network, under a second) `ci-leg.sh`, `ci-tests.sh`, `ci-lanes.sh`,
  `ci-changes.sh`, `ci-builder.sh`, `ci-class-apks.sh`, `ci-load-image.sh` (and its offline quick check `ci-load-image-check.py`: `--testapp` overlap, early-exit/SIGTERM reaping, container cleanup, and `linux-minified` download ordering), `ci-fetch-artifact.py`, `ci-flutter-apk.sh` and `ci-visual-diff.sh` (what `ci.yml`'s jobs
  run, "How long a pull request waits"; `ci-changes.sh --files < LIST` says what a list of files starts;
  see "Releases" and "Releases from candidates"),
  `gen-device-skins.java` (every built-in skin, see `Fold`), `fold-frames.m` (the fold animation rendered
  from a skin's frames, no app: see `Fold`),
  `visual-conformance.py` (local API 36 and apksim paired pixels, motion, accessibility and object lifetimes,
  docs/conformance.md "Visual and motion checks"), `visual-conformance-check.py` (synthetic comparator cases in
  ci-smoke.sh's app leg, also checks visual-budget.json against the PR base in the changes job),
  `gen-window-frames.py` and `window-frames-check.py` (each window's frame of the test app's window screens on an API 36
  emulator, `testapks/composeapp/window-frames-api36.tsv`, against apksim's `windows`; scenes in `window-frames-scenes.txt`,
  known differences in `testapks/composeapp/window-frames-known.tsv`; docs/conformance.md "Window frames"; the check is
  not in CI yet),
  `hooks/` (`pre-push`: no direct pushes to main, no version tag before `release-gate.py --before-tag` passes; `pre-commit`/`pre-push` run `check-private`, see "Git and pull
  requests"). The hook checks added lines and file names in one grep per diff. It maps matching
  line numbers back to locations without printing the added text. `scripts/check-private-check.py` tests
  staged changes and commits, including additions that look like diff headers and mixed encodings.
  The diff reader uses Python 3 to replace invalid UTF-8 bytes before grep so macOS can match text
  later on the line. The tools parsing diff headers and line numbers run in the C locale to keep
  malformed bytes out of conversion errors.
- `docs/`: `architecture.svg` (the README’s hand-edited diagram of an interactive launch from APK to first frame).
  When the launch path changes, update the diagram and its text walkthrough in `website/pages/system-design.md`.
  `overlay_ui` copies both into every published version alongside the shared home page.
- Other guides in `docs/` include `ios-simulator-parity.md` (feature gaps and status), `flight-recorder.md` (`--rec`, checkpoints, `.apkrec` bundles, the replay plan), `serve.md` (APKs in a browser tab), `beam.md` (a tab's app run on the visitor's own Mac), `skins.md` (device skins: format and `apksim skin`), `jvm-client.md` (the JVM client), `linux-docker.md`, `crawl.md` (the crawler and screen map: what a screen is, budgets, safety, `--base`), `bug-to-pr.md` (a recording of a bug to a pull request that shows it fixed and what else it touched: `scripts/pr-evidence.py`, with a "before you start" list; `skills/apksim-bug-to-pr/` is the skill for users' repositories), `ci-testbed.md` (a large app's
  device tests here: results, CI cost, commands), `parallel.md` (many instances and test processes at once: shards,
  suites side by side, fleets, what limits them), `affected-tests.md` (running only the tests a change reaches, and
  shards balanced by measured time), `network.md` (record, replay and network conditions: the spec, where it hooks
  and why, what each client gets), `snapshots.md` (screenshot tests: spec, determinism, Mac against the Linux
  image), `visual-diff.md` (pull request screenshots against the default branch), `plan.md` (remaining work, in order), `startup-gate.md` (CI's
  launch-time budget: what it measures, why against a fixed anchor, moving the anchor), `test-cpu-gate.md` (the same for a test run's CPU: shapes, measured spread, budget), `conformance.md` (libraries'
  documented behaviour here against an emulator, `scripts/conformance.py`: the table per library, causes fixed and left),
  `api-levels.md` (a spike that ran the API 30 framework: how far it got, what broke, what `--api 30` would cost),
  `uiautomator-engine.md` (`--uia engine` and `--uia adaptive`: UiAutomator's idle waits, gesture time and accessibility events decided
  in-process; a prototype), `corpus.md` (the offline app corpus: what it checks, how to add an app, the findings and
  which are real), `stub-census.tsv` and `stub-census-registered.txt` (generated: every framework native and what
  covers it; `scripts/stub-census.sh`).
- `apksim.ps1`, `scripts/windows-check.ps1`, `.github/workflows/windows-wrapper.yml`: Windows (docs/windows.md).
  With an explicit `--engine art`, a plain launch runs `work/art.jar` with `art/jvm.options` before checking Docker
  or rewriting arguments. `scripts/build-art.ps1` builds the jar with JDK 17+ and an empty class path, using the
  same sources as `scripts/build-art.sh`. `windows-wrapper` exercises the JDK 17 core in Windows PowerShell
  and the JDK 25 build with system SQLite and host JNI in PowerShell 7. It tests the local interpreter
  with `scripts/art-check.py --windows powershell|pwsh` and the Docker client set to a nonexistent command.
  A separate step uses the runner's GCC to build and exercise a Windows DLL through `scripts/art-jni-check.py`.
  The ART JVM sets both output streams to UTF-8. With only `file.encoding`, Windows JDK 22 wrote redirected
  log lines in the system code page, corrupting the text in the platform and view fixtures.
  In `art-cycle-check.py`, the Swipe fixture's final Back destroys the last activity. Wait for a clean exit there,
  since the engine can already have closed its control socket when the driver would send `quit`.
  By default `apksim.ps1` runs the Linux image in Docker Desktop and translates paths. It has no `param` block: PowerShell would match `-e`,
  `-v` and `-d` to its common parameters and drop `--`, so `-Port` and `-Apps` are read from `$args` and the rest goes
  to apksim as it came. Both operands of `-e` are passed as typed (a key named like a folder in the current folder is
  still a key), and so is the one operand of the options in `$LiteralOptions` (`--bundles-redact`, `--isolate-classes`,
  `--device` and the other word, number and pattern options of the launcher and `instrument.py`), also after a `--`:
  an operand that names a folder here (`tablet`) would be a mount, and one with a backslash (`id=\d+`) was rewritten as
  a path (`/work/id=/d+`), which left the text it should redact in the failure bundles (checked with this repository's
  `instrument.py` in the image: the old arguments left `tablet` and `id=123` visible, the new ones redact both). An
  option that is not listed has its operand read as a path when it names a file or folder here or has a backslash; list
  the launcher's value options with `grep -E "^\s+--[a-z-]+\).*shift 2" apksim` and `instrument.py`'s with `grep
  add_argument`. One port: `-Port N`, `serve --port N` and `control --control N` are the same setting, two different
  ports (also `-Port` twice) are refused, and `--bind`, `--token` (serve) and `--control-bind` (control) are set by the
  script and refused; `-Apps` is given once (more catalogs are `--apps`). `/work` is the current folder: read-only for
  `serve`, and in a writable run the script, when it is inside that folder, is mounted read-only over itself
  (`-v SCRIPT:/work/REL:ro`), so an app cannot change the host script.
  PowerShell 7 on macOS can run these checks too. Path comparisons use the host directory separator and
  the test records the physical temporary folder so the parent and its children agree on the mount paths.
  `windows-check.ps1` runs it as a child process (a command line is parsed differently from a call with an array),
  from `-File` and from `-Command` (a prompt's `& .\apksim.ps1 ...`, where an unquoted `a.B,c.D` is a list and a bare
  `--` is dropped, so those cases quote them), against a stand-in for docker (`APKSIM_DOCKER`) that records its
  arguments, and compares them: `-e`, `-v` and `--` arrive unchanged and `instrument` has `--entrypoint instrument.py`,
  the literal operands arrive unchanged beside a folder named `tablet`, `--shot`/`--xml` values that do not exist yet
  are translated and their folder created (`--shot=PATH` becomes two arguments: the launcher's parser has no `=` form),
  an output outside the current folder is refused, a folder outside it is mounted `:ro`, and only the current folder
  is read-write. It also checks that a missing local engine never falls back to the image and an extra named
  `--engine` stays literal. Run against the script before the redaction change, 10 of its 39 cases failed. `windows-wrapper` runs
  it on `windows-latest` under Windows PowerShell 5.1 and PowerShell 7 when the wrapper or interpreter changes (a step for
  each shell: `shell:` takes no `matrix` value, which actionlint rejects; not required; it needs no Docker, image or
  secret). Real Docker runs covered headless `--shot`, `serve` and `control`.
  On Linux x86-64 with pwsh 7.4.19 and JDK 17, three alternating launches of each fixture ran headless with
  control. Six seconds after rasterizing the first frame the Java process held a median of
  61 MiB RSS for keyboard and 62 MiB for focus, with 3 MiB of heap in use. Each `pwsh -File` process held
  another 93–101 MiB RSS, including shared pages. Batch runners can invoke Java directly (docs/windows.md). The numbers cover
  these small fixtures on Linux only. Windows working sets and the full app memory gate need separate runs.
- `website/`, `scripts/docs-site.py`, `.github/workflows/docs.yml`: the documentation site
  (https://apksim.dev, Zensical with the Material theme, on Firebase Hosting in the Google Cloud project
  `apksim`: `website/firebase.json`). `README.md` is a concise summary pointing to the site; the site's pages come
  from `website/pages/*.md` (shared visual pages overlaid onto every published version), `website/docs/*.md`
  (version-specific site pages snapshotted per release) and `docs/*.md` (deep-dive docs, excluding `DOCS_HIDDEN` and
  `DOCS_REPLACED`). `docs-site.py` assembles them into `work/site/docs`, rewriting `docs/*.md` links (other
  repository paths to github.com) and list indentation
  (Python-Markdown wants a blank line before a list and each nesting level 4 spaces in; the sources nest by 2 or by 4), then builds with
  `website/mkdocs.yml` into `work/site/out`. A new `website/pages/*.md`, `website/docs/*.md` or `docs/*.md` file must
  be given a place in the nav (or `DOCS_HIDDEN`): the build says which. `--strict` (CI) fails on a link between pages with no target;
  `--serve` previews; `--deploy` builds and publishes (the firebase CLI, signed in as the owner, or CI's
  `FIREBASE_SERVICE_ACCOUNT` secret). The published site is versioned as mike lays a MkDocs site out, without a
  branch of built pages: `--all-versions` builds `work/site/tree` with a copy per published release whose tag has the script (a tag whose release is
  still a draft is not one, so `/latest/` moves at publishing)
  (`/X.Y.Z/`, the tag's README, docs and website exported and built by the tag's own `docs-site.py --version X.Y.Z
  --out DIR`: keep that command line working, later versions of the script call earlier ones with it), `/dev/` from
  the checkout, `/latest/` (a copy of the newest release's, or of dev while no tag has the script), `versions.json`
  for the theme's version picker, a root redirect to `/latest/`, and the root's `sitemap.xml` and `robots.txt`
  ("Search engines" below). Each deploy builds every copy again, so the
  tags are the only record; a copy that fails to build is left out with a `::warning::`, except the newest, which stops the deploy, as
  an unreadable release list does. CI builds with no credentials and publishes with `--deploy-only`. `changelog.md` is
  generated from GitHub's release notes (`fetch`: the API, with CI's token; no notes offline, and the page says
  so), in a release's copy only up to that release; `@VERSION@` in a `website/pages` file is the copy's release, or
  the newest. Needs Zensical on the PATH or in `work/site-venv` (`python3 -m venv work/site-venv && work/site-venv/bin/pip install -r
  website/requirements.txt`; nothing else of apksim needs it).
  In a table, a code span's `\|` becomes `|` with a break allowed after it. `website/assets/site.css` holds the
  site's colours, type and table styling, and the fonts: the theme's own loading from Google Fonts is off
  (`font: false` in `website/mkdocs.yml`) and site.css names the three files in `website/assets/fonts/` (Atkinson
  Hyperlegible Next upright and italic, JetBrains Mono upright; each the variable font's Latin part as Google
  Fonts serves it, with the two SIL Open Font Licences beside them), so a page asks no other host for anything.
  The built pages use no character of the two families outside that part but a λ in code, which is drawn in the
  system's font, as the arrows and ⌘ always were. A font file never changes under its name: a new cut is a new
  file name in site.css and in `FONT_PRELOAD` (each page's `<head>` asks for the text font itself, so the browser
  fetches it beside site.css and not after reading it); `check_tree` fails a tree whose site.css does not name
  that file, or that lacks it.
  The home page's heading and lead move into place when the page opens but are opaque from the first frame: a
  fade from nothing put off what a browser reports as the largest paint (the lead paragraph) by a few frames
  (headless Chrome on a local copy: about 75 ms without the fade, 105 to 160 ms with it). The README, home page
  and Features share the 2× WebP images in `website/assets/showcase/`. The README banner (2304×896) pairs the
  sample phones with the [Compose](https://developer.android.com/static/images/spot-icons/jetpack-compose.svg),
  [React Native](https://reactnative.dev/img/header_logo.svg) and [Flutter](https://flutter.dev/brand) icons.
  The transparent phone pair is 1200×1148 and the six feature images 1320×824. Use only the sample APK for screenshots. Capture Home and Trips with `shot --skin`
  (Galaxy S25, dark and light) and the expanded layout on Pixel 10 Pro Fold. The bounds comparison uses
  `app-light.png` (Home in dark mode despite the filename) and `win-layout-bounds.png`. The other panels show a
  Chrome session with `serve --allow-share`, an MCP `tap` by text on Trips (three added labels from the response
  beside the resulting `screenshot` with `max_size` 0),
  the M4 Pro timings from [Parallel runs](../parallel.md#measured) (4,134 tests, 152 s serially and 59 s with
  four suites at once and the longest in two shards) and a local trace viewer timeline from `--rec all`. Use
  `rec save 10` after opening Item 2. Retake the affected images when the sample, simulator window or web UI
  changes. Keep the README's paths relative to the repo and the site's relative to `site-assets/`.
  **Playground.** The home page embeds `website/assets/playground/index.html?embed=1`. The same document
  without the query adds the local launch form. It lives in site-assets, outside the indexed docs. `demo.js`
  implements a browser version of the Compose sample with in-memory state. Keep the main interactions and
  places in sync with the test app. Check search, saving, trips, reset, theme, keyboard navigation and reduced
  motion in both layouts. The home page has a skip link. Tab visits a single row and its heart, the arrow keys
  change rows and Back or Escape restores the selected place. The frame follows the parent’s palette toggle.
  Expand uses fullscreen or grows the current frame in place, keeping the app state. The inline layout
  stays non-modal. Escape closes a menu or a place before shrinking the frame. The phone pair is the
  fallback with scripts disabled.
  `launch.js` accepts a Play details link or package name and formats arguments for `apksim-play.py`, a local
  helper. The command downloads from the matching site version on apksim.dev to a temporary file, verifies
  its SHA-256 and removes it on exit. A mismatch asks the visitor to reload and copy again. Keep the
  digest in `launch.js` in sync with `shasum -a 256 website/assets/playground/apksim-play.py`. The docs
  check compares the digest and runs the command with matching and mismatched downloads. A manual link requests the original filename
  with Content-Disposition. The helper runs locally. For the sample it fetches the latest
  release APK from GitHub. For a connected device it checks the recorded installer and copies the APKs named
  by `pm path` (a filter, no guarantee of safety). For a publisher it uses Application Default Credentials
  locally to download the first available universal APK for a specific bundle from the Play Developer API.
  It starts a loopback `apksim serve` on an OS-assigned port, reads the catalog directly without a proxy and
  opens its one app. Ctrl+C, SIGHUP and SIGTERM stop the server and remove the temporary downloads. The runtime
  keeps its usual caches. Play link opens a provider page for a browser download. The mirror helper verifies
  the package and independent signing pin on each APK with Android Build Tools and repacks only checked APKs.
  Docker mounts that temporary folder read-only, with a random token and a host port on loopback. Ctrl+C removes
  the container. `APKSIM_PLAY_IMAGE` selects a local test image instead of pulling latest. Use `--file PATH`
  to test without the Mac file chooser. The browser subcommand accepts the pinned Play listing in a fresh Chrome
  profile through Playwright. Only the fixed APKMirror release page is opened. The original APKM stays under
  ~/Library/Caches/apksim-play only after its SHA-256 matches. Verify the package and signature again on every
  launch. Keep the 1Password pin and URL in launch.js and apksim-play.py in sync. The standard Docker image
  must carry the dev.apksim.jni.context-loader label. An explicit test image skips that release check.
  The preview and helper use Pixel 10 Pro XL proportions (420 × 935 dp at 2x locally). The canvas follows
  the actual frame ratio across rotation and older deployments. No third-party APK goes through the Cloud Run demo.
  `scripts/playground-check.py` tests the Play sources, sample download, local launch
  and the form and helper’s argument checks offline in docs CI (Python and Node). Check the real sample by
  running the helper with `sample` and rotating the app.
  Revalidate playground HTML, JS and CSS together. Versioned queries drop script copies cached before
  revalidation was enabled. The first demo script expects the old markup and leaves the new preview empty.
  **Live sample.** Only an explicit click opens the Cloud Run socket in `live.js`. The preview remains in
  memory so Stop or a failed connection can restore it. The phone shows three stages while connecting.
  Opening the socket advances from the container request to APK launch. The gateway’s codec message
  starts the wait for the first frame. Only drawing that frame replaces the animation. Reduced motion
  keeps the stage changes without the moving tiles or sweep. A socket that is refused, closes or stays shut for 12 s
  (35 s on the retry), or 20 s without a first frame once it is open, is tried once more after a 2 s pause, since a
  new request can get another container. A retry takes the focus only if it was in the phone. The second failure, or
  a stream that breaks after its first frame, restores the preview and a local install link. One retry per click: a
  service paused by its budget answers with free 404s, and the page must not hammer it.
  The service streams only the bundled sample. Play builds stay local. `scripts/playground-live-check.cjs` exercises decoder fallback, Stop and restart offline.
  `docker/playground/build.sh` builds the gateway and `docker/playground/check.py` checks its
  stream, immediate restart and idle expiry. See releases-and-linux.md "Cloud Run sample" for measurements.
  The workflow builds on pull requests that touch a source, and deploys every version on a push to `main` that
  touches one and whenever a release is published (which is what moves `/latest/`). Its `build` job is not a required
  check (ci.yml skips its jobs for these paths), so look at it before merging a docs change.
  **Titles and descriptions.** A page's `<title>` and meta description are its front matter's `title:` and
  `description:`. `website/pages/*.md` and `website/docs/*.md` carry front matter; `docs/*.md` cannot (github.com
  shows it as a table above the text), so theirs is in `website/descriptions.tsv` (`page.md<TAB>title<TAB>description`,
  an empty title keeps the nav label, `#` starts a comment; the generated `changelog.md` has a row), which the
  script writes into the assembled copy's front matter. `front_matter` reads the top-level scalars itself (plain,
  quoted, `>` and `|` blocks; no YAML library, the script runs under any Python), and `Site.load` keeps a page's
  front matter apart from its lines, so the heading, anchor and link checks and the list rewriting never see it.
  `--strict` also fails on a page of the nav with no description, on one shorter than 50 or longer than 160
  characters, and on a row that is malformed, repeated or names no page. Zensical 0.1.2 writes a front matter
  title into `<title>` and the header's title slot as it is, unescaped: keep `<` out of titles.
  **Search engines** (`finish_tree`, `finish_copy`, `check_tree`). The tree holds every page once per copy (54
  releases, `/dev/`, `/latest/` when this was written), each copy named itself as the canonical address, and
  `/latest/`, being a copy of the newest release's folder, named `/X.Y.Z/`: the address a search engine kept for a
  page changed at every release and was split over the copies. A tag's script knows nothing of the other copies,
  and a change to page assembly reaches `/latest/` only a release later, so this is a pass over the built tree,
  run when every copy is there (a plain build gets the same pass, with itself as the only copy; a `--version`
  build does not, the tree's pass does it). In each page's `<head>`, and nowhere else:
    - `<link rel="canonical">` is `SITE` + `latest/` + the page's path when `/latest/` has that page, in every
      copy. A page `/latest/` lacks (new on main, or removed since) keeps its own address and gets
      `<meta name="robots" content="noindex, follow">`; so does every `404.html`, with no canonical.
    - Where the meta description is still `site_description`, the description this checkout has for the page
      (front matter, `descriptions.tsv`) replaces it, and the checkout's title, when it has one, is the `<title>`
      (`TITLE - apksim`, or the title alone when it names apksim already). A release's own pages
      (`website/docs/*.md`, `docs/*.md`) were built without them: 37 of `/latest/`'s 54 pages got theirs this way.
    - Open Graph tags (`og:title`, `og:description`, `og:url` = the canonical, `og:type`, `og:site_name`), and
      `og:image` with its size and alt text plus `twitter:card` = `summary_large_image` when
      `website/assets/social-card.png` is in `/latest/` (the size is read from the file; without it the card is
      `summary`). `og:type` is `website` on a home page and `article` elsewhere, with `article:modified_time`
      where the page's day is known (below). JSON-LD: on a home page a `WebSite` (its `url` is `SITE`, the
      host's root, which is what a search engine names a site by; the root answers with the redirect to this
      page), a `SoftwareApplication` (free, Apache-2.0, the newest release as `softwareVersion`, the repository,
      its container page and the Homebrew tap as `sameAs`, the repository's owner as `author`) and a
      `SoftwareSourceCode` with `codeRepository`; elsewhere a `TechArticle` (headline, description, address,
      `dateModified` where known) and a `BreadcrumbList` from the copy's own nav (`nav_trails`; a section's entry
      points where the theme's tab for it goes, its first page).
    - The name is shared with two things the project has nothing to do with (the `apksim` subcommand of Google's
      Android CLI, and an APK download site), and search engines and language models mixed them up. When
      `/latest/` has the page that tells them apart (`NOT_THIS`), the home page's `SoftwareApplication` says so
      in `disambiguatingDescription` (`NOT_THIS_TEXT`) and points at that page, and so does `llms.txt`.
    - What the pass adds sits between `<!-- docs-site.py: ... -->` and `<!-- /docs-site.py -->` and is taken out
      and written again by the next run, so a second run changes nothing: keep the two comments' text.
  The root's `sitemap.xml` lists the dashboard, roadmap and `/latest/` pages. `robots.txt` allows everything and names
  it: old copies are not disallowed, because a crawler has to read a page to see its canonical. Each copy keeps a
  `sitemap.xml` of its own, because the theme's script reads it (`navigation.instant` follows a link without a
  page load only when the list has it, and the version picker stays on the same page when the chosen version's
  list has it); it is rewritten to list the copy's pages under `/latest/`, which the script rebases onto the copy
  it runs in, so no list names a release's address. Nothing names those lists to a crawler; `/dev/`'s can hold a
  `/latest/` address that does not exist until the next release. `/latest/404.html`, the one page with absolute
  links, has its `/X.Y.Z/` rewritten to `/latest/` and is also the root's `404.html`. With `--strict` or a deploy
  the build fails when a `/latest/` page has no canonical, more than one, or one that is not its own `/latest/`
  address, when a `/latest/` `<head>` names `/X.Y.Z/`, when the root sitemap differs from those pages plus the dashboard and roadmap,
  when a copy's sitemap names an address outside `/latest/`, or when `robots.txt` is missing.
  Checked on the tree of 54 releases and dev (2,763 pages): 2,706 canonicals to `/latest/`, one own address with
  noindex (a page new on main), 56 `404.html` with noindex; outside `<head>` no page changed but
  `/latest/404.html`; `versions.json` and each copy's `search.json` are untouched; a second run of the pass
  changed none of 3,888 files; every JSON-LD block parses. Not done: a title rewritten in the header's title
  slot of a copy built before the title existed (only its `<title>` is).
  **Dates** (`last_changed`). The root sitemap gives each page a `<lastmod>`, and the page's `TechArticle` the
  same day: the day of the last commit to its source, not of the deploy (every deploy builds every copy again,
  and an engine stops believing dates that all move together). A `website/pages/` page is this checkout's in
  every copy, so its day is its last commit here; any other page is the newest release's, so its day is its last
  commit up to that tag; the changelog's is the newest release's publication. A shallow clone gives no days
  (it would date every page by its one commit; `docs.yml` fetches the whole history), and neither does a build
  that cannot read the release list for the changelog. Checked on the tree: 53 of `/latest/`'s 54 addresses had
  a day in a build that could not reach GitHub's API, the changelog being the one without; 107 JSON-LD blocks in
  `/latest/` parse (1 `WebSite`, 1 `SoftwareApplication`, 1 `SoftwareSourceCode`, 53 `TechArticle`, 53
  `BreadcrumbList`); an older copy's pages carry no day.
  **llms.txt** (`llms_txt`, at the root). What the project is, in a paragraph, then `/latest/`'s pages under the
  nav's sections, each with its title and description as its own `<head>` has them: for a language model's or an
  agent's fetch tool that asks a site what it holds (llmstxt.org). It is made from the built pages, so it cannot
  list one that is not there. No search engine is known to rank by it.
  **404.** The theme's page is a heading alone. The tree's `404.html` (and `/latest/`'s, which it is a copy of)
  gets the title "Page not found", a sentence and links to the pages of `PAGE_404` that `/latest/` has. Firebase
  serves it for any missing address, an old release's included.
  **Link text and anchors.** A heading that names its anchor (`## Text {#id}`) is known to the link check by
  that id (`HEADING_ID`), so a Markdown link to it passes `--strict`. `website/pages/` is every copy's, but
  `website/docs/` is each release's own: a link from a shared page to a heading or a page that only newer
  releases have is dead in the older copies (their builds say so and go on), so prefer linking to what old
  releases have, or accept it for a page that matters more than the old copies do.
  **The changelog's links.** Release notes written before the site moved link to its old host; `changelog`
  rewrites `OLD_SITES` to `SITE`, so the page sends no reader through a redirect. It is each tag's own script
  that makes its changelog, so this shows from the first release that has it.
  `website/root/` is copied to the tree's root as it is (dot files left out; a name the build makes itself is a
  problem): a search engine's ownership file (`googleXXXX.html`, `BingSiteAuth.xml`) goes there, with no change
  to the script. Do not put a README in it: it would be published.
  **Public roadmap.** `website/root/roadmap/` is the shareable overview at `/roadmap/`. Keep its short
  summaries in step with the milestones in `docs/public-roadmap.md` (the detailed plan at
  `/dev/public-roadmap/`). Move a topic's whole `details` element when its priority changes. Keep its
  id so that shared links still open it. Native disclosures work without JavaScript. The script opens
  the linked topic and adds copy buttons. `check_roadmap` checks the canonical URL those buttons use,
  each topic's unique id and local links and anchors after the dashboard build. `overlay_ui` adds the
  overview to release navigation that previously linked only to the detailed plan.
  `website/roadmap-card.html` is the source of the link preview.
  The all-versions build runs `scripts/compatibility.py` once after the root copy. Its template and
  initial public report live in `website/compatibility/`. The docs job refreshes the generated directory
  before deploy with Actions read access, including on Mondays after the weekly launch job. Only complete
  scheduled and catalog-triggered main reports reach it. The previous public JSON retains up to eight runs across full deploys.
  A manual dispatch with `rebuild_history` (`--refresh --rebuild-history`) skips damaged live history.
  An Actions outage allows a normal deployment to use the previous results or the first-run seed.
  `python3 scripts/compatibility-check.py` exercises the report handling offline. See
  [the dashboard guide](../compatibility-plan.md) for manual refreshes and the limits of the data.
  The 32-hex-digit `.txt` file there is the site's IndexNow key (public by design: a file whose content is its
  own name): after a release's deploy of the tree, or one made by hand, `announce` posts the sitemap's addresses to
  api.indexnow.org, which Bing and the other engines that take it share; Google does not, and reads the sitemap.
  A deploy for a push to main does not announce (the protocol asks for changed addresses only), and a failed post
  is reported and nothing more. Not checked before the first deploy to the domain: the engines fetch the key from the live site.
  **Hosting** (`website/firebase.json`, the `apksim-docs` entry). `/` is a 301 to `/latest/`: Firebase applies configured redirects before
  it looks for a file, so the tree's `index.html` (a meta refresh, for another host or a preview) is no longer what
  `/` answers with. `deploy` drops the redirect when it publishes a plain build, which has no `/latest/`. Of the
  header rules that match a path the last one wins (seen on the live site: the theme's fingerprinted CSS got the
  five-minute rule that followed the year-long one), so the short rule (`html`, `css`, `json`,
  `xml`, `txt`: `sitemap.xml` and `robots.txt` with it) comes first and `**/assets/**` after it. A page asked
  for by its folder address (`/latest/quickstart/`) matches neither and keeps Firebase's one hour.
  Pictures (`svg`, `png`, `webp`, `jpg`, `gif`) are kept for 30 days, and `site-assets/site.css` and the fonts
  for a year. That is safe because `finish_copy` (`stamp`) ends each address of site.css or a picture in a page
  with `?v=` and the first ten digits of the file's SHA-256: a changed file has a new address, which the page
  names once the browser's copy of the page is renewed (within the hour for a folder address, five minutes for
  one that ends in `.html`; until then the old page asks by the old address and is given the new file, as it
  was before). Only an address in a tag's `src` or `href` is stamped, and only one that stays inside the build.
  An address without the hash (a link preview's picture, a picture's address pasted elsewhere) can be up to 30
  days old. `check_tree` fails a tree whose `/latest/` pages name site.css without the hash,
  since that rule is a year. The playground's own files keep `no-cache`. An `.html`
  file under `site-assets/` is no page and is served with `X-Robots-Tag: noindex`. `cleanUrls` and
  `trailingSlash` are left unset: a folder address without its slash already redirects to the one with it.
  Checked with `firebase emulators:start --only hosting --project demo-apksim` on the built tree (no sign-in):
  `/` and `/?x=1` redirect, every other address answers as before.
  **The domain and the old address.** The site is https://apksim.dev: the domain is registered with Cloud Domains
  in the Google Cloud project `apksim`, its records are in the Cloud DNS zone `apksim-dev` there, and it is
  connected to the Hosting site `apksim-docs` (`www.apksim.dev` redirects to it). The site was first published at
  apksim.web.app, the project's default Hosting site `apksim`, which cannot be deleted or given another host's
  name; a `firebase.json` redirect is matched against the path only, never the host, so one site cannot send one
  of its hosts to another. Hence two entries in `website/firebase.json`, both published by every deploy:
  `apksim-docs` serves the tree, and `apksim` serves `website/old-host/` (a search engine's ownership file for
  the old address) behind 301s to the same path on the new host for `/`, `/latest/...`, `/dev/...`, `/X.Y.Z/...`,
  `sitemap.xml`, `robots.txt` and `versions.json`; any other old address is a 404. `apksim.firebaseapp.com`
  answers as apksim.web.app does. A plain build's `--deploy` publishes to `apksim-docs` only, and puts that one
  copy at the site's root in place of the tree: `/latest/` and every versioned address are 404 until the next
  deploy of the tree, so it is for a preview site, not for this one. The new Hosting
  site has default hosts of its own (`apksim-docs.web.app`, `apksim-docs.firebaseapp.com`) that serve the same
  files: their pages' canonicals, absolute and on `SITE`'s host, are what points them at the domain.
  Checked with the Hosting emulator on both entries (the redirects keep nested paths, trailing slashes and query
  strings; an ownership file answers 200). Search Console has the domain as a property verified by a DNS record
  (the `google-site-verification` TXT record in the zone), owned by a service account in the project, which
  also submits the sitemap.
  **Moving the site again.** Every address the build writes (canonicals, `og:url`, `og:image`, the JSON-LD, both
  kinds of sitemap, `robots.txt`'s `Sitemap:` line, the root `index.html`) is made from `SITE` in `docs-site.py`,
  and `overlay_ui` sets the same `SITE` in each tag's script, so old releases' copies are built for the new host
  too. In the repository: (1) `SITE` in `scripts/docs-site.py`; (2) `site_url` in `website/mkdocs.yml` (the script
  stops when the two differ); (3) the old site's redirect destinations in `website/firebase.json`; (4) the prose
  that names the site (`grep -rn "apksim.dev" . --exclude-dir=work`; most of it is `README.md`'s links). Not from
  the repository: connecting the domain to the Hosting site and its DNS records; the new host's property and
  sitemap in each search engine's console; and whatever names the site elsewhere (the repository's website field
  on GitHub, release notes already published, which the changelog page repeats). In a built copy the host is
  otherwise only in the changelog page (GitHub's release notes link to the site) and its entry in `search.json`;
  the version picker, `versions.json` and every link between pages are relative.
- `.github/workflows/ci.yml` (why it is cut up this way: "How long a pull request waits" below). `changes`
  (`scripts/ci-changes.sh`, which `release.yml` and `startup-gate.yml` ask too; `ci-changes-check.sh`, a quick check, holds
  its answer for a file of each kind) says what a change can affect and runs the personal-information check (of `main`'s commits:
  `.github/workflows/main-commits.yml`). `build` does not wait
  for it (it works out its own answer): the runtime, the test app with its target-28 build, and the Linux
  image with the GHCR BuildKit cache `ghcr.io/aglose/apksim-candidate:buildcache-amd64`. `quick-checks`
  (`scripts/run-quick-checks.py -j 4`) runs after it: add an image-free check to `CHECKS` there, not as a step in
  `ci.yml`. Of a failed check it prints the last 4,000 characters, after the failing lines (`FAIL`, `WRONG`, a
  traceback) from the part before them, each with the three lines above it and the indented ones below (`--self-test`, a quick check itself). `instrument-check.py` and `capacity-check.py` have a runner to themselves (`instrument-checks`, after
  `changes`): they check which processes run at once, which other checks beside them change. `minified`, beside `build`,
  makes the test app's R8 build and the Wear app, and `linux-minified` runs the checks that read them, then `share`. Then the `linux` legs, `app`,
  `timing`, `serve`, `replay`, `crawl`, `sweep`, `suites`, `options` and `tools`: what each runs is in
  `scripts/ci-leg.sh`, which runs one on any machine with Docker (`scripts/ci-leg.sh replay`). `affected` runs beside
  them when a change can reach it (all runs on `main`). `linux-smoke`, the required check, passes when `changes`,
  `build`, `minified`, `instrument-checks`, `quick-checks`, `linux` and `linux-minified` did and `affected` did or was
  skipped as not wanted. `linux-flutter`, after it, is the Flutter fixture's leg and not required ("Flutter in CI" below).
  - `scripts/ci-smoke.sh`'s parts are `app`, `minified`, `wear`, `timing`, `device`, `replay`, `bisect`, `crawl` and `sweep`
    (`crawl-check.py --part walk` and `sweep`), `evidence`, `serve`, `share` and `flutter`; `scripts/ci-tests.sh`'s, the
    androidTest suite with `--instrument`, are `observer`, `suites`, `options` and `tools`. Both run
    lanes side by side with `run_lanes` (`scripts/ci-lanes.sh`), each writing `lane-*.log` and ending with a `lanes:` line
    of seconds. `ci-leg.sh --check` (a quick check) fails for a part no leg runs and for a leg `ci.yml` does not name.
  - Lanes need host ports of their own: 7400-7410 and 7420-7435 in `app` and `timing`, 7470/7480/7490 in `device`,
    7491-7498 and 7510 in `replay`, but for 7496 in `bisect`, 7402-7406 in `serve`, 7408 in `share`, 7549 in `wear`. `drive.py` takes
    `APKSIM_DRIVE_TRIES`, so a probe of a free port skips the 20 s of retries.
  - What compares times or counts pictures must not share its cores: `timing`, `share` and `observer` run alone, and
    `serve`'s drag-window and sound checks one after the other before its lanes. On a full machine a decoder draws fewer
    pictures than it must, tests that follow the real clock miss their deadlines, `serve`'s drags see 4 video frames,
    and the test app's shader, drawn on the CPU, gives `share-check.py` 1 frame a second beside four other sessions
    instead of 7: each happened while the legs were packed.
  - A recording's steps wait for `settle` and then for a second one (`settle 10000 400 600`: the recorder draws a frame it
    skipped again 200 ms later), not for a time that is enough on an idle machine (`still` in `replay-check.py`): a replay is compared with the last frame recorded before each step. The sign-in's 0.6 s after
    each tap kept a text field's label half way through its animation when five lanes shared an arm64 runner, and every
    replay of it "diverged at point 4" by the same pixels. With the recording held to 0.6 of a core (`docker update
    --cpus`) the old waits fail each time, the new ones leave no pixel, nor at 0.35.
  `test-cpu-gate` (with the `build` job's image and the anchor's from GHCR, after `linux-smoke`; on pull requests only for
  what most of a test run's CPU goes to, `cpu` in `ci-changes.sh`, on `main` always) runs
  `scripts/test-cpu-gate.py --advisory`: a summary and a warning, never a failure, until about 30 jobs have shown
  the runner's spread; deleting `--advisory` makes it fail (docs/test-cpu-gate.md "Making it required").
  `changed-lines` (issue 821, PRs that change the test app's own sources, after `linux-smoke`, informational) runs the debug suite in
  three containers, each with its own coverage and test-output folders. Keep retries with their shard so a retry cannot
  hide another shard's absence. `coverage-diff.py` merges even after a failed run, marks it partial and writes the job
  summary and `coverage-diff` artifact. A depth-two checkout includes the base parent of the merge commit the APK came
  from. Checked on a three-shard Mac run and the diff of PR 831 against JaCoCo XML (docs/coverage.md).
  `build-arm64`, `linux-arm64` (`app`, `serve-tests`, `device-replay`, `crawl`: all of `ci-smoke.sh`'s parts, `flutter` in `crawl`, and the suite) and `linux-smoke-arm64` (the arm64 image built on an arm64 runner with `buildcache-arm64`, then checked in four parallel legs; on pull requests after `linux-smoke` and only when natives, the image, the Gradle build, a native fixture or the scripts these jobs run change, always on `main`; not required, but `release-checks` is, and it runs every part but `flutter` on the arm64 image when `docker/Dockerfile` or the image's build changes).
  `.github/workflows/startup-gate.yml` runs
  `startup-gate` on an Apple Silicon runner (`macos-15`, or a self-hosted Mac while the `STARTUP_GATE_RUNNER` repository variable is set; caches `work/jdk-24` on GitHub-hosted runners only, takes the runtime's libraries (`work/lib`, `work/runtime/lib`) on every Mac from the cache the Linux builds fill (a self-hosted Mac that is a fresh virtual machine for each job fetched them from Maven Central every time, and got 429s), trains the anchor while this commit builds, packages with `APKSIM_PACKAGE_DIR_ONLY=1` to skip tar/untar, snapshots fresh APFS clones of the newly trained homes for `footprint-gate` when both gates name the same anchor release; the Mac's job-started hook, `scripts/runner-job-started.sh`, lets through only this job and, on pull requests and a release branch's manual run, `release.yml`'s `package`, which `PACKAGE_RUNNER` sends there, and refuses forks: docs/startup-gate.md). ci.yml's `changes` job skips the build, test and Mac jobs for a pull request or push to `main` that
  touches only Markdown, `.txt`, `docs/`, `.claude/`, LICENSE or NOTICE, and startup-gate.yml's `gate-changes` skips `startup-gate` for one that touches
  nothing a packaged Mac launch is built from (only the test app, `docker/`, `native/linux/`, CI's check scripts or
  Python tools; skipped jobs count as passed for the required checks, which a workflow path filter would leave pending).
  A new push cancels a pull request's older run. On `main` the run that is going is finished and the newest push waits for it (scoped by `event_name`, so a push never waits for or replaces a manual `workflow_dispatch` run).
  `.github/workflows/retry-hosted-runner.yml`: when a `ci`, `startup-gate` or `release` run of a push to `main` or of a pull request
  completes, if its commit is still `main`'s or an open pull request's head, `run_attempt < 3`, and every non-success/non-skipped
  non-gate job was cancelled with `"not acquired by Runner of type hosted"`, reruns the failed jobs (`gh run rerun --failed`);
  when only a fork Mac job missed its runner, reruns its routing prerequisite and dependents so a fresh
  reservation can take effect. Never reruns real test/build failures. GitHub gives up on a job after about 25 minutes without a Mac, and a pull
  request's `release-checks` was then red until somebody looked. It does the same for a release's two runs of
  release.yml: the tag's push (`notarize`; dropped three times for v0.103.0), while the tag is still on that commit
  and has no newer run, and the publishing (`tap`, `image-latest`), while that release is the latest; those two also
  stop by themselves when a newer release was published while they waited. A tag's jobs look again for a release of
  that tag before they push an image or make a draft: it may have been made by hand while they waited. A `check` leg
  of the tag's that really failed leaves `notarize` to a rerun by hand. The file on `main` is what runs, for pull
  requests too.
  The Linux build action uses the runner’s JDK 17 for Gradle when available. It gets Temurin 17.0.21.1+2 when
  missing and 24.0.2+12 for the runtime directly from the releases on GitHub, checking the x64 or
  arm64 SHA-256 before extraction. The Adoptium lookup API was offline while the archives were still available.
  For a reviewed same-repository PR, an operator can reserve a disposable Mac for either `startup-gate` or
  `mac-native` by head SHA and attempt (`MAC_STARTUP_GATE_<sha>_<run>_<attempt>` or
  `MAC_NATIVE_<sha>_<run>_<attempt>`, docs/startup-gate.md). This takes precedence over the usual runner.
  On a reviewed fork head, a separate disposable runner can take the first run or a retry of either job or `release.yml`'s
  `package` when its `route-*` job finds a temporary repository label for that PR, head, job, run and attempt.
  Without a match within a minute the job uses GitHub. `scripts/check-fork-routing.py` runs each lookup with a
  stand-in for GitHub, including a late reservation and fallback. The guest hook checks the approval before checkout. The persistent hook still refuses all forks.
  `mac-native` (by default on `macos-15`; after `build`, for its APKs; its later checks run after one that fails too; on pull requests only when `native/`,
  the Java of the loader, `/proc`, file descriptors, `android.system.Os`, `JsSandbox` or GLES (`gl/Gl`; `loader_re` and `jsengine_re` in scripts/ci-changes.sh list the classes), service plugins, the fixture libraries or their tests, MediaCodec's encoders, indexed video retrieval, `XmlSaxTest`, `PdfRendererTest`, `PdfDocumentTest`
  or the standalone engine and its tests (see “Cross-engine checks”) change, always on `main`; not required): `setup.sh --no-train`
  with no SDK in sight, as release.yml's `package` job builds, then `native-loader-check.sh` (with `NativeEglTest` and
  `GlesTest`'s multisample case on the runner's emulator's ANGLE, whose build it prints), `nativeactivity-check.py`,
  `jsengine-check.py` (webview.md "androidx.javascriptengine"), `MediaCodecsTest` (media.md "Encoders"), `MediaFilesTest` (VideoToolbox batches, which Linux decodes one picture at a time)
  `XmlSaxTest` (macOS's Expat), `PdfRendererTest` and `PdfDocumentTest` with `-e pdf true` (rendering.md "PDF pages"). Its first runs here found
  the timerfd race native.md describes.

  `.github/workflows/issue-claims.yml` runs [issue claims](../../CONTRIBUTING.md#claim-an-issue)
  on new issue comments. One repository-wide `queue: max` group serializes commands so claims on
  different issues share the outside contributor limit of three active tasks. A rerun cannot replay a claim. `scripts/issue-claims.mjs` reads the
  current assignment and verifies changes. Only the repository owner can use `/unclaim @username`
  to release someone else. The action compares the numeric GitHub account IDs on the event and
  removes only the named login from the live assignee list.
  Only default-branch code runs with issue write permission. A manual GitHub assignment bypasses
  this queue, so maintainers should use the commands too. GitHub allows multiple manual assignees.
  The board at `website/root/contribute/` shares the eligibility rule and reads the public issues
  API without credentials. It drops stale results on errors, including rate limits. The assignment
  coordinates contributors and does not restrict who can open a PR. `node --test scripts/issue-claims-check.mjs`
  exercises queued requests, handoff and manual assignment races offline.

  `.github/workflows/outside-approval.yml`: sets the required `outside-approval` commit status
  (`scripts/outside-approval.py`, `--self-test` in the quick checks). GitHub's approval count cannot depend on the
  author, so the count stays 0 and this status passes when the author has write access, and otherwise once a
  collaborator with write access approved the current head and none still asks for changes; a push needs a new
  approval. Each run looks at every open pull request. It runs on `workflow_run`, with main's code only, after
  `outside-review.yml`, which marks that a pull request was opened, pushed to or reviewed, because a fork's own events
  get a read-only token (GitHub refuses `pull_request_target` on public repositories by default: `startup_failure`).
  It also runs every half hour, for what no event reports (a pull request with conflicts, a fork's run still waiting
  to be let start, a change of who may write); `gh workflow run outside-approval.yml` does not wait for that. A bot's pull request counts as outside. Two
  open pull requests with the same head commit share one status, which waits while either does. Not covered:
  whoever is on the ruleset's bypass list can still merge without it.

  `.github/workflows/art-support.yml`: sets the `art-support` commit status the same way (`scripts/art-support.py`,
  `--self-test` in the quick checks). A pull request that changes `runtime/src`, `runtime/stubs`, `native/`, a launcher or
  `build.gradle.kts` has to change `art/` too (its tests aside), or say `ART: shared: WHY` or `ART: not needed: WHY` under
  "Both engines", or have the label `art-later` from a maintainer. It sees only that a reason was given; whether it is
  true is the reviewer's to judge. It runs after `outside-review.yml`, after `art-edits.yml` (a changed description or
  label) and every half hour, and reads all open pull requests in one GraphQL request. Pull requests
  opened before 2 January 2027 pass. One that changes ART alone is not asked about the default engine.
  The separate follow-ups job runs main's `scripts/art-followups.py` after label or description edits and on
  scheduled or manual runs. It checks open and merged PRs labeled `art-later`. An explicit `ART follow-up: #123`
  line reuses an issue in this repository. Otherwise it creates a labeled issue with a marker for the PR number.
  Keep the label and marker on closed trackers so retries find them. Use `--dry-run` to preview a scan.

  `.github/workflows/agent-review.yml`: sets the `agent-review` commit status (`scripts/agent-review.py`, `--self-test` in
  the quick checks): an agent reviewed the pull request's current change and left nothing serious open, so whoever
  approves it can look at its scope and fit alone. `scripts/agent-review.py post` writes the receipt, a comment with the
  commit, the verdict and the findings' counts and notes. `.github/review-policy.json` says whose count: an owner's for
  every pull request, a listed contributor's for their own, and Codex's app for all, from the state it keeps in its
  summary comment. Files under `owner_only` (CI, releases, the sandbox, agent instructions, these rules) take an owner's receipt. A receipt holds for
  the change, not the commit: after a rebase the two diffs are compared without line numbers, and a file main left
  alone must come out the same. A diff too large for GitHub to serve, a binary file main changed too, or another base
  branch needs a new review, and so does going back to an older main. A pull request GitHub gave no answer about keeps its status, and the run fails. With `enforce` false the status always
  passes and its text says "Not required yet" and what is missing. To require it: set `enforce` to true, and once every
  open pull request has the status, add it to the ruleset.
  A script that a workflow starts to run with a secret or a write token belongs in `owner_only`; nothing checks that.
  Not covered: a receipt proves who posted it and for which commit, not that the review was good or which model ran it,
  so no model is recorded. A pull request's author can resolve Codex's threads, and that may be all Codex goes by;
  anybody may also be able to ask Codex for a narrow review. In a file main changed as well, a change moved between two places that look
  alike is not noticed. Two open pull requests with the same head commit share one status, which waits while either
  does. A changed base branch is noticed at the next run, within half an hour. If Codex changes its summary's format, its reviews stop counting.

  `scripts/pr-turns.py` lists every open pull request by whose turn it is (an owner to decide, an agent, the author, CI)
  and what they have to do, the longest wait first; `--json` for scripts. It only reads, keeps no state and judges no gate
  itself: the required checks come from the ruleset, the approval and the review from the two statuses above, whose
  texts its `--self-test` takes from the scripts that set them. Why: of 60 pull requests merged up to 29 December 2026 the
  owner's took 3.9 hours from opening to merge in the median and contributors' 42.5, 32 of them before the last CI run
  began, in rounds of review and pushes; of the 32 open that day some waited days with nobody aware that it was their turn.
  An owner's comment newer than the author's last push or word counts as a question to the author, whatever it says. A
  required check missing 3 hours after the push counts as stuck.
  `pr-turns.py since N` is for the second look: git brings the commit an owner last approved, reviewed or commented on to
  the main the branch starts from now (`git merge-tree`, in a folder of its own, no checkout), and the diff from there to
  the head is what the author did. Files whose conflicts somebody resolved are shown against both sides, so a line of
  main's that was dropped is seen, then named and shown once more since that look, as taking what git left would show nothing. A plain comment names no commit, so it counts only when no approval,
  review or receipt does, and the head it was about is told by when GitHub first ran something on it: a commit's own dates
  are its author's word. Control characters in a title or diff are spelled out (`<U+001B>`), as they could hide a line. **An approval is not carried over a
  rebase**, on purpose: in 13 pairs of an approved commit and the head that was merged, 12 had conflicts to resolve and
  the other an edit, so neither this comparison nor `agent-review.py`'s would have kept one.

  `scripts/pr-merge-docs.py` says which of the owners' pull requests are ready and change only documentation pages, and
  with `--merge` merges them, as the project squashes and only at the commit it looked at. It asks for more than the ruleset: every job on the head passed (`docs.yml`'s build is not
  required), and an owner's receipt, evaluated then and not read from the status; a review by Codex alone is not enough.
  Nothing runs it by itself.
  `.github/workflows/visual-diff.yml` (`goldens`) holds only the guard for committed goldens, which labelling a pull
  request runs again; the screens are drawn by `ci.yml`'s `visual-diff` (docs/visual-diff.md, `scripts/ci-visual-diff.sh`).
  `.github/actions/linux-build` keeps two things in Actions' cache, whole, under a hash of what they are made of: the
  runtime's libraries (`gradle deps` and what `build.sh` relocates) and the test app's APKs. With both found there no Gradle
  runs. Only what `main` saved is there for every pull request; a pull request's own is there for its next pushes. A
  changed version, or any file under `testapks/composeapp`, is another key. Without them Gradle's own cache matters:
  Maven Central answered 429 to jobs that had none (21 December 2026: 8 of 200 jobs).
  `.github/workflows/corpus.yml` (docs/corpus.md "The baseline"): nightly and by hand, `linux-build` (no test app),
  `corpus.py --selftest`, then `corpus.py` over `scripts/corpus.json`, red for a finding `corpus-baseline.json` lacks;
  beside it `mac-imports`, the imports alone against the Mac's shim. The `launch` job (weekly, on main catalog pushes and by hand): the image
  built, `corpus-run.py --selftest`, then every app launched in it, red when one drops below `corpus-run-baseline.json`
  twice or is not there. `corpus_journeys.py` validates `scripts/journeys/APP/TASK.json`, invokes the image's
  `journey.py` twice with fresh offline installs and folds bounded JUnit outcomes into the launch JSON.
  The 50-app catalog includes journeys for apps that cannot launch. Each completed pair is saved before
  moving on, so even a timeout at the one-hour journey limit preserves earlier results. Changes to the
  runner also trigger collection on main. The launch baseline is independent. `docs.yml` refreshes on completion of the upstream main push run.
  None is a required check; the reports are artifacts either way.
  `.github/workflows/throughput.yml` (by hand only: `gh workflow run throughput.yml -f rounds=3 -f arms='one shards groups'`):
  `testapp` builds the two APKs, then `linux` (`ubuntu-24.04` and `ubuntu-24.04-arm`, the image built from ci.yml's BuildKit
  cache, `throughput.py` in one container beside `instrument.py`) and `mac` (`macos-15`, built and cached as `mac-native`,
  then trained) measure the test app's suite. The table is each job's summary, the JSON, logs and JUnit XML its artifact.
  Not run yet: GitHub starts a dispatched workflow only once the file is on `main` (checked with actionlint).

## Main failure triage

`main-triage.yml` listens to failed main pushes, checks out only main's `scripts/main-triage.py` and has read access.
The optional webhook is the `MAIN_TRIAGE_URL` secret in an environment named `main-triage`, restricted to the main
branch. It receives only the workflow name and run id. The receiver must independently check the current failures
before doing anything. A run that went green, an old attempt, a PR and a cancellation replaced by the next push
need no repair. Deduplicate deliveries by run id at the receiver. Consecutive failures of the same step
can be different regressions. Advisory-only failures wait for the periodic sweep. `mac-native` is not one of them:
a release tag needs it (releases-and-linux.md "Release branches"). Run the script without arguments
with authenticated gh for a periodic second look, including repeated failures and scheduled checks.

The script distinguishes an unavailable hosted runner by its annotation, leaves retries to retry-hosted-runner.yml
and reports a real failure alongside a cancellation. It leaves out aggregate gates when their dependencies failed.
A category directs investigation, never a reason to change code or retry by itself. No model reads the logs for
routing. `scripts/main-triage-check.py` checks the selection and payload with fake Actions responses.

## Targeted Linux PR checks

`scripts/ci-pr.py plan` in the build selects a subset of the nine Linux legs for narrow changes, taking the union
over paths (including both sides of a rename). Every other job stays, including privacy, quick checks, the minified
app, startup and release checks. All subsets keep app smoke, the observer, replay and the whole device suite. Unknown paths,
mixed changes outside the list, native, translator, sandbox and startup internals keep all nine. A bad diff fails the
build. `scripts/ci-leg.sh --check` gets the complete list from the selector.

Set the repository variable `FAST_PR_MODE=enabled` to allow a smaller set on the first attempt of a same-repository
PR. The build checks the last completed, non-cancelled push for ci, main-commits, startup-gate and release on main.
Failure or no evidence keeps all legs. A reduced run checks again at linux-smoke and blocks if health has changed.
Re-run **all** jobs to restore the full matrix. Unset the variable to turn off selection for new runs. Forks, main,
tags and manual runs always select all legs. The release gate checks the full list independently.

When all legs run on an eligible diff, linux-smoke compares the completion times of the proposed and full sets of
dependencies and flags a missed failure. This estimates Linux time only, without predicting runner contention.
Before widening the list, replay the paths against recent PR runs and check failed jobs across **all** attempts,
including cancelled runs. Compare timings only for matching job layouts. The Dec 19–26, 2026 replay found 32
eligible runs out of 674 internal runs. One failed sign-in replay on a change to crossapp-check.py passed on retry,
so every subset keeps replay. The 12 completed runs with the current layout showed a median finish advantage of
zero seconds. Fewer jobs can free runners even when the same job finishes last. Offline tests in `scripts/ci-pr-check.py`.

## How long a pull request waits

From a push to every required check green: a median of 26.4 minutes before 22 December 2026 (quarters 17.2 and 32.1, the
runs GitHub still had), 14 of them work on the longest path and the rest waiting for runners. The account runs 20 jobs at
once, 5 of them on Macs, for every branch and `main` together, so a job no required check needs still delays one that is.
What was changed, and what keeps it short:

- **The longest path is `build`, then one leg.** `build` does not wait for `changes`. Its Gradle work comes whole from
  Actions' cache where neither the libraries nor the test app changed, the image's cached layers are pulled while the runtime compiles (`ci-builder.sh`,
  `docker-build.sh --prefetch`). While Gradle still builds a changed test app, the layers that need only the runtime are
  built (`docker-build.sh --prebuild`: the flattened framework jar), and the image goes from BuildKit to a compressed file without Docker in between
  (`docker-build.sh --save`). A leg reads that file into Docker while it downloads, in parallel ranges
  (`ci-load-image.sh --artifact`, `ci-fetch-artifact.py`): `actions/download-artifact` took 8 to 60 s before the loading,
  another 15, could start.
  `affected` waits for `build` and for the broken test app (`affected-apks`), which comes whole from the cache too: built
  each time, 80 to 190 s, it made `affected` end after every leg.
- **Classes are translated once.** A container starts from the image, whose class cache was empty: each of a leg's ~50
  launches spent about 6 CPU-seconds translating the same APK (10.2 against 3.7 for a first launch). `build` translates the
  test APKs once (the Dockerfile's `ci-classes`, `docker-build.sh --classes`) and `ci-load-image.sh` lays the packs over
  the image as `apksim:ci`. `apksim:shipped` is the image as released: the first launch, the first launch of the minified
  app, the whole suite in one process and code loaded at run time are checked on it (`SHIPPED_IMAGE`). The packs are for
  this runtime alone (their folder is its hash), so stale ones cannot be used.
- **A changed test app is built without R8 first.** 29 of the 66 code changes before 22 December changed the test app's
  sources, so for almost half the pull requests the cache above misses. Everything built together then took up to 7
  minutes, before any leg could start: R8 alone 2.5, and the release lint Gradle runs beside it 2 more. The debug apps take
  1.5 after a change of the app's sources (4 cores, Gradle's own cache filled). So the R8 build is a job of its own
  beside `build` (`minified`: 5.2 minutes on its first run), without the lint; its cache key leaves out `src/androidTest`,
  which it does not contain. Only `linux-minified` waits for it, a leg with half a minute of checks, and then `share`'s
  45 s, which must run alone: after `timing`'s 165 s they made that leg the longest (4.0 minutes at the median of 11 runs;
  the next, `serve`, 3.5).
- **Nine legs of about the same length.** The longest decides. On GitHub six had 184 to 210 s of checks each; nine had
  102 to 196 on their first run, after which the bisect part moved from `replay`, the longest, beside the sweep. Each
  leg also spends about 45 s on its runner's start and on fetching the image, and takes one of the 20 places, so a new
  check goes into a leg with room, beside something that waits: look at the `lanes:` lines of a run first. Most checks
  wait more than they work: the app leg, one session of five minutes for the most part, kept 1.1 of its 4 cores busy,
  and is now seven sessions beside each other. A check of several independent parts takes one to run (`replay-check.py
  --part`, `crawl-check.py --part`, `serve-check.py --rejoin-only`), so that its parts can be lanes or legs.
- **`release-checks` is required too**, and a pull request that changes `docker/`, the build action or `release.yml` (17 %
  of the code changes) waited longest for it: `changes`, `apks`, `image`, then eight minutes for half of the suite with a
  process per test on x86_64. Now `apks` reads the diff itself, the images are built as `ci.yml` builds them, the legs
  run on the image with the classes translated (after a promotion `ci-load-image.sh --image` fills them in 12 s), and
  the suite is in four shards on arm64. On x86_64 a pull request runs a fifth of it: `ci.yml`'s `suites` runs all of it
  on that image, and in ~60 releases a tag's legs never failed what a pull request's had passed.
- **Nothing advisory before `linux-smoke`.** `test-cpu-gate`, `visual-diff`, `changed-lines`, `mac-native`, the Flutter
  jobs and the arm64 jobs start after it on a pull request; `affected`, `test-cpu-gate`, the Flutter and the arm64 jobs run only for changes that can reach them.
  `affected` runs for every change to the device tests too, 28 of `main`'s last 66 commits: it runs them all, and a new one
  that notices a file it breaks would otherwise fail on `main` first. A job
  after `linux-smoke` needs `!cancelled()` in its `if:`: without a status function GitHub skips a job when any job it
  needs, directly or not, was skipped, as `affected` often is.
- **No job waits for another of its run inside a runner.** `quick-checks` once started beside `build`, and the release's image and Mac
  jobs beside `apks`, to compile the runtime meanwhile, then waited for the other's APKs. With runners to spare that saved
  a minute. On a busy day the other job was still queued: 47 `build-arm64` jobs of one day spent 368 minutes of runners
  waiting, and some reached their 30-minute limit. Such a job `needs:` the other.
- **`startup-gate` stops when it knows.** A commit well within its budget is accepted before the 20 rounds are over
  (docs/startup-gate.md); one near or over it is measured as long as before. The anchor is fetched and trained in the
  background from the job's first step, at a low priority; launches that only warm up run on both sides at once.
- **What is advisory waits for its turn.** After `linux-smoke` those jobs still took runners from the pull requests that
  were not done. Each kind now has a queue that all pull requests share (`concurrency` with `queue: max` on the job:
  `advisory-changed-lines`, `-test-cpu-gate`, `-visual-diff`, `-mac-native`, and `-arm64-…` for each leg, the image's build in
  `app`'s, and `-flutter`), so they hold 9 of the 20 places at most; `flutter-apk`, seconds long, has no queue ("Flutter in CI"). A job in a queue holds none, and none is dropped (up to 100 wait).
  Replayed (below), the small ones were done 3 minutes after the pull request's green in the median and within 11 in 9 of 10,
  the arm64 legs after 14 and 66 minutes (without queues 11 and 24): **wait for them, or look at `main`'s, after a change they are the
  only check of.** Two arm64 queues in place of four made that 34 and 113, for a third of a minute of the others' time.
- **`main` has queues of its own** (`github.event_name` in the group's name). In the pull requests' queues its run
  stayed open for an hour or two, and the next push waits for all of it: a merge that breaks `main` was seen after 36
  minutes in the median and up to 196. With its own it is 27 and 73.
- **A job that waits for a reserved Mac takes no turn** (`mac-native`; docs/startup-gate.md): a turn begins before there is a runner,
  so a reservation for a Mac that has gone would hold the queue for up to a day.
- **`main`'s run is finished, with three legs at a time.** Each push to `main` cancelled the run before: 105 of the 137 runs
  of 20 to 22 December did not finish and 26 passed, so the runners they took checked nothing. Now the newest push waits
  for the run that is going, and `ci-changes.sh` compares it with the last commit whose run of that workflow passed, not
  with the push before, so what was left out or failed is checked then. Nobody waits for `main`'s legs: `max-parallel` 3 (a release's tag runs them all at once).
  What must be read for each push, the commits' messages and addresses, is `main-commits.yml`, which has no queue. The test
  app's cache, which pull requests read, is filled by `release.yml`'s `apks` too, with the same key, as that starts at once.
- **`startup-gate` is a workflow of its own.** GitHub re-runs a failed job only when its whole run has ended. A Mac that
  never came (retry-hosted-runner.yml asks again) or a failed check then waited for the rest of the run, now with
  the queues above in it.
- **The release's images are built for what makes them.** Of 136 pull request pushes that built and checked both, 24 had only
  added a script to the image, by its name in the Dockerfile, and 26 had only changed `apksim compat`. The names are in
  `docker/scripts.list` now, which does not count (`shipped-scripts-check.sh` fails the image's build, so `build`, when a script
  that a shipped one loads is not in it), and a change of `compat` builds the arm64 image and runs the one leg that reads its
  report there (it looks at the APK's libraries for its own architecture; ci.yml's `app` leg reads the other). Both still run in
  full on what a tag promotes.
- **Not packed tighter.** Nine legs as seven would save the average pull request a minute. The legs were measured on 4
  cores with nothing else running: `sweep` kept 3.4 of them busy, `replay`, `tools` and `suites` 2.6 to 2.9, `app` and `serve`
  about 2. Seven legs would need three quarters of every core for the whole leg, and the checks that fail on a full machine (above) then
  cost more than the minute: a pull request with a job run again waited 146 minutes on average, one without 47.
- **The same suite, or walk, is not run for each question.** The run with two tests that end their process is also the
  sharded run (`ci-tests.sh`, `suite_sharded`). `crawl-check.py`'s second walk is also the one with `--record-deps`, its
  allow-list is matched against the full sweep's findings and walked with for one perturbation, and with `--quick` it has no
  walk that only prints a time. `affected-check.py` breaks its three files in one build and runs the broken suite once, which
  is also the run in shards balanced by time.

The numbers after the changes are replays, not measurements: a simulator ran the pushes of 20 to 22 December 2026 through
these job graphs, with the jobs' measured lengths and 20 places. Measured in those days, from the push to every required
check green, runs again included: 83 minutes on average, 50 in the median (149 pushes that ended green). Replayed, for one
attempt each: 45 with the workflows of 20 December, 14 with the shorter legs alone, 13 with what is above (10 in the median, 28 for
the slowest tenth; 12 before `affected` ran for device tests again), and 7.5 with 40 places (GitHub Pro). It does not know how long GitHub takes to find a Mac, which on 22 December was 7 to 19 minutes in the
median and for some jobs never.

Since 30 December 2026 the review comes before the first push (AGENTS.md "Git and pull requests"). It used to start at `gh pr create`, beside
CI, so its fixes threw away a run that was going. On 29 and 30 December 2026, 215 of 360 pull request runs of `ci.yml`
were cancelled, and in a sample of 111 runs the cancelled ones had used 54 % of the runner minutes. Of the 132
cancelled pushes whose commits could be compared, 98 were followed by a new commit on top, 12 minutes later in the
median, and 10 by a rebase alone. How many of the 98 were for a review is not known (7 say so): count the cancelled
runs again some days after the change.

Not done: Macs and runners are the account's. With 40 jobs at once (GitHub Pro) the same replay gives 7.5 on average;
with no limit it would be under 7, which is `changes`, `build` and one leg.

## A self-hosted Linux runner

The repository variable `LINUX_RUNNER` (JSON, as `STARTUP_GATE_RUNNER`: docs/startup-gate.md "A self-hosted Mac") sends
`ci.yml`'s `minified`, `instrument-checks` and `quick-checks` and `release.yml`'s `apks` to a self-hosted x86_64 Linux
machine, for the first attempt of pull requests from this repository's own branches (`apks` of a release branch's candidate too, and
`ci.yml`'s three of a release's tag):

```bash
gh variable set LINUX_RUNNER --body '["self-hosted","Linux","X64"]'   # use the machine
gh variable delete LINUX_RUNNER                                       # back to ubuntu-latest
```

These jobs compile or check without the image, so little goes through the machine's own connection. `changes` stays on
GitHub's: it reads a secret. A job sent there waits while the machine is off. Delete the variable first, then cancel the
run and start it again: another attempt always uses GitHub's runners. The four jobs read no repository secret, but each
holds a job token: keep it read-only (`contents: read`).

The machine needs what the jobs take from `ubuntu-latest`, but no `sudo`:

- the Android SDK with `ANDROID_HOME`, its licences accepted (Gradle fetches a platform that is missing);
- JDK 17 as `JAVA_HOME_17_X64`;
- on the `PATH`: a C compiler, `git`, `curl`, `python3`, `node`, `unzip`, `xz`, `zstd` and `gh`;
- Chrome (or `APKSIM_CHROME`): without it `appmap-check.py` skips its page and still passes, so the required check says
  less than on GitHub's runner;
- memory for `minified`, whose R8 may take 6 GB: an 8 GB virtual machine without swap had a process killed (the build
  still passed), and none with compressed swap in memory (zram).

The list is from reading the jobs' scripts, so compare a first run there with GitHub's before trusting it. Give each job a
fresh virtual machine with a just-in-time runner, throw it away after the job, and keep it off the machine and its network
from outside the guest.

As on the Mac, the condition in the workflow is only routing. What keeps forks off the machine is its job-started hook,
`scripts/runner-job-started.sh`, which refuses every other job there. Install the hook before setting the variable, check
once on the real runner that it refuses (docs/startup-gate.md "Check the hook once", with this machine's labels), and copy
it again whenever it changes.

### Image jobs on a self-hosted machine

A second variable, `LINUX_IMAGE_RUNNER` (JSON, a label or a list), sends `ci.yml`'s `linux-minified` and the legs `app` and
`suites` of `linux` to a self-hosted x86_64 Linux machine with Docker: first attempts of pull requests from this repository's own
branches only, and never a tag's. Another attempt uses GitHub's runners. Unset, nothing changes.

```bash
gh variable set LINUX_IMAGE_RUNNER --body '["apksim-image"]'   # labels no other runner carries
gh variable delete LINUX_IMAGE_RUNNER                          # back to ubuntu-latest
```

- **Labels of its own.** GitHub gives a job to any runner that has all the job's labels: a runner with
  `self-hosted, Linux, X64, docker` would take `LINUX_RUNNER`'s jobs too, and its hook would kill them. Register it without
  the default labels (`config.sh --no-default-labels --labels apksim-image`, or a just-in-time configuration with only that label).
- **A machine of its own.** Docker makes a job root, so nothing inside the guest protects anything: a new virtual machine for
  each job, kept off its host and the network from outside it. An empty file `image-jobs` beside the installed hook makes
  `scripts/runner-job-started.sh` let through these jobs and no others; without it, it refuses them.
- **It needs** Docker, `zstd`, `curl`, `python3`, a JDK 17 or later as `JAVA_HOME` (`app` compiles the JVM client outside the image; `linux-minified` fetches a JDK 25 for its plugin)
  and the Android SDK's `adb` with `ANDROID_HOME`, 8 GB of memory for `suites`
  (a peak of 7.3 GB was measured; 4.1 for `app`, 1.1 for `linux-minified`), and a connection that fetches 830 MB for each job in about a minute.
- **Why these.** They are among the longest legs. On a 20-thread desktop their checks took 4.5 minutes (`app`, GitHub's 6.8), 4.5 (`suites`, 5.9)
  and 5.0 (`linux-minified`, 5.2), and loading the image 1 rather than 0.6. What is saved is mostly the wait for a runner.
  `timing` and `test-cpu-gate` compare times and were not tried there; `build` holds a token that writes packages.

## Agent review and PR workflow

Local tool-use rules for agents reviewing diffs, tracking pull requests and running local scripts (without changing
launcher defaults or adding runtime dependencies):

- **Batching known review reads** (`.claude/agents/pr-reviewer.md`). Resolve the review head commit once
  (`headRefOid` from the PR snapshot, or `git rev-parse HEAD` in a worktree); do not cache mutable branch refs across
  sessions or pushes. Run independent context reads in parallel where the host supports it. When shell reads run one at
  a time, group known short ranges at that pinned commit into one bounded call rather than repeated single-range calls:
  read each tracked file once for multiple ranges, and prefer a simple bounded batch (such as `git cat-file --batch`
  over pinned object specs) across multiple files before adding a dedicated tool. Label every path and range, check
  each read for failure (`pipefail` when piping `git show` to `sed`; `git cat-file --batch` exits 0 for a missing path
  and prints `<spec> missing`), distinguish missing files from empty ranges, bound output size and fall back to smaller
  batches on truncation. Keep the full diff, mandatory `AGENTS.md` / `.claude/rules/*.md` / `docs/internals/*.md`
  reads, privacy checks (`scripts/hooks/check-private`) and follow-up reads for missing context. (On a Mac, synthetic
  3-line slices compared against separate sequential tool calls dropped from 702.5 ms to 230 ms median when chained in
  one call and to 44 ms when read from one blob for 16 ranges of one pinned file, and from 750 ms to 130 ms for 12
  distinct files via one `git cat-file --batch` call.)
- **PR metadata, checks and completion notifications.** Take one initial PR snapshot with
  `gh pr view N --json title,body,files,headRefName,headRefOid,baseRefName,state,statusCheckRollup` instead of separate
  metadata and check-status calls. Keep `pr-reviewer` strictly read-only and non-polling. In the owning session, when
  blocked waiting for CI checks or review, prefer the host's completion notifications or PR watch over repeated polling
  (`sleep` loops or repeated `gh pr checks` calls); exempt skills that explicitly require a foreground watch (such as
  `.claude/skills/release/SKILL.md`), and allow one `gh pr checks N --required --watch` call when the host has no PR
  watch. Preserve every required gate (`linux-smoke`, `startup-gate`, `release-checks`, `art-support`, `outside-approval`, and the
  `pr-reviewer` pass). Do not reuse a cross-session status cache and do not enable GitHub auto-merge
  (`.claude/hooks/guard-command.py` blocks `--auto` because it squashes with the account email instead of the noreply
  address). On completion, take one fresh read of the PR
  (`gh pr view N --json headRefOid,state,mergeStateStatus,statusCheckRollup`) to verify `headRefOid` still matches the
  reviewed/pushed commit and that all five required check names (`linux-smoke`, `startup-gate`, `release-checks`,
  `art-support`, `outside-approval`) are present on that head and have passed or been skipped by CI (some required checks appear late).
- **Local jobs: fewer empty continuation turns.** Keep host-specific wait defaults outside the `apksim` launcher and
  shared runtime. For local builds, checks and scripts (`build.sh`, `train.sh`, `run-quick-checks.py`, `*-check.*`),
  request a longer bounded first wait (for example 10–15 s) only when no independent work or interactive input is
  pending, instead of repeated 1 s continuation loops. Preserve streamed progress output, cancellation and the final
  exit status so immediate failures, early actionable output and interactive prompts still surface promptly. Do not use
  this pattern for PR or CI monitoring; use host completion notifications / PR watch there instead (or a single
  `gh pr checks N --required --watch` when a skill requires a foreground watch or the host has no PR watch).

## Flutter in CI

`flutter-check.py` runs on the Flutter fixture (`testapks/flutter-fixture`, test-app.md) in the Linux image, where Mesa draws. Two jobs:

- `flutter-apk` has the fixture's two release APKs (arm64 and x86_64, 36 MB). They come from Actions' cache under a
  hash of `testapks/flutter-fixture`, its `build.sh` included, and go on as the artifact `flutter-fixture`; only without
  them does `scripts/ci-flutter-apk.sh` run `build.sh release`, which fetches the 1.5 GB SDK. The SDK and Gradle's
  caches are not kept: they are read only when the fixture changes, and would push the others' entries out of the 10 GB. Every code
  change on `main` asks for the APKs, which keeps them from being evicted, and only what `main` saved is there for every
  pull request, a fork's too. It is restored and saved in two steps: `actions/cache` saves the folder of a job that passed
  whatever is in it, so one whose download failed would leave an empty folder under the key for good.
- `linux-flutter` runs `scripts/ci-leg.sh flutter`: every case, in two containers side by side (`FLUTTER_SECOND` in
  `ci-smoke.sh` names the second's; a new case goes to the first by itself). On the arm64 image it is a part of
  `linux-arm64`'s `crawl` leg, the shortest (286 s against 307 to 440 on 22 December 2026): the engine's machine code, the loader's thread slots and
  the APK's libraries are other ones there.

*When*: on pull requests for `flutter` in `ci-changes.sh` (the arm64 part for `arm64`, which has the fixture and its scripts too): native code, the Java beside it, surfaces and GL, `Host`, text input,
`nodes`, recordings, the control commands the cases use, the fixture and what runs it (49 of `main`'s last 79 code changes on 22 December 2026 would have); on `main` for every code change. Both start after
`linux-smoke`, since neither is required. `linux-flutter` waits in the queue `advisory-flutter`. `flutter-apk` has none: all four `linux-arm64` legs need it (a matrix cannot need a job for one leg),
and in that queue they would wait for other pull requests' Flutter legs. A cache miss does hold them for the build.

*A download that fails* (Google's storage, pub.dev, a Maven repository, Gradle's own; the host gone, or answering 408, 429 or 5xx) is tried again after 30 and 120 s. Then `ready` is false: a warning, no failure, and
the checks that need the APKs are left out, on arm64 as well; the next run tries again. A pull request that changes the fixture fails instead,
as nothing else checks it, and so does a tag's run or a manual one, since a release needs the check. A build that fails for any other reason, a wrong checksum or an archive that is not there (404)
among them, fails at once. `ci-flutter-apk.sh --check` (a quick check) holds these against a stand-in build, and
the real `build.sh` against a `curl` that fails, with the words the pinned SDK's tool, pub and Gradle's wrapper had for a local server that answered 503: look at them again when the SDK's version changes.

*On failure* the artifact `smoke-flutter` has the launches' logs and the pictures, `smoke-arm64-crawl` on arm64.

*Measured* on an M-series Mac at load 20, the arm64 image in a VM of 4 cores: 2:57 for all cases in one container, 86 s for the two, side by side.
Release 0.102.0's image, which has no native EGL, fails both in 3 s. *Not checked before the first run*: `build.sh` on a real `ubuntu-24.04` runner. Its image
(20261129) has platform 36, build tools 36.0.0, NDK 30.0.16248370 (the newest, which `build.sh` takes, as on the Mac), JDK 17 and `xz`. It has no CMake 3.22.1,
which Flutter's Gradle plugin needs only when the project's NDK is not installed: the APKs were built on a Mac with an SDK folder without CMake. `build.sh`'s
own steps and errors (no platform, NDK, build tools or JDK, a 404, no such host, a wrong checksum, the `.tar.xz`) were run in a Linux container with a stand-in for the SDK.
Nor was the leg run on x86_64 with two containers side by side.

*Making it required*: add `linux-flutter` and `flutter-apk` to the ruleset's required checks. A skipped job counts as passed there, so a change that
cannot reach Flutter, or a download that failed, blocks nothing. A pull request that reaches Flutter then waits for the two after `linux-smoke`, three
minutes or so with the APKs cached (an estimate), and for its turn in the queue: take `concurrency` off `linux-flutter`, and `linux-smoke` out of `flutter-apk`'s `needs:` and `if:`, to have them beside the other legs.

## The phone's home screen

`scripts/phone-home-check.sh APK OUT [IMAGE]` starts the test app with `--launcher` and goes through the phone's home screen
(phone-home.md): icons, the list of apps, shortcuts, widgets, and a turned screen. In `ci-smoke.sh`'s part `app`, and against a checkout without IMAGE.

## Car apps

`scripts/car-check.sh APK OUT [IMAGE]` goes through the templates of the car fixture (`testapks/composeapp/car`) with the
`car` command (car-apps.md), in `ci-smoke.sh`'s part `app` on its `minified` build, and against a checkout without IMAGE.

## Headset checks

`scripts/xr-check.sh APK OUT [IMAGE]` goes through the headset fixture (`testapks/composeapp/xr`) with the `xr` command
(xr.md), in `ci-smoke.sh`'s part `app` on its `minified` build, and against a checkout without IMAGE. This check and the car's start
apksim with `--no-sandbox` when they run without IMAGE: on a Mac the sandbox denies a screenshot under the home folder.

## AI glasses checks

`scripts/glasses-check.sh APK OUT [IMAGE]` goes through the glasses fixture (`testapks/composeapp/glasses`) with the
`glasses` command (glasses.md), first with `--glasses`, then with `--device glasses`, in `ci-smoke.sh`'s part `app` on its
`minified` build, and against a checkout without IMAGE
(with `--no-sandbox`, as above).

## Home screen widgets

`scripts/widget-check.sh APK OUT [IMAGE]` places, resizes, configures, taps and pins the test app's widgets with the
`widget` command (app-widgets.md), in `ci-smoke.sh`'s part `app` and against a checkout without IMAGE. `WIDGET_ENGINE=art` runs the same on the ART
engine (`mac-native`).

## Wear activity checks

`scripts/wear-check.sh APK OUT [IMAGE]` drives a round watch without plugins, checks the visible
rows after rotary input and compares the PNG before ambient with the restored frame, then enters ambient with each display
flag, both and neither, and with other flags behind the home screen. It also runs the modern activity when the runtime includes AmbientManager, and `scripts/health-services-check.sh` (health-services.md) and `scripts/wear-weather-check.sh` (wear-weather.md). It is `ci-smoke.sh`'s
part `wear`, beside `minified` in `linux-minified` and in the `linux-arm64` `app` leg, which require the app with
`SMOKE_WEAR=required`. The CI `minified` job builds it (kept in Actions' cache under a hash of `testapks/wearapp`) and
uploads it as `wearapp`: in `build` and the `app` leg, every other leg would wait for it. It is a Gradle project of its
own, so its heap is set in its own `gradle.properties`: with Gradle's default of 512 MB, `:mergeExtDexDebug` ran out of
memory (main's run of #1195, and 3 of 3 clean builds on a 4-core Linux machine). At 2 GB the most in use was 768 MB.
`WEAR_BUTTONS=1` runs `ButtonsActivity` instead: what androidx.wear.input.WearableButtons says of the watch's hardware
buttons (count, zone, label, one that is absent), `key STEM_PRIMARY` and `key STEM_1` reaching the activity, `rotary`
through com.google.android.support:wearable's `RotaryEncoder`, the buttons after `size` and `rotate`, and none on a phone.

`scripts/wear-home-check.sh APK OUT [IMAGE]` starts the fixture with `--launcher` and goes through the watch's own screens (wear-home.md): the
crown's button, the list, Back, the callbacks the app gets, and the last activity finishing. It is in part `wear` too.
`WEAR_NOTIFICATIONS=1` reads and answers the app's notifications there instead, `WEAR_ONGOING=1` follows its ongoing activities, and `WEAR_TILES=1` swipes through its tiles and widgets, with the tile host.

`scripts/wear-complication-check.sh APK OUT [IMAGE]` asks the fixture's complications for their data (wear-complications.md), in part `wear`.
`scripts/wear-watch-face-check.sh APK FORMATFACE.apk OUT [IMAGE]` shows its watch face and one without code (wear-watch-faces.md) after the tiles, with the same tile host,
and `scripts/format-runtime-plugin-check.sh WEAR.apk APK FORMATFACE.apk OUT [IMAGE]` the latter with a plugin's runtime (4 s; it compiles
`scripts/format-runtime-plugin/` first, so it needs a JDK, with the image too);
`wear-watch-face-pixels.py` reads its screenshots. `WEAR_HOME=1 scripts/wear-watch-face-check.sh` picks the face on the watch itself (wear-home.md) instead.

`scripts/notification-reply-check.sh APK OUT [IMAGE]` replies to the fixture's notifications and presses their actions, on a watch and on a
phone. A broadcast's reply leaves the app behind the home screen, an activity's brings it back. It is in part `wear` too, for the fixture.

`scripts/wear-debug-surface-check.sh WEARAPP.apk WATCHFACE.apk OUT [IMAGE]` sends Wear OS's `DEBUG_SURFACE` and `DEBUG_SYSUI` broadcasts with
adb (wear-home.md), last in part `wear`. It needs adb, which the arm64 job does not have, and is skipped there.

`scripts/build-tile-host.sh` builds the tile host APK (wear-tiles.md) and `scripts/wear-tile-check.sh APK OUT [IMAGE]` drives the
fixture's tiles and widget with it, after the complications; `wear-tile-pixels.py` reads its two screenshots. The `minified` job builds the
APK with the fixture and puts it in the same cache entry and `wearapp` artifact, as the image does not ship it, and
`ci-smoke.sh` names it with `WEAR_TILE_HOST`. It has a `gradle.properties` of its own too: in CI, R8 ran out of Metaspace
with Gradle's default, and the build hung until the job's time was up.
`python3 scripts/art-renderer-check.py` runs the ART plugin adapter with the Wear app, watchface and formatface debug APKs.
It checks service callbacks, widget updates, a renderer failure, nested view clipping and taps, wallpaper teardown,
and interactive and ambient pixels from the unmodified format runtime plugin.
`scripts/renderer-plugin-check.sh APK OUT [IMAGE]` (part `wear`, 7 s) has a plugin draw some of them (external-binders.md "A renderer for tiles and
widgets"). It compiles `scripts/renderer-plugin/` first, so it needs a JDK, with the image too.

## Cross-engine checks

Linux quick checks use the Android fonts already in the runtime dependencies to give the Java2D text tests
Devanagari, Thai, Arabic, Hebrew and CJK fallback fonts on minimal runners. Only `FontsTest`,
`DrawingTest` and `MeasuresTest` receive the temporary fontconfig file. A standalone build still uses the host's installed fonts.
The offline droidsim check expects MCP's own engine-choice error when MCP parses the option.

If an ART control check fails under PowerShell on Windows, `art_jdk.stop_launcher` stops the test
wrapper's process tree by PID. Stopping only the wrapper leaves its Java process holding the log open
and a temporary-directory cleanup error can hide the failed assertion.

The `mac-native` job builds ART and runs `python3 scripts/art-check.py` against the checkout and the
same sample APKs as the Linux suite. The split fixture runs from a directory and from local and loopback
`.apks`, `.apkm` and `.xapk` files. `SplitPackageTest` checks archive paths, checksums, directory hashes and the
split library name on both ARM64 paths. On pull requests, `art_re` in scripts/ci-changes.sh selects this job
and release.yml's package check for changes to the engine, its shared Java sources, options and resources
(including text files). Run `art/kit/build.sh` after editing the platform classes in `art/kit/src`,
the guest half of plugins in `art/kit/plugin` or the plugin API, and `testapks/guest-plugin/build.sh` after editing those fixtures.
It rebuilds the committed DEX and records a checksum of the sources and DEX in `art/kit/kit.sha256`.
The Mac job checks that checksum without an Android SDK. `art_tests_re` selects the Mac job alone for changes to the standalone tests.

The release workflow runs `python3 scripts/art-release-check.py INSTALL_DIR` on its fresh, ad-hoc signed,
read-only extraction before any training. From a separate temporary directory it launches the keyboard
fixture headless and offline, first without an engine option and then with `--engine art`. It checks both
entry points, a nonblank screenshot from each, and the ART entry point loading from a class archive
built in a fresh state folder from the shipped class list. The second ART launch must reuse it. The
third changes the installation path and keeps the state folder. Both paths contain spaces. A fake host
JDK catches accidental use of JAVA_HOME. The check also verifies the SQLite, service plugin, WebView and
Maestro files in the package.

scripts/art-serve-check.py (Mac, in `mac-native`) starts `apksim serve --engine art` and runs serve-link, serve-skin (with Chrome),
inspector-check, serve-audio and serve-check on it, about 5 minutes. `--only link,skin` takes 10 s.
The `beam` leg runs `beam-check.py --only art` on the keyboard fixture with a loopback agent and temporary state.

scripts/art-sandbox-check.py (Mac, in `mac-native`) tries what ART's sandbox forbids from a shell with the launch's exact
profile, from an app's JNI method and from a plugin, and each again with `--no-sandbox`, where it must succeed. It then
checks native opt-in, offline ARM64 translation, ARM64 libraries on the processor, outputs, slot isolation during saves and a read-only release with its
class archive. With an NDK it also builds an Android library that makes macOS system calls itself (`svc #0x80`, which the
loader leaves alone), so that only the sandbox can refuse them. With the Compose sample it checks SQLite and the offline WebView (logged-in session and WebKit library
needed), and repeats the native method's attempts in a warm launch, with the exit codes, clean-up and `--stop-standbys` of
standbys. The other cases run with `APKSIM_STANDBY=0`. The sample holds its WebView until the page finishes and JavaScript returns the screen dimensions.
For `--ble` the sandbox check reads a relative JSON file and checks that its sibling
and writes to the file stay blocked.
The Mac job also runs the ART variants of the worker, bundle, coverage and observer checks with the sample test APKs.
The sandbox check runs a failure bundle's replay command with changed defaults and checks the original sandbox holds.
On a Mac scripts/art-adb-install.py also uses the sandboxed launcher unless `--jar` names a jar.

On the Mac job, build both engines before running scripts/art_plugin_check.py. It compiles
two service examples once and checks the same JARs on both runtimes, including a failed install
and a client reconnecting between tests. The portable probe also checks shared endpoint
lifetime and Parcel arrays. The CI job `portable-clients` builds Android clients on Linux.
On the Mac, `scripts/portable-pilot-check.py` runs the fusedloc,
wearable and portable debug fixtures sequentially with networking disabled. See
`examples/service-plugin/README.md` for offline builds and the client versions.
scripts/picker-check.py ENGINE APP.apk answers the test app's file, folder, save and camera requests and
counts its shares, on either engine (about 30 s). It starts its own headless instance. CI runs it on ART here,
and ci-smoke.sh runs the longer list on the default engine.
scripts/engine-answers-check.py APP.apk sends the same control commands to both engines and compares the
answers. Add a command there when ART learns it. What may differ is listed at its top.
scripts/art-output-check.py runs headless ART fixtures on the Mac and Windows to check output directory
locking, receipt reuse, failure retries and coverage reports. The Windows wrapper job also runs
scripts/bench-check.py for log decoding, timeouts and shutdown.
scripts/art-automation-check.py compares JUnit XML
test identities with the default engine for whole, isolated and sharded ART runs, then drives
the offline MCP server over stdio. With --compose-apks pointing to the sample's outputs/apk
directory, it also requires 26 named AndroidX tests to execute on both engines and pass in
JUnit XML. They cover Compose search, Espresso Back, dialog focus, a UiAutomator click,
rotation, sensor updates while Espresso waits, the missing SIM and five phone permission tests.
A separate run checks the network seen by Application.onCreate under --network-profile offline.
Four tests cover Bluetooth and its permission checks, and four exercise local media sample extraction,
malformed inputs and MP4 round trips. Five more run NetworkReplayTest with the sample HAR. They
require both HTTP clients to receive the recording, check airplane mode and handle an unmatched request.
For a trusted sample build, add --allow-native to --compose-apks DIR for four additional ART-only GLES
tests. They check a triangle and JNI version query, a SurfaceTexture window, display lifetime and thread-local
pbuffers. The check requires all four XML identities and rejects skips.
`scripts/art-suite-check.py` runs the sample's whole androidTest suite (2,075 tests) on ART, native libraries included, and
compares it with `scripts/art-suite-known.txt`, the tests that pass on the default engine and fail there. It fails for a new
failure, for a listed test that passes (take its line out, so the list measures what is left), and for a process that dies or hangs.
A surprise has to happen twice, the second time in a process of its own.
A line with `~` may go either way. `--update` writes the list. About 2 to 3 minutes on an M-series Mac; CI's `mac-native` runs it.

`scripts/art-guest-check.py` runs the debug Compose instrumentation headless and offline. A group that fails runs once more, as in
`art-suite-check.py`: a hosted Mac has three slow cores, and most failures of the `package` job were one late WebView, camera or
audio test, a different one each time. The log keeps what the first run said, with its threads if it hung.
It checks every expected method and rejects missing, skipped, duplicate and unfinished tests.
The mac-native job uses `--webview-callbacks-only` for the same six file and navigation groups
as the release suite. These check what the Android app hears from WebKit during a load.
The location tests use injected coordinates on ART. The default engine has no location
command during instrumentation. The sensor group checks 16 device and listener cases.
The thermal and audio group checks listener delivery, thermal headroom, call routing and volume limits.
Four Bluetooth groups cover 26 BleTest cases and a masked advertising filter test.
Run the connection timeouts separately from reconnection because ART waits in real time
and each instrumentation group has a 120 second limit.
The RecyclerView `scrollUntil` tests are a group apart for the same limit: each swipe waits for UiAutomator's event.
The provider check requires the second process to start. Five service checks exercise guest
blob sessions and leases, SDK sandbox interface registration and contact read permissions. Add `--graphics` or `--descriptors`
for the trusted sample's translated ARM64 code, `--native-arm64` for the same on the Mac's processor with the loader tests
the engine supports (`LOADER` in the script lists them), and `--webview` for local pages, guest cookies
and provider APIs on a Mac with WebKit. The Mac package job adds `--art-install DIR`
and runs all three groups with the bundled Java in an isolated home. Keep the test class
names in `art_guest_re` in `scripts/ci-changes.sh` in sync. The descriptor group exercises shared Java and
ARM64 file offsets, adopt, detach, duplication and resource cleanup in a single VM. The 27 cases include
independent transfers, appended Parcels and discarded pipe writers. The desktop-only transfer needs Robolectric.
`ParcelDescriptorTest` also checks that `Os.fcntlInt(F_SETFL, O_NONBLOCK)` follows a duplicated pipe end,
with EAGAIN until its last writer closes, then EOF after any buffered data. A nonblocking writer can make a
partial large write, but a write of at most 4096 bytes needs room for all of it.
The standalone checks also exercise the media descriptor range, replay and traffic profiles. To verify
signed instrumentation through an isolated adb server run scripts/art-adb-install.py with the Android SDK.
The ART app and activity probe starts fresh with --permissions grant to match the reference
capture. It clears `APKSIM_ART_FFMPEG` only for the probe subprocess because the stored
codec answers describe a stock installation. The separate optional codec tests keep their configured
executable. Keep emulator differences separate from the direct engine comparison.
Run scripts/art-issues.py separately with --engine apksim
and --engine art so a regression identifies its engine. scripts/art-check.py also runs ART's
plugin checks on its own. BrowserProviderTest is portable. APKSIM_TEST_ART_WEBVIEW=1 adds
the native offline WebViewTest on a Mac with work/runtime/libwebview.dylib.
