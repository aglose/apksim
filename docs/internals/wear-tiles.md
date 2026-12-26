# Wear OS tiles and widgets

A tile is not a screen of the app. The app has a `TileService` that answers a request with a layout, and on a watch the
system UI, another app, binds it, asks, and draws the layout with a renderer the app does not contain. apksim has no
system UI, so an app's tiles could not be seen at all. Issue 1052.

A Wear widget (Glance Wear, `androidx.glance.wear`) is the same idea with other parts: a `GlanceWearWidgetService` answers with a
Remote Compose document, which the watch plays. The `tile` command shows both; "Widgets" below has what differs.

## Parts
- `WearTiles` (runtime): the `tile` command, finding the app's tiles in its manifest, and `TileActivity`, the screen a
  tile is on. Nothing loads it before the command is used, and an instance without it pays nothing.
- **The tile host** (`wear-tile-host/`, built by `scripts/build-tile-host.sh` into `work/runtime/wear-tile-host.apk`,
  1.4 MB): an APK of ours with `TileView`, over androidx.wear.tiles and protolayout-renderer, and `WidgetView`, over
  glance.wear:wear-core and Remote Compose's player. Each binds the service, speaks its AIDL and draws; `ServiceView` is what
  they share (binding, the wait for an answer, the gap between updates, the failure text). `-Dapksim.tileHost=FILE` names
  another file. `WatchView` is the third, for "A watch's own renderer".

## Why an APK of its own
The renderer needs the protolayout classes. An app has some of them, in the version it was built with, and a release build
has only the ones it uses, renamed by R8. A host that calls the app's classes by reflection therefore works for debug
builds and fails for the APKs people ship. (Home Assistant's release APK keeps the names `TileProvider` and
`TileRequestData`, but not what it does not call itself.)

So the tile host is loaded as a device loads the system UI: its own code and resources, seeing nothing of the app. Its
loader is a `PathClassLoader` over the APK with `SystemLoader` as parent (translator-and-caches.md "Code loaded at run
time", whose class cache keeps it). Both sides are in one process, but each one's `asInterface` finds a local binder of
the wrong class and makes a proxy, so every call crosses as a parcel, with the wire format of the library.
Images a tile names by resource id come from the app's resources, all else from the host's. `DexLoading` takes the host
for one of the system's files, so an app that targets API 34 does not stop it for being writable.

## What a tile gets
- Bind, `onTileAddEvent`, `onTileEnterEvent`, then the tile request with the device's size, density, font scale, shape and
  the renderer's schema version, and the resources request when the tile's `resourcesVersion` is a new one, or none when the
  tile brought its resources along (`ProtoLayoutScope`).
- `LoadAction`: a new request with the clicked state. Later requests keep its values but not the id of the click, as an app
  that acts on the click would do its work again on each refresh (androidx's own viewer sends no state at all then).
- `LaunchAction`: the activity starts above the tile, which gets the leave event, and Back returns to it (enter). A tile's
  `PendingIntent`s are sent.
- Values bound to the tile's state or to the time, which the renderer keeps up to date from a `StateStore` of the tile's own.
  Without one it has no pipeline for them and draws each one's static value, with no word of it.
- The timeline's entry for the current time, drawn again when the next one is due, and a new request after the tile's
  freshness interval.
- `TileService.getUpdater(context).requestUpdate(...)`: the library binds `androidx.wear.tiles.action.BIND_UPDATE_REQUESTER` of
  the system UI's package, which `WearTiles` answers through `ExternalBinders` from the first `tile show` on, by the wire
  format (the interface has two calls and the tile host has no part in it). The tile shown is asked for again, also when an
  activity is above it. A request already out is answered first and updates come a second apart (`TileView.update`), as an
  app may ask for one while it answers. How far apart a watch keeps them was not measured. For any other tile there is
  nothing to do, as `tile show` asks for it.
- Showing another tile, or Back, sends leave and unbinds, no more: the user still has the tile, and an app may delete its
  settings when one is removed. It keeps its id, and the add event is sent the first time only. `tile remove` is the user
  taking it away.
- **A failure is shown.** A tile's service that returns a failed future answers nothing (its library logs it, tag
  `TileService`; one that throws from `onTileRequest` itself crashes the app, as the library does not catch it). After 10 s the screen says "Tile error: no answer to the tile request...", `tile` answers it
  too, and stderr has it. So is a layout the renderer refuses: `renderLayoutAndAttach`'s future fails for one, where
  `renderAndAttach`'s, the documented one, succeeds with nothing drawn.

- **A tile host that does not work is not the app's crash.** One cut short, or built for another apksim, puts the reason in
  the same places, the app's run goes on, and the next `tile show` loads the file again.
- `tile show` waits behind the input answered before it, as `open` does (`Host.startsActivity`).

`TileActivity` is registered with the PackageManager when a tile is first shown, and with
`FLAG_HARDWARE_ACCELERATED`: without it the window is a software one, which as on a device does not clip to outlines, and
every rounded button was square.

## Widgets
- `tile list` marks one with `widget`. Its service usually answers the tile action too, for a watch that knows no widgets; it
  is listed once, and shown as a widget.
- `tile show COMPONENT [large | small | tile]` picks the container (types 1, 2 and 0, as a tile's place). Without one it is the
  `preferredType` of the widget's metadata, and one whose metadata is missing or wrong is a "Tile error: its metadata names no
  container". The container is not checked against those the metadata lists.
- **Sizes** are those of the watch's own renderer (1.6.1, from Wear OS 7.1's emulator image), measured to the pixel or two at
  thirteen round screens of 180 to 240 dp. As drawn, in dp:

  | Container | Width | Height | Where |
  |---|---|---|---|
  | `large` | 0.896 of the screen | 128, or 112 on a screen below 225 | the middle |
  | `small` | 0.896 of the screen | 88 | the middle |
  | `tile` | 0.8 of the screen | 0.8264 of the screen - 57.5, or - 53.5 below 225 | 0.1736 of the screen above its bottom |

  The app is told 8 dp less on each side, the padding (large is 112 or 96 high to it), and corners of 26 dp. The document draws
  all of that itself, as it does its background.
- Above one in a tile's place is its name, on one line that starts 31 dp down (29 below 225): the service's label, or the app's for
  one without. Content may carry a `widget_title`, but the renderer does not read it.
- Renderer version: the app is told Glance's `SAFE_FALLBACK_VERSION`, 1.6.0, with which the library writes only the 117
  operations every watch has, and an app that uses a newer one sees what its library does about it on such a watch.
- **Operations**: the player is given the 133 that the 1.6.1 renderer takes in a Glance Wear document (`WidgetView.WATCH_OPERATIONS`),
  and a document with any other is a "Tile error" that gives its code (the names are in Remote Compose's `Operations`). That
  renderer lists 138, but five only for documents of other profiles (`TEXT_SUBTEXT`, `MATRIX_FROM_PATH`, `BITMAP_TEXT_MEASURE` and two
  that draw bitmap text), and with one of them it draws nothing. Left to itself, the player goes by the profiles a document names. It
  does not know Glance Wear's, and so refused seven of the 133 (text on a circle, `CORE_TEXT`) and drew two that the renderer
  lacks (`PATH_COMBINE`, `MODIFIER_GRAPHICS_LAYER`). It cannot read two more (`LOAD_BITMAP`, `MATRIX_SET`), which nothing in AndroidX
  writes. A document whose header asks for the unified pointer input gets `MODIFIER_MULTI_CLICK` from the player whatever it is
  given. A newer renderer has a few more operations, which are to be added when the emulator image has it.
- **Numbers inside a click**: a document may declare the numbers its clicks send inside a click's own actions. A watch loads
  them; the player loads only the texts there, and every click then sent the first `PendingIntent`. `clickNumbers` finds them and
  adds them to the document's own operations, which are loaded.
- Bind, `onAdded` the first time, then the widget request. A click whose action is a `PendingIntent` sends the one the content
  brought for it. Back or another tile unbinds; `tile remove` sends `onRemoved`
  and unbinds when the app has answered it, or after 10 s, as unbinding ends what the service still runs. A widget has no enter and leave events: its
  library's batches of visible events (`onEvents`) are not sent.
- **Updates**: `triggerUpdate` and `triggerUpdateAll` ask `com.google.wear.services.tiles.TilesManager` which widgets the user has,
  then bind `androidx.glance.wear.action.BIND_UPDATE_REQUESTER` of the system UI's package and send the new content, which
  is played with no request (`renders` goes up, `requests` does not). With developer options on (`adb shell settings put
  global development_settings_enabled 1`) the library asks for a tile update instead, the path tiles have, and the widget is
  asked for again. Content sent after a failure takes the failure's place. `TilesManager` lists what `tile show` added and nothing before that; apksim has it because
  `Sdk` already says that wear-sdk is there, and an app that found no manager in it would crash.
- A widget whose `provideWidgetData` throws crashes the app, as its library does not catch it. One that is too large, or never
  returns, ends in "no answer to the widget request" after 10 s.

## A watch's own renderer
A watch draws tiles and widgets with a package of Google's, `com.google.android.wearable.protolayout.renderer`. With
`--jvm -Dapksim.tileRenderer=FILE`, FILE being that package's APK, the `tile` command draws with it. The default is the
libraries above, and without the option nothing of this is loaded.

**Bring your own.** The APK is not in this repository, in a release or in an image, and must not be: it is Google's. From a running Wear
OS emulator (API 37.2 was tried) whose CPU is the computer's:

```bash
adb pull "$(adb shell pm path com.google.android.wearable.protolayout.renderer | cut -d: -f2 | tr -d '\r')" renderer.apk
./apksim --device watch --jvm -Dapksim.tileRenderer=renderer.apk app.apk
```

- **How:** the watch's system UI does not start that package but loads its classes, and talks to them through interfaces that keep
  their names and have an API version (`...prototiles.renderer.ProtoTilesManager` and those beside it). `WatchView` does the
  same by reflection, in a loader that sees neither the app nor the tile host. The renderer then binds the app's service,
  asks, draws, and asks again by itself.
- Widgets are played by a native library in the APK (`libtiles_renderer.so`), not by AndroidX's player: hence the CPU. The
  renderer leaves that library to its caller where `Build.FINGERPRINT` is Robolectric's, so `WatchView` has it loaded, by the name
  a property of theirs takes.
- The system UI tells an app itself that a tile or a widget was added or removed, so `WatchView` binds the service as well.
- **A failure is shown** here too. The renderer only logs one, so `WearTiles.problems` reads its log lines that name the
  tile and have an exception, and its dump (`ProtoTilesManager.dump`) says when it last asked, was answered and drew. `WatchView`
  looks at both after a refresh, a click, an update it was asked for or a layout, until nothing is out: always looking would keep `settle` waiting.
- The APK is loaded once in a process: relaunch after changing it. On a Mac, keep it out of the folders the sandbox closes
  (`~/Documents`, `~/Desktop`).
- `tile` answers `shown by the watch's renderer renders=N`. It counts no requests, as those are the renderer's.

What differs from the default, seen on the fixture and the apps below:
- An app's update requests are spaced as on a watch: one that asks in each answer was drawn again after about 20 s, not 1 s. Such
  an update carries no state, so what a click gave the tile is gone, where the default keeps it.
- An app that targets API 36 or later hears of enter and leave from a job of the system UI's, which does not run here: it never
  hears of them. One that targets 35 does.
- A widget's document is drawn by the watch's own player. One with an operation it lacks is a "Tile error" here too, without the
  code: that player says nothing and draws nothing, but throws when it is asked for its texts, which `WatchView` does first.

## Checked
- `scripts/wear-tile-check.sh` on the fixture's `CounterTile`, `ClockTile`, `BrokenTile`, `DeepTile` and `EagerTile` (`testapks/wearapp`,
  built with an older tiles library than the host on purpose): events, both actions, the state, a text bound to it and one to the time, an image of the app's, round corners, a timeline's second entry, the failures.
  And on its `CounterWidget`: the three containers' sizes, a click that opens an activity, one whose number is declared inside another click, one whose receiver updates the
  widget, added and removed, and from screenshots of the large container and
  the one in a tile's place where it is, its corners, text and name. On its `LateWidget`: no metadata, no answer, and content sent
  after that. On its `NewerWidget`: an operation that a watch does not have. In `ci-smoke.sh`'s part `wear` (the `linux-minified` job and the arm64 `app` leg).
- By hand, unmodified: Home Assistant's release APK for Wear OS (2026.12.3, R8), all five tiles, signed out: each draws, its
  button opens the app and Back returns.
- By hand: a debug build of Google's `WearTilesKotlin` sample (Material 3 tiles), all 18 draw, with their images.

- By hand, widgets: Google's `WearWidget` sample (glance.wear alpha19), debug and shrunk by R8: both draw, and the shrunk
  one's weather broadcast updates the widget. android-simulator's seven sample widgets (alpha25) draw.

- The watch's renderer (1.6.1, of Wear OS 7.1's image), on Linux x86-64 and an Apple silicon Mac: `WEAR_TILE_RENDERER=FILE
  scripts/wear-tile-check.sh`, which CI does not run, having no such file. By hand on Linux: Home Assistant's five tiles and
  `WearTilesKotlin`'s 18 against the default, pixel by pixel.

## Not done
- The watch's renderer: health data and ambient, its previews, a version other than 1.6.1, and a failure of a request it makes by
  itself (a freshness interval), which leaves the content as it was, as on a watch.
- The Mac app, the Linux image and the releases do not ship the tile host: it needs a source checkout and an Android SDK.
- Health data for a tile's dynamic values (heart rate, steps), `onRecentInteractionEvents` in batches (the library makes
  them of enter and leave), the ambient state, a carousel of tiles, tile previews, complications.
- There is one stack, and the tile's screen is on it, where a watch has it in another app's task. So an activity the tile
  opens that is `singleTask`, or started with `CLEAR_TOP` or `CLEAR_TASK`, and already runs below the tile closes the tile
  on its way to the top, as it does any activity above it (`Host.deliverToRunning`): Back does not return to the tile, and
  `tile` says `no tile`. With `--no-activity` nothing runs below it.
- After `kill-restore`, or a replay that starts with a tile on the screen, the tile comes back, asked for anew, but its
  activity has the app's theme and the standard launch mode, as a new JVM has not registered it, and the state a click gave the
  tile is lost. The next `tile show` registers it.
- Not tried: animations in a tile or a widget.
- Widgets: visible events, live values from the watch (heart rate, steps), a renderer newer than 1.6.0, and a comparison
  of the drawing with a real watch. When the player fails while it draws a document it shows a red triangle and prints why, and `tile` still says `shown`.
- The tile's screen is an activity of the app's process here: its `ActivityLifecycleCallbacks` see it, and
  `ProcessLifecycleOwner` calls the app visible, which on a watch they do not. A state the tile was given by a click is lost
  when the activity is made again (a new locale, font scale).
- `tile` in a test run (`--instrument`), which has no control channel of its own.
