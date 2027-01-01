# Car apps

An app of the Car App Library (`androidx.car.app`) draws nothing itself: its `CarAppService` sends templates to a host,
Android Auto on a phone or the templates host of Android Automotive OS, which is another app and is not here. `car show`
is that host. Nothing of it is loaded before the command is used, and an app is not told that a car is there otherwise.

## The session (`CarHost`, `CarWire`)
- **The library's wire format, not its classes.** A template arrives as nested Bundles of class and field names
  (`Bundler`), and the interfaces are AIDL with fixed numbers. `CarWire` reads and writes both, so nothing is looked up
  in the app: its R8 build works as its debug build does (the library keeps those names, as a real host has a copy of
  its own), and any version of the library.
- The service is bound as a host binds it, then `getAppInfo`, the handshake, `onAppCreate`, `onAppStart`, `onAppResume`
  and `getTemplate`, which is asked again after each `invalidate`. The handshake gives the app's own package, which every
  `HostValidator` lets in, and the newest API level the app knows.
- Pausing, a change of configuration (`onConfigurationChanged`, no new activity) and leaving reach the session.
- `startCarApp` with the app's own service is `onNewIntent`; `NAVIGATE` and `geo:` open a page that says where to, and a
  phone number one for the call: the car's own apps are not here. Any other intent starts the activity.
- `ConstraintManager` answers the library's defaults (lists of 6, 3 routes, panes of 4). `NavigationManager`'s calls are
  taken and shown nowhere.
- A screen that throws ends the app, as on a device; the log says which call it was. A call the app answers with a
  failure is shown on the screen and in `car`'s status.

## The screen (`CarScreen`)
`HostActivity` is on the app's own stack, as a tile's is (wear-tiles.md): taps, `nodes`, screenshots, `settle` and Back
work as on any screen. It draws the List, Grid, Pane, Message, LongMessage, Search, Tab, SignIn, SectionedItem,
PlaceListMap, PlaceListNavigation, RoutePreviewNavigation, MapWithContent, Map and Navigation templates, with their
actions, toggles, spans (distance, duration, colour, icon, click), alerts and toasts.
- **The map** is the app's own (`AppManager.setSurfaceCallback`): it draws on a `SurfaceView` behind the template. It is
  told the size, the area the template leaves uncovered, taps, and drags once the app's pan button is pressed. Pan mode ends with a template that has no such button, as the library has it, and with one whose button is off, which could not end it.
- **The search field** stays while its own screen sends templates, with what was typed and the cursor, also when the app sends the
  text back as the template's first one. Another search screen, deeper in the app's stack or less deep, gets a field of its own. So does another
  tab's: a search in a tab works in the same way. A screen put in the place of the last one, as deep and with the same hint, is
  told from it by a first text that was never in the field, and by nothing without one: each template has a new id, a refresh too.
- **The session** starts, resumes, pauses and stops with the car's screen (`home`, `lock`, another activity over it).
- **A turn, or its lanes, without a picture of the app's** is said in words, such as `Roundabout, exit 2`. A car draws its own.
- **A list** stays where it was scrolled to while its own screen sends templates. A screen pushed or popped starts at its top, the one below too, and so does another tab, or a pane in the place of a list. The tabs themselves stay, and scroll sideways where they are wider than the screen; a template that shows the same tab leaves them where the user scrolled them.
- **An alert** ends by its button, `dismissAlert`, its time or an alert with another id, and the app hears of it; one with the same id is the
  alert updated. One that is there when the session ends goes with it: no call reaches the app after that.
- A sign-in's field stays too, while its screen sends templates with the same hint.
- `car show` over a car screen that is behind something else, or that failed, starts a new session.
- The service's name is in the screen's Intent, so a checkpoint, a replay and `kill-restore` bring the screen back; the car app starts anew.
- A template it does not know is a line of text that names it.

`car show`, `car back` and `car finish` wait for the input sent before them, as `open` does.
`car` says the service, template, title, alert and number of templates; `car info` is one line of JSON for programs.
An app without a launcher activity needs `--no-activity`; `--device auto` is a car's screen, though any device will do.

## What was checked
`scripts/car-check.sh APK OUT [IMAGE]`, part `app` of `ci-smoke.sh`, on `testapks/composeapp/car`: lists, a map beside a
list, navigation, search and a second search screen over it, tabs with a long pane, a long list and a search, a pan button that is on, off and gone, a pane in the place of a scrolled list, tabs at a phone's width, a choice of rows with icons, two long lists of one title, `home` and `resume`, sign-in with a field and with a code, sections, alerts, the map's pixels,
`startCarApp`, `kill-restore` and a screen that throws. The other templates were looked at once with an app's samples or not at all: Grid, LongMessage and the older map
templates have no check. The debug and the `minified` build both pass. The look is this host's own, not compared with
Android Auto's.

## Not done
The microphone (`CarAudioRecord`), car hardware (`CarHardwareManager`'s requests are taken and never answered, and `android.car.Car` has no service), `CarConnection` (the app is not told that it runs in a car),
`MediaPlaybackTemplate`, a QR code sign-in's picture (its address is shown), limits while driving (no template count is enforced, and a list
is shown whole, but for the 6 rows of a place list and the 3 of a route preview), the trip on a cluster, zoom by pinch, a host map in PlaceListMap (a plain
ground with the places' markers), what an app hears of the rows in view and of a refresh button, a choice inside a
SectionedItemTemplate's section, badges, and a conversation's messages. Car apps in `--instrument` runs have the library's own test host, which needs none of
this.
