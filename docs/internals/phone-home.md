# A phone's home screen

Behind an app on a phone was a still picture ("Home screen", a tap brings the app back). With `--launcher` there is a real one,
as on a watch (wear-home.md): the app's icons, the list of its apps, its shortcuts and its widgets. Without the option nothing changes
and none of its classes is loaded.

## What it does
- `PhoneHome` (runtime) is the screen. What it has in common with `WearHome` is `SystemHome`: the apps, and the window.
- `home`, KEYCODE_HOME and Back on the root activity lead there. A swipe up, or a tap on "Apps", leads to the list. Back leads from the
  list to the home screen, and nowhere from there.
- A tap on an icon brings the app's task to the front as it is, by the rules of wear-home.md.
- The last activity finishing leaves the process running behind the home screen, where apksim ends without the option. So does
  `--no-activity`, which starts there.
- `launcher` answers `app`, `home` or `apps` (`lock` behind the lock screen); `launcher home|apps` goes there, and `launcher list` and
  `launcher open N|COMPONENT|LABEL` are as on a watch. `launcher info` is one line of JSON for programs: the screen, and each app and
  shortcut with its bounds in pixels where it is shown.
- It is on what has a phone's system bars: phones, foldables, tablets. `launcher` is an error on a TV or a desktop, and in a car.
- `device watch` and `device phone` change which of the two there is.

## Shortcuts (`Shortcuts`)
- **Manifest** shortcuts are read from the launcher activity's `android.app.shortcuts`, as Robolectric's `ShortcutManager` does not have
  them. **Dynamic** and **pinned** ones are the `ShortcutManager`'s. A long press on an icon shows them, and `launcher shortcut ID` starts one.
- `ShadowSimShortcutManager` keeps the order dynamic ones without a rank were published in, and takes a disabled one away. It is there with
  or without the option, once the app uses its `ShortcutManager`.
- One with several intents starts all of them (`startActivities`, in order: host.md, `Host.started`), so Back from it leads to the one before.
- `requestPinShortcut` puts the shortcut beside the icons without a question to the user.
- Robolectric takes a dynamic shortcut out of the dynamic ones when it is pinned, so it is on the home screen and no longer in the long press.
- A disabled manifest shortcut is not shown and does not start. A disabled pinned one is there, faded.
- One with an intent that nothing opens, named or implicit, starts nothing, not even the intents before it: `launcher shortcut` says so, and a tap logs it.
- A tap starts the shortcut as the app has it then: one it took back while the menu was open is gone.
- The icons are drawn anew when the app pins, disables or renames a shortcut, or switches a launcher alias, behind the home screen.

## Widgets
`widget` places them on this screen, not on an activity of its own (app-widgets.md). The commands are the same: `WidgetScreen` asks
`WidgetSystem.launcher()` for a home screen of the device's, and `PhoneHome` is its `Home`.
- The app is stopped behind its widgets, as on a phone, and `getAppTasks` does not list the home screen.
- A long press on the wallpaper, or "Widgets" in the menu of an icon, lists the app's widgets to add one. A long press on a widget offers its
  settings (where it is `reconfigurable`) and Remove.
- A widget's settings are started for a result with no activity to get it: `ActivityResults.forHome` has tokens for those, below 0, and
  `Host.finishActivities` shows the home screen when they finish, unless something else was opened over them.
  Home, while they are open or about to open, cancels them, and the widget goes, as a launcher clears its own task. What they opened in that
  task goes, too, also what they have asked for and is not there yet, and a screen in the app's own task does not (`AppTasks.ownTask`).
  Settings that finish under a screen they opened leave the way home to that one (`ActivityResults.homeUnder`),
  and those that finish together with the activity below them still lead home, without the one under that in front in between.
- `requestPinAppWidget` shows the home screen with the question, and the answer brings the app to the front again, without the
  settings of a widget that has them. A question that has no answer yet is asked again whenever the home screen comes up; Home answers no.
  One made behind the lock screen does not unlock it, and is asked at the next visit to the home screen. (`widget show` and `widget add` are the user's, and do.)
- A widget that the app deletes while its settings are open behind the lock screen does not unlock it either: the settings stay, and lead home
  (`WidgetScreen.deleted`). So do settings that hand their answer on to a service plugin's activity (`FLAG_ACTIVITY_FORWARD_RESULT`, `ActivityResults.handOn`).
- The last 124 dp are the icons', so the grid has fewer rows than without the option.

## Why a window
As on a watch (wear-home.md "Why a window and not an activity"): the app sees what `home` does without the option, and `dumpsys`,
ActivityLifecycleCallbacks and ProcessLifecycleOwner know of no other activity. The property is `apksim.home` for both.

## The ART engine
`--engine art` has a home screen of its own (`ArtLauncher`, docs/art.md), drawn by the host. `launcher status|home|list|info|open|shortcut` are the
same on both engines (`launcher list|open` on a watch too), and so is which shortcuts start and with how many intents. What differs:
- It has a clock, the app's icons and a pill for notifications on one screen, so there is no list of apps (`launcher apps`), and it has the
  screens `launcher shortcuts|notifications`. A long press on an icon leads to all shortcuts, and pinned ones are there and not beside the icons.
  A pinned one that the app has disabled is only in `launcher info`.
- **Widgets are not on it.** It is drawn by the host, with no views, and a widget is the app's views. "Widgets" on it (`launcher widgets`) lists the
  app's, and adding one leads to the home screen that `widget` has without the option, over the app. The answer to a pin request stays there too.
  What the app starts behind the lock screen, a pin request's home screen too, is stopped behind it and comes up with the unlocking (`Behind.cover`), as AOSP 16's
  `KeyguardController` has it. So do the system's own screens over the app (a picker, a notice: `Behind.unlocked`), also when the activity is made again meanwhile. One that is under another activity by then is cancelled (`AccessPrompts.leave`). And `moveTaskToFront` and `AppTask.moveToFront` leave the
  lock screen alone (`Behind.front`), as on the default engine. The user's taps and commands unlock (`Behind.open`). `showWhenLocked` is not read, on neither engine.
- A launch with `--launcher` starts at the home screen, where the default engine starts with the app in front.

## Checked
`scripts/phone-home-check.sh APK OUT [IMAGE]`, part `app` of `ci-smoke.sh`: the icons, the list and its commands, the order and kinds of shortcuts, widgets (placed, tapped, configured, removed and pinned),
a watch's debug broadcast (with adb), and a turned screen. The last activity's end, `--no-activity` and KEYCODE_HOME were tried by hand; `wear-home-check.sh` has a change from a watch to a phone with an app open. `service-plugin-check.sh` has the settings that hand on. ART: `LauncherTest` (`art-check.py`), also for the lock screen, and `widget-check.sh` for its list of widgets. Test app:
`res/xml/shortcuts.xml` and `ShortcutsActivity`. No phone or emulator was compared.

## Not done
- Dragging and resizing a widget by hand. They are gone
  when the process ends, and `process-death` with a widget's settings open drops that widget.
- The app's own `ShortcutManager` still answers no manifest shortcuts (`getManifestShortcuts`, `FLAG_MATCH_MANIFEST`).
- Dynamic and pinned shortcuts last as long as the process, where a device keeps them. A new icon for a pinned one shows at the next visit.
- A widget's settings with a dialog's or a see-through theme show the app behind them, not the home screen.
- Recents: one stack holds every task.
- `unlock` after `lock` over the home screen leads to the app, not there.
- The order and place of icons, folders, more pages, the dock, a search field and the app's own wallpaper.
- Notifications: there is no shade over it.
- With `--no-activity`, `launcher` answers `app` for about 0.1 s, until the home screen is up. `settle` waits for it.
- `serve`, `beam` and `mcp` do not take the option.
