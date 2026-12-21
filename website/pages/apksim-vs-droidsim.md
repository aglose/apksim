---
title: "apksim vs. Google's droidsim (android apksim)"
description: "apksim (aglose/apksim) is an independent open-source project, not the Android CLI subcommand of the same name. How to tell them apart and how they compare."
---

# apksim vs. Google's droidsim: which is which

This site documents **apksim**, an independent open-source project (Apache License 2.0, source at
[github.com/aglose/apksim](https://github.com/aglose/apksim)) that runs unmodified Android APKs on an Apple Silicon
Mac, and headless on Linux, as one ordinary process with no emulator or virtual machine. It is not made by Google and
is not affiliated with Google. Google's [Android CLI](https://developer.android.com/tools/agents/android-cli) has a
preview simulator of its own, droidsim, behind a subcommand that is also named `apksim`
(`ANDROID_CLI_APKSIM=1 android apksim`). They are two separate programs that share a name. This page tells them apart
and compares them. The project is also unrelated to apksim.com, a website that offers APK files for download: apksim
runs APKs you already have and distributes none.

## Which one do I have?

The commands differ, so both can be installed on one Mac.

| | This project | Google's simulator |
|---|---|---|
| **Command** | `apksim` | `android`, with `apksim` as a subcommand |
| **Installed with** | `brew install apksim` from the `aglose/apksim` tap, or this project's install script ([Installation](installation.md)) | Google's Android CLI: `brew install android-cli` from the `android/tap` tap, or Google's install script |
| **Is it installed?** | `command -v apksim` | `command -v android` |
| **What it says it is** | `apksim --version` prints `apksim` and the release, for example `apksim 0.92.1` (a source checkout prints its folder instead) | `ANDROID_CLI_APKSIM=1 android apksim -- version` prints a line that starts with droidsim and its version |

## Side by side

| | apksim (this project) | droidsim (`android apksim`) |
|---|---|---|
| **Made by** | An independent open-source project | Google |
| **License and source** | Apache License 2.0; the source is on [GitHub](https://github.com/aglose/apksim) | Part of Google's Android CLI, under Google's terms |
| **Status** | Versioned [releases](https://github.com/aglose/apksim/releases) | Preview: version 0.1.0 in Android CLI 1.1.17205650. Google's [command reference](https://developer.android.com/tools/agents/android-cli/commands) did not list it when read on 2026-12-18 |
| **Hosts** | Apple Silicon Mac; Linux in Docker, x86_64 or arm64, headless | Measured here on an Apple Silicon Mac. The Android CLI itself is offered for macOS, Linux and Windows; Google's pages do not say which of them the simulator runs on |
| **Without a window** | `--headless` | `--headless` |
| **What comes with it** | [Instrumented test runs](instrumented-tests.md), an `adb` device, an MCP server, browser streaming, record and replay ([Features](features.md)) | The rest of the Android CLI: project creation, builds, `run` and `install` on devices and emulators, AVD management, Compose preview rendering, Journeys, profiling |

Not compared, because Google's Android CLI pages (read 2026-12-18) do not describe them: how droidsim runs an app,
which Android version it presents, and whether it runs instrumented tests. apksim's side of those is documented:
AOSP's Android 17 framework (API 37), the app's DEX code translated to JVM bytecode and the APK's arm64 native
libraries share one process ([System design](system-design.md)), and `apksim --instrument` runs `androidTest` APKs
on a Mac or in the Linux image.

## Measured: launch time and memory

The same APK on the same Mac, both tools headless, launches interleaved:

| | apksim 0.92.1 | droidsim 0.1.0 (Android CLI 1.1.17205650) |
|---|---|---|
| **APK to first frame, warm** | 0.29 s (3.4x faster) | 1.00 s |
| **APK to first frame, cold** | 0.69 s (1.4x faster) | 0.98 s |
| **Memory 10 s after first frame** | 72–88 MB (~130 MB with the warm-launch standby) | 283–290 MB |

apksim's memory is a quarter to a third of droidsim's, or under half when apksim's standby is counted. What these
numbers are, and are not:

- **Conditions:** medians of 8 warm and 6 cold runs of this project's test app (a small Compose app) on an M4 Pro at
  a load average of about 2, measured on 2026-12-16 with
  [`scripts/compare.py`](https://github.com/aglose/apksim/blob/main/scripts/compare.py). One app, one machine, one
  preview build of Google's tool: another build or another app may give different numbers.
- **Time** is wall time from starting each tool's command to that tool's own first-frame log line, read on the
  script's clock. One unmeasured launch per tool comes first, and the order alternates each run.
- **Warm and cold** describe apksim's launch: handed to its pre-booted standby process (the default) or started fresh.
  droidsim was launched the same way in both sets, and its repeat launches took as long as its first.
- **Memory** is the macOS physical footprint of the process running the app (for droidsim, the engine process its log
  names). The warm and cold runs give the two ends of each range. apksim's waiting standby is a second process: with
  it, about 130 MB (the standby figure is from the 0.92.0 release measurements).
- apksim ran with `--no-network` and a control port; droidsim was given neither.

To reproduce it, install Google's Android CLI yourself and run its simulator once by hand: the script never accepts
its first-run download for you, and measures apksim alone when `android` is missing or asks for input. Then, from a
source checkout of this project on a quiet Mac:

```bash
git clone https://github.com/aglose/apksim && cd apksim
scripts/setup.sh                        # builds apksim and builds or downloads the test app
scripts/compare.py 8 APP.apk            # warm
scripts/compare.py 6 APP.apk --cold
```

`APP.apk` is any APK. The test app is `testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk` when setup
built it, or `work/testapp.apk` when setup downloaded it. The script prints the load average beside its results.

## Which to use

**Google's Android CLI, with its simulator, is the better choice when:**

- You want the simulator from the maker of Android, in a tool you already use. The Android CLI also creates projects,
  builds, installs and runs on devices and emulators, renders Compose previews, runs Journeys and profiles.
- You need a full Android device. apksim is not one: it has no Google Play Services, runs one Android version (17,
  API 37), runs each app in one process, and offers experimental Flutter software rendering from source on Apple Silicon ([Limitations](limitations.md)). The
  Android CLI's `emulator` and `run` commands work with emulators and connected devices, which is where to test what
  apksim does not have.
- You work on Windows or an Intel Mac. apksim's window needs an Apple Silicon Mac, and elsewhere it runs only
  headless, in its Linux image. The Android CLI has builds for both, though Google's pages do not say whether its
  simulator runs there.

**apksim is the better choice when:**

- Launch time and memory matter, for example with many instances at once: see the measurements above and
  [Performance](performance.md).
- You want an app's instrumented tests (Compose, Espresso, ActivityScenario, UiAutomator) to run in CI without an
  emulator: [Instrumented tests](instrumented-tests.md) and the headless image in
  [Linux and Docker](linux-and-docker.md).
- You want source you can read, change and build yourself.

To try one app in both, `apksim --engine droidsim app.apk` starts the Android CLI you installed, with apksim's options and
control commands where it has an equivalent: [Google's droidsim as the engine](droidsim-engine.md).

## Where to go next

- [Quick start](quickstart.md): install apksim and run an APK.
- [Instrumented tests](instrumented-tests.md) and [Linux and Docker](linux-and-docker.md): device tests in CI.
- [Performance](performance.md): how apksim's own numbers are measured, against the Android emulator too.
- [Limitations](limitations.md): what apksim simulates and what it does not do.

*Comparison last measured on 2026-12-16 (apksim 0.92.1, droidsim 0.1.0 in Android CLI 1.1.17205650). Google's Android
CLI pages last read on 2026-12-18.*
