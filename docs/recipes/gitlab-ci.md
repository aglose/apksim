# CI platform recipe: GitLab CI

Use this recipe with a framework guide ([Compose](compose.md), [Flutter](flutter.md), or
[React Native](react-native.md)) to run apksim in GitLab CI on Docker executors (x86_64 or arm64) or
Apple Silicon macOS runners.

## Critical GitLab CI detail: override the Docker entrypoint

`ghcr.io/aglose/apksim:$APKSIM_VERSION` sets `ENTRYPOINT ["apksim"]`. On GitLab CI's Docker executor, you
**must** reset `entrypoint: [""]` so GitLab can execute your job's `script:` shell commands directly while
keeping `apksim`, `instrument.py`, `throughput.py`, `journey.py`, and `snapshot.py` on `PATH`:

```yaml
image:
  name: ghcr.io/aglose/apksim:${APKSIM_VERSION}
  entrypoint: [""]
```

Inside the image, `PATH` already contains `/opt/apksim:/opt/apksim/scripts`, `APKSIM_HOME` is
`/opt/apksim/work`, and `EGL_PLATFORM=surfaceless` is set.

## 1. Compose / Android instrumented tests (Docker executor)

Build APKs in an earlier stage (using your Gradle/JDK image) and pass them via `artifacts: paths: [apks/]`,
then run tests directly in the apksim image:

```yaml
variables:
  APKSIM_VERSION: "0.105.0"

stages:
  - build
  - test

build_apks:
  stage: build
  image: eclipse-temurin:17-jdk
  script:
    - ./gradlew :app:assembleDebug :app:assembleDebugAndroidTest
    - mkdir -p apks
    - cp app/build/outputs/apk/debug/app-debug.apk apks/app.apk
    - cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk apks/test.apk
  artifacts:
    expire_in: 1 day
    paths:
      - apks/

apksim_device_tests:
  stage: test
  needs: [build_apks]
  image:
    name: ghcr.io/aglose/apksim:${APKSIM_VERSION}
    entrypoint: [""]
  cache:
    key: "apksim-timings-${APKSIM_VERSION}-${CI_RUNNER_EXECUTABLE_ARCH}"
    paths:
      - apks/timings/
  script:
    - cd apks
    - apksim compat app.apk
    - |
      APKSIM_TIMINGS="$PWD/timings" instrument.py app.apk test.apk \
        --workers auto --xml results/junit.xml --bundles results/bundles \
        --test-timeout 600 --grant-permissions \
        -- --timezone UTC --bundles-redact 'Bearer [A-Za-z0-9._-]+'
  artifacts:
    when: always
    expire_in: 7 days
    paths:
      - apks/results/
    reports:
      junit: apks/results/junit.xml
```

## 2. Parallel matrix sharding (`parallel: N`)

GitLab CI's `CI_NODE_INDEX` is **1-based** (`1..CI_NODE_TOTAL`), while `instrument.py --shard` is **0-based**
(`0..N-1`). Convert with `$((CI_NODE_INDEX - 1))`:

```yaml
apksim_sharded_tests:
  stage: test
  needs: [build_apks]
  parallel: 4
  image:
    name: ghcr.io/aglose/apksim:${APKSIM_VERSION}
    entrypoint: [""]
  script:
    - cd apks
    - SHARD=$((CI_NODE_INDEX - 1))
    - |
      APKSIM_TIMINGS=off instrument.py app.apk test.apk \
        --workers auto --shards "$CI_NODE_TOTAL" --shard "$SHARD" \
        --shard-label "shard-$SHARD" \
        --xml "results/junit-$SHARD.xml" --bundles results/bundles \
        --test-timeout 600 --grant-permissions
  artifacts:
    when: always
    expire_in: 7 days
    paths:
      - apks/results/
    reports:
      junit: apks/results/junit-*.xml
```

For time-balanced sharding across nodes, pass the same `--timings timings.xml` file (carried from `main`)
to every parallel job.

## 3. Flutter & React Native jobs (smoke + journey / snapshot)

Build your runner-matching release APK in the `build` stage (`app-x86_64-release.apk` for x86_64 Docker
runners, or `app-arm64-v8a-release.apk` for arm64 runners), then run inside the apksim image:

```yaml
apksim_e2e:
  stage: test
  needs: [build_apk]
  image:
    name: ghcr.io/aglose/apksim:${APKSIM_VERSION}
    entrypoint: [""]
  script:
    - mkdir -p apks/results
    - apksim compat apks/app.apk
    - |
      apksim --headless --fresh --exit-after-first-frame \
        --shot apks/results/first-frame.png --timeout 120 --anr-timeout 15 apks/app.apk
    - |
      journey.py tests/journeys/smoke.json --start launch --apk apks/app.apk \
        --xml apks/results/journey.xml --timeout 20 --start-timeout 120 \
        -- --permissions grant --timeout 180
  artifacts:
    when: always
    expire_in: 7 days
    paths:
      - apks/results/
    reports:
      junit: apks/results/journey.xml
```

For Maestro on GitLab CI, publish the thin derived image (`FROM ghcr.io/aglose/apksim:$APKSIM_VERSION` with
`adb`, `python3-grpcio`, and Maestro CLI 2.2.0 — see [github-actions.md](github-actions.md#maestro-in-ci))
to your GitLab Container Registry, set `entrypoint: [""]`, and run:

```bash
apksim maestro apks/app.apk .maestro/ --format junit --output apks/results/maestro.xml
```

## 4. Apple Silicon macOS runner

Use a macOS Apple Silicon tag (for example GitLab SaaS `saas-macos-medium-m1` or your self-hosted Mac tag)
for WebView tests or GPU-backed Flutter tests:

```yaml
apksim_macos:
  stage: test
  tags:
    - saas-macos-medium-m1
  needs: [build_arm64_apk]
  variables:
    APKSIM_VERSION: "0.105.0"
  script:
    - curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v${APKSIM_VERSION}/install.sh" | bash
    - export PATH="$HOME/.local/bin:$PATH"
    - apksim gles status || apksim gles install --accept-licence
    - apksim compat apks/app-arm64.apk
    - |
      binary="$(command -v apksim)"
      scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
      python3 "$scripts/journey.py" tests/journeys/smoke.json --start launch --apk apks/app-arm64.apk \
        --xml apks/results/journey.xml --timeout 20 -- --no-network --permissions grant
  artifacts:
    when: always
    expire_in: 7 days
    paths:
      - apks/results/
    reports:
      junit: apks/results/journey.xml
```

## Notes for GitLab CI

- **Never** cache `/opt/apksim/work/cache/data` or the full `APKSIM_HOME` directory; cache only `apks/timings/`.
- For multi-suite runs (`--suites suites.txt`), report **only** `apks/results/all.xml` in `artifacts: reports: junit:`
  so GitLab does not double-count the per-suite XML files under `apks/results/all/`.
- Keep `artifacts: access: developer` (or project-private settings) when uploading `--bundles`, because failure
  bundles include screenshots and logcat output.
