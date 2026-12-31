# Exit statuses, `--timeout` and the ANR watchdog

`apksim` ends with one `[apksim] exit N: REASON` line on stderr and the status `N`, for every way an instance can end,
so a script or a CI job can tell a finished run from a crashed one from a hung one.

| Status | Meaning | Where it comes from |
|---|---|---|
| 0 | The run finished: the last activity finished, the window closed, `quit`, `--exit-after-first-frame`, or the app called `System.exit(0)` | `[apksim] exit 0: ...` names which |
| 1 | The main loop ended with an error (an exception outside the app's code, printed above the line) | |
| 2 | A bad command line, a bad `--sysfs` or `--health` value, an APK that cannot be read, or a replay that could not start | the launcher or `Main`, before the app runs |
| 10 | The app crashed: an uncaught exception, `FATAL EXCEPTION` above the line, as on a device. When it names a library that did not load earlier, or one the APK has for another CPU only, the line ends with why | `Crashes` |
| **11** | **The main thread stopped answering** (`--anr-timeout`, below) | the watchdog; every thread's stack is under the line |
| **124** | **The run lasted longer than `--timeout SEC`** (the status `timeout(1)` gives) | the watchdog; the main thread's stack is under the line |
| 130 | The launcher's client went away: Ctrl-C, its terminal closed, or it was killed | a warm launch's client |
| 134 | A native crash (a JVM fatal error or a library's abort): `[apksim] exit 134: native crash: SIGNAL in LIBRARY+OFFSET`, or `native crash: stack overflow (SIGNAL) in ...` when native code ran out of stack | `--crash-summary`, from the JVM's crash handler |
| 137 | The app killed its own process (`Process.killProcess(myPid())`), as a device does | `Exits` |
| other | The app's own `System.exit(N)` or `Runtime.halt(N)`, with `N` as the app gave it; a test run's (`--instrument`) status is its result | the line says `the app called System.exit(N) on thread ...`, or `native code ended the process` for a Go library's own exit |

`apksim --train` runs no app of yours and has statuses of its own: 1 when it built no startup cache, 3 when it built the
one every app uses but not the one of the app it trained on (`APKSIM_APK_AOT=0` leaves that one out).

A status over 128 is also what a shell reports for a process a signal killed (`kill -9`: 137, SIGTERM: 143); apksim
does not rewrite those.

For a native crash, save the launcher's stderr before launching again. The next launch can remove the JVM's full
report. The exit line identifies the failing instruction. The `siginfo:` line, when present, gives the signal code
and fault address (`si_addr`). If that address belongs to a loaded APK library, the launcher adds its library and
offset. The instruction and the data it accessed can be in different libraries. On macOS a native stack protector
abort also names the library and offset of the call to `__stack_chk_fail` when available.

A crash in an APK library also prints the last functions native code called that apksim does not implement, and the
library's other missing imports. `SIGSYS` on a Mac means the library made a Linux system call itself in a way
apksim does not rewrite when it loads the library (Go's are rewritten): the line names the library.

After the exit line of any run, `[apksim] known gaps in this run: ...` lists what the app met that apksim lacks: the
manifest declarations it ignores, and WebView pages, SMS or recordings the app asked for
([Limitations](https://apksim.dev/latest/limitations/#what-apksim-says-about-it)).

When an app ends for a reason that is likely apksim's (a missing class or method, or, before the first frame, a native crash
after a missing function), one more line suggests another engine: `--engine art`, or Google's simulator, `--engine droidsim`, for a native library
([crash reports](crash-reports.md)). A run with `--engine droidsim`
ends with droidsim's statuses, not these ([droidsim as the engine](droidsim-engine.md)).

## `--timeout SEC`

Ends the run with status 124 after `SEC` seconds, counted from the start of the launch (a warm launch: from the
hand-off), whatever the app is doing. The line under `[apksim] exit 124: --timeout SEC reached` is the main thread's
stack once Host's loop has started (a limit that ends the run earlier, during translation or a download, has only the line),
which says what the app was doing. An app that restarts its own process starts a new clock. Nothing waits for the app: `Thread.sleep` or a lock cannot be asked to stop.

```bash
apksim --headless --timeout 120 --control 7400 app.apk     # a CI step cannot hang for more than two minutes
```

## `--anr-timeout N` (default 5, 0 off)

A device shows "Application Not Responding" when an app blocks its main thread; here a main thread that has not
finished a turn of Host's loop for `N` seconds ends the run with status 11. The line is
`[apksim] exit 11: the main thread did not answer for 5006 ms (--anr-timeout 5)`, followed by every thread's name,
state and stack, the main thread first.

- A quiet app never trips it: a thread waiting for the next message, frame or input is answering. Nor does what Host
  does on the main thread itself (`settle`, `wait-tree` and `wait until` run between turns; `shot`, `wshot`, `record`, `rec`,
  `memory`, `selftest`, `diff` and `debug` are not counted against the app).
- Through the turn that draws the first frame the limit is at least 30 s: a cold launch of a large app translates its classes on that
  thread.
- Serve and beam sessions run with the default; a session cannot change it.
- Off with `--debug PORT`, or `--jvm` with a `jdwp` agent: a breakpoint is not an ANR.
- Test runs (`--instrument`) have their own timeouts (`instrument.py --timeout`) and no watchdog.

The test app's `apksim://anr?kind=sleep|spin&ms=N` blocks the main thread 600 ms after it opens;
`scripts/check-exit-statuses.sh` checks both options, a stall below the limit, an idle app, `--anr-timeout 0` and a
debugger.
