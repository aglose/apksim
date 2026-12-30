# Wear OS watch faces

A watch face is a live wallpaper with a second service beside it. The system binds the app's `WallpaperService`, gives its engine a surface, and
over androidx's `WatchFaceControlService` tells it what a wallpaper does not know: whether the watch is ambient, where it is tapped, the user's
style and the data of its complications. apksim has no system UI, so an app's watch face could not be seen.

## Parts
- `WearWatchFaces` (runtime): the `watchface` command, and `FaceActivity`, the screen the face is on. It is an activity on the app's stack with a
  `SurfaceView`, so input, screenshots and the home screen work as for any other. Nothing loads it before the command is used.
  With `--launcher` the face is the watch's own instead, and no activity (wear-home.md, "Watch faces"). `Shown` is the face in both.
- `FaceClient`, in the tile host's APK (wear-tiles.md "Why an APK of its own"): the control service's client, over
  androidx.wear.watchface:watchface-data. Every call crosses as a parcel, so a face that R8 has shrunk works.

## How a face starts
1. The client binds the control service and asks for the interactive face of an id of ours. There is none, so the answer is to come later.
2. Only then is the wallpaper service bound and attached. The engine it makes looks for such a request and becomes that face; an engine made first starts
   as a face nobody has asked for, with the style it had last.
3. The engine has no window. It is given the view's surface by the fields `WallpaperService.Engine.updateSurface` sets, then told of it and shown.
   Later it is told of its visibility when that changes, and that the surface is gone, also when it is destroyed with it.
4. The face reports itself to the client, which reads its style schema and its slots.

The client's calls are made from a thread of its own: the face runs them on the main thread and has the caller wait, as from another process.
That thread also releases the face, as the client is closed. A face that reports itself only after that, as one that was taken away while it loaded, is
released then.

## What a face gets
- Ambient mode from `WearableActivityController`, as an activity (control-commands.md `ambient`), and a tick a minute. A touch while ambient
  wakes the watch, and the face does not hear of it. A face learns as it is made whether the display asks for burn-in protection or low-bit drawing, so
  `ambient on burnin` makes it again.
- Down, up and cancel of a touch. A tap on a complication sends the data's `PendingIntent`, which the face does itself.
- Each slot's first default source that is in the app, with the type the face names for it. Without one, the watch's own that it names (wear-complications.md "The watch's own"). `set` puts another of the app's, or one of the watch's, there, with a type both have. The data comes from
  `WearComplications` (wear-complications.md), so a face's complications are updated as that says. A source knows the slot by one id for as long as the app runs, whatever is in the slot
  and however often the face is made again: androidx documents it as unique for the face and the slot. A copy of the watch's own face, over the lock screen (wear-home.md), has ids of its own.
- Only a slot that is on has a source. When the style switches one off, its source is deactivated and asked for nothing more, and when the slot is on again the source is
  activated again. A watch does so: androidx tells it the slots that are on (`setActiveComplications`), and documents `onComplicationDeactivated` for the others. `set` checks what it is given
  for a slot that is off, and keeps it for when the slot is on.
- The style: `style SETTING=OPTION`. The style and the slots are remembered for each face until `remove`, also when a
  change of the language or the font size makes the screen again; not over a restart.
- Not visible while another screen covers it. The same face shown again comes back as it was; another one replaces it.

An app without the control service (the older library's `CanvasWatchFaceService`), or whose control service has not
answered for the face in 20 s, gets only the wallpaper half, and `watchface` says `no control service`, or `its control service gave no face in 20 s`. Such a `CanvasWatchFaceService` is drawn. An androidx face
without its control service, which no app should have, stays black.

A face that throws as it is made ends the app, as the uncaught exception it is. A tile host that is missing is an error of `show`, and one that does not work is
in `watchface`, until it is built again.

## Faces in the Watch Face Format
Such a face is an APK with XML and pictures and no code. A watch draws it with a runtime, an app of its own with a wallpaper service
(category `RUNTIME_WATCH_FACE_SERVICE`) that is told the face's package. apksim has no such runtime and supports none by name. `watchface show FACE.apk`
has the face drawn by the app itself, if it has a service of that category, or else by a plugin's package beside the app (below). A runtime that asks for more than the Wear SDK and androidx have must bring it.
The fixture has a small one of its own, `FormatFace`, which draws no more than the background and a bar:
```bash
(cd testapks/wearapp && ../composeapp/gradlew :watchface:assembleDebug :formatface:assembleDebug)
./apksim --headless --device watch --no-activity --control 7400 testapks/wearapp/watchface/build/outputs/apk/debug/watchface-debug.apk
python3 scripts/drive.py 7400 "watchface show $PWD/testapks/wearapp/formatface/build/outputs/apk/debug/formatface-debug.apk" 'wait 3000' watchface 'shot face.png'
```
- `watchface show FACE.apk`, whose path may have single spaces, copies the APK into the data slot (`watch-faces/PACKAGE-SHA256.apk`), makes the package manager know it and has the runtime draw it, over the
  same two services as any face. Styles, taps, ambient mode and the slots are as above. An APK with other contents is shown as a new one, also with the size and
  the time of the one before, and the copy of the package's earlier build goes.
  The screen's intent and state name the file only, not its folder: a recording's checkpoint has the copy, and the replay has it in a data slot of its own.
  The copies stay in the slot, after `remove` too, so a recording holds every such face the slot has shown: erase the app's data (`--fresh`) before one to be shared.
- `getResourcesForApplication` of another package has the resources of its own APK (`ShadowSimPackageManager`): Robolectric gives empty ones for any
  package but the app's.
- A runtime may animate from a Choreographer on a thread of its own. That such a one has frames is `ShadowSimDisplayEventReceiver`'s doing (robolectric-overrides.md);
  without them a sweeping hand moves once a second and the way to ambient stops half way.
- **From a plugin** (`--plugin`, external-binders.md "Local service plugins"): `watchface show` takes the app's own runtime if it is one, else that of any other
  package. There is no interface of apksim's for it, as Android has one: a plugin adds the package with `addPackage`, and with `addBoundService` its wallpaper
  service of the category `RUNTIME_WATCH_FACE_SERVICE` (androidx's `WatchFaceRuntimeService` is the class to extend) and androidx's `WatchFaceControlService`, whose
  matchers look at the intent's package as Android does. The wallpaper service's matcher has to take the explicit intent for its component too, as that is what
  binds it: with the category alone the face is found and then fails to bind. The plugin creates the services itself: `attach`, `onCreate`, then `onBind`.
  Code in a plugin's JAR sees none of the Wear shared libraries that apksim stands in for (the Wear SDK), and an APK that the plugin loads does. A plugin can bring its own
  copies of any library class: they come before apksim's, for such an APK too.
  So a tool with its own player for the format shows faces beside any app, or with the face itself as the app (`--no-activity`, as it has none). `scripts/format-runtime-plugin/Runtime.java` is a small one.

## Checked
- `scripts/wear-watch-face-check.sh` on the fixture's `PlainFace`, in `ci-smoke.sh`'s part `wear`. The face draws what it was told: that it was
  hidden, and that an ambient screen asks for burn-in protection. A style switches one slot off and another on, and the sources hear of it. The update of a complication is asked for in both ways (wear-complications.md).
  The app's `LateControl` holds a face back until it was taken away, and the check wants it asked to be released: its engine is gone by then and has
  dropped it anyway. That a face which takes longer than the 20 s, whose engine stays, is let go was read in androidx's code.
  `BareFace`, a wallpaper without androidx, prints what the engine is told, and `CountComplication` the ids it is told.
  That one also answers late while another source takes its place in one of two slots: the update reaches the other only.
- By hand: the ambient time moves on after a minute (that needs the tick), a face that throws as it is made (exit 10), and a small `CanvasWatchFaceService`
  of the older library: drawn, and again after `home`.
- By hand: a debug build of Google's `WatchFaceKotlin` sample, unmodified (its last version before it was removed from wear-os-samples): it is drawn,
  its three settings change it, one of them a range, and ambient mode has its outlined hands. A release build shrunk by R8 works the same (the sample needs a keep rule for the
  `ComplicationDrawable` that only its XML names, or its own code fails).
- By hand: `kill-restore` brings the face back, with its default style and sources.
- The Watch Face Format, in the same check: `FormatFace`, the fixture's runtime, draws `testapks/wearapp/formatface`, which has no code, and a copy of it with another
  colour and the same size and time. A recording that begins with the first is replayed.
- `scripts/format-runtime-plugin-check.sh`: the same face, with `FormatFace` as a plugin's package beside the tile fixture, which has no runtime. With FORMATFACE.apk as the first argument too, the face is the app. Another build of it at the path
  it was launched from is refused, as apksim runs the first one still.

## Not done
- A replay begins with the face's default style and sources, as a restart does: a checkpoint has not what the user chose before it. And a `watchface show FACE.apk`
  after the checkpoint needs the file where it was, as the recording has only its path.
- Complications of other apps, and those of the watch that wear-complications.md lists as not done: their slots stay empty.
- A photo of the user's for a face that takes one, the heart rate a face in the Watch Face Format can show (not tried), and installing one from an app (Watch Face Push).
- The watch face side of the Wear SDK's `AmbientManager` has no automatic check. No runtime but the fixture's is tested.
- A value of a style that is no text is listed as its size, and cannot be chosen.
- The editor and a face's configuration activity, headless instances (previews), and the accessibility labels a face gives.
- Ambient, taps and styles for faces without the control service: the older library's own messages are not sent.
- A face drawn with OpenGL (`GlesRenderer`) was not tried.
- `settle` does not end on a face that draws each second: use `wait`.
- `watchface` in a test run (`--instrument`).
