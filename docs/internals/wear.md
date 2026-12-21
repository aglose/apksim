# Wear OS Platform Compatibility (`com.google.wear.*`, `dev.apksim.wear.*`, `gms-wearable`)

Issue #1052 extends `apksim`'s Wear OS support so unmodified Wear OS APKs run and can be tested in CI
with zero startup or memory regression on ordinary phone launches and standby JVMs.

## Isolation Guarantee

- Core Wear platform services (`dev.apksim.wear.*`) are gated on `Device.peek().watch()` (or explicit
  Wear launch flags / commands) and never loaded on phone launches or standby JVMs.
- `com.google.wear.*` platform library stand-ins live in `apksim.jar` (automatically keyed by
  `ClassCache.keyPart` and preferred over compile-only stubs bundled in APKs) and load strictly on demand.
- GMS Wearable Data Layer (`gms-wearable`) lives in `plugins/gms-wearable/` and is built outside
  `work/lib/` into `work/plugins/gms-wearable/gms-wearable.jar` (`scripts/build-plugin.sh gms-wearable`).

## Subsystems

1. **Modern `wear-sdk` (`com.google.wear.*`) & unified ambient:**
   `Sdk` (`VERSION.WEAR_SDK_INT = 35`), `AmbientManager`, `RemoteInteractionsManager`, `WearSettings`,
   `ComplicationsManager`, `WatchFacePushManager`, and `DisplayOffloadService`. `ambient on [burnin] [lowbit]`
   and `ambient off` drive both legacy `WearableActivityController` and modern `AmbientManager`.
2. **Watch input, display, settings & `PackageManager.getProperty`:**
   - `ShadowSimViewConfiguration`: `getScaledVerticalScrollFactor` / `HorizontalScrollFactor` (`64 * density` on watch).
   - `ShadowSimInputManagerGlobal`: rotary encoder `InputDevice` (`SOURCE_ROTARY_ENCODER`, `AXIS_SCROLL` range).
   - `Host`: `rotary N` attaches `ROTARY_ENCODER_ID`; `stem [primary|1|2|3]` sends `KEYCODE_STEM_*`;
     `shot --round FILE.png` masks headless screenshots with `FrameStream.roundMask`.
   - `DeviceSettings`: watch-gated `Settings.Global`/`Secure` defaults.
   - `ShadowSimPackageManager`: lazy manifest `<property>` lookup in `getProperty(...)`.
3. **Shared lazy external Binder seam:** `dev.apksim.ExternalBinders` (from #1051).
4. **Wear Health Services (`dev.apksim.wear.health.WhsService`):** raw Binder/Parcel emulation for
   `com.google.android.wearable.healthservices`, bridged with `Sensors`, controlled via `whs ...`.
5. **Headless Wear Tiles & Widgets (`dev.apksim.wear.tiles.TileHost`):** `--tile COMPONENT`,
   `tile list|show|refresh|event`.
6. **Complications, Watch Faces & DWF (`dev.apksim.wear.watchface.WatchFaceHost`):**
   `--watchface COMPONENT`, `--dwf-runtime APK`, `complication list|request`, `watchface list|show|ambient|tap|dwf`.
7. **Unified `WatchState` & Weather Provider (`dev.apksim.wear.WatchState`, `WeatherProviderBinder`):**
   `com.google.android.wearable.dwf.weather` Binder, `watch state|weather ...`.
8. **Opt-in Wear System UI launcher (`dev.apksim.wear.launcher.WearLauncherHost`):**
   `--launcher`, `launcher status|enable|home|swipe left|right|tile N|picker|pick N|apps`.
9. **Paired phone↔watch GMS Wearable Data Layer (`plugins/gms-wearable`):**
   `--plugin gms-wearable`, `--plugin-opt gms-wearable.brokerListen=PORT` / `broker=HOST:PORT`, `wearable ...`.
10. **Fixture & CI verification:** `testapks/wearapp/` + `scripts/wear-check.sh`.
