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

**Calls.** Each process hands out one binder (`Node`, over `RemoteBinders`, whose sockets, key and frames are `BinderLink`, plain Java that the ART engine uses too): bind, start and stop a service, a provider's
binder, a broadcast. Each refuses a caller whose uid is not the app's: another app (`--peer`) shares the connection. The default process also keeps the list of processes, routes broadcasts and starts activities.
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

`--engine art --processes declared` does the same, off by default too, and passes the same script. `ArtProcesses` is null
without the option and for an app whose manifest names no other process: then no class of this is loaded, and there is no
thread, port or process (`scripts/art-processes-check.py` reads the JVM's class log, a thread dump and `lsof`).

- **Processes.** The default process (the hub) runs its own `java` command again with `--process FILE`, a 0600 file with the
  name, the hub's endpoint and key and the device as it is. The child reads and deletes it. A process halts when its
  connection to the hub ends, and the hub ends its children when it closes and in a shutdown hook, before the data slot is saved.
- **Calls.** `ArtBinders` keeps a guest binder's handles and proxies over `BinderLink`, with `nested` on: each call carries the
  chain it belongs to, and one that comes back runs on the thread that waits for its answer. linkToDeath connects first,
  so a process that was never called is watched too. A Parcel holds a duplicate of each descriptor written to it, as
  Android's does, and closes it when it is recycled. A pipe's bytes go over a connection of their own.
- **Files.** The hub has the guest's file tree. Another process asks it for each operation (`ProcessFiles`), and an open file is a
  handle there: both see every write at once, an append is atomic, and a deleted file stays open. The hub closes a process's
  handles when it ends. SQLite opens the host file in each process; its WAL is written back before the slot is saved.
- **Services, providers, broadcasts, jobs, notifications, permissions, Keystore keys** go as on the default engine.
  `deviceChanged` is `ProcessDevice`: the last change of each kind, for the others and for one that starts later.

**Checked.** `scripts/art-processes-check.py`, part of `art-check.py` except on Windows: `app-processes-check.sh` on ART; `Deep`
(files open in both, descriptors, SQLite, exceptions, a Messenger, the death of a process never called), which passes on
the default engine too; `DeepBinder` (nested calls that need a monitor held, also from the main thread, and pipes);
no process left after `quit`, SIGTERM, `kill -9`, a crash, `--timeout`, and `kill -9` as another process starts; an endpoint
on the loopback address that closes on whoever does not send the key. Another process starts in 110 to 130 ms on an M4 Pro.

**Not done on ART**, besides what is not done above for both (the first item there is done here):
- Its device has no fingerprint reader, so there is no `biometrics` command: it answers `error`, which the script expects.
- `--instrument` with `--processes declared` is refused.
- `FileChannel.lock` does not hold between processes, and a FileObserver hears only its own process's changes.
- A descriptor's offset is its own after it was sent, and one of a file that was deleted cannot be sent.
- A Keystore key made in another process loses what its `KeyInfo` says of how it was made. Files another process shares to `/sdcard`
  are there, but its MediaStore does not list the hub's.
- Not run on Windows or Linux.
