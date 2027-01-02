# [![apksim — Run and test Android apps without an emulator. Supports Jetpack Compose, React Native and Flutter. The Compose sample is shown in dark and light mode.](website/assets/showcase/apksim.webp)](https://apksim.dev/latest/)

<p align="center">
  <a href="https://github.com/aglose/apksim/releases"><img src="https://img.shields.io/github/v/release/aglose/apksim" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="Apache 2.0 license"></a>
  <a href="https://apksim.dev/latest/"><img src="https://img.shields.io/badge/docs-apksim.dev-6750a4" alt="Documentation"></a>
</p>

**Run Android apps built with Jetpack Compose, React Native or Flutter on your Apple Silicon Mac.** Test your app in Linux CI or share a live browser preview with a teammate.

apksim is an open-source Android simulator (Apache 2.0). It runs unmodified APKs in one process, with no emulator, VM or install step. On a warm launch, your app appears in a resizable Mac window in ~0.2–0.5 s and renders at up to 120 fps.

**React Native** release APKs run their bundled JavaScript without a Metro server. Early **Flutter** support includes hot reload for debug builds on Mac. If you don’t have the Android SDK emulator installed, [set up Flutter graphics](https://apksim.dev/latest/installation/#flutter-apps-on-a-mac) once with `apksim gles install`.

[Try the playground](https://apksim.dev/latest/site-assets/playground/) · [Quick start](#quick-start) · [Features](#features) · [App compatibility](https://apksim.dev/compatibility/) · [Roadmap](https://apksim.dev/roadmap/) · [Claim a task](https://apksim.dev/contribute/) · [Benchmarks](#benchmarks) · [Limitations](#limitations) · [Full documentation](https://apksim.dev/latest/)

## Quick start

[Open the playground](https://apksim.dev/latest/site-assets/playground/) and choose **Run live APK** to try the real ComposeApp on Cloud Run for up to five minutes. No install required. Use sample data only. You can also [launch a Google Play build on your Mac](https://apksim.dev/latest/site-assets/playground/#play). For a real Play build, use an app installed through Play on your Android device or a universal APK from your own Play Console account. Only run apps you trust and have permission to use.

Install with Homebrew, then point apksim at your APK.

```bash
brew install aglose/apksim/apksim
```

```bash
apksim app-debug.apk
```

On a Mac, click the **stack icon** in the menu bar to see running simulators. Only the simulator hosting the menu shows a live preview by default. Set `APKSIM_CANVAS_PREVIEW=1` on a launch to let it share its preview with the menu host. Choose **Show** to open a simulator or **Hide** (⌘W in its window) to put it back while it keeps running. **Close** quits it. New instances wait there without taking keyboard focus. Each row names the APK and the coding agent, model and session that launched it. Use `APKSIM_OWNER="checkout tests" apksim app-debug.apk` to label a run or `apksim --window front app-debug.apk` to open a standalone window immediately.

To check an APK before launching it, run `apksim compat app-debug.apk` (requires Python 3). Add `--json` for per-library results and missing imports.

For a [smoke test](docs/smoke.md) on a phone and tablet, run `apksim smoke app-debug.apk --layout --out checks`.
Open `checks/report.html` to inspect each screenshot and UI tree. Add `--expect 'text=Welcome'` to require a visible label.

Drive the app by hand, from scripts or with `adb`. Run Compose, Espresso and UiAutomator tests on macOS or headless in Docker on Linux without KVM. If your APK contains native libraries, choose a [Linux runner](https://apksim.dev/latest/linux-and-docker/) that matches their architecture (arm64 or x86_64).

```bash
apksim --instrument app-debug-androidTest.apk app-debug.apk
```

On Windows, run the Linux image through Docker Desktop with `apksim.ps1` (headless runs, tests, and `serve` in a browser): see [docs/windows.md](docs/windows.md).

An [optional DEX interpreter](docs/art.md) runs a subset of View and Compose apps locally on Windows, Linux and macOS
with `--engine art`. The Apple Silicon macOS package includes this experimental engine. It uses its own interpreter
and Android API subset on a JDK.
It needs no Robolectric, Docker or Android CLI. The Compose sample home screen needs JDK 22+ and system SQLite.
An APK's ARM64 [native libraries](docs/art-jni.md) run on an Apple Silicon Mac's processor inside the sandbox. macOS, Linux amd64 and Windows x64
can also interpret them.

The first launch builds a startup cache in the background. See the [quick start](https://apksim.dev/latest/quickstart/), [installation options](https://apksim.dev/latest/installation/) and [Linux image](https://apksim.dev/latest/linux-and-docker/) for CI.

## Speed up Android tests in CI

Choose a release that includes `throughput.py` (releases through 0.99.0 lack it).
Give your coding agent this prompt from the app repository:

> Follow https://raw.githubusercontent.com/aglose/apksim/main/docs/skills/apksim-ci/SKILL.md to add apksim
> to our CI. Benchmark our APKs, verify the same tests and outcomes, and keep the fastest reliable setup.

[CI quick start](https://github.com/aglose/apksim/blob/main/docs/ci-quickstart.md) ·
[Framework &amp; platform CI recipes](https://github.com/aglose/apksim/blob/main/docs/recipes/README.md) ·
[Single suite on Linux](https://github.com/aglose/apksim/blob/main/docs/examples/device-tests.yml) ·
[Multiple suites on Mac or Linux](https://github.com/aglose/apksim/blob/main/docs/examples/parallel-tests.yml)

## Features

<table>
<tr>
<td width="50%" valign="top">
<a href="website/assets/showcase/devices.webp"><img src="website/assets/showcase/devices.webp" alt="A two-column layout on a foldable and the Trips screen on a phone"></a>
<h3>Device profiles</h3>
Resize a native window, unfold a phone or try a watch. Change the theme, locale and font size while the app runs.
<p><a href="https://apksim.dev/latest/simulator-window/">Simulator window</a> · <a href="https://apksim.dev/latest/devices-and-launch-options/">Devices</a> · <a href="https://apksim.dev/latest/using-skins/">Skins</a></p>
</td>
<td width="50%" valign="top">
<a href="website/assets/showcase/browser.webp"><img src="website/assets/showcase/browser.webp" alt="A running APK in apksim serve with device controls and a view-only sharing option"></a>
<h3>Browser previews</h3>
Share an interactive build with <code>apksim serve</code>, compare two versions side by side or run locally on a visitor’s Mac with Beam.
<p><a href="https://apksim.dev/latest/serve/">Browser sessions</a> · <a href="https://apksim.dev/latest/pr-preview/">PR previews</a> · <a href="https://apksim.dev/latest/beam/">Beam</a></p>
</td>
</tr>
<tr>
<td valign="top">
<a href="website/assets/showcase/automation.webp"><img src="website/assets/showcase/automation.webp" alt="An agent uses the apksim MCP tap tool to open Trips. Three trip names appear in the response and on the phone."></a>
<h3>Scripts and agents</h3>
Drive the app from a script, connect Android Studio with <code>apksim avd install</code> or give an agent control through <code>apksim mcp</code>.
<p><a href="https://apksim.dev/latest/automation/">Control port</a> · <a href="https://apksim.dev/latest/adb-device/">adb device</a> · <a href="https://apksim.dev/latest/mcp/">MCP server</a></p>
</td>
<td valign="top">
<a href="website/assets/showcase/tests.webp"><img src="website/assets/showcase/tests.webp" alt="M4 Pro benchmark of 4,134 tests. One suite at a time took 152 seconds. Four at once with the longest split in two took 59 seconds, 2.6× faster."></a>
<h3>Faster UI tests in CI</h3>
Run Compose, Espresso and UiAutomator suites in parallel across simulators. On an M4 Pro, we cut the time for 4,134 tests from 2 minutes 32 seconds to 59 seconds.
<p><a href="https://apksim.dev/latest/instrumented-tests/">Test runner</a> · <a href="https://apksim.dev/latest/parallel/#measured">Parallel runs</a> · <a href="https://apksim.dev/latest/coverage/">Coverage</a></p>
</td>
</tr>
<tr>
<td valign="top">
<a href="website/assets/showcase/inspect.webp"><img src="website/assets/showcase/inspect.webp" alt="Home with and without layout bounds around individual UI elements"></a>
<h3>UI inspection</h3>
Inspect Views and Compose nodes with <code>ui tree</code>, step through Kotlin or Java and check screenshots across devices and locales.
<p><a href="https://apksim.dev/latest/ui-inspection/">UI tree</a> · <a href="https://apksim.dev/latest/debugging/">Debugging</a> · <a href="https://apksim.dev/latest/screenshot-tests/">Screenshot tests</a></p>
</td>
<td valign="top">
<a href="website/assets/showcase/replay.webp"><img src="website/assets/showcase/replay.webp" alt="A tap on the Kyoto detail screen selected in a recording’s input timeline"></a>
<h3>Record and replay</h3>
Save the moments before a bug in an <code>.apkrec</code> file. Inspect taps, logs and SQLite calls, then replay offline with recorded HTTP responses.
<p><a href="https://apksim.dev/latest/flight-recorder/">Flight recorder</a> · <a href="https://apksim.dev/latest/replay/">Replay</a> · <a href="https://apksim.dev/latest/trace-viewer/">Trace viewer</a></p>
</td>
</tr>
</table>

### More workflows

- Render [real Android WebViews](https://apksim.dev/latest/limitations/#webview-pages) on Apple Silicon Macs (WKWebView) and in the Linux Docker image (WebKitGTK) — with JavaScript, `@JavascriptInterface`, cookies, history, touches, typing, `shouldInterceptRequest`, and accessibility tree support.
- Run [several apps in one window](https://apksim.dev/latest/multi-app/) with `apksim os`. Test activities, services, broadcasts and content providers across processes.
- [Record HTTP traffic](https://apksim.dev/latest/network/) to HAR, replay it offline or simulate latency and packet loss.
- [Crawl an APK](https://apksim.dev/latest/crawl/) to map screens, compare builds and find regressions.
- Script [BLE peripherals, Health Connect data and multi-device scenes](https://apksim.dev/latest/agents-ble-scenes/) or embed [shared display surfaces](https://apksim.dev/latest/shared-surfaces/) in a Mac app.

See the [full feature list](https://apksim.dev/latest/features/) and [configuration reference](https://apksim.dev/latest/configuration-reference/).

## Benchmarks

### Android emulator

| | apksim | Android emulator |
|---|---|---|
| **First frame** | ~0.2–0.5 s warm, ~1.1–1.6 s cold | 8–9 s from snapshot, ~18 s full boot |
| **Memory** | ~70–245 MB idle; ~130–190 MB active (sample app bitmaps & shaders) | 3–4 GB |
| **4,107 device tests** | ~4.7 min on Mac, ~8.3 min on Linux | ~19 min on two CI emulators |

Mac measurements used an M4 Pro. See [performance](https://apksim.dev/latest/performance/) for the apps, hardware and methodology.

### apksim vs. Google's droidsim

The same test APK ran headless on an M4 Pro with launches interleaved between apksim and droidsim, the preview Mac simulator in [Google’s Android CLI](https://developer.android.com/tools/agents/android-cli). Its subcommand is also named `apksim`; the two programs are unrelated, and [apksim vs. Google's droidsim](https://apksim.dev/latest/apksim-vs-droidsim/) tells them apart and compares what each can do.

| | apksim 0.92.1 | droidsim 0.1.0 (Android CLI 1.1.17205650) |
|---|---|---|
| **APK to first frame, warm** | **0.29 s** (3.4× faster) | 1.00 s |
| **APK to first frame, cold** | **0.69 s** (1.4× faster) | 0.98 s |
| **Memory 10 s after first frame** | **72–88 MB** (~130 MB with the warm-launch standby) | 283–290 MB |

<details>
<summary>How the droidsim comparison was measured</summary>

On 2026-12-16, [`scripts/compare.py`](apksim/scripts/compare.py) timed 8 warm and 6 cold runs at a system load of about 2. The table gives median wall time from running the command to each tool’s first-frame log line. The droidsim command was `ANDROID_CLI_APKSIM=1 android apksim`. Repeat launches took about as long as the first.

The ends of each memory range are the macOS physical footprints for warm and cold runs. The estimate including apksim’s standby comes from the 0.92.0 release measurements.

</details>

## How it works

- **Android framework** — AOSP Android 17 (API 37) supplies Skia, HWUI and SQLite. Robolectric shadows stand in for system services.
- **App code** — apksim translates DEX classes to JVM bytecode as they load. HotSpot compiles them, and a pre-booted JVM handles warm launches.
- **Native code and graphics** — an ELF loader runs arm64 libraries with a bionic shim on macOS. Metal handles AGSL shaders and layer effects, and VideoToolbox decodes video.

[![How apksim launches an APK, runs Android in one process and draws the first frame](docs/architecture.svg)](docs/architecture.svg)

Read [system design](https://apksim.dev/latest/system-design/) and [how it was built](https://apksim.dev/latest/how-it-was-built/) for the engineering details.

## Limitations

[App compatibility dashboard](https://apksim.dev/compatibility/) · Weekly Linux arm64 launch results for pinned public APKs.

Use a real device for release verification. Check the [compatibility guide](https://apksim.dev/latest/limitations/) before relying on device-specific behavior.

- All apps run on Android 17. Play Services are absent, and apksim simulates the camera and sensors. Flutter apps run on Apple Silicon Macs as an early version, once `apksim gles install` has fetched the OpenGL ES library they draw with (or with the Android SDK's emulator installed) and in the Linux image.
- Each app has [one process](https://apksim.dev/latest/limitations/#one-process-per-app) by default. Activities, services and receivers share statics and native libraries even when declared with `android:process`. Providers declared in a separate process are skipped. `--processes declared` runs them apart.
- Native libraries must match the host ABI. On Apple Silicon, use `arm64-v8a` and generally 16 KB page alignment.
- Split APKs can run from a `.apks`, `.xapk` or `.apkm` archive or a folder of APKs. Isolated splits and on-demand delivery are unsupported.

## Contributing

[Find an available task](https://apksim.dev/contribute/) and comment `/claim` on its GitHub issue. Wait for your name under Assignees before starting. [How claims work](CONTRIBUTING.md#claim-an-issue). A repeatable example helps even without a source build.

## Building from source

Use an Apple Silicon Mac with the Xcode command-line tools (`xcode-select --install`).
The [Android project](apksim/README.md) lives in `apksim/`. From the repository root, use `bin/apksim` after setup.

```bash
git clone https://github.com/aglose/apksim && cd apksim/apksim
scripts/setup.sh
./apksim app.apk
```

See [building and contributing](https://apksim.dev/latest/building-and-contributing/) and [AGENTS.md](AGENTS.md) for rebuild commands and rules, with per-subsystem architecture notes in [docs/internals](docs/internals).

## Experimental iOS preview (`ipasim/`)

An early source-only iOS runner preview lives in [ipasim/](https://github.com/aglose/apksim/blob/main/ipasim/README.md) (source checkout only; not included in packaged releases) for contributors testing CoreSimulator, UIKitForMac, and the experimental Linux arm64 runner. Android builds, releases, and installations stay independent. From a source checkout root, `bin/appsim` dispatches `.apk` (`bin/apksim`), `.ipa`/`.app` (`bin/ipasim`), paired runs (`bin/appsim both`), `compat`, `drive`, and dual-platform `mcp`. See [ipasim/README.md](https://github.com/aglose/apksim/blob/main/ipasim/README.md) to build from source and try both platforms together.

## License

Apache License 2.0 — see [LICENSE](LICENSE), [NOTICE](NOTICE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). Provided as is, with no warranty. Not affiliated with Google or Apple.
