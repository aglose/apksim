# Android XR headsets

`--device xr` is a headset: the display is the Home Space panel (1024 x 640 dp at 320 dpi, the Android XR emulator's), and
an app of Jetpack XR (SceneCore, ARCore for Jetpack XR, Compose for XR) that asks for Full Space has its panels in a room
in front of the screen. The app brings those libraries itself. What the headset brings is here: its system library, its
OpenXR runtime and its compositor. On any other device an app sees no headset, and its Jetpack XR
runs in the plain way it has for phones; one that calls its natives all the same gets an UnsatisfiedLinkError.

## What the app sees
- **Features** (`SystemFeatures`): `android.software.xr.api.spatial` and `.openxr`, with the input ones.
- **Build.FINGERPRINT**: Jetpack XR takes "robolectric" for no headset. A launch has `apksim/headset`; a test run keeps
  the field, for Compose's test idling, and only reads in `androidx.xr` see the other (`TestActivities.xrFingerprint`,
  called by the translator), so an app shrunk by R8 may get no session in a test run.
- **`com.android.extensions.xr`** (`runtime/src/main/java/com/android/extensions/xr`): the system library, version 1 of
  its API. The library uses the newer `android.extensions.xr` only from version 2 on. Most classes are plain values;
  `XrExtensions`, `Node` and `NodeTransaction` are the doors to `XrScene`.
- **Natives** (`XrNatives`): Jetpack XR's own `.so` files need the headset's OpenXR loader, so they are not loaded. The
  translator gives the native methods of its packages a Java body that asks `XrNatives`, by class name, which R8 keeps
  for a class with natives. `Perception` answers those about the room; those of the 3D renderer (Impress) get numbers for
  what they make, are told that what they load is loaded, and nothing is drawn.
- **WeakReferences** the app makes hold on for 5 to 10 seconds (`TestActivities.weakly`, `XrNatives.hold`): after R8
  nothing else holds the owner of the library's `StubProcessLifecycleOwner` registry, and the JVM collected it before the
  message that resumes it, which ended every shrunk app as it opened its session. The translator puts the call in every app, since a
  translated class is shared by all that have the same one; on another device it is one check.

## The scene (`XrScene`, `SceneNode`)
A session per activity, whose space an activity made again for a change of configuration keeps, as it was left once the one before had stopped (one created from saved state may ask for Full Space in its `onCreate` or `onResume`): the root node, the window's node, and the tree below them. A transaction's changes are applied
together, on the thread that applies them. A panel is a `SurfaceControlViewHost`'s view: Robolectric has no input channel to give such a
window, so adding it failed for any app (`ShadowSimWindowlessWindowManager`).
- A node that was never told whether it is visible shows nothing itself and does not hide what is below it: the rows and
  columns of Compose for XR are such nodes. An entity without a parent is in no scene, so its panel is not shown.
- 1000 dp are a metre. `Host.rootViews` lists the panels in the window's place, the far ones first; each is drawn through
  its own matrix (`HwRenderer`), and `nodes`, `tap-text` and touches go through the same one, so a panel seen from the
  side is pressed where it is seen. Bounds are the rectangle around the turned panel.
- A touch gives its panel the focus, and keys go there; `xr focus PANEL` does too, and takes it from the panels it hides. One in the room, on no window, reaches no window. A menu that
  reaches over its panel's edge is still on that panel, and a dialog of the activity is where its main panel is or, hidden
  by the app, would be. Back on a panel is the activity's `onBackPressed`, as the
  library's own callback has it.
- State, visibility and transform callbacks tell the app what changed. `requestFullSpaceMode` is granted to the activity
  in front only, and `android.window.PROPERTY_XR_ACTIVITY_START_MODE` is followed, as is
  `createBundleForFullSpaceLaunch` for an activity the app starts.

## The room (`Room`, `Perception`)
A floor 1.2 m below the origin, three walls and a table, drawn as lines and given to the app as planes with their
labels. Hit tests against them are answered. Anchors stay where they are put; a persisted one is written to the data slot (`xr-anchors`) and
found by the next launch. The head is where `xr head` put it, 1.5 m in front of the origin at first. It is not the
screen's view, which `xr view` turns, so a picture can show the panels from the side while the app thinks it is looked at
from the front.

## `xr`
`xr` (the space, panels and view), `xr info` (JSON), `xr space home|full`, `xr view [YAW] [PITCH] [DISTANCE]`,
`xr focus PANEL|none` (one panel alone, filling the screen: the way to read a small one), `xr guides on|off`,
`xr passthrough 0-1`, `xr head X Y Z [YAW] [PITCH]`, `xr move PANEL X Y Z`, `xr resize PANEL W H` (metres; only a panel
the app lets the user move or resize, which hears a start, a middle and an end), `xr anchors [clear]`, `xr reset`. Without
a headset it is an error.

## What was checked
`scripts/xr-check.sh APK OUT [IMAGE]`, part `app` of `ci-smoke.sh`, on `testapks/composeapp/xr`'s `minified` build
(SceneCore and ARCore for Jetpack XR 1.0.0, Compose for XR 1.0.0-rc02): Home and Full Space, panels pressed and typed in
from the front and the side, move and resize, passthrough heard by the app, activities started in Full Space by the options and by the manifest, both made again there, also after `setIntent` and `process-death`, the focus after `xr focus`, planes, head, an anchor, a spatial row with an orbiter, Back, and pixels.
The debug build was run by hand. Nothing was compared with a headset or the Android XR emulator: the default sizes, the
metre and the room are this device's own.

## Not done
- An app that makes a Jetpack XR `Session` on a phone: the library takes apksim's Build.FINGERPRINT there for Robolectric
  and throws "Neither ARCore nor SceneCore are available", where a phone's answer has not been looked at.
- Full Space in a test run (`--instrument`): the activity in front is `Host`'s, which such a run has not, so
  `requestFullSpaceMode` answers "not allowed" there.
- 3D: glTF models, meshes, stereo or spherical video (`SurfaceEntity`) and environments are not drawn. An app is told
  they loaded. Spatial sound has not been tried.
- Hands, eyes, faces, depth, objects, images, QR codes and geospatial tracking: configuring them fails, as on a device
  without them.
- Dragging a panel by its frame with the pointer (`xr move` does it), an activity in a panel (`ActivityPanelEntity` stays
  empty), depth between panels that cut through each other (the nearer centre is drawn last).
- The mouse wheel, `uiautomator dump`, the inspector and the screen reader take a panel's own coordinates, not the
  screen's; UiAutomator in a test run has not been tried.
- A dialog over a main panel that the app resized is placed as on the whole display.
