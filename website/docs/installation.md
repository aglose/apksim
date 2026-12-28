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

This installs the release into `~/.local/share/apksim` and links `~/.local/bin/apksim`.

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
