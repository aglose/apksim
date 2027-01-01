---
description: "Install apksim on an Apple Silicon Mac with Homebrew or the install script, switch between releases, and see what a release puts on your machine."
title: "Install apksim on an Apple Silicon Mac"
---

# Install apksim on an Apple Silicon Mac

**Requirements:** an Apple Silicon Mac. For CI, a Linux host with Docker, x86_64 or arm64 (see [Linux and Docker](linux-and-docker.md)), or [a tarball](linux-docker.md#without-docker) where there is no Docker.

## Homebrew

```bash
brew install aglose/apksim/apksim
```

The Mac release is signed and notarized. The cask leaves macOS quarantine in place. The full name adds the `aglose/apksim` tap and trusts this one cask: Homebrew asks you to confirm that once, so no separate `brew tap` or `brew trust` is needed.

`brew upgrade apksim` updates it, and `brew uninstall --zap apksim` removes it along with its data.

To match a web app that pins a version, `apksim use X.Y.Z` switches to that release (0.71.0 or later, older or newer
than the installed one) without reinstalling, `apksim use default` goes back, and `apksim use` shows which is in use.
The pin stays through upgrades; downloaded releases are kept in `~/.apksim-versions`. Switching stops the beam agent,
its sessions and the standbys. It works with Homebrew and default-folder install-script installs.

A web app you trust can also ask for the switch itself (0.88.0 or later): apksim shows a dialog on your Mac each time,
and no running session is ended. See [Beam](beam.md).

## Install script

```bash
curl -fsSL https://raw.githubusercontent.com/aglose/apksim/main/install.sh | bash
```

This installs the release into `~/.local/share/apksim` and links `~/.local/bin/apksim` (along with `appsim` and `ipasim` when those names are not already taken).

## Upgrading from 0.98.0 or earlier

Quit running simulators before upgrading. The first launch of an installed release moves app data, caches and
screenshots from `~/.apksim` to `~/Library/Application Support/apksim` on a Mac. It leaves droidsim's files in place.
Entries already present in the new folder before the move take precedence. Their old copies stay in place.

If a move fails, apksim stops before opening app data. Fix the reported problem and launch again to retry.
If both paths exist after an interrupted move, the new copy may be incomplete. Back up both paths, then move
the incomplete copy aside before retrying. apksim keeps the two copies separate and never combines their files.

If you set `APKSIM_HOME`, apksim keeps using that folder and skips the move. Older versions selected with
`apksim use` still look in the old folder by default.

On a Mac, click the [stack icon in the menu bar](simulator-window.md#canvas) to show your app.
Use `apksim --window front app.apk` to open a standalone window immediately.

## Flutter apps on a Mac

Flutter apps, and other apps whose native code draws with OpenGL ES, need a library that apksim does not include: ANGLE,
which draws OpenGL ES on Metal. An app that lacks it stops with a line that says so. To get it once for this Mac:

```bash
apksim gles install
```

It shows where the library comes from (Google's Android emulator package, of which it downloads 4 MB), where it goes
(`~/.apksim-versions/gles`) and the two licences: ANGLE's and the Android SDK's. Nothing is downloaded until you type
`yes`; type `read` to see both licences in full.

- **In your own CI**, where nobody can type, `apksim gles install --accept-licence` accepts both licences for you. Read
  them first.
- **With the Android SDK's emulator installed** there is nothing to do: apksim finds the emulator's copy.
- `apksim gles` says which library apps get, and exits with 1 if there is none. `apksim gles remove` deletes the
  downloaded one.

apksim takes the first of these that has the library: the folder in `APKSIM_GLES_DIR`, the one from `apksim gles install`, then the
emulator's in the Android SDK (`ANDROID_HOME`, `ANDROID_SDK_ROOT` or `~/Library/Android/sdk`). The Linux image has a library of its own
(Mesa, which draws on the CPU): Flutter apps run there without this step, as [an early version](limitations.md).

## What gets installed

A release is self-contained: its own JDK 24 runtime, libraries and native code, a ~310 MB download. The first launch
builds a startup cache in the background (1-2 minutes, once per version), downloading the 22 MB test app it trains on.
Launches are faster once it's built, and `apksim --train` builds it right away (`apksim --train APP.apk` trains on
any APK, offline). It exits with 1 if it built nothing, and with 3 if only the extra cache for the app it trained on is
missing; launches work either way. For a CI machine, [what to keep between
jobs](parallel.md#on-ci) has the recipe. An installed apksim keeps everything it writes in `~/Library/Application Support/apksim` (on Linux
`$XDG_STATE_HOME/apksim`, else `~/.local/state/apksim`), or in `$APKSIM_HOME` if set: the startup cache, translated classes, app data and screenshots (`apksim use`'s releases are
in `~/.apksim-versions`). `apksim --version` prints
the installed version.

The [configuration reference](configuration-reference.md) lists the environment variables apksim reads, such as
`APKSIM_HOME`, and every file and folder it keeps there.

To build apksim from a source checkout instead, see [Building from source](building-and-contributing.md).

## Measure time to the first successful tap

Run the [first-use benchmark](https://github.com/aglose/apksim/blob/main/apksim/scripts/first-use.py) from a source
checkout with Python 3.9+ and the prerequisites below. It downloads a published release, installs it into
a temporary directory and starts the pinned keyboard fixture headlessly. It checks the initial status,
taps **Check keyboard** once, and reads the updated visibility flag from the app. A first frame or a
successful tap command alone cannot pass. A failed attempt returns nonzero and leaves `total_ms` null.

| Route | Prerequisites already installed | What the timer includes |
| --- | --- | --- |
| `macos` | Apple Silicon, Bash, curl 7.66+, tar | Mac release download, checksum, extraction, launch and tap |
| `linux` | x64 or arm64, Bash, curl 7.66+, tar, [Linux system libraries](linux-docker.md#without-docker) | Linux release download, checksum, extraction, launch and tap |
| `windows-art` | Windows PowerShell, curl.exe and a HotSpot JDK 17+ | Official tagged source ZIP download, extraction, local interpreter build, launch and tap |
| `docker` | Docker running Linux containers, including Docker Desktop on Windows | Image lookup, pinned pull, fresh offline container, launch and tap |

Choose the command for your host. On Windows, run the last two commands separately. The Docker probe
runs inside the container, without the Windows PowerShell wrapper or any published ports.

```sh
python3 scripts/first-use.py --route macos --version 0.112.0 --json work/first-mac.json
python3 scripts/first-use.py --route linux --version 0.112.0 --json work/first-linux.json
python scripts/first-use.py --route windows-art --version 0.112.0 --json work/first-art.json
python scripts/first-use.py --route docker --version 0.112.0 --json work/first-docker.json
```

The [First useful screen workflow](https://github.com/aglose/apksim/actions/workflows/first-use.yml)
runs by hand on hosted macOS, Ubuntu, Windows with local ART, and Ubuntu with Docker. For Windows Docker
Desktop, run locally on a disposable machine. The report names the host and route separately.

Each sample starts with fresh app data. It excludes acquiring prerequisites, the benchmark checkout,
background training, standby launches and cleanup. The Docker image retains its packaged startup cache.
`download_bytes` counts file bodies including checksum files. Docker reports `compressed_layer_bytes`
from the image manifest separately because the daemon can reuse layers. Use a clean daemon to assess
a cold pull. The benchmark leaves pulled images in place. To skip download, pass `--archive` with an
already downloaded tarball and its checksum file alongside, or replace `--version` with `--image`
and a trusted local image on the Docker route. These runs say `acquisition: local`.

### Example runs

On 2026-12-31, version 0.111.0 on arm64 gave the following single samples. Linux ran in fresh Ubuntu
24.04 containers on a Mac using Colima. Each pair downloaded identical archive bytes.

| Host and request order | Download bytes | Download | Verify and extract | Launch and tap | Total |
| --- | ---: | ---: | ---: | ---: | ---: |
| macOS, sequential | 349,387,990 | 6.293 s | 1.691 s | 4.774 s | 12.759 s |
| macOS, parallel | 349,387,990 | 8.736 s | 1.147 s | 2.573 s | 12.457 s |
| Linux, sequential | 422,303,293 | 11.392 s | 3.504 s | 1.142 s | 16.037 s |
| Linux, parallel | 422,303,293 | 9.673 s | 3.615 s | 1.222 s | 14.511 s |

The download took the most time on each route. The Linux instructions request the checksum alongside the
archive. Since these runs the Mac installer fetches the checksums first: they say whether the release has
the smaller `.tar.xz` (about 206 MB, in releases after 0.112.0). Both files must arrive
and the checksum must match before extraction. Download times moved in opposite directions on the
two hosts. These samples cannot establish a speedup. Repeat on fresh runners before comparing changes.

With Colima on the Mac, the published arm64 Docker image took 3.109 s with layers cached.
This includes 2.311 s for manifest lookup and pull and 798 ms from starting the container to
the verified tap. Its layers total 682,987,578 compressed bytes. That figure describes the
image size, not bytes transferred during this run.

On Windows 10 x64 with JDK 22.0.2, the same release and fixture took **26.944 s** through
the verified tap on local ART. The source ZIP was 48,633,066 bytes. Download took 3.959 s,
hashing and extraction 2.285 s, compilation and packaging 20.019 s, launch 624 ms and the
tap 58 ms. This was one run of the same steps using a separate driver. An earlier attempt
found JDK 8's `jar.exe` alongside a newer compiler. Selecting one JDK for the process fixed
the build. The benchmark now uses `JAVA_HOME` or the JDK containing `javac.exe` for all three tools.
The Windows test host lacked Docker Desktop, so the Windows Docker time remains unknown.
