# ipasim · iOS contributor preview

Build and drive an iOS app from a checkout of apksim. The iOS code, plugins and tests live here.
The Android launcher and its installation stay independent. There is no separate Homebrew install for this preview.

Start with a trusted development build. The Mach-O target inside the app determines which runner can open it.
Encrypted App Store binaries are unsupported.

| Host | Input | Runner |
| --- | --- | --- |
| Apple Silicon Mac with Xcode and an iOS Simulator runtime | Simulator .app or .app.zip | CoreSimulator, headless |
| Apple Silicon Mac | Unencrypted arm64 device .ipa or .app | UIKitForMac, in a Mac process |
| Linux arm64 or Docker with arm64 emulation | Unencrypted arm64 device or Simulator build | Experimental Linux runner with its own UIKit and SwiftUI implementations |

Windows supports Android only. On Linux, framework coverage and drawing can differ from Apple's runtimes.
Keep a reference run on Apple hardware for behavior that matters to your app.

## Try it on a Mac

Use Python 3 and a full Xcode installation with the iOS SDK and a Simulator runtime selected.
From the repository root, build both runners and try the included UIKit app.

```bash
cd ipasim
./scripts/build-native.sh
demo=experimental/ios-linux-macho/fixtures/DemoApp.ipa
./ipasim compat "$demo"
./ipasim --headless --control 7600 "$demo"
```

The demo's title mentions Linux because it also serves as a Linux test fixture. On a Mac,
`compat` reports `uikitmac` for this device build.

In a second terminal at the repository root, inspect the app and close the session.

```bash
python3 scripts/drive.py 7600 'ping' 'nodes' 'shot /tmp/ipasim-demo.png' 'quit'
```

For your own Simulator build, use `./ipasim --control auto /path/to/Example.app`.
The runner reports the assigned port on stderr. CoreSimulator uses a private device pool.
Its default `diet` profile turns off unused services. Use `--ios-profile full` to compare
with all services enabled. Set `APKSIM_HOME` to isolate state from the default `ipasim/work/state`.
Use `--fresh` only when you want to clear the app's data.

To reuse a Simulator, pass `--ios-udid UDID`. The runner uses Xcode’s default device set
unless you specify `--ios-device-set DIR`. It leaves the device’s service settings alone
unless you explicitly request `--ios-profile` or `--ios-keep`.

## Run Android and iOS together

Build both projects first. From the repository root on an Apple Silicon Mac, run

```bash
./bin/appsim both --headless --json path/to/app.apk path/to/app.ipa
```

You can also run a single target from the repository root with `./bin/appsim path/to/app.ipa` (or `./bin/ipasim`),
inspect an archive with `./bin/appsim compat path/to/app.ipa`, or drive both `.apk` and `.ipa`/`.app`/`.app.zip` builds
through the MCP server (`./bin/appsim mcp --apps DIR`, see [docs/mcp.md](../docs/mcp.md)).

The JSON line lists a control port for each app. Use `./bin/appsim drive PORT 'nodes'` (or `python3 scripts/drive.py PORT 'nodes'`)
with either port. Press Ctrl+C in the launch terminal to stop both. If one app fails to start,
the launcher stops the other.

## Try it in a Linux container

Run these commands from the **ipasim directory**. The first build downloads and compiles a Swift toolchain
and dependencies. The test image includes the sample apps and test driver.

```bash
docker buildx build --platform linux/arm64 --load --target test \
  -f experimental/ios-linux-macho/Dockerfile -t ipasim:test .
docker run --rm --platform linux/arm64 ipasim:test python3 tests/run.py CheckGraphics
```

See the [Linux guide](experimental/ios-linux-macho/README.md) for running your own build,
[plugins](experimental/ios-linux-macho/PLUGINS.md) for optional graphics, web and video support,
and the [control protocol](docs/internals/ios-protocol.md) for input, capture and automation.

## Verify a change

From this directory on a Mac, run the native tests against fresh, locally built device and Simulator apps.

```bash
python3 scripts/ios-macos-e2e-check.py --strict-uikitmac
python3 scripts/ios-xctest-check.py
python3 scripts/ios-parity-check.py --build-fixture --out work/parity
```

The first check builds the runners, exercises input, screenshots, streaming and data transfer,
and cleans up its temporary Simulator pool. The second checks Xcode command construction.
The third needs both the native runners and the `ipasim:test` image built above. It runs the same
arm64 Simulator binary on CoreSimulator and Linux, then writes screenshots, difference maps,
node geometry and interaction results to `work/parity`. Each run names its own Docker container
and removes it even if the runner times out before opening its control port. For a development build, pass
`--linux-image apksim-ios-dev --linux-build experimental/ios-linux-macho/build`.

Use `--max-pixel-diff PERCENT` to limit the share of changed pixels at each checkpoint.
`--max-node-drift POINTS` checks every matched node and fails on missing, extra or relabelled
nodes. The fixture checks the counter after a tap even without these limits. To compare a
trusted Simulator build, substitute `--app Example.app` for `--build-fixture`. By default this
compares its first screen. Pass `--flow flow.json` for an interaction, for example

```json
{"steps":[{"name":"initial"},{"action":"tap-text","arg":"Next"},{"name":"detail","expect_text":"Details"}]}
```


Use `./ipasim xctest --help` for Xcode test plans. The Linux runner has its own test harness.

For a bug report, include the host and CPU, Xcode and runtime versions where applicable,
the runner, a minimal reproducer and the expected and observed behavior. Redact local paths
and private data. Share source for a small test app when possible.

## Where to contribute

- [CoreSimulator](native/ios/coresim) manages the device pool, launch, input and capture.
- [UIKitForMac](native/ios/uikitmac) launches device builds and hosts the injected shim.
- [Shared code](native/ios/common) handles archive inspection, the control protocol and encoding.
- [Linux](experimental/ios-linux-macho) contains the runtime, frameworks, plugins and regression apps.

Thanks to [@yschimke](https://github.com/yschimke) for Swift Testing support and the
Linux rendering and animation fixes. See [LICENSE](LICENSE), [NOTICE](NOTICE),
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md), and the [contribution guide](../CONTRIBUTING.md).
