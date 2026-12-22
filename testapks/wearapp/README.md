# Wear Compose crown and ambient check

From the repository root, with Android SDK 37 and the runtime built:

```sh
(cd testapks/wearapp && ../composeapp/gradlew assembleDebug)
apk=testapks/wearapp/build/outputs/apk/debug/wearapp-debug.apk
scripts/wear-check.sh "$apk" work/wear
WEAR_MODERN=1 scripts/wear-check.sh "$apk" work/wear-modern
WEAR_BUTTONS=1 scripts/wear-check.sh "$apk" work/wear-buttons
```

The default activity uses the wearable shared library. The second run needs a runtime
with the wear-sdk activity ambient API. Both activities use Wear Compose's own
`TransformingLazyColumn` focus and rotary handling. Neither needs a companion or GMS.

The third run shows what `androidx.wear.input.WearableButtons` says of the watch's
hardware buttons, presses each, and reads the crown through the older
`com.google.android.support:wearable` library.

The check launches a fresh watch, scrolls away from the first row, enters ambient,
wakes to the same frame and scrolls back. It saves PNGs and control replies at each
step. Pass a Linux image as the third argument to test it instead of the local runtime.

`MeasureActivity` uses Health Services' client; `scripts/health-services-check.sh "$apk" work/health` drives it.

The app also has five tiles, drawn by apksim's tile host:

```sh
scripts/build-tile-host.sh
scripts/wear-tile-check.sh "$apk" work/wear-tile
```
