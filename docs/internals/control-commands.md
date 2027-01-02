# Control commands (`--control`) and what stands behind each

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Control commands

Both engines use `AudioTap` for `audiowatch`. After `ok audiowatch` the connection gets PCM
as `u PRESENTED_US TRACK RATE CHANNELS BASE64` by default. `audiowatch opus` requests Opus
where available. Each listener has a sender thread and a queue of 1,000 chunks. When the queue
is full it drops the incoming chunk. `stream off` stops adding chunks without discarding queued
audio and `stream on` resumes. Disconnecting releases the subscription. The JVM client uses `audio()`.

`CommandLog`, `drive.py` and `ctl.py` hide the endpoint of `system bound ID ENDPOINT HANDLE` because it
includes the key that admits a connection to another app's Binder server. `ControlCheck` and
`scripts/control-echo-check.py` cover this, including `checked system bound`.

`plugin ID [ARGS...]` is a `--plugin` JAR's own command (`PluginContext.addCommand`, external-binders.md "Local service plugins").

For the optional interpreter's subset see docs/art.md. Its `Stats.read` reports `frames`, `heapUsedMb`,
`footprintMb`, `cpuMs` and `pid` in the default engine's units, plus `engine=art`, loaded guest classes and
executed DEX instructions. ARM64 translation adds JNI invocation count `arm64Calls`, CPU steps
`arm64Instructions` and live guest mapping bytes `arm64Bytes`. Linux reads VmRSS. On a Mac and Windows only an explicit request runs a system helper
to get physical footprint or the working set, respectively. After three seconds it stops the helper and
reports `-1` for unavailable memory figures.

The interpreter's `open URL` delivers a VIEW Intent through `onNewIntent` only to the current exported
`singleTop` activity with a matching scheme-only VIEW/DEFAULT filter. `ArtManifest` excludes filters
with other data restrictions. `Extras` holds an immutable URI, including decoded query access for the
APK. The command never opens the host browser. See rendering.md for the two graphics fixtures.

Control commands: `tap x y`, `swipe x1 y1 x2 y2 [ms]` (a finger moving over ms of the app's time and of real time, whichever takes longer, 300 by default as `input swipe`, lifting in the same turn as the last move (#948) so the release
velocity flings as on a device; Host's `Drag` follows the clock, not a count of queued events: the app's clock, which also stamps each move, and after a turn that took long
the moves missed meanwhile go out as the event's history, 8 ms apart, as a device's do; before 2026-11-13 it held
120 ms before every lift, so a timed swipe never flung), `drag x1 y1 x2 y2 [ms]` (the same path, then still at the end for 120 ms of the app's time and 24 moves, or 250 ms, before lifting:
no fling, so a scroll by the same distance every time; what screenshot specs, crawl.py and the MCP swipe tool send. Its
moves are a fixed series of points, one per 8.3 ms of MS, one per loop turn, not read off the clock: a list that takes
a touch over at the slop starts from the first sample past it, which the clock put anywhere within a step; and
Robolectric's VelocityTracker, replaced since by `ShadowSimVelocityTracker`, read its last 20 samples in 200 ms, so a 120 ms hold of ~16 moves still flung. The same
drag landed up to ~50 px apart before. On a screen slower than 120 fps the moves take longer than MS (a turn each: a
300 ms drag at 20 fps ~1.8 s), and a drag under the touch slop stays down ~0.5 s, near a long press; `scripts/drag-check.py`, in ci-smoke.sh),
`wheel x y amount`, `type text`, `key NAME [count] [ctrl|shift|alt|meta|numlock|capslock]` (e.g. `key A 1 ctrl`, `key DEL 5`; the number pad's digits type only with `numlock`), `back`,
`paste`, `shot file.png` (on round watches, `Host.saveFrame` applies `FrameStream.roundMask` to a private copy, also for first-frame `--shot`), `shot --raw file.png` (all app pixels, including corners), `shot --skin file.png` (in the skin's frame), `wshot file.ppm` (the real window, captured in-process, or its content layers without chrome when WindowServer has no image for a parked canvas window), `activity`, `stack` (the activity stack from the top, `Class=resumed|paused|stopped|finishing; ...`, or `none`; `adb shell dumpsys activity` reads it), `windows`
(each window's position, size, focus, visibility and owning activity with its lifecycle flags, e.g.
`.MainActivity{stopped}`), `viewtree [FILE]` (`ViewTree`: every view of every window, indented: class, id name, screen
position and size, and only what differs from a plain view: invisible/gone, alpha, translate, z, scale, rotation,
click/longclick listeners, focus; `[compose]` marks an AndroidComposeView and `[AndroidView]` the holders of its
AndroidViews; the reply joins lines with `; `, FILE gets them as lines, `adb shell apksim viewtree` prints lines),
`selftest long-write` (a blocking AudioTrack write of 1.2 s reaches an `audiowatch` listener as it plays, whole and in order; media.md),
`selftest gpu` (checks the fallback decisions on an isolated recording and a View, also in CPU-only mode),
`selftest external-binders` (checks `ExternalBinders` lazy allocation, synthetic package merging, `PackageManager` service discovery, multi-service and rebind tokens, null-binder refusal, and `clear()`; `scripts/external-binders-check.sh`),
`insets` (system bar insets the app sees), `slop` (gesture thresholds), `frames` (frame-interval percentiles since the
last call, then what reached the screen per display vsync, GPU fallbacks by reason, affectedFrames and peakPerFrame), `fps` (per-stage cost), `display`, `shaders` (which AGSL runs on GPU vs CPU, cumulative fallback reasons, see rendering.md), `stats`
(frames, heap, `gpuFallbacks` since launch, `footprintMb`: the physical footprint as `footprint PID` shows it (`Footprint`), `cpuMs`, PID, data slot, `clockAheadMs`: how far SystemClock has run ahead of real time, `lastDown`: where the last touch went down, in display pixels, `inputMerged`: queued moves and wheel events merged into a later one, `drawn`: frames HWUI drew, fewer than `frames` where nothing shows the screen, `glFrames`: views' GL frames read at their swap, kept on the GPU, and of those read later: rendering.md "Window surfaces"), `redraw`, `stream [QUALITY] [h264 [KBPS]] [bars]` (the connection becomes a JPEG or H.264 frame stream: see "apksim serve"; `bars`, which serve and beam send: the system bars are drawn into the frames, `StreamBars`, laid over each frame by FrameStream's encoder and taken out again after it, so "unchanged" still compares the app's pixels; while such a stream is attached a headless instance follows the app's bars every 50 ms as a window does, and the three-button bar takes its touches, `SystemBars.buttonTouch`; issue 738, `scripts/stream-bars-check.py`), whose connection may then send `key`, `pace MS` and `viewport W H` (serve.html sends the canvas's size: a display shown at half size or less is encoded divided by a whole factor, the device's size in the header's upper 16 bits, `0 0` for full; issue 499, docs/serve.md, `scripts/viewport-check.py`, `viewport-page-check.py`), `appicon FILE.png [SIZE]` (the app's launcher icon drawn SIZE px square, its label in the answer: `ok LABEL`) and `sysbars` (the system bars' heights, whether their icons are dark, and `hidden=home|lock|none`), both for the system shell (`apksim os`, docs/multi-app.md), `system peer APK | activate | deliver TOKEN INTENT | result ID CODE DATA | bind TOKEN INTENT | unbind TOKEN | bound ID ENDPOINT HANDLE | unbound ID | broadcast INTENT` (the system process's side of cross-app activities and services, `SystemLink`: another app it runs, which this app's PackageManager then shows when the app's `<queries>` make it visible; a tap on an app icon, starting its launcher only when its task is empty; an intent another app started for one of this app's activities, base64 of its Parcel, with the token its result goes back under; the answer to this app's request ID; another app binding one of this app's exported services, and unbinding it; this app's bind ID answered with the service's binder at another app's binder endpoint, `PORT:KEY` (`0`: its onBind returned null), or ended. The app's side is lines on stderr, `[apksim] system: start ID INTENT APK` for an intent that resolves to another app's exported activity (ID 0: not for a result), `[apksim] system: result TOKEN CODE DATA`, `bind ID INTENT APK`, `provider ID INTENT APK` (another app's content provider: a bind of the made-up component `dev.apksim.system.ContentProvider`, whose `system bound` and `system unbound` the control thread answers itself, off Host's loop, as the main thread may be waiting for them), `broadcast INTENT APK` (APK `-`: every other running app; delivered with `system broadcast INTENT`), `unbind ID`, `bound TOKEN ENDPOINT HANDLE` and `unbound TOKEN`; `RemoteServices`, `RemoteBinders`, `RemoteBroadcasts`, `RemoteProviders`; docs/multi-app.md phases 3 and 4, `scripts/crossapp-check.py`), `surfacewatch NAME` (the connection becomes a feed of the screen as shared IOSurfaces, their Mach rights sent to the host's service NAME; the host releases frames with `r SEQ`; Mac only: `SharedSurface`, `native/sharedsurface.m`, docs/shared-surfaces.md), `framewatch FILE` (the same as raw BGRA pixels in files FILE.GEN that the host maps, on Linux and Mac; `r SEQ` releases a frame: `SharedFrames`, docs/shared-frames.md), `ping`, `quit [fast | WHY...]` (fast: no flushing; WHY: the exit line's reason instead of `quit command`, as the emulator console's `kill` gives it),
`audio [on|mute]` (sound or silence now, open AudioTracks included; off is launch only) and `video [on|blank]` (next codec),
`maxfps [N]` (frame rate cap, 1-120; see media.md "Per-instance costs"), `animscale N` (animation speed, any time),
`vsync [PERIOD_US SHIFT_US|off]` (pace to a viewer's display: see `Host`).
`tap-text TEXT` (a tap at the centre of the first on-screen element showing or described by TEXT, skipping offscreen/clipped-out nodes, whatever the letters' case: `tapped X,Y` or `not found: TEXT`; the whole text or
description first, wherever it is on the screen, then a whole line of one (a Flutter bottom tab is "Send", line break, "Tab 2 of 3"), then a field's hint, which
is all an empty Flutter field has; never a part of a line: `Nodes.centreOf`, `ui-inspect-check.py` on `apksim://labels`) and
`autofill [on|off|fill FIELDS]` (`Autofill`: the saved sign-in's state, or a sign-in handed over as URL-encoded
`Label=value&...&submit=Button`, logged by length only; media.md "Video", at its end): serve and beam tabs may send both.
`gaps` (`Gaps`, see robolectric-overrides.md): framework natives with no shadow that this process called, outside the baseline of harmless ones; then `known gap: ...` per known gap this run met (`KnownGaps`: the manifest's ignored declarations, what WebView pages lack, SMS, MediaRecorder). On ART (`ArtGaps`): the framework methods and fields without an implementation there, each with how often it was called; the call got an empty answer.
`gaps services [on|off|all|reset]` (`ServiceReport`, robolectric-overrides.md "The service report"): per system service, the calls the app made on its manager and who answered, with the answers that look like a default; `on` starts counting (off by default).
`profile [save|startup|counts FILE]` (`ProfileRecorder`; with `--record-profile FILE`): the Baseline Profile being recorded, docs/baseline-profile.md "Commands"; one of the commands the ANR watchdog takes for Host's own work.
`trace [status | start [FILE] [--samples [MS]] | stop [FILE]]` (`trace/PerfettoTracer`; also `--trace FILE [--trace-samples]`): starts/stops in-process Perfetto tracing (`android.os.Trace`, `com.android.internal.dev.perfetto.sdk.PerfettoTrace`, native `ATrace_*`, `Host`/`HwRenderer` spans, optional runnable-thread stack samples) and writes a `.perfetto-trace` protobuf (recording.md); host-owned in `Watchdog`.
`deps [reset|read|mark|resources [all]|start [resources]]` (`dex.Probes`, `ResourceHits`; with `--jvm -Dapksim.deps=true`): the app classes whose code ran and the resources resolved since the last reset or `restart` (each `restart` opens a span), and the app-start span; `crawl.py --record-deps` reads them per screen (docs/crawl.md "Per-screen dependencies").
In a shared JVM desktop, `activity` and `stack` report the focused app. On the same JVM port,
`stack PACKAGE` selects a desktop package without raising it. A closed slot reports `none`.
Each stack lists its top first. `windows` includes stopped activities from all stacks.

Input commands (`tap`, `swipe`, `type`, `key`, `back`...) are answered once queued, and Host's loop dispatches them on its next turns.
A command that starts an activity (`open`, `system activate`, `system deliver`, `notifications open|action|reply|ongoing`), `car show|back|finish`, and an `xr` command that changes something, runs and is answered after the input queued before it, and what that input posted (Back on the root activity only posts the way to the home screen: an `open` read in the turn that dispatched it was started behind that screen), at most 20 s later (then it runs anyway, with a log line). `clear-text` and `replace64` wait behind earlier input in the same queue and fail if it takes more than 20 s. Other clients' reads still run at once. `restart` drops queued input and fails waiting commands and active replacements. Before (issue 1178) an `open` read in the same loop turn as a `back` just answered covered the screen it was for, and Back was lost.
Back, keys and text sent before a new activity's window has its first layout wait for it (`Host.windowTakes`), 5 s at most, as a device's input dispatcher does; with no window to wait for they are dropped, and the log says so (`[apksim] no window takes keys: dropped ...`). Behind the home or lock screen they are dropped silently, and touches do not wait. `scripts/input-order-check.py`.
For screenshot tests (docs/snapshots.md): `settle [MAX_MS] [QUIET_MS] [HORIZON_MS]` (answers once nothing is queued,
dirty or wanting a frame (a vsync requested for HORIZON_MS with no frame drawn, as an open Compose Popup's position polling does, is ignored and the answer says so: issue 612, `Host.busy`) and no main-thread message is due within HORIZON_MS (not counting a caret blink or AndroidX ProfileInstaller's delayed startup write), for QUIET_MS of real time with no frame
drawn; else `error: not settled ...: REASON` ("a frame is wanted" says what wants it when it can: `: a spinning ProgressBar #id at X,Y`, or `: animators running: ...`); while the app is in the background (`home`, `lock`, Back on the root launcher activity) nothing draws and either answer ends `(app in background: ...)`: match the `settled`/`error:` prefix, as mcp.py does), `restart [URL]` (every activity destroyed, the start activity (launcher or
`--activity`) or the URL's started fresh: no saved state, ViewModels cleared), `diff GOLDEN ACTUAL [MAP] [DELTA]` (pixels differing by more
than DELTA, and a difference map), `clock [ISO|epoch-ms [frozen]|real]` (the app's wall clock starts there and runs on, or stays there: `--clock ISO,frozen` at launch; the uptime clock, animations and handler delays run on either way, but what the app measures with the wall clock stands still when frozen: an RTC alarm ahead of it does not fire on either engine until `clock` moves past it, and a click debounce on `System.currentTimeMillis()` drops every tap after the first).
`back` is input, dispatched a loop turn after its answer: a command read in that same turn (`open` straight after it, on a busy
machine) runs first, and Back then closes what it opened; put a `wait` between them. `back` on the last activity finishes
it and the process exits a second later (`[apksim] exit 0: the last activity,
...`, see `Exits`): there is no soft keyboard for it to dismiss. Except on the task's root activity when it was started
from the launcher intent (MAIN/LAUNCHER, the only activity in the stack) and nothing handles back: as on Android 12+
(`ActivityClientController.onBackPressed` -> `moveTaskToBack`) the task goes to the back, as `home` does without
`onUserLeaveHint` (`Host.moveRootToBack`, `DeviceControls.backToHome`; test runs do the same in `ShadowSimActivityClient`),
the instance stays and `resume` or a click brings it back (issue 480). The launcher test reads the activity's current intent, so one that called `setIntent` with another still finishes (a device uses the task's base intent).
Simulator-style device controls (`DeviceControls.java`; each is also a Mac menu item, see "Simulator features"):
`appearance dark|light|toggle`, `locale fr-FR`, `fontscale 1.3|+|-`, `timezone [ZONE]` (the zone the app sees; set at
launch with `--timezone America/New_York`; see `TimeZones` in mac-window.md), `config` (configuration the app sees),
`fold [open|half|closed|toggle|angle DEGREES]` (a folding device's posture and hinge angle, see `Fold`),
`device [phone|foldable|tablet|desktop|tv|xr|glasses|pixel-10-pro-fold|galaxy-...|WxH[@density]]` (switch devices while the app runs: size, density, system
bars, and for TV UI_MODE_TYPE_TELEVISION, no touchscreen and a D-pad), `size WxH` (display size in dp, same device),
`window WxH [MS]` (the Mac window's content in points, as dragging its corner would: checks the drag path; with MS a
live drag over that much real time, 120 steps a second: `scripts/window-resize-check.py PORT`, run by hand on the Mac),
`window front|show|background|minimize|hide` (as `--window`, mac-window.md; `window` alone reports visible/minimized/hidden,
whether the app is active, "floating" while it floats on top, the content's size in points and the device pixels per point and, on the canvas, menu count with any pending prompt or membership, plus the run’s policy "preview local", "preview shared" or "preview off"), `window float on|off|toggle` (Window > Float on Top, as `--float-on-top`), `window click X Y` (a left
click at a point of the window's content, in points from its top left, sent through the window as a real one: checks
which view takes it), `skin [NAME|off]` (`Skinning`: a stored skin around the screen; alone, where it falls), `window close` (as the close button: while a stream viewer is attached, apksim beam's
tab, or in canvas mode, it only hides the window),
`animscale 10|1|0|toggle`, `memory [moderate|low|critical]`, `home`/`resume`, `lock`/`unlock` (a click on the window
also returns; an activity with `showWhenLocked` is over the lock screen: phone-home.md "The lock screen"), `open URL` (deep link into the app, `DeviceControls.link`: the activity a browser's intent (VIEW, BROWSABLE) resolves to, else, for a filter with DEFAULT but not BROWSABLE, the plain VIEW of `am start -a VIEW -d URL` (issue 1046: links kept for test automation or other apps answered "no activity in PKG handles URL"); `restart URL` resolves the same way; `adb-check.py` compares both with `am start`, with and without `-p`, on the test app's `apksim-qa://` links. A redirect from the Mac's sign-in session needs BROWSABLE, as from a browser; `am start -c android.intent.category.BROWSABLE` asks for one), `clipboard [set TEXT]`, `record start [file.mov|file.mp4]|stop|toggle` (Mac
window only; a `.mp4` name gets MP4, else QuickTime; the last picture is held to the stop time, so the file lasts as long as the recording), `reveal` (the screenshots folder in the Finder; an error in Beam), `pinch CX CY FROM TO [ms]` (two fingers), `rotate left|right|portrait|landscape|0|90|180|270` (the last four: the display's rotation, whatever it is now; a watch's square screen is neither portrait nor landscape, so those two leave it),
`zoom actual|fit|in|out` (window size only), `permission [allow|deny|grant NAME|revoke NAME|reset]`,
`notifications [open N|KEY|last|clear|watch|shell|actions N|action KEY N|reply N TEXT|ongoing [N]|dismiss KEY]` (`Notifications`; for the system
shell, `apksim os`: `watch` prints `[apksim] system: notifications` at each change to what is shown, `shell` answers
base64 of a JSON array with each one's key, texts, time, ongoing, progress, small icon as a white 48 px PNG, color,
action titles and whether it pops up as a heads-up; `action` sends an action's intent, `dismiss` cancels one that is
not ongoing and sends its deleteIntent, and with the last of a group its summary goes too, as when `open` takes that one away; docs/multi-app.md. `actions` lists the numbered actions and what those with a
RemoteInput take, `reply` sends TEXT with the first of those, as typed or, when it is one of the choices, as picked; the log has its length only, as for `type`; an app whose
PendingIntent is FLAG_IMMUTABLE gets no text, and the answer says so; `ongoing` lists a watch app's ongoing activities with their status now, and with a number taps one (wear-home.md); a watch has the WearableExtender's actions in place of the others;
`last` is the newest of those shown: not one taken back, nor a group's summary beside its group, and none without the notification permission;
`notification-reply-check.sh`. `open`, `action`, `reply`, `ongoing N` and a click on the banner bring the app back
from the home or lock screen when the intent starts an activity of the app, as its task comes to the front on a device, and
leave it there for a broadcast, a service or another app's activity (issue 1358). But `open` unlocks a locked phone whatever it starts, on both engines, as AOSP 16's
`StatusBarNotificationActivityStarter` does, while a button with a broadcast or a service does not (`StatusBarRemoteInputCallback`). The start is for no
result, so a running `singleTask` activity gets it as onNewIntent (Robolectric's `PendingIntent.send` gives request code 0). One posted without POST_NOTIFICATIONS (target 33 and up) is dropped once the log
has said so, unless it is a foreground service's: `getActiveNotifications()` no longer lists it. `scripts/push-check.py` on
`testapks/push-fixture`), `backgesture start X Y left|right | progress X Y P | cancel
| commit` (`Host.backGesture`: a back swipe as the system's gesture handler sends it; start answers
`target=home|activity|app animated=0|1`, where Back would go, and an app whose Back takes the swipe gets its progress:
an OnBackAnimationCallback on top of the window's dispatcher, else an androidx OnBackPressedDispatcher with an enabled
callback through its dispatchOnBack* methods (by reflection: an R8 app's renamed ones get a plain Back); commit is the
Back; the shell's predictive back, docs/multi-app.md), `location LAT LNG|run|bike|drive|gpx FILE|none`,
`network [online|offline|airplane-off|3g|lossy|latency MS|bandwidth KBPS|latency MS bandwidth KBPS|unmatched [clear]|failures [clear]|save|reconnect]` (see "Network";
`airplane-off` ends airplane mode (`offline`) and nothing else: the conditions it replaced come back, and with airplane mode not on it changes nothing (`cmd connectivity airplane-mode disable`);
`exchanges [AFTER_ID]`, `detail ID` and `rule ...`: the inspector's, answered off Host's loop, `Inspector`; `failures`: the app's failed requests since launch, counted with or without a `--network` option, `NetFailures`),
`network wifi [on|off|toggle|signal DBM|signal level N]` and `network cellular [on|off|toggle]` (`Radios`: Wi-Fi and
mobile data as a phone's two switches, and Wi-Fi's signal; `--wifi on|off`, `--cellular on|off`, `--wifi-signal
DBM|level:N` at launch; Wi-Fi off with mobile data on makes a metered TYPE_MOBILE/TRANSPORT_CELLULAR network the default,
both off is offline as `network offline` is; the signal reaches WifiInfo, the network's capabilities and
RSSI_CHANGED_ACTION; Features > Network > Wi-Fi / Mobile Data, `svc wifi|data`, `cmd wifi set-wifi-enabled`, `cmd phone
data`; mobile data is off by default, as apksim never showed a cellular network; docs/network.md "Wi-Fi and mobile
data", `RadiosTest`),
`biometrics [enroll|unenroll|match|nomatch|cancel]` (enrolled, KeyguardManager's `isDeviceSecure` and `isKeyguardSecure` are
true as well, `ShadowSimKeyguardManager`, `BiometricsTest`: a device takes a fingerprint only with a PIN, pattern or password
set. Not done: the PIN screen. `createConfirmDeviceCredentialIntent` is the framework's, an intent for Settings, as on any
secure device, and a running instance answers a start of it for a result RESULT_CANCELED; a test run only records it. Identity Check is never on, in either
engine: `canAuthenticate(IDENTITY_CHECK)`, which androidx.biometric asks, answers BIOMETRIC_ERROR_IDENTITY_CHECK_NOT_ACTIVE, and beside
other authenticators the bit asks for nothing), `bluetooth [on|off|toggle]` (`Bluetooth`: the adapter, on at
launch as an emulator boots, `--bluetooth off` otherwise; each switch, the app's own BluetoothAdapter.enable()/disable()
included (`ShadowSimBluetoothAdapter`, allowed at any targetSdk as Robolectric allowed it), goes TURNING_ON then ON, or
TURNING_OFF then OFF, with an ACTION_STATE_CHANGED broadcast for each and Settings.Global `bluetooth_on` following
(written even when there is nothing to switch); `toggle` and a `device` switch read the adapter's own state, which is the
only record of it; name Build.MODEL, address
02:00:00:00:00:00 as a device tells apps; Robolectric's LE scanner, which finds nothing; no adapter at all without
android.hardware.bluetooth; in test runs each test starts with the launch's state, and `executeShellCommand("svc
bluetooth disable")` switches it, `BluetoothTest`; `bluetooth connect|disconnect|battery|forget|devices|rfcomm`: classic devices, below), `recreate` (as a configuration change: ViewModels kept),
`process-death` (state saved, activities destroyed and rebuilt from it; statics and the Application survive, so this
tests state saving, not a cold start), `kill-restore ID` (MCP's `device` setting `process-death`, a standalone
launch with control). Host backgrounds the task and FlightRecorder writes the intents and saved bundles
in checkpoint format to a private file in the slot's device folder. A failed parcel stops the handoff.
Restarts passes the 32 lowercase hex digits in `restore=` through Standby.relaunch. The replacement JVM
consumes the file once and runs Replay.restoreStack in place of the launcher activity. The socket closes
on success. MCP reconnects and requires the same ID from `kill-restore status` before reporting success.
A failed save or relaunch returns a previously visible task to the foreground. An exec can keep the PID. A failed launch before Host starts can leave the file until the slot is cleared.
Other controls include `debug rtl on|off|toggle` (Force RTL: the `debug.force_rtl` property, so any language, a later `locale` too, lays out right to left; `restart` keeps it, a new launch does not, and in a test run it lasts until the next test on the default engine; both engines, `scripts/device-conditions-check.py`) and `debug layout on|off|toggle` (Show layout bounds, Views and Compose; minified
Compose apps need a `recreate`), `debug taps [on|off|toggle]` (Show taps, `TapSpots`: writes Settings.System
`show_touches` as the option does, and the instance follows that setting whoever writes it, checked in DeviceControls'
300 ms tick; a LIVE key, never kept in a slot; spots per finger (pointer ids up to 9) on a layer of the Mac window, above the cursor, which
yields to them; `shot`, recordings and dispatch unchanged; nothing headless; `apksim://taps` in the test app), `a11y [show]` (unlabeled controls, touch targets under 48 dp), `pick FILE...|cancel`
(answers a document/photo picker). Activities started for a result now get one (`ActivityResults`): an in-app
activity's setResult when it finishes (to the one that asked, also when either was recreated meanwhile: a request is kept by `ActivityController`, not by instance); OPEN_DOCUMENT/GET_CONTENT/PICK/PICK_IMAGES open the Mac file panel (sheet;
headless: `pick`, or with `-Dapksim.picker=screen` a full-screen picker of the matching photos and files, `PickerScreen`:
a tap picks, Back cancels) and return `content://dev.apksim.files/N/NAME` (`PickedFiles`: name, size, stream); ACTION_OPEN_DOCUMENT_TREE (a folder)
and ACTION_CREATE_DOCUMENT (saving a file) are chosen on the device's own storage, below; anything else
leaving the app answers RESULT_CANCELED. With `--camera fake`, ACTION_IMAGE_CAPTURE shows a small "Take photo / Cancel" dialog over the asking activity (so it works in a window, `serve`/`beam` tab, or headless) and still accepts `pick` (the still image at its own size, or the camera's largest size turned to the display), `pick FILE` or `pick cancel`; the JPEG goes to EXTRA_OUTPUT (any `IOException` or `RuntimeException` from the provider answers `RESULT_CANCELED`), or a thumbnail comes back in `data` (`Cameras.standInCapture`). An app that declares `CAMERA` without holding it gets `SecurityException` for a direct capture (`Cameras.checkCapturePermission`). A chooser already started for that capture answers `RESULT_CANCELED` on both engines. EXIF orientation is dropped for `pick FILE`, and a picker or capture wrapped in `Intent.createChooser` is opened without asking which app (`ActivityResults.unwrapped`; ART's `Launches.start`). The pickers resolve to a stand-in for the system's documents app (`InstallState.standInPicker`), as
libraries ask before they open one (Flutter's file_picker: "Can't find a valid activity to handle the request"; `PickerDiscoveryTest`). A pick from the images or videos resolves with a type or by MediaStore's collection alone (Robolectric's PackageManager does not ask the provider for its type). On both engines `ACTION_PICK_IMAGES` returns at most `EXTRA_PICK_IMAGES_MAX` photos (one by default). The app can keep read permission for each.
The stand-in is a system package named Files and comes last (priority -1; a
device's has 100, and offers the others' pickers inside it): the app's own picker for the type opens before it, then another app's under `apksim os`, also
one its PackageManager does not show (`Host.updateActivityStack`; `crossapp-check.py`), and only then the file panel. The launcher sandbox blocks ~/Documents and ~/Desktop, so pick from
Downloads. ACTION_SEND (and choosers) go to the Mac share menu and the log, also when started for a result, which is then RESULT_CANCELED as a
device's chooser answers. `VIEW` of a `content:` picture or PDF that no activity of the app takes is copied to the temp
folder, its extension chosen by the type (the provider's, for `image/*`), and opened on the Mac (Preview); leading dots are removed first (an empty name becomes `shared`), and each address has a folder of its own, so two files of one name
are two copies. The viewer comes to the front only for an app launched with `--window front`, else it opens behind (`open -g`). In Beam or headless it is only
logged (`[apksim] viewed:`). Other types stay unhandled. Checked by `apksim://documents` in `ci-smoke.sh`.
A folder or a place to save (`DocumentChooser`, `DeviceDocuments` in storage-and-device.md): a dialog over the activity that asked, with the
folders of /sdcard (it opens where EXTRA_INITIAL_URI says, else in Download for a file and at the top for a folder), "New folder", a name field for a file, and "Use this folder" or "Save". The app's own framework draws it, so every kind of run
has a way to answer (a window, headless with `tap-text`, serve and beam, whose tabs may not send `pick`), and no Mac panel, native code or sandbox
rule is needed: a Mac panel could only refuse every folder outside the instance's data. Nothing outside /sdcard can be chosen. `pick` answers it too and closes the
dialog. It takes the rest of the line as one path, with its spaces, two in a row as one (a path of the file kinds still ends at a space), under /sdcard, /storage/emulated/0, /storage/self/primary or /mnt/sdcard:
- a folder: `pick /sdcard/My Trips`, made if it is not there; `pick` alone is an error;
- a file: `pick` saves the suggested name (EXTRA_TITLE) in Download, numbered if it is taken (`a (1).pdf`); `pick /sdcard/Documents/` the same in that
  folder (a slash at the end, or a folder that is there); `pick /sdcard/Documents/a.pdf` that file, the one that is there if there is one, as a device
  answers after "replace?". The name gets the extension of the type asked for if it has another, as a device's.

An answer that cannot be is `error: ... (still waiting ...)`, makes nothing, and leaves the request open: a path elsewhere, a folder that cannot be made, and what Android
refuses: as a tree /sdcard itself, Download and Android for a targetSdk of 30 or more (from AOSP's sources, not compared with a device), and Android/data, Android/obb and Android/sandbox for either. While one request waits, another picker is
answered RESULT_CANCELED, as before. A picker's answer goes to the activity's new instance when it was recreated meanwhile (a rotation; the file kinds too, whose answer was lost),
and the dialog moves there with its folder and name. One whose activity is gone for good is closed with a line in the log (finished, `restart`; also `process-death`, where a device answers the restored activity: not done).
Not done: `pick` and the chooser in a test run (a test answers with an ActivityMonitor or Espresso-Intents, as for the other pickers). `DocumentsTest`, `PickerDiscoveryTest`, `apksim://documents` in `ci-smoke.sh`.

On ART, `clipboard`, `memory`, `windows`, `tasks`, `alarms`, `a11y`, `clear-text` and `paste` are answered by `AppCommands` in the same words
(`scripts/engine-answers-check.py`). Not the same: `paste` types the app's own clipboard, as the sandbox keeps the Mac's from it (a recording has only its length); `a11y` does not report
text that is cut off and has no `show`; `clear-text` takes no id. ART has no `autofill`, `debug layout` or `debug taps`, `screenreader`, `zoom`, `wshot`, `record`, `video`, `audio`,
`shaders`, `compat`, `deps`, `selftest` or `webrtclog` yet.
Over adb, ART's `pick` takes `/sdcard` paths only: any other would lend the app a file of the Mac.
For a copied `content:` URI, `Providers.text` asks for `text/*` and reads the stream of the returned
`AssetFileDescriptor`. The file descriptor alone loses the starting offset and length. `SystemServicesUpgradeTest`
checks an excerpt with text on both sides that must stay out of the paste.

On ART (`Pickers`, `SystemApps`) the same requests are answered by classes of the kit, compiled to DEX: `documentsui.Request` (which kind, what the answer is),
`FolderDialog` and `FilesDialog` (ports of `DocumentChooser` and `PickerScreen`) and `externalstorage.ExternalStorageProvider`, a real `DocumentsProvider`
over the guest's /sdcard. The engine keeps which activity asked and hears the answer, `Files` and the storage provider in the package manager, and the
grants: `takePersistableUriPermission` works for what a chooser granted and throws for the rest. Its sandbox denies the Mac's files, picked by a person or not,
so a file has to be copied to `pick/` in the launch's own temporary folder (removed at exit; the refusal names it, and the request stays open), and the
Mac's panel opens only with `--no-sandbox`. A file of the Mac is lent as it is (`GuestFiles.lend`), read-only, in the process that opened the picker. Even when the answer includes a writable device file,
`Providers.grant` lets the app keep only read access to the Mac's file (`FrameworkCompatibilityTest.mixedPick`). On recreation the picker moves to the new activity, still ahead of
any permission question. A posted share cancellation or plugin result follows the activity too, even when another thread posts it after replacement.
The main thread finds it by the same `Screen.resultKey` (`Framework.postAnswer`,
`FrameworkTest.pickerRecreation` and `shareRecreation`). After `process-death` the chooser comes back over the restored activity. Not done: the share menu, grants kept between launches, a file panel outside the sandbox that hands over the chosen file.
`scripts/picker-check.py ENGINE APP.apk` answers every kind on either engine (ci.yml runs it on ART).

Permission requests (`Permissions`; `permission`, `--permissions`, the window's sheet) are noticed where they leave the app:
`Activity.requestPermissions` and a framework `android.app.Fragment`'s (flutter_webrtc and older SDKs ask from one with no
view) both start the system's permission screen for a result, under the name `@android:requestPermissions:` plus the
fragment's `mWho` (`ShadowSimInstrumentation.execStartActivity`), and the answer goes back through
`Activity.dispatchActivityResult` with that name, as from the system. Before, the last `Activity.requestPermissions` of the top
activity was read, which a Fragment's request never calls: `permission` said "waiting: none" and the app waited for ever.
Requests are asked one at a time, in order. One is kept by its activity's controller, so after `recreate` (or a rotation) and
`process-death` the new instance hears the answer; the old one did, and the new one, whose saved state says a request is
under way, could never ask again. `restart` drops what waits. An activity or fragment gone for good hears nothing, but
the permission is granted or denied, as on a device. `scripts/permission-request-check.py` on the test app's
`apksim://permissions`; a request in a test run: instrumentation-tests.md.
With `--permissions screen`, an AlertDialog in the asking activity takes the place of the Mac sheet or the headless
wait. The same control commands still answer it. Back queues cancel after the window has gone, so `Permissions.tick`
keeps the dialog until its callback or a change of owner. An old dialog cannot answer the next request. Taps outside leave it open. If the requester finishes,
the window goes away and `permission allow|deny` can still decide the package's request.

The standalone interpreter checks manifest requests in `Permissions.check`. As in `InstallState.eligible`,
a requested permission with an unknown level outside `android.permission.` counts as an install grant.
This matters for an onboarding flow that otherwise shows a page for an absent provider's permissions.
`FrameworkTest.permissionQuestions` also checks that unrequested, unknown framework and privileged
permissions remain denied.

The standalone interpreter's `AccessPrompts` queues runtime requests, one question per group. With `--headless --control`
they wait offscreen for `permission allow|deny`. Use `permission status` to see what waits and `--permissions screen`
to show the question over the app as in a window. `Framework` transfers the question to a replacement activity before
`onCreate`. A second request, even an identical one, gets an empty result while the first remains pending. On permanent
removal without a control channel, the next request can proceed. `FrameworkTest` checks both ways of answering.

The standalone interpreter treats the `recreate` command as a configuration change, as `DeviceControls` does. It
rebuilds the stack from the top down, keeping each activity's position and redirecting results to its replacement.
A covered activity's `onCreate` can launch another screen, so recreating only the top could leave a different page
visible. `FrameworkTest` checks the stopped caller, its result link and the separate one-activity `Activity.recreate()`.

Background work (`BackgroundWork`): started services run (and stop on stopSelf), JobScheduler jobs run once their
delay passes (charging/idle ones wait for `jobs run ID`; WorkManager rides on this; the service reads the
namespace a job was scheduled in from `getJobNamespace()`), alarms fire on the simulated clock
(Robolectric's auto-schedule) and reach manifest receivers. Those set for a time of day (RTC, RTC_WAKEUP,
setAlarmClock) fire from Host's loop once `SimClock` reaches them, so within its 250 ms idle sleep
(`TimeZones.ShadowSimAlarmManager.fireWallClockAlarms`; Robolectric posts them at their time since 1970 minus
elapsedRealtime, decades ahead): `clock` makes them due, earliest first, a repeating one fires once for all the times
it missed, and `settle` waits for one due within its horizon (`apksim://alarms`, `ci-smoke.sh`). All contexts'
AlarmManagers share one list (Robolectric keeps one each). `jobs [run ID]`, `services`, `alarms` list them, with
`--processes declared` those of every process.
A job's service is called as a device's scheduler calls it (`JobRun`): a `JobService` directly, any other through the binder of
its `onBind` (androidx's `JobIntentService` is a plain `Service` with a `JobServiceEngine`; it failed with a ClassCastException).
Its `JobParameters` have a callback, so `dequeueWork` and `completeWork` work: `ShadowSimJobScheduler` keeps what
`JobScheduler.enqueue` was given, which Robolectric drops, by package, namespace and job id. A job that asks for more when nothing is left or out ends there.
Each enqueue copies its item.
A job the app declares finished goes with its work, completed or not, a periodic one's too (it stays, without it), and so does a cancelled one; the same id scheduled again
gets the work of the job it replaces, what a run holds first and with a higher delivery count (AOSP's `JobStatus`). Checked by `apksim://jobs` in `ci-smoke.sh`. Not
done: `onStopJob` for a job that is cancelled or replaced while it runs (the new one waits until the old one ends), a stop for a change of constraints, a reschedule asked for in `jobFinished` (the job ends), the BIND_JOB_SERVICE permission check.
Bound services (`BoundServices`, from `TestActivities.ShadowSimInstrumentation`'s bindService/unbindService, so in
test runs and running instances alike): Robolectric never runs a service on bind and calls onServiceConnected with a
registered binder, else with (null, null). For a service in the app's own manifest apksim binds as a device does: a
BIND_AUTO_CREATE binding creates it, onBind runs once per intent, and each connection gets onServiceConnected with
that binder or, when onBind returned null, onNullBinding; unbinding calls onUnbind (then onDestroy once no
BIND_AUTO_CREATE binding is left) and never onServiceDisconnected; connections bound without the flag that outlive
the service get onServiceDisconnected and onBindingDied, and are not connected again. As on the API 36 emulator (`NullBindingTest`), the
service class initializes on the main thread, onBind gets the first binding's intent for its filter even if that
binding ended before the service ran, and a connection bound twice hears of a binder once but of a null binding once
per binding (LoadedApk's ServiceDispatcher). Intents a binder was registered for through ShadowApplication (the FCM
service below) stay Robolectric's. A bind no installed service resolves (another app's: a companion app, Play
services) returns false and never calls back, and unbinding that connection calls nothing either, as on a device;
Robolectric returned true and called onServiceConnected(null, null), then onServiceDisconnected(null) on unbind, which
a Kotlin connection's non-null parameters threw on (a running instance died on its first idle; `apksim://install`,
`BindServiceTest`). Broadcasts (`ShadowSimBroadcastReceiver`, issue 452): each ordered delivery to a registered receiver has its own
PendingResult. Robolectric sets it on the receiver object when the delivery is queued, so two ordered broadcasts
(`sendOrderedBroadcast`, `am broadcast`) queued to one receiver before either ran both finished the second's and the
second `finish()` threw "Broadcast already finished", ending the app (`BroadcastQueueTest`). An explicit broadcast is only its component's:
Robolectric delivers it to every receiver whose filter has the action too, so each is asked again as it is delivered (not
done: a receiver registered at run time of the same class still gets it). `bindService` with Android 14's
`BindServiceFlags` goes the way of the int forms; Robolectric lacks both, and they returned false (not done: `bindIsolatedService`). In a running
instance startService runs the instance that is bound (`BoundServices.start`): it outlives its bindings, and after
stopSelf or stopService it lives until the last BIND_AUTO_CREATE one goes (`apksim://started-service`). Starts and stops
are posted to the main looper as binds are, so all four take effect in the order the app called them. Not done: `stopSelf(id)`
stops whatever the id, and the messaging service `push` binds is an instance of its own. An
`android:process` service gets its local binder, not a proxy, unless `--processes declared` (app-processes.md).
`push key=value...` or `push {"data":{..},"notification":{..}}` delivers an FCM message as Play Services would: the
c2dm RECEIVE broadcast to the app's FCM receiver, with the messaging service pre-bound (Robolectric connects a binding
only to a registered binder). Checked with the owner's app: its messaging service posts the alert.
ART's `Broadcasts.push` parses the payload with `PushPayload`, sets the sender, ID and timestamp and
resolves a manifest receiver. The app's own receiver handles delivery. The portable cloud messaging
plugin answers Messenger acknowledgements offline. The fixture checks both simple and JSON data
messages in the foreground, without obtaining a token.
`ble [add FILE|JSON|PRESET[:ADDR]|remove ADDR|all|rssi ADDR N|notify|set ADDR CHAR HEX|disconnect ADDR]` and `--ble FILE|PRESET`
(`dev.apksim.ble`, docs/ble.md): scripted BLE peripherals that the framework's own BluetoothLeScanner and BluetoothGatt
find and talk to (apksim answers their IBluetoothScan/IBluetoothGatt binders), in running instances and test runs
(`BleTest`; `scripts/ble-check.py` drives `apksim://ble`).
`blewatch` (`BleFeed`, docs/ble.md): this connection is told what the app does with the BLE peripherals, `ble ADDRESS EVENT...`, and is asked
for what it reads, writes and subscribes to on those that it adds, `ask ID ADDRESS REQUEST...`, which it answers with `answer ID HEX` or `refuse ID STATUS`. ART has it too. The default
engine's Control sends itself a `ble` first, so that Host's loop has the deferred Bluetooth up before the connection's thread touches it (`scripts/blewatch-check.py`, `scripts/ble-bridge.py`).
`bluetooth connect ADDR [profiles=a2dp,hfp|none] [battery=N] [uuids=UUID,...] [class=HEX] [name=NAME]`, `pair ADDR ...`, `disconnect ADDR`,
`battery ADDR N`, `forget ADDR`, `devices` (docs/bluetooth.md): headphones and other classic devices. `ClassicDevices` and
`RfcommSockets` need only the JDK and serve both engines: the devices, the order in which apps are told, the sockets and the command.
`ClassicBluetooth` and `Rfcomm` put them behind the framework here, `ClassicPeers` and `Sound` in ART.
One map is the only record: the profile proxies (`ShadowSimBluetoothA2dp`, `ShadowSimBluetoothHeadset`, a new one for each
`getProfileProxy`, given on the main thread), `getBondedDevices`, `getProfileConnectionState` and AudioManager's lists read it, and
without a device there is only an empty map, cleared at each start. The order of broadcasts was
written from AOSP's Bluetooth stack; it was not compared with a phone. The adapter going off disconnects all, before STATE_OFF.
Each test starts with none (`ClassicBluetoothTest`). A process of the app that starts later gets each device's present state (`states`), not the commands.
`bluetooth rfcomm [send ADDR[#SOCKET] HEX | close ADDR[#SOCKET]]` and `rfcommwatch`, a connection of its own: RFCOMM
sockets, whose streams are apksim's (`ShadowSimBluetoothSocket`), without the framework's LocalSocket behind them. Robolectric's
pipes end when the thread that wrote last does, so an app that writes from a short thread lost its socket. The end of
the link is read as `BluetoothSocket.read` has it: an IOException, or -1 with the compat change
MAKE_SOCKET_READ_BEHAVIOR_CONSISTENT (target 37). A program that does not read loses lines past 10,000, and is told so. ART's
connection ends when its app starts again. `scripts/bluetooth-check.py` drives `apksim://bluetooth?serial=ADDR`.
In ART, BlePeripheralInput reads a launcher file or a guest file opened by UiAutomation
(up to 1 MiB). The control socket accepts presets or inline JSON. BlePeripheral validates
the entire batch before BleScanner installs it. Advertisement filters and ScanFilter.matches
use the same masks. BleScanner delivers results to callbacks or PendingIntents.
Stopping a callback scan posts its last partial batch if permissions still allow delivery.
A PendingIntent scan cancels without a final flush. After a scripted peripheral hangs up,
an autoConnect client waits one advertising interval to reconnect.
BleGatt keeps values on the peripheral and subscriptions, MTU and PHY on the connection.
Connection priority requests need connect permission. On a live link they post
onConnectionUpdated with an interval in 1.25 ms units and a latency in events.
High uses 6 and 0, low power uses 80 and 2, and balanced and DCK use 36 and 0.
The supervision timeout is 500 units of 10 ms. Delayed replies belong to the link
that requested them. Disconnecting before delivery
discards the reply even if the same client reconnects. Pairing can be interrupted by
removal or a power cycle. BluetoothTest covers scripted timelines, filters and the input
limit. The guest BleTest exercises permissions, callbacks, bonding and timeouts.
BleAdvertising shares five slots between legacy and extended advertising. BleParameters and
BleAdvertisingData validate settings and encode payloads. The guest BleAdvertisingTest follows
a 48-byte manufacturer payload into an extended scan, then disables and stops the set.

ART's HealthConnect holds app records and a bounded change log per VM. HealthSeeds takes
inline JSON or the week preset. The control socket, adb and UiAutomation all use the same
in-memory store. Apply seeds after the guest clock and time zone, before app creation.
Only launch records carry the seed marker in health list. Both launch records and shell
additions belong to the simulator, so a guest app cannot delete either as its own.
HealthAggregates splits sums across half-open intervals and excludes awake and paused time.
The HealthConnectTest group in art-guest-check.py requires every selected method to pass,
including seeded reads and the check that an app cannot remove another origin's data.
No slot persistence, shared store between processes, medical records or host file input.

`health [add FILE|PRESET|JSON|clear [TYPE]|list TYPE|types]` and `--health FILE|PRESET` (repeatable; `dev.apksim.health`,
docs/health-connect.md): Health Connect. On API 34+ AndroidX's HealthConnectClient asks `getSystemService("healthconnect")`
(null before: no such service in Robolectric's ServiceManager, so SDK_UNAVAILABLE) and uses the framework's own
HealthConnectManager; `Health.reset` (from DeviceIdentity, before every Application.onCreate, in a try of its own)
publishes a `LazyBinder` whose interface, `HealthService` (a Proxy: methods it lacks answer ERROR_UNSUPPORTED_OPERATION
through their callback or throw UnsupportedOperationException), is made at the first lookup, over a store of the
framework's RecordInternal objects (`Store`, copied through their parcels, so every record type), kept in
`<slot>.device/health.store` in running instances (read on first use, written by `apksim-health-store` after each change
and by `SlotDevice.flush`; tied to the framework build), seeds alone per test in test runs; seeds (`Seeds`, origin
`dev.apksim.health`, preset `week`, ids from their content) replace the last launch's, and one that does not load is exit
2. Insert, read (a filter takes an interval by its start; a write-only app must name itself as the origin; both as an
emulator does), update, delete, change tokens (log of 20,000; older is expired) and aggregates (`Aggregates`: every
AggregationType by reflection, sums split by overlap, session durations less DURATION_EXCLUDE_TYPES, at most 5000
groups; no priority lists) with the platform's permission checks (`HealthConnectMappings`: the type's permission
category); an open filter end the framework filled from the real clock is moved by SimClock's offset (`openEnd`).
Health permissions are runtime permissions (InstallState, `permission grant health.X`), and `ShadowSimPackageManager`
keeps the app's PackageInfo GRANTED flags for them in step with its grants, which AndroidX's getGrantedPermissions
reads. `HealthConnectTest` (20 tests, including four that require apksim), `apksim://health`
(`HealthActivity`, ci-smoke.sh, with the week preset's stability across clocks).
Only a ready store can queue a save. An empty `health add` does nothing, even before the first read. A failed
read clears partial records and blocks access until `Health.reset`, so neither seed reconciliation nor a later
write can replace the slot's file. A missing file or an incompatible version or framework still starts empty.
`scripts/health-store-check.py` checks these cases, including a short change log and a relaunch after read access
returns.

`camera [pattern|image PATH|off]` (`Cameras`, see "Camera": what the simulated cameras see; alone, their state: source,
open and streaming devices, frames, images, drops, outputs, then `manager: idLists N availabilityCallbacks N (registered N) announced N opens N open [...]`: what the app asked CameraManager, also logged as `[apksim] camera: ...` lines on stderr outside test runs).
The source and counts include the default engine's `android.hardware.Camera` clients. `ShadowSimLegacyCamera`
uses `FakeCamera`'s sensor thread and scene for surface previews, NV21 buffers and JPEG photos, posting at most
one pending preview callback on the looper of `open` (the main looper if the caller has none). Capturing stops
preview until the app restarts it. `ShadowSimCameraManager` tracks both APIs by id. A second legacy open fails,
and Camera2 can take over with a legacy error callback and no intervening availability announcement.
`CameraTest` checks buffers, capture, permissions and takeover. `CameraLeftOpenTest` leaves a preview running
and checks that the next test can open the same camera.

`camerawatch` (`CameraFeed`): this connection is told `camera open back|front` and `camera idle` and sends what the cameras see, `frame BASE64` (a
JPEG or PNG) and `end`. An error without `--camera fake`; ART has it too. `scripts/webcam.py` is one.

`mic [synthetic|file PATH|off]` (`Microphone`, media.md "Microphone": what the simulated microphone hears; alone, its
state). An error without `--mic`. In test runs too, until the next test's setup.
`micwatch` (`MicFeed`): this connection is told `mic recording` and `mic idle` and sends what the microphone hears, `pcm RATE BASE64`
and `end`. An error without `--mic`; ART has it too.

`touch down X Y [ID]` starts a contact (ID: the finger's pointer id, 0 to 31, 0 when left out). While held, `touch
second-down X Y [ID]` adds another finger in the same window (1 when left out; one at a time) and `touch second-up X Y [ID]`
lifts one, finger 0 too, while at least one other stays down: fingers lift in any order, and a lifted one's id can come back.
`touch move X Y [ID X Y]...` moves finger 0, and those named with it, in one event; `touch move id ID X Y [ID X Y]...` moves only
those named. The others stay where they are, and a move of a finger that is not down is left out (ART refuses the whole line,
and no finger moves). `second-down` and `second-up X Y ID [OTHER_ID X Y]...` also say where others that stay down are by then,
in the same event, as a device's does; one that names a finger that is not down is refused whole, and no finger moves. `touch up X Y ID` lifts the
last finger. `touch up X Y` ends the gesture whatever is down: the fingers lift with the highest id first, the lowest one
at X,Y. `touch cancel [X Y]` cancels all: with coordinates, finger 0 (if it is down) at X,Y on the default runtime and the others where they are; `touch cancel` alone leaves every finger where it is. On the default runtime a `down` while a touch is going on cancels that one first, and so
do `home` and `lock` (`Host.leaving`): its fingers' later events reach nothing, after `resume` too, and only a touch that began on the home
screen brings the app back. Every touch
is a TOOL_TYPE_FINGER, as on a device: Compose cancels a gesture whose tool type changes. Run
`scripts/second-touch-check.sh` to check the pointer IDs, action indices, coordinates and down times.
One out of sequence (a finger down twice, `second-up` of the only one, `up` with an ID while others are down) answers `ok`
without changing the gesture (on ART, `error: ...`). A wrong line (a coordinate that is not a finite number too) is an error and does nothing. Serve tabs take only `down|move|up|cancel X Y`.

`touchmode [on|off]` (`TouchMode`, issue 424): the display's touch mode as a device's window manager keeps it. A handheld's
windows start in touch mode (Robolectric's window session already did), a touch (`tap`, `drag`, `swipe`, `pinch`, the
window's clicks) enters it, and a navigation key (Tab, D-pad) or a typing key (`key`, `type`, the Mac keyboard: a hardware
keyboard's keys, as `adb shell input text`) leaves it, through ViewRootImpl's own `checkForLeavingTouchModeAndConsume`,
which Host's direct dispatch to the views bypassed; every window is told (`ensureTouchModeLocally`), and the window
session's answer for later windows set (not through IWindowManager.setInTouchMode, which Robolectric's stand-in drops). A
TV starts out of touch mode (`--device tv`, and a `device` switch to or from one); pasted text (`paste`, Cmd+V) keeps
touch mode, as text an IME commits does (FLAG_KEEP_TOUCH_MODE). `TouchMode.start` (each launch and test setup, once the Application is up) also clears
ViewRootImpl's `sCompatibilityDone`: the framework decides once per process, from its first window's app, whether focus is
always assigned (`sAlwaysAssignFocus`, targetSdk below 28), and in a warm launch that window was the standby's warm-up's,
so every warm launch gave the first text field focus at launch and whenever a window gained focus with none (a resume,
a recreation; Compose then scrolled to it), which a cold launch never showed. The command alone reports the mode, "focus
always assigned" when that flag is set, and per window `touch|keys`, the window focus and the focused view's class; in
test runs through `executeShellCommand("apksim touchmode")`. `-Dapksim.touchMode=false` leaves all of it as before
(launches cold).
`TouchModeTest`, `ci-smoke.sh` (the Linux image starts no standby unless asked, so the warm case is checked by hand: launch twice,
`restart apksim://composeapp/trips`, `touchmode` must show no `focus=`).
Test runs follow it too: a window's own switch (ViewRootImpl.ensureTouchMode: View.requestFocusFromTouch, Compose's
requestInputMode(Keyboard), a key or touch through its input stages) is the display's (`ShadowSimViewRootImpl`, which
calls `TouchMode.windowSwitched`; a device's ViewRootImpl tells the window manager, whose call Robolectric's stand-in
drops, so a dialog opened after the app left touch mode started in it again). Input a test injects reaches a root view
past ViewRootImpl's input stages (Robolectric's ShadowUiAutomation, behind UiAutomation.injectInputEvent, UiDevice and
Espresso's LocalUiController), so the roots switch first (`TouchMode.atWindow` from the DecorView's and
PopupWindow$PopupDecorView's dispatchTouchEvent/dispatchKeyEvent, and from `ShadowSimUiAutomation.injectInputEvent` for
any window, keys to `Host.keyTarget`'s). The roots switch in test runs only: a running instance's input has switched in
Host's own dispatch, and an app that calls its decor view's dispatchKeyEvent itself switches nothing, as on a device.
In a test run the roots cannot tell who calls them: a test that calls a decor view's dispatchKeyEvent or
dispatchTouchEvent itself switches the mode, and a key may be used up by that, where a device would do neither.
`Instrumentation.setInTouchMode` (and resetInTouchMode) tells the open windows as API 36 does (Robolectric's set only the answer for later windows). A window added but not laid out yet when the mode changes (a popup
shown, then a key at once) takes the new mode at its first traversal: `force` goes over WindowManagerGlobal's
ViewRootImpls, not the root views (whose AttachInfo, and so getViewRootImpl, comes only with that traversal), and sets
each one's `mAddedTouchMode`, which the first traversal applies. A test run's next test starts in the mode the last one
left (`TouchMode.start`; a device keeps it across tests and `am instrument` runs: checked on API 31 ATD and 36
emulators, which start a fresh boot in touch mode). `TouchModeInputTest` (9; all pass on both emulators, with one test
and one assertion gated to API 36: on API 31 setInTouchMode and a key reached only the focused window at once).
An arrow or Tab no view takes moves the focus (issue 1221), through ViewRootImpl's own `performFocusNavigation`, which the
direct dispatch also bypassed. Test runs do not move the focus yet. `scripts/focus-check.py` on `testapks/focus-fixture`.
`screenreader [on|off|status|next [heading]|previous [heading]|first|last|focus [N]|activate|longclick|action LABEL|scroll forward|backward|traversal [json]|log [N|clear]|outline on|off]` (`ScreenReader`,
issue 805): an opt-in screen reader for testing accessibility without a device. `on` makes AccessibilityManager report what it
does under TalkBack (`isEnabled`, `isTouchExplorationEnabled`, one enabled spoken-feedback service, state and touch-exploration
listeners called; Robolectric's `ShadowAccessibilityManager`), so apps and Compose publish their semantics as for a screen
reader; `off` reverses it (not while a test's UiAutomation keeps accessibility on). `next`/`previous`/`first`/`last` move one
focus through the topmost accessibility window's stops in tree order (a filled field says its label after its text, and a node's error is read) and reply `#index [l,t,r,b] "utterance"`; with `heading`, `next` and
`previous` stop at headings only; `focus N` goes to the traversal's Nth. `activate` performs ACTION_CLICK on the focus (a double
tap), `longclick` ACTION_LONG_CLICK, `action LABEL` one of the actions the app named (Compose's `customActions`, a labelled dismiss or expand; any case, spaces as one; not the labels of a click and a long click) and `scroll forward|backward`
scrolls the nearest thing around the focus that can go that way, or with none that scrolls the first on the screen that can (the focus stays; it may be gone). `traversal` lists every stop, with `json` as
`{"focus":N,"stops":[{id,bounds,label,says,unlabeled,heading,actions}]}` with each stop's `ui tree` id (a missing label shows as "Unlabeled", a wrong order as the sequence). An utterance reads
as TalkBack's: label (content description, else text, else a field's hint, else merged children), role, state, then "double tap
to activate". `log [N]` returns what was said and announced, each `#seq kind "text"` with kind focus, activate, longclick, action (`LABEL on ...`), announcement,
window (title change), toast or live (a live region changed: its event has no text, for a view as for a provider's node
(Compose's), so the node is read once the call that sent the event is over; a view group with no label of its own says its
views' labels, a provider's node only its own; a region hidden from accessibility says nothing, and one that says what it
said last is not logged again; `ui-inspect-check.py` on `apksim://own-nodes?bars=live`), also echoed to stderr as `[apksim] screen reader: ...`. `outline` (on by default) draws a blue rectangle over the focus
in a ViewOverlay of the window's root view, so it shows in `shot` (it does not follow later layout changes until focus moves or
`outline on` is called again). Which nodes are stops is TalkBack's own rule (`ScreenReaderTree`, issue 1359;
`AccessibilityNodeInfoUtils.shouldFocusNode` in github.com/google/talkback): one that is focusable, clickable, long-clickable or
marked as screen reader focusable, or an item of a list or scroller, when it says something itself or through children
that are none of these, or has no children; and any other node with a text or state that has no such one above it. So a
focusable, labelled child of a clickable card is a stop and not read with the card, a focusable row without a label is
read as its texts, and a scroller around them is none. Considered are visible nodes, not under noHideDescendants: the
views that are important for accessibility, as the system gives a service no others, and a provider's nodes, those it
marks important if it marks any (Compose, Flutter), else all (the links ExploreByTouchHelper makes of a text's spans, as
React Native does, say nothing about it). `scripts/screenreader-check.py` on `testapks/reader-fixture`.
No speech engine: utterances are text only. Simplified: no
TalkBack sort of siblings by position, no gestures, links navigation or reading controls, and a child that is off the screen does not count for the one
around it. Test runs (`adb shell apksim`) do not
route it yet. `ui-inspect-check.py` goes through `apksim://reader` with it (`ReaderActivity`).
`battery [LEVEL] [ac|usb|wireless|unplugged] [saver on|off]` (`Battery`): sets what is given and answers with the whole,
`battery: 9%, unplugged, saver off`. The sticky ACTION_BATTERY_CHANGED, BatteryManager and `isPowerSaveMode` follow, and
a checkpoint keeps it for a replay (`Battery.state`), and the app gets the broadcasts a device sends with it: POWER_CONNECTED/DISCONNECTED and CHARGING/DISCHARGING with the charger, BATTERY_LOW at 15% unplugged, BATTERY_OKAY
at 20% again (AOSP's levels), POWER_SAVE_MODE_CHANGED. A charger turns battery saver off, and it does not go on while on one, as on a device.
Full and unplugged at launch and at each test's setup; `restart` keeps it. ART (`ArtBattery`) starts full on mains, tells only
registered receivers of the broadcasts, and keeps the state from test to test. Not done: the drawn status bar's icon stays full, jobs with a charging or
battery-not-low constraint do not wait for it (`jobs run ID`), battery saver changes nothing else, `dumpsys battery`.
`thermal [none|light|moderate|severe|critical|emergency|shutdown]` (`Thermal`, issue 149): PowerManager's thermal status,
NONE at launch; `addThermalStatusListener(Executor, listener)` registers (Robolectric's shadow covered only the one-argument
overload, and the real one threw "Thermal status listener failed to set"), is called at once with the status and again on
each `thermal` change, and `getCurrentThermalStatus` agrees (`apksim://system-sources` has a "thermal" line). `getThermalHeadroomThresholds` gives the
API 37 emulator's values, and `getThermalHeadroom` the threshold of the current status (0.9 with none), so the two agree.
ART's SystemSensorManager shares the first handler looper across each listener's registrations.
An on-change sensor captures its initial reading at registration. SensorControlsTest covers
the listener limit and handle lookup. ShortcutTest checks in-memory pins, dynamic removal,
disabled shortcuts and launcher success callbacks.
ART keeps Thermal per VM and forwards the command to declared processes. It queues changes
under a lock, then submits callbacks outside it so inline executors can reenter. ThermalTest
and ServiceAnswersTest exercise both engines through UiAutomation. ART's Ime and Keyboards
expose the active layout in the shortcut map and identify the input method by component.
`sensor [list|accel X Y Z|gyro X Y Z|tilt PITCH ROLL|shake [MS]|light LUX|proximity near|far|CM|pressure HPA|humidity PCT|temperature C|steps N|+N|heart-rate BPM|off|worn yes|no|reset|NAME off|on]`
and `--sensor NAME=VALUE` (repeatable; `accel=0:9.8:0`, `tilt=-45:0`; `-Dapksim.sensors`, kept by warm launches) (`Sensors`): SensorManager's sensors, which
Robolectric's ShadowSensorManager has none of (an app coroutine awaiting a first sensor value hung silently: issue 96's
class). A device has what an API 36 emulator lists (`dumpsys sensorservice`: names, types, ranges and resolutions as it
gives them; accelerometer, gyroscope, magnetometer, hardware and software orientation, light, proximity, pressure,
humidity, ambient temperature, the three uncalibrated ones, gravity, linear acceleration, the rotation vectors), plus a
step counter and detector (a phone has them, the emulator does not) and, on a watch, heart rate and off-body (`worn` below); a TV has none, a
desktop no proximity, temperature, humidity, pressure or step sensors; the matching `android.hardware.sensor.*`
features follow (`SystemFeatures`, re-applied by `device` and `sensor NAME off`). `ShadowSimSensorManager` replaces
Robolectric's: each (listener, sensor) registration is a delayed message on its Handler's looper (the main looper
without one), re-posted after each event at the rate asked (SENSOR_DELAY_* or microseconds, clamped to the sensor's
minimum and maximum delay); a continuous sensor delivers at registration, then each period, with
`SystemClock.elapsedRealtimeNanos` timestamps; an on-change one (light, proximity, humidity, temperature, step counter,
heart rate) delivers its value at registration and on each change, none when the value is unchanged; the step detector
fires once per step added. A second registration of a listener for the same sensor returns false and keeps the first,
as the emulator does (SensorsTest checks that and the rest on both). No thread and nothing while nothing is
registered, and the clock is never moved. Values are one pose: gravity in the device's frame, at rest from the display
rotation (portrait upright 0 9.81 0; `rotate right`, ROTATION_90, gives 9.81 0 0), or set by `accel` and `tilt`
(`tilt 0 0` is flat: 0 0 9.81); the magnetometer is the emulator's field (47.75 uT horizontal, 9.88 vertical) in that
frame, and orientation and the rotation vectors come from both through SensorManager's own getRotationMatrix, so the
sensors agree (upright: rotation vector 0.71 0 0 0.71; the emulator 0.68 0 0 0.74 at its slight tilt); `gyro` sets a
rotation rate that stays; `shake` adds a decaying 8 Hz burst to the accelerometer and linear acceleration. Defaults are
the emulator's: light 0, proximity 1 (far, its range), pressure 1013.25, humidity 0, temperature 20 (the emulator
reports -1e28). A sensor that needs a permission (heart rate: BODY_SENSORS; step sensors: ACTIVITY_RECOGNITION,
which binds only apps targeting 29 and up) returns false from registerListener without it, as the sensor service
refuses. `sensor NAME off` makes getDefaultSensor return null and stops that sensor's events. A value for a sensor the kind of device never has (a heart rate on a phone) answers `error: this device has no heart-rate sensor`, as does its `on` and `off`, and is not kept (`--sensor` logs it); one for a sensor that is off is kept and says `(the sensor is off)`. Test runs: `reset()` at
each setup, `executeShellCommand("apksim sensor ...")` as `thermal`; events follow the handler looper's clock, which in
a default test run is simulated, so a test that does not move it sees each registration's first event only, and a continuous sensor there also delivers one event per period of real time at most, any of them up to a quarter of a period early (for jitter: without that, 16 of a 50 Hz listener's 50 events a second were dropped on an idle Mac, and a busy CI machine's fell under what `SensorsTest` asks); the next is still due a period after the early one was, so the rate over time stays one per period (Robolectric's unpaused Choreographer moves the clock 15 ms a frame, so a main-looper listener updating a view per event made each frame bring the next event due inside one `idle()` and the first Espresso check hung: `SensorsTest.zz_...`); waiting on
the main thread with a `CountDownLatch` (clock following real time) or `idleFor` delivers them, and
`ShadowLooper.runToEndOfTasks` never returns while a continuous listener is registered. A device switch (and `NAME off`) drops the registrations of sensors the device no longer has; one `Sensor` object per sensor lives as long as the device, so `on` restores it. `heart-rate off` clears the reading (the sensor stays). `worn no` takes a watch off the wrist (it is worn at launch): `TYPE_LOW_LATENCY_OFFBODY_DETECT`, a wake-up on-change sensor that needs no permission, reports 0, and 1 again with `worn yes`; meanwhile a heart rate listener gets one event of 0 with `SENSOR_STATUS_NO_CONTACT` (a negative accuracy is only in the event: the event queue calls no `onAccuracyChanged` for it) and Health Services has no reading, and one set meanwhile is heard once the watch is worn. Worn again with no reading, that listener hears nothing until `heart-rate N`. Steps still count, the watch does not lock itself, and the 0 is a guess: none of it was compared with a watch. `sensor off-body off` takes the sensor away. Under `--snapshot` a continuous sensor delivers its first event only. A sensor's tick is not work that changes the screen: `Host.dueMessage` skips it (before, `settle` never settled while a listener was registered, naming `Sensors$Reg`), and Host's idle sleep is cut to the next tick of a listener on another looper (`nextOtherLooperMs`; a GAME listener on a HandlerThread got ~32 events a second, now 50). Each registration posts on a Handler of its own on the app's looper (an app clearing its handler's messages does not end the stream), tells `onAccuracyChanged(HIGH)` once before its first event as the event queue does, and gives strictly rising timestamps. Sensors that need a permission are hidden from `getDefaultSensor`/`getSensorList` without it (ACTIVITY_RECOGNITION only for apps targeting 29+; heart rate BODY_SENSORS, or on an app targeting 36+ also `android.permission.health.READ_HEART_RATE`: from memory, not checked on a device: the emulator has neither sensor), and an app targeting 31+ without HIGH_SAMPLING_RATE_SENSORS gets the emulator's SecurityException for FASTEST. The `Sensor` objects live for the process (an app static from an earlier test still registers); a negative rate returns false and `flush` true for any registered listener. Robolectric's own test hooks (`shadowOf(sm).sendSensorEventToListeners`, `addSensor`, `getListeners`, `setForceListenersToFail`) do not see these registrations. The control channel's `sensor` is also allowed from a serve tab, values only
(`Session.check`). Not done: Device > Shake in the Mac menu, a tilt panel, `SensorDirectChannel`, trigger sensors
(`requestTriggerSensor` returns false), batching, dynamic sensors, data injection, the emulator's two debug sensors, the
flight recorder (only the commands are kept). The test app's `apksim://edittext` (`EditTextActivity`, a focused View EditText: `settle` must answer despite the caret blink, issue 479; `ci-smoke.sh`, whose instance runs with `-Dapksim.caretBlink=true`, as a headless caret is otherwise steady and there is no blink) and `apksim://idle-zoo?on=a,b,c` (`IdleZooActivity`, plain Views, one switch and button per source: `ticker` 16 ms and `slowticker` 500 ms reposting Runnables, `caret`, `scroller` (OverScroller through computeScroll, 1000 ms), `animator` (INFINITE ValueAnimator), `viewanim` (300 ms AlphaAnimation), `sensor` (GAME accelerometer listener), `overlay` (0x0 window), `popup`, `worker` (thread posting a no-op every 50 ms), `progress` (indeterminate ProgressBar: turns for as long as it is shown, see `ShadowUiThreadVectorAnimations`); each label says what a device user would call it, "expect idle|busy|busy then idle within N ms", and its counter shows only after Refresh, so nothing changes the screen by itself; `IdleZooTest` is the Espresso side, run on both clocks, busy sources with `-e idleZooBusy true`) and `apksim://sensors[?rate=fastest|game|ui|normal]`
(`SensorsActivity`) lists every sensor with its range, event count and last values; `SensorsTest` (23 tests, 8 need the
`sensor` command; 15 run on the emulator) passes on apksim and on the API 36 emulator, and `ci-smoke.sh` drives the screen (the first event,
gravity per rotation, light and proximity changes, flat, `sensor light off`).
`compat [all]` (`CompatTable`, `CompatShadows`, `runtime/src/main/resources/dev/apksim/compat-table.tsv`): platform compat
changes follow the app's targetSdk. Robolectric's `ShadowCompatibility.isChangeEnabled(long)` answered false for
78294732, compared the target for two ids and otherwise called the real `Compatibility`, whose default delegate says
true: an app targeting 28 got every target-gated behaviour of the latest SDK. The table (393 changes, sorted so a
regeneration diffs cleanly; per-package overrides ignored) combines the 344 framework ids from Android 17's
`*_compat_config.xml` files inside the framework jar with the 49 extra mainline/system ids from an API 36 emulator's
`dumpsys platform_compat`. To regenerate from scratch against a device or saved dump, run
`scripts/gen-compat-table.py [-s SERIAL] [--from FILE] --jar JAR` (overlays the jar's XML onto the dump); to update
the committed `-o` table in place from a new framework jar, run `scripts/gen-compat-table.py --merge-jar JAR` (each
maps `enableSinceTargetSdk` as is, `enableAfterTargetSdk` + 1, and `disabled`/`loggingOnly` flags). Each row gives
its enableSinceTargetSdk or `disabled`; `ShadowSimCompatibility` answers disabled → false, since N →
min(targetSdk, 37) >= N (as a device's `CompatChange.isEnabled` clamps to the platform's SDK, so 38- and 10000-gated
changes are off for every app, one targeting 38 too), and an id the table lacks as before. 78294732 stays off
(Robolectric's activity controller delivers results itself). The target is the manifest's `uses-sdk` (else
minSdkVersion, else 1), set by `AppInfo.load` per launch (`CompatTable.configure`: a standby boots before the APK is
known, so nothing is kept; with no target known the old answers stand). `CompatChanges.isChangeEnabled(long, pkg, user)`
and `(long, uid)` asked Robolectric's platform_compat stand-in, which said false to everything; they answer for the app's
own package or uid from the same table, for another installed package by its own targetSdk, and for one that is not
installed by the change's default (on unless disabled), as a device does; with the table off, false as before. The lookup is a binary search and an array
increment: no allocation. `compat` lists the changes this process asked about, "NAME (id): on x3, off x1 [since N]",
ids the table lacks as "(not in table)"; `compat all` adds the table's size and the target in use. It works in test runs
too (`executeShellCommand("apksim compat")`; counts restart each test), to see which gates a target-N app hits.
`-Dapksim.compatTable=false` restores the old answers for A/B runs. `scripts/check-compat-table.sh` (CI,
`CompatTableCheck`) checks the logic, verifies that every `compat-change` in the framework jar's `*_compat_config.xml`
is present in `compat-table.tsv` with the same target gate/disabled flag, and confirms a lookup allocates nothing;
`CompatChangeTest` (test app, target 36: a 36-gated change on, a 37-gated one and a disabled one off) passes on the
API 36 emulator and here. The table is parsed in the standby's warm-up (`CompatTable.preload`), not on a launch's main
thread.
`keyboard soft on|off` / `keyboard show|hide` (`SoftKeyboard`): as in the iOS Simulator a hardware keyboard counts as
connected, so no soft keyboard by default; with it on (Device > Software Keyboard Cmd+K, `--soft-keyboard`) a focused
text field raises a drawn keyboard and the app gets real IME insets (imePadding/adjustResize), Back closes it first.
An explicit `keyboard show` holds only until the keyboard is up: the app's own hide, through either API, then takes it down
for good (`scripts/check-soft-keyboard.py`, testapks/keyboard-fixture).
While the keyboard is up the manager's visibility and the window's requested IME type are both set, however it was raised or
brought back, so clearing either one dismisses it (issue 1269). The editor losing the focus does not, as on an Android 17 emulator
(`clearFocus()`, or the focus on a label): an app that wants it gone asks, as React Native does on blur. A window that
hides it and opens another in the same click does not get it back on return. A forced show works without an editor. Between
two activities a turn can find no window laid out: `SoftKeyboard.holds` keeps the owner until there is one, or the new activity took over
the manager's request and kept the keyboard (seen in CI and under `taskpolicy -b`). It also holds for an owner that sets
`FLAG_ALT_FOCUSABLE_IM` with the keyboard up: on an Android 17 emulator it stays, the first Back hides it and the next one is
the activity's. `dismiss` falls back to the owner, so a held keyboard can always be put away. Not done: a hide through one API and a show through the other between two ticks count as a hide whichever came last, and
Robolectric's `hideSoftInputFromWindow` ignores the token, so a window underneath can hide the keyboard of the one in front.
If a transparent editor opens while the keyboard is up, `SoftKeyboard.tick` removes the IME source from
the previous window and installs it on the new one. Tick, show and hide use the same focusable window search as
keys, skipping `FLAG_ALT_FOCUSABLE_IM` too. A plain confirmation alert takes keys but leaves the keyboard
with the editor below it. When another window takes focus while it has the keyboard, it keeps a flag (`SoftKeyboard.hadKeyboard`, weak keys). A focused window with no editor that did not ask for the keyboard loses it, as a device does; `keyboard show` on such a window still raises it. When the window that had the keyboard has gone (a dialog closed), the window it returns to gets the keyboard back only if it asked for it or had the flag, so a keyboard the user hid before the dialog opened stays down. A rotation that recreates the owner's activity keeps the keyboard as the same window (`SoftKeyboard.recreatedOwner`: the old instance is flagged as changing configurations; `scripts/agent-controls-check.py` proves it). `dismiss` (Back, `keyboard hide`) clears the flag for its window. A resize updates both the IME frame and the keyboard drawn by the Mac window. On `apksim://dialogs?ime=1`, open the editor and check its visible frame, then press Back
to hide the keyboard and again to close the editor. The visible frame underneath should return to its previous height.
Changing bars replaces the insets state, so the keyboard puts back its IME source. `SystemBars.notifyWindows` gives the
resize the display frame Robolectric kept separately, or the bottom would be zero less the insets. `agent-controls-check.py`
checks both ways of showing and hiding it, that a field losing focus keeps it, the return from another activity and the change to buttons. In a window it clicks Back there.
`rotary N [COUNT [INTERVAL_MS]]` (the crown, `SOURCE_ROTARY_ENCODER`/`AXIS_SCROLL`; the wheel sends it on a watch device).
Each repeat is a separate event at display centre, at least 20 ms apart by default. The window's own input waits behind the
turns, so a command whose turns take over two minutes is refused.
On a watch, `ShadowSimInputManagerGlobal` lists the encoder with an `AXIS_SCROLL` range. `Host.dispatchWheel`
sets both the event ID and Robolectric's separate device reference. `apksim://rotary` checks both directions
and the framework scroll factors across device switches in `ci-smoke.sh`.
`whs [distance METRES|calories KCAL|floors N|heart-rate off-body|unavailable|auto|gps unavailable|no-gnss|acquiring|tethered|auto|asleep|awake|fall|
auto-pause|auto-resume|end REASON|other-app NAME|off|
speed M/S|off|cadence N|off|elevation METRES|off|vo2max N|off|
lacks WORD...|nothing]`
(a watch's Health Services, health-services.md: the exercise in progress, an amount covered or burned now, why a sensor has
no reading, what the wearer does, or what
the watch or another app does to the exercise, or what the watch lacks). `ambient [on [burnin] [lowbit]|off]` (Wear OS
ambient mode through `com.google.android.wearable.compat.WearableActivityController`, apksim's stand-in for the watch's shared
library, which androidx.wear.ambient finds; never entered unless asked). `burnin` and `lowbit` are what the display asks of an
ambient screen (`EXTRA_BURN_IN_PROTECTION`, `EXTRA_LOWBIT_AMBIENT`, `ConfigurationDetails`; Wear Compose's
`isBurnInProtectionRequired` and `isLowBitAmbientSupported`): told once, as a screen enters, so changing them needs `ambient
off` first (an activity paused through that leaves ambient and enters again as it resumes). `wear-check.sh` drives both
ways of asking on `testapks/wearapp`. apksim itself neither shifts the pixels nor drops colours. On watches, Wear Compose's
`rememberAmbientModeManager()` obtains `AmbientManager` through `com.google.wear.Sdk` (`getWearManager`, `hasApiFeature`
and `isApiVersionAtLeast` returning false, `VERSION_CODES.lookup` returning null and each of its constants a version the watch has not, `VERSION.WEAR_SDK_INT`/`RELEASE` 0,
`VERSION.isIncrementalRelease()` false). Its activity controller delegates to the shared library, including resume,
pause, destroy and the minute update (`SimRunner.resetState` resets `WearableActivityController` between instrumentation
tests). A watch face's controller (`makeWatchFaceOptions`) works the same way. Only these two are implemented (not `Controller.setAmbientSupportLevel`/`getAmbientSupportLevel`/
`isAmbientSupportEnabled`/`isAutoResumeEnabled`, `AmbientTransitionListener` transition types
or other Wear SDK managers but `ComplicationsManager`, wear-complications.md). Transitions are immediate (`onEnterAmbient(..., true)`). The runtime jar precedes APK classes and `ClassCache.keyPart`
already covers the SDK classes outside `dev/apksim`. `--device watch|watch-small|watch-large`: round
(qualifier `round`), UI_MODE_TYPE_WATCH, `android.hardware.type.watch`, no bars; `FrameStream.roundMask` clears the corners of
streamed frames and default `shot` / first-frame `--shot` captures (unless `shot --raw`). Not done: a round mask in the Mac window.
`tile [status|list|show COMPONENT [large|small|tile]|refresh|add COMPONENT|remove [COMPONENT]]` (`WearTiles`): a Wear OS tile or Wear widget of the app's, bound and drawn as a watch does; see wear-tiles.md. `show` takes a
component as `--activity` does, for a widget also its container, and answers at once; `tile` then says `loading`, `shown requests=N renders=N` or `error: WHY`.
`launcher [status|face|apps|notifications|tiles|faces|list|open WHAT]` (`WearHome`, on a watch started with `--launcher`): the watch face, the list of apps, the notifications, the tiles or the choice of watch faces, in front of the
stopped app; `launcher` answers `app` or one of them. `launcher list` numbers the apps in that list, and `launcher open N|COMPONENT|LABEL` starts one as a tap on it does.
See wear-home.md. On a phone with `--launcher` (`PhoneHome`) it is `launcher [status|home|apps|list|info|open WHAT|shortcut ID]`: the home screen with its icons,
the list of apps, both as JSON (`info`), and starting one of the app's shortcuts. See phone-home.md.
`widget [status|info|list|show|add PROVIDER [WxH] [X,Y]|resize ID WxH|move ID X,Y|update [ID]|configure ID|remove ID|pin accept|reject]` (`WidgetScreen`, on both
engines): the app's home screen widgets, on a home screen that draws them; see app-widgets.md. PROVIDER is as `--activity`'s component, `add` answers the widget's id, and
`info` is JSON.
`watch [step-goal N]` (`dev.apksim.wear.WatchState`): on a watch, whether it is worn, the heart rate, the steps of the
step goal, and ambient or interactive. `sensor` and `ambient` set those; the step goal, which nothing else has, is set here
(10000 at launch and in each test). `WatchState` is for what the system draws from them, a watch face or a complication; the
clock of `--launcher` shows the time and date only, and nothing uses its `onChange`, which tells of a change, so far.
`watch weather [[hour 1-23|day 0-6] [CONDITION] [night CONDITION] [temp C] [high C] [low C] [precip PCT] [uv N] | unit c|f | on | off | reset]`
(`dev.apksim.wear.Weather`): the weather a watch gives its watch faces, now or in so many hours or days; see wear-weather.md.
`night`, `high` and `low` are a day's (`day 0` is today). Degrees are Celsius whatever `unit` the watch shows. Conditions are
the Watch Face Format's, such as `partly-cloudy`; a wrong one is answered with the list. Alone it says what is set. An error on another device.
`complication [status|list|show COMPONENT [TYPE]|refresh|tap|remove]` (`WearComplications`): a complication of the app's, asked for its data as a
watch face's slot asks; see wear-complications.md. `show` answers at once too; `complication` then says `loading`, `error: WHY` or
`shown requests=N answers=N` and the data in words: `text="..." title="..." description="..." value=N min=N max=N target=N icon small-image large-image tap`.
`watchface [status|list|show COMPONENT|FACE.apk|set SLOT [SOURCE [TYPE]]|style [SETTING=OPTION]|remove]` (`WearWatchFaces`): a watch face of the app's, drawn as a
watch does; see wear-watch-faces.md. `show` answers at once; `watchface` then says `loading`, `error: WHY`, or `shown` and each slot with where it is, the
types it takes and what `complication` says of its source. SOURCE is one of the app's or `battery`, `date`, `time`, `day-of-week`, `day-and-date`, `world-clock`, `notifications`, `steps`, `heart-rate`. `set SLOT` alone empties the slot. `show FACE.apk`, a face in the Watch Face Format, needs a runtime for those as the app, or as a package that a plugin adds (wear-watch-faces.md). `style` alone lists the settings, the chosen option starred. With `--launcher`, `show` picks the face for the watch itself (wear-home.md).
`car [status|info|list|show [SERVICE]|back|finish]` (`CarScreen`): the app's car screens (`androidx.car.app`), by a host of apksim's own; see car-apps.md.
`show` answers at once, `car` then says `starting`, the template on the screen or `error: WHY`, and `info` is JSON.
`xr [info|space home|full|view [YAW] [PITCH] [DISTANCE]|focus PANEL|none|guides on|off|passthrough 0-1|head X Y Z [YAW] [PITCH]|move PANEL X Y Z|resize PANEL W H|anchors [clear]|reset]`
(`xr.XrScene`): a headset's spaces, panels and room, on `--device xr` alone; see xr.md.
`glasses [info|connect|disconnect|nodes|shot FILE.png|tap|swipe forward|backward|up|down|key up|down|left|right|center|back|camera|battery LEVEL [charging]|active on|off|visuals on|off|audio on|off]`
(`Glasses`): AI glasses connected to the phone (`--glasses`, or `glasses connect`), or the only screen (`--device glasses`); see glasses.md.
`bars [status on|off|toggle] [nav gesture|buttons|off|toggle]` (`SystemBars`; `buttons`: three-button navigation, a
48 dp bar as a Pixel's, which Robolectric's THREE_BUTTON_NAVIGATION would make 56 dp on any display taller than 600 dp,
so apksim gives SystemUi a behaviour of its own (a proxy: bottom, or the side of a phone turned sideways), and
Settings.Secure navigation_mode 0, 2 with gestures; `SystemBarsTest.threeButtonNavigationIsA48dpBar`; Device > Status Bar / Navigation Bar,
`--status-bar on|off`, `--nav-bar gesture|buttons|off`): which system bars the device has, overriding the `--device` preset
(phone, foldable, tablet: both; desktop, TV: neither) and kept across `device` switches. A bar that is off is not drawn
and gets no inset (Robolectric's `SystemUi` behaviour NO_STATUS_BAR / NO_NAVIGATION_BAR), as on a device without it;
`bars` alone says what the app sees ("status on (hidden by the app), nav gesture (shown)"). The app hiding the bars needs
no hook of ours: `WindowInsetsController.hide` reaches Robolectric's window session as the window's requested visible
types, which sets the bar invisible in `SystemUi` (inset 0), and ViewRootImpl's compatibility code turns the legacy
`SYSTEM_UI_FLAG_FULLSCREEN`/`HIDE_NAVIGATION`/`IMMERSIVE*` flags and `FLAG_FULLSCREEN` into the same hide;
`SystemBars.drawn` reads that visibility every 50 ms and draws only the bars that show. A swipe in from a hidden bar's
edge (from within 24 dp, moving 24 dp inward; `Host.dispatchTouch`, the app still gets the touch) shows them as the
system does for the window's behaviour: BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE (legacy IMMERSIVE_STICKY) draws them over
the app for 2.25 s with the insets unchanged, anything else calls the window's `show` (a device's `IWindow.showInsets`),
and the deprecated show-by-touch behaviour (legacy flags without IMMERSIVE) shows them on any touch. Test runs keep
Robolectric's no bars unless `--status-bar`/`--nav-bar` ask for them, reset at each test's setup; a test's
`executeShellCommand("apksim bars ...")` changes them for that test (`SystemBarsTest`). Behind three buttons an app that
draws from edge to edge gets Android's contrast scrim, unless it turned `setNavigationBarContrastEnforced` off, and with
gestures none: SystemUI marks the gesture bar's insets FLAG_SUPPRESS_SCRIM (`config_navBarNeedsScrim`, off in the gesture
overlay) and DecorView draws none then; Robolectric's insets lack the flag, so `SystemBars.scrim` sets it on each window's
insets state (`scripts/navbar-check.py`, its colours an API 36 emulator's). The test app's
`apksim://systembars` screen shows its insets ("bars: status=48 nav=48") and has buttons that hide the bars each way.
The Android Keystore (`SimKeyStore`, provider "AndroidKeyStore": KeyStore including `KeyStore.Entry` methods
`getEntry`/`setEntry`/`entryInstanceOf` without entry passwords, AES/HMAC KeyGenerator, EC/RSA
KeyPairGenerator with KeyGenParameterSpec) is a test keystore: keys, their certificate chains and trusted certificates
persist in the app's data folder in the clear and no use restriction is enforced (`scripts/check-simkeystore.sh`,
`SimKeyStoreCheck`). Only a missing file starts a new store. A failed read or even one skipped entry leaves the
store read-only for this process. Readable aliases still work, but saving the cached subset would replace the
whole file. The plain JVM check covers failed reads, bad properties, damaged and unknown entries, deletion and
explicit saves, then writes and reloads a healthy legacy store.
A generated pair's certificate is a stand-in with only its public key. Its keys are ordinary
JDK keys, so its second provider, "AndroidKeyStoreBCWorkaround" (`KeyStoreCiphers`: the ciphers, MACs and signatures that work on the store's
keys, which some libraries name in `Cipher.getInstance`), passes each to the first of the other providers that takes the key
(Bouncy Castle's AES takes a key that does not call itself AES, the JDK's does not). It serves only who names it: a request that names no provider
(but see `KeyStoreCiphers` for one asked about itself before it has a key) tries the others anyway, and once went round through this one to a StackOverflowError with a key they all refuse. Without it Flutter's secure storage plugin threw
NoSuchProviderException at its first read, and an app waiting for it showed a spinner for good
(`KeyStoreTest.keystoreKeysWorkWithTheWorkaroundProvidersCiphers`, `aKeyNoCipherTakesIsRefusedAndAKeyOneTakesWorks`).
On Windows, ART's `GuestSecurity` leaves SunMSCAPI ciphers out of this provider. Its exact `RSA/ECB/PKCS1Padding`
registration would win over SunJCE's `RSA` and refuse the store's Java private key when unwrapping. The first test
above checks both PKCS#1 and OAEP with the named provider.
`record` without a Mac window (headless, Linux) writes H.264 to a name ending in `.mp4` (`Mp4Recorder`, 30 fps), as a
device's `screenrecord` does and tools check, and Motion-JPEG `.avi` to any other, or without an encoder (`MjpegRecorder`, Android's JPEG encoder); with a window `.mov` H.264, or `.avi` if the file name says so. Configuration changes recreate activities as on a device (state not in
`rememberSaveable`/`onSaveInstanceState` resets). A command that throws answers `error: ...` instead of ending the app.
Every answer is one line (`Control.oneLine`: line breaks become `; `), as every client reads one line per command.
`checked COMMAND` answers `ok ANSWER` or `failed ANSWER`: the same answer after a word that says how it went, so a client
need not know the wordings (the JVM client's `run`). It is a word in front of each command and not a mode of the
connection, so `ctl.py` can send it, and an apksim without it says so (`unknown command: checked`), as does `adb shell apksim checked ...`. `Control.serve` takes
it off, so the log, the flight recorder and the write lease see the plain command. Where a command finds that it
failed, it returns `Answers.failed("no window")` instead of `"no window"`: the text is what it was, as scripts match it,
and `checked` is told. The mark is on that string object and not on its text, so the app's own words (`clipboard`, a
`sysfs` file) are never taken for a failure, nor is a command whose inner step failed (`rotate` stops a recording there
may not be); a command that puts a marked answer into a longer one marks that. A command that throws has failed too, and
one answered later calls `Pending.fail` (`settle`, `wait until`). Input has succeeded once queued, and a status such as
`none` or `already home` is no failure. `scripts/check-control-failures.py` (CI quick check) reads the source for an
`error: ` or `usage: ` answer that is not marked; a failure worded another way it cannot see, so word a new one like that.
`client-check.sh` tries the older wordings (`not found: `, `no activity in `...) on a running app.
`info` (`DeviceControls`) is the device and what is on it for a program, KEY=VALUE words: `width=822 height=1782 density=2.0 rotation=0 round=false
night=false fontScale=1.0 locales=en-US api=37 package=PKG activity=CLASS|none behind=none|home|lock kind=phone name=phone`; new keys go before
`name`, which comes last as it may have spaces (`ApksimInfo` in the client skips keys it does not know). The client's `shell()` is
`tabshell full BASE64` with each argument quoted, so it is the adb device's shell without `--adb`. The answer, `ok STATUS BASE64`, ends in
` truncated` when the command printed more than the 256 KB it has (`TabShell.answer`), which the client's result and a tab's `a` message pass on.
`logwatch` (`LogWatch`; the client's `ApksimLaunch.log`): the connection becomes the app's log, `LEVEL NANOS TID TAG<tab>MESSAGE` a line, with `\\`, `\t`,
`\n` and `\r` escaped. It reads the ring `adb logcat` reads (`AdbLog`), which nothing keeps until the first watcher, `logcat` or `--adb` asks, so it
costs nothing unused. The client connects as the control port is announced, normally before the app's Application is made, so it has the start too, but nothing
holds the app back for it; a later watcher gets what is kept. The app never waits for a watcher: one 20,000 lines behind misses the oldest, and a line
`W NANOS 0 apksim<tab>N lines of the app's log missed...` stands for them. What replaces `ShadowLog.stream` goes through `AdbLog.showOn`, or the log has a hole. A halt waits up to 200 ms for the last lines, which are the crash.
A sub-command nobody knows is a `usage: ` answer in `permission`, `notifications`, `keyboard`, `biometrics`, `jobs`,
`memory`, `logcat` and `debug layout`, which took it for a status question or for their default, and `location` refuses
a point outside -90 to 90 and -180 to 180.
`nodes tree [all]` (every accessibility node with depth, class, id and flags, records split by U+001E: what `scripts/crawl.py`
hashes and taps). `F` means input focus and `S` selected. The crawler ignores both for its return signature.
`ui-tree mcp [SELECTOR]` returns JSON [activity, width, height, records] directly from the same walk, without
truncation checks. A record has depth, role, resource id or Compose test tag, flags, bounds, text, description, hint,
UI id and, for a match, the selector result. Password text stays empty. `clear-text [UI_ID]` writes through
ACTION_SET_TEXT only on the unique visible, enabled, focused editor and checks its id if supplied.
The host View must own keyboard focus in the window receiving keys before any edit, including a helper edit.
`replace64 BASE64 [UI_ID]` validates UTF-8 before clearing, then dispatches characters and Enter for LF.
Host keeps its events behind a single queue marker. Before each it checks the focused editor's host View
and virtual id and the key window's focus. A change drops only the remaining replacement and fails the
command. Success comes after the last dispatch. Both commands count as writes under a control lease.

*Views that say nothing until asked* (`LateTrees`; a WebView's page: webview.md, "The tree"): Flutter builds its semantics tree only while AccessibilityManager is enabled, so `nodes` had one empty view
until `screenreader on`. A command that reads the tree (`LateTrees.reads`) first looks for a shown view whose class, not the framework's, overrides
`getAccessibilityNodeProvider` (R8 renames FlutterView, not that) and answers null: accessibility is then enabled, without a service or touch
exploration, and the command is held at the head of the queue (`Host.heldQuery`), the loop turning, until the view's
provider has a first child, or 3 s, once for each class until one of its views has a tree (`apksim://own-nodes?bars=none`: an empty chart was waited for again after each
`recreate`). The 3 s are the class's, not the view's: an empty chart made and laid out again every 200 ms held the query, and all commands behind it, for good (`bars=churn`), as would one beside a full chart of its class if that ended the wait (`bars=mixed`).
`wait until` is not held: it asks at each check, as the screen it waits for may come after it (`bars=late`), its timeout runs meanwhile, and nothing counts as absent before the first tree. `wait-tree` does both. A view that throws as it is asked is not waited for: the query meets the exception itself and answers `error:` (`bars=broken`; thrown from the wait, it ended the app). `ui tree` and `at`, answered on the control thread, wait in `Inspect.serve`, and `uiautomator dump` in
`AdbShell`. *The side effect*: accessibility stays on to the end of the process, the app builds its tree with every frame and may behave as with a
service connected; stderr and `screenreader status` say so. Observers (recorder, bundles, `settle`) never enable it, nor a test run,
whose UiAutomation does. An accessibility event moves `ui rev`, whoever enabled accessibility, as such a tree changes without a frame, and with it ends what `ui-tree fast` kept (`bars=renamed`). Robolectric's
list of every event sent, which nothing empties, is kept in test runs only. `flutter-check.py` `semantics`; `ui-inspect-check.py`
holds that an app without a view that answers null is not told. *Not done*: `apksim replay --journey` finds no labels in a Flutter app's recording made before a query.
`nodes` gives each node `role="..."` (`Nodes.Node.role`: the role description Compose sets for a Tab or Switch, else the
class's simple name, so a Compose node without a role is `View`) and, when it has any, `actions="click,long-click,set-text,scroll"`
(from its accessibility actions; any scroll direction is `scroll`), after the attributes it had (none renamed: readers
that list the keys they know, as `mcp.py` did, add these two). Resource-name lookups (`Nodes`, `PageTree`, `ViewTree`,
`InspectTree`, `Host.spinners`, `ResourceHits`) guard ids with `Nodes.isResourceId` (package byte `0x01..0xfe` and
non-zero type byte) so dynamic non-resource view ids (`View.generateViewId()`, React Native Fabric view tags, `0`, `-1`,
small negative ints) do not reach `CppAssetManager2.FindEntry` and spam stderr with `Invalid ID 0x...`
(`scripts/check-resource-ids.sh`, `ui-inspect-check.py`).
Accessibility screen bounds (`Nodes`, `Selector`, `UiDump`, `A11yAudit`, `Journey`, `ScreenReader`, `ScreenReaderTree`,
`Autofill`, `InspectCompose`) read through `Nodes.boundsInScreen` (`Nodes.normalizeBounds`), which collapses inverted
rectangles (`left > right` or `top > bottom`, produced when `View.mapRectFromViewToWindowCoords` clamps a view scrolled
completely past an ancestor's edge) to `[0,0,0,0]`. `Nodes.Node.onScreen` (`Nodes.isBoundsOnScreen`, `Nodes.hostClip`)
treats empty bounds, bounds wholly outside the display, and virtual nodes outside their clipping ancestors (respecting
`clipChildren=false` wrappers and transforming explicit `clipBounds` via `View.mapRectFromViewToScreenCoords`) as
offscreen (`offscreen` in `nodes` and `ui find`, omitted from `visible=true`, `nodes tree`'s `v` flag, `a11y`,
`ScreenReader`, `Journey`, and `tap-text`; `Autofill` prefers on-screen matches and falls back to an off-screen direct
match when none is on screen, media.md). `UiDump` and `ShadowSimUiAutomation.ShadowSimInteractionClient`
(across `findAccessibilityNodeInfoByAccessibilityId`, `findAccessibilityNodeInfosByText`,
`findAccessibilityNodeInfosByViewId`, `findFocus`, and `focusSearch`) apply the inverted-bound collapse and
empty/off-display visibility check without `Nodes`'s virtual-host ancestor clip: `UiDump` omits invisible, WebView
`AccessibilityNodeInfo.offscreen`, empty, and off-display children, while `ShadowSimInteractionClient` marks empty or
off-display nodes invisible except for WebView nodes carrying `AccessibilityNodeInfo.offscreen` (kept visible so
UiAutomation can scroll them into view, webview.md) (`scripts/check-clipped-bounds.sh`,
`apksim://inspect?scrollClip=1`, `apksim://login?clipped=1`, and `apksim://login?belowFold=1` in `ui-inspect-check.py`,
`adb-check.py`, and
`UiAutomatorTest`).

On ART, `AccessNodes.screenBounds` collapses inverted bounds for inspection and `UiAutomation.snapshot`.
An exact edge contact keeps its empty rectangle. The snapshot marks empty and off-display nodes invisible
unless WebView set `AccessibilityNodeInfo.offscreen`. Direct searches by text or exact view ID still walk
these nodes (`UiAutomatorTest.clippedScrolledOutViewsAreInvisibleAndNeverInverted`, `WindowsTest`).
`nodes`, `ui find`, `tap-text` and `uiautomator dump` also check a virtual node against its host's
clipping ancestors. `AccessNodes.hostClip` maps explicit clips into window coordinates before intersecting
them and allows overflow through a non-clipping parent (`apksim://inspect?scrollClip=1`, `LooperTest`).

`ui find SELECTOR [limit=N]` (`Selector`, issue 836): the accessibility nodes of the windows `nodes` reads that meet every
`KEY=VALUE` word, as `{"count":N,"nodes":[...]}`, the first N (20) in `nodes` order, each with its `ui tree` id (as
`nodes tree ids`), `bounds`, `text`/`desc`/`hint`/`resId`/`testTag` when set, `role`, `actions`, `clickable`, `enabled`,
`field` and `offscreen` when scrolled away. Keys: `text` (whole, any case), `textContains`, `desc`, `resId` = `testTag`
(the resource id whole or after `:id/`, or the test tag), `role` (any case), `clickable`/`enabled`/`field`/`visible` `true|false`.
A word without `KEY=` continues the value before it (`text=Add trip`), since the line is split at spaces; an unknown key,
a key twice or an empty value is an `error:`. A Compose test tag reaches accessibility as a resource id only with
testTagsAsResourceId; otherwise Compose lists it as extra data (`androidx.compose.ui.semantics.testTag`) and fills it only
when asked with a non-null argument Bundle (`Node.testTag`). It answers in `Host`'s loop (no snapshot);
not in test runs, whose shell has no `ui` (`AdbShell.testRunControl`). `Selector.parse`/`find` are the one place selectors are read and matched: `mcp.py`'s `selector` sends `ui find`.
`ui-inspect-check.py` (tag with testTagsAsResourceId off, a view id), `ci-smoke.sh` (three same-label icons told apart
by tag, `role`/`actions` in `nodes`), `mcp-check.py` (selectors in `nodes`, `tap`, `type`; an ambiguous one refused).
`wait until SELECTOR [present|absent] [timeout=MS]` (`WaitUntil`, issue 837; also `adb shell apksim wait until ...`): waits in the
instance for a node that meets the `ui find` selector to be there (`present`, the default) or gone (`absent`: a dialog,
a loading label), up to 60000 ms (default 5000). Host's loop reads the reported windows' tree once per frame drawn (every 100 ms
when none is, as in the background), on the turn of that frame, so it answers in the frame that shows the condition, and
a spinner or an animation elsewhere does not hold it up as it does `settle`. Answers `ok MS` and the matches as `ui
find` gives them (`ok MS` alone for `absent`), or `error: timed out after MS:` and what was there last: `still there:
{...}` for `absent`, else `closest, K of N keys: {node}` (the first node meeting the most keys) or `none`, so a wrong key
is told from a slow app. A value is a selector key, so `text=VALUE` is `present` with that text. A final number belongs to the label (`text=Page 2`) unless it follows an explicit mode
(`text=Page 2 present 5000`). Append `present` to match a label ending in a literal `absent` or `present`.
A word like `x=value` starts another key and cannot continue a label. `visible=true` filters before the result limit.
Between frames the host sleeps until the next check or timeout and may still trim idle memory. A node
scrolled away counts as there by default (`ui find` lists it, `offscreen`). The default runtime uses `Nodes.walkMcp` for `ui-tree mcp`,
`wait until --mcp` and focused-editor checks, including untargeted clear. It intersects display and scroll
ancestors before testing for more than four pixels on both axes. The serialized tree keeps ancestors so
`parse_tree` can recover ownership. Ordinary selector and crawler walks keep their own visibility rules. A second `wait until` replaces the first (`error:
replaced`). Not in `--instrument` runs (no Host loop). `drive.py`/`ctl.py` sleep for `wait MS` only. `ci-smoke.sh`:
beside a spinning ProgressBar, a node after 1.5 s and a label going away (`apksim://faults?load=MS`), a timeout.
`ctl.py apps|container PKG|erase PKG` lists, locates and deletes app data (erase refuses while an instance holds it),
erase with each slot's `<slot>.device/` (its /sdcard and Settings values, `SlotDevice`).
Before probing any slot lock, erase checks the package syntax and exact directory entry under `cache/data`
(including case on a Mac) and refuses links along the path to the locks. `scripts/ctl-erase-check.py` (CI quick
check) uses temporary slots and holds a lock across processes in checkout, installed and `APKSIM_HOME` layouts.
`scripts/ctl.py list` / `ctl.py [@PID|@PORT|@APKNAME] CMD [ARGS] [';' CMD...]` finds running instances by themselves
(each writes `work/tmp/<pid>/control.port`, and `launch.info` with APK, device and launch owner); `--control auto` takes a free port.
`ctl.py` (for a chain of commands) and `drive.py` print the length instead of the text of `type`, `type64`, `replace64`, `autofill fill`,
`devpush` (not its package), `plugin` (not its ID), the last word (the extras) of `system deliver|result|bind|broadcast`, a `key` that types, `clipboard set` and `auth`: the instance's
own log line (`CommandLog`) hides the same ones. A `key` that types (`CommandLog.typingKey`: letters, digits, symbols, Space, the number pad,
Shift and Alt; the flight recorder's rule for a password field too) is `key (1 characters)`, its modifiers left out, since a password also comes a key at a
time: UiAutomation's `injectInputEvent` (Maestro's `inputText`) and `adb shell input keyevent` (issue 1129). A line a key tells the length, as `type` does.
Enter, Delete, Tab, Back, arrows and anything with `ctrl` or `meta` are shown as sent. The reply to a character no key is named by
(`key !`) does not repeat it, since the clients print replies. `scripts/control-echo-check.py` (CI quick check, a fake control socket)
keeps both clients to it, `scripts/check-control-auth.sh` the instance's line, `adb-check.py --log` a running instance's log;
`Host.sendChar` falls back to `InputConnection.commitText` (with UTF-16 surrogate pair
buffering and `ACTION_MULTIPLE` fallback) for non-ASCII characters: through the connection InputMethodManager has open to
the focused view (robolectric-overrides.md "The served view"), else (a dialog in a snapshot run, whose window has no focus)
through one made for it.
A view that answers a key later than it takes it needs more (`mayAnswerKeysLate`: it has a connection and does not call itself
a text editor, `onCheckIsTextEditor`; Flutter's engine asks Dart about each key and gives it to the text field when the answer
comes). A committed "é" overtook the "h" typed just before it ("héllo" became "éhllo"), so to such a view a run of `type` with any character
no key types goes through the connection whole, and a commit waits 100 ms after the last key (`key DEL`, then `type é`).
Pasted text always goes through the connection there, `paste`'s and Cmd+V's: the window posts a paste character by character, so its first letters may be out before one no
key types is in. The window's characters pass through the script queue one at a time (`Host.nextInput`), to wait as a script's do. `flutter-check.py` `text_pasted`, headless: `scripts/jdi/Paste.java`
answers `SimWindow.poll` as the window would; Cmd+V in a real window was not tried.
After Tab or Enter (an arrow or a tap too, in a view with its own `getAccessibilityNodeProvider`) every character waits those 100 ms while the focused view does not call itself a text editor (`focusUnsettled`): the key may
move the focus, the recorder asks the view what its field is, and on a busy Mac Flutter took 70 ms to say, so the first letter of a password was recorded (`text_recorded`).
A replay types each character at its recorded time, and commits a run whole as it was (`Replay.runHas`: characters less than 100 ms apart; `text_replayed`: "aébécé..." came out of order in 1 of 2 runs).
The other way round, a key that types nothing (an arrow, Home, a shortcut) waits those 100 ms after a character or Enter in a view that answers late (`textUnanswered`):
Dart moved the caret in the text it had, without the letter the engine was still asking about, and that text replaced the engine's. `type ab`, `key ENTER`, `key DPAD_UP` lost the
line break in 12 of 21 runs in a container with 0.7 to 1.5 CPUs, and CI once lost an "é". Keys that type do not wait for each other, and a tap right after letters lost none in 21 runs.
A key pressed in the Mac window does not wait (nobody types that fast, and a game's arrows after its letters may not).
*Not covered*: an app that takes longer than 100 ms to answer a key or to move the focus.
Who the control channel lets in (`Control.admit`, 2026-11-19): a connection whose first line is an HTTP request
line is closed unanswered, always: a page in the user's browser can POST to a loopback port, and the lines of its body
ran as commands (checked: `clipboard set` from a `curl` POST with an Origin header). `--control-token-file FILE`
(`-Dapksim.controlTokenFile`, warm launches too; a host app's option, not for serve, beam or mcp) makes every connection
send `auth TOKEN` first (FILE's content, 16+ characters, compared in constant time; answered `ok`; anything else gets one
`error:` line and is closed), streams included; a file that cannot be read stops the launch (exit 2; the launcher's
sandbox profile lets that one file be read wherever it is, but a warm launch's standby has its own profile, so a token
under ~/.config, ~/Documents or ~/Desktop needs a cold launch). The file's mode is the owner's to keep private, and
there is no limit on wrong tokens: use a long random one. Any first line shaped `METHOD TARGET HTTP/N` counts as HTTP. Without the option `auth X`
is answered `ok`, so a client may always send it. `scripts/drive.py` reads `APKSIM_CONTROL_TOKEN_FILE`; `ctl.py`,
`mcp.py` and serve do not send a token yet (they start instances without one). The JVM client (`client/`, docs/jvm-client.md) always makes one, and reads two launcher lines, `[apksim] control port N` (`--control auto`) and `[apksim] exit N: REASON`: keep their form, and that of `stream`'s JPEG frames, which `ApksimFrames` reads (`client-check.sh` fails otherwise). `scripts/check-control-auth.sh` (CI,
`ControlCheck`). The adb port has no such option.

The app's own locale (`LocaleManager.setApplicationLocales`, which AppCompat calls on API 33+) is the `locale` change for
the app's package only (`ShadowSimLocaleManager`): its configuration and activities change, posted on the main
looper, and an empty list returns to the device's locale (`--locale` at launch, else the last `locale` command). Setting
the locale already in effect does nothing. While the app has its own locale, a `locale` change moves only the device's (what
`LocaleManager.getSystemLocales` reports): the app keeps its own, and clearing it falls back to the device's
(`scripts/check-live-locale.py`). A request made in the app's Application.onCreate, before the controls exist,
is kept (the latest one; an empty list replaces it) and applied once they do, when the constructor posts it; an in-process
`restart` keeps the same controls. Test runs keep Robolectric's store-only behaviour.
The list is also kept in the slot, in `<slot>.device/app-locales.properties` (by package; the last writer wins; written
atomically). A launch of that slot starts with it: `LocaleManager.getApplicationLocales` returns it from the start
(`SlotDevice.take`), and the app's Application.onCreate already sees it: SimRunner's configuration takes it before the
slot is taken (`SlotDevice.launchAppLocale`, reading the slot the launch will take without locking it,
`Storage.peekDataDir`), and it wins over `--locale`, as `applyLaunchOptions` applies it after the device's locale (which
stays what an empty list returns to). `--fresh`, `--avd-wipe`, `ctl.py erase` and `scripts/maestro.py`'s clear
forget it; a damaged file counts as none. `scripts/check-launch-locale.sh` checks all of it (`-Dlocalefixture.setLocale`).

## Shared control and agent feedback

- `claim [status|source|release|--force|use ID|human]` (`WriteLease`) runs after authentication, before
  tabshell, network rules, UI inspection or Host's queue. Streams (including relaywatch and fwdwatch)
  and the immediate reply to an outstanding provider request pass first. Otherwise a lease can block the
  thread waiting in RemoteServices.acquire (`crossapp-check.py` takes a lease while routing that reply).
  Other system commands and input from the shell or a tab count as writes. Use leases on standalone instances.
  Only listed reads pass for another client. Even `settle` and `wait` would
  replace the writer's pending wait. Existing streams and admitted work continue on a normal automation takeover. A UUID lets a later
  `ctl.py --lease ID` resume the lease. The ten-minute idle clock uses nanoTime, including across disconnects.
  `ControlCheck` advances a test clock. No lease on adb, the Mac window or internal Control.submit calls.
- `claim human` takes control on a persistent socket. Host answers `ok` after retiring the old
  writer and its input. A human hold has no resumable ID or idle timeout. The same connection
  can write and send `claim release`. Closing it also queues a release. Other clients can read
  but cannot take over, even with `claim --force`. The Mac menu can preempt either kind of
  claim and explicitly return control. A displaced automation writer needs a new claim.
  Unclaimed connections may write again once the hold ends.
  `claim source` reports `free`, `owned`, `busy` or `mac` without extending a lease. The older
  `claim status` reports `busy` for a Mac hold.
  On each human handoff the main thread advances the write generation. It rejects socket writes
  admitted under an older generation, interrupts a replacement, fails commands deferred behind
  input and discards pending script keys, taps and drags. A finger already down gets CANCEL.
  The queue includes adb input and deferred shell commands. A running adb script can still
  submit later commands. The gate cannot undo work already dispatched to app code or to another process.
- ART shares `WriteLease`. Its control socket answers status and automation requests before logging
  or recording. The guest thread rejects stale writes, applies human handoffs and cancels active
  gestures before acknowledging them. ART executes typing and swipes synchronously. A handoff
  waits for that command to return. `art-check.py` exercises two authenticated clients and disconnect
  with a finger down. The stream leg of `art-serve-check.py` checks release across tab rejoins.
- `events on|off`, `events [SEQUENCE]` (alias `what-happened`) (`AgentEvents`, docs/mcp.md).
  Host samples its existing roots for a focused application window over the activity, the top activity and
  ShadowToast's count. Weak references keep no previous screen alive. DeviceControls, Permissions, SoftKeyboard
  and Crashes report transitions directly. NetFailures reports only counted failures. A read settles only
  expired address fallbacks, leaving a later successful connect free to cancel a recent failure. The ring
  stores 128 events with up to 200 characters of detail, discarded on off. MCP starts it at launch.
- `mode cursor [on|off]` overrides the input recording default. MCP enables it for windowed launches and
  Host for replay. SimWindow sends only scripted one-finger events to a layer on the Mac window, separate
  from app pixels. The trace viewer already draws the input track. No overlay on a headless stream.
- `scripts/agent-controls-check.py PORT` (ci-smoke app) tests typing interrupted by a takeover, queued taps, explicit release, a disconnected human and
  `apksim://dialogs?toast=1&open=modal`, a permission request and a failed load. `scripts/mcp-check.py`
  checks the three tools. On Mac, compare `wshot` with a scripted finger down before and after `mode cursor off`.

## UI inspection (`ui`)
The contract (commands, every key, examples) is docs/ui-inspection.md: this is how it is made and why.
`Inspect` (commands, the revision, the snapshot queue), `InspectTree` (the model `N`, views, JSON, hit test, `ui node`
of a view), `InspectCompose` (layout nodes by reflection, the accessibility stand-in, `ui node` of a layout node),
`InspectCalls` (composables: slot table walk, names, the calls table), `InspectParams` (a call's arguments),
`InspectCounts` (recompositions), `JsonOut`, `WeakIds`.
- **Two phases.** The main thread copies the hierarchy into plain `N` objects (`InspectTree.capture`); the thread of
  the control connection writes the JSON (`Inspect.json`, cached per snapshot and `since`). `Control` answers `ui rev`,
  `ui tree` and `ui at` itself (`Inspect.fromControl`) rather than queueing a `Pending`: an unchanged `since` is a
  counter read, and a wanted snapshot is a `Request` that `Host`'s loop serves after `render` (`Inspect.serve`), in the
  slack of the frame just drawn; with a frame on its way it waits for it (25 ms at most). One capture answers every
  request waiting. `rev` is frames drawn plus `Inspect.bump()`s (a window or activity change is a frame; counts and
  switches bump). Not a push channel: a poll of a still screen never reaches the main thread, a changed tree is
  cheaper to send whole than to diff (1 ms for 140 KB), and a client cannot miss an update.
- **File exports.** `Inspect.Tree.reply` runs outside the JSON cache lock, on a connection or the main thread.
  Each writer opens its own sibling with `CREATE_NEW` and `Storage.tmpTag()`, keeping ordinary file permissions.
  A fixed `FILE.part` could truncate a neighbour or a link target even when the rename failed. Close before the
  atomic move, fall back to replacement only when atomic moves are unsupported, and clean up on failure only
  after the open succeeded. `ui-inspect-check.py --file` checks the sibling, a refused rename and four clients.
- **Views** come from `Host.rootViews()` bottom to top, bounds from `getBoundsOnScreen`, ids from `WeakIds` (not the
  accessibility view id: every window's root has `ROOT_ITEM_ID`). A window that is not shown is listed without its
  views unless `all` (a stopped activity under the top one cost as much as the screen). The XML a view came from is
  `View.getSourceLayoutResId`, which the framework fills at inflation in every build; `ui attributes on` is
  `View.sDebugViewAttributes`.
- **Compose layout nodes** are read by reflection, resolved once per `AndroidComposeView` class into method handles
  (`InspectCompose.Api`; Kotlin's `$ui`/`$ui_release` and inline-class name suffixes are matched by prefix):
  `getRoot`, `LayoutNode._foldedChildren` (virtual nodes flattened), `semanticsId` (the id: Compose's own, the
  accessibility node id, renewed on reuse), the outer coordinator and `LayoutCoordinates.localBoundingBoxOf` from the
  root (one ascent a node, transforms included), `getModifierInfo`, the semantics configuration. Per node a `Memo`
  keeps the modifier chain's names and the semantics by the identity of the objects they were read from, so an
  unchanged node costs a few field reads; the per-host state is in a tag of the host view (`STATE_TAG`; a weak map
  by view would never let go, since what is remembered reaches the view again through the app's lambdas). A node a
  lazy list keeps for reuse (`isDeactivated`) and all under it are `attached: false` and asked nothing more: their
  coordinates throw "not attached" (a fling on the test app's list ended layout-node reading for good before that
  was handled; `ui-inspect-check.py` flings it). An exception while reading a host gives that snapshot the
  accessibility nodes, and only five in a row turn the layout nodes off. An `AndroidView`'s holder is put under its layout node
  (`interopViewFactoryHolder`). A member that is not there sets `Api.missing` and the host falls back to its
  accessibility provider's virtual nodes (same ids; 1.5 ms a snapshot while drawing, the last list kept and marked
  `stale` past that): what a minified app gets. Reading minified Compose by shape was not done: a wrong guess shows a
  wrong tree.
- **Names and call sites** need Compose to record source information, which it does for compositions made while
  `androidx.compose.ui.platform.isDebugInspectorInfoEnabled` is true (the switch Android Studio's inspector sets):
  `setContent` then keeps each composition's `CompositionData` in the host's `R.id.inspection_slot_table_set` tag,
  subcompositions included. Hence `recreate` after `ui names on`, or `--ui-inspect names` (`Inspect.start`, after the
  Application is up, on cold and warm launches: `-Dapksim.uiInspect` is on the launcher's warm list). The walk
  (`InspectCalls.walk`) goes through `CompositionGroup`s with the public tooling API, parses `sourceInfo`
  (`C(Name)...:File.kt#hash`, a call's line is the next location of its parent group's string, as ui-tooling-data
  does), and attributes each layout node the chain of calls above it. It runs only when a captured node has no call
  yet or counting met new scopes, per table by the slot table's `version` (found through the composition's
  `slotStorage` by the object's own class: the declared type is abstract in Compose 1.12), in slices of 1.5 ms while
  the app draws (`-Dapksim.inspectNamesBudgetUs`); a table that changed between two slices is resumed at the same
  place (`resume`: the same number of groups in at each level, checked by the group's identity) rather than read
  again from the top, so a screen that recomposes every frame is still named in slices. Package names come from the
  hash (`|String.hashCode|` in base 36) over the app class loader's defined packages. A call's id is a `WeakIds`
  number of the group's identity (an anchor; for source-information-only groups a value-equal object, hence
  `canonical`). The calls table is copied on the main thread (`CallsTable`, arrays) and written as JSON by the first
  thread that sends it; `callsRev` keeps it out of every later tree.
- **Recomposition counts** are a `java.lang.reflect.Proxy` of the app's
  `androidx.compose.runtime.tooling.CompositionObserver` set on each host's root composition
  (`CompositionImpl.setObserver`, found through `wrapped_composition_tag`); `onScopeExit` counts a composition or,
  when `RecomposeScopeImpl.getSkipped` says so, a skip, per scope object, forgotten when Compose says the scope is disposed (`onScopeDisposed`). Hosts are observed at the switch
  and, while counts are on, looked for every 16 frames and whenever the number of windows changes (`Inspect.frame`),
  so a new screen is counted without a client asking. Nothing is registered while counts are off.
- `JsonOut` keeps "this container has a member" per depth in an array that grows: a tree level is two containers, and
  the first version's 64 bits made invalid JSON of a screen 31 levels deep (`apksim://inspect?depth=40` in the check).
  `InspectCalls` holds a composition's data and its scopes weakly (Compose's own set of a host's compositions is
  weak; a lazy list makes one per item), and the observer's handle is in a tag of the host view.
- **Tried and not used:** `Recomposer`'s hot-reload flag to get source information (it changes how composition errors
  are handled); `Composer.setDiagnosticStackTraceMode` (changes exceptions); `CompositionTracer` and the
  `traceEventStart` strings (per function, not per place in the tree, R8 removes them, and a tracer costs every
  composable call while set); translator hooks on `startRestartGroup` as Studio's JVMTI agent does (the observer gives
  the same counts with no bytecode change); a diff or push protocol.
- **Measured** (2026-12-01, M-series Mac under other load, headless, AOT cache, test app; `frames`/`fps`/`ui` over
  8 s windows, no client and a client polling `ui tree since=REV` at 10 Hz, interleaved): docs/ui-inspection.md
  "What it costs" has the table. A snapshot is about 1 µs a node on the main thread, after the frame.
- A snapshot is put off, three frames at most, when the loop turn that drew the frame took over 3.5 ms
  (`Inspect.serve`, `captures.putOff`): opening a 1,000-node screen under a 10 Hz client otherwise put the first
  snapshot (every node new: 3 to 8 ms) right behind the frame that composed the screen.
- **Not done:** a subtree request, diffs, minified Compose by shape, retracing with a mapping file, why a composable
  recomposed, test runs (`--instrument` has no control loop), serve and beam tabs (`--ui-inspect` is refused there).
  A capture is not split across frames: on an app whose every frame leaves less slack than a snapshot takes, a
  refresh delays the next frame (open-work.md). The first snapshot of a run is cold code (15 to 45 ms once).
- `scripts/ui-inspect-check.py PORT` (`ci-smoke.sh`, app leg; in the minified leg `--minified` against the test app's R8 build type,
  `:app:assembleMinified`): tree shape, provenance through include and merge, stable ids, `since`, hit test, details,
  the `nodes tree ids` join, names after `recreate`, counts after taps, attributes. `apksim mcp` has an `inspect`
  tool that turns the tree into an outline (`scripts/mcp-check.py`).

## ART control and inspection

The optional interpreter uses its own main queue. Each settle request tracks frames, future
callbacks, WebKit loading and optionally a stable node tree independently. Other clients can
still issue commands while one waits. Frames and fps count framework draws on the guest clock.
They do not measure frames presented by a host display. `renderer` (`Gpu.status`) says what draws windows, AGSL and OpenGL ES, why
it is software, the GPU's counters, and `surfaceFrames`: the buffers that surfaces took, which is where to count Flutter's or a game's
frames (`frames` is the UI's own and says nothing about them).

NodeSelector parses and matches the same ui find arguments in both engines. In ART, Inspection
walks visible windows and their accessible nodes, retaining weak view keys for stable IDs.
ArtInspector serializes tree, node, at and find. Virtual nodes have provider-local IDs and
approximate parentage. The tree advertises missing Compose internals. Password text is omitted.
DisplayControls applies device, rotate, locale, fontscale and appearance through Configs.

Locations enables simulated providers only when the caller supplies a location. It updates
Settings and the feature list, issues fresh guest Location objects through the kit, and
checks permissions on read and delivery. A route generation invalidates callbacks from
a prior route. The first fix uses the route start time for both its position and bearing.
Later fixes use elapsed time since that start. LocationTest advances the clock between reads
to check the initial bearing, subsequent movement and cancellation.

## ART device service discovery

The ART service table in `answers.txt` distinguishes a manager with no devices from a missing manager.
Apps can enumerate serial ports, virtual companion devices and carrier network groups. None are attached.
`DeviceListeners` tracks serial and VCN registrations per guest. VCN reports the initial
`VCN_STATUS_CODE_NOT_CONFIGURED` on the supplied executor. No app has carrier privileges or an
authorized VPN profile. The guest never reads host ports or changes host network settings.
`FrameworkCompatibilityTest` checks typed and named lookup, duplicate registration, callbacks and
rejected changes. The app and activity device probe checks enumeration against API 37.

The device lights service enforces CONTROL_DEVICE_LIGHTS. Without a default assistant, screen
context access is unavailable. Web app installation reads the guest enable_webapp_minter setting
and reports a missing installer through the caller's executor. The Protected Audience managers and
their test helpers are discoverable. Unsupported operations report an error through the supplied
executor. There is no ad auction or audience store. BLE scanner workers never inherit guest thread
locals, so constructing a worker cannot invoke guest childValue under the scanner lock.

The guest clock drives the on/off patterns in `Vibrations`. A device change can remove the motor.
State callbacks check privileged access on delivery. `VibrationsTest` exercises repeating effects,
cancellation, callbacks, haptic feedback and device changes. `Wallpaper` keeps separate static home
and lock images in the guest. Setting images and suggesting dimensions check `SET_WALLPAPER` and
`SET_WALLPAPER_HINTS` independently. `WallpaperTest` covers reads, crops, colors and change callbacks.
Neither service accesses desktop hardware or user settings.

`Blobs` commits a copy of the session file so a retained writer cannot alter a verified blob.
`BlobsTest` checks that a read-only duplicate stays read-only and the executor receives a boxed result.
`ContactKeysTest` checks permission changes and redaction of non-owner queries. `SdkSandboxTest`
checks the app's local registry and the errors delivered to its executor when no SDK is loaded.

## ART sensors and location

`SensorControls` connects the device profile, permissions and controls to the guest
SensorManager. It caches feature names until a profile change or a sensor is added or removed.
The launcher accepts repeated `--sensor NAME=VALUE` settings before each app starts, including
a fresh instrumentation guest. The control socket and the guest ADB shell both accept
`sensor` and `location`. No host hardware is read.
Registrations share the listener's first looper and keep separate timers. TestLooperManager hides pending future sample timers
when peeking because hardware samples do not occupy a real app's queue before arrival.
Due events and messages remain in order. SensorControlsTest checks listeners, timing, device
changes and permissions. SensorsTest also exercises Espresso during continuous redraws.

LocationTest checks a phone with GPS and passive providers but no initial fix. LocationManager
queues current requests until a fix or a 30-second timeout. The epoch on a queued reading
prevents an old fix from being delivered after `location none`. A TV starts without providers.
LocationUpdatesTest checks speed, bearing and flush delivery for a LocationRequest through
the guest's shell. LocationTest checks expiration, cancellation and update limits. The current
and observed fixes in ServicePlugins carry the same motion fields. ServicePluginTest checks
a moving fix, a stationary one and listener cleanup on both plugin adapters.
