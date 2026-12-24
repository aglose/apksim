# Health Services (`dev.apksim.wear`)

A Wear OS app reads its sensors through `androidx.health.services.client`, which binds services of
`com.google.android.wearable.healthservices`. With nothing there the client's futures never complete: an app that checks
its capabilities first stays on a blank screen. On a watch device apksim provides those services
(`HealthServices.install`, from `SystemFeatures`); on any other device no class of the package is loaded.

- **Interfaces.** Each client class binds by an action of its own and has its own AIDL interface. Requests, replies and
  events are protobuf messages, each one byte array in the Parcel. apksim writes that wire format itself (`Proto`), so it needs
  none of the app's message classes and works with a minified app. The transaction codes were read from
  health-services-client 1.0.0 and 1.1.0 and are the same in both.
- **Values** are the device's own: the heart rate and steps from `Sensors` (`sensor heart-rate 72`, `sensor steps +60`
  reach a `SensorManager` listener and Health Services alike) and fixes from `LocationSim` (`location run`). What no
  sensor gives, a command does: `whs distance METRES`, `whs calories KCAL` and `whs floors N` add to what there was.
  `whs` alone prints the exercise and the day's totals (`Today`), which start again at midnight by the app's clock
  (`clock`, `timezone`). `whs heart-rate off-body|unavailable` and `whs gps unavailable|no-gnss|acquiring|tethered`
  say why there is no reading or place, or that the place is the phone's, until `auto` gives the sensor back. `whs
  auto-pause`, `whs end` and `whs other-app` do to an exercise what the app does not (below). `whs asleep`, `whs
  awake` and `whs fall` are the wearer. A test run reaches both with `executeShellCommand("apksim whs distance 100")`.
- **Permissions.** As [Google's table](https://developer.android.com/health-and-fitness/health-services/permissions)
  has them: a location, GPS and the absolute elevation need `ACCESS_FINE_LOCATION`, the rest `ACTIVITY_RECOGNITION`
  (VO2 max is not in the table). A heart rate needs `BODY_SENSORS`, or `READ_HEART_RATE` for an app targeting 36 or
  later. Without it the registration fails with a `SecurityException`, which the client makes of any failure that
  starts with "Missing permissions".
- **A watch that lacks** something: `whs lacks heart-rate falls golf` takes data types, auto-pause, falls or exercises out of
  the capabilities, and what asks for one then fails, until `whs lacks nothing`. It counts from the app's next call: give it
  before the app asks, in a test before the activity starts, or `recreate` the activity.
- **Between tests** `SimRunner.resetState` drops the registrations but keeps the Binders: the client is a static of the
  app, so the next test goes on with the one it has. No event goes out while the device is not a watch.

## MeasureClient (`MeasureService`)

The capability is `HEART_RATE_BPM` alone; another type fails to register. A callback is told `ACQUIRING` while there is
no reading (`sensor heart-rate off`, how a launch starts), `UNAVAILABLE_DEVICE_OFF_BODY` while nobody wears the watch
(`sensor worn no`), `UNAVAILABLE_DEVICE_OFF_BODY` or `UNAVAILABLE` when `whs heart-rate` says so, and `AVAILABLE` once there is
one. It then gets the current reading, and one for each change; `ExerciseClient` is told the same. `sensor worn no` takes the
whole watch off, with its off-body sensor and the platform's heart rate sensor; `whs heart-rate off-body` tells Health
Services' clients alone, and wins when both are set. A watch also repeats an unchanged reading about once a second; apksim does not.

## ExerciseClient (`ExerciseService`)

One exercise at a time, of the 22 types `whs other-app` lists. Data types are the location; the heart rate, speed, pace,
cadence, absolute elevation and VO2 max, with their statistics; and steps, distance, calories, floors and elevation gained
and lost, with their totals. Goals (one-time and milestones) are for the totals but the elevation lost, and for the active
duration. Every exercise type has them all; a watch gives fewer to some (no GPS on a treadmill). Anything else is refused, as Health Services rejects what its capabilities do not list.

- **Updates** go out at each change of state, at each new value, and once a second while the exercise is active, on the
  main looper. `settle` ignores that tick as it does a sensor's (`Sensors.Tick`).
- **Active only.** Steps, distance and calories count while the exercise is active; the heart rate is still told while it
  is paused. A resumed exercise measures distance from where the device then is.
- **Distance** is the ground between fixes when the app asked for GPS. A jump faster than 100 m/s is somebody moving the
  device (`location LAT LNG`) and does not count. Steps alone cover no distance: give it with `whs distance`.
- **Goals:** a one-time goal is told in `latestAchievedGoals`, a milestone in `latestMilestoneMarkerSummaries`, with the
  totals and the active time since the one before. A jump over several milestones gives one summary. The summary names the
  goal as the app made it, first threshold included; what a watch puts there was not checked.
- **`device phone`:** what is bound hears nothing more, the update each second included, until the device is a watch again.
  `sensor reset` brings back the launch's `--sensor` values, and nobody walked those steps.
- **Without a place** (`whs gps no-gnss`) there are no locations and no distance; the ground covered meanwhile is not counted later.
- **No listener:** the amounts, the goals and an end wait for the next one. The exercise lives in the app's process, so it ends with it.
- **Starting** while one is in progress ends that one as superseded.
- **Averages** count each reading at the start, once a second and when that reading changes. GPS updates do not add heart rate samples.
- **Speed and pace** are the last fix's speed (`location run`), or `whs speed M/S`; standing has no pace. The absolute elevation
  is a fix's altitude (a GPX track's `<ele>`; the built-in routes have none), or `whs elevation METRES`, and what it rises and falls while the exercise is active is gained and
  lost. `whs cadence N` and `whs vo2max N` are the other two; `off` takes a reading away.
- **Auto-pause** is `whs auto-pause` and `whs auto-resume`, for an app that turned it on; apksim does not watch for a stop
  by itself. Biking, hiking, running, treadmill and walking can have it. An app's own pause and resume work on an auto-paused one.
- **Ended by the watch:** `whs end pause-expired|missing-listener|prepare-expired|permission-lost`, with that reason. A
  revoked permission ends by itself an exercise that needs it. A watch ends one five minutes after the last listener went;
  here only the command does.
- **Another app's exercise** is `whs other-app running` (`off` ends it): `getCurrentExerciseInfo` tells of it, it ends the
  app's own as superseded, and the app's start ends it.
- `getApiVersion` answers 2, so the client itself refuses what came later (debounced goals, batching modes, type configs).

Google's ExerciseSample binds its workout service and starts it, so it needs the two to be one instance
(`BoundServices.start`).

## PassiveMonitoringClient (`PassiveService`)

Data types are the heart rate, and steps, distance, calories and floors, each as an amount and as the day's total; goals
are for the day's totals. The one health event is a fall (`whs fall`), the only one the client has a name for.

- **Two registrations**, a callback and a `PassiveListenerService` of the app, each with its own config. Setting one
  again replaces it. The service is bound at its first event and stays bound until the registration ends. It is called on
  a thread of its own (`apksim-whs-binder`), as on a watch, where that is a binder thread and not the main one.
- **Events** go out as things happen, to the service too, where a watch batches its data. `flushAsync` so has nothing to
  send. A new registration first hears the current heart rate, the day's totals that are not zero and goals already reached.
- **Goals** are reached once a day each, and again the next day. Registering again starts over: a goal the day has already
  reached is told once more. What a watch does then was not checked.
- **User activity** is an exercise while one is active or paused (with its type), else asleep after `whs asleep`, else
  passive. It is told at registration and at each change, and needs `ACTIVITY_RECOGNITION`. That a fall needs no
  permission is an assumption.
- **A lost permission** (`permission revoke`, `pm revoke`, `UiAutomation.revokeRuntimePermission`) ends each registration that
  needs it, with `onPermissionLost` as the last it hears. A measure callback ends too, and is told nothing. A device also ends the app's process, which apksim does not, so there only the service would hear it.
- **Distance** between location fixes counts for the day only while an exercise measures it; otherwise give it with
  `whs distance`.
- `getApiVersion` answers 4, the least the client registers a listener with.

## Checks

`scripts/health-services-check.sh APK OUT [IMAGE]` drives `testapks/wearapp` (client 1.1.0, target 36) and reads what the
client was told. It first runs
`HealthServicesTest` from the app's androidTest APK: two tests per client in one process. The `app` leg of `ci-smoke.sh` runs it. `--samples DIR OUT [IMAGE]` drives Google's sample apps
(github.com/android/health-samples; client 1.0.0, target 35), built from an unmodified checkout. It is run by hand; last
at commit 32035271.

## Not done

- Passive monitoring: a registration kept after the app's process ends.
- Exercises: sport-specific data (strokes, laps swum, golf shots, repetitions), ending one
  by itself after five minutes without a listener, keeping one over a process restart.
