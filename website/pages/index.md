---
description: "apksim is an open-source tool that runs unmodified Android APKs on an Apple Silicon Mac, and headless in Docker on Linux, as one process with no emulator or VM."
title: "Run Android APKs on a Mac without an emulator"
hide:
  - navigation
  - toc
---

<div class="landing" markdown>
<div class="hero" markdown>
<div markdown>
<p class="hero-label"><span>⌘</span> Apple Silicon <b>·</b> Open source</p>

# Run Android APKs <span>on your Mac.</span> {#run-android-apks-on-a-mac-without-an-emulator}

<p class="lead">apksim is an independent, open-source Android simulator. It runs unmodified APKs on an Apple Silicon Mac, and headless in Docker for CI, as one process with no emulator or VM.</p>

[▶ Run live APK](site-assets/playground/index.html){ .md-button .md-button--primary .run-live }
[Install apksim →](quickstart.md){ .md-button }

<p class="hero-release">Try the sample APK in your browser with no install: it runs on Cloud Run for up to five minutes, with sample data only. <a href="site-assets/playground/index.html#play">Use a Google Play build ↗</a></p>
<a class="skip-demo" href="#after-demo">Skip the interactive demo</a>
</div>
<iframe allowfullscreen class="try-demo" title="Sample app preview and live Android simulator" src="site-assets/playground/index.html?embed=1&amp;v=3"></iframe>
</div>

<div class="benchline" id="after-demo" tabindex="-1" markdown>
<div><strong>0.20 s</strong>Warm first frame</div>
<div><strong>120 Hz</strong>Peak refresh rate</div>
<div><strong>70 MB</strong>Idle sample app</div>
<div markdown>

[Benchmarks on M4 Pro →](performance.md)

[Release @VERSION@](changelog/)
</div>
</div>

<div class="gallery-title" markdown>

## What you can do with it

[All features](features.md)
</div>

<div class="showcase" markdown>
<div markdown>

[![A two-column list on a Pixel foldable and the Trips screen on a Galaxy phone](site-assets/showcase/devices.webp){ loading=lazy width=660 height=412 }](simulator-window.md)

### Try different screens

Switch between phones, tablets, watches and foldables. Drag a window edge to see your layout adapt, then change the language or text size while the app runs.

[Simulator window](simulator-window.md) · [Devices](devices-and-launch-options.md) · [Skins](using-skins.md)
</div>
<div markdown>

[![The sample APK in apksim serve with rotation, deep link and sharing controls](site-assets/showcase/browser.webp){ loading=lazy width=660 height=412 }](serve.md)

### Share a build in a browser

Send a teammate a link to an interactive APK. Compare two builds side by side, share a view-only session or use Beam to run the build on the viewer’s Mac.

[Browser sessions](serve.md) · [PR previews](pr-preview.md) · [Beam](beam.md)
</div>
<div markdown>

[![An adb shell finds the screen dimensions and taps Trips by label, opening the trip list](site-assets/showcase/automation.webp){ loading=lazy width=660 height=412 }](automation.md)

### Automate a user journey

Tap by label, enter text and capture the result. Use the control port from a script, connect with `adb` or let an AI agent drive the app through MCP.

[Automation](automation.md) · [adb device](adb-device.md) · [MCP server](mcp.md)
</div>
<div markdown>

[![Four passing Compose tests from the sample app’s HomeScreenTest suite](site-assets/showcase/tests.webp){ loading=lazy width=660 height=412 }](instrumented-tests.md)

### Run device tests in CI

Run Compose, Espresso and UiAutomator tests on macOS or headless Linux. Split a suite across workers, export JUnit results and open a failure bundle to see what broke.

[Instrumented tests](instrumented-tests.md) · [Linux and Docker](linux-and-docker.md)
</div>
<div markdown>

[![Home before and after enabling layout bounds, with outlines around the search field and each list item](site-assets/showcase/inspect.webp){ loading=lazy width=660 height=412 }](debugging.md)

### Inspect the UI

Show layout bounds, step through Kotlin or Java and check frame timings. Capture the same screen across devices, themes and locales to catch visual regressions.

[Debugging](debugging.md) · [Screenshot tests](screenshot-tests.md) · [Crawler](crawl.md)
</div>
<div markdown>

[![A recorded tap on the Kyoto detail screen selected in the trace viewer timeline](site-assets/showcase/replay.webp){ loading=lazy width=660 height=412 }](flight-recorder.md)

### Reproduce a bug

Save the moments before a failure in a flight recording. Scrub through taps, logs and database calls, then replay the session offline with recorded HTTP responses.

[Flight recorder](flight-recorder.md) · [Replay](replay.md) · [Network](network.md) · [Trace viewer](trace-viewer.md)
</div>
</div>

## Install with Homebrew

```bash
brew tap aglose/apksim
brew trust aglose/apksim
brew install apksim
apksim app-debug.apk
```

apksim is an open-source Android simulator for Apple Silicon Macs (M1 and later), released under the [Apache 2.0 license](license.md). The same runtime runs headless in Docker on Linux (x86_64 and arm64). The first launch builds a startup cache in the background. See [Installation](installation.md) for the install script and cache options, or [Linux and Docker](linux-and-docker.md) for CI.

## Against the Android emulator

The native window renders at up to 120 fps. On an M4 Pro, the sample app reached its first frame in 0.20 s on a warm launch.

| | apksim | Stock Android emulator |
|---|---|---|
| **App on screen** | 0.2–0.5 s warm, 1.1–1.6 s cold | 8–9 s from snapshot, 18 s from boot |
| **Memory** | ~70–245 MB idle; ~130–190 MB active (sample app bitmaps, video, shaders) | 3–4 GB |
| **4,107 device tests** | 4.7 min on Mac, 8.3 min in a Linux container | ~19 min on two CI emulators |

See [Performance](performance.md) for the measurements and [apksim compared with the Android emulator](features.md#vs-emulator) for the full comparison. Check [Limitations](limitations.md) for API levels, native libraries and services such as Google Play.

Looking for `android apksim`, the subcommand of Google's Android CLI? That is a different program with the same name: see [apksim vs. Google's droidsim](apksim-vs-droidsim.md).

## How it works

apksim translates the app’s DEX code to JVM bytecode as classes load. HotSpot runs it alongside the Android 16 framework and the APK’s arm64 native libraries. Stand-ins handle system services outside the app.

[![The apksim launch path, Android runtime and host integrations](architecture.svg){ width=1080 height=912 loading=lazy }](architecture.svg)

Read [System design](system-design.md) or [How it was built](how-it-was-built.md) for the engineering details.
</div>
