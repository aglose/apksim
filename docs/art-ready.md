# Is the ART engine ready?

`scripts/art-ready.py` runs real apps on [`--engine art`](art.md) and says how many of them a person could use. It is
the measured half of "ready". A first frame proves little: an app can report one and show a white screen, or draw a
screen that ignores every tap.

```bash
scripts/build-art.sh
python3 scripts/art-ready.py --set scripts/art-ready-dev.json --reference work/reference/dev --json work/dev.json
python3 scripts/art-ready-check.py     # the checker's own tests: no Java, APK or display
```

Only Python 3's standard library is used, and the engine is started as `java @art/jvm.options -jar work/art.jar`, so
the same commands work in PowerShell on Windows after `scripts\build-art.ps1` (`python` instead of `python3`).
For APKs with ARM64 libraries, the checker also passes `@art/jvm-native.options` before `-jar`, `@art/jvm-c2.options` for Flutter and plain JavaScript bundles, and the build's
`@work/art.options`, just as both launchers do.

## What one app must do

Each app runs headless, in a fresh process, with `--no-network`. An APK with ARM64 libraries also gets
`--allow-native --translate-arm64`. The app is **usable** when all of this holds:

1. **It draws its main content.** At least 80% of the labels on the default engine's screen are there (`nodes`: texts,
   descriptions and hints whose middle is on the screen), and at least 60% of the labels shown belong there, which a
   screen drawn twice fails. Case, numbers, dates, times and icon glyphs do not count.
2. **The picture is a screen too.** One colour, under 0.3% of the pixels unlike the background, under 0.1% beside a
   different pixel, or under 30% of the default engine's such detail is a blank screen, whatever `nodes` says. Each
   label both engines list must also be painted. Each line of text or icon in its box must have 30% of the vertical
   edges it has in the default engine's picture, else the label is `not drawn` (a value that is set and never shows, a
   button without its icon). The outer fifth of the box, 40 pixels at most, is left out, so the edge of a round key or
   an outlined field and its floating hint do not stand in for the content, and a blinking text cursor does not count.
   What this cannot see: a part of a line or a large picture that is missing, and something lost in that margin only.
3. **Its script works.** Every step must bring up or remove the labels it names, which must not have been so before,
   and must change the picture.
4. **It survives two `recreate`s**, each with the content the default engine has then, and stays so while idle.
5. **Its log is clean:** no call the engine lacks, no uncaught error, and no exception the default engine's log has not.
   All `java.net` exceptions count as one, as the missing network is worded differently on each host.
6. It quits with status 0.

A screen that has labels on the default engine and none at all here (an engine of its own whose accessibility tree is
missing) is tapped where the reference was, and must be 0.75 `alike` in picture: a correlation of where the edges lie.
Among the recorded apps, first screens of two different apps reached 0.58 at most. The report says `"by": "picture"`.

Limits are reported apart from that, as `LIMIT`, because a busy machine must not look like a missing call: first frame
within 3 s (Flutter and React Native 15 s), a tap to its first changed frame within 150 ms (median, Compose and View
apps), and less memory after 8 idle seconds than the default engine had. `LOOKS` says that a screen's background is
another colour. It is not counted, so read the `*-compared.png` pictures.

The run is `READY` (exit 0) when `--need` percent of the counted apps are usable (default 90), every usable app kept
its first frame and memory limits, and the median tap is within its limit. Exit 1 is not ready, 2 a wrong set,
reference or build. With a reference, missing or nonpositive memory readings on either side prevent a ready verdict.
The report counts these separately in `footprintUnavailable` because the app may still have worked.

Taps are timed with the engine's `redraw` control command, which rasterizes the screen as a window would and answers
with a checksum of the pixels. The time runs from sending the tap to the first answer with another checksum. A press
highlight is such a frame. `firstFrameMs` is measured from starting the process, and `contentMs`, reported only, is
when the content above was there.

## A set

```json
{"apps": [
  {"name": "markor", "pinned": "markor", "stack": "view",
   "steps": [{"tap": "Next", "gone": ["Main View"]}, {"tap": "Next", "shows": ["Share -> Markor"]}]},
  {"name": "mine", "path": "$APPS/mine.apk", "sha256": "...", "stack": "compose",
   "steps": [{"tapAt": [734, 1646], "shows": ["Type to add text"]}, {"type": "hello", "shows": ["hello"]}]},
  {"name": "broken", "excluded": "the default engine cannot run it: x86_64 libraries only"}
]}
```

- `pinned` names an app of `scripts/corpus.json`, fetched and checked by [`corpus.py`](corpus.md)'s own code into
  `--cache`. `path` is a local file, with variables expanded. When it is missing, a file of that name is looked for
  under `--apks`, which is how a set made on a Mac runs on Windows. Keep a set of local apps outside the repository.
- `stack` is `view`, `compose`, `flutter` or `rn`.
- A step does one of `tap` (a label, with `nth` for a repeated one), `tapAt`, `type`, `key`, `drag`, `back` and `wait`
  (ms). It may name labels it `shows` and labels that are `gone`, or say `"moves": true` where only the picture
  changes. A label with a digit must match exactly. At least one step must say what changes. An app with nothing to
  press gives the reason in `noInteraction`, and is judged on the rest.
- `ignore` lists patterns of labels that are random (a generated name), `flags` and `defaultFlags` add launch options to
  the interpreter and the default engine, and `wait` is how many seconds a recording waits for the first screen.
- Both engines leave runtime permission requests pending for the headless control client. When an app needs an
  on-screen special access dialog or its flags select `--permissions screen`, the script declines the interpreter's
  access dialog and counts it in `prompts`.

`scripts/art-ready-dev.json` holds 12 pinned public apps.

## Check an installed macOS package

Add `--art-install DIR` to the ART run, where `DIR` contains the installed `apksim` launcher
and `work/jre`. The checker requires the release marker and executable bundled Java.
It clears host Java overrides and checks the ART startup message. The launcher selects ART
explicitly and runs headless with networking disabled. Keep each app's output directory
and the JSON report separate from the reference recording.
Each invocation gets a temporary state directory. The runner moves the screenshots from that
directory into the usual report before removing it. Use the same set and recorded reference
as for the source build. The default engine still records the reference separately.

## The reference

```bash
python3 scripts/art-ready.py --set SET.json --record-reference REF [--default-checkout DIR]
python3 scripts/art-ready.py --set SET.json --reference REF --engine default [--default-checkout DIR]
```

On a Mac, the first command runs the same scripts on the default engine and keeps, for each app, the labels and their boxes,
the four pictures, where each tap landed, its log's exceptions and its memory. The state folder is `work/art-ready-home`, so
the checkout that runs the engine is not written to. The second judges the default engine by its own recording. Every
app must pass there first, or its script does not repeat and says nothing about the interpreter. Look at the pictures
before trusting a recording, and exclude what the default engine does not really show.

The default engine is the reference, not the truth. It keeps the system bars that an app hides before its window is shown
(markor's introduction, which Android's own `InsetsController` in that engine logs as hidden), and it reports a network with
`--no-network`. The interpreter hides the bars and says that the device is offline, so those screens differ and are right.

A recording is tied to the APK's hash and the script, and is refused after either changes, or when an older version of
the script made it. Copy the folder to a Windows machine for a run there. Its memory numbers are then a Mac's (physical footprint) beside a Windows working set.

Without `--reference` the screens are compared with each other only, so a wrong but steady screen passes.

`--totals-only` prints counts and no names or reasons, for a held-out set. `--out` still holds the details.

## Not checked

Colours, fonts, icons and exact positions, sound, video, anything behind a sign-in or a server, and more than one short
path through each app. Tap times are of headless frames, without a window's copy to the screen.
