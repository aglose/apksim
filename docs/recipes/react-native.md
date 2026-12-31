# CI recipe: React Native & Expo apps

Use this recipe to onboard a React Native (bare workflow) or Expo (CNG / prebuild) Android app onto apksim
in CI for fast headless smoke tests, Maestro E2E flows, scripted journeys, golden screenshots, and Android
native-module instrumented tests.

Pair this guide with your CI platform recipe:
[GitHub Actions](github-actions.md) · [GitLab CI](gitlab-ci.md) · [CircleCI](circleci.md) ·
[Bitrise / Codemagic / Buildkite / Azure](other-ci.md).

## Current React Native support (read before adopting)

- **Hermes is the recommended JS engine** (the React Native default). JavaScriptCore (`libjsctooling`) has
  unimplemented native symbols in apksim; keep `hermesEnabled=true` in `android/gradle.properties`.
- **Self-contained JS bundle in CI:** CI runs should not depend on a Metro dev server. Build a release APK
  (`assembleRelease`, signed with a debug/CI key on PRs) or bundle JS into the debug APK by setting
  `react { debuggableVariants = [] }` in `android/app/build.gradle` so the APK boots standalone and offline.
- **Timers and animations:** apksim aligns React Native's `setTimeout` and `requestAnimationFrame` deadlines
  with Android frame time where `JavaTimerManager.createTimer` reads the clock. It finds that method by its class
  and method name, which a minified build usually keeps, but not always. The clock it calls (`SystemClock.nanoTime()`) may be
  inlined, or renamed by R8 full mode; apksim 0.109.0 and earlier miss a renamed one, and `setTimeout` callbacks
  then never run. If timers never fire in a minified build, keep both names (any React Native version's signature):
  ```proguard
  -keep class com.facebook.react.modules.core.JavaTimerManager {
      void createTimer(...);
  }
  -keep class com.facebook.react.common.SystemClock {
      static long nanoTime();
  }
  ```
- **`react-native-webview`:** works on Apple Silicon Macs (WKWebView) and in the Linux image (WebKitGTK); stays
  blank only in `apksim beam` or images built with `--build-arg ENABLE_WEBVIEW=0`.
- **Native modules & ABI matching:** React Native bundles native `.so` libraries (`libreactnative.so`,
  `libhermes.so`, `libfbjni.so`, Reanimated, Gesture Handler, Screens, etc.). Ensure the APK contains
  `x86_64` for x86_64 Linux runners or `arm64-v8a` for arm64 Linux and Apple Silicon Mac runners.

## Agent onboarding checklist

1. Inspect `package.json`, `app.json` / `app.config.*` (if Expo), `android/gradle.properties`
   (`hermesEnabled`, `reactNativeArchitectures`), `android/app/build.gradle`, and existing CI/E2E configs
   (Maestro `.maestro/`, Detox, or `android/app/src/androidTest/`).
2. Pin a published apksim release (`APKSIM_VERSION`, `>= 0.105.0`, no leading `v`).
3. Build a standalone APK with the JS bundle embedded and the runner's CPU ABI included (`x86_64` on x86_64
   Linux; `arm64-v8a` on arm64 Linux and Apple Silicon Macs).
4. Run `apksim compat` on the APK to verify ABI coverage, 16 KB page alignment (on macOS), and third-party
   native library imports before running tests.
5. Wire the right test layer:
   - Start with a first-frame smoke test (`--headless --exit-after-first-frame --shot ... --timeout 120 --anr-timeout 10`).
   - Run E2E flows with `apksim maestro` (best fit for React Native / Expo `testID` and `accessibilityLabel`)
     or `journey.py` (built into apksim, zero extra dependencies, JUnit XML).
   - Run golden screenshot matrices with `snapshot.py` in Linux Docker.
   - Run native-module / TurboModule `androidTest` suites with `instrument.py --workers auto`.

## 1. Build a standalone APK for CI

### Bare React Native

```bash
npm ci   # or yarn install --frozen-lockfile / pnpm install --frozen-lockfile

# Set reactNativeArchitectures to match your runner (x86_64 for Linux x86_64, arm64-v8a for Mac / Linux arm64)
cd android
./gradlew :app:assembleRelease -PreactNativeArchitectures=x86_64
cd ..

mkdir -p apks/results
cp android/app/build/outputs/apk/release/app-release.apk apks/app.apk
```

If you prefer a debug build without Metro, set `react { debuggableVariants = [] }` in
`android/app/build.gradle` (so the React Gradle Plugin bundles JS into `debug` instead of expecting Metro)
and run:

```bash
cd android
./gradlew :app:assembleDebug -PreactNativeArchitectures=x86_64
cd ..
cp android/app/build/outputs/apk/debug/app-debug.apk apks/app.apk
```

### Expo (CNG / prebuild)

```bash
npm ci
CI=1 npx expo prebuild --platform android

cd android
./gradlew :app:assembleRelease -PreactNativeArchitectures=x86_64
cd ..

mkdir -p apks/results
cp android/app/build/outputs/apk/release/app-release.apk apks/app.apk
```

- On PRs where release signing secrets are unavailable, point `release` (or a dedicated `ciRelease` buildType)
  at `signingConfigs.debug` so the release APK builds cleanly without keystore secrets.

## 2. Preflight compatibility check

```bash
# Linux Docker
docker run --rm -v "$PWD/apks:/work" "ghcr.io/aglose/apksim:$APKSIM_VERSION" compat app.apk

# Apple Silicon Mac
apksim compat apks/app.apk
```

Common findings for React Native apps:
- **Missing ABI:** update `-PreactNativeArchitectures=x86_64` (x86_64 Linux) or `arm64-v8a` (arm64 Linux / Mac).
- **4 KB page alignment on macOS:** upgrade to NDK r27+ / React Native 0.77+, or test with
  `--move-shared-data` (experimental) or `--skip-library NAME` for an optional native library.
- **Google Play Services / Firebase:** mock or guard Play Services calls in CI builds.

## 3. Smoke test: first frame, screenshot, and ANR guard

```bash
# Linux Docker (offline hermetic smoke test)
docker run --rm --init --network none -v "$PWD/apks:/work" \
  "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  --headless --fresh --exit-after-first-frame \
  --shot results/first-frame.png \
  --timeout 120 --anr-timeout 15 \
  app.apk

# Apple Silicon Mac
apksim --headless --no-network --fresh --exit-after-first-frame \
  --shot apks/results/first-frame.png \
  --timeout 120 --anr-timeout 15 \
  apks/app.apk
```

## 4. End-to-end UI tests

### Option A — Maestro (`apksim maestro`, recommended for React Native & Expo)

React Native's `testID` (exported as `resource-id`) and `accessibilityLabel` (exported as `content-desc`)
work directly in Maestro flows. `apksim maestro` runs headless with isolated app data and supports
`stopApp`, `launchApp`, `openLink`, and `clearState`.

Example `.maestro/flows/smoke.yaml`:

```yaml
appId: com.example.myapp
---
- launchApp:
    clearState: true
- assertVisible: "Home"
- tapOn:
    id: "settings-tab"
- assertVisible: "Settings"
```

Run on **Apple Silicon Mac** (requires `adb`, `grpcio` in Python, and Maestro CLI 2.2.0):

```bash
apksim maestro apks/app.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
```

Run on **Linux Docker** (build the thin derived image once from `ghcr.io/aglose/apksim:$APKSIM_VERSION` with
`adb`, `python3-grpcio`, and Maestro CLI 2.2.0 — see [github-actions.md](github-actions.md#4-maestro-in-ci)):

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  apksim-maestro maestro apks/app.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
```

- Run one `apksim maestro` invocation per container/host at a time (Maestro uses the default local `adb`
  server on port 5037 and `apksim maestro` runs in an isolated temporary state folder).
- **Parallelizing multiple Maestro flows:** fan out explicit top-level flow files across parallel containers
  (or CI matrix shards) so `config.yaml` and subflows are not run standalone:
  ```bash
  mkdir -p apks/results
  printf '%s\n' .maestro/flows/smoke.yaml .maestro/flows/checkout.yaml | xargs -I{} -P 3 bash -c '
    flow="$1"; name="$(basename "$flow" .yaml)"
    docker run --rm --init --network none -v "$PWD:/work" \
      apksim-maestro maestro apks/app.apk "$flow" \
      --format junit --output "apks/results/maestro-$name.xml"
  ' _ {}
  ```

### Option B — `journey.py` (Linux Docker image, zero extra installs, JUnit XML)

If you want E2E tests in Linux Docker without installing Maestro or `adb`, write a JSON journey using `text`,
`desc` (`accessibilityLabel`), or `id` (`testID`) (`journey.py` ships in the Linux image and source checkouts;
on Mac releases use `apksim maestro` or `drive.py`):

```json
{
  "format": "apksim-journey/1",
  "title": "Open settings and type into a text input",
  "steps": [
    {"n": 1, "do": "tap", "target": {"text": "Settings"}, "expect": ["Language"]},
    {"n": 2, "do": "tap", "target": {"desc": "Search"}},
    {"n": 3, "do": "type", "text": "apksim", "expect": ["apksim"]}
  ]
}
```

```bash
# Single journey (Linux Docker)
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint journey.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  e2e/smoke.json --start launch --apk apks/app.apk \
  --xml apks/results/journey.xml --timeout 15 \
  -- --max-fps 30 --anim-scale 0 --audio off --permissions grant --timeout 180

# Multiple journeys in parallel inside one container (pre-translated once)
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint bash "ghcr.io/aglose/apksim:$APKSIM_VERSION" -lc '
    set -euo pipefail
    apksim --prepare apks/app.apk
    find e2e -name "*.json" | sort | xargs -I{} -P 4 bash -c '\''
      flow="$1"; name="$(basename "$flow" .json)"
      journey.py "$flow" --start launch --apk apks/app.apk \
        --xml "apks/results/journey-$name.xml" --timeout 15 \
        -- --max-fps 30 --anim-scale 0 --audio off --permissions grant --timeout 180
    '\'' _ {}
  '
```

### Option C — Golden screenshots (`snapshot.py`)

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint snapshot.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  snapshots/spec.json --apk apks/app.apk --out apks/results/snapshots
```

### Option D — Android native-module instrumented tests (`instrument.py`)

If your React Native project has AndroidX `androidTest` suites for custom native modules, TurboModules,
Fabric components, or Espresso/UiAutomator tests:

```bash
cd android
./gradlew :app:assembleDebug :app:assembleDebugAndroidTest -PreactNativeArchitectures=x86_64
cd ..
cp android/app/build/outputs/apk/debug/app-debug.apk apks/app-debug.apk
cp android/app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/app-androidTest.apk

docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "ghcr.io/aglose/apksim:$APKSIM_VERSION" \
  app-debug.apk app-androidTest.apk --workers auto \
  --xml results/junit.xml --bundles results/bundles --grant-permissions
```

## Platform example: GitHub Actions (React Native + Maestro on Linux)

```yaml
name: React Native CI on apksim
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

env:
  APKSIM_VERSION: '0.112.0'

jobs:
  e2e-linux:
    runs-on: ubuntu-24.04
    timeout-minutes: 45
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: '22'
          cache: npm
      - uses: actions/setup-java@v4
        with:
          distribution: temurin
          java-version: '17'
          cache: gradle
      - name: Install JS dependencies and build x86_64 APK
        run: |
          npm ci
          cd android
          ./gradlew :app:assembleRelease -PreactNativeArchitectures=x86_64
          cd ..
          mkdir -p apks/results
          cp android/app/build/outputs/apk/release/app-release.apk apks/app.apk
      - name: Compat check and first-frame smoke test
        run: |
          image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
          docker run --rm -v "$PWD/apks:/work" "$image" compat app.apk
          docker run --rm --init --network none -v "$PWD/apks:/work" "$image" \
            --headless --fresh --exit-after-first-frame \
            --shot results/first-frame.png --timeout 120 --anr-timeout 15 app.apk
      - name: Build Maestro layer and run flows
        run: |
          cat > Dockerfile.maestro <<EOF
          FROM ghcr.io/aglose/apksim:${APKSIM_VERSION}
          RUN apt-get update && apt-get install -y --no-install-recommends adb python3-grpcio curl unzip \\
           && rm -rf /var/lib/apt/lists/* \\
           && curl -fsSL https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.2.0/maestro.zip -o /tmp/maestro.zip \\
           && unzip -q /tmp/maestro.zip -d /opt && rm /tmp/maestro.zip
          ENV PATH="/opt/maestro/bin:\${PATH}" MAESTRO_CLI_NO_ANALYTICS=1
          EOF
          docker build -t apksim-maestro -f Dockerfile.maestro .
          docker run --rm --init --network none -v "$PWD:/work" \
            apksim-maestro maestro apks/app.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: rn-apksim-results
          path: apks/results/
          retention-days: 7
```

For Apple Silicon Macs (including `react-native-webview` tests), GitLab CI, CircleCI, Bitrise, Codemagic,
and Buildkite, see the platform recipes in [docs/recipes/README.md](README.md#by-ci-platform).
