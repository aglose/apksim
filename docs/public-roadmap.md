# apksim roadmap

Our goal is for any unmodified APK to run in apksim and for the same task to give the same
result on Android. We're starting with the things that stop people finishing a task, from a
blank sign-in page to a file saved with the wrong contents.

[Find an available task](https://apksim.dev/contribute/) · [See app results](https://apksim.dev/compatibility/) · [Browse open issues](https://github.com/aglose/apksim/issues) · [Build and verify a change](../CONTRIBUTING.md#build-and-verify)

## Pick a first contribution

| Starting point | Try this | What to share |
|---|---|---|
| An Android device or emulator | Follow [MuPDF's document picker steps](../scripts/journeys/mupdf/picker.json) on the [pinned build](https://apksim.dev/compatibility/#mupdf). | [Report a journey](https://github.com/aglose/apksim/issues/new?template=journey.yml) with the API level, initial screen, whether “Show roots” opens the drawer and which sources appear. |
| Writing a test scenario | Take [Markor](https://apksim.dev/compatibility/#markor) past its storage prompt. Save a synthetic note, leave the editor and reopen it. | [Propose the steps](https://github.com/aglose/apksim/issues/new?template=journey.yml), including the permission choice and the exact text you expect to read back. No runtime build needed. |
| Python experience | Keep typed text out of the command logs in [#913](https://github.com/aglose/apksim/issues/913). | A test for both [drive.py](../scripts/drive.py) and [ctl.py](../scripts/ctl.py) showing that a fake string reaches the receiver and stays out of the command echo. |
| Android development with a device or emulator | Check the cookie removal callback in [#909](https://github.com/aglose/apksim/issues/909). | Compare an empty store with a store containing one cookie. Record both callback values on Android and apksim. This can be tested independently of page rendering. |

Check the issue and [open pull requests](https://github.com/aglose/apksim/pulls) for work in progress.
To [claim an issue](../CONTRIBUTING.md#claim-an-issue), post `/claim` by itself on GitHub.
Wait until you're the assignee. If you stop after the reproduction, share the last passing step
and the next command, then post `/unclaim` separately so someone can pick it up.

Use public examples and synthetic inputs. [Check what to leave out](../CONTRIBUTING.md#show-one-journey)
before sharing logs or screenshots. If there's no issue yet, [report a difference](https://github.com/aglose/apksim/issues/new?template=bug.yml)
or [suggest a feature](https://github.com/aglose/apksim/issues/new?template=feature.yml).

## Now — unblock real apps

These are the first compatibility milestones. Each row gives one test that can move a larger
project forward. The linked issues track current work and discussion.

| Area | Milestone | A first test |
|---|---|---|
| WebView | An embedded page renders, accepts input, runs JavaScript and shares cookies with the app. | Start with the [offline page](https://github.com/aglose/apksim/issues/903). Check visible text, the load callback and the result of evaluating JavaScript. Then test the [app bridge](https://github.com/aglose/apksim/issues/916). |
| Flutter | A [LocalSend](https://apksim.dev/compatibility/#localsend) user can open Send and see its offline choices. | Trace the first failure loading the Flutter engine. Check the [native EGL requirement](internals/native.md) before diagnosing a missing ABI. Once the engine runs, verify the [Send tab](../scripts/journeys/localsend/send.json). |
| Native graphics | Android surfaces display the frames apps draw into them. | [Post a known pattern to a SurfaceView](https://github.com/aglose/apksim/issues/899) and check the pixels. Repeat for [EGL on a TextureView](https://github.com/aglose/apksim/issues/900). |
| Android framework | Apps can trust file operations, permissions and text entry. | In [#966](https://github.com/aglose/apksim/issues/966), write at two offsets and verify the bytes after reopening. Separate tasks cover [permission denial](https://github.com/aglose/apksim/issues/955) and [Cyrillic input](https://github.com/aglose/apksim/issues/915). |
| Google Play services | Test whether one opt-in simulation can serve an unmodified client. | Follow the [fused location pilot](../CONTRIBUTING.md#suggested-google-play-services-pilot). Check a known fix, no fix and permission denial. With the simulation off, the client must still see missing services. |

## Next — cover more of Android

- **Native libraries and processes.** Reduce a [native library failure](https://github.com/aglose/apksim/issues/866)
  to a small public fixture. For [multi-process apps](https://github.com/aglose/apksim/issues/877),
  show whether a remote service sees the main process's Java and native static values.
- **Media and peripherals.** Check one [missing codec](https://github.com/aglose/apksim/issues/958)
  with a short synthetic clip, from discovery to output. Add scripted camera, microphone,
  Bluetooth and sensor cases that exercise both available and unavailable devices.
- **System apps and device versions.** Follow a document from the picker back to the requesting
  app and verify it can read the bytes. Compare the same task on two Android versions to identify
  behavior that [one framework version](api-levels.md) cannot reproduce.
- **Runtime behavior.** Isolate differences in class loading, reflection or threading between
  Android's ART and the JVM. Start with a tiny APK that prints a different result on each,
  then use the [conformance guide](conformance.md) to turn it into a repeatable check.

## Where we're headed

Compatibility work runs alongside these longer-term goals. These are directions to explore,
with small experiments you can propose today. They have no promised release dates.

| Direction | First experiment to propose |
|---|---|
| Performance — faster warm launches, steadier frame pacing at 120 fps and lower memory per instance | Could a sample app reach its first frame in under 100 ms on a warm launch? Use [interleaved measurements](startup-gate.md) and report frame time and idle memory alongside startup. |
| Developer experience — faster edit and debug cycles in Android Studio and Gradle | Rebuild a sample app with one text change. Document the shortest [redeploy and debug](https://apksim.dev/latest/debugging/) loop and where state or breakpoints are lost. |
| Testing and CI — repeatable parallel tests and instant state restoration | Run a public suite with [one worker and several](ci-quickstart.md). Compare test names, outcomes and elapsed time. Reduce any order-dependent failure to two tests. |
| Device and OS simulation — reproducible device conditions | Share a [BLE peripheral](ble.md) that disconnects during a read and a check that the app recovers on reconnect. Or test [two apps in apksim os](multi-app.md) and verify the caller receives the expected result exactly once after switching apps. |
| AI and automation — agents that can explore several paths from one saved state | Drive a sample flow through [MCP](mcp.md). Find two controls an agent confuses and show which [UI detail](ui-inspection.md) distinguishes them. |
| Distribution and collaboration — instant previews and shared debugging sessions | Try the [same recorded task on two builds](bug-to-pr.md). Show the first step where a reviewer can tell the fix worked. |
| Platform and ecosystem — a stable API for reusable integrations | Find two independent clients that need the same missing capability. Use both traces to [scope an integration](../CONTRIBUTING.md#where-should-an-integration-live) before proposing a plugin API. |

## How we measure progress

The [dashboard](https://apksim.dev/compatibility/) tracks launches and [scripted journeys](corpus.md#app-journeys)
separately. An app can draw a frame and still show a blank page. A passing task covers that build,
host and sequence of steps. We want more tasks that verify saved data, rendered content and recovery
after interruption, plus comparable results on macOS, Linux and Android.

When a milestone lands, link the regression check or measured journey in the issue and replace
the completed example here with the next gap. [Current roadmap on GitHub](https://github.com/aglose/apksim/blob/main/docs/public-roadmap.md)
· [Earlier release plan](roadmap.md)
