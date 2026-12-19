# apksim

[![ci](https://github.com/aglose/apksim/actions/workflows/ci.yml/badge.svg)](https://github.com/aglose/apksim/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/aglose/apksim)](https://github.com/aglose/apksim/releases)
[![license](https://img.shields.io/badge/license-Apache%202.0-blue)](LICENSE)
[![docs](https://img.shields.io/badge/docs-apksim.dev-6750a4)](https://apksim.dev/latest/)

**apksim is an open-source (Apache 2.0) Android simulator: it runs unmodified Android APKs on an Apple Silicon Mac as one ordinary process, with no emulator, no virtual machine and no install step.**

Your app is on screen ~0.2–0.5 s after you press Enter, renders at up to 120 fps in a resizable native window, and can be driven by hand, from scripts, or with standard `adb` tooling. The same runtime runs Compose, Espresso and UiAutomator test suites on macOS, or headless in a Docker image on Linux (x86_64 and arm64, no KVM), several times faster than an emulator.

**Documentation, guides and reference: [the apksim documentation at apksim.dev](https://apksim.dev/latest/)**

## apksim vs. Google's droidsim

Google's [Android CLI](https://developer.android.com/tools/agents/android-cli) ships a preview Mac simulator, droidsim (`ANDROID_CLI_APKSIM=1 android apksim`). Same APK, same Mac, both headless, launches interleaved:

| | apksim 0.92.1 | droidsim 0.1.0 (Android CLI 1.1.17205650) |
|---|---|---|
| **APK to first frame, warm** | **0.29 s** (3.4x faster) | 1.00 s |
| **APK to first frame, cold** | **0.69 s** (1.4x faster) | 0.98 s |
| **Memory 10 s after first frame** | **72–88 MB** (~130 MB with the warm-launch standby) | 283–290 MB |

That's a quarter to a third of droidsim's memory, or under half when apksim's standby is counted. Medians of 8 warm and 6 cold runs of the test app on an M4 Pro at load ~2, measured with [`scripts/compare.py`](scripts/compare.py) on 2026-12-16: wall time from running the command to each tool's own first-frame log line, and macOS physical footprint (warm and cold runs give the ends of each memory range). droidsim showed no warm-launch speed-up: its repeat launches took as long as its first. The standby figure is from the 0.92.0 release measurements.

## Quick start

```bash
brew tap aglose/apksim && brew trust aglose/apksim && brew install apksim
apksim app-debug.apk
```

Run an instrumented test suite:

```bash
apksim --instrument app-debug-androidTest.apk app-debug.apk
```

See the [quick start](https://apksim.dev/latest/quickstart/) and [installation guide](https://apksim.dev/latest/installation/) for the install script, the headless Linux Docker image (`ghcr.io/aglose/apksim`), and startup cache details.

## At a glance

| | apksim | Android emulator |
|---|---|---|
| **To first frame** | ~0.2–0.5 s warm, ~1.1–1.6 s cold | 8–9 s from snapshot, ~18 s full boot |
| **Idle memory** | ~70–245 MB | 3–4 GB |
| **Device tests** | 4,107 tests in ~4.7 min (Mac) / 8.3 min (Linux) | ~19 min on two CI emulators |
| **What runs** | AOSP Android 16 framework, translated DEX, and native libs in one process | Full virtual device (kernel, system server, ART, system apps) |

Measured on an M4 Pro. See [performance](https://apksim.dev/latest/performance/) and the [full comparison](https://apksim.dev/latest/features/).

## Documentation and use cases

The **[documentation](https://apksim.dev/latest/)** has detailed guides and reference:

- **Interactive simulator** — phone, foldable (with 3D fold animations), tablet, desktop, TV and Wear OS profiles, custom device skins, live resizing, rotation, dark mode, locale, location, biometrics, notifications and deep links; `apksim os` runs several apps in one window, each in its own process, on a Pixel-style home screen (icons you can move, the weather) with recents, a notification shade with quick settings, and gesture (with predictive back) or three-button navigation, and apps that work together across processes: activities (a result comes back to the caller), bound services over AIDL, broadcasts, content providers and URI grants ([simulator window](https://apksim.dev/latest/simulator-window/), [devices & options](https://apksim.dev/latest/devices-and-launch-options/), [skins](https://apksim.dev/latest/using-skins/), [several apps](https://apksim.dev/latest/multi-app/)).
- **Instrumented tests & CI** — Compose, Espresso, ActivityScenario and UiAutomator suites with JUnit XML, sharding, affected-test selection, failure bundles, code coverage, flake hunting and a headless Linux image ([instrumented tests](https://apksim.dev/latest/instrumented-tests/), [Linux & Docker](https://apksim.dev/latest/linux-and-docker/)).
- **Automation, `adb` & AI agents** — line-based control channel, standard `adb` device support, an AVD in Android Studio's Device Manager whose Start and Stop run apksim (`apksim avd install`), and an MCP server (`apksim mcp`); a host app on the same Mac can take the screen as shared IOSurfaces, with no encode ([automation](https://apksim.dev/latest/automation/), [adb device](https://apksim.dev/latest/adb-device/), [MCP server](https://apksim.dev/latest/mcp/), [shared surfaces](https://apksim.dev/latest/shared-surfaces/)).
- **Browser previews & Beam** — `apksim serve` streams builds in a browser tab with VP9 on Linux, adaptive H.264, live audio, side-by-side compare, view-only sharing, network inspection and PR preview comments. Beam runs builds locally at 120 Hz on a visitor's Mac ([apksim serve](https://apksim.dev/latest/serve/), [Beam](https://apksim.dev/latest/beam/), [PR previews](https://apksim.dev/latest/pr-preview/)).
- **Network, snapshots & replay** — HAR [network record/replay and throttling](https://apksim.dev/latest/network/), deterministic [screenshot tests](https://apksim.dev/latest/screenshot-tests/), [flight recorder](https://apksim.dev/latest/flight-recorder/), [replay](https://apksim.dev/latest/replay/), [trace viewer](https://apksim.dev/latest/trace-viewer/), [crawler](https://apksim.dev/latest/crawl/), and scripted [BLE peripherals, Health Connect & multi-device scenes](https://apksim.dev/latest/agents-ble-scenes/).
- **Debugging & configuration** — JDWP breakpoints in app Kotlin/Java sources, logcat, layout bounds and frame profiling; the whole UI hierarchy as a tool reads it (`ui tree`: views and Compose layout nodes, composables' names and file:line, recomposition counts, hit test) ([debugging](https://apksim.dev/latest/debugging/), [UI inspection](https://apksim.dev/latest/ui-inspection/), [configuration reference](https://apksim.dev/latest/configuration-reference/)).

## How it works

Three kinds of code share one address space:

- **Android framework** — real AOSP Android 16 (API 36) with Skia, HWUI and SQLite, and Robolectric shadows standing in for system services.
- **App code** — a lazy DEX-to-JVM bytecode translator paired with HotSpot JIT and a pre-booted standby JVM for warm launches.
- **Native code & GPU** — direct arm64 ELF loading with a bionic-to-macOS shim, Metal for AGSL shaders and layer effects, and VideoToolbox for video decode.

[![apksim system design](docs/architecture.svg)](https://apksim.dev/latest/system-design/)

Read [system design](https://apksim.dev/latest/system-design/) and [how it was built](https://apksim.dev/latest/how-it-was-built/) for the architecture and engineering details.

## Limitations

apksim is a fast UI and logic simulator, not a replacement for a real device. Everything runs as API 36 with stand-in system services (no Play Services, simulated camera and sensors, no other installed apps), and native libraries must match the host ABI (arm64-v8a on macOS, generally 16 KB page-aligned). An app runs as one process: activities, services and receivers declared with `android:process` run in it too (a content provider declared in another process is not created), sharing its statics and its one copy of each native library (see [limitations](https://apksim.dev/latest/limitations/#one-process-per-app)). Apps delivered as splits run from a `.apks`, `.xapk` or `.apkm` archive or a folder of APKs (isolated splits and on-demand delivery are not simulated). See [limitations](https://apksim.dev/latest/limitations/) before relying on it for release verification.

## Building from source

Needs an Apple Silicon Mac and the Xcode command-line tools (`xcode-select --install`):

```bash
git clone https://github.com/aglose/apksim && cd apksim
scripts/setup.sh
./apksim app.apk
```

See [building and contributing](https://apksim.dev/latest/building-and-contributing/) and [AGENTS.md](AGENTS.md) for rebuild commands and rules, with per-subsystem architecture notes in [docs/internals](docs/internals).

## License

Apache License 2.0 — see [LICENSE](LICENSE), [NOTICE](NOTICE) and [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md). Provided as is, with no warranty. Not affiliated with Google or Apple.
