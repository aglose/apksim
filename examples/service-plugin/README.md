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
4. Release listeners, threads and other resources in `close`. It can run after partial
   installation or off the main thread. Each instrumentation test gets a new instance and
   class loader. Process termination by force cannot guarantee cleanup.

Pass `--plugin FILE.jar` once per plugin in installation order. IDs and service components
must be unique among the selected plugins. The first matching service wins. Bundle private
dependencies in each JAR. Manifest `Class-Path` entries are rejected. The loader shares
the JDK, Android and plugin API types. It does not add plugin classes to the APK class path.

Only use trusted local JARs. They execute inside the simulator process with its access
to the app and host resources. Separate class loaders do not sandbox code. Keep the
files unchanged for the duration of a run. A plugin launch starts cold. Omit the flag
to return to ordinary launches. No registry, downloads or saved plugin settings are involved.
