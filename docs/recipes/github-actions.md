# CI platform recipe: GitHub Actions

Use this recipe with a framework guide ([Compose](compose.md), [Flutter](flutter.md), or
[React Native](react-native.md)) to run apksim on GitHub-hosted Linux (`ubuntu-24.04`, `ubuntu-24.04-arm`),
GitHub-hosted Apple Silicon Mac (`macos-15`), or a trusted self-hosted Apple Silicon Mac.

For ready-to-copy starter workflows for single-suite and multi-suite Android instrumented tests, see
[docs/examples/device-tests.yml](../examples/device-tests.yml) and
[docs/examples/parallel-tests.yml](../examples/parallel-tests.yml).

## Runner choice

| Runner | Arch | Best for | Setup |
|---|---|---|---|
| `ubuntu-24.04` | `x86_64` | Default for Compose, Flutter (`android-x64`), React Native (`x86_64`). Slightly faster than arm64 at equal rates. | `ghcr.io/aglose/apksim:$APKSIM_VERSION` |
| `ubuntu-24.04-arm` | `arm64` | APKs that ship only `arm64-v8a` native libraries. Build APKs on `ubuntu-24.04` first if your build tools are x86_64-only. | `ghcr.io/aglose/apksim:$APKSIM_VERSION` (multi-arch tag pulls arm64 automatically) |
| `macos-15` | Apple Silicon (`arm64`) | WebView tests, ANGLE/Metal Flutter rendering, Mac-specific checks. | `install.sh` (+ `apksim gles install --accept-licence` for Flutter) |
| Self-hosted Apple Silicon (`apksim-mac`) | Apple Silicon (`arm64`) | Trusted repositories wanting warm caches and fast multi-core runs. | Pre-install pinned release with `install.sh`; set `APKSIM_JOBS=auto` when jobs share the Mac |

## 1. Linux Docker job (x86_64 or arm64)

Run one container per job with `--rm --init` so all workers share the container's translated class cache and
tini reaps test processes cleanly.

```yaml
name: apksim Linux tests
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

env:
  APKSIM_VERSION: '0.106.0'

jobs:
  test:
    runs-on: ubuntu-24.04
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v4
      # Build your APKs into apks/ (see compose.md, flutter.md, or react-native.md)
      - uses: actions/cache@v4
        with:
          path: apks/timings
          key: apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-${{ github.run_id }}-${{ github.run_attempt }}
          restore-keys: |
            apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-
      - name: Preflight and run tests
        working-directory: apks
        run: |
          image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
          docker run --rm -v "$PWD:/work" "$image" compat app.apk
          docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=/work/timings \
            --entrypoint instrument.py "$image" \
            app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
            --test-timeout 600 --grant-permissions \
            -- --timezone UTC --bundles-redact 'Bearer [A-Za-z0-9._-]+'
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: apksim-results
          path: apks/results/
          retention-days: 7
          if-no-files-found: warn
```

## 2. Apple Silicon Mac job (`macos-15`)

Use this when you need `WebView` support, GPU-backed Flutter rendering (ANGLE on Metal), or macOS parity.

```yaml
name: apksim macOS tests
on:
  pull_request:
  push:
    branches: [main]

permissions:
  contents: read

env:
  APKSIM_VERSION: '0.106.0'

jobs:
  test-mac:
    runs-on: macos-15
    timeout-minutes: 60
    steps:
      - uses: actions/checkout@v4
      # Build your arm64-v8a APKs into apks/ (see compose.md, flutter.md, or react-native.md)
      - name: Install pinned apksim release
        run: |
          curl -fsSL "https://raw.githubusercontent.com/aglose/apksim/v$APKSIM_VERSION/install.sh" | bash
          echo "$HOME/.local/bin" >> "$GITHUB_PATH"
      - name: Install ANGLE for Flutter / native GLES (omit if not needed)
        run: |
          apksim gles status || apksim gles install --accept-licence
      # Optional: cache startup cache ONLY if using --isolate (not needed for --workers or --shards)
      - uses: actions/cache@v4
        id: startup
        with:
          key: apksim-startup-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}
          path: |
            ~/Library/Application Support/apksim/app.aot
            ~/Library/Application Support/apksim/app.aot.root
            ~/Library/Application Support/apksim/app.aot.release
            ~/Library/Application Support/apksim/cache/framework
      - name: Train startup cache on cache miss (only if caching startup above)
        if: steps.startup.outputs.cache-hit != 'true'
        run: APKSIM_APK_AOT=0 apksim --train --headless
      - uses: actions/cache@v4
        with:
          path: apks/timings
          key: apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-${{ github.run_id }}-${{ github.run_attempt }}
          restore-keys: |
            apksim-timings-${{ runner.os }}-${{ runner.arch }}-${{ env.APKSIM_VERSION }}-
      - name: Run tests
        working-directory: apks
        run: |
          binary="$(command -v apksim)"
          scripts="$(python3 -c 'import pathlib,sys; print(pathlib.Path(sys.argv[1]).resolve().parent / "scripts")' "$binary")"
          apksim compat app.apk
          APKSIM_TIMINGS="$PWD/timings" python3 "$scripts/instrument.py" \
            app.apk test.apk --workers auto --xml results/junit.xml --bundles results/bundles \
            --test-timeout 600 --grant-permissions -- --timezone UTC
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: apksim-mac-results
          path: apks/results/
          retention-days: 7
          if-no-files-found: warn
```

## 3. Multi-machine matrix sharding

For very large suites, build once, upload the APKs (and an optional `timings.xml` from `main`), and run
`N` runners in parallel with `--shards N --shard I` (0-based):

```yaml
jobs:
  test-matrix:
    needs: build
    runs-on: ubuntu-24.04
    strategy:
      fail-fast: false
      matrix:
        shard: [0, 1, 2, 3]
    steps:
      - uses: actions/download-artifact@v4
        with:
          name: built-apks
          path: apks
      - name: Run shard
        working-directory: apks
        env:
          SHARD: ${{ matrix.shard }}
          TOTAL_SHARDS: '4'
          APKSIM_VERSION: '0.106.0'
        run: |
          image="ghcr.io/aglose/apksim:$APKSIM_VERSION"
          timings_flag=()
          if [[ -f timings.xml ]]; then timings_flag=(--timings timings.xml); fi
          docker run --rm --init -v "$PWD:/work" -e APKSIM_TIMINGS=off \
            --entrypoint instrument.py "$image" \
            app.apk test.apk --workers auto --shards "$TOTAL_SHARDS" --shard "$SHARD" \
            "${timings_flag[@]}" --shard-label "shard-$SHARD" \
            --xml "results/junit-$SHARD.xml" --bundles results/bundles
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: results-shard-${{ matrix.shard }}
          path: apks/results/
          retention-days: 7
```

Always set `fail-fast: false` so one failing shard does not cancel the remaining shards' diagnostics, and
pass identical `--timings` (or none), filters, and `--group-size` across every matrix leg so no test is
skipped or duplicated.

## 4. Maestro in CI

`ghcr.io/aglose/apksim:$APKSIM_VERSION` omits `adb`, `python3-grpcio`, and the Maestro CLI to keep the base
image small. Build a thin layer on top (cache with Docker Buildx / registry cache if you run it often):

```dockerfile
FROM ghcr.io/aglose/apksim:0.106.0
RUN apt-get update && apt-get install -y --no-install-recommends adb python3-grpcio curl unzip \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.2.0/maestro.zip -o /tmp/maestro.zip \
 && unzip -q /tmp/maestro.zip -d /opt \
 && rm /tmp/maestro.zip
ENV PATH="/opt/maestro/bin:${PATH}" MAESTRO_CLI_NO_ANALYTICS=1
```

Then run Maestro flows headless:

```bash
docker run --rm --init --network none -v "$PWD:/work" \
  apksim-maestro maestro apks/app.apk .maestro/flows/ --format junit --output apks/results/maestro.xml
```

## Security & artifact hygiene

- Keep `permissions: { contents: read }` on test jobs.
- Run untrusted pull requests (such as forks) on disposable GitHub-hosted runners, never on self-hosted Macs.
- Failure bundles (`--bundles`) contain screenshots, UI trees, and logcat output: treat them as private
  artifacts, scrub secrets with `-- --bundles-redact 'Bearer [A-Za-z0-9._-]+'`, and set a short
  `retention-days`.
- Use `--network none` on `docker run` (Linux) or `--no-network` on `apksim` (macOS) for offline tests.
