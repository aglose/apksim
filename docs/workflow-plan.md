# What apksim can learn from CapDroid and Peach

**Decision.** Make it easy to answer three questions in order. Did my APK open on each device? What was actually
on the screen? Did the same task pass on Android? The first changes below connect the existing control channel,
UI inspector and test reports. They leave the simulator, APK format, window defaults and frame loop alone.

## Evidence and limits

This review compares [apksim at 56f31ed](https://github.com/aglose/apksim/tree/56f31eda9cf6eadede6bd7d29078e9847d616599),
[CapDroid at 3c17a96](https://github.com/itsivag/capdroid/tree/3c17a96a6dced77dff856f8d2d8ee7558b2d679a)
and [Peach's public documentation](https://peachsim.com/docs/peach/android). The CapDroid findings come from
its guide and source. Peach's claims come from its site. Neither competitor was run for this review.

- [CapDroid](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/README.md)
  builds a Mac phone around Google's experimental Android CLI simulator, also called apksim. This repository
  implements its own runtime. A feature CapDroid adds to Google's command may already exist here.
- [Peach Android](https://peachsim.com/docs/peach/android/compose-apps) accepts Kotlin modules in a pinned
  dependency set, skips a normal Gradle build and compiles to Wasm. Its source diagnostics can shorten a supported
  Compose edit cycle. Java sources and content providers are outside that path. Its Android guide calls out
  ungraded input routing and Compose inspection semantics. The [homepage](https://peachsim.com/) speed and
  memory comparisons use iOS Simulator. They tell us nothing quantitative about Android APK performance.
- Our [roadmap](public-roadmap.md) uses an unmodified APK and the outcome of a task on Android as the reference.
  Keep ordinary launches fast, keep the single-process default, keep Mac and headless Linux usable, and
  preserve [startup](startup-gate.md), frame pacing and test throughput. A new tool should work on local files
  without an account. Sharing or adding a service is an explicit choice.

## Where the advantage lies

| Workflow and source | apksim before this work | Decision |
|---|---|---|
| [CapDroid smoke](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#commands) starts several APKs across profiles with empty data and returns a report. | [Snapshots](snapshots.md) cover many axes with goldens. [Fleet](parallel.md) repeats a script. The [corpus](corpus.md) tracks pinned apps. A developer with two local builds has more setup. | Implement a no-spec launch matrix, with optional visible evidence beyond the first frame. |
| [CapDroid inspect](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#layout-inspector) provides live and saved browser views. | [UI inspection](ui-inspection.md) exposes Views, Compose, layout bounds, source and counts as JSON. | Implement the portable offline file first. Keep live refresh as a separate decision. |
| [Peach state](https://peachsim.com/docs/peach/cli/state) combines semantic and pixel context. | [MCP](mcp.md) already has semantic selectors, action diffs, leases, events and screenshots. | Add one read for agents recovering context. Keep image transfer optional and flag changes between reads. |
| [Peach Report Card](https://peachsim.com/docs/peach/testing/report-card) compares suites with iOS Simulator and sends results to Peach. | [Conformance](conformance.md) compares Android instrumentation and produces a Markdown table. Visual checks already grade pixels, motion and trees separately. | Add a local CI verdict from the two JUnit reports. Keep missing evidence visible. Preserve visual checks separately. |
| [Peach Maestro](https://peachsim.com/docs/peach/testing/maestro) runs flow files and captures failures. | [The Maestro bridge](../website/docs/adb-device.md) uses the external CLI, adb and gRPC. The fixed port constrains parallel jobs. [Failure bundles](ci-bundles.md) already exist for instrumentation. | Keep the one bridge. A second driver for a subset of the syntax was tried and left out: it would have to follow Maestro release by release. |
| [CapDroid Studio integration](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#debuggers) includes adb debugger discovery and the embedded Layout Inspector. | [Device Manager](../website/docs/adb-device.md) can launch apksim. Debugging uses a separate port. Running Devices integration remains a gap. | Prove attach and app identity first. Treat screen mirroring and the Studio inspector as separate projects. |
| [CapDroid phone](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#memory) offers background limits, restoration, notification replies and picture-in-picture. | [apksim os](multi-app.md) has home, recents, sharing, providers, broadcasts and services. [Process death](mcp.md#testing-process-death) can be triggered on demand. | Validate recovery before automating eviction. Keep phone features in the optional shell. |
| [CapDroid camera](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#camera) feeds the Mac camera to an app. Its [browser](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#browser) handles links inside the phone. | [Simulated cameras](internals/media.md#camera) accept still images and test patterns. The optional shell can dispatch intents between installed apps. | Use known images for repeatable scanner tests. Defer host capture until a task needs live input. Test links with an explicitly installed handler and keep first launch free of app downloads. |
| [Peach Canvas](https://peachsim.com/docs/peach/guides/canvas) groups live sessions and ties feedback to elements. [Store screenshots](https://peachsim.com/docs/peach/guides/screenshots-app-store) compose framed exports. | Mac already groups running instances. [PR previews](pr-preview.md) drive two builds and show differences. Snapshots and skins supply raw images and frames. | Try element-specific review notes and deterministic exports on existing captures before expanding the hosted surface. |
| [Peach doctor](https://peachsim.com/docs/peach/cli/doctor) separates installation health from app support. [CapDroid microG](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#microg) can satisfy selected Play APIs in its phone. | `apksim compat` scans native imports, ABI and subsystem use. [Play services pilots](internals/external-service-trace-note.md) cover specific requests. | Separate host remediation from APK findings. Keep Play behavior opt-in and tested against one real client at a time. |

## First delivery on this branch

| Command | Contract | Regression check |
|---|---|---|
| [`apksim smoke`](smoke.md) | A new process per APK and device. Ordered HTML and JSON with hashes, timing, screenshots and links to logs. A failed expectation still yields a capture when possible. | [smoke-check.py](../scripts/smoke-check.py) covers duplicate basenames, isolation, escaped names, hang, crash, missing target, stopped activity and late exit. |
| [`apksim layout PORT --out FILE.html`](ui-inspection.md#save-an-interactive-layout) | Search and select a node on the image or with the keyboard, inspect properties and switch px/dp after disconnecting. No server or external assets. | [layout-check.py](../scripts/layout-check.py) checks authentication, temporary files, hostile labels and changing revisions. Its optional browser check exercises navigation and overlapping bounds. |
| [MCP `state`](mcp.md#read-the-screen-in-one-call) | Up to 30 visible node refs and activity after one bounded wait. Optional image, bounds and five recent events. | [mcp-state-check.py](../scripts/mcp-state-check.py) plus [mcp-check.py](../scripts/mcp-check.py) against ComposeApp, including subsequent input. |
| [`conformance.py --gate`](conformance.md#compare-saved-test-results-in-ci) | Local Markdown and JSON. Require nonempty paired passes. Distinguish test failures from incomplete evidence or invalid input. | [conformance-check.py](../scripts/conformance-check.py) exercises raw instrumentation, missing, skipped, duplicate, retry, empty and failing cases. |

Keep smoke, task and parity results separate. A launch-only pass says nothing about saving a draft.
A matching JUnit pair cannot prove that the right APKs were selected. Preserve the build hashes, Android API level,
test selection and host with the comparison. Use a device for final release verification.

**What ran locally.** Using the checkout's launcher and scripts on the 0.107.0 Linux runtime with container
networking disabled, ComposeApp and the reader fixture both opened on phone and tablet. A phone run requiring
`text=Trips` passed on ComposeApp and failed on the reader, retaining both screens. The MCP journey passed,
and the standalone layout captured the Trips screen after a tap. A browser check exercised the report and
inspector at 320, 390 and 1350 pixels wide.

With the source-built runtime in the same Linux image, the phone assertion gave the same two outcomes.
The [pinned OpenCalc build](../scripts/corpus.json) completed the five-step multiplication task twice
with fresh state on Linux x86_64. Requiring 43 in place of 42 failed at step four both times. The comparison
tests used constructed JUnit and instrumentation results. Mac launch cost and live Android parity remain
unmeasured.

## Follow-up work in order

These are proposals, with a test for deciding whether to keep each change. The first two can proceed independently.

1. **Make a real task repeatable across hosts.** Extend the [OpenCalc multiplication journey](../scripts/journeys/opencalculator/multiply.json)
   with a matching Android reference on the pinned build. Record the starting state and assert the visible result 42.
   Repeat the Linux positive and negative controls on a Mac and Android, twice from clean state. Require 43
   in the negative case and verify failure at step four. Link the first differing screenshot and layout locally.
   Keep a missing Android run unassessed.
   Repeat for one saved-data task and a cold restore. Publish only reviewed aggregate data through the
   [existing compatibility process](compatibility-plan.md).
2. **Shorten diagnosis and review.** Have a local `doctor` check the runtime, architecture, writable state,
   compatible startup cache and optional graphics support. Point to `compat` for app-specific findings. Test missing
   JDK, wrong ABI, read-only state, spaces in paths and an offline healthy install without starting an app.
   Then add an opt-in note to a saved layout with node tag, bounds, revision and build hash. Show when a target
   moved or became ambiguous on the next capture. Never auto-attach text, logs or screenshots to a PR.
3. **Prove the Android Studio loop on a Mac.** Use a debuggable fixture with a launch breakpoint and two
   simultaneous devices. Check process discovery, attach, variables, step, resume, detach and reconnect after a
   rebuild. Verify a release build cannot opt in accidentally. Measure attach-off launch and frame costs against
   the same checkout. Stop at documented manual attach if Studio integration needs fragile version-specific hooks.
4. **Exercise multi-app recovery.** Add a disposable two-app handoff test for draft, background, process death,
   return and notification reply. Compare lifecycle order, saved instance state, discarded in-memory state and
   exactly-once delivery with Android. Only then trial an explicit background budget with active media and foreground
   work exempt. Measure idle footprint and restore latency. Add picture-in-picture only with working focus, input,
   dismissal and window bounds. Leave single-APK behavior untouched.
5. **Reuse screenshots for release assets.** Add a separate export pass over the existing matrix. Accept local
   skins, output sizes and per-locale captions. Verify two runs on a fixed host give identical images, long and
   right-to-left strings fit, and goldens remain byte-identical. Keep the raw app pixels available for inspection.
6. **Test camera and link handoffs in the shell.** Exercise a fixed QR image, a denied camera request, link
   resolution and a return to the calling app. Verify no host camera access in CI. A future Mac camera mode
   would need explicit host consent, a visible indicator and tests for cancellation, backgrounding and teardown.
   Require the same headless journey to keep working with the fixed image.

**Costs and release checks.** Start with the smallest public fixture. Record commands, host, build hashes and pass,
failure or unassessed state. Run quick checks and strict docs, test the installed Mac package and Linux image,
then use the repository's required checks. Any runtime experiment also needs interleaved startup measurements,
frame times at 120 Hz and idle memory with the feature off. Keep the current fast path if those regress.
For test speed compare the same case names and outcomes, including repeated and retried tests.

**Deliberate exclusions.** No replacement compiler, required hosted control plane, default microG download,
telemetry, automatic artifact upload or single cross-platform fidelity percentage. The [microG guide](https://github.com/itsivag/capdroid/blob/3c17a96a6dced77dff856f8d2d8ee7558b2d679a/docs/guide.md#microg)
itself lists untested services and a separate memory cost. A client needing one API should first demonstrate the
device response, denial and offline behavior. Keep the default absence of Play services observable.
