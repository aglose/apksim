# A watch's own screens

Behind an app on a watch are screens of the system: the watch face, and the list of apps. apksim had a still picture there
("Home screen", a tap brings the app back), so nothing could be tapped, read by `nodes` or reached with the crown. With
`--launcher` on a watch those screens are real ones. Issue 1052.

## What it does
- `WearHome` (runtime): the watch face (time and date, or one of the app's own), the list of the app's launcher activities, and its notifications.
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
- `launcher` answers `app`, `face`, `apps`, `notifications`, `tiles` or `faces` (`home` or `lock` when the still picture is up); `launcher face|apps|notifications|tiles|faces` goes there.
- `launcher list` answers `1: PKG/.Activity "Label" ; 2: ...`, and `launcher open N|COMPONENT|LABEL` does what a tap on that entry does, from any of these
  screens and from the app, which is then left first. For a client that drives the watch without reading its screen.
- `lock` still shows the still picture, over the face too, and `unlock` leads back. `device phone` brings the app back; a phone has a home screen of its own (phone-home.md).

## Notifications
A swipe up on the face, or `launcher notifications`, leads to the list of what the app has posted, newest first (`WearNotifications`; the command also from an open one), and the face has
a dot while there is any. A tap opens one: its whole text, messages and picture, then Open (its contentIntent), its actions and
Dismiss. An action with a RemoteInput leads to a screen with its label, a field and its choices. Back goes up a level each time.

- They are drawn from the notification's extras, as a watch does. RemoteViews an app made for a phone's shade are not used.
- The actions are the WearableExtender's where it has any. A group's summary is left out when others of the group are there, and goes with the last of them.
- What a tap does is `Notifications`' own, so the screen and the `notifications` command do the same.
- The screens follow what the app posts and takes back (`WearHome.tick`, with `Notifications.tick`), not under a finger, and stay where they were scrolled to; Back from an open one leads to that place too. An open one is drawn again only for itself. One a reply is being typed on stays as it is,
  until its notification is gone. The manager is not loaded for an app that posts none.

## Ongoing activities
A workout, timer or call that `androidx.wear.ongoing` puts into an ongoing notification: the newest is at the bottom of the face with
its icon and status, and all are above the apps in the list with their titles too. A tap sends its touch intent. `notifications ongoing` lists them
(also without `--launcher`), `notifications ongoing N` taps one.

- `WearOngoing` reads the library's VersionedParcelable from its parcel, by field number, as a watch does. The app's copy of the library is not
  called, since R8 renames its methods. The names of the two kinds of part are in the parcel, and the library keeps those.
- What the activity does not say is the notification's: its title, text, small icon and contentIntent. So is all of it when the parcel cannot be read.
- Timers count with SystemClock.elapsedRealtime, from `WearHome.tick`. A message posted for the next second would keep `settle` from ever answering.

## Tiles

ART's `LauncherTest` declares its synthetic tiles and watch face on the quiet gaps fixture. Their
services return null on binding, so navigation and selection run without a renderer. The optional
Wear APKs test rendered pixels separately. A manifest alone cannot serve the carousel's bind request.
A swipe to the left on the face, or `launcher tiles`, leads to the app's tiles and Wear widgets (`WearTiles.carousel`): all of them, in the order of `tile list`,
which has the widgets last. A
swipe goes to the next or the one before, and before the first is the face. `tile show` puts one there too and needs no activity for it, so
the app is stopped behind its tile as on a watch, and `ProcessLifecycleOwner` says so. `tile remove` takes one out until `tile show` names it, `tile remove COMPONENT` any of them, and `tile add COMPONENT` puts one back without showing it.

- The tile is bound and entered when it is on the screen, and left and unbound when it is not. The next ones are not asked for ahead.
- What a tile starts comes to the front. Back out of the app's last activity leads to that tile, `home` and the crown to the face.
- A swipe is told from a tap in `WearHome.Root`, before the tile sees its end, and the tile gets a cancel: a button would take it for a click.
- The drawing is the tile host's (wear-tiles.md), so this too needs a source checkout. Without one `launcher tiles` says so, and a swipe shows it.

## Watch faces
A finger that stays on the face, or `launcher faces`, leads to the watch faces: the clock and the app's own, with the preview pictures of their manifest.
A tap picks one, and it takes the place of the clock. `watchface show` picks one too and `watchface remove` brings the clock back; the rest of
`watchface` works on it as without `--launcher` (wear-watch-faces.md), where it is an activity instead. So `watchface show FACE.apk` makes
one in the Watch Face Format the watch's own, though the list, which has the app's faces, does not name it.

- `WearWatchFaces.Shown` is the face in either place. Here `WearHome` keeps it while other screens or the app are in front: it stays bound and is
  told that it is not visible, as a watch's wallpaper. Another language, font or screen size makes it again, and so does `restart`.
- A finger that stays or moves is the watch's: the face is told that its touch is cancelled.
- The dot for notifications and the ongoing activity are drawn over the face, and only they are drawn again when the app posts something.
- One that cannot be shown leaves the clock there. The log and `watchface` say why.
- Behind the lock screen `watchface show` shows a face in an activity. `watchface remove` then ends that one only: the picked face stays, with its style and sources.
  Another build of the picked face's APK shown there is the one that is installed, so the picked face is made again of it.
  While one of these screens is in front, `watchface` is about the picked face, not about one in an activity behind them.
- Without the tile host nothing can draw a face; the list has them all the same.

## The debug broadcasts
`adb shell am broadcast -a com.google.android.wearable.app.DEBUG_SURFACE|DEBUG_SYSUI --es operation NAME ...` is how a watch's system UI is told to
show what is being developed: Google documents the tile ones, and Android Studio's Wear run configurations send them all. With
`--launcher` `WearDebugSurface` answers them for `AdbShell`, by control commands, and the app does not get them. Without it, and on a phone, nobody
does: `result=0`. With it, 1 is success, 2 an operation that failed and 3 one that was not asked for properly, with the reason as data, as Wear OS 7's
emulator (API 37) answers. The words for 3 are the emulator's; after `OPERATION failed. ` the reason is apksim's own.

- `DEBUG_SURFACE`: `version`, `add-tile`, `remove-tile` (`--ecn component`), `set-watchface` (`--ecn component`), `unset-watchface`, `set-complication`
  (`--ecn component`, `--ecn watchface`, `--ei slot`, `--ei type`) and `unset-complication` (`--ecn component`). `DEBUG_SYSUI`: `show-tile` (`--ei index`) and `show-watchface`.
- `version` is 2, which Studio asks of a watch for tiles, faces and complications (it warns below 3 for a complication). From 4 on it sends faces in the
  Watch Face Format by package name (`--es watchFaceId`). Those are refused here, as adb installs no second app.
- The app's tiles are all beside the face already, so `add-tile` answers the tile's place among them, and is needed only after a `remove-tile`. Both take the short names that `tile show` takes (`.CounterTile`). A watch puts a new one first.
- `remove-tile` is `tile remove COMPONENT`: a tile that is not on the screen is bound once more, only to hear of it (`ServiceView.removeUnseen`).
- `set-watchface` and `set-complication` answer once the face is loaded, or with what went wrong. A face that is taken away or replaced while they wait is a failure, and a complication is never set on the one that replaced it. Both bring the face to the front, and so does `unset-complication` for a face that is not loaded since a `restart`.
- `unset-complication` takes the short names that `complication show` takes, and refuses a source the app has not. It empties the slots that the style has off too: one that has the source by default or by choice would have it again once it is on.
- Where that emulator answers otherwise: `version` is 4 there; `show-tile` with an index that no tile has is a success there and an error here, as nothing is shown;
  `set-watchface` adds the ids of the face and its runtime. It refuses the fixture's `PlainFace` ("Watch face package is not installed."), and so does
  Wear OS 6's, so its answers about complications were not seen.
- A page's shell (`TabShell`) names the app's package in each broadcast, so its broadcasts do not get here.

## Why a window and not an activity
It is a window over the stopped activities, of the application's WindowManager. An activity of apksim's in the app's stack would be in
`dumpsys`, in ActivityLifecycleCallbacks and in ProcessLifecycleOwner, which would then say the app is in front while
the user looks at the watch face. As it is, the app sees what it sees for `home` without the option: onUserLeaveHint, onStop,
TRIM_MEMORY_UI_HIDDEN. Host draws it and sends it input as any window, so `shot`, streams, recordings, `settle`, `tap-text`
and UiAutomator (package `com.android.launcher3`) need nothing of their own.

Hence two questions in `DeviceControls`: `hidden()` (nothing is drawn, a tap brings the app back) and `away()` (the
activities are stopped behind a system screen). Code that arranges the stack wants `away()`.

The property is `apksim.home`: `apksim.launcher` is the app's launcher activity (`AppInfo`).

A dialog the stopped app shows (from a late callback) is hidden with its activity (`Host.windowAdded`), or it would be drawn
over the face.

The flight recorder takes no checkpoint behind these screens: a replay starts with the app in front, so it starts before
the recorded `home`.

## Checked
- `scripts/wear-home-check.sh APK OUT [IMAGE]` (`ci-smoke.sh`'s part `wear`), with the fixture's `LifeActivity`, which shows the
  callbacks it got, and `OtherActivity`, of another affinity. Also a swipe to the tiles without the tile host.
- `WEAR_NOTIFICATIONS=1 scripts/wear-home-check.sh`, with the fixture's `NotifyActivity`: replies typed and chosen, the actions, Open, Clear all.
- `WEAR_ONGOING=1 scripts/wear-home-check.sh`, with the fixture's `OngoingTestActivity`: a stopwatch that counts, a timer that stands, a status
  the app changes, taps, and the end. The same with the fixture built with R8, by hand, on an earlier version.
- `WEAR_TILES=1 scripts/wear-home-check.sh`: swipes, also over a tile that is all one button, an activity a tile starts, `tile show` and `tile remove`;
  a widget after the tiles, a swipe over its button, and its container after an activity it opened.
- `WEAR_HOME=1 scripts/wear-watch-face-check.sh`, with the fixture's `PlainFace`: picked, held, tapped, covered, ambient, another font size, behind the app, over `restart`, taken away.
- `scripts/wear-debug-surface-check.sh`: each of the broadcasts above, sent by adb, and what each answers when it cannot be done. Android Studio itself was not tried.
- Home Assistant's released Wear APK (2026.12.3), signed out: its five tiles, by swipes; the list shows its two launcher activities, and a tap returns to where it was.
  Nothing failed. What it shows once signed in, and its notifications, were not tried.
- `apksim replay` of a recording with `--launcher`: the frames of the face and of the list are the same.
- No watch was compared. The crown's button follows Pixel Watch guides; other makers let the user assign it.

## Not done
- Ambient on the clock: `ambient on` reaches the app's activities and its watch face only.
- Editing a face where it is picked (its style and complications): the `watchface` command does that. The picked face is not remembered over a new launch.
- A replay that starts at a checkpoint does not have the picked face.
- After `restart` the picked face is bound again when the face is next in front. Until then `watchface` says `not loaded (launcher face)`, and
  `watchface set` and `style` have nothing to work on.
- A tile's state (what its buttons counted) is lost when it is swiped away or an activity it started is in front. A watch keeps it.
- A widget reached by a swipe is in the container it prefers. One that `tile show` put in another is in that one again when Back leads to it.
- `lock` over one of these screens leads back to the app after `unlock`, not to that screen. `tile show` and `watchface show` on a locked watch, also with an activity over its lock screen, are
  activities, as without `--launcher`: that face is not picked.
- Tiles do not follow the finger, and nothing says which of them is shown.
- Ongoing activities' animated icons, and a second one on the face.
- CI has no Wear app built with R8 that has an ongoing activity.
- A notification that comes while the app or the face is in front is not shown over it, whatever its importance.
- Other apps' notifications, and those a phone sends to its watch.
- Voice and emoji for a reply.
- A swipe to the right on the face, and one down.
- Recents: one stack holds every task, so an app started from the list is above the one it left, and Back from it leads there.
- `serve`, `beam` and `mcp` do not take the option.
- `DEBUG_SURFACE set-debug-app` and `clear-debug-app`, which Studio sends to debug, and `am set-debug-app` before them.
- `set-complication` with a face of another app, as Studio sends it with a test face of its own.
- Not tried with `--engine art`.

## ART launcher

With `--launcher`, `ArtWearTiles` asks the plugin adapter for a renderer before binding a guest
tile service. The adapter enters the tile when it binds. Switching services closes the old one,
and the text exposed by `nodes` comes from the rendered view. Without the launcher the same
adapter handles direct commands in `ServicePlugins`. `scripts/art-renderer-check.py` exercises
both paths, including switching from a tile to a widget. `ArtWearWatchFaces` loads the selected
face and `ArtWearComplications` asks the guest for its data. A separate face APK needs an
explicit read grant through `--watchface-apk`.
