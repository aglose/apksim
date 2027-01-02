# apksim for Android

Run a built APK as a host process. For installation, platform support and limitations, see the [project overview](../README.md).

## Build from source on Apple Silicon

Run these commands from this directory. The first setup fetches dependencies and builds the runtime, native libraries, test app and startup cache.

```bash
scripts/setup.sh --no-train
scripts/train.sh --headless
./apksim --headless --control auto testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk
```

If setup downloaded the test APK because the Android SDK is absent, use `work/testapp.apk` instead.
From the repository root, `bin/apksim` runs this same launcher, and `bin/appsim` dispatches either an Android APK or an
iOS build (`bin/ipasim`) plus `both`, `mcp`, `compat`, and `drive`. APK paths are relative to your current directory.
Use the port printed at startup to drive the app from another terminal in this directory.

```bash
python3 scripts/drive.py PORT 'ping' 'activity' 'nodes' 'quit'
```

## Development

- [Runtime](runtime) and [ART engine](art) implement Android behavior.
- [Native libraries](native) provide host integration and rendering.
- [Test APKs](testapks) cover framework behavior and regressions.
- [Docker](docker) contains Linux packaging. See [Linux setup](../docs/linux-docker.md).
- [Contributing](../CONTRIBUTING.md) covers checks and pull requests.

Generated files live in `work/`. After moving a checkout, rebuild the startup cache with
`scripts/train.sh --headless`. An existing installed release keeps its own state.
