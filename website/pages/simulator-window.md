---
description: "The Android simulator window on a Mac: resize it like a freeform window, switch devices, skins and foldables, and set dark mode, locale, location and network."
title: "The Android simulator window on a Mac"
---

<div class="sim-hero" markdown>
<div class="sim-hero-copy" markdown>

# The simulator window

<p class="sim-lead">Drag any edge to resize the app's display in dp, just like a freeform Android window. Adaptive layouts — window size classes and <code>BoxWithConstraints</code> — respond live as you drag.</p>

Activities receive the exact configuration change they would on a device: they recreate, or resize in place if they declare `screenSize` in `configChanges`. With a [skin](using-skins.md) active, the window locks to the frame's proportions and scales via the **Window** menu.

<div class="sim-pills">
<span class="sim-pill">Live freeform resize</span>
<span class="sim-pill">Up to 120 fps</span>
<span class="sim-pill">Skins &amp; foldables</span>
<span class="sim-pill">Native macOS menus</span>
</div>

</div>
<div class="sim-hero-visual" markdown>
<figure class="sim-shot sim-shot--phone" markdown>
![ComposeApp running inside a Galaxy S25 device skin](site-assets/win-skin.png){ width=1174 height=2424 }
<figcaption>Galaxy S25 skin</figcaption>
</figure>
<figure class="sim-shot sim-shot--fold" markdown>
![ComposeApp running unfolded on a Pixel 10 Pro Fold](site-assets/win-fold.png){ width=2234 height=2304 }
<figcaption>Pixel 10 Pro Fold</figcaption>
</figure>
</div>
</div>

## Find a running instance {#canvas}

Mac launches start in the **apksim canvas** by default. Click the stack icon in the menu bar to see your running apps. By default, only the simulator hosting the menu shows a live preview. The others say **Preview off** and still support Show and Hide. The number beside the icon counts the simulators. Scroll to see more runs.

- **Show** brings a simulator forward and tucks the others away. Click anywhere in its row, including the preview.
- **Hide** returns that window to the canvas. You can also use the red close button or **Window → Return to Canvas** (⌘W).
- **Hide All** puts all the windows away. Apps keep running while hidden.
- **Close** quits a simulator without showing it, as ⌘Q does in its window. It doesn't ask first. The menu stays open so you can close several, unless you close the simulator that hosts it. Then click the icon again, which another simulator takes over.

Previews update up to five times a second while the canvas is open. They show the app display without the Mac window, device skin or permission sheets. Open the window to interact with the app.

An exclamation mark in the menu bar and a “Waiting for input” label on the row mean a prompt is waiting. Choose that instance to answer it or use the control channel. Permission, biometric and file picker sheets wait for you to show the window.

Each row shows the APK, the device, the process ID and where the launch came from:

- the **session's name**, as in the coding agent that launched it
- the **harness and agent**, such as T3 Code · Claude Code
- the **model** the session last used

apksim recognizes T3 Code, Codex, Claude Code and Cursor from their environment variables when available. For Claude Code and Codex, also inside T3 Code, it looks up the session's name and model each time you open the menu, in the files the agent keeps on your Mac. A row leaves out what it can't find. A launch by a subagent shows the main session's model. Without a session name, a short thread or session suffix distinguishes simultaneous runs. Unrecognized launches say **Local**.

Find control ports separately with `scripts/ctl.py list` in a checkout. You can give any run a label of your own, which the row shows as well.

```bash
APKSIM_OWNER="Checkout flow" apksim app-debug.apk
```

The menu runs in one of the instances and uses local messaging within your Mac login session. Session names and models go over it too, once you have opened the menu. Keep sensitive details out of the labels. Labels describe the launch. They grant no control rights and don't change when another tool connects. A simulator from an older build shows only its label and has no Close button. Much older builds use a separate menu.

**Preview privacy.** The first simulator usually hosts the menu. If it quits, another running simulator takes over. With the default `local` setting, each simulator can display its own frames while hosting and never sends them to another process.

To let a specific run share its preview with another simulator hosting the menu, opt in when starting that run. Setting this on the host alone can’t enable previews for other runs.

```bash
APKSIM_CANVAS_PREVIEW=1 apksim app-debug.apk
```

Only opt in if you trust other processes under your Mac account. Another process could impersonate the menu and request shared frames without macOS Screen Recording permission. The menu keeps images in memory and discards them when closed. Use `APKSIM_CANVAS_PREVIEW=0` to disable even the local preview for a run.

Use `--headless` to skip the menu and window entirely, or `--window front` to open a standalone window immediately. A saved [window mode](devices-and-launch-options.md) still applies. Instrumented tests stay headless unless you explicitly pass `--window MODE`. Use `--window canvas` to put a test viewer in the menu.

## Menus

Every common device action lives in the macOS menu bar with a keyboard shortcut. Click a menu below to jump to its commands.

<nav class="mac-menubar" aria-label="Simulator menus">
<span class="mac-menubar-app">apksim</span>
<a href="#menu-file">File</a>
<a href="#menu-device">Device</a>
<a href="#menu-features">Features</a>
<a href="#menu-window">Window</a>
<a href="#menu-debug">Debug</a>
</nav>

### File {#menu-file}

<div class="menu-showcase" markdown>
<div class="mac-menu">
<div class="mac-menu-title">File</div>
<div class="mac-row"><span>Save Screen</span><span class="mac-keys"><kbd>⌘</kbd><kbd>S</kbd></span></div>
<div class="mac-row mac-row--highlight"><span>Save Screen with Skin</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⌥</kbd><kbd>S</kbd></span></div>
<div class="mac-row"><span>Record Screen</span><span class="mac-keys"><kbd>⌘</kbd><kbd>R</kbd></span></div>
<div class="mac-row"><span>Save Replay <small>(flight recorder's last minutes)</small></span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>S</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Show Screenshots and Recordings</span><span class="mac-keys"></span></div>
</div>
<div class="menu-preview" markdown>
<figure class="menu-preview-frame menu-preview-frame--skin" markdown>
![Screenshot saved with the Galaxy S25 device frame around the screen](site-assets/win-skin.png){ width=1174 height=2424 loading=lazy }
</figure>
<div class="menu-preview-meta" markdown>
**Save Screen with Skin** composites the app's live pixels inside the active device frame and corner mask. Captures are saved to `work/screenshots` (or `~/Library/Application Support/apksim/screenshots` in a release).
</div>
</div>
</div>

### Device {#menu-device}

<div class="menu-showcase" markdown>
<div class="mac-menu">
<div class="mac-menu-title">Device</div>
<div class="mac-row mac-row--highlight">
<div><span>Device Type</span><div class="mac-sub">Phone, Foldable, Tablet, Desktop, TV, Pixel 10 Pro Fold, Galaxy S25 / S25+ / S25 Ultra / A56, Galaxy Z Fold7 / Flip7 / TriFold</div></div>
<span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>1–9</kbd> <span class="mac-chev">▸</span></span>
</div>
<div class="mac-row">
<div><span>Skin</span><div class="mac-sub">None and every stored skin</div></div>
<span class="mac-keys"><span class="mac-chev">▸</span></span>
</div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Fold / Unfold</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>F</kbd></span></div>
<div class="mac-row"><span>Rotate Left / Right</span><span class="mac-keys"><kbd>⌘</kbd><kbd>←</kbd> <kbd>→</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Back</span><span class="mac-keys"></span></div>
<div class="mac-row"><span>Home</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>H</kbd></span></div>
<div class="mac-row"><span>Lock</span><span class="mac-keys"><kbd>⌘</kbd><kbd>L</kbd></span></div>
<div class="mac-row"><span>Volume Up / Down</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⌥</kbd><kbd>=</kbd> <kbd>-</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Software Keyboard</span><span class="mac-keys"><kbd>⌘</kbd><kbd>K</kbd></span></div>
<div class="mac-row"><span>Status Bar / Navigation Bar</span><span class="mac-keys"></span></div>
</div>
<div class="menu-preview" markdown>
<figure class="menu-preview-frame menu-preview-frame--fold" markdown>
![ComposeApp running on an unfolded Pixel 10 Pro Fold](site-assets/win-fold.png){ width=2234 height=2304 loading=lazy }
</figure>
<div class="menu-preview-meta" markdown>
Switch form factors on the fly — from compact phones to tablets, desktops, TVs, and animated foldables with real hinge angles and `FoldingFeature` bounds.
</div>
</div>
</div>

### Features {#menu-features}

<div class="menu-showcase" markdown>
<div class="mac-menu">
<div class="mac-menu-title">Features</div>
<div class="mac-row mac-row--highlight"><span>Dark Appearance</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>A</kbd></span></div>
<div class="mac-row mac-row--highlight"><span>Larger, Smaller &amp; Default Text</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>=</kbd> <kbd>-</kbd> <kbd>0</kbd></span></div>
<div class="mac-row"><span>Language and Region…</span><span class="mac-keys"></span></div>
<div class="mac-row">
<div><span>Location</span><div class="mac-sub">None, Custom Location…, City Run, City Bicycle Ride, Freeway Drive</div></div>
<span class="mac-keys"><span class="mac-chev">▸</span></span>
</div>
<div class="mac-row">
<div><span>Fingerprint</span><div class="mac-sub">Enrolled, Matching Finger, Non-matching Finger</div></div>
<span class="mac-keys"><kbd>⌘</kbd><kbd>⌥</kbd><kbd>M</kbd> <kbd>N</kbd> <span class="mac-chev">▸</span></span>
</div>
<div class="mac-row">
<div><span>Network</span><div class="mac-sub">Online, Offline, 3G, Lossy, Wi-Fi, Mobile Data</div></div>
<span class="mac-keys"><span class="mac-chev">▸</span></span>
</div>
<div class="mac-row">
<div><span>Camera</span><div class="mac-sub">Off, Test Pattern, Image File…</div></div>
<span class="mac-keys"><span class="mac-chev">▸</span></span>
</div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Open URL…</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>O</kbd></span></div>
</div>
<div class="menu-preview" markdown>
<figure class="menu-preview-frame menu-preview-frame--screen" markdown>
![ComposeApp with Dark Appearance and 1.25x Larger Text enabled](site-assets/win-dark-type.png){ width=822 height=1782 loading=lazy }
</figure>
<div class="menu-preview-meta" markdown>
Toggle **Dark Appearance** (`⌘⇧A`) and scale **font size** (`⌘⇧=`) live without restarting the app. Simulate routes, biometrics, throttled networks, and deep links from the same menu.
</div>
</div>
</div>

### Window {#menu-window}

<div class="menu-showcase">
<div class="mac-menu">
<div class="mac-menu-title">Window</div>
<div class="mac-row"><span>Minimize</span><span class="mac-keys"><kbd>⌘</kbd><kbd>M</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row mac-row--highlight"><span>Actual Size</span><span class="mac-keys"><kbd>⌘</kbd><kbd>1</kbd></span></div>
<div class="mac-row"><span>Fit Screen</span><span class="mac-keys"><kbd>⌘</kbd><kbd>3</kbd></span></div>
<div class="mac-row"><span>Zoom In / Out</span><span class="mac-keys"><kbd>⌘</kbd><kbd>=</kbd> <kbd>-</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row"><span>Float on Top</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⌥</kbd><kbd>T</kbd></span></div>
</div>
<div class="menu-preview menu-preview--zoom">
<div class="zoom-diagram" aria-hidden="true">
<div class="zoom-box zoom-box--sm"><span>Fit</span><kbd>⌘3</kbd></div>
<div class="zoom-box zoom-box--md"><span>Actual</span><kbd>⌘1</kbd></div>
<div class="zoom-box zoom-box--lg"><span>Zoomed</span><kbd>⌘=</kbd></div>
</div>
<div class="menu-preview-meta">
Zooming scales the window on your Mac's display without changing the Android device's resolution or density in dp. <strong>Float on Top</strong> keeps the window above other apps' windows (<code>--float-on-top</code> at launch, <code>APKSIM_FLOAT_ON_TOP=1</code> for every launch).
</div>
</div>
</div>

### Debug {#menu-debug}

<div class="menu-showcase" markdown>
<div class="mac-menu">
<div class="mac-menu-title">Debug</div>
<div class="mac-row"><span>Slow Animations</span><span class="mac-keys"><kbd>⌘</kbd><kbd>T</kbd></span></div>
<div class="mac-row"><span>Simulate Memory Warning</span><span class="mac-keys"><kbd>⌘</kbd><kbd>⇧</kbd><kbd>M</kbd></span></div>
<div class="mac-sep"></div>
<div class="mac-row mac-row--highlight"><span>Show Layout Bounds</span><span class="mac-keys"></span></div>
<div class="mac-row"><span>Show Taps</span><span class="mac-keys"></span></div>
<div class="mac-row"><span>Accessibility Audit</span><span class="mac-keys"></span></div>
</div>
<div class="menu-preview" markdown>
<figure class="menu-preview-frame menu-preview-frame--screen" markdown>
![ComposeApp in dark appearance with Show Layout Bounds enabled showing red and blue bounds overlays](site-assets/win-layout-bounds.png){ width=822 height=1782 loading=lazy }
</figure>
<div class="menu-preview-meta" markdown>
**Show Layout Bounds** draws Android's layout and clip bounds over Views and Compose nodes. Pair with **Slow Animations** (`⌘T`) to inspect transitions frame by frame.

**Show Taps** puts a spot under each finger while it touches the screen, as Developer options' "Show taps" does on a device: your clicks, two-finger gestures and scripted input alike. Apps read `show_touches` as `1` while it is on. The spots are drawn above the app, so apksim's screenshots (`shot`) and recordings and what the app receives stay unchanged; a macOS capture of the window shows them. The same switch is `debug taps on|off`, `adb shell settings put system show_touches 1` or `--setting system:show_touches=1`, and it is not kept for the next launch.
</div>
</div>
</div>

## Input

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Multi-touch</div>
**Pinch & two-finger pan**

Hold <kbd>⌥ Option</kbd> and drag to pinch around the centre of the screen. Hold <kbd>⌥ Option</kbd> + <kbd>⇧ Shift</kbd> and drag to pan with two fingers.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Trackpad</div>
**Native gestures**

Mac trackpad pinch and rotate gestures map directly to Android two-finger touch events.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Keyboard</div>
**Full Android key events**

Typing sends Android `KeyEvent`s, including `Control` shortcuts and hardware navigation keys.
</div>
</div>

## System UI

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">System bars</div>
**Status bar & gesture handle**

Drawn over the app whenever the device has them (`--status-bar`, `--nav-bar`, `bars`) and the app hasn't hidden them via `WindowInsetsController.hide` or legacy fullscreen flags. Sessions in a browser tab (`apksim serve`, `apksim beam`) get them drawn into their frames too.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Immersive mode</div>
**Edge swipes**

Swiping in from an edge reveals hidden system bars just as on a device — transiently in immersive-sticky mode.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Prompts & alerts</div>
**Sheets & banners**

By default, permission requests and biometric prompts appear as Mac sheets. Notifications appear as banners.
Starting with 0.108.0, apps can open Settings for overlay access and accessibility services, and you can use
[`--permissions screen`](devices-and-launch-options.md) to capture runtime permission dialogs in screenshots and recordings.
</div>
</div>

## The Mac

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Clipboard</div>
**Two-way sync**

The Android clipboard stays in sync with your Mac's pasteboard in both directions.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Outbound links</div>
**Browser & Mail**

`http(s)` and `mailto` intents open directly in your Mac's default browser and mail app. A picture or PDF the app asks another app to show opens in your Mac's viewer. Beam and headless sessions (including apps in `apksim os`) do not launch the viewer.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">System panels</div>
**Share sheet & file picker**

Android sharing opens the macOS share menu, and document or photo pickers open the native macOS file panel. An app that asks for a folder or for a place to save a file gets a chooser over its own screen, with the folders of the simulated device's `/sdcard`; it cannot be given a folder of your Mac. From a script, answer with `pick` (`pick /sdcard/My Trips`, or `pick` alone to save under the suggested name in Download).
</div>
</div>
