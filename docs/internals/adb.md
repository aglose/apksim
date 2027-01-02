# The adb device

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## adb device
`./apksim --adb PORT ...` (or `--adb auto`; the port is written to `work/tmp/<pid>/adb.port`), then
`adb connect localhost:PORT`: the instance shows in `adb devices` as `apksim_phone` and standard adb tooling drives
it. `AdbServer` is the device side of the adb transport (CNXN without AUTH or TLS, OPEN/OKAY/WRTE/CLSE with one
WRTE in flight per stream) plus `sync:` v1 (STAT/LIST/SEND/RECV). `AdbShell` is a small shell (`;` `&&` `||`,
quotes, `>`/`>>`; no pipes: pipe on the Mac) whose commands go through `Control.QUEUE`, i.e. the same
`Host.runCommand`/`DeviceControls.run` code as `--control`; anything needing the main thread otherwise is posted to
the main looper (`AdbShell.onMain`). The port answers before the sandbox exists, so `shell:`/`exec:` requests are held
until the framework is ready (`AdbServer.frameworkReady`, from `Host.run`, or `SimRunner` in test runs; after 60 s:
`apksim: still starting, retry`): one that ran in that window initialised `android.os.Looper` on an adb thread outside
the sandbox and the app died with exit 10 (issue 189). Checked with adb 36 against the test app:
`adb shell input tap 733 1533` (FAB count goes up), `input swipe|text|keyevent` (BACK/HOME/POWER/MENU map to
back/home/lock/unlock; key codes by number too), `input tap|swipe` return once the Host has dispatched them, a swipe
after its duration, as on a device (they returned at once, and a 1.5 s hold lifted seconds later on a slow screen), `adb shell screenrecord [--time-limit N] FILE` (the control channel's `record`, run until the limit (180 s default and cap) or until the client goes; FILE is a device path such as /sdcard/x.mp4 for `adb pull`; the movie is the recorder's own format, QuickTime in a window and, without one, H.264 in an MP4 for a `.mp4` and AVI for any other name, at the display's size: `--size` and `--bit-rate` are accepted and not applied; checked by `adb-check.py`), `adb shell perfetto [-t DURATION] [-c CONFIG [--txt]] [-o FILE|-] [--samples [MS]]` and `adb shell atrace` (captures into `PerfettoTracer` and writes `.perfetto-trace` to `/data/misc/perfetto-traces/`, `/data/local/tmp/`, or stdout `-`; checked by `perfetto-check.py`), `adb exec-out screencap -p > shot.png` (the display: `shot --display`, the app's pixels with the drawn soft keyboard, bars and banner over them when there is a window; headless it is the unmasked app pixels, as `shot --raw`, so `screencap` stays rectangular on round watches; without `-p` raw RGBA),
`adb shell uiautomator dump [--compressed] [--windows] [FILE]` (`UiDump`: the stock tool's XML and its "UI hierchary
dumped to: FILE" line, AOSP's AccessibilityNodeInfoDumper attribute for attribute, NAF included, from the active
window's tree as UiAutomation reads it here (`--windows`: every window it reports, so none a dialog covers), so
Compose nodes and testTagsAsResourceId ids show; inverted parent-clipped bounds collapse to `[0,0,0,0]` and invisible,
WebView `AccessibilityNodeInfo.offscreen`, empty, and off-display children are omitted, matching UiAutomator except for
the WebView `offscreen` extra and without `Nodes`'s virtual-host ancestor clip; default
/sdcard/window_dump.xml, `/dev/tty` prints it, so `adb exec-out uiautomator dump /dev/tty`; `--compressed` drops views
not important for accessibility, lifting their children; it waits up to 1 s for the main thread to go idle first; behind
the home or lock screen it is a window of the launcher's or the system's package that says so, `ShadowSimUiAutomation.awayWindow`),
`adb shell am start -a android.intent.action.VIEW -d apksim://composeapp/trips` (= `open URL`; with `-p PKG`, `-c` or extras `AdbShell.start` resolves the intent as given, so `-c android.intent.category.BROWSABLE` finds only BROWSABLE filters. `resolveActivity(intent, 0)` there also takes a filter without DEFAULT, which a device refuses. A package or component as the last argument brings MAIN and LAUNCHER only when no `-a` names an action, as on a device: `am start -a VIEW -d URI PKG` is a link), `am start [-W] -n
PKG/.Act` (the activity on top is brought to the front, not stacked, and so is a task that was started with the same intent, host.md; both print the "brought to the front" warning, where a device whose app is in front already words it "intent has been delivered to currently running top-most instance"; `-W` returns once the launched activity is resumed and has drawn two frames, 3 s at most, as a device's waits
for its first frame; a redirecting activity makes it wait the full 3 s), `am broadcast|startservice` (a watch's `DEBUG_SURFACE`: wear-home.md), `content
query|insert|update|delete|call|read|gettype --uri URI` (`ContentArgs` for both engines, and a `ContentCommand` on each: the text a device prints, in one stream, and its exit status, which is 0 for an error too. The provider has `com.android.shell` as its caller and runs away from the main thread. One that is not exported refuses it, as the shell user is another app, and one in another process can't be asked (on ART with or without `--processes declared`). Through `tabshell` on ART it runs on the main thread. A permission a provider asks for is not checked; there is no `content write`, and `--user` is ignored), `monkey -p
PKG 1`, `pm list packages|features|instrumentation`, `pm path|grant|revoke`, `pm set-app-links|get-app-links` and siblings (below), `wm size|density`, `settings get|put
global|system|secure` (`animator_duration_scale` = `animscale`, `font_scale` = `fontscale`, global `bluetooth_on` =
`bluetooth`), `svc wifi|data enable|disable`, `cmd wifi set-wifi-enabled enabled|disabled` and `cmd phone data enable|disable` (= `network wifi|cellular`), `svc bluetooth enable|disable` and `cmd bluetooth_manager enable|disable|wait-for-state:STATE_X` (=
`bluetooth`), `dumpsys bluetooth_manager` (enabled, state, address, name), `cmd uimode night yes|no`, `getprop`
(`sys.boot_completed=1` once the app is up), `run-as PKG`, `ls/cat/rm/mkdir`, `dumpsys` (below), and
`adb shell apksim CMD...` for any control command. `adb shell dumpsys SERVICE` is `Dumpsys`: text in the layout of a device's dump where tools grep it, built from state
this process keeps, and only that (no battery stats or per-uid policy). `activity activities` has `Display #0`, the
task, one `Hist #N: ActivityRecord{hash u0 PKG/.Act t1}` per stack entry with its `state=RESUMED|PAUSED|STOPPED`
(Host's `stack` control command, top first), then `mResumedActivity:`, `ResumedActivity:` and `topResumedActivity=`;
`activity top` is the `TASK PKG id=1` / `  ACTIVITY PKG/.Act hash pid=N` form. `window windows` lists each window
`Window #N Window{hash u0 PKG/CLASS}:` top first, with `mFrame=[l,t][r,b]`, `mHasSurface`, then `mCurrentFocus`
(the resumed window when none has window focus, as headless) and `mFocusedApp` (both null behind the home or lock screen). `package PKG` is `Package [PKG]`
with `versionCode=N minSdk=N targetSdk=N`, `versionName=`, flags, install times, requested, install and runtime
permissions with `granted=`; another name prints `Unable to find package: NAME`. `alarm` has `Pending alarm batches:`
and a `Batch{}` with `ELAPSED_REALTIME #0: Alarm{hash type 3 origWhen N whenElapsed N package PKG}` per alarm the
shadow AlarmManager holds; `jobscheduler` has `Registered jobs:` with `JOB #u0aN/ID: hash PKG/.Service`, its
JobInfo constraints and latency, and `Active jobs:` (those `jobs` shows as running); `notification` has
`NotificationRecord(0xhash: pkg=PKG user=UserHandle{0} id=N tag=T importance=N key=0|PKG|N|T|UID: Notification(...))`
and the extras (`android.title=String (...)`). `bluetooth_manager` is unchanged; `dumpsys -l` lists these.
`display` has one `mCurrentOrientation=N` (Surface.ROTATION_*) and one `mActiveRenderFrameRate=`. `gfxinfo [PKG] [reset]` is
`FrameTimes`: each frame from the start of its recording on the main thread until it was shown, in 0.1 ms buckets since the
launch or the last `reset`, apart from the counters the `fps` and `frames` commands start over at each read. Janky is longer
than one period of the display's rate. `framestats` is accepted and gives no row per frame. `meminfo [PKG]` is `Footprint` as
`TOTAL PSS`, with the JVM and the framework in it, which a device counts apart: compare it with itself, not with a phone.
`cmd package query-activities [--brief|--components]` prints what PackageManagerShellCommand does. `settings put system
user_rotation 0-3` turns the display (`rotate 0|90|180|270`) while `accelerometer_rotation` is 0, as does turning that off.
`settings delete` of either counts as 0 (issue 1847): `DisplayRotation.updateSettings` (android-16.0.0_r1) reads both with
0 when the row is missing, so without `accelerometer_rotation` auto-rotate is off, whatever the device came with;
an app that fixes its orientation is turned all the same, and a new process starts upright whatever the setting says. In a
test run the setting alone changes. agent-device (github.com/callstack/agent-device) reads all of these.
Not done: the dumps' device-wide sections, `dumpsys battery|...`, and an `activity` subcommand other
than `activities` and `top`. `scripts/adb-check.py` checks the deep links above, the activity, window, package and notification formats, and the alarm and job entries after the Settings tab's Background button.
App Links (issue 1310, `AppLinks`): `pm set-app-links`, `get-app-links`, `set-app-links-user-selection`,
`set-app-links-allowed` and `reset-app-links`, with the arguments, output and errors of AOSP's DomainVerificationShell
and DomainVerificationDebug. State is per package and host, only for hosts the manifest declares, and
`DomainVerificationManager.getDomainVerificationUserState` answers from it. It lasts as long as the process, across
tests too, and is not kept across a relaunch. It does not change which app a link opens in. Errors print as on a device;
their exit status reaches only a client that asks for `shell,v2`. Not done: `verify-app-links` and
`get-app-link-owners` (nothing verifies here), and the looser host picking for apps that target below 31.
`adb logcat` reads `AdbLog`: ShadowLog.stream is replaced by a
tee that timestamps lines into a 20k-line ring and still passes them on (`logcat on` keeps working; a watcher puts the
tee back when the stream is reassigned); supports `-d -c -t N|TIME -T N|TIME -s -e`, `TAG:LEVEL` and `*:S`.
Native code's lines (`__android_log_*`, `syslog`, a fatal assert) are in it too, in order with Java's and with their own time and
thread (its number as Java's lines have it, so the main thread's is the PID, but in the Linux image): `bionic_log` (`native/bionic_common.c`) prints each as before (`L/tag: message` on stderr) and queues it in C, at most
256 KB (the oldest lines go first), as the writing thread may be unknown to the JVM; `AdbLog` takes the queue before each read or line
of its own, and a thread waiting in `nativeAwaitLog` does while nobody reads. A message of several lines is one entry a line, as logcat prints it. `flutter attach` and
`flutter run` find the Dart VM's address in the line `I/flutter: The Dart VM service is listening on ...`, which the engine writes from C. `NativeLogTest`. (Java's own lines are kept from the
first `logcat` on; the native queue holds what came before it.)
`AdbLog.since` waits once and copies under the writers' lock. A caught-up reader gets an empty list. A reader
at or behind the oldest entry gets a copy of the deque. For up to 128 newer lines it walks backwards and
reverses the copy. Larger partial reads walk forwards. Clearing the log leaves the sequence number alone.
On a Mac with the ring full and one `-v long -v epoch` follower, five bursts of 160 `log` commands over adb
took 38.0 ms before and 6.5 ms after (median, four pairs of headless launches, ten ABBA blocks each).
25 full raw dumps took 42.5 and 40.3 ms. A quiet follower still flushes on its 500 ms timeout to notice disconnects.
Formats (issue 880, `LogcatFormat`): `-v brief|process|tag|thread|raw|time|threadtime|long` with `epoch`, `usec`, `nsec`,
`uid`, `year`, `zone` and a zone's name, worded as AOSP's logprint.cpp (`epoch` right-aligned in 19 columns, `%19lld`;
`uid` as getpwuid names it, `u0_a1`, when that fits 5 columns, else the number, then `:` before the pid, a space in
threadtime; `zone` appends strftime's ` %z` and each one toggles it; any other word that names a zone, `UTC` or
`Europe/Paris`, sets the zone the times are in and toggles the offset, as logprint's TzSetter, and is the zone a
`-T 'MM-DD ...'` time is read in). Numbers are ASCII whatever the device's locale (Locale.ROOT: under ar-EG
String.format gave Arabic-Indic digits, which Studio's header regex refuses); `process` keeps logprint's two spaces
before `(TAG)`. `log [-p PRIORITY] [-t TAG] MESSAGE` writes a line as the app's `Log` would (a device's
/system/bin/log), so checks can read back a known line. `-B`/`--binary`:
one `logger_entry` per line, header v4 (28 bytes, little-endian: len, hdr_size, pid, tid, sec, nsec, lid 0, uid), then
the priority byte (2-7), tag and message each NUL-terminated, the payload cut at 4068 bytes on a UTF-8 boundary;
streaming like the text form, through `shell:` as through `exec-out` (no line-ending translation). Android Studio
Narwhal's Logcat window does not ask for `-B`: its `LogcatServiceImpl` reads `logcat -v long -v epoch -T N` (`-v epoch`
when the API level has it; `logcat --proto` only for API 36 and up, behind a Studio flag). apksim printed threadtime whatever `-v` asked, which Studio's `LogcatHeaderParser` matches
nowhere: the empty window of the report. Checked by running Studio's own `LogcatHeaderParser` (EPOCH_FORMAT and
STANDARD_FORMAT) over the output (every header parsed) and a parser of AOSP's `struct logger_entry` over `-B`, live
and with `-d`; `adb-check.py` checks both (Studio's header regex, ASCII digits only, the record layout), and with lines
of its own (`log -t`): streaming through `shell:` in text and `-B`, a 4071-byte message cut to 4063 bytes (not inside
a character), `-T` at a line's own time in both forms, `threadtime,uid` and `time,uid`, `time,year,UTC` against the
epoch, `zone` and `zone,zone`, and four formats under `locale ar-EG`. Each line of a multi-line message (a stack trace) is an entry of its own, so `-v long` gives it a header and `-B` a
record per line, where a device has one per `Log` call (Studio still reads it). Not done: `--proto` (answered
with an error), the other buffers (`-b`), `-v monotonic|color|printable` (accepted, no effect), and a device's
ground truth (no emulator image was at hand).
`adb push/pull` (and `ls`) see `/data/data/PKG` = `/data/user/0/PKG` (the app's persistent data folder),
`/sdcard` = `/storage/emulated/0` (the data slot's external storage, kept across launches: `SlotDevice`; per test in
test runs) and `/data/local/tmp` (this
instance's scratch); anything else is refused. Each sync SEND creates a unique hidden sibling with `CREATE_NEW`
and the `.adbpush` suffix MediaStore skips. A fixed name could truncate an unrelated file or leave another writer
on a file already published. On DONE, close, mark as pushed and set the unsigned timestamp before the atomic rename.
On failure or disconnect, try to close and remove only this transfer's staging file. Cleanup errors must leave
the original FAIL or EOF intact. For file system errors the reply gives the device path and reason, omitting
host paths. A hard kill or failed cleanup can leave a hidden partial file. Nothing sweeps these files because
another push may still be writing one. The sender's mode is still ignored.
`pm clear PKG` fails with a pointer to `--fresh` / `ctl.py erase`
(here the instance is both the app's process and the device, and the app's open databases would outlive a delete).
Tools with an on-device server work (checked with the Android CLI: `android layout`, `input tap|text|scroll|key`,
`screen capture`): `adb install` (push + `pm install`, or `pm install-create/-write/-commit` as adblib streams it)
takes an APK that only brings an instrumentation (`Packages`; the running app's own APK again is a no-op, any other
app is refused with the reason; with `-g`, on `pm install`, `install-multiple` or the session, the running app's runtime
permissions are granted, as `pm grant` would), `am instrument [-w] [-r] [-e K V] PKG/CLASS [&]` runs an instrumentation that
targets its own package live in this process (`LiveInstrumentation`: its classes in a loader of their own, since such
servers bring their own Kotlin and AndroidX Test; its own package name and assets; sendStatus/finish print as `am
instrument` does; `ShadowSimInstrumentation.waitForIdleSync`/`waitForIdle` post to the main looper instead of adding
an `IdleHandler`, because on a device the instrumentation has its own empty main looper and here an app's continuous
animation such as an indeterminate `ProgressBar` keeps a traversal sync barrier at the head of the shared queue so
`IdleHandler`s never fire, issue 1272; it outlives the adb stream that started it, and its receivers go when it finishes; `am force-stop` of its package
or another `am instrument` ends it with its local sockets and their connections, as the end of its process does, `LiveInstrumentation.kill`;
a server that listens on TCP keeps its port, a socket or thread that a
callback on the main looper starts after `onCreate` stays, since it has the app's class loader, and for Maestro's driver `am force-stop` does nothing and prints nothing), `am broadcast`
is ordered and prints the result code and data, `adb forward tcp:N localabstract:NAME` (or `tcp:PORT`) reaches an
`android.net.LocalServerSocket` (`LocalSockets`: names on loopback ports, `Os.poll` on the server's descriptor, which says
`POLLNVAL` once another thread closes the server, as a waiting `accept` throws an IOException, adb's
connections from the shell uid 2000; a connection's own descriptor, `LocalSocket.getFileDescriptor`, is a duplicate of
the loopback socket's that closes with it, and `Os.poll`, `recvfrom` and `sendto` on it are the host's calls with
Android's flags and errno numbers, `SocketIo`, since a server that bounds each read by a deadline reads that way; it
was null, and agent-device's snapshot helper dropped every connection. `sendto` gives `send(2)` at most 64 KB a call
(`SocketIo.SEND_BYTES`): a Mac's answers ECONNRESET or EPIPE, not how many bytes went, when the peer resets during a call that
has sent some. 128 KB and 256 KB still lost the count, once and 24 times in some 4,000 tries, so try a larger size with
`adb-check.py` against an instance on a Mac, the only check that sees it: CI runs it on Linux, where the count is kept), and UiAutomation in a running instance reads the windows as in test runs and
injects through the Host's input queue (`touch down|move|up X Y`, `key NAME`) without moving the clock: by
`injectInputEvent`'s public overload and by the hidden one of three arguments (API 31), with a modifier told by either of
its bits, and Num Lock and Caps Lock. An event that cannot be delivered (hover, scroll, a mouse button, a code without a name) answers
false and is logged once a reason. Several fingers go as `touch second-down|second-up X Y ID` and
one `touch move id ID X Y...` with all of them, so the app gets an event per injected one, with the pointer ids it was injected
with (0 to 31) and in the order they came: the first finger can lift before the others (`UiObject2.pinchOpen` and `pinchClose` lift it
first), and its id can be used again while they are down. An event that does not fit the fingers that are down (a release of one that has
lifted, one down twice, a move with a finger that is not down in it, or with none down) answers false and changes nothing. A touch that was not ended is cancelled by a new ACTION_DOWN and when
the instrumentation that injected it ends, not by another's end. Each has a number (`Control.Pending.gesture`) that Host keeps with it, so a
touch from elsewhere that took its place (the window's, a control command's) is not cancelled for it. Test runs (`--instrument`) do not come this way: they give the events to the window as injected.
`adb-check.py` reads what the app received (`apksim://touches`), also of UiObject2's two pinches, which the `uiserver` module
makes. A key that types is
logged by its length (control-commands.md). Nodes are read one at a time whatever prefetching the tool asks for: a window's
direct connection (`DirectAccessibilityConnection`) never passes the prefetching flags on. With FLAG_PREFETCH_UNINTERRUPTIBLE the
client then looked for the node in a list that nothing had filled, and every child was null: `ShadowSimInteractionClient` leaves
that flag out. Not done: `recvfrom` and
`sendto` on any descriptor but a LocalSocket's (ENOTSOCK), a LocalSocket's `SO_PEERCRED` through `Os`, and `Os.poll` once
the peer has shut down only its output: a Mac says `POLLHUP` and drops `POLLOUT`, a device's Unix socket says `POLLIN` with
`POLLOUT` still set. `scripts/adb-check.py`
checks all of it with the test app project's `uiserver` module (CI: `ci-smoke.sh`), and with `--log FILE` what the
injected events left in the instance's log; `-Dapksim.adbTrace=true` logs every service a client opens, with the text of an
`input text` or `input keyevent`. Test APKs that target the app still run with `--instrument`, not over adb: they need
Robolectric's test environment. The server runs in the app's process, so a crash in it ends the app too.
A launch from a set of splits (`apksim app.apks`, translator-and-caches.md "Split APKs") is one package with several
APKs: `pm path` lists the base and each split, and `adb install-multiple` (adb's `pm install-create/-write/-commit`
with several APKs, or `pm install-multiple` of device paths) of the running app answers Success when every APK is the
one it runs (a split for another ABI, which the launch left out, included), restarts with another build or another set of
its splits (below; with `-p PKG` the given splits replace or join the installed ones), and refuses another app's splits
with the reason (`Packages.install`; `split-fixture-check.sh`).
Not supported: other apps beside the running one, an instrumentation with splits, `am kill` and `am stop-app` of the app
(it is this process; `adb shell apksim quit`), `jdwp`, standard error apart from standard output (`AdbShell` has one
stream; `2>` is dropped) and logcat's `--proto`. Bound to loopback, or to the `--control-bind` address (containers). The adb server only discovers emulator ports at its own start, so use `adb connect`, not port 5555, or `--adb emulator`, which tells the server (below).

**Exit statuses** (issue 1058). adb's client exits 0 for any command unless the device advertises `shell_v2`; until then
`AdbShell`'s status (1 for an `am start` nothing resolves) was dropped, and even `adb shell false` succeeded.
`AdbServer.shellV2` frames the output and the status (adb's `shell_protocol.h`), `V2Input` reads the client's packets
as they come (while one waits, the adb server does not watch the client's socket). A `pty` shell is the prompt; `raw` without a
command, which is `adb shell < FILE`, runs the lines it reads (`AdbShell.script`). `adb shell -x` and `shell:` clients
get the old stream. A status must mean what the device's does: a command that failed here and answers 0 on a device
now stops scripts (`resolve-activity` without a match was one). A client's Ctrl-C under `-t` is a byte (0x03) of the input,
which `V2Input` watches for, as a command that waits does not read it: it ends the command with 130. A line of
`adb shell < FILE` that throws is an error and the next one runs. After a Ctrl-C, or once the client has left, the rest
of a line does not run. A prompt and a script go on in the next instance (`Stream.at`), with the input `V2Input` had read
ahead (`unread`, as packets again). `apksim CMD` fails when the command says so (`Answers`), never by its wording.

**Background recordings and small tools** (`ShellJobs`, `ShellTools`; found with agent-device's `record`). Tools run
`screenrecord FILE >/dev/null 2>LOG & echo $!`, look for the process in `/proc/PID/cmdline` and `stat`, and end it with
`kill -2`. The recorder is a thread, so its process id is made up (from 5,000,001, above any a Mac gives) and `kill`
knows only those: it never signals a host process. Any other command before a lone `&` runs in the foreground, as before.
`cat`, `grep`, `head` and `test` see these `/proc` files: `PID/cmdline`, `PID/stat`, `uptime`, `mounts` and
`sys/kernel/random/boot_id` (one per instance). `test`, `stat -c`, `mv`, `head`, `grep`, `printf` and `ps -o` take the forms
scripts use and say so for any other. `adb-check.py`'s `exit_statuses` and `background_record` check all of it.

**Patterns from outside** (`TimedPattern`, both engines; issue 1877): `grep` and the default engine's `logcat -e` give
Java's matcher a pattern that somebody else wrote. For some, such as `(.*a){20}$` on 41 letters, it goes on for longer than
anybody waits and nothing interrupts it. So each line goes to it as a `CharSequence` that counts the characters read, in one
count for all lines: one that starts again with each line never gets far enough with many short ones. Every 4096 it looks at
the clock and at whether adb has gone. After 20 s for the whole run, `grep` prints `grep: the search takes too long` and
its status is 2, as for a bad pattern. `logcat -e` says the same with status 1, and when it follows the log, each batch of
new lines has the 20 s, without the time it waits for its reader (`adb logcat -e . | less`). The matcher also recurses, so a
`StackOverflowError` (`(a|b)*c` on a long line) is an error line too; before, it closed the adb stream. A tab's shell and
UiAutomation's have only the 20 s, as nothing says that their caller has gone. `-Dapksim.patternMs` sets the time for the
checks: `scripts/check-adb-grep.sh` (`AdbGrepCheck`, the default engine) and `AdbTest` (ART).
- Measured on 3 million log lines (150 MB) over adb: two patterns as fast as before, one with an alternation about 10% slower (4.1 s for
  3.7 s), which is the cost of the count.
- Unlike a device's: the 20 s are for the whole `grep`, with the reading, so an ordinary one of a very large file ends too: at the
  speed above, the one with an alternation from about 700 MB on.
- Not done: a repetition of nothing, such as `(((){1000}){1000}){1000}`, reads no characters while it counts, so nothing ends it in time.

**Installing another build of the running app** (`adb install -r`, its streamed form, `install-multiple`, `pm install`,
`cmd package install`, an install session; issue 1143; `Updates`). A device stops the app, puts the new APKs in place and
keeps its data. Here the instance is the device too, so it restarts as for an app's own restart (host.md "An app's
restart") with `update=ID` in the state, and `Main` runs `cache/updates/ID/` (`base.apk`, or `app/` for a set) in place of the
launch's target. The launched file is never written, and a new launch of it runs it again. A build is another one by its content key
(ApkCache's) against the running one's, which is read at launch: Gradle overwrites the launched file before it installs, and
comparing the files answered Success with the old build still running. The same content signed with another key is
another build too, though its key can be the same.
- Refused as AOSP's PackageManagerService words it: `INSTALL_FAILED_UPDATE_INCOMPATIBLE` (other signing certificates; the
  new build's signature is verified by `ApkSigners`, a rotated v3 key counts as another), `INSTALL_FAILED_VERSION_DOWNGRADE` (unless `-d`, which a
  debuggable device image allows for any app), `INSTALL_PARSE_FAILED_NO_CERTIFICATES` (an unsigned build over a signed one, or a signature
  that does not verify), `INSTALL_FAILED_ALREADY_EXISTS` (`-R`), a session with no base and no `-p`, splits whose version or signer differs. Splits alone (`-p`) are also refused when a file the
  instance was launched from and would keep has changed since (its key): that build was never installed.
  An unsigned build updates an unsigned one, since apksim runs those. Refused for apksim's own reasons, with the reason: a test run, a serve
  or beam session, `--no-relaunch-on-exit`, a replay, a network or profile recording, a `--screenshot` launch, a shell that is not adb's,
  and a build with no launcher activity.
- After `am force-stop PKG` (below; `Updates.stopAsked`) the next install restarts the instance for the build it runs too, and without an activity (`stopped=1` in the state, `Restarts.stopped`): Application.onCreate and
  `MY_PACKAGE_REPLACED` only, a build with no launcher activity too, then nothing until something starts one. From its
  first activity on it ends as any launch does. `flutter run` needs both: it stops, installs, then starts with extras of
  its own (`route`, `enable-dart-profiling`), which a second start of a running engine ignores. Any start (`am start`,
  `monkey`, `open`, `restart`, a service, an instrumentation) and, while the app has an activity, any input end the request, so a later install of the
  same build is the no-op it was. A launch that cannot restart (the list above) never takes it (`Updates.startsOver`). A build with no launcher activity comes
  back with none after a restart of its own, too.
  A plain install starts the launcher activity, which a device does not do, so that the window shows the new build.
- Kept: the data slot, runtime permissions (`-g` grants all), `firstInstallTime`, the instrumentations installed beside
  the app, system properties (`setprop`, `--prop`: "System properties" below), `/data/local/tmp` (moved to `ID/tmp` before the old process ends: a booting standby sweeps a dead one's scratch folder), the ports. The app gets `MY_PACKAGE_REPLACED` before its first activity. `--data-file` is not written again.
- The adb connections go on in the new process (`AdbServer.handOver`, `adopt`), so the serial never goes offline and
  the install's own stream gets its answer, `Success`, from the new instance once the build is loaded, just before the app's own code
  (`AdbServer.loaded`): a build that crashes as it starts is installed, as on a device, but the crash ends the instance, as any does.
  The rest of the command line runs there once the framework is up. A following `logcat` starts again with the new process's log (and adds to the
  file it writes to, if any), a shell at its prompt goes on;
  other streams get 1 s to end, then a CLSE (forwards, an `am instrument`). The connection stops between packets, its socket is duplicated and the
  duplicate passed on: kept open through `execv` for a cold launch, by SCM_RIGHTS through the launcher's client for a warm
  one (launch.md). java.net must wait for data in poll(), hence the read timeout: on macOS a socket whose descriptor is
  closed under a blocked read() fails every later wait with EBADF, through a duplicate too (XNU's SS_DRAINING).
  When the restart fails (the JDK is gone, say), the connections go on in this process on their duplicates (`AdbServer.resume`) and the
  client gets the `Failure`. A connection that cannot go on in the next process (reset meanwhile) is closed there, and the others go on. An OKAY the old
  instance still owed for a packet (typed at a `logcat`, which reads no input) is sent by the new one.
- `ID/handover` holds what the state string cannot (permissions, stream positions) and is read once. The folder is
  locked while in use, deleted when its instance ends or is updated again, and swept (over 10 minutes old and unlocked) by the next install or cache sweep.
- The next instance has no per-APK startup cache (`APK_AOT_OFF`; the cached classes are the old build's).
- Checked: `scripts/adb-check.py --update APK UISERVER_APK [SERIAL]` (a running instance, in CI's image too; without SERIAL cold, warm and
  `--adb emulator` launches of its own, the refusals, a build that crashes as it starts, a restart that fails, `setprop` across `am force-stop` and updates), `split-fixture-check.sh`, `LogTagTest`. Not done: `testOnly`, `minSdkVersion` and missing-ABI checks, key rotation,
  apps other than the running one, `adb install` in serve and beam sessions.

**`am force-stop` of the app** (`Updates.stop`; agent-device's `open --relaunch` is this, then `am start`). A device ends
the process and adb goes on; here a new process takes the old one's place, as for an install, with the build that runs
(`stop=ID;stopped=1` in the state; `ID/` holds only the handover and is deleted once read) and no activity until something
starts one. The command returns once that process has loaded the app, and the rest of its command line runs there.
- Kept: what an install keeps (above). Nothing is installed: no `MY_PACKAGE_REPLACED`, and `--data-file` is not written again.
  Gone, as for an app's own restart (docs/restart.md) and an install: what the control channel set, and so the settings that go through it: night mode, font scale,
  animator scale, `wm size`, Wi-Fi, mobile data, airplane mode and Bluetooth are the launch options' again. A device keeps them. Other
  `settings put` values are the slot's and stay.
- Until something starts the app, `dumpsys activity` and `window` name nothing of it, `pidof` and `ps` find nothing, and input and a second
  `am force-stop` do nothing. A build with no launcher activity (launched with `--activity`) stops too. Its process is there all the same, and Application.onCreate has run.
- An instrumentation that runs beside the app ends too (a device has it in a process of its own): its `am instrument`
  hears so first, it stays installed, and the tool starts it again.
- Where it cannot be done it says why, with status 1, and leaves the app as it is: serve and beam sessions and the other
  launches that refuse an install (above), a shell that is not adb's, and a launched APK, archive or folder of splits that has changed or gone since,
  as the new process would run that (an install that follows still starts over). The key its cache entry was made for says so
  (`ApkCache.launchedIsThere`): an archive's covers every APK in it, a folder's every APK there. A URL's is the downloaded file's. While Maestro's driver runs it says so
  with status 0, as before: the driver would end with the app, and Maestro's `stopApp` fails on any other status.
- `--headless` and `--window` do the same; a window comes back where it was, empty until the start.
- Checked: `scripts/adb-check.py --update`, on a build that was launched and on one adb installed; without SERIAL (so not in CI)
  also an archive and a folder of splits, a build with no launcher activity, and where it is refused.

**System properties** (`SysProps`, issue 1627). One map holds what `--prop NAME=VALUE` gave the launch and `adb shell
setprop` set since. What reads it:
- `android.os.SystemProperties`: `SysProps.publish` puts them into Robolectric's shadow before the app's `Application` class is loaded (`SimTestEnvironment.setUpApplicationState`),
  so its static initializer, constructor and `AppComponentFactory` read them, and again for each test
  (a non-numeric value read as a number gives the default: `ShadowSimSystemProperties`).
- `getprop`, `Log.isLoggable` (`log.tag.*`, `LogTags`), and the app's native code (`__system_property_get` and its siblings: native.md).
- the `Build` fields Android fills from a property (`SysProps.buildField`: `ro.product.model` is `Build.MODEL`), as `DeviceIdentity` sets them.
  `--build` and `--serial` win for the field, being about the field; the property reads as given. A later `setprop` changes no field, as on a device.
  The fields are set just before `Application.attachBaseContext`, as `--build`'s are: a static initializer still sees the framework's.
  Native code reads the same properties with the fields' values, unless one is set here (`SysProps.buildToNative`; native.md). `android.os.SystemProperties` and `getprop` do
  not follow `--build`: they have their own defaults.
- The host's ABI (`ro.product.cpu.*`, `Build.SUPPORTED_*_ABIS`, `VMRuntime`'s instruction set; issue 1400) is a default under all of these:
  `DeviceIdentity.seedBuildAndSerial` sets it just before `attachBaseContext` and publishes the map again after it. Checked by
  `scripts/check-device-abi.sh`. Native code reads the same, also
  before that (`SysProps.buildToNative`). Not done: a static initializer of the app's still reads Robolectric's `armeabi-v7a` in Java.
- `debug layout` (Show layout bounds) sets `debug.layout` through it. The menu's check mark follows the property as `DisplayProperties` reads it ("1", "true"), whoever set
  it: `--prop`, the process before, `setprop`. As on a device, a `setprop` alone changes only windows made after it.

The rules are init's (`PropSpec`, no Android types, so that `serve` checks a catalogue's options with it): a name of
`[A-Za-z0-9_.@:-]` with single dots inside, a value of at most 91 bytes unless the name starts with `ro.`, and a `ro.`
property set once. `--prop` counts as what the device booted with, so it may replace a `ro.` default, and `setprop`
then may not. `ro.build.version.sdk*` is refused: the framework is API 37. Names whose device state has an option of its own
(`persist.sys.timezone`, `persist.sys.locale`) are only the property, and the launch says so.
`setprop` with another number of arguments than two is an error, as on a device (it took the first two before).

How `--prop` travels: the launcher checks only the shape and passes `-Dapksim.prop.N`, an argument of its own in the
NUL-separated hand-off, so no character in a value can end it or make another flag. The arguments go into `EXTRA` after the
launcher's own looks at `"${EXTRA[*]}"`, where a value such as `-Dapksim.headless=false` would pass for an option. `Main` reads them after a warm launch's
hand-off. The last option for a name wins, and `NAME=` takes away one from a saved configuration.

What keeps them: `Updates` (install, force-stop) hands the map on, and the next process then ignores its command line's
`--prop`, which are in the map or were changed since. A secondary process of `--processes declared` starts with
what is set then. The processes of an `apksim maestro` run share a file ("Maestro" below). *Not done*: a restart of the app's own (`Restarts`)
starts from the command line, so `--prop` is there and `setprop` values are not; a `setprop` does not reach a secondary process that already runs; native
code has no `__system_property_set`, `_foreach` or `_wait`, and `_serial` and `_area_serial` stay 0, so code that caches a value by its serial misses a later `setprop`.

Checked: `scripts/prop-check.py` (cold and warm, Java and native code, a value made of what shells and the launcher treat specially, the refusals, the maestro
file; also in the image), `DeviceIdentityTest` with options (CI), `LogTagTest`, `HostAllowCheck` (serve yes, a page no), `maestro-link-check.py`, `adb-check.py --update`.

## ARTEMIS helper v2

On a real adb stream only, `Packages` accepts a single `com.artemis.helper` APK without an instrumentation.
Only its package metadata is used. Named `dumpsys package` queries also return the version of other installed
companions. Existing secure Settings storage handles the service list. `ps -A -o PID,ARGS` lists the running app,
and only the exact `pkill -f screenrecord` advances a stop counter checked by the recording shells.
It never signals a host process. Each shell passes a fresh recording owner to start and stop. DeviceControls
checks the owner on the main thread as it stops, so cancellation after rotation leaves a new movie running. Only an explicit SET_TOKEN broadcast to the helper from adb sets the token.

`AdbServer` routes device `tcp:18888` to `ArtemisHelper` on the forward's own stream. After the first installation
the port stays reserved for the process, including after uninstall, so a stale forward cannot leak a token to a
host listener. One HTTP request per stream, no new listener. Its ten-second monotonic deadline applies to
the packet queue for the header and body together, including an idle peer. Other adb streams keep waiting. Except for `/ping`, requests need the
broadcast token in the header or query. It belongs to one installation and is checked after reading the body.
XML and JSON dumps share `AdbShell.awaitTree` with uiautomator for providers that need accessibility enabled.
`UiDump.xml` reads only the active window. On the same main-loop turn, `Host.runningScreen` supplies a private
bitmap unless Home or Lock hides the app. The helper thread encodes and recycles it. An empty View editor's
hint is skipped on append. Password append is refused. Before a password replacement the helper calls
`FlightRecorder.leftOutValue` for HAR redaction, since Compose exposes only bullets. A successful helper
clear uses the same `Host.clearEditor` journal entry as control. Helper typing and clearing are `ArtemisHelper.Edit` commands in Host's input queue. The payload stays out of the
command log. At dispatch the request still needs a live stream, an unexpired deadline, the same session and
the same installation. An editor in a window covered by a focusable dialog cannot receive the edit.
Gesture replies use adb input's delivery wait. The settings switches don't bind a service.
No phone recents or shade, raw JSON-RPC, invisible nodes or accessibility event stream. The protocol check
uses a manifest fixture and stdlib HTTP. It runs without the upstream CLI or an LLM.

On macOS with the headless Compose test app, the first XML and JPEG snapshot took 81.2 ms and the median
of the next five took 25.7 ms over adb. Running after `adb-check.py` on the same instance as that check gave
20.4 ms and 15.9 ms respectively. These include the forward and JSON decode. The 20 ms goal varies by run.

## Code notes
- `AdbServer`, `AdbShell`, `AdbLog`, `UiDump`: the adb device (`--adb PORT`, see "adb device").
- Raw `screencap` used to write a temporary PNG, read it with ImageIO and copy every pixel back to RGBA.
  `RawScreencap` is a `shot --display` queued by the shell with space for a reply in memory. Headless,
  `Host.copyDisplay` flushes deferred drawing and copies the latest opaque frame under the renderer's lock.
  It takes the whole rectangle even on a watch, checks the channel order with `NativeBitmaps.bgra()` and keeps
  no buffer between commands. A window (drawn system UI), a frame with alpha (Skia's rounding when undoing
  premultiplication), no frame yet or a call already on the main thread still goes through the display PNG.
  `-p` and names ending in `.png` keep the PNG itself. `ControlCheck` checks both channel orders and the alpha
  fallback. `scripts/client-check.sh` compares the header and all the pixels with the PNG after a resize, the
  files with stdout and the error on a read-only path. It checks the direct copy's verbose log line too,
  since a fallback on every frame would give the same pixels.
  On a Mac, 12 interleaved pairs against the headless test app's Home screen measured from opening the adb
  `exec:` stream to reading its whole reply on loopback. Median raw capture time went from 109 to 13 ms at
  822×1782 and 293 to 38 ms at 2560×1600. PNG took 35 and 34 ms on the phone and 90 ms on both builds on
  the tablet. Both formats matched byte for byte at those sizes, at 1080×2400 and on a 454×454 watch with lazy
  raster. No window measured.

`--adb emulator` (issue 879; `EmulatorConsole`, which both engines serve: `EmulatorConsole.Device` is the instance behind it): adb's client sends `adb emu CMD` to an emulator's console, not to the
device: `adb_send_emulator_command` takes the console port from an `emulator-N` serial (N; any other serial fails
before connecting) or from the only `emulator-*` line of `adb devices`, connects to localhost:N, writes `auth TOKEN\n`
(from `~/.emulator_console_auth_token`, when it has one), the command and `quit\n`, and prints what follows the
second `OK\r\n` (the banner's and the auth reply's), all checked against a stand-in console with adb 35.0.1. So
`emu` cannot reach an instance added with `adb connect`. `EmulatorConsole.ports` takes the first free pair in
adb's emulator range (console N even, 5554-5584, adb N + 1, loopback only, never `--control-bind`), and sends the adb
server (5037 or `$ANDROID_ADB_SERVER_PORT`) `host:emulator:N+1`, as the emulator does at its start: the server connects
to N + 1 and lists `emulator-N`; a server started later scans 5555-5585 itself. The console speaks the emulator's
words: the authentication banner (or none when the token file is missing or empty: the emulator creates the file,
apksim does not write in the home folder). The file is `$HOME`'s, read at each connection (the launcher passes it as
`-Dapksim.consoleTokenFile`: Java's `user.home` is the passwd entry's, and a warm launch has its standby's
environment). Without a token adb's client sends no `auth` but still skips two OKs, so with the emulator's one-OK
banner `adb emu ping` printed nothing (adb 37.0.1 against the emulator 37.1 banner, read from its `console.cpp`
disassembly: one `OK` when authentication is not required): the no-auth banner is a `no authentication required` line
and OK, then the usual one and OK. Any other failure to read the file (unreadable, a directory, a token on several
lines) refuses every client with a `KO: cannot read ...` line and a log line, as the emulator's console rejects clients
when it cannot read or create the file: it fails closed. The token is compared as bytes (Latin-1 both sides) and as
the whole rest of the `auth` line. `KO: unknown command, try 'help'` before auth and for anything it lacks,
`kill` (`OK: killing emulator, bye bye`, then the control command `quit adb emu kill`, whose words become the exit
line, `[apksim] exit 0: adb emu kill`; refused in a test run), `ping` (`I am alive!`), `avd name|id|path|status` (see "Android Studio's Device Manager"), `geo fix LONGITUDE LATITUDE` (`location`;
altitude, satellites and velocity are taken and dropped), `finger touch ID` (`biometrics match` for 1, `nomatch` for any other,
OK with no prompt showing, as on an emulator) and `finger remove`, `help`,
and `status` (apksim's: state, package, top activity, seconds since launch, adb port; the emulator has no such
command, the issue asked for one). A line that looks like an HTTP request ends the session (the test the control channel has: a page's cross-site POST with `kill` as its body, the attack the emulator's token is for, would otherwise work when there is no token file), as do five refused commands before auth; `kill` before the framework is ready logs the exit line and halts at once (Host's loop, which runs `quit`, is not there yet). The launcher always passes its adb server port as `-Dapksim.adbServerPort` (`$ANDROID_ADB_SERVER_PORT`, else 5037): a warm launch has the environment its standby booted with, which may name another port. Loopback only: `--control-bind` does not apply (a note says so). Not done: the emulator's other commands (sms, power, network, sensor,
rotate, screenrecord...; their control commands are `adb shell apksim CMD`), `--adb emulator` with serve or beam
(they choose ports themselves), and a check in CI (`scripts/adb-emu-check.py`, Mac, by hand: listed, shell, ping, avd,
status, geo, finger, an unknown command, a wrong token on a raw socket, kill and the exit line, gone from `adb devices`; then under
an isolated `$HOME`: `emu ping` with no token file, an unreadable one refusing `kill`, an empty one).

## Android Studio's Device Manager (`apksim avd`)
Issue 878: an AVD that Studio's Device Manager lists, whose Start runs apksim and whose Stop ends it. `scripts/avd.sh`
(the launcher's `avd` and `emulator` words, both before the pin's hand-off; the final launch goes through the
launcher again, which applies the pin).

**The hook.** Studio's `EmulatorCommandBuilder` (its constructor) reads the AVD's `user-settings.ini` key
`emulatorBinary` and runs `sdkEmulator.resolveSibling(value).normalize()` in place of the SDK's emulator; an absolute
value is used as written (decompiled from Android Studio 2026.2.2's `plugins/android/lib/android.jar`). `avd install`
writes that key, naming a shim script in the AVD's own folder (`environments/apksim-emulator`, which `exec`s `LAUNCHER emulator
"$@"`; LAUNCHER is the path the launcher was run as, Homebrew's `bin/apksim`, as `beam install` does). So nothing in
the SDK, Studio or its settings is written, every other AVD still runs the emulator, SDK updates replace nothing of
apksim's, and deleting the AVD removes everything. Rejected: replacing `sdk/emulator/emulator` (breaks its code
signature seal, overwritten by updates, every AVD then depends on apksim), a second SDK (one per IDE: it would take
over builds), `studio.emu.params` (adds arguments only, to every AVD) and `config.ini`'s `commandLineOptions` (behind a
Studio flag, cannot change the binary). Studio still needs an SDK emulator package of 35.6.11 or later (it runs the
real `emulator-check`); `install` and `status` read `$SDK/emulator/package.xml` and warn.

**The files**, in `$ANDROID_AVD_HOME`, else `$ANDROID_USER_HOME/avd`, else `~/.android/avd` (sdklib's order):
`NAME.ini` (`path=` the physical folder, written once with no trailing slash; `path.rel` only under the user's Android
folder, and sdklib reads it only when `path=` is no folder, so a symlinked home does not matter; `target=android-37`)
and `NAME.avd/` with `config.ini` (`image.sysdir.1` an existing folder outside the SDK, `environments/apksim-image/`
with a README, so sdklib's status is OK with no system image; arm64; `hw.lcd.*` from the device's pixels; no
`hw.device.name`, which would make sdklib look the device up, call it missing and rewrite `config.ini` at each
listing), `user-settings.ini`, `apksim-app-data` (below), and in `environments/` the shim, the image folder and
`apksim-avd.conf`, apksim's marker (`apksim.avd=1`, `apk`, `device`, `config`, `launcher`, `version`), a file Studio's
Edit wizard does not write. `environments/` because Studio's Wipe Data (`AvdManagerConnection.wipeUserData`) deletes
every entry of the folder but sdklib's `isFoundationalAvdFile` names (`config.ini`, `user-settings.ini`, `sdcard.img`,
`userdata.img`, `boot.prop`, `environment.ini`, `environments`): anywhere else it took the shim and the marker, and
the AVD could neither start nor be uninstalled. An AVD is apksim's only when `NAME.ini`'s folder holds that marker:
`install` refuses another AVD's name, `uninstall` refuses another AVD. For a new AVD, `install` writes the marker
and `apksim-app-data` (`kept`) under a private temporary folder beside `NAME.avd`, then renames the folder into
place in one step. A retry either starts over or finds both files. `install` writes `NAME.ini` last, so Studio
only lists the AVD once it has its shim. `--device` must be a
name `DeviceProfile.java` or `Fold.java` knows (`scripts/check-avd.sh` compares the lists) or a size, since the launcher's
own error would not reach Studio as a `FATAL` line.

**Registration lock.** Before looking up a name, `install` (including repair) and `uninstall` (also `remove`)
take a nonblocking exclusive `flock` on the AVD home directory itself. This covers aliases of the same home
and survives replacement of an AVD folder. The shell holds fd 6 through the command. Only uninstall also
takes the Start lock, always second. Studio and older scripts do not take the home lock. `scripts/check-avd.sh`
holds it through another path and checks busy refusals and read-only status.

**Start.** Studio runs `shim [-netdelay X -netspeed Y] [boot flags] -avd NAME [-qt-hide-window -grpc-use-token
-idle-grpc-timeout 300]` with `ANDROID_AVD_HOME` and `ANDROID_HOME` set. `apksim emulator` (bash builtins) takes
`-avd NAME`/`@NAME`, drops the emulator's options it has no use for (a `WARNING | apksim ignores -x` line for
unknown ones), maps `-no-window` to `--headless` and `-wipe-data` to `--fresh`, answers `-version`, `-accel-check`
and `-list-avds` itself, and prints `FATAL | reason` on stdout (Studio shows those in a balloon) for a missing marker
or APK. It writes its pid, with no newline, to `NAME.avd/hardware-qemu.ini.lock` (sdklib's `AvdManager.getPid` reads it
with a `\0` delimiter, so a newline would make it 0); the sandboxed JVM cannot write there. One instance per AVD: a
start that finds that pid alive and this AVD's prints `FATAL | NAME is already running`, and the look and the write are
one step (under a `flock` on `apksim-start.lock`, which the kernel drops with its process; `uninstall` takes it too), else the second of two starts would take the first one's place in the
lock file and `uninstall` could remove a running AVD.

**Wipe Data.** Studio deletes `apksim-app-data` and keeps both `NAME.ini` and `config.ini`. It does not pass
`-wipe-data`. A repair restores a missing `apksim-app-data` with `kept` only when both of those ini files are
absent. Older installers could leave just the ownership marker, then write one or both ini files on retry
without ever writing `apksim-app-data`. That state looks like a pending wipe even after upgrading and repairing.
Back up the app's data before starting such an AVD. A start that finds `apksim-app-data` gone writes a new id
into it, and every start passes the id on as `--avd-wipe ID`.
`Host.usePersistentDataDir` erases the data slot when the id is not the one recorded for it
(`work/cache/avd-wipes/PKG/NAME@SLOT`), and records it once that is done: so the data goes once per wipe, and a start
that fails earlier (no APK, a bad `--config`) leaves the wipe to the next one. `install` writes `kept` for an id: a
new AVD has the app's data as it is, and two AVDs of one app share its data slot. Then `exec LAUNCHER --avd
NAME --avd-path PATH --device D [--config C] APK`: the launcher, then the JVM or a warm launch's `apksim-client`, each
`exec`, so the pid Studio started stays the instance's. `--avd` sets `-Dapksim.avdName`/`avdPath` (both on the
warm-launch allow-list) and implies `--adb emulator`.

**Running.** Studio's start waits for ddmlib to see `emulator-N` online with that AVD name (console `avd name`) and
`dev.bootcomplete`. The Device Manager (`LocalEmulatorProvisionerPlugin.claim`) connects to console N, authenticates
with the token file, asks `avd path` and looks the AVD up by `Path.equals` with its data folder, so `EmulatorConsole`
answers `avd path` with `--avd-path` exactly as `NAME.ini` has it (`KO` for an instance that is no AVD), and `avd
id` with the name. `AdbShell`'s `getprop` adds `ro.boot.qemu.avd_name` and `ro.kernel.qemu.avd_name`, `ro.kernel.qemu=1`
(sdklib's `DeviceProperties.isVirtual`; without it the Device Manager says "Physical" while it runs) and
`ro.hardware=ranchu` (its `EmulatorType.GOLDFISH`: `StreamingToolWindowManager` mirrors every other device, and opened
a Running Devices tab with "Failed to initialize the device agent"; a local emulator with no gRPC entry it leaves
alone). Only adb shell shows these, not the app's own `Build` or property reads, and `am start` ignores
`--splashscreen-show-icon`, which Studio's Run sends. No `pid_N.ini` discovery file: Studio rejects one without a gRPC
port, and one with a port would bring gRPC calls.

**Stop.** Studio sends `kill` on the console it claimed (`OK: killing emulator, bye bye`, the `[apksim] exit 0: adb
emu kill` line); when that fails it ends the pid in the lock file (SIGTERM: a cold JVM runs its shutdown hooks; a
warm launch's client takes it and the instance ends with exit 130). The lock file stays (the shim has `exec`ed, and
the sandboxed JVM cannot remove it): Studio's `reloadAvd` and the next start treat a dead pid as stale, as for the
emulator's own lock after a crash. `avd status`, `list` and `uninstall` call the AVD running only when the pid is
alive and its command line names this AVD, so a pid the system has handed to another process (another apksim
instance included) blocks neither `uninstall` nor a start. `install` and `uninstall` refuse a folder that another
`NAME.ini` names too (by `path=` or `path.rel=`), and `uninstall` a `NAME.ini` with no `path=`.

**Uninstall.** Removing just `apksim-app-data` while leaving the ownership marker and `config.ini` looks
like Studio's Wipe Data, even after repair. Under the Start lock, reserve a private sibling of the registered
folder, unlink the registration, then rename the folder into that sibling in one step. Never copy or delete
in place. Check the open registration, folder and lock by device and inode before removal, and the folder
and lock again after the move. Refuse a symlink for the folder itself or a folder containing the AVD home.
Only the detached tree gets recursive cleanup. On rename failure, report whether this attempt unlinked
`NAME.ini` and check the folder identity again. A retry by name without registration finds only the default
`NAME.avd`, so a surviving folder elsewhere needs manual recovery. If the folder itself is a symlink,
leave the link and target alone. Removing the registration alone takes the AVD off the list.
A cleanup error reports the private path. A hard stop can leave a hidden `.apksim-uninstall.*` folder.
There is no sweep. `scripts/check-avd.sh` swaps the registration,
folder and lock separately before detach, injects rename and cleanup failures and checks the next Start
with a stand-in launcher, including pending and issued wipes.

**Measured** (`scripts/avd-check.py`, Android Studio 2026.2.2 with SDK emulator 37.1.11, on clones in a scratch HOME,
with a private adb server): sdklib's `AvdManager.getAllAvds()` gives the AVD status OK, API 37 and the shim as
`emulatorBinary`, and leaves `config.ini` alone; `EmulatorCommandBuilder.build()` runs the shim for the tool window,
quick boot, cold boot and a snapshot; each of those command lines boots `emulator-N` (cold and warm), adblib's
`EmulatorConsole` authenticates and gets back an `avd path` equal to the AVD's data folder, `getPid` reads the
started pid, and `adb emu kill` and `ProcessHandle.destroy` each end it; Wipe Data done as `wipeUserData` does it
(the probe's `wipe`, with sdklib's own `isFoundationalAvdFile` and `updateUserSettings`) leaves the AVD OK and the next
start boots. `scripts/check-avd.sh` (CI quick check, no Studio, SDK or JVM: a stand-in launcher) covers `avd.sh`
itself: the files, the refusals, retries before and after each rename, Studio's flag sets to launcher arguments, the FATAL lines, Wipe
Data and uninstall's pid check. By hand, in a running Studio 2026.2.2: the Device Manager lists the AVD, a click on Start opens the app's window in
front of Studio (`applyWindowMode` also calls `orderFrontRegardless`: macOS may refuse the activation, and the window
then came up behind Studio's) and the row shows Virtual, running, with Stop; a click on Stop ends the instance (`exit 0:
adb emu kill`). Not done: the Running Devices window (needs the
emulator's gRPC `EmulatorController`; the instance shows in apksim's window), Run of another build than the
registered APK keeping it for the next Start (the running device takes it, above; a later Start boots the registered APK), a Wipe Data click (its code is run,
not its button), cold boot and snapshots (no effect on app data), `-netspeed`/`-netdelay`/`-port`, `apksim os` or several APKs per AVD, and whether Studio's
Edit wizard keeps `emulatorBinary` (`avd status` says when it is gone; `install` again repairs).

## Standalone ART device
**As an emulator** (issue 1847): `--adb emulator` is the console described above, from the same class, so `adb emu` takes `geo fix`,
`finger touch|remove`, `kill`, `ping`, `avd name|id|status`, `status` and `help`. It starts once the app is up. The launcher passes ART the
adb server's port and the token file, and the Mac sandbox lets it read that one file. A token file made after such a
launch cannot be read, so the console refuses its clients. With `--no-network` the sandbox stops ART from telling the adb server of
itself: `adb connect` the port, or start the adb server afterwards. `AdbTest` speaks to the console over a socket. Not run on a Mac. `--avd` is not there for ART.

`./apksim --engine art --headless --no-network --adb auto APP.apk` prints the address to connect to and
writes `tmp/<pid>/adb.port` under its state folder. ART's `AdbServer` listens only on IPv4 loopback, with
no authentication or TLS. Any local user who connects can drive the app. Combining it with
`--control-token-file` is refused. The server starts after the guest boots. It never starts a host adb daemon.

The ART transport handles `shell:`, `exec:` and single-command shell v2 with separate error and exit packets.
`AdbShell` runs input and inspection on ART's main thread through the same queue as control. Try
`getprop`, `pm list packages`, `pm path PKG`, `wm size`, `dumpsys activity`, `input tap|swipe|text|keyevent`,
`am start -n PKG/.Activity`, `am start -a android.intent.action.VIEW -d URI`, `screencap -p`,
`uiautomator dump [--compressed] [/dev/tty|FILE]` and `apksim nodes`. Dump walks the real and virtual accessibility
children, masks password fields and omits invisible nodes. An implicit VIEW launch pins the
exported activity or alias before resuming the task and checks that it remains enabled afterward.
Before the first activity, ART answers `dumpsys window` and `dumpsys activity` with null focus and
resumed activity. This lets an instrumentation fixture inspect focus during teardown (`Target28Test`).
ART also accepts a leading `/system/bin/`, `touch`, `ls -a` and `ls -A` within the simulated file system.

**What automation tools ask for** (issue 1846; `AdbTools`): `test` and `[`, `stat -c`, `head`, `grep [-cqivFE] PATTERN FILE`,
`mv`, `pidof`, `ps [-A] [-p PID] [-o pid=,name=]`, `pm query-activities` and `resolve-activity`, and
`dumpsys display|meminfo|gfxinfo`, in the forms and layouts of the default engine's (`ShellTools`, `Dumpsys`). Files are
the guest's two adb stores, and `ps` lists the app's own processes only, never the host's.
- `AdbTools.Exit` carries an exit status: 1 with no output for a false `test`, no match or no process, 2 for a wrong
  `test` or `grep`. `AdbServer` puts what such a command printed on standard output and the status in the exit packet.
  UiAutomation's shell has no status to give, so a test reads only the output there.
- `rotate 0|90|180|270` sets the display's rotation. `settings put system user_rotation 0-3` does the same over adb once
  `accelerometer_rotation` is 0, or either row is deleted, as on a device. So does a served tab's shell. UiAutomation's only writes the row.
- `dumpsys gfxinfo` counts every frame since the launch or `gfxinfo PKG reset`, with the main thread's work of the last
  8192. The `frames` command keeps its own count.
- `grep` gives up after 20 s, or when adb has gone ("Patterns from outside" above).
- Not done: shell operators (`;`, `|`, `&`, redirects), `screenrecord`, `am force-stop`, `printf`, `kill` and `/proc` files. An
  instrumentation with a package of its own, such as an automation tool's helper, is refused: `AdbTests` runs only tests
  that target the app and share its signers.
`am broadcast` waits up to ten seconds for the local ordered result, including asynchronous completion.
`dumpsys alarm` shows the guest's alarm tags, windows and flags. The simulated shell has its own serial.
Java log filtering uses tag and default log properties. Native property reads report UTF-8 byte lengths
(`ShellCommandTest`, `LogTagTest`, `BuildPropertiesTest`, `AdbTest` and `ArmJniTest`).
`AdbSync` implements v1 STAT/LIST/SEND/RECV on `/sdcard` and `/storage/emulated/0` (shared guest storage)
and `/data/local/tmp` (a separate GuestFiles map for this adb server). Each push stages a hidden sibling
until DONE. The latter volume never enters the app's data slot or file observers, is unavailable to guest
UiAutomation and is cleared on server close. No app-private paths, interactive input or host file commands.
The one redirection spelling accepted is adb's `rm FILE </dev/null` after a staged install. It reads no input.
The shell exposes
`pm list features`, `dumpsys bluetooth_manager`, `svc bluetooth enable|disable`, `cmd bluetooth_manager enable|disable`
and `apksim bluetooth` and `apksim ble`. The guest and the shell share the same simulated radio.
`svc wifi|data enable|disable`, `cmd wifi status`, `cmd wifi set-wifi-enabled enabled|disabled`,
`cmd phone data enable|disable`, `cmd uimode night yes|no` and `pm grant|revoke PKG PERMISSION` go through
the device controls. A grant is for a declared runtime permission of the running app. Shell errors reach
UiAutomation too. `mkdir [-p]` and `rm [-f]` use the same paths as sync. `screencap` without `-p` or a .png
destination gives the default engine's 16-byte little-endian header and RGBA pixels, decoded from ART's PNG.

`monkey -p PKG [-c android.intent.category.LAUNCHER] 1`, `am start PKG` and
`am start -a android.intent.action.MAIN -c android.intent.category.LAUNCHER -p PKG` resolve the running
app's launcher on the main thread, including enabled aliases. A matching task comes back as it was.
Explicit starts, launcher starts and VIEW links (including `apksim open`) require an enabled, exported
activity without an activity or application permission. A VIEW link accepts the running package and
the BROWSABLE category. No arbitrary intent extras. The launch request returns the activity name
itself so an activity that immediately finishes cannot strand a second request on the main queue.
With `--launcher`, destroying the last activity shows Home. Both `restart` and `restart URL` leave
Home again before starting the replacement activity synchronously. AdbTest checks the new root
is resumed and in front, including a restart issued from Home.

`AdbListeners` routes `adb forward tcp:0 tcp:PORT` and `adb forward tcp:0 localabstract:NAME` to listeners
inside this VM, also with `--no-network`. The host adb server owns the first port. The device has a private
registry of Java ServerSocket ports on ADB launches and LocalServerSocket names. It also looks for a listener
in ARM64's socket table. No host address lookup, host connect, filesystem socket, reverse forwarding, NIO or
TLS server support. The two directions have separate workers, a bounded pipe and one outstanding packet each.
CLSE stops both directions. The peer of a local socket sees shell uid 2000. Native socket descriptors remain
guest descriptors. Java LocalSocket file descriptor passing and polling are not implemented.

`AdbTests` supports a single same-signer test package of up to 128 MiB. Set `ANDROID_HOME` or
`ANDROID_SDK_ROOT` to the trusted SDK with Build Tools. The verifier comes from its `lib/apksigner.jar`.
The test APK and every installed target APK must verify and their signers must match. `art-adb-install.py` also
tries a target with a differently signed feature. Merely reading certificates with `Signing` is insufficient.
The script checks that the launcher alias finishes and returns to LowLauncher before quitting. A non-root
activity's `finishAndRemoveTask` leaves the root alive.
The device advertises `cmd` for streamed `adb install -t TEST.apk`. `adb install --no-streaming -t TEST.apk`
stages the APK in `/data/local/tmp` and uses the same verification. Alternatively push to shared storage and use
`pm install -t /sdcard/tests.apk`. Use `-r` to replace a package. An unsuccessful replacement preserves the
previous installation. `pm list instrumentation [-f] [TARGET]` prints the component for
`am instrument -w [-r] [-e KEY VALUE] PKG[/RUNNER]`. The one installed runner is unambiguous.
`pm path` also knows the test package's guest path. Sync refuses that path.
`pm uninstall PKG` removes the test package. Install, uninstall, instrument, path, grant and revoke accept
`--user 0` or `--user current` for the only user. Other app installs, split sessions, automatic permission
grants and other instrumentation flags are unsupported. Guest UiAutomation cannot invoke these install and run paths.

The test runner starts a separate headless interpreter from the same engine JAR. It passes through device, locale
and permission policy, with fresh data, no plugins or native app code and a 90 second timeout. It starts with
the parent's current simulated network profile (offline if the radios are down). A private JVM property
carries Wi-Fi, mobile data, airplane mode and signal strength to discovery and each test VM. The child
always runs with `--no-network` blocking host traffic, including on a simulated cellular connection. Status records stream to adb. A broken runner or listener reports a shortMsg, ends
with instrumentation code 0 and fails the shell command. An assertion failure still produces the regular -1 completion record.
The original activity keeps running. This does not attach to that activity's live process.
A disconnect stops the child. Test packages last only until this instance closes. Use trusted APKs and a private
host because the transport has no authentication.

`AdbTest` speaks the wire protocol on a private socket, including rejected operations, an interrupted push, binary
forwarding and isolation from identically numbered host ports. `ArmCRuntimeTest` covers translated TCP and Unix
listeners. `python3 scripts/art-adb-install.py` uses a private adb server and signs temporary fixture copies with
disposable keys. It checks rejection, streamed and non-streaming installs, scratch cleanup and a push/pull,
replacement from shared storage, runner discovery, a selected method,
the unchanged running activity, uninstall, radio controls, raw capture and the launcher's exported alias.
Add `--compose-apks testapks/composeapp/app/build/outputs/apk` after assembling both debug APKs
to run four signed guest tests first. They check that the isolated runner starts with Bluetooth off
when the device has it off and receives the selected model, seeded setting and font scale.
AdbTests reads Bluetooth on each invocation so toggling it between runs takes effect.
Checked on macOS with platform-tools, including PNG, XML, explicit activity launch, a 260000-byte push and pull,
960000 bytes each way through both forward types and an offline test run.

### Maestro on ART
`./apksim maestro --engine art APP.apk FLOW.yaml` takes one trusted APK and one trusted flow from a source
checkout with a JDK and the Maestro 2.2.0 distribution. `--client /path/to/lib/maestro-client.jar` before
the APK selects the installation. `scripts/maestro.py` source-launches `ArtMaestro.java` with those local jars.
Maestro's own YAML reader and Orchestra execute the flow. The driver uses a private authenticated control
connection to the headless, offline ART process. It installs no companion apps and uses neither adb nor grpcio.
Each flow has its own temporary state folder. An orderly quit saves the `maestro` data slot, so changes
survive stopApp and a later launchApp. The ART guest can restart on an imminent launcher alarm
inside the worker. The same authenticated connection continues the flow (maestro-restart.yaml).
clearState starts a fresh slot. A worker has a 600-second timeout.
Screenshots go to the flow's requested paths. The installed Maestro engine and the flow itself run on the host.

Checked `scripts/maestro-art.yaml` with the keyboard fixture, and `scripts/maestro-check.yaml`,
`maestro-lifecycle.yaml`, `maestro-text.yaml` and `maestro-screenshot.yaml` with the Compose test app.
Limitations include a single app on the phone profile, one YAML path without CLI options, only boolean
cold-launch extras and an all-permissions policy. No support for media uploads, recording, changing
the device orientation, proxy settings or app switches. Unsupported driver calls fail the flow.

## Maestro
Maestro CLI 2.2.0 uses dadb, which requests `shell,v2,raw:` whatever CNXN advertises ("Exit statuses" above).
`Packages` also accepts Maestro's companion APK. Only its test APK can target it. LiveInstrumentation searches
both DEX sets in one isolated loader and hides the host RobolectricTestRunner so AndroidJUnit4 picks the Android
runner. ShadowSimPackageManager supplies the instrumentation info AndroidJUnitRunner reads at startup.

The CLI forwards the same TCP port on host and device. Both live on the Mac, so a direct forward would connect
back to the CLI in a loop. MaestroDriver adapts the translated grpcServer method in the tool's loader to bind
Netty on an ephemeral loopback port and records the started server. AdbServer routes the requested device port
there. The driver calls `NettyServerBuilder.forPort(port)` in 2.2.0 and 2.13.0 and, since it listens on loopback only,
`forAddress(127.0.0.1:port)` in 2.14.0 (issue 1628): either argument is dropped for `MaestroDriver.address()`. A gRPC
server that `grpcServer` sets up in another way (credentials, a second address or server) is refused with what it calls,
as part of it would listen where the bridge did not choose. Only that method is checked: a listener opened elsewhere in the
driver, or a plain socket, would go unnoticed. `scripts/check-maestro-driver.sh` (CI quick check, no Maestro) runs both shapes
and the refusals against stand-ins for gRPC. Uninstall shuts down gRPC and interrupts the waiting test thread so a later run can start a new driver.
Check with `maestro --device localhost:PORT test scripts/maestro-check.yaml` against the headless Compose app.
The flow goes Home → Trips → Home and checks Trip note appears and disappears. No process reset or pm clear on a plain --adb connection.

`apksim maestro APP.apk FLOW.yaml` runs `scripts/maestro.py` with the active Python (grpcio). It keeps the
CLI's adb transport and unary gRPC calls on loopback across changes of worker. The worker is a headless cold JVM
(standbys off so its PID and scratch are known), on an auto adb port under a temporary APKSIM_HOME. The script
forwards adb shell and sync streams through the local adb server, intercepting the target's force-stop, kill and
pm clear. Stop waits for exit before deleting anything. Clear removes only this package's data, leaving Settings
and public files. The package queries and sync RECV of the APK that Maestro issues before launching work while
stopped. The next launch installs the driver's pair again from the CLI jar. InstallState applies the saved
`pm grant` and `pm revoke` choices for requested runtime permissions before onCreate (`apksim.maestroPermissions`).
**A link after `stopApp`** (issue 1240): with no worker, a shell line that is an `am start` or `monkey` starts one
(`Device.start(line)`): `--no-activity`, then the line as the CLI sent it through the worker's own shell, before the
driver is installed. So AdbShell parses and resolves it as for a running app, and the first activity of the new process
is the one it names, with its intent. A launch option for a first intent was not needed: `--activity` takes no data, and
`restart URL` keeps the process. When am refuses the line (status 1), the worker ends again and the CLI gets am's words
and status; 2.2.0 ignores a shell line's status, so every later call that needs the app, from the driver or a shell
line, fails with the same words. The app's Application.onCreate did run then, where a device starts no process. Started
this way the process stays after Back from its last activity, as on a device (`Host.run`). Once the flow stopped the
app, or its last activity finished, `input keyevent` 3 and 4 (Home, Back) do nothing, and `viewHierarchy`, `deviceInfo`
and `isWindowUpdating` are answered for an empty screen, which stands for the launcher (no icon on it to tap). After any
other end they are not: every call says "App stopped", so `assertNotVisible` cannot pass on a dead app. Exit status 0
does not tell the two apart: a crash handler of the app's own, or a restart (which `--no-relaunch-on-exit` does not
carry out: maestro.py starts the app again at its launcher activity when the worker said so, at most 3 times in 60 s;
`scripts/maestro-restart-check.py`), can end in `System.exit(0)`. So maestro.py passes the worker's stderr on through a pipe and looks for Exits'
line, `[apksim] exit 0: the last activity, ...`. An app's "quit" button that calls `System.exit(0)` therefore counts as
stopped, not left. After a restart a read (`viewHierarchy`, `deviceInfo`, `isWindowUpdating`, `screenshot`) that found the process gone is
asked of the new process; any other call (a tap, text, a swipe) fails with the driver's status, as whether it was done is not known.
System properties are the device's, so they outlive its processes (issue 1627). Each worker gets the run's `--prop` options and
`-Dapksim.propsFile=HOME/system-properties`: the first one writes the options there, `setprop` rewrites the file (by rename), and a process that finds it
starts from it in place of its options. `pm clear` leaves it. With no worker running, maestro.py answers a plain `setprop NAME VALUE` and `getprop NAME` from the file itself
(`stopped_prop`, with `getprop`'s default too, and `AdbShell`'s quoting; a line with an operator or a redirection needs the app; a `debug.` or `log.tag.` name nobody set is empty, any other unset one needs the app, which may have a default; `setprop` refuses `ro.` names, whose write-once rule needs those defaults). The app can write the file, as it can call setprop, so the host does not follow a
link there. maestro.py prints the run's `adb -s localhost:PORT`, whose proxy stays when a worker is replaced (a worker's own port does not). ART has no `--prop`:
`apksim maestro --engine art --prop ...` is refused, as the engine's own option parser refuses it. By hand with Maestro: `scripts/maestro-prop-check.py`.
The restart count starts again at `am force-stop` and `pm clear`, and a loop (a fourth restart within 60 s) is said on stdout. `scripts/maestro-link-check.py` (quick check, against a stand-in worker); the real thing by hand with
`scripts/maestro-link.yaml`, run with 2.2.0 and 2.13.0 on a Mac. Not done:
`am start -S` does not stop the app; a plain `--adb` device still ends with its app.
**A toast.** `ShadowSimToast` announces a shown toast as the system does, a `TYPE_NOTIFICATION_STATE_CHANGED` event of class
`android.widget.Toast` with its text: to the screen reader's log and to the listener of the test's newest `UiAutomation`
(`Uia.announce`), which is how Maestro's driver finds a toast for `assertVisible` (`scripts/maestro-toast.yaml`). That UiAutomation is forgotten at each
test's setup (`SimRunner`, with or without `--uia engine`, and with the engine's connection, before the Application is made: its own
toast does not reach the last test's listener) and when a live instrumentation ends or fails to start, if that UiAutomation is its own
(`ShadowSimUiAutomation.forgetOwnedBy` uses compare-and-set to preserve a newer listener installed during cleanup), so a listener an earlier test set hears
nothing of a later test's toasts (`ToastListenerTest`, two ordered tests, the second's Application showing one; CI runs it in the whole suite and with the
engine), and one of a stopped or failed server hears none (`adb-check.py`, `toast_listeners`). With the UiAutomator engine off
(`--uia engine` is off by default) `executeAndWaitForEvent` still does not see it, and every toast is announced as `show()`
is called, where a device shows them one after another.
**One launcher activity after `launchApp`.** The driver calls `startActivity` with `getLaunchIntentForPackage` and the
arguments as extras. The process used to start the launcher activity itself, so this made a second one, and Back showed
the same screen again. Now the process `launchApp` starts has no activity (`--no-activity`), and the driver's is the
first, with the arguments. Such a process also stays after its last activity has finished, as one a link started does,
so a `launchApp` with `stopApp: false` then makes a new activity in it, with the app's statics as they were. There
`input keyevent` 3 (Home) is answered as done; `AdbShell.key` failed with "no activity", which 2.2.0 ignores. While the
app is on screen, `Host.deliverToRunning` only brings its task to the front (`AppTasks.bringsToFront`, host.md), and the
arguments are lost, as on a device. Two cases need maestro.py. The run's first process has no activity until the flow's first
command that needs a screen (`Device.lazy`; `deviceInfo`, `isWindowUpdating`, `addMedia`, whose file stays on /sdcard,
a location and another app's stop do not need one): `launchApp` starts it with its arguments, the flow's own `am start` (an `openLink`) and a stop
(`am force-stop`, `am kill`) are the start or the end, and any other call of the driver's, a gesture (`input`) or a broadcast first starts the
launcher activity (`Device.launch`: `monkey`, and an activity with the home category where the app has no launcher one;
what neither starts is said on stdout), as a launcher would, and waits up to 3 s for it to settle, so that a first gesture finds a screen. No activity is drawn before the flow, so an app that calls its
backend from its first activity does so once. What still runs twice: `launchApp` stops the app first by default (`am force-stop`, or `pm clear` with `clearState`), which
ends this process and starts another, so `Application.onCreate` and the content providers run twice there (with
`stopApp: false` the first process is used). And a start by the driver leaves the app behind the home screen when it makes a new
activity, or a `singleTask` one or a `singleTop` one on top takes it, so maestro.py sends `apksim resume` first (`am start` does the same). Checks:
`maestro-link-check.py`, `maestro-lazy-launch-check.py`, `adb-check.py` (`activity_flags`), `crossapp-check.py` (Home and Back with no activity), and by
hand `scripts/maestro-launch.yaml`, run with 2.2.0 on a Mac. Run one flow at a time: the CLI uses port 7001 of the Mac,
and two started in the same second share a log folder, which the first to end deletes. An offline entry in `adb devices`
(an instance that ended while connected) makes 2.2.0 say "Device localhost:PORT was requested, but it is not connected":
`adb disconnect` it. The device's side is read from AOSP 16's source, not run on an emulator. Not done: on a plain
`--adb` device `launchApp` after Home stays behind the home screen in those cases; `setLocation` fails (2.2.0 grants the driver's package its
location permission with `pm grant`, which knows only the app).
**A spinner on the first screen** (issue 1272): two starts have the app's screen up before the driver, a link after
`stopApp` and the app's own restart, so a driver that waited for the main thread to go idle never started there. What
lets it start is `ShadowSimInstrumentation.waitForIdleSync` ("adb device" above); starting the process with no activity
is not enough. `maestro-lazy-launch-check.py` has both cases: they pass with Maestro 2.2.0 and 2.13.0, and fail
without that method (2.13.0; the Linux image on x86_64). ART needs nothing: its `apksim maestro` installs no driver, its
`am instrument` runs the test in a process of its own, and its `waitForIdleSync` has a limit.
**Typing** (issue 1129): `inputText` and `eraseText` inject a key press per character through UiAutomation, 2.2.0 by
`UiDevice.pressKeyCode`, 2.13.0 by reflection on the three-argument `injectInputEvent`, whose answer it ignores. Upper
case is the letter with META_SHIFT_ON, `!` and its like the key with META_SHIFT_LEFT_ON alone, `+` is NUMPAD_ADD.
`pressKey` is `adb shell input keyevent CODE`. Neither version types other than ASCII here: 2.2.0 refuses it, 2.13.0
switches to an input method of its own with `ime`, which `AdbShell` does not have. Check with `scripts/maestro-text.yaml`
(`apksim maestro --client DIR/lib/maestro-client.jar`, that version's `maestro` first on PATH).
Check with `./apksim maestro testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk scripts/maestro-lifecycle.yaml`:
rename a SQLite row, stop and launch (new PID, rename kept), clear and launch (original name again).

**Screenshots:** `takeScreenshot` is a gRPC call that the driver answers on its own thread with
`UiAutomation.takeScreenshot`. Robolectric's shadow reads the started activities through the activity monitor, which
refuses to be asked off the main thread ("Querying activity state off main thread is not allowed"), and its
`runOnMainSyncNoIdle` leaves the caller's thread only in the looper mode of an instrumentation test run, which apksim
does not use. `ShadowSimUiAutomation.takeScreenshot` runs on the main thread and, in a running instance, returns the
screen apksim shows (what `shot` and `adb screencap` read): Robolectric's own composition would draw the dialog of a
stopped activity, which apksim hides, leave out the dim behind a dialog, and clear the dirty flag of a frame apksim
still owed. A test run keeps Robolectric's. Check with `python3 scripts/maestro-screenshot-check.py APK`: it runs
`scripts/maestro-screenshot.yaml` (Home, Settings and an open dialog, 822x1782) and compares the dialog's PNG with
`screencap`.

A grant made through an in-app dialog is not recorded by this path. The temporary listeners are loopback-only
and unauthenticated, like the worker's adb port. This local check needs Maestro 2.2.0. `maestro-text.yaml` and `maestro-lifecycle.yaml` also passed with
2.13.0 on a Mac, as did typing into a React Native `TextInput` (an open-source app) with both. With 2.14.0 on a Mac
`maestro-check.yaml`, `maestro-lifecycle.yaml`, `maestro-text.yaml`, `maestro-link.yaml` and `maestro-launch.yaml` passed; no other version was run. The proxy handles the services this client uses, not arbitrary adb clients.

The temporary APKSIM_HOME has no startup cache, so the launcher passes its own state folder (`--startup-cache`, only
when the cache there fits this install) and the script links `app.aot` and its two stamps. With no cache that fits, the
starts go without: `APKSIM_NO_TRAIN=1` keeps an installed Mac release from training one in the folder that the end of the
run deletes. (Not `APKSIM_NOCACHE`, which also leaves the sandbox off.)

Translated classes: the launcher's own `cache/classes` is only read by a maestro run (`APKSIM_MAESTRO_SEED`, the
seed, as beamed instances read their build's): `ClassCache` never writes it, and the sandbox refuses it. Each run writes
its own folder, `cache/maestro-classes/<SHA-256 of the APK>/classes` under the state folder (`--state-folder`, given
whether or not the AOT cache fits, so the folder is kept without it), which is kept between runs (`APKSIM_MAESTRO_CLASSES`,
`-Dapksim.maestroClasses`). Under `cache/`, the Linux image keeps it on the cache volume (docs/linux-docker.md). Before
a run uses it, `maestro.py` removes the folders of other APKs unused for 14 days (real folders named by a SHA-256 only), and then,
while all the folders together are over `KEPT_MAX_BYTES` (2 GiB), the least recently run ones. A run holds its folder's
`run.lock` shared until its process ends (`fcntl.flock`, `O_NOFOLLOW`), and a prune takes it exclusively, so a folder in use
is never removed, at any age, and this run's own APK is never removed. The folder's mtime is the last run's start.
Where it lives: the state folder above, under `cache/maestro-classes` (the Linux image: the cache volume). To clear it, remove
`cache/maestro-classes` (or one APK's folder) while no run is going; a run that finds it gone translates again. Reuse depends
on the build's runtime key (the jar), not on an `app.aot`: an `app.aot` that fits only adds `--startup-cache`, so a run without
one still keeps and reuses its classes.
A stop with SIGTERM (`Device.stop`) ends the JVM without `flush()`, so a maestro run registers a shutdown hook that saves what it
translated since the last idle save (`apksim-class-cache-stop`, within flush's hash budget): a flow of 1.5 s keeps its classes.
A read of the seed writes nothing: `Pack.open` touches only packs of the run's own folder (`ClassCacheSeedCheck` "look" and
"stop", in `scripts/check-class-cache-hints.sh`, real ClassCache: the seed's bytes and times unchanged after a read).
The sandbox allows that one folder (`MAESTRO_REAL` in the profile), only when its path has that shape, its name is the
APK's SHA-256 (`shasum`, or `sha256sum` where there is none), and no link is on the way (the launcher and `maestro.py`
never follow one: an APK under test can write its own folder, so it could replace it with a link to another APK's
folder). An ordinary launch's sandbox refuses every `cache/maestro-classes` folder (`check-sandbox-writes.sh`), so an
app under test cannot plant packs for another APK's run; the deny rule comes before the allow, which wins for that one
folder. Otherwise the run gets no folder and translates into its own home: a folder of split APKs, a link on the way, or a
state folder that cannot be written (a `--user` container) also prints one line and goes on. One folder per APK keeps an
APK's packs from other APKs' runs. The trust is the APK's: code of an APK under test can change its own folder's packs,
which only its own later flows load (the same code, so nothing it could not do already). Not done: the launcher's
`cache/classes` is writable by any normal launch's sandbox (the state folder), so a normal app could still plant a pack
there that a maestro run reads; that is the same for normal launches and not changed here. The APK is hashed in full at
each run (launcher and `maestro.py`): a cache keyed by size and time would trust a rewritten file with the same size and
time, so it stays. `scripts/maestro-classes-check.py` (CI quick check) runs the `maestro.py` side without Maestro (the
pruning, a split folder, an unwritable state folder included, and a run's start racing another run's prune: the start waits
for the prune, which holds the exclusive root lock in `cache/maestro-classes` until the run holds its own shared lock);
`scripts/maestro-launcher-check.py` (CI quick check) checks the arguments the launcher's `maestro` case gives it (`--startup-cache` only with this install's AOT cache); `scripts/check-class-cache-hints.sh` (CI quick check) runs
the launcher's side with a fake JVM and ClassCache's side in `ClassCacheMaestroCheck`; `check-sandbox-writes.sh` checks
the sandbox's side on a Mac. The app's data, sdcard, logs and browser stay in the temporary home and are removed with it.

Maestro's own device connection ignores `ANDROID_ADB_SERVER_PORT`: `maestro --device localhost:N` lists devices through
the server on 5037, hard-coded in the CLI's dadb (`AndroidDeviceConnection`, `DEFAULT_ADB_SERVER_PORT`). A probe with a
fake server on the variable's port got no connection from it. So `scripts/maestro.py` still refuses any other port, and
the flows keep one adb server; a private server per worker would not hide the other devices from Maestro.

The runner's device behaves as a phone for these Maestro steps. The window roots are sealed as the system seals its nodes, so a window closing mid-walk gives getChild null, not an IllegalStateException (`ShadowSimUiAutomation.rootNode`; bytecode of `AccessibilityNodeInfo.enforceSealed`). `cmd connectivity airplane-mode enable|disable` is `network offline` (`setAirplaneMode`) and `network airplane-off`: disable ends only airplane mode, and the conditions it replaced come back (a launch's `--network`); with airplane mode not on, nothing changes (`Net.airplaneOff`, `Net.beforeAirplane`).

The runner starts with `--soft-keyboard`, so `hideKeyboard`'s Back closes the keyboard, and `-Dapksim.picker=screen`: a headless file picker opens an on-screen picker over the requester with the newest matching files under Pictures, DCIM or Download (30 at most, `ActivityResults.matchingFiles`, `PickerScreen`); a tap picks, Back cancels (and releases the thumbnails too: a `picker` event, `scripts/check-picker-back.py`). Its type match is Android's MimeTypeMap (`ActivityResults.mimeOf`), so .heic and .mkv match too. After the requester is recreated, the screen moves to the new activity (`PickerScreen.moveTo`), so the request stays answerable. An app's own locale is cleared with its slot's `app-locales.properties` (`scripts/maestro.py` `clear`). Not done: other `cmd` services Maestro may call.
In the Linux image, `docs/linux-docker.md` "Maestro in Docker" has what to add; the script names every missing thing at once.
