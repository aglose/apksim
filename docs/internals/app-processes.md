# An app's other processes (`dev.apksim.AppProcesses`, issue 877)

With `--processes declared`, each process an app's manifest names with `android:process` is an apksim instance of its own:
headless, started the first time something calls into it. Off by default: then each hook is one check
of a flag of `AppProcesses`, and it starts no thread, process or connection. The class and the `PendingIntent` shadow are still loaded.

**How a process starts.** The launch's instance is the app's default process. `AppProcesses.start` runs the launcher again
with `--process FILE`, the options that say what the device is (`SHARED`; a new option of that kind goes there) and the
APK it runs itself. Saved options and the default device profile are left out (`--no-defaults`): a saved `--fresh` would
empty the data under the running app, and what they say of the device is in `SHARED` already. FILE, in its scratch
folder and deleted once read, holds the process's name, the data slot, the clock's offset (or the instant it is frozen at), the app's uid, its splits, the permissions it holds and the
default process's binder endpoint, whose key must not be on a command line. On a Mac the launch is taken by a standby when
there is one. Its output is printed with the process's name in front (`[:remote] ...`).

**What differs in it.** `Storage.dataDir` answers the default process's slot without taking its lock, and `SlotDevice` reads
the slot's settings but never writes them, the cookies or Health Connect's records. `SimKeyStore` reads the keys again
when another process has saved some, and changes them under a file lock. The uid and the process name are set in `ShadowSimProcess.starting`, before any
code of the app's, and `ShadowSimActivityThread` supplies that name before `mBoundApplication` exists and corrects
`mBoundApplication.processName` before `AppComponentFactory` and `Application`'s constructor run (`ShadowSimActivityManager`
does the same for the initial `getRunningAppProcesses` entry), so `Application.getProcessName()`,
`ActivityThread.currentProcessName()`, `ActivityThread.getProcessName()`, `Process.myProcessName()` and
`getRunningAppProcesses()` all report the process's name before `attachBaseContext`. `AppInfo` lists only the manifest receivers of this process, and `InstallState.installProviders` makes only
its providers, after the others' are registered as remote: one's onCreate may ask for another process's. Once they are up, before `Application.onCreate`, it calls the default process (`ready`), as a device
publishes providers then: a service asked for waits for the main thread, and so for onCreate. When the default process ends,
so does it.

**Calls.** Each process hands out one binder (`Node`, over `RemoteBinders`) for binding, starting and stopping services,
getting a provider's binder and sending broadcasts. Both engines use the same Java class, `BinderLink`, for sockets,
keys and frames. Each refuses a caller whose uid is not the app's: another app (`--peer`) shares the connection. The default process also keeps the list of processes, routes broadcasts and starts activities.
Processes then call each other directly.

- Services: `away` finds the ones another process runs, in `ShadowSimContextImpl`'s start, stop, bind and unbind. The
  service's process binds it as any service (`BoundServices`) and calls the client's `Bound` back. A process that ends
  gives onServiceDisconnected, and a binding with BIND_AUTO_CREATE starts it again after a second, as ActiveServices does,
  unless it ended four times within a minute. One without the flag starts nothing: it is made when the process comes up
  (`bindIfWaiting`), and ended with onBindingDied when the service is destroyed under it. The bindings of one connection
  share what it was last given (`Bound.active`), so a second one calls nothing back. stopService goes the way of the starts before it, and waits for its answer.
- Providers: `RemoteProviders.Remote`, as for another app's, without the checks between apps. A provider with
  `android:multiprocess="true"` is made in each process that asks for it.
- Broadcasts: to every running process, and to a manifest receiver's, which is started for an explicit broadcast (for any,
  below target 26; for any of `am broadcast`'s and `--broadcast`'s, which stand for the system). An implicit one with an
  action under `android.` stays in the process that sends it, as each instance sends its own. `ShadowSimPendingIntent`
  routes a broadcast PendingIntent (alarms, a notification's buttons), which Robolectric gives to this process alone.
  Another app's (`system broadcast`) comes to the default process, which hands it to the others' exported manifest receivers (`fromPeer`).
- Notifications and channels are the app's, whichever process makes them (`ProcessNotifications`): a change goes to the default
  process, which shows them, and from there to the others; a process that starts is given those there are before `Application.onCreate`.
  When two change the same one at once, the default process's order counts: a process keeps its own change until that is acknowledged: as it attaches, for one the default process had by then. The foreground
  services' notifications of a process that ends go with it.
- The device (`ProcessDevice`): a control command or `settings put` that changes it in the default process is given to each other
  one, with a `toggle` resolved, and done there as a control command. A process that starts later gets the last of each kind: in
  the file it starts from for settings and where a launch option says the same (they win over the launch's own), else as commands once it is
  attached. A new command that changes the device goes in `forOthers`.
- `ContentResolver.notifyChange` reaches the observers in every process (`ShadowSimContentResolver`), through the default one.
  Not for `content://settings`: each process keeps settings of its own and tells its observers itself.
- Jobs: the process that schedules one keeps it, and when it is due it runs in the process its service declares, started for it
  (`BackgroundWork.run`, `AppProcesses.runJob`), which is told the job's namespace too, as a JobInfo does not carry it. The service asks the scheduler for each
  enqueued item and reports completion through the same binder as the end of the run (run number, then work id for
  completion). The run is over for the queue when that end arrives, before the service's process has its answer, so what is enqueued from then on
  is the next job's (`ShadowSimJobScheduler.over`). Not done: `jobFinished` there does not wait for that, so work enqueued here in the moment between them goes with the job. If its process dies, outstanding items go back before those still waiting. One whose process ends first, or that throws as it starts there, runs again after its backoff. `jobs`, `services` and
  `alarms` answer for every running process, each other one's after its name (`[:remote] 77: ...`), and `jobs run ID` finds the job.
- A PendingIntent in a Parcel takes its intents, kind, code and flags along, and the process that reads it makes it again
  (`ShadowSimPendingIntent`). Robolectric writes only its number in a list of the writing process's. A mark comes first, so
  that an app without the option (`--peer`) skips what it does not use and gets null, and one with it knows a PendingIntent that has none, which is null to it: its number is of another process's list.
- Activities: the default process has the one stack, as the system has on a device. For an activity another process declares,
  `Host.start` puts a stand-in there (`AwayActivity`), and that process makes the activity itself (`AwayActivities`). Starts,
  launch modes, results and Back to the home screen are then decided as for any activity. The stand-in passes on what it goes
  through: its state (resumed, paused, stopped), new intents, results, its finish. A pause or stop is told at once, as it comes before the next start, and a pause is waited for (`AwayActivity.onPause`, 500 ms at most, as AOSP does; its answer has the pause's number, so a late one to an earlier pause or stop does not count); what is
  resumed, and the order, once the stack is arranged (`arranged`). In the other process `Host.arrange` gives each activity its stand-in's state instead of working one out, and with none of them in view the process is in the background (`Host.processState`), as the default one is with only stand-ins in view (`AwayActivity.alone`). One that is not resumed there has no window focus (`AwayActivities.behind`), as another process's window may have it, and neither has one whose stand-in has lost it to a window over it (`FOCUS`: apksim's file chooser). What is picked for it is read from the default process (`PickedFiles`, which the other processes have as a remote provider). An activity that finishes there is paused, sends its result, and the stand-in finishes with it.
  One that starts another there asks the default process, with a number for its request, and the answer comes back under that number.
  The app's `ActivityLifecycleCallbacks` in the default process hear nothing of a stand-in (`unseen`).
- Their picture: that process renders its windows as it always does, with nothing where none is, and the raster thread copies each frame into
  a file both have mapped (two pictures: the one being read and the newest). The default process copies it into a bitmap that the stand-in
  draws, never one that a frame may still be rasterized from (`AwayActivity.Picture.show`), and unmaps the file as the stand-in is destroyed. The other process lets go of it with its last activity (`AwayActivities.ended`). A frame is for the activity in front as it is recorded (`AwayActivities.drawn`), not as it is ready, and says whether what is below shows, by the theme the activity has then. So a no-history activity that starts one there finishes with its first picture, if that covers it (`AwayActivity.covers`). It also says which others of the process are in it and whether they cover what is below, as one of them may never have a frame of its own (`AwayActivity.ready`). There is one dim layer, as in one process: a picture has its process's in it, so that one hears when a window above dims (`AwayActivity.dimmer`). One that a newer one overtakes is dropped, never the last. Until the first one the activity below stays in view, paused, and a launch has had no first frame yet (`Host.awaitsPicture`: `--shot`, `--exit-after-first-frame`), and it shows
  around a dialog.
- Their input: Back, keys, text and the wheel go to the process as the window's own events (`Host.goesAway`), touches as the stand-in's view gets them. A frame also says where the activity's windows take touches (`Host.awayTakes`: nowhere with `FLAG_NOT_TOUCHABLE` or before its first picture, only inside with `FLAG_NOT_TOUCH_MODAL`): others go to what is below the stand-in, and windows with `FLAG_WATCH_OUTSIDE_TOUCH` hear of them (`Host.OUTSIDE`; those of the process that gets the touch from that process itself). In the process, what is asked after input waits until that input is done (`Host.awayActivities`), so an activity has all that was typed as it pauses. Keys do not: a device gives no window below the focused activity the focus either (`DisplayContent.mFindFocusedWindow`).
- The commands that read or act on what is shown (`AwayCommands.theirs`: `nodes`, `tap-text`, `ui`, `ui-tree`, `viewtree`, `windows`, `insets`, `a11y`,
  `recreate`, `backgesture`, whose `target` is home or an activity by what is below here) go to the process whose activity is in front (`Host.awayTop`), behind the input sent to it, and its loop answers as it answers a
  client. `wait until` and `wait-tree` go there with the time that is left, and end here when that process has not answered `Host.AWAY_LATE_NANOS` after it (`settle` too). When the screen passes to another process before the answer, the
  command is asked again of that one, or here (`AwayCommands.inFront`). `settle` waits here for the first picture, asks the other process, whose last
  picture must have gone out too, and then waits for that to be drawn here. `ui tree`'s revisions are far apart from process to process
  (`Inspect.ownRevisions`), so that a client which follows the screen never takes one for the other's. A new command that looks at views goes in `AwayCommands.READS`.
- The display (`DeviceControls.tellDisplay`): after `rotate`, `size`, `device`, `fold`, `skin` or a drag of the window's edge each process is told what it is now
  (`display-as`, one command for all of it), and one that starts later has it before its first activity.
- The system bars: each turn the other process compares what its front window asks for (hidden bars, dark icons, behaviour) with what it last told, and
  the stand-in's window asks for the same (`SystemBars.ask`), so the default process draws and swipes them as for any activity. A swipe that brings them back is a touch, which both get.
- A permission request goes to the default process as the stand-in's own (`Permissions.askThere`): the prompt, the `permission` command and the launch's
  policy answer it, and all processes have what it grants.
- What a process asked of the others before it ends itself goes out first (`sendPending`), and what it asked of the default
  process before it kills that (`kill`): a restart helper's start is there when the kill comes, which the default process
  does right behind it, so it is launched again (`Restarts`). The kill names that start (`Restarts.pending`), which
  may have come up by then.
- The run ends with the status of a process that took the last activity with it (`AwayActivity.lost`): 10 for a crash, as when
  all runs in one, also in the `onStop` or `onDestroy` after it finished if that comes within the second the run lasts then
  (`Exits.LINGER_MS`), and 1 for a process that did not come up. One killed by another of the app's processes does not count. With other activities on the stack the app runs on.
- The clipboard is one (`ProcessClipboard`): a copy goes to the default process, whose order holds, and from there to each, and
  so to the Mac's. A process that starts has it before `Application.onCreate`. A clip over 4 MB
  stays in its process, with a line in the log (a device takes less than 1 MB).
- `Process.killProcess` of another of the app's processes, `getRunningAppProcesses` (preserving each peer's reported
  importance and process state: the default process's current `Host.processState()` — republished when the default
  process hides, locks, resumes or empties/populates its activity stack — and for declared child processes
  what their stand-ins say (`AwayActivity.states`): `PROCESS_STATE_TOP` with an activity in view, `PROCESS_STATE_CACHED_ACTIVITY`
  with only stopped ones, `PROCESS_STATE_SERVICE` without any, matching `getMyMemoryState` in each), and permissions granted or
  revoked while it runs (`Permissions`).

**Checked.** `scripts/app-processes-check.sh` (ci-smoke's device leg) with `testapks/process-fixture`: what a device
guarantees across processes, with a third process of a full name, early process-name checks in `Application`'s static
initializer, constructor and `attachBaseContext`, sibling importances in `getRunningAppProcesses` / `getMyMemoryState`
(including `home`, child reattach while behind home, `resume`, `lock` and `unlock` transitions, and an activity of a child in front),
a kill, the device changed while they run and before one starts, and no process left behind. Activities there: results both ways, launch modes, an intent for a stopped one and for one behind Home, a dialog, a kill, the colours on the
screen, touches with one and two fingers, the wheel, text, keys, Home, another theme and Back, the commands that read the screen, the display, the bars, a permission, the clipboard, a crash of the only activity, one of these as it is destroyed, and a restart helper.
The fixture requests `ACCESS_NETWORK_STATE` for the call to `getActiveNetworkInfo()` in
`App.device` at startup. `scripts/art-check.py` also checks its first frame offline in the
single-process interpreter, where an undeclared permission fails at that call.
Not covered there: the limit of four ends within
a minute, cookies, Health Connect and `--network replay`. In the same leg, `scripts/vpn-live-check.sh` checks
that `SHARED` carries `apksim.vpn=false` to the `vpn-fixture` app's `:vpn` service. Without it the child starts a real
tunnel even when the launch disabled VPN support.

**Cost.** With the option off, 12 interleaved cold launches of the test app on Linux took as long as main's in the same
259 MB, and on a Mac mini M4 warm launches took 256 ms as main's did. Its cold launches took about 5 ms more of 675 (48
interleaved rounds, 95% interval 1 to 10 ms). Another process is a JVM: 400 to 490 ms to start on that Mac, about 70 ms
from a standby; 1 s and 190 MB resident in a 4-core x86-64 Linux container without a startup cache. The pages it shares
with the first are counted in both.

**Not done.**
- A call that comes back while its caller waits runs on another thread, not on the waiting one as the kernel's driver has it:
  a monitor the caller holds is then a deadlock (`DeepBinder` in the fixture, which only the ART engine passes). A pipe
  cannot be sent.
- The picture of a process has all its visible activities, so a stand-in below another of its process draws nothing (`AwayActivity.inAnother`). With a see-through activity of another process between two of them, the upper one's picture has the lower one in it, and hides the one between.
- The commands that read the screen ask one process, the one whose activity is in front. Where that leaves touches to an activity of another process beside it (`FLAG_NOT_TOUCH_MODAL`), a device's accessibility reports both; here `nodes`, `tap-text`, `ui` and `wait` do not see the one beside it. `tap` reaches it.
- `ui names`, `ui recompositions` and `ui attributes` switch only the process whose activity is in front; `--ui-inspect` at launch switches them all.
- Of an activity in another process: `screenreader`, `debug layout`, the ARTEMIS helper and the events of `events` see the default process's windows alone. The keyboard that apksim
  draws (`keyboard soft on`) does not come up for its text fields; typing works.
  `getTaskId`, `isTaskRoot` and `getAppTasks` there see that process's activities alone; removing the task or bringing it to the front is for the whole of it (`tellTask`), and so is `navigateUpTo`, which waits for the default process to say whether there is such a parent (`navigateUp`, `NAVIGATE_UP`; ART's `upInHub`, `UP`). The history of a touch (`getHistorySize`) is not passed on.
- `process-death` makes an activity of another process anew without its saved state.
- The flight recorder: a recording has neither the `tap-text`, `clear-text`, `replace64` and `recreate` that such an activity's process
  answers nor its state in a checkpoint, so a replay differs from there on. All that is typed there is left out (`FlightRecorder.passwordFocused`), as only that
  process knows whether the field takes a password.
- A command to another process's activity, and its answer, is an error when it has more than about 8 million characters (`BinderLink.MAX_TEXT`), on both engines. (ART's control port takes no line of more than 65536 characters: only a test's `executeShellCommand` gives a longer command there.)
- ProcessPhoenix's activity runs in the default process, whose end it brings about (`Restarts`).
- When its process ends, an activity finishes with RESULT_CANCELED. A device makes one that had stopped again when the user returns to it.
- Alarms and jobs belong to the process that makes them: they end with it, another process's JobScheduler does not list or
  cancel them, and two processes that schedule the same id have a job each. Cancelling a PendingIntent, or
  changing its extras, does not reach the copies other processes were given, and an old copy sent back brings the old extras.
- A notification detached from its foreground service (`STOP_FOREGROUND_DETACH`) still goes when the service's process ends. One
  over 8 MB as a Parcel stays in its process, with a line in the log.
- Changes to the device that do not go through the default process's commands: `mic`, `watch`, `ble`, `health`, network rules, `screenreader`, `memory`, a setting or radio the app itself
  changes (`Settings.System.putInt`, `BluetoothAdapter.disable()`).
- `Application.onConfigurationChanged` and a service's: apksim calls neither in any process, only the activities'. The
  resources have the new configuration. The launch's theme, locale and font scale come after `Application.onCreate`, also in
  the default process.
- `autofill` without an argument answers for the default process, and `autofill fill` hands a sign-in to that one alone. The owner's saved one is looked for in each
  process, unless `--no-autofill`; `autofill on|off` reaches them all.
- Ordered broadcasts (they arrive as plain ones).
- A provider of another process that is asked for in `attachBaseContext`, before any is registered, is made in the asking one.
- Cookies and Health Connect records a process other than the default one writes are lost when it ends.
- `--network replay` works in each, but answers repeated requests in order per process. `--network record` and
  `--network-unmatched fetch:` are refused, as each would write the file.
- The data folder's path differs between the processes (each has a link to the slot in its own scratch folder). Either
  path opens the same files.
- `isolatedProcess` runs in the declared process, not isolated. Control commands and `logcat` over adb are the default
  process's.
- A `--plugin`'s service is found from the default process only.
- Another app's broadcast to a receiver that another process registered while it runs, and the URI grants of one: they stay in the
  default process. The others know no other app, so such a receiver cannot answer it.
- Test runs (`--instrument`), beamed instances, `apksim os` (it starts its apps with `--processes one`) and `--record*` options.

## The ART engine (`dev.apksim.art.ArtProcesses`)

With `--engine art --processes declared`, each process has its own JVM and interpreter. Without the option, or if the
manifest names only one process, `vm.processes` stays null. `scripts/art-processes-check.py` checks the class log, thread
dump and listening ports for both cases.

- **Launch and exit.** The default process runs the same Java executable with `--headless --no-activity --process -`.
  A private pipe supplies the process name, device state and Binder endpoint. Its key never goes on disk or on the
  command line. The child checks its parent PID on startup and halts when its connection to the parent closes. The parent
  checks the PID against the process it started. The main thread, watchdog and shutdown hook serialize on the shutdown
  lock. The parent tracks children until OS exit, even after Binder disconnects. If a child survives both waits,
  `DataSlot` refuses to overwrite the previous slot. `DataSlotTest` covers the race and the surviving child.
- **Instrumentation.** With `--instrument --processes declared`, `InstrumentationRun` creates a hub after choosing
  the manifest and before starting the application. The scanner and ignored tests start no processes. The hub and
  the guest's private files last for one test method or for the class if it has shared fixtures. Children load only
  the target APK. The last test closes the hub after its listener callbacks and before the guest threads and database.
  A surviving child stops the run before a worker can accept another unit. Closing a hub unregisters its shutdown
  hook so the worker can collect the old guest. The default engine's test restriction above still applies to it.
- **Clipboard.** The default process holds it (`Clips.current`, `Clips.set`). The others ask it each time and hear of a
  change. A copy too large for a transaction stays off the clipboard, with a line in the log, as on the default engine.
- **What an activity there asks of the hub.** A start, its end and `navigateUpTo` go to the hub's main thread (`onHub`), which does
  them in their order, also while it waits for a process (`awaitChild`): the hub sends a tap or a callback and waits until
  that process has done it, and the process may wait for the hub meanwhile, as `navigateUpTo` does for its answer. Without
  this, an Up button in another process would stop both until one gives up. They then come where
  an activity of the default process would have asked, within its callback. What fails among them fails on a turn of its own,
  not in what the hub waits for. `going_up` in `art-processes-check.py` goes up from a
  process to the default one, and the other way round. The parent in `:web` finishes when it receives the result
  and intent. The check uses `--launcher` to keep the hub alive until its output thread has copied both lines.
  Without it, a slow reader lost the last lines at exit. The case without a parent still checks that the app exits.
- **Parcel bytes.** `Parcels` keeps the cursor apart from the written size. A seek past the end raises
  the reported size until the cursor comes back. A write there must fit the existing capacity.
  A short read stays put. A read across a live object advances but returns zero or null, and a write
  across it throws. These rules, the UTF-16 terminator and array padding follow the API 37 measurements
  in `ParcelBufferTest`. Only the default engine reads its old Java stream format.
  Strong binders and raw descriptors have 24-byte slots. A binder also has a four-byte stability word.
  The handle and descriptor tags distinguish those slots from the four-byte markers for platform
  objects (including typed `ParcelFileDescriptor`s). Only a whole slot with its side entry carries
  a reference through `appendFrom` or Binder. Truncating the slot releases the entry, even if the same
  bytes later become visible again. `ParcelDescriptorTest` checks mixed descriptor transfers and failed
  overwrites. Marshalling a live slot fails with the error for its tag, even when a binder token
  stands for a pending intent. Raw and typed descriptors give the same descriptor error.
  A peer copying just the first integer of a live pending intent gets zero. Only the pending intent
  reader consumes that lone zero as a missing token, leaving the next field intact. A full null
  binder still takes 28 bytes. `ParcelRoundTripTest` checks both forms, ordinary binder reads and a
  binder list and value across processes.
- **Calls.** `ArtBinders` keeps guest handles and proxies over `BinderLink`. With nested calls enabled, a callback in a
  synchronous call chain runs on the waiting thread, so it can take a monitor that thread holds. `linkToDeath` connects
  even for a proxy that has never been called. The recipient gets the dead proxy if it implements `binderDied(IBinder)`.
  A Parcel duplicates a descriptor and closes its copy when recycled. A separate connection carries a pipe's bytes.
  Provider calls release their temporary request and reply descriptors even on failure. A remote job closes the
  dequeue reply once the delivered intent has its own copies. If a job or provider reply fails partway
  through decoding, the reader releases the copies it already made. A pending intent keeps its copies only
  once every intent in the token has decoded. If a pipe writer cannot get a descriptor, its copy closes
  immediately so the last writer can still signal EOF. Replacing or truncating parcel data
  closes the discarded descriptors and leaves the reader's copy open (`ParcelDescriptorTest`).
  A duplicate made from a file stream keeps its guest path and access mode when it crosses Binder.
  The file owner applies append on every write, even if the sender's offset was zero. A positioned write
  keeps the shared position even beyond EOF (`DescriptorStatusTest`). The Binder pipe relay waits for
  space or data independently of guest nonblocking flags. Short nonblocking `writev` calls up to 4096
  bytes must fit in full (`ParcelDescriptorTest`). Stopping a remote
  service sends only its resolved class name so no unused descriptor from its intent reaches the receiver.
  Each frame carrying pipe ends owns them until the receiver claims them on its stream sockets.
  The receiver acknowledges delivery after decoding, including one-way calls and discarded replies.
  A failed send or disconnect also releases unclaimed ends. Ordinary calls use the original frame format.
  `ArtPipeTransferTest` checks that the last writer still signals EOF after a rejected or abandoned transfer.
  `ParcelRoundTripTest` checks clip data, grant flags, job content triggers, network requests and byte
  estimates locally and through the Binder encoder.
  The Mac sandbox blocks outbound TCP in offline and replay runs. Each JVM then binds a Unix socket in a private
  directory for the launch. The endpoint ID replaces the TCP port in the message and the key check stays the same.
- **Files.** The default process keeps the guest file tree. Other processes use `ProcessFiles` to open handles there.
  Writes are visible immediately and open files survive deletion. The default process closes the handles when their
  process exits, including a process that died before publishing its providers. SQLite opens the host file in each JVM.
  Before saving a slot, SQLite recovers hot rollback journals and completes WAL checkpoints, including databases
  opened only by a killed child. A recovery or checkpoint failure leaves the previous slot image intact.
- **Components.** The same process rules as above apply to services, providers, broadcasts, jobs, notifications,
  permissions and Keystore keys. Provider clients keep the authority with the remote binder for `call` and `applyBatch`.
  `Providers.findLocal` checks the provider's process before consulting the cache or creating an instance,
  including when another process requests its binder. Only `android:multiprocess` allows a local copy elsewhere.
  In single-process mode `vm.processes` is null, so the old check in the remote routing code missed first use
  (`ContentProviderStartupTest`, issue 799). A call to an enabled provider whose process cannot run in this mode
  returns null, while an unknown authority still throws. `FrameworkCompatibilityTest` checks both with the
  process fixture, whose local provider asks for the remote one during startup.
  Service callbacks use a fresh registration number on the process binder after each bind. Unbind and death remove
  that registration and its death listener, so a delayed callback cannot reach the next binding.
  The scheduling process keeps the work queue. A remote `JobService` calls back on each `dequeueWork` and
  `completeWork`, so a running service sees later enqueues. Each enqueue copies its item, and each delivery gets a new
  number. On retry the scheduler puts uncompleted deliveries ahead of waiting work in their original order and
  increments their delivery counts when it hands them out again. An empty queue ends the run only after all deliveries
  are complete, settling synchronously so an immediate `enqueue` starts the next job. `jobFinished(params, false)` ends
  the job and drops any remaining work (periodic jobs stay for their next window without it); `schedule` and an
  `enqueue` with a changed `JobInfo` replace the job and carry outstanding deliveries (first, keeping their delivery
  count) then waiting work to the replacement; `completeWork` from a cancelled, replaced or finished run returns
  cleanly (`JobsTest`, issue 1851). A remote `jobFinished` queues its reply before returning, so `sendPending` can flush
  it if the caller immediately kills its process, and the scheduling process settles `ENDED` synchronously before the
  next `enqueue` can join the finished run (`app-processes-check.sh`). Releasing the service still runs on the main looper.
  The scheduling process sends trigger URIs and deadline status with each run. Stops use the scheduler's
  callback binder and run number so an old stop cannot cancel a replacement. Connectivity loss respects
  the service's retry decision. Retried jobs keep their original trigger URIs ahead of subsequent changes.
  Completion, cancellation and scheduler death release the service and watch.
  Deleting a channel removes its posts and their owners from the hub's startup snapshot, including when a
  channel group is deleted. The fixture's `DeepWork` screen checks the snapshot in a new process and exercises
  late enqueues, retry, stale and duplicate completions, cancellation, replacement and connectivity loss.
  The hub checks the 8 MiB limit before saving posts. An oversized replacement removes the old post
  from peers. During startup the child fetches each change separately before its main looper handles live
  updates. `DeepNotifications` checks three 6 MiB posts and a 9 MiB replacement. Before this change
  the combined reply exceeded Binder's 16 MiB limit and the new process could not attach.
  An encoded pending intent can also exceed this limit even when the raw parcel fits. Check the side
  objects before awaiting an acknowledgement. The size check releases its temporary pipe endpoints
  immediately. Even a nested intent over the Parcel size limit stays local without failing the post.
  A failed send clears only the matching pending sequence
  so the process can receive the next update to that key. If an attachment has already closed,
  a starting process skips that post and continues with the remaining snapshot entries.
  `deviceChanged` forwards the last change of each kind to running processes and to one that starts later.

- **Activities.** The default process keeps a Screen for each remote launch, tagged with a unique id
  and the process Binder. Only the child runs the guest lifecycle. It keeps the id across recreation,
  asks the hub to resolve subsequent starts and returns the result by id. The hub serializes screen
  requests with device updates. Each request runs on the child's main looper. Only the hub main thread
  holds its ANR timer while waiting for a bounded child startup, screen, service stop or job reply.
  The child keeps its own timer. With a two-second timeout, a 2.6-second child Application startup
  used to trip the hub at the screen reply. `python3 scripts/art-processes-check.py watchdog` checks
  that the hub survives and a subsequent stalled child input still trips the child's watchdog. Frame notifications
  invalidate the hub, which reads a raster on demand in chunks of at most a million pixels. The hub
  writes screenshots and handles host commands. The child gets input, inspection and permission
  commands. Grants propagate back through the hub. Rotation, fold posture and bars replay as absolute values.
  For a translucent activity, the child reports its theme after creation and sends just that activity's
  windows on transparent pixels. The hub draws visible layers from back to front. Pointer down and wheel
  hit-test from the front, and the first accepting window owns the gesture. A child with a non-modal
  window can dispatch ACTION_OUTSIDE and still pass the press on. Settle checks the visible processes'
  timers and frame state. Movie capture replays child display lists without drawing the guest a second time
  and flushes before closing the process coordinator. A secure layer suppresses the whole movie frame.
  `remote_activity`, `remote_dialog` and `covered_activity` (one under a dialog is started again after Home and over the lock screen: `Framework.restart`) in `scripts/art-processes-check.py` exercise these windows, input,
  permission grants across Back, the first picture, crash status and exit. `--es KEY STRING` puts a string
  on the launch Intent, including the fixture's request to open two dialogs.

**Checked on macOS.** `scripts/art-check.py` runs `scripts/art-processes-check.py` on Unix with SQLite (JDK 22+).
It runs `app-processes-check.sh` on ART and checks adb and control with an empty activity stack. The process fixture's
`Deep` and `DeepBinder` activities check shared files and SQLite, provider clients and extras, Binder exceptions,
a Messenger, death recipients, nested calls from worker and main threads, and pipes. The script checks that no children
survive quit, SIGTERM, SIGKILL during or after launch, a crash or a timeout. It also checks that TCP endpoints listen only
on loopback and reject connections without the key. On macOS the offline and replay cases exercise nested calls
and pipes with no TCP listeners. `process-fixture-test.apk` checks a provider at application startup, a bound
service and a child writing the same files the test sees. The script checks two fresh guests, process-free listing,
child shutdown between worker units and rejection of incomplete coverage or replay results.

On macOS the launcher owns the private Binder directory up to exec. The owning JVM
registers it for removal before parsing options. It passes the original PID and directory
inode to its children. After a forced kill a surviving child reparented to launchd can
remove numeric socket entries in that same directory. This is best effort. No process
sweeps other launches' directories. SIGKILL bypasses JVM shutdown hooks.
On timeout or SIGTERM, a shutdown hook removes temporary SQLite files after stopping
children. It does not save the dying guest over a persistent slot.

**Limits specific to ART.** ART supports nested Binder calls and pipes. The activity limits below replace those of the default engine.
- Instrumentation refuses persistent slots. For an app with secondary processes, `--instrument --processes declared`
  also refuses `--coverage` and `--network replay`. Children do not report hits or replay misses to the test runner.
- Inspection and keyboard input target the foreground activity. The shared script runs the same
  in-app checks on both engines. ART has separate driver checks (`ART_ENGINE=1`).
- `FileChannel.lock` does not hold between processes, and a FileObserver hears only its own process's changes.
- A descriptor has an independent offset after transfer. A descriptor for a deleted file cannot be sent.
- A Keystore key made in another process loses its creation details in `KeyInfo`. Files shared to `/sdcard` are visible
  across processes, but MediaStore listings are local to each process.
- Not run on Windows or Linux.
