# Wear OS complications

A complication is a small value on a watch face (the next alarm, the steps so far) that another app supplies. The app has a
`ComplicationDataSourceService`; the system binds it for a slot of the watch face, says which type of data the slot shows,
asks, and gives the answer to the face. An app that has sources has seldom a face, so they are tried without one.

## Parts
`WearComplications` (runtime): the `complication` command, which is the watch face with one slot. The answer is text and nothing
is drawn, so unlike a tile it needs no APK of ours and works wherever apksim does. Nothing loads it before the command is used.

- **The AIDL is spoken in parcels** (`IComplicationProvider`, `IComplicationManager`): R8 renames an app's copy of the interfaces, so
  calling them by reflection fails for the APKs people ship.
- **The data is read from the parcel too**, a type and a Bundle. Its keys are the same in androidx and in the older
  `com.google.android.support:wearable` (`ComplicationProviderService`), whose classes have other methods, and which R8 may strip of them.
- **A text is asked of the app's own `ComplicationText`**: `getTextAt`, which androidx's rules keep, or the older `getText`. So countdowns
  and times come out as the app's version of the library writes them. Without either, a plain text is read from its parcel, and a
  time says that it cannot be.

## What a source gets
- Bind, `onComplicationActivated`, then a request. `refresh` is another request. Another `show`, or `remove`, is
  `onComplicationDeactivated` and an unbind. Each `show` is a new slot, with a new id.
- A type it declares in `SUPPORTED_TYPES`, its first unless one is named. A watch offers the user no other.
- A request again every `UPDATE_PERIOD_SECONDS`, five minutes at the least, the shortest that Android's documentation says a watch keeps to.
- `tap` sends the data's `PendingIntent`.

`complication` answers with what a face would draw now: the texts on the app's clock (`clock`), and of a timeline the entry
for this moment. `not-valid-now` is data outside its valid time range, which a face does not draw or tap. `no-data` is the source's own answer. An answer of null means nothing has changed, and keeps the data. A
source that answers nothing in 20 s, the time the library documents, is an error, in the answer and on stderr; it keeps its data for `tap`, and an answer
that comes later is taken. One whose `onBind` returns null is an error too. One that throws in `onComplicationRequest` ends the app: androidx runs that
on the app's main thread, so it is an uncaught exception there, as on a device.

## When the app asks for an update
`ComplicationDataSourceUpdateRequester` has two ways, and `WearComplications.answerUpdateRequests` answers both from the first `show` on.
- **A broadcast** to the watch's own app (the older library, and androidx up to Android 15; androidx 1.2 on any): `RemoteBroadcasts.sent` hands
  every broadcast the app sends to `systemApp`. The source is asked again when it is the one shown, and one of the ids is its own. As
  for a tile, a request that is out is answered first and updates come a second apart, as an app may ask for one while it answers.
- **The Wear SDK** (androidx 1.3 from Android 16): `Sdk.getWearManager(context, ComplicationsManager.class)`. The library asks which of the app's
  complications are active, asks its own source, and hands over the data, so `answers` grows and `requests` does not. The data comes as the Wear
  SDK's `ComplicationData`; `toWire` writes it with the names a complication's parcel has, and its texts become the app's own
  `ComplicationText`, so all that follows is the same. Without these classes the request crashed the app (`NoClassDefFoundError`), so they are
  there on every watch, and say that nothing is active until a `show`. An update names the slot only, and a source may have been replaced in it while it
  had yet to answer. So each manager the app gets keeps which sources it was told of, and an update is refused where the slot has another source or type by then
  (`complication N is not active`). androidx gets a manager for each update. An app that uses the Wear SDK itself may do otherwise:
  an update by a manager that never asked is taken without this check, one that was asked again since cannot be told from a new one, and one that is kept and
  asked only once is refused for a source that came later.

## The watch's own
A watch has sources of its own, which a watch face asks for by number (`SystemDataSources`) and the user can choose. `WearSystemComplications` has those that need
nothing but the device: `battery` (1), `date` (2), `time` (3), `steps` (4), `world-clock` (5), `notifications` (7), `day-of-week` (13), `day-and-date` (16) and `heart-rate` (17). They are for the slots of a
watch face (`watchface set SLOT battery`), not for `complication`, which tests the app's.
- Types, texts and titles are those of the sources in a Wear OS 6.1 emulator image (its system UI, read, not run), without their taps, which open the watch's own apps. The
  words in the descriptions are English in any language, and the icons are Material's.
- Times and dates are texts that follow the clock by themselves. The pattern is the language's, the first that never takes more than seven characters. The battery, the
  notifications, the steps (`sensor steps`), the heart rate (`sensor heart-rate`, `--` without one) and, for `time` and `world-clock`, the user's 12 or 24 hours are looked at once a second while a slot shows them. The battery is
  always full, as apksim has nothing that sets it.
- The texts are the `ComplicationText` of the tile host's APK, as a face may have come without one.

## Checked
- `scripts/wear-complication-check.sh` on the fixture's `CountComplication`, `ClockComplication` and `BrokenComplication` (`testapks/wearapp/watchface`). And on `OldComplication` of `testapks/wearapp`, for the older library. In
  `ci-smoke.sh`'s part `wear`. The app asks for updates while nothing is shown (as it starts, and as its source is taken away), and the older one twice at once.
- By hand: a source that declares 60 s in `UPDATE_PERIOD_SECONDS` is asked again after five minutes, and one that throws ends the app with exit 10.
- By hand, unmodified: Home Assistant's release APK for Wear OS (2026.12.3, R8), signed out: both sources answer, and a tap on the second opens
  its settings.
- By hand: a debug build of Google's `Complications` sample, all nine sources, which cover the eight types and no data.
  Its tap asks for an update, by broadcast.

## Not done
- Drawing one without a watch face: `watchface` draws those of a face's own app (wear-watch-faces.md), `complication` none, one at a time.
- Values and texts bound to a sensor or to the time by an expression (`DynamicFloat`, `DynamicString`): `value=dynamic`, and a text's fallback.
- The rest of the Wear SDK's `ComplicationsManager`: only what androidx 1.3.0 calls is there, and `getTargetWatchFaceSafety` is always 0.
- The watch's sources for app shortcuts (6), the next event (9), sunrise and sunset (12) and a contact (14).
- Preview data, a source's configuration activity before it is first used, the requests every second some system apps are allowed
  (`onStartImmediateComplicationRequests`), and which watch faces a source calls safe.
- How long a real watch waits for an answer was not measured.
- An app of the older library that R8 has shrunk: how its texts are then read is written from the library's rules, and not run.
- `kill-restore` and a replay from a checkpoint: the new process has no active complication.
- `complication` in a test run (`--instrument`), which has no control channel of its own.
