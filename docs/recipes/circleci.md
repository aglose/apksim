# CI platform recipe: CircleCI

Use this recipe with a framework guide ([Compose](compose.md), [Flutter](flutter.md), or
[React Native](react-native.md)) to run apksim on CircleCI's Docker executor (x86_64 or arm64) or
Apple Silicon `macos` executor.

## Important CircleCI Docker detail

`ghcr.io/aglose/apksim:$APKSIM_VERSION` defines `ENTRYPOINT ["apksim"]`. CircleCI ignores or overrides an
image's entrypoint depending on configuration — set `entrypoint: /bin/sh` (or `["/bin/sh", "-c"]` via your
executor config; CircleCI's Docker image `entrypoint` field takes a list) so job steps execute in a shell with
`apksim`, `instrument.py`, `throughput.py`, `journey.py`, and `snapshot.py` already on `PATH`.

## 1. Compose / Android instrumented tests (Docker executor + `parallelism`)

CircleCI's `CIRCLE_NODE_INDEX` is **0-based** (`0..CIRCLE_NODE_TOTAL - 1`), which matches `instrument.py --shard`
directly.

```yaml
version: 2.1

parameters:
  apksim_version:
    type: string
    default: "0.105.0"

jobs:
  build-apks:
    docker:
      - image: cimg/android:2025.01
    resource_class: large
    steps:
      - checkout
      - run:
          name: Build app and androidTest APKs
          command: |
            ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
            mkdir -p apks
            cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
            cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
      - persist_to_workspace:
          root: .
          paths:
            - apks

  apksim-tests:
    docker:
      - image: ghcr.io/aglose/apksim:<< pipeline.parameters.apksim_version >>
        entrypoint: ["/bin/sh"]
    resource_class: medium+
    steps:
      - attach_workspace:
          at: .
      - restore_cache:
          keys:
            - apksim-timings-<< pipeline.parameters.apksim_version >>-
      - run:
          name: Preflight and run tests on apksim
          command: |
            cd apks
            apksim compat app.apk
            APKSIM_TIMINGS="$PWD/timings" instrument.py app.apk test.apk \
              --workers auto --xml results/junit/junit.xml --bundles results/bundles \
              --test-timeout 600 --grant-permissions -- --timezone UTC
      - save_cache:
          key: apksim-timings-<< pipeline.parameters.apksim_version >>-{{ .BuildNum }}
          paths:
            - apks/timings
      - store_test_results:
          path: apks/results/junit
      - store_artifacts:
          path: apks/results
          destination: apksim-results

workflows:
  android-ci:
    jobs:
      - build-apks
      - apksim-tests:
          requires:
            - build-apks
```

For multi-machine sharding (`parallelism: 4`), disable remembered timings (`APKSIM_TIMINGS=off`) and pass
the same `timings.xml` (if available from `main`) to every parallel node:

```yaml
  apksim-sharded:
    docker:
      - image: ghcr.io/aglose/apksim:<< pipeline.parameters.apksim_version >>
        entrypoint: ["/bin/sh"]
    resource_class: medium+
    parallelism: 4
    steps:
      - attach_workspace:
          at: .
      - run:
          name: Run time-balanced shard
          command: |
            cd apks
            timings_flag=()
            if [ -f timings.xml ]; then timings_flag=(--timings timings.xml); fi
            APKSIM_TIMINGS=off instrument.py app.apk test.apk \
              --workers auto --shards "$CIRCLE_NODE_TOTAL" --shard "$CIRCLE_NODE_INDEX" \
              "${timings_flag[@]}" --shard-label "shard-$CIRCLE_NODE_INDEX" \
              --xml "results/junit/junit-$CIRCLE_NODE_INDEX.xml" --bundles results/bundles \
              --test-timeout 600 --grant-permissions -- --timezone UTC
      - store_test_results:
          path: apks/results/junit
      - store_artifacts:
          path: apks/results
```

- When running `--suites suites.txt` in one job, `instrument.py --xml results/all.xml` writes per-suite XMLs
  into a child `results/all/` folder. Because CircleCI's `store_test_results` scans directories recursively,
  copy `apks/results/all.xml` into its own `apks/junit-upload/all.xml` folder and pass
  `store_test_results: { path: apks/junit-upload }` so tests are not double-counted.
- For `arm64-v8a`-only APKs on Linux, set `resource_class: arm.medium` or `arm.large` — the multi-arch
  `ghcr.io/aglose/apksim` tag pulls the arm64 image automatically.

## 2. Flutter & React Native on CircleCI (Docker or Apple Silicon `macos`)

### Linux Docker (smoke + `journey.py` / `snapshot.py`)

Attach the workspace containing your `x86_64` (or `arm64-v8a` on `arm.*` resource classes) release APK:

```yaml
  apksim-e2e:
    docker:
      - image: ghcr.io/aglose/apksim:<< pipeline.parameters.apksim_version >>
        entrypoint: ["/bin/sh"]
    resource_class: medium+
    steps:
      - checkout
      - attach_workspace:
          at: .
      - run:
          name: Compat, first-frame smoke test, and journey
          command: |
            mkdir -p apks/results/junit
            apksim compat apks/app.apk
            apksim --headless --fresh --exit-after-first-frame \
              --shot apks/results/first-frame.png --timeout 120 --anr-timeout 15 apks/app.apk
            journey.py tests/journeys/smoke.json --start launch --apk apks/app.apk \
              --xml apks/results/junit/journey.xml --timeout 20 \
              -- --max-fps 30 --anim-scale 0 --audio off --permissions grant --timeout 180
      - store_test_results:
          path: apks/results/junit
      - store_artifacts:
          path: apks/results
```

### Apple Silicon Mac (`macos` executor — Flutter ANGLE, WebView, Maestro)

```yaml
  apksim-macos:
    macos:
      xcode: "16.2.0"
    resource_class: m4pro.medium
    environment:
      APKSIM_VERSION: "0.105.0"
    steps:
      - checkout
      - attach_workspace:
          at: .
      - run:
          name: Install apksim and ANGLE (for Flutter / native GLES)
          command: |
            curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | bash
            echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$BASH_ENV"
            source "$BASH_ENV"
            apksim gles status || apksim gles install --accept-licence
      - run:
          name: Run tests on Apple Silicon
          command: |
            mkdir -p apks/results/junit
            apksim compat apks/app-arm64.apk
            apksim --headless --no-network --fresh --exit-after-first-frame \
              --shot apks/results/first-frame.png --timeout 120 --anr-timeout 15 apks/app-arm64.apk
            apksim maestro apks/app-arm64.apk .maestro/flows/ \
              --format junit --output apks/results/junit/maestro.xml
      - store_test_results:
          path: apks/results/junit
      - store_artifacts:
          path: apks/results
```

For Maestro flows on CircleCI Linux, publish the derived image from [github-actions.md](github-actions.md#4-maestro-in-ci)
to your container registry and run `apksim maestro apks/app.apk .maestro/flows/ --format junit --output apks/results/junit/maestro.xml`.
