---
description: "apksim as an Android emulator alternative on Apple Silicon Macs: what it does, when to use it or the emulator, and launch time, memory and CI time compared."
title: "Android emulator alternative for Apple Silicon Macs: apksim"
---

<div class="page-hero" markdown>

# What apksim can do, and when to use it instead of the Android emulator

<p class="sim-lead">apksim runs an Android APK on an Apple Silicon Mac as one process, with no emulator or VM. Open an APK on your Mac, send a teammate a browser preview or run the same build through your CI suite.</p>

<nav class="page-jumps" aria-label="Feature categories">
<a href="#when-to-use-which">When to use which</a>
<a href="#run-develop">Run and develop</a>
<a href="#drive-share">Automate and share</a>
<a href="#test-ci">Testing and CI</a>
<a href="#record-explore">Record and replay</a>
<a href="#vs-emulator">Emulator comparison</a>
</nav>

</div>

## When to use apksim, and when the Android emulator {#when-to-use-which}

An emulator boots a full virtual device. apksim runs your app and the Android framework in one process, with stand-ins for system services. That difference decides which one fits a job.

**Use apksim when:**

- **You iterate on UI.** `apksim app.apk` has no device to boot and no install step. The first frame comes in 0.2–0.5 s warm or 1.1–1.6 s cold, against 8–9 s from an emulator’s Quick Boot snapshot.
- **You run device tests in CI.** Compose UI, Espresso and UiAutomator suites run on a Mac, or in a Linux container with no KVM. A suite of 4,107 tests took 4.7 min on a Mac and 8.3 min in the container, against about 19 min on two CI emulators.
- **You need many instances, or lighter ones.** An instance idles at about 70–245 MB, where an emulator takes 3–4 GB. 32 headless instances fit in about 7 GB on a 12-core Mac.
- **You want screenshots or a preview for someone else.** Compare screenshots across devices, themes, locales and font scales, or send a link that opens the build in a browser tab.

**Keep the emulator, or a device, when:**

- **You need another Android version.** apksim runs Android 17 (API 37) only. An emulator runs any system image and API level.
- **The app depends on Google Play Services or real hardware.** apksim has no Play Services, and its camera, sensors, BLE and Health Connect are simulated.
- **The app is built with Flutter, or its native code does not fit.** Flutter apps run on a Mac and in the Linux image as an early version ([what is missing](limitations.md)). Native libraries must be `arm64-v8a` on a Mac, and generally 16 KB-aligned.
- **You are doing final release checks.** apksim is a UI and logic runtime, not a full Android device.

The <a href="#vs-emulator">comparison table</a> has the two side by side, and [Limitations](limitations.md) says what is real and what is simulated.

## Run and develop {#run-develop}

<div class="feature-guide" markdown>

[![The sample APK in a phone skin and on an unfolded Pixel](site-assets/showcase/devices.webp){ width=660 height=412 }](simulator-window.md)

- [Launch an APK](quickstart.md) directly. A warm launch opens the window in about 10 ms and draws the first frame in 0.2–0.5 s on an M4 Pro.
- [Check an APK before launch](devices-and-launch-options.md#check-an-apk-before-launch) with `apksim compat app.apk`: missing CPU libraries, 16 KB page conflicts, incomplete splits and the services it needs, without starting the app.
- [Resize the window](simulator-window.md), rotate, fold, change the locale or text size, simulate location and biometrics, or open a deep link.
- Try [device profiles](devices-and-launch-options.md) for phones, tablets, foldables, desktop, TV and Wear OS. Choose a [skin](using-skins.md) or supply your own.
- [Debug Kotlin and Java](debugging.md) with JDWP breakpoints, logcat, layout bounds and frame timings.
- [See how it runs](system-design.md) on the Android 17 framework with Skia, HWUI, SQLite and arm64 libraries in one process. [Metal and VideoToolbox](performance.md) handle shader effects and video decoding.

</div>

## Automate and share {#drive-share}

<div class="feature-guide" markdown>

[![The browser simulator showing a running app, rotation controls and a link for viewers](site-assets/showcase/browser.webp){ width=660 height=412 loading=lazy }](serve.md)

- [Script a fleet](automation.md) over the control port. Tap by text or coordinates, inspect accessibility nodes and take screenshots.
- [Connect adb](adb-device.md) for input, file sync, `uiautomator dump` and logcat. Use the [MCP server](mcp.md) to let an agent interact with elements by reference and read screen changes.
- [Start and stop apksim from Android Studio’s Device Manager](adb-device.md#in-android-studios-device-manager): `apksim avd install app.apk` adds an AVD that runs your APK.
- [Stream an APK](serve.md) with live audio and a fresh session per tab. Share a view-only link so others can watch.
- [Run locally with Beam](beam.md) on a visitor’s Apple Silicon Mac at up to 120 Hz while keeping the browser controls.
- [Preview a pull request](pr-preview.md), send the same input to two builds and highlight pixel differences as you go.

</div>

## Testing and CI {#test-ci}

<div class="feature-guide" markdown>

[![M4 Pro benchmark of 4,134 tests. One suite at a time took 152 seconds. Four at once with the longest split in two took 59 seconds, 2.6× faster.](site-assets/showcase/tests.webp){ width=660 height=412 loading=lazy }](instrumented-tests.md)

- [Run instrumented tests](instrumented-tests.md) with Compose UI, Espresso, ActivityScenario and UiAutomator. Export JUnit XML or isolate tests in separate processes.
- Use the [headless Docker image](linux-and-docker.md) on arm64 or x86_64 Linux without KVM.
- [Run suites in parallel](parallel.md#measured) and split long suites across simulators.
- [Select affected tests](affected-tests.md) and balance shards using recorded durations.
- Open [failure bundles](instrumented-tests.md#failure-bundles) for screenshots, accessibility trees, logcat, thread dumps and rerun scripts. The [flake hunter](flake-hunt.md) checks for timing and test-order problems.
- [Compare screenshots](screenshot-tests.md) across devices, themes, locales and font scales. Collect [coverage](coverage.md) from an unmodified APK as JaCoCo XML, LCOV or HTML.

</div>

## Record, replay and explore {#record-explore}

<div class="feature-guide" markdown>

[![The trace viewer timeline and input events for a trip booking](site-assets/showcase/replay.webp){ width=660 height=412 loading=lazy }](trace-viewer.md)

- [Save a flight recording](flight-recorder.md) with screen frames, input, logcat, HTTP, SQLite and checkpoints in one `.apkrec` file.
- [Replay from a checkpoint](replay.md), bisect builds to find a regression or export a reusable test journey. The [replay, trace viewer and crawler overview](replay-trace-crawler.md) has the commands for all three on one page.
- [Inspect the timeline](trace-viewer.md) in a local browser. Match a touch to the screen, network requests and database calls at that instant.
- [Record HTTP traffic](network.md) to HAR, replay it offline or simulate latency, packet loss and changes between Wi-Fi and cellular.
- [Crawl screens](crawl.md) to find failures after process death, an offline transition or a switch to right-to-left text.
- Script [BLE peripherals](ble.md), seed [Health Connect](health-connect.md) data and coordinate multiple devices in [scenes](scenes.md).

</div>

## Compared with the Android emulator {#vs-emulator}

An emulator boots a full virtual device. apksim runs your app and the Android framework in one process, with stand-ins for system services.

| | apksim | Android emulator |
|---|---|---|
| **Runtime** | One process with the Android 17 framework, translated DEX and native libraries | Full VM: Linux kernel, system server, ART, system apps |
| **First frame** | 0.2–0.5 s warm, 1.1–1.6 s cold (~10 ms window) | 8–9 s Quick Boot snapshot, ~18 s full boot |
| **Memory** | ~70–245 MB idle (~130–190 MB on sample app bitmap & shader screens) | 3–4 GB per instance |
| **Install step** | None (`apksim app.apk`) | `adb install` onto booted device |
| **Density** | 32 headless instances in ~7 GB on a 12-core Mac | A few multi-GB VMs |
| **Frame rate** | Up to 120 fps paced to display vsync | Depends on host GPU emulation |
| **CI device tests** | 4,107 tests in 4.7 min on Mac, 8.3 min in Linux container (no KVM) | ~19 min on two CI emulators (requires KVM or macOS runners) |
| **API levels** | Android 17 (API 37) with `targetSdk` compat gates | Any system image and API level |
| **System services** | Stand-ins (no Play Services; simulated camera, sensors, BLE, Health Connect) | Real system services & Google Play images |
| **Native libraries** | `arm64-v8a` on Mac & arm64 Linux (16 KB-aligned on macOS); `x86_64` on x86_64 Linux | Matches system image ABI (4 KB or 16 KB pages) |

### Using both

Use apksim for quick UI iterations, test suites, screenshot comparisons and browser previews. Keep a device or emulator for other Android versions, Google Play Services, hardware behavior and final release checks. The <a href="#when-to-use-which">summary at the top</a> gives the reasons, and [Limitations](limitations.md) the details.

Launch with `--adb` to use existing tools against either target. The repository’s `scripts/both.py` sends identical input to apksim and an emulator so you can compare the results.
