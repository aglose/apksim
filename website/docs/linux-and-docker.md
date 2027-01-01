---
description: "Run an app APK and its androidTest APK in a Docker container on a plain Linux CI runner: no emulator, no /dev/kvm, no privileged container, JUnit XML out."
title: "Run Android UI tests in Docker without KVM"
---

# Run Android UI tests in Docker without KVM

apksim's Linux image, `ghcr.io/aglose/apksim:VERSION`, runs an app APK and its androidTest APK (Espresso, Compose UI,
UiAutomator) headless in an ordinary container. There is no emulator and no virtual machine in it: the app and its
tests run as one process on the Android 17 (API 37) framework, so the container needs no `/dev/kvm` and no
`--privileged`. It runs on x86_64 and arm64 CI runners, GitHub's `ubuntu-24.04` and `ubuntu-24.04-arm` among them.

In a large app's own CI (2026-11-04, apksim 0.5.0), all 4,111 of its device tests passed in the image on a GitHub
`ubuntu-24.04` runner, one container per suite, in 350 s of test time, and agreed with the API 34 emulators of the
same run on every test ([docs/ci-testbed.md](https://github.com/aglose/apksim/blob/main/docs/ci-testbed.md)). The
times given elsewhere on this site, 4.7 min on a Mac and 8.3 min in a container, are from an earlier local pass over
the same suites, when they held 4,107 tests.

## 1. Build the two APKs

The image takes the same two APKs `connectedAndroidTest` would install on a device. Build them with Gradle and put
them in one folder:

```bash
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
mkdir -p out
cp app/build/outputs/apk/debug/*.apk app/build/outputs/apk/androidTest/debug/*.apk out/
```

A library module's device-test APK (KMP `androidDeviceTest`) instruments itself: pass it as both APKs.

## 2. Run the tests in a container

```bash
docker run --rm -v "$PWD/out:/work" --entrypoint instrument.py ghcr.io/aglose/apksim:0.112.0 \
  app-debug.apk app-debug-androidTest.apk --shards 4 --xml junit.xml --bundles bundles
```

- `-v "$PWD/out:/work"` mounts the folder with the APKs at the image's working folder. The APKs are named relative
  to it, and the results land in it: `out/junit.xml` and `out/bundles`.
- `--entrypoint instrument.py` runs the suite runner, which is on the image's `PATH`. It takes the app APK first,
  then the test APK. The image's own entry point is `apksim`.
- `--shards 4` splits the suite over four processes at once and writes one JUnit XML ([Parallel runs](parallel.md)).
- `--bundles bundles` keeps a folder per failing test, with a screenshot, the accessibility tree, logcat and thread
  dumps ([Failure bundles](instrumented-tests.md#failure-bundles)). Use a fresh directory per job. The runner exits
  2 if it cannot [verify an existing output directory](ci-bundles.md#reusing-output-directories).
- The command has no `--privileged`, `--device` or `--cap-add`. apksim's own CI runs its test suites in the image
  with the same plain `docker run --rm -v`, on `ubuntu-latest` and `ubuntu-24.04-arm`.

`instrument.py` exits 1 when a test fails. `-e class|notClass|package|notPackage|annotation|notAnnotation` filter the suite, and apksim's own
options go after `--` (for example `-- --device tablet`), as on the Mac:
[Instrumented tests](instrumented-tests.md) covers the runner, isolation and timeouts.

## GitHub Actions

For a complete job with timing history and a worker benchmark, see the [CI quick start](ci-quickstart.md).

Two steps for a job on `ubuntu-24.04`, after the Gradle build of the APKs:

```yaml
      - name: Device tests on apksim
        run: |
          mkdir -p out && cp app/build/outputs/apk/debug/*.apk app/build/outputs/apk/androidTest/debug/*.apk out/
          docker run --rm -v "$PWD/out:/work" --entrypoint instrument.py ghcr.io/aglose/apksim:0.112.0 \
            app-debug.apk app-debug-androidTest.apk --shards 4 --xml junit.xml --bundles bundles
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: apksim-tests
          path: |
            out/junit.xml
            out/bundles
```

Pin a version in CI, as here: a new release can change how apps are translated. `:latest` follows the newest
release. On a 4-CPU runner with several suites, run a few containers at once rather than one after another:
[Parallel runs](parallel.md) has the measurements.

## CPU architecture

Each release publishes the image for x86_64 and arm64 under the one tag, and Docker pulls the host's. Each runs
natively on its own CPU.

- An APK with native code needs libraries for the host's CPU: `lib/x86_64` on an x86_64 runner, `lib/arm64-v8a` on
  an arm64 one. Most APKs ship both. 4 KB-aligned libraries load in the image.
- On an Apple Silicon Mac or an arm64 runner the arm64 image runs without emulation, so it is the faster choice
  there.

## What the image holds

The image is about 680 MB (about 565 MB with `--build-arg ENABLE_WEBVIEW=0`) and holds:

- the launcher and a trained startup cache;
- Mesa, for GLES: offscreen in test runs, and for apps that draw with it themselves, such as Flutter's;
- WebKitGTK 4.1 and Xvfb, for `android.webkit.WebView` rendering (loaded only when an app opens a non-blank WebView page);
- `instrument.py`, `coverage.py`, `flake-hunt.py`, `snapshot.py`, `crawl.py`, `journey.py` and `drive.py` on the `PATH`.

Another repository's CI needs nothing of apksim but the image. `apksim use`, `gles`, `finder`, `avd`, `emulator`, `os`,
`beam install` and `beam uninstall` are Mac only and refuse in it.

## Cache, network and warm launches

- **Cache.** Without a cache volume every `docker run` translates the app's classes again. Keep the cache between
  runs with a volume at `/opt/apksim/work/cache`. It must be writable: share a pre-warmed one read-only by mounting
  only `/opt/apksim/work/cache/classes:ro`.
- **Network.** There is no sandbox inside the container, so use `docker run --network none` to keep an app off the
  network.
- **Warm launches.** `apksim serve` in the image keeps a warm-launch standby for its next session
  (`--warm-standby 0` turns it off). Other launches there are cold unless `APKSIM_STANDBY=1`.

## What differs from the Mac

On Linux there is no window, Metal or VideoToolbox: rendering and shaders run on the CPU.

| | Mac | Linux image |
|---|---|---|
| Window | Cocoa window | Headless only |
| WebView | WKWebView | WebKitGTK 4.1 on a private Xvfb (lazy-loaded; omit with `--build-arg ENABLE_WEBVIEW=0`). No H.264 `<video>` inside WebView in the published image |
| AGSL shaders | Metal | CPU (correct, slower) |
| Offscreen GLES in test runs | ANGLE on Metal | Mesa, in software |
| Native code's own GLES (Flutter apps, games) | ANGLE on Metal, which `apksim gles install` fetches | Mesa, in software, in the image already. Curves have jagged edges |
| MediaCodec video | VideoToolbox: H.264, HEVC | libavcodec: H.264. The published image has no HEVC or VP9 decoder; an image you build can add them |
| WebRTC's H.264 (`org.webrtc`) | VideoToolbox | libavcodec |
| MediaCodec audio | AudioToolbox: AAC, MP3, Opus; apksim's own: FLAC | libavcodec: AAC and MP3; libopus: Opus; apksim's own: FLAC |
| MediaCodec encoders | AAC-LC (AudioToolbox), H.264 (VideoToolbox) | AAC-LC (libavcodec), H.264 baseline (OpenH264) |
| Sound | Played | Nothing is played aloud, but an app's sound reaches an `apksim serve` tab (as Opus, encoded with libopus, where the browser decodes it) |
| App native code | `lib/arm64-v8a` | The host's: `lib/x86_64` or `lib/arm64-v8a` |
| Sandbox | `sandbox-exec` | The container |
| Warm launches | On by default | `apksim serve` only, unless `APKSIM_STANDBY=1` |

The full table is in [the Linux image reference](linux-docker.md#what-differs-from-the-mac).

## When you still need an emulator

Tests run the Robolectric way on API 37, on a simulated clock, not on a device. Keep an emulator, or a real device,
for:

- anything that measures a real device, such as startup time;
- behaviour of an older Android version: apksim runs one, Android 17 (API 37);
- code that needs Google Play Services, which is not present;
- tests that wait on another process of the app: one app runs in one process here.

[Limitations](limitations.md) lists what is real and what is simulated.

## Build and configure the image

On a host without Docker, [unpack the tarball](linux-docker.md#without-docker) that each release from 0.109.0 on has for x64 and arm64.

[The Linux image reference](linux-docker.md) covers building the image yourself, running it on a Mac, the control
channel, the cache volume's rules, video and audio decoders, warm launches, memory, measurements, and
[running Maestro in Docker](linux-docker.md#maestro-in-docker) (the image has the runner; an image of your own adds
grpcio, `adb` and the Maestro CLI).
