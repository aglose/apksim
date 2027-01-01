# AI glasses

Two ways to run an app's screen for AI glasses:
- `--glasses`: a phone with glasses connected. An app of Jetpack Projected (`androidx.xr.projected`) finds the device,
  starts activities on its display and hears of its battery, state and camera button. They run in the phone's process,
  beside the phone's screen. `glasses connect` and `glasses disconnect` do it while the app runs.
- `--device glasses`: the glasses' screen (450 x 394 dp at 160 dpi, no touchscreen, D-pad) as the only one, for a Jetpack Compose Glimmer activity launched on its own with `--activity`.
  It is no projected device: the library's own calls throw there "Provided Activity is not running on a Projected device".
  Night mode is its default at launch, unless `--appearance light`. A test run is always dark on it, as it does not read `--appearance` (`NightModeTest`); `device glasses` in a running app keeps the appearance it has.

Without either, nothing of it is made: `GlassesCore`, the virtual device and the renderer are not loaded, and the places in
`Host` and `TestActivities` that ask read one boolean (`Device.glassesConnected`), so the class `Glasses` is not loaded either.

## What the app sees (`GlassesCore`)
On a device, Glasses Core (`com.google.android.glasses.core`) makes a virtual device and answers two services. Here:
- **The device**: a `VirtualDevice` named `ProjectionDevice-...` with a display named `ProjectionDisplay`, as the
  library looks for them (Robolectric's `VirtualDeviceManager`), and the display categories `xr_projected` and
  `android.hardware.display.category.XR_PROJECTED`.
- **`IProjectedService`** (`androidx.xr.projected.ACTION_BIND`): battery, device state, input events and window flags. A
  permission request is allowed at once, after which the library asks on the phone, by the phone's own prompt.
- **`IEngagementModeService`** (`ACTION_ENGAGEMENT_BIND`): visuals and audio on or off.
- Both are written against the library's stable AIDL, version 1, by transaction number: the app has its own classes of
  it, which R8 renames. A stand-in system package has them (external-binders.md).

## The second display (`Glasses`)
- **Activities**: a start whose options name the display, or that a glasses activity makes without options, goes to a
  stack of the glasses' own; launch modes, `CLEAR_TOP`, results and Back work in it as in the phone's. The top of each
  stack is resumed, and each display has a focused window. `recreate()` keeps the display (`ActivityController.stayOn`).
  Disconnecting ends them, and one started for a result gives RESULT_CANCELED; `restart` and `process-death` end them too,
  where a device would bring them back after the latter. `Host.rootViews` leaves the glasses' windows out, so
  `nodes`, `shot`, touches and frames are the phone's.
- **Configuration**: Robolectric gives every activity the phone's. `configure` puts the display's size, density and input
  in the activity's own resources; the rest (locale, font scale, night) stays the phone's.
- **Drawing** (`Screen`): a renderer of its own draws every frame that is recorded, also when nobody looks. Drawing only
  for `glasses shot` lost the backgrounds of list items after the first picture: HWUI drops the display lists of
  Compose's layers when a frame that has them is recorded but not drawn. It shows a window as its traversal recorded it, so
  a view that invalidates itself in its `onDraw` draws once a frame.
- **Input**: `glasses swipe` and `tap` are strokes on the touchpad (SOURCE_TOUCH_NAVIGATION), which Glimmer turns into
  focus moves and clicks; `key` is the D-pad. The windows start out of touch mode whatever the phone is in.

## The `glasses` command
`glasses` (state and activities), `info` (JSON), `nodes`, `shot FILE.png`, `tap`, `swipe forward|backward|up|down`, `key
up|down|left|right|center`, `back`, `camera` (its button: to the app's listeners, else its input receiver), `battery LEVEL
[charging]`, `active on|off`, `visuals on|off`, `audio on|off`, `connect`, `disconnect`. On `--device glasses`, `nodes` and
`shot` are the usual commands. `settle` may never settle while a Glimmer item has the focus, which goes on glowing: use `wait`.

## What was checked
`scripts/glasses-check.sh APK OUT [IMAGE]`, part `app` of `ci-smoke.sh`, on `testapks/composeapp/glasses`'s `minified` build
(Jetpack Projected 1.0.0-alpha16, Glimmer 1.0.0-alpha22): a start on the glasses, both screens used at once, the battery,
camera button and visuals, the touchpad, the D-pad, Back, `recreate()`, a cancelled result, `restart`, disconnecting and connecting again, pixels, one draw a frame of a view that invalidates itself, and `--device glasses`.
Nothing was compared with glasses or their emulator. Newer versions of both libraries need a newer Android Gradle plugin.

## Not done
- A touchpad stroke that no view takes is not turned into D-pad keys, as Android does for a touch navigation device.
- The process ends with the phone's last activity, though one is still on the glasses.
- A change of the phone's configuration (night, locale, font scale) does not reach a running glasses activity.
- Test runs (`--instrument`): `--glasses` says that it does nothing there. A test's activities are Robolectric's, not `Glasses`'
  stack, and UiAutomator sees one display.
- The glasses' microphone, speakers and camera pictures: the list of audio devices is empty.
- A window on the Mac, `serve` and recordings show the phone alone; a replay connects the glasses and repeats the `glasses` commands, not checked.
- The activities on the glasses count as the phone's task (`finishAndRemoveTask`, `getAppTasks`).
- A start whose activity only declares a `requiredDisplayCategory`, without options, goes to the phone.
