# CI platform recipe: Bitrise, Codemagic, Buildkite, Azure Pipelines & generic CI

Use this recipe with a framework guide ([Compose](compose.md), [Flutter](flutter.md), or
[React Native](react-native.md)) on any CI system that provides a Linux Docker host or an Apple Silicon
macOS runner.

## Portable shell templates (works on any CI)

### Linux with Docker (x86_64 or arm64)

```bash
set -euo pipefail
: "${APKSIM_VERSION:=0.105.0}"
image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
mkdir -p apks/results apks/timings

# 1. Preflight check
docker run --rm -v "$PWD/apks:/work" "$image" compat app.apk

# 2a. Android / Compose / KMP instrumented tests (single container, --init reaps child processes)
docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
  --entrypoint instrument.py "$image" \
  app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
  --test-timeout 600 --grant-permissions -- --timezone UTC

# 2b. Or Flutter / React Native smoke test + scripted journey
docker run --rm --init --network none -v "$PWD/apks:/work" "$image" \
  --headless --fresh --exit-after-first-frame \
  --shot results/first-frame.png --timeout 120 --anr-timeout 15 app.apk

docker run --rm --init --network none -v "$PWD:/work" \
  --entrypoint journey.py "$image" \
  tests/journeys/smoke.json --start launch --apk apks/app.apk \
  --xml apks/results/journey.xml --timeout 20 --start-timeout 120 \
  -- --permissions grant --timeout 180
```

### Apple Silicon macOS runner

```bash
set -euo pipefail
: "${APKSIM_VERSION:=0.105.0}"

# Install pinned release (safe to re-run; skips if already installed at this version)
if ! command -v apksim >/dev/null 2>&1 || [[ "$(apksim --version)" != "apksim $APKSIM_VERSION" ]]; then
  curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | APKSIM_VERSION="$APKSIM_VERSION" bash
fi
export PATH="$HOME/.local/bin:$PATH"

# Flutter / native GLES only (omit for pure Compose/Views apps without native EGL):
apksim gles status || apksim gles install --accept-licence

binary="${APKSIM_BIN_PATH:-$(command -v apksim)}"
scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"

mkdir -p apks/results apks/timings
apksim compat apks/app.apk

# Instrumented tests:
APKSIM_TIMINGS="$PWD/apks/timings" python3 "$scripts/instrument.py" \
  apks/app.apk apks/test.apk --workers auto --xml apks/results/junit.xml --bundles apks/results/bundles \
  --test-timeout 600 --grant-permissions -- --timezone UTC
```

- When multiple CI jobs run concurrently under the same macOS user account on a persistent machine, export
  `APKSIM_JOBS=auto` so every `instrument.py` run shares one CPU/memory budget.

---

## Bitrise (`bitrise.yml`)

Works on both **Linux** stacks (Docker) and **Apple Silicon (M-series)** stacks. Export test outputs into
`$BITRISE_DEPLOY_DIR` with `is_always_run: true` so failure bundles and JUnit XML are attached on failure.

```yaml
format_version: "13"
default_step_lib_source: https://github.com/bitrise-io/bitrise-steplib.git

app:
  envs:
    - APKSIM_VERSION: "0.105.0"

workflows:
  apksim-apple-silicon:
    steps:
      - git-clone@8: {}
      - script@1:
          title: Install apksim and ANGLE (for Flutter / native GLES)
          inputs:
            - content: |
                #!/usr/bin/env bash
                set -euo pipefail
                curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | APKSIM_VERSION="$APKSIM_VERSION" bash
                export PATH="$HOME/.local/bin:$PATH"
                apksim gles status || apksim gles install --accept-licence
      - script@1:
          title: Build and test with apksim
          inputs:
            - content: |
                #!/usr/bin/env bash
                set -euo pipefail
                export PATH="$HOME/.local/bin:$PATH"
                binary="$(command -v apksim)"
                scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
                ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
                mkdir -p apks/results
                cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
                cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
                apksim compat apks/app.apk
                APKSIM_TIMINGS="$PWD/apks/timings" python3 "$scripts/instrument.py" \
                  apks/app.apk apks/test.apk --workers auto \
                  --xml apks/results/junit.xml --bundles apks/results/bundles \
                  --test-timeout 600 --grant-permissions -- --timezone UTC
      - deploy-to-bitrise-io@2:
          is_always_run: true
          inputs:
            - deploy_path: apks/results
            - is_compress: "true"
```

---

## Codemagic (`codemagic.yaml`)

Codemagic's Apple Silicon (`mac_mini_m2`) and Linux (`linux_x2`) instances are a natural fit for Flutter
and React Native builds.

```yaml
workflows:
  flutter-apksim-mac:
    name: Flutter on apksim (Apple Silicon)
    instance_type: mac_mini_m2
    max_build_duration: 45
    environment:
      flutter: "3.50.4"
      vars:
        APKSIM_VERSION: "0.105.0"
    scripts:
      - name: Install apksim and ANGLE
        script: |
          set -euo pipefail
          curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | APKSIM_VERSION="$APKSIM_VERSION" bash
          export PATH="$HOME/.local/bin:$PATH"
          apksim gles status || apksim gles install --accept-licence
      - name: Build arm64 release APK
        script: |
          set -euo pipefail
          flutter pub get
          flutter build apk --release --no-pub --split-per-abi --target-platform android-arm64
          mkdir -p apks/results
          cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk apks/app.apk
      - name: Run compat, smoke test, and journey on apksim
        script: |
          set -euo pipefail
          export PATH="$HOME/.local/bin:$PATH"
          binary="$(command -v apksim)"
          scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
          apksim compat apks/app.apk
          apksim --headless --no-network --fresh --exit-after-first-frame \
            --shot apks/results/first-frame.png --timeout 120 --anr-timeout 15 apks/app.apk
          python3 "$scripts/journey.py" tests/journeys/smoke.json --start launch --apk apks/app.apk \
            --xml apks/results/journey.xml --timeout 20 -- --no-network --permissions grant
    artifacts:
      - apks/results/**
    test_report: apks/results/journey.xml
```

---

## Buildkite (`.buildkite/pipeline.yml`)

Buildkite's `BUILDKITE_PARALLEL_JOB` is **0-based** (`0..BUILDKITE_PARALLEL_JOB_COUNT - 1`), matching
`instrument.py --shard` directly.

```yaml
env:
  APKSIM_VERSION: "0.105.0"

steps:
  - label: ":gradle: Build APKs"
    key: build
    command: |
      ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
      mkdir -p apks
      cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
      cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
    artifact_paths:
      - "apks/*.apk"

  - label: ":android: Device tests on apksim"
    depends_on: build
    parallelism: 4
    command: |
      set -euo pipefail
      buildkite-agent artifact download "apks/*.apk" .
      mkdir -p apks/results
      image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
      docker run --rm -v "$PWD/apks:/work" "$image" compat app.apk
      docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=off \
        --entrypoint instrument.py "$image" \
        app.apk test.apk --workers auto \
        --shards "$BUILDKITE_PARALLEL_JOB_COUNT" --shard "$BUILDKITE_PARALLEL_JOB" \
        --shard-label "shard-$BUILDKITE_PARALLEL_JOB" \
        --xml "results/junit-$BUILDKITE_PARALLEL_JOB.xml" --bundles results/bundles \
        --test-timeout 600 --grant-permissions -- --timezone UTC
    artifact_paths:
      - "apks/results/**/*"
```

---

## Azure Pipelines (`azure-pipelines.yml`)

```yaml
trigger:
  - main

variables:
  APKSIM_VERSION: "0.105.0"

pool:
  vmImage: ubuntu-latest

steps:
  - task: JavaToolInstaller@0
    inputs:
      versionSpec: "17"
      jdkArchitectureOption: x64
      jdkSourceOption: PreInstalled

  - script: |
      set -euo pipefail
      ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
      mkdir -p apks/results apks/timings
      cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
      cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
    displayName: Build APKs

  - task: Cache@2
    inputs:
      key: 'apksim-timings | "$(Agent.OS)" | "$(APKSIM_VERSION)" | "$(Build.BuildId)"'
      restoreKeys: |
        apksim-timings | "$(Agent.OS)" | "$(APKSIM_VERSION)"
      path: apks/timings
    displayName: Restore apksim timings

  - script: |
      set -euo pipefail
      image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
      docker run --rm -v "$PWD/apks:/work" "$image" compat app.apk
      docker run --rm --init -v "$PWD/apks:/work" -e APKSIM_TIMINGS=/work/timings \
        --entrypoint instrument.py "$image" \
        app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
        --test-timeout 600 --grant-permissions -- --timezone UTC
    displayName: Run tests on apksim

  - task: PublishTestResults@2
    condition: always()
    inputs:
      testResultsFormat: JUnit
      testResultsFiles: apks/results/junit.xml

  - task: PublishBuildArtifacts@1
    condition: always()
    inputs:
      PathtoPublish: apks/results
      ArtifactName: apksim-results
```
