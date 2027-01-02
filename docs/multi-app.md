# Several apps at once

Running several APKs together, as Android does: each app in a process of its own, a small system process
that owns the screen, the home screen, recents and input, and a broker for the calls between apps (intents, results,
bound services, broadcasts, providers). Phases 1 to 4 are done (`apksim os`, below, activities, bound services, broadcasts and content providers across
apps); windows (split screen, picture-in-picture, the notification shade) are still to come. It keeps what makes apksim fast: a one-APK launch does not change, and each
app's process is a pre-booted JVM (a standby), so opening an app costs a warm launch, not a cold one.

Why processes and not several apps in one JVM: apksim loads the Android framework once, from the app class loader, so
the startup cache can hold it, and Robolectric normally uses one Application and one main looper per JVM. Separate processes
also keep a crash to one app and a macOS sandbox per app. A [two-fixture experiment](#two-fixtures-in-one-jvm)
measures the cost of independent app contexts within a shared JVM. The [tiled experiment](#three-live-windows-in-one-jvm)
also runs trusted APKs side by side, with [two to six windows in the Mac shell](#one-shared-task-in-the-mac-shell).

## Using it

### Using the ART engine

Choose one engine for the whole session. Omit `--engine` for the default runtime. For the
experimental [DEX interpreter](art.md), use trusted local APKs with distinct package names.

```bash
apksim os --engine art --headless APP.apk PEER.apk [THIRD.apk]
apksim os --engine art APP.apk PEER.apk     # Mac window
```

Each app gets its own JVM, control port and temporary data. The Mac sandbox allows each child
to read the specified APKs. Each interpreter reads the other apps' manifests and loads only
its own DEX. ART sessions skip saved defaults, standby processes and automatic relaunch on exit.
A source checkout needs `scripts/build-art.sh` and, for the Mac window, `scripts/build-native.sh`.

The headless command prints the [same control ports](#two-or-three-apps-without-a-window)
as the default engine. An explicit activity or matching DEFAULT intent can start a peer, including
for a result. Nested requests work. If the peer exits, its caller gets a cancelled result.
An unordered broadcast naming a package or component can start a manifest receiver without
opening an activity. Only enabled, exported components without a permission requirement are
available. Basic package and application lookups respect explicit `<queries><package>` entries,
`QUERY_ALL_PACKAGES` and pre-30 target SDKs. Activity starts can also target an unseen app.

ART's cross-app support is narrower than the default engine's. There is no cross-app service
binding, provider access, URI grant, dynamic receiver delivery, ordered broadcast, caller identity
or forwarding a result to a third app. Use self-contained Intent parcels up to 1 MiB, without
file descriptors or Binder handles. The Mac shell can display ART frames and switch tasks.
It uses fallback icons unless already cached and does not mirror ART notifications. The shared
JVM desktop below requires the default engine. The remaining examples and measurements on
this page use that engine.

### One shared task in the Mac shell

From a built Mac checkout with JDK 24, choose two to six **trusted standalone APKs**. Give
each a different package name. The helper copies them into a new directory and builds the
desktop plugin locally. The first APK is the primary and starts with keyboard focus.

```bash
python3 scripts/shared_jvm.py work/desktop --apps A.apk B.apk C.apk
./apksim os --shared-jvm work/desktop --window background
```

Bring the window forward and click Workspace in the dock. Each app opens its launcher screen
in input order, in one row for up to three apps and two rows for larger groups. Click any
exposed part of a window to raise it and give it keyboard focus. A mint border marks focus.

- Drag the title bar to move an app. Drag the striped lower-right corner to resize it.
- Click **Tile all** on any title bar to recover a covered window or restore the original layout.
- Open an activity inside an app—or an exported activity in another app in the group,
  explicitly or by matching `DEFAULT` intent filter—to put it on the caller's window stack.
  The other windows stay interactive. Back (including predictive back) returns to the previous
  activity in the focused window. Moving or resizing a child also changes the frame its parent
  will use on return.
- Cross-package launches enforce `android:exported` and the activity's `android:permission`
  (a refusal is a log line and a cancelled result, not the device's `SecurityException`), set `getCallingPackage()`,
  `getCallingActivity()` and `getReferrer()`, and isolate extras and finish-time results
  through a Parcel copy with the recipient's class loader, where a binder stays its own app's. `FLAG_ACTIVITY_FORWARD_RESULT`
  transfers a pending request to a third app while keeping the original requester as the
  calling activity and the forwarding app as the referrer. Launches with
  `FLAG_ACTIVITY_NEW_TASK`, `singleTask`, `singleInstance` or a non-Activity caller open in
  and raise the target package's slot (cancelling any pending result request immediately with
  `RESULT_CANCELED`, delivering `onNewIntent` with updated `getReferrer()` to a running
  `singleTask` activity, and reviving a closed slot at its saved frame).
- Each window has its own Android task ID (`getTaskId()`), and `ActivityManager.getAppTasks()`
  returns only the calling package's tasks. `documentLaunchMode` (`intoExisting` or `always`),
  `FLAG_ACTIVITY_NEW_DOCUMENT`, `FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_MULTIPLE_TASK` and
  distinct `android:taskAffinity` open additional dynamic cascaded windows that Back closes on
  their root. `AppTask.moveToFront()`, `finishAndRemoveTask()` and `setExcludeFromRecents()`
  act on the targeted task. Home or default Back on a static launcher root backgrounds the
  group. The Mac shell syncs live tasks via `[apksim] system: tasks` and renders one Recents
  card per non-excluded task with a cropped per-task thumbnail: tap a card to focus that task,
  swipe a card up to close only that task (while **Clear all** closes Workspace), or drive
  Recents from the shell control port (`tasks`, `recents-cards`, `open-task`, `close-task`). If
  an app calls `finish()` on its last activity in a static slot, only its window disappears
  until revived by a cross-slot launch or restart. Restart resets all stacks, dynamic tasks and
  the layout.
- Cross-app `bindService()`, `startService()` and `stopService()` run guest services in their
  own `ClassLoader` and `Application` behind an in-JVM Parcel-marshalled Binder proxy (binder
  worker pool, serial FIFO `FLAG_ONEWAY` queues, bidirectional callback `IBinder`s, in-JVM
  `ParcelFileDescriptor` hand-off including pipes, `linkToDeath`, caller virtual UIDs with
  `clearCallingIdentity()` / `restoreCallingIdentity()`, and `SecurityException` on
  `exported=false`). Guest `ContentProvider`s are installed before `Application.onCreate()` and
  enforce `exported`, read/write permissions and URI grants (`grantUriPermission`,
  `revokeUriPermission` and cross-app Intent `FLAG_GRANT_READ_URI_PERMISSION`). The
  Bundles of `call()` (both ways), of queries, inserts, updates and deletes, of typed files and of an
  ordered broadcast's result are copied into the other app's classes; those of `applyBatch()` and a Cursor's extras are not yet. Cross-app
  `sendBroadcast()` and `sendOrderedBroadcast()` enforce `RECEIVER_EXPORTED` /
  `RECEIVER_NOT_EXPORTED`, `setPackage`, permissions and manifest `<receiver>` rules. Guest
  `JobScheduler` scopes jobs per `(package, namespace)` and runs guest `JobService`s in their
  own `ClassLoader`.
- Each package receives a distinct virtual UID in `[10000..19999]` (`ApplicationInfo.uid`,
  `getPackagesForUid()`, `getNameForUid()`, `getOpPackageName()`, per-app
  `checkSelfPermission()` and AOSP-accurate `checkCallingPermission()`). A permission one of the
  desktop's apps declares is granted as if all were installed together: a normal one to whoever asks
  for it, a signature one only to apps signed with the same certificates, a runtime one with
  `--permissions grant`. Uncaught Java
  exceptions in an app—on the main thread, during `View.onDraw` / traversal or on a background
  thread—are contained to that package: apksim logs `FATAL EXCEPTION`, cancels pending
  cross-app `ActivityResults` with `RESULT_CANCELED`, delivers `DeathRecipient.binderDied()`
  and `onServiceDisconnected()`, tears down only the crashed package's windows, services and
  jobs, recovers `Choreographer` / `ViewRootImpl` sync barriers for surviving windows, keeps
  sibling apps interactive, and allows `FLAG_ACTIVITY_NEW_TASK` revival in the same JVM.

Windows can overlap. Minimum size is 320 × 360 pixels in a single row and 320 × 340 in two rows.
The Mac window scales the 1233 × 820 desktop as a unit. Closing Workspace ends the whole group.

**Use only a directory you built and trust.** The shell disables network access and uses
the primary package's `sharedjvm` data slot; guest data is temporary. Ordinary
`apksim os A.apk B.apk` still gives each app its own process and sandbox.

**Remaining limitations** are those inherent to a single shared JVM:
- All APKs and the plugin share one OS process and one macOS sandbox (separate data directories
  do not enforce OS-level access control).
- All apps share one main `Looper` thread, so a long main-thread stall or ANR in one app still
  blocks its siblings.
- Fatal JVM or native crashes (`SIGSEGV`, `OutOfMemoryError`, and non-`StackOverflowError`
  `VirtualMachineError`) cannot be contained to one package and bring down the whole JVM.
- A call to another app's service, or to a binder that came in an Intent, a result or a Bundle, waits
  without a limit. If the main thread makes it and the other side
  posts to the main thread and waits, both wait forever: on a device those are two main threads.
- The primary app starts before the others are known, so until each is started a permission that one
  declares counts as granted to an app that asks for it.
- A `PendingIntent` sent with another app's context (a tap on a guest's notification, too) starts its
  activity as that app, not as its creator: one that is not exported, or whose permission that app
  lacks, is refused.
- An `IntentSender` does not cross in a Bundle between apps. A `PendingIntent` does.
- The Settings pages for drawing over other apps and for accessibility services do not open here.
- A Recents card is a crop of the desktop, so a covered window's card shows what was on top of it.

The helper checks for DEX and a MAIN/LAUNCHER activity or alias and rejects declared split
dependencies. These checks establish neither trust nor runtime compatibility. Apps that need
process-wide initialization, native libraries or a full Android environment may fail.

Rebuild the runtime and prepare a **new directory** to update an older desktop plugin. Use
`activity` and `stack` on the JVM control port to inspect the focused window, `stack PACKAGE`
or `stack TASK_ID` to inspect another app or task without moving focus, `tasks [PKG]` and
`task focus|close TASK_ID` to manage tasks, and `jobs` / `jobs run [PKG] ID` for guest jobs.
On the Mac shell control port, use `tasks`, `recents-cards`, `open-task TASK_ID` and
`close-task TASK_ID`.

Run `python3 scripts/shared-jvm-check.py --stacks` with the Android SDK installed to build
three local APKs with identical activity class names and request codes. It checks nested
launches, a delayed intent from an unfocused app, result delivery, Back and a committed Back
gesture, CLEAR_TOP with SINGLE_TOP, Home, Recents, resizing, restart and closing individual
windows in the background Mac shell.

One run on a 24 GiB M4 Pro used two JVM processors and a 256 MiB heap cap. With a root
and a child in each of three windows, the app JVM used 139.3 MiB of physical footprint
after three seconds idle. Twelve alternating opens and returns took a median of 20.73 ms
and a maximum of 26.17 ms from looking up the button through seeing the expected
accessibility text. This includes control traffic and excludes physical display presentation.
These are small test APKs. The six retained activities include three stopped parents.

Run `python3 scripts/shared-jvm-check.py --cross-app` with the Android SDK installed to build
three local APKs (Alpha, Beta and Gamma) and check cross-app activity launches in the
background Mac shell. It exercises explicit and implicit launches across primary and guests
(including `getCallingPackage()`, `getCallingActivity()`, `getReferrer()`, and Parcel-isolated
extras and finish-time results), a three-app nested chain, `FLAG_ACTIVITY_FORWARD_RESULT`,
explicit and implicit non-exported refusals, `FLAG_ACTIVITY_NEW_TASK` and `singleTask`
cross-slot routing with `onNewIntent` and empty-slot revival, window move and resize
persistence, Back and committed predictive Back, Home and Recents mid-flight, and restart.

One run on a 24 GiB M4 Pro used two JVM processors and a 256 MiB heap cap. After restart and
three seconds idle, the shared JVM used 143.7 MiB of physical footprint. Twelve cross-app open
and return round trips across the three packages took a median of 41.40 ms and a maximum of
73.30 ms from button lookup through seeing both the opened activity and the returned result in
accessibility nodes. This includes control traffic and excludes physical display presentation.
In a separate three-APK probe in the background Mac shell (`app-debug.apk`, `peer` and
`result-fixture.apk`), all three ran in one JVM: `CrossAppActivity` opened `AnswerActivity` on
its own slot (`getCallingPackage()` reported `dev.apksim.composeapp`, returning
`answer: ok, 42 from dev.apksim.peer` on Answer and `answer: cancelled` on Decline), and
`SecretActivity` (`exported=false`) was refused with `RESULT_CANCELED`.

Run `python3 scripts/shared-jvm-check.py --ipc` with the Android SDK installed to build three
local APKs (Alpha, Beta and Gamma) and check in-JVM services, Binder IPC, ContentProviders,
broadcasts and guest jobs in the background Mac shell. It exercises guest `ContentProvider`
installation before `Application.onCreate()`, cross-app `bindService` / `startService` /
`stopService` through the in-JVM Parcel-marshalled Binder proxy (binder worker pool, FIFO
`FLAG_ONEWAY`, bidirectional callback `IBinder`, pipe `ParcelFileDescriptor`, `linkToDeath`,
caller virtual UID with `clearCallingIdentity()` / `restoreCallingIdentity()`, and
`exported=false` `SecurityException`), activities and services behind normal, signature and system
permissions, with Alpha signed by one key and Beta and Gamma by another, an app's own Parcelable through
`ContentResolver.call` and `ContentProviderClient.call`, a binder in an Intent and in a result, public and private `ContentProvider`s with
`grantUriPermission` / `revokeUriPermission` and cross-app Intent
`FLAG_GRANT_READ_URI_PERMISSION`, isolated cross-app `sendBroadcast` / `sendOrderedBroadcast`
(`RECEIVER_EXPORTED` / `RECEIVER_NOT_EXPORTED`, `setPackage`, manifest `<receiver>`), and guest
`JobScheduler` execution in each guest's `ClassLoader` across default and named namespaces.

One run on a 24 GiB M4 Pro used two JVM processors and a 256 MiB heap cap. The shared JVM used
152.0 MiB of physical footprint while idle, and 1,000 synchronous in-JVM Binder calls averaged
26.28 µs per call.

Run `python3 scripts/shared-jvm-check.py --tasks` with the Android SDK installed to build two
local APKs (Alpha and Beta) and check multiple Android tasks per package and per-task Recents
in the background Mac shell. It exercises distinct per-task `getTaskId()`, package-scoped
`ActivityManager.getAppTasks()`, `documentLaunchMode` (`intoExisting` and `always`),
`FLAG_ACTIVITY_NEW_DOCUMENT`, `FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_MULTIPLE_TASK`, distinct
`android:taskAffinity`, `AppTask.moveToFront()`, `finishAndRemoveTask()`,
`setExcludeFromRecents()`, dynamic cascaded windows closed by Back, and real Mac shell per-task
Recents cards synced via `[apksim] system: tasks` (cropped per-task thumbnails, tap-to-focus,
swipe-up-to-close-only-that-task, and shell commands `tasks`, `recents-cards`, `open-task` and
`close-task`).

One run on a 24 GiB M4 Pro used two JVM processors and a 256 MiB heap cap. Across 5 distinct
tasks, the shared JVM used 141.9 MiB of physical footprint while idle.

Run `python3 scripts/shared-jvm-check.py --isolation` with the Android SDK installed to build
three local APKs (Alpha, Beta and Gamma) and check per-app virtual UIDs and Java crash
containment in the background Mac shell. It verifies distinct virtual UIDs in `[10000..19999]`
(`ApplicationInfo.uid`, `getPackagesForUid()`, `getNameForUid()`, `getOpPackageName()`,
per-app `checkSelfPermission()` and AOSP `checkCallingPermission()`) and four crash scenarios
in one surviving JVM: a guest main-thread crash (`FATAL EXCEPTION`, pending cross-app
`ActivityResults` cancelled with `RESULT_CANCELED`, `DeathRecipient.binderDied()` and
`onServiceDisconnected()`, window/service/job teardown and interactive siblings),
`FLAG_ACTIVITY_NEW_TASK` revival, a `View.onDraw` / traversal crash with
`Choreographer` / `ViewRootImpl` sync-barrier recovery, and a guest background-thread crash.

One run on a 24 GiB M4 Pro used two JVM processors and a 256 MiB heap cap. The shared JVM used
147.9 MiB of physical footprint while idle.

Run `python3 scripts/shared-jvm-check.py --apps --compose COMPOSE_APK` with the Android SDK
installed to check the background Mac shell. It opens Focus with Compose as the guest, then
six small APKs (Focus, Keyboard, Reader, a launcher alias reusing Focus's DEX, Navbar and
Picture). It checks that exactly one app JVM runs, changes focus across all windows, exercises
the counter or text input, goes Home and restores state via Recents. It also moves and resizes
a bottom-row window and checks Tile all. Omit `--compose COMPOSE_APK` to use Keyboard in the pair.

On a 24 GiB M4 Pro with two JVM processors and a 256 MiB heap cap, the Focus and Compose
JVM used 195.3 MiB of physical footprint three seconds after returning from Recents. Twelve
alternating title-bar taps took a median of 15.47 ms and a maximum of 17.96 ms. The six small
APKs used 131.7 MiB, with a median of 15.16 ms and a maximum of 18.72 ms. These are single
runs with different app workloads. Timing includes the shell control request, a new shell
frame and confirmation of Android window focus. It excludes physical display presentation.

To try the original demo with the Android SDK installed, replace the preparation command with
`python3 scripts/shared_jvm.py work/desktop COMPOSE_APK`. This builds Trip Notes and a stopwatch.
Pass a trusted SDK Clock 7.1 APK after the sample to use it instead of the stopwatch. Start the
stopwatch, type a city on the left and add a task on the right.

Run the background shell check with `python3 scripts/shared-jvm-check.py --shell --compose COMPOSE_APK`.
To exercise SDK Clock use `--compose-clock COMPOSE_APK CLOCK_APK` in place of `--compose COMPOSE_APK`.
The check uses a temporary directory. It drags and resizes all three windows, types into an
overlap, checks the focus border in rendered frames, cancels a drag and restores the layout.
It also checks the minimum size, screen limits, stopwatch progress, Home, a return via the
Recents card, activity restart and process exit.

With movable windows, one background shell run on a 24 GiB M4 Pro under normal memory pressure
used a local debug Compose sample, the local stopwatch and Trip Notes. At six seconds idle the
single JVM used 140.4 MiB and the shell used 25.1 MiB of physical footprint. Across 12 alternating
taps, the median time to a new shell frame and changed accessibility text was 18.31 ms and the
maximum was 25.27 ms. The shell frame count advanced throughout all eight scripted moves and
resizes. The test checks for live updates without measuring display refresh rate.

Before movable windows, two background shell runs on a 24 GiB M4 Pro used a local debug Compose sample, the local stopwatch
and Trip Notes. macOS reported elevated memory pressure. With two JVM processors, a 256 MiB heap cap
and per-APK AOT off, physical footprint after six seconds idle was 136.8 and 143.6 MiB for the JVM
and 21.7 and 25.1 MiB for the shell. Each run alternated 12 taps between the counter and checklist.
Medians were 18.16 and 19.01 ms, with a slowest tap of 21.59 ms across both runs. Timing includes the
shell control request, a higher shell frame count and the changed accessibility text. It excludes
physical display presentation. This is a short input check, not a comparison with three separate JVMs.
The final run and a separate-process smoke test each logged one unsupported
`SurfaceControl.nativeSetBackgroundBlurRadius` call. No cached surface warning appeared in either
shared run. SDK Clock was unavailable for the shell check.

### Two or three apps without a window

```bash
apksim os --headless APP.apk PEER.apk [THIRD.apk]
```

This is the form with an APK straight after `--headless`. With an option there (`--control`, `--open`, `--fresh`)
the command is the shell with one control port instead, described under [Without a window](#without-a-window).

Use local APKs with different package names. The first opens its launcher activity. Each app knows the others'
manifests from startup, subject to Android package visibility. Either peer starts only when an activity,
service bind, provider request or explicit broadcast needs it. Only the requested activity opens. An implicit
broadcast reaches the other running apps without starting any. A peer can call another peer directly.

The command prints `[os] app control port N` on stdout, then `[os] peer control port M` when the second APK starts.
The third is always `peer2`, even if it starts before the second.
Those are the apps' own loopback ports. Send each one ordinary [control commands](internals/control-commands.md).
For example, from a checkout with the Compose test app first and its peer second, substitute the printed numbers
for N and M in another terminal.

```bash
python3 scripts/drive.py N 'open apksim://crossapp' settle 'tap-text Bind the service'
python3 scripts/drive.py M activity stats    # no activity, zero frames
python3 scripts/drive.py N 'tap-text Ask the peer'
python3 scripts/drive.py M 'wait until text=Answer' 'tap-text Answer'
python3 scripts/drive.py N 'wait until textContains=42 from dev.apksim.peer' nodes quit
```

For a result the caller goes home, then resumes after its last pending result. If A asks B and B asks C,
losing C resumes B. A still waits for B. A peer that exits or fails to announce a port within 30 seconds
breaks its bindings and cancels pending results. Another request can start a fresh peer on a new port. Quitting
the first app ends the session. SIGINT, SIGHUP or SIGTERM to the coordinator also stops its children.

This mode uses Python 3 and the normal app data slots. It skips saved launch options, standby processes and
background cache training. An existing startup cache still helps. Use trusted APKs on a trusted host, as the
control ports have no token. There is no shared window, shell control port, general task switcher or unified
device settings. A plain start without a result delivers the intent but leaves foreground management to the
driver (`home` and `resume`). The coordinator accepts lines up to 2 MiB, 128 queued commands or 8 MiB per
app and 1,024 outstanding requests and bindings. Exceeding those limits ends the session.

### Using the Mac window

```bash
apksim os APP.apk OTHER.apk ...      # Mac only; without a window anywhere, below
```

For checks, add `--window background --weather off` to open behind the active window without a weather lookup.
The default is `--window front`. Set `APKSIM_STANDBY=0` to run without the pool.

One window opens on a home screen that looks and works like a Pixel's: the date at the top left with the weather under
it, the first four apps in the dock (no labels there), the rest on a four-column grid above it, a search pill under the
dock, Android's status icons and the gesture handle. Click an icon to open the app: it starts in an apksim instance of its own, from the
standby pool when one is ready, and its screen grows out of the icon. Each app keeps running when you leave it, as
on a device.

The Mac shell asks for up to two waiting JVMs, one for an app and one for a companion it may need
immediately. With just one stopped app it asks for one. Once all apps have processes, including
those running only a service, it requests no replacements. Closing a process makes room for a new
standby. Home, Recents and switching among running apps need none.

The pool is shared with other launches in this installation and state folder. The shell counts
existing standbys and leaves them alone, including one already booting when demand falls. Rapidly
opening a third app can mean a cold launch. To keep a fixed pool, set `APKSIM_STANDBYS` explicitly
(1–8). Setting `APKSIM_STANDBY_REFILL` explicitly also keeps the previous pool policy.

Navigation is Android's gesture navigation, with the mouse or trackpad as the finger (`--nav buttons`, or Device > 3-Button
Navigation, for Back, Home and Recents as buttons instead):

| On the device | In the window |
|---|---|
| Home | swipe up from the gesture bar at the bottom, or Device > Home (Shift-Cmd-H) |
| Recents | swipe up from the gesture bar and hold, or Device > Recents (Shift-Cmd-R) |
| Previous app | swipe right along the gesture bar; left goes back to the one you came from |
| Back | swipe in from the left or right edge (an arrow follows; let go once it turns to the accent color), Esc, or Device > Back (Cmd-[) |
| All apps | swipe up on the home screen (or scroll up on it), click the search pill, or Device > All Apps (Shift-Cmd-A); type to filter |
| Close the drawer | pull the list down from its top, scroll up past its top, or Back |
| Close an app | swipe its card up in recents; "Clear all", past the oldest card, closes every one |
| Open an app from recents | click its card, or pull it down |
| Screenshot | "Screenshot" under recents' cards: the middle card's app, as a PNG in `STATE/screenshots` |
| Notifications and quick settings | pull down from the status bar (over an app, home, the drawer or recents), or swipe down anywhere on home; push it back up, Back, or click below its content to close it |
| Open a notification | click it in the shade, or its heads-up banner; swipe it sideways to dismiss it; "Clear all" dismisses every one that is not ongoing |
| Move an app's icon | press and hold it on home, then drag it to another place or onto the dock (an icon there trades places with it), or onto "Remove" at the top; press and hold one in the drawer to carry it onto home |
| An icon's menu | press and hold, and let go without moving: Remove, Add to Home screen, Close app, Open |

A window dragged up from the gesture bar follows the pointer and shrinks to a card over recents' backdrop, with the
apps before and after it beside it; where it is let go decides: up goes home (the window shrinks into its icon), a
rest on the way opens recents at once, sideways brings the neighbor in, and a short drag settles back. Recents keeps
its order for 2.5 s after a switch along the bar, or until the new app is touched, so a swipe the other way returns,
as on a device. A touch that goes down within 20 dp of a side edge goes to the app too: once it moves inward it
becomes Back and the app's touch is cancelled (`touch cancel`, as SystemUI's edge monitor takes a touch over), and
when it moves up or down first it stays the app's, so lists scroll along the edge. Recents' row comes to rest on a
card, and a trackpad's scroll moves it. The drawer closes from a scroll or drag only when it starts with the list at
its top, and a trackpad's momentum never opens or closes it: a scroll that brought the list back to the top went on
into closing it.

Back is predictive, as on Android 14 and later: when the swipe starts the shell asks the app where Back would go
(`backgesture start`, below). If Back would leave the app (its last activity, with no callback of its own), the window
shrinks under the finger with home showing around it, or the app that opened it behind it, and goes into its icon
when let go past the arrow's threshold; short of it, it comes back. If the app takes Back itself, it gets the swipe's
progress: an app opted in to platform back gets onBackStarted, onBackProgressed and onBackInvoked or onBackCancelled
on its OnBackAnimationCallback, and an androidx app that is not (most apps: their Back still arrives as KEYCODE_BACK)
gets the same through its OnBackPressedDispatcher, so Compose's PredictiveBackHandler, Navigation's predictive pop and
Material's sheets animate as on a device. An activity under the top one (the system's cross-activity animation) is not
previewed: the arrow alone shows.

With three-button navigation (`--nav buttons`, or Device > 3-Button Navigation while it runs, which every running app
follows: `bars nav buttons`) the bar is 48 dp, as a Pixel's, with Back, Home and Recents; two quick presses of Recents
switch to the previous app, and in recents Recents opens the middle card. The side edges are the app's then, and the
apps get the 48 dp inset and Settings.Secure `navigation_mode` 0 (2 with gestures).

The notification shade shows the time and date, six quick settings tiles and every app's notifications, newest first:
each with its small icon in a disc of its color, the app's name and its age, title, text, progress bar and actions
(a click on an action sends it). A notification from a high-importance channel (or with a full-screen intent) pops up
over the screen for five seconds as a heads-up; the status bar shows each app's small icon after the clock. The tiles
act on every running app and every app started later (as launch options): Internet (`network wifi on|off`), Mobile
data (`network cellular`), Bluetooth (`bluetooth`), Airplane mode (all three off, back as they were after), Dark
theme (`appearance dark|light`, and the shell's own theme; apps start in the shell's theme), Do Not Disturb (no
heads-up banners). Airplane mode and Do Not Disturb have status bar icons, and Wi-Fi's goes while it is off. How: an
instance the shell starts gets `notifications watch` and then prints `[apksim] system: notifications` when what it
shows changes; the shell reads them with `notifications shell` and opens, acts on and dismisses them by key
(`dev.apksim.Notifications`). An app targeting 33 and later shows none until it has POST_NOTIFICATIONS, as on a
device.

Home's layout is the shell's: each app has a slot (one of the dock's four, or a cell of the four by four grid above
it) or none (the drawer only). An app the shell has not placed before takes the first free slot, the dock's first, as a
Pixel adds a newly installed app to home. Places are kept in `STATE/cache/shell/home.plist`, by APK path (and which copy
of an APK given twice), for the next start. An app has one place: dragging it in from the drawer moves it there.

The weather under the date is an icon and the temperature in the Mac's unit (°F or °C), from MET Norway's free forecast
(api.met.no) for the principal city of the Mac's time zone (from /usr/share/zoneinfo/zone.tab), or the place
`--weather LAT,LON` names; `--weather off` turns it off. Only those coordinates are sent, with apksim's name and
repository as the User-Agent, as MET Norway asks; it is read at most every 30 minutes and cached in
`STATE/cache/shell/weather.plist`, and without an answer (offline) there is no line.

If Back was to leave the app (the app's answer) but the app handled it after all, its task not moved back within about a
second, the window comes back. The app's answer counts an Activity whose class overrides onBackPressed (a
confirm-to-exit) and a dialog over the activity as handling Back themselves, so neither is previewed as leaving.

An app sent to the background gets what Android sends (onPause, onStop, `onTrimMemory(UI_HIDDEN)`: the instance's
`home` command) and draws nothing until it comes back. The shell draws Home once. An instance only
makes a separate Home picture if a viewer or recorder needs it. A quick switch back within one second keeps the
display feed. After that, the shell disconnects it and makes a smaller preview for Recents and the
switching animation. Screenshot still saves the original pixels from a lossless copy in memory.
If the pair would save less than 15%, the shell keeps the original frame. The app resumes in the same
process. The preview stays visible while the new feed connects and requests a full-size redraw,
even on a still screen. The same APK given twice runs twice,
each instance on its own data slot.

The shell draws the status bar, the navigation bar, home, the drawer, recents and the shade itself, and nothing in it is
Google's: the text is Roboto (the runtime's own copy), the status icons (Wi-Fi fan, signal triangle, upright
battery), the navigation buttons, the tiles' and the weather's icons, the search glass and the back arrow are shapes
drawn in the shell, and the wallpaper is drawn there too
(overlapping discs; `--wallpaper IMAGE` shows a picture of yours instead). The shell's surfaces (the drawer's sheet,
the search pill, recents' buttons and scrim, the back arrow) are tinted from the wallpaper's hue, as Material You
tints a Pixel's launcher, light or dark as the Mac is (`--theme light|dark` to choose; it follows the Mac when it
changes). The clock follows the Mac's 12 or 24 hours, without AM or PM. The handle is dark over a
light screen and light over a dark one, read from what the app's last frame shows under it, as a Pixel samples the
region behind its handle; the status icons are dark when the app asks for light bars (APPEARANCE_LIGHT_STATUS_BARS,
windowLightStatusBar) and also when it asks for none over a light screen, which a device would show white on white
(apps targeting 35 and later are drawn behind the bars); over home they follow the wallpaper, and over the drawer and
recents the theme. The frame is read four times a second at most, 128 pixels a
bar, from the surface the shell holds. The apps run headless and their screens reach the window as shared IOSurfaces (docs/shared-surfaces.md),
shown as plain layers: no copy and no GPU work in the shell. Each app's icon and label are read from its running
instance (`appicon`) and cached in `STATE/cache/shell` by the APK's path (read again when the APK is newer), so an
app never opened yet shows its initial until then. The drawer lists every app by name and scrolls when they do not
fit; home holds twenty (four in the dock, sixteen above it). An app that hides its system bars still has the shell's
drawn over it: immersive mode is not followed yet. Not done: home pages past the first, folders and widgets, the
shade's second stage (more tiles, a brightness slider) and grouped or expandable notifications, a notification's
reply field, three-button navigation's side bar in landscape (the shell is portrait), and the cross-activity back
preview.

`--control PORT|auto` gives the shell a command port of its own (one-line answers, coordinates in device pixels):
`state` (with `shade=open|closed`), `open NAME|N`, `home`, `recents`, `drawer`, `back`, `close NAME`, `tap X Y`,
`swipe X1 Y1 X2 Y2 [MS] [HOLD_MS]` (the pointer held still for HOLD_MS before it lifts), `drag X1 Y1 X2 Y2 [PRESS_MS]
[MS]` (held still for PRESS_MS, 700 by default, before it moves: a long press), `nav gestures|buttons`, `shade
[open|close|toggle]`, `qs [TILE on|off|toggle]` (wifi, bluetooth, data, airplane, dark, dnd), `notes` (the
notifications the shell shows), `slots` (each app's place on home), `weather [set CELSIUS SYMBOL]`, `wheel X Y DELTA` (a scroll, as an instance's: the
front app's, or the shell's own on home, the drawer and recents), `type TEXT`, `key NAME`, `fps NAME` (frames from that app last second), `shown NAME` (frames of its
current instance put in the window), `presentation NAME|N` (whether its feed runs and it is in Recents,
whether the shell window is visible and the shell is active, and whether the layer holds a frame),
`snapshot NAME|N` (`none` or the frame's `width`, `height`, `surfaceBytes` and `compressedBytes`, zero
compressed bytes for a full-size frame), `shot FILE.png`, `film DIR MS` (the window as shown, about every 8 ms, for MS ms,
into DIR; DIR/done when it is finished), `quit`. As an instance's port does, it closes a connection whose first line
is an HTTP request (`METHOD TARGET HTTP/N`) unanswered: a page in a browser can POST to a loopback port, and the lines
of its body ran as commands (`shot` wrote a file from a `curl` POST). The port is off unless asked for and has no
token option yet. The shell ends its apps when it quits or gets SIGTERM, SIGINT or SIGHUP, one that is still starting
too (apps are spawned with every signal at its default: they inherited the shell's ignored SIGTERM, and the client of
an app caught mid-start outlived the shell); a shell that crashes or is killed with SIGKILL leaves them running. Each app
also keeps its own `--control` port (`state` lists it), so scripts/drive.py works on it as on any instance.
`scripts/multiapp-check.sh` (Mac, by hand) checks the whole flow.

### Without a window

```bash
apksim os [--engine apksim|art] --headless --control PORT|auto [--control-token-file FILE] [--open] APP.apk OTHER.apk ... [-- OPTIONS]   # Mac and Linux
```

An option has to follow `--headless`, for example `--control auto`. With an APK there, `apksim os --headless` is
[the two or three apps without a shell](#two-or-three-apps-without-a-window), each on a port of its own.

The same device with nothing drawn, for tests, agents and CI: a small JVM (`dev.apksim.serve.HeadlessShell`) in place of
the Mac's shell, with the same protocol to the apps, so everything under "Across apps" works on Linux too. It prints
`[apksim] control port N`. On that port, one line in and one out:

- `state`, `open NAME|N`, `home`, `back`, `close NAME|N` and `quit` are the shell's own, as in the window, and `start NAME|N`, which starts
  an app behind the one in front. No app runs until it is opened, started or needed by another; `--open` opens the first at once. `back` answers once what was under the app's last activity is there: home, or the app that opened it.
- `app NAME|N COMMAND` asks one app; any other line goes to the app in front (`tap 100 200`, `nodes`, `shot FILE.png`), and
  waits for it while it starts. `open URI` is therefore the shell's: an app's own is `app NAME open URI`.
- `checked COMMAND` says `ok` or `failed` before the answer, as an app's own port does.
- `watch` keeps the connection and gets the state at each change (an empty line every 5 s without one).
- `stream [QUALITY] [bars]` and `framewatch FILE` are the frames of the app in front, on one connection whichever app that is; while
  none is, the last frame stays. `logwatch` is every app's log as one, and `audiowatch [opus]` every
  app's sound, behind the others or not, its tracks numbered anew. `micwatch`
  is the device's one microphone: it says when any app records, and what is sent goes to the apps that do. Video and the other feeds are asked of an app's own port, which
  `state` lists.
- With `--control-token-file` this port and the apps' own take only connections that first send `auth TOKEN`.

A program on the JVM starts and drives such a device with the client: [`beside`](jvm-client.md#several-apps-on-one-device).

What follows `--` is given to every app at each launch: `-- --device tablet --data-slots ci`. `--fresh` wipes an app's data at its
first start only. Each app's output is printed after its
name and a colon, and is in `STATE/cache/shell/headless-PID/NAME.log`, kept for the last ten devices. Notifications stay in the app that posted them, and there are no recents, home screen
or quick settings. An app with no launcher activity is started as any other, which fails, as under the window.
With `--engine art`, apps reach each other's activities, with results, and receivers. Services and providers of another app
are not there yet, and nor are `logwatch` and `framewatch`, which are refused.
`scripts/os-headless-check.py [--engine art]` checks it, in CI too on the default engine (`ci-smoke.sh`).

### Across apps

Each app's PackageManager shows the other apps its manifest's `<queries>` make visible (all of them below target 30,
or with `QUERY_ALL_PACKAGES`), as Android 11's package visibility does. An intent that resolves to another app's
exported activity, explicit or implicit, opens that app: its activity slides in over the one that started it, and when
it finishes, or Back leaves its last activity, the first app slides back. A result (startActivityForResult, the
Activity Result APIs) comes back to the requester, and RESULT_CANCELED when the other app ends without answering. An
activity that is not exported is refused (by the app that has it too, whatever the sender says): a request is answered
RESULT_CANCELED, where a device would throw SecurityException. Only the app a request went to can answer it.
A request to pick a file or a photo opens another app that has a filter for it; the Mac's file panel is for one nothing else answers.
A folder or a place to save a file is chosen in a dialog over the app that asks, on that app's own /sdcard.
The URI of a file saved there means the same path on another app's own /sdcard, when that app is given it.
Leaving the other app, or switching through a third app, while a request is still pending does not deliver a result:
the request stays open until that app answers or ends. The requester then gets exactly one callback, and another
switch does not deliver it again. `scripts/crossapp-check.py` checks this on the headless protocol path (it stands in
for the shell, homes and resumes the instances, and visits a third instance as the unrelated app).
`scripts/multiapp-check.sh` checks the same scenarios on the macOS shell. Closing the foreground peer
while a request is pending resumes the caller so it can receive the cancellation. In a separate three-APK check,
closing the innermost app cancelled only its request. The peer could still answer the first app.

How it works: the shell tells each instance about the others (`system peer APK`); an instance prints an intent for
another app on its output (`[apksim] system: start ID INTENT APK`, the intent as base64 of its Parcel), the shell opens
that app and hands it over (`system deliver TOKEN INTENT`), and the answer goes back the same way (`[apksim] system:
result TOKEN CODE DATA`, then `system result ID CODE DATA`). `dev.apksim.SystemLink` is the instance's side;
`scripts/crossapp-check.py` stands in for the shell in CI. Extras must be classes both apps have, as on a device (a
Parcelable of the caller's own is not one).

`system peer` reaches an instance only once it takes commands, which is after its Application.onCreate and its first
activity's. An app that looks for a companion app at startup (`getPackageInfo`, a bind in onCreate) found none: on a
device the other app was installed before the process started. So a system names the other apps at the launch too,
`--peer OTHER.apk` for each (`-Dapksim.peer.N`; `InstallState.launchPeers` before Application.onCreate), and `apksim
os` does. `system peer` stays, for an app added later (an app already known keeps the components its
PackageManager was given, also when its APK has changed since). `scripts/crossapp-check.py`
starts the test app with it and reads what its Application.onCreate saw.

Not done yet: `getCallingPackage()` in the other app, task flags
(`NEW_TASK`, `CLEAR_TOP`) across apps, and a for-result activity the other app hands on with `FORWARD_RESULT`.

### Services across apps

`bindService` with an intent for another app's exported service (explicit, or by its filters with the package set, as
Android 5 and later require) binds it in that app, which the shell starts in the background if it is not running (it
stays off recents and its window stays hidden). The connection gets `onServiceConnected` with a binder that calls into
the other app: AIDL works unchanged, return values, strings and the other Parcel types, one-way calls, and binders in
either direction, so a callback the caller hands over is called back from the other app, and a binder handed back to
the app that owns it comes back as the same object. Calls arrive on binder threads in the receiving app, never on its
main thread; one-way calls to one app run one at a time in order. When the service's app ends, the connection gets
`onServiceDisconnected` then `onBindingDied`, and `linkToDeath` recipients are told; a call on a dead binder throws
DeadObjectException. A service that is not exported is refused with SecurityException, as on a device, and never
reaches the system; an implicit intent with neither a component nor a package throws IllegalArgumentException ("Service
Intent must be explicit"); and an app binds only the services of apps its package visibility shows, as a device's
AppsFilter makes the others unresolvable.

An app with no launcher activity (a companion app of services alone) starts with `--no-activity`: its process, its
Application and its providers, and no activity, as a device starts a process for a bind. It stays until it is told to
quit, where an app whose last activity finished ends after a second. A system starts such an app that way for a bind,
a provider or a broadcast. Both `apksim os --headless` and the Mac window start peers this way.

In the Mac window the peer has no screen feed or Recents card until an activity is requested. Clicking its
icon starts the launcher in the same process, keeping the service and its bindings. If it already has a task,
the shell resumes that task. A cross-app intent starts just its target, so answering a question can leave the
peer with no activities again. The process stays available for IPC. The shell keeps the display for 400 ms
to finish the return animation, then drops the last frame and disconnects the feed. A new task within that
interval reuses the feed. Later opens attach a fresh one. Home and Recents keep a live task's preview.

How it works: the bind goes through the shell (`[apksim] system: bind ID INTENT APK`; `system bind TOKEN INTENT` to
the service's app, which binds its own service as any bind and answers `[apksim] system: bound TOKEN ENDPOINT HANDLE`;
`system bound ID ENDPOINT HANDLE` to the client; `unbind` and `unbound` the same way), and the calls do not: each app
that hands a binder out serves it from a loopback socket of its own (`RemoteBinders`, over `BinderLink`), and the other app holds a proxy
that sends each transaction's Parcel there and waits for the reply, as a BinderProxy does through the kernel. An
endpoint takes only connections that open with its random key (ENDPOINT is "PORT:KEY", which only the system hands
on). The instance log and command-line clients hide the endpoint on `system bound`. The endpoint caps frame sizes.
A Parcel goes as its bytes, then each binder in it as its app's
endpoint and handle. `RemoteServices` is the binding's side. Measured in CI: 10,000 calls of a two-int AIDL method
took 94 us each on CI's x86 Linux runner and 184 us on its arm64 one, both in Docker (`scripts/crossapp-check.py`
prints the mean and fails over 1 ms; a device's binder takes tens of microseconds). The Mac's number is in the shell's
check (`scripts/multiapp-check.sh`).

A Parcel is bytes with a position, as on Android, within one app and across apps: a read answers what the bytes say,
whichever type wrote them, and one with too little left returns zero or null and leaves the position.

A ParcelFileDescriptor crosses too, as an argument or a return value (an AIDL method that opens a file for its
caller): the other app gets a working descriptor for the same file, in the same mode, at the same offset, and a
descriptor returned with PARCELABLE_WRITE_RETURN_VALUE is closed in the app that returned it, as on a device.
`RemoteFds` marks the int a ParcelFileDescriptor writes (a number only its own app can turn back
into a file) with the file's path, mode and offset, and the other app opens the file again by path. That works because
every app's sandbox may read the other apps' files. Beside other apps, `ParcelFileDescriptor.createPipe` uses files
for this hand-over. The JavaScript sandbox uses host pipes for its own scripts and results. When the app
supplies a pipe, the sandbox waits for the requested bytes or for the local writers to close.
Replacing a pipe end with a file using `Os.dup2` leaves earlier duplicates connected to the original pipe. A writer in
another process cannot signal that it has finished. Unlike a device, the two
descriptors' offsets move apart after the hand-over, and a file deleted while open cannot cross (the call fails).

Each side of a binder connection says who it is when it connects (its uid, pid and package), so a call runs in the
receiving app with the caller's identity: `Binder.getCallingUid()` and `getCallingPid()` on the binder thread answer
the other app's, and that app's PackageManager names the package behind the uid (`getNameForUid`,
`getPackagesForUid`). It also knows that package from then on, as a device does, when the manifest's `<queries>` do not
make it visible: a service can compare its caller's signature with its own (`checkSignatures`). `ApplicationInfo.uid` of
another app is 0 until one of the two has called the other. An app's uid is
Robolectric's random one from 10000 to 19999, fixed for its process. The bind's flags reach the service's app
(they travel in the intent and are taken out before onBind sees it), so a bind without BIND_AUTO_CREATE waits there for
the service to be created, as on a device; the service's app is still started for it.

A bare file descriptor in a Parcel (`Parcel.writeFileDescriptor`) does not cross. The other app reads null.
Trying to send a ParcelFileDescriptor made from a bare descriptor (`fromFd`, `adoptFd`, `dup(FileDescriptor)`)
or a host pipe fails at the sender with IllegalArgumentException. An app keeps each binder it handed out until it ends.

### Broadcasts across apps

A broadcast an app sends (sendBroadcast, sendOrderedBroadcast, sendBroadcastAsUser) reaches the other apps too: an
explicit one (setPackage, setComponent) the app it names, which is started in the background if it is not running, and
an implicit one every other app that runs, as only running processes' receivers get implicit broadcasts on a device.
The receiving app picks its receivers as the device's broadcast queue does: one registered with RECEIVER_EXPORTED (or
with neither flag, below target 34), and an exported manifest receiver only for an explicit broadcast from target 26
on. The sender's receiverPermission must be held by the receiving app, and a receiver's broadcastPermission by the
sender, as its manifest asks for it. `getSentFromPackage()` and `getSentFromUid()` name the sender. Actions under
`android.` stay in the app that sends them: they are the system's, and each instance sends its own (time, battery,
connectivity); a launch's `--broadcast` and `am broadcast` in an instance's adb shell stay in that instance too. An
ordered broadcast reaches the other apps as a plain one, its result made by the sender's own receivers only. Not done:
package visibility for an explicit broadcast (one for an app the sender cannot see is delivered, where a device drops
it), and sticky broadcasts, sendBroadcastWithMultiplePermissions and sendOrderedBroadcast with options, which stay in
the sending app.

How it works: `[apksim] system: broadcast INTENT APK` (APK "-": every other running app) to the shell, then `system
broadcast INTENT` to each app it is for (`dev.apksim.RemoteBroadcasts`); the sender's package, uid and permission
travel as extras that the receiving side takes out.

### Content providers across apps

An app's ContentResolver reaches another app's provider by its authority: query (a Cursor of any column types, as a
MatrixCursor holding every row), insert, bulkInsert, update, delete, getType, call, applyBatch, and the file opens
(openInputStream, openOutputStream, openFileDescriptor, openAssetFileDescriptor; the file crosses as a
ParcelFileDescriptor does, above). The provider's app is started in the background on first use, and the caller's
thread waits for it, as acquireProvider waits on a device: the main thread too. The provider's methods run on binder
threads with the caller's identity, so `getCallingPackage()` and `Binder.getCallingUid()` name the other app. Each call
is checked as ContentProvider's Transport checks it: an exported provider admits a caller that holds its read or write
permission (as the caller's manifest asks for it), and any provider with grantUriPermissions admits one that holds a
grant for the URI; anything else is a SecurityException in the caller. A provider that is neither exported nor
grantUriPermissions is refused outright (SecurityException), and a provider of an app the caller cannot see (package
visibility) is unknown to it (a query answers null) unless it was granted one of its URIs.

URI grants: an intent with FLAG_GRANT_READ_URI_PERMISSION or FLAG_GRANT_WRITE_URI_PERMISSION leaving an app (an
activity, an explicit broadcast) grants the app it goes to the intent's data and ClipData URIs that belong to the
sender's own providers (EXTRA_STREAM is moved into the ClipData first, with a read grant for ACTION_SEND, as
startActivity does), and FLAG_GRANT_PREFIX_URI_PERMISSION the URIs under them. `Context.grantUriPermission` and
`revokeUriPermission` do the same by hand. Only a provider with grantUriPermissions can be granted: a grant of
another's URI throws SecurityException (`grantUriPermission`) or is not made (an intent's flags), as on a device. So a FileProvider share works: the receiving app opens the URI and reads
the file.

How it works: a provider's binder is asked for as a bind of a made-up component (`[apksim] system: provider ID
INTENT APK`, then `system bind TOKEN INTENT` to the provider's app, which answers `bound` with a binder for that
provider), and the calls go straight between the apps over the binder connection (`dev.apksim.RemoteProviders`). The
shell answers `provider` on a connection of its own: the waiting thread may be the main thread, and a command on the
connection that carries input would wait for it first. Not done: ContentObservers across apps (notifyChange reaches only
the provider app's own observers), grants handed on by an app that holds one (only the provider's own app grants),
persistable grants kept across a restart, a provider's `<grant-uri-permission>` paths (any URI of a provider with
grantUriPermissions can be granted), signature permissions (an app holds what its manifest asks for), and a Cursor
read a window at a time (the whole result crosses at once).

## Mac window measurements

On an 8 GiB M1 Mac, three interleaved runs per path used the same Compose test APK and peer, cached
translations, a trained framework cache, two JVM processors, a 512 MiB heap limit per app and no standbys.
The shell ran with `--window background --weather off`. The earlier shell also had background ordering and
standby suppression enabled. Times include the tap and polling for the connected message every 25 ms.

| At first service connection | Earlier shell | Lazy startup |
|---|---:|---:|
| Median tap to connection (range) | 904 ms (899–916) | 782 ms (767–796) |
| Peer physical footprint | 120–121 MiB | 95 MiB |
| Shell physical footprint | 79.5–79.7 MiB | 82.4–82.6 MiB |
| Peer frames drawn | 1 | 0 |

These are process samples, not peak or total memory. Opening the bound peer from its icon took 134–150 ms
(median 144 ms) to the first frame counted by `shown`, polled every 10 ms. Its footprint then reached
109 MiB. Opening the same peer from a stopped process took 800–823 ms (median 807 ms). The earlier shell
already had a frame when the bind completed, so `shown` cannot measure its time to a fresh frame on resume.
The timings depend on the fixtures and host load.

A separate check with two ready standbys confirmed both handoffs. The peer bound in 297 ms with no
activity, feed or frames and used 86 MiB. A tap opened it in 76 ms at the same PID, then it used 94 MiB.
This was one run with automatic refill disabled. In two Mac shell checks after activation, 10,000 synchronous
AIDL additions averaged 97.5 and 128.4 µs per call. Neither the warm run nor the call loop measures a
steady-state limit.

### Keeping a background task in Recents

Before downscaling, with both apps in Recents, `vmmap -summary` showed six IOSurface mappings in the shell, down from
twelve with both feeds connected. Each app kept one full-size frame instead of four. At 822×1782 that
releases about 17 MiB of buffers per hidden task. The peer had touched all four buffers after six
`redraw` commands. A still screen that touched only one can save much less resident memory. The
process stays alive, and the shared mappings count once across the two processes.

On the same Mac with standbys off, a control tap on the peer's card to the next increment of `shown`
took the following times. The saved frame was already on the card. Each row uses ten returns per shell
in two batches of five, reversing the shell order for the second batch. Polls were 2 ms apart.

| Time in Recents | Median with feed kept | Median with one-second delay | Range with delay |
|---|---:|---:|---:|
| 250 ms | 9.3 ms | 9.7 ms | 7.0–12.1 ms |
| 1,450 ms | 9.1 ms | 10.9 ms | 9.3–16.7 ms |

These measure a fresh frame reaching the layer, not display refresh or animation completion.
In a separate three-APK check both callers retained one frame while the third app was in front.
Closing it restored the peer's live feed, then answering restored the original app's live feed.

### Smaller Recents previews

With the test app and peer in Recents, the Mac shell reduced each 822×1782 frame to 486×1053 on
the test display. Each surface went from 5,931,008 to 2,162,688 bytes. The two LZ4 copies added
157,422 and 85,782 bytes. Together the cards took 4.36 MiB, down from 11.31 MiB (61% less).
These are surface allocations plus compressed data lengths. The shell also pays for the scaling and
compression code, buffers and allocator overhead. In one paired reading, the shell and both JVMs
totalled 377.1 MiB of physical footprint with previews and 378.4 MiB with full-size cards. JVM memory
varied between runs, so that small difference does not establish a total RAM saving.

Repeating the card tap test above with the one-second delay in both builds, ten returns per cell
gave these medians and ranges from tap to the first new frame on the layer.

| Time in Recents | Full-size card | With downscaling enabled |
|---|---:|---:|
| 250 ms (feed still up) | 9.1 ms (4.9–14.9) | 9.3 ms (7.9–13.7) |
| 1,450 ms (feed stopped) | 11.1 ms (9.2–16.8) | 9.1 ms (7.5–15.0) |

Screenshot saved byte-identical 822×1782 PNGs before and after the peer's preview changed.
Returns 960–1,200 ms after leaving restored full size in the same process. In a three-APK chain
both callers had reduced previews while the third app was in front. Both resumed at full size
in order, and finishing the peer left no snapshot. A surface filled with random bytes kept the
full-size fallback.

### Memory during repeated switches

The shell and both JVMs used less memory when the headless apps skipped drawing their own Home
screen. On a phone, each switch had allocated a bitmap and a direct buffer of 5.6 MiB each. Those
native allocations could accumulate until a collection. Both builds used the smaller Recents cards.

On the same Mac, the caller bound the peer, opened it and left it in front for 6.5 s. The test then
opened Recents and tapped the peer's card six times after 250 ms, three times after 1.55 s and once
after 6.5 s. The peer stayed in the same process and the binding survived. The table averages two
runs per build, reversing the order for the second pair. Each sample adds the macOS physical footprints
of the shell, caller and peer (`proc_pid_rusage`). The quick-switch peak is the highest of the six
samples in each run. These figures exclude WindowServer and any standbys.

| Point in the run | With a separate Home in the peer | Skip unused Home |
|---|---:|---:|
| Before switching | 268.0 MiB | 267.4 MiB |
| Quick-switch peak | 336.6 MiB | 277.5 MiB |
| 1.55 s into the final visit to Recents | 321.4 MiB | 253.8 MiB |
| 6.5 s into that visit | 256.1 MiB | 244.6 MiB |

The peer itself went from 137.6 to 70.8 MiB at 1.55 s and from 71.4 to 61.3 MiB at 6.5 s.
With the caller back in front for 4.25 s, the background peer used 61.1 MiB, down from 71.3 MiB.
The biggest saving was during repeated switches. The idle collector reclaimed much of the same memory
later. Across 20 returns per build, median card tap to a new frame on the layer was 12.7 ms before
and 12.4 ms after (2 ms polling). Quick returns alone took 12.7 and 12.8 ms respectively. The small
timing differences are within run-to-run variation.

### Idle memory with two apps in Recents

The Mac shell now uses the apps' macOS allocator setting (`MallocSpaceEfficient=1` by default, set
it to `0` to opt out). It also computes the blurred wallpaper once on the CPU, at most 320 pixels
on the longer side. Home keeps the original image. With the built-in wallpaper, `vmmap -summary`
showed 208 KiB of Core Image memory, down from 5,792 KiB. In Recents, 99% of the sampled background
color channels differed by at most 2 out of 255 with both the built-in wallpaper and a custom image.

On the same Mac under normal memory pressure, with the same two APKs and standbys off, each run
opened the bound peer, returned four times after 250 ms in Recents, then three times after 7 s.
Two runs per build reversed the order for the second pair. Mean physical footprint across the six
7 s readings per build, with both cards reduced and the watchers disconnected, was as follows.

| Process | Earlier build | Updated build |
|---|---:|---:|
| Mac shell | 74.2 MiB | 27.6 MiB |
| Caller and peer JVMs together | 161.8 MiB | 160.2 MiB |
| Total | 236.0 MiB | 187.8 MiB |

This saves memory once per shell. The earlier total varied from 208.4 to 250.4 MiB as macOS
reclaimed memory, the updated one from 187.3 to 188.3 MiB. Median card tap to a new frame on
the layer was 12.9 ms before and 11.7 ms after for quick switches, 13.1 and 13.5 ms after idle.
The idle ranges overlapped (11.8–13.6 and 11.5–15.7 ms). Polls were 2 ms apart. The peer kept
its PID and the service stayed connected.

In a separate pair, Recents stayed open for a minute with no control commands. Total footprint
at 60 s went from 228.5 to 193.6 MiB. The shell accounted for the saving (62.7 to 27.6 MiB).
The two JVMs together grew by about 5.6 MiB between 7 and 60 s in both builds. Returning from
the card took 11.7 and 11.9 ms respectively, one sample each.

### Allocations while both apps are idle

Each JVM checks the device settings every 250 ms. The check now compares the three live tables with
the last saved values before building strings and sorting keys. It still covers changes made by the
app and by adb. A failed save is retried. No new collections, waits or process restarts are involved.

On the same Mac under normal memory pressure, the caller bound the peer, opened it and returned
through its card four times after 250 ms and three times after 7 s. Both apps then stayed in Recents
for a minute without commands. Two runs per build reversed the build order for the second pair.
These readings sum only the two JVMs' physical footprints. Both builds used the same Mac shell,
trained framework caches, two JVM processors, a 512 MiB heap limit per app and no standbys or per-APK AOT.

| Combined JVM footprint | Earlier check | Compare before serializing |
|---|---:|---:|
| Mean at 7 s | 161.2 MiB | 162.2 MiB |
| Mean at 60 s | 168.1 MiB | 165.4 MiB |
| Growth from 7 to 60 s, first pair | 8.73 MiB | 1.92 MiB |
| Growth from 7 to 60 s, second pair | 5.07 MiB | 4.47 MiB |

Most of the footprint stayed. Growth averaged 6.90 and 3.20 MiB respectively, with noticeable
variation between runs. In separate 14 s Java Flight Recorder samples with 4 KiB thread-local
allocation buffers, main-thread allocation events with the settings check on the stack went from
216 to 13 across the two processes. These are allocation samples, not counts of all objects.

We timed each control tap on the peer's card until a new frame reached its layer (`shown`, 2 ms
polling). The table includes the memory runs and four extra runs (updated, earlier, earlier,
updated). Each extra run made 14 quick returns and three after 1.55 s. The peer kept its PID
and the caller's service stayed connected.

| Time in Recents | Returns per build | Earlier median | Updated median |
|---|---:|---:|---:|
| 250 ms | 36 | 10.5 ms | 10.7 ms |
| 1.55 s | 6 | 12.5 ms | 13.5 ms |
| 7 s | 6 | 16.4 ms | 17.7 ms |
| 60 s | 2 | 21.2 ms | 15.8 ms |
| All waits | 50 | 12.0 ms | 14.1 ms |

The combined 95th percentile was 18.6 ms before and 18.5 ms after. The median rose in this sample.
The runs varied enough that small timing differences and the two minute-long returns need caution.

### Waiting JVMs in the Mac shell

In a private pool on an 8 GiB Mac, both the Compose test app and its service peer took a ready
standby. With automatic replacement the two extra waiting JVMs accounted for 101.2 MiB of the
307.5 MiB measured seven seconds after binding. They still accounted for 101.2 MiB of 303.6 MiB
in Recents. These are sums of physical footprints for the shell, apps and waiting JVMs.

With the shell managing the pool, both launches again used the original standby PIDs. Seven
seconds after binding there were no spare JVMs. Memory pressure rose during testing and can
itself cause standbys to exit. There is no matched total or repeated comparison at normal
pressure. This change targets spare processes, leaving the memory of the running apps alone.

In a separate run at warning pressure the shell started no standbys. Alternating between the
peer and the activity-result fixture 12 times took a median 9.6 ms and a maximum 15.5 ms from
the shell's `open` command to a fresh frame (`shown` polled every 2 ms). Both JVMs kept their PIDs
and the top activity resumed each time. This small sample used two JVM processors and a 192 MiB
heap limit per app, with the window in the background.

### Memory before and after the first screen

A process started with `--no-activity` reads classes as it needs them. An icon tap on an empty task
starts loading its launch classes in parallel. The first quiet period after drawing can reclaim UI
startup allocations even if the service already took an idle trim. Returning to an existing task keeps
its classes, PID and bindings.

One cost applied even to a process that never displayed a screen. When an APK's compressed DEX files
were first inflated, the process kept all the private buffers after saving them. The same launch now
maps the completed files read-only, just as subsequent launches do. The files take the same space on
disk. A write failure leaves the in-memory copy usable. A slow disk can delay that first launch.

The figures below are macOS physical footprint for one Compose test app JVM on an 8 GiB Apple Silicon
Mac under normal memory pressure. Each launch had a fresh APK cache entry, existing class packs and a
trained framework cache, two JVM processors, a 512 MiB heap limit and no per-APK archive. Service and
first-screen samples followed about seven seconds of idle time. The Shader sample followed four seconds
of animation. Both builds deferred UI classes. Only the handling of newly inflated DEX changed.

| Fresh APK cache entry | Kept inflate buffers | Mapped on first use |
|---|---:|---:|
| No activity, cold process | 124.2 MiB | 68.3 MiB |
| No activity, standby handoff | 127.0–128.5 MiB | 70.4 MiB |
| Launched normally, first screen idle | 152.7–153.9 MiB | 94.6–95.0 MiB |
| Launched normally, Shader running | 193.1–197.4 MiB | 141.0–142.4 MiB |

There were two normal launches per build, one cold process without an activity per build and three
fresh standby handoffs before the change and one after. The normal launches took 1.54–1.85 s and
1.54–1.60 s to first frame respectively, with 120 fps on Shader in both. These were small consecutive
samples, enough to see the 55 MiB of large malloc allocations go away. They do not establish a launch
speedup. Reopening an existing DEX cache already avoided the buffers.

With the DEX files already cached, deferring classes alone took the same app's screenless process
from 79–80 MiB to 62 MiB. The tradeoff was **first activation**. A headless `system activate` took
526–585 ms to first frame against 284–286 ms when the service had already loaded the UI classes
(`-Dapksim.loadAhead=true` restores eager loading). With the existing per-APK archive, a separate
run measured 59 MiB and 282 ms. The small peer had far fewer UI classes to defer.

For cold macOS launches with `--peer` and a current per-APK archive, C1 now waits longer to compile
less frequently called methods. The threshold applies to invocations only. Standbys, single apps,
instrumentation and launches without that archive keep the old setting.

Three interleaved pairs used the Mac window in the background, the Compose test app and its service
peer, both with current per-APK archives. Each reading sums only the two JVMs after about seven
seconds of quiet. Both settings used the same cached DEX files and deferred class loading.

| Mean physical footprint | Default threshold (200) | Higher threshold (512) |
|---|---:|---:|
| Caller visible, peer bound without a screen | 158.6 MiB | 154.5 MiB |
| Peer visible, caller in background | 166.5 MiB | 162.2 MiB |
| Both in Recents | 146.9 MiB | 142.6 MiB |

In the last pair `jcmd Compiler.codecache` showed 12.6 and 10.8 MiB of code across both JVMs.
Across all pairs the median cold opening of the caller rose from 1,053 to 1,119 ms. Activating the
bound peer took 158 and 164 ms respectively. Each run then timed six returns from Recents after
250 ms, one after 7 s and one return to the caller, polling `shown` every 2 ms for a new frame.
Across 24 switches per setting, median latency was 14.7 and 13.3 ms, 95th percentile 21.1 and
19.2 ms. Both PIDs and the binding survived. The samples show fast returns with both settings,
with too much variation to claim a speedup. Savings depend on the APK and which methods it keeps using.

### Releasing the display after the last activity

On the same Mac with standbys off, the test app held a service binding while it opened and answered
eight questions in the peer. Reopens 105–605 ms after the task left Recents exercised both sides of
the 400 ms delay. Each returned a fresh frame in the same process. After the final answer the watcher
slot was free at 408 ms, and 10,000 AIDL calls and the callback still worked.

Repeated `redraw` commands used all four 822×1782 buffers before the last answer. In one run per shell,
`vmmap -summary` showed 22.6 MiB of resident IOSurfaces in the peer while open. About 0.9 s after the
answer, the previous shell still held all four surfaces. The updated shell held none of the peer's
surfaces, and its own IOSurface mapping count went from 12 back to 8. Both processes map the same
buffers, so count them once. The peer's total physical footprint went from 127.3 to 105.1 MiB in the
updated run. Savings depend on how much was drawn. In a separate check with only one frame, just
5.7 MiB of the ring was resident before release.

## Three live windows in one JVM

From a built Mac checkout with the Android SDK installed, supply the Compose sample 0.107.0 and
Clock 7.1 from the Android 13 SDK image. The script builds Trip Notes locally with javac, D8 and aapt2.

```bash
python3 scripts/shared-jvm-check.py --tiles --interactive --compose-clock COMPOSE_APK CLOCK_APK
```

Bring the background window forward. All three activities stay resumed on a 1233 × 820 display.
Drag the title bars to move windows or the lower-right grips to resize them. The mint border marks focus. Start the stopwatch in Clock,
search for Kyoto in Compose and add a task in Trip Notes. The stopwatch keeps running while the
other two take input. Close the window to end the session. Notes are in memory for this activity only.

For the automated check, replace `--interactive` with `--window` or omit it for headless.
It checks the three window frames and focus, separate text inputs, stopwatch progress, a saved
checklist entry, screenshots, Home and Resume with the stopwatch running, and activity restart.

| One shared JVM | Footprint | Median tap | Slowest tap |
|---|---:|---:|---:|
| Headless | 270.5 MiB | 20.20 ms | 28.29 ms |
| Mac window in background | 287.1 MiB | 29.74 ms | 34.25 ms |

One run each with the original fixed tiles on an 8 GiB M1 with fresh translation caches, two processors, a 256 MiB heap cap
and standbys off. Footprint is the process physical footprint six seconds after selecting Stopwatch,
before starting it. The 12 timed taps alternated between the Compose counter and a Notes checkbox
after pausing the stopwatch. Timing includes the control request, observing a newer frame counter and
reading the changed accessibility text. It excludes Mac display presentation. These short samples
measure input across already visible windows. The pair tests below measure a different operation.

This three-app check covers the single-activity screens described above.
All share one looper, renderer, UID, sandbox and crash boundary. Each app has its own Application,
resources and data directory. Apps still see the display's configuration, so layouts can choose
wide-screen controls in a narrow pane. Dialogs, rotation, guest jobs and inter-app IPC in this JVM
are outside the check. The separate `--stacks`, `--cross-app`, `--ipc`, `--tasks` and
`--isolation` checks exercise multiple activities per app, cross-app activity launches, in-JVM
IPC and guest jobs, multiple Android tasks with per-task Recents, virtual UIDs and per-app Java
crash containment. The Mac shell uses this arrangement only with
[`--shared-jvm`](#one-shared-task-in-the-mac-shell).

## Two fixtures in one JVM

From a built Mac checkout with the Android SDK installed, run `python3 scripts/shared-jvm-check.py`.
It uses aapt2 and the fixtures' original DEX to build temporary keyboard and focus APKs. Each has
a different string at the same resource ID, an XML layout that uses it, and a different asset at
the same path. The script runs the pair headlessly in one JVM and again in separate JVMs.
Neither run starts the Mac shell.

On the first switch a temporary plugin creates the second Application with its own package identity,
class loader, resource table and data directory. It attaches the activity to that Application before
onCreate. Both sets of contexts stay live across switches. The check reads both while each screen
is in turn stopped and resumed. The same ID (`0x7f020000`) returned each app's own string, including
in a French configuration context. Layout inflation, assets, files and preferences with identical
names also kept the correct values. Substituting the keyboard resource table in the focus APK in a
separate run made the check fail as expected.

| Arrangement | Mean idle footprint | Median warm switch | Slowest warm switch |
|---|---:|---:|---:|
| Two JVMs | 117.1 MiB | 11.91 ms | 19.95 ms |
| One JVM | 63.0 MiB | 7.76 ms | 15.71 ms |

Two alternating runs each on an 8 GiB M1 Mac, with two processors and a 192 MiB heap limit per JVM,
standbys and per-APK AOT off. Idle is the sum of process physical footprints six seconds after
visiting both screens and returning to the keyboard. Each arrangement had 24 timed switches from
sending Home through Resume, a new frame counter value and reading the destination's accessibility
nodes. These times include control round trips. They exclude loading the guest and presenting pixels
in a Mac window. The check also verified activity state, retained text, a click on the previously
focused grid cell and its yellow highlight in a screenshot. Neither arrangement logged
a cached surface warning after the fix below.

### Compose and Clock

With local copies of the Compose sample and Clock 7.1 from the Android 13 SDK image, use
`python3 scripts/shared-jvm-check.py --compose-clock COMPOSE_APK CLOCK_APK`. The test opens
the original APKs, increments the sample's counter and selects Stopwatch in Clock. It checks
that both screens retain their state, each app loads its own label and the counter still responds
after the switches. The shared run starts Compose first. Each sample starts with fresh app data.

| Arrangement | Mean idle footprint | Median warm switch | Slowest warm switch |
|---|---:|---:|---:|
| Two JVMs | 194.6 MiB | 15.16 ms | 33.36 ms |
| One JVM | 136.2 MiB | 19.68 ms | 26.20 ms |

These are two alternating runs per arrangement with the 29.5 MiB Compose sample (0.107.0)
and 10.8 MiB Clock APK on the same M1 Mac under memory pressure. Each JVM had a 256 MiB heap
limit and two processors. The runs reused local translation caches, with standbys and per-APK
AOT off. The same six-second idle sample and 24 timed headless switches per arrangement as
above gave a 58.4 MiB saving and a 4.52 ms higher median. The slowest switch in such a small
sample says little about tail latency. Neither arrangement logged a cached surface warning.
Clock also launched Compose and returned to its Stopwatch screen in a separate untimed probe.
The repeatable check exercises Compose hosting Clock only. It does not cover Clock alarms,
background services, multiple activities in either app or interaction with the Mac shell.

### Warm switches in the shared JVM

Run `python3 scripts/shared-jvm-check.py --compare-switch --compose-clock COMPOSE_APK CLOCK_APK`
to compare the original driver sequence with the new default for a shared pair. The first visit
still uses Home and Resume. On later visits the plugin queues Resume on the main looper after Home
stops the outgoing screen. This removes the wait for a frame-count query and a separate Resume
request. Both paths wait for a frame beyond the count at Resume and read the destination's nodes.

| Same Compose and Clock pair | Mean idle footprint | Median warm switch | Slowest warm switch |
|---|---:|---:|---:|
| Driver sends Resume | 138.4 MiB | 24.78 ms | 96.92 ms |
| Plugin queues Resume | 138.8 MiB | 18.44 ms | 33.77 ms |

This separate headless comparison ran the driver, queued, queued and driver cases in that order,
each in a fresh JVM with local translation caches, two processors and a 256 MiB heap limit. The
8 GiB M1 was busy. Pressure checks sometimes delayed sampling after the six-second idle interval.
Across 24 switches per path the median fell about 26%. Switches to Clock went from a median
20.05 to 15.24 ms and returns to Compose from 25.77 to 20.13 ms. These measurements include
control and inspection time. The sample is too small to establish tail latency or a memory change.
The earlier tables used driver-issued Resume. This change is confined to the shared test plugin.

### Cached window surfaces

Both configurations used to log `VRI-cache` warnings. A single app reproduced them. On hide,
Android cached a copy of its window's surface control. Robolectric gave the window another live
control, so the next resume skipped the cached copy and the next hide lost it. apksim now releases
the redundant copy when both controls are valid. Five Home and Resume cycles with a collection
went from four warnings to zero. These synthetic handles have no measured display-buffer cost.
The check rejects a redundant cached control on the stopped screen and scans both configurations'
logs for warnings. These short runs cannot establish long-term memory use.

This is a source-checkout experiment for trusted pairs with one activity per app. The shared process
still has one UID, main looper, system-service environment, macOS sandbox and crash boundary.
Process-wide Android APIs can still refer to the primary app. Separate data directories do not
enforce access control. The Mac shell and `apksim os` continue to run each app separately.

## Two-app measurements

With the Compose test app and its peer on Apple Silicon, the first bind took about 0.58 s. Binding the same service again took
35 ms. Both times include the tap, UI updates and polling every 25 ms. The app timed a separate loop of
10,000 synchronous two-integer AIDL additions and checked the sum.

| Peer startup | Tap to first connection | Peer footprint at bind | Frames at bind | Mean per addition |
|---|---:|---:|---:|---:|
| No activity | 579–581 ms | 87–90 MiB | 0 | 50.1–51.2 µs |
| Start launcher, then send home | 648–701 ms | 113–114 MiB | 1 | 50.5–51.7 µs |

Two runs of each, in reverse order the second time, on a busy 24 GiB Mac. The comparison used the same
coordinator with `--no-activity` omitted and `home` after connection. Both used cached translations,
a trained framework cache, no standbys, two JVM processors and a 512 MiB heap limit per app. The timings
are observations for these fixtures. After the calls and a rebind, the no-activity pair used about 280 MiB
of physical footprint including 17 MiB for the coordinator, 163–164 MiB for the caller and 100 MiB for the
peer. These samples do not capture peak usage.

In a separate session, three batches of 10,000 calls averaged 52.2, 49.2 and 49.2 µs per call. Each batch
also tried 50 unsupported bare-descriptor copies outside the timed loop. The peer logged 50 CloseGuard
warnings per batch. Open descriptor counts went from 20 and 14 to 21 and 15 for caller and peer after
the first batch and stayed there for the next two. This short run cannot rule out longer-term growth.
The sender now refuses these copies before dispatch. See the follow-up below.

## Three-app measurements

On an 8 GiB Apple Silicon Mac with cached translations, a trained framework cache, no standbys, two JVM
processors and a 512 MiB heap limit per app, the Compose test app bound its peer in 717 ms. The peer used
90 MiB with zero frames. The same process opened the question activity and asked the result fixture for a
result. From the tap to seeing the third app's activity took 746 ms. At that point the three JVMs used
195, 102 and 97 MiB of physical footprint, plus 16 MiB for the coordinator. Killing the third process
cancelled the inner request. The peer answered the outer one once and its binding survived.

A separate run kept the binding while the third app opened and returned via Back. After one warm-up batch,
the test app timed four batches of 10,000 additions in this order.

| Running JVMs | Mean per addition | Third JVM footprint |
|---|---:|---:|
| Two | 103.6 µs | — |
| Three | 97.5 µs | 98 MiB |
| Three | 98.8 µs | 98 MiB |
| Two | 100.0 µs | — |

The third app drew no further frames while idle. The samples show the memory cost of keeping that process,
but are too few to establish a change in call time. The caller and peer held 21 and 14 open descriptors
after each measured batch. All five batches together tried 250 unsupported copies and logged zero CloseGuard
warnings. These are macOS headless observations, with no window or display feed. Memory samples are not peaks.

## Phases

Each phase is a set of pull requests that ships on its own and ends with a check CI can run.

1. **Processes and measurements (done).** A pool of standbys (`APKSIM_STANDBYS=N`, docs/internals/launch.md "Warm
   launches"): several apps opened together each launch warm, each in a JVM of its own, where before the second one
   in a row launched cold. `scripts/standby-pool-check.sh` (CI) holds it. The memory of several idle apps is below.
   The shared-surface frame hand-off the system process will composite was phase 1's other half (docs/shared-surfaces.md).
2. **System shell (done).** `apksim os A.apk B.apk ...`: the system process with the window, a compositor of the apps'
   shared surfaces, a built-in home screen that looks like the Pixel launcher (dock, search pill, all-apps drawer,
   recents cards, wallpaper-tinted surfaces, moving icons, the weather), Android's gesture navigation (home, recents,
   quick switch along the bar, predictive Back from the edges) or three buttons, the notification shade with quick
   settings and heads-up notifications, input routing; apps run headless and hand over their frames as
   shared surfaces. No cross-app calls yet. Check: two test APKs, switching between them, 120 fps on the Shader tab while the other app idles.
3. **Package registry and cross-app activities (done).** Each app's PackageManager sees the others (filtered by
   `<queries>`), an intent for another app goes to the system (`Host.updateActivityStack`, `SystemLink`), and results
   come back (`ActivityResults`). Check: the peer fixture answers `startActivityForResult` from the test app
   (`scripts/crossapp-check.py` in CI, `scripts/multiapp-check.sh` with the shell on a Mac). `adb install` into the
   system's registry is not done: each instance takes only its own app's builds and instrumentation APKs (`Packages`).
4. **Binder transport (done).** Cross-app `bindService` through generic binder proxies over loopback sockets
   between the processes, binder threads, `linkToDeath` (done: "Services across apps" above; `scripts/crossapp-check.py`
   binds the peer fixture's AIDL service, calls it with a callback and a one-way call, times 10,000 calls and ends the
   peer), file descriptors, the caller's identity, broadcasts, content providers and URI grants (the same check: the
   test app uses the peer's provider and pings its receiver with a URI of its own it grants).
5. **Windows and the rest.** Split screen, picture-in-picture, overlays, low-memory kills, and
   a bridge for stand-in packages that are not APKs.

## Measured (phase 1)

On an Apple Silicon Mac, 2026-12-02, the test app headless, memory pressure normal (level 1), load average 4 to 6.

Three launches started together, first frame in ms (two rounds each; "warm" means handed to a standby):

| | app 1 | app 2 | app 3 |
|---|---|---|---|
| one standby (the default) | 378, 359 warm | 1454, 1374 cold | 1289, 1219 cold |
| `APKSIM_STANDBYS=3` | 492, 419 warm | 484, 404 warm | 488, 387 warm |

The slowest of the three goes from ~1.3-1.45 s to ~0.4-0.49 s. Three warm launches at once take 390-490 ms each against
~260 ms for one alone: they share the processor. A single launch is unchanged (`bench.py 5`, interleaved with main
twice: warm medians 258 and 268 ms against 259 and 282, cold 1046 and 1043 against 1081 and 1039).

Memory (`footprint`, phys_footprint, at least 10 s after each first frame, so after the idle heap trim):

| | each | total |
|---|---|---|
| 3 idle apps | 207, 202, 204 MB | 613 MB |
| 5 idle apps | 210, 209, 208, 205, 197 MB | 1,029 MB |
| one waiting standby | 152-153 MB | |
| a pool of 3 waiting | 154, 155, 155 MB | 464 MB |

So an idle app costs ~205 MB and five cost about a gigabyte; a pool of three holds ~310 MB more than the default while
nothing runs. These were measured before 0.90.0 and 0.92.0 cut idle memory: now a warm idle test app is ~69 MB and a
waiting standby ~44 MB (`bench.py --mem`, 0.92.0), so a pool of three holds ~90 MB more than the default.

## What a pool costs

Each waiting standby is a booted JVM, ~44 MB on the Mac while it waits since 0.92.0 (~155 MB when measured above), so
the default stays one. A standby gives
way when memory runs short (`Footprint.memoryShort`) and quits after an hour unused, as a lone one does. A pool fills one
standby at a time (each starts the next once it is ready), so its first fill never boots two together. A refill after
several launches taken together can: each instance starts one a second after its first frame.
