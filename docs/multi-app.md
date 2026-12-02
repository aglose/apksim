# Several apps at once

The plan for running several APKs together, as Android does: each app in a process of its own, a small system process
that owns the screen, the home screen, recents and input, and a broker for the calls between apps (intents, results,
bound services, broadcasts, providers). It keeps what makes apksim fast: a one-APK launch does not change, and each
app's process is a pre-booted JVM (a standby), so opening an app costs a warm launch, not a cold one.

Why processes and not several apps in one JVM: apksim loads the Android framework once, from the app class loader, so
the startup cache can hold it, and Robolectric keeps one Application and one main looper per JVM. Separate processes
also keep a crash to one app and a macOS sandbox per app.

## Phases

Each phase is a set of pull requests that ships on its own and ends with a check CI can run.

1. **Processes and measurements (done).** A pool of standbys (`APKSIM_STANDBYS=N`, docs/internals/launch.md "Warm
   launches"): several apps opened together each launch warm, each in a JVM of its own, where before the second one
   in a row launched cold. `scripts/standby-pool-check.sh` (CI) holds it. The memory of several idle apps is below.
   The shared-surface frame hand-off the system process will composite was phase 1's other half (docs/shared-surfaces.md).
2. **System shell.** `apksim --os A.apk B.apk ...`: the system process with the window, a compositor of the apps'
   shared surfaces, a built-in home screen laid out like the Pixel launcher (dock, search pill, all-apps drawer,
   gesture navigation, recents cards), Home and Back, input routing; apps run with `--window hosted`. No cross-app
   calls yet. Check: two test APKs, switching between them, 120 fps on the Shader tab while the other app idles.
3. **Package registry and cross-app activities.** Installs go to the system process's registry, each app's
   PackageManager sees the others (filtered by `<queries>`), an intent for another app goes to the broker
   (`Host.updateActivityStack`), and results come back (`ActivityResults`). Check: a second fixture APK answers
   `startActivityForResult` from the test app.
4. **Binder transport.** Cross-app `bindService` through generic binder proxies over a socket pair between the two
   processes, binder threads, `linkToDeath`, broadcasts, content providers and URI grants. Check: an AIDL service with
   a callback, a oneway call and a file descriptor; a 10,000-call latency number.
5. **Windows and the rest.** Split screen, picture-in-picture, overlays, the notification shade, low-memory kills, and
   a bridge for stand-in packages that are not APKs.

## Measured (phase 1)

MEASUREMENTS

## What a pool costs

Each waiting standby is a booted JVM, ~190-225 MB on the Mac while it waits, so the default stays one. A standby gives
way when memory runs short (`Footprint.memoryShort`) and quits after an hour unused, as a lone one does. A pool fills one
standby at a time (each starts the next once it is ready), so standbys never boot together and compete with a running
app for the processor.
