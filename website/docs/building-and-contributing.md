---
description: "Build apksim from a source checkout on an Apple Silicon Mac, rebuild after Java or native changes, and how pull requests, CI checks and releases work."
---

# Building from source and contributing

Browse the [roadmap](https://apksim.dev/roadmap/) or [pick a first contribution](public-roadmap.md#pick-a-first-contribution). See the [contribution guide](https://github.com/aglose/apksim/blob/main/CONTRIBUTING.md) for ways to help, a task template for AI agents and local checks by subsystem. You can [propose an app journey](https://github.com/aglose/apksim/issues/new?template=journey.yml) without building apksim.

```bash
git clone https://github.com/aglose/apksim && cd apksim/apksim
scripts/setup.sh          # once: finds or fetches JDK 24, builds the runtime and the test app, trains the cache
./apksim app.apk
```

This needs the Xcode command-line tools (`xcode-select --install`).

- **JDK:** `setup.sh` uses a JDK 24 it finds, or downloads Eclipse Temurin 24 (checksum verified). Later JDKs run apksim but can't build its startup cache yet.
- **Android SDK:** needed only to build the test app (`testapks/composeapp`); without one, setup downloads the released test app.
- **Rebuilding:**
    - After a Java change: `scripts/build.sh && scripts/train.sh`.
    - After a native change: `scripts/build-native.sh`.
    - After moving the folder: `scripts/train.sh`, because the cache is tied to the folder's location.
    - Updating an older source checkout (before the `apksim/` subfolder layout): move the saved state `apksim/work/` does not have yet (especially `work/cache/data` and `work/autofill`) from the old root `work/` directory into `apksim/work/`, update any external symlink from `./apksim` to `bin/apksim` (or `apksim/apksim`), and run `scripts/train.sh` from `apksim/`.

Changes reach `main` through pull requests, and each needs the `linux-smoke`, `startup-gate` and `release-checks` checks to pass. One from somebody
without write access also needs an approval from a collaborator, and a new one after each push (`outside-approval`). CI builds the Linux image
once and runs, in parallel jobs, the test app headless, its androidTest suite in both clock modes, the DEX translator
check and a privacy check; `linux-smoke` passes when all of them did. `linux-smoke-arm64` runs the smoke test and the
suite in the arm64 image. `release-checks` packages what a pull request could break in a release. A change to the
native loader also runs its tests on a Mac (`mac-native`; `scripts/native-loader-check.sh` locally). On an Apple Silicon runner, `startup-gate`
fails a pull request whose launches are slower than their budget against a fixed release
([docs/startup-gate.md](https://github.com/aglose/apksim/blob/main/docs/startup-gate.md)). CI can't cover the other Mac-only parts (the window, Metal,
VideoToolbox), so say in the PR what you checked locally. [AGENTS.md](https://github.com/aglose/apksim/blob/main/AGENTS.md) is the guide to building,
running and measuring, and [docs/internals](https://github.com/aglose/apksim/tree/main/docs/internals) has the notes on how each part works.

`scripts/package-release.sh VERSION` packages a release. Every code push to `main` builds a release candidate (the
tarball, the test app, the JVM client jar and both images); pushing a `v*` tag gives the candidate its version and makes a draft release
in a few minutes, and publishing the draft updates the Homebrew tap and the image.
