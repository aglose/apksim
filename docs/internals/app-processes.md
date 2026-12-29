# An app's other processes (`dev.apksim.AppProcesses`, issue 877)

With `--processes declared`, each process an app's manifest names with `android:process` is an apksim instance of its own:
headless, with no activity, started the first time something calls into it. Off by default: then each hook is one check
of a flag of `AppProcesses`, and it starts no thread, process or connection. The class and the `PendingIntent` shadow are still loaded.

**How a process starts.** The launch's instance is the app's default process. `AppProcesses.start` runs the launcher again
with `--process FILE`, the options that say what the device is (`SHARED`; a new option of that kind goes there) and the
APK it runs itself. Saved options and the default device profile are left out (`--no-defaults`): a saved `--fresh` would
empty the data under the running app, and what they say of the device is in `SHARED` already. FILE, in its scratch
folder and deleted once read, holds the process's name, the data slot, the clock's offset, the app's uid, its splits, the permissions it holds and the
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
  (`BackgroundWork.run`, `AppProcesses.runJob`), which is told the job's namespace too, as a JobInfo does not carry it. One whose process ends first, or that throws as it starts there, runs again after its backoff. `jobs`, `services` and
  `alarms` answer for every running process, each other one's after its name (`[:remote] 77: ...`), and `jobs run ID` finds the job.
- A PendingIntent in a Parcel takes its intents, kind, code and flags along, and the process that reads it makes it again
  (`ShadowSimPendingIntent`). Robolectric writes only its number in a list of the writing process's. A mark comes first, so
  that an app without the option (`--peer`) skips what it does not use and gets null, and one with it knows a PendingIntent that has none, which is null to it: its number is of another process's list.
- What a process asked of the others before it ends itself goes out first (`sendPending`).
- `Process.killProcess` of another of the app's processes, `getRunningAppProcesses` (preserving each peer's reported
  importance and process state: the default process's current `Host.processState()` — republished when the default
  process hides, locks, resumes or empties/populates its activity stack — and `PROCESS_STATE_SERVICE` /
  `IMPORTANCE_SERVICE` for declared child processes, matching `getMyMemoryState` in each), and permissions granted or
  revoked while it runs (`Permissions`).

**Checked.** `scripts/app-processes-check.sh` (ci-smoke's device leg) with `testapks/process-fixture`: what a device
guarantees across processes, with a third process of a full name, early process-name checks in `Application`'s static
initializer, constructor and `attachBaseContext`, sibling importances in `getRunningAppProcesses` / `getMyMemoryState`
(including `home`, child reattach while behind home, `resume`, `lock` and `unlock` transitions),
a kill, the device changed while they run and before one starts, and no process left behind.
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
- An activity declared in another process runs in the default one, and so does any that a service there starts. Its screen
  would have to come from that process, as `apksim os` shows an app's.
- Alarms and jobs belong to the process that makes them: they end with it, another process's JobScheduler does not list or
  cancel them, and two processes that schedule the same id have a job each. Cancelling a PendingIntent, or
  changing its extras, does not reach the copies other processes were given, and an old copy sent back brings the old extras.
- A notification detached from its foreground service (`STOP_FOREGROUND_DETACH`) still goes when the service's process ends. One
  over 8 MB as a Parcel stays in its process, with a line in the log.
- Changes to the device that do not go through the default process's commands: another display (`device`, `size`, `rotate`,
  `fold`), `mic`, `watch`, `ble`, `health`, network rules, `screenreader`, `memory`, a setting or radio the app itself
  changes (`Settings.System.putInt`, `BluetoothAdapter.disable()`).
- `Application.onConfigurationChanged` and a service's: apksim calls neither in any process, only the activities'. The
  resources have the new configuration. The launch's theme, locale and font scale come after `Application.onCreate`, also in
  the default process.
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
  Service callbacks use a fresh registration number on the process binder after each bind. Unbind and death remove
  that registration and its death listener, so a delayed callback cannot reach the next binding.
  The scheduling process keeps the work queue. A remote `JobService` calls back on each `dequeueWork` and
  `completeWork`, so a running service sees later enqueues. Each delivery gets a new number. On retry the
  scheduler puts uncompleted deliveries ahead of waiting work in their original order and increments their
  delivery counts when it hands them out again. An empty queue ends the run only after all deliveries are complete.
  A remote `jobFinished` queues its reply before returning, so `sendPending` can flush it if the caller immediately
  kills its process. Releasing the service still runs on the main looper.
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

**Limits specific to ART.** The shared limits above apply except that ART supports nested Binder calls and pipes.
- Its device has no fingerprint reader. The shared check expects an error for `biometrics`.
- Instrumentation refuses persistent slots. For an app with secondary processes, `--instrument --processes declared`
  also refuses `--coverage` and `--network replay`. Children do not report hits or replay misses to the test runner.
- `FileChannel.lock` does not hold between processes, and a FileObserver hears only its own process's changes.
- A descriptor has an independent offset after transfer. A descriptor for a deleted file cannot be sent.
- A Keystore key made in another process loses its creation details in `KeyInfo`. Files shared to `/sdcard` are visible
  across processes, but MediaStore listings are local to each process.
- Not run on Windows or Linux.
