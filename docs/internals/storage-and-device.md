# Data slots, external storage, device paths and sysfs files

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## ART package verification

`VerifiedApk` uses Google's `com.android.tools.build:apksig:9.1.1` in a private class loader.
The resource in `art/res/dev/apksim/art/apksig.jar` is the unmodified Google Maven artifact.
`scripts/art-check.py` checks its SHA-256, then runs `VerifiedApkTest` on the sample's fixtures.
The caller chooses the minimum scheme. A verified v1 signature can satisfy a v1 query even when
the target SDK would require v2 at install. The adb installer still uses the SDK verifier.
`Signing` reads installed package metadata and cannot establish whether a file is authentic.

`Recovery` streams the signed part of a guest update through `RecoveryBlock`. Both the first
certificate and the actual signer must have trusted public keys. The JDK provides the PKCS #7
parser and signature implementation. `RecoveryTest` checks listener exceptions, cancellation,
key usage and large packages. The sample's `RecoverySystemTest` exercises the Android entry point.

`HostChannel` opens the backing file shared by a guest file's descriptors. On OpenJDK it disables
interrupt-driven closure of this internal channel. A cancelled verification must leave other readers
of the file working, even after unlink. `GuestFilesTest` checks the interrupt flag and later reads.

## ART guest programs

`GuestSystem` gives `GuestProgram` the parent PATH for the initial lookup. A builder inherits the
guest environment at start until `environment()` takes its snapshot. `which` checks guest files and
`printenv` prints the child's environment. The small `sh -c` subset accepts a literal command with
an optional pipe to `cat`. Only the tokenizer is shared with adb. No host shell runs. `JavaCoreTest`
checks inheritance, guest directories and refused commands. The sample's `OsEnvTest` checks PATH.

## ART settings

DeviceSettings applies validated launch seeds after slot restoration and before application startup.
Each instrumentation VM starts from the launch seeds. A secondary process receives the parent's
current snapshot, including live overrides. Its own launch must not replay stale seeds.
A named slot saves ordinary settings after the GuestFiles stream in image version 2. The checksum
covers both sections and must match before any settings are applied. Images with no settings use
version 1. Older builds cannot open version 2. An unslotted app restart carries just a map of
strings with its transient file image. AppRestarts distinguishes a restart from a new launch
so Main reapplies only live settings to the restored VM. DeviceSettings checks each update
against the slot row and byte limits before publishing the batch. `settings delete` takes a row away, so it reads `null`
(issue 1847), except one that follows the device's state. Deletions are not kept: a slot, a restarted app and another
process have the device's own value again. DeviceSettingsTest checks scale precedence, observers and
live changes. DataSlotTest covers both restarts, repeated opens, corrupt images and fresh slots.

## ART device and service state

- `GuestFiles.freeBlocks` reports the writable part of a 64 GiB device in whole 4 KiB blocks. The 1 GiB
  guest quota includes unlinked files still open. `File`, ARM64 statfs/statvfs and `DeviceStorage` use the
  same figures. A successful `StatFs.restat` replaces the snapshot. A missing path throws and leaves the
  previous figures intact. `StorageManager` resolves paths before matching /data and emulated storage, and
  asks `StorageStatsManager` for the calling UID's cache bytes. `GuestFilesTest` exercises a full volume.
- `Processes` samples the JVM heap once per process memory query. Each occurrence of the current PID
  gets a separate copy. All other PIDs get zeroes, including processes declared by the same app.
- `PhoneWindow` keeps an activity's own window manager. `Configs.refresh` compares pixel size, density
  and rotation to notify display listeners on the selected handler or executor. Removing a listener
  also invalidates queued deliveries. The device has one permanent display. `ArtProps` takes the current
  language from the system resources, independent of the language an app chooses for its own UI.
- `Commands.timezone` also serves `cmd alarm set-timezone` through `AdbShell`, even between activities.
  Each running process applies the new default before notifying registered receivers of
  `ACTION_TIMEZONE_CHANGED`. The launch seed sends no broadcast.
- `Jobs` converts legacy network types to the same `NetworkRequest` that it checks against each radio.
  `JobsTest` checks the reverse conversion too. The kit's `ProfilingTrigger` holds the event and rate
  limit. No profiler runs. Autofill classification data can travel in a Parcel but there is no selected
  service to install it. `MediaSession2` keeps IDs unique until close within one guest, with a fresh
  binder identity for each token. There are no controller connections or cross-process ID checks.
  The ART `DeviceStateTest` checks token and classification data round trips.
- The test app's `DeviceStateTest`, `ServiceAnswersTest`, `SystemServiceManagersTest`,
  `SystemServicesUpgradeTest` and `ServicesUpgradeTest` exercise these paths. The two system bar cases
  in `ServicesUpgradeTest` expect a phone with both bars. Run them with `--status-bar on --nav-bar gesture`
  on ART. `WindowChromeParityTest` checks that instrumentation otherwise starts without bars.

## Code notes
- `Storage`: per-PID scratch under `work/tmp` (swept on next launch) and persistent app data under
  `work/cache/data/<pkg>/default` (or `instance-N` when several run); `--fresh` empties the slot it takes first.
  `--data-slots NAME` takes `NAME-0`, `NAME-1`, ... instead. The launcher and `Storage.slotError` reserve
  `instance`: with `instance-0` held, a second named launch could clear an ordinary launch's `instance-1` and
  `instance-1.device`. Both `peekDataDir` (the early locale read) and `dataDir` check the name and the exact slot
  a restart hands back. Ordinary restarts take `default` or `instance-N` from 1 up, never an old `instance-0`.
  No folders move. `scripts/check-data-slots.py` holds the first slots from another process (CI quick checks).
  `work/` is a checkout's state folder; an installed release's is `~/Library/Application Support/apksim` (a space in
  the path; launch.md "State folders"), and data slots and their `.device/` folders are under its `cache/data` the same way.
  For per-APK training only, `Storage.slotParent` takes a stage directory under `STATE/tmp` from the builder
  (launch.md "Per-APK AOT cache"). A missing or linked stage fails the launch before it can take a saved slot.
  `SavedData`: `data save DIR` clones the slot and its `.device/` folder as a flight recorder checkpoint does (`FlightRecorder.cloneSlot`:
  each database the app has open is held in a read transaction, so its copy is of one commit; on the main thread, after waiting for
  `SharedPreferences.apply()` writes), with `apksim-data.json` (version, granted runtime permissions). It is written beside DIR and renamed. `replace` refuses a folder that has anything but saved data in it, as it puts another folder in its place (ART writes only its two files).
  `--data-from DIR` empties the slot the launch takes and copies that in before `Application.onCreate`, `SlotDevice.take` and the permission grants;
  not again when the app restarts its process, is updated or is force-stopped. Another package's data ends the launch; another versionCode is only
  said in the log, as an update keeps the data. A self-restarted app gets the saved permissions again, as no slot keeps any. Not for `--instrument`. As with
  `--data-file`, preferences that `Application.attachBaseContext` opens are read before the copy. `--setting`, `--sdcard-file` and `--data-file` are applied on top. DIR is its
  owner's alone (0700). A copy that `cp` could not finish has none of the open databases, so it is tried three times and then the save fails. On a Mac the app's sandbox
  does not write in the home folder outside the state folder, so DIR has to be elsewhere, `/tmp` for one (or `--no-sandbox`). Not kept: the activity stack (`rec checkpoint`
  has it), notifications, alarms. AndroidKeyStore keys are in the data folder, so they are kept, in the clear. Other processes of the app (`--processes declared`) may write meanwhile; `notes` says so.
  `scripts/saved-data-check.py` checks it. What ART does is after its data slots, below.
  `Backups`: `data backup DIR [cloud|d2d]` keeps of that copy only what Android's auto backup takes. The framework's `BackupAgent.onFullBackup`
  decides, in the app's own agent where it has one: `dataExtractionRules` (which `ShadowSimPackageParser` reads, as the old parser Robolectric uses does
  not; it reads `localeConfig` too, so `new LocaleConfig(context)` has the app's languages) or `fullBackupContent`, never caches or `no_backup`, 25 MB to the cloud, the lock-screen flag from `isDeviceSecure`. Its native half
  (`FullBackup.backupToTar`) is a shadow that takes the file there and then: what has not changed since, its log included, from
  the consistent copy, a database with its log of then, and what the agent wrote for this backup from its place, by `FlightRecorder.cloneFile`, which holds a database at one commit. So no live file is opened here, whose close would drop the app's locks.
  A log is taken only with its database. The watchdog counts the agent's time as the app's (`--anr-timeout`), and not the copying. The agent gets a plain `Application`, as in a device's restricted mode, unless `PROPERTY_USE_RESTRICTED_BACKUP_MODE` is
  false, but runs on the main thread of the app's process: one that waits for the main thread hangs. The new phone has an ANDROID_ID of its own; `Build.getSerial()` stays the slot's. No permissions, Settings or /sdcard but the app's own external files.
  A launch with `--data-from` on it calls the agent's `onRestoreFinished` before the app's providers and `Application.onCreate`. Not run: a key/value agent
  (one without `fullBackupOnly`), `onRestoreFile`. AndroidKeyStore keys are never taken, so what the app encrypted with one cannot be read on the new phone, as on a device.
  `Context.createDeviceProtectedStorageContext()`'s folder is `<slot>.device/user_de`, and the credential protected one is the app's data folder (Host
  links both; Robolectric's were temp folders of the process, so what an app kept there was gone at the next launch).
  `SlotDevice`: what a device keeps outside the app's data, beside the slot in `<slot>.device/`, taken with the slot
  before `Application.attachBaseContext` (`ShadowSimApplication.callAttach` -> `Host.usePersistentDataDir`, warm or
  cold, together with `Build`/serial, `ANDROID_ID`, and atomic `PackageInfo.firstInstallTime`/`lastUpdateTime` in
  `<slot>.device/install-time` keyed by the APK's content key (from `apksim.cache`, computed once per process) so files
  created in `attachBaseContext` land in the slot, restarts of the same build see one install identity, and changing
  the APK's content advances `lastUpdateTime` without changing `firstInstallTime`; `AppOpsManager` and
  `RuntimeEnvironment.setFontScale` finish once `mBase` is attached):
  `sdcard/` is external storage (`/sdcard`, its public folders such as
  Download inside it, mounted; Robolectric's was two temp folders per process, "removed"; the File overloads too:
  `getExternalStorageState(File)` for anything under it, emulated for it and the app's external folder; it is also the framework's first external folder, `UserEnvironment.getExternalDirs`, whose empty list made `Environment.isExternalStorageManager()` throw, and all-files access is its op's default, so that answers false as on a device: `apksim://slot`'s storage line; `SlotDevice.mount` does all of it for a test run too), and `settings.properties`
  the Settings.Global/Secure/System values that differ from the defaults (by the app or `adb shell settings put`;
  Robolectric's static maps, read every 250 ms from Host's loop and on exit (Host.exit, the warm client hanging up,
  a JVM shutdown hook for SIGTERM and the app's System.exit), as no write hook exists, and written a
  last time by `SlotDevice.close` at the start of `SimTestEnvironment.resetState`, which then ends it: the reset puts the
  defaults back, and a flush after it (the warm client hanging up after Host.run threw) erased the file; not
  animator_duration_scale or font_scale, which `animscale`/`fontscale` own). `app-locales.properties` holds the app-level locales set through LocaleManager, by package. Apps keep a device id in /sdcard and a
  setup-done flag in Settings.Global on purpose; before, every launch lost them. `--fresh`, `ctl.py erase` and serve's
  cleanup clear it with the slot; `--sdcard-file PATH=text:TEXT|BASE64` (repeatable; `SdcardSeeds`, 64 KB a file, 72 KB in all, inline so serve and beam allow it) writes a file into the slot's `sdcard/` before onCreate, over what the slot had; `--data-file PATH=text:TEXT|BASE64` (issue 752; `DataSeeds`, `SlotDevice.seedDataFiles`) does the same into the app's own data, the slot itself, under `DataSeeds.DIRS` (the folders `TabFiles` takes), sharing those limits; unlike the other seeds it is written again when the app restarts itself (the issue asks for it, so the app's own change to the file is undone, except for an explicit task restore via `kill-restore`, which skips seeding); it deletes a preference file's `.bak` and a database's `-journal`/`-wal`/`-shm` first (`DataSeeds.stale`), never writes through a link the app made, and runs in running instances only; what the app reads in `attachBaseContext` comes before it (the slot is not linked in yet), and a preferences file opened there stays in ContextImpl's per-process cache, so `onCreate` misses the seed too and a later `apply()` rewrites the file (from the code, not run; any persisted preference has this limit). Checked: `scripts/slot-check.sh`; (the rewrite after `apksim://exit?kind=restart` and the `.bak` removal included); by hand, the journal and `-wal` removal, the refusals and a linked `files`; not driven through a serve or beam session. Not done: a tab message that relaunches the app in its session (issue 752's second part). `--broadcast 'ACTION;es|ez|ei|el|ef:K=V'` (repeatable, 64 at most, 1024 characters each: issue 422, each costs one ordered `sendBroadcast` before the first activity, and the `i` message says `maxBroadcasts`; `LaunchBroadcasts`, from `Host.run` just before the start activity, so after Application.onCreate; ordered, package-set, runtime and manifest receivers; logs `[apksim] broadcast ACTION: result=N`; the test app's `ComposeApp` has a `dev.apksim.testapp.SET_FLAG` receiver) sends one to the app; `--setting NS:KEY=VALUE` (repeatable) sets a value before onCreate, kept like a
  `settings put`, and in test runs at each test's setup (one for animator_duration_scale or font_scale runs the
  control's code, `setAnimatorScale`/`setFontScale`, and is not kept; `--anim-scale` wins over an
  animator_duration_scale seed; the font scale is `--font-scale`, else the last
  font_scale seed, with Settings.System FONT_SCALE beside it (as `fontscale` now sets too), set again after each setQualifiers that resets it: Host.run's, and a test's setup in SimRunner,
  so the test's activities get it too). Test runs otherwise start each test from a clean device.
  `scripts/slot-check.sh` checks it (CI: `ci-smoke.sh`). Files written beside their final name and renamed into place get `Storage.tmpTag()`, PID plus a random part:
  containers sharing a cache volume repeat PIDs (the image's JVM is PID 1).
- Special access (host.md) in running instances. `SpecialAccess.install` restores the slot's Secure values before
  Application.onCreate. The private apksim_overlay_allowed_PACKAGE value feeds ShadowSettings and the overlay app
  op. Accessibility uses enabled_accessibility_services (colon-separated components) and accessibility_enabled.
  A service needs the AccessibilityService intent filter and BIND_ACCESSIBILITY_SERVICE on the service. Its metadata
  feeds AccessibilityServiceInfo. Changing one keeps other entries and the simulated screen reader, and the manager
  stays enabled for UiAutomation and LateTrees too. No binding, event dispatch to the APK or live sync from shell
  settings writes. `--fresh` clears the values with the slot.
- `SlotDevice.SettingsSnapshot` keeps a copy of the shadow maps from the last successful settings
  check. The shadows have static final maps of strings and boxed values. Each tick compares them
  directly, with System's rows copied and compared under the table lock. Only a difference needs
  prefixed keys, string conversions and a diff against the slot defaults. The diff comes from the same
  copy used for the next comparison, so changes during a save are picked up again. A failed write
  leaves the previous copy in place for retry. Taking or closing a slot clears it. Health and cookie
  flushes keep their own schedules. `scripts/slot-check.sh` checks the live file before exit and, with
  adb, replacement and deletion of a System value. See docs/multi-app.md for idle JVM measurements.
- `DeviceSettings`: the 37 settings of the probe's list that every device has and Robolectric lacks (the brightness, the
  rotation lock, `accessibility_enabled`, `default_input_method`, `device_name`...), so `getInt` without a default no
  longer throws SettingNotFoundException. `seed` puts them straight into the shadows' maps where nothing is there yet:
  at the start of each launch and each test's setup (`SimRunner`, beside `ShadowSimProcess.starting`), so `Application.attachBaseContext` reads them;
  `SlotDevice.take` snapshots them as the defaults (so they are not written to `settings.properties`). What the slot stored and `--setting` come after
  them, just before the providers and onCreate: attachBaseContext does not see those. A phone's defaults, with the emulator's oddities left out (it never turns its screen off and stays on while
  plugged in). What mirrors apksim's own state follows it: `wifi_on`, `mobile_data` and `airplane_mode_on` (`network offline`, not
  both radios off) from `NetConnectivity.publish`, with ACTION_AIRPLANE_MODE_CHANGED, each only when its own state changed since it was last written
  (networks are published for other reasons too, and what a test, the app or `--setting` wrote stays); `ui_night_mode` from `--appearance` and
  `appearance`; `zen_mode` from `setInterruptionFilter`; `adb_enabled` from `--adb`; `device_name` from `--build MODEL`. Those but the last are `LIVE`:
  never kept in a slot nor read from one (last launch's airplane mode would come back), though `--setting` of one applies
  until its state changes, again after an app restarts its own process (`Restarts`; `scripts/slot-check.sh`). Settings.System `show_touches` is LIVE
  the other way round: Show taps (`TapSpots`) follows the setting, which has no value until something writes it, as on a device,
  and is off again at the next launch. The default sounds are Uris of the emulator's files, which MediaStore here does not have: `getRingtone` and
  `MediaPlayer.create` of one are null as before, opening one is a FileNotFoundException. Writing a key does not move what it
  stands for (`settings put global airplane_mode_on 1` leaves the network up, as on a device). `DeviceDefaultsTest`; by hand, the options and that a relaunch
  starts from its own state.
- `DevicePaths`, `native/devicepaths.c` (`libdevicepaths`): the app's external storage is at a device's path. Before,
  Environment and the app's external folders answered the host folder of the data slot
  (`/Users/NAME/.apksim/cache/data/PKG/crawl-0.device/sdcard`), which an app shows (a "data folder" setting): it
  differed between instances and named the host's user. Now `SlotDevice.take` tells the framework
  `/storage/emulated/0` (Environment's directory and public directory, `UserEnvironment.getExternalDirs`, the storage
  state tables), and the library, put in front of libc in each instance's JVM by the launcher (`DYLD_INSERT_LIBRARIES` after
  `sandbox-exec` on macOS, beside libloopback; `LD_PRELOAD` on Linux, the image builds it), rewrites a path under
  `/storage/emulated/0`, `/storage/self/primary`, `/sdcard` or `/mnt/sdcard` to the slot's `sdcard` folder in every
  file call the process makes (`open`, `stat`, `opendir`, `rename`, `mkdir`, `remove`, `fopen`, `mkstemp` and its
  variants, xattrs, the `*at` and 64-bit variants; glibc's old `__xstat` family through `stat`, and `__xstat` when an
  old glibc has no `stat`; on the Mac `copyfile`, `renamex_np`, the plain `realpath` and UNIX03 `fopen` symbols that
  `bionic_lookup`'s dlsym hands an app's native code; and calls libc makes inside itself, which a preload or dyld
  interposing never sees, by wrapping their entry: `creat`, `scandir`, `glob` (matches unmapped back), `nftw`/`ftw`
  (the callback sees device paths), `fts_open` (its root only; native code of the app has its own, native.md), `inotify_add_watch` on Linux), so the JDK,
  Robolectric's SQLite and the app's ELF code all reach it; `realpath` of a device path answers a device path (also
  in its buffer when it fails), and so does `getcwd` inside it, so `getCanonicalPath` shows nothing of the host. A
  device path is folded lexically first (`..` included: `/storage/emulated/0/..` is `/storage/emulated`, as the
  device resolves it), and the rest of `/storage` (`/storage`, `/storage/emulated`, `/storage/self`) is a skeleton of
  empty folders in the scratch folder (`STATE/tmp/PID/device-root`), so the parents exist and `toRealPath` and
  `getFileStore`, which walk them, work. Java names the folders once the slot is taken (`DevicePaths.map`) and checks
  that a marker written to the slot's folder is found through `/storage/emulated/0`; without the library in the
  process (an old standby, `-Dapksim.devicePaths=false`) the app is told the host folder, as before, and stderr says
  `[apksim] device paths off: REASON`. `APKSIM_DEVICE_PATHS=0` does the same without the line, and launches cold (a
  standby's JVM has the library from its start; the standby that launch spawns does not inherit the variable). On
  Linux the launcher puts the library in `LD_PRELOAD` once, whatever an inherited value holds. apksim's own code
  (adb's `/sdcard`, a tab's pushes, seeds) reaches it either way. Not mapped: a relative path that climbs out after a
  `chdir` into external storage, a symlink's target read back (an absolute device target is written as the host
  path, which a moved slot leaves dangling), a descriptor's path (`fcntl F_GETPATH`; `/proc/self/fd` on Linux), the entries
  the host's `fts_read` walks, child processes (`ProcessBuilder.directory` in external storage fails), and test runs (they keep
  Robolectric's temp folders). `getExternalFilesDir(type)` is a device's `.../Android/data/PKG/files[/type]` and
  `getExternalCacheDir()` `.../Android/data/PKG/cache` (`ShadowSimContextImpl`, `ShadowSimEnvironment`; Robolectric's
  were `.../Android/data/PKG` and `PKG-cache` at the root, which an app's `FileProvider` paths did not cover). Files an
  app had written to the old folders stay there and are not moved. `apksim://slot`'s "paths:" and "fileops:" lines (mkdir, write, rename, list, copy,
  canonical and real paths, the parent and `..`, a SQLite database, delete in external storage), `scripts/slot-check.sh`
  (also with `APKSIM_DEVICE_PATHS=0`). `SlotStateActivity` runs the file checks once in `onCreate`, in a new
  temporary directory under the external root. It checks the canonical path against that root and the generated
  name. The script seeds a file in the old `/sdcard/apksim-fileops` folder and checks its bytes on first display,
  after Write redraws the screen and with device paths off.
- On a Mac the same library makes `tmpfile()` streams in the instance's scratch folder (the launcher passes
  `java.io.tmpdir` as `APKSIM_TMPFILE_DIR`). Darwin's `tmpfile` blocks signals and restores the calling thread's mask
  across all threads. Overlapping calls, as when two database queries allocate `CursorWindow`s, can leave the JVM
  unable to handle a safepoint fault. `dp_tmpfile` unlinks a private file before returning the stream and leaves
  signals alone. `APKSIM_DEVICE_PATHS=0` skips this too. `scripts/native-tmpfile-check.c` gives two threads different
  masks so one call suffices to catch a process-wide restore.
- The system's fonts, the same library (`DevicePaths.fonts`): `/system/fonts` and `/system/etc/fonts.xml` are the runtime's `fonts` folder, for reading (EROFS to a change), from the
  first native library an app loads (`ElfLoader`), so an app without one is as before. Skia's font manager in a Flutter engine reads the list and
  each file by path, and drew no text without them. Not done: other names under `/system`, but for `/system/bin/app_process64` ("/proc" below). `libcfixture.c` `deviceFiles`.
- The system's certificate authorities, the same library (`DevicePaths.cacerts`, `ca_path`): `/apex/com.android.conscrypt/cacerts` and
  `/system/etc/security/cacerts` have a PEM file per root, named by its subject's old hash (`openssl x509 -subject_hash_old`), where TLS code of an
  app's own looks: dart:io's in every Flutter app ("Failed to find root cert cache" for each HTTPS request before), curl's, Go's. They are the roots the
  JVM trusts, as for Java's TLS here, and `--network-trust`'s certificates. Made at the first call on either path, so a launch that never looks pays nothing, and kept
  in the APK's cache folder (`cacerts-1-SIZE-TIME` of the JVM's list), or in the scratch folder with `--network-trust` or where the cache cannot be written.
  On a Mac they are for reading, as a device's (EROFS to a change), so that what an app tries there does not stay for later launches.
  `CaFolderTest`; `flutter-check.py` `https_untrusted` and `https`, against a local server with a throwaway CA. Not done: the KeyStore type `AndroidCAStore`; in the Linux image, where CI runs the two ("Flutter in CI" in scripts-docs-ci.md), an app can change the folder.
- The time zones, the same library (`DevicePaths.tzdata`, `tz_path`): `/apex/com.android.tzdata/etc/tz/tzdata` and `/system/usr/share/zoneinfo/tzdata` are
  the host's `/usr/share/zoneinfo` in Android's one file (the format is in bionic's `libc/tzcode/bionic.cpp`; Swift's Foundation reads the second path, Go's
  `time` and Rust's `chrono` have it too), where native code with time zone code of its own finds a zone by its name. Without it Swift's Foundation has no
  zone at all: `NSTimeZone._cfObject` force-unwraps what `CFTimeZoneCreateWithName` answers, so a `DateFormatter` that was given a time zone ended the app
  with SIGILL. Made at the first call on either path and kept in the APK's cache folder (`tzdata-1-VERSION-TIME`), as the certificate authorities are, and
  for reading only on a Mac. The zones are as the host has them: Swift's Foundation reads the 32-bit half of each, which `zic -b slim` leaves empty (macOS 27.3's are not slim).
  The Linux image has `tzdata-legacy` for the older names (`US/Pacific`, `Asia/Calcutta`), which Ubuntu keeps apart from its other zones. Go makes its system calls itself:
  on Linux the kernel answers them, so its `time` does not find the file there. On a Mac they come through the shim (`rawsyscalls.c`), where the first on either path
  calls into Java from a stack of 128 KB; no Go library was tried.
  `ZoneData` reads the version and packs the file for both engines. ART's `GuestFiles` installs both paths on first lookup
  with the same read-only bytes across guests, outside their data slots. On Windows, `JdkZones` makes both TZif blocks from the JDK's zone rules for 1800–2100.
  It also checks standard offsets every five days for DST changes with no wall clock change.
  Two standard changes in that interval can be missed. `JdkZonesTest` checks both blocks and the aliases.
  `TimeZoneFileTest` checks the index, TZif offsets, aliases and write protection. The default engine does not map the parent
  folders. Neither engine supplies `tzlookup.xml` or `/data/misc/zoneinfo` updates.
- In ART the kit's `android.text.format.Time` uses `ZoneRules` for each conversion. An explicit DST flag selects one side of
  a repeated hour. A skipped time with no flag returns -1. `LegacyTimeTest` checks both transitions, switching zones and
  unknown ids. The kit's `libcore.icu.TimeZoneNames` caches five locales, sorts rows for binary search and falls back to
  GMT offsets for missing names. `KitNatives.ZoneLinks` reads aliases from the host's `tzdata.zi` when present.
  `ZoneStringsTest` compares twelve locales to the kit's ICU API and checks selected CLDR names. The JDK supplies current
  names only, with different abbreviations from ICU and no historical metazone lookup. For the default engine see
  `ShadowSimZoneStrings` and `ShadowSimTimeCalculator` in robolectric-overrides.md.
- `/proc`, the same library (`DevicePaths.processStarts`, "/proc" in `native/devicepaths.c`; issue 1057): the files an app reads about its own process, at
  `/proc/self/...` and `/proc/PID/...`, for the JDK's file calls (RandomAccessFile, FileReader, `File.exists`, `Files`) and native code's.
  A Mac has no /proc, so a startup-metrics library that reads its start from `/proc/self/stat` in Application.onCreate got
  FileNotFoundException, and an app that does not catch it died there; in the Linux image the file was the JVM's (named `java`, the host's uid, a start counted from the host's boot).
  - On a Mac: `stat`, `status`, `comm`, `statm`, `cmdline`, `limits`, `io`, `maps` and `smaps`, the folders `task` and `fd` (below), `/proc/meminfo` (what `getMemoryInfo` says, as at the process's start) and `/proc/cpuinfo`.
    Each open for reading gets a fresh text (CPU times, threads and memory are the process's now) in an unlinked file of the scratch folder; `stat`, `access`
    and `opendir` see a folder of empty files (`STATE/tmp/PID/device-proc`), as a device's /proc says 0 bytes.
  - `/proc/self/exe` (issue 1135) says `/system/bin/app_process64`, as every app process's does on a device, where an app may read and run that file (AOSP's
    sepolicy, `app.te`: `allow appdomain zygote_exec:file rx_file_perms`) and a read-only `/system` refuses a change (EROFS). The Dart VM reads the link as it starts (without one it
    copied -1 bytes, and every Flutter app died). Swift's Foundation makes `Bundle.main` of the folder the link names and traps when that is none (`_CFBundleCreate`), so on the Mac
    `/system/bin` is there too, with one file in it: 64 bytes, the header of an arm64 program that has nothing in it. Opening, `stat` and `realpath` of the link reach it.
    The link in the folder behind /proc is a relative one, and `readlink` is where it gets the device's name (`exe_readlink`): macOS's `realpath` calls the replaced `readlink` too, with the host's
    path, and has to get the link itself. In the Linux image the link is the kernel's, to the JVM's `java`, which exists and can be read (what Foundation needs), and there is no `/system/bin`.
    A change is refused by a relative name too, from a descriptor of the folder (`openat`) or from the working folder, there and in `/proc`, the processors' folder, the fonts' and the certificate authorities' (`proc_refuses_at`), but for a descriptor's name in `/proc/self/fd`, which is opened as its path from the root is (`descriptor_name`): before, only a path from the root was
    looked at, and a file made that way landed in the folder behind it.
    `libcfixture.c` `deviceFiles`, `ProcFilesTest.exeLeadsToAppProcess`, `aLinkToAProgramSaysWhatItWasGiven`. A link an app makes to a program keeps the target it was given (`map_target`), so on the Mac it leads nowhere, as it did before the folder was there. Not done: other programs of a device (`/system/bin/sh`), and starting this one; no app with Swift's Foundation was run.
  - `limits` (issue 1095) is Linux's table with the numbers native code's `getrlimit` gives (`bionic_sys.c`), so the six macOS has no such limit for are "unlimited".
    `io` has the bytes macOS counted to and from the disk (`proc_pid_rusage`); it does not count calls or the bytes they moved, so `rchar`, `wchar`, `syscr` and `syscw` are 0.
  - `maps` and `smaps` (issue 1095, `maps_open` in `devicepaths.c`) list this process's memory regions. Each read-only open
    (`open`, `openat`, `fopen`, raw `openat`, Java's file calls, names relative to `/proc/self`) takes a fresh snapshot.
    `O_CREAT | O_EXCL` gets EEXIST even with `O_RDONLY`, as do `fopen` and `freopen` with `wx`. A failed `freopen` closes the original stream. An attempt to truncate gets EACCES through `proc_refuses_open`.
    `freopen` and bionic's `freopen64` on ordinary streams reopen the snapshot through Darwin's `/dev/fd/N` so libc resets the stream.
    A 16 KB buffer feeds an unlinked file, so a reader can seek back to the same text however long it is. The walk skips the pages
    allocated for this open's buffers, preserving any adjoining pages the kernel put in the same region.
    Other threads can map and unmap during the walk. The lines stay in order without overlaps but the snapshots are not atomic.
    - Addresses and permissions come from `mach_vm_region_recurse`. For a file's direct offset to count, that answer and
      `proc_pidinfo(PROC_PIDREGIONPATHINFO)` must agree on bounds, protections, inheritance, offset and file object, with no shadow
      in either answer. A clean mapping at offset zero and a different mapping after a write can otherwise look alike.
      After 16 retries a region with inconsistent answers has no name. Paths the app knows by device names have those names (`unmap`, `own_now`).
    - The first write to a private file mapping (`MAP_PRIVATE`) puts an object for the changed pages before the file, and the region's offset is then one in that object, counted from 0: a mapping from 0x4000 said 0.
      `maps_place` asks for a page nobody wrote to (`mach_vm_page_range_query`, `EXTERNAL`), in memory or not, whose offset (`mach_vm_page_info`) is the file's. Where every page of a region was written to, a neighbour with the
      same object has it (`mprotect` split them after the write; 64 regions on at most). Not so: a private mapping every page of which was written to, a one-page one after its first write among them, or such a part of one that was split
      before the write. No question to the kernel answers with its offset, so it is a line without a file (offset, device and inode 0), where a device keeps the name: a wrong offset would be believed.
      The page's `object_id` must match the file's `pri_obj_id`. This works on macOS 26.1 but is undocumented.
      After the page query, `maps_place` checks the bounds, object and offset again for both the original region and any neighbour
      that supplied the offset. A different part of the same file can replace the neighbour while the original stays put.
    - The path for **read-only `open` and `openat` with an absolute path** avoids locks and allocation through malloc so it can run
      when a signal interrupts a holder of `proc_lock` or a call to malloc. This is tested in a host signal handler. Most handlers
      installed by an app do not run here (native.md "Signals"). Relative paths can use `getcwd` and stdio can allocate.
      The buffers are mapped for this open, numbers written by `digits`, links followed by `getattrlist` and the file named
      `open.PID.N` without `mkstemp`. The two copies of the app's folder names have lock-free atomic bytes and a generation
      count. Readers can take the previous copy while a writer is interrupted and retry if another thread reuses that copy (`own_set`, `own_now`).
      Each `LazyPath` for the certificate authorities and time zones publishes its name and realpath together once (`publish_path`,
      release/acquire). A reader that interrupts setup skips that path, as it does after a failed setup.
    - An Android library is mostly in the loader's anonymous memory, so `elfloader.c` publishes each one (`ElfMap`, `native/elfmaps.h`: an atomic list, read without a lock, as a library is never unloaded) before its
      constructors run. Its lines have the library's path under `nativeLibraryDir` and the offsets of its program headers, at the new address for data `--move-shared-data` moved. With 4 KB segments one Mac page can be on several lines.
      The kernel's file offset wins where available. For anonymous copies and code the loader patched on every page it may have none.
      At publication the loader records the VM objects behind both (`ElfBacking`). Only the same position in the same object still gets the header's offset,
      even if protections split or join regions. A `MAP_FIXED` replacement with anonymous memory or a different page whose offset was lost to a write stays unnamed.
      Permissions stay the kernel's. For them to be a device's, the loader takes write access from pages that only read-only segments use (`protect_read_only`), and fails the load before publication if that protection fails.
    - `smaps` adds sizes from the kernel's page counts, and page by page for a part of a region. `Pss` divides by the kernel's reference count, and `Referenced` is `Rss`: estimates, both.
    - Not so: a library's code in memory is not its file's, as the loader rewrites some of it (native.md), and macOS refuses to make it writable, so a library that finds code here in order to patch it still fails (issue 1289 has one such app).
      The Mac's shared cache has no names, there are no `[heap]`, `[stack]` or `[anon:...]` names, and `smaps_rollup`, `map_files` and `task/TID/maps` are not there. The Linux image has the kernel's own files, where a loaded library has no name.
  - `task` (issue 1095, issue 1455; "Threads" in `devicepaths.c`) has a folder for each thread of the process, the JVM's and apksim's own among them, with `stat`,
    `status` and `comm`. Its name is the id `Process.myTid`, `Os.gettid` and native code's `gettid` give (`apksim_thread_id`): the host's own, but the process's for the
    Android main thread, as on a device (`myTid() == myPid()`). Before, `myTid` was the number Java gave the thread, `Os.gettid` 0, and native code had a third.
    On a Mac an id past Linux's limit (2^22, `PID_MAX_LIMIT`) wraps to a number from 100,000 up (`app_tid`): macOS counts every thread it started since it booted, past that within days, and obfuscated code writes a zero as `myTid() >> 22`. An SDK's
    class names came out wrong by it, so its classes were not found. `thread_info_of` tries the few ids such a number can stand for (`ProcFilesTest.threadNumbersAreWithinLinuxsRange`, which fails without this only on a Mac past the limit). On Linux, where the JVM's initial thread holds real kernel tid `pid` and Robolectric's Android main thread is a child thread (`apksim_main_thread != pid`), `libdevicepaths.so` swaps the two tids as an involution (`apksim_tid_swap`: `apksim_main_thread <-> pid`) and sets the main thread's kernel `comm` with `prctl(PR_SET_NAME)` so `Process.myTid()`, `Os.gettid()`, native `gettid()` / `syscall(__NR_gettid)` / `syscall(__NR_set_tid_address)` / `pthread_gettid_np()` / `bionic_log`, `tgkill`/`tkill`/`rt_tgsigqueueinfo`, `timer_create` (`SIGEV_THREAD_ID`, libc and `SYS_timer_create`), `fcntl` (`F_SETOWN_EX`/`F_GETOWN_EX` with `F_OWNER_TID`, libc and `SYS_fcntl`), `syscall(SYS_perf_event_open)` (when `PERF_FLAG_PID_CGROUP` is clear), `setpriority`/`getpriority`/`ioprio_*`, `sched_*` (`sched_getaffinity`, `sched_setaffinity`, `sched_getparam`, `sched_setparam`, `sched_getscheduler`, `sched_setscheduler`, `sched_rr_get_interval`, and their syscall forms including `sched_setattr`/`sched_getattr`), arm64 raw `svc #0` (`rawsyscalls.c`: `gettid`, `set_tid_address`, `timer_create` with `SIGEV_THREAD_ID`, `fcntl` `F_SETOWN_EX`/`F_GETOWN_EX`, `tkill`/`tgkill`/`rt_tgsigqueueinfo`, `perf_event_open`, `sched_*`, `setpriority`/`getpriority`, `ioprio_*`, `/proc` `openat`/`readlinkat`, and PI `futex`), `/proc/self/task/<tid>`, `/proc/thread-self`, `/proc/<tid>`, and dirfd-relative `*at` / cwd-relative accesses to `/proc` all agree without colliding with or losing the JVM's initial thread; when that swap is active, PI futex syscalls (`FUTEX_LOCK_PI` and its kin in `bionic_linux.c`, shared by `syscall()` and arm64 raw `svc #0`) run in userspace in virtual-tid space (native.md "Futexes that know their owner"). Limit: on Linux x86_64, libraries that execute raw inline `syscall` instructions directly (not rewritten there, unlike arm64 `rawsyscalls.c`) still see the kernel's real tid on the main thread; `APKSIM_DEVICE_PATHS=0` leaves the kernel ids unmapped; and a program the app starts (Crashpad's handler, say) gets no swap, so for it the main thread's number is the JVM's first thread's. Robolectric keeps thread priorities by id, so `ShadowSimProcess` hands it these; logcat's lines have them too. A thread's name is the one
    Java or native code (`pthread_setname_np`, `prctl(PR_SET_NAME)`, which did nothing) gave it, cut to 15 characters as ART does it, or the process's; its faults, and its start but for the main thread's, are 0.
    *A forked child* (issue 1625) has the swap too: a crash reporter's child asks about its parent's threads by the numbers the app has for them, and got the JVM's first thread for the main one. `ptrace`, `wait`, `waitpid`, `wait4` and `waitid` (the number asked for, the one answered and
    `si_pid`), `tgkill`, `tkill` (of any process's thread, as in the kernel), `sched_*` and `/proc/<parent>/task/<tid>` go through `apksim_tid_swap` as functions, by `syscall()` and by arm64's `svc`. The child needs no rule of its own: no thread of its has either number. *Locks*: rewriting a file of `/proc`
    (`proc_served_virt`) takes none of apksim's, as a signal's handler may ask while its own thread does. In the parent it asks `dladdr` whether the JDK or the app is reading (they get different fields), which takes glibc's loader lock: a handler on the thread that has it goes on, as the lock is recursive, and one on another thread waits until a `dlopen`
    there is over, as it would not on a device. It stays, as the app's own libraries are not in glibc's list (`ElfLoader` maps them), so an address that is not in it is what tells them from the JDK's, and nothing cheaper does for all callers. A child asks no `dladdr`, as another thread may have been in it at the fork. `PTRACE_TRACEME` of the app's own process by `syscall()` or `svc` is answered and not done, as the function's was. Of the calls that take a path, `syscall()` and `svc` have `openat` and `readlinkat` answered for `/proc` (`bionic_is_proc_path`), and x86_64's `open` and `readlink` by `syscall()`; a path or a buffer that cannot be read or written is EFAULT, as the kernel's (`is_readable_path`), not a crash. These functions have some 20 KB of paths in their frames: `svc` runs them on
    a stack of its own, but `syscall()` runs on the caller's, so with less than 40 KB left of an alternate signal stack (`has_room_for_paths`) the kernel answers, with its own numbers for the main thread (a stack set with `SS_AUTODISARM` looks like none from its handler, and is not measured); before, a handler on a 16 KB one overflowed it. `threadidfixture.c` / `NativeLoaderTest.procCallsOfOnesOwnFindTheMainThread`. Not done: the others by `syscall()` or `svc` (`newfstatat`, `faccessat`, `statx`, `openat2`); x86_64's own `syscall` instruction, which goes to the kernel as it is; the number in a SIGCHLD's `si_pid`; and once the parent has ended and Linux
    has given one of its two numbers to a new process, a child still running gets the other's for it.
    *A thread's CPU clock* (issue 1625), `~tid << 3 | 6`, has the number in it: `clock_gettime`, `clock_getres`, `clock_nanosleep` and `timer_create` read it through `bionic_clock_swap`, and `pthread_getcpuclockid` answers with the app's number. Before, a clock made by hand from the main thread's `gettid` was
    the JVM's first thread's. `threadidfixture.c` / `NativeLoaderTest.aForkedChildReachesItsParentsMainThread`, `aThreadsCpuClockIsMadeFromItsNumber`, on the main thread. Where the host lets no process trace another (Yama's `ptrace_scope` 2 or 3, a seccomp profile) the first leaves out `ptrace` and the waiting for it, and says so on stderr.
    macOS lets a thread name only itself, so a name native code gives another thread is kept in the library (`apksim_name_thread`), where `pthread_getname_np` and `prctl(PR_GET_NAME)` find it too,
    until the thread names itself, in native code or with Java's `Thread.setName` (seen by the name macOS has for it having changed since, so not when Java gives it that same name again). A name Java gives a thread other than its own, or the main thread, is Java's only: HotSpot names just the calling thread, and the main thread's name here is the process's.
    `/proc/TID` is found as Linux finds it, though not listed: the process's folder, with the thread's id, name and state in its `stat`, `status` and `comm` (and, unlike `task/TID/stat`, the process's CPU times).
    `/proc/thread-self` is not there.
  - `fd` (issue 1095; "Open files"): `/proc/self/fd/N`, which an app hands a library that takes a file name, leads to what descriptor N has open: `readlink`, `stat`, `lstat`,
    `realpath` and opening it (again, from its start; a deleted file and a pipe are the same open file as before, a socket ENXIO), read or write as the file or the
    descriptor allows. The path is the one the app knows: its data folder's (not the slot's behind it), `/storage/emulated/0/...`, its APK's; `pipe:[N]`, `socket:[N]`, ` (deleted)` as Linux says them. A file that is none of the
    app's (the JVM's jars, a log, the slot's `.lock`, any other file of the Mac's) can be opened by its number, as the app could through the descriptor, but `readlink` is EACCES: its path is the host's.
    The folder's listing has only files in the app's data, `/sdcard`, Robolectric's temp folder and, but for `apksim-...`, those right in `java.io.tmpdir`: leak monitors count and close what
    they find there, and this process holds apksim's files and sockets too. Pipes, sockets and devices cannot be told from apksim's, so they are left out, and so is the listing's own descriptor. Looking leaves nothing open. apksim's own use of
    the kernel's folder asks `HostOs`, not whether it exists (`RemoteFds.pathOf`).
  - Both folders are links and folders in `device-proc`, brought up to date when they are listed (`proc_look`: `opendir`, `scandir`, an open of the folder, `glob` and the walks); only what changed is written. On a busy Mac, one run:
    0.4 ms for the first listing of 5 files, then 0.1; 0.8 ms for the first of 24 threads, then 0.1. A path relative to the folder's descriptor (`readlinkat(dirfd, "7")`) sees them as they were at the last listing.
  - The library knows the app's folders from just before its first code (`DevicePaths.foldersAreMade`): Robolectric's temp folder, which holds the data folder, and `java.io.tmpdir`. Its APKs
    are named only once the Application is attached; until then reading the link of one by its number is EACCES.
  - `Os.readlink` answered null for any path (no shadow): it reads links now (`LocalSockets.ShadowSimLinux`). `Os.stat`, `Os.lstat` and `Os.fstat` say what
    native code's do, there and elsewhere (`OsFiles`, robolectric-overrides.md; until issue 1170 only in `/proc`).
  - On Linux the kernel's `stat`, `status` and `comm`, with the app's name, uid and start put in for the JDK's opens of `/proc/self` and `/proc/<pid>` (native code and the
    JVM's `ProcessHandle`, which uses `fopen`, go on reading the kernel's), and for swapped main/initial thread files under `/proc/*/task/<tid>`, `/proc/thread-self`, and `/proc/<main_thread>` (`open` and `fopen`), rewriting the tid field (and for Java opens of the main thread's `stat`/`status`, the start time and uid/gid).
  - Field 22 of `stat`, the start, is in ticks of 1/100 s (`Os.sysconf(_SC_CLK_TCK)`, which answered -1, as the page size and the processor
    counts did: `LocalSockets.ShadowSimOs`) on the clock the reader has: `Process.getStartElapsedRealtime` for Java, whose SystemClock starts with the
    instance, and the host's monotonic clock for native code. The library tells them apart by who called `open` (`from_java`).
  - The process is named at the top of `setUpApplicationState` (`ShadowSimProcess.starting`, from the manifest's package and `android:process`), before the
    Application class and the AppComponentFactory run any code: an app that read `/proc/self/stat` in a companion object got none when it was named at
    `callAttach`, which now only corrects it (`processIs`). In a test run the runner's probe has named it before, so only `slot-check.sh` sees a fault there.
  - Nothing can be changed there on a Mac (`proc_refuses`: EACCES to a write, create, delete, rename or chmod; `canWrite` is false). The folder behind it is
    an ordinary one, where all of these worked. `Files.copy` of a served file copies its text (`clonefile` answers ENOTSUP; it would clone the empty file).
  - `Os.sysconf` also answers `_SC_PHYS_PAGES` and `_SC_AVPHYS_PAGES`, from the memory `getMemoryInfo` tells of. Native code's `sysconf` still tells of the host's memory (bionic.c).
  - The name in brackets is the last 15 characters of the process name, as the runtime sets it.
  - Not there on a Mac (ENOENT, as before): `/proc/stat`, `uptime`, `loadavg` and `version`, which SELinux refuses an app on a device (there: EACCES;
    in the Linux image the host's can be read), and the folders of other processes, which a device hides from an app too (its /proc is mounted with `hidepid=2`; it would show the app's own second process). The same goes for every other name (but native code's `/proc/self/auxv`, which bionic.c answers), `cgroup`, `oom_score_adj` and `/proc/sys/kernel/random/boot_id` among them (whether an app may read those on a device was not checked). Fields nothing here knows are 0. With `APKSIM_DEVICE_PATHS=0` only `cmdline` is served (`SysFiles`).
  - The processors' files (Mac only; Linux has its own): `/sys/devices/system/cpu` goes the same way as `/proc` (`kernels` in `devicepaths.c`; issue 1045; why,
    native.md), from the same moment and with the same refusals. `possible`, `present`, `online`, `offline`, `kernel_max` and `cpuN/topology/` (one package,
    no hyperthreads) hold their text, as it never changes: they are written in `device-proc/sys` at the first look at one of them, so a launch that reads
    none pays nothing, and written again by a cold restart's JVM, which has the last one's PID and folder (`restart-check.py`). `online` lists the processors of
    `/proc/cpuinfo`, which are `Runtime.availableProcessors()`; `possible` and `present` list `sysconf`'s, which `sched_getcpu` stays below. They are the same
    but under `-XX:ActiveProcessorCount`: then the files call the rest offline, while native code's `sysconf` still counts all as online. A `--sysfs` value for
    one of these paths wins in Java code. The features in `/proc/cpuinfo` are those of `/proc/self/auxv` (`bionic.c` `open_auxv`): keep them the same.
    Not there: `cpufreq` (Apple Silicon gives no such numbers), caches, `cpuidle`, the folders above `cpu`, and all of it with `APKSIM_DEVICE_PATHS=0`.
    A path relative to a folder's descriptor (`unlinkat` after `opendir`) is not refused, here and in `/proc`: it changes the instance's own copy.
  - Checked by `ProcFilesTest`, `NativeLoaderTest#aLibraryReadsItsOwnProcessInProc`, `#aLibraryReadsItsLimitsOpenFilesAndThreadsInProc`, and `#aLibraryFindsItsMemoryInProc`, the two page fixtures' tests (`hostfixture.c` `proc`, `procLists`, `procMaps`, `maps4k`, `mapsMoved`) and the "proc:" and "open files:" lines of `apksim://slot`
    (`slot-check.sh`: a running instance's static initializer and `attachBaseContext`; `restart-check.py`: after a restart in place); on a Mac in CI by `native-loader-check.sh` (`mac-native`). Not compared with a device.
    `scripts/native-maps-check.c` exercises private writes, remapping between kernel questions and over a published library,
    scratch pages, exclusive creation and truncation by absolute and relative names, concurrent folder changes and lazy path setup,
    and absolute opens in host signal handlers. On a device the library tests require a separate file only when the library was extracted.
    An uncompressed library can be mapped directly from its APK.
- `MediaStoreProvider`: MediaStore, the content provider `media`, over the files of `/sdcard` (in a test run,
  Robolectric's temp folder for it). Robolectric puts its `FakeMediaProvider` there (`robolectric.installFakeMediaProvider`,
  which `SimRunner` now turns off): random file names, a video refused in Downloads, no IS_PENDING, sizes or owners, so
  no app could publish anything. `InstallState` registers ours at each test's setup and before a running instance's
  Application.onCreate; it opens nothing until it is used. The table is SQLite, `media.db` in `<slot>.device/` (a saved
  picture is still listed at the next launch; `--fresh` and `erase` clear it with the slot) or in memory in a test run.
  Its columns are the `@Column` constants of the framework's own `MediaStore` classes; a slot an older apksim wrote gets
  those it lacks.
  - Volumes `external` and `external_primary` (`internal` is empty), `images/media`, `video/media`, `audio/media`,
    `downloads`, `file` and their items. Kept as on a device with a targetSdk of 30 or more: the folders and types each
    collection takes (its exception texts too), RELATIVE_PATH and DATA as places, defaults for what is left out,
    an extension made to agree with the type, `name (1).ext`; a pending or trashed file under `.pending-SECOND-name`/
    `.trashed-...` and out of every listing unless asked for (`QUERY_ARG_MATCH_PENDING`, `setIncludePending`, an item's
    own Uri); read-only columns ignored; a strict projection, and a strict grammar for selections and sort orders (a
    `LIMIT` in one throws); query Bundles (SQL and column sorts, limit, offset) and `?limit=`; GENERATION_ADDED/MODIFIED.
  - An item needs a decimal ID that fits in a nonnegative `long`. A collection with a trailing slash still works
    for queries, inserts and `getType`. For updates and deletes that slash could mean an empty ID, which
    `getPathSegments` drops, so `mutationTarget` refuses it before selecting rows. An external file can have the
    same ID as a system sound. For `internal`, `openFile` refuses the open and `matching` skips the external
    ownership check. `MediaStoreTargetTest` checks these cases in fresh test storage.
  - Who sees what: an app its own rows; others' images, videos and sounds with `READ_MEDIA_*` (`READ_EXTERNAL_STORAGE`
    below a targetSdk of 33); everything with all-files access. Writing to another's throws RecoverableSecurityException
    where the app may read it, SecurityException else. Others' means put there from outside the app (`adb push`,
    `--sdcard-file`, a file pushed from a shared tab: `markPushed`, an extended attribute, so a file system without those makes it the app's).
  - The files are the truth (`sync`): each answer but one item's (below) first walks `/sdcard` (not `Android/`), adds what the app wrote with
    `File` or adb pushed, reads again what changed and drops what is gone. A device's scanner does that on its own a moment
    later, so here a row is never late. A file behind a dot or a `.nomedia` is a row of no media type.
    Size and dates always; WIDTH, HEIGHT, DURATION, ORIENTATION, BITRATE, tags from the file (`MediaFacts`, `BitmapFactory`
    bounds, EXIF) once it is not pending. A file that does not parse is listed without them: `Mp4` believes no count or
    length the file has no bytes for, and stops at 4 million samples, as one broken video would otherwise fail every query.
  - Names are compared without case, as on shared storage, also on a Linux host, whose file system has `A.txt` beside
    `a.txt`: `photo.txt` after `Photo.txt` is `photo (1).txt`, `download/` is the `Download` there is (RELATIVE_PATH
    keeps the app's spelling), and of two such files written by path one is listed. Checked on a Mac by pointing
    `java.io.tmpdir` at a case-sensitive disk image.
  - `openFile` opens the file itself, so everything that plays a file plays the item. On the writer's close the row is read
    again and observers told, on the main thread; `insert`, `update`, `delete` tell them before they return, under
    both volumes' names and every collection that lists the item. `loadThumbnail` gives a JPEG of a picture or a video's
    first frame; `Images.Media.getBitmap` (`ShadowSimImagesMedia`: Robolectric's made up a 100x100 picture) and the old
    `Thumbnails.getThumbnail` go the same way. `MediaStore.scanFile` and `MediaScannerConnection` (`ShadowSimMediaScannerConnection`; Robolectric's
    never called the listener) answer with the item's Uri; `getVersion`, `getGeneration`.
  - A stream a test registered (`ShadowContentResolver.registerInputStream`, `registerOutputStream`) still wins, as it
    does over any provider.
  - Not done: rows for folders; albums, artists, genres, playlists and thumbnails as collections (empty); the
    confirmation dialogs (`createWriteRequest`, `createDeleteRequest`...: UnsupportedOperationException); the photo picker's and
    cloud calls; `getDocumentUri`; location redaction; pending files cleared a week later; SD cards.
  - In a test run too the storage is mounted and emulated (`SlotDevice.mount`, at each test's setup), its public folders
    are inside `getExternalStorageDirectory`, and it is StorageManager's one volume and `external_primary` of
    `getExternalVolumeNames` (`ShadowSimEnvironment`, `ShadowSimStorageManager`). A state or folder a test sets in
    `ShadowEnvironment` wins, and volumes it adds to `ShadowStorageManager` replace this one. /sdcard is the framework's first external
    folder there too (`getObbDirs`, `getExternalMediaDirs`, `isExternalStorageManager`), with a folder a test adds after it.
  - `ShadowSimStorageManager` also answers `getUuidForPath`, `getCacheQuotaBytes` (64 MiB, not enforced) and
    `getCacheSizeBytes` (the real size of the app's cache) and `getAllocatableBytes` (what `StatFs` says is available, less
    the 5%, at most 500 MB, the system keeps).
  - There is no index kept up behind the app's back: each call compares the rows with the files. With 3,000 pictures
    (M-series Mac) the first query after they arrive reads them all in about 1 s, and each later list query takes about 25 ms.
    One item, opened, asked for a thumbnail or queried by its Uri without a selection, is answered from its row without the walk
    while that row agrees with its own file (`agrees`): seen before, a regular file, the same size and time, and its real
    path the row's to the letter. The last tells a rename of only the case (where the file system ignores case; where it
    does not, the old path is gone) and a folder replaced by a link, which the walk does not follow. Anything else takes
    the walk. Opening one of 3,000 pictures went from 25 ms to 0.4, its query from 25 to 0.2, a 64x64 thumbnail from 27 to
    1.2, and 200 opens by 8 threads from 5.7 s to 0.04; `insert`, `update`, `delete` and list queries walk as before.
    So opening an item does not find an unrelated change made by path: its row, its generation and the call to
    observers come with the next answer that walks (a list query, `getGeneration`, a scan). A device's open scans nothing
    either. A `.nomedia` added beside a listed file changes that file's row in neither case.
    Known limit: on a Linux host whose `/sdcard` is a bind mount of a file system that ignores case (a Mac folder in Docker), `realpath`
    answers the case it was asked for, so an item renamed only in case keeps its old name until the next walk.
  - What tells a pushed file from the app's own is the extended attribute `user.apksim.pushed`, which the app's own calls do not show or remove (robolectric-overrides.md). A file system without user attributes
    keeps none: the file is then listed without READ_MEDIA_*, and the log says so once.
  - `MediaStoreTest` in the suite states a device's behaviour; `scripts/slot-check.sh` has the download that outlives its
    process, `adb pull` of it and a pushed file the app may not see (`apksim://slot`'s "media:" line).
- `DeviceDocuments`: the documents provider of the device's storage, `com.android.externalstorage.documents`, over `/sdcard` with a device's ids (`primary:Documents/a.pdf`; apps
  take them apart to get at the path, as Flutter's file_picker does). It answers the URIs of a folder or a new file that was chosen (`ActivityResults`, control-commands.md) and extends the framework's own
  `FileSystemProvider`, as a device's does, so listing, creating (`note (1).txt`), writing, renaming, moving, deleting, types, flags and the check that a document is inside its tree are AOSP's code.
  - `InstallState` only puts its package and filter in the PackageManager (0.2 ms of a launch or less); Robolectric makes the provider when its authority is first asked for (~9 ms), on that thread, which need not have a looper. The package does not get the
    app's uid, though it runs in the app's process: `getNameForUid(myUid())` would name it, and an app that checks its caller that way would refuse itself (`PickerDiscoveryTest`).
  - `ShadowSimDocumentsProvider`: Robolectric's ContentResolver calls the two older forms of `query`, which every DocumentsProvider refuses ("Pre-Android-O query format not supported"), so a provider an app ships could not be listed either. They go to the Bundle form.
  - A file is opened for reading directly. The framework goes through MediaStore, which here answers for the app: a file `adb push` or `--sdcard-file` put there was a SecurityException.
  - Who watches a folder is told at once of what the app does through the provider, and by Robolectric's FileObserver of what comes any other way, seconds later on a Mac; so sometimes twice.
  - Android/data, Android/obb and Android/sandbox are not listed, and the folders Android gives no app as a whole carry FLAG_DIR_BLOCKS_OPEN_DOCUMENT_TREE. These are a device's rules, not a protection: the app reaches the same files with
    java.io.File, and the launcher's sandbox is what holds it.
  - Not done: grants. Any URI of the provider opens, given or not, where a device throws SecurityException, and what `takePersistableUriPermission` keeps is gone at the next launch. Also `copyDocument` (as in the framework's class), search, recent documents,
    a volume for a folder of the Mac. A file OPEN_DOCUMENT gives is still `PickedFiles`', read-only and no document URI, also for one under /sdcard. A document made here is the app's own in MediaStore.
  - `DocumentsTest` (the URIs written as the chooser gives them), `slot-check.sh` (a pushed file), `apksim://documents` in `ci-smoke.sh`. Checked by hand on a Mac with LocalSend (Send > Folder: two files, one in a subfolder). Not compared with a device.
- `SysFiles`: hardware state files under `/sys` an app reads itself (a camera privacy cover's `cam_privacy_state`;
  issue 376). `--sysfs /sys/PATH=VALUE` (repeatable, `-Dapksim.sysfs.N`, warm launches too) and the `sysfs` command
  (`sysfs`, `sysfs PATH`, `sysfs PATH VALUE...`, `sysfs clear PATH|all`; chain `key CAMERA` for the app to re-read) back a path with a file in the
  process's scratch folder (value plus a newline). The translator sends the path String of `new File(String)`,
  `new FileInputStream(String)` and `new FileReader(String)` through `SysFiles.map`, so File.exists, FileReader and
  `File.toPath()` reads see it; `Paths.get`/`Path.of` and `File(parent, child)` are not mapped. Only `/sys/` paths (at most 32 entries); a page may carry `--sysfs` (8 seeds, values to 128 characters) and send `sysfs /sys/PATH VALUE` and `sysfs clear /sys/PATH` (`SysFiles.validPath`: 1-16 plain segments, no `.`/`..`; a tab's runs of spaces in a value become one); the app sees the backing file's path from `File.getPath`. Seeded just before Application.onCreate, so the constructor and attachBaseContext read nothing. The translator's output for every class calling those three constructors changed on purpose.
  Running instances only (seeded in `Host` after `SlotDevice.take`). The test app's `apksim://slot` shows
  `/sys/devices/apksim-test/state` ("sysfs: 1") with a Reread button.

## Resources on ART

`Resources` reads values, `Table` one `resources.arsc`, `Themes` the attributes.

- **Sets.** The app has one APK (`Source`). An `AssetManager` that the app makes has its own list (`Assets`), which
  `addAssetPath` fills: plug-ins, skins and Compose previews read other APKs this way. Of two that have a resource the first added
  gives it, of two that have an asset file the last. A string's index names its table too: each table starts at a base of its own.
- **Archives.** `GuestZip` gives the JDK's `ZipFile` or `JarFile` an installed APK read-only, or a copy from
  `GuestFiles.archive` with `OPEN_DELETE`. Only an APK kept for `addAssetPath` needs `deleteOnExit`, which keeps
  each name until the JVM exits even after the file goes. `JarFilesTest` checks the directory, manifest, signers
  and changed entries. `GuestNet` resolves relative `jar:` URLs inside the archive. A fragment alone keeps the
  current entry (`JavaResourceTest`).
- **Scopes.** Resources for another configuration, density or set carry a `Scope`. `Framework.inScope` puts the receiver's in force
  for the time of a call (`Resources.enter`, `leave`), so code further in asks `vm.resources` and gets the right values. A theme and an
  array keep theirs (`Contexts.keep`). A call on a view is in no scope: what takes a resource's ID there uses `Contexts.within` or
  the theme (`Attrs.drawable`).
- **An app's own `getResources`** (AppCompat, a library's wrapper) is asked only for the calls that Android answers with it
  (`Contexts.READS`). Asking earlier makes the resources too early, and AppCompat then refuses the night's configuration.
- **Which variant** (`ResConfig`, `Table.chunk`) is AOSP's `match`, `isBetterThan` and `localeDataCompareRegions` of Android 17, the
  only version simulated. Of two densities around the screen's the higher one is scaled down, however near the lower one is
  (since Android 13), and `nodpi` counts as the highest. The rules are no order of all variants: a locale that is no better
  still goes on to the later qualifiers, so `values-en-rGB-land` beats `values` for US English in landscape. `chunk` therefore
  compares each with the best so far in the table's order, as `FindEntryInternal` does. Sorting the variants first gave others.
  Parent, representative and script data cover the languages with two letters. The pseudolocales `en-XA` and `ar-XB` have scripts of
  their own there, which keeps an app's `values-en-rXA` from other readers of English. Checked against AOSP's C++ with
  600,000 random sets of variants: the same choice in all. Not read: a locale's variant (`valencia`) and a release's minor version (`values-v37.1` matches too).
- **Merged styles** are kept for the last three configurations. The current one is compared, not hashed: hashing the
  configuration for each lookup cost 3 % of a launch.
- **A theme copied to resources with other APKs** (`setTo`) keeps the platform's attributes whose values mean something there: no
  reference to the other APK and none of its strings.
- **Nine-patches** of a lower density keep their pixels and are enlarged when drawn, from target 28 as on Android, so that the
  fixed edge's colour does not run into the stretched middle.
- **The platform's strings** that an app can name, widget texts and permission and group labels and descriptions
  are in `framework.zip` with their translations. The permission translations take the uncompressed resource table
  from about 966 KB to 4.4 MB. Other private strings keep their default text.
  The languages are written as sparse types, which list the few entries they have.
- Checked by `ResourcesUpgradeTest`, `ThemesUpgradeTest` and the engine's `ResourcesTest`, and by 16 apps' first screens against the build before.
- Not done: overlays, `ResourcesLoader`, the layout as a value's source (`getSourceResourceId` answers the default for an attribute of the tag).

## Guest paths on ART

`ArtSysfs` uses `GuestFiles.real` and `FileOperations` checks the normalized guest NIO path against
the app's own data directory. Windows host paths rejected colons in LED names, treated backslashes
as separators and matched package names regardless of case (`WindowChromeParityTest`, `GuestFilesTest`).

On Windows, `Sqlite` gives the system library extended paths for long private filenames, including
attachments. With Windows SQLite 3.43.2 a 254-character path opened but the first write in WAL
mode failed with SQLITE_CANTOPEN. The prefix leaves room for journal names, and the optional
`win32-longpath` VFS allows longer names still.
`DatabaseTest` writes both databases under a temporary directory longer than 260 characters.

## Data slots in the standalone DEX interpreter

`--engine art --data-slots NAME` takes the first unlocked `NAME-N` starting at zero. `DataSlot`
keeps a file lock through the run and writes an independent image under
`STATE/cache/art-data/pkg-PACKAGE/NAME-N.bin`. Guest paths remain keys in `GuestFiles`.
Only app data and shared storage go into the image, under the existing entry, path and byte
limits. Slot directories, lock files and images reject links. On orderly exit guest workers
stop, SQLite connections close (rolling back open transactions and checkpointing the WAL),
and the engine streams the files to a temporary image with a checksum. It replaces the old
one atomically before removing temporary SQLite files. A corrupt image fails startup.
`--fresh` clears only the acquired slot. An abrupt stop loses changes since the last image.

GuestFiles marks nodes that have extended attributes with a bit above the permission bits.
The count and length-prefixed attributes precede the contents. Unmarked nodes keep the old
layout. Older readers reject images with the new bit. Values are at most 64 KiB and the guest
has a 16 MiB budget including keys and entry overhead. DataSlotTest covers files, directories,
restores after a restart and reopening a slot. For a symbolic link the attributes precede its target.

Symbolic links and FIFOs are in the image too, and in the one an app restart carries (issue 1748: both were
left out, so a link was gone at the next launch and its target stayed). `GuestFiles.save` writes -2 and the link's
text, or -3, where a file has its size and a folder -1. Images without them read and write as before; an older build
refuses one that has them (`--fresh` clears it). The text is kept as the app wrote it. It can point out of the app's
files, at nothing or at itself: only the guest's resolver follows it, when the app uses it, so it never
names a file of the host's. An image with an entry below a link is refused. `symlink` has
Linux's limit of 4095 bytes for a target. `--data-file` and `--sdcard-file` refuse a path that leads through a
link kept in the slot, as the default engine does. Flight recording checkpoints still omit links on both engines (`SlotPack`).

Without a slot the VM still starts empty. Both modes accept `--data-file` and `--sdcard-file`
before application attach, with the shared seed validators and limits. Slots and preference
seeds enable `PreferenceFiles`, which reads and writes Android XML in guest `shared_prefs`
(up to 16 MiB per file). Instrumentation uses its own isolated guests. Install times, device
settings and the default runtime's data directories remain separate. `DataSlotTest` covers
real SQLite, seeded and edited preferences, a spilled file, mode bits, shared storage,
concurrent slots, fresh, corrupt images, links and FIFOs the app made, images from before those, and refusal of
linked images and locks.

`data save DIR` on ART (`SavedData` there) writes that same image, `apksim-data.bin`, with `apksim-data.json` (package, versionCode, granted
runtime permissions, `engine`). The app goes on, so `DataSlot.copy` does not use `recoverForSave`, which needs the database to itself: each database
is copied while a read transaction of its own holds it at one commit, through the file channel that the guest already has on it, because closing
another descriptor of that file would drop the process's SQLite locks. A database that stays locked for 2 s fails the save. The write-ahead log goes
into the copy. The two files are written under temporary names and renamed one after the other, as the Mac sandbox allows a control client's files by name; so DIR has to be
under `/tmp` or the state folder there. `--data-from DIR` empties the slot and reads the image in before `--data-file`, `--sdcard-file` and `--setting`.
When the app restarts its process, only the permissions are given again. Each engine refuses the other's folder. Not with `--processes declared` or `--instrument`, and there is no `data backup`.

## System state an app reads
Values every device has and Robolectric leaves at zero, null or an exception, found by the device-difference probe (docs/conformance.md).
Each is a lazy shadow (`SimRunner.BASE_SHADOWS`) that works the answer out in the call, so a launch pays nothing for one nobody asks; what a test sets
through Robolectric's shadow, or the app through the framework, wins. In test runs and running instances alike. `DeviceStateTest` and `AppTaskTest` state
it; both also pass on an API 37 emulator (but for the shadow-only tests, skipped there).
- `ShadowSimPackageManager`, for a list of the installed apps (not a lazy shadow: each package as it is added, each answer as it is given):
  every `ApplicationInfo.storageUuid` is the internal volume's, where Robolectric left null for the packages it did not parse from an APK, and
  `PackageInfo.gids` is null unless `GET_GIDS` asks for it. Obtainium's list failed on both. `InstalledPackagesTest`. Not done: the other fields that
  Robolectric fills in without their flag (`requestedPermissions`, `permissions`, `reqFeatures`), and `gids` from `getPackagesHoldingPermissions`,
  from the hidden `getPackageInfoAsUser` with `PackageInfoFlags` and with the hidden `MATCH_FACTORY_ONLY`.
- `ShadowSimStatFs`: the host's disk, with the JDK's own calls, so a full Mac is a full device. A path of a device that the host lacks (`/data`,
  `/system`...) has the figures of the app's data folder; another that does not exist throws IllegalArgumentException, as `statvfs` failing does on a
  device (Robolectric: zeros). `getBlockCount()` and the other int getters stop at `Integer.MAX_VALUE` (8 TB). A beamed app sees a 128 GB device, half of
  it free, always: a web site's APK must not learn the size of the visitor's disk nor follow its free space (`Os.statvfs` and `Os.fstatvfs` say the same; only in part: `java.io.File`'s getTotalSpace and getFreeSpace, and native `statvfs`, still show the host's).
- `ShadowSimStorageStatsManager` (and the kit's `StorageStatsManager` on ART): the volume's size is `StatFs("/data")`'s, and the app's own figures are its
  APK, its data folders and its caches, counted when asked. Another package's or the whole user's throws SecurityException, as without usage access.
  `ShadowSimTextToSpeech` (and the kit's `TextToSpeech`): no speech engine, so `onInit` gets ERROR, which Robolectric never sent. `PlatformAnswersTest`.
- `ShadowSimActivityManager`: `getMemoryInfo` is a phone sold with 8 GB (7,600 MB in total, about 4,600 less this process' Java heap available, threshold
  216 MB, never `lowMemory`), on every `--device`, not the host's memory: an app on a 64 GB Mac would size its caches for it. The
  `getProcessMemoryInfo` result has one Debug.MemoryInfo per requested pid. For this process dalvikPss is
  the same used-heap estimate in KiB, not measured PSS. Other fields and other pids are zero. A background
  monitor crashed after a minute when the framework returned null instead of an array. DeviceStateTest checks
  missing and repeated pids and an empty request. The
  `memory` command sends trim callbacks and does not change these figures. `getDeviceConfigurationInfo`: touch screen, keyboard and navigation from
  the system's Configuration (`Device.configuration`; a TV's follow), GLES 3.0, the newest a context here has (`ShadowSimGLES30`; nothing of GLES loads for the question).
  In a running instance `getRunningAppProcesses` and `getMyMemoryState` follow the app (`Host.processState`, issue 1358;
  Robolectric says FOREGROUND for good): 100 (TOP) in front, 325 (TOP_SLEEPING) behind the lock screen (100 for an activity over it, 400 with the home screen over the app), 400
  (CACHED_ACTIVITY) behind the home screen, 400 (CACHED_EMPTY) while there is no activity yet (`--no-activity`, after
  `am force-stop`). Firebase Messaging asks this from its own thread and, behind home, shows a notification message itself instead of
  calling the app's service. Not done: a running service or receiver does not raise it (125, 300 on a device), and
  `getUidImportance`, `getPackageImportance` and the importance listeners stay Robolectric's. `scripts/push-check.py`.
- `AppTasks`: the app's one task, whose id `Activity.getTaskId()`, `getAppTasks()` and `dumpsys activity` give (`Host` keeps one stack). Its info is read from
  the activities alive at the call, the one whose onCreate is running included (`appTasks[0].setExcludeFromRecents(true)` is called there).
  `AppTask.finishAndRemoveTask` takes the task out of `getAppTasks()` in the call and finishes the activities it had then on the main thread
  after the call returns, without the app's own `finish()`, as the system does: a running instance then exits, and its exit line names the caller.
  Ids, as an API 36 emulator gives them: an activity asked for while no other is alive starts a new task with a new id (1, then one more
  each time), whether the last one was removed (`finishAndRemoveTask`, either kind) or only finished (`finish()`, `ActivityScenario.close()`):
  the emulator gave each `ActivityScenario.launch` after a close a new id too, and never gives one twice, so an app that warns once per task
  warns again. Which task a start goes to is settled when the app asks for it (`AppTasks.requested`, from `execStartActivity`), as in the
  system's call, not when apksim makes the activity: after `startActivity(next); finish()` the caller is finishing by then, and `next` got a new id.
  As AOSP 16's `ActivityStarter` does it: the task with an activity that is not finishing; else, without `NEW_TASK`, the finishing caller's own
  (`finish(); startActivity(next)`); else a new one. Once `finishAndRemoveTask`, either kind, has left no activity, it is a new one: with `NEW_TASK` that is
  AOSP's rule, without it not compared with a device. A start asked for before the removal and made after it gets a new id too, where a device removes that activity with the task. A finishing caller's start of a `singleTask` activity, which the system treats as `NEW_TASK`, stays in the
  caller's task here. `StartActivityTest` has the hand-offs (`--start-activities`). The task keeps the intent it was started with and its excluded flag when that activity has gone, as `Task.getBaseIntent` does (`AppTasks.startedWith`). ART settles all of it in the call too (`AppTask.asked`). One started while another is alive joins its task, so `FLAG_ACTIVITY_MULTIPLE_TASK`, `NEW_DOCUMENT` and `documentLaunchMode` get a
  new id only when no task is left; over a live activity they share its id, where a device makes a second task (one task, one stack: two would
  need a stack per task). What ends several activities does keep to a device's tasks (`AppTasks.Border`, below). An activity keeps its task's id while it finishes (an AppTask handle for a removed task then throws, "Unable to find task
  ID n"), -1 once destroyed; a recreated one keeps it (the same `ActivityController`, `ShadowSimActivity.attachController`), and so do those the
  `process-death` command rebuilds (`AppTasks.rebuild`), as the system keeps a task through its process's death. A running instance's
  first task is 1, cold or warm (the activity of a standby's warm-up had it too, so `StandbyWarmup` ends with `AppTasks.reset`; until then a warm
  launch began at 2), also after an MCP process death in a new JVM, and stays 1 while an activity is left (a hand-off
  included); the `restart` command, which drops the stack first, and a start after the last one finished, by the rules above, give the next id. The ids of launches, removals and `recreate()` were checked with `AppTaskTest` on the emulator and here.
  `moveToFront` comes back from `home` (not from `lock`; not under `apksim os`, where the shell
  says who is in front: one stderr line). `addAppTask` answers -1. Not done: there is no Recents screen, so an app whose last activity has finished has no
  task, where a device keeps the entry until it is removed; none in Application.onCreate before the first activity; `moveTaskTo` and
  `requestWindowingLayer` never call back; `getRunningTasks` and `getRecentTasks` are still empty; `isTaskRoot` is Robolectric's (true).
  `Activity.finishAffinity` ends the caller and those below it in its task, down to the first of another `taskAffinity`; those above stay. It throws for an activity that has set a result.
  `Activity.finishAndRemoveTask` ends the whole task when the caller is its root, and otherwise only the caller, whose result it sends. One that has finished already is no root any more.
  The task of these two is the one a device would have, settled as each activity starts from the start's flags and its manifest (`AppTasks.Border` and `settle`, ART's `AppTask.Border` and `border`), as
  AOSP's `ActivityStarter` and `RootWindowContainer.FindTaskResult`: that of the one that asked, also when that one has finished; with `NEW_TASK`, for a `singleTask` one,
  from a `singleInstance` one or from no activity, the task whose root has its class, else its affinity, else a new one, passing over a task with a `singleInstance` one on top; with `MULTIPLE_TASK` always a new one, which later starts find; a document and a
  `singleInstance` one have their own, which none finds. One that answers somebody (started for a result, or with `FORWARD_RESULT` by one that was) is in its caller's. Of `startActivities`, each but the
  first is asked for by the one before it (`AppTasks.several`, hooked at the `startActivities` of an activity and of `ContextImpl`, because androidx.test's Instrumentation starts each by itself). No
  activity asks for what the application, a service or a sent `PendingIntent` starts, whichever context that one was made with: a device adds `NEW_TASK` then, to the first of several only. An activity
  that starts an `IntentSender` does ask for it (`AppTasks.sent`, which a tap on a notification goes through too; ART's `Launches.background` and
  `PendingIntents.starts`). When it asks for a result and the sender is of several (`getActivities`), nobody hears of one, and with a `getActivities` of a single intent
  it does, as on the emulator (`Client$Sent` of the results fixture). On the default engine the intent that the activity gets is without that flag. Not done: a `PendingIntent` with the very
  intent that the task was started with only brings the task to the front on a device, and makes another activity here; a test run on the default engine
  records the start of a `PendingIntent` and makes no activity; a process of its own with no activity gives `NEW_TASK` to each of several. Two without an affinity
  (`taskAffinity=""`) count as alike in one task, as on the emulator. Before this, all were in one task, so `finishAffinity` in a `singleInstance` screen closed the app. Only these two calls and `navigateUpTo` know of it: ids, `isTaskRoot`, `AppTask`'s
  calls, `CLEAR_TASK`, `CLEAR_TOP` and the search for a running `singleTask` activity still have one task, and a document that a start would find again is made anew. Before #1880 both ended only the caller on the
  default engine. Another thread may make both calls, which have reached the system when they return: what they throw comes at once, `isFinishing()` is true at once (android-17.0.0_r1's `Activity` sets `mFinished` there), and a start right
  after joins no activity or task that goes. Only the ending is left to the main thread (`AppTasks.end`; ART's `Framework.finish`, where a start that waits comes first), and none of them comes up in between. ART's `Framework.stack` is replaced as a whole at each change (`change`), so that the walk of another thread sees no activity twice or not at all while the main one makes them again.
  What calls an activity may have kept it from before it was made again (a rotation, `recreate`). A call that ends it (these two, `finish`, Back, `navigateUpTo`) ends the
  one in its place then, with the result that the old one has set. So does a `finish()` in the `onDestroy` of the old one. `finishActivity` and a start for a result are
  the new one's too (`AppTasks.now`, `ShadowSimActivity.ending` and `TestActivities.madeAgain`; ART's `Screen.now` and `ending`, and `Framework.recreate`). Measured on
  the API 37 emulator with `Client$Turned` of the results fixture. By AOSP's source only: Back from an old one of the root that the launcher started leaves the app running.
  All of them are finishing before the first is destroyed, so none comes up in between, and what one below had set as its result is not sent. The app's own `finish()` is not
  called, except that of one in another process, which its stand-in asks to finish. An activity in another process asks the default one, which has the task whole (`AppTasks.asked`). The
  activities on the glasses are a task of their own here, and so is the home screen with the widgets, whichever of the app's are over and below it; a widget's settings, and what those open, are in the home screen's task. One that asks from the `onStop` or `onDestroy` of its own end has its place
  still (`Host.leaves`, `Glasses.leaves`, `Framework.stackOf`; not in desktop mode). `process-death` makes each again in its task (`AppTasks.remade`). `finishActivity(int)` ends what was started for that result, and sends none that it had set
  (`Host.finishChild`); in a test run such a start is only recorded, and in another process the call does nothing. One that is finishing hears of no result any more (`ActivityResults.finished`).
  `FinishTaskTest` in a test run, and `Client$Ends` and `Client$Tasks` (a table of chains of starts, and what is left of each) of the results fixture in a running app, on both engines and an API 37 emulator. ART has the calls in `Activities`; there both calls of an
  activity in another process still see only those of its own process.
  `Activity.navigateUpTo` (`NavUtils.navigateUpFromSameTask`, and `onNavigateUp` with an `android:parentActivityName`) finds the nearest activity below the caller, in the task that a device has them in, that the
  intent names (one started through an alias by the alias's name only), and ends the caller and those between: the caller's result is sent, and theirs are not. Then it starts the intent as it is, for that parent
  (`AppTasks.Up` and `navigateUpTo`; ART's `AppTask.Up`, `Launches.up` and `goUp`), and that start decides the rest. Without `CLEAR_TOP`, those over the caller stay. A standard parent ends and another is made, on top. With
  `SINGLE_TOP`, or a `launchMode` that is not standard, the parent takes the intent in `onNewIntent` if nothing is over it, or if what is over it goes: with `CLEAR_TOP`, or if it is a `singleTask`,
  `singleInstance` or document one. `REORDER_TO_FRONT` brings the parent over the others. Where a device takes the parent for the one that waits for the start, it hears a cancelled result for the request 0 too
  (`Up.answered`). Without the parent the call answers false and only the caller ends. An activity in another process asks the default one, which has the task whole, and waits for its answer
  (app-processes.md). Measured on an API 37 emulator with `NavigateUpTest` and, in a running app, `Client$Ups` and `Client$Ways` of the results fixture (58 ways, with what is left and what each hears).
  What differs: after `navigateUpTo`, unlike after the calls above, a device says `isFinishing()` only from `onPause`, and here it is true right after the call; on the default engine, a test run and the glasses have no result for the request 0, nor has a parent in another
  process, and `REORDER_TO_FRONT` does not bring the parent over others in a test run and on the glasses, where another is made, as an ordinary start with it does everywhere on that engine; a test run without `--start-activities` makes no other
  parent, and a standard one stays, also with `CLEAR_TOP`; and `shouldUpRecreateTask` is always false on both engines. `onNavigateUpFromChild` only calls `onNavigateUp`, as in AOSP. Another thread gets the answer too, and the activities end on the main one (ART waits for it). Before #1907 the default engine answered false and did nothing.
  On ART the new parent is the task's root in its `onCreate` already (`isTaskRoot`), as on a device. Any start with `CLEAR_TOP` ends activities as `RESULT_CANCELED`, whatever they had set; one with
  `NEW_TASK` and `CLEAR_TASK` still sends what they had.
- ART keeps a full battery on mains power. Broadcasts resolves the charging drawable when
  the battery sticky is first requested and checks protected actions before any sticky change.
  A rejected send or removal leaves the original intact. DeviceStateTest checks the resource,
  charge and status against BatteryManager. Unsupported integer properties return zero for
  targets below 28 and Integer.MIN_VALUE for newer ones.
- `ShadowSimBatteryManager`: the properties come from the sticky ACTION_BATTERY_CHANGED (`SystemBroadcasts.battery`: full, discharging, as before, until the `battery` command (control-commands.md); now with its
  icon, cycle count and charging status), so the two agree, also after a sticky broadcast a test sends. 4,000 mAh when full; the current is negative while
  discharging. The energy counter stays `Long.MIN_VALUE`, as on the emulator.
- `ShadowSimUiModeManager`: the mode type and night mode of the system's Configuration, so `--device tv` and `appearance dark` are seen; not the caller's
  resources, whose night mode AppCompat overrides. After `setNightMode` the app's own value stays until the next `appearance`, and no configuration follows from it (as
  before). Providers and Application.onCreate run before the launch's qualifiers and `--appearance` reach the Configuration: there
  both it and `getDeviceConfigurationInfo` read what the launch asks for (`Device.configuration`), while `Resources` still has Robolectric's light phone.
- `PackageManager.getProperty` and `queryApplicationProperty`/`Activity`/`Provider`/`Receiver`/`Service` (`ManifestProperties`): the app's `<property>`
  elements (API 31), which Robolectric answers `NameNotFoundException: unsupported` and its `PackageParser` drops. Read from the APK's
  `AndroidManifest.xml` through its own `AssetManager` when an app first asks, so a launch that never asks pays nothing; typed as
  `ParsingPackageUtils.parseMetaData` types them. As in the system's `PackageProperty`, a component's and its application's do not
  answer for each other. They are asked for through the `PackageManager` called, so `Application.attachBaseContext` may ask its base
  context before `super.attachBaseContext`, as it may for `getPackageInfo` and the app's signers, which threw a NullPointerException there too; `checkPermission` still does. Not done: another package's: `getProperty` finds only what is installed here, and a query sees the app's own package only.
- The `PackageManager` calls with flags of a type of their own (API 33: `ComponentInfoFlags` and the like) answer as the older ones with an int
  (`ShadowSimPackageManager`, issue 1767). Robolectric has only the int form of `getActivityInfo`, `getProviderInfo`, `resolveContentProvider`,
  `queryContentProviders`, `queryIntentContentProviders`, `queryIntentActivityOptions`, `getPackageGids` and `getPackagesHoldingPermissions`, and neither form
  of `getPackageInfo(VersionedPackage, ...)`. The others reached its `IPackageManager`, which throws: an app with WonderPush's SDK crashed in `onResume`. Three of
  the int forms were stubs: `queryContentProviders` and `queryIntentActivityOptions` gave null, and `getPackageGids` no ids, for a package that is not installed too.
  `PackageInfo.gids` and `getPackageGids` have 3003 for an app with `INTERNET`, else nothing; Robolectric said 0, root's. ART had all of them but
  `getPackageGids`, the class `VersionedPackage` and the specific intents of `queryIntentActivityOptions`. `PackageManagerFlagsTest`, on both engines. Not done:
  `queryIntentActivityOptions` keeps an activity whose filter has an earlier one's action.
- `getSharedLibraries`, `getDeclaredSharedLibraries` and `getSystemSharedLibraryNames` (`SystemLibraries`, on both engines, issue 1782). The first two threw, and the names were
  none on the default engine and two on ART. The list is the `<library>` elements in the permission files (`etc/permissions`, `etc/sysconfig`, and those of the modules) of the API 37
  emulator images, `x86_64-37.0_r06` of AOSP and `google_apis` `x86_64-37.0_r08`, as far as the two agree; `SystemConfig` and `ComputerEngine` of `android-17.0.0_r1` say what becomes of them:
  | Where | Libraries |
  | --- | --- |
  | `/system/framework` | `android.test.base`, `.mock` and `.runner`, `android.hidl.base-V1.0-java`, `android.hidl.manager-V1.0-java`, `org.apache.http.legacy`, `javax.obex`, `com.android.future.usb.accessory`, `com.android.location.provider`, `com.android.media.remotedisplay`, `com.android.mediadrm.signer`, `com.android.nfc_extras` |
  | `/system_ext/framework` | `androidx.window.extensions`, `androidx.window.sidecar`, `android.telephony.satellite` |
  | the ipsec module | `android.net.ipsec.ike` |

  Each is `TYPE_BUILTIN`, without a version, declared by `android`, and they come in the order of their names' hashes, as the system's ArrayMap has them. The dependent packages are the app itself, if its
  `<uses-library>` names the library (`required="false"` counts), by the system's rules for old targets (`SystemLibraries.used`). `getDeclaredSharedLibraries` is system API that
  reflection finds: without `ACCESS_SHARED_LIBRARIES`, which no app is granted, it is the system's SecurityException. `SharedLibrariesTest`.
  Left out, because it differs between devices: what only one image has (`android.ext.adservices`, `com.google.android.dialer.support`), a maker's own, and the native libraries of
  `/vendor/etc/public.libraries.txt`. Also left out: what system packages that are not installed here declare (`android.ext.shared`, the CTS shim's), and the other packages that depend on a library.
  A watch, TV, car or headset has the phone's list, not its own. Being listed does not put a library's classes on the app's class path
  (issue 1691), and `ApplicationInfo.sharedLibraryFiles` is still null.
- The public `PackageManager` calls that were still not answered (issue 1794): `canPackageQuery`, `getTargetSdkVersion`, `isPackageStopped`, `getMimeGroup`, `setMimeGroup`,
  `requestChecksums`, `setApplicationCategoryHint`, `isAppArchivable`, `getArchivedPackage`, `getLaunchIntentSenderForPackage`, `relinquishUpdateOwnership`,
  `updateInstantAppCookie`, `clearInstantAppCookie` and `getAppUidForPrivateComputeCoreUid`. On the default engine they reached Robolectric's `IPackageManager`, which throws; ART had none of them.
  `ShadowSimPackageManager` and ART's `PackageCalls` answer as `android-17.0.0_r1` does for an ordinary app that adb installed, with the system's exceptions and their texts:
  - `canPackageQuery`: an unknown package is a NameNotFoundException. The app itself sees what it is shown, and another app with a target below 30 sees all. The `<queries>` of another app
    are not read, so the question whether one with a later target sees a third app still throws.
  - MIME groups (`MimeGroups`; on ART, `PackageCalls.filter`): what `setMimeGroup` says changes which intents the filters with `<data android:mimeGroup>` take. Robolectric's parser drops the names, so the
    default engine reads the manifest for them when the app first asks. They and the instant app cookie are in memory only: gone at the next launch, where a device keeps them.
    On ART all guests of a test run share the parsed manifest, so the types go into the guest's own copies of its filters. `MimeGroupsTest` has two tests that each leave a type behind for the other.
  - `requestChecksums` (`ApkDigests`, on both engines): the 1 MB chunk digest that the APK's v2 or v3 signature states, and those that are asked for, fs-verity's too. No installer gives any
    here. On ART `PackageCalls` pairs each installed split name with its own file when `includeSplits` is true.
    The base checksum has a null split name either way.
  - Nothing here has an installer that can bring an app back, an update owner or a Private Compute Core uid, so those calls say no or refuse. A test that makes the app its own installer
    (`setInstallerPackageName`) may set its category on the default engine.

  ART lacked 49 more public methods, and such a call ends a test. 30 of them are in `PackageCalls` now: icons, banners and logos by component, intent or package, `setComponentEnabledSettings`, `getChangedPackages`, `getModuleInfo`, `verifyPendingInstall` and others.
  `PackageManagerCallsTest` calls every public method by reflection and fails on one that is not answered. Its list is the hidden methods that it leaves out. The other 19 are issue 1813's, below.

  Hidden calls, on the default engine: Android 16's `hiddenapi-flags.csv` lists 60 of the `PackageManager` calls that still threw. An app's reflection finds 26 of them. Seven have no API of their own
  (`unsupported`) and are answered now: `getSigningKeySet` (a token for the app's own keys), `getKeySetByAlias` (always an unknown alias, as `<key-sets>` is not read), `isSignedBy`, `isSignedByExactly`,
  `addPreferredActivityAsUser`, `replacePreferredActivityAsUser` and `setInstantAppCookie`. All four forms that set a preferred activity refuse an app without
  SET_PREFERRED_APPLICATIONS, as the system does; Robolectric's two recorded it. The other 19 are `@SystemApi`. Of those, the three queries for a `UserHandle` that take a flags object
  are answered as the calls for no user, and so is `resolveContentProviderAsUser` with one, which a phone blocks. Robolectric's `queryBroadcastReceiversAsUser` and `resolveContentProviderAsUser` were always null, and `queryIntentContentProvidersAsUser` always empty.
  ART shows no hidden call to reflection: NoSuchMethodException.
  Not done: 16 `@SystemApi` calls that still throw on the default engine (issue 1814), most of which want a permission that an ordinary app cannot have (`getInstantApps`, `setHarmfulAppWarning`, `canUserUninstall` and others).
- The last 19 public `PackageManager` methods that ART lacked (issue 1813), and the same calls on the default engine, where most gave a stub's answer (null, false, or nothing). Both answer as `android-17.0.0_r1` does for an
  ordinary app that adb installed, with the system's exceptions and their texts. What both share is in `PermissionTable`.
  - The platform's 16 permission groups and about 1,100 permissions, from its own manifest. The default engine reads that of its framework jar, as it did for the levels (`InstallState.platformPermissions`). ART has
    `permission-table.txt` (77 KB), which `scripts/art-framework-table.py` writes from the SDK's, and reads it when an app first asks. Labels, descriptions and group icons are the platform's resources, so the permission prompt of
    the default engine has the system's words too ("take pictures and videos", before "use the camera"). `getText`, `getDrawable` and `getResourcesForApplication` take their package, "android".
  - A declaration says `UNDEFINED` as the group of a runtime permission, since Android 10. The groups that a phone shows are PermissionController's `PermissionMapping`, which `getPlatformPermissionsForGroup` and `getGroupOfPlatformPermission`
    answer from. Health Connect's and Android XR's are not in it.
  - `addPermission`, `addPermissionAsync` and `removePermission` work in a `<permission-tree>` of the app's manifest, and refuse the rest. They are in memory only: gone at the next launch, where a device keeps them.
  - The allowlists of restricted permissions and `setAutoRevokeWhitelisted`: adb is no installer on record, so the system refuses them.
  - `queryInstrumentation` and `getInstrumentationInfo`: the test APK's, the app's own, and on the default engine those of the APKs that adb installed.
  - `getPackageArchiveInfo` and `parseAndroidManifest` (`ApkFile` on ART): any APK that the app can read, by its path or an open descriptor. A file that is no APK gives null, or the system's IOException. The signature is checked when the flags ask for it, and
    a changed file then gives null. An item whose `publicSourceDir` is another APK has its label, icon and resources from there. A permission has no such path: its package is not installed, so its label is its name
    and its description null, as on a phone. On the default engine the framework's own parser does it. For an installed app's own file Robolectric
    gave the stored PackageInfo, whatever the flags, and the descriptor's form found no manifest.
  - `setInstallerPackageName` on ART: an app that targets Android 11 or newer gets the system's SecurityException. The default engine still takes any installer, which tests use.

  Checked by `PackageManagerCallsTest`. What was left is the next entry.
- The package "android" and what ART's `PackageManager` lacked of a manifest (issue 1818), as in `android-17.0.0_r1`. The default engine's `getPackageArchiveInfo` is the framework's own parser, so its answers were what ART was compared with.
  - "android", the system itself: `getPackageInfo`, `getApplicationInfo`, `getPackageUid`, `getPackagesForUid(1000)`, `getNameForUid(1000)`, `getApplicationEnabledSetting`, `checkSignatures`, `hasSigningCertificate`, `isPackageSuspended`, `getInstallSourceInfo`
    and `getInstallerPackageName` (nobody installed it) and its resources, where both engines threw NameNotFoundException or another refusal. `createPackageContext("android")` and `("system")` give a copy of the caller's own context, as `ContextImpl` does; ART refused them. `PlatformPackage` has what both share. The default engine lets the framework parse its own jar's manifest (about 12 ms a call, 116 ms the first time on a 4-core Linux machine),
    so the components and requested permissions are there too. ART has the values of `SystemApps.platform`, without those. `framework.zip` has the label and the icon.
  - Its certificate is AOSP's public `platform.x509.pem`, SHA-256 `c8a2e9bc…2ab8`. The `framework-res.apk` of the AOSP emulator image `x86_64-37.0_r06` is signed with that one, by scheme v3 only, and like that image both engines' `Build.TAGS`
    says `test-keys`. A maker's phone has the maker's own, so an app that compares with a fixed digest of one phone finds another here. The times of install and update are 0, as no true ones are known.
  - On ART `ManifestFlags` makes the flags of the application and of the components, for the installed app as for an archive. Receivers had `FLAG_HARDWARE_ACCELERATED`, which they never have, and no component took over the application's value.
    Most of the other flags were missing. `configChanges` has the changes for which Android 17 makes no activity again (0x407b) unless `recreateOnConfigChanges` names them, and the app's activities are kept for those.
    `maxRecents` is 8 unless the manifest says another, and 0 for a receiver. `@bool` attributes of an archive are read from its own resources, and those of a split from the split that has them. A visible peer of `apksim os` has the flags of its manifest too.
  - On the default engine `checkSignatures` of two uids compares what signed their packages, where Robolectric's stub says that any two match, and `getPackagesHoldingPermissions` gives what its flags ask for, and not the stored object.
    `getInstalledPackages` gives signatures when they are asked for, as ART did. The uid 0 has no package and no name: Robolectric gave it each package whose uid is not known, so `checkSignatures` of 0 and another uid compared any one of them.
  - A peer of `apksim os` has the signature of its APK on both engines (`GET_SIGNATURES`, `GET_SIGNING_CERTIFICATES`, `checkSignatures`, `hasSigningCertificate`), read when something asks and not while the app launches, and again when the file has another time or size (`PerApk`: about 1 us a check, and 30 us or more when each check read the APK, on a 4-core Linux machine). It had none, so an app signed
    with the same key was "first not signed". A hidden peer is an unknown package, as `ComputerEngine.checkSignatures` has it. On the default engine one that binds a service here, asks a provider or sends a broadcast (whose sender is always named here) is seen from then on (`SystemLink.met`, as
    `AppsFilterBase.mImplicitlyQueryable`), without its components: it arrives on binder threads, and Robolectric keeps intent filters in maps without a lock. Its `ApplicationInfo.uid`, 0 before as its process picks it, is its real one from then on. A service can so compare `Binder.getCallingUid()` with its own uid. On ART no such call crosses between apps.
  - On ART a folder of split APKs is one package, as `ApkLiteParseUtils` and `ParsingPackageUtils` read it: the base, then the splits by name, with their components and the application's meta-data. Without a base, with two splits of a name or
    with APKs of two packages or versions it is null, as is a split alone. The signature is the base's only.
  - The meta-data of a `<permission>` is given with `GET_META_DATA` and not without. ART never gave it, and the default engine always gave it in `PackageInfo.permissions`. The platform's own permissions have none.

  Checked by `PackageManagerCallsTest`, with the APKs of `scripts/make-split-fixtures.sh`. Its `everyCallKnowsTheSystem` finds the next call that refuses "android" by throwing what it throws for a package that is not there. It does not see one that answers false, null or "denied" for it.
  `scripts/art-os-check.py` checks a peer's flags, and a peer's signature on both engines, with one signed alike, one that is not and a hidden one. `scripts/crossapp-check.py` (CI) has a provider and a callback compare the caller's signature with their own app's, and its uid with its `ApplicationInfo`'s. `VerifiedApkTest` holds `PerApk`.
  Not done: the components, requested permissions and meta-data of "android" on ART; `getActivityInfo` and the like for its components; `checkPermission` for "android", denied on both engines, where a phone goes by what its uid 1000 holds
  for every package that shares it (`PermissionService.checkPermission`), which is not known here.
  Both engines include the system in installed package and application lists. The default engine preserves a package
  a test installed under that name. Listing packages or applications on the default engine pays the same framework
  manifest parse as a direct lookup (about 10 ms) to give each caller fresh mutable objects and the flags it asked for.
  ART keeps translated permission and group strings. Group metadata follows
  `GET_META_DATA`, checked by `SplitPackageTest`. A running alias takes the configuration mask from its target.
  The installed app on the default engine still lacks `FLAG_KILL_AFTER_RESTORE` and `FLAG_CAN_DISPLAY_ON_REMOTE_DEVICES`: Robolectric parses it with an older parser. A peer of `apksim os` has `FLAG_INSTALLED` alone there: `SystemLink` makes it by hand while the app launches, and the framework's parser would take time then.
- `getInstallSourceInfo` (`ShadowSimPackageManager`): as after `adb install`: initiated by `com.android.shell`, no installer, source OTHER; an installer given with
  `setInstallerPackageName` is named. `getInstallerPackageName` is null then, where Robolectric could throw "not installed".
- `getResourcesForApplication` (`ShadowSimPackageManager`) of another installed package has that APK's resources: Robolectric's were empty (wear-watch-faces.md).
- `getApplicationIcon` (`ShadowSimPackageManager`) is the package's own icon, or the system's default one, unless a test set one. Robolectric had only what was set, and threw
  NameNotFoundException or gave null for the app itself: LocalSend's list of apps ended in a Dart type error. `PackageIconTest`.
- `EmptyServices`: RestrictionsManager (an empty Bundle, no admin), the global search's searchables and LauncherApps' installer sessions (none), and
  TranslationManager, whose every request is refused at once as on a device without a translation service: `getOnDeviceTranslationSettingsActivityIntent` held
  its caller for the framework's 60 s, and a translator's callback never came.
- Credential Manager (`EmptyServices.ShadowSimCredentialManager`, issue 1297) answers as a device on which no credential provider is set up. Robolectric's stand-in
  never did, so an app's "Sign in with Google" waited for ever. The answers are AOSP's `CredentialManagerService`'s, which differ per call, and were compared with an API 36
  AOSP emulator (its image has no provider):
  | Call | Framework | androidx 1.6.0 |
  | --- | --- | --- |
  | `getCredential` | `TYPE_NO_CREDENTIAL` | `NoCredentialException` |
  | `createCredential` | `TYPE_NO_CREATE_OPTIONS` | `CreateCredentialCustomException` |
  | `prepareGetCredential` | a result with nothing in it, whose handle gives `TYPE_NO_CREDENTIAL` | the same |
  | `clearCredentialState` | type `UNKNOWN` | `ClearCredentialUnknownException` |

  They come on the app's executor, from a thread that is not the caller's. A signal cancelled beforehand gets no answer; cancelling after the call is too late. An origin or
  allowed providers without their permission are a SecurityException. With `credentials-play-services-auth` in the app the answers are the same: from Android 14 on androidx
  asks the system, and uses that library only for requests such as restore credentials, for which it finds no Play services here. `scripts/credentials-check.py`. Not done: an app's own
  `CredentialProviderService` is not asked, and `isEnabledCredentialProviderService` is false.
- `ViewConfiguration.hasPermanentMenuKey()` is false (`ShadowSimViewConfiguration`), as on every device with a navigation bar.

## XML on ART

`GuestDocuments` routes the app's factories to `art/src/org/apache/harmony/xml`. Both parsers use the JDK's scanner and
its XML processing limits. The default engine already has libcore and native Expat (robolectric-overrides.md).
- **External DTDs and entities** are never fetched. DTD loading and external parameter entities stay off. For an app's
  SAX resolver the scanner can ask for a general entity, with external access still denied. `ExpatReader` gives it only
  a stream supplied by the app, or empty text even if the app answers with a system ID. Factory settings cannot enable
  fetching, validation or XInclude.
- **SAX** starts namespace-aware unless explicitly told otherwise, even though the factory reports false. Each parse gets
  a fresh scanner. Attributes expire after the callback. `XmlPositions` tracks a bounded window of the scanner's input
  to report the start of each tag in zero-based Unicode columns, including the two different positions of an empty
  element. A lexical handler passed as Object needs its Java peer for callbacks. The kit's `android.sax` and Passpoint
  OMA-DM tree reader use the same parser as `android.util.Xml`.
- **DOM** leaves general entity references empty. `DocumentImpl` keeps its association on the underlying JDK document so
  a child, even one found by XPath, leads back to the same guest document. An empty `DOMResult` gets one too.
  A caller explicitly naming the built-in JDK provider gets its own DOM with the same restrictions on external input.
  An implicit reader for a transform accepts namespaces and prefixes together. Android's explicit reader rejects that pair.
- **A stylesheet cannot call Java** (`FEATURE_SECURE_PROCESSING`; JDK 17 allows it by default). The `javax.xml.accessExternal*`
  properties in `art/jvm.options` refuse what a document or stylesheet names.
- **What has only an address** (an `InputSource`, `StreamSource` or `StreamResult`, also from an app's `URIResolver`) keeps it until it is
  read or written, and is then opened through the app's storage and network (`opened`, `source`, `result`), so network replay
  sees it. A reader the app wrote gets the address as it is, whatever its scheme. A filter it
  wrote over one of the JDK's gets an opened stream where the address leads to one. What `TransformerHandler.setResult` opens is not closed.
- **`SchemaFactory`** finds nothing, as on Android, unless the app brings Xerces. The default engine's works.

Checked headless on both engines with `JavaxXmlTest` and `XmlSaxTest`, including malformed inputs, nested parses and
entity expansion limits. Also checked on JDK 17 and 24 that a resolver's bare file address is ignored and a lower
`jdk.xml.entityExpansionLimit` still applies. The scanner is Xerces. Unmapped diagnostics keep its wording, byte streams
without an explicit encoding keep its encoding detection and tag positions, and positions outside element callbacks can
differ from Expat's. `LSParser.parseURI` and `LSSerializer.writeToURI` (DOM level 3) still open addresses themselves inside
the Mac sandbox.

### ART descriptors and file attributes

`GuestOs` shares the guest NIO user attributes, with create/replace checks and the private push marker
kept out of Android's xattr API. `/etc/hosts` is fixed guest data. Device streams retain their path for
`fstat`. Reflecting a descriptor number on an empty FileDescriptor opens no file. `ArmStreams` accounts
for buffered reads and pushback in fgetpos and clears them after a successful fsetpos. Checked with
`FrameworkNativesTest`, `FileDescriptorFieldTest`, `FposTest` and `GuestFilesTest`. VPN builder methods
validate numeric addresses and prefixes only. They cannot create a tunnel or change routes.
