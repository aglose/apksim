# Weather on a watch (`dev.apksim.wear.Weather`)

A watch face written in the Watch Face Format shows the weather through `[WEATHER.*]`. The format's runtime binds Wear OS's
weather provider for it, `com.google.android.wearable.dwf.weather`. On a watch device apksim is that provider
(`Weather.install`, from `SystemFeatures`); on any other device neither class is loaded, and the service is made at the
first bind. Nothing is fetched and nothing is stored.

- **Values** are set with `watch weather` (control-commands.md) and are the same on every launch until then: clear, 21 C,
  24 to 16 C today, 10 % precipitation, UV index 3. An hour or a day that is not set follows from now's values, so one
  command changes the whole forecast. Every change is told to the clients that registered.
- **The service** (`WeatherService`) answers `getWeatherData`, `registerForUpdates`, `unregisterFromUpdates` and
  `requestUpdate`. Each message is one Bundle. The transaction codes, keys and units were read from the provider and the
  runtime in the Wear OS 6.1 system image, since the library is not published. A change is an explicit
  `com.google.wear.weather.WEATHER_DATA_UPDATED` broadcast to the component a client registered, without the weather.
- **Time.** The runtime takes the last hour that has begun, unless its `validityEnd` is past, and the last day by its date,
  until that day ends. So there are 24 hours from the start of this one, each ending where the next begins, and 7 days
  from midnight, all on the app's clock (`SimClock`). A client that asked before `clock` moved the time on has none for the
  new time until it asks again, as on a watch. `isDay` is 6:00 to 18:00.
- **Class names.** A Parcelable inside a Bundle is written with its class name, which has to be the library's
  (`WeatherState`, `WeatherDayState`, `WeatherAttribution`). If the runtime jar had classes of those names, they would
  hide the client's own. `WeatherService` therefore makes them with ASM in a class loader of its own, and only writes them.
- **Between tests** `SimRunner.resetState` puts a launch's weather back and forgets who registered.

## Checks

`scripts/wear-weather-check.sh APK OUT [IMAGE]` drives `testapks/wearapp`: two tests in one process, then a screen that
reads the answer as the runtime does. The client's code there is written from the same protocol, not Google's. By hand, the
library's own classes, loaded from the image's Watch Face Format runtime, read every field of the answer, the error and the
registration's reply (2026-12-24, on Linux). Google's APK is not in the repo.

## Not done

- A whole watch face: apksim does not run Watch Face Format faces.
- Permissions: a watch lets only holders of `com.google.wear.permission.RECEIVE_WEATHER` bind, and here any app can.
- `dayIndex` is counted from today, a guess: the runtime does not read it. Precipitation at night is the day's.
- The error a watch gives for a missing location (codes 2, 7 and 8): `watch weather off` is code 1, "no data".
