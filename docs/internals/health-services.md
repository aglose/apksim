# Health Services (`dev.apksim.wear`)

A Wear OS app reads its sensors through `androidx.health.services.client`, which binds services of
`com.google.android.wearable.healthservices`. With nothing there the client's futures never complete: an app that checks
its capabilities first stays on a blank screen. On a watch device apksim provides those services
(`HealthServices.install`, from `SystemFeatures`); on any other device no class of the package is loaded.

- **Interfaces.** Each client class binds by an action of its own and has its own AIDL interface. Requests, replies and
  events are protobuf messages, each one byte array in the Parcel. apksim writes that wire format itself (`Proto`), so it needs
  none of the app's message classes and works with a minified app. The transaction codes were read from
  health-services-client 1.0.0 and 1.1.0 and are the same in both.
- **Values** are the device's own (`Sensors`): `sensor heart-rate 72` reaches a `SensorManager` listener and Health
  Services alike.
- **Permissions.** A heart rate needs `BODY_SENSORS`, or `READ_HEART_RATE` for an app targeting 36 or later. Without it
  the registration fails with a `SecurityException`, which the client makes of any failure that starts with
  "Missing permissions".
- **Between tests** `SimRunner.resetState` drops the registrations but keeps the Binders: the client is a static of the
  app, so the next test goes on with the one it has. No event goes out while the device is not a watch.

## MeasureClient (`MeasureService`)

The capability is `HEART_RATE_BPM` alone; another type fails to register. A callback is told `ACQUIRING` while there is
no reading (`sensor heart-rate off`, how a launch starts) and `AVAILABLE` once there is one. It then gets the current
reading, and one for each change. A watch also repeats an unchanged reading about once a second; apksim does not.

## Checks

`scripts/health-services-check.sh APK OUT [IMAGE]` drives `testapks/wearapp` (client 1.1.0, target 36) and reads what the
client was told. It first runs
`HealthServicesTest` from the app's androidTest APK: two tests per client in one process. The `app` leg of `ci-smoke.sh` runs it. `--samples DIR OUT [IMAGE]` drives Google's sample apps
(github.com/android/health-samples; client 1.0.0, target 35), built from an unmodified checkout. It is run by hand; last
at commit 32035271.

## Not done

ExerciseClient and PassiveMonitoringClient: binding them fails, as binding a service that is not installed does.
