---
description: "Debug an Android app in apksim: Android Studio breakpoints over JDWP, logcat, crash stacks, startup and frame timing, layout bounds and accessibility checks."
title: "Debug Android apps: breakpoints, logcat, layout"
---

# Debugging

- **Breakpoints in app code.** Launch with `--debug 5005`, then attach Android Studio or IntelliJ ("Remote JVM Debug", localhost:5005). Breakpoints in the app's Kotlin and Java sources stop, step and show locals. R8-minified apps have no locals, and their line numbers need retracing with the mapping file.
- **Logs.** Send `logcat on`, or set `APKSIM_LOGCAT=1` at launch, to copy `android.util.Log` output to stderr. With `--adb`, `adb logcat` reads it with filters.
- **Crashes.** An uncaught exception ends the app as on a device: `FATAL EXCEPTION` with the stack goes to the log (`adb logcat`, and stderr), and the exit status is 10. An app's own default exception handler replaces apksim's. `--jvm -Dapksim.crashes=log` logs it and keeps running.
- **Startup timing.** `--jvm -Dapksim.timing=verbose` prints each startup stage's time.
- **Frames.** `frames`, `fps` and `shaders` show where frame time goes, and which shaders run on the GPU. See [GPU fallbacks](#gpu-fallbacks) below.
- **Layout and accessibility.** `debug layout on` shows layout bounds for Views and Compose. `debug taps on` shows a spot under each finger in the Mac window, as Show taps does on a device. `a11y show` marks unlabeled controls and touch targets under 48 dp. `screenreader on` makes the app see a TalkBack-like
  screen reader. `next`, `previous` and `activate` then move the focus and double-tap, and each reply is what would be
  spoken ("Save, Button, double tap to activate"). `traversal` lists every stop in order, with "Unlabeled" where a
  label is missing, and `log` returns what was said and announced. It is text only, with no speech engine, and not yet available in `--instrument` test runs.
- **Start from a saved state.** Get the app to a state once, signed in or set up, and `data save DIR` keeps its data, `/sdcard`, Settings values and permissions. `apksim --data-from DIR app.apk` then starts on a copy of them, as often as you like. `data save DIR replace` saves over it. Both engines do this, and neither takes what the other saved. On a Mac, use a folder under `/tmp`, because the app's sandbox does not write in your home folder.
- **Backup and restore.** `data backup DIR` writes only what Android's auto backup would take, by the app's own rules and backup agent (`data backup DIR d2d` for a transfer to a new phone). `apksim --data-from DIR app.apk` is then the new phone: the agent's `onRestoreFinished` runs before the app starts. The ART engine does not have `data backup`.
- **The UI hierarchy.** `ui tree` answers every window, view and Compose layout node as one JSON tree, as Layout Inspector shows them: bounds, modifiers, semantics, the layout XML a view came from, and with `ui names on` each composable's name and file:line; `ui recompositions on` counts recompositions and skips per composable; `ui at X Y` finds the node under a point and `ui node ID` gives one node's details. See [UI inspection](ui-inspection.md).

## GPU fallbacks

Send `frames`, exercise a screen, then send `frames` again. The second reply counts the times apksim
left work to the CPU since the first call. For example, `gpuFallbacks=12 affectedFrames=4 peakPerFrame=3 shaderInput=12`
means 12 rejected shader draws across four frames, up to three per frame. `stats` gives the total since
launch. `shaders` gives the running counts by reason alongside the GPU runs and bitmap cache hits.

On a Mac, look under `scaled bitmaps` to see how many copies apksim has made (`made`), reused (`hits`)
and kept (`cached`, with their size in MB). A photo list can have many more copies made than kept.
After two frames without reuse, apksim drops a one-off copy from the cache. Android can still draw
the recorded image. Reused copies can stay cached for up to 120 frames after their last use.

The totals include deliberate CPU work. A screen that redraws small icons can have a high
`affectedFrames` count even when it meets every frame deadline. Check the reasons alongside the
frame intervals before investigating a slowdown.

- `shaderInput` means a shader input was not a bitmap. `shaderSampling` means its transform, filter or
  tiling needs CPU sampling. `shaderDisabled` is expected on Linux.
- `layerPlainNode` includes View effects. `layerBlur` and `layerChain` identify effects on app render nodes.
- `bitmapSmall` means the destination covers fewer than 4,096 pixels. `bitmapConfig` means the
  pixel format or color space needs CPU sampling. `bitmapDensity` means Android applies density scaling.
- `bitmapNew` means the cache is waiting for a size or content to repeat. This is common during zooms
  or video playback. `bitmapBudget` means the scaled copy would exceed its budget. `bitmapUnaligned`
  covers fractional edges and unsupported transforms.

These count decisions when drawing or installing effects. Replaying the same recorded drawing adds
nothing. Offscreen decisions count toward the next frame if it arrives before you read `frames`.

### Prewarm shaders on a Mac

To move Metal compilation to startup, run `apksim --jvm -Dapksim.prewarmShaders=record APP.apk`,
visit the screens you care about, then close the window or send `quit`. A crash, a nonzero exit
or `quit fast` leaves the previous profile untouched. Next time run
`apksim --jvm -Dapksim.prewarmShaders=true APP.apk`. Look for the number of pipelines and the time
spent warming them in the launch log. This can delay the first frame. It is off by default.

Recording replaces the profile for that APK build in the local cache. It saves up to 32 frequently used
shader sources as plain text, without input images or uniform values. Use it only if you can keep those
sources locally. A missing profile falls back to compiling as needed.
