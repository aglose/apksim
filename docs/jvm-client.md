# Start and drive an app from JVM code

`apksim-launcher.jar` lets a JVM program start an APK, drive it and end it: a test harness, a Gradle plugin, an IDE.
It has no dependencies and runs on Java 17 or later. It starts the `apksim` launcher you point it at as a separate
process, so your program shares no class path with the app or with apksim's runtime.

## Get the jar

Starting with 0.112.0, each [release](https://github.com/aglose/apksim/releases) includes `apksim-launcher.jar` and its
checksum in `SHA256SUMS`. For 0.111.0 and older, build the jar from source (below).

```bash
V=0.112.0   # Match the version printed by `apksim --version`.
URL=https://github.com/aglose/apksim/releases/download/v$V
curl -fLO "$URL/apksim-launcher.jar" && curl -fLO "$URL/SHA256SUMS"
grep ' apksim-launcher.jar$' SHA256SUMS | shasum -a 256 -c -   # sha256sum -c - on Linux
```

Take the jar of the release you launch. Its file name has no version, so keep the version in your own path or build script.

Or build it from a checkout: `scripts/build-client.sh` writes `work/dist/apksim-launcher.jar`. It needs a JDK 24 on a Mac, and
the one in `JAVA_HOME` (17 or later) on Linux.

The jar is not published to a Maven repository yet, and its API can still change.

## Use it

```java
import dev.apksim.client.*;

try (ApksimInstance app = ApksimLaunch.of(Path.of("/opt/apksim/apksim"), Path.of("app.apk"))
    .options("--headless", "--device", "tablet")
    .output(System.err::println)
    .start()) {                              // returns once the app answers
  app.run("tap-text Continue");            // throws if nothing shows it
  app.run("settle");
  Files.write(Path.of("home.png"), app.screenshot());
}                                            // quit, or killed after 10 s
```

- **Options** are the launcher's own (`apksim --help`), passed as they are. The client adds `--control auto` and
  `--control-token-file`: each instance takes a free port, so any number run at once, and only the client can drive it.
- **Commands** are the control channel's ([Automation](https://apksim.dev/latest/automation/)). `run` takes one line and returns the one-line answer,
  or throws `ApksimCommandException` with that answer when the command failed: nothing shows the text, no activity takes the link, a wrong argument.
  Its message has the command's name and that answer, which may repeat a wrong argument, but adds no arguments itself. A tap or a key has succeeded once it is queued. `command` returns
  any answer as it is, `error: ...` included. Commands from several threads take turns. The ones that turn the connection into a feed
  (`stream`, which is `frames()`, `audiowatch`, which is `audio()`, `netwatch`, `logwatch` and the like) are refused.
- **The device.** `info()` says what the app runs on and shows now: the display's size in pixels, density, rotation, shape and theme, the API level,
  the app's package and the activity on top.
- **The device's shell.** `shell("am", "start", "-W", "-n", "com.example/.DetailActivity", "--es", "id", "7")` runs a command as `adb shell` does, with no
  adb: `am`, `pm`, `settings`, `input`, `dumpsys` ([adb device](https://apksim.dev/latest/adb-device/) has the list). Each argument arrives as it is, spaces and quotes too. A command that fails is a status, not an exception.
  The result has the output as bytes, `text()` as text, and `truncated()` when the command printed more than the 256 KB that arrive.
- **The app's log.** `ApksimLaunch.log(line -> ...)` gets each line of the app's log, with its level, time, thread, tag and message, as
  `adb logcat` would show it. `output` gets what the launcher and the app print, which is mostly the launcher's own. A crash's stack trace has arrived when `onExit()`
  completes. It starts as soon as the control port is open, a moment before the app; on a slow computer the first lines can be missing. A restarted app's log follows.
  The app does not wait for a slow reader: some 20,000 lines behind, the oldest are gone, and a warning tagged `apksim` says how many. Without `log` the app keeps no log for the client.
- **The end.** `onExit()` completes with the launcher's status and its reason, such as `exit 10` for a crash or
  `exit 124` for `--timeout` ([exit statuses](exit-statuses.md)). A command in flight at that moment, or sent later, fails and says the same. A launch
  that ends before it is ready fails with the reason and the last lines it printed. End the app with
  `close()`, not `command("quit")`: the app is gone before it can answer that, so the call fails with `exit 0: quit command`.
- **A hung app.** `close()` from another thread ends the app within a few seconds while a command is waiting: a watchdog can
  use it. A program that ends without `close()` takes its app with it, unless the program itself is killed.
- **Live frames.** `frames()` is the screen as it changes, as JPEGs, and `rawFrames()` as raw pixels in shared memory; see below.
- **Sound.** `audio()` is what the app plays, as samples; see below.
- **Sandboxes.** `processBuilder` gets the command line and the one folder the client shares with the instance (its token
  and screenshots), and returns the process to start: wrap the command in `bwrap`, or set a working folder or environment.
- **Warm launches** work as from a shell: on Linux set `APKSIM_STANDBY=1` in that process's environment.

## Several apps on one device

```java
try (ApksimInstance device = ApksimLaunch.of(launcher, Path.of("shop.apk"))
    .beside(Path.of("wallet.apk"))
    .apps(apps -> System.err.println(apps))  // at each change
    .start()) {                              // returns once shop answers
  device.run("tap-text Pay");                // shop starts an activity of wallet's
  device.run("tap-text Confirm");            // wallet is in front now
  device.run("app wallet back");             // an app by its name, in front or not
}
```

`beside` starts [`apksim os --headless`](multi-app.md#without-a-window), on a Mac or Linux: the apps reach each other as on a device, each in an instance of its own.
The launch's own app is opened; another starts when it is opened or an app needs it.

- Commands, `info`, `shell` and screenshots are the app's in front, and fail while the home screen is there. So are the frames of
  `frames()` and `rawFrames()`, which go on over the change from one app to another, over the home screen (the last frame stays) and
  over an app that restarts itself.
- `open NAME`, `close NAME`, `home` and `back` are the device's. An app's own `open URI` is `app NAME open URI`.
- `apps()` has each app's name (its APK's file name without `.apk`), whether it runs, and which one is in front.
- The options are every app's. The log is all of them together. An app that ends leaves the device running: `apps` tells it, and `onExit()`
  is the device's own end.

## Live frames

`screenshot()` is for one picture. To show an app as it runs, open a frame stream:

```java
try (ApksimFrames frames = app.frames()) {
  while (showing) {
    ApksimFrame frame = frames.next(Duration.ofSeconds(1));   // null: nothing changed in that second
    if (frame != null) show(ImageIO.read(new ByteArrayInputStream(frame.jpeg())));
  }
}
```

- The current screen comes first, then a frame each time the app draws something new. A still screen sends nothing.
- `next` returns the newest frame. A viewer slower than the app misses frames and never shows an old one;
  `frame.number()` tells how many it missed.
- The frame is a JPEG, not decoded, so a server can pass it to a browser as it is. `presented()` is when the app
  presented it, or when an unchanged screen was sent again.
- `viewport(width, height)` says how large you show it. At about half the display's size or less the frames are made
  smaller before they are encoded. Give touches in the display's pixels, `deviceWidth()` by `deviceHeight()`.
- `frames(quality, true)` draws the status and navigation bars too, as apksim's window does.
- Commands go on beside a stream, and any number of streams may be open. The app encodes each frame once for all of them,
  so quality, bars and size are shared: the last quality asked for, bars if any stream wants them, the largest size. Close one that nobody looks at: the app encodes
  frames for as long as one is open. With none open it does no work for them, and keeps no memory or thread.
- For a window on the same computer, `rawFrames()` shares the pixels themselves: 120 fps where decoding the JPEGs gave 30
  ([Shared frames](shared-frames.md)).
- When the app ends, `next` fails and says how it ended. It also fails when the app restarts its own process: open
  another stream then, trying again until the new process listens. `next` may take 5 seconds to say so, and each try
  before the new process listens half a second.
- While the app is in the background a stream shows the home or lock screen. `screenshot()` does not: it answers with the app's last
  picture at first, and after a few seconds with a black one, as the app draws nothing there.
- Use the client and the launcher of the same apksim release: a frame's format has no version of its own.

## Sound

`audio()` gives what the app's AudioTracks, MediaPlayers and SoundPools play, while they play it:

```java
try (ApksimAudio audio = app.audio()) {
  while (listening) {
    ApksimSound sound = audio.next(Duration.ofSeconds(1));   // null: the app was silent for that second
    if (sound != null) play(sound.pcm(), sound.rate(), sound.channels());
  }
}
```

- A piece is at most 20 ms of one track, as 16-bit little-endian samples. `presented()` is when it is due to play.
- Tracks that sound together arrive as pieces of each, told apart by `track()`, each at its own rate. The client does not mix them,
  and nothing says that a track is done with: do not keep an output open for each number for good.
- `next` returns the pieces in order. One stream keeps 4 MB for a slow caller (20 s of stereo at 48 kHz), then drops the oldest; `number()` tells how many.
- Launch with `--audio mute` to receive sound without playing it on the computer. ART also keeps headless runs silent. With `--audio off` nothing arrives.
- With no stream open the mixer makes no copy for listeners. A stream ends as one of frames does.
- The client receives decoded PCM only, and nothing of a file whose format apksim does not decode (AMR, MIDI). It has no call for the microphone or the cameras: a program sends those over a control connection of its own (`micwatch` and `camerawatch`, docs/internals/media.md).

[`client/examples/LiveView.java`](https://github.com/aglose/apksim/blob/main/client/examples/LiveView.java) is a whole viewer in one file: the app in a Swing window, with
the mouse and the keyboard. From a checkout, with the jar's path (`work/dist/apksim-launcher.jar` if you built it):

```bash
java -cp apksim-launcher.jar client/examples/LiveView.java ./apksim app.apk --device tablet
```

`scripts/client-check.sh [LAUNCHER [APK]]` compiles a program against the jar alone and runs it against a real launcher
(`--image IMAGE`: the Linux image's). `--jar JAR LAUNCHER APK` does a short version with a release's jar and builds nothing
from `client/`.
