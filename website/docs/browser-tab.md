---
description: "Try an Android APK in a browser tab: the hosted sample with nothing to install, a Google Play build on your own Mac, or apksim serve for your team."
title: "Try an Android APK in your browser with apksim"
---

# Run an Android APK in a browser tab

apksim runs an unmodified Android APK as one process, with no emulator, and streams its screen to a browser tab;
clicks, drags, the wheel and the keyboard go back as touches and keys. There are three ways to do it: try the hosted
sample on this site, run your own or a Google Play build on your own Apple Silicon Mac, or host your APKs with
`apksim serve` for people who have no Android tools.

| | What runs | Where it runs | What you need |
|---|---|---|---|
| [The hosted sample](#try-the-hosted-sample) | The sample APK only | Cloud Run, up to five minutes | A browser |
| [On your own Mac](#run-a-google-play-build-on-your-own-mac) | The sample, an app from a Play-installed device, or your own Play Console build | Your Apple Silicon Mac | apksim 0.89.0 or later, Python 3.9+ |
| [Your own server](#host-your-own-apks-for-teammates) | The APKs you give it | Your Mac, or a Linux host with the Docker image | apksim; a token before anyone else can open it |

## Try the hosted sample

[Open the playground](site-assets/playground/index.html) and choose **Run live APK**. Nothing is installed. The real
Android sample app (ComposeApp) starts in a session of its own on Cloud Run and streams to the tab: tap, drag, type
with a physical keyboard, change the theme or rotate the device. **Stop** returns to the preview.

- **Before you click**, the page shows a preview of the sample that runs in your browser. Only the click opens the
    live session.
- **During startup**, the phone shows progress as your browser connects to a Docker container on Cloud Run,
    apksim launches the sample APK and the first frame arrives. If the container does not respond, the page tries
    once more. You can choose **Stop** at any point.
- **Limits:** a session ends after a minute without input, five minutes in total or 48 MiB of streamed frames.
- **Sample only:** only the bundled sample runs on this service. It takes no uploads and runs no other APK.
- **Sample data only:** your input goes to the remote app, so enter nothing real.
- **When it is not available** (the monthly budget is used up, all sessions are busy or the connection fails), the
    preview stays, with a link to install apksim locally.

## Run a Google Play build on your own Mac

The same [playground page](site-assets/playground/index.html#play) has a form, "Run locally on your Mac". It needs
an Apple Silicon Mac with Python 3.9+ and either Docker for **Play link** or [apksim](quickstart.md) 0.89.0+
for the other sources. Choose a source, copy the launch command and paste it into Terminal. The app opens
in a local browser tab through `apksim serve`.

| Source | What the helper does | What it needs |
|---|---|---|
| **Sample APK** | Downloads the sample APK of the latest apksim release from GitHub | Nothing more |
| **Play link** | Tries a browser download for supported links. For manual import, select an ARM64 APK, unencrypted APKM or XAPK from APKMirror or APKPure. The helper checks each APK’s package and signing certificate, then starts a local Docker session | Docker, Python 3.9+, Java and Android SDK Build Tools (`apksigner` and `aapt2`). No device or local apksim installation required |
| **Play device** | Copies the app's APK and its splits over adb from an Android device you control. Android must list Google Play as the app's installer. It installs nothing on the device and copies no app data | `adb` on the `PATH`, and the device connected and authorized |
| **Play Console** | For your own published app: downloads a signed universal APK, by package name and bundle version code, from the Play Developer API | [Publisher access](https://developers.google.com/android-publisher/getting_started), [Application Default Credentials](https://cloud.google.com/docs/authentication/application-default-credentials) with the Android Publisher scope, and `google-auth[requests]` in a Python virtual environment |

**Paste a link on your Mac.** For a local paste-only window, download `apksim-play.py` from the playground,
install Chrome and run these commands in the download directory. The first two commands are one-time setup.

```bash
python3 -m venv .play-env
.play-env/bin/python -m pip install playwright
.play-env/bin/python -I apksim-play.py browser
```

Paste the Google Play listing for 1Password. It is the first supported automatic download. The helper
opens the APKMirror release in a fresh Chrome profile, waits for any manual checks and tries the download
button. It caches only the exact 8.12.42 ARM64 bundle under `~/Library/Caches/apksim-play` and rechecks
the hash and every APK signature on reuse. If the provider blocks automation, download the bundle yourself
and select it in the file chooser. For other apps use **Play link** on the website with the publisher’s fingerprint.

For **Play link**, only use downloads you trust and have permission to run. Compare against the publisher’s
SHA-256 signing certificate fingerprint, obtained independently of the mirror. The form includes the fingerprint
from [1Password’s published association](https://1password.com/.well-known/assetlinks.json) for its Android app.
Use sample data only. Docker runs locally and exposes the simulator on loopback. The offline profile simulates
loss of connectivity but does not block all native network traffic. The helper checks the default Docker image for the JNI class
loader fix needed by the 1Password bundle before launching. Until an image with that fix is published,
the default Play link command stops before launch. To test a local build, set `APKSIM_PLAY_IMAGE` to its Docker tag.

For an APK file you already have, such as your own debug build, you need no helper: run the first command under
[Host your own APKs for teammates](#host-your-own-apks-for-teammates) with the file in the folder, or upload it in
the tab.

**What the command does.** It downloads the helper, `apksim-play.py`, from this site to a temporary file, checks its
SHA-256 and runs it; a mismatch stops with a request to reload the playground and copy the command again. The
playground also has the Python file as a download and a link to its source, to read before you run it. The helper
puts the launch copy in a temporary folder, starts `apksim serve` on loopback, on a port the system picks and for one session
at a time, and opens its one app in your browser. Keep Terminal open. Ctrl+C stops the server and removes the
helper's temporary files; apksim's usual caches remain.

**What stays on your Mac.** The site never receives an APK or a credential:

- The form sends nothing. The page builds the command in your browser, and of what you type only a checked package
    name (given as such or in a Google Play link), signing fingerprint or version code go into it. Opening a mirror link shares the app selection with that site.
- The command's one request to this site is the download of the helper. The helper then fetches the sample from
    GitHub, reads your selected file and pulls a Docker image, talks to your device over adb, or calls the Play Developer API from your Mac.
- Play Console credentials are read on your Mac, as Application Default Credentials, and used only for the calls to
    the Play Developer API. The helper removes `GOOGLE_APPLICATION_CREDENTIALS` from the simulator's environment
    before it starts the app.

A Google Play listing alone gives no APK download and no guarantee of safety, and the helper's check of a device's
recorded installer is a filter, not a safety check. Only run apps you trust and have permission to use. Some apps
need Google services that apksim does not have ([Limitations](limitations.md)).

## Host your own APKs for teammates

```bash
apksim serve --apps builds/            # http://localhost:8080/: pick an APK (or upload one) and use it in the tab
apksim serve --bind 0.0.0.0 --token token.txt --apps builds/   # for others: they open /?token=... once
```

This is for people without Android tools. Each tab runs the APK in its own instance on the server and streams its
screen; clicks, drags, the wheel and the keyboard go back as touches and keys. The server is a Mac, or a Linux host
running the Docker image ([Linux and Docker](linux-and-docker.md)). [The apksim serve page](serve.md) is the
full guide. With [Beam](beam.md) (`--allow-beam`), a visitor on an Apple Silicon Mac who has apksim installed runs the build
behind the same link on their own machine, with no server session.

## What an `apksim serve` tab gets

The rest of this page describes `apksim serve`, which the local path above uses too. The hosted sample has its own
limits, listed above.

- **The stream:** JPEG frames, or H.264 (VP9 from a Linux host) where the browser decodes it, sent only when the screen changes. Once the
    screen settles, an H.264 stream's last frame is followed by a lossless picture of it, so text and thin colored lines at rest
    are as sharp as in the Mac window. A tab that decodes slower than the app draws gets fewer frames, not freezes. The frames carry the system bars, as the Mac
    window draws them: the clock, Wi-Fi and battery, and the gesture handle, or with `--nav-bar buttons` Back, Home
    and Recents, which act when pressed.
- **Sound:** the "Sound" box plays the app's sound in the tab, as Opus (about 100-140 kbit/s) where the browser
    decodes it with WebCodecs, as 16-bit PCM (about 1.9 Mbit/s) otherwise, in step with the picture.
- **Controls:** Back, Home, rotation, dark mode, device type, text size, locale and deep links are buttons. "Copy
    link" gives a URL that opens the same app in the same settings.
- **Speed:** on a Mac a session's first frame comes in 0.2-0.4 s, a tap shows in ~30 ms on the same machine, and
    animations stream at up to 120 fps.
- **Access:** loopback only, unless a token is set.
- **Engine:** `apksim serve --engine art` runs the apps in the ART engine, which executes the APK's own code
    without Robolectric. The tab works the same; a session starts in about a second.
- **Sessions:** a session ends when its tab closes or after 10 minutes idle, and its app data is erased. If the
    server keeps sessions (`--keep-max N`) and the session named a key (`keep=KEY`), the next session with that key
    starts signed in where the last one left off.
- **App restarts:** an app that restarts its own process (a developer screen switching a flag or backend, say) is
    launched again for the same tab, in the same data slot, with the inspector's rules and the tab's `logcat` setting
    kept (`/ws?keeprules=0` drops the rules). The app option `--no-relaunch-on-exit` ends the session
    instead ([App restarts](restart.md)).

## For a page that drives the stream itself

- Mute audio, blank video and change animation speed in a running session (`audio`, `video`, `animscale`;
    docs/serve.md).
- Push a file into the app's storage (`POST /api/sessions/ID/files?path=`).
- Save a flight recording and download it, when the server runs with `--allow-rec`.
- Sign the app in with a test account the page keeps: `autofill fill FIELDS` finds each field by the text a person
    reads for it, not by where it is on screen, fills it and presses the button; `autofill` says when it is done, and
    `tap-text TEXT` taps a link on the way (docs/serve.md "Signing in with a page's saved values"). The values are never
    logged.

## Many people watching one session

With `--allow-share`, or after `POST /api/share?allow=on` on a running server, a session's tab has "Copy view-only
link". Whoever opens it sees that screen live, without the server's token, and can press nothing. The link dies with
the session, or when sharing is turned off.

The server sends the same encoded frames to every viewer, so it does not encode again per viewer:

- 1,000 viewers on the same Mac got 60-120 fps;
- 1,500 on another machine got every frame of a 9 fps stream;
- at 2,000 the server's 1 Gbit/s link was nearly full and they fell behind.

See [the apksim serve page](serve.md) "Shared sessions".

## Two builds side by side, and pull request previews

`/?compare=BASE_ID,NEW_ID` starts a session for each build, sends every tap, drag, key and device control to both,
and shows a third screen marking the pixels that differ.

`scripts/pr-preview.py` and the `.github/actions/preview` Action put a pull request's build on a server and keep one
comment on the pull request with its preview and compare links. Added apps can expire (`ttl`). See
[the pull request previews guide](pr-preview.md).

## Reports, the network inspector and forwarding

The report button and the inspector are off by default, and forwarding reaches only targets that were allowed.

- **Report button (`--allow-rec`):** packs a recording, the device's settings and a note into one zip. With
    `--issue-url` it opens an issue in the reviewer's own browser.
- **Network inspector (`--inspect-network`):** a panel lists the app's requests as they happen, and can rewrite a
    response or merge a JSON patch into a real one. `--inspect-network optional` (and
    `apksim beam config inspect-network optional`) gives it only to a session that asks. A tab may also send
    `network failures` for the app's failed requests so far, with or without the inspector (a request that failed on
    one of a host's addresses and connected on the next, such as IPv6 on a machine without an IPv6 route, is not
    counted). On `apksim beam` a session
    on a real phone gets the inspector through the phone's proxy setting, where the Mac's owner allows it
    (`apksim beam config devices-inspect on`; docs/beam.md "The inspector on a device").
- **Forwarding:** a page can forward chosen requests to another server. On `apksim beam` the Mac's owner lists the
    allowed targets with `apksim beam config forward-allow URL_PREFIX` and the agent sends them, so a backend on that
    Mac's loopback works (docs/beam.md "Forward rules").
