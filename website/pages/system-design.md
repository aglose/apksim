---
description: "How apksim runs an Android APK in one process: DEX code translated to JVM bytecode, AOSP's Android 17 framework, and arm64 native libraries loaded directly."
title: "System design: how an APK runs in one process"
---

<div class="page-hero" markdown>

# System design

<p class="sim-lead">An unmodified APK runs in one process on your Mac. Follow a launch from the first class Android loads to the pixels you see in the window.</p>

<nav class="page-jumps" aria-label="System design">
<a href="#launch">Launch</a>
<a href="#how-it-works">Inside the process</a>
<a href="#frames">Input and frames</a>
<a href="#tests">Tests and recordings</a>
</nav>

</div>

<div class="architecture" markdown>

[![The launcher selects a JVM. App code, Android and native libraries share one process. The main thread handles input and HWUI and Skia draw the frame.](architecture.svg){ width=1080 height=912 }](architecture.svg)

[Open the full-size diagram](architecture.svg)

</div>

## Launch {#launch}

On macOS the launcher starts the app in a sandbox. The time to first frame depends on whether a JVM is ready to take the APK.

<div class="launch-paths" markdown>

<div markdown>

### Warm launch

A standby JVM has already booted Android. The launcher hands it the APK and terminal in about 10 ms. That JVM becomes the running app, and a new standby starts in the background.

</div>

<div markdown>

### Cold launch

When no standby is ready, apksim starts a fresh JVM. An ahead-of-time cache lets it load the framework from disk. Debug sessions and instrumented tests also start this way.

</div>

</div>

On an M4 Pro, the small Compose app draws its first frame in **0.20 s warm** and **1.15 s cold**. [Compare launch times for larger apps](performance.md).

## Inside the process {#how-it-works}

### App code

The [DEX translator](how-it-was-built.md) converts each class to JVM bytecode as the app loads it. HotSpot can then compile frequently used methods to machine code. The translator splits methods that exceed the JVM’s 64 KB limit.

apksim caches the result per DEX file. After a rebuild it only translates files that changed. Background threads can get a head start using the classes loaded last time, or the app’s baseline profile on the first run.

### Android framework

Activity, View and Canvas come from the Android 17 framework (API 37) in Robolectric’s `android-all`. Android’s own HWUI, Skia and SQLite run alongside those classes. Where Android would call a separate system service, a Robolectric shadow handles the request in the app process. That lets you [change a device’s location or permissions](automation.md) while the app runs.

### Native libraries

On Apple Silicon, the ELF loader maps the APK’s arm64 libraries into the process. The CPU runs their instructions directly. A compatibility layer translates Android bionic calls to macOS equivalents, including differences in structures, constants, error numbers and threads. A bridge handles functions with variable arguments. See [native library limitations](limitations.md).

## Input and frames {#frames}

A click in the [Mac window](simulator-window.md), a tap in a [browser tab](serve.md) and an [adb](adb-device.md) input command reach the same Android main thread. The [control channel](automation.md) and [MCP server](mcp.md) use that path too.

1. **Dispatch input.** `Host` maintains the activity stack, delivers the tap and schedules a frame in sync with the display.
2. **Record drawing commands.** Views and Compose describe what to draw in display lists.
3. **Draw the frame.** HWUI and Skia turn those lists into pixels on a render thread. On macOS, Metal handles AGSL shaders and layer effects. VideoToolbox decodes H.264, HEVC and VP9 video.
4. **Present the result.** A Cocoa window displays the buffer through an IOSurface in about 0.5 ms; another Mac process can show the same buffers with no encoding or copy ([shared surfaces](shared-surfaces.md)). In a browser session, apksim streams frames to the tab.

## Tests and recordings {#tests}

[Instrumented tests](instrumented-tests.md) run through Robolectric without a window or an interactive frame loop. The [Linux container](linux-and-docker.md) runs headless on arm64 or x86_64 CI runners and draws on the CPU without KVM.

- **Investigate a failure** with JUnit XML, failure bundles, [coverage reports](coverage.md) and [screenshot comparisons](snapshots.md).
- **Reproduce an interaction** with a [flight recording](flight-recorder.md). Replay [recorded network traffic](network.md) from a HAR file to remove the dependency on a live backend.
- **Explore the app** with the [crawler](crawl.md), which maps screens and the actions that connect them.
