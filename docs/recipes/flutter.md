# CI recipe: Flutter apps

Use this recipe to onboard a Flutter Android app onto apksim in CI for fast headless smoke checks,
scripted UI journeys, Maestro E2E flows, golden screenshot tests, and native plugin `androidTest` suites.

Pair this guide with your CI platform recipe:
[GitHub Actions](github-actions.md) · [GitLab CI](gitlab-ci.md) · [CircleCI](circleci.md) ·
[Bitrise / Codemagic / Buildkite / Azure](other-ci.md).

## Current Flutter support (read before adopting)

- **Release builds (AOT)** are the recommended CI target: `libapp.so` and `libflutter.so` run directly on
  Apple Silicon Macs (ANGLE on Metal) and in the Linux Docker image (Mesa CPU OpenGL ES), with touches,
  scrolling, typed text, platform textures, embedded Android views, and semantics (`nodes` / `tap-text` / `ui`).
- **Debug builds** work interactively with `flutter run` / `flutter attach` and hot reload on Apple Silicon
  Macs; prefer **release** builds in headless CI (faster startup, no Dart JIT, self-contained AOT snapshot).
- **OpenGL ES requirement on macOS:** apksim does not bundle ANGLE. On Apple Silicon CI runners without the
  Android SDK emulator installed, run `apksim gles install --accept-licence` once after reviewing ANGLE's
  and Google's Android SDK licences. The Linux Docker image includes Mesa out of the box (no `gles install`
  step on Linux).
- **Linux vs. macOS rendering:** Mesa draws on the CPU in the Linux image, so the first frames of a new screen
  can take several tenths of a second and curves can look slightly jagged compared to Metal/ANGLE. Keep
  frame-pacing checks on Apple Silicon Macs; run functional smoke, journey, and Maestro tests on either.
- **Accessibility bridge cost:** calling `nodes`, `tap-text`, or `ui` activates Flutter's `AccessibilityBridge`,
  which then builds the semantics tree on every frame for the rest of that launch. That is normal for UI tests.

## Agent onboarding checklist

1. Inspect `pubspec.yaml`, `android/app/build.gradle(.kts)`, and existing CI configs to find the Flutter SDK
   version, flavors, signing config, and existing E2E tests (Maestro flows, Patrol/`androidTest`, or Flutter
   integration tests).
2. Pin a published apksim release (`APKSIM_VERSION`, `>= 0.105.0`, no leading `v`).
3. Build a split-per-ABI **release** APK matching the CI runner CPU (`android-x64` for x86_64 Linux,
   `android-arm64` for arm64 Linux and Apple Silicon Mac).
4. Run `apksim compat` on the built APK to confirm ABI match and check for unsupported plugins (for example
   Play Services).
5. On Apple Silicon Macs without the Android emulator SDK, install ANGLE (`apksim gles install --accept-licence`).
6. Wire the right test layer:
   - Always start with a fast first-frame smoke test (`--headless --exit-after-first-frame --shot ... --timeout 120 --anr-timeout 10`).
   - Add `journey.py` (built into apksim, zero extra dependencies, JUnit XML) or `apksim maestro` for E2E UI flows.
   - Add `snapshot.py` for visual regression goldens (recorded and checked in the same Linux image).
   - If the project has native Android plugin `androidTest` APKs, run them with `instrument.py`. Patrol tests need `--engine art` (Option D).

## 1. Build the right Flutter APK for your runner

Build release APKs split by ABI so the APK matches the runner's CPU architecture without carrying unused ABIs:

```bash
flutter pub get

# Match the runner CPU:
#   x86_64 Linux runner  -> --target-platform android-x64   -> app-x86_64-release.apk
#   arm64 Linux / Mac    -> --target-platform android-arm64 -> app-arm64-v8a-release.apk
# Or build both once and pass each to its runner:
flutter build apk --release --no-pub --split-per-abi --target-platform android-arm64,android-x64

mkdir -p apks
cp build/app/outputs/flutter-apk/app-x86_64-release.apk apks/app-x86_64.apk
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk apks/app-arm64.apk
```

- If your release build uses custom signing secrets not present on PRs, configure a debug-signed `release` (or
  `ciRelease`) buildType in `android/app/build.gradle(.kts)` so PR builds can produce an AOT APK without
  production keystore secrets.
- Always add `Semantics` labels or `Tooltip` / `Key` text to interactive widgets you intend to tap by label in
  `journey.py` or Maestro.

## 2. Preflight check & macOS ANGLE setup

### Linux Docker (Mesa is built in)

```bash
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
docker run --rm -v "$PWD/apks:/work" "$image" compat app-x86_64.apk
```

### Apple Silicon Mac

```bash
# Install apksim (skip if already installed on a self-hosted Mac)
curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | APKSIM_VERSION="$APKSIM_VERSION" bash
export PATH="$HOME/.local/bin:$PATH"

# Check for ANGLE (from Android SDK emulator or ~/.apksim-versions/gles); install if missing
apksim gles status || apksim gles install --accept-licence

# Preflight check
apksim compat apks/app-arm64.apk
```

## 3. Smoke test: first frame, screenshot, and ANR guard

Verify that the Flutter engine boots, renders a first frame, does not crash, and does not hang the main thread:

```bash
# Linux Docker (x86_64 runner; use app-arm64.apk on arm64 runners)
mkdir -p apks/results
docker run --rm --init --network none -v "$PWD/apks:/work" \
  "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  --headless --fresh --exit-after-first-frame \
  --shot results/first-frame.png \
  --timeout 120 --anr-timeout 15 \
  app-x86_64.apk

# Apple Silicon Mac
apksim --headless --no-network --fresh --exit-after-first-frame \
  --shot apks/results/first-frame.png \
  --timeout 120 --anr-timeout 15 \
  apks/app-arm64.apk
```

- Exit `0` confirms the first frame rendered; `10` is a Java/Kotlin crash, `11` is an ANR, `124` is a timeout,
  and `134` is a native/Dart abort.
- Use `--anr-timeout 15` (or higher on slow x86_64 VMs) if initial shader compilation on Mesa takes a few seconds.
- Remove `--network none` / `--no-network` if the first screen talks to a local fixture server. Note that
  Dart's `dart:io` HTTP client uses native sockets in `libflutter.so`, which are not intercepted by apksim's
  Java-level `--network record`/`replay` or `--network-host`; point your Flutter build at a local fixture URL
  with `--dart-define` (and pass `--network-trust cert.pem` if using a custom TLS CA).

## 4. End-to-end UI tests

### Option A — `journey.py` (built in, zero extra installs, JUnit XML)

Create a JSON journey (for example `tests/journeys/smoke.json`) matching Flutter's `Semantics` labels (`desc`)
or visible text (`text`):

```json
{
  "format": "apksim-journey/1",
  "title": "Navigate tabs and verify offline state",
  "steps": [
    {
      "n": 1,
      "do": "tap",
      "target": {"desc": "Settings"},
      "expect": [{"desc": "Appearance"}]
    }
  ]
}
```

Run it headless in the Linux Docker image (`journey.py` ships in the Linux image and source checkouts, not
in the macOS release; on Apple Silicon Mac releases use `apksim maestro` or `drive.py`). `journey.py --start launch`
automatically sets `--headless --fresh --no-autofill --data-slots journey --control auto`:

```bash
# Linux Docker
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint journey.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  tests/journeys/smoke.json --start launch --apk apks/app-x86_64.apk \
  --xml apks/results/journey.xml --timeout 20 \
  -- --permissions grant --timeout 180
```

`journey.py` writes JUnit XML at `--xml` plus the full app log at `<xml>.app.log`.

**Maximum throughput for multiple journeys:** pre-translate the APK once with `apksim --prepare` and run
journeys in parallel inside one container (each `journey.py` gets its own `--data-slots journey` slot and
ephemeral control port). Pass `--max-fps 30 --anim-scale 0 --audio off` after `--` to cut Mesa CPU usage
when flows do not assert animation timing or audio:

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint bash "ghcr.io/aglose/apksim:$APKSIM_VERSION" -lc '
    set -euo pipefail
    apksim --prepare apks/app-x86_64.apk
    find tests/journeys -name "*.json" | sort | xargs -I{} -P 4 bash -c '\''
      flow="$1"; name="$(basename "$flow" .json)"
      journey.py "$flow" --start launch --apk apks/app-x86_64.apk \
        --xml "apks/results/journey-$name.xml" --timeout 20 \
        -- --max-fps 30 --anim-scale 0 --audio off --permissions grant --timeout 180
    '\'' _ {}
  '
```

### Option B — Maestro (`apksim maestro`)

Maestro drives Flutter widgets via semantics labels (`tapOn: "Send"`, `assertVisible: "Selection"`).

- **On Apple Silicon Mac:** install Maestro 2.2.0, `adb`, and `grpcio` in a venv, then run:
  ```bash
  apksim maestro apks/app-arm64.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
  ```
- **On Linux Docker:** build a thin derived image adding `adb`, `python3-grpcio`, and Maestro CLI 2.2.0 on top
  of `ghcr.io/aglose/apksim:$APKSIM_VERSION` (see [github-actions.md](github-actions.md#4-maestro-in-ci)), then run:
  ```bash
  docker run --rm --init --network none -v "$PWD:/work" \
    apksim-maestro maestro apks/app-x86_64.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
  ```
- **Parallelizing multiple Maestro flows:** Maestro binds local `adb` port 5037 and `apksim maestro` runs each
  invocation in an isolated temporary state folder, so run one `apksim maestro` per container. To scale across
  cores on one runner (or across CI matrix jobs), run separate `apksim-maestro` containers and list the
  top-level flow files explicitly (excluding `config.yaml` and subflows):
  ```bash
  mkdir -p apks/results
  printf '%s\n' .maestro/flows/login.yaml .maestro/flows/settings.yaml | xargs -I{} -P 3 bash -c '
    flow="$1"; name="$(basename "$flow" .yaml)"
    docker run --rm --init --network none -v "$PWD:/work" \
      apksim-maestro maestro apks/app-x86_64.apk "$flow" \
      --format junit --output "apks/results/maestro-$name.xml"
  ' _ {}
  ```

### Option C — Golden screenshots (`snapshot.py`)

Capture Flutter routes across phones, tablets, dark mode, locales, and font scales. Use deep links (`open`)
or `steps` (`tap-text`, `drag`), and set a small pixel tolerance on Linux Mesa if anti-aliased curves shift
by a pixel between runner CPUs:

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint snapshot.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  snapshots/spec.json --apk apks/app-x86_64.apk --out apks/results/snapshots
```

Always record (`--update`) and verify goldens in the **same Linux image and architecture**.

### Option D — native Android plugin tests (`instrument.py`)

If your Flutter app builds an AndroidX `androidTest` APK (for example custom Kotlin/Java
MethodChannel plugin tests), run it with `instrument.py` exactly like a native Android suite (see
[compose.md](compose.md#3-run-instrumented-tests-instrumentpy)):

```bash
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app-x86_64.apk app-androidTest.apk --workers auto --xml results/junit.xml --bundles results/bundles
```

**Patrol tests do not run on the default engine.** Patrol's `@Parameters` method starts the app and waits until the Dart
side answers with its list of tests. The default engine lists the tests before any app runs, so each such class fails
with a message that says so. The experimental [ART engine](../art.md) starts the app for the list, and again for each test:

```bash
apksim instrument --engine art --xml results.xml apks/app-arm64.apk apks/app-androidTest.apk -- --headless
```

- **Use the `arm64-v8a` APK on every machine.** ART loads only ARM64 libraries, so Flutter does not start from `app-x86_64.apk`.
  On an x86_64 machine it interprets their code, which is slow.
- **The Docker image does not have this engine.** The Apple Silicon package does. On Linux, build it in a source checkout
  with `scripts/build-art.sh` (JDK 22 or newer, for SQLite) and run `./apksim` there.

Leave `--no-network` out: it also refuses the app's own servers on localhost. Run one process at a time (no `--shards`, no
`-j` or `--workers` above 1), as the apps of a machine share its ports and Patrol's are fixed. This was checked with a small app that lists
its tests over a socket in the same way, not with Patrol itself. Where it does not work for you, drive such flows with
`journey.py` or Maestro (Options A and B), or keep the Patrol job on an emulator.

## 5. Flutter caveats to check before migrating

- **`webview_flutter` / `flutter_inappwebview`:** WebView renders on Apple Silicon Macs (WKWebView) and in the
  Linux image (WebKitGTK); it stays blank only in `apksim beam` or images built with `--build-arg ENABLE_WEBVIEW=0`.
- **Google Play Services / Firebase plugins:** Play Services is not installed. Guard or mock Firebase/GMS
  initialization in CI builds, or point your Flutter app's API base URL at a local fixture server via `--dart-define`.
- **Deep links & initial routes:** `open scheme://host/path` in `snapshot.py` or `drive.py` delivers an
  `ACTION_VIEW` intent to `FlutterActivity`, which GoRouter / Flutter routing handles directly.

## Platform example: GitHub Actions (Linux x86_64 + Mac ANGLE)

```yaml
name: Flutter CI on apksim
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

env:
  APKSIM_VERSION: '0.112.0'
  FLUTTER_VERSION: '3.50.4'

jobs:
  build-and-test-linux:
    runs-on: ubuntu-24.04
    timeout-minutes: 45
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
          cache: gradle
      - uses: subosito/flutter-action@v2
        with:
          flutter-version: ${{ env.FLUTTER_VERSION }}
          cache: true
      - name: Build x86_64 release APK
        run: |
          flutter pub get
          flutter build apk --release --no-pub --split-per-abi --target-platform android-x64
          mkdir -p apks/results
          cp build/app/outputs/flutter-apk/app-x86_64-release.apk apks/app.apk
      - name: Compat, smoke test, and journey on apksim
        run: |
          image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
          docker run --rm -v "$PWD/apks:/work" "$image" compat app.apk
          docker run --rm --init --network none -v "$PWD/apks:/work" "$image" \
            --headless --fresh --exit-after-first-frame \
            --shot results/first-frame.png --timeout 120 --anr-timeout 15 app.apk
          docker run --rm --init --network none -v "$PWD:/work" \
            --entrypoint journey.py "$image" \
            tests/journeys/smoke.json --start launch --apk apks/app.apk \
            --xml apks/results/journey.xml --timeout 20 \
            -- --permissions grant --timeout 180
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: flutter-apksim-results
          path: apks/results/
          retention-days: 7
```

For Apple Silicon macOS runners, GitLab CI, CircleCI, Codemagic, and Bitrise, see
[github-actions.md](github-actions.md), [gitlab-ci.md](gitlab-ci.md), [circleci.md](circleci.md), and
[other-ci.md](other-ci.md).
