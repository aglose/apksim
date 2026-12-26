# A watch's own screens

Behind an app on a watch are screens of the system: the watch face, and the list of apps. apksim had a still picture there
("Home screen", a tap brings the app back), so nothing could be tapped, read by `nodes` or reached with the crown. With
`--launcher` on a watch those screens are real ones. Issue 1052.

## What it does
- `WearHome` (runtime): the watch face (time and date, no app's face) and the list of the app's launcher activities.
- `DeviceControls.hide` shows it where `home` led to the still picture: `home`, Back on the last activity, KEYCODE_HOME.
- The crown's button (`key STEM_PRIMARY`) goes to the face from an app and from the list, and to the list from the face, as
  the Pixel Watch guides describe it. The app no longer gets that key. Without the option it does, as before.
- Back goes from the list to the face, and does nothing on the face. `rotary` scrolls the list.
- A tap on an app: a task that is there comes to the front as it is, whichever activity started it. A singleTask activity in it gets the
  intent and finishes those above it, and a singleTop one on top gets it, as a device's launcher has it. An activity with a
  `taskAffinity` of its own starts, and the task behind it stays stopped. apksim has one stack, so a task is the
  activities from one that was started as NEW_TASK with another affinity up to the next such one; they move to the top together.
- The last activity finishing leaves the process running behind the face, where apksim ends without the option. So does
  `--no-activity`, which starts at the face.
- `launcher` answers `app`, `face`, `apps` or `tiles` (`home` or `lock` when the still picture is up); `launcher face|apps|tiles` goes there.
- `lock` still shows the still picture, over the face too, and `unlock` leads back. `device phone` brings the app back, as a phone has no such screens.

## Tiles
A swipe to the left on the face, or `launcher tiles`, leads to the app's tiles and Wear widgets (`WearTiles.carousel`): all of them, in the order of `tile list`,
which has the widgets last. A
swipe goes to the next or the one before, and before the first is the face. `tile show` puts one there too and needs no activity for it, so
the app is stopped behind its tile as on a watch, and `ProcessLifecycleOwner` says so. `tile remove` takes one out until `tile show` names it.

- The tile is bound and entered when it is on the screen, and left and unbound when it is not. The next ones are not asked for ahead.
- What a tile starts comes to the front. Back out of the app's last activity leads to that tile, `home` and the crown to the face.
- A swipe is told from a tap in `WearHome.Root`, before the tile sees its end, and the tile gets a cancel: a button would take it for a click.
- The drawing is the tile host's (wear-tiles.md), so this too needs a source checkout. Without one `launcher tiles` says so, and a swipe shows it.

## Why a window and not an activity
It is a window over the stopped activities, of the application's WindowManager. An activity of apksim's in the app's stack would be in
`dumpsys`, in ActivityLifecycleCallbacks and in ProcessLifecycleOwner, which would then say the app is in front while
the user looks at the watch face. As it is, the app sees what it sees for `home` without the option: onUserLeaveHint, onStop,
TRIM_MEMORY_UI_HIDDEN. Host draws it and sends it input as any window, so `shot`, streams, recordings, `settle`, `tap-text`
and UiAutomator (package `com.android.launcher3`) need nothing of their own.

Hence two questions in `DeviceControls`: `hidden()` (nothing is drawn, a tap brings the app back) and `away()` (the
activities are stopped behind a system screen). Code that arranges the stack wants `away()`.

The property is `apksim.wearHome`: `apksim.launcher` is the app's launcher activity (`AppInfo`).

A dialog the stopped app shows (from a late callback) is hidden with its activity (`Host.windowAdded`), or it would be drawn
over the face.

The flight recorder takes no checkpoint behind these screens: a replay starts with the app in front, so it starts before
the recorded `home`.

## Checked
- `scripts/wear-home-check.sh APK OUT [IMAGE]` (`ci-smoke.sh`'s part `wear`), with the fixture's `LifeActivity`, which shows the
  callbacks it got, and `OtherActivity`, of another affinity. Also a swipe to the tiles without the tile host.
- `WEAR_TILES=1 scripts/wear-home-check.sh`: swipes, also over a tile that is all one button, an activity a tile starts, `tile show` and `tile remove`;
  a widget after the tiles, a swipe over its button, and its container after an activity it opened.
- Home Assistant's released Wear APK, signed out: the first three of its five tiles, by swipes, on an earlier version of this; the list shows its two launcher activities, and a tap returns to where it was.
- `apksim replay` of a recording with `--launcher`: the frames of the face and of the list are the same.
- No watch was compared. The crown's button follows Pixel Watch guides; other makers let the user assign it.

## Not done
- Ambient on the face: `ambient on` reaches the app's activities only.
- Notifications, ongoing activities, the app's own watch face.
- A tile's state (what its buttons counted) is lost when it is swiped away or an activity it started is in front. A watch keeps it.
- A widget reached by a swipe is in the container it prefers. One that `tile show` put in another is in that one again when Back leads to it.
- `lock` over one of these screens leads back to the app after `unlock`, not to that screen. `tile show` behind the lock screen is an activity,
  as without `--launcher`.
- Tiles do not follow the finger, and nothing says which of them is shown.
- A swipe to the right on the face, one up and one down.
- Recents: one stack holds every task, so an app started from the list is above the one it left, and Back from it leads there.
- `serve`, `beam` and `mcp` do not take the option.
