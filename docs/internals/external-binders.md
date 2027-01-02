# External Bound Services (`dev.apksim.ExternalBinders`)

`ExternalBinders` is a small, zero-overhead seam for registering external bound services and
synthetic package/service visibility on `PackageManager`:

- **Lazy binding (`ExternalBinders.register`):** records a `ComponentName`, an `Intent` matcher,
  and a `Function<Intent, IBinder>` factory. The factory is invoked only when `Context.bindService`
  matches — never at registration or during `PackageManager.resolveService` / `queryIntentServices`.
  Returning `null` from the factory causes `bindService` to return `false` cleanly without invoking
  `onServiceConnected(null, null)`.
- **Synthetic package merging (`ExternalBinders.registerPackage`):** installs or merges synthetic
  `PackageInfo` (preserving signing certificates in both `signatures` and `signingInfo` and the
  higher `longVersionCode`) plus activities and services on `ShadowPackageManager`, so independent
  subsystems targeting the same external package (for example `com.google.android.gms` or
  `com.android.vending`) do not clobber each other.
- **Fast path & lazy allocation:** `ExternalBinders.hasEntries()` is a single volatile boolean
  (`false` on ordinary launches and standby JVMs), and all internal registry collections remain
  `null` until the first registration, so `TestActivities` and `ShadowSimPackageManager` allocate
  nothing and do no extra work unless an external binder is registered.
- **Per-binding delivery:** `activeBindings` reuses a connection's token across concurrent
  multi-service binds (binding A then B on one `ServiceConnection` without unbinding delivers both),
  while `unbindService` removes the token so a later rebind gets a fresh token and stale queued
  callbacks never fire.
- **Reset & instrumentation teardown:** `SimRunner.SimTestEnvironment.resetState()` calls
  `ExternalBinders.clear()` (only if `ExternalBinders` was loaded), clearing registrations,
  synthetic package tracking, and active bindings between tests in the same JVM.
- **Services that outlast a test (`ExternalBinders.registerLasting`):** the reset also discards an `onServiceConnected` still
  queued on the main looper. A client the app keeps in a static (Play services' library does) then waited for it in every later
  test of the run, when the first one ended while it connected. Such a bind is made again when the service is registered for the next
  test, and so is one made between the two. Both Play services pilots and Health Services use it (`EndsAtOnceTest`,
  `ExternalBindersIsolationTest`).

## Opt-in Fused Location pilot (`--experimental-gms-location`, #1011)

Built from `experimental/gms-location/` into `work/experimental/gms-location.jar` by
`scripts/build.sh` (kept outside `work/apksim.jar` and not staged in Docker/release packages).
Added to `-cp` only when `--experimental-gms-location` is passed (cold launches only) and
installed reflectively from `ShadowSimInstrumentation.callApplicationOnCreate` before
`InstallState.beforeApplicationOnCreate` so startup providers and `Application.onCreate` see GMS
in both live launches and `--instrument` runs.

- **Scope & limits:** implements `FusedLocationProviderClient.getLastLocation()`, `getCurrentLocation()` and
  `requestLocationUpdates()` with a `LocationCallback` or a `LocationListener`, backed by `LocationSim`. A request gets the
  fix there is at once and then each one `LocationSim` sends, a second apart or as `location` sets it (`setMaxUpdates` counts
  them), whatever interval, smallest distance or batching it asked for. `setDurationMillis` ends a request: at the first fix
  after it, on the device clock. The client's `getCurrentLocation()` (without the newer service features it falls back to
  an update request whose listener id starts `GetCurrentLocation@`, without `setMaxUpdates`, and forgets its listener
  without telling the service) is answered once and not kept: with the fix there is, or else at once with null
  (`ILocationCallback` transaction 3), without waiting out its duration as a device may. No updates to a `PendingIntent` (the task
  fails and a log line says so), `LocationAvailability`, settings check or geofences. With only `ACCESS_COARSE_LOCATION`,
  coordinates are coarsened to a ~2000 m grid (accuracy `>= 2000 m`, latitude clamped to
  `[-90, 90]`, longitude wrapped to `[-180, 180]`, fine-only fields stripped).
- **Verification:** `scripts/fused-location-pilot-check.sh` is a manual source-checkout check
  (not wired into `ci-smoke.sh`, since the Docker image does not stage `work/experimental/`). It
  verifies out-of-JAR packaging, disabled zero-classload baseline, fine/coarse-only/date-line/
  revoked/cleared/fresh-launch cases, location updates, `getCurrentLocation()` with and without a fix (and, by a class
  histogram, that none is kept), `setDurationMillis`, and an `--instrument` journey (`FusedLocationInstrumentTest`).

## Local service plugins

The [two client traces](external-service-trace-note.md) share package discovery and lazy service binding.
`ServicePlugins` exposes those through `dev.apksim.plugin.PluginContext`. The two existing pilot flags
still use their own implementations. Plugins use ordinary `ExternalBinders.register`, with no reconnection
of unfinished binds across tests, unless they say `lasting=true` (below).

`Main` checks the selected JARs' descriptors before app code. `TestActivities` installs them at the same
point as the pilots, skipping the runner probe. Each JAR gets its own loader with the platform loader as
parent. API types and Android's (`android`, `dalvik`, EGL's and GL's interfaces, and by name those the
runtime has of `org.json` and `org.xmlpull`) come from the runtime, but not `android.support`, `android.arch` and
`android.databinding`: they are libraries', and without that rule a plugin that bundles
some of them got the app's copy instead. `SimRunner.resetState` clears bindings, then closes
plugins and their loaders in reverse order, but for the loader of a `lasting=true` plugin. `Standby.onHalt` covers the process exit paths that skip JVM
shutdown hooks. Trusted plugins must stop their own work and avoid putting state in shared classes.

**`lasting=true` in the descriptor** is for a service whose client the app keeps in a static, as Play services' library does: the app's
classes stay from one test of a run to the next, and so does the Binder in that client. With a loader per test, the client called into a
closed one, and a class that nothing had needed before was not found (`NoClassDefFoundError`). Such a plugin has one loader until the process
ends, and `registerLasting` for its services, so a bind the reset cut off is made again. A service it registers for one test and not for the
next is refused there (`ExternalBinders.notLasting`). A portable declaration still reserves its component
for duplicate checks when private or disabled. Only a successful registration keeps the service eligible
for reconnection. `LastingEligibility` alternates both kinds of refusal with successful binds across tests.
- Reset between tests as for any plugin: the instance, its registrations and packages, and `close`. Only its statics stay, and `close` has
  to reset them. A Binder the app kept belongs to the earlier instance, so state both need goes in a static.
- It is a choice of the plugin's, and not the rule for all, so that the others start every test with fresh statics whatever `close` does.

**Other apps' activities (`PluginContext.addActivity`).** A sign-in or payment screen is an activity of another app, so its start was
cancelled in a running app, and only recorded in a test run. `ServicePlugins.startActivity` takes such a start where Robolectric's
Instrumentation gets it (`TestActivities`), because only there is it known which activity or fragment asked. The plugin's handler runs on the
main thread after the call. Its answer goes to `onActivityResult`, or to the ActivityResult API over it.
- A start that names or resolves to an activity of the app is never offered, nor one that another app takes, on the shared desktop (while its apps launch too) or run by
  the system (`Host.appStarts`: the app's own PackageManager may not see that app). A test run still records the start, and a blocking
  `ActivityMonitor` of the test, or Espresso's `intending`, comes first.
- `startIntentSenderForResult` is answered too. Robolectric's `PendingIntent` does not say which activity sends it, so
  `ServicePlugins.SENDING` does. A `PendingIntent.send()` has nobody to answer.
- Both intents go through a `Parcel`, as between two processes, so each side reads a library's `Parcelable` as its own copy of the class.
- The handler and the answer wait until no activity is inside a lifecycle transition (`ActivityController.whenSettled`).
- A start with `FLAG_ACTIVITY_FORWARD_RESULT` answers the activity that started the one handing on, in another app on the shared desktop too.
  `Host` takes that request over (`ServicePlugins.forward`) before it ends the activity in between, whose finish would answer it as cancelled. A test run has no such requests.
  A request that came from another app of the system (`system deliver`) is handed on the same way, by its token.
- A start for a result with `FLAG_ACTIVITY_NEW_TASK` gets its cancelled answer at once, as Android gives it, and the plugin's leads nowhere. A forwarded one too.
  Not so without a plugin: `Host.updateActivityStack` keeps such a request for the app's own activities, except on the shared desktop.
- Permission requests, activity starts too, stay with `--permissions` and the dialog.
- The answer finds the activity after a `recreate` or `process-death` too.
- An answer after the plugins are closed is dropped, so a test hears nothing of the one before.
- Not done: the app's activity stays resumed behind the stand-in, where a device would pause or stop it, and an answer
  while the app is in the background comes at once, not on its return. A platform fragment's `startIntentSenderForResult` is not offered, and the app's other processes (`--processes declared`) have no plugins.

**Control commands (`PluginContext.addCommand`).** What a developer does with a simulated service (deliver this push message, decline the next
payment) is a control command, `plugin ID [ARGS...]`. Under the plugin's id, as a name of its own could be one that apksim gets later, and in a
test run would have hidden apksim's own that only a running app answers. `Host.runCommand` answers it, and `AdbShell.testRunControl` in a test
run, both on the main thread, and it goes with its plugin before the next test. As apksim cannot know what a plugin's command does, it runs
after the input sent before it (`Host.afterInput`), as `open` does, and counts as a write under `claim`. An exception, or a class missing from
the JAR, is a failed answer and not a crash of the app. The log has its class and frames but not its text, which may quote an argument. After
`am force-stop` the app stays stopped until a command starts an activity (`scripts/service-plugin/stopped.py`), one started later than the
command's answer aside. Not done: the flight recorder does not keep these commands, so a replay does not repeat them.

**System services (`PluginContext.addSystemService`).** Some of a vendor's services are reached through one of the platform's: Google's sign-in is a
provider behind Credential Manager. A plugin's binder of that name is what `ServiceManager` gives, so the framework's own manager, parcels and
callbacks stay in between. Robolectric's binder of the name is taken out until the plugins are closed, and put back for the next test
(`ServicePlugins`), so that a lookup costs nothing more without plugins. `EmptyServices` has a credential service of its own, and leaves it to the plugin's.
A manager got before `onInstall` (`attachBaseContext`) keeps the service it had. `NotificationManager` and `AudioManager`
keep theirs in a static, so a plugin's for `notification` or `audio` stays the first test's binder: such a plugin needs `lasting=true`, and one binder for all
tests. The translation and app widget managers always have apksim's stand-in: a plugin's service of those names is never asked by them. Not done: a manager that a shadow
answers for (most of Robolectric's) does not ask its service, `healthconnect` and `webviewupdate`, which apksim publishes at times of its own, are refused.
On ART, `ServiceManager.getService` gives an app or a library the plugin's binder, as it does here, and the binder answers in `onTransact`, as for a bound service. The interpreter's own managers have no
service behind them and don't ask it: Credential Manager there says that there are no credentials, plugin or not.

**Managers of the Wear SDK (`PluginContext.addWearManager`).** Watch Face Push, say, is a manager that the app gets from `Sdk.getWearManager` by its
class, and neither the app's APK nor apksim has that class. Two parts:
- `shares=PACKAGE[,PACKAGE]` in the descriptor: the app has the classes of these packages by name, as it has a device's shared library (`PluginShares`).
  `AppClasses` serves one that the APK lacks from the plugin's JAR, and the plugin's loader takes it from there, so both have the same class. On
  ART `GuestPlugins.share` puts the plugin's DEX behind the app's, with other names for the rest of its classes. A shared class sees
  Android and the other shared ones only, so the plugin gives it what does the work (`guest-plugin/vendor`: a `Function`). Without plugins it costs one
  boolean read for a class that is not found.
- `addWearManager(TYPE, MANAGER)`, asked last, on a watch only.

**Commands from a plugin (`PluginContext.command`).** What shows a watch face, say, is a control command already, so a plugin runs that and needs
no hook for each. On the main thread, and not before the app takes commands (an `IllegalStateException`, as for a failed one). A test run has those of the
test's shell. The flight recorder doesn't keep them.

`check_wear_manager` in `scripts/art_plugin_check.py` has a watch app call such a manager on both engines. Not done: shared resources or native
libraries, a host plugin on ART (`art=dex` only), and the app's other processes.

**Calls of framework methods (`calls=CLASS.METHOD[,...]` in the descriptor, `ApksimPlugin.onCall`).** A plugin that says which code reads an app's
contacts or location, say, hears of each call of the methods it names, all overloads, before it runs, on the caller's thread and with the stack. The
arguments are the caller's own objects, in an array of the plugin's: it must only read them, and can't put others in their place or change the answer. In the descriptor, as a launch binds a method's call sites for good at their first call: `PluginCalls.watched` puts a
handle in front of what `InvokeDynamicSupport` binds, for the named methods only. A launch without `calls` reads one static boolean for each method it binds.
On ART `GuestPlugins.hear` is asked at each call that the framework answers, and keeps named ones out of the call sites' caches and generated code; without
an `art=dex` plugin that is a null check.
- Name the class that has the method's body, and calls on its subclasses are told too: `android.app.ApplicationPackageManager` and `android.app.ContextImpl`,
  which ART takes for its `PackageManager` and `Context`. A nested class is written with its `$`: `android.provider.Settings$Secure.getString`.
- What the app called before `onInstall` (`attachBaseContext`) is kept, and told right after it with the stack it had. What plugins call in `onInstall`
  and `onCall` is told to nobody, nor what runs between two tests. apksim's own calls are told too: no frame of the app is in their stack.
- On the default engine only a method that is native, or that Robolectric or apksim has a shadow of: `android-all-flat.jar` calls the others
  directly. On ART only one that the engine answers itself, not one of the kit's classes. A name that matches nothing is not reported.
- What `onCall` throws is logged by its type, as the message may quote an argument.

`check_framework_calls` (`scripts/art_plugin_check.py`) counts the calls of an app on both engines, from two threads and often enough to be compiled.
Not done: a host plugin on ART, which is refused, and the app's other processes.

`scripts/build.sh` writes the API classes to `work/plugin-api.jar` for plugin authors. See the
[example](../../examples/service-plugin/) for the format, build and `scripts/service-plugin-check.sh`.

### Service plugins in the standalone DEX interpreter

An explicit `--plugin` opens the sibling `work/art-plugin.jar` in a loader private to the run.
`dev.apksim.art.ServicePlugins` has no dependency on host Android types. The adapter in `art/plugin/`
supplies the API 1 interfaces and a small Android API for Java plugins. Each selected JAR has its own
loader with the JDK platform as parent. The adapter shares Android and plugin API types and the public Android JSON classes by name.
The build compiles the kit's JSON sources into the adapter only. Libraries in `android.support`,
`android.arch`, `android.databinding` and extra classes such as `org.json.XML` stay private. This isolates
dependencies. Plugin code is trusted host Java and can use host files and networking even if the
guest runs with `--no-network`.

On ART, `PluginContext.addControlCommand` registers a fallback verb and
`addActivityResultHandler` registers an ordered handler for unresolved external activities.
Both registrations close after install and are cleared at reset. The adapter converts Intent fields
and extras through the service bridge. The main queue delivers a reply to the original caller.
`ArtExtensions` and `ServicePluginTest` check the JSON loader, command precedence and results over four guests.

`Framework.application` installs the plugins after attach and before providers. `Packages` and
`Services` consult the same registry that a Java plugin sees. Discovery calls the matcher, binding
calls the handler, and unbind invalidates the connection token before a queued callback can run.
`Binders` forwards transactions through the guest's real `Parcels` storage. Instrumentation gets
fresh registrations and instances per test. A lasting plugin keeps its class loader and can
reconnect a Java client whose previous callback was still pending. Each test starts a new guest VM.

`scripts/art_plugin_check.py` and `ServicePluginTest` exercise the greeting, the independent Java
probe and guest package discovery, unbind/rebind and Binder requests. The lasting-service/client
pair runs five instrumented tests with four reconnects. A first install that deliberately
fails in the four-method install suite must leave no service visible in the remaining three tests. `PortableProbe` shares one endpoint across two
clients and returns another for a third client. It checks typed extras and Parcel arrays, final
unbind, rebind and one destruction per endpoint at teardown. The portable fixture also sends
a nested Bundle with bytes and a boolean on an explicit bind, writes a long into a separate
Parcel and reads both back from the test-only `PortableExtras` service. The plugin adapter uses
the same field layout as `Parcels` for Message and Intent in both directions. `ServicePluginTest`
checks their fields and the following word. It also checks strong binder alignment and that a plugin
handling a typed file descriptor leaves no extra duplicate after the Parcel is truncated and the
reader closes its copy. The offline Messaging pilot also exercises a reply
to the guest's Messenger through this path.

A plugin with `art=dex` in its descriptor has no part in that boundary. `GuestPlugins` takes its JAR out of the list before
`ServicePlugins` opens the rest, and its DEX runs in the guest: first `plugin.dex` (the plugin API and
`dev.apksim.artguest.Plugins`, the registry, from `art/kit/plugin`) in an `InMemoryDexClassLoader` below the boot loader, then
each plugin in one below that. The app's classes are not in reach, as on the default engine, so a plugin's copy of a library is
the one it runs with. `Packages`, `Services`, `Launches`, `Commands` and `ServiceManager` ask it after the host plugins. The
binder, view or class it gives is the guest's own, so nothing is translated. `createPackageContext` of a plugin's package gives
the app's context with that plugin's loader (`Plugins.Joined` when several plugins added the package), also where it is wrapped,
which is how Google's clients load what they get from Play services. A launch without such a plugin reads neither `plugin.dex`
nor the class. The app and a plugin may each have a copy of a `Parcelable`. As a phone does, `Extras` makes a value the class of the bundle's
loader when it is asked for (`Extras.own`, by writing it to a Parcel and reading it again), and `Intents.arrived` gives the extras the
receiving component's loader on delivery: to an activity, a service, a receiver or a result. So a PendingIntent, a broadcast and a Binder
call need no code of their own. A Messenger, a `ResultReceiver` and a provider's `call` hand over the Bundle itself. `GuestPlugins.crossing`
copies it where the calling code (`side`, from the guest's stack) and the reader are not of one loader, so the reader's `setClassLoader` does
not reach what the sender has kept. Within the app or within a plugin it stays the same Bundle, as in one process on a phone. Without a guest plugin that is one field read. `ServiceLoader` with a plugin's loader, or for a plugin's
interface, reads the `META-INF/services` of its JAR. Not done: renderers, other Java resources in the JAR, a `Serializable` of a class both have
(it keeps the sender's), a uid of the plugin's own, the plugin in an app's other processes
(`--processes declared`). `testapks/guest-plugin` has two committed plugins, one JAR each for both engines, which
`scripts/art_plugin_check.py` runs on both, and an app with a copy of their class for ART. They also run in
`scripts/art-check.py`. On the default engine
`AppLoader.ShadowSimLoadedApk` gives a plugin's package the plugin's loader (`ServicePlugins.loader`), and `addPackage` registers its providers'
authorities with no provider behind them, as Robolectric would look for the class among the system's and throw.

`PortableRuntimeRegistry` and `PortableArtRegistry` translate the same `PortablePlugin` API.
A portable plugin receives one registry for the duration of installation. ART closes
registration even on failure. A disabled or private service reserves its component name
without becoming available to clients. `scripts/art_plugin_check.py` checks both paths.
`EndpointBindings` counts by endpoint identity per installation. Connections keep individual
release callbacks, including when one ServiceConnection has several binds. The DEX side passes
data through `ServicePlugins.GuestParcel` and maps callbacks back to guest binders. Synthetic
packages expose service metadata, legacy signatures and SigningInfo. Separate plugins can add
services to the same package. Generic Android framework classes and arbitrary Parcelable
implementations remain outside the Java adapter.

`scripts/build-portable-pilots.sh` builds separate opt-in descriptors against the standalone API.
The ART launcher resolves the two experimental GMS switches relative to art.jar. The shell checks
for the older Android-specific JARs only after dispatching ART. `scripts/portable-pilot-check.py`
runs the offline clients on both engines. The Wearable pilot handles local messages and an empty
peer list. The Measure pilot reports heart rate capability on watches only. No paired transport,
cloud registration, exercise session or live measurement is supplied by those plugins.

### A renderer for tiles and widgets
`PluginContext.addTileRenderer(TileRenderer)` lets a plugin draw the app's tiles and Wear widgets in place of the tile host (wear-tiles.md): a
tool with a renderer of its own, or a newer version of AndroidX's. Renderers are asked in the order they were added each time a tile or
widget is put on the screen. The first that returns a `Tile` has it. Null leaves it to the next one, and in the end to the tile host, which is not
needed when a renderer takes every tile. `TileRenderers` holds them; without a plugin nothing loads it but the `tile` command.
- The renderer gets the screen's context, the service, the tile's id, whether it is a widget and the container asked for. It returns a view, and does
  what the system UI does on a watch: binds the service, asks for the content, draws it and asks again when that is out of date. The hook is there, and
  not at "draw this layout", because renderers such as AndroidX's `TileUiClient` do the asking themselves.
- apksim keeps which tile is shown, the `tile` command, input, screenshots, whether the service has heard that it was added (`bind`'s `added`), and
  the requests for an update, which it passes on. `WearTiles` talks to the tile host through the same interface.
- `tile remove COMPONENT` of a tile that is not on the screen opens a `Tile` for it and calls only `remove`, without `bind`: the service still hears of it.
- `widgetUpdates` is the service a widget's app binds to send new content. The app keeps it when the widget is off the screen, so it outlives the `Tile`.
  Without one the bind is refused, and Glance Wear (alpha25) throws in the app.
- What a renderer throws when apksim calls it is in `tile`'s answer and in the tile's place on the screen, and the app goes on. After
  `close` or `remove` it isn't called again, and what it throws there is only in the log. What it throws in a
  callback of its own ends the app, as anything on the main thread does.

`scripts/renderer-plugin-check.sh` runs a small one, `scripts/renderer-plugin/Renderers.java`.
Not done: a renderer in the app's other processes. A plugin's code shares the JDK's, Android's and the API's classes only, so it brings its own AndroidX.
On ART, `WearRenderers` keeps the active tile or face in the plugin adapter. The renderer can bind its
own app's explicit service, with the guest's original Parcel storage. A widget update endpoint survives
closing the view until another one replaces it. Tile ids and registrations are scoped to the guest.
The adapter measures and lays out the view tree, clips drawing and dispatches taps front to back. It reports failures in the
status and on screen. The optional `WatchFaceRenderer` reads bounded entries under `res/` during open.
Only the launched APK and files explicitly supplied with `--watchface-apk` are selectable by direct control.
A bound WallpaperService can supply the surface when the registered renderers decline. WallpaperView
keeps the posted frame between draws and delivers surface, visibility and touch events. The separate
format runtime fixture uses PathClassLoader to instantiate a WatchFaceRuntimeService. The adapter
checks the DEX superclass chain and delays construction until the resource package is known. PluginWallpaper
then runs the service and its AndroidX CanvasRenderer2 in a new network-disabled Vm, with the selected
face's resources. Closing the surface releases shared assets, threads and databases. Only a read-only
runtime APK on the launch list is accepted. AndroidX control Binder transactions, asynchronous creation
and complication layers are outside this path.
