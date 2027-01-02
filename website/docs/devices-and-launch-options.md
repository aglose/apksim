---
description: "Device profiles for phones, foldables, tablets, TV, Wear OS and Android Automotive, and the launch options for display, locale, network, testing and recording."
title: "Android device profiles and launch options"
---

# Devices and launch options

## Devices

| `--device` | Display (dp) | Notes |
|---|---|---|
| `phone` (default) | 411 × 891 | System bars and gesture navigation |
| `foldable` | 841 × 701 | System bars and gesture navigation |
| `pixel-10-pro-fold` | 852 × 883 open, 443 × 970 closed | A folding phone at 390 dpi, with an inner and a cover display (below) |
| `galaxy-s25`, `galaxy-s25-plus`, `galaxy-s25-ultra` | 384 × 832 | 1080 × 2340 px at 450 dpi, the resolution Samsung ships them at |
| `galaxy-a56` | 411 × 891 | 1080 × 2340 px at 420 dpi |
| `galaxy-z-fold7` | 750 × 832 open, 411 × 960 closed | Samsung's book fold (below) |
| `galaxy-z-flip7` | 411 × 960 open, 361 × 399 closed | Samsung's clamshell: the fold runs across the screen, and the cover display is the 4.1" FlexWindow |
| `galaxy-z-trifold` | 1080 × 792 open, 411 × 960 closed | Samsung's tri-fold: two folds, at a third and two thirds of the inner display |
| `tablet` | 1280 × 800 | 2560 × 1600 px, the Nexus 10 profile |
| `desktop` | 1440 × 900 | No system bars |
| `tv` | 960 × 540 | 1080p; television UI mode, D-pad, no touchscreen. The app's `LEANBACK_LAUNCHER` activity starts, or its `LAUNCHER` one if it has none |
| `watch` (also `wear`), `watch-small`, `watch-large` | 227 × 227, 192 × 192, 240 × 240 | Wear OS: a round screen, watch UI mode, no system bars (below) |
| `auto` | 1920 × 1080 at 160 dpi | Android Automotive's landscape head unit: car UI mode, the `android.hardware.type.automotive` feature, no phone system bars. An app of the Car App Library shows its screens with [`car show`](automation.md). There are no car services (`CarService`, vehicle properties), so an app that needs them runs but gets none |
| `xr` | 1024 × 640 at 320 dpi | An Android XR headset's Home Space. Apps built with Jetpack XR can go to Full Space, where their panels stand in a room; the [`xr` command](automation.md) turns the view, moves the head and the panels. No 3D models or environments, hands or eyes |
| `glasses` | 450 × 394 at 160 dpi | The screen of AI glasses alone, for a Jetpack Compose Glimmer screen: no touchscreen, a D-pad and a touchpad (the [`glasses` command](automation.md)). It launches dark, unless `--appearance light`; switching a running app to it keeps the appearance it has. `--glasses` instead connects glasses to a phone, for an app of Jetpack Projected |
| `WxH[@density]` | custom | For example `1024x768@1.5` |

**Folding phones** (`pixel-10-pro-fold`, `galaxy-z-fold7`, `galaxy-z-flip7`, `galaxy-z-trifold`):

- **Displays:** each has an inner display and a cover display, at the panels' published pixels. The Pixel's inner
    display is 2076 × 2152 px with a fold down its middle, its cover display 1079 × 2364 px. The Z Fold7 folds as a
    book too (1968 × 2184 inside, 1078 × 2520 cover). The Z Flip7 folds top to bottom (1078 × 2520 inside, a 947 ×
    1047 FlexWindow). The Z TriFold's 10" inner display (2160 × 1584, wider than tall) has two folds and a tablet's
    320 dpi; its cover display is a phone's. The densities are assumed, not measured on the devices.
- **Folding:** `--fold open|half|closed` at launch; `fold open|half|closed|toggle|angle DEGREES` or Device > Fold /
    Unfold while it runs. The app gets the display change as on a device.
- **What the app sees:** Jetpack WindowManager (`WindowInfoTracker`, Compose's adaptive posture) reports the folds,
    flat or half-opened, through a stand-in `androidx.window.extensions` library: one vertical fold on a book, one
    horizontal fold on a clamshell, two on the tri-fold. Half-open and rotated is tabletop (on the Flip, half-open
    upright is). A hinge-angle sensor (`TYPE_HINGE_ANGLE`) reports the angle.
- **Skins:** `--skin NAME` with the device's name (built in) draws the device around the screen, open and closed.
- **The fold animation:** the Mac window plays each fold the way the device moves. A book's left half swings over
    onto the right one, with the cover display on its back. The Flip's bottom half folds up, and the closed phone then
    turns over to show its FlexWindow. The TriFold folds its left panel in and then its right panel over both. The
    hinge moves as a hand moves it: an even swing, a magnetic snap shut and a small settle, or the pop of the magnets
    letting go and the flat detent. It is rendered in 3D: each panel is a solid slab of the device's outline and real
    thickness, with machined metal sides in the device's colour, its glass back and a hinge barrel, lit by a studio
    light so that metal and glass reflect and the swinging half casts its shadow. The screens glow, going dark and
    lighting up when a real device's do. The window keeps the device's physical size
    on the Mac's screen through the fold.

**Samsung phones** (`galaxy-s25`, `galaxy-s25-plus`, `galaxy-s25-ultra`, `galaxy-a56`) have built-in skins of the
same names, with each phone's punch-hole camera reported to the app as its display cutout.

**Home screen:** with `--launcher`, `home` and Back on the last screen lead to a home screen with the app's icons, on phones,
foldables and tablets. A swipe up shows the list of its apps, a long press on an icon its shortcuts, and one
on the wallpaper its widgets to add. Shortcuts the app pins are beside the icons. `launcher` says what is in front (`app`, `home`, `apps`), `launcher home|apps` goes there, `launcher open 1` starts an
app, `launcher shortcut ID` a shortcut, and `launcher info` lists both as JSON.

**Watches** (`watch`, `watch-small`, `watch-large`):

- **What the app sees:** `isScreenRound`, watch UI mode and `android.hardware.type.watch`.
    `WearableButtons` (Wear Input) reports two buttons on every watch: `STEM_PRIMARY`, the crown, at three o'clock, and
    `STEM_1` at four.
- **Input:** the wheel is the crown (rotary input; `rotary N`), and `key STEM_1`, `STEM_2` and `STEM_PRIMARY` are
    the buttons. Positive `rotary N` scrolls down, negative scrolls up. Apps can query the crown through
    `InputDevice` and read its `AXIS_SCROLL` range. Use `rotary 1 4 30` for four turns at least 30 ms apart
    (default interval 20 ms; two minutes at most in all).
- **Ambient mode:** `ambient on|off` (`ambient on burnin lowbit` for a display that asks for burn-in protection or low-bit drawing) enters it through a stand-in `com.google.android.wearable` library and Wear Compose's `rememberAmbientModeManager()`.
- **Health Services:** `MeasureClient` works, and measures the heart rate that `sensor heart-rate 72` sets
    (`off`: no reading). `sensor worn no` takes the watch off the wrist: the off-body sensor
    (`TYPE_LOW_LATENCY_OFFBODY_DETECT`) reports it, and the heart rate stops until `sensor worn yes`.
    `ExerciseClient` tracks a workout with steps from `sensor steps +N`, distance from `location run` or
    `whs distance METRES`, and calories from `whs calories KCAL`; `whs` prints it.
    `whs speed 2.5`, `whs cadence 160`, `whs elevation 47` and `whs vo2max 48` set what it reads. `whs auto-pause` and
    `whs auto-resume` stop and continue it as the watch does, and `whs other-app running` is a workout in another app. `whs lacks heart-rate gps` is
    a watch without those sensors (`nothing` gives them back). `whs heart-rate off-body` is one that Health Services
    alone takes for not worn, and `whs gps no-gnss` one without a satellite fix (`auto` ends either).
    `PassiveMonitoringClient` tells a callback or a listener service the same values, floors (`whs floors N`), the day's
    totals and daily goals, and whether the wearer exercises, sleeps (`whs asleep`) or fell (`whs fall`).
- **Steps and goal:** `watch` says whether the watch is worn, the heart rate, the steps and the step goal, and `watch step-goal 8000` sets the goal (10000 at launch).
- **Weather:** a client of Wear OS's weather provider gets a fixed fair day. `watch weather rain temp 8` changes it, `watch weather hour 3 snow` and
    `watch weather day 1 cloudy high 12 low 5` set the forecast, and `watch weather off` answers that there is none. Nothing is fetched.
- **Tiles and widgets** (from a source checkout, after `scripts/build-tile-host.sh`): `tile list` names the app's tiles and Wear widgets, and `tile show COMPONENT` draws one as a watch does. A widget is shown in the container it prefers, or in the one you name: `tile show COMPONENT small` (or `large`, or `tile`). Taps, screenshots and `nodes` work on it, and an activity it opens goes above it. `tile` says whether it is shown or why not, `tile refresh` asks for it again, `tile remove [COMPONENT]` takes it away as the user can, and `tile add COMPONENT` puts it back. Start with `--no-activity` to run the tile alone.
- **Watch face and apps:** with `--launcher`, `home`, Back on the last screen and the crown's button lead to a watch face and a list of
    the app's launcher activities, which can be tapped, scrolled and read as any screen. `key STEM_PRIMARY` then goes to the
    system rather than the app. `launcher` says what is in front (`app`, `face`, `apps`, `notifications`, `tiles`, `faces`) and `launcher face|apps|notifications|tiles|faces` goes there.
    `launcher list` names the apps in the list and `launcher open 1` starts one, as a tap does.
    A swipe up on the face shows the app's notifications, which can be opened, answered and dismissed.
    A workout, timer or call that is an ongoing activity (`androidx.wear.ongoing`) is on the face and above the apps, with its status.
    A swipe to the left on the face leads to the app's tiles and widgets, where a source checkout has built what draws them (`scripts/build-tile-host.sh`).
    A finger that stays on the face leads to the app's own watch faces, and a tap on one puts it there. It needs what draws them too.
    The [adb commands for tiles](https://developer.android.com/training/wearables/tiles/debug) work then: `DEBUG_SURFACE` with `add-tile` and `remove-tile`, and
    `DEBUG_SYSUI` with `show-tile`. So do those Android Studio sends for watch faces and complications ([adb](adb-device.md)).
- **Complications:** `complication list` names the app's data sources and the types each has. `complication show COMPONENT [TYPE]`
    asks one for its data as a watch face does, and `complication` prints it: `text="7:30" title="Alarm" tap`. `complication tap`
    does what a tap on it does, `complication refresh` asks again, and so does the app's own request for an update. Start with `--no-activity` to test it alone.
- **Watch faces** written with `androidx.wear.watchface` (from a source checkout, after `scripts/build-tile-host.sh`): `watchface list` names the
    app's faces and `watchface show COMPONENT` draws one. Taps, screenshots and `ambient on|off` work on it. `watchface` says whether it is
    shown and what is in each complication slot, `watchface set SLOT SOURCE` puts one of the app's own complications there, or one of the watch's
    (`battery`, `date`, `time`, `day-of-week`, `day-and-date`, `world-clock`, `notifications`, `steps`, `heart-rate`), and
    `watchface style SETTING=OPTION` changes the style. `watchface remove` takes it away. With `--launcher` the face `watchface show`
    names takes the place of the plain clock on the watch's own screens, and `watchface remove` brings the clock back. A face in the Watch Face
    Format, which has no code, is drawn by a runtime app for that format, which apksim does not have: launch one that you may use with
    `--device watch --no-activity`, and `watchface show FACE.apk`. A `--plugin` can bring the runtime instead, beside any app.
- **Shape:** On round watches, `shot watch.png` and first-frame `--shot watch.png` save a PNG with transparent
    corners, using the same circle as `serve`. Use `shot --raw watch.png` to keep the full rectangular frame
    for existing screenshot baselines (`snapshot.py --raw`, or `"raw": true` in its spec, does so for
    [screenshot tests](screenshot-tests.md)). The Mac window stays square.

Density is 2 (xhdpi) unless given (the named phones and folds have their own). On a screen between two density buckets an app gets the higher one's drawable, scaled down, as since Android 13. You can also switch devices while the app runs, from the Device menu or with the
`device` command.

## Check an APK before launch

With Python 3 on PATH, scan a single local APK without starting Android, installing the app or running its code.
If you pinned a release with `apksim use`, that release must include the scanner.

```bash
apksim compat app.apk
apksim compat --json app.apk
apksim compat --check app.apk   # exit 3 when there is a likely blocker
apksim compat --cache "$HOME/.cache/apksim-compat" --profile app.apk
```

The report lists the package, SDK levels, available native ABIs and the host ABI inferred from Python.
Read each finding as a prediction for the path that uses that feature.

- **Supported** means that particular check passed. For example, the APK has libraries for this CPU. For Flutter and
  other native code that draws with OpenGL ES, the report on a Mac says which library this Mac has for it (`glesLibrary` in the JSON).
- **Partial** covers simulated hardware and limits such as network traffic the recorder cannot see. Camera,
  BLE and biometrics findings include the relevant controls. Cronet and Ktor CIO bypass the network tap.
  Bundled SQLite bypasses framework SQL recording. A Play Services or WebView reference may come from
  unused library code. An unresolved function import can let the library load but fail when called. An
  enabled activity that is, or extends, `android.app.NativeActivity` has partial support. The default runtime
  delivers lifecycle and `ANativeWindow` surface callbacks and implements the `ANativeActivity_*` helpers.
  `AInputQueue` and Vulkan are unsupported. Library and import failures appear separately.
  Components explicitly disabled with `android:enabled="false"` (or a disabled application) are ignored
  (resource-valued flags are not resolved).
  A library that uses Vulkan, which apksim does not have, is named: apps that fall back to OpenGL ES or the CPU run.
- **Likely blocker** covers a Flutter app on a Mac without that library ([`apksim gles install`](installation.md#flutter-apps-on-a-mac)
  gets it), a missing ABI, a required native library absent for this ABI, or an incomplete split set. On Mac, if
  writable data shares a 16 KB page with code, rebuild for 16 KB pages. The experimental
  `--move-shared-data` option may help. Linux does not enforce this Mac restriction.

For a program that decides where an app runs, JSON has a `verdict`, the worst status found (`supported`, `partial` or
`likely blocker`), and each likely blocker has `fallbacks`, what to try, in order: `matching-abi-build`, `arm64-host` or
`x86_64-linux-host` (the APK has libraries for that computer), `complete-splits`, `other-build`, `16kb-build`,
`move-shared-data`, `linux-host`, `install-gles` and `newer-android`. New codes and fields can be added; `schema` (now 1)
is raised when one changes meaning. The verdict is a prediction from the file, not a run: an app that treats the
library in question as optional can still run, and one with no blocker can still fail.

JSON includes `findings` with `status`, `check` and `message`, the exact framework method signatures in
`frameworkDefaults` and a `libraries` row for each matching native library. Check `aligned16k` and
`sharedCodeData16k` separately. The loader can accept a 4 KB library when only read-only data will share
a code page. These checks concern ELF segments. They do not check the APK's ZIP alignment.
`missingDependencies` lists required libraries (`DT_NEEDED`) absent from both the host ABI's APK directory
and the loader's system library list. `missingImports` lists unresolved strong imports, including OpenSL ES calls. An unreadable library has an `error` instead.

The scanner reads manifest declarations and DEX references, including unused dependencies. It can miss
renamed classes, reflection, dynamically loaded code and imports resolved at run time. It assumes the APK's
matching libraries are loaded together. A successful scan exits 0 even with likely blockers, unless
you pass `--check`, which makes them exit 3. Invalid input or usage exits 2. The separate `compat` control command reports compatibility gates hit by a running app.

### Timing and reusing a report

`--profile` writes one JSON object to stderr on a successful scan. The report still goes to stdout.
`manifest_ms`, `dex_ms` and `native_ms` time manifest decoding, DEX analysis and native library
checks respectively. `total_ms` also includes opening the archive, looking up OpenGL ES and
processing the cache. It excludes Python startup and printing the report.

`--cache DIR` saves reports for repeated checks. A hit still reads the whole APK to check its
SHA-256. A changed APK, scanner, loader tables, host ABI or OpenGL ES selection gets a fresh
scan. The profile's `cache` field is normally `off`, `miss` or `hit`. On a hit, all three analysis
times are zero. If saving fails, a warning goes to stderr (in the profile with `cache` set to
`write-error` when profiling). The report and `--check` exit code stay the same in either case.

Use a private directory you trust. Its reports contain app names, library and method details
and may include local paths. Other writers could change a verdict. Caching is off by default.
Entries stay until you delete the directory.

## Launch options

**What to launch:** an `.apk`, or an app delivered as splits: a bundletool `.apks` archive, an APKPure `.xapk`, an
APKMirror `.apkm` (not an encrypted one) or a folder of APKs (a base and its splits). The base and its language,
density, ABI and feature splits run as one app: each split's resources, the ABI split's native libraries and the
feature splits' code. Splits for another ABI are left out, and every language and density split is kept, so changing
the locale or the device finds their resources. `adb install-multiple` of the same set succeeds without restarting the
app, and another build of the app or another set of its splits restarts it with those ([adb device](adb-device.md)).

```bash
apksim app.apks                # bundletool build-apks --bundle=app.aab --output=app.apks
apksim app.xapk
apksim extracted/              # base.apk and split_*.apk
```

`apksim [OPTIONS] app.apk`

Options are grouped by what they set. A long explanation sits under its table.

**Saved options.** Options you give every launch can be kept in files instead of typed again:
`apksim config set --window front --appearance dark` saves the defaults every launch starts from,
`apksim config set tablet --device tablet` a named set that `apksim --config tablet app.apk` loads, and
`--no-defaults` skips the defaults for one launch. Options typed on the command line win over saved ones. Serve, beam
and the MCP server do not read these files. `apksim finder install` adds an "Open With" entry for `.apk` files in
Finder (opt-in). Details: [saved options](https://github.com/aglose/apksim/blob/main/docs/saved-options.md).

### Start

| Option | Effect |
|---|---|
| `--activity PKG/.Act\|.Act\|CLASS` | Start this activity instead of the manifest's first launcher one, as `am start -n` would |
| `--no-activity` | Start the app's process with no activity: what an app of services alone runs as |
| `--launcher` | Leaving the app shows a home screen with its icons, shortcuts and widgets, or on a watch a watch face and the list of its apps |
| `--glasses` | Connects AI glasses to the phone, with a display of their own, for an app of Jetpack Projected; the [`glasses` command](automation.md) drives them (not in test runs) |
| `--processes one\|declared` | `declared` runs the app's `android:process` activities, services, receivers and providers in processes of their own ([limits](limitations.md#processes-of-their-own)); `one`, the default, runs them in the app's |
| `--peer OTHER.apk` | Another app on this app's device, in its PackageManager from its first line (repeatable) |
| `--engine apksim\|art\|droidsim` | [`art`](art.md) runs the experimental DEX interpreter for trusted APKs. The Apple Silicon macOS package includes it. Robolectric remains the default. `droidsim` runs the app in the simulator of Google's Android CLI, which you install yourself, with the options and control commands it has an equivalent for ([Google's droidsim as the engine](droidsim-engine.md)) |
| `--no-native` | Keep the APK's ARM64 [native libraries](art-jni.md) out of the optional `art` engine. Without it they load: on an Apple silicon Mac's processor inside the sandbox, elsewhere interpreted without access to the computer. |
| `--allow-native` | Let the `art` engine run native code outside the Mac sandbox (`--no-sandbox`), and load JNI builds for the host from the APK, with full host access. Use only for a trusted APK. |
| `--translate-arm64` | Always interpret the ARM64 libraries with `--engine art`, without access to the computer. This happens by itself on Linux and Windows, and on a Mac when a library cannot run natively. |
| `--no-relaunch-on-exit` | An app that restarts its own process ends the instance instead of being launched again ([App restarts](restart.md)) |

**`--activity`** takes an activity that is exported or not, named by package and class, as `.Act`, by its full
class name, or by a simple name when only one activity has it. It is for a home app whose debug manifest lists a
test launcher first, or for a screen deep inside the app. `restart` starts it again. An activity the manifest lacks
stops the launch and lists those it has. An app with no launcher activity starts its MAIN/HOME one.

**`--no-activity`** starts the app as a device starts a process for a bind, a content provider or a broadcast: its
Application and its providers, and nothing on screen. An app with no launcher activity (a companion app of services
alone) cannot start any other way, and says so. The instance stays until it is told to quit; another app's intent for
one of its activities, handed over by the system, starts that activity.

**`--peer`** is for several apps on one device ([multi-app](https://github.com/aglose/apksim/blob/main/docs/multi-app.md)):
the app's PackageManager shows the other app, as its `<queries>` allow, from before `Application.onCreate`, as
installed apps are on a device. `apksim os` passes it for each of its apps. The `system peer` command tells a running
instance the same, but only once it takes commands: an app that looks for a companion app at startup needs the option.

### Display

| Option | Effect |
|---|---|
| `--device NAME\|WxH[@density]\|WxHpx@Ndpi` | The device to simulate (table above); `1920x1080px@240dpi` takes `wm size`/`wm density` output |
| `--device-profile FILE` | A profile: the display, `Build` fields, features and settings of a real device (captured with `scripts/device-profile.py [-s SERIAL] > FILE` over adb), or a `.json` file a team writes (below); options after it win |
| `--location LAT,LNG` | Where the device is at launch, as the `location` command sets it (`51.5007,-0.1246`) |

**Device profiles as files.** A `--device-profile FILE.json` holds everything a team wants the same on every
machine; every key is optional, and a misspelt key or a bad value stops the launch (exit 2) rather than being ignored:

```json
{
  "size": [1080, 2340], "density": 420,
  "locale": "fr-FR", "timezone": "Europe/Paris", "night": true, "fontScale": 1.3,
  "refreshRate": 60,
  "sensors": { "light": 300, "proximity": "near" },
  "location": [48.8584, 2.2945],
  "build": { "MODEL": "TeamPhone" },
  "features": ["android.hardware.nfc", "android.hardware.telephony=false"],
  "settings": { "global:development_settings_enabled": "1" }
}
```

`device` takes a preset or `WxH[@density]` in place of `size` and `density` (pixels and dpi, as `wm size` and
`wm density` print them); `kind` gives a custom size another kind than its size would; `appearance` (`dark` or `light`)
is another way to say `night`; `refreshRate` is the frame-rate cap (`--max-fps`, 1-120: the app is not told another
display rate); `clock` and `permissions` take what the options of those names take. The profile's options come first, so any option on the
command line wins over it.

**A default for everyone.** When `~/.config/apksim/device.json` exists (or the file `$APKSIM_DEVICE_PROFILE` names;
set it to an empty value for none), every launch from the command line starts from it. Commit the file next to the
project and point `APKSIM_DEVICE_PROFILE` at it, and a team's runs and CI all see the same device. `apksim serve` and
`apksim beam` do not read it (they take a device per session).

### Window

| Option | Effect |
|---|---|
| `--headless` | No window; the app still runs and renders. Its windows have focus as on a device, and a focused field's caret is drawn but does not blink (`--jvm -Dapksim.caretBlink=true` makes it blink) |
| `--window-x N` | The window's horizontal position on screen |
| `--window canvas\|front\|nofocus\|background\|minimized\|hidden` | How the window shows itself. The default is `canvas`. Typed with `--instrument`, a window that only watches the tests (a saved `--window` does not open one) |
| `--float-on-top` | Keeps the Mac window above other apps' windows (Window > Float on Top) |

The default **`--window canvas`** keeps new launches in one [menu-bar switcher](simulator-window.md#canvas) without taking focus. Set `APKSIM_OWNER` to label a run.

For a standalone window, `front` opens it with focus.
`nofocus` shows the window on top, `background` behind your other windows, `minimized` in the Dock, and `hidden` not
at all. The app runs and renders the same in each; click the Dock icon to bring the window forward.
`APKSIM_WINDOW=MODE` sets a default for every launch, and `APKSIM_FLOAT_ON_TOP=1` makes every window float on top.

### Look and locale

| Option | Effect |
|---|---|
| `--appearance dark\|light` | Dark or light mode |
| `--locale TAG` | For example `fr-FR`; `ar-XB` is the right-to-left pseudo-locale |
| `--timezone ZONE` | For example `America/New_York` (JDK, `android.icu`, `user.timezone` for Joda-Time) |
| `--font-scale N` | For example `1.3` |

### Device state

| Option | Effect |
|---|---|
| `--permissions ask\|screen\|grant\|deny` | Runtime permission prompts; `grant` is like `adb install -g`, in test runs too (`instrument.py --grant-permissions`) |
| `--biometrics enrolled\|auto` | Start with a fingerprint enrolled, and so with a secure screen lock (`auto` also answers every `BiometricPrompt` with a match, for headless walks and tests) |
| `--soft-keyboard` | Draw a soft keyboard for text fields, with real IME insets |
| `--status-bar on\|off`, `--nav-bar gesture\|buttons\|off` | Whether the device has a status bar and a navigation bar, gestures (a 24 dp bar with a handle) or three buttons (a 48 dp bar with Back, Home and Recents, which take the touches on it) (default: phone, foldable and tablet have both, with gestures; desktop and TV neither). A bar that is off is not drawn and gives the app no inset |
| `--fresh` | Erase the app's data first, with the data slot's `/sdcard` and Settings values: a new device with the app just installed |
| `--data-slots NAME` | Use the first free slot in a separate group (`NAME-0`, `NAME-1`, …). Use 1 to 16 lowercase ASCII letters or digits, starting with a letter. The name `instance` is reserved. |
| `--data-from DIR` | Start on a copy of the data that the command `data save DIR` saved, in place of what the app had (see [Debugging](debugging.md)) |
| `--setting NS:KEY=VALUE` | A `Settings.Global`, `Secure` or `System` value (`global:my_flag=1`) set before `Application.onCreate`, as `adb shell settings put` before a first launch would. Repeatable |
| `--prop NAME=VALUE` | An Android system property (`debug.myapp.api=http://127.0.0.1:8080/`) set before the app starts, as `adb shell setprop` before a first launch would. Repeatable |
| `--sdcard-file PATH=VALUE` | A file written to `/sdcard/PATH` in the data slot before the app starts. Repeatable |
| `--data-file PATH=VALUE` | A file written into the app's own data folder (`files/`, `cache/`, `shared_prefs/`, `databases/`) before the app starts. Repeatable |
| `--broadcast 'ACTION;es:K=V;ez:K=true'` | One broadcast to the app's own package, after `Application.onCreate` and before the first activity. Repeatable |
| `--sysfs /sys/PATH=VALUE` | A hardware state file under `/sys` that the app reads itself (a camera privacy cover's state, say) answers with `VALUE`; the `sysfs` command changes it while the app runs. Repeatable |

### Permission walkthroughs

Use `apksim --permissions screen app.apk` to show runtime requests inside the simulated
screen. This works headless too. `nodes` and screenshots include the dialog. Tap **Allow** or **Don’t allow**, press
Back to deny, or send `permission allow` or `permission deny`. One answer covers the request. The default `ask` keeps
the Mac sheet and waits for a control command when headless.

Two Settings requests have their own pages when the APK asks for overlay access or declares an accessibility service.
Open them from the app, with any runtime permission policy.

- **Display over other apps** (`ACTION_MANAGE_OVERLAY_PERMISSION`) lists the running app if it declares
  `SYSTEM_ALERT_WINDOW`. Tap its name, then **Allow display over other apps**. The app can check `Settings.canDrawOverlays`.
- **Accessibility** (`ACTION_ACCESSIBILITY_SETTINGS`) lists the APK’s accessibility services under **Downloaded apps**.
  Choose one, tap **Use** and confirm or decline. The app can read the enabled services from `AccessibilityManager`
  and `Settings.Secure`.

Back goes to the list, then back to the app. Choices stay in the data slot until changed or cleared with `--fresh`.
An activity that declares picture-in-picture support and calls `enterPictureInPictureMode` can keep a live guide
over these pages. Call it when opening Settings or in `onUserLeaveHint`. The guide stays in the bottom right and returns
to full size on leaving Settings. With `--processes declared`, secondary processes read these settings at
startup. An already running secondary process keeps its earlier values.

These pages simulate permission checks in a running instance. They don’t start an accessibility service, enforce
overlay window access, draw across APKs, or provide general Android Settings or picture-in-picture controls.
`--instrument` keeps its existing permission and intent handling.

### Data slots, files and broadcasts

**If you used `--data-slots instance`**, choose a new name for future runs. Older versions could share
`instance-1` and higher slots with ordinary launches of the same app. The old folders stay in place, including
`instance-0` and each slot's `.device` folder. A new name starts a separate group. Back up any data you need
before running concurrent ordinary launches with `--fresh`.

**`--sdcard-file`** is for apps that read a config file once in `Application.onCreate`. It replaces any file the
slot had. `VALUE` is `text:TEXT` or base64, never a host file, with at most 64 KB a file and 72 KB in all. It is
allowed in `serve` catalog lines and URL adds, and in beam.

**MediaStore** lists what is in `/sdcard`, outside `Android/`: what the app saved or wrote itself, and files put there
with `--sdcard-file` or `adb push`. Those count as another app's, as on a device: the app sees the images, videos and
sounds among them once it holds `READ_MEDIA_IMAGES`, `READ_MEDIA_VIDEO` or `READ_MEDIA_AUDIO` (`READ_EXTERNAL_STORAGE`
below a target SDK of 33), and other files only with all-files access. Both `external` and `external_primary`
refer to this storage. The `internal` volume is empty. Queries, inserts and MIME type lookups accept a trailing
slash on a collection URI. For updates and deletes, use the collection URI as returned by MediaStore.
An extra slash with no item ID or an invalid ID causes the operation to fail.

**`--data-file`** is for apps that read their startup configuration from their own data, such as a debug build that
picks its backend from a `SharedPreferences` file in `Application.onCreate`:

```bash
apksim --data-file 'shared_prefs/app-environment.xml=text:<map><string name="env">staging</string></map>' app.apk
```

`PATH` is relative to the app's data folder and under `files/`, `cache/`, `shared_prefs/` or `databases/`. `VALUE` and
the limits are as for `--sdcard-file`, and the two options share them: 64 KB a file, and 72 KB and 32 files in all.
It is allowed in `serve` catalog lines (use base64 there: a line is split at spaces), URL adds, beam and the MCP
server.

- The file replaces what the app's data had, at every launch with the option, including when the app restarts its own
  process. A value the app changed is put back.
- A `NAME.xml.bak` beside a written preferences file, and the `-journal`, `-wal` and `-shm` files beside a written
  database, are deleted, since they would undo it.
- It is written before `Application.onCreate`, but after `attachBaseContext`, which does not see it. A preferences
  file the app opens there stays cached, so `onCreate` does not see the seeded values either, and a later write by the
  app replaces the file.
- Test runs (`--instrument`) do not write it.

**`--broadcast`** is for debug receivers that set flag overrides: what
`adb shell am broadcast -a ACTION --es/--ez/--ei/--el/--ef` does. Extras are `es`, `ez`, `ei`, `el` or
`ef:KEY=VALUE`, separated by `;` (no spaces in `serve` catalog lines). It reaches receivers registered at run time
and manifest ones, and logs `[apksim] broadcast ACTION: result=N`. At most 64 broadcasts of 1024 characters each. It
is allowed in `serve` catalog lines and URL adds, and in beam.

### Device identity

| Option | Effect |
|---|---|
| `--serial VALUE` | `Build.getSerial()` and `Build.SERIAL`. By default 16 letters and digits, the same every launch of one data slot (and in test runs), not Robolectric's `unknown` |
| `--feature NAME[=false]` | A system feature that `PackageManager.hasSystemFeature` reports; `=false` takes one away. Repeatable |
| `--camera off\|fake\|fake=IMAGE` | Simulated cameras, a back and a front one (default off) |
| `--mic off\|synthetic\|live\|FILE.wav` | A simulated microphone for `AudioRecord` and `MediaRecorder` (default off) |
| `--bluetooth on\|off` | The Bluetooth adapter at launch (default on, as an emulator boots) |
| `--wifi on\|off`, `--cellular on\|off` | Wi-Fi (default on) and mobile data (default off) at launch; `network wifi\|cellular on\|off` while it runs |
| `--wifi-signal DBM\|level:N` | Wi-Fi's signal at launch (-50 dBm by default); `network wifi signal -70` while it runs |
| `--build FIELD=VALUE` | Any `Build` or `Build.VERSION` field, for example `MODEL=Pixel 9`. Repeatable |

**`--feature`** names a feature such as `android.hardware.camera.any`, which `pm list features` then lists too.
`=false` also removes a default. By default the device has what an emulator of its kind lists for what apksim
simulates: Bluetooth and BLE, Wi-Fi, location, multitouch, a fingerprint sensor and audio output (a TV has leanback
and no touchscreen), and no camera or microphone.

**`--camera fake`** declares `android.hardware.camera`, `.any` and `.front`, and lists a back camera (id `0`) and
a front one (`1`) in `CameraManager` and the older `android.hardware.Camera` API.

- **Streams:** 16:9 and 4:3 in YUV_420_888, JPEG and PRIVATE: 1920x1080, 1440x1080, 1280x720, 1024x768, 960x720
    and 640x480. `--camera-sizes WxH[,WxH...]` lists exactly the sizes named instead.
- **Frames:** opening a camera needs the `CAMERA` permission. Camera2 sessions and CameraX (`Preview`,
    `ImageAnalysis`, `ImageCapture`) get 30 fps frames of a moving test pattern, or of the still `IMAGE`.
- **Legacy camera** apps can preview the same scene on a SurfaceTexture or SurfaceView, receive NV21 frames
    through regular, one-shot or buffered callbacks, and take JPEG photos with EXIF orientation. Autofocus
    reports success. Raw and postview callbacks receive no image data. Legacy video recording is unsupported.
- **Taking a photo with another app:** `ACTION_IMAGE_CAPTURE` (`ActivityResultContracts.TakePicture`) shows a
    "Take photo / Cancel" dialog over the app and also accepts the `pick` command: `pick` uses the still image at its
    own size (or the camera's largest size turned to the display), `pick FILE` uses an image and `pick cancel` cancels.
    Apps that declare `CAMERA` in their manifest without holding it get a `SecurityException`. EXIF orientation is not
    applied to `pick FILE`, a capture wrapped in `Intent.createChooser` is still cancelled, and recording a video this
    way is not supported.
- **While the app runs:** the `camera pattern|image PATH|off` command and Features > Camera switch the source.
    `off` gives black frames, as Android's camera privacy toggle does.
- **Your webcam:** `python3 scripts/webcam.py`, while the app runs with `--camera fake --control auto`, puts this computer's
    camera in front of the app's cameras, or a video with `--file clip.mp4`. It needs FFmpeg (`brew install ffmpeg`), films only
    while the app has a camera open (so not for an app that asks the camera app for a photo), and is a program of its own: apksim never opens your camera. So far it has been tried with video files and FFmpeg's test pictures, not with a real webcam. Any other program can send pictures
    the same way (`camerawatch` on the control port).

**`--mic`** declares `android.hardware.microphone`, lists a built-in microphone in `AudioManager`, and gives `AudioRecord`
and `MediaRecorder` their input. Your Mac's microphone is never used.

- **Input:** a 16-bit PCM WAV file, heard once from each `startRecording()` and followed by silence, or `synthetic`, a
    fixed pattern for tests. Reads take as long as the sound they return. On a Mac, keep the file out of `~/Desktop` and
    `~/Documents`: the sandbox apksim runs in cannot read them.
- **Recording** needs the `RECORD_AUDIO` permission. 16-bit and float PCM work, at any rate. `MediaRecorder`
    writes AAC, at up to 48 kHz.
- **From a program:** `live` is silence until a program sends sound over the control port (`micwatch`), which also tells it
    when the app starts and stops recording. Sound sent that way replaces the other inputs too, until the program ends it.
- **While the app runs:** the `mic synthetic|file PATH|off` command switches the input. `off` is silence, as with Android's
    microphone privacy toggle.

**`--build`** takes fields such as `VERSION.SECURITY_PATCH=2026-10-05`, but not `VERSION.SDK_INT`: the framework
is API 37. In test runs leave `FINGERPRINT` alone: with a device's, Compose's test rule waits for draw passes that
never come.

With the default engine, **`--prop`** sets a property before the app's first code runs, on cold and warm launches.
The app can read it through `android.os.SystemProperties` or native code. You can read it with `adb shell getprop`.

- **Names and values** follow Android's rules: letters, digits and `_ - . @ :` in a name, and at most 91 bytes in a
    value unless the name starts with `ro.`. A value may hold spaces, quotes, commas and `=`; quote it for your shell.
- **Several for one name:** the last one wins. `--prop NAME=` takes away one that a saved configuration sets.
- **`Build` fields** follow their property: `--prop "ro.product.model=Pixel 9"` changes `Build.MODEL` too. If `--build` (or
    `--serial`, for `ro.serialno`) sets the same field, it wins for the field.
    They are set just before `Application.attachBaseContext`; the property itself is there earlier.
- **Limits:** `ro.build.version.sdk` cannot be changed. `persist.sys.timezone` and `persist.sys.locale` change only the
    property: use `--timezone` and `--locale` for the device's.
- **While the app runs**, `adb shell setprop` changes a property, except a `ro.` one that has a value. See
    [adb device](adb-device.md).

### Per-instance costs

| Option | Effect |
|---|---|
| `--timeout SEC`, `--anr-timeout N` | End the run with status 124 after SEC seconds; end it with status 11 and every thread's stack when the main thread does not answer for N seconds (default 5, 0 off). See [Exit Statuses](exit-statuses.md) |
| `--max-fps N` | At most N frames a second (1-120), not the display's rate |
| `--video on\|blank\|off` | `blank`: players play at their pace but nothing is decoded or drawn (TextureViews stay empty). `off`: no video decoders or encoders are listed, as on a device without them. Launch only for `off` |
| `--audio on\|mute\|off` | `mute` keeps the timing and plays silence; `off` lists no AAC, MP3, Opus or FLAC codecs |
| `--anim-scale N` | The animator duration scale from the start: 0 jumps animations to their end, 10 slows them. In test runs it is set again at each test's setup |
| `--ui-inspect names,recompositions,attributes` | Turn on parts of the [UI inspection](ui-inspection.md) before the first screen: composables' names and call sites, recomposition counts, views' XML attributes. Without it each is a control command followed by `recreate` |
| `--gles on\|off` | Java and Kotlin use real OpenGL ES in tests and when a native GL import precedes their first GL call. Use `on` for apps that call Java GL first. Native code can draw and swap on windows made with EGL14. `off` disables native EGL and leaves Java with stand-ins that draw nothing. Real GL draws offscreen and in a `TextureView`, and in running instances also in a `SurfaceView` or `GLSurfaceView` (blank with `--instrument`). The H.264 encoder offers `COLOR_FormatSurface` only with real GL. |

**`--max-fps`** keeps animations at their speed in fewer frames, and the app still sees the display's refresh
rate. It is the biggest saving for many headless instances: the test app's Shader tab costs about 0.7 of a core at
120 fps and 0.2 at 30.

### Native library options

| Option | Effect |
|---|---|
| `--skip-library NAME` | The app's `System.loadLibrary(NAME)` throws `UnsatisfiedLinkError`, as for a library the APK lacks, for an SDK whose native part is optional and that catches it. Repeatable |
| `--move-shared-data` | macOS: load a 4 KB-aligned native library whose writable data shares a 16 KB page with its code by moving that data (experimental). Without it such a library fails with a catchable `UnsatisfiedLinkError`. With `--engine art` the whole app's libraries are then interpreted |

### Network and safety

| Option | Effect |
|---|---|
| `--no-network` | Only localhost (127.0.0.1 and ::1) is reachable. macOS only, enforced by the sandbox (not with `--no-sandbox`); in a Linux container use `docker run --network none` |
| `--no-sandbox` | Run without the `sandbox-exec` profile (macOS). With `--engine art` only when typed, not from saved options |
| `--network record\|replay FILE` | Record the app's HTTP(S) into a HAR file, or answer from one with no backend ([below](network-overview.md)) |
| `--network-profile NAME` | Start with `offline`, `3g`, `lossy`, `latency:MS`, `bandwidth:KBPS` or both (`latency:300,bandwidth:500`) |
| `--network-host H=ADDR[:PORT]` | Send connections for host H to a fixture server instead (`--network-trust CERT` for its certificate) |
| `--header "NAME: VALUE"` | HTTP header sent when launching an APK from an `http(s)://` URL (for example `Authorization: Bearer ...` or `X-JFrog-Art-Api: ...`). Repeatable (up to 16); sent to the URL's origin only (dropped once a redirect changes scheme, host or port, an http to https upgrade included: a server that upgrades first then answers 401). apksim's own processes (the JVM, curl, a warm launch's client) never carry it on their command lines or in a JVM property, but the shell's own `apksim --header ...` is in `ps` while the launcher starts: `--netrc` keeps a credential out of `ps` altogether |
| `--netrc` | Use credentials from `~/.netrc` when launching an APK from an `http(s)://` URL (keeps tokens off the command line) |

**Launching from a URL:** passing an `http://` or `https://` URL in place of a local APK path (`apksim https://...`) downloads the APK into `STATE/cache/downloads/` (LRU-capped at 512 MB via `--jvm -Dapksim.downloadCacheMB=N`) and overlaps cold simulator boot with the download. `--fresh` (or `--jvm -Dapksim.freshDownload=true`) forces a fresh download. Every `--header` and the `.netrc` credentials go to the URL's origin only: redirects are followed one hop at a time on the download itself, and a hop to another scheme, host or port (such as Artifactory redirecting to presigned S3/GCS storage) carries none of them. A cached download is reused whatever the credentials: `--fresh` after changing them.

### Automation options

| Option | Effect |
|---|---|
| `--control PORT\|auto` | Open the [control channel](automation.md) |
| `--control-bind ADDR` | The address the control channel and adb listen on (containers) |
| `--control-token-file FILE` | The control channel answers only connections that first send `auth` and the token in FILE (16+ characters): for a port other programs can reach |
| `--adb PORT\|auto` | Make the instance an [adb device](adb-device.md) |
| `--avd NAME --avd-path DIR` | The AVD the instance is, for [Android Studio's Device Manager](adb-device.md#in-android-studios-device-manager) (`apksim avd install` sets it up; implies `--adb emulator`) |
| `--avd-wipe ID` | The AVD's last Wipe Data: the app's data is erased once per ID (`apksim avd` passes it) |
| `--shot FILE` | Save a screenshot of the first frame |
| `--exit-after-first-frame` | Quit once the first frame is shown (benchmarks, smoke tests) |

### Recording

| Option | Effect |
|---|---|
| `--record-profile FILE` | Write a [Baseline Profile](baseline-profile.md) of what this run of the app executes, for the Android Gradle plugin; `--record-startup-profile FILE` the start's rules alone, `--profile-hot N` how many calls make a method hot (1000) |
| `--trace FILE` | Record a `.perfetto-trace` (open in `ui.perfetto.dev` or `trace_processor`) capturing `android.os.Trace`, platform Perfetto SDK, native `ATrace_*`, and `Host`/`HwRenderer` spans; add `--trace-samples` for periodic runnable-thread stack samples (flushed on exit; running instances only, not `--instrument`) |
| `--rec all\|CHANNEL,...` | The flight recorder: keep the last 2 minutes of input, logcat, network, SQLite calls and the screen |

**`--rec`** takes `all` or a list of channels, and `--rec-window SECONDS` sets how much is kept. The recording
has checkpoints to start a replay from, and is saved as one shareable `.apkrec` file by `rec save`, by File > Save
Replay, or by itself when the app crashes ([the flight recorder guide](flight-recorder.md)).

`scripts/replay-adb.py FILE.apkrec -s SERIAL --yes` plays a recording on a device over adb, to tell an app bug
from a simulator one. Preview the plan with `--dry-run` and use a disposable device for live replay.
By default the script backs up the app's own data before replacing it. It can also overwrite shared files
under `/sdcard` and change or delete Settings values. Neither is backed up or restored afterward.

### Testing

| Option | Effect |
|---|---|
| `--plugin FILE.jar` | Load a [trusted local service plugin](https://github.com/aglose/apksim/tree/main/examples/service-plugin) in this process (experimental, repeatable, cold launch). It can also draw the app's Wear tiles and widgets in place of apksim. Works with `--instrument`. Only on the local command line, outside saved configs, serve, Beam and MCP |
| `--instrument TEST.apk` | Run a test APK against the app ([below](instrumented-tests.md)) |
| `-e KEY VALUE` | An instrumentation argument (`class`, `package`, or any your tests read) |
| `--realtime-clock` | In test runs, the clock follows real time instead of skipping idle time. Needed for an app that asks for frames without end from its start, such as one with a frame-rate monitor |
| `--precise-waits on\|off\|auto` | With `--realtime-clock`, spin the last part of short waits where the OS wakes sleeps late (VM CI runners); `auto` probes and does nothing on a desktop Mac |
| `--uia adaptive\|engine\|classic` | In test runs, `engine` handles UiAutomator waits and gestures in-process. `adaptive` also learns shorter waits for repeated queries. Both are experimental. `classic` is the default. See docs/uiautomator-engine.md |
| `--start-activities` | In test runs, an activity the app starts comes up, as on a device, instead of only being recorded |
| `--test-outputs DIR` | In test runs, the Test Storage service's files (what a report library such as Allure writes) go under DIR, laid out as a device's `/sdcard/googletest` |
| `--mock-maker auto\|keep\|subclass\|inline\|NAME` | Mockito's mock maker for the tests; `auto` is the default |
| `--bundles DIR` | In test runs, a [failure bundle](instrumented-tests.md) in DIR for each failing test. `--bundles-on all` for passing tests too, `--bundles-max N` (default 50 a process), `--bundles-redact REGEX` |

**`--mock-maker`** (default engine; on `--engine art` mockito-android and mockk-android work as on a device) values: `auto` swaps the ART makers a test APK names (mockito-android, dexmaker) for Mockito's
subclass maker. `keep` leaves the APK's. `subclass` and `inline` force `mock-maker-subclass` and
`mock-maker-inline`; `inline` mocks the APK's final classes too, through Byte Buddy's agent, which apksim loads in the
test process at the first such mock (a Byte Buddy older than the JVM also needs
`--jvm -Dnet.bytebuddy.experimental=true`). `auto` maps dexmaker's inline maker to the subclass maker as well.
Any other value is used as given.

### Screenshot test options

| Option | Effect |
|---|---|
| `--clock ISO[,frozen]\|epoch-ms[,frozen]\|real` | The wall clock the app sees starts there and runs on, or stays there with `,frozen` (screenshot tests) |
| `--snapshot` | Deterministic drawing for [screenshot tests](screenshot-tests.md): CPU only, carets that don't blink |

### Debugging options

| Option | Effect |
|---|---|
| `--debug PORT` | A JDWP port for "Remote JVM Debug", with source-level debug info |
| `--jvm ARG` | Pass a JVM option, for example `--jvm -Dapksim.timing=verbose` |

Other commands: `apksim --version`, `apksim --train` (build the startup cache now), and `apksim --stop-standbys`
(stop this install's warm-launch standbys), and `apksim --prepare [--instrument TEST.apk] APP.apk` (fill the APKs'
caches, such as translated classes, as their first run would, running none of their code; `instrument.py` does it by itself
before tests run in several processes). Environment variables and the switches `--jvm` takes are in the
[configuration reference](configuration-reference.md).
