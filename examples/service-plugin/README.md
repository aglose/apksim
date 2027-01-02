# A local service plugin

This example adds a simulated package and a bound service to one launch of apksim.
An Android client can bind to `example.greeting/.Service` and read a greeting over Binder.
The app needs no apksim dependency. The plugin needs no fork of the runtime.

## Build and run

Use JDK 24 and run `scripts/build.sh` in an apksim source checkout to get
`work/plugin-api.jar`. A plugin project can copy that JAR elsewhere and use it as a
compile-only dependency alongside the Android SDK. From the checkout root, with
Android platform 36 installed, run

```sh
mkdir -p work/greeting
javac --release 22 -cp "work/plugin-api.jar:$ANDROID_HOME/platforms/android-36/android.jar" \
  -d work/greeting examples/service-plugin/Greeting.java
jar cf work/greeting.jar -C work/greeting . -C examples/service-plugin META-INF
./apksim --headless --plugin work/greeting.jar --exit-after-first-frame testapks/manifest-fixture/manifest-fixture.apk
```

To see a client discover the package, bind and check the response, run
`scripts/service-plugin-check.sh`. It compiles [a second plugin](../../scripts/service-plugin/Probe.java)
and runs both on a headless launch and in a four-test suite. Neither JAR includes the API or framework.

## Write your own

1. Implement [ApksimPlugin](../../runtime/src/main/java/dev/apksim/plugin/ApksimPlugin.java)
   in a public class with a public no-argument constructor. Use your own package.
2. Put [META-INF/apksim-plugin.properties](META-INF/apksim-plugin.properties) in the JAR.
   Set `api=1`, a unique `id` matching `[a-z][a-z0-9.-]*` and the fully qualified entry
   `class`. This API is experimental. Pin the runtime and API JAR to the same revision.
3. In `onInstall`, register your simulated package and bound services synchronously.
   Installation runs after the app attaches its base context and before its providers
   and `Application.onCreate`. Match only intents meant for your service. Discovery
   calls the matcher. Binding also calls the handler, which can return null to refuse.
   `addCommand` answers a [control command](../../runtime/src/main/java/dev/apksim/plugin/CommandHandler.java),
   for what a person or a test makes the service do: `ctl.py plugin ID ARGS`, `adb shell apksim plugin ID ARGS`.
   `addSystemService` puts a binder of yours behind one of the platform's managers, such as Credential Manager.
   [SystemServices.java](../../scripts/service-plugin/SystemServices.java) is a small one, for the default engine.
4. To draw the app's Wear tiles and widgets yourself, call `addTileRenderer` in `onInstall`.
   [Renderers.java](../../scripts/renderer-plugin/Renderers.java) is a small one.
5. To answer a screen of another app that yours starts, such as a sign-in, call `addActivity`.
   The matcher sees each start of an activity that isn't the app's own, permission requests
   aside. The handler gets the
   intent, the activity that asked, to show a dialog over, and a `Result` to call once, now or
   later. [Screens.java](../../scripts/service-plugin/Screens.java) is a small one.
6. For a manager of the Wear SDK's that apksim lacks, call `addWearManager` with its class. The app names that class,
   so put it in a package of its own and name the package in the descriptor: `shares=com.example.sdk.push`. Classes there can use each other and
   Android, not the rest of your plugin. [PushManager.java](../../testapks/guest-plugin/vendor/example/vendor/wear/PushManager.java) is a small one.
   `context.command("watchface", "show", path)` runs a control command from your plugin, on the main thread, once the app is up.
7. To hear which framework methods the app calls, name them in the descriptor, `calls=android.content.ClipboardManager.getPrimaryClip`, and
   override `onCall`. A nested class has its `$`, as in `android.provider.Settings$Secure.getString`. [Listener.java](../../testapks/guest-plugin/listener/check/Listener.java) is a small one.
8. Release listeners, threads and other resources in `close`. It can run after partial
   installation or off the main thread. Each instrumentation test gets a new instance and
   class loader, unless it is lasting (below). Process termination by force cannot guarantee cleanup.

### Services that outlast a test

An app may keep the client of a service in a static, as Google's libraries do. In a test run that client, and
the Binder it got from your plugin, are still there in the next test. Add `lasting=true` to the descriptor for
such a service. Your classes are then loaded once for the whole run, so the Binder goes on working, and a bind
the end of a test cut off is made again in the next one. Each test still gets a new instance, and packages and
services are registered anew. Statics stay, so reset them in `close`. Keep what the Binder answers with in a
static, not in the instance, because the app may hold a Binder of an earlier instance. Set that up before
`addBoundService`, which may make a waiting bind at once. A matcher may still be asked after `close`.
Take `context.application()` anew in each `onInstall` and drop it in `close`, as each test has its own. A
static initializer that throws in one test has failed for the rest of the run.
[LastingService.java](../../scripts/service-plugin/LastingService.java) is a small one.

Pass `--plugin FILE.jar` once per plugin in installation order. IDs and service components
must be unique among the selected plugins. The first matching service wins. Bundle private
dependencies in each JAR. Manifest `Class-Path` entries are rejected. The loader shares
the JDK, the plugin API and Android's classes, those of `org.json` and `org.xmlpull` included.
`android.support`, `android.arch` and `android.databinding` are libraries, so bundle them too.
A bundled `org.json:json` gets Android's `JSONObject`, which has no `toMap()`, for example. Relocate
that library to keep its own. The loader does not add plugin classes to
the APK class path.

Only use trusted local JARs. Except for [those inside the app on ART](#run-inside-the-app-on-art), they execute inside the simulator process with its access
to the app and host resources. Separate class loaders do not sandbox code. On a Mac they run in the launcher's
sandbox, which with `--engine art` denies your home folder, and the network under `--no-network`. Keep the
files unchanged for the duration of a run. A plugin launch starts cold. Omit the flag
to return to ordinary launches. No registry, downloads or saved plugin settings are involved.

## One service JAR on both engines

Implement [PortablePlugin](../../runtime/src/main/java/dev/apksim/plugin/PortablePlugin.java).
Use `PackageSpec` to describe services, versions, application flags and DER signing certificates.
A handler receives the component, action, URI, MIME type, flags, categories and supported extras.
Read or write typed values using `Input` and `Output`, including arrays, bundles, interface tokens,
callback binders and messages. Do not retain a transaction's borrowed input or output.
Sharing an endpoint between two clients delays `onUnbind` until the last connection releases it.
Returning the same instance after that invokes `onRebind`. Teardown invokes `onDestroy` once.
Use `registry.host()` for operations after installation, including permissions and location updates.
The [portable example](PortableGreeting.java) uses the same component, transaction code
and response as Greeting. Its registry is valid during installation. A client must reconnect
after test teardown, including when the plugin opts into a lasting class loader.

From the root of a source checkout with JDK 17 or newer, build without an Android SDK.

```bash
scripts/build-art.sh
classes=$(mktemp -d)
mkdir -p "$classes/META-INF"
javac --release 17 -cp work/art-plugin-api.jar -d "$classes" examples/service-plugin/PortableGreeting.java
printf '%s\n' 'api=1' 'id=greeting' 'class=example.PortableGreeting' > "$classes/META-INF/apksim-plugin.properties"
jar cf work/greeting.jar -C "$classes" .
./apksim --engine art --headless --no-network --plugin work/greeting.jar APP.apk
```

Omit `--engine art` to use that JAR with the default runtime after building it. Keep
`work/art-plugin.jar` beside `work/art.jar` when deploying ART. It supplies the host adapter
only on launches with plugins. Do not bundle either API or adapter classes in the plugin.
These plugins are trusted host code. Android-specific plugins may need APIs outside the adapter's
package, intent and Binder subset, and `addActivity` and `addCommand` are refused there. `addSystemService` works for whoever asks `ServiceManager`, but no manager does there. Run `python3 scripts/art_plugin_check.py` with both
runtimes built to check binding, transactions, teardown, reconnection and failed installs.

## Run inside the app on ART

A host plugin sees the app through Binder, so it cannot give the app a view or a class. One that has to, as Google's Maps
and Cast clients ask of Play services, can run in the guest: as the app's own code does, with Android's classes as the app
has them. Write an ordinary `ApksimPlugin` with `PluginContext`, add its classes as DEX to the same JAR, and say so in the
descriptor. With the classes in `work/greeting`:

```sh
mkdir -p work/greeting/META-INF
d8 --release --min-api 36 --lib "$ANDROID_HOME/platforms/android-36/android.jar" --classpath work/plugin-api.jar \
  --output work/greeting $(find work/greeting -name '*.class')
printf '%s\n' 'api=1' 'id=greeting' 'class=example.Greeting' 'art=dex' > work/greeting/META-INF/apksim-plugin.properties
jar cf work/greeting.jar -C work/greeting .
```

The default engine runs the `.class` files and ignores the other two. Without `art=dex` a plugin runs on the host, as before.
[The fixture](../../testapks/guest-plugin) is a pair of such plugins, and an app that shares a class with them.

- Each plugin has its own class loader, below Android's and the plugin API's and beside the app's. Bundle the libraries it uses: where
  the app or its test has a class of the same name, the plugin still gets its own. The app does not see a plugin's classes, nor do other plugins.
  A `Parcelable` in an intent, a result or a Bundle arrives as the reader's own class of that name, as between two apps. Each component gets
  its intents ready to read. A Bundle from a Binder call or a `Message` needs `setClassLoader` first, as on a phone. A `Serializable` keeps
  the sender's class. The default engine does this for a screen's intent and its result only: other extras keep the sender's class there.
- On both engines a client gets a plugin's classes from `createPackageContext(PACKAGE, CONTEXT_INCLUDE_CODE)` for a package the plugin added, and
  from contexts made of that one. On ART the app's own name, files and resources stay those of that context.
- Several plugins may add the same package. They are merged as on the host: the higher version, the first signatures, and everybody's services,
  activities, providers and permissions. Its context has the classes of each, the first plugin's first.
- `addPackage`, `addBoundService`, `addActivity`, `addCommand` and `addSystemService` work, the last for whoever asks `ServiceManager`.
  `addActivityResultHandler` and `addControlCommand` work too, but are for ART only: the default engine throws
  `UnsupportedOperationException`, so a JAR for both has to catch it. Renderers and a `PortablePlugin` are refused. The package's `activities` are found
  by component and its `providers` by authority, without a provider behind them. An activity that is also in `addPackage`'s list, with an
  `activityInfo` and a `filter`, is found by what it answers too. Both engines do this.
- Each test has a new guest (each class, where a class fixture makes its tests share one), so `lasting` has no meaning there.
- It reaches what the app reaches: no host classes, files or network beyond the app's. It also shares the app's
  main thread, heap and uid. `ServiceLoader` finds the plugin's own `META-INF/services`. Other Java resources of the JAR are not found.
- Host plugins are asked first when both kinds are loaded: of a package, service or system service that both have, the app sees
  the host's. An `id` is unique among both.

## Offline pilots

The shell builds for either engine compile [four JDK-only plugins](../../experimental/portable)
into `work/experimental/`. Pass each file with `--plugin`. The same JAR works on both engines.
The default engine keeps its Android-specific pilots for the existing experimental switches.

| File | Checked client behavior |
| --- | --- |
| `portable-fused.jar` | Last and current location, listener and callback updates, two-update limit, fine and coarse permission checks and no fix |
| `portable-wearable.jar` | Local node, empty connected list, local message delivery and rejection of an unknown node |
| `portable-cloudmessaging.jar` | Messenger acknowledgement and offline `push sample=roundtrip` through the app's Firebase receiver and messaging service |
| `portable-measure.jar` | With `--device watch`, Measure service discovery and heart rate capability reporting |

These pilots have no paired watch transport, remote registration, cloud backend, or measurement
stream. The default engine also has a built-in Health Services implementation. The fixture binds
by explicit component to check the portable endpoint as well as calling AndroidX.

With both runtimes built, Android SDK 37 and the Gradle dependencies cached, run from the checkout root.

```bash
for fixture in fusedloc wearable portable; do
  testapks/composeapp/gradlew --offline -p testapks/$fixture-fixture -PlocationClient=21.4.0 assembleDebug
done
python3 scripts/portable-pilot-check.py
```
