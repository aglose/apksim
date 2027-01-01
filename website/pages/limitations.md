---
description: "What apksim simulates and what it lacks: no Google Play Services, one Android version (API 37), one process per app, native library rules and sandbox limits."
title: "Limitations: what is real and what is simulated"
---

<div class="page-hero" markdown>

# Limitations

<p class="sim-lead">apksim is a fast UI and logic runtime, not a full Android device. Know where it simulates system behaviour before relying on it for release verification.</p>

</div>

This page is about apksim, the open-source project at [github.com/aglose/apksim](https://github.com/aglose/apksim). The limits of `android apksim`, the simulator in Google's Android CLI, are not the same: [apksim vs. Google's droidsim](apksim-vs-droidsim.md) tells the two apart.

[See weekly app launch results →](https://apksim.dev/compatibility/)

!!! tip "Audit your APK in seconds"

    Run `apksim compat app.apk` (needs Python 3) to check an APK without starting it: libraries for this CPU, 16 KB pages, missing native libraries and imports, incomplete split sets, what its manifest declares that apksim ignores, and the simulated or missing services it refers to. See [Check an APK before launch](devices-and-launch-options.md#check-an-apk-before-launch). `scripts/subsystem-audit.py app.apk` lists every Android subsystem the APK references (Play Services, camera, sensors, Bluetooth, NFC, telephony, Health Connect, etc.) with apksim's support status and the relevant flags for each.

## What is real vs. simulated

| Area | How apksim handles it |
|---|---|
| **Android framework & UI** | Real AOSP Android 17 (API 37), Skia, HWUI, and SQLite. In running apps, hardware-accelerated windows on the main thread receive one-shot `registerFrameCommitCallback` callbacks after the renderer submits the frame, even if the image reader returns no new image. Instrumentation-only draws do not deliver them. On macOS, do not set `APKSIM_DEVICE_PATHS=0` because concurrent database queries can then freeze the app. |
| **Native I/O** | On an Apple Silicon Mac, native libc and POSIX calls — including vector, positional, directory, link, and `libSystem`-bound functions — keep a cached Android `__errno()` pointer up to date across calls. Math functions, string functions, `malloc` and its kin and `fork` are left out: a cached pointer does not see the `ENOMEM` or `EAGAIN` of a failed `malloc` or `fork`. |
| **Thread stack traces** | Direct calls to `Thread.getStackTrace()` on the current thread include Android's native `VMStack` frame, so logging libraries can locate their callers at the expected stack depth. |
| **Mac input** | When the input queue is nearly full, consecutive drag moves can be combined. Matching wheel ticks add up. Accepted mouse and two-finger presses reserve space for their lifts. Other input can still be dropped under overload. |
| **Legacy time zones** | The legacy `android.text.format.Time` uses ICU time zone data for 32-bit epoch seconds. Historical offsets and daylight saving transitions may differ from a device with a different database, and ICU can recognize custom GMT offsets and aliases that a device's zone database may not. |
| **Text selection** | You can select and edit text. The floating magnifying lens stays hidden. |
| **Google Play Services** | Not present. Apps that require Play Services at launch must guard or mock those calls. A source checkout has two experimental stand-ins, off by default and not in releases: `--experimental-gms-location` answers `getLastLocation()`, `getCurrentLocation()` and location updates, and `--experimental-gms-wearable` answers connected nodes, messages, requests, data items, capabilities and channels, also between two running instances, opens a link on the other one for `RemoteActivityHelper`, and wakes the app's `WearableListenerService`. |
| **Other apps & intents** | A launch runs one app, with no other apps installed; `apksim os` runs several together in a window on a Mac, and `apksim os --headless` runs two or three without one, also on Linux, with activities, bound services, broadcasts and content providers across them ([Several apps at once](multi-app.md)). `http(s)` and `mailto` open on the Mac, and so does a picture or PDF the app asks to view (an app that first checks for a viewer finds none); sharing uses macOS share sheet; a stand-in browser answers OAuth browser checks, and a stand-in WebView provider (`com.google.android.webview`, fixed provider) answers `WebView.getCurrentWebViewPackage()`, `getPackageInfo` and `webviewupdate` provider queries. Opening Android's general Settings (not for a result) shows a notice that points to the `locale` command and `--locale` for the language; Wi-Fi Settings, and general Settings asked for with a package, throw `ActivityNotFoundException` for the app to catch. |
| **Activity results** | When a foreground activity finishes and returns directly to its caller in the same app, the caller gets the result saved at `finish()` before it resumes. Nested returns keep their own request codes. Later edits to the result Intent do not reach the caller. This ordering applies to a running app. A test using the instrumentation harness has its own activity stack. An opaque activity stops the one it covers immediately in apksim. On a phone a quick return during the window animation can leave the caller paused throughout. |
| **Camera** | Simulated (`--camera fake`): 30 fps test pattern or static image via Camera2/CameraX. `scripts/webcam.py` shows it the Mac's webcam. |
| **Socket queues** | On a Mac, TIOCOUTQ reports bytes queued for sending using SO_NWRITE. The value may differ from a Linux TCP queue. |
| **Sensors** | Simulated (`sensor` command): accelerometer follows rotation; light, proximity, steps, hinge angle, and shake can be scripted. |
| **Health Connect & Bluetooth** | Scripted via `--health` and `--ble` presets/files and the `bluetooth connect` command rather than real hardware. `scripts/ble-bridge.py` puts a real BLE peripheral in front of an app, through the computer's own Bluetooth. |
| **Native library loading** | System and Runtime loads from JNI in an app library use the app loader. System.mapLibraryName returns Android .so names. A file still needs a supported ABI. |
| **Process memory maps** | On a Mac, each read-only open of `/proc/self/maps` or `/proc/self/smaps` lists the process's current mappings, including the JVM and loaded Android libraries. Reopen the file to see changes. Replacing part of a library with anonymous memory leaves those pages unnamed. Exclusive creation fails with `EEXIST`, including `fopen` and `freopen` with `wx`. Truncation fails with `EACCES`. A private mapping can lose its file name when all its pages have been written and macOS no longer reports the file offset. Proportional and referenced memory in `smaps` are estimates. |
| **Native libraries that check their own code** | On an Apple Silicon Mac and arm64 Linux, apksim changes a few instructions of a native library in memory as it loads, such as direct system calls (`svc #0`) and reads of the thread pointer. The file stays as it is. A library that compares its code with a checksum, as anti-tamper protection does, takes this for tampering and may end the app, crash or refuse to work. On a Mac the log can end with `native code ended the process (the exit_group system call)`. This cannot be turned off: use a build of the app without that protection, or an emulator or a device. |
| **App bundles & splits** | A bundletool `.apks`, `.xapk`, `.apkm` or a folder of APKs runs as one app (every feature split installed). Isolated splits, components declared only in a feature split's own manifest, and on-demand delivery (Play Core's `SplitInstallManager`) are not simulated. |
| **Enum annotations** | A renamed enum field in a runtime annotation can be resolved when the enum initializer constructs simple two-argument constants in straight-line code, including direct `Enum.<init>` calls, unreferenced constants whose fields R8 omitted, and large enums with register moves. Enums with extra constructor arguments, constant-specific bodies, or other initializer code are not resolved and still use the field name, so reflection can fail if that name changed. |
| **Code loaded at run time** | `DexClassLoader`, `PathClassLoader`, `DelegateLastClassLoader` and `InMemoryDexClassLoader` load APKs, jars, `.dex` files and buffers. Their classes are kept translated between launches, their native libraries are loaded (for the device's 64-bit ABI), and files a library adds to the app's class path by reflection on `Context.getClassLoader()` (Play Core's SplitCompat, hot-fix frameworks) are found. A hot fix cannot replace a class the app has already used, and a library that looks for `pathList` in `SomeClass.class.getClassLoader()` instead does not find it. Native libraries are never unloaded. |
| **Flutter, React Native and other toolkits** | Flutter release builds run on an Apple Silicon Mac and in the Linux image as an early version: they draw with the engine in the APK (plugins' textures and embedded Android views too) and take touches and typed text. `nodes`, `tap-text` and `ui` see their screens, at a price: the first of them turns accessibility on in the app, which then builds its semantics tree with every frame, until it ends. On a Mac they need an OpenGL ES library, ANGLE, which apksim does not include: [`apksim gles install`](installation.md#flutter-apps-on-a-mac) gets it, or apksim uses the Android SDK emulator's. Without one the app stops with a line that says so. The Linux image has one, Mesa, which draws on the CPU: the first frames of a new screen can take several tenths of a second, and curves have jagged edges. Debug builds run too, with `flutter run`, `flutter attach`, hot reload and hot restart ([The adb device](adb-device.md)) on a Mac (in the Linux image only their start was checked); checked with Flutter 3.50.4, and the engines of 13 versions from 3.13 on have what apksim changes for them. All three React Native apps in the test corpus reach a first frame. For apps that wait on `setTimeout` or `requestAnimationFrame`, apksim aligns timer deadlines with Android frame time when it can identify `JavaTimerManager.createTimer`, including copies relocated under a different package prefix. The clock that method calls may be renamed or inlined by R8. Renaming or inlining `createTimer` itself, or renaming its class, prevents the fix from applying, and so does a clock wrapper that does more than return `System.nanoTime()`; `setTimeout` callbacks then may never run ([keep rules](https://github.com/aglose/apksim/blob/main/docs/recipes/react-native.md#current-react-native-support-read-before-adopting)). Worker timer starts include elapsed time within a frame and during an idle sleep, up to the time the main loop can replay. A Swift app made with Skip (HowdySkip 1.8.13) runs on an Apple Silicon Mac: its screens draw, and what it saves is there after a restart. Go libraries (WireGuard, gomobile) run on arm64: their own Linux system calls are answered on a Mac, though they cannot start child processes there. |
| **WebView** | On an Apple Silicon Mac (WKWebView) and in the Linux image (WebKitGTK), web addresses and pages the app passes as text are shown, run their JavaScript, and take touches, scrolling and typing. Cookies are shared with `CookieManager`. They can go back and forward, and load from the app's assets and files. In `apksim beam` (or a Linux image built with `ENABLE_WEBVIEW=0`), pages stay blank. See [WebView pages](#webview-pages). |
| **JavaScript without a WebView** | `androidx.javascriptengine` runs scripts on a Mac, with the system's JavaScriptCore: values, errors, scripts from files, separate isolates, and closing an isolate or the sandbox stops a script that does not end. Awaited promises, named data, heap limits, console messages and message ports are not there, and `isFeatureSupported` says so. The sandbox ends if an isolate takes more than 1 GB or the service cannot send a result. A desktop app crash releases its connection for a relaunch even if the engine already died. Renaming AndroidX internals can prevent this cleanup. With `--peer`, scripts from an app-created pipe wait for local writers, including copies made with `ParcelFileDescriptor.fromFd`. A script’s declared length counts unread bytes only. A writer in another process or using a detached descriptor can leave the script incomplete. Scripts use the Mac's locale. For fractional time zones use a region name such as `Asia/Kolkata`. A raw offset such as `GMT+05:30` falls back to the Mac's zone. In the Linux image there is no engine: `JavaScriptSandbox.isSupported()` still answers `true`, and `createConnectedInstanceAsync()` fails ("bindService() returned false"). |
| **Indirect relocations** | Local ELF IRELATIVE resolvers run before constructors. On a Mac, rebuild for 16 KB pages if the result slot shares a page with code. |
| **SMS** | `SmsManager` sends nothing and calls no sent or delivered intent back. |
| **Microphone** | Simulated for `AudioRecord` and `MediaRecorder` (`--mic FILE.wav`), never the Mac's own. Without `--mic`, `MediaRecorder` writes silent AAC audio. |
| **Processes (`android:process`)** | One process per app: activities, services and receivers declared in another process run in the app's one process; a content provider declared in another process is not created. `--processes declared` runs them apart. See [One process per app](#one-process-per-app). |
| **File watches** | `FileObserver` skips missing watch directories. A watch on another directory in the same list can still deliver events. On a Mac, file events can take several seconds to arrive. |
| **PDF files** | On a Mac, `PdfRenderer` opens PDFs, with a password too, and draws their pages with the system's PDFKit, so text edges differ slightly from a device's. Reading a page's text, links, annotations and form fields (Android 15 and later) does not work. The Linux image has no PDF library: `PdfRenderer`'s constructor throws there. `PdfDocument` writes PDFs on both, each page as one image at 144 dots per inch on white, so their text cannot be selected or searched. |
| **Drawing into a Surface yourself** | `lockCanvas`, `lockHardwareCanvas` and `HardwareRenderer` work on the Surface of a SurfaceView, a TextureView, an `ImageReader` and a `SurfaceTexture`. On a Mac, the bytes of an `ImageReader` image that `lockHardwareCanvas`, `HardwareRenderer`, native code's OpenGL or a video decoder drew have blue first: `Bitmap.copyPixelsFromBuffer` reads them correctly, code that reads the bytes itself sees red and blue swapped. Frames that Java or Kotlin code draws with `EGL14` into an `ImageReader`'s or a `SurfaceTexture`'s Surface do not arrive. A producer does not wait for a free buffer, a frame is dropped instead; only one that draws into a video encoder's Surface waits, and native code's OpenGL that is ahead of a view's display. |
| **`GLSurfaceView` and `VideoView`** | A `GLSurfaceView` calls its renderer at the display's rate, and shows what it draws with `--gles on`; without it the view stays blank, as nothing is drawn. The same goes for an app's own EGL code on a `TextureView` or `SurfaceView`, as long as Java or Kotlin makes the context and calls `eglSwapBuffers`: native code can draw in between. (On an Apple Silicon Mac a library's own EGL shows its frames too, also without `--gles on`: see native code below.) In test runs (`--instrument`) only a `TextureView` shows its frames: a `SurfaceView` or `GLSurfaceView` gets no surface there. A `VideoView` prepares, reports its position and completes on time, without picture or sound. Media3 (ExoPlayer) shows video. |
| **Large ARM64 libraries** | Libraries using raw system calls can span more than 128 MiB when every patched site can reach a thunk before or after the image. Both banks identify the calling module for signal registration. |
| **Background work** | Supported: started/bound services, JobScheduler, WorkManager, alarms, and simulated FCM pushes (`push`). |

## Google Pay and eSIM

**Can I use Google Pay?** No. apksim has neither the Google Play services needed for in-app Google Pay checkout nor an NFC adapter for contactless payments. You can mock the payment result to test how your app responds.

**Can I activate an eSIM?** No. Apps see a phone with no SIM. apksim cannot download, activate or switch carrier profiles. Use an eSIM-capable phone to test activation. We’re exploring [simulated eSIM profiles](https://apksim.dev/roadmap/#esim) for app testing.

To test how your app responds to [mobile data](network.md), run `apksim --wifi off --cellular on app.apk`. The app sees a metered LTE connection. Traffic still uses the host’s network.

## One process per app

Unless you ask for [processes of their own](#processes-of-their-own), an app runs in one process in apksim, whatever its manifest declares. Activities, services and receivers declared with `android:process` (for example `android:process=":remote"`) run in that process too, on the same main thread:

- In an ordinary launch the `Application` is created, and its `onCreate` runs, once. On a device it runs again in each process the app starts. (A test run creates a fresh `Application` for each test, or for each class with some runners, as it does for any app, but statics persist across tests.)
- Statics, Kotlin `object`s and other singletons exist once, shared by all of the app's components.
- Each native library is loaded once, so its static state (C++ singletons, globals, `JNI_OnLoad` work) is shared too. A library that each process initialises separately can fail on its second initialisation, for example with "already initialized".
- `Process.myPid()`, `getpid()` and other process-wide ids are the same for every component. Code that compares them, or keys state by them, sees one process.
- A service in another process is bound without IPC: `bindService` hands back the service's own binder object, not a proxy, so arguments are not copied through a `Parcel`.
- A content provider declared with another `android:process` is not created at all, neither at startup nor when the app queries its authority. A call to its authority finds no provider: `query`, `getType`, `call(Uri, ...)` and `acquireContentProviderClient` return `null`, and `call(String authority, ...)` throws `IllegalArgumentException` ("Unknown authority").

### Processes of their own

`apksim --processes declared app.apk` runs the activities, services, receivers and content providers of each declared process in a process of its own, as a device does. Use it for an app whose processes keep separate state (a library initialised once per process, a singleton with a different implementation in each) or that has a provider in another process. Each process:

- starts when something first calls it (one of its activities opens, a start or bind of its service, a call to its provider, a broadcast for its receiver) and takes about half a second to start on a Mac, a second on Linux;
- runs `Application.onCreate`, and has its own statics, native libraries and process id;
- shares the app's files, user id, permissions and clipboard (but for a copy over 4 MB). The path of the data folder differs between processes, but each can open the other's.

If a process ends, its bindings are disconnected, those with `BIND_AUTO_CREATE` are then connected to a new one, and its binders are dead. `ActivityManager.getRunningAppProcesses()` lists the processes that run.

With `--engine art`, activities stay in the default process. Otherwise an activity of another process shows on the app's screen like any other and takes touches, keys, Back, intents and results. If its process ends, it closes, and the activity that started it for a result gets `RESULT_CANCELED`. If it was the only one and its process crashed, apksim ends with status 10, as for any crash.

Control commands that read the screen (`nodes`, `tap-text`, `ui tree`, `wait`, `settle`) are answered by the process that shows it, and `rotate`, `size`, `device` and `fold` reach every process.

What does not work yet: for an activity of another process, `screenreader`, `debug layout`, `events`, the ARTEMIS accessibility helper, `autofill fill`, the drawn software keyboard and replaying a recording. A job runs in the process its service declares, but alarms and jobs belong to the process that made them: they are lost when it ends, and another process's `JobScheduler` does not list them. Its notifications are shown with the app's others, and a `PendingIntent` can be passed between processes. Control commands and `settings put` that change the theme, locale, font scale, time zone, clock, network, location or sensors reach every process, and `ContentResolver.notifyChange` reaches the observers in each; a setting the app itself changes stays in the process it was made in. An ordered broadcast reaches other processes as a plain one. `--network record` cannot be combined with it. Test runs (`--instrument`), `apksim os` and web app sessions still use one process ([#877](https://github.com/aglose/apksim/issues/877)).

`android:isolatedProcess` services run in that process too, and `Process.isIsolated()` is false. `android:sharedUserId` is ignored: no other app shares this one's user id or files.

`ActivityManager.getProcessMemoryInfo` estimates the current process's managed memory from the JVM heap.
Other fields and other processes report zero. Use a device for PSS measurements.

## Native timestamps on a Mac

If a native view scrolls only after you release a drag, try a cold launch with
`./apksim --jvm -Dapksim.nativeUptime=true app.apk`. This experimental option keeps Android
uptime close to the Mac monotonic clock through startup and long main-thread stalls.
Timers that became due during a stall can run when the main thread resumes, and a timer posted
after blocking work in the same callback can fire early once the loop catches up. Because
Darwin's `CLOCK_MONOTONIC` counts host sleep (unlike Android's `uptimeMillis`, which excludes
deep sleep), closing the lid makes pending timers fire on wake. The wall clock is unchanged.
The option has no effect on Linux or in instrumentation runs.

## Recording and media sources

With `--camera fake`, use Camera2 and `MediaRecorder.VideoSource.SURFACE` to record the simulated
camera. Both camcorder profile APIs report sizes up to 1080p. The recorder writes H.264 video and
AAC audio, which is silent without `--mic`, in MP4 or 3GP files. It also accepts Canvas frames, and with
[`--gles on`](devices-and-launch-options.md) what the app draws with OpenGL. CameraX VideoCapture, the
legacy camera API, and recording limits and file rollover are unsupported.

`MediaCodec`'s H.264 encoder takes an input Surface (`createInputSurface`, `COLOR_FormatSurface`) where
the app's OpenGL draws: in test runs with an OpenGL ES library, and in a running instance with
`--gles on`. Video or camera pictures drawn into it from a `SurfaceTexture` (`updateTexImage`), as
Media3's Transformer does, arrive on an Apple Silicon Mac and in the Linux image; Transformer itself
has not been tried.

`MediaExtractor`, `MediaMetadataRetriever` and `MediaPlayer` can open finite HTTP and HTTPS sources.
The extractor and retriever download the file during `setDataSource`, so call it off the UI thread.
MediaPlayer downloads during preparation. Use `prepareAsync()` on the UI thread. The limit is 256 MiB.
Redirects with caller-supplied headers or cookies are unsupported. The same format limits as local files
apply. Framework MediaPlayer plays sound but draws no frames. It and `SoundPool` play WAV, MP3,
AAC (ADTS, MP4), Opus, Ogg Vorbis and FLAC (`.flac`, MP4) files; other formats, AMR among them, stay silent. MediaPlayer's playback speed changes the position,
the completion time and the pitch. The pitch and audio modes an app asks for are stored only. A device's audio output can reject speeds that apksim accepts, such as 8×. Before the
first start, a device can briefly start and pause the player to seek or to prepare it again, so its
speed then reads 0. apksim skips this and reads 1. Sync settings apply only until playback starts.
AudioTrack keeps its playback parameters but plays at normal speed.
`MediaSync` supports normal speed and pause with an AudioTrack and timestamped video.

For consecutive pictures from an MP4, use `MediaMetadataRetriever.getFramesAtIndex`. On a Mac it shares
the work of decoding from the preceding key frame within one call. Linux and sources that read through
the app's `MediaDataSource` decode each picture separately. Each returned bitmap still needs its own memory.

A video with a rotation, as phones record when held upright, is shown upright in a `TextureView` or `SurfaceView`
by `MediaCodec` and the players built on it, such as ExoPlayer. In an `ImageReader` or a
`SurfaceTexture` the app reads itself its pictures arrive as they are stored, and the texture's matrix does not say how to turn them.

WebRTC video (`org.webrtc`) shows in libwebrtc's `SurfaceViewRenderer` and in an app's own `EglRenderer`, on a `TextureView` or a
`SurfaceView`, with each frame's rotation, the mirroring and the crop to the view's shape, and in an `ImageReader` or
`SurfaceTexture` the app reads itself. Frame rate reduction, `pauseVideo` and an
app's own `GlDrawer` have no effect. One kind of WebRTC video does not show: the preview of the
device's own camera (`Camera2Capturer`), whose frames are OpenGL textures; with `--gles on` libwebrtc cannot set that capture up at all.

## WebView pages

On an Apple Silicon Mac (macOS 14 or later, backed by WKWebView) and in the Linux Docker image (backed by WebKitGTK 4.1 on a private Xvfb), a `WebView` shows web addresses (`loadUrl`) and pages that the app gives it as text, with `loadData` or `loadDataWithBaseURL`. This works with `--headless` and in screenshots too:

- The page's JavaScript runs, `evaluateJavascript` answers, and methods added with `addJavascriptInterface` return their values.
- `WebViewClient` and `WebChromeClient` hear the page start, finish, its title and its progress, are asked about links and redirects (`shouldOverrideUrlLoading`), and hear of errors with Android's codes.
- On macOS, if a page leaves an allowed link for another before the first page arrives, the first link's `onPageFinished` comes before the second page's `onPageStarted`.
- Even if the app allows a page to replace itself with a `data:` address, WebKit keeps the current page. The app hears `onPageFinished` and `settle` waits for the page to be drawn again.
- Pages use the network as the app does: `--network record`, `replay`, conditions, `--network-host` and `--network-trust` hold for them, and `--no-network` too. The app needs the `INTERNET` permission.
- Going back and forward works, over the pages' own `history` too: `canGoBack`, `goBack`, `copyBackForwardList`, `clearHistory`, `saveState` and `restoreState`.
- Cookies are the app's: pages have those set with `CookieManager`, and `getCookie` has those of pages, `HttpOnly` ones too. They last for the next launch.
- With `--engine art --webview offline` on macOS, local HTML with an HTTPS base shares cookies with
  the guest's `CookieManager`. HttpOnly values stay private to the app. Call `flush()` to save cookies in
  the guest data slot. These pages cannot fetch web resources.
- AndroidX WebKit's `WebViewCompat.addWebMessageListener` (`WEB_MESSAGE_LISTENER`) works with text messages. A reply to a frame inside the page does not reach it, and there are no message ports or ArrayBuffers. The ART engine supports it on macOS.
- On macOS the JVM runtime supports AndroidX WebKit `MULTI_PROFILE`. Call [`WebViewCompat.setProfile`](https://developer.android.com/reference/androidx/webkit/WebViewCompat#setProfile(android.webkit.WebView,java.lang.String)) before the first load, script evaluation or profile query.
  Views with the same name share cookies and local storage. Profile names and cookies last across launches. Local storage and cache last for the run.
  To [delete a profile](https://developer.android.com/reference/androidx/webkit/ProfileStore#deleteProfile(java.lang.String)), do so before opening it in that run.
  Linux, ART and beam do not support profiles. `PROXY_OVERRIDE` remains unavailable. All profiles use the same network options.
  Request interception, including redirects and retries, stays within the profile. WebKit identifies the profile for a CORS preflight (`OPTIONS`). If several views in that profile show the same origin,
  `shouldInterceptRequest` may receive the preflight on another one of those views.
- Taps, long presses, drags, flings and the mouse wheel reach the page, from the window, control commands and tests alike. The page and the lists inside it scroll, and `getScrollY` and `scrollTo` agree with `window.scrollY`.
- Keys and text go to the page's focused field. The on-screen keyboard (`keyboard soft on`) comes and goes with it, and suits the field's type. A `<select>` opens a dialog.
- `postUrl` works, and headers passed to `loadUrl` are sent, to that address and its site only.
- A file, a PDF too, or an `<a download>` link calls the app's `DownloadListener`, also for `blob:` and `data:` addresses. The page stays.
- Pages from the app load with their parts: `file:///android_asset/`, `file:///android_res/`, the app's files if `setAllowFileAccess` is on, and `content:` addresses.
- `shouldInterceptRequest` is asked about a page, its parts, `fetch`, frames and workers, so pages an app answers itself (`WebViewAssetLoader`) load, without the `INTERNET` permission too.
- `alert`, `confirm` and `prompt` ask the app's `WebChromeClient`, or else show Android's own dialog, and the page waits for the answer.
- Copy and paste in a page use the simulated device's clipboard.
- The page's elements are in `nodes`, `tap-text`, `ui tree`, `uiautomator dump` and UiAutomator, with their HTML ids as resource ids.
  Password fields show bullets even when the page gives them another ARIA role. The app's sign-in (`autofill`) ignores the page
  and can fill native fields the app adds inside the `WebView`.
  The accessibility tree carries up to 65,536 UTF-16 code units per string and 1,048,576 across the page. Longer text is cut short.
  An HTML id or link address that does not fit is left out.

What does not work yet:

- **`shouldInterceptRequest` for some servers.** It is called for an app's own pages at `https://localhost` and `http://localhost` (Capacitor, Cordova), but not for `localhost` with a port, under `--no-network`, for `127.0.0.1`, this Mac's own addresses, IPv6 addresses and `https` names with an underscore, nor for sites that browsers know as https-only from a built-in list (`github.com`, every `.dev` name and many more). The log says so once. A site on that list sees one more header from such an app, `X-Apksim-View`. `data:` addresses, WebSockets and a service worker's `ServiceWorkerClient` are not asked about either.
- **Pages at `localhost`.** Requests handled for these pages send and store no cookies yet and omit the CORS preflight a device makes first. These pages have no service worker. An HTTPS request handled this way fails if its host name contains an underscore and the app leaves it to the server.
- **`Set-Cookie` in an answer of the app's** is ignored: use `CookieManager`.
- **Video and audio by a `file:` address** (`<video src="file:///android_asset/...">`) do not play, except in a page that is itself one of the app's files. In the published Linux image, `<video>` with H.264 inside a WebView does not play because Ubuntu's GStreamer H.264 plugins pull in GPL/HEVC packages that the image leaves out.
- **CORS for pages from files.** A script of a page from assets can read any server's answer, and what is in its frames. A device refuses both; stderr says so for an answer without `Access-Control-Allow-Origin`.
- **A page's first request, sometimes.** A page given as text gets its network when it, or a script the app runs in it, is seen to need one. A script that puts an address together out of parts is not: its first request fails, stderr says so, and the next ones work.
- **Cookies of other sites.** Pages do not get them, whatever `setAcceptThirdPartyCookies` says.
- **Going back to a form's answer.** It is `net::ERR_CACHE_MISS`; a device shows the answer if it may keep it. `reload()` asks `onFormResubmission` and sends the form again, but not after `restoreState`.
- **Certificates and passwords.** `onReceivedSslError` and `onReceivedHttpAuthRequest` are not called: a bad certificate is an `onReceivedError`.
- **Pickers.** Date, time and colour fields take typed text instead of opening a picker, and a file field opens nothing.
- **Pinch to zoom, and selecting text** with a long press. A double tap is two clicks.
- **Frames from other sites** are empty in `nodes` and for UiAutomator: tap in them by coordinates.
- **Very long pages.** A `WebView` as high as its page, in a `ScrollView` for example, is drawn for its first 16,384 pixels at most.
- **Pages longer than a `wrap_content` view, on Linux.** When the view has no room to be as high as its page, the page is laid out for the view's height and scrolls in it.
  `100vh` is then the view's height; in a view that is as high as its page it is next to nothing. A page that a script makes short again, without a new load, can keep the view too high if its height depends on the view's (`100vh`, `@media (min-height)`).
  In a `HorizontalScrollView`, a page wider than the display and longer than the view shows only its top (above 16,000 pixels it scrolls, and its right side is missing). A page that fits in height but is wider than its view is drawn from its left edge, wherever it has scrolled to.
- **Drawing a page that is in no window** (to make an image of it) works a moment after `onPageFinished`, not within it.
- **`beforeunload`.** `WebChromeClient.onJsBeforeUnload` is not called. With `--engine art`, a dialog the `WebChromeClient` leaves alone is dismissed, without Android's own.
- **Algorithmic darkening, service worker settings and tracing.** `WebSettingsCompat.setAlgorithmicDarkeningAllowed`, `ServiceWorkerController` and `TracingController` can be called and keep what they are given, but a page without a dark theme of its own stays light, service workers do not follow their settings, and a trace has no events.

Pages require a WebKit version on which apksim can turn off DNS prefetching or verify that the proxy prevents it. This includes macOS 15.7.7.

Pages are drawn by WebKit (WKWebView on macOS, WebKitGTK on Linux), not by Chromium, so they can look slightly different from a device. In `apksim beam` — and in a Linux image built with `--build-arg ENABLE_WEBVIEW=0` — no page loads: the view stays blank and `WebViewClient` is never called. Test those cases on an emulator or a device ([#916](https://github.com/aglose/apksim/issues/916)).

## What apksim says about it

When an app meets one of these limits, apksim says so on stderr instead of leaving a blank screen to explain:

- At launch, one line when the manifest declares something apksim ignores (`android:process`, `isolatedProcess`, `sharedUserId`).
- One line the first time in a run that the app meets a missing part of WebView, sends an SMS or starts a `MediaRecorder` with audio and without `--mic`. An app that only contains such code gets no line.
- The `gaps` command lists both, and they follow the `[apksim] exit N: ...` line. A native crash also names the functions the library called that apksim does not implement, and a library that makes Linux system calls itself is named as the cause when macOS ends the process for it.

## Key technical constraints

<div class="sim-cards sim-cards--2" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Android version</div>
**Single OS version (Android 17 / API 37)**

Apps targeting any `targetSdk` run on Android 17, with `targetSdk`-gated compatibility flags answered per app. Older Android system images (e.g. API 30) are not bundled — use an emulator to test OS-version-specific quirks.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Native code</div>
**ABI &amp; 16 KB page alignment on macOS**

Libraries must match the host CPU (`arm64-v8a` on Apple Silicon & arm64 Linux; `x86_64` on x86_64 Linux). When an APK has a library for another CPU only, the log and the exit line name the ABIs it has. On macOS, 4 KB-aligned libraries (pre-NDK r27) fail with a catchable `UnsatisfiedLinkError` if writable `.data`/`.bss` shares a 16 KB page with executable code. Rebuild for 16 KB pages, or use `--skip-library NAME` / experimental `--move-shared-data`.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Native graphics &amp; C shim</div>
**JNI class names**

`ClassLoader.loadClass` takes JNI names, such as `java/lang/String` and `[B`, from Java and from native code, on the app's loader and on loaders the app wrote. Calls by reflection (`Method.invoke`) and through JNI's `CallNonvirtualObjectMethod` take them too, as does JNI's `FindClass`. A call through a method handle (`MethodHandles.Lookup`) still refuses them.

**Resource limits**

On Mac, native `getrlimit`, `setrlimit` and `prlimit` calls report EFAULT for inaccessible limit buffers. An invalid soft limit above the hard limit returns EINVAL before writing the old pair. Limits without a Mac equivalent still read as unlimited.

**Partial bionic &amp; native stubs**

`libjnigraphics` (`AndroidBitmap_*`) works (no hardware bitmaps), and so do libandroid's asset (`AAssetManager_*`, `AAsset_*`) and configuration (`AConfiguration_*`) calls, which read the APK's assets and active configuration. Test runs and `--gles on` use real offscreen GLES when available. Native code can then call OpenGL ES 2 and 3 in a context made current through Java EGL. Without it, native GL calls in such a context do nothing: they report no extensions, and a labelled ES version. On an Apple Silicon Mac with ANGLE (the Android SDK's emulator has it) and in the Linux image (Mesa), a library can also make its own context with native EGL and draw into a view (`ANativeWindow_*`, `eglCreateWindowSurface`), without `--gles on`; `--gles off` turns this off. Rive draws this way, with multisampling: apksim works around two bugs of the emulator's ANGLE that left its views blank. With that ANGLE an app still loses what it had drawn in a multisampled window (one it asked EGL for) when it binds another framebuffer, for example to copy from the window, and then draws on into it. The same happens to a multisampled framebuffer that stays bound while its thread switches to another EGL context, or whose renderbuffers are detached while it is bound. OpenSL ES remains unsupported. On macOS, `APKSIM_AAUDIO=1` enables muted AAudio PCM callback output on the default device. AAudio recording and blocking writes remain unsupported. Java `AudioTrack` plays audio. A native function apksim does not implement logs its name when called and fails as that function does (`NULL`, 0, an error number or -1). `dlopen` returns `NULL` for system libraries apksim has nothing of (Vulkan, AAudio by default, OpenSL ES, NNAPI, `libmediandk`, `libcamera2ndk`), so an app that probes for one takes its other path. The same holds for functions macOS or Linux has under an Android name but with another behaviour: they fail instead of crashing the app. The line apksim prints as a library loads names them, and `--jvm -Dapksim.nativeFallthrough=true` binds them to the Mac's or Linux's own again (for one release: say what broke in an issue). Signal handlers a native library installs never run. On Apple Silicon macOS, hardware W^X enforcement prevents mapping or protecting a page as both writable and executable (`PROT_WRITE|PROT_EXEC`) at the same time: anonymous RWX `mmap` requests return `EACCES` (matching Linux/SELinux so libraries such as `libffi` can take their dual-mapped fallback), `mprotect` with `PROT_WRITE|PROT_EXEC` fails with `EACCES`, and apksim prints a one-time diagnostic when either call is refused for that reason. Native libraries that bundle a standalone JIT engine allocating RWX pages (such as standalone V8 builds) can therefore abort at startup on a Mac unless the app itself starts its engine jitless, whereas Linux hosts do not have this restriction. Pages there are 16 KB: an `mprotect` that would take execute permission from the page its own caller runs on also returns `EACCES`, where Android with 4 KB pages may allow it, since the return from it would crash. If the library then crashes, the crash summary names the refused call.

On an Apple Silicon Mac, native libc and POSIX calls — including directory and link operations (`mkdir`, `rename`, `readlink`) and functions bound directly from `libSystem` — keep Android's cached `__errno()` pointer synchronised across calls (math functions in `libsystem_m` and non-errno hot paths bypass the trampoline).

**NativeActivity**

`android.app.NativeActivity` loads its APK's library through the ELF loader and calls `ANativeActivity_onCreate` with the activity, VM/environment, paths, SDK, asset manager and saved state. Start, resume, pause, stop, destroy, save-state, focus, configuration, low-memory and content-rect callbacks are delivered.

The default runtime delivers window creation, resize, redraw and destruction on the main thread. Native code can draw with `ANativeWindow_lock` and `ANativeWindow_unlockAndPost`. After Home, wait for the new window before drawing again. A Java `Surface` obtained from the old window stays with its original queue even after the last native reference is released. Once the queue closes, pending native posts fail and the old Java surface refuses software and hardware canvas locks. Creating an EGL window surface on that wrapper fails with `EGL_BAD_NATIVE_WINDOW`. Swapping an existing surface fails with `EGL_BAD_SURFACE`, including when Java obtained a native window through `eglGetCurrentSurface`. Swapping a native window displays the draw surface even when a different surface is bound for reading. A read pbuffer destroyed while current stays bound across swaps until the app changes the binding or releases the thread. This applies to windows created through the NDK. Native EGL, EGL14 and EGL10 share the most recent error on that thread. The first `eglGetError` consumes it. The `ANativeActivity_*` helpers can finish the activity, change its window flags and format, and show or hide the soft keyboard (`--soft-keyboard`).

On ART with ARM64 translation enabled, a NativeActivity can draw into its window with RGB565, RGBA or RGBX buffers or software EGL. The activity receives window callbacks on the main thread. Stopping it disconnects the old window and resuming creates a new one. The native helpers can finish the activity and set its flags and format. Keyboard requests still require a focused text editor.

On ART, `AInputQueue` delivers keys, touch, multiple pointers and mouse events to a main-thread callback or a polling worker. It does not provide IME pre-dispatch or batched motion history. The default runtime lacks native input queues and supports `AConfiguration_*`, while ART lacks `AConfiguration_*` and both engines lack Vulkan. A winit app that requires Vulkan still cannot render. A NativeActivity loaded by an app-created class loader is not covered. `apksim compat` reports every enabled activity or alias targeting one as a partial `native-activity` finding (worded as a launcher when it is one); components explicitly disabled with `android:enabled="false"` (or a disabled application) are ignored (resource-valued flags are not resolved).
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Rendering &amp; test threading</div>
**CPU rasterisation &amp; main-thread tests**

AGSL shaders and layer effects run on Metal compute (with scaled bitmaps cached via native CPU bilinear resampling), while HWUI rasterises on one CPU core (busy full-screen frames can take 6–7 ms); a Metal pipeline for HWUI was measured on replayed frames and not adopted: raster time on effect screens fell to about 1 ms, but the process held 112–132 MB more and its first frame came 36–90 ms later. Instrumented tests run Robolectric-style on the main thread; `Thread.sleep` and `runBlocking` pump the main looper while waiting, and `--realtime-clock` switches from simulated to wall-clock time.
</div>
</div>

## Security &amp; sandboxing

An APK executes native and translated bytecode inside the apksim process. On macOS, `sandbox-exec` confines writes inside your home directory to apksim's state folder, denies them to apksim's own install, Homebrew's prefix, `/usr/local` and `/Applications`, and blocks reads of `~/.ssh`, `~/Documents`, `~/Desktop`, keychains, and browser profiles.

Treat the sandbox as a guardrail for your own builds — not a security boundary for untrusted or hostile APKs. In Linux Docker containers there is no `sandbox-exec`, and WebKitGTK runs web content with its inner bubblewrap sandbox disabled (`WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1`), so rely on container isolation and pass `docker run --network none` when you want network isolation.
