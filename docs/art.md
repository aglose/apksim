# Optional DEX interpreter

Run a trusted APK without Robolectric or the Android CLI using `--engine art`. This experimental engine
executes the APK's DEX instructions in apksim's own interpreter. It provides a subset of Android
activities, Views, Compose and services. The host JDK provides memory management, core library operations and desktop graphics.
It does **not** run AOSP's native ART, Android's full framework, or Google's [droidsim](droidsim-engine.md).

Choose it per launch. Omitting `--engine` keeps the normal apksim runtime and its APK compatibility. An unsupported
call ends the run with a diagnostic. Neither runtime switches to the other after a failure.

## First launch

The Apple Silicon macOS package includes the opt-in engine and its Java runtime.
Run `apksim --engine art --headless --no-network APP.apk` with a trusted APK. The first ART launch
builds a class archive in `cache/cds/art.jsa` under apksim's user state folder. Later launches reuse it.
Moving or upgrading the installation causes the archive to be rebuilt.

A resource-only APK with `android:hasCode="false"` can launch `android.app.Activity` directly or
through an activity alias. A custom activity still needs its class in the APK. Launching
`android.app.NativeActivity` without DEX requires `--allow-native --translate-arm64`.

For a source checkout, use a HotSpot JDK 17 or newer. No Android SDK, Gradle build or apksim setup is needed.
On macOS and Linux, the build and launcher prefer a JDK 22+ installation for SQLite. Set
`APKSIM_JDK` to a JDK home to pin a specific version. Run

```bash
scripts/build-art.sh
./apksim --engine art --headless --control 7400 testapks/keyboard-fixture/keyboard-fixture.apk
```

On [Windows](windows.md) run locally in PowerShell without Docker or WSL.

```powershell
.\scripts\build-art.ps1
.\apksim.ps1 --engine art --headless --control 7400 .\testapks\keyboard-fixture\keyboard-fixture.apk
```

In another terminal, use Python 3 to drive the same activity on either platform.

```bash
python3 scripts/drive.py 7400 'type Hello' 'keyboard soft on' 'keyboard show' 'tap-text Check keyboard' nodes stats 'shot /tmp/screen.png' quit
```

On Windows the Python command may be `python`. The APK's click listener reads the keyboard insets and updates
the text to `ime: visible=true`. Omit `--headless` for a Swing window where a display is available.
Click to tap, use Tab or the arrow keys for focus, Enter to click and Escape for Back.

## Test an app and drive it from another process

Use a trusted app and the test APK built against it. These two forms run the same tests. The second
uses the Python runner on macOS or Linux and writes JUnit XML.

```bash
./apksim --engine art --no-network --headless --timeout 90 --instrument TEST.apk APP.apk
./apksim instrument --engine art --xml results.xml APP.apk TEST.apk -- --no-network --headless
```

Add `-e log true` before the app in the first command to list tests, or `-e class pkg.Test#method` to
select one. The interpreter runs guest DEX, including JUnit 4 rules, parameterized tests, suites and
custom runners. For test APKs without JUnit in their DEX, the built-in runner supports one public
static `@ClassRule` field declared as `ExternalResource`. Other rules require bundled JUnit.
Discovery alone does not exercise a test. Unsupported calls and failed assertions
fail the run. A fresh guest normally starts for each method. Tests with class fixtures can share a guest.
The main looper can be driven by Espresso. UiAutomator can inspect views and virtual
nodes, rotate the display, set text and send keys and gestures. Espresso can inject Back while it drives
the main looper. UiAutomation can capture the display and returns null if a secure window is visible.
Gaps remain in AndroidX test APIs and accessibility events. Instrumentation takes seed files but
does not write to a persistent slot.

Each fresh test guest inherits `--timezone`, `--clock` and `--anim-scale`. Launch broadcasts run after application
startup. A bundle's `repro.sh` uses the recorded options and skips new defaults. On macOS an ignored saved
`--no-sandbox` stays ignored during replay.

ART instrumentation supports the following reporting and scheduling options.

- `--bundles DIR` with `--bundles-on`, `--bundles-max` and `--bundles-redact` ([CI bundles](ci-bundles.md))
- `--coverage DIR` ([coverage](coverage.md)). Selected code runs interpreted, so it is slower. A line that
  only loops to itself counts once.
- `--workers N`, `--isolate`, `--shards` and `--recycle-tests` of `apksim instrument` ([workers](workers.md))
- AndroidX Test Storage files and test arguments. Use `--test-outputs DIR` for the storage root.
  Output files go under `DIR/googletest/test_outputfiles`. The default root is `cache/test-outputs`
  in the state folder. Use a dedicated directory without symbolic links.
- JUnit run listeners named by `-e listener` or added by the runner's `onCreate`. Each guest is a run of its own,
  so a listener usually hears a run start and finish around every test, as under Android Test Orchestrator.
  A missing or throwing listener cancels the run with `INSTRUMENTATION_CODE: 0` and a diagnostic.
  Tests keep their individual results.
- `--record-deps FILE` and `--affected-by FILE` for [affected tests](affected-tests.md). Record
  separately from coverage. Selected methods run interpreted.
- `--exit-marks` and `--reap-early SEC` for isolated tests. The exit report includes watchdog shutdown,
  output flushing and any remaining non-daemon threads.
- `--record failed|all --record-dir DIR` for headless test movies. Use `--record-fps N` and
  `--record-size WxH` to limit the rate and size. ART saves Motion-JPEG AVI even when asked for MP4.
  The JUnit XML links the movie and reports its start time. Secure windows suppress capture.
  Some platform effects, overlays and animated drawables can be absent. Each movie is limited to
  30 minutes and 256 MiB.

`bundle-check.py`, `coverage-check.py`, `record-check.py`, `workers-check.py` and `observer-gate.py` take `--engine art`.
The flight recorder (`--rec`, `--rec-window`, `--rec-checkpoint`, `--rec-crash-dir`, `--rec-crash-id`, `rec`) runs on ART, saving `.apkrec` archives with passive `input`, `logcat`, `net`, `db`/`db+values` and `screen` channels. A bundle's `looper.txt` lists the activity stack without the queued messages.
`--snapshot` waits for the app to settle before `--shot`, `--anr-timeout SEC` (default 5, 0 off) runs an ANR watchdog (exit 11 with guest and host thread stacks), `--debug PORT` attaches JDWP (disabling the watchdog), `--trace FILE` and `adb shell perfetto` / `atrace` record Perfetto traces (`--trace-samples` adds stack samples), and `--ui-inspect` / `ui tree|at|node|find` inspect View and Compose hierarchies.
`--fold`, `--skin` (`shot --skin`), `--status-bar`, `--nav-bar`, `--device-profile`, `--device-kind`, `--window`/`--window-x`/`--float-on-top`, `--prop`, `--sysfs` and `--skip-library` work on ART.
When a redaction pattern matches the reproduction command, `repro.sh` omits the command and exits 1.
Redaction covers text, so check screenshots separately before sharing a bundle.

Set device declarations before app startup with `--feature NAME`, `--feature NAME=false` and
`--build MODEL=SimPhone`. Repeat options to set other fields, including `TIME` in milliseconds
and `VERSION.SECURITY_PATCH`. The last value wins. The API level stays fixed. Use `--serial VALUE`
for a simulated serial. Without it, unprivileged calls to `Build.getSerial()` raise a security
exception. Declaring a feature does not provide physical hardware. Explicit identity values
also feed guest system property reads and `adb shell getprop`. Native property reads and
the adb connection banner keep their defaults.

Use `--setting global:KEY=VALUE`, `secure:KEY=VALUE` or `system:KEY=VALUE` to initialize
Settings before the application starts. Repeat the option for more keys. Explicit
`--font-scale` and `--anim-scale` take precedence over scale settings. Use `--bluetooth`
to set Bluetooth state. Named slots retain ordinary settings across launches. Live values
such as radio state and display scales follow the current device. Test runs get their own
settings. Use the simulated shell for privileged writes. An app-requested restart preserves
ordinary settings changed or deleted through the shell. A slot stores up to 4,096 settings
and 4 MiB of combined key and value bytes. Older ART builds cannot open a slot saved with
settings.

Use `--location LAT,LNG` for a simulated fix before application startup. Over control, use
`location LAT LNG`, `location run`, `location bike`, `location drive`, `location` or `location none`.
The phone starts with GPS and passive providers enabled and no coordinates. A request for the
current location can wait up to 30 seconds for the first simulated fix. Supplying coordinates
also enables the network and fused providers. The app still needs location permission.
Use `location none` to disable updates and discard the previous fix.
Moving routes include speed and bearing in framework and plugin fixes. Listener requests
can set a duration, minimum distance, minimum interval and update limit. A flush queues
completion on the listener's executor. GPX files, hardware batching, Criteria and PendingIntent
subscriptions are unsupported.

Run `sensor list` to see the simulated hardware and current values. Try `sensor tilt -45 0`,
`sensor light 300`, `sensor proximity near` or `sensor reset`. Set initial values with
`--sensor light=300 --sensor tilt=-45:0`. The guest sees sensors for its device profile and
permissions. The legacy `getSensors()` mask follows the active catalog. The simulated sensors have
no persistent per-app ID. SensorEventListener callbacks run on their handler. There is no direct channel,
dynamic sensor or legacy SensorListener support. A hinge sensor reports a flat display.

The simulated phone has no SIM. With phone state permission the app sees an out-of-service
radio. Notification policy reads return snapshots. Changing Do Not Disturb still requires access.
During instrumentation, UiAutomation can grant and revoke normal and dangerous permissions
for the target in that test VM. These overrides do not persist or grant access on the host.

A trusted local [service plugin](../examples/service-plugin/README.md) can register packages and
bound services before the application starts. Repeat `--plugin FILE.jar` for several. The portable
API carries package signing certificates, Intent extras, typed Parcel values and Binder callbacks
on both engines. The optional ART adapter also supports a subset of Android APIs used by existing
plugins. Source builds include portable pilots for fused location, the unpaired Wearable Data Layer,
offline Firebase messaging and watch Measure capabilities. Select each pilot with `--plugin`.
The ART shortcuts `--experimental-gms-location` and `--experimental-gms-wearable` load the
corresponding portable JARs next to the engine in `work/experimental/`. A plugin runs as host
code. On a Mac [the sandbox](#the-mac-sandbox) limits it as it does the engine, so it is offline when the launch is.
Elsewhere it can access host files and the network even when the guest runs offline.

For an interactive instance add `--adb auto` to a launch. Connect adb to the printed loopback port.
Try `adb shell input tap 100 200`, `adb exec-out screencap -p`, `adb shell uiautomator dump` or
`adb pull /sdcard/window_dump.xml`. Use `adb forward tcp:0 tcp:PORT` or
`adb forward tcp:0 localabstract:NAME` to reach a guest Java or translated ARM64 stream listener.
This also works offline. It cannot reach a host port. Filesystem sockets and reverse forwarding are unavailable.
Use `adb push` and `adb pull` with `/sdcard` for files the app can see or `/data/local/tmp` for temporary
files that stay inside this adb server. The app's private data folder is unavailable through adb.

With Android SDK Build Tools under `ANDROID_HOME` or `ANDROID_SDK_ROOT`, `adb install -t TEST.apk`
can install one instrumentation package up to 128 MiB. The SDK's `lib/apksigner.jar` must verify both
packages with the same signers and the test manifest must target the running package.
`adb install --no-streaming -t TEST.apk` stages the same verified install in `/data/local/tmp`.
`adb shell am instrument -w [-r] [-e KEY VALUE] PACKAGE[/RUNNER]` runs a separate guest with
a 90 second timeout. Each run inherits the current Bluetooth, Wi-Fi and cellular state,
the device identity, launch settings and initial scales.
Settings written later by the app or shell stay with the running device. Host network access stays blocked.
The original activity stays open. The runner starts with fresh data and has
no native access or plugins. Ordinary app installs and split packages are unsupported.

ADB has no authentication.
Do not enable it on a shared host. It cannot be combined with a control token.

The ART runners for `apksim instrument` and `apksim maestro` skip `defaults.conf`. A direct
`apksim --engine art` launch still reads it unless you pass `--no-defaults`.

On macOS or Linux, `./apksim maestro --engine art APP.apk flow.yaml` uses the installed Maestro 2.2.0
libraries to run one flow headlessly. `./apksim mcp --engine art --apps DIR` serves a smaller set
of [MCP tools](mcp.md) for trusted local APKs offline. Neither command switches engines on failure.

## Run the Compose sample

Build the interpreter with a **HotSpot JDK 22 or newer** to include the SQLite adapter. It uses
the system library (`libsqlite3.so.0`, `libsqlite3.dylib` or Windows' `winsqlite3.dll`). A JDK 17–21
build can still run apps that do not use SQLite. Build the [sample app](https://github.com/aglose/apksim/tree/main/testapks/composeapp)
with the Android SDK if the debug APK is missing. Then run

```bash
./apksim --engine art --headless --control 7400 testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk
```

In another shell, tap the floating button, save a place, rename the first trip in SQLite and capture a screenshot.

```bash
python3 scripts/drive.py 7400 'tap-text Add' 'tap-text Save Item 1' 'tap-text Trips' 'tap-text Rename' nodes 'shot /tmp/trips.png' stats quit
```

The app's Kotlin code runs from the APK, including event handlers, filters, database operations and state
updates. So does Compose itself: the runtime, layout, gestures, animations, Material components and text input are
the APK's own classes, and the engine supplies only the Android classes below them. `nodes` and `tap-text` read the
semantics that Compose reports to Android's accessibility services.
The same APK also has a View-based screen at `--activity SecondActivity` and a timer demo at
`--activity TimerActivity`.

## Scope

- Single local APK, binary Android manifest, multidex, programmatic Views, explicit activity launches,
  bundles, activity results and lifecycle callbacks. Dialogs can stack and restore basic view state
  on recreation. Touch listeners can receive taps, drags and two-finger pinches. Gesture controls
  deliver a short event sequence without replaying every intermediate position.
- `android.graphics` draws in software through Java2D: layers, clips, every `PorterDuff` and `BlendMode`, path
  operations and effects, all bitmap configurations, gradients, bitmap and composed shaders, color filters, blurs,
  shadows, `RenderNode`, `RenderEffect` and `Picture`. PNG, JPEG, GIF and WebP decode, and WebP is written without
  loss whatever quality is asked. `RuntimeShader` compiles the AGSL language to JVM code that runs on all processor
  cores. A costly shader over the whole screen (several layers of noise) takes about a tenth of a second a frame. Every XML drawable is supported, including ripples, adaptive icons and animated vectors.
- Text has a phone's metrics: whole-pixel advances, kerning, ligatures and other font features, weighed line
  breaks, justification, right-to-left text, spans and joined emoji. The engine brings its own Roboto, Noto Serif,
  Droid Sans Mono, Noto symbols, the signs of Noto Sans CJK (card suits, sun, telephone) and Noto Color Emoji, so text
  wraps and looks alike on every host, in Flutter apps too. Characters they lack, such as Chinese, Arabic and emoji newer than Unicode 12, come from the host's fonts and
  look different on each. The first such character takes a fraction of a second while the host loads its fonts. Apps' own TrueType, OpenType, icon and variable
  fonts work. Private-use characters use only app and bundled fonts, so a Windows system icon cannot take the
  place of a missing app glyph. There is no hyphenation dictionary: only hyphens in the text break a word.
- Text larger than its view is scrolled to its cursor or its start, with or without focus. Taps and selection
  use the same scroll position as the text. Icons tinted from a color selector use its themed default color
  when the app requests a single color.
- An attached view and its window share a root surface control. It reports rotation hints,
  supports touch regions and clips child surfaces. Arbitrary layer transactions and input
  transfer between processes are unsupported.
- The [device probe](conformance.md) checks 4,105 answers from the app and activity against
  an API 37 emulator. On the Mac, 3,731 matched exactly and 374 differed. Modem reporting,
  Bluetooth capabilities and permission-aware Wi-Fi scans added 40 matches. Static wallpapers and
  vibration added another 28. Blob storage, contact keys and SDK sandbox queries added 20 more.
  Lights, voice interaction, web apps and Protected Audience added 22 matches. All expected
  getters answered. Another 36 child getters belonged to objects unavailable on the reference
  device and count toward neither matches nor differences. The reasons are in
  `testapks/composeapp/device-probe-art-known.tsv`. This is a separate comparison from
  `scripts/art-parity.py`, which compares ART directly with the default engine. Run the comparison
  again with `--network-profile offline` to see which differences depend on the reported network.
  Both runs keep `--no-network` and count missing answers.
- The app starts on unmetered Wi-Fi. Use `--network-profile offline` to start in airplane mode and
  `network online` to reconnect. This works for normal launches and the initial profile also applies to
  each instrumentation guest. Other profiles are `online`, `3g`, `lossy`, `latency:MS` and
  `bandwidth:KBPS`. Guest Java sockets and URL connections follow the delay and bandwidth
  settings. UDP, NIO channels and native sockets do not. Use `--no-network`
  to block host traffic. Like the default engine, ART can still report a connected network to the app.
  Combine `--no-network` with `--network-profile offline` to also start in airplane mode.
  Radio commands cannot restore host access. Link properties report the simulated router as
  the sole DNS server. This does not run a DNS server or expose the host resolver settings.
  `TrafficStats` counts bytes from Java TCP streams and HTTP bodies, including replayed data.
  Packet counts are estimates. Each guest starts at zero. Native sockets, UDP, NIO and other
  processes do not contribute.
  JobScheduler, and with it WorkManager, handles latency, deadlines, periods, back-off, content triggers
  and work queues while the app is open. A job
  that needs a network waits when there is none, and one that needs an idle device waits for good.
- Compose apps run the Compose version in their APK, minified or not. The engine does not recognise Compose calls, so
  there is no list of supported components. A missing Android call below Compose stops the app and is named in the log.
  Menus, dialogs, bottom sheets, date pickers and `AndroidView` work in the apps tried. Taps, flings and animations take real
  time, so wait for a change before checking for it. Compose costs time and memory here: see [Measuring it](#measuring-it).
- `android.os.FileObserver` reports changes the app makes to its own files. Windows added through `WindowManager` must belong
  to an activity. Its dialogs share its activity token. A panel needs a parent window token.
  Overlays above other apps are refused, as without the permission on a phone.
- The built-in keyboard offers one layout for the device locale. A focused window can have an active
  input method without a text editor. Dialogs can request the soft keyboard before they open.
  The shortcut map lists the current keyboard layout. The keyboard advertises settings metadata
  but does not open a settings screen.
- The battery broadcast and BatteryManager report a full battery on mains power.
  Use `thermal` to read the simulated thermal state and `thermal severe` to change it.
  The status, headroom and listener callbacks follow the same state. Each test starts at `none`.
- A phone or foldable can route calls between the earpiece and speaker. AudioManager reports
  route changes to registered listeners. The simulated output mixer runs at 48 kHz with
  512 frames per buffer. This describes the guest API and does not enable host playback.
- Like the default engine, ART treats a requested permission from another app as granted at install time
  when its protection level is unknown. The other app and its data remain unavailable. Unknown Android
  permissions stay denied.
- A request for a runtime permission brings up the phone's question, one per group, and nothing after two refusals. The
  answers last until the app closes. The levels are those of Android 17, which also asks before an app that targets it
  may reach the local network. A question asked together with a trip to a system screen, such as access to all files, waits
  until that screen closes. With `--headless --control`, the app stays visible while a request waits for
  `permission allow` or `permission deny`. Use `permission status` to see pending requests and grants, or start with
  `--permissions screen` to show the dialog in a headless run too.
- Real worker threads, monitors, wait and notify, handler threads with separate queues, executors, futures and
  `java.util.concurrent`. The main thread handles UI and control commands. A guest can block it. One app can have
  512 live threads. Unhandled exceptions on background threads, including timer tasks, end the app
  even while the main thread waits.
  At a `--timeout` the engine prints what each of the app's threads was doing. A thread that ends notifies those who
  wait on its `Thread` object, and a static initializer may wait for a thread that calls methods on the class's objects.
- An allocation that is too large throws an `OutOfMemoryError` the app can catch. A class whose superclass or interface
  is neither in the APK nor on Android cannot be loaded: `Class.forName`, `new` and static members throw
  `NoClassDefFoundError`, and `ClassLoader.loadClass` a `ClassNotFoundException`, so an app's fallback for an optional
  library runs.
- The app looper reports the process ID through `Process.myTid()` and `Os.gettid()`. Workers
  use Linux thread IDs when available and distinct guest IDs elsewhere.
- `Parcel` carries every type a phone's does, Parcelable classes, bundles, binders and descriptors among them, up to
  16 MiB each. `Binder`, `Messenger`, bound and started services, broadcasts, content providers and pending intents
  work inside the app. With `--processes declared`, services, providers and receivers run in the processes named by
  `android:process`. Each starts on demand in a headless JVM and exits with the app. Activities stay in the default
  process. A remote `JobService` can pick up work enqueued while it runs. On retry, unfinished items come
  before new work. Cancellation and replacement stop the previous run. The remote service receives
  its content triggers and deadline status and can request a retry after losing connectivity.
  Deleting a notification channel clears its posts for processes that start later too. A notification
  larger than 8 MiB as a Parcel or 16 MiB with encoded attachments stays in the posting process.
  Smaller posts transfer separately at startup.
  The default is `--processes one`. With `--processes declared --instrument TEST.apk`, each test guest starts its own child processes. Only the target APK
  loads in a child. Test runs use isolated data. For apps declaring secondary processes, coverage, dependency recording and
  network replay require `--processes one` because the runner cannot combine child results.
  See the [process implementation and limits](internals/app-processes.md#the-art-engine-devapksimartartprocesses).
- Activities go through their manifest: aliases, launch modes, results, stacks, saved state, configuration changes and
  `recreate`. At startup, `--activity` checks the default resource value when an activity or alias uses
  `android:enabled="@bool/..."`. The `recreate` command rebuilds the whole stack, including stopped activities. A call to
  `Activity.recreate()` from the app rebuilds only that activity.
  The control command `home` puts the app behind the home screen, stopped with its state saved, `resume`
  brings it back, and `process-death` makes the activity again as after Android ended the process. While the app is
  behind the home screen, commands that need it on the screen answer `error`. The platform's own fragments
  (`android.app.Fragment`), their dialogs, lists, back stack and loaders work, without transitions between them. So do the
  platform's preferences (`android.preference`: settings activities with headers, fragments, dialogs, nested screens).
  Equalizers and the other audio effects keep their settings, as nothing plays through them.
- Notifications have channels, groups, styles and actions, and the app can read its active ones. Alarms, clipboard, shortcuts,
  app settings, storage volumes, media routes, HTML text and cookies answer as on a phone. A simulated launcher accepts
  shortcut pins for the current guest and sends the success callback. The app can query and
  update pinned shortcuts. There is no visible home screen or persistent launcher database.
- A game or player can draw with `lockCanvas` on a `SurfaceView`, a `TextureView` or a `Surface` from a thread of its own.
  `ImageReader` accepts RGBA_8888, RGBX_8888, RGB_565 and PRIVATE frames. PRIVATE images have no CPU
  planes. Their `HardwareBuffer` contains RGBA pixels. Closing the reader invalidates acquired images.
  `ImageWriter` writes RGBA or RGBX frames. `PixelCopy` reads a window or a surface.
  Java `HardwareBuffer.create` supports one unprotected layer of RGBA8, RGBX8, RGB8 or RGB565 up to
  4096 pixels per side. `Bitmap.wrapHardwareBuffer` needs GPU sampling usage and takes an immutable snapshot.
  Translated ARM64 code can bind a guest buffer through an EGL image. The texture captures the pixels
  at bind time and survives destruction of the image. YUV texture sampling is unavailable.
- Content providers take batches of operations. `DownloadManager` downloads while the network is on, and waits with
  `--no-network`. Phone numbers are formatted by the North American plan; another country's plan is refused with its name.
- Phone and foldable profiles report one GSM modem without a SIM or carrier. A phone-state grant
  cannot expose device identifiers. Carrier settings return independent copies of unbranded
  defaults. There are no carrier MMS settings. Cached managers recheck phone permissions.
  IMS reports no registration. With `--feature android.hardware.telephony.euicc`, the eSIM
  manager reports a disabled card and returns errors to in-process broadcast callbacks.
  The simulated device has no administrator or managed profile.
- With `--feature android.hardware.wifi.aware` or `--feature android.hardware.wifi.rtt`, apps can
  check the corresponding manager and find the radio unavailable. Discovery and ranging are unsupported.
  Wi-Fi scans and identifying details require access to Wi-Fi state, fine location and enabled
  location services. They describe a simulated access point.
- Phones, foldables and watches have one simulated on/off vibrator. Apps can play timed effects,
  repeat and cancel them. The simulator has no individual motor IDs, amplitude or frequency controls.
  No vibration reaches the host.
- Apps can set static home and lock screen wallpapers and receive change notifications. The images
  live in memory in one guest process. Reading the current image requires all-files or internal
  wallpaper access for apps targeting API 34 or later. Older callers without access see the built-in
  image. There is no live wallpaper, backup or drawing behind windows. Host wallpaper is untouched.
- [Health Connect](health-connect.md) keeps records in memory for one guest. Use `--health week`
  for sample steps, heart rates, sleep and weight, or supply inline JSON. The app must still
  request the appropriate read or write permissions. The control commands `health types`,
  `health list steps`, `health add week` and `health clear steps` work in instrumentation too.
  There is no host file access or sharing across processes for this service.
- Blob sessions support offset writes, digest checks at commit, read-only snapshots and leases.
  Contact keys are opaque app data with Android contact permission checks. Both services keep data
  only in the current guest process. They cannot share data with other apps or access host contacts.
- An app can register SDK sandbox interfaces and preference key names. Loading an SDK reports
  that the sandbox is disabled. No third-party SDK process starts or receives app data.
- Credential Manager has no provider: a sign-in request hears that there are no credentials. `HttpEngine` sends its requests
  over HTTP/1.1, without a cache or two-way streams. A `PdfDocument` is written with each page as a picture.
- `--network record FILE.har`, `--network replay FILE.har`, `--network-inspect`, `--network-host` and
  `--network-trust` work across `HttpURLConnection`, OkHttp, raw sockets, native sockets and `--webview on`.
  Replay supports `--network-match`, `--network-loose`, `--network-redact`, `--network-ignore-header`,
  `--network-ignore-query`, `--network-replay-mark`, `--network-replay-timing`, and
  `--network-unmatched fail|respond|fetch:OUT` (with `.secrets`), plus live inspector rules
  (`network rule add|set|remove|clear|list|max`, `network detail ID`) and radio controls (`--wifi`,
  `--wifi-signal`, `--cellular`). HTTP/2 tapping remains unsupported.
- The simulated Bluetooth adapter starts on. Use `--bluetooth off`, then `bluetooth on`, `off`
  or `toggle`. Add [scripted peripherals](ble.md) with `--ble heart-rate`, `--ble battery`
  or `--ble FILE` (JSON, up to 1 MiB). Repeat the option for more devices.
  Use `ble add PRESET[:ADDRESS]` or `ble add JSON` during a run, then `ble remove ADDRESS|all`
  or `ble rssi ADDRESS DBM`. The control socket accepts inline JSON only for custom devices.
  Simulated scans see legacy advertisements by default. Use `setLegacy(false)` to include
  extended advertising sets with service and manufacturer data. Five sets can be registered
  at once. Disabling a set keeps its slot until the app stops it.
  Scans support masked UUID, manufacturer and service data filters, batching, first match,
  match lost and delivery to a PendingIntent.
  A2DP service listeners receive callbacks on the main looper when the adapter switches on or off.
  Closing the proxy cancels pending callbacks. Central GATT clients can connect, discover services,
  read and write characteristics, subscribe to notifications and request MTU, RSSI and PHY changes.
  `requestConnectionPriority` reports simulated connection parameters asynchronously on a live link.
  Use `ble notify ADDRESS CHAR HEX`, `ble set ADDRESS CHAR HEX` and `ble disconnect ADDRESS`
  to drive a connection. Pairing simulates bond state and interruptions without PIN exchange.
  Host radio access, GATT server mode and periodic advertising remain unavailable.
- `MediaExtractor` reads local MP4, M4A, 3GP, WebM and Ogg Opus samples. `MediaMuxer` writes
  encoded H.264, HEVC, MPEG-4 video and AAC samples into guest MP4 and 3GP files.
  Writing through a file descriptor preserves the caller's file position.
  `MediaMetadataRetriever` reads track information, duration and dimensions from those local
  containers. For H.264, HEVC, VP8 or VP9 pictures and playback, set the host variable
  `APKSIM_ART_FFMPEG` to the absolute path of a trusted, current FFmpeg executable with
  `-fps_mode passthrough` or `-vsync passthrough` support. FFmpeg is optional and is not bundled.
  The decoder runs as a separate process with your account's privileges. Use only trusted media.
  The decoder receives encoded video through a pipe and returns pixels. It receives no guest path or URL.
  Without a decoder, time-based frame requests return null and indexed requests throw
  `IllegalStateException`. Video preparation also fails without a decoder.
  `MediaPlayer` and `VideoView` play local video silently. Playback decodes batches scaled to
  fit within 640 by 640 pixels. Seeking and frame timing are approximate. Slow decoding can skip frames.
  On Apple Silicon Macs, `MediaCodecList` and `MediaCodec` use VideoToolbox and AudioToolbox directly
  (no FFmpeg required) for H.264 decode and encode (buffer, `Surface` and persistent `Surface` input, sync
  and async callbacks), HEVC decode, VP9 decode, AAC decode and encode, and Opus decode. On Linux and
  Windows, optional FFmpeg enables software H.264 and HEVC `Surface` decoding. `MediaRecorder` records
  MP4 and 3GP video (from a `Surface` or persistent `Surface` with H.264) and timed AAC silence tracks
  (DRM remains unavailable; `MediaRecorder` does not yet encode live microphone audio into the AAC track).
  Pass `--camera fake` or `--camera fake=IMAGE` (with optional `--camera-sizes`) for simulated back and
  front Camera2 devices (30 fps frames to `ImageReader`, `SurfaceTexture`, previews and encoder surfaces,
  controlled with `camera` commands; under the macOS sandbox `camera image PATH` only reads files allowed
  by the launch profile). Pass `--mic synthetic` or `--mic FILE.wav` (and `mic` commands) for a simulated
  microphone (`PackageManager.FEATURE_MICROPHONE`, `AudioRecord`, `Visualizer`); `--audio on|mute|off`
  controls audio codec availability. The device has no host audio output or NFC.
  A phone includes one simulated strong fingerprint reader (`PackageManager.FEATURE_FINGERPRINT`)
  backed by `BiometricManager`, `BiometricPrompt`, `FingerprintManager` and `KeyguardManager`,
  configured with `--biometrics enrolled|auto` and driven with `biometrics` control or adb commands.
  An `AudioTrack` plays in silence at the right speed.
- Java EGL10, EGL14 and translated ARM64 EGL use software rendering. The reported OpenGL ES
  version is 3.0. ES 2 and 3 contexts support a subset of the API. Pbuffers, windows and textures
  are limited to 4096 pixels per side. `GLSurfaceView` runs its renderer on its own thread.
  A native window can request a fixed buffer size. ART scales that buffer to the window.
  A SurfaceTexture receives the buffer at the size the app drew.
  The CPU renderer draws indexed and non-indexed triangles, strips and fans, with matrix transforms,
  vertex colors, depth testing, culling and blending. Java and native EGL can set presentation
  timestamps for an `ImageReader` or standalone `SurfaceTexture`. The GLSL ES 1.00 and 3.00 subset
  handles simple conditional directives and object macros. Fragment shaders can combine several
  2D and external texture samples using one set of texture coordinates, including constant indices
  into sampler arrays. Unsupported expressions fail compilation with a diagnostic.
  Offscreen rendering supports RGBA8 texture attachments at level zero, color and depth renderbuffers
  with up to four samples, and nearest-neighbor color resolves. Array layers track changes
  to texture storage. A failed read from an incomplete or multisampled framebuffer leaves
  the destination unchanged. The stencil buffer has eight bits
  per sample and supports separate front and back operations. General GLSL, ES 1 contexts and
  Vulkan are unavailable.
- The public `java.*` and `javax.*` API of the JDK that Android has too is there for the app: its classes can extend
  and implement library types, and both sides see one object. Reflection, `Proxy`, method handles, `VarHandle`,
  atomics, `Unsafe` fields and serialization work on the app's own classes. A type Android lacks (`java.awt`, for one)
  is missing for the app as well. Files, processes, properties, threads, class loading and `System.exit` stay inside
  the app: it cannot start a host program or read a host file. Stack traces name the app's methods without line numbers.
- `java.io`, `java.nio.file`, `android.system.Os` and `ParcelFileDescriptor` share one set of files with modes,
  symbolic links, FIFOs, pipes, in-VM `mmap`/`SharedMemory`, Linux `inotify` (for translated ARM64 code) and
  the `/proc` and `/sys` files apps read. `Os` sockets and `FileStore` are refused with their name.
- SQLite is the host's own library through `java.lang.foreign`, so it needs a JDK 22 or newer. Transactions,
  write-ahead logging, cursor windows, triggers, bound types and Android's exceptions work as Room and SQLDelight use
  them. Functions written in Java for SQL and `SQLiteRawStatement` do not.
- Android's security providers answer under their names with the JDK's algorithms. An app can add, remove and reorder
  providers, its own Bouncy Castle or Conscrypt among them, and that changes nothing outside the app. The host JDK
  still applies its provider checks. On Windows, Oracle JDK 22.0.2 refused the fixture's unsigned cipher provider. The Android key
  store makes and keeps real keys in memory for one launch. A key that needs the user to unlock the device is refused.
- `android.icu` has locales, dates, numbers, plurals, collation, breaks and units from the JDK's data. Its wording
  can differ from a phone's for rare locales, and unit names are translated for Latin-script languages only. There are
  no calendars other than the Gregorian one.
- Network service discovery finds the services the app itself registers, not those on your network.
- [JNI](art-jni.md) needs a separate `--allow-native` opt-in. Linux can load some same-architecture
  Android ELF libraries with the optional bridge. macOS, Linux amd64 and Windows x64 can interpret ARM64
  libraries directly from an APK. Pass `--translate-arm64` to select ARM64 in a multi-ABI app.
  The [coverage and release APK checks](art-jni.md) describe which calls work. Host JNI builds also work
  on Windows, macOS and Linux.
- Layouts, styles, theme attributes, menus, animations and drawables come from the app's compiled resources, or from the
  part of the platform's that apps can name. AppCompat, Material, ConstraintLayout, RecyclerView and ViewPager2 run from
  the app's own code on the engine's views. Platform dialogs, popup windows, lists, spinners, action bars, search fields,
  number wheels, calendars, clocks and their dialogs are there, and so are tabs, magnifiers and remote views. A group with
  `addStatesFromChildren` looks focused or pressed when a child is, as Material's text fields do. Scene
  transitions run (between scenes and on the popups an app gives them to, not between activities), drags go from view to view and into text fields, and `PixelCopy` reads the window. Edges stretch in no
  list: one that scrolls past its end glows. The keyboard and the system bars come and go in one step, so an app that
  asks to move them itself is told no. No text classifier is installed.
  Text is selected and its handles moved by hand, with the platform's bar of actions, and `setTextFilterEnabled` lists
  filter by typing. A long list with `setFastScrollEnabled` has its handle, with the section it passes. Apps that target Android 15 or later draw behind the system bars, as they must on a phone. Control and a letter
  reaches the view with focus, the screen and then the options menu. `viewtree`
  prints the views with their sizes in the default engine's format. A web page or a contact that an app hands to another
  app gets a notice on the screen, since no such app is installed.
- The APK stays open while the app runs; replacing it by rename (atomic swap) keeps mapped `STORED` DEX
  and `resources.arsc` intact, while modifying or truncating the file in place can affect running reads
  (matching the default engine). Layouts, drawables and assets read after a rebuild come from the new file.
- By default a `WebView` shows plain local markup, links and pictures. On an Apple Silicon Mac with
  macOS 14 or newer and a login session, `--webview offline` uses the installed WebKit adapter for
  local HTML, and `--webview on` enables online HTTP/HTTPS and WebSocket pages routed through the
  JVM's transport (keeping WebKit's direct network proxy closed and honoring `--no-network`,
  `--network-host`, `--network-trust` and `INTERNET`). Both modes support taps, scrolling,
  keyboard and input method editing, virtual page accessibility nodes, script evaluation,
  `shouldInterceptRequest` and public guest methods annotated with `@JavascriptInterface`.
  Use trusted APKs and trusted page content. Any script in the document can call those methods.
  On commit, the client receives the history address in `doUpdateVisitedHistory` and the page address
  in `onPageCommitVisible`. `createWebMessageChannel()`, `postWebMessage(WebMessage, Uri)`,
  `WebMessagePort` transfer to and from JavaScript (`window.onmessage` and `event.ports`), and
  AndroidX `WebViewCompat.addWebMessageListener` work on macOS WKWebView pages (both offline and
  online). `createPrintDocumentAdapter` lays out and renders the current page into a `PdfDocument`
  via `onLayout`/`onWrite`; interactive PDF viewing and a system print spooler remain unsupported.
  In `--webview offline`, an explicit HTTPS base with a valid host and no credentials gives in-memory
  HTML its origin on macOS, other bases use `about:blank`, and the page cannot fetch web resources.
  Add `--no-network` to also restrict the APK's own network access. When the macOS WebKit adapter is
  installed, `Packages` reports `com.android.webview` and `android.software.webview`. It remembers
  service worker settings without running workers.
  Traces include local navigation times only. Pages with an HTTPS base share cookies with the guest's
  `CookieManager`. A change may take a moment to appear in an open page. HttpOnly values stay in
  the guest. Script can briefly see its own write under the same name until the manager next reads
  the page store. `CookieManager.flush()` saves cookies in the guest's data directory.
  AndroidX profiles isolate cookies and DOM storage. Select a profile before loading a page.
  With a data slot, saved cookies survive a restart. DOM storage lasts for the current guest.
- `--locale TAG` selects the device locale (default `en-US`). The resource reader handles scalar strings,
  integers, booleans and colors with default, language, region and SDK qualifiers. Asset reads are capped
  at 8 MiB per file. Try `--locale pt-BR testapks/locale-fixture/locale-fixture.apk` to see the application
  log its localized greeting and finish.
- **Use trusted APKs only.** The interpreter lacks Android's verifier and process isolation. On a Mac the launcher runs it
  in [a sandbox](#the-mac-sandbox). On Linux run it in a container. On Windows nothing confines it. Guest files, SQLite databases and preferences live for one launch unless
  you choose `--data-slots NAME`. ART keeps its own files separate from the default runtime.
  Use `--fresh` to start that slot empty and `--data-file` or `--sdcard-file` for initial files.
  The app's files may take 1 GiB in 100,000 entries. Large ones are kept in temporary files. Host JNI has your account's
  access to the host, on a Mac less what the sandbox denies.
  The control client can write a screenshot to a path on the host. Use a token on a shared machine.
- Supported launch options include `--activity NAME`, `--ez KEY true|false`, `--device NAME`, `--appearance light|dark`, `--font-scale FACTOR`, `--soft-keyboard`, `--permissions ask|screen|grant|deny`, `--headless`, `--shot FILE`,
  `--build FIELD=VALUE`, `--serial VALUE`, `--feature NAME[=false]`, `--setting TABLE:KEY=VALUE`,
  `--max-fps N`, `--processes one|declared`, `--timezone ZONE`, `--clock TIME`, `--anim-scale N`, `--no-activity`, `--broadcast INTENT`,
  `--exit-after-first-frame`, `--control PORT|auto`, `--control-token-file FILE`, `--no-sandbox` and `--timeout SEC`.
  `--no-activity` starts the application headlessly, with adb and control available on request. Commands such as `back`
  return an error until an activity opens. Omit `--activity`, `--ez`, `--shot`, `--exit-after-first-frame` and
  `--instrument` in this mode.
  There is no host autofill. For an offline run, leave native code disabled or explicitly select
  `--allow-native --translate-arm64 --no-network`. This combination forces the Java interpreter for guest
  ARM64 libraries and excludes host JNI. There is no standby, translation cache or dependency on the normal runtime's jars.
- Control listens on IPv4 loopback. Try `ping`, `ui tree`, `ui find text=Save`, `settle`, `config`, `display`, `device tablet`, `rotate`, `appearance dark`, `fontscale 1.3`, `network offline`, `frames`, `fps`, `activity`, `stack`, `nodes`, `viewtree`, `insets`, `tap X Y`, `tap-text LABEL`,
  `drag X Y X2 Y2`, `hover X Y` (the mouse with no button down), `pinch CX CY FROM TO`, `key NAME [COUNT] [ctrl|shift|alt|meta]`, `type TEXT`, `keyboard status`, `back`, `backgesture start X Y left|right`, `backgesture progress X Y P`, `backgesture cancel|commit`, `recreate`, `home`, `resume`, `process-death`, `lock`, `unlock`, `timezone ZONE`, `clock TIME`, `animscale N`, `jobs [run ID]`, `services`, `logcat on|off`, `shot FILE`, `redraw`, `stats` and `quit`.
  `backgesture` is a back swipe: an app that opted in to platform back gets its progress, and `start` answers where Back
  would go (`target=app|activity|home`).
  `redraw` draws the current screen and answers with a checksum of its pixels, without writing a file.
  `open URI` can deliver a matching scheme to the current exported singleTop activity. It does not
  open a host browser. Prefix a command with `checked` to get an explicit `ok` or `failed`. Exit status is 0 for completion,
  2 for invalid options, input or unsupported APIs, 10 for an uncaught guest exception and 124 for a timeout.

## The Mac sandbox

The macOS launcher runs ART and its child processes under `sandbox-exec` by default. The same restrictions
apply to host JNI libraries and plugins.

- **Reads.** ART can read the JDK, macOS system files, engine options, runtime files and class archive.
  It can read the APK and files you supply with `--instrument`, `--plugin`, `--network replay`,
  `--control-token-file` and `APKSIM_ART_FFMPEG`. With `--adb` it can read the Android SDK build tools.
  The rest of the checkout, home folders, mounted volumes and temporary folders are private.
- **Writes.** Each launch gets its own temporary folder, normally removed on exit. `--data-slots NAME` lets the
  app read and write that package's slots with that name. The launcher protects its options and class archive.
- **Test artifacts.** During instrumentation, ART can read and write the folders you name with
  `--bundles` and `--coverage`, and the `googletest` folder under `--test-outputs` (by default under
  `cache/test-outputs` in the state folder). Use dedicated directories, for example `work/reports` in a checkout.
- **Screenshots.** `--shot FILE` grants write access to that file. Choose a regular file or a new name.
  Symlinks are refused. With `--control`, save `.png` files in existing folders under `/tmp` or in the state
  folder's `screenshots` directory (`work/screenshots` in a checkout).
- **Network.** `--no-network` and `--network replay` block outbound connections, including loopback.
  With `--processes declared`, offline processes exchange Binder calls and pipes over Unix sockets private to the launch.
  Online launches can reach servers on your Mac and network, including other simulators' control ports.
  The sandbox blocks Unix sockets such as those of SSH agents and container engines.

The sandbox also restricts opening applications, sending Apple events, accessing the clipboard, signaling
other processes, changing preferences and typing into the terminal that started the launch.

Only an explicit `--no-sandbox` flag on the command line turns this off. A saved flag is ignored.
If macOS refuses to start a sandbox inside an existing one, the launch fails. Paths containing quotes,
backslashes or line breaks are unsupported.

**Use trusted APKs and plugins only.** These limits still apply.

- Host JNI and plugins can read inherited environment variables and standard streams. Keep credentials out of them.
- Other macOS services remain reachable. File metadata may be visible to code that guesses a path.
  The network restrictions leave incoming connections available for control and adb.
- With `--webview offline`, WebKit processes run under Apple's sandbox. Content rules keep the page offline.
- An APK claiming another app's package name can access its named slots.
- Tools that start the JAR directly with `java`, such as `scripts/art-ready.py`, run outside the launcher sandbox.

`python3 scripts/art-sandbox-check.py` checks file and network access from a shell, an app's native method
and a plugin, with and without the sandbox.

## Measuring it

`stats` includes `frames`, `heapUsedMb`, `footprintMb`, `cpuMs`, `pid`, `engine=art`, loaded DEX classes and
executed instructions. Heap and footprint are in MiB. The footprint covers the Java process, including native
graphics allocations. It uses Linux RSS, macOS physical footprint or the Windows working set. On Windows,
if PowerShell cannot report the working set, ART asks `tasklist` for the same process. An unavailable
reading is -1. A separate shell used to start the process is outside this figure.
The ART display reports 120 Hz. Use `--max-fps N` at launch or `maxfps N` over control to cap
redraws, frame callbacks and visible EGL swaps at 1 to 120 fps. The default is 120. Actual
throughput depends on the app and host. `frames` stands still on an unchanged screen.
A control command that changes something draws at once.
`jitMethods`, `jitClassKb` and `jitMs` say how many DEX methods and loops were compiled, into how many KiB
of JVM classes, and in how much time. `jitFailed` counts those that stay interpreted.
With ARM64 translation, `arm64Calls` counts JNI method invocations, `arm64Instructions` counts guest
execution steps including bridge traps, and `arm64Bytes` counts live guest mappings in bytes. These
mappings use the Java heap and are already included in the process footprint.

```bash
python3 scripts/bench.py 5 --engine art --cold --headless --mem testapks/focus-fixture/focus-fixture.apk
python3 scripts/art-check.py
python3 scripts/art-check.py --compare 3 --min-saving 50
```

The last command also needs a working default runtime on Linux or macOS. It alternates cold headless launches
of each engine after warming their caches. It samples `stats` six seconds after the first frame, using the
idle interval and comparison from `scripts/startup-gate.py`. For each APK the median must stay within the
`scripts/footprint-gate.json` idle allowance of 5% plus 2 MiB above the local default engine. The optional
`--min-saving 50` also requires the interpreter's median to be at least 50% lower on **each** screen. Build the sample and enable SQLite for
both of the sample's activities to take part. The Mac startup gate, warm starts and standby measurements
remain separate.

An example on Linux x86-64 with JDK 24.0.2, using three pairs per screen and standby disabled, gave these
process medians. Results depend on the host, JDK and APK.

| Screen | Default idle RSS | Interpreter idle RSS | Default used heap | Interpreter used heap |
|---|---:|---:|---:|---:|
| Focus fixture | 169 MiB | 70 MiB | 11 MiB | 4 MiB |
| Keyboard fixture | 175 MiB | 70 MiB | 12 MiB | 4 MiB |
| Sample APK, `SecondActivity` | 210 MiB | 91 MiB | 18 MiB | 4 MiB |

On a Mac the two are close. `footprintMb` there is macOS's physical footprint, which leaves out clean
pages mapped from files. The default engine maps its classes from such a file and trims itself when idle, so its number
is low, although its RSS is mostly higher. Medians of two to three launches on an Apple Silicon Mac with JDK
24, 6 to 8 seconds after the first frame:

| App | Default footprint | Interpreter footprint |
|---|---:|---:|
| A notes app (views) | 62 MB | 61 MB |
| A unit converter (views) | 62 MB | 73 MB |

This small sample uses more memory than in the default engine, and more time. Three alternating launches with standbys off, 9 seconds after the
first frame. The tap times run from the command to the new screen's text, for three tabs:

| Sample APK, Compose home | Default engine | Interpreter |
|---|---:|---:|
| First frame | 850 to 925 ms | 1,320 to 1,390 ms |
| Footprint | 76 MB | 143 MB, now 85 MB |
| RSS | 188 MB | 243 MB |
| First tap on each tab | 50 to 155 ms | 150 to 270 ms |
| Later taps, median | 27 ms | 82 ms |

The 85 MB are from later launches of the interpreter alone, with the class archive and the idle collection below. Whole apps
use less than in the default engine. After the taps of `scripts/art-ready.py`, two recreations and 8 seconds of quiet, each of 27
apps had a smaller footprint, by 9 to 54 MiB for Compose apps and 22 to 75 MiB for apps with views.

The build also writes `work/art.jsa`, the engine's own classes in the form the JDK maps (36 MB on disk), and `work/art.options`,
which the launchers pass to the JVM. It saves about 10 MB for each app and starts it earlier. It fits only the JDK that built it.
Another one ignores it. To start the engine with `java` yourself, add `@work/art.options` after `@art/jvm.options`.

An app with frequent timers can keep drawing between collections. After a large burst of
allocations ART can reclaim memory sooner, with at least eight seconds and 50 times the
previous collection pause between busy collections. This can interrupt a frame on a busy host.

For apps using JNI the launcher allows a larger heap. Only the optimizing compiler profile
(Flutter and plain JavaScript bundles) also increases the C1 inlining limit. Raising it for
every APK with a native library increased compilation time and footprint on Compose screens.

The launcher sets `MallocSpaceEfficient=1` for this engine. Without it macOS keeps the memory of finished JIT compilations
resident, which adds 13 to 50 MB. Set the variable yourself to choose another value.

These screens ran with native code disabled. The [ARM64 comparison](art-jni.md) uses a separate
two-worker APK with native code enabled and checks the result after each recreation.

## How DEX code runs

When a class loads, the engine indexes its methods. It keeps an execution counter and compiler state
only for methods it resolves. Reading `stats` does not create those records for unused methods.

Every method starts in the interpreter. One that has executed 3,000 instructions, or a loop still running after 1,024
turns, is compiled on a background thread to a JVM class. Later calls use it, and a running loop moves over at its next
turn. A library method called 48 times from one place gets a direct JDK call there. All of this
happens in plain Java on JDK 17 and newer, and no app code is kept between launches. For a suspected miscompile, compare with

```bash
java @art/jvm.options -Dapksim.art.jit=false -jar work/art.jar --headless app.apk                          # interpret only
java @art/jvm.options -Dapksim.art.jitSync=true -Dapksim.art.jitThreshold=0 -jar work/art.jar --headless app.apk   # compile all
```

`-Dapksim.art.jitTrace=true` logs each compiled method. `scripts/art-check.py` runs the language fixture
(`testapks/vm-fixture`) in all three ways against the answers of a JVM. To measure throughput, or two builds against
each other on real APKs, use

```bash
python3 scripts/art-bench.py --ms 500
python3 scripts/art-bench.py --only none --jar before.jar --jar work/art.jar app.apk
```

`art/jvm.options` stops the JVM at its first compiler (C1). On an M-series Mac, letting it go on to C2 made the
benchmark's loops up to 7 times faster, but doubled the CPU time of a launch and added 17 to 50 MiB, and app
startup got no faster. The launchers use C2 (`art/jvm-c2.options`) only for Flutter apps, whose native code
draws every frame, and React Native apps with a bundle of plain JavaScript, which their native code compiles. Set `-XX:TieredStopAtLevel=4 -XX:CICompilerCount=3` after the options file to try it on a compute-heavy app.

Java methods that an app calls are reached by native reflection for their first 200 calls and by a method handle
after that (`HostCode`): each handle costs the JDK new classes and a fifth of a millisecond, a call by reflection a fifth of a
microsecond, and most methods are called only a few times. `MetaspaceSize` avoids a full collection while an app starts.

The first tap on a screen runs mostly engine code that the JVM has not compiled yet, so what counts there is how much of it a
call passes. The platform's answer to a call is looked for along a route that is worked out once for each type (`Route`),
and the class files of compiled methods are written without strings for their constants (`ClassBytes`). Medians of five
interleaved launches of each build, from the tap to the new screen, M-series Mac, JDK 24:

| First tap that opens a screen | Before | After | CPU instructions |
|---|---:|---:|---:|
| A weather app's settings (Compose) | 225 ms | 205 ms | 15% fewer |
| A podcast app's first tab (views) | 133 ms | 108 ms | 15% fewer |
| Its second tab | 107 ms | 84 ms | 18% fewer |
| A dialog of a notification app (views) | 201 ms | 174 ms | 14% fewer |

First frames came 0 to 18% sooner. Tried and left out, with no gain beyond the noise: young generations of 12 and
16 MB, which collect less often and pause longer, two or three C1 threads, lower C1 thresholds, and filling the straight part of
round-cornered shapes as rectangles.

## Stress and compatibility checks

```bash
python3 scripts/art-check.py --cycles 200 --compose-cycles 500
python3 scripts/art-corpus.py --rounds 2 --jobs 3 --sample-activities --report work/art-corpus.json
python3 scripts/art-corpus.py --rounds 10 --require-all path/to/trusted.apk
python3 scripts/art-corpus.py --pinned markor,notepad --rounds 3 --report work/art-pinned.json
```

The first command checks activity recreation, deeper navigation and Back, then repeatedly saves and
unsaves a place, changes tabs, renames a trip, opens a dialog and checks state. It records memory after
32 seconds of quiet and fails on growth over 32 MiB. On Windows add `--windows pwsh` or
`--windows powershell` to `art-check.py`.

On the same Linux host, 200 recreation and navigation cycles took the View screen from 91 to
93 MiB RSS.
On an Apple Silicon Mac the Compose loop's idle footprint was 194 MB after 25 cycles and 209 MB after 60.
The first 25 cycles load and compile the app's Compose code, so the check compares with the idle footprint after them.
These checks use the control channel and headless layout. They do not measure sustained GPU load.

A first frame alone does not make an app usable. `python3 scripts/art-ready.py --set scripts/art-ready-dev.json` runs
a scripted interaction in real apps, recreates them and can compare their screens with the default engine's
([Is the ART engine ready?](art-ready.md)).

The corpus check runs each case in a fresh process with APK native code disabled by default.
Use `--trusted-arm64` to translate ARM64 code offline for the bundled native fixtures and the sample
native surface. The sample restart case goes through its caller so the helper receives its intents.
Use `--direct-activities` to exercise the helper without them. See [app restarts](restart.md) for
the conditions under which single-process ART starts a fresh guest and preserves the control connection.

The check distinguishes
a rendered first frame, an app finishing before a frame, unsupported input or APIs, guest exceptions,
timeouts and engine errors. Inconsistent outcomes, engine errors and timeouts fail the run. Use
`--require-all` to fail on unsupported cases and guest exceptions too. With no APK arguments or pinned names it uses
tracked fixtures, excluding test APKs. With `--pinned` it reuses or downloads the named builds
from `scripts/corpus.json` using the [corpus](corpus.md) cache and SHA-256 checks. A missing download
fails the command before any launches. Select only apps you trust. `--sample-activities` adds the compiled sample's enabled
components. Some need special intents or services. A first frame alone says nothing about later
interaction or pixel fidelity.

An Apple Silicon Mac with JDK 24 completed one offline launch of each target with no engine error or timeout. This sample measures the repository's own fixtures and activities. It cannot predict an
unrelated app's compatibility.

| Target | First frame | Finished before drawing | Unsupported | App exception |
|---|---:|---:|---:|---:|
| 33 fixture APKs, default activity | 27 | 2 | 1 | 3 |
| 78 sample activities and aliases | 75 | 1 | 0 | 2 |

The early finishes are the Kotlin reflection and locale fixtures and an activity that only posts a notification.
The launch-priority fixture contains a manifest and resources without executable code.
Three exceptions come from native libraries disabled in this check, one from an activity
that needs extras from its caller, and one from a library fixture that checks a setting
supplied only by the default runtime. The resource-only fixture now selects `.High` in the manifest check.
In a separate offline run with `--allow-native --translate-arm64`, all three native targets drew a first
frame. NativeSurfaceActivity's 32×24 software buffer filled the TextureView with the expected red and green
quadrants. The native EGL path now also draws into a TextureView in the headless `NativeEglTest` checks.

## Recent issue reproductions

On macOS the two engines pass the five offline cases in `scripts/art-issues.py` for Guard, Pool,
Ids, Cursor and Keyboard. The commands are `python3 scripts/art-issues.py --engine apksim`
and `python3 scripts/art-issues.py --engine art`. They use reduced fixtures.
With the debug Compose app and its test APK built, run
`python3 scripts/art-guest-check.py --descriptors --graphics --webview` on macOS for offline
instrumentation checks. Add `--art-install DIR` to run them against a macOS package in a fresh home
using its bundled Java. The 27 descriptor cases cover Java and translated ARM64 ownership,
shared offsets, duplication, pipes, Parcel copies and truncation, socket adoption and close listeners. Java streams can read and write
adopted, connected stream sockets. Datagram sockets, listeners and unconnected sockets
cannot be opened as file streams. The Linux results below refer to the indicated earlier revision.

These headless checks compare a source build at `218cc95b` with the optional engine on Linux x86-64
and JDK 24. The tests exercise the reported operations in small APKs. They do not establish that
the reporters' complete apps run, or that other platforms have the same results.

| Report and operation | Default engine | Optional engine |
|---|---|---|
| [#1455](https://github.com/aglose/apksim/issues/1455) Main-thread guard | Posted back to the blocked looper and timed out | Took the immediate branch. Two workers had distinct IDs |
| [#1565](https://github.com/aglose/apksim/pull/1565) and [#1566](https://github.com/aglose/apksim/issues/1566) Parcel reads and copies | Failed all four checks on this revision | Read zero at the end, past the end and on a short read without advancing. Overwrote the selected bytes on append |
| [#1366](https://github.com/aglose/apksim/issues/1366) Older NDK lookup of `ro.build.version.sdk` | Returned an empty value | Returned 37, matching Java and the native API level function |
| [#1190](https://github.com/aglose/apksim/issues/1190) Exported JNI method in a dependency | Resolved after only the parent was loaded | Resolved after only the parent was loaded |
| [#1194](https://github.com/aglose/apksim/issues/1194) Raise the core pool size before the maximum | Passed | Passed |
| [#1519](https://github.com/aglose/apksim/issues/1519) Inspect three small view IDs ten times with `nodes` | No invalid-ID warnings | No invalid-ID warnings |
| [#1269](https://github.com/aglose/apksim/issues/1269) App hides the software keyboard | Stayed hidden | Stayed hidden |
| [#1221](https://github.com/aglose/apksim/issues/1221) D-pad and Tab on a phone and TV | 21 checks passed | 21 checks passed |

Run the comparisons from a checkout with both engines built. The issue runner exits nonzero when any
tested behavior differs from the expected Android result, including the differences above. Logs go to
`work/art-issues/ENGINE/`. Omit `--native` to skip compiling and loading the test ELF libraries.
The same-architecture native check needs Linux, a C compiler and the [optional bridge](art-jni.md).
To exercise ARM64 translation on Linux x86-64, set `ZIG` to the absolute path of Zig 0.13 and run
`python3 scripts/art-issues.py --arm64 --case NativeIds --cycles 500`. This cross-compiles the
same C source, packages only ARM64 libraries and checks that the interpreter executed JNI.
It covers the native thread ID, SDK property callback and dependency tests for #1455, #1366 and #1190.
On Linux x86-64 the translated test passed 500 recreations, totaling 1,503 JNI calls. Guest mappings
stayed at 337,842 bytes and idle RSS grew from 72 to 76 MiB. The guest proc filesystem check covers
only existence of the current thread and process directories.

```bash
python3 scripts/art-issues.py --engine apksim --rounds 3 --native
python3 scripts/art-issues.py --engine art --rounds 3 --native
python3 scripts/focus-check.py
python3 scripts/focus-check.py --engine art
python3 scripts/art-issues.py --case Guard --cycles 500
python3 scripts/art-issues.py --native --case NativeIds --cycles 500
```

The last two commands each completed 500 recreations of the activity in one process. After a
32-second cooldown, idle RSS went from 69 to 74 MiB for the guard and from 71 to 74 MiB for
the JNI check. Used heap ended at 3 MiB in both. The checks require at least one new frame per
recreation and allow up to 32 MiB of idle RSS growth.

The guard waits at most 400 ms when it would otherwise block forever. The native check loads the
parent library from a worker, compares the managed IDs with Bionic's `gettid`, `pthread_gettid_np`
and `syscall(SYS_gettid)`, and checks that each reported task directory exists. Direct kernel
instructions and host JNI libraries can still see the underlying JVM thread. The keyboard check
covers visibility and insets only. The Parcel checks omit Binder, descriptor ownership and
uninitialized gaps. The SDK probe stops before MapLibre initialization or rendering.

For [#1297](https://github.com/aglose/apksim/issues/1297), both engines give the 52 answers of an emulator without a
credential provider, through Android's Credential Manager and androidx's. `scripts/art-check.py` compares them on this engine.

### Compare the two engines directly

Build the probe with `(cd testapks/composeapp && ./gradlew :probe:assembleDebug)` and build both
runtimes. Run `python3 scripts/art-parity.py --json work/runtime-answers.json` on macOS or Linux.
Add `--instrument APP.apk TEST.apk` with the Compose sample and its test APK for a third context.
This runs the same probe offline and headless on each engine. The command exits nonzero for a
different, missing or timed out answer. The report compares the two actual runs, including shared
exceptions. Agreement does not by itself prove correct Android behavior. Keep the independent
[device checks](conformance.md) for that.
