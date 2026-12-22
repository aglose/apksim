# apksim roadmap

Our goal is for any unmodified APK to run in apksim and for the same task to give the same
result on Android. We're starting with the things that stop people finishing a task, from a
blank sign-in page to a file saved with the wrong contents.

[Find an available task](https://apksim.dev/contribute/) · [See app results](https://apksim.dev/compatibility/) · [Browse open issues](https://github.com/aglose/apksim/issues) · [Build and verify a change](../CONTRIBUTING.md#build-and-verify)

## Pick a first contribution

[Browse open starter tasks](https://github.com/aglose/apksim/issues?q=is%3Aissue%20is%3Aopen%20label%3A%22good%20first%20issue%22%20no%3Aassignee) or choose an example below.

| Starting point | Try this | What to share |
|---|---|---|
| An Android device or emulator | Follow [MuPDF's document picker steps](../scripts/journeys/mupdf/picker.json) on the [pinned build](https://apksim.dev/compatibility/#mupdf). | [Report the Android result (#1008)](https://github.com/aglose/apksim/issues/1008) with the API level, initial screen, whether “Show roots” opens the drawer and which sources appear. |
| Writing a test scenario | Take [Markor](https://apksim.dev/compatibility/#markor) past its storage prompt. Save a synthetic note, leave the editor and reopen it. | [Share the steps (#1009)](https://github.com/aglose/apksim/issues/1009), including the permission choice and the exact text you expect to read back. No runtime build needed. |
| Python experience | Keep typed text out of the command logs in [#913](https://github.com/aglose/apksim/issues/913). | A test for both [drive.py](../scripts/drive.py) and [ctl.py](../scripts/ctl.py) showing that a fake string reaches the receiver and stays out of the command echo. |
| Android development with a device or emulator | Check the cookie removal callback in [#909](https://github.com/aglose/apksim/issues/909). | Compare an empty store with a store containing one cookie. Record both callback values on Android and apksim. This can be tested independently of page rendering. |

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
| WebView | An embedded page renders, accepts input, runs JavaScript and shares cookies with the app. | Start with the [offline page](https://github.com/aglose/apksim/issues/903). Check visible text, the load callback and the result of evaluating JavaScript. Then test the [app bridge](https://github.com/aglose/apksim/issues/916). |
| Flutter | A [LocalSend](https://apksim.dev/compatibility/#localsend) user can open Send and see its offline choices. | [Trace the first Flutter engine load failure (#1010)](https://github.com/aglose/apksim/issues/1010). Check the [native EGL requirement](internals/native.md) before diagnosing a missing ABI. Once the engine runs, verify the [Send tab](../scripts/journeys/localsend/send.json). |
| Native graphics | Show [Java and native GLES frames](#visible-gles-and-native-egl) in the app and in headless captures. | [Post a known pattern to a SurfaceView](https://github.com/aglose/apksim/issues/899) and check the pixels. Repeat for [EGL on a TextureView](https://github.com/aglose/apksim/issues/900). |
| Android framework | Apps can trust file operations, permissions and text entry. | In [#966](https://github.com/aglose/apksim/issues/966), write at two offsets and verify the bytes after reopening. Separate tasks cover [permission denial](https://github.com/aglose/apksim/issues/955) and [Cyrillic input](https://github.com/aglose/apksim/issues/915). |
| Google Play services | Test whether one opt-in simulation can serve an unmodified client. | Try [fused location (#1011)](https://github.com/aglose/apksim/issues/1011) with the [pilot setup](../CONTRIBUTING.md#suggested-google-play-services-pilot). Check a known fix, no fix and permission denial. With the simulation off, the client must still see missing services. |

### Visible GLES and native EGL

With `--gles on`, Java OpenGL ES (GLES) already draws offscreen through ANGLE on Metal
on a Mac and Mesa in Linux CI. The view stays blank because the frame never reaches it.
Apps that draw from C or C++ also need an Android window and native EGL calls to create
a graphics context and present frames. We can check these pieces independently.

| Milestone | What proves it works |
|---|---|
| Show Java GLES frames | Draw a pattern with different colors in each corner. Check orientation and alpha in `TextureView.getBitmap()` and a screenshot ([issue 900](https://github.com/aglose/apksim/issues/900)). Repeat the screenshot with a GLSurfaceView. |
| Let native code draw into an Android Surface | [Lock an ANativeWindow and post pixels](https://github.com/aglose/apksim/issues/899) from C++. Resize the view, destroy it and verify that the new surface receives only its own frames. |
| Run native EGL and GLES | Draw a textured triangle from an APK's native library. Native GLES calls already work in a context made current from Java ([issue 897](https://github.com/aglose/apksim/issues/897)); do the same in one the library makes. Rotate, pause and resume. Verify the pixels on macOS and in a headless Linux capture. |
| Keep frames visible under load | Compare a recorded animation with the live view and browser preview. Measure missed frames at 60 and 120 Hz on a Mac, input latency and memory after repeated surface recreation. Keep startup and UI test costs stable for apps that never use GLES. |

**First app target.** Run a Flutter release build, enter text and scroll, then complete
[LocalSend's offline Send task](../scripts/journeys/localsend/send.json). Check fonts, Dart
startup, input and accessibility separately. A rendered frame alone leaves those untested.

**What this opens up.** Check a rendered map in Organic Maps, video playback in mpv and a
game scene after resume in Godot Dice or Luanti. Add pixel checks where the existing task
only visits settings or finds a view. Track codec, audio and engine failures separately.
Vulkan, 32-bit ARM execution and Flutter debug builds are separate projects.
See the [graphics implementation plan](internals/rendering.md#visible-gles-and-native-egl-plan).

### Flutter and WebView checks

- **Flutter release builds.** Connect `FlutterActivity` and `FlutterJNI` to the native surface.
  Check that Impeller can use GLES, that Flutter finds Android fonts and that frames follow
  the host clock through resize and rotation. Run a Dart AOT snapshot alongside the JVM and
  check thread stacks, signal handling and crash reports. Evaluate debug builds and Dart JIT
  separately once release builds work.
- **Flutter regression test.** Add a small headless CI app with a scrolling list, a text
  field and an animation. Verify the composed screenshot and accessibility nodes, and set
  a memory budget for the fixture. Measure scrolling at 120 Hz and keyboard input in LocalSend.
- **WebView pages.** Prototype a Mac provider using WKWebView. Test URL and inline loads,
  navigation callbacks, synchronous JavaScript bridge results, user agent, cookie sharing,
  touch, scrolling and typing. Check that screenshots include the page in headless runs,
  that the network tap sees requests and that `--no-network` blocks them. Target under
  40 MB of added in-process memory for one page and no startup cost for apps without a
  WebView. Track a Linux provider separately.

## Next — cover more of Android

- **Native libraries and processes.** Reduce a [native library failure](https://github.com/aglose/apksim/issues/866)
  to a small public fixture. For [multi-process apps](https://github.com/aglose/apksim/issues/877),
  show whether a remote service sees the main process's Java and native static values.
- **Media and peripherals.** Check one [missing codec](https://github.com/aglose/apksim/issues/958)
  with a short synthetic clip, from discovery to output. Test [camera recovery (#1012)](https://github.com/aglose/apksim/issues/1012),
  [synthetic microphone input (#1013)](https://github.com/aglose/apksim/issues/1013),
  [light sensor removal and restoration (#1014)](https://github.com/aglose/apksim/issues/1014) or
  Bluetooth recovery with the [BLE experiment below](#where-were-headed).
- **System apps and device versions.** [Read the bytes returned by a document picker (#1015)](https://github.com/aglose/apksim/issues/1015).
  Compare [notification permissions on API 32 and 33 (#1016)](https://github.com/aglose/apksim/issues/1016)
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
| Testing and CI — repeatable parallel tests and instant state restoration | Use the [CI guide](ci-quickstart.md) to [compare worker counts (#1020)](https://github.com/aglose/apksim/issues/1020) on a public suite. Or [test two independent replays (#1021)](https://github.com/aglose/apksim/issues/1021) from one checkpoint. |
| Device and OS simulation — reproducible device conditions | Test [recovery from an interrupted read (#1022)](https://github.com/aglose/apksim/issues/1022) with a [scripted BLE peripheral](ble.md). Or [check for duplicate results (#1023)](https://github.com/aglose/apksim/issues/1023) after switching apps in [apksim os](multi-app.md). |
| AI and automation — agents that can explore several paths from one saved state | Drive a sample flow through [MCP](mcp.md). [Distinguish repeated Rename buttons (#1024)](https://github.com/aglose/apksim/issues/1024) using [UI details](ui-inspection.md) after the screen changes. |
| Distribution and collaboration — instant previews and shared debugging sessions | Try the [same recorded task on two builds](bug-to-pr.md). [Show the first visible difference (#1025)](https://github.com/aglose/apksim/issues/1025) a reviewer can use to verify a fix. |
| Platform and ecosystem — a stable API for reusable integrations | [Trace two independent clients (#1026)](https://github.com/aglose/apksim/issues/1026) that need the same missing capability. Use both traces to [scope an integration](../CONTRIBUTING.md#where-should-an-integration-live) before proposing a plugin API. |

### More experiments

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
the completed example here with the next gap. [Current roadmap on GitHub](https://github.com/aglose/apksim/blob/main/docs/public-roadmap.md)
· [Earlier release plan](roadmap.md)
