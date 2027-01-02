---
description: "Launch an APK with --adb and it appears in adb devices: input, screencap, uiautomator dump, logcat, am, pm, dumpsys and file sync work with standard adb tools."
title: "adb device: use adb tools without an emulator"
---

# adb device

Start the simulator in one terminal and wait for the line that says `adb device on localhost:PORT`.

```bash
apksim --adb auto app.apk
```

In another terminal, replace `PORT` with the number from that launch. Keep `-s` on each device
command even if you have only one phone attached. A failed connection can leave the phone as the
default target. For a script that also taps the screen and saves a screenshot, see the
[quick start](quickstart.md).

```bash
serial=localhost:PORT
if [[ $serial =~ ^localhost:[0-9]+$ ]] && reply=$(adb connect "$serial") &&
   [[ $reply = "connected to $serial" || $reply = "already connected to $serial" ]] &&
   state=$(adb -s "$serial" get-state) && [[ $state = device ]]; then
  adb -s "$serial" exec-out uiautomator dump /dev/tty
  adb -s "$serial" logcat -s MyTag
else
  echo "Check the simulator port and try again." >&2
fi
```

The instance appears in `adb devices` as `apksim_phone`. It speaks adb's transport and sync protocols, so standard
tools work against it.

**Supported:**

- **Input and screen:** `input tap|swipe|text|keyevent`, `screencap`, `screenrecord --time-limit N FILE` (to `/sdcard`), `perfetto [-t DURATION] [-c CONFIG [--txt]] [-o FILE|-] [--samples [MS]]` (writes `.perfetto-trace` to `/data/misc/perfetto-traces/`, `/data/local/tmp/`, or stdout `-`), `atrace` (`--async_start`, `--async_stop`, `-t`, `-o`), `uiautomator dump` (the stock XML, Compose
    nodes and test tags included; behind the home or lock screen, a window that says the app is in the background).
- **App control:** `am start` (including deep links), `am broadcast` (with its result), `am force-stop` of the app (below), `am instrument` of an instrumentation that targets its own package and `am force-stop` of it, `monkey`.
- **Tiles, watch faces and complications:** on a watch started with `--launcher`, from a source checkout with `scripts/build-tile-host.sh`, `am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE --es operation` with
    `version`, `add-tile`, `remove-tile`, `set-watchface`, `unset-watchface`, `set-complication` or `unset-complication`, and `DEBUG_SYSUI` with `show-tile` or `show-watchface`. They take a watch's
    extras and answer `result=1`, or `result=2` (failed) or `result=3` (an extra is missing) with the reason. Without `--launcher` the answer is `result=0`.
- **Packages and settings:** `pm list packages|features|instrumentation`, `pm path|grant|revoke`, `pm set-app-links` and `pm get-app-links` (and `set-app-links-user-selection`, `set-app-links-allowed`, `reset-app-links`; nothing is verified against `assetlinks.json`), `pm install` and `adb install` of another build of the running app (below) or of an instrumentation-only APK (with `-g` the app's runtime permissions are granted), `wm size|density`, `settings get|put` (with `accelerometer_rotation` 0, `system user_rotation` 0-3 turns the display), `cmd package query-activities|resolve-activity`, `cmd uimode night`, `getprop`, `setprop` (reaches `android.os.SystemProperties`, `getprop` and the app's native code, and is kept across `adb install -r`, `am force-stop`, `--instrument` test resets and the launches of an `apksim maestro` run, though not across an app restarting its own process; a secondary `--processes declared` JVM gets the values set before it started; to set one before the app first starts, launch with [`--prop NAME=VALUE`](devices-and-launch-options.md)).
- **Content providers:** `content query|insert|update|delete|call|read|gettype --uri URI` with `--projection`, `--where`, `--sort`, `--bind` and `--extra`. As on a device, a provider that is not exported refuses it.
- **Bluetooth:** `svc bluetooth enable|disable`, `cmd bluetooth_manager enable|disable|wait-for-state:STATE_ON`, `settings put global bluetooth_on 0|1`, `dumpsys bluetooth_manager`; the app gets `ACTION_STATE_CHANGED` as on a device.
- **`dumpsys`:** `activity activities|top` (the stack's `ActivityRecord`s and their states, `mResumedActivity`), `window windows` (`Window #N` with `mFrame`, `mCurrentFocus`), `package PKG` (version, SDK levels, permissions and whether they are granted), `alarm`, `jobscheduler` (what the app scheduled), `notification` (`NotificationRecord`s with their titles and texts), `display` (rotation and refresh rate), `gfxinfo` (frame count, janky frames and percentiles; `reset` starts over) and `meminfo` (the whole process, simulator included, so higher than on a phone), in the layout a device prints, so scripts that grep a device's dump work here. Only what the simulator holds is in them; `dumpsys -l` lists the services.
- **Exit statuses:** `adb shell CMD` exits with the command's own status, as with a device, so `adb shell am start ... && next step` stops when nothing resolves. A command apksim does not have now fails (127) where a script used to carry on; end a step that may fail with `|| true`. Error messages come on standard output with the rest.
- **For scripts:** `test` and `[`, `stat -c`, `grep`, `head`, `printf`, `mv`, `ps -o` and `#` comments. `screenrecord FILE.mp4 &` goes on after its shell; `echo $!` is its process id and `kill -2 PID` ends it and keeps the movie. A `grep` that takes longer than 20 seconds (a pattern that tries very many ways to match, or a very large file) ends with an error and status 2. Pipes are not supported: pipe on your computer.
- **Files:** `ls/cat/rm/mkdir`, `run-as`, and `adb push/pull` of the app's data folder, `/sdcard` and `/data/local/tmp`. A push replaces the file only after all the data arrives. If two pushes target the same path, the last successful rename wins. `/sdcard` and what `settings put` sets are kept with the app's data slot across launches, as a device keeps them across app restarts. MediaStore lists a pushed image, video or sound to an app that [may read other apps' media](devices-and-launch-options.md).
- **Logs and forwarding:** `logcat` (with filters, `-v` formats such as `long`, `epoch`, `uid` and `UTC`, and binary `-B`), so Android Studio's Logcat window shows the app's log; `log -t TAG MESSAGE` to write a line; `adb forward` to a `LocalServerSocket`.
- **Anything else:** `adb shell apksim CMD` runs any [control command](automation.md).

`adb exec-out screencap` returns a 16-byte header followed by RGBA pixels. The four little-endian 32-bit fields
are width, height, format (1) and dataspace (0). Use `-p` or a filename ending in `.png` for PNG.
Headless captures include the whole rectangle even on a round watch. With a window, captures include the
on-screen keyboard and system bars when shown.

The log holds the latest 20,000 lines. Use `adb logcat -t 16` to print the last 16 and exit, or
`adb logcat -T 16` to keep following new lines. Short updates no longer scan the entire log.

## As an emulator: `adb emu`

Run `apksim --adb emulator app.apk` in one terminal. In another, replace `emulator-N` with the
serial printed by that launch. The first emulator listed by `adb devices` may belong to another app.

```bash
adb -s emulator-N shell getprop sys.boot_completed
adb -s emulator-N emu status
```

To quit that instance, use `adb -s emulator-N emu kill` with the same serial.

`adb emu` does not go through the adb device at all: adb's client sends it to an emulator's console, on port N for
the serial `emulator-N` (or for the only emulator `adb devices` lists), so it cannot reach an instance added with
`adb connect localhost:PORT`. With `--adb emulator` the instance takes the first free pair in adb's emulator range
(console on N, from 5554 to 5584; adb on N + 1), tells the adb server about itself as an emulator does, and is listed
as `emulator-N` with no `adb connect`. The console asks for the token in `~/.emulator_console_auth_token` as the
emulator's does (adb sends it), or for none when that file is missing or empty; when the file is there but cannot be
read, the console refuses every command. It answers `kill`, `ping`, `avd name`
(`apksim_phone`, or the AVD's name below), `avd path`, `avd status`, `geo fix LONGITUDE LATITUDE`, `finger touch ID` (1 matches, any other finger does not), `help` and apksim's own `status`; the emulator's other console commands (`sms`,
`power`, `network`, `sensor`...) answer `KO: unknown command`: use `adb shell apksim CMD` (location, network, sensor,
battery). The ports are on loopback only, whatever `--control-bind` says. `--engine art` has the same console, without the AVD of `apksim avd`. `scripts/adb-emu-check.py` checks it.

Tools that run an on-device server, such as the Android CLI's `android layout`, `input` and `screen capture`, work too.
So does [agent-device](agent-device.md). `scripts/adb-check.py` checks all of this.

**Installing a new build:** `adb install -r app.apk` (or `install-multiple` for splits, `pm install`, Gradle's
`installDebug`, an Expo or Android Studio run) of another build of the app the instance runs restarts it with that build, as an update on a
device does: the same launch options, the app's data and granted permissions kept, the same adb serial. `Success` means the
new build is in place and starting. If it crashes as it starts, the instance ends as after any crash: launch it again. The same build again is a no-op, except after `am force-stop`: then any install restarts the app and leaves its activity for `am start`, which is how `flutter run` starts it. As on a device, a build signed with another key and a downgrade (without `-d`) are
refused. The file you launched is not changed: apksim runs a copy of the new build for as long as the instance lives, so
launching the old file again runs the old build. `--no-relaunch-on-exit`, test runs, and `apksim serve` and `beam` sessions keep the build
they started with.

**Stopping the app:** `adb shell am force-stop PKG` ends the app's process. A new one without an activity takes its place, so
the device stays connected, and `am start` opens the app with its data and permissions, as `agent-device open --relaunch`
does. A tool's on-device server ends with the app and has to be started again. Unlike on a device, night mode, the font and
animation scale, `wm size`, Wi-Fi, mobile data, airplane mode and Bluetooth go back to the launch options, here and when a new
build is installed: set them again after it. Stopping is not possible where a new build cannot be installed either (the end of the last paragraph), or
once the APK, archive or folder of splits you launched has changed on disk: then the command says why and leaves the app open.

**Not supported:** other apps alongside the running one, `jdwp` (use `--debug`), and
interactive shell v2 or separate stderr.

## In Android Studio's Device Manager

```bash
apksim avd install app.apk        # the AVD apksim_phone; --name, --device, --config SAVED to choose
apksim avd list                   # apksim's AVDs, their apps, whether they run
apksim avd status                 # what would stop one from starting
apksim avd uninstall apksim_phone
```

`apksim avd install` adds an AVD that Android Studio's Device Manager lists beside the emulator's (refresh the list,
or restart Studio, if it does not show). Its **Start** runs apksim with that APK, as `--adb emulator` (above): the
app opens in apksim's own window, Studio sees `emulator-N` boot and marks the device running, and Logcat, Run of
that APK and the rest of the adb device work as usual. **Stop** ends the instance (through the console's `kill`, or
by ending its process). One AVD runs one app: install another, with `--name`, for another app or device.

Run one `apksim avd install` (including repairs) or `apksim avd uninstall` at a time per AVD home, even
for different names. If the home is busy, retry when the other command finishes. Studio's own edits
do not take this lock.

The AVD is two entries in `~/.android/avd` (or `$ANDROID_AVD_HOME`): `NAME.ini` and the folder `NAME.avd`, whose
`user-settings.ini` tells Studio to start a small script in that folder in place of the emulator. Nothing in the
Android SDK, in Studio or in Studio's settings changes, and the other AVDs still run the emulator. `apksim avd
uninstall NAME` (or Delete in the Device Manager) removes both entries. Studio still needs the SDK's Android
Emulator package (35.6.11 or later) to start any AVD; `install` warns when it is missing or older.

**Interrupted installs.** You can retry a new `apksim avd install` without requesting a wipe. If an older
installer was interrupted and you retried with that older version, **back up the app's data before Start**.
If `NAME.avd/apksim-app-data` is missing, a repair restores it only when both `NAME.ini` and
`NAME.avd/config.ini` are absent. If either exists, apksim cannot tell the interruption from Studio's
Wipe Data request. The next Start can erase the app's shared data even after an upgrade and repair.

What does not work, or works differently:

- **Running Devices:** the device is not shown in Studio's Running Devices window, which needs the emulator's own
  gRPC service; use apksim's own window.
- **Run with another build:** the running device takes the new build, but the next Start opens the APK the AVD was set
  up with. To change that one, run `apksim avd install --name NAME new.apk`. Debug (jdwp) and Apply Changes are not supported
  (see above; use `--debug`).
- **Wipe Data** erases the app's data at the next Start, as `apksim --fresh app.apk` does. Two AVDs of the same app
  share its data. Repairing the AVD preserves a pending Wipe Data request. **Cold Boot and snapshots** have
  no effect on the app's data.
- **The API level** is always 37, whatever Studio shows; network speed and latency settings are ignored, and so is a
  console port: the first free pair is taken.
- **Other tools** see the AVD too (`emulator -list-avds`, Flutter): the emulator itself cannot start it.
- **Edit in the Device Manager** may drop the setting that runs apksim. `apksim avd status` says so, and `apksim avd
  install` again repairs it. `install` again also takes a moved APK or launcher.

**If uninstall fails.** `apksim avd uninstall` removes the registration, then moves the AVD folder aside
before deleting its contents. If the move fails, the error tells you whether uninstall removed `NAME.ini`
and where the folder remains. Without the registration, retrying by name looks only for the default
`NAME.avd`. If the folder is elsewhere, recover it manually at the reported path. Retrying could remove
a different AVD at the default location.

If the AVD folder is a symlink, uninstall refuses to follow it. Verify that `NAME.ini` belongs to the
AVD you want to unregister, then remove only that file by hand. Leave the link and its target intact.

If cleanup fails after a successful move, the error names the private folder left behind. Do not move
those files back into place. A partially deleted AVD can look like a Wipe Data request at the next Start.

Checked with Android Studio 2026.2.2: Start and Stop clicked in its Device Manager, and Studio's own classes run
against the AVD (`scripts/avd-check.py`).

## ARTEMIS accessibility helper

With the default runtime, start the APK with `--headless --adb auto` and connect adb to the printed port.
Point the [ARTEMIS](https://github.com/google/artemis) helper backend at that serial. Its installer can send
the helper APK and enable its entry in secure settings. apksim reads its manifest and serves the v2 HTTP calls
directly over `adb forward tcp:0 tcp:18888`. It runs no code from the helper APK and opens no extra listener.

Dumps describe only the active accessibility window. When Home or Lock hides the app, snapshots return
that screen's XML with `has_screenshot: false` and omit the image. Send the request header and body within
ten seconds of opening the forward stream.

Only `/ping` works without the session token. The helper supports XML and JSON dumps, a combined XML and
JPEG snapshot, taps, double taps, long presses, swipes, typing and clearing the focused editor, setting the
clipboard, Back and Home. Appending to password fields and opening Recents, notifications or quick settings
return failure. The phone has no system UI for those panels. Reinstalling or removing the helper invalidates
the token. The adb device itself still trusts every connected adb client.

Helper edits wait for earlier adb input. If another window has keyboard focus, the helper leaves the
editor underneath unchanged and reports failure.

The flight recorder logs a successful helper clear as `clear-text`. Helper typing uses accessibility
and produces no keystrokes to replay. Password replacements use the same request redaction as autofill
when the recorder saves a HAR.

## Maestro

Use `apksim maestro` for flows that stop the app, launch it cold or clear its data. Put `adb` and the Maestro CLI
on PATH. This integration was tested on macOS and in the Linux image (arm64) with Maestro 2.2.0. It depends on that
version's Android driver. Its typing (`inputText`, `eraseText`, `pressKey`), `stopApp`, `openLink` and `clearState` were also
run with Maestro 2.13.0 and 2.14.0 on macOS; other versions have not been tried, and one whose driver starts its server
in another way is refused with "Unsupported Maestro driver". Install grpcio in a virtual environment, then
run the flow with the APK it targets. In a container, use [an image built on
apksim's](linux-docker.md#maestro-in-docker).

```bash
python3 -m venv .venv
source .venv/bin/activate
python3 -m pip install grpcio
apksim maestro app.apk flow.yaml
```

The runner takes `maestro-client.jar` from the Maestro on PATH, else from `~/.maestro/lib`. For another installation
pass `--client PATH` before the APK. It runs `maestro test` headless on a temporary device with its own app data.
Each invocation starts a new device and discards it on exit. One invocation can take a flow directory. Use the default local adb server.
The translated classes of the APK are the one thing kept between invocations: a folder per APK, `cache/maestro-classes/<SHA-256 of the APK>/classes`
under apksim's state folder (`work/` in a source checkout, `~/Library/Application Support/apksim` on a Mac, `$XDG_STATE_HOME/apksim` or
`~/.local/state/apksim` on Linux, or `APKSIM_HOME`), so the next run translates nothing it already has. To delete them, remove
`cache/maestro-classes` in that folder, or one APK's folder in it; nothing else is kept. A folder whose APK has not run for 14 days is
removed at the next run, and when all the folders together pass 2 GB, the least recently run go first. A folder a run is in is never
removed. The classes need no AOT cache: an `app.aot` that fits the build adds only the startup cache. A folder of split APKs, or a state
folder that cannot be written, keeps nothing: the run translates its classes as before.
The temporary adb and driver listeners are unauthenticated on loopback. Run on a trusted host.
The runner replays Maestro's runtime permission commands after restart. Grants made only through an app
dialog do not carry over.

`cmd connectivity airplane-mode enable|disable` turns airplane mode on and off: enable
takes the network offline, and disable ends airplane mode and gives back the conditions it replaced (the launch's
`--network`). Only airplane mode ends; with it not on, disable changes nothing.

- `stopApp` ends the app JVM. A subsequent `launchApp` runs a new process with the same files and databases.
- `launchApp` leaves one launcher activity, whose `getIntent()` has the `arguments`, so `back` leaves the app. With
  `stopApp: false` a running app comes to the front on the screen it was on. As on a device, new arguments then reach
  it in `onNewIntent` only if the launcher activity is `singleTask` or `singleInstance` (which also closes the screens
  over it), or `singleTop` and on top. In other cases they are lost. If a link started the app, a new launcher activity
  opens over the link's.
- `openLink` after `stopApp` also starts a new process. The link's activity is the first one, `getIntent()` has the
  link, and `back` leaves the app. A link that no activity of the app takes fails the flow and leaves the app stopped.
- After `stopApp` the screen is empty, as if the launcher had no icons: `pressKey: Home`, `back` and
  `assertNotVisible` work there, and tapping the app's icon does not. The same holds once the app's last activity has
  finished, but a process that `launchApp` or `openLink` started stays until the next stop, as on a device. After a
  crash, or when the app ends its own process with `System.exit`, these steps fail until the next `launchApp` or
  `openLink`. An app that [restarts its own process](restart.md) (an alarm for its launcher activity, or a start of it, then
  an exit) is started again at its launcher activity, without the flow's launch arguments, as a device does. A read
  (`assertVisible`, a screenshot) that finds the process gone in the restart is asked once of the new one; a tap, text input or
  other input whose call is lost fails, as whether it was done is not known. Up to three restarts within 60 s are started again; a fourth is a loop: the run says so and
  the app stays stopped until the next `launchApp` or `openLink`. `stopApp` and `clearState` start the count again.
- With `--engine art`, the same control connection survives an app restart. If the app exits inside
  a tap or another dispatched input, the runner knows that the input reached the app and continues
  without sending it again. It retries an interrupted read once. The soft keyboard stays enabled.
- With the default engine, system properties last for the whole run. A value set with `adb shell setprop` is there at the next `launchApp`, after
  `stopApp` and `clearState` too. To set one before the app first starts, put `--prop` before the APK, once for each:
  `apksim maestro --prop debug.myapp.api=http://127.0.0.1:8080/ app.apk flow.yaml`. One saved with `apksim config` works as well. Use the `adb -s localhost:PORT` command printed at startup to reach the same device throughout the flow. While the
  app is stopped, a plain `setprop NAME VALUE` works, but not for a `ro.` name.
- `clearState` or `launchApp` with `clearState: true` also clears the package's private data and its external
  data and media folders. Shared files and `settings put` values survive within the run. Unlike on a device, night mode, the font and
  animation scale, `wm size`, Wi-Fi, mobile data, airplane mode and Bluetooth go back to the launch options at each new process.
- `setAirplaneMode` turns the network off or on as `network offline` does; turning it off gives back the network conditions it replaced.
- `hideKeyboard` closes the on-screen keyboard: the runner starts the app with a soft keyboard, so Back closes it and does not leave the screen.
- A file picker that a flow opens shows the matching photos and files from the device's Pictures, DCIM or Download folders, newest first. A flow taps one to pick it, or presses Back to cancel.
- An app's own locale (set through LocaleManager) is cleared with the rest of its data by `clearState`.
- The runner supports one app. It starts the app's process once to set up the driver, with nothing on screen until the flow needs it: `launchApp` or `openLink` then opens the first screen, and a flow that begins with a command that looks at or touches the screen gets the app's launcher screen. A restart also starts a new copy of
  the driver, which can take several seconds. `setLocation` does not work. Run one `apksim maestro` at a time: Maestro
  uses a fixed port. If Maestro says that the device "is not connected", look for an `offline` entry in `adb devices`
  and `adb disconnect` it. Cross-app flows and parallel shards are outside this mode.

For a running instance with `--adb 5600`, use `adb connect localhost:5600` and
`maestro --device localhost:5600 test flow.yaml`. This simpler mode supports taps and visibility assertions.
It shares the app's process, so it cannot cold-start the app or clear live data. A successful `launchApp` in
that mode can leave the existing process running.
