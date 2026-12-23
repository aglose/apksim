# Start and drive an app from JVM code

`apksim-launcher.jar` lets a JVM program start an APK, drive it and end it: a test harness, a Gradle plugin, an IDE.
It has no dependencies and runs on Java 17 or later. It starts the `apksim` launcher you point it at as a separate
process, so your program shares no class path with the app or with apksim's runtime.

Build it with `scripts/build-client.sh`, which writes `work/dist/apksim-launcher.jar`. It is not published to a Maven
repository yet, and its API can still change.

```java
import dev.apksim.client.*;

try (ApksimInstance app = ApksimLaunch.of(Path.of("/opt/apksim/apksim"), Path.of("app.apk"))
    .options("--headless", "--device", "tablet")
    .output(System.err::println)
    .start()) {                              // returns once the app answers
  app.command("tap-text Continue");
  app.command("settle");
  Files.write(Path.of("home.png"), app.screenshot());
}                                            // quit, or killed after 10 s
```

- **Options** are the launcher's own (`apksim --help`), passed as they are. The client adds `--control auto` and
  `--control-token-file`: each instance takes a free port, so any number run at once, and only the client can drive it.
- **Commands** are the control channel's ([Automation](https://apksim.dev/latest/automation/)). `command` takes one line and returns the one-line answer
  as it is, `error: ...` included. Commands from several threads take turns. The ones that turn the connection into a feed
  (`stream`, `netwatch`, `hostwatch` and the like) are refused.
- **The end.** `onExit()` completes with the launcher's status and its reason, such as `exit 10` for a crash or
  `exit 124` for `--timeout` ([exit statuses](exit-statuses.md)). A command in flight at that moment, or sent later, fails and says the same. A launch
  that ends before it is ready fails with the reason and the last lines it printed.
- **A hung app.** `close()` from another thread ends the app within a few seconds while a command is waiting: a watchdog can
  use it. A program that ends without `close()` takes its app with it, unless the program itself is killed.
- **Sandboxes.** `processBuilder` gets the command line and the one folder the client shares with the instance (its token
  and screenshots), and returns the process to start: wrap the command in `bwrap`, or set a working folder or environment.
- **Warm launches** work as from a shell: on Linux set `APKSIM_STANDBY=1` in that process's environment.

`scripts/client-check.sh [LAUNCHER [APK]]` compiles a program against the jar alone and runs it against a real launcher
(`--image IMAGE`: the Linux image's).
