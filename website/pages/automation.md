---
description: "Drive a running Android app from scripts over a line-based control port: taps, text, screenshots, the accessibility tree, device settings and parallel fleets."
title: "Script and automate Android apps: control commands"
---

<div class="page-hero" markdown>

# Automation &amp; control channel

<p class="sim-lead">Start any instance with <code>--control PORT</code> (or <code>auto</code>) to drive it over a simple, line-based TCP protocol — one command per line, one reply per line.</p>

<div class="sim-pills">
<span class="sim-pill">drive.py · single instance</span>
<span class="sim-pill">ctl.py · simctl-style CLI</span>
<span class="sim-pill">fleet.py · parallel runs</span>
<span class="sim-pill">Accessibility tree &amp; settle</span>
</div>

</div>

## Three ways to drive instances

=== "By port (`drive.py`)"

    ```bash
    apksim --control 7400 app.apk &
    scripts/drive.py 7400 'tap 720 1690' 'wait 1000' 'shot /tmp/home.png' 'quit'
    ```

=== "By running instance (`ctl.py`)"

    ```bash
    scripts/ctl.py list                                                      # list active instances
    scripts/ctl.py @myapp appearance dark ';' wait 500 ';' shot /tmp/dark.png
    scripts/ctl.py apps                                                      # list apps with stored data
    scripts/ctl.py container com.example.app                                 # show app data folder
    scripts/ctl.py erase com.example.app                                     # wipe app data
    ```

    For `erase`, use the exact package name shown by `apps`, including case. Quit all instances of that package first.

=== "Many instances at once (`fleet.py`)"

    After building the test app’s debug APK, run this from the repository root to capture the Trips tab in 16 headless instances.

    ```bash
    (
      shots=$(mktemp -d /tmp/apksim-fleet.XXXXXX) || exit 1
      echo "Screenshots in $shots"
      scripts/fleet.py 16 testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk -- \
        'until 30000 Trips' 'tap-text Trips' 'until 5000 Trip note' "shot $shots/trips-{i}.png"
    )
    ```

    Each run creates a fresh directory under `/tmp` and prints its path. `fleet.py` replaces `{i}` with the instance number, so the screenshots are named `trips-0.png` through `trips-15.png`. It also reports pass/fail status and memory usage. See [Parallel runs](parallel.md).

!!! info "Before you script"

    - **Coordinates** are in device pixels (the default phone is `822 × 1782`). Use `nodes` to inspect bounds or `tap-text TEXT` to tap by label: a whole text or description, else a whole line of one, else a field's hint.
    - **Relative paths** resolve against the launch's working directory.
    - **macOS sandbox paths:** `shot` and `record` can write to `/tmp` (anywhere outside `$HOME`) or inside apksim's state folder (`~/Library/Application Support/apksim` for an installed release on a Mac). Other paths under `$HOME` return `error:`.
    - **Errors are non-fatal:** a failing command replies `error: ...` and leaves the app running.

## Capture a region as WebP

Use `shot-webp X Y WIDTH HEIGHT MAX_WIDTH QUALITY` to get a crop in the reply without writing a file.
For example, `shot-webp 20 80 600 400 300 75` takes a 600 × 400 rectangle starting at (20, 80)
and scales it to 300 × 200. Coordinates start at the top left of the app frame, as for `shot --raw`.

The reply is one line, `ok webp WIDTH HEIGHT BASE64` or `error: ...`. For this example, the line starts
with `ok webp 300 200`. Decode the last field as Base64 to get the WebP file. With `checked shot-webp`,
the usual status prefix gives `ok ok webp WIDTH HEIGHT BASE64` or `failed error: ...`.
With adb enabled, the same example is `adb shell apksim shot-webp 20 80 600 400 300 75`.

All six arguments are integers. The rectangle must fit the current frame and have positive dimensions
of at most 16,383 pixels each and at most 16,777,216 pixels in total. A width limit of zero keeps the
original size. A positive limit only shrinks the image, rounding the proportional height to the nearest
pixel (ties up, minimum one). Quality ranges from 0 to 100. The default engine uses it for lossy WebP.
ART ignores the quality setting, always encodes lossless WebP and limits output to 8,388,608 pixels.

## Command reference

| Category | Commands |
|---|---|
| **Input** | `tap X Y`, `tap-text TEXT`, `swipe X1 Y1 X2 Y2 [ms]` (flings), `drag X1 Y1 X2 Y2 [ms]` (no fling), `pinch CX CY FROM TO [ms]`, `wheel X Y AMOUNT`, `type TEXT`, `key NAME [count] [ctrl\|shift\|alt\|meta\|numlock\|capslock]`, `back`, `paste`, `autofill fill Label=value&...&submit=Button` (signs in by the fields' labels; URL-encoded, values never logged), `autofill` (where it is) |
| **Watch** | `ambient on [burnin] [lowbit]`, `ambient off` (resumed activities using the wearable shared library or Wear Compose's `rememberAmbientModeManager()` receive transitions and minute updates while ambient), `tile [list\|show COMPONENT [large\|small\|tile]\|refresh\|remove]` (the app's tiles and Wear widgets; [needs a source checkout](devices-and-launch-options.md)), `complication [list\|show COMPONENT [TYPE]\|refresh\|tap\|remove]` (the data the app's complications give a watch face, as text), `watchface [list\|show COMPONENT\|show FACE.apk\|set SLOT [SOURCE [TYPE]]\|style [SETTING=OPTION]\|remove]` (the app's watch faces, with its complications in their slots, and a face in the Watch Face Format, if the app or a plugin draws such faces; [needs a source checkout](devices-and-launch-options.md)), `whs [distance METRES\|calories KCAL\|floors N\|heart-rate off-body\|unavailable\|auto\|gps unavailable\|no-gnss\|acquiring\|tethered\|auto\|asleep\|awake\|fall\|auto-pause\|auto-resume\|end REASON\|other-app NAME\|off\|speed M/S\|cadence N\|elevation METRES\|vo2max N\|lacks WORD...\|nothing]` (Health Services: the exercise in progress and the day's totals, an amount added to them, why a sensor has no reading, what the wearer does, or what the watch or another app does to the exercise), `watch` (worn, heart rate, steps and goal), `watch step-goal 8000`, `watch weather rain temp 8 precip 90`, `watch weather hour 3 snow`, `watch weather day 1 cloudy high 12 low 5`, `watch weather off` or `reset` (what the watch's weather provider answers) |
| **Device &amp; window** | `device [NAME\|WxH[@d]]`, `fold [open\|half\|closed\|toggle\|angle DEG]`, `skin [NAME\|off]`, `size WxH`, `window WxH`, `window click X Y`, `window front\|show\|background\|minimize\|hide`, `window float on\|off\|toggle`, `rotate left\|right\|portrait\|landscape\|0\|90\|180\|270`, `zoom actual\|fit\|in\|out`, `home` / `resume`, `lock` / `unlock` |
| **Car apps** | `car list`, `car show [SERVICE]` (the app's Car App Library screens, on a host of apksim's own; start with `--device auto`, and `--no-activity` for an app with no launcher activity), `car` (the template on the screen), `car back`, `car finish`, `car info` (JSON) |
| **Headset** | `xr` (the space, panels and view; start with `--device xr`), `xr info` (JSON), `xr space home\|full`, `xr view YAW PITCH DISTANCE`, `xr focus PANEL\|none`, `xr head X Y Z YAW PITCH`, `xr move PANEL X Y Z`, `xr resize PANEL W H`, `xr passthrough 0-1`, `xr guides on\|off`, `xr anchors [clear]`, `xr reset` |
| **AI glasses** | `glasses` (state and what is on them; start with `--glasses`, or `glasses connect`), `glasses info` (JSON), `glasses nodes`, `glasses shot FILE.png`, `glasses tap`, `glasses swipe forward\|backward\|up\|down`, `glasses key up\|down\|left\|right\|center`, `glasses back`, `glasses camera`, `glasses battery LEVEL [charging]`, `glasses active\|visuals\|audio on\|off`, `glasses disconnect` |
| **Home screen widgets** | `widget list`, `widget add PROVIDER [WxH] [X,Y]`, `widget resize ID WxH`, `widget move ID X,Y`, `widget update [ID]`, `widget configure ID`, `widget remove ID`, `widget pin accept\|reject` (answers the app's request to pin one), `widget show`, `widget info` (JSON) |
| **Settings** | `appearance dark\|light\|toggle`, `locale TAG`, `fontscale N\|+\|-`, `timezone [ZONE]`, `animscale 10\|1\|0\|toggle`, `keyboard soft on\|off`, `bars [status on\|off] [nav gesture\|off]`, `config` |
| **Network** | `network` (status), `network online\|offline\|3g\|lossy`, `network latency MS`, `network bandwidth KBPS`, `network wifi [on\|off\|signal DBM]`, `network cellular [on\|off]`, `network unmatched [clear]`, `network save` |
| **Device state** | `permission [allow\|deny\|grant NAME\|revoke NAME\|reset]`, `biometrics [enroll\|unenroll\|match\|nomatch\|cancel]`, `bluetooth [on\|off\|toggle]`, `location LAT LNG\|run\|bike\|drive\|gpx FILE\|none`, `camera pattern\|image PATH\|off`, `mic synthetic\|file PATH\|off`, `memory [moderate\|low\|critical]` |
| **Lifecycle &amp; background** | `open URL` (deep link, as a web page or `am start -a android.intent.action.VIEW -d URL` opens it: an intent filter with `DEFAULT` needs no `BROWSABLE`), `recreate`, `process-death`, `pick FILE...\|/sdcard/PLACE\|cancel` (a picker: files of the machine, or the folder or new file the app asks for on the device's storage), `jobs [run ID]`, `services`, `alarms`, `push key=value...` (FCM), `notifications [open N\|last\|actions N\|reply N TEXT\|ongoing [N]\|clear]` |
| **Capture &amp; recorder** | `shot FILE.png`, `shot --raw FILE.png`, `shot --skin FILE.png`, `shot-webp X Y WIDTH HEIGHT MAX_WIDTH QUALITY` ([WebP crop](#capture-a-region-as-webp)), `wshot FILE.ppm`, `framewatch FILE` (a feed of raw frames for a window on the same computer: [shared frames](shared-frames.md)), `record start [FILE]\|stop`, `clipboard [set TEXT]`, `rec [on\|off [CHANNEL...]]`, `rec save [SECONDS] [FILE]`, `rec checkpoint now\|every SEC\|off`, `rec clear` |
| **Selectors** | `ui find text=Save visible=true` lists visible matches. `wait until text=Save visible=true enabled=true timeout=5000` waits up to five seconds for a visible, enabled Save control. |
| **UI hierarchy** | `ui tree [all] [since=REV] [FILE]` (windows, views and Compose layout nodes as one JSON tree), `ui rev`, `ui at X Y` (hit test), `ui node ID`, `ui names on\|off` (composables' names and file:line), `ui recompositions on\|off\|reset`, `ui attributes on\|off`, `nodes tree ids`: [UI inspection](ui-inspection.md) |
| **Device info** | `info` answers `width=822 height=1782 density=2.0 rotation=0 ... activity=com.example.MainActivity ... name=phone` for programs. New words can be added before `name`, which is the last and may have spaces. |
| **Failures** | `checked COMMAND` answers `ok ANSWER` or `failed ANSWER`, so a script need not know each command's wording: `checked tap-text Save` is `failed not found: Save` when nothing shows it. |
| **Shared control** | `claim [--force\|status\|release\|use ID]` (reserve writes; other control clients can still read the screen. A lease ends after ten idle minutes, and `ctl.py --lease ID CMD` uses it from a later connection), `events on\|off`, then `events [SEQUENCE]` or `what-happened` (recent activity, screen, dialog, toast, keyboard, permission, network failure and exception events; nothing is collected while off), `mode cursor [on\|off]` (a dot under scripted taps and swipes in the Mac window; on by default while recording input, on replay and in windowed MCP launches; not in `shot` images) |
| **Inspection** | `activity`, `windows`, `viewtree [FILE]`, `nodes`, `insets`, `display`, `a11y [show]`, `screenreader on\|off\|next\|previous\|activate\|traversal\|log`, `debug layout on\|off`, `debug taps on\|off` (Show taps: spots under the fingers in the Mac window), `logcat on\|off`, `stack` (the activity stack with each activity's state), `gaps` (framework calls nothing here implements, and the [limits this run met](limitations.md#what-apksim-says-about-it)), `gaps services [on\|off\|all\|reset]` (per system service, what the app asked and which answers were a default, counted from `on`: what to build next for that app) |
| **Deterministic tests** | `settle [MAX_MS] [QUIET_MS] [HORIZON_MS]`, `restart [URL]`, `clock [ISO\|epoch-ms\|real]`, `diff GOLDEN ACTUAL [MAP] [DELTA]` |
| **Performance &amp; misc** | `frames`, `fps`, `shaders`, `video [blank\|on]`, `maxfps [N]`, `stats`, `ping`, `quit` |

With `keyboard soft on`, use `keyboard show` to bring up the keyboard. In the Mac window the keys span the screen above the gesture handle or navigation buttons. The keyboard hides when the app dismisses the IME. As on Android, it stays up when a field only loses focus.

If a full-screen editor opens over the activity, the IME insets move to that window. A confirmation alert without an editor leaves them with the editor underneath. `getWindowVisibleDisplayFrame` reflects the space above the keyboard. Press Back once to hide it and again to dismiss the editor.

Looking for standard `adb` commands, Maestro flows or AI agent integration? See [adb device](adb-device.md) and [MCP server](mcp.md). [Agents, Bluetooth LE and scenes](agents-ble-scenes.md) is an overview of the scripted hardware an agent or a script can drive: BLE peripherals, Health Connect records, and several linked instances.
