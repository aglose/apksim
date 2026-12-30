# apksim roadmap

Our goal is for any unmodified APK to run in apksim and for the same task to give the same
result on Android. We're starting with the things that stop people finishing a task, from a
blank sign-in page to a file saved with the wrong contents.

[Visual roadmap](https://apksim.dev/roadmap/) · [Find an available task](https://apksim.dev/contribute/) · [See app results](https://apksim.dev/compatibility/) · [Browse open issues](https://github.com/aglose/apksim/issues) · [Build and verify a change](../CONTRIBUTING.md#build-and-verify)

## Check both runtimes

Report the engine and host with each reproduction. A fix to the DEX translator can affect only
the default runtime. The [optional interpreter](art.md) runs DEX directly and has its own framework
implementations. Compare observable results with `scripts/art-issues.py --engine apksim` and
`--engine art`, including Parcel cursor behavior (#1565 and #1566). Add the smallest case you
can run on both. A first frame alone leaves storage, input and lifecycle behavior untested.

Use the [portable plugin example](../examples/service-plugin/README.md) when a package and a bound
service suffice. More work remains on richer Android service APIs, native activity surfaces and
input, separate app processes, network replay, media, and AndroidX test automation. Keep tests for
those features on each engine where they work and record gaps separately.

## Pick a first contribution

[Browse open starter tasks](https://github.com/aglose/apksim/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22%20no%3Aassignee) or choose an example below.

| Starting point | Try this | What to share |
|---|---|---|
| An Android device or emulator | Follow [MuPDF's document picker steps](../scripts/journeys/mupdf/picker.json) on the [pinned build](https://apksim.dev/compatibility/#mupdf). | [Report the Android result (#1008)](https://github.com/aglose/apksim/issues/1008) with the API level, initial screen, whether “Show roots” opens the drawer and which sources appear. |
| A Mac or an Android phone | Run [OpenCalc's journey](../scripts/journeys/opencalculator/multiply.json) on the [pinned build](https://apksim.dev/compatibility/#opencalculator). | [Add your host to the comparison (#1027)](https://github.com/aglose/apksim/issues/1027), with the APK's hash and whether the result reads 42. On Android, repeat the steps by hand or use the [comparison runner](device-parity.md) on a dedicated test phone. |

Check the issue and [open pull requests](https://github.com/aglose/apksim/pulls) for work in progress.
To [claim an issue](../CONTRIBUTING.md#claim-an-issue), post `/claim` by itself on GitHub.
Wait until you're the assignee. If you stop after the reproduction, share the last passing step
and the next command, then post `/unclaim` separately so someone can pick it up.

Use public examples and synthetic inputs. [Check what to leave out](../CONTRIBUTING.md#show-one-journey)
before sharing logs or screenshots. If there's no issue yet, [propose a journey](https://github.com/aglose/apksim/issues/new?template=journey.yml),
[report a difference](https://github.com/aglose/apksim/issues/new?template=bug.yml)
or [suggest a feature](https://github.com/aglose/apksim/issues/new?template=feature.yml).

## Now — unblock real apps

These are the first compatibility milestones. Each row gives one test that can move a larger
project forward. The linked issues track current work and discussion.

| Area | Milestone | A first test |
|---|---|---|
| WebView | An embedded page renders, accepts input, runs JavaScript and shares cookies with the app. | Pages from text and from web addresses work on both Apple Silicon Macs (WKWebView) and in the Linux Docker image (WebKitGTK 4.1), take touches and typing, share cookies with the app, go back and forward, load from the app's assets and files, hand downloads to the app, let the app answer their requests, and appear in the accessibility tree (`nodes`, `tap-text`, UiAutomator). An app's own pages at `localhost` (Capacitor, Cordova) load too. Next are dialogs, bad certificates, sign-in prompts, and opt-in plugin-based Chromium WebView support ([#916](https://github.com/aglose/apksim/issues/916)). |
| Flutter | A [LocalSend](https://apksim.dev/compatibility/#localsend) user can open Send and see its offline choices. | Release builds start on a Mac with ANGLE and in the Linux image and take typed text, and the [Send tab](../scripts/journeys/localsend/send.json) can be read and tapped by its labels ([what is missing](internals/native.md)). Next, scroll and compare its frames with a device. |
| Native graphics | Show [Java and native GLES frames](#visible-gles-and-native-egl) in the app and in headless captures. | [Post a known pattern to a SurfaceView](https://github.com/aglose/apksim/issues/899) and check the pixels. |
| Android framework | Apps can trust file operations, permissions and text entry. | [Compare notification permissions on API 32 and 33 (#1016)](https://github.com/aglose/apksim/issues/1016) on Android and apksim. |
| Google Play services | Test whether one opt-in simulation can serve an unmodified client. | Try [fused location (#1011)](https://github.com/aglose/apksim/issues/1011) with the [pilot setup](../CONTRIBUTING.md#suggested-google-play-services-pilot). Check a known fix, no fix and permission denial. With the simulation off, the client must still see missing services. |

### Visible GLES and native EGL

With `--gles on`, Java OpenGL ES (GLES) draws through ANGLE on Metal on a Mac and Mesa in
Linux CI, and a TextureView, SurfaceView or GLSurfaceView shows its frames.
Apps that draw from C or C++ also need an Android window and native EGL calls to create
a graphics context and present frames. On an Apple Silicon Mac with ANGLE and in the Linux image they have both
([Native EGL](internals/native.md#native-egl)). We can check these pieces independently.

| Milestone | What proves it works |
|---|---|
| Show Java GLES frames (done) | Draw a pattern with different colors in each corner. Check orientation and alpha in `TextureView.getBitmap()` and a screenshot ([issue 900](https://github.com/aglose/apksim/issues/900)). Repeat the screenshot with a GLSurfaceView. |
| Let native code draw into an Android Surface | [Lock an ANativeWindow and post pixels](https://github.com/aglose/apksim/issues/899) from C++. Resize the view, destroy it and verify that the new surface receives only its own frames. |
| Run native EGL and GLES | Draw a textured triangle from an APK's native library. Native GLES calls already work in a context made current from Java ([issue 897](https://github.com/aglose/apksim/issues/897)), and a view shows them once Java swaps; do the same in one the library makes. Rotate, pause and resume. Verify the pixels on macOS and in a headless Linux capture. |
| Keep frames visible under load | Compare a recorded animation with the live view and browser preview. Measure missed frames at 60 and 120 Hz on a Mac, input latency and memory after repeated surface recreation. Keep startup and UI test costs stable for apps that never use GLES. |

**First app target.** On a Mac, a Flutter release build takes text and scrolls, and
[LocalSend's offline Send task](../scripts/journeys/localsend/send.json) passes. The first frame takes about a second on a
cold start, and lists and animations keep close to 120 Hz. Next, compare both with a device.

**What this opens up.** Check a rendered map in Organic Maps, video playback in mpv and a
game scene after resume in Godot Dice or Luanti. Add pixel checks where the existing task
only visits settings or finds a view. Track codec, audio and engine failures separately.
Vulkan and 32-bit ARM execution are separate projects.
See the [graphics implementation plan](internals/rendering.md#visible-gles-and-native-egl-plan).

### Flutter and WebView checks

- **Flutter release builds.** They draw with Impeller on GLES and find Android's fonts on a Mac.
  Check that frames follow the host clock through resize and rotation, and check thread stacks,
  signal handling and crash reports. Debug builds run with `flutter run` and hot reload on a Mac, checked with one
  Flutter version so far.
- **Flutter regression test.** [flutter-check.py](../scripts/flutter-check.py) runs a small app with a
  scrolling list, text fields and an animation, on a Mac by hand and in the Linux image in CI. Next, set
  a memory budget for the fixture.
- **WebView pages.** On Apple Silicon Macs (WKWebView) and in the Linux Docker image (WebKitGTK 4.1), pages given as text or as a web address load, run JavaScript, appear in headless screenshots,
  and take touches, scrolling and typing
  ([what works](https://apksim.dev/latest/limitations/#webview-pages)). They share
  their cookies with `CookieManager`. The app can go back and forward, post, take downloads, load pages from its assets and files, and answer requests itself (`shouldInterceptRequest`). Its elements are in the accessibility tree. Next: dialogs, bad certificates, sign-in prompts, and optional plugin-based Chromium WebView support. Target under
  40 MB of added in-process memory for one page and no startup cost for apps without a
  WebView.

## Next — cover more of Android

- **Native libraries and processes.** Reduce a native library failure
  to a small public fixture. For [multi-process apps](https://github.com/aglose/apksim/issues/877),
  show whether a remote service sees the main process's Java and native static values.
- **Media and peripherals.** Check one missing codec, such as a VP8 or HEVC encoder,
  with a short synthetic clip, from discovery to output, or a
  peripheral with a [scripted BLE device](ble.md).
- **System apps and device versions.** Compare [notification permissions on API 32 and 33 (#1016)](https://github.com/aglose/apksim/issues/1016)
  to see what [one framework version](api-levels.md) can reproduce.
- **Runtime behavior.** Isolate differences in class loading, reflection or threading between
  Android's ART and the JVM. Compare [failed class initialization in two DEX loaders (#1017)](https://github.com/aglose/apksim/issues/1017)
  using the [conformance guide](conformance.md).

### Apps that load code at startup

Expand the [weekly corpus](corpus.md) across stacks, starting with a public app that loads
a plugin or dynamic feature on launch. Verify a visible result from the plugin. Compare
reflective access to `pathList` through `Context.getClassLoader()` and
`SomeClass.class.getClassLoader()` on Android and apksim. Test a hot fix both after first
use in the same process and on relaunch. Use Android's class identity and behavior as the
reference for when the fix should take effect.

## Where we're headed

These experiments can start alongside compatibility work. Check the linked issue for the
current assignee and how to verify the result. There are no promised release dates.

| Direction | Experiments to claim |
|---|---|
| Performance — faster warm launches, steadier frame pacing at 120 fps and lower memory per instance | [Break down a warm launch before app code runs (#1018)](https://github.com/aglose/apksim/issues/1018). Can a sample app reach its first frame in under 100 ms? Use [interleaved measurements](startup-gate.md) and report frame time and idle memory alongside startup. |
| Developer experience — faster edit and debug cycles in Android Studio and Gradle | [Rebuild a sample app with one text change (#1019)](https://github.com/aglose/apksim/issues/1019). Document the shortest [redeploy and debug](https://apksim.dev/latest/debugging/) loop and where state or breakpoints are lost. |
| Testing and CI — repeatable parallel tests and instant state restoration | Use the [CI guide](ci-quickstart.md) to [compare worker counts (#1020)](https://github.com/aglose/apksim/issues/1020) on a public suite. |
| Device and OS simulation — reproducible device conditions and multi-app sessions | [Check for duplicate results (#1023)](https://github.com/aglose/apksim/issues/1023) after switching apps in [apksim os](multi-app.md), and explore headless multi-app support on Linux (a shared cross-app coordinator and foreground switcher for CI and agents, reusing the existing cross-app IPC and [#877](https://github.com/aglose/apksim/issues/877) multi-process plumbing). |
| [Simulated eSIM](#simulated-esim) | Switch between two test profiles and check how the app handles a failed activation. |
| AI and automation — agents that can explore several paths from one saved state | Drive a sample flow through [MCP](mcp.md), using [UI details](ui-inspection.md) after the screen changes. |
| Distribution and collaboration — instant previews and shared debugging sessions | Try the [same recorded task on two builds](bug-to-pr.md). [Show the first visible difference (#1025)](https://github.com/aglose/apksim/issues/1025) a reviewer can use to verify a fix. |
| Platform and ecosystem — a stable API for reusable integrations | Try the [experimental service plugin](https://github.com/aglose/apksim/tree/main/examples/service-plugin) with an independent client. Report missing capabilities and the cost with the plugin off and on in [#1051](https://github.com/aglose/apksim/issues/1051). |

### Simulated eSIM

Explore an opt-in simulation for apps that display carrier information or let users switch mobile plans.
Use fictional profiles only. Real carrier provisioning and cellular service are outside the scope of this experiment.

Start with one active profile. Switch to a second profile and check that the app shows the new carrier
and active subscription without restarting. Repeat with a simulated activation failure and verify that
the app receives an error and the original profile stays active. With the simulation off, apps should
still see a phone with no SIM.

### More experiments

- **Headless multi-app on Linux.** Run two or more APKs together in the Linux image with a
  shared cross-app coordinator (activities, results, bound services, broadcasts, content
  providers and URI grants, which already cross processes on Linux) and a foreground switcher
  for `apksim serve` and agent workflows, without porting the Mac `apksim os` graphical shell.
- **Run Maestro YAML directly.** Drive a test-app flow over `--control` with `nodes` and
  `settle`. Cover launch, taps, text, visibility assertions, scrolling, swipes, back,
  waits, nested flows and environment variables. Report unsupported steps before launch.
  Check JUnit XML in CI and capture a screenshot, node tree, recent events and an optional
  recording on failure.
- **Generate store screenshots.** Describe named screens, device skins and localized
  captions in YAML or JSON. Run the snapshot matrix headlessly across devices, locales,
  appearance and font scale. Verify two CI runs produce identical framed images.
- **Separate disposable caches from app data (optional).** Evaluate moving rebuildable
  files to the macOS or XDG cache directory. Check that clearing it preserves installed
  app data and that path-dependent startup caches retrain only when needed.

## How we measure progress

The [dashboard](https://apksim.dev/compatibility/) tracks launches and [scripted journeys](corpus.md#app-journeys)
separately. An app can draw a frame and still show a blank page. A passing task covers that build,
host and sequence of steps. We want more tasks that verify saved data, rendered content and recovery
after interruption. Help [compare OpenCalc (#1027)](https://github.com/aglose/apksim/issues/1027)
on macOS, Linux and Android.

When a milestone lands, link the regression check or measured journey in the issue and replace
the completed example here with the next gap. [Detailed plan on GitHub](https://github.com/aglose/apksim/blob/main/docs/public-roadmap.md)
· [Earlier release plan](roadmap.md)
