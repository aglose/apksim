# Wear OS watch faces

A watch face is a live wallpaper with a second service beside it. The system binds the app's `WallpaperService`, gives its engine a surface, and
over androidx's `WatchFaceControlService` tells it what a wallpaper does not know: whether the watch is ambient, where it is tapped, the user's
style and the data of its complications. apksim has no system UI, so an app's watch face could not be seen.

## Parts
- `WearWatchFaces` (runtime): the `watchface` command, and `FaceActivity`, the screen the face is on. It is an activity on the app's stack with a
  `SurfaceView`, so input, screenshots and the home screen work as for any other. Nothing loads it before the command is used.
- `FaceClient`, in the tile host's APK (wear-tiles.md "Why an APK of its own"): the control service's client, over
  androidx.wear.watchface:watchface-data. Every call crosses as a parcel, so a face that R8 has shrunk works.

## How a face starts
1. The client binds the control service and asks for the interactive face of an id of ours. There is none, so the answer is to come later.
2. Only then is the wallpaper service bound and attached. The engine it makes looks for such a request and becomes that face; an engine made first starts
   as a face nobody has asked for, with the style it had last.
3. The engine has no window. It is given the view's surface by the fields `WallpaperService.Engine.updateSurface` sets, then told of it and shown.
4. The face reports itself to the client, which reads its style schema and its slots.

The client's calls are made from a thread of its own: the face runs them on the main thread and has the caller wait, as from another process.
That thread also releases the face, as the client is closed. A face that reports itself only after that, as one that was taken away while it loaded, is
released then.

## What a face gets
- Ambient mode from `WearableActivityController`, as an activity (control-commands.md `ambient`), and a tick a minute. A touch while ambient
  wakes the watch, and the face does not hear of it. A face learns as it is made whether the display asks for burn-in protection or low-bit drawing, so
  `ambient on burnin` makes it again.
- Down, up and cancel of a touch. A tap on a complication sends the data's `PendingIntent`, which the face does itself.
- Each slot's first default source that is in the app, with the type the face names for it. `set` puts another of the app's there, with a type both have. The data comes from
  `WearComplications` (wear-complications.md), so a face's complications are updated as that says.
- The style: `style SETTING=OPTION`. The style and the slots are remembered for each face until `remove`, also when a
  change of the language or the font size makes the screen again; not over a restart.
- Not visible while another screen covers it. The same face shown again comes back as it was; another one replaces it.

An app without the control service (the older library's `CanvasWatchFaceService`), or whose control service has not
answered for the face in 20 s, gets only the wallpaper half, and `watchface` says `no control service`. Such a `CanvasWatchFaceService` is drawn. An androidx face
without its control service, which no app should have, stays black.

A face that throws as it is made ends the app, as the uncaught exception it is. A tile host that is missing is an error of `show`, and one that does not work is
in `watchface`, until it is built again.

## Checked
- `scripts/wear-watch-face-check.sh` on the fixture's `PlainFace`, in `ci-smoke.sh`'s part `wear`. The face draws what it was told: that it was
  hidden, and that an ambient screen asks for burn-in protection. The update of a complication is asked for in both ways (wear-complications.md).
  The app's `LateControl` holds a face back until it was taken away, and the check wants it asked to be released: its engine is gone by then and has
  dropped it anyway. That a face which takes longer than the 20 s, whose engine stays, is let go was read in androidx's code.
- By hand: the ambient time moves on after a minute (that needs the tick), a face that throws as it is made (exit 10), and a small `CanvasWatchFaceService`
  of the older library: drawn, and again after `home`.
- By hand: a debug build of Google's `WatchFaceKotlin` sample, unmodified (its last version before it was removed from wear-os-samples): it is drawn,
  its three settings change it, one of them a range, and ambient mode has its outlined hands. A release build shrunk by R8 works the same (the sample needs a keep rule for the
  `ComplicationDrawable` that only its XML names, or its own code fails).
- By hand: `kill-restore` brings the face back, with its default style and sources.

## Not done
- Faces in the Watch Face Format, which are XML that a runtime of Google's draws.
- Complications of other apps and of the system (battery, date, steps): their slots stay empty.
- The editor and a face's configuration activity, headless instances (previews), and the accessibility labels a face gives.
- Ambient, taps and styles for faces without the control service: the older library's own messages are not sent.
- A face drawn with OpenGL (`GlesRenderer`) was not tried.
- `settle` does not end on a face that draws each second: use `wait`.
- `watchface` in a test run (`--instrument`).
