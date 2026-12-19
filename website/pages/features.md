---
description: "What apksim does: run Android APKs on a Mac, share builds in a browser, run instrumented tests in CI, record and replay, and how it compares with an emulator."
title: "Features and comparison with the Android emulator"
---

<div class="page-hero" markdown>

# What apksim can do

<p class="sim-lead">Open an APK on your Mac, send a teammate a browser preview or run the same build through your CI suite.</p>

<nav class="page-jumps" aria-label="Feature categories">
<a href="#run-develop">Run and develop</a>
<a href="#drive-share">Automate and share</a>
<a href="#test-ci">Testing and CI</a>
<a href="#record-explore">Record and replay</a>
<a href="#vs-emulator">Emulator comparison</a>
</nav>

</div>

## Run and develop {#run-develop}

<div class="feature-guide" markdown>

[![The sample APK in a phone skin and on an unfolded Pixel](site-assets/showcase/devices.webp){ width=660 height=412 }](simulator-window.md)

- [Launch an APK](quickstart.md) directly. A warm launch opens the window in about 10 ms and draws the first frame in 0.2–0.5 s on an M4 Pro.
- [Resize the window](simulator-window.md), rotate, fold, change the locale or text size, simulate location and biometrics, or open a deep link.
- Try [device profiles](devices-and-launch-options.md) for phones, tablets, foldables, desktop, TV and Wear OS. Choose a [skin](using-skins.md) or supply your own.
- [Debug Kotlin and Java](debugging.md) with JDWP breakpoints, logcat, layout bounds and frame timings.
- [See how it runs](system-design.md) on the Android 16 framework with Skia, HWUI, SQLite and arm64 libraries in one process. [Metal and VideoToolbox](performance.md) handle shader effects and video decoding.

</div>

## Automate and share {#drive-share}

<div class="feature-guide" markdown>

[![The browser simulator showing a running app, rotation controls and a link for viewers](site-assets/showcase/browser.webp){ width=660 height=412 loading=lazy }](serve.md)

- [Script a fleet](automation.md) over the control port. Tap by text or coordinates, inspect accessibility nodes and take screenshots.
- [Connect adb](adb-device.md) for input, file sync, `uiautomator dump` and logcat. Use the [MCP server](mcp.md) to let an agent interact with elements by reference and read screen changes.
- [Stream an APK](serve.md) with live audio and a fresh session per tab. Share a view-only link so others can watch.
- [Run locally with Beam](beam.md) on a visitor’s Apple Silicon Mac at up to 120 Hz while keeping the browser controls.
- [Preview a pull request](pr-preview.md), send the same input to two builds and highlight pixel differences as you go.

</div>

## Testing and CI {#test-ci}

<div class="feature-guide" markdown>

[![Four passing tests in the sample app’s HomeScreenTest class](site-assets/showcase/tests.webp){ width=660 height=412 loading=lazy }](instrumented-tests.md)

- [Run instrumented tests](instrumented-tests.md) with Compose UI, Espresso, ActivityScenario and UiAutomator. Export JUnit XML or isolate tests in separate processes.
- Use the [headless Docker image](linux-and-docker.md) on arm64 or x86_64 Linux without KVM.
- [Select affected tests](affected-tests.md) and balance shards using recorded durations.
- Open [failure bundles](instrumented-tests.md#failure-bundles) for screenshots, accessibility trees, logcat, thread dumps and rerun scripts. The [flake hunter](flake-hunt.md) checks for timing and test-order problems.
- [Compare screenshots](screenshot-tests.md) across devices, themes, locales and font scales. Collect [coverage](coverage.md) from an unmodified APK as JaCoCo XML, LCOV or HTML.

</div>

## Record, replay and explore {#record-explore}

<div class="feature-guide" markdown>

[![The trace viewer timeline and input events for a trip booking](site-assets/showcase/replay.webp){ width=660 height=412 loading=lazy }](trace-viewer.md)

- [Save a flight recording](flight-recorder.md) with screen frames, input, logcat, HTTP, SQLite and checkpoints in one `.apkrec` file.
- [Replay from a checkpoint](replay.md), bisect builds to find a regression or export a reusable test journey.
- [Inspect the timeline](trace-viewer.md) in a local browser. Match a touch to the screen, network requests and database calls at that instant.
- [Record HTTP traffic](network.md) to HAR, replay it offline or simulate latency, packet loss and changes between Wi-Fi and cellular.
- [Crawl screens](crawl.md) to find failures after process death, an offline transition or a switch to right-to-left text.
- Script [BLE peripherals](ble.md), seed [Health Connect](health-connect.md) data and coordinate multiple devices in [scenes](scenes.md).

</div>

## Compared with the Android emulator {#vs-emulator}

An emulator boots a full virtual device. apksim runs your app and the Android framework in one process, with stand-ins for system services.

| | apksim | Android emulator |
|---|---|---|
| **Runtime** | One process with the Android 16 framework, translated DEX and native libraries | Full VM: Linux kernel, system server, ART, system apps |
| **First frame** | 0.2–0.5 s warm, 1.1–1.6 s cold (~10 ms window) | 8–9 s Quick Boot snapshot, ~18 s full boot |
| **Memory** | ~70–245 MB idle (350–500 MB on heavy bitmap/video screens) | 3–4 GB per instance |
| **Install step** | None (`apksim app.apk`) | `adb install` onto booted device |
| **Density** | 32 headless instances in ~7 GB on a 12-core Mac | A few multi-GB VMs |
| **Frame rate** | Up to 120 fps paced to display vsync | Depends on host GPU emulation |
| **CI device tests** | 4,107 tests in 4.7 min on Mac, 8.3 min in Linux container (no KVM) | ~19 min on two CI emulators (requires KVM or macOS runners) |
| **API levels** | Android 16 (API 36) with `targetSdk` compat gates | Any system image and API level |
| **System services** | Stand-ins (no Play Services; simulated camera, sensors, BLE, Health Connect) | Real system services & Google Play images |
| **Native libraries** | `arm64-v8a` on Mac & arm64 Linux (16 KB-aligned on macOS); `x86_64` on x86_64 Linux | Matches system image ABI (4 KB or 16 KB pages) |

### When to use which

Use apksim for quick UI iterations, test suites, screenshot comparisons and browser previews. Keep a device or emulator for other Android versions, Google Play Services, hardware behavior and final release checks. See [Limitations](limitations.md) for details.

Launch with `--adb` to use existing tools against either target. The repository’s `scripts/both.py` sends identical input to apksim and an emulator so you can compare the results.
