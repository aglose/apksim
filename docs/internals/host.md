# Host: the main loop, activity stack, windows, crashes and exits

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Code notes

- The opt-in shared desktop uses `DesktopTasks`, holding a `LinkedHashMap<Integer, TaskSlot>`
  keyed by stable `slotId` (`0..N-1` static per-package slots, `>= N` dynamic tasks),
  `staticByPkg` and `lastOrder`. Slot 0 keeps Host's original deque and inherits
  `AppTasks.of(primaryRoot)`; guest static slots and dynamic slots allocate monotonic task IDs
  via `AppTasks.nextTaskId()` (`AppTasks.assignTask` / `AppTasks.startInTask`). The desktop
  plugin supplies cross-package manifest resolution (enforcing `enabled` and `exported` across
  packages), guest controller attach, the focused slot and a
  `BiConsumer<Map<Integer, Activity>, Integer>` callback to reconcile top windows and raise a
  target slot. Robolectric's start queue loses the caller, so `AppTasks.requested` records it
  weakly by intent while a desktop is installed; `DesktopTasks.activityOf` unwraps
  `ContextWrapper`s and `findActivity` scans all stacks so mixed-package stacks route from the
  exact calling activity and controller. All desktop starts go through unified
  `Host.startDesktop` (never `SystemLink`), tracking results by controller so identical class
  names and request codes across packages stay separate. Only Activity callers (`found != null`)
  create or forward result requests. Refused or unresolvable intents targeting a desktop package
  cancel the pending request directly without calling `results.outside` or `openOnHost`
  (external forwarded intents still route through `results.outside` with the forwarded intent).
  Multi-task routing in `startDesktop` handles `documentLaunchMode` (`NEVER`, `ALWAYS`,
  `INTO_EXISTING` via `findDocumentSlot`/`sameDocument`), `FLAG_ACTIVITY_NEW_DOCUMENT`,
  `FLAG_ACTIVITY_NEW_TASK | FLAG_ACTIVITY_MULTIPLE_TASK`, distinct `android:taskAffinity`
  (`findAffinitySlot`, skipping document tasks), cross-slot starts (`FLAG_ACTIVITY_NEW_TASK`,
  `singleTask`, `singleInstance`, non-Activity callers or an empty source stack), per-slot
  `AppTasks.bringsToFront`, and static slot revival with a fresh monotonic `taskId` via
  `DesktopTasks.raise`. Any `forResult` or `FLAG_ACTIVITY_FORWARD_RESULT` request on a
  cross-slot or task-mode launch is cancelled immediately with `RESULT_CANCELED`
  (`callingActivity=null`) so `deliverToRunning` can reuse a running target (matching both
  `packageName` and `className`, checking `basePackage`, and temporarily setting and restoring
  `Activity.mReferrer` around `onNewIntent`). Same-slot starts push onto the caller's
  mixed-package stack, set `Activity.mReferrer` to the immediate caller and `callingActivity` to
  the requester, and handle `FLAG_ACTIVITY_FORWARD_RESULT` by transferring the pending request
  via `ActivityResults.takePending` (refusing `requestCode >= 0`, preserving the original
  requester as `callingActivity` and the forwarder as `mReferrer`). Cross-package intents
  (`prepareDesktopIntent`) and finish-time results (`ActivityResults.finished`) round-trip
  through a `Parcel` copy, set the recipient's class loader on extras, and apply cross-app URI
  grants (`DesktopProviders.grantForIntent`). `ShadowSimActivityManager.getAppTasks()` delegates
  to `AppTasks.get(callingPkg)` for package-scoped `AppTask` handles (`moveToFront()` ->
  `Host.focusDesktopTask`, `finishAndRemoveTask()`, `setExcludeFromRecents()`).
  `DeviceControls.backToHome` returns `false` for dynamic desktop tasks so Back finishes the
  root and `updateActivityStack()` removes emptied dynamic slots. Host reuses
  `deliverToRunning` and `finishActivities` for each deque, arranges only the affected stack,
  publishes the tops and restores window order via `Host.desktopWindowsInOrder` (all visible
  non-stopped activities per slot bottom-to-top, keeping translucent children above paused
  parents), which tracks `lastOrder` and calls `DesktopTasks.notifyShellTasks()` (also called
  from `DesktopTasks.arrange(true)` and `setExcludeFromRecents`) to emit deduplicated
  `[apksim] system: tasks ...` lines bottom-to-top (focused last) for the Mac shell. Control
  commands: `stack PACKAGE|TASK_ID`, `tasks [PKG]`, `task focus TASK_ID`, `task close TASK_ID`.
  Stop the group only for Home or lock, never on a primary pause. An empty primary does not end
  a live desktop, and empty static slots stay empty until a cross-slot launch revives them or
  `restart` runs. `DesktopTasks.destroyGuests()` destroys dynamic and guest static slots under
  `DesktopIpc.withPackage`. The guests' Applications live on through `restart`, with the
  receivers, jobs and services they own. The plugin only puts back providers a crash removed.
- `Host.relaunchDesktop` recreates a guest's activity (`Activity.recreate()`, and `appearance`, `locale` and
  the like for every window and each guest's Application). Robolectric's `configurationChange` attaches the
  new instance to the JVM's one Application, so the plugin makes it, as at a start, and
  `ActivityResults.rebuilt` and `Permissions.rebuilt` move what it owes and is owed to the new record.
  `DesktopTasks.CALLERS` (static, as a guest's splash starts its main screen before the desktop is
  installed) keeps one asker per queued start: with one per Intent, an app that sent
  the same Intent object twice had no caller the second time and passed the `exported` check.
- Shared-JVM IPC, virtual UIDs, guest jobs and crash containment:
  - `DesktopIpc` (public registry, `active` flag, `withPackage` scoping active package and
    thread context `ClassLoader`) assigns each package a distinct virtual UID in
    `[10000..19999]` (`uidOf`, `packageOfUid`, `packageOfClass`, `packageOfLoader`).
    `Permissions` tracks grants per `(Process.myPid(), uid)` when `DesktopIpc.active` (with
    `cancelFor(pkg)`), `ShadowSimPackageManager` queries `(myPid(), DesktopIpc.uidOf(pkg))`,
    and `ShadowSimContextImpl` implements AOSP-accurate `checkSelfPermission` /
    `checkCallingPermission` / `checkCallingOrSelfPermission` alongside per-guest
    `mOpPackageName` and `mAttributionSource`. `register` settles the permissions the desktop's own
    apps declare (`grantDeclaredPermissions`): each app was installed before its peers were known,
    when another app's permission counts as granted. `holdsPermission` falls back on what an install
    grants (`atInstall`), not on the app merely asking: any permission but a dangerous one used to
    pass, so `BIND_JOB_SERVICE` and a stranger's signature permission did too.
  - `DesktopBinders` wraps cross-app `IBinder`s in `DesktopBinderProxy` (`queryLocalInterface`
    returns `null`; sync `transact` runs on the `apksim-desktop-binder` daemon pool;
    `FLAG_ONEWAY` runs on a per-binder serial FIFO queue), copies a Parcel's
    bytes (`ParcelBuffer.copyOf`), so in-JVM `ParcelFileDescriptor` transit IDs (including pipes and
    unlinked files) stay as they are, duplicates its FDs, wraps/unwraps bidirectional `IBinder`s, propagates calling identity and
    `withPackage`, supports `linkToDeath`/`unlinkToDeath`, and delivers deaths on
    `teardown(pkg)`. `copyIntent` is the one way an Intent or a result crosses, activities too
    (`Host.prepareDesktopIntent`, `ActivityResults.finished`): a plain Parcel copy hands over a raw
    binder, whose calls run as the receiver. `DesktopServices` handles `startService`/`stopService`/`bindService`/
    `unbindService` (enforcing explicit intents, `exported`, `ServiceInfo.permission`, attaching
    guest services through their own `AppComponentFactory`/`ClassLoader`/`Context`/`Application`,
    and ticking in Host's loop).
  - `DesktopProviders` installs guest `ContentProvider`s sorted by `initOrder` descending before
    `Application.onCreate()`, enforces `exported`/permissions and URI grants
    (`grantUriPermission`, `revokeUriPermission`, `grantForIntent`), and
    `ShadowSimContentResolver` intercepts all query/insert/bulkInsert/update/delete/getType/call/
    applyBatch/stream and `acquire*` paths through per-caller `GuardedProvider`s with
    `AttributionSource` and `ShadowBinder` calling identity when `DesktopIpc.active`. Bundles that
    go into a provider, the one `call` returns and an ordered broadcast's result extras pass `DesktopBinders.copyBundle`: the same class
    in two apps' loaders is two classes, so a Parcelable handed over as it is failed its cast. Not
    done: a Cursor's extras, `applyBatch`'s extras and results.
  - `DesktopBroadcasts` (with `ShadowSimBroadcastReceiver.isFor` checking
    `component.getPackageName()`) unifies dynamic (`RECEIVER_EXPORTED`/`RECEIVER_NOT_EXPORTED`/
    API 34) and manifest `<receiver>` delivery across primary and guests with Parcel-copied
    intents, explicit URI grants, ordered chaining and `teardown(pkg)` cleanup. An ordered
    broadcast waits for a `goAsync()` receiver's `finish()`, at most 10 s, and goes on past one
    that throws. An `android.*` action sent through the primary Application is the device's own
    (TimeTick, connectivity) and reaches receivers that are not exported. Binds to a package
    outside the desktop fall through to the usual path (`DesktopServices.handles`).
  - `ShadowSimJobScheduler` scopes `JOBS` by `JobScope(pkg, namespace)` with per-package caps
    and `cancelForPackage(pkg)`. `BackgroundWork` keys jobs by `JobKey(pkg, namespace, id)`,
    instantiates guest `JobService`s via `DesktopServices.createService` under `withPackage`,
    ticks from `DeviceControls.tick()` while `DesktopIpc.active`, and updates `jobs`,
    `jobs run [PKG] ID` and `Dumpsys.jobs`.
  - `DesktopCrash` provides per-app Java crash containment when `DesktopIpc.active` (disable
    with `-Dapksim.desktopCrashContainment=false`; uncontainable `OutOfMemoryError` and
    non-`StackOverflowError` `VirtualMachineError` still exit the JVM). `Host` wraps lifecycle,
    input and per-root rendering callbacks with `DesktopIpc.withPackage` (recording the
    innermost thrown package before `finally` unwinds). `DesktopCrash.attribute(Thread,
    Throwable)` resolves by active `DesktopIpc.currentPackage()` (Tier 1), isolated
    `ClassLoader` check first on background threads, stack/cause/suppressed walk via
    `DesktopIpc.packageOfClass` (Tier 2), and main-thread isolated loader fallback (Tier 3),
    returning `null` for unattributed host bugs. A class
    that several apps bring (androidx, Kotlin) names none of them, and the walk goes on. With no other
    frame it is the focused app if that has the class, else the first that does. `Crashes.KillApplication` (honoring
    `-Dapksim.crashes=log`) and `Host.run()` hand attributed crashes to
    `Host.crashDesktopPackage` / `containDesktopCrash`: logs via `Crashes.logForPackage`,
    cancels cross-app `ActivityResults` (`cancelCallee`/`cancelRequester`) and pending
    `Permissions.cancelFor(pkg)`, detaches windows via `DesktopCrash.forceDetachWindow`
    (clearing `ViewRootImpl.mIsInTraversal = false` — Trap B — calling `unscheduleTraversals()`
    and `WindowManagerGlobal.removeView` with `doRemoveView` fallback) and
    `HwRenderer.dropWindow`, tears down services/binders/providers/broadcasts/jobs and that package's
    JavaScript sandboxes (`DesktopIpc.teardown`, keeping `AppEntry` for `NEW_TASK` revival), cleans up main-looper
    messages, `AnimationHandler` callbacks and background threads
    (`DesktopCrash.cleanupPackageRuntime`), and calls `DesktopCrash.recoverMainLooper()` to
    re-schedule surviving main-looper `ViewRootImpl`s stuck with `mTraversalScheduled == true`
    (Trap A sync-barrier recovery) and re-arm `Choreographer.scheduleFrameLocked` when
    `mFrameScheduled == false` with non-empty `mCallbackQueues`. Falls back to
    `Crashes.mainThreadDied` only when `!desktop.hasLiveActivity()`.
  - Per-guest configuration changes, OS process/sandbox isolation, main-looper ANR isolation
    and fatal JVM/native crashes stay outside this path. See `scripts/shared-jvm-check.py`
    `--stacks`, `--cross-app`, `--ipc`, `--tasks` and `--isolation`.

- On activity restart, Android's `WindowManagerGlobal.setStoppedState` can wait indefinitely in
  `Handler.runWithScissors` on a secondary window. Its looper can itself need the host clock.
  `ShadowSimWindowManagerGlobal` collects matching roots and their subwindows under the window lock,
  updates local roots immediately and posts to other owners without blocking. A removed root is skipped.
  Cross-thread updates are ordered on their handler but can finish after the activity resumes.
  StackWindowsTest holds the secondary looper behind a latch until the returning activity is visible.

- When an activity finishes, `Host.destroyActivity` also removes windows left attached by the activity.
  Only a window on the current looper can be removed immediately. For another looper,
  an asynchronous handler posts removal to the owner and rechecks the root before removing it. A normal
  `MSG_DIE` left a zero-sized root registered after finish. Calling `doDie` directly from the main
  thread threw `CalledFromWrongThreadException` when a link dispatcher finished with an auxiliary window.
  Instrumented finishes and task clearing share this cleanup. Test teardown observes the same threading rule.
  `StackWindowsTest.secondaryWindowFollowsActivityOnItsOwnLooper` leaves its secondary view attached through
  finish and checks detachment on its owner.

- `Host`: the Android main thread. Activity stack, input dispatch, the frame loop (on the display's vsync, else a 120 Hz grid), and the `--control`
  commands (`runCommand`). A frame is drawn when a shown window is dirty or the shown windows changed (`needsFrame`);
  hidden windows (an activity below the top one) never count, as nothing draws them clean: one left dirty made every
  loop turn draw, 150-400 frames a second on a video screen. It is drawn only on a turn that ran a vsync, or when
  none is pending (a TextureView's new picture): input dispatched at a turn's start dirtied the window, which was
  drawn then and again at the vsync (`frames` counts the frames `held for their vsync`). A vsync asked for since the
  last frame waits for the display's next one, and while a timed drag (`swipe ... MS`) runs the loop turns at each
  vsync and sends the move there, as a device consumes batched touch input in the vsync's frame (after a long turn with
  the moves missed meanwhile as its history: Compose's velocity tracker takes 40 ms without a sample for a finger that
  stopped, and one slow turn at the end of a swipe left the list where it was let go. With the image held to 0.6 of a
  core, 500 px in 300 ms scrolled 484, 5336 and 8394 px before, and 740 to 804 in 12 swipes since); other input goes
  out 7 ms apart, and input that queued up meanwhile is batched as a device's input dispatcher does
  (`mergeQueued`, issue 450): consecutive queued `touch move`s go out as the newest (each finger's, in one event; one of a finger that is not down is left out), consecutive `wheel`s at one point
  as their sum, nothing else is merged or reordered (`stats` inputMerged counts them; `scripts/input-merge-check.py`).
  The window's own events are batched by the same rule, and its two-finger moves (Option-drag, trackpad pinch) as well.
  Before, each went out alone, at most one every 7 ms, while a mouse can report 125 to 1000 times a second: the rest
  queued up. Measured by hand in a React Native feed, on a 120 Hz and a 60 Hz display, the content went on for 1.0 s after
  the mouse had stopped at 125 events a second, 2.3 to 2.7 s at 250 and 3.6 s at 500, and for 7 to 16 ms since.
  `scripts/window-input-check.py` checks on the test app that it stops with the mouse. `pinch`'s moves are left alone: they
  are queued together to go out one by one.
  A merged window move, of one finger or two, brings the ones before it as its history, 8 ms apart (`WindowTimes.thin`: the
  velocity trackers read 20 samples, which at 1000 a second were the last 20 ms), and a gesture's events keep the time that
  passed between them as they came (`WindowTimes`): with the time they went out, a flick that ended during a 300 ms stall
  did not fling. After a stall they run ahead of the app's clock, which drops the rest of a long turn; the next gesture
  keeps its real distance from the last, up to 400 ms, so two taps stay a double tap and the difference wears off (until then GestureDetector's long press, due at the DOWN's
  time, comes later by it). A DOWN is
  set back by 50 ms at most, or a tap that waited for longer than the long press timeout was one. What the window keeps for
  itself (a key of the software keyboard, a notification's banner) sends no MOVE and UP either (`pressKept`).
  The same queue holds the place of an `open`, a clear, a replacement or an ARTEMIS edit behind earlier input (`AFTER_INPUT`), and Back, keys and text at
  its head wait for a new activity's first layout (`windowTakes`; issue 1178, control-commands.md).
  `endReplacement` clears the queued edit before returning its pending command. Each caller marks success or
  failure directly so the control failure check sees the same result as a `checked` client.
  A burst sent with no time between its moves is therefore a down, a few moves (1-10 of 200 measured, whichever were queued at each dispatch) and an up, and its fling follows from those few, backwards when they bunch at the end: pace moves for a real drag. When nothing is wanted (no frame, no input for 100 ms, no command or `settle`), it sleeps in
  Robolectric's `ShadowPausedLooper.poll` until the next main-queue message is due, at most 250 ms (cold `-Dapksim.idleSleepMaxMs`, previously 40 ms; capped to 40 ms while `controls.busy()` has a permission/biometric/picker/sign-in prompt; waking catches up the clock before input/`stats` so idle CPU drops ~54%, 2.46% -> 1.05-1.22%, with no clock drift): a post to the main
  queue ends it, as do `Control.submit` and window input (`apksim-input-wait` thread); `-Dapksim.idleSleep=false`
  keeps the old 2 ms poll. While MediaCodec has received video input in the last 500 ms, `idleWait` caps the
  sleep at 8 ms. ExoPlayer's timed work runs on another looper whose deadlines the main queue cannot see.
  A 250 ms clock jump between pictures made the player drop late frames (#859, media.md). A paused player
  can retain its codec indefinitely, so an open codec alone does not keep the loop waking.
  Any other looper's delayed message bounds the sleep too, since only this loop moves the clock it waits for: a
  HandlerThread that waits with a timeout is listed for as long as it waits (`ShadowLooperTimers.nativePollOnce`, running
  instances only, and not one given `--realtime-clock`, which is for test runs: its timers are as late as before), and one
  that starts a wait shorter than the sleep going on shortens it. Busy loopers, ones
  without a timer and ones that have quit are not listed. The clock stands still during a sleep, so a message
  posted then has a time that is too early by as much as the loop has slept: its delay is counted from the post, and
  the sleep is shortened in place, unless anything else came: a message for the main queue, due or not, or a wake takes
  its turn (`mainPosted`). Robolectric's poll ends for a delayed one but does not see it when asked again, and a
  HandlerThread that posted 16 ms to the main thread and then 100 ms to itself had the first come with the second. A turn of the loop for a HandlerThread's message, instead of shortening the sleep,
  would move the clock past the message's time: `Host.wake` ran a
  20 ms message after 0.2 ms. Its time is left alone, so a turn for another reason in between still runs it early.
  Measured on a still screen (2026-12-25, 5 interleaved runs, medians): a HandlerThread's `postDelayed(5)` chain took 6.1 ms
  a step, before 252; `postDelayed(50)` 51.6 (252); one `postDelayed(20)` posted from a plain thread came after 22 ms (168).
  An idle app's CPU did not change with no timer, one 60 s away or one every second; 50 threads with a 1 s timer each
  took 2.1% of a core (1.0%). `timer-check.py --looper-only` checks it (CI smoke). The lost main message is too rare to
  wait for (3 of 200 posts at best); `--hold-loop DEBUG_PORT` stops the loop where it decides to sleep on, and 9 of 30 came
  after 115 ms, now none. A 5 ms chain now costs what
  its turns do: 1.8% of a core (0.5%). Not done: a delayed message a worker posts to the main queue during a sleep ends
  it and runs early by as much as the loop had slept (`postDelayed(50)`: median 0.2 to 0.5 ms, before this too).
  `Host.Memory`: once the screen has been still for 2 s and the footprint has grown by
  cold `-Dapksim.idleGcMB` (64, lowered from 256) since the last check, GPU/HWUI caches are trimmed (`TRIM_MEMORY_UI_HIDDEN`) and a full collection runs then (HotSpot does not count native memory);
  when the Mac's memory pressure rises above normal GpuBitmaps' caches, pooled Metal render targets (`GpuNative.trimPools`) and HWUI caches (`HardwareRenderer.trimMemory(TRIM_MEMORY_COMPLETE)`) go and a collection runs at once, and a
  standby quits (`Footprint.pressure`); not during a launch, and not for a level that was already there when the
  instance started (launch.md "Launches on a busy machine"). Once the screen has been still for 3 s (`-Dapksim.idleTrimMs`, 0 for never) idle GPU/HWUI caches (`TRIM_MEMORY_UI_HIDDEN`; cold `-Dapksim.idleGpuTrim=false` disables) and the heap's
  unused pages go back to the system (`HeapTrim`, launch.md), again whenever the footprint has grown 16 MB past what
  the last trim left, at most every 10 s. The next frame or input ends it. A process started for a service can
  already have taken its first full idle trim before loading the UI. Its first frame resets `firstIdleDone`
  so the next quiet period can collect the UI startup garbage too. Resuming a task does not reset it.
  Before (2026-11-07), slow drags drew ~170 frames a second at 120 Hz, a third never shown
  (`-Dapksim.offVsyncFrames=true` restores it). Without a window, `vsync PERIOD_US SHIFT_US` (sent by serve's page
  twice a second) makes a viewer's display the vsync to follow (`SimWindow.remoteVsync`) until 1.5 s pass without
  one. The first frame waits for the bottom window that is
  shown and sized to be laid out (`laidOut`), not for the bottom one: an app's overlay added before its activity and
  never sized (0x0) kept the screen black for good (issue 83). A touch goes to the top window it lands in, or on past one that is not touch-modal, as
  InputDispatcher decides: a window is touch-modal only when it is focusable and lacks FLAG_NOT_TOUCH_MODAL, so a
  non-focusable popup (a slider's value tooltip) takes only touches inside it (`isTouchThrough`). On a DOWN, each visible, touchable window above the target that has FLAG_WATCH_OUTSIDE_TOUCH and does not contain the point gets an ACTION_OUTSIDE in its own coordinates (`sendOutsideTouches`, as InputDispatcher does), so Compose popups dismiss on an outside tap. A touch event's
  raw coordinates are the screen's and x/y the window's, as a device delivers them (Compose reads the raw ones).
  Host places windows itself (`position`, as AOSP's `WindowLayout.computeFrames`: gravity, offsets and margins with
  `Gravity.apply` in the parent frame, then `Gravity.applyDisplay` on the display frame; the display frame is the
  display less the insets of the bars the window fits and that show (`getFitInsetsTypes`/`Sides`, bar sizes from
  Robolectric's `SystemUi` through `SystemBars.fitInsets`: a dialog stays off the bars, an edge-to-edge activity
  window does not), the parent frame that, or for a sub-window (a PopupWindow) without FLAG_LAYOUT_IN_SCREEN the
  window it is attached to; FLAG_LAYOUT_NO_LIMITS (a popup with clipping off) is not kept on the display; the
  attributes are ViewRootImpl's `mWindowAttributes`, adjusted for compatibility (FLAG_LAYOUT_IN_SCREEN and the
  translucent and legacy layout flags drop bars from the fitted types), as Robolectric sizes the frame from them;
  issue 506: a BOTTOM-gravity dialog sat over the navigation bar; not done: the cutout's safe area, an IME-inset
  parent, multi-window. Test app: `apksim://floating?popup=1|offscreen` (a PopupWindow on a window at 91,733:
  139,833, or -9,833 with clipping off) and `apksim://dialogs?open=inscreen` (0,0 822x1734). An axis with no gravity (NO_GRAVITY, a window's default) is centred; Robolectric's window session
  gives a window that is not full-screen its measured size placed inside the bars' insets, not where the window
  manager would; before issue 506 the display's size at lp.x/lp.y), and tells their views: `ShadowSimViewRootImpl`
  moves the frame a relayout gives to that place, and `syncWindowPositions` each loop turn, so AttachInfo's window
  position (getLocationOnScreen, boundsInScreen, Compose's window position) is where the window is drawn. Before, a
  centred dialog's views thought they were at the top left, and `nodes`, `tap-text` and UiAutomator missed them.
  The intent the task was started with, sent again with NEW_TASK, makes no activity and calls no onNewIntent when the
  activity is `standard`, or `singleTop` and not on top (a `singleTop` one on top, and a `singleTask` one, get it; one with
  `documentLaunchMode` `intoExisting` or `always` is started as before, since a device adds NEW_DOCUMENT): the task
  comes to the front as it is, also when that first activity has finished (`AppTasks.bringsToFront`, kept as
  `AppTasks.base`; AOSP 16's `ActivityStarter.complyActivityFlags` and `Task.isSameIntentFilter`, which compare action, data, type and
  categories, not extras). A task keeps that intent for its life: AOSP's `Task.setIntent` leaves the one it has (unless
  the activity has `relinquishTaskIdentity`, not simulated), so neither a link delivered to the first activity nor a sign-in screen's clear-task start of
  the home screen changes what the launcher's intent does. The same goes for a link that started the task (`restart URL`): `open` or
  `am start` with it again leaves the task as it is, and only `am start` with more than the link prints the warning. `getLaunchIntentForPackage`, `monkey` and Maestro's `launchApp` send it; it was stacked as one more
  launcher activity. Another intent for the same activity still makes a new one (`adb-check.py`, `activity_flags`). It also comes back from `home`, where a device refuses
  an app's own start from the background. Not done: in a test run (`--instrument --start-activities`) such a start still makes an activity; `FLAG_ACTIVITY_RESET_TASK_IF_NEEDED`
  (a launcher's icon, a device's `monkey`), with which a device only brings the task to the front also when another activity started it.
  A start is read from Robolectric's list with the request codes (`ApksimResults.started`), which it writes after the plain list of
  intents. An app may start from any thread (a share library does): one read from the plain list in between was taken for a
  start without a result, and the app waited for good. A thread that shared 50 times
  while three others shared without a result got 12 to 20 answers, now 50 (`apksim://documents`, `ci-smoke.sh`). Equal intents hide it, as
  the entry of one counts for another.
  Starts the app asked for in one go (two calls in a row, `startActivities`, `TaskStackBuilder`) are taken in that order, so the
  last one is on top, and each is the start of the activity that asked for it (`ApksimResults.started`): Robolectric gives the last one first,
  which left the first one on top, and a second one's result went to the first. A result that comes while another activity is over the
  one that asked waits (`ActivityResults.finishedAway`) until that one resumes (`Host.moveTo`), after its onStart and before its onResume, or gets a new intent,
  which comes after its results. So does the cancel of a start that nothing takes. Another process's go over in order too (`AppProcesses.forwardActivities`).
  Another app's answer (`system result`) waits behind those too (`ActivityResults.fromElsewhere`), as does its activity until the app is in front again;
  one from the default process's stand-in does not (`fromStandIn`), as it has waited there.
  Each start is of the intent as it was in the call (issue 1717): `ShadowSimInstrumentation.execStartActivity`, which every way of
  starting one ends in, hands on a copy (`sent`). Robolectric keeps the app's own object, and the host reads it later: one object used for two
  starts opened the second activity twice, and one changed after `startActivityForResult` opened what it was changed to, or lost the fragment that asked.
  The copy is `new Intent` (categories, ClipData, selector) with `Bundle.deepCopy` of the extras, so a list or a nested bundle
  that the app clears afterwards arrives whole. Not a parcel, as a device's is: that would need `Parcel` here to write every
  extra an app has, in a start that works today, and would set class loaders. So a custom Parcelable, a Serializable or an intent inside the extras
  (a chooser's) is still the app's own object, and a change to it after the call shows. An `ArrayList` subclass that is a Parcelable too arrives as a plain
  `ArrayList`, where a device keeps its class. In a test run Robolectric's record stays the app's object,
  for a test that reads it, and only the copy that a running activity gets is made this way.
  A start that a running activity takes itself is delivered to its onNewIntent, not stacked (`Host.deliverToRunning`,
  issue 336: singleTask/singleInstance, singleTop on top, CLEAR_TOP with SINGLE_TOP or a non-standard mode; those
  above it finish; not a start for a result, which stacks as before. Starts that finish activities, which stayed
  stopped with their windows up (`adb-check.py` checks each): NEW_TASK | CLEAR_TASK starts a new instance and
  finishes every activity that was in the stack (issue 892: one more per app restart); CLEAR_TOP alone on a standard
  activity finishes it and those above it, then makes it again; a no-history activity (FLAG_ACTIVITY_NO_HISTORY or
  android:noHistory) finishes once an opaque start covers it, also one asked for in the same go, and with it the one that asked (a see-through one leaves it paused). Not done: one
  stopped later (`home`, or an opaque start over the see-through one), which a device also finishes; `ci-smoke.sh` checks it on `apksim://signin`; an activity that finishes in onCreate, a redirect trampoline, is not arranged in `Host.start`, so the one below stays paused until the pending start's onNewIntent, issue 435: `apksim://signin?strict=1` cancels on a resume with no callback).
  An activity's `startIntentSender` sends the fill-in intent with the PendingIntent (`StartActivityTest`): Robolectric keeps
  it for a test to read and starts the activity without it. Any other sender's goes along already; but Robolectric sends a
  PendingIntent with request 0, and a test run took that for a start that wants a result and launched nothing. As there, the flags to set and clear are not applied.
  On a foreground return directly to the activity that requested a result, Host pauses the child, restarts the
  caller if stopped, delivers onActivityResult and resumes the caller before stopping and destroying the child,
  then calls `ShadowSimWindowManagerImpl.focusTop()` if the caller is not finishing so removing any leftover child
  dialog window through `WindowManagerGlobal` restores focus to the caller.
  A dialog leaves the caller paused. The old order delivered to a stopped caller after child teardown. A device
  trace of two successive returns showed onStart, result, onResume, child onDestroy. ShadowSimActivity takes a
  Parcel copy of result data at finish(), so a later change to nested extras cannot leak into the callback.
  A caller finishing inside its callback leaves the next resume to the next return. Keep the queued request
  code and capture the fragment target at start (ApksimResults): Robolectric's receiveResult looks up the
  last filter-equal intent, so a nested start of the same page changed the outer request code from 105 to 106.
  This is for a direct return in a running app. An answer with another activity still over the caller waits, as above, also over a
  `process-death` (`ActivityResults.restored`; not over a `kill-restore`, whose new process knows no request). Cross-app delivery and
  instrumentation retain their separate paths. See scripts/check-activity-results.py.
  A device may defer the stop until a window transition ends. Host stops the caller once covered, so a
  child that finishes during that transition can still see a different sequence (test-app.md, result-fixture).
  The two special-access starts (`SpecialAccess`, `SpecialAccessActivity`) resolve to a low-priority Settings component
  for an APK declaring SYSTEM_ALERT_WINDOW or the accessibility service action. AppInfo records that and the
  supportsPictureInPicture flag in the manifest pass so other APKs skip setup. Host starts a local activity as for
  Wear tiles, with the APK's context. Back from a detail goes to its list, then finish delivers RESULT_CANCELED and
  resumes the caller. Both starts work without a result too. The general Settings fallback is unchanged.
  A caller that enters PiP (also from userLeaving) stays paused. `ShadowSimActivity.guide` saves its window attributes,
  sizes it to the requested aspect, takes focus and input away and calls onPictureInPictureModeChanged. arrange puts
  it above Settings and restores it before resume. A request that did not accompany a Settings start expires at
  the end of that turn, and one from Home as Home takes the screen (`resume` can come in the same turn).
  DeviceControls passes the guide parameters to the new caller
  on recreation and process-death, which saves its own window size before pinning. No auto-entry, dragging,
  media controls or separate task. A
  handheld APK declaring both special access and PiP gets the feature unless --feature turns it off.
  The stack is kept as a device's activity manager keeps it (`Host.arrange`, where every
  path that changes it ends: start, finish (of the top or of one below it), `home`/`resume`, configuration changes,
  `recreate`, `process-death`, test runs' launches): the top resumed; below it, while everything above is translucent or floating (a
  dialog-themed activity: the test app's `FloatingActivity`, `apksim://floating`), paused and visible; the rest
  stopped with their windows hidden, so only what a device shows draws and takes touches. A visible activity with
  no window (recreated or rebuilt while stopped: Robolectric's recreate leaves it detached, and resumed whatever it
  was) gets one, windows are put in the stack's order, and the top has the focus. An activity's dialogs
  and popups hide with it (a destroyed activity's leaked ones are removed: `Host.destroyActivity`, as
  `WindowManagerGlobal.closeAll`, issue 614; not for configuration-change recreates), and a hidden window is
  FLAG_NOT_TOUCHABLE meanwhile (Robolectric's UiAutomation injection reads only that, and ranks dialogs above every
  activity window). A dialog or popup added after its activity stopped is hidden the same way at the next loop turn (`Host.hideLateWindows`, only when the window list changed; a toast, a window of an application context and the activity's own decor are left out; one that another looper is still adding, with no parent yet, is looked at again 1 ms later): `setWindowVisible` hides a stopped activity's windows only at the stop, so a late one showed over the activity in front and took its focus and touches. Hiding it gives the focus back to the topmost visible window (`focusTop`), after the hide: a dialog on another looper is hidden there, asynchronously, and the focus is posted to the main looper after that (`setSecondaryWindowVisible`, refocus), else the activity in front stays without focus (`result-fixture`'s Late and Cover, checked by `scripts/check-activity-results.py`). It shows again with the activity. Before, a rotation left the whole stack resumed,
  and finishing the top of a recreated stack left nothing on screen. In test runs a finish only brings activities
  up (a test may have launched several side by side), and UiDevice rotation restores each activity's own state
  (Robolectric's instrumentation recreates ActivityScenario's activities itself on `setQualifiers`).
  `Activity.startActivityIfNeeded` is a start like the others (`ShadowSimActivity`), but false, with nothing started, for
  an intent of the caller's own class that makes no new task, whatever the launch mode. It went to ActivityTaskManager, whose stand-in lost it and answered success, so
  a launcher activity that hands over this way finished and the app ended. `startNextMatchingActivity` starts the next of those that take
  the caller's data, by its name; it too was told there is none.
- Both plain Back and gesture preview use `keyTarget` before querying a window's back dispatcher. The last root
  can be a hidden, empty or non-focusable overlay with a callback of its own. Sending Back there could leave
  the activity below resumed. A visible, sized, focusable dialog still takes priority over the activity.
  `scripts/overlay-input-check.py` opens a detail under a full overlay and closes it by both routes.
- `key BACK` (the control command: an unmodified KEYCODE_BACK) takes the same path as `back`, so an app with predictive
  back gets it in its own callback, as a device delivers it (`dispatchPredictiveBack`; a `BackEvent` with EDGE_NONE
  starts an OnBackAnimationCallback, then `onBackInvoked`; `Host.backInvoked` does it for test runs too). An app not
  opted in gets ViewRootImpl's compatibility callback for both, which re-sends the key through the window's input
  pipeline, so `onKeyPreIme` and `dispatchKeyEventPreIme` run (`scripts/back-fixture-check.sh`, "dropdown" cases). The
  key does not skip that callback: `sendKey` goes straight to the DecorView, which skips the pre-IME stage. With the soft
  keyboard up, both keys put it away first (`backClosesKeyboard`, `isBack`) and the app does not see them.
  `adb keyevent 4` is the `back` command (AdbShell). `scripts/key-back-check.sh` (ci-smoke's app leg) closes the test app's
  place page with `key BACK`; it passes with the manifest's back flags off too, so the flags are tested by the manifest facts.
- `backgesture start`: an opted-in app's Back goes to its default callback (the activity's `mDefaultBackCallback`, which
  calls `ActivityClient.onBackPressed`, not the app's `onBackPressed`), so an override of `onBackPressed` answers
  `target=app` only for an app not opted in. `scripts/back-fixture-check.sh` ("gesture") checks the opted-in activity.
- The back-callback flags (ApplicationInfo's and ActivityInfo's `enableOnBackInvokedCallback`): the application's, unless an
  activity says its own. An `<activity-alias>` takes its target's, as the framework reads the attribute for activities
  only (AppInfo's manifest pass for the launch APK, `ManifestProperties.backInvoked` for the others, and
  ShadowSimPackageParser's `addBackInvoked`). `testapks/manifest-fixture` checks them with Main, Alias and the application
  set differently; without `addBackInvoked` the Main and Alias facts fail. Split APKs' activities get none: only the base
  APK's manifest is read.
- `Host.recordIfRunning` (issue 1079): a window's display list is recorded at the end of its traversal, where
  ViewRootImpl draws it (`ShadowSimViewRootImpl.draw`), so its views' draw code runs inside the Choreographer's frame. On a device
  the whole frame (callbacks, measure, layout, draw) is one message of the main looper, before any the frame posted. The
  loop renders only once the looper has nothing due, and the recording used to happen there, after those messages:
  Compose lays out a node whose size cannot change its window's in the draw (`AndroidComposeView.dispatchDraw`; a text
  field in a fixed-size `ComposeView`), so an effect the recomposition started read the `TextLayoutResult` of the text
  before, and `getCursorRect` threw. A View's `onDraw` came after a message posted beside its `invalidate()` too.
  `Host.render` still rasterizes in the loop, and shows a window as its traversal recorded it (`HwRenderer.recording`), even
  when it is dirty again: a view that invalidates itself in `onDraw`, or from a message its `onDraw` posts, would
  otherwise draw twice a frame. That change has the next vsync's traversal. A window dirtied outside a traversal is
  recorded by `render` as before. Checked by `scripts/frame-order-check.sh` on `apksim://frame-order` (`ci-smoke.sh`) and, in
  a test run, which always drew in the traversal, by `FrameOrderTest`. Not compared with a device here: the issue's log
  from an emulator gives the order for the text. A message that removes, moves or hides a view before the loop renders
  discards that view's display list, which the recording refers to: the frame had a hole where the view was, and the
  rest of the window as before the message. `View.cleanupDraw` tells `ViewRootImpl.cancelInvalidate`, and through it
  `HwRenderer.lost`, so `render` records that window again: the change shows one frame early, and the views it dirtied
  draw a second time in that frame, as before 1079. A device shows the frame as it was before the message. A Compose layer
  released in such a message (a composition disposed) is the same: `GpuRenderNode.discardDisplayList`, which app code's
  `new RenderNode` gets, marks every window recorded and not yet shown, since a node does not know its window (`?move=layer`).
  In a session over the test app's tabs, scrolls, a popup and a bottom sheet (~1,470 frames) no such message came, so no window was
  recorded twice. Anything that hears of a frame from its view's `draw()` is now told before the messages posted earlier
  in that frame: `ShadowSimSurfaceView` notified its callbacks there and does so before the draw instead (media.md).
- `Host.dispatchOnDraw`: each window about to be drawn (in its traversal, or by `render`) gets `ViewTreeObserver.dispatchOnDraw`, as from
  ViewRootImpl.draw, which never reaches its own call here (its surface is not valid). Without it `OnDrawListener`s
  never ran, and androidx's ComponentActivity, whose `FullyDrawnReporter` (`ReportDrawnWhen`) waits for one, never
  called `reportFullyDrawn`. Running instances only: a test run does not draw frames through Host. Checked by
  `apksim://fullydrawn` (`baseline-profile-check.py`).
- `TestActivities.ShadowSimActivity.recreate` (running instances only; test runs keep Robolectric's):
  `Activity.recreate()` relaunches the activity as the `recreate` command does, through a configuration change on
  that one activity (`Host.recreate`, `DeviceControls.recreate`), then `Host.arrange`. Robolectric's own
  `ActivityController.recreate()` leaves the new window detached and then waits for its focus, so even one call
  threw a NullPointerException in `windowFocusChanged` and ended the app (issue 410: an in-app theme switch).
  Calls while one is pending for that activity are one relaunch, as on a device, and relaunches run one at a time
  (`runRecreate`: one asked for while another runs, the new activity's own from onCreate included, waits in a queue
  and is posted once that one is done; an activity destroyed since it asked is skipped). The test app's
  `apksim://recreate` (`RecreateActivity`: "Recreate twice", "Recreate from onCreate", "recreate: instances N, live
  1") is checked in `ci-smoke.sh`. The relaunched activity is made through the app's `AppComponentFactory` on API 28+,
  as at launch, so a constructor-injected one survives it (issue 867: apksim's `ActivityController`; the test app's
  `apksim://injected`, checked across `size` and `recreate` in `ci-smoke.sh`).
- **Callbacks once and in order** (issue 1845): whatever an activity does in a lifecycle callback, each one comes once,
  none after its finish but those of its end, and it is destroyed once. The order is that of ActivityThread and TransactionExecutor
  (android-16.0.0_r1): one that finished in onCreate or onRestart is not started, and is destroyed without onStop; one that
  finished in onStart, onActivityResult or onNewIntent is not resumed; a stopped one gets onRestart and onStart before
  the results that wait for it, and then onNewIntent, also in another process of the app. To the system an activity that is made again is the same one, so a finish() of the old instance,
  during the relaunch or later, ends the new one with the old one's result, as do finishAffinity() and finishAndRemoveTask(), with what they end beside it (storage-and-device.md), and finishActivity() of the old one ends what was started for a result of the new one's. What the old one starts is the new one's too, which hears of its result (`Launches.start` on ART), and a `navigateUpTo()` of the old one is the new one's (`Launches.goesUp` there); `recreate()` does nothing once it has finished.
  On the default engine: `ActivityController` (robolectric-overrides.md, change 9) and `TestActivities.madeAgain`. A guest's window on the desktop is made
  again with another controller, which `Host.relaunchDesktop` puts in the `place` that all its instances share, for `AppTasks.now`; an old one that an app leaks keeps no other, and `startDesktop` finds the caller by it (checked by `scripts/shared-jvm-check.py --isolation`).
  Before, a relaunch lost such a finish, and one that had finished in onCreate was still started, resumed and shown.
  After a relaunch in which it finished, those below are not arranged at once (`DeviceControls.recreate`): they come up with its result and what it started, and not before.
  On ART (`Framework`, `Launches`, `Screen`): a finished screen waits in `closing` while the starts in `pending` run first. A
  start that clears the task, or comes back to an activity below, destroyed the same screen, and `closing` destroyed
  it once more: androidx threw "FragmentManager has been destroyed" from onDestroy of a splash screen that starts the
  next activity with NEW_TASK | CLEAR_TASK and finishes. `Screen.ended` marks one that is destroyed, and `Screen.place`,
  which the instances of one activity share, leads from an old one to the one there now (an old one that an app leaks keeps no
  other). One whose configuration changed while it was covered is made again when it comes back, and not if it finishes with
  the one above it. An app that comes back from the home screen for a start stays stopped until the start has its place
  (`Behind.back(Runnable)`): one that gets the intent has onRestart, onStart, onNewIntent, onResume, and one that the start
  covers is not resumed first. Behind the lock screen the app stays stopped and gets the intent there, with no other callback until the
  unlocking (AOSP 16's `ActivityRecord.deliverNewIntentLocked`, `Launches.renew`), as on the default engine. On ART results wait for the unlocking too; the default engine gives those that wait with the intent. With an activity over the lock screen
  (phone-home.md) one that gets it is started first, as in front, and resumed after it, also one that the lock screen covers once those above it are gone: that
  one is stopped then, as AOSP 16's `TaskFragment.resumeTopActivity` resumes the next one whatever it says of the lock screen (`push-check.py --only locked`). Not done: `open`, and `am start` over adb, bring the app to the front before they start
  anything, on both engines, so there a resumed activity is paused for the intent. On the default engine an app that stays
  hidden behind the home screen gets an intent of its own start while it is stopped (`Host.deliverToRunning`), also in another
  process (the stand-in says with the intent whether it comes back: `AwayActivity.onNewIntent`). `isDestroyed` is true from onDestroy on (it was true in onStop).
  The test app's `apksim://order?order1.resume=clear,finish` (`OrderActivity`) says in the log what each activity got;
  checked by `LifecycleOrderTest` on both engines, by `ci-smoke.sh` in a running app, by `LauncherTest` on ART for a tap on the icon or a notification and an intent behind the lock screen, and
  for a new intent in another process by `app-processes-check.sh` on the default engine and `art-processes-check.py` on ART.
  In the smoke check, each `open` in the log starts a case. The driver waits for the app to settle between actions and for
  `logcat off` to reach the Docker log before comparing the whole sequence. A timed read once stopped at the old instance's
  `destroy*` and counted the new instance's callbacks against the next case.
- `TimeTick`: ACTION_TIME_TICK (registered receivers only) from Host's loop at each minute of `SimClock`'s clock; not under `--snapshot` (issue 109).
- `Crashes`: uncaught exceptions in running instances, as RuntimeInit's KillApplicationHandler (issue 104). The JVM
  had no default handler, so ThreadGroup printed "Exception in thread" and the app ran on: kotlinx.coroutines hands a
  coroutine's exception to the thread's handler itself (traced: `propagateExceptionFinalResort`, ThreadGroup, no
  default; AndroidExceptionPreHandler does nothing past API 27), and a crash reporter passing it on to the handler it
  found (none) left nothing at all. Main sets `KillApplication` as the default before any app code: `E
  AndroidRuntime: FATAL EXCEPTION: <thread>` (the main looper's is `main`), `Process: PKG, PID: N` and the stack through
  android.util.Log (`adb logcat`; stderr too when logcat is off), then exit 10 (RuntimeInit's System.exit(10); warm,
  the client's). An app's own default handler replaces it, as on a device; one that passes the exception on reaches
  it. An exception leaving the main looper (Host's loop, the first activity's start, the Application's construction,
  attachBaseContext and onCreate (SimRunner, TestActivities), and app code a command's lifecycle transition runs:
  `Crashes.app` around restart, recreate, process-death, configuration changes, home/resume, memory, `Host.arrange`;
  the command, menu item or adb shell call is answered `error: app crashed: ...` first; a command's bad arguments stay
  `error:`/usage answers) is logged
  first, as the device's pre-handler does, then goes to the thread's handler, and the process ends even if that
  returns (the main thread is dead on a device). Not a device's: an app thread whose exception reaches the app's own
  non-passing handler is not logged (no pre-handler for JVM-dispatched exceptions). apksim's own threads (every thread
  apksim starts is named `apksim-...`: keep it so for new ones) are printed and end alone, as before; every other
  thread is the app's (not judged by the exception's stack, which may be a JDK one or have none). The adb log's tee is
  put back in front of ShadowLog.stream before logging, and stderr gets the crash whenever Log.e failed. `--jvm -Dapksim.crashes=log` logs and runs on (the
  main loop too), to look at a broken screen. Logging and each cleanup step are best-effort (an OutOfMemoryError may
  be the crash) and `Standby.haltNow` always halts with 10 (`ci-smoke.sh` crashes the app with its heap full), the client told first; `-Dapksim.crashTest.failCleanup=true`
  makes the cache save throw, to check it. Test runs install nothing: AndroidJUnitRunner's handler
  (MonitoringInstrumentation's, set in its onCreate) logs and the test goes on (`UncaughtExceptionTest`).
  Once committed to exit, `Crashes.terminate` clears a pending interrupt once. Otherwise the decoder can still
  have a response queued when the crash bundle takes its HAR snapshot, and `FlightRecorder.awaitSaves` can
  return before a previous save finishes. Leave the flag clear for the standalone HAR flush in `Standby.haltNow`
  too. Later interrupts and the existing time limits still apply (including 30 s for earlier saves).
  `python3 scripts/crash-capture-check.py` runs the handler in disposable JVMs with a blocked decoder and save
  worker, reads the files after exit 10 and checks that log-only mode keeps the interrupt.
- Fatal signals (a JVM crash in native code, issue 523): the launcher gives every launch that is not serve's or beam's
  `-XX:ErrorFile=STATE/tmp/PID/hs_err_pid%p.log` (its scratch: writable under the sandbox, kept until the next launch's
  sweep, which also covers a warm launch's standby, whose PID is the instance's) and `-XX:OnError` running `apksim
  --crash-summary FILE 134` (awk only, inside the JVM's crash handler, after the report is written): stderr gets
  `[apksim] exit 134: native crash: SIGSEGV in LIBRARY (FUNCTION)`, the first 15 lines of the report's `Native frames:`
  and `Java frames:`, and the report's path. It also prints the first `siginfo:` line with `si_addr` mapped through
  `elf-modules` when possible (issue 848). `CrashCheck` covers a fault in a different library from the instruction. A fault within 64 KB of the report's `sp`, in the guard pages at the low end of its `Stack:` range, is worded `native crash: stack overflow (SIGBUS) in ...` by both (issue 876; native.md "Stack overflows in ELF code").
  134 is the abort() the JVM ends with (a launch with core dumps disabled
  would end 1; serve's, which sets `APKSIM_NO_CORE`, reads the report itself in `Session.explainExit`, as beam does
  from its scratch, and words its end message and log the same way: `Crash.hsErrReason`). A warm launch's client
  exits 134 as well. A signal HotSpot does not handle (SIGKILL) leaves no report, and a native abort
  has `bionic.c`'s line instead (which stays silent after a summary: the summary leaves `crash-reported` in the scratch
  folder, `APKSIM_SCRATCH`, and the abort handler looks for it, since HotSpot ends a fatal error with abort()). The hook
  is set only when ROOT and STATE are made of `A-Za-z0-9_./+@:,=-` (OnError goes through `sh -c`; HotSpot expands `%`).
  An address in a library the ELF loader mapped is anonymous memory to the JVM (a bare `C  0x0000007000004608`): the
  loader appends `BASE SIZE lib/ABI/NAME.so` to `APKSIM_SCRATCH/elf-modules` as each library loads, and the summary
  names the address `lib/arm64-v8a/NAME.so+0xOFFSET` (checked by a library whose JNI function writes through NULL).
  With an APK library in the crash it also prints the last missing functions native code called (three at most, the
  last one first) and the imports nothing implements of the crashing library and of the one that imports the last one called, from
  `elf-called` (mapped memory, so a call costs no file write) and `elf-missing` (`native/crashnotes.c`, beside `elf-modules`), plus on macOS any W^X `mmap`/`mprotect` refusal or active `mprotect` that stripped execute permission from that library's code pages (`elf-wx`, issue 1289; `CrashCheck`); and on any crash this run's known gaps
  (`known-gaps`, written by `KnownGaps`). A call before the crash is a lead, not proof: another thread may have made it.
  If the app had not drawn yet (no `first-frame` file), such a crash also suggests `--engine droidsim` (launch.md "Other engines").
  Where native code had wanted OpenGL ES that this Mac has no library for, or one that does not load, the line names that instead (`apksim gles install`, or the folder and the reason), drawn or not:
  `elf-gles`, written at the first call that failed for it (`crash_note_gles`). A native abort's line is followed by the same.
  SIGSYS, which HotSpot does not handle, ended the process with no line (issue 914: a library's own Linux system call;
  macOS takes the call's number from x16, where Linux code leaves anything). `crashnotes.c` handles it on
  macOS: `[apksim] exit 134: native crash: SIGSYS in lib/arm64-v8a/NAME.so+0xOFFSET: the library makes Linux system calls
  itself ...`, the known gaps, then `abort()`, so the status is 134 cold and warm (before, 140 cold). Go's, `svc #0` in the library's code,
  are rewritten at load and answered (native.md "Libraries that make their own system calls"); this is what is left,
  an `svc` with another number or in code made at run time, and one whose x16 happens to hold a macOS number still does something else unseen.
  Serve's and beam's reports are read by Java without that list: an app library's frame there is still an address. No flight-recorder bundle is written for a JVM crash (nothing is left to write
  it: only Java crashes, `Crashes`, save one). Checked by `kill -SEGV` of an instance (cold, warm, serve).
- `Watchdog` (`--timeout SEC`: 124; `--anr-timeout N`, default 5, 0 off: 11 with every thread's stack, docs/exit-statuses.md):
  `Host`'s loop calls `Watchdog.turn(firstFrame)` at a turn's start and after `pace`, and `idle()` before `pace` parks, so a thread
  waiting for a message is never late; `hold()`/`release()` bracket the host-owned commands (`Watchdog.hostOwned`: shot,
  wshot, record, rec, memory, selftest, diff, debug). A `settle`/`wait-tree`/`wait until` is answered between turns, so no hold. Off
  with `--debug` (`-Dapksim.debugInfo`) and a `jdwp` `--jvm` (the launcher adds `-Dapksim.anrTimeout=0`); at least 30 s
  through the whole turn that draws the first frame (#952, cold translation runs on the main thread). Ends with `Standby.haltNow` (no lock the stuck
  thread may hold). Both are read after the hand-off, so warm launches take them. Checked by
  `scripts/check-exit-statuses.sh` (which also holds the exit line of a crash over a library that did not load to that library's reason) on the test app's `apksim://anr?kind=sleep|spin&ms=N` and a first screenshot blocked on a pipe for 2 s with a 1 s limit.
- `Exits`: why a running instance ends, one `[apksim] exit N: REASON` line on stderr for every way (issue 116: a
  process ended 0 with nothing in the log). The last activity finishing names it and the call, with the stack of
  the code that made it (`finish`, `finishAffinity`, `finishAndRemoveTask` shadows in `TestActivities.ShadowSimActivity`,
  back included); the window closing, `quit`, `--exit-after-first-frame`, the launcher's client going away (130) and
  crashes (10) say so. Host's loop ends only once no activity has been left for `Exits.LINGER_MS` (1 s) of real
  time, the app running meanwhile: a device's process lingers, and a hand-off that finished first and started the
  next activity from a posted message or coroutine exited 0 before it landed. The app's own `System.exit`,
  `Runtime.exit` and `Runtime.halt` go here through the translator: logged with the code and caller, and that code
  reaches a warm launch's client (the standby's shutdown hook sent 0 for every exit, and a halt sent nothing: 134).
  `Process.killProcess(myPid())` and `sendSignal(myPid, SIGNAL_KILL)` end a running instance with 137, as a device
  kills the process (Robolectric only recorded the pid and the app ran on; test runs keep that). The test app's
  `apksim://exit?kind=finish|affinity|handoff|exit|halt|kill|restart|restart-kill` does each (`ci-smoke.sh`). An exit or kill within 1 s of a start of one of the app's activities that has not landed yet (no resume since), or with an AlarmManager alarm for one of them due within 5 s after it (or at most 1 s before it; `Restarts.alarmLine`, on `SimClock` time), is the app restarting its process (`Restarts`, issue 658: ProcessPhoenix and the like): `[apksim] restart: the app started .Act (NEW_TASK|CLEAR_TASK) N ms before CALL, restarting its process; ...` comes first, and the app is launched again as a new process (docs/restart.md; "An app's restart" below). Running instances only. `-Dapksim.traceExit=true`
  still prints every thread's stack at a JVM shutdown.
- `ShadowSimProcess` (test runs too; `Exits.ShadowKillableProcess` extends it): `Process.myPid()`, the running process's
  entry and `Os.getpid()` are this process's pid, as native getpid() says (they were 0), and the four start times are
  SystemClock's at the launch (0 made a startup SDK report the uptime as a cold start). Set at the start of
  `setUpApplicationState`, so a warm launch's are its own and not the standby's, and before the first permission is granted: Robolectric keeps
  grants by pid. `/proc/PID/cmdline` of that pid (or `self`), opened by an app's `File`, `FileInputStream` or `FileReader` of a String, is a file with the
  process's name (`SysFiles.map`; on a Mac libdevicepaths): crash SDKs tell the main process by it, and in the Linux image it named the JVM. Native code there
  still reads the JVM's. `stat`, `status` and the rest: storage-and-device.md "`/proc`". `getElapsedCpuTime` is read when asked (about 10 ms the first time, then 0.1 ms) and includes the JVM's start, a
  standby's too: what apps use is a difference.
- Screenshot tests (docs/snapshots.md): `Snapshot` (`--snapshot`: CPU-only drawing, carets drawn and not
  blinking; headless running instances' carets are steady too, `-Dapksim.caretBlink=true|false` decides for any running instance, read when a caret is made, on the launcher's warm list), `SimClock` (`clock`, `--clock`), `ImageDiff` (`diff`), and in `Host` the
  `settle` idle signal and `restart`.
- `ShadowSimMagnifier` leaves the floating lens hidden. Android's two-coordinate `show` calls the four-coordinate
  overload, which the shadow skips. Without a compositor the popup's buffer queue returns a null surface, so
  dismissing it after a failed pixel copy used to crash text selection. Checked by `apksim://exit?kind=magnifier`.
- `ShadowSimWindowlessWindowManager`: a view in a `SurfaceControlViewHost` is added as a window with no input channel, as
  Robolectric's session has none to give; adding it used to end the app ("Adding window failed"). The view is attached
  and laid out, but gets no touches, and nothing composites its surface package into another surface. A headset's panels
  are the exception: they get their touches and are drawn (xr.md).
  On ART, `SurfaceHosts` attaches a `Win` on the creating looper. It stays out of the window stack, so it cannot
  take focus or appear in screenshots. Since no display traversal reaches this root, an invalidation reaching it
  or a canceled pre-draw queues a traversal one frame later on that looper. `WindowsTest` checks coalescing,
  invalidation during drawing and release before the retry. Relayout updates its root and release detaches it. A local surface package
  holds its own reference to the host. Releasing the package leaves the host alive.
  Checked by `SurfaceControlViewHostTest` and ART's `WindowsTest`.
- `ShadowFastRipple`: forces the SOLID ripple with software animation. The patterned ripple's per-pixel shader
  cost ~15 ms a frame, and its render-thread animation never finished, because there is no native looper.
- `ShadowUiThreadVectorAnimations` (running instances only): an AnimatedVectorDrawable (a framework indeterminate
  ProgressBar's spinner, checkbox and switch transitions) animates on AOSP's UI-thread animator, as the framework
  does for a software canvas. Its render-thread animator advanced only in frames the main thread drew anyway (HWUI
  has no render-thread vsync here), so a spinner turned for ~250 ms after its screen opened and then stood still,
  and `settle` answered "settled" (found by `idle-zoo-check.py`'s `progress`). The shadow is on
  `VectorDrawableAnimatorRT`'s start/reverse, which switch the drawable over (`forceAnimationOnUI`) before it has
  started: a shadow on AnimatedVectorDrawable itself made its natives, bound straight to libandroid_runtime, answer
  0. A ProgressBar stops its animation once not visible, so a stopped activity's spinner draws nothing. `settle`
  names what wants a frame when it can (`Host.frameWantedBy`: "a spinning ProgressBar #id at X,Y", else the
  running animators). Test runs keep Robolectric's behaviour; `-Dapksim.uiVectorAnimations=false` turns it off (launches cold).
  `ci-smoke.sh` checks the spinner keeps `settle` from answering.
- `ShadowRepeatingAnimator`: a ValueAnimator's `INFINITE` repeat count is kept in running instances and with
  `--realtime-clock`, where frames come at vsyncs. Robolectric's shadow makes it 1, so an endless View animation
  stopped after two cycles. Default test runs keep that cap: their unpaused Choreographer would never let the looper
  go idle. `-Dapksim.repeatForever=false` keeps the cap everywhere (docs/conformance.md, cause 4).
- ProcessPhoenix 3 runs its helper activity in a second process on Android. Here its first call to kill the old
  process ends the helper too. `Host.start` calls `Restarts.beforeCreate` to record the first target it carries
  when the PID matches, even if the original start of the helper has expired. The test app's `apksim://exit?kind=phoenix`
  delays delivery past one second. The smoke test uses a marker file to check that the launcher came back.
- ART guest timers use JDK queues and daemon threads owned by `GuestThreads`.
  Shutdown cancels each timer and interrupts callbacks already running. `Bridge.fromHost`
  registers a timer callback under the worker lock before it enters guest code, so a task
  taken from the queue just before shutdown cannot slip into a replacement guest.
  `ThreadTest` blocks inside a task and checks interruption, cancellation and late dispatch.
- **ART launcher with declared processes**. The main process owns the launcher. Commands keeps Home
  and the watch crown there even when the top activity belongs to a child. While the launcher is
  visible, inspection and input follow its rendered frame. Permission requests still go to the owning
  process. A relaunch delivers onNewIntent in the child's VM. After the last child activity finishes,
  the parent handles prompt cleanup and shows the launcher. `remote_launcher` in scripts/art-processes-check.py
  checks Home, nodes, Resume and Back.
- **ART app restart** (`AppRestarts`, `Main.launch`, [limits](../restart.md#opt-in-art-engine)). A main-thread
  kill from ProcessPhoenix with the current PID and a launcher intent, or an exit after a pending explicit
  launcher task reset, unwinds past the guest exception bridge. The main loop builds a fresh VM from the
  original APK. A named `DataSlot` retains its lock across save and restore. For temporary data, materialize
  in-memory preferences and stream the writable filesystem through a delete-on-close file before database
  cleanup. Keep the control socket and watchdog. Complete already dispatched waits with an error and ignore
  stale looper wakeups. A `FutureTask` can catch the restart signal, so the main thread checks it again
  before dispatching more work. A late exit callback from a discarded guest has no effect. On failed
  shutdown or a blocked WAL checkpoint, release the named slot and leave its last image untouched.
  `DataSlotTest` checks both transfers, those failure paths and the loop guard.
  `ArtMaestro` keeps the soft keyboard enabled by launcher flag across guest changes. When the
  dispatched command gets `failed error: app restarted`, it accepts delivered input once and
  retries reads on the same socket. `python3 scripts/maestro-restart-check.py --engine art APK`
  checks both a delayed exit and a button that sets a launcher alarm and exits inside the tap.
  `scripts/art-corpus.py --sample-activities` drives the real `apksim://exit?kind=phoenix` link so the helper
  receives the caller PID and intents. It checks for a restart, launcher frame and activity on the original
  connection. `--direct-activities` reproduces the missing-extras failure from launching that helper alone.
  `--trusted-arm64` turns on offline translation for the ARM64, NativeActivity and sample native surface
  fixtures only. `--require-all` still fails on code-free manifest input and guest exceptions, including the
  library fixture's expectation of a default-engine provider setting. The interpreter leaves that setting
  unchanged. `ResourcesTest` checks selection on the code-free launch-priority fixture.
- **An app's restart** (`Restarts`, issue 658, docs/restart.md): `Restarts.started` (every `execStartActivity` of one
  of the app's activities) and `resumed` keep the last start that has not landed; `Exits.appExit`/`killed` call
  `Restarts.exiting(CALL)` before the exit line. Within 1 s of such a start (or with such an alarm, `Restarts.alarmLine`) it prints the restart line and, by
  `-Dapksim.relaunch`: nothing more for `off` (`--no-relaunch-on-exit`) and `session` (serve and beam set
  `APKSIM_RELAUNCH=session`; `Session.restart` launches the next instance, serve-and-beam.md), else `Standby.relaunch`:
  an adopted standby sends the client `R` + the state and halts (launch.md "Warm launches"), a cold JVM `execv`s the same
  `java` with its own input arguments (RuntimeMXBean), class path and `Main.launchArgs`, plus `-Dapksim.restart=STATE`
  (`nativeExec` in standby.c sets FD_CLOEXEC on every descriptor from 3 up, clears the signal mask and sets APKSIM_T0,
  so Timing counts from the restart). No shutdown hooks run on either path: what they would save is flushed first
  (`SlotDevice`, `ClassCache`, `Net`). STATE is `slot=NAME;control=PORT;at=X:Y;shown=1;float=on|off;adb=PORT;times=T1:T2`, with `update=ID` ahead of it once `adb install` put another build in place (and `stopped=1` for no activity), `stop=ID;stopped=1` for `am force-stop`, and `fds=N:N` after it for the adb sockets handed over (adb.md) (the launcher passes
  `APKSIM_RESTART` on only if it is made of `[a-z0-9=;:.-]`): `Storage.dataDir` takes exactly that slot (waiting up to
  10 s for its lock, and refusing one outside the launch's `--data-slots` name), `Host` skips `--fresh`, `SlotDevice`
  the `--sdcard-file` and `--setting` seeds (not `--data-file`, written again), `LaunchBroadcasts` its broadcasts, `AppInfo` `--activity`, `Main` binds the
  kept control port for `--control auto` and adb port for `--adb auto` and `emulator` (any port if it was taken meanwhile) and `SimWindow` opens at the old content
  origin (`nativeRestartPlacement` and `nativeSetOpenOrigin`, subject to screen limits. Only a visible canvas
  window sets `shown=1` and comes back in the background without activation). More than `Restarts.MAX` (3)
  restarts within 60 s, `apksim replay`, `--network record` and first-frame launches are not launched again. Checked:
  `scripts/restart-check.py` (cold and warm on the Mac: same port, PID kept cold and new warm, slot and a file kept
  under `--fresh`, the guard, the opt-out; a windowed launch by hand: `at=512:65` carried over two restarts) and
  ci-smoke's `restart-once`. Not done: the started intent is only named (the launcher intent is what starts); control
  state set after the launch is not replayed; the flight recorder starts empty; crawl.py
  and fleet.py treat the relaunched app as the same instance without knowing it restarted.

- `NativeVsync`: Host's vsyncs for native code: AChoreographer's callbacks on the main thread (native.md `alooper.c`) and the pictures a native window has queued
  (`NativeWindows`, native.md "Native EGL"). What is asked for here counts as a pending vsync wherever the loop looks at the Choreographer's (`vsyncWanted`). The turn that
  reaches the line first makes each window's next picture the shown one (`latch`), then steps the clock, draws, and runs the callbacks last, with the line's exact time on
  System.nanoTime(). A callback asked for during the step is for the line after (`servedMs`: without it one line was served twice, 1 ns apart).
  Callbacks taken by a turn that threw before it ran them are asked for again (`turnThrew`; only with `-Dapksim.crashes=log` does the loop go on): an engine
  that asks for its next frame only from the last one's callback, as Flutter's does, stopped drawing for good.
- One clock reading (`turnNanos`) says whether a turn has reached the display's vsync, for the app's clock and for native code alike. Read twice, a turn that a wake
  began microseconds before the vsync could serve native code and use the vsync up, and the Java Choreographer's frame waited for the next. A vsync that came during a
  turn begun before it runs at once in the next turn (`paceInner`), where it was skipped before. From the code: neither was reproduced.
- A ready descriptor on the main thread's ALooper wakes the loop (`NativeLoopers.post`). Before, its message waited for the next frame line while anything animated:
  2.3 ms at the median and 7.9 at p90 on the Flutter fixture's list, now 0.03 and 0.08, and a Flutter frame needs three or four of them one after another. So the loop
  turns between two lines, and a timed drag's move goes out only on a turn that reaches one (`moveDue`).
- *Unbuffered touches*: a view that called `requestUnbufferedDispatch` for the touch (a FlutterView does) gets a timed drag's moves 3.5 ms after each vsync, as a device
  hands them over when its screen reports them. An engine that asks for a frame when a move arrives otherwise drew every second one: LocalSend's list was on pace for 47%
  of its frames with moves only at the vsync, for 98-99% with this. Read once after the DOWN; views that did not ask get their moves at the vsync as before.
  The request is forgotten before each DOWN, as ViewRootImpl does before each event: one made on a MOVE (a FlutterView makes them) otherwise held for the next gesture,
  whichever view of the window that was on (`native-pace-check.py --case touch`).

- On a Mac, `--jvm -Dapksim.nativeUptime=true` keeps Android uptime close to Darwin
  `CLOCK_MONOTONIC`, the clock that `clock_a2d` in `native/bionic.c` gives native Android code.
  `NativeUptime.seed` sets the origin before the process start times. The clock catches up before
  providers, before Application.onCreate, before `LaunchBroadcasts.send` and the first activity, and
  on entry to the frame loop. Otherwise time spent preparing the process counts against timers posted
  during startup or in the first activity's `onCreate`. Before input, Host advances past any lag
  beyond the time it can replay (idle sleep plus the normal 50 ms catch-up limit). A stall during
  dispatch stays visible to `idleWait` only while `NativeUptime.lagMs() > MAX_CATCH_UP_MS` (so when
  uptime is ahead after a fast transition, the excess is still dropped normally instead of replaying
  in 50 ms steps). The clock never moves backwards. Two side effects: a timer posted after blocking
  work in the same callback can fire early on the next catch-up, and Darwin's `CLOCK_MONOTONIC`
  counts host sleep so pending timers fire on wake (Android's `uptimeMillis` excludes deep sleep).
  Default launches, Linux and instrumentation retain their usual time base.
  This is an opt-in cold launch setting. `scripts/native-uptime-check.sh` checks process start,
  a slow `Application.onCreate` followed by an activity `postDelayed`, an Application deadline and
  time after a 750 ms main-thread stall (with an upper bound in default mode proving stalled time is
  still dropped). After a stall, time beyond the normal catch-up window is advanced in one step.
  Frames missed during that time are not replayed.

## Rules
- Robolectric's looper clock has **1 ms resolution and drops fractions**. Always advance by whole ms (see
  `Host.run`).
- **Nothing but Host's loop may move the clock in a running instance** (except the opt-in `-Dapksim.nativeUptime=true`
  startup catch-ups before providers, `Application.onCreate`, broadcasts/first activity, and loop entry). Robolectric's SystemClock.sleep moves it by
  the time asked and returns at once, from any thread; Host never gives that time back, so app timers fire early by
  as much, and a worker polling with SystemClock.sleep raced the clock minutes ahead (an app's 10-minute inactivity
  CountDownTimer fired after ~30 s, most likely this). `ShadowRealSleep` makes it a real sleep outside test runs; on the main thread it also moves the clock by the time
  slept (Host's loop cannot meanwhile, and a deadline loop there would never end), which Host then does not add again. `stats` clockAheadMs
  shows drift; `scripts/timer-check.py` checks it.
- Vsync uses `ShadowChoreographer.setPaused(true)` + frame delay 1 ms. The loop only advances the clock to 120 Hz
  grid lines while a frame is wanted (`lineAtOrBefore`). Unpaused Robolectric vsync spins forever on infinite
  animations. So `Host.run` pauses it before anything there runs the main queue: `setQualifiers` does (Robolectric's
  `changeDisplay` ends in `idle()`), and an Application whose onCreate had posted a frame callback that posts itself
  again (a performance SDK's frame-rate monitor) kept the launch there for good, a black window and one busy core
  (issue 1149; checked cold and warm with the test app's `frame_monitor` feature, test-app.md, and through `recreate`,
  `process-death`, a rotation and a dark-mode switch, which find it paused). Nothing between onCreate and `Host.run`
  runs the queue. A standby's warm-up does with it unpaused, but holds no app code. Test runs without
  `--realtime-clock` still hang on such an app (instrumentation-tests.md). Line k is at k * 1000 / hz ms rounded down, and `ms * hz / 1000` rounded down is not its inverse (8 ms
  gives line 0): until 2026-11-05 the loop took the line it stood on for the one before, waited for a line already
  passed, and spun the main thread for the rest of every frame (a core, headless, whenever anything animated).
  `lineAtOrBefore(ms, hz)`/`lineAfter` are exact for every rate (checked for 1-120 Hz). On the 120 Hz grid, `paceInner`
  aligns real-time wakes to the exact nanosecond grid (`k * 1e9 / 120`, avoiding the 9 ms quantization step while the
  looper clock still advances whole ms) and uses `parkPrecisely` (kernel park for most of the interval, finishing the
  last ~0.25 ms without macOS's ~0.5-1.5 ms timer-coalescing overshoot) while animating.
- Native code gets a vsync's time on CLOCK_MONOTONIC, converted from System.nanoTime() (`alooper.c` `from_java_time`), never the app's uptime: on a Mac the two host
  clocks differ by the time it has slept, and the app's own is a third. Java's `Choreographer` still hands out the app's clock, which only moves with the loop.
- Phone, foldable and tablet report a 24 dp status bar (taller for a top cutout) and 24 dp gesture-nav inset (Robolectric's `SystemUi`, set
  in `SystemBars.apply`; desktop and TV have none; `--status-bar`/`--nav-bar` and `bars` override it per bar, and a bar
  the app hides reports 0), and `useDeviceGestureThresholds` replaces Robolectric's 16 dp touch slop with the framework's 8 dp.
  Without them layouts sat 26 px higher and every drag scrolled 16 px short of the emulator.
- WindowMetrics' insets (`currentWindowMetrics.windowInsets`, `maximumWindowMetrics`) have the same bars and the skin's cutout
  as the window's root insets, hidden bars too (`ShadowSimWindowMetricsController`, `SystemBars.into`): Robolectric's window
  manager leaves them empty from API 33 on. Made only when an app asks for the insets; other displays have none. A test
  run starts with no bars. On ART, `Configs` takes visibility from the activity's own window while
  preserving the sizes for `getInsetsIgnoringVisibility`. An application manager has no window from which
  to take visibility. `DisplayDetailsTest` sets the bars on both engines and `WindowsTest` checks both managers.
- The default display's DisplayInfo (`org.robolectric.shadows.ShadowSimDisplayManagerGlobal`, in Robolectric's package
  because `addDisplay` and `changeDisplay` are package-private): mode id 1 (0 means "no preference" in
  `preferredDisplayModeId`), HDR capabilities with no HDR type, type INTERNAL, FLAG_SECURE, FLAG_SUPPORTS_PROTECTED_BUFFERS and
  FLAG_TRUSTED, the vsync offset and presentation deadline of the emulator. Each DisplayInfo is completed on its way in, so no
  listener hears of an extra change and a standby has done it before the launch; flags are added once, and only
  missing values are filled, so what a test sets through `ShadowDisplay` stays. What changes the display's qualifiers says how far
  it is turned (`setQualifiers`), and night mode, a locale (`overlay`) or the app's grammatical gender
  (`ShadowSimGrammaticalInflectionManager`) leaves it alone: Robolectric works the rotation out from the
  shape, and a listener heard that one first (issue 1847; `DisplayDetailsTest`, and `adb-check.py` in dark mode). `scripts/stub-census.sh`
  fails for a direct call of `RuntimeEnvironment.setQualifiers`. A quarter turn's one `onDisplayChanged` comes before the app's resources have
  the new configuration: a listener reads the new rotation from the display, and the old orientation from `resources.configuration`. On ART
  both are new by then; a device promises no order. `Display.getShape` is made when asked
  (`SkinShape.shape`: the skin's rounded rectangle, a watch's circle, else the rectangle). Not simulated: product information and the
  display topology (null, as their documentation allows), HDR output, a mode to switch to.
  The one mode says 120 Hz, the rate frames are drawn at (`Features.displayHz`), and the presentation deadline follows from it; until 2026-12-21 it said Robolectric's 60, and an
  engine or a list sized its work for frames twice as long as they were. A cap (`--max-fps`, `maxfps`) skips frames and does not change it, and neither does a
  window on a slower monitor. A test run still says 60, as the emulators do.

## Animated drawables in headless ART

Drawing skips pixel work on a dry traversal. Drawables.nextFrame visits displayed children
and schedules the ticks for animated vectors, movies, rotation, fades, transitions and ripples.
FramePacingTest checks an indeterminate ProgressBar, a movie inside a layer and inset, and
an animated rotation. Each keeps settle busy, goes quiet when hidden and resumes when shown.

ART resolves a `restart URL` link before closing the old activity stack and starts the replacement
root synchronously. A queued start would leave the stack empty when the main loop checks for exit.
AdbTest checks the restart and a rejected link.
