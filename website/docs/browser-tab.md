---
description: "Run an Android APK in a browser tab with apksim serve: each tab streams its own instance, with sound and device controls, for people who have no Android tools."
title: "Run an Android app in a browser tab"
---

# In a browser tab

```bash
apksim serve --apps builds/            # http://localhost:8080/: pick an APK (or upload one) and use it in the tab
apksim serve --bind 0.0.0.0 --token token.txt --apps builds/   # for others: they open /?token=... once
```

This is for people without Android tools. Each tab runs the APK in its own instance on the server and streams its
screen; clicks, drags, the wheel and the keyboard go back as touches and keys. [docs/serve.md](serve.md) is the
full guide.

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

See [docs/serve.md](serve.md) "Shared sessions".

## Two builds side by side, and pull request previews

`/?compare=BASE_ID,NEW_ID` starts a session for each build, sends every tap, drag, key and device control to both,
and shows a third screen marking the pixels that differ.

`scripts/pr-preview.py` and the `.github/actions/preview` Action put a pull request's build on a server and keep one
comment on the pull request with its preview and compare links. Added apps can expire (`ttl`). See
[docs/pr-preview.md](pr-preview.md).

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
