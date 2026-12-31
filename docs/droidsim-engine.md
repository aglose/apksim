# Running an app with Google's droidsim (`--engine droidsim`)

`apksim --engine droidsim app.apk` runs the app in **droidsim**, the Android simulator in Google's Android CLI, instead of
in apksim, with the same options and control commands where droidsim has an equivalent. It is a backup for an app apksim
cannot start: the same command and the same script try it in the other simulator.

```bash
apksim --engine droidsim app.apk
apksim --engine droidsim --headless --control 7400 app.apk
```

## Whose program it is

- droidsim is **Google's**, not part of apksim. apksim is not affiliated with Google, and contains, ships, downloads and
  changes nothing of it: it starts the `android` command **you** installed, as you would by hand. [apksim vs. Google's
  droidsim](https://apksim.dev/latest/apksim-vs-droidsim/) compares the two.
- It is a **preview**, behind an environment variable (`ANDROID_CLI_APKSIM=1 android apksim`). Google may change or remove it, and
  then this option stops working until apksim follows. Written for droidsim 0.1.0 in Android CLI 1.1.17205650.
- Google's terms apply to it, and the CLI decides itself when it updates and what it reports to Google.

## Setting it up

1. Install the [Android CLI](https://developer.android.com/tools/agents/android-cli) yourself and read its terms. apksim
   looks for `android` on `PATH`, then in `~/.local/bin`.
2. Run `ANDROID_CLI_APKSIM=1 android apksim -- version` once. It shows the terms and downloads droidsim (about 277 MB).

apksim never does either for you. Without the CLI, or before its first run, `--engine droidsim` stops with status 2 and
says what is missing. When the CLI has updated itself and needs a new droidsim, apksim asks before a launch that would
download it (`[y/N]`), and refuses where nobody can answer: with `--headless`, or without a terminal.

droidsim runs on Apple Silicon Macs and x86-64 Linux. apksim's Linux image does not contain the CLI: there the option says so and
stops.

## Options

| Option | With droidsim |
|---|---|
| `--headless` | The same |
| `--activity NAME` | The same: `PKG/.Act`, `.Act`, a full class name, or a simple name only one activity has |
| `--device NAME` | droidsim's profile of that kind: `phone`, `phone-small`, `foldable`, `tablet`, `tv`, `watch` (or `wear`), `auto`. Sizes and densities are droidsim's, so coordinates differ from apksim's |
| `--control PORT\|auto`, `--control-token-file FILE` | The same channel, with the commands below. `scripts/ctl.py` finds the instance too |
| `--fresh` | Erases what this app kept under this option, and nothing of your other droidsim runs |
| `--timeout SEC`, `--anr-timeout N` | droidsim's own |
| `--debug PORT` | Waits for a Java debugger on the port |

A default device profile (`~/.config/apksim/device.json`) is left out, and the launch says so.

Every other option stops the launch with status 2 and its name: a run that silently ignored `--no-network` would not be
the run you asked for. `apksim serve`, `beam`, `mcp`, `os` and `--instrument` test runs do not take the engine. It is not
allowed among the defaults every launch starts from; a named set can have it (`apksim config set droid --engine droidsim`, then
`apksim --no-defaults --config droid app.apk`). `--engine apksim` is the default and changes nothing.

**apksim's sandbox, network tap, recordings and privacy options do not apply.** droidsim runs the app its own way, with
the access to your Mac and your network that it gives. The app's data is droidsim's too, in an instance named
`apksim-PACKAGE` under `~/.apksim/run` (droidsim's folder, despite its name): signed-in state does not move between the
two engines.

## Control commands

Each takes the Android CLI about 0.4 s, where apksim answers in milliseconds.

| Command | Notes |
|---|---|
| `ping`, `back`, `quit` | `quit` ends droidsim |
| `tap X Y`, `swipe X1 Y1 X2 Y2 [MS]` | Device pixels |
| `type TEXT`, `key NAME [COUNT] [ctrl\|shift\|alt\|meta]` | Key names are droidsim's |
| `shot FILE.png` | The app's screen; no `--` options |
| `nodes [all]` | Bounds, text, description, id and role in apksim's format, from droidsim's view dump. It has no hints, no actions and does not mark password fields, so **what is typed in one may be in the answer** |
| `rotate [left\|right\|portrait\|landscape]` | |
| `size [WxH]` | In dp |
| `appearance dark\|light\|toggle` | |
| `location [LAT LNG\|none]` | No routes |
| `sensor [list\|accel X Y Z\|gyro X Y Z\|light LUX]` | |
| `logcat on\|off` | droidsim's log and the app's on stderr; off at the start, except for a crash |

Any other command is answered `not supported by the droidsim engine`. An error of droidsim's comes back as `error: ` and
what it said. `checked COMMAND` puts `ok` or `failed` in front of the answer, as in apksim.

## Exit statuses

They are droidsim's: 0 finished or told to quit, 1 the app crashed, 2 it could not start, 3 the main thread stopped answering, 124
`--timeout`. The last line names the one that came (`[apksim] exit 1: droidsim: the app crashed`). apksim's own are
different ([exit statuses](exit-statuses.md)): a script that reads 10 for a crash has to read 1 here.

## When apksim suggests it

When an app ends before its first frame because a native library did not load, or crashed after it called a function apksim does
not have, apksim adds one line. It does so for a missing class or method too where the [ART engine](art.md), which it suggests
first, is not there ([crash reports](crash-reports.md)):

```
[apksim] another engine may run this app: apksim --engine droidsim APP.apk (Google's Android CLI, which you install; docs/droidsim-engine.md)
```

It is only a suggestion, also printed in the x86-64 Linux image, which has no Android CLI: follow it on a computer that does. apksim never starts the other engine by itself, and says nothing for an exception the app threw
or a crash after the first frame. An app that ends because this Mac has no OpenGL ES library is told to run `apksim gles install` instead, and one whose APK has its libraries for another CPU only is told to use a build for this one. [`apksim compat`](https://apksim.dev/latest/limitations/) tells what an APK uses that apksim lacks,
and an [issue](https://github.com/aglose/apksim/issues) about the app is welcome either way.

## Checked by

`scripts/droidsim-engine-check.py --offline` (CI, with a stand-in for the CLI), and the same script without `--offline` on
a computer whose owner has the CLI and droidsim already. CI does not run droidsim.
