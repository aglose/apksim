---
description: "Install apksim on an Apple Silicon Mac, run an Android APK in a window, drive it from scripts or adb, and run its instrumented tests without an emulator."
title: "Quick start: run an Android APK on a Mac"
---

# Quick start: run your first Android APK on a Mac

Go from zero to running an Android APK on your Apple Silicon Mac, driving it from scripts, and running its instrumented tests. All you need is an APK — a debug build of your own app is the easiest (`./gradlew :app:assembleDebug`).

## 1. Install

=== "Homebrew"

    ```bash
    brew install aglose/apksim/apksim      # Homebrew asks once to trust this cask
    ```

=== "Install script"

    ```bash
    curl -fsSL https://raw.githubusercontent.com/aglose/apksim/main/install.sh | bash
    ```

    Installs into `~/.local/share/apksim` and links `~/.local/bin/apksim`.

=== "From source"

    ```bash
    git clone https://github.com/aglose/apksim && cd apksim/apksim
    scripts/setup.sh
    ./apksim app.apk
    ```

    Requires Xcode command-line tools (`xcode-select --install`). `setup.sh` fetches JDK 24, builds the runtime, and trains the startup cache. See [Building and contributing](building-and-contributing.md).

!!! tip "First launch builds a startup cache"

    It runs for 1–2 minutes in the background once per version; launches drop to ~0.2 s afterward. Run `apksim --train` to build it immediately. See [Installation](installation.md).

## 2. Run an APK

```bash
apksim app-debug.apk
```

Click the **stack icon** in the Mac menu bar and choose your APK. New launches stay in this [menu](simulator-window.md#canvas) until you select them, so they leave your keyboard focus alone. For a standalone window that opens immediately, use `apksim --window front app-debug.apk`.

In the phone-sized window, click to tap, drag to scroll, type on your Mac keyboard, and press `⌘V` to paste. Nothing is installed globally, and app data persists across launches (pass `--fresh` for a clean device).

## 3. Switch devices & appearance

Set the device configuration at launch:

```bash
apksim --device tablet app-debug.apk
apksim --appearance dark --locale de-DE --font-scale 1.3 app-debug.apk
apksim --device pixel-10-pro-fold --skin pixel-10-pro-fold app-debug.apk
```

You can also toggle devices, foldables, dark mode, text size, location, biometrics, and deep links live from the macOS menu bar, or drag any window edge to resize adaptive layouts in real time. See [Devices and launch options](devices-and-launch-options.md) and [The simulator window](simulator-window.md).

## 4. Drive from a script or `adb`

=== "Control channel"

    ```bash
    apksim --control 7400 app-debug.apk &
    scripts/drive.py 7400 'tap-text Settings' 'wait 500' 'shot /tmp/settings.png'
    scripts/ctl.py rotate landscape ';' shot /tmp/landscape.png
    scripts/drive.py 7400 quit
    ```

    Use `nodes` to inspect the accessibility tree and `tap-text TEXT` to tap elements by label.

=== "adb device"

    `--adb auto` picks a free port. This example waits for the new simulator and uses `-s` to send the tap and screenshot request only to that device.

    ```bash
    (
      dir=$(mktemp -d ./apksim.XXXXXX) || exit 1
      apksim --adb auto app-debug.apk 2>"$dir/launch.log" &
      for attempt in {1..30}; do
        if [[ -s "$dir/launch.log" ]] &&
           serial=$(awk '/^\[apksim\] adb device on localhost:[0-9]+ / {print $5; exit}' "$dir/launch.log") &&
           [[ -n $serial ]] && reply=$(adb connect "$serial") &&
           [[ $reply = "connected to $serial" || $reply = "already connected to $serial" ]] &&
           state=$(adb -s "$serial" get-state) && [[ $state = device ]]; then
          echo "To stop this instance, run adb -s $serial shell apksim quit" >&2
          screen_settled() {
            result=$(adb -s "$serial" shell apksim settle) && [[ $result = settled* ]]
          }
          if screen_settled && result=$(adb -s "$serial" shell input tap 733 1533) &&
             [[ -z $result ]] && screen_settled &&
             adb -s "$serial" exec-out screencap -p > "$dir/capture" &&
             [[ $(od -An -tx1 -N8 "$dir/capture" | tr -d '[:space:]') = 89504e470d0a1a0a ]]; then
            mv "$dir/capture" "$dir/shot.png" && echo "$dir/shot.png"
            exit
          fi
          echo "Could not settle the screen, tap or capture. Check $dir and the simulator." >&2
          exit 1
        fi
        sleep 1
      done
      echo "Could not connect. Check $dir/launch.log" >&2
      exit 1
    )
    ```

    Each run uses a new folder. The script waits for the screen to settle before and after the tap,
    then checks the PNG signature before printing the screenshot path. An app that keeps animating may never settle.

    The simulator can keep running even if the script fails. To quit, click the stack icon in the Mac
    menu bar and choose **Close** beside this instance. The red window button only hides it.
    If the script connected, you can also use the quit command it printed.
    See [adb device](adb-device.md) for more commands.

!!! note "Finding the helper scripts"

    In a release install, helper scripts (`drive.py`, `ctl.py`, `instrument.py`, `snapshot.py`, `crawl.py`) live in the install folder's `scripts/` directory — for Homebrew: `$(brew --prefix)/Caskroom/apksim/<version>/apksim-<version>-macos-arm64/scripts`.

## 5. Run instrumented tests

Build your app and test APKs (`./gradlew :app:assembleDebug :app:assembleDebugAndroidTest`), then run:

```bash
# Direct run (prints am instrument output)
apksim --instrument app-debug-androidTest.apk app-debug.apk
apksim --instrument app-debug-androidTest.apk -e class com.example.LoginTest app-debug.apk

# CI runner with shards, JUnit XML, and failure bundles
scripts/instrument.py app-debug.apk app-debug-androidTest.apk --shards 4 --xml junit.xml --bundles bundles/
```

The same runner works headless in Docker (`ghcr.io/aglose/apksim`). See [Instrumented tests](instrumented-tests.md) and [Linux and Docker](linux-and-docker.md).

## 6. Share a build in a browser tab

```bash
apksim serve --apps builds/
```

Open `http://localhost:8080/`, pick or upload an APK, and interact with it in your browser — no Android tools required. See [apksim serve](serve.md) and [Beam](beam.md).

## Common questions

### Does apksim run on an Intel Mac?

No. On a Mac, apksim needs Apple Silicon. Anywhere else it runs only headless, in its Linux Docker image for x86_64 and arm64 hosts, which is what CI uses. See [Installation](installation.md).

### Can I run an app from Google Play, or a split APK?

Yes, when you have the app's APKs. An app delivered as splits runs as one app from a bundletool `.apks` archive, an `.xapk`, an `.apkm` or a folder of APKs (`apksim app.apks`, see [Launch options](devices-and-launch-options.md#launch-options)). Isolated splits and on-demand delivery are not simulated. For a Play build, the playground's helper copies an app installed through Google Play from a device you control, or downloads your own app's universal APK from Play Console. Google Play Services are not present, so an app that needs them at launch must guard or mock those calls. See [Run an Android APK in a browser tab](browser-tab.md#run-a-google-play-build-on-your-own-mac).

### Do I need Android Studio or the Android SDK?

No. apksim needs only an APK: a release is self-contained, with its own JDK 24 runtime, libraries and native code. (Flutter apps need one library more on a Mac: [`apksim gles install`](installation.md#flutter-apps-on-a-mac).) Driving the app with `adb` (`--adb`) or attaching Android Studio's debugger (`--debug`) is optional, and uses the `adb` or Android Studio you already have. See [Installation](installation.md).

### Why does an APK with native libraries fail to start?

Check two things first. The APK may have no libraries for the host CPU (`arm64-v8a` on Apple Silicon and arm64 Linux, `x86_64` on x86_64 Linux). Or, on macOS, a library built for 4 KB pages (an NDK before r27) can keep writable data on the same 16 KB page as code, and then fails with an `UnsatisfiedLinkError`. For the second, rebuild for 16 KB pages, pass `--skip-library NAME` when the library is optional and the app catches the error, or try the experimental `--move-shared-data`. `apksim compat app.apk` reports both before you launch: see [Check an APK before launch](devices-and-launch-options.md#check-an-apk-before-launch).

### Can CI run Android UI tests without /dev/kvm?

Yes. The headless Linux image, `ghcr.io/aglose/apksim`, runs Compose UI, Espresso and UiAutomator test APKs on x86_64 and arm64 runners with no emulator and no KVM: the app and the Android framework run as one process, and rendering is on the CPU. The APK needs native libraries for the runner's CPU, and CI should pin an image version, because a new release can change how apps are translated. See [Instrumented tests](instrumented-tests.md) and [Linux and Docker](linux-and-docker.md).

## Next steps

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Overview</div>
**Explore all features**

See everything apksim supports and when to choose it over an emulator.

<div class="sim-card-link" markdown>[Features →](features.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Honest boundaries</div>
**Read the limitations**

Check what is simulated, native library rules, and how to audit your APK.

<div class="sim-card-link" markdown>[Limitations →](limitations.md)</div>
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">AI &amp; automation</div>
**Connect AI agents**

Let Claude or other MCP clients launch, tap, inspect diffs, and record sessions.

<div class="sim-card-link" markdown>[MCP server →](mcp.md)</div>
</div>
</div>
