# Experimental Chromium Android WebView provider (offline demo)

Opt-in experimental plugin for running a locally supplied, unmodified arm64 standalone Android
WebView provider APK (`com.android.webview`) in `apksim`, focused on Chromium compatibility
alongside the default `WKWebView` (macOS) and `WebKitGTK` (Linux) backends (issue #1403).

Everything in this directory is built from source outside `work/apksim.jar` and
`work/runtime/android-all-flat.jar`. Normal launches, `WKWebView`, `WebKitGTK`, `apksim beam`,
and `startup-gate` are completely unaffected when this plugin is not enabled.

## Scope and current limitations

- **Apple Silicon macOS first:** `build.sh`, `check.py`, `librights.dylib`, and `RightsCheck`
  target Apple Silicon macOS first. No public CLI flag is exposed yet.
- **Offline demo only — network isolation is follow-up work:** Chromium's network stack does not
  yet route through `apksim`'s `PageProxy` or network-isolation controls. The launcher refuses the
  option without `--no-network`, refuses `--no-sandbox`, `APKSIM_NOCACHE`, or a preset
  `APKSIM_SANDBOXED`, and refuses non-macOS hosts (where the launcher has no network sandbox) so
  native sockets cannot bypass the sandbox. Do **not** use accounts,
  untrusted content, or network access; network isolation must be sorted before wider use.
- **Default engine only:** Targets the default engine (Robolectric shadows, `ShadowSimParcel`, and
  `RemoteBinders`); the launcher refuses `--engine art` / `--engine droidsim` when enabled.
- **Process model:** The Chromium renderer runs in a separate local JVM under the same macOS user
  as the parent process, which does not confer Android UID or sandbox isolation.

## Building and running the offline demo (Apple Silicon macOS)

From the checkout root, after `scripts/setup.sh`, `scripts/build-native.sh`, and
`scripts/build.sh` (with JDK 24, Android SDK platform 36, build tools 37.0.0, and an Android NDK;
override with `ANDROID_JAR`, `BUILD_TOOLS`, and `ANDROID_NDK_HOME`):

```sh
experimental/android-webview/build.sh
python3 experimental/android-webview/check.py "$PROVIDER_APK" --sha256 "$PROVIDER_SHA256"
```

`PROVIDER_APK` may be either the standalone arm64 `com.android.webview` APK itself or a directory
containing `provider.apk`. Supply the expected SHA-256 independently.

## Architecture

- **`experimental/android-webview/build.sh`** compiles:
  - `librights.dylib` (`native/rights.c`): minimal JNI `SCM_RIGHTS` descriptor-passing helper
    (checked for zero `setlocale` imports).
  - `libwebviewchromium_plat_support.so` (`native/plat_support.c`): minimal arm64 Android NDK
    shim registering Chromium's `DrawFunctor`, `DrawGLFunctor`, and `GraphicsUtils` tables so
    software rasterization (`AndroidBitmap_lockPixels` + `Canvas.drawBitmap`) runs without
    device-private `libhwui.so` / `SkCanvas` internals.
  - Provider shadows (`ProviderWebView`, `ProviderCookies`, `ProviderZoom`), isolated-service
    `Bridge`, and the `SCM_RIGHTS` `DescriptorTransport` implementation (`Rights`, registered with
    core `RemoteBinders`) from `src/main/java/dev/apksim/`.
  - JVM unit checks (`BridgeCheck`, `RightsCheck`, `RemoteBindersCheck`), `classes.dex`
    (`helper/NativeLoad.java`), `renderer.apk` (`renderer/`), and the self-contained offline
    verification APK `fixture.apk` (`fixture/`).
  - A separate flattened framework JAR (`work/experimental/android-webview/android-all-flat.jar`,
    built by `experimental/android-webview/framework.sh`) so the default
    `work/runtime/android-all-flat.jar` stays untouched.
- **Opt-in activation:** Only when `./apksim` is passed
  `--no-network --jvm -Dapksim.experimental.androidWebView.path=...` outside `beam` on the default
  engine, the launcher runs cold with `work/experimental/android-webview/classes` appended to the
  classpath and `work/experimental/android-webview/android-all-flat.jar` in place of the default
  flat framework cache, while `ElfLoader` enables the native provider hooks (`libandroidfw.so`/
  `libcutils.so`/`libhwui.so`/`libui.so`/`libutils.so`/`libc++.so` `DT_NEEDED` acceptance, software
  `WebViewFunctor_queryPlatformRenderMode` -> `0`, and stripping `EGL_ANGLE_platform_angle*`
  client extensions).
- **Offline verification (`experimental/android-webview/check.py`):** Stages read-only links to
  the SHA-256-verified provider APK (`provider.apk` and `resources.apk`), extracts
  `lib/arm64-v8a/libwebviewchromium.so` beside `libwebviewchromium_plat_support.so`, writes the V8
  `--jitless` command-line file (`apksim.experimental.androidWebView.command`), opens `AF_UNIX`
  `SOCK_DGRAM` socketpairs (`SO_RCVBUF` 64 KB) for `Rights` (`SCM_RIGHTS`), and launches two
  isolated renderer JVMs (`0`, `1`) plus the parent JVM with
  `--headless --no-network --no-autofill` and disposable data slots.
- **What `check.py` verifies:** `WebView.getCurrentWebViewPackage()` before Chromium startup,
  single `WebViewFactoryProvider` initialization, isolated renderer binding
  (`PARENT remote endpoint 0`), `@JavascriptInterface` calls and non-main callback thread,
  `CookieManager` + `HttpOnly` + `removeAllCookies`, visible rendered pixel output (`start.png`),
  touch `tap` (`tap.png`), text input `type Hello42` (`input.png`), vertical `swipe` scrolling
  (`scroll.png`), `WebView.destroy()`, and clean exit `0` of all three JVMs.
