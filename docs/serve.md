# apksim serve: an APK in a browser tab

`apksim serve` lets someone with no Android tools try a build: they open a link, pick or upload an APK, and use the
app in their browser. apksim runs the app; the browser shows its screen and sends input. One build gets a link
anyone with the token can open, so QA, PMs and designers can try a pull request's APK without Android Studio or an
emulator.

This page is the spec, then how it is built, then what was measured.

## Spec

### Command

```
apksim serve [--port N] [--bind ADDR] [--token FILE] [--max N] [--idle SECONDS] [--rejoin-grace SECONDS] [--apps DIR|FILE]...
             [--max-upload MB] [--max-push MB] [--allow-rec] [--allow-logcat] [--no-shell] [--issue-url TEMPLATE] [--inspect-network [optional]] [--inspect-max-rules N] [--inspect-forward-allow URL_PREFIX]... [--quality Q] [--bitrate KBPS] [--codec auto|vp9|h264|jpeg] [--in-flight N] [--no-network]
             [--allow-origin ORIGIN]... [--warm auto|on|off] [--warm-standby 0|1] [--core-dumps] [--move-shared-data] [--trust-proxy]
             [--public-origin URL] [--base-path /PATH] [--device-size NAME=WxH@DENSITY]... [--skins DIR]...
             [--allow-beam] [--beam-port N] [--offer-install] [--keep-max N] [--keep-days N] [--allow-share] [--max-viewers N]
             [--engine apksim|art]
```

- `--port` (default 8080) and `--bind` (default `127.0.0.1`). Binding anywhere but loopback needs `--token`, or
  serve refuses to start.
- `--token FILE`: a shared secret, read from the file (first line). With it, every request must carry it: the page
  is opened once as `/?token=...`, which sets an HttpOnly cookie and redirects to strip it from the URL; scripts use
  `Authorization: Bearer ...`.
- `--max N` (default 4): sessions at once. One more gets "all N sessions are busy".
- `--device-size NAME=WxH@DENSITY` (repeatable): a named device size besides the built-in ones, for an app built for one
  fixed panel (`--device-size hd720=1280x720@1.5` is 1920x1080 px). `WxH` is in dp (160-4096 a side), density a scale
  factor (0.75-4; 1, 1.5, 2, 3; 2 if left out), at most 4096 pixels a side; the name is lower case (`[a-z][a-z0-9-]*`) and
  not a built-in one. The page's Device menu lists each (`GET /api/devices`), and `/ws?device=NAME` and the tab's
  `device NAME` accept it. `device` stays a checked name: a size spelled out by a client, or any other name, is refused
  (`/ws` falls back to the app's default device, else the phone; a command is answered `r refused`).
- `--engine apksim|art` (default `apksim`): what runs the apps. With `art` every session runs in the ART engine
  (docs/art.md); a catalog line's own ` -- --engine art` chooses it for that app alone. The tab has the same stream, sound, controls,
  skins, links, sign-ins and network inspector. Not there yet: a warm standby (a first frame takes about 1.1 s), and H.264 and Opus on a
  server that is not a Mac (JPEG and PCM there). A [local beam agent](beam.md#local-pages-with-art)
  chooses its engine independently with `apksim beam --engine art`.
- `--skins DIR` (repeatable): more folders of skins (docs/skins.md), searched after the store (docs/skins.md "Where skins are",
  `APKSIM_SKINS_DIR`) and `APKSIM_SKINS`. See "Skins" below.
- `--idle SECONDS` (default 600): a session with no input for that long is stopped and its tab told so.
- `--rejoin-grace SECONDS` (default 15, at most 120, 0 for none): how long a session whose tab armed a hold outlives
  its closed socket for the reloaded page to take it back ("Rejoining after a reload"). `apksim beam` takes it too.
- `--apps`: the catalog. A folder lists its `*.apk` files; a file lists one APK per line, a path or an `https://`
  URL (downloaded once, at first use), optionally followed by a display name and then ` -- ` and launch options of
  that app's own (below). Repeatable. For example:

  ```
  builds/app-debug.apk Debug build -- --activity .DebugLauncherActivity --build MODEL=Pixel_9
  https://ci.example.com/artifacts/app.apk Nightly -- --setting global:onboarding_done=1
  ```
- `--max-upload MB` (default 300): uploads larger than this are refused before they are stored.
- `--max-push MB` (default 16, at most 32): the largest file a tab may push into its app (below); a session takes 64 MB
  of them in all.
- `--allow-rec`: a tab may use the flight recorder (below). Off by default: a recording holds the app's network calls
  and logs. (`apksim beam` always allows it: the instance is the visitor's own.)
- `--allow-logcat` (issue 554): a tab may send `logcat on|off`, or open its socket with `/ws?logcat=1`, and the app's own
  `android.util.Log` lines (Timber, OkHttp's logging interceptor...) then go to the session's log (`GET
  /api/sessions/ID/log`), as `logcat on` on the control port does. Off by default: the log may hold what the app logs
  about its user. Without it the message is answered `r refused: logcat (...)`. The `i` message says `"logcat": true|false`.
  `apksim beam` always allows it (the log is read on the visitor's own Mac, `GET /beam/sessions/ID/log?key=`).
- `--issue-url TEMPLATE` (with `--allow-rec`) and `--inspect-network`: the page's report button opens a prefilled new-issue page, and a
  tab sees the app's HTTP(S) exchanges and may answer or slow a URL (docs/pr-preview.md "Report button and network inspector").
  Off by default: the second shows the app's traffic. `--inspect-network optional` allows it per session instead: only a tab
  that starts with `/ws?...&inspect=1` runs the inspector (and its network engine; the others run none, as with the flag left out), so
  a site that embeds serve can offer it to the one person looking at traffic. A session's `i` message says `"inspect"` (this session has
  it) and `"inspectAllowed"` (the server would give it one), so a page offers the switch only where it works; a session started
  without it stays without it, and the page starts a new one to switch. With plain `--inspect-network` the inspector is the default and a
  tab may decline it with `/ws?...&inspect=0` (issue 389: no network engine for that session; `i` then says `"inspect": false`). `--inspect-max-rules N` (32; 1 to 256) is how many rules a session takes.
  `--inspect-forward-allow URL_PREFIX` (repeatable) lets a tab's rule forward matched requests to an upstream under that prefix.
  An inspector-only socket (issue 497): `/ws?inspect=SESSION` (same token and origin rules as the session's own socket) is a second
  WebSocket for the running session's inspector alone, so a page can put the inspector in a window of its own (its own renderer
  process) and a burst of exchanges no longer queues in front of the stream's acks. It gets the exchanges the instance remembers on
  connect, then `n e {json}` live, and may send `inspect rule ...` and `inspect detail ID`, answered to it as `n r ...`; anything else
  is `r refused`, no frame is ever sent to it and it counts as no viewer (4 at most a session). Its messages go out on a thread
  of its own, so a stalled inspector window never holds up the tab's replies or pings; one 2,000 messages behind is dropped. The tab's own
  socket still gets the `n` messages too, unless it sends `inspect watch off` (issue 498), which mutes them there; `inspect watch` is the
  tab's own and refused on this socket, which always gets each exchange as it comes. On serve the token is the only
  boundary, as for `/api/sessions/ID/log`: whoever has it may open the inspector of any running session. Closing it leaves the session; the
  session ending sends it `e {...}` and `x TEXT` as the tab gets them, and closes it. On `apksim beam` the same route is
  `/ws?inspect=SESSION&key=KEY` on the agent (the key is the `f` message of the session's own socket, and the page's origin must be
  the session's), as for its files and log. Checked by `scripts/inspector-check.py` on serve; the agent's route is not run yet.
- `--network-host-allow ADDR[:PORT]` (repeatable; issue 429) lets an app's launch options (a catalog line's ` -- `, a URL add's
  `options`) carry `--network-host HOST=ADDR[:PORT]`, pointing one of the app's hosts at another server (a preview
  deployment, a machine of the developer's), and only to an address listed here: none by default, so a page cannot aim an
  instance at the server's own network. An entry without a port covers every port (and keeping the app's own); a name is
  matched as written, not resolved; IPv6 goes in brackets. At most 8 mappings an app. `--network-trust inline:BASE64`
  (the certificate's PEM or DER, one to four certificates, 12,000 characters at most; never a file path) is the
  server's certificate for such a host. Both are described in docs/network.md; `scripts/check-host-allow.sh` checks the rules.
- `--keep-max N` (default 0: none) and `--keep-days N` (default 14): kept sessions (below). At most N apps' data kept
  in all, the least recently used dropped first, and any not used for `--keep-days` deleted (checked hourly and at start).
  Off by default: kept data outlives the session it came from. One server per state folder keeps sessions (a lock on
  `serve/kept/.lock`, taken once its port is bound); another started on the same folder keeps none and deletes none
  (its tabs are told `off`), and a server with `--keep-max 0` never touches what was kept.
- `--allow-share` and `--max-viewers N` (default 100, at most 10000): view-only links to a running session ("Shared
  sessions", below). Off by default. Each viewer holds a socket (a file descriptor) for as long as it watches, outside
  the 128-connection limit, so a large `--max-viewers` times `--max` sessions needs the process's descriptor limit
  (`ulimit -n`) to allow it.
- `--quality Q` (default 80): the JPEG quality of the stream.
- `--bitrate KBPS` (default 4000): the H.264 stream's bit rate (see "Stream"). When left at the default on `serve`,
  the server adapts the bit rate to the link (ramping from 4000 up to 16000 kbps on fast links, stepping down to
  1000 kbps under congestion) in place without forcing keyframes; passing `--bitrate` explicitly pins it. An app's
  ordinary screens use 1-2 Mbps of it; more sharpens heavy motion and new screens (measured below).
- `--in-flight N` (default 24, 1-32): the most frames in flight to a tab (below); 2 is the old fixed window. 24
  covers 120 fps on a 150 ms link, which needs 19 (8, the default before, was below that). The 1 MB byte budget
  (below) still caps the window's memory and backlog, but not its delay: on a 3 Mbit/s link 1 MB is 2.7 s of queue.
- `--codec auto|vp9|h264|jpeg` (default `auto`): `auto` lets the instance pick the best video codec the tab decodes
  (VP9 on Linux via `libvpx`, H.264 on Mac via VideoToolbox or Linux fallback); `vp9` prefers VP9, `h264` forces H.264,
  and `jpeg` always streams JPEG. In a macOS virtual machine, where VideoToolbox's low-latency H.264 session opens but
  fails every frame, the encoder falls back to an ordinary session on the first frame, so the stream is still H.264.
- `--no-network`: instances run with `--no-network` (Mac only, as for a launch).
- `--warm auto|on|off` (default `auto`): warm each APK's cache in the background (below). `auto` is on for Linux,
  where a first launch translates the app's classes, and off on the Mac, where a launch is already fast and a warm-up
  would take the standby a session wants. On Linux a warm-up never takes the standby: it launches cold.
- `--warm-standby 0|1` (default 1, on the Mac and on Linux; issue 561): keep one warm-launch standby, a JVM with the
  framework booted and no APK, for the next session start (see "Sessions"). `--warm-standby 0`, or `APKSIM_STANDBY=0`
  in serve's environment, turns it off. serve starts it at its own start, again a second after each session's first
  frame, and as a session ends, so it is refilled after every session start; while the sessions are at `--max` it
  starts none (no session could take it), and the first session to end makes room for one again. On Linux it halves
  a session's first frame or better: the test app, cache warm, 516 ms cold against 222 ms from the standby in the
  arm64 image, 1689 against 697 ms in the amd64 image under Rosetta (7 and 5 interleaved pairs). Count it in the
  pod's memory: idle, ~56 MB more of the container's (cgroup) memory in the arm64 image (~47 MB anonymous), ~105 MB
  in the amd64 one, and 0.2-0.4% of a core while it waits; four sessions and the standby fit in 1.5 GiB on arm64. It
  quits when the container's memory runs short (under a tenth of its cgroup limit and under 256 MB left), and the next
  session start is cold. In the image serve then runs under tini when it is PID 1 (the entrypoint), which reaps the
  instances standbys become: they are not serve's children. None is started while memory is already short. Stopping
  serve cleanly stops the standby it started if that one still waits (never another serve's in the same folder); one
  left by a serve that crashed or was killed quits after an hour unused, or with `apksim --stop-standbys`.
- `--core-dumps`: let a crashed instance write a core file. Off by default (instances run with
  `-XX:-CreateCoredumpOnCrash`, set through `APKSIM_NO_CORE=1`, which the launcher reads): a large app's core is
  gigabytes and a few crashes fill a volume. The JVM's crash report is kept in any case, as below.
- `--move-shared-data`: every instance (sessions and warm-ups) runs with `--move-shared-data` (macOS, experimental: a
  4 KB-aligned native library whose writable data shares a 16 KB page with its code is loaded by moving that data). An
  app may also carry it as its own launch option (below). Does nothing on Linux.
- `--allow-origin ORIGIN` (repeatable, e.g. `https://dashboard.example.com`): pages on that origin may embed serve's
  page in a frame and open its WebSockets and POSTs (see "Embedding"). Without it, nothing may frame the page.

### Sessions

- One session is one browser tab and one apksim instance: the APK, the device (phone, foldable, tablet, desktop,
  TV, xr (a headset), glasses (their screen), watch, watch-small, watch-large, the named phones and foldables such as galaxy-z-flip7: a round watch's stream has its corners cleared, and the wheel turns the crown), appearance, locale and font scale the tab asked for, and optionally a deep link opened once the app is up.
- The instance is a normal launch: `apksim --headless --fresh --no-autofill --data-slots serve --control auto
  [options] APK` (`--no-autofill`: never the owner's saved sign-ins from `work/autofill`, which would sign a visitor
  in as them; `--data-slots serve`: app data in `serve-0`, `serve-1`..., never the `default`/`instance-N` slots an
  ordinary launch keeps, which `--fresh` would otherwise empty). It is taken
  by the warm-launch standby when one is ready (serve starts one at its own start, and the next a second after each
  session's first frame and as a session ends, none while the sessions are at `--max`); with `--warm-standby 0` each
  session is a cold launch. Measured in the arm64 image (4 CPUs, the test app, its cache warm), session start to the
  tab's first frame: ~0.22 s from the standby, ~0.52 s cold (2026-12, `scripts/standby-linux-bench.py`).
- Each instance takes its own app data slot (`serve-N`), emptied first (`--fresh`), and serve deletes the slot's
  contents, with its `serve-N.device` (the slot's /sdcard and Settings values), when the session ends (the instance prints the slot as soon as it takes it, so this holds even for an app
  that never finishes starting), so one session never sees another's data through the app.
- Settings and input a tab sends before its instance is up (while the APK downloads or the app launches) are kept,
  in order, and sent once it is.
- Closing the tab while the APK downloads or the app launches ends the session too, and a stopping session counts
  against `--max` until its instance has exited.
- A session ends when its tab closes (WebSocket closed; after a grace period if the tab armed a hold, below), on `--idle`, or when the app exits (Back on its last
  activity). The instance is asked to `quit`; if it is still running 5 s later, it is killed.

### Take control from automation

In a simulator session, the **Device** card shows who has input. **Input shared** means
no one has reserved writes. Choose **Take control** and wait for **You control input**.
An agent on another control connection can still inspect the screen. A takeover cancels
queued keys, taps and gestures. Input already delivered to the app stays delivered.
Choose **Release control** to return to shared input. An agent whose lease was displaced
must claim again. Closing the tab releases its hold even if the session survives a reload.

The Mac window can take priority. If the card reads **Mac window**, return to shared control
from its Device menu first. View-only links cannot take control. The gate applies to the
simulator control channel. It does not distinguish a script driving the same browser tab
from the person using it. The **adb shell** card and `window.apksimShell` use a separate
control connection and pause until input is shared again. External adb clients can keep
sending commands. A handoff drops any adb input still in the shared queue, but a running
shell command can submit more input later.

On the controlling WebSocket send `input status`, `input take` or `input release`. Wait for
`d {"inputOwner":"owned","handoff":true}` before assuming control. A status reply sets
`handoff` to false. Other values are `free`, `busy` (another connection) and `mac`.
The server can refuse a handoff. Check the owner in the reply.

### Rejoining after a reload (issue 529)

A site that deploys a new page wants open tabs to pick it up, and a tab cannot reload without closing its `/ws`
socket, which ends the session. So a tab may ask for a **hold** first, and the reloaded page takes the session back
with the app still running: a gap of about a second (measured: the first frame 8 ms after the new socket opened, on
the Mac with the test app), instead of a new session.

- The tab sends `hold`. Answer: `d {"hold": TOKEN, "graceS": N}`, a one-time token (128 random bits, hex), or
  `d {"hold": null, "reason": ...}` when there is none to have (the server's `--rejoin-grace 0`, the session ending,
  a beam session apksim's window owns, a handoff to the Mac under way). `hold off` disarms it (`d {"hold": null}`);
  arming again replaces the token. An armed hold lapses 60 s after it was armed, unused.
- The socket then closes with the hold armed: the session is **held** for `--rejoin-grace` seconds (default 15, at
  most 120; `0` turns holds off). The app keeps running, frames stop going to the tab, a finger the tab left down is
  lifted (`touch up` where it was), viewers stay attached and hear `p reconnecting`, inspector-only sockets and shell
  commands are untouched, and the idle limit counts from the close (the shorter of the two ends it). `/api/status`
  shows the session with `"held": true`.
- The reloaded page opens `/ws?rejoin=ID&hold=TOKEN` (plus `codec=`; on serve with the token as any `/ws`, on the
  agent with the session's page origin and `key=KEY`, the key its first socket was sent as `f KEY`). Refused before the
  upgrade with 409 (no held session, a wrong or used token) or as any `/ws` (401 without serve's token, 404 on the agent
  for another origin or key). Five wrong tokens end the hold, and the session with it. Accepted: the new socket is
  the session's controlling tab. It gets `i {...}` again with `"rejoined": true`, then the session's state (`d
  {"skin","device"}`, `f KEY` and `k on|off` on the agent, `d {"kept"}`, `d {"viewers"}`, `d {"adb"}`, `c vp9|h264|jpeg`:
  the session's codec, whatever the new socket asked), then frames from a keyframe (VP9/H.264) or the last JPEG picture
  again (a still screen sends nothing new). The frame window and the pace start over. The rejoined tab may hold again.
- **An app that restarts its own process** (a start of its launcher activity, then `System.exit` or `killProcess`:
  docs/restart.md) is launched again for the same session: the tab gets `d {"restart": N}`, then `p first frame after
  N ms` and frames again on the same socket; viewers stay connected. The inspector's rules (every client's, forwards
  included, as the session last made them) and `logcat on` are kept by the session and given to the new instance before
  its first activity starts (issue 710): `d {"restart": N, "kept": {"rules": 3, "logcat": true}}` says so (`kept` is left
  out when there was nothing). Rule ids are new and hit counts start from 0 (`inspect rule list`); a forward whose target
  is no longer allowed is dropped (`kept.rules` counts those applied; the tab also gets the new list as `n r rule [...]`). A client that sends them again gets the same set. `/ws?keeprules=0` starts a session
  that keeps no rules (logcat stays as the tab last set it). A fourth restart within a minute, or a launch
  that fails, ends the session with that reason.
- No rejoin in time: the session ends exactly as a plain close would (a kept session packed, a beam session saved,
  the slot emptied). A close without an armed hold ends it at once, as before.
- Whether a server or agent holds sessions, and for how long: `"rejoinS": N` in `/api/status`, `/beam/hello` and
  the `i` message (0 or absent: no holds).
- serve.html: `window.apksimHold()` arms one (resolves to the `d` answer) and keeps `{id, token, ...}` in the tab's
  `sessionStorage`; on load the page tries the rejoin first and starts a new session as before when it is refused.
  A host page that knows a deploy is coming calls it before reloading (the page does not hold by itself).

### Kept sessions (issue 221)

With `--keep-max N`, a session can keep its app's data for a later one, so a slow sign-in is done once rather than every
session. It is as `apksim beam`'s saved sessions (docs/beam.md), on the server.

- **Keeping:** `/ws?app=ID&keep=KEY` (the page passes on `keep` and `keepBusy` from its own link, so an embedding page
  or a shared link can name them). `KEY` is the client's: 1-128 letters, digits and `. _ ~ -`, starting with a letter or digit (`/api/kept/..`
  would not reach the server as written), for example a hash of a
  user and a profile name; anything else is `400` before the upgrade. When the session ends, its data slot and
  `.device` folder (the app's files, databases and preferences, its /sdcard and Settings values) are packed as a
  hand-off is (`SlotPack`: no links or special files, at most 50,000 files and 1 GB) into
  `STATE/serve/kept/<id>/<package>/`, replacing what the key kept for that package, instead of being erased. A new
  pack is written beside the old one and becomes the kept one in a single rename of its metadata, so a save that
  fails or a server that stops mid-save leaves the previous data as it was. A missing slot or unreadable folder
  fails the save. The `.device` folder may be absent. If existing metadata is unreadable or incomplete, the server
  skips replacement and automatic cleanup for that package until it can read a valid record again.
- **Reopening:** a later session with the same key, on an APK of the same package, starts on that data: the same build
  is `reopened`; another build is `copied` only when the same key signs both, as Android keeps an update's data, and
  otherwise `refused` (it starts empty and keeps nothing, so what was kept stays). The tab is told which after the APK
  is ready and before the app launches, as `d {"kept":"new"|"reopened"|"copied"|"restored"|"refused"|"failed"|"busy"|"off","why"}`.
  Data supplied with `restore=` takes precedence (`restored`). If the server cannot read the existing kept record, a restore
  still starts on the supplied data, but the tab gets `failed` and a warning that changes will not be kept.
  Kept data is labelled with the build's SHA-256 and signers as read when its session started, so replacing a catalog
  file meanwhile changes nothing. A session that ends with its data kept says so in its log.
- **One session per key:** a start whose key is in use first waits (before the upgrade) up to 3 s for the session on
  it to begin ending, then for as long as it is ending (its data being packed: 60 s at most), so the page's Start again
  or a reload starts on what the last session kept. Past that it runs without the kept data and keeps nothing (`busy`),
  or, with `keepBusy=refuse`, gets `409`.
- **Scope:** the store's `<id>` is an HMAC of the key under the server's token, so a key reaches only what was kept
  under the same token (another token, or a changed one, finds nothing), and the key itself is stored nowhere and never
  shown in `/api/status`. Everyone who holds one token shares its keys: make them unguessable.
- `GET /api/kept/KEY`: `{"inUse", "packages": [{"package", "sha256", "size", "saved", "used"}]}`.
  The server logs and omits packages whose records it cannot read. Other packages still appear.
  `DELETE /api/kept/KEY` forgets everything that key kept (`{"forgot": N}`; `404` for nothing, `409` while a session
  has it). Both need the token, and DELETE an allowed `Origin`, as a POST does; a server that does not own the store
  answers `503`.
- What is kept is the app's own data, not the session: the app starts cold on it (its activity stack, the device and
  the tab's settings are the new session's). A session that crashed is kept as it ended; `DELETE` starts the key over.
- The instance runs in a slot the server names (`ks<12 hex>-0`, not `serve-N`; an `apksim beam` agent sharing the state folder never sweeps `ks` slots), and the session holds an exclusive lock on `serve/seeds/<name>.lock` from naming
  the slot until it has packed and erased it; a server's sweep of leftover `ks` slots (hourly, on every server sharing the
  folder) deletes one only with that lock, unlocked by any instance and an hour untouched, and only that slot is packed, whatever
  the instance prints.

### Shared sessions (`--allow-share`): view-only joiners

With `--allow-share` (off by default) a session's own tab gets a link, **Copy view-only link** in the Device card, with
which other people watch that session: `/?join=SESSION&key=KEY`. A viewer sees the screen as the tab does and can do
nothing to it. `--max-viewers N` (default 100) is the most at once per session; viewers do not count against `--max`.

- **The switch.** Sharing can be turned on and off while the server runs, with the server's token:
  `curl -X POST -H "Authorization: Bearer $(cat TOKEN_FILE)" 'http://127.0.0.1:8080/api/share?allow=on'` (`allow=off`;
  `GET /api/share` answers `{"allow", "maxViewers", "sessions", "viewers"}`, and `/api/status` has `share`). Turned
  on, every running session's tab is told its key (`d {"share": KEY, "maxViewers": N}`) and shows the button; a session
  need not restart. Turned off, every viewer is told "sharing was turned off" and dropped, each tab is told it has no
  link (`d {"share": ""}`), and every session takes a new key, so a link given out before stays dead when sharing comes
  back: off and on again is how to revoke every link at once. `--max-viewers` is fixed at the server's start. Whoever has
  the token can turn the switch (the token already starts and drives every session), so `--allow-share` left out is a
  default, not a lock.
- **What the link is.** `KEY` is 128 random bits made for that session and told only to its own tab (the `i` message's
  `share`). The link opens two things without the server's token: the page, and that session's viewer socket
  (`/ws?join=SESSION&key=KEY`). Nothing else: every `/api` route still needs the token, and the Origin rules for
  WebSockets hold for a join too. It works until the session ends or sharing is turned off (the switch, below); there is no
  way yet to revoke one session's link alone or to make a second link. Anyone who has the link sees everything on that screen, typed text included: give it out as you would
  share your screen.
- **What a viewer may send**: `ack` (it acknowledges frames as a tab does), `key` (its decoder lost its place) and `t`
  (clock). Everything else is answered `r refused: this link only watches the session` (the first eight times): no
  touch, key or device command, no `shell`, `rec`, `inspect`, file push or `handoff`. The viewer page sends none.
- **What it gets**: `i {"id", "viewer": true, "app", "device"}`, `c vp9|h264|jpeg`, the frames, `d {"viewers": N}` whenever
  the number watching changes (the session's tab hears the same; the page shows "N watching"), and `x REASON` when the
  session ends, it is dropped, or every place is taken. A viewer joining a still screen gets it at once: the last JPEG,
  or a keyframe asked of the instance.
- **One stream for all.** The frames are the ones the instance encodes for the session's tab, handed to every viewer:
  no second encode, and the instance does not know viewers exist. So the codec is the tab's (a viewer whose browser
  cannot decode H.264 is told so and sees nothing: start the session with `?codec=jpeg`, or serve with `--codec jpeg`,
  for such viewers), and the frame rate is the tab's: a tab too slow for the app paces the stream for everyone
  (issue 232). The one exception is a hidden tab's `maxfps 1`, which is held back while anyone watches, so a presenter
  switching tabs does not freeze the picture, and applied when the last viewer leaves.
- **A viewer never slows the tab or another viewer.** Each has its own queue, its own window of four frames in flight
  and its own sender thread. JPEG: the newest frame replaces one still waiting. H.264: a viewer more than eight frames
  behind drops them and takes up again at the next keyframe, asked of the instance at most once a second for all
  viewers together; one that keeps falling behind asks only every two seconds, so a viewer that cannot keep up with the
  stream sees a picture every second or two rather than a smooth one (a keyframe costs every watcher its size). One
  that acknowledges nothing for 30 s is dropped (`x this viewer stopped receiving the screen`). Frames are handed out
  by a few threads apart from the one that serves the tab (`Viewers`: offering a frame wakes a viewer's sender, ~7 us,
  and a thousand viewers at 120 frames a second took the tab's thread whole).
- **Idle and the end.** Watching is not input: a session nobody drives still stops after `--idle`. When it ends, for
  any reason, every viewer is told and its link stops working (403).
- `/api/status` gives each session `viewers`: `count`, `max`, `joined`, `framesSent`, `mbSent`, `keyDrops`,
  `keysAsked`, `stalled`, and `fanoutMs` (time spent handing frames out).
- Not on `apksim beam` (a session on a visitor's own Mac has no server to join it at).

Measured 2026-11-15 on a 12-core Mac with the viewers on the same machine (`scripts/share-check.py`, the test app's
Shader tab at 120 fps, H.264 at 4000 kbps, `scripts/share-swarm.java` reading and acknowledging without decoding; the
machine was under memory pressure, so take these as floors):

| viewers | frames a second each | sent in all | serve's CPU | first frame (median / worst) |
|---|---|---|---|---|
| 100 | 120 | 0.35 Gbit/s | 0.6 cores | 0.9 s / 1.0 s |
| 300 | 120 | 1.1 Gbit/s | 1.7 cores | 0.6 s / 1.0 s |
| 600 | 95 | 2.3 Gbit/s | 2.5 cores | 0.6 s / 1.0 s |
| 1000 | 113 (60 in another run) | 4.0 Gbit/s | 3.9 cores | 0.6 s / 1.0 s |

The serve process stayed under 200 MB (its heap is 256 MB: frames are shared, not copied per viewer). The instance's
own cost did not change with viewers (0.5-0.8 cores). Where the rate fell below 120 it was the check's own tab, a
Python loop on the saturated machine, falling behind and pacing the stream: viewers and server were not the limit, and
the numbers past 300 need the viewers on other machines to mean more. A first frame takes up to a second when many
join together, since they share one keyframe a second; a single joiner gets it in ~10 ms. With many joining within
milliseconds serve's limit of 128 connections not yet upgraded refuses some (the swarm joins two milliseconds apart).

Measured 2026-11-16 with the viewers on another machine: the server in the Linux image and the swarm on two 4-core,
8 GB x86_64 cloud sandboxes (Ubuntu 24.04, ~1 Gbit/s each, ~10 ms apart over IPv6). The image's CPU shader draws the
Shader tab at 9-10 frames a second, so every viewer was offered 9-10; 8 of each run's viewers acknowledged each frame 150 ms late (`--slow 8`).

| viewers | frames a second each (median / 5th percentile, of those sent) | sent in all | first frame (median) | result |
|---|---|---|---|---|
| 100 | 9 / 9 of 9 | 25-28 Mbit/s | 0.9-1.0 s | passed |
| 500 | 9 / 9 of 9 | 153 Mbit/s | not kept | passed |
| 1000 | 9 / 8-9 of 9 | 270-359 Mbit/s | not kept | passed |
| 1500 | 9 / 9 of 9 | 510 Mbit/s | 0.9 s (worst 3.6 s) | passed |
| 2000 | 5-6 median | 0.82-0.89 Gbit/s | | failed twice |

No viewer's chain broke in any run. At 2000 the server sent 0.82-0.89 Gbit/s on its ~1 Gbit/s link with its CPU about
half busy, its own tab fell to 0-2 frames a second and one viewer timed out; the link is the likely limit, but the
viewers' machine was not ruled out. The 1500 run, and one run each of 100 and 1000, used a server started without
`--allow-share`: sharing was turned on with `POST /api/share?allow=on`, and the check turned it off and on again with
the session running before its viewers joined.

Not done: a link that expires or can be revoked alone (turning sharing off revokes all), a second role (handing control to a viewer), viewers' cursors, the
skin's frame in the viewer page, a JPEG stream beside an H.264 one for browsers that need it, a rate of their own for
slow viewers (it would take a second encode), and a check through a public HTTPS proxy (the check scripts speak plain
HTTP).

### When a session ends badly

- The tab gets `x the app exited (status N)` followed, when it can be found, by why: the first exception line of a
  `FATAL EXCEPTION` the instance logged (`uncaught exception java.lang.IllegalStateException: ...`), the signal and
  problematic frame of a JVM crash (`native crash: SIGILL in libz.so (deflateInit2_+0x10)`, or `native crash: stack overflow (SIGBUS) in ...` when native code ran out of stack, from the
  `hs_err_pid<N>.log` header; the words of a plain launch's `exit 134: native crash: ...` line), or the instance's own `exit N: REASON` /
  last `[apksim]` message (an `--activity` the manifest lacks). An instance that dies while starting is explained the same way.
- A structured form comes first (issue 418): `e {"reason":"crash|exit|idle|busy|no-app|error|other","text":"...",
  "exception":"..."}`, sent just before the plain `x TEXT` (which is unchanged; a page that does not know `e` ignores it).
  `crash` is an instance that ended with a non-zero status (`exception`, when the log showed one, is the uncaught
  exception's class as the log printed it, R8-renamed or not); `exit` an instance that ended by itself with status 0;
  `idle` the `--idle` limit; `busy` no free place; `no-app` an app id the server no longer has; `error` a start that
  failed. A tab that simply leaves gets neither message. The same on `apksim beam`.
  A `crash` of a session that records (`--rec`; beam records `input` by default) adds `"rec":"RID"` (issue 516): the
  crash bundle, saved under that id in the session's recordings folder (the instance is started with `--rec-crash-id
  RID`, and `--rec-crash-dir` on serve; a beam instance writes into its own out folder, and the agent copies it out
  as it does a `rec save` one), so `GET /api/sessions/ID/recordings/RID` (beam: `/beam/sessions/ID/recordings/RID?key=`)
  serves it after the session ended, for the same week. The field is left out when no bundle was written (no channel on,
  a `kill -9`, a server without `--allow-rec`, a bundle the agent could not copy).
- Before that `x` message, an instance that died (or could not start) sends its last 50 log lines as `r log: LINE`
  messages, which serve's page shows in its log under the screen. A tab that left, idled out or ended the session
  normally gets none.
- **Files in** (issue 187): `POST /api/sessions/ID/files?path=PATH` with the bytes as the body (token required, like
  everything but health) writes a file into the running app's own storage and answers
  `{"path":"/data/data/PKG/files/x.json","size":7}`. `PATH` is a device path or one relative to the app's data
  (`files/x.json`); it may name only the app's `files/`, `cache/`, `shared_prefs/` and `databases/`, `/sdcard` and
  `/data/local/tmp` (what `adb push` reaches, less the rest of the data folder), in letters, digits and `. _ @ + = , / -`
  (no `..`, no spaces). Refused: `400` a bad path, `422` outside those folders or through a link, `413` over
  `--max-push` or the session's total, `409` before the app is up. The server reads the body itself and the app writes it
  (`devpush`, not a command a tab may send), so no host path is ever named. A file is moved into place whole, so an app
  holding the old one open keeps reading it. On `apksim beam` the same is `POST /beam/sessions/ID/files?path=&key=`, with
  the page's `Origin` and the `key` the session sent that tab on its socket (`f KEY`).
- **Recordings out** (issue 187): with `--allow-rec`, the tab may send `rec on|off [input|logcat|net|db|db+values|screen|all]...`,
  `rec checkpoint now` and `rec save [SECONDS]` (never a file name). `rec save` is answered `r rec: saved RID` and the
  server writes `STATE/serve/logs/rec-ID/RID.apkrec`; `GET /api/sessions/ID/recordings/RID` streams it (`404` until it
  is written) and it is kept with the logs, a week, after the session ends. Redaction is the recorder's own.
- **Take control of a recording** with `--allow-rec`. Follow the link after **Download report** or open
  `/trace?app=APP&session=ID&rec=RID` with the server's token cookie. Select a time and choose **Go live from here**
  (docs/trace-viewer.md). The new session counts towards `--max` and has its own copy of the checkpoint data.
  The socket takes `/ws?app=APP&replay=ID.RID&until=N&replayNetwork=recorded`, with N in milliseconds
  from the checkpoint, inclusive. `recorded` keeps the HAR, `handoff` uses it until the cutoff and then
  switches to live requests, and `live` allows real requests from launch. Only recordings saved here work.
  The server ignores app input and refuses file pushes and inspector connections until
  `r replay complete, live input enabled`. The `--idle` timer starts at that point. After launch the replay
  has the selected duration plus `--launch-timeout` to reach the cutoff. Live requests still obey
  `--no-network`. A shared viewer key cannot start a replay.
- `GET /api/sessions/ID/log` (token required, like everything but health): the tail of that session's log as
  `text/plain`, at most 200 lines and 64 KB, each line cut at 400 characters and control characters replaced. `ID` is
  the session's id (the `i` message, the `id` in `/api/status`), which only its tab and whoever the tab tells know.
  Logs are kept in `STATE/serve/logs` for a week (swept hourly), so the reason stays readable after the session is gone;
  `404` after that or for an id that never was. It is bounded log text only: no file is ever served, and the id is
  matched as 12 hex digits and never used as a path. On `apksim beam` the same is `GET /beam/sessions/ID/log?key=KEY`
  (issue 418): the page's `Origin` must be the site that started the session and `KEY` the one the session sent that
  tab on its socket (`f KEY`), as for files and recordings, so no other page can read it; it answers while the session
  runs and after it ended, for as long as the log is kept (a week), and `404` otherwise. No `apksim beam config`
  setting turns it off: the log comes from the visitor's own Mac, but only to the site they let run the app there.
- The JVM writes `hs_err_pid<N>.log` to its working directory, which is the logs folder. When the instance has gone,
  serve copies the report's `#` header (the signal, the frame, the JVM's own notes) and the crashing thread (its
  `Current thread`, `Stack:` and `siginfo:` lines, then `Native frames:` and `Java frames:`, 80 and 60 frames at most;
  issue 523; no registers, memory map or environment variables; `scripts/check-crash.sh`, CI)
  into the session's log as `[hs_err]` lines and deletes the file. The frames are in the log (file and endpoint), not
  among the last lines a tab is sent. Leftover `core*` and
  `hs_err_pid*` files an earlier server run left are removed at start and hourly once a day old.

### Warming an APK's cache

The first launch of a large APK translates its classes and extracts its libraries (a ~220 MB APK with ~13k classes took
4-5 minutes on 4 CPUs in the Linux image; later launches ~10 s), and a standby boots only the framework, not the app's classes. So serve warms
the cache itself:

- Each APK stored by an upload or a URL add (not one a session is already waiting on as it downloads: that session
  launches the app itself, and a warm-up would be a throwaway launch in front of it), and each APK a `--apps` catalog lists (a URL one once downloaded), is queued,
  and warmed one at a time at low priority (`nice -n 10`): an ordinary headless launch (`--exit-after-first-frame`,
  with the app's own launch options) that leaves the same caches a session finds. It does not count against `--max`
  and takes a data slot (`serve-N`) while it runs, as a session does; the slot is erased when the warm-up ends, fails or
  is cut short. Stopping serve ends a running warm-up (and erases its slot) and drops the queue. It stops with a failure after 15 minutes.
- A session opened on an APK while it is warming waits for it instead of translating the same classes beside it, and its
  tab shows `p warming the app's cache (translating classes: 4200)` meanwhile. One opened while the APK is still queued
  takes it off the queue and warms it itself. A session that translates for itself (nothing warmed it) also sends
  `p translating classes: N` every second or so, from the instance's log (the number of classes translated so far; the
  total is not known before the app has run once, so it is a count, not a percentage).
- `GET /api/apps/ID` has `"cache"`: `none`, `queued`, `warming`, `ready` or `failed` (and `"cacheDetail"`, the progress
  or the reason), and `GET /api/status` lists `"apps"` with the same for the catalog's apps only (`--apps`; an upload's or URL add's id is an unlisted capability and never shown there). A failed warm-up
  only means no head start (an uploaded file that is not a real APK fails it).
- Keep the cache across container restarts with a volume at `/opt/apksim/work/cache` (translated classes and extracted
  libraries, keyed by the APK's content). That folder must be writable: it also holds the launches' lock, each APK's
  entry and the apps' data, and a launch on a read-only one stops with a line saying so. To share a pre-warmed cache
  read-only between pods, mount only its translated classes, `-v CACHE/classes:/opt/apksim/work/cache/classes:ro`,
  not `CACHE:/opt/apksim/work/cache:ro` (in the arm64 image a fresh container's first session took 301 ms from the
  standby with `classes:ro`, against 288 ms with the whole cache writable). Uploads under `STATE/serve/uploads` are lost on a restart without a volume
  there too, and their ids stop working; mount `/opt/apksim/work/serve` as well if uploaded builds must outlive the
  container.
- The standbys serve starts carry the no-core setting in their name (`k`: a standby's JVM fixes its flags at its
  start), so a session is only handed to a standby started with it, never to an ordinary launch's (which may allow
  cores); with none ready it launches cold, and serve starts one after its first frame. macOS writes no core by
  default anyway. A session's instance starts no standby itself (serve sets `APKSIM_STANDBY_REFILL=0` for it): serve
  does, as it knows whether a session could still take one.
- Not done: a standby with the most recently used APK already indexed (`--warm-standby` boots a generic one).

### Behind a reverse proxy

A web app on its own hostname can forward a path to serve, so the browser's page and WebSocket stay on the app's
origin. Proxies usually rewrite `Host` to the upstream, keep the browser's `Origin`, and add `X-Forwarded-Host` and
`X-Forwarded-Proto`.

- `--trust-proxy`: a request from a loopback peer (a proxy beside serve, in the same pod or host) that carries
  `X-Forwarded-Host` is taken as addressed to that host. Its `Origin` is checked against `X-Forwarded-Proto://X-Forwarded-Host`
  (the first value of each, for a chain of proxies), and the loopback `Host` check (DNS rebinding) does not apply to
  it, and an `Origin` matching only serve's upstream `Host` is refused. The headers are ignored from any other peer, so
  a client cannot claim them. Serve itself then listens on loopback. It needs `--token`: any loopback connection is
  taken for the proxy, so without one a DNS-rebinding page could pass as it.
- `--public-origin URL` (e.g. `https://app.example.com`): the origin browsers reach serve at. It is accepted as serve's
  own for WebSockets and POSTs whatever the headers say, its host passes the loopback `Host` check (a proxy that keeps
  `Host`), and the link serve prints at startup uses it. The simpler choice when there is one public origin.
- `--base-path /sim`: the page, `/ws` and `/api/*` are served under `/sim/` (`/sim` redirects there). A proxy that
  strips the prefix itself works too, with or without the option. The path may not have `.` or `..` segments, nor be
  one of serve's own (`/ws`, `/api`, `/api/...`): behind a stripping proxy those requests would look prefixed. The page builds every URL relative to its own
  folder, the token link's redirect is relative, and "Copy link" uses the page's own address, so links keep the
  proxy's origin and prefix.
- Keepalive: serve sends a WebSocket ping every 20 s to every session (the browser answers by itself), so proxies and
  load balancers that drop idle WebSockets (often after 60-100 s) keep it. A client may also send `t <its time>` at
  any time as a keepalive of its own: serve answers it with its clock and nothing else.

### Launch options per app

A catalog line (after ` -- `) or a URL add (`"options"`) can give its app launch options that every session of it
gets, after the session's own (device, appearance, locale...) and before the APK: what an app may need to start at all.
Only these are accepted, each with one plain value (no value starting with `-` except a number): `--activity`,
`--build`, `--setting`, `--prop` (`NAME=VALUE`: a system property set before the app starts), `--sdcard-file` (a file written to `/sdcard` before the app starts: `PATH=text:TEXT` or `PATH=BASE64`,
inline, at most 64 KB a file and 72 KB in all, `..` refused), `--data-file` (the same into the app's own data folder, `PATH` under `files/`, `cache/`, `shared_prefs/` or `databases/`; shares those limits; written again when the app restarts itself), `--broadcast` (`ACTION;es:K=V;ez:K=true`, also `ei`, `el`, `ef`: one broadcast to the app's own package after `Application.onCreate`, before the first activity, for debug flag-override receivers; no `;` or spaces inside a value, 64 at most of 1024 characters each; the `i` message says `maxBroadcasts`), `--sysfs` (`/sys/PATH=VALUE`: a hardware state file the app reads, in the instance's own scratch folder; a plain path under `/sys/` without `.`/`..` segments, a value of at most 128 characters, 8 at most; a tab changes it with `sysfs /sys/PATH VALUE` and `sysfs clear /sys/PATH`, then `key CAMERA` for the app to re-read), `--feature`, `--timezone`, `--clock`, `--anim-scale`, `--serial`, `--bluetooth`, `--wifi`, `--cellular`, `--wifi-signal`,
`--status-bar`, `--nav-bar`, `--max-fps`, `--video`, `--audio`, `--biometrics`, `--camera` (`off` or `fake`, not
`fake=IMAGE`: no host files), `--network-profile`, `--device`, `--skin` (a stored skin's name, never a path; an unknown
one is refused naming the known ones: see "Skins"), `--cutout`, and the flags
`--soft-keyboard`, `--no-relaunch-on-exit` (an app that restarts its own process ends the session instead of being
launched again for the same tab, which is the default: docs/restart.md) and `--move-shared-data` (macOS: load a 4 KB-aligned native library whose data shares a page with its
code, experimental; it only changes how the app's own libraries are mapped, and does nothing on Linux).
`serve --move-shared-data` gives it to every app, since apps rarely control how their third-party libraries are aligned. A
session that ends because the loader refused such a library says so in the tab, and names these two places to set it (the
loader's own advice, "launch with --move-shared-data", is not something a tab can do). A beamed session needs neither:
`apksim beam` adds the flag itself for a build with such a library (docs/beam.md, "4 KB-aligned libraries"), so a
catalog written for a Linux serve, where these libraries load as they are, also runs on a visitor's Mac. Never options that read or write files, open ports or change the JVM (`--jvm`, `--network record`,
`--adb`, `--no-sandbox`...): serve refuses a catalog with one at startup and a URL add with one with a 400. `--device` takes a built-in
device or a custom size `WxH[@density]` (`--device 1280x720@1.5`, validated as for `--device-size`; a bad one is refused
at startup or with a 400): it is that app's default device, used when a tab names none (the page's Device menu then
shows it, and the tab may switch to it again by that name), and replaces the one a session would otherwise get. A bad value
(an activity the manifest lacks) ends that session with the launcher's message, as a launch would.

### Adding apps at run time

- `POST /api/upload`: the APK as the body, with `Content-Length` or `Transfer-Encoding: chunked` (a `fetch` with a
  streamed body, `curl -T -`); `--max-upload` holds either way, while reading. `X-Filename` (URL-encoded) names it.
  Answers `{"id", "name"}`.
- `POST /api/apps` with a JSON body `{"url": "https://...", "name": "...", "headers": {...}, "options": [...]}` (only
  `url` is required): serve downloads the APK itself and answers `{"id", "name", "state": "downloading"}` at once.
  `headers` go with the download only (an artifact store's `Authorization` or `X-JFrog-Art-Api`) and are never stored;
  every one of them goes to the URL's origin only: a redirect to another scheme, host or port (such as Artifactory
  redirecting to presigned S3/GCS URLs) carries none. Downloads use
  `ApkDownloader` (native `/usr/bin/curl` HTTP/2 fast path, or pure-Java parallel ranged HTTP with `-Dapksim.noCurl=true`).
  When other builds are already stored in `uploads/` and the new build's SHA-256 is known ahead of time — either from
  `"sha256"` in the request or from a server digest header on `HEAD` (`X-Checksum-Sha256`, `Repr-Digest: sha-256=:...:`,
  or `Digest: sha-256=...`) — `ZipRangeFetch` reads the remote central directory over HTTP `Range`, reuses matching ZIP
  entries from disk (cloning same-offset runs copy-on-write with `cp -c` / `--reflink=always` when possible), fetches
  only the remaining ranges coalesced across small gaps, and verifies the rebuilt file's full SHA-256 before storing it
  (falling back to a whole download on non-206, unread central directory, small overlap or hash mismatch;
  `-Dapksim.rangeReuse=false` disables). If `HEAD`'s digest already matches a stored build, no body bytes are fetched.
  `options` are the
  app's launch options (above). The download is stored by content hash as uploads are, and the id follows the same
  rules: listed nowhere, deleted a day after its last use. Adds of one URL with the same `headers` share one download: while it runs they wait on it (and show its progress),
  and for 5 minutes after it finished a later add reuses the stored APK, each add keeping its own id and `options` (so
  variants of one APK cost one fetch; a failure is never reused, and header values are only hashed into the key). A
  failed download is reported for an hour. The download is hashed as it is copied (no second read of the file). `"sha256": "HEX"`
  beside `url` (a build's hash, which `GET /api/apps/ID` gives as `"sha256"` once an app is ready): when serve still stores that build
  (a day after its last use) the add is answered `"state": "ready"` at once with no fetch, the URL not even contacted; a hash serve
  does not have is ignored and the URL is fetched as usual. The hash, not the URL or its `headers`, is what authorises such an add (a use of the build, so its day starts again). At most 4
  real downloads run at once (a shared one counts once); another add gets `503` with `Retry-After`. At most 100 failures are kept (the oldest go).
- `GET /api/apps/ID`: `{"id", "name", "state": "downloading"|"ready"|"failed", "error", "received", "total", "sha256"}` (`error`,
  `received` and `total` while it is downloading or has failed, `sha256` once it is ready; a POST answered `ready` carries it too).
- **Time to live** (previews, docs/pr-preview.md): `"ttl": SECONDS` in the `POST /api/apps` body, or `?ttl=SECONDS` on
  `POST /api/upload`, 60 to 604800 (else `400`): the id expires then, used or not, instead of a day after its last use. New
  sessions and `GET /api/apps/ID` no longer find it (`404`), the hourly sweep deletes it and its APK, and sessions already running
  go on. `GET /api/apps/ID` has `"expiresInS"` while one is set.
- A tab (or `/ws?app=ID`) may open the id while it is still downloading: the session waits for it and sends `p
  downloading N%` messages (at most one a second) before `p launching ...`.

### Compare mode

`/?compare=A,B` (two app ids; anything else is a `400`) serves a second page (`compare.html`) that starts a session for each app,
sends every input and device command to both, and shows the two screens side by side with a third that marks the pixels that
differ and their count (docs/pr-preview.md). The two are ordinary sessions: each takes a place under `--max`, the page closes
both when either ends, and nothing in the server ties them together. JPEG and H.264 both work (the page decodes and compares).

### Embedding

A trusted page (a team dashboard that picks the build, e.g. the APK CI built for a pull request) can show a session
inside itself:

- Start serve with `--allow-origin https://dashboard.example.com` (written as a browser sends it in `Origin` or not:
  serve compares the canonical form, so `https://dashboard.example.com:443` works too). That origin is added to the page's
  `frame-ancestors` (with `'self'`; `X-Frame-Options` is then not sent, since it cannot name an origin), and its
  WebSocket upgrades and POSTs are accepted like serve's own. Responses to its requests carry
  `Access-Control-Allow-Origin`, and its CORS preflights (`OPTIONS`, which carry no token) are answered; the requests
  themselves still need the token.
- Frame `/?embed=1&app=ID[&device=...&appearance=...&locale=...&fontscale=...&open=...&orientation=...]`. The embedded
  page shows only the screen, the device controls and permission prompts (no catalog, upload, start/stop or numbers),
  and starts the session at once. `&controls=0` leaves out the device controls as well.
- With a token, put it in the frame's URL (`&token=...`): an embedded page is served, not redirected, keeps the token
  in memory, takes it out of its address and sends it with its own requests as `?token=`. A cookie would not do: the
  `SameSite=Strict` cookie is not sent to a frame on another site. (A host page on the same site, e.g.
  `serve.example.com` inside `dashboard.example.com`, could use the cookie too.) The host page needs the token, so
  only embed serve in a page whose viewers may have it.
- To draw the stream with your own client instead, the protocol is the page's (`serve.html`): open `/ws?app=ID` from
  an allowed origin and speak it as above.
- `&skin=NAME` (or `&skin=off`) on the frame's URL picks a skin (below): the embedded page draws the frame and the
  session runs on its device.

### Skins

serve hands out the device skins it has (docs/skins.md: the skin store, `APKSIM_SKINS`, `--skins DIR`), so a page that
embeds apksim needs no frames or table of device sizes of its own (issue 246).

- `GET /api/skins`: `[{name, title, device, kind, deviceResolved: {widthDp, heightDp, density, widthPx, heightPx},
  screen: {x, y, width, height, cornerRadius}, frameSize: {width, height}, frameLand, mask, cutout, source, cover?}]`. `screen`
  and `cutout` are in the frame image's pixels; `frameLand` and `mask` say whether those images exist. A folding skin
  also has `cover: {screen: {x, y, width, height, cornerRadius}, frameSize: {width, height}, cutout}`, the frame around
  the cover display (the device closed), in the pixels of its image, `cover.png`; other skins have no `cover`. No path on the
  server is given. A skin whose device does not resolve or whose frame is not a PNG is left out.
- `GET /api/skins/NAME/frame.png` (`frame-land.png`, `mask.png`, and a folding skin's `cover.png`): the image, `image/png`, with an `ETag` from its
  contents (`Cache-Control: private, no-cache`: a page revalidates, and gets `304` while it is unchanged). An unknown
  skin or image is a `404`. Same token rules as the rest of `/api/*`.
- `GET /api/devices` lists each skin beside the `--device-size` names: `{name: DEVICE, size: "WxH@D", skin: NAME,
  title}`, so a picker can show "Pixel 9" rather than `411x914@2.625`.
- `/ws?...&skin=NAME` starts the session with that skin: its device unless the page names one (`device=`), and the
  instance gets `--skin NAME`, so the app is told the skin's cutout and rounded corners (docs/skins.md "Drawing"). An
  unknown name starts it without one (`r skin: no skin named ...`). `&skin=off` starts without the app's own skin. The
  first message after the launch, `d {"skin": NAME|null, "device": ...}`, says which skin the session runs with.
- The launch option `--skin NAME` (catalog lines, `POST /api/apps` `options`) is that app's default skin, as its
  `--device` is its default device; `GET /api/apps/ID` reports it as `skin` (and its device as `device`, with
  `"deviceGiven": true` when the app names its own `--device` rather than taking the skin's). An unknown
  name is refused at startup or with a `400` that lists the known ones.
- The page: a Skin menu beside Device lists the server's skins (and, on a page that found this Mac's `apksim beam`
  and that the agent trusts, the visitor's own, marked "(this Mac)"); `&skin=NAME` / `&skin=off` on the page's own URL
  and on `/?embed=1&...` pick one. Choosing a skin chooses its device for the next Start; a live session keeps its
  device. The frame is an image over the canvas with `pointer-events: none`, the canvas at the frame's screen
  rectangle, clipped to its corner radius (or its mask, turned with the display), with black in the hole around it;
  input is mapped from the canvas's own box, as without a skin. It turns with the display (Rotate: ROTATION_90 puts the
  device's top on the left, `frame-land.png` when the skin has one). A skin whose screen is not the display's shape is
  not drawn, stretched or not: the page says so in the console. Fill mode (a session on this Mac sized to the tab)
  draws no frame. `window.apksimSkin()` reports where the frame and the canvas are, for scripts.

#### Drawing the frame yourself

A host that keeps its own canvas (a `/ws` client) can draw the frame from the API alone:

```html
<div id="device" style="position: relative">
  <img id="frame" style="position: absolute; inset: 0; width: 100%; height: 100%; pointer-events: none; z-index: 1">
  <canvas id="screen" style="position: absolute"></canvas>
</div>
<script>
  async function frameFor(base, token, name, scale) {        // scale: CSS pixels per frame pixel
    const k = (await (await fetch(`${base}/api/skins?token=${token}`)).json()).find(s => s.name === name);
    const dev = document.getElementById("device"), c = document.getElementById("screen"), s = k.screen;
    dev.style.width = k.frameSize.width * scale + "px";
    dev.style.height = k.frameSize.height * scale + "px";
    document.getElementById("frame").src = `${base}/api/skins/${name}/frame.png?token=${token}`;
    Object.assign(c.style, { left: s.x * scale + "px", top: s.y * scale + "px", width: s.width * scale + "px",
      height: s.height * scale + "px", borderRadius: s.cornerRadius * scale + "px" });
    return k.device;                                          // start the session with /ws?...&skin=NAME (or device=)
  }
</script>
```

The canvas keeps the stream's pixels (`k.deviceResolved.widthPx` x `heightPx`) and is only scaled into the screen
rectangle. In landscape, turn the frame a quarter turn counterclockwise for ROTATION_90 and use the screen rectangle
turned the same way (`frame-land.png` if `frameLand`). An `<img>` from serve's own origin needs the token in its URL,
as above, or the cookie.

`scripts/serve-skin-check.py APK` checks the endpoints, the option and the page in Chrome (the canvas at the frame's
screen rectangle, a click at its centre landing at the app's centre, the cutout told to the app, `&skin=off`).

### Stream

- Frames are encoded in the instance from the frame the Host presents (the raster thread's buffer, as the AVI
  recorder takes it), sent only when a new frame is presented and differs from the last one sent. Two codecs:
  - JPEG (the default, and what a page without WebCodecs or an older page gets): each frame on its own, with
    Android's encoder.
  - H.264, when the tab asks for it (`/ws?...&codec=h264`: the page does when `VideoDecoder.isConfigSupported`
    says it decodes `avc1`; `?codec=jpeg` in the page's URL keeps it on JPEG) and the instance has an encoder:
    VideoToolbox on the Mac, OpenH264 on Linux (the image installs `libopenh264-7`; without it the stream stays
    JPEG; its budget per frame follows the time between frames, so 120 fps stays near `--bitrate` and the frames
    after a pause, a new screen and the sharpening passes below, get up to three times the share). Serve tells the
    tab which it got (`c h264` or `c jpeg`) before the first frame. Low-latency settings: no frame reordering (no
    B-frames), each frame out as it goes in, an average of `--bitrate` kbps, keyframes only for
    a new viewer, a size change (rotation, device), or when asked (`key` from the tab, after a decoder error). BT.709,
    limited range, named in the stream. Each frame is one access unit in Annex B, the SPS and PPS in front of every
    keyframe, so the page configures its decoder from the keyframe itself (codec string from the SPS). Once the screen
    stops changing, the last frame is encoded twice more, 120 ms apart, to sharpen what the bit rate left out of it.
- Still frames (H.264 only, asked for with `/ws?...&still=1`: the page and the compare page do when they decode H.264
  and have `createImageBitmap`; `?still=0` in their URL turns them off): once the screen has settled, right after the last
  of those two refinements, the same pixels go once more as a PNG, exactly the screen (bars included, at the encoded
  size). H.264 here is 4:2:0 (and on Linux OpenH264's Constrained Baseline at a few Mbps), which blurs and tints
  colored 1 px text, icons and lines; the still is 4:4:4 and lossless, so a screen at rest looks as sharp as the Mac
  window. Motion stays H.264: a still is outside the H.264 chain (never a keyframe, never asked for, never waited on),
  and the next frame after it is an ordinary delta. In the binary message it is flag 2 where the H.264 flag byte is
  (0 delta, 1 keyframe), followed by the PNG instead of an access unit. The instance encodes it on a thread of its own
  (on Linux at nice 10, so on a container's one core it gives way to the next motion frame) and sends it only to a
  stream that asked; serve forwards it only to a tab, or a shared session's viewer, whose page asked, never queued
  behind video: while frames wait for a tab that is behind, it is put aside and sent once they have gone, and a newer
  frame that comes first replaces it (the instance drops it outright if an H.264 frame went out meanwhile). It is
  acknowledged like any frame but counts in neither the pacer nor the frame interval; the `s` stats message has
  `stillsSent` and `stillsDropped`. The page draws it through the same display-refresh queue, and only if no video
  frame came while it was decoding (else it is dropped and acknowledged), once no frame is left in the decoder (which
  would draw over it); a decoder that holds a frame back for more than 150 ms does not strand it: it is drawn then,
  and the older frames still in the decoder are not drawn when they come out. `window.apksimStats()` counts them:
  `stills` drawn, `stillsIn` received, `stillsDropped`, `stillsFailed` (the PNG did not decode; logged) and
  `stillsWaited` (a video frame was still in the decoder when it was ready). An older page, script or instance never sees one: the word goes after the bit rate in
  `stream`, where an older instance ignores it.
  Measured on the test app's screens (822x1782, Apple M-series; the Linux image arm64 under Colima, 6 cores): the
  PNG is 91-128 KB (Home 128, Settings 113, Trips 91) and takes 24-45 ms to encode on the Mac, 31-45 ms in the image,
  where the change's H.264 frames before it total 26-117 KB; Skia's lossless WebP was 145-163 KB in about the same
  time (larger than its PNG on every screen), and lossy WebP (56-69 KB at quality 95) is 4:2:0 and 46-53 dB, not
  lossless. Every still equalled `shot` pixel for pixel (Mac and Linux, `scripts/still-frame-check.py`), and so did
  the page's canvas once it was drawn (Chrome, `scripts/still-page-check.py`), where the H.264 page's canvas of the
  same screen was 42-50 dB (VideoToolbox, 4 Mbps). Taps right as a still's encode starts were answered as fast with
  stills as without (median 11-12 ms, p90 13-14 ms, a 1-core container), once its thread ran at nice 10: at the
  default priority the slowest of 60 was 50 ms (16 ms without stills).
- The instance sends them over its control channel: a `stream [QUALITY] [vp9|h264 [KBPS] [still]] [bars]` command turns that
  connection into a frame stream (loopback only, like every control connection), answered `ok stream` (or `ok stream
  vp9|h264|jpeg` when a codec was named). Serve and beam ask with `bars`: the instance draws the system bars into the frames
  as the Mac window draws them over the app (the clock, Wi-Fi and battery, the gesture handle, or with `--nav-bar
  buttons` Back, Home and Recents, which then take the touches on their bar: Back goes back, Home sends the app to its
  home screen). A bar the device does not have, or the app has hidden, is not drawn; the frame is sent again when
  that changes. `shot` and `--snapshot` keep the app's own pixels, without bars (issue 738). Serve relays them to the tab over a WebSocket. Each binary message is the frame's width,
  height, present time (epoch µs) and encode time (µs), big-endian, then the JPEG, or for H.264 a byte (1 for a
  keyframe, 0 for a delta, 2 for a still frame) and the access unit (a still frame: the PNG).
- Flow control: serve keeps a window of frames in flight to a tab, and the tab acknowledges each frame once decoded.
  Two frames in flight cap a stream at about 2 frames per round trip (~20 fps at 100 ms however fast the app renders),
  so the window is sized from what is measured: `clamp(ceil(rtt / frame_interval) + 1, 2, --in-flight)`, where `rtt` is
  the quickest of the last 8 WebSocket ping round trips (serve pings every 0.5 s while frames flow; a browser's pong
  does not wait for the page, so a tab slow to decode cannot inflate it) and `frame_interval` the smoothed gap between
  the instance's frames, ignoring gaps over 250 ms (a still screen sends none). It starts at 16.7 ms and moves 0.3 of
  the way to each gap, so on a link with delay the window has grown a few frames into a drag; a rejoin starts it, and
  the ping round trips, again. Past the first two frames a frame is sent only while the bytes in flight stay under
  1 MB, so a slow link sees current frames rather than a backlog. A slow tab or network sees fewer frames, never older
  ones: frames that arrive meanwhile replace the waiting one. The `s` stats message has `window` (effective), `pingRttMs`, `ackRttMs`
  (-1 before the first ack; it includes the tab's decode and draw) and `frameMs`, so a client can tell whether the
  network or the app is the limit. H.264 frames each need the one before, so none is skipped: up to six wait, and a tab further
  behind drops everything to the next keyframe, which serve asks the instance for at once (the instance does the same
  for serve, past 30 waiting). A keyframe is several times a delta, so a tab that decodes a little slower than the
  app draws would repeat that cycle and the video would freeze and jump (issue 232): after a second drop within 2 s serve sends the
  instance `pace MS` (about 1.15 times what a frame costs the path to the tab, at most 250 ms: the larger of the tab's
  busy time, the mean over its last 16 acks, the longest left out (one late ack is not a slow tab), of the time since the later of the previous ack and the frame's arrival
  (its send time plus the quickest ping round trip, so neither the app's idle time nor a slow link's delay counts), and
  the link's, an ack round trip per window of frames; before 4 acks with `--in-flight 1`, the ack round trip)), and the encoder makes at
  most one new frame per MS, the newest at that time, so the stream stays a valid chain at the rate the tab manages.
  After 8 s without a drop the pace is tried 15% quicker (a faster tab gets its rate back); a tab that acks quickly again does not wait for those steps: once 8 acks since the pace last changed all came back fast, the pace jumps to the slowest of them, less the link's round trip (the quickest ping) but no less than that round trip per `--in-flight` frames (what the link carries at best), x 1.15 (none under 8 ms), as a trial too (issue 465; counting the round trip kept any pace under 1.15 round trips, and without the floor a link whose window is the limit lost its pace at every trial and dropped to a keyframe); a drop during that trial
  puts the pace that held back and doubles the wait before the next one (128 s at most), so a tab at its limit sees a
  keyframe ever more rarely. A drop under a pace that was not a trial makes it a quarter slower. A tab that has acked nothing for 2 s while a frame is owed is stalled, not slow (held acks, a hung decoder): its drops change no pace, and the first ack for a frame sent over 2 s earlier clears the pace, trial and backoff and sends `pace 0` (issue 401). An instance with
  several stream viewers keeps a pace per H.264 viewer and uses the slowest, and none while a JPEG viewer is attached.
  The `s` stats message has `keyDrops` (drop-to-keyframe cycles so far), `paceMs`, `bitrateKbps`, `busyMs` and `tabFrameMs`. The window and byte
  budget apply to both codecs.
- Encoding at the size shown (issue 499): the page sends `viewport W H` (the canvas's size in CSS pixels times the
  device pixel ratio) once the first frame has sized the canvas and whenever its layout settles on another size (150 ms
  after the last change); serve passes it to the instance's stream connection once the instance has answered `ok stream`
  (kept until then), for JPEG and H.264 alike. The instance divides each frame by the largest whole factor k (2-16) that
  still shows it at no less than that size (5% slack: shown at 0.505 is k = 2), averaging k x k blocks before encoding,
  even dimensions, never up; a size change is a keyframe. So a display shown at half size or less is encoded at a half,
  a third, ...; one shown between half and full size stays full. Not the issue's 75% rule with a resample to the exact
  size: that resample took 3-4 ms a phone frame on the encoder thread, about what encoding the smaller frame saves (H.264
  5.3 → 2.3 ms, JPEG 6.4 → 1.9 ms on the Shader tab at half size), where averaging 2 x 2 blocks takes ~0.8 ms (1.1 ms
  for 1080p). Such a frame's header has its own width and height in the lower 16 bits of those fields and the device's
  in the upper 16 (0 there for a frame that is not scaled, so a client that never sends `viewport` sees nothing new);
  the page keeps its canvas at the device's size and draws the picture scaled up into it, so fitting, skins, Fill and
  touch coordinates (device pixels) are as before. `viewport 0 0` is full resolution again; Fill mode shows the display
  1:1 and so never scales. Up to 2k - 1 device pixels at the right and bottom edges are left out of a scaled frame
  (whole blocks, even sizes) and the page stretches the rest over the display: under 2 pixels on the tab's screen, where
  the frame is shown at about 1/k. `shot`, recordings and screenshots stay at device resolution. With several stream connections
  the largest viewport wins, and any without one gets everything (share viewers cannot send it). `apksimStats()` has
  `streamWidth`, `streamHeight` and `viewport`. `scripts/viewport-check.py PORT` checks the instance side (CI) and
  `scripts/viewport-page-check.py URL` the page in Chrome.
- Each frame carries the time it was presented and how long it took to encode, so the tab can show the stream's fps,
  present→screen delay and input→screen latency.
- The page acknowledges each frame as soon as it finishes decoding. The canvas shows one picture
  per display refresh. The first frames after idle go to the next available refresh, so a tap on a
  settled screen pays no extra delay.
- During sustained motion the page buffers up to 50 ms of video to smooth bursts. The target is the
  fastest measured round trip plus the 95th percentile of jitter. The page measures jitter as the
  extra time from presentation to decode relative to the fastest recent frame. A late frame therefore
  waits less. The target grows by at most 2 ms per frame to avoid a sudden pause when motion starts.
  Even a smooth link with a 90 ms round trip reaches 50 ms of added delay during sustained motion.
  At most eight decoded pictures wait at once. The display refresh itself can add another interval.
  A settled PNG skips the delay.
- To compare with the original two-picture queue, open the page with `?playout=0` (or append
  `&playout=0` to a link with options). `window.apksimStats()` gives the current target in `playoutMs`,
  the jitter estimate in `jitterMs` and the number waiting in `queuedFrames`. The target goes to zero
  when idle. The actual present-to-screen and input-to-screen measurements include the wait.
- Pacing to the tab's display: while frames come, the page measures where in its refresh interval they are decoded
  and every 500 ms sends `vsync PERIOD_US SHIFT_US` (its refresh period, and how far to move the instance's frames so
  they land mid-interval). The instance then times its frames to that display instead of its own 120 Hz grid
  (`SimWindow.remoteVsync`), and goes back to the grid 1.5 s after the last one (a hidden tab sends none). It is not
  answered and does not count as input for `--idle`.

### Input

The tab sends commands in the control channel's own words, and serve passes on only these, with checked arguments:

| Browser | Control command |
|---|---|
| pointer down / drag / up / cancel (mouse, pen, touch) | `touch down\|move\|up\|cancel X Y` (moves at most one per animation frame) |
| wheel, trackpad scroll | `wheel X Y AMOUNT` (summed per animation frame) |
| the tab hidden / shown again | `maxfps 1` / `maxfps 120` (a hidden tab shows nothing; not answered, not input for `--idle`) |
| printable keys, paste, phone keyboards (through a hidden text field: IME, dictation) | `type TEXT`, `key SPACE` |
| a phone keyboard's delete or return (input events with no key) | `key DEL`, `key FORWARD_DEL`, `key ENTER` |
| Backspace, Delete, Enter, Tab, arrows, Home/End, Page Up/Down; Ctrl/Cmd and Shift with them | `key NAME 1 [ctrl] [shift] [alt]` |
| Escape, Back button | `back` (Shift+Esc instead returns the keyboard to the page's own controls) |
| Home button / click on the home screen | `home` / `resume` |
| Rotate buttons | `rotate left\|right` |
| Dark mode toggle | `appearance dark\|light` |
| Device menu | `device phone\|foldable\|tablet\|desktop\|tv\|xr\|glasses\|watch\|watch-small\|watch-large` (or a named device: `pixel-10-pro-fold`, `galaxy-...`; the page's menu has the generic ones) (also `rotary N`, `ambient on [burnin] [lowbit]\|off`, `watch weather rain temp 8`, `watch step-goal N`), a `--device-size` name or the app's own default size |
| Open URL field | `open URL` (a URL without spaces); it and a page's `open=` parameter also open links whose filter lacks `BROWSABLE` (Security, below) |
| A page's saved sign-in (see below) | `autofill fill FIELDS`, `autofill`, `autofill off` |
| A page's script tapping an element by its text | `tap-text TEXT` (answered `tapped X,Y` or `not found: TEXT`) |
| Locale, text size | `locale xx-YY`, `fontscale N` |
| Mute audio, blank video, animation speed | `audio on\|mute`, `video on\|blank` (new codecs only), `animscale 0\|0.5\|1\|1.5\|2\|5\|10\|toggle`; not `audio off` / `video off`, which change the decoder list and are launch-only |

Anything else (`shot FILE`, `record`, `pick FILE`, `quit`, ...) never reaches an instance from a tab: those read or
write files on the machine.

**Shell commands** (issue 397). The launch options (`--activity`, `--broadcast`, `--setting`) cover a session's first
moment; a tab's `shell ID LINE` message runs an `adb shell` command line in the running session, with no adb device. ID
is the tab's own tag (letters, digits, `_`, `-`, at most 24), LINE one line of at most 4000 characters, and the answer
is `a {"id": ID, "status": N, "out": TEXT}` (the exit status and what the command printed, at most 256 KB, and `"truncated": true` when there was more) or
`a {"id": ID, "error": TEXT}`. A page may run one command per message, without `;`, `&&`, `||`, a pipe or a
redirection, and only these:

| Command | What it takes |
|---|---|
| `am start` (`start-activity`) | `-W`, `-a ACTION`, `-d URI`, `-t TYPE`, `-c CATEGORY`, `-n PKG/CLASS`, `-p PKG`, `-f FLAGS` and the extras below; a component or package must be the app's own |
| `am broadcast` | the same but `-W`; sent to the app's own package (`-p` is added when the line names neither it nor a component), ordered, and the answer has the result code (`Broadcast completed: result=N`); lines sent at once run one after another, as two in flight to one receiver ended the app (issue 412) |
| `settings get\|put global\|secure\|system KEY [VALUE]` | as `adb shell settings`; `animator_duration_scale`, `font_scale` and `bluetooth_on` are the device controls they are over adb |
| `cat PATH` | one file inside the app's `getFilesDir()`, `getCacheDir()`, `getExternalFilesDir(null)` or `getExternalCacheDir()` (as `/data/data/PKG/files/NAME`, `/sdcard/Android/data/PKG/files/NAME`), after `..` and symlinks; read only, at most 256 KB; a path outside them, a missing file or a directory is status 126; binary files come back as text, and of a file over the cap the answer has the start and `"truncated": true` |

Extras are the ones `--broadcast` takes: `--es`, `--ez`, `--ei`, `--el`, `--ef KEY VALUE`. Anything else (`pm`, `input`,
`ls`, `cat` of anything else, `logcat`, `apksim CMD`, `am instrument`, `am startservice`, an `intent:` URI, another package) is answered
with status 126 and `apksim: not allowed from a page: WHY`, and nothing runs. What is allowed is wider than the launch options
(any Settings key, any of the app's activities, exported or not, any broadcast action, at any time) but stays inside the
app: a URI or extra may name a file (`-d file:///...`), which only the app itself then reads.
`settings put` of `font_scale` and `animator_duration_scale` takes the ranges the page's own controls send (0.85-2,
0-10). The package pin is decided from the options as parsed: `--es -p x` is an extra and pins nothing. The instance checks the line (`TabShell`, the `tabshell` control command, which only the server
sends); the server passes it on as base64 on a control connection of its own, at most four at a time per session, so a
command that waits holds up no input. It is on by default on a server (unlike `--allow-rec`), since it reaches only the app itself and the files it wrote in its own folders;
the `i` message says `"shell": "limited"`; `--no-shell` turns it off (`"off"`,
and every `shell` is answered with an error). The page has an "adb shell" card for it (a leading `adb shell` is
dropped from what is typed) and `window.apksimShell(LINE)`, a promise of the answer, for a host page's script.
apksim runs one app: a broadcast aimed at another package, or a setting another app would act on (a screen reader
named in `enabled_accessibility_services`), has nothing to reach, so `result=0` with no receiver means nobody was
listening, not that sending failed. `scripts/tabshell-check.py URL [--token FILE] [--off]` checks it (CI:
`ci-smoke.sh`), `scripts/shell-page-check.py URL` the page's card in Chrome.

**Signing in with a page's saved values.** A page that keeps a visitor's test account can sign the app in by the
fields' labels rather than by where they are on screen: `autofill fill FIELDS`, FIELDS URL-encoded as a form is (what
`URLSearchParams` writes): `Email+or+username=me%40example.com&Password=...&submit=Sign+in`. `encodeURIComponent` is not
enough: it leaves `!'()` as they are, and serve refuses them. Each key is the text a person reads for a field (its
placeholder or hint, or the label just above it), and `submit` the button's text (a blank one presses nothing).
The instance looks for a screen with every named field for 10 s, waits until they have sat unchanged for 1.5 s, fills
them, checks they stuck and presses the button, as its own saved sign-ins do (docs/internals/media.md). It answers
`r autofill: waiting`; `autofill` is then answered with where it is: `waiting` (no form with every field yet),
`filling`, `done: filled A, B; pressed X`, `gave up: WHY`, `idle: no form within 10 s`, or `disarmed` after `autofill
off`; before any `autofill fill`, a server's instance answers `off (--no-autofill)`. It works on any device, size, orientation or layout (a banner above the
form, a different build's spacing), since nothing is placed by pixels. The values are never logged (the instance logs
the length) or answered, a password stays out of recordings, and `--no-autofill` does not stop it: that switch keeps
the server owner's saved sign-ins out, and these are the page's own. A screen before the form (a welcome screen's "Sign
in" link) is passed with `tap-text TEXT`.

**Links the app opens, and browser sign-in** (issue 336). A server's instance has no browser, so a web link the app
opens outside itself (a Custom Tab, an OAuth SDK's authorize page) is told to its tab: the instance's `hostwatch`
control connection names it, serve sends `d {"link": URL, "redirect": REDIRECT|null}`, and the page shows a card with
the link for the visitor to open in a tab of their own. Nothing is opened by the server or without a click. When the
link has a `redirect_uri` that one of the app's own filters takes (`redirect`), it is a sign-in: the browser cannot show
the address the provider redirects to (a custom scheme, or an App Link of the app's), so the card has a box for it, and
the pasted address is sent as `open URL`, which reaches the app's redirect activity as on a device.
`scripts/serve-link-check.py URL [--token FILE] [--state DIR]` checks it with the test app's `apksim://signin`.

"Copy link" puts a URL on the clipboard that opens a new session in the same state: the app, device, orientation,
appearance, locale, text size and the last deep link opened. It does not carry what the app did since (navigation inside the app
that no deep link names, data entered).

**Failed requests** (issue 712, serve and beam): `network failures` is answered `r network: N failed: LAST | LAST`, the
app's failed requests since launch (failed connects and lookups, replay misses and, while the tap reads, exchanges with
no answer or a 5xx), with or without the network inspector. A host's address that failed is not one when its next address
then connected (issue 740: IPv6 on a server without IPv6 routing). The last few name hosts (and URLs, while the tap reads), so
they reach a tab even where the inspector is off. It is read only (`network failures clear` is refused: the count is the
instance's) and does not count as input for `--idle`. On a device session it answers an error: there is no count there.
Not done: a structured message, and a push when it changes.

### Status

- `GET /api/status`: limits, the standby (Mac), each APK's cache state (above), and each session: app, device, PID,
  resident memory (RSS), Java heap in use, time to first frame, idle time, frames sent.
- `GET /api/health`: needs no token, for HTTP readiness and liveness probes and load balancers. `200 ok`, or `503 not
  ready: REASON` when a session could not start: no launcher, `STATE/serve` or its `logs`, `uploads` or `downloads`
  folder not writable, or less
  free disk there than 512 MB plus `--max-upload`. It says nothing else; `/api/status` stays behind the token. An `--allow-origin` page can read it.
- The tab shows its own session's numbers in a bar under the screen, and the stream's fps and latency.

### Security

- Loopback by default; any other bind address needs `--token`. With a token, every request but `/api/health` needs it
  (cookie, `Authorization: Bearer`, the one-time `?token=` link, or `?token=` on an embedded page's own requests).
- Instances' control channels stay on loopback, and serve never starts them with `--adb` (the adb device has no AUTH).
  A tab's `shell` message ("Shell commands" above) is not that device: four allowlisted commands for the session's own
  app, checked in the instance, off with `--no-shell`.
  In a container, only serve's port is published.
- A tab's `open URL`, and the `open=` parameter of a link to the page, reach the app's deep links whether or not their
  filter has `BROWSABLE` (issue 1046; without it the filter needs `DEFAULT`), so also links an app keeps from web pages,
  such as test automation's. `--no-shell` does not narrow this. Leave such filters out of a build whose visitors should
  not reach them.
- With `--allow-share`, a session's link (`/?join=ID&key=KEY`, 128 random bits, told to that session's tab alone) lets
  its holder load the page and watch that one session without the token, until the session ends; it opens no `/api`
  route and a viewer's socket takes no input ("Shared sessions" above). Whoever has it sees that screen.
- At most 128 connections at once (open sessions' included; not viewers' sockets once joined, which `--max-viewers`
  bounds per session), taken before anything is allocated for one; a request's
  head must arrive within 10 s in all, so idle or trickling connections cannot use up memory or descriptors. (They
  can still keep others out while they last: put a server open to the internet behind a proxy that limits per client.)
- The page cannot be framed by another site (`frame-ancestors 'none'`, `X-Frame-Options: DENY`): no clickjacking of
  its controls. `--allow-origin` lets only the origins it names frame it.
- What a visitor types is not kept: the instance logs `type (N characters)`, not the text (passwords, pasted tokens).
- WebSocket upgrades and POSTs must come from serve's own page or an `--allow-origin` one: any other `Origin` is
  refused (a web page elsewhere cannot drive a local session), and on a loopback bind the `Host` header must name a
  loopback address (DNS rebinding).
- `POST /api/apps` makes serve fetch a URL anyone with the token names, from serve's network (http and https only).
  That is no more than an app run there can do, but on a server whose network reaches internal services, keep the
  token to people trusted with that. Launch options are limited to the list above.
- Uploads: at most `--max-upload` MB, must be a ZIP (an APK), stored by content hash under `STATE/serve/uploads`,
  reachable only through an unguessable id that is not listed anywhere (only the uploader's tab, and links it copies,
  know it). Uploads unused for a day are deleted.
- The log endpoint serves what the instance printed (its own and the app's log lines), to token holders only, and
  only that text; sessions' logs can hold whatever an app logs, so treat the token as access to them.
- The app data slot is erased at the end of a session (above), unless the session was started with `keep=KEY` on a
  server with `--keep-max` (kept sessions, above): then it is kept, under that key and the server's token, until
  `--keep-days` unused, `--keep-max` or a `DELETE`. Apps run in apksim's sandbox on the Mac
  (`sandbox-exec`: no writes outside apksim's state folder, no reads of credentials), and the container is the
  sandbox on Linux. A session's JVM maps its startup cache at a fixed address (the launcher's
  `-XX:ArchiveRelocationMode=0`: ~38 MB of each session shared rather than private, docs/perf-plan.md), which gives up
  the random placement of its class metadata; a server that runs APKs with native code it does not trust can keep the
  JDK's relocation with `APKSIM_AOT_RELOCATE=1` in serve's environment (`docker run -e`), which its sessions inherit.
  This keeps sessions' data apart for ordinary apps; it is not a boundary between hostile APKs run
  by different people on one machine, which can read the state folder: give each trust boundary its own serve (its
  own container).

### Run on this Mac (`--allow-beam`)

With `--allow-beam` the page offers "On this Mac" to a visitor whose Mac runs `apksim beam` (docs/beam.md: the
agent, its prompt, its protocol and what was checked): the app runs there, on their hardware, and the tab draws its
stream as it draws the server's, so no server session is used. Serve adds `GET /api/beam` (the agent's port,
`--beam-port`, default 47474), `GET /api/apps/ID/beam` (name, size, SHA-256, launch options) and `GET /api/apps/ID/apk`
(the APK, which the tab passes on when the agent does not have that build), behind the token like everything else,
and lets the page reach `http://127.0.0.1:PORT` in its CSP. The beam answer also carries a ticket (HMAC-signed with
a key serve makes at its start, for that app and its SHA-256, good for 5 minutes), and `GET /api/beam/apk?ticket=T`
serves that one APK to whoever holds the ticket, without the token: the visitor's agent downloads the build itself
with it, and only when that fails (a sign-in it cannot pass, a firewall) does the tab relay the APK. Off by default: it
lets token holders, and the agents they hand a ticket to, download the APKs they can run. A session on the visitor's
Mac also offers "Fill the page" (the display sized to the stage at the browser's pixel ratio) and "Show in
Simulator", which only the agent accepts (docs/beam.md, phase 3). Changing where the app runs during a session moves
it: the other side starts beside it and takes over on its first frame, with no blank frame between (phase 4).
With "With its data" the move takes the app's data too (phase 5), relayed by the tab when the visitor's agent cannot
download it itself (a sign-in in front of the server). While the visitor's agent asks its owner whether this site may
run apps there, the page says so ("apksim is asking on this Mac"). A page that draws the stream itself follows
docs/beam.md, "Beam client protocol", and may also name where else its build can be downloaded (`source`, an artifact
store), which the agent uses only for addresses its owner allowed (`apksim beam config allow-download`, docs/beam.md
"Builds from an artifact store").

`--offer-install` (needs `--allow-beam`; off by default) also shows how to get apksim to a visitor who has none: a
public server where people try an app before installing anything is where they would want to go on on their own Mac
(120 fps, adb, offline). The page shows a "Run it on your Mac" card, with the README's install commands (`brew install
aglose/apksim/apksim && apksim beam install`, one line: Homebrew's trust prompt reads single keys, so a second pasted
line could answer it) and a Copy button, when
all of these hold: the browser says it runs on a Mac (not one that says it is Intel), it is one where beam is offered
(it knows the `loopback-network` permission, and the visitor has not refused it), no agent of a protocol in common has
answered, and a session on the server has shown frames for 20 s (or at once, when the visitor picks "On this Mac" and no
agent answers). It is the first card of the side panel, takes no focus and asks nothing: before the visitor presses
something the page sends no request to the agent's port, so a visitor without apksim sees no browser prompt (a page at localhost, for
which the browser never prompts, does ask it on load where this browser last ran on this Mac). "Continue
on this Mac" asks the agent (the browser's prompt the first time); with none yet it waits, asking every 3 s for up to 15
minutes once the browser allows it (never while its prompt is unanswered, which would bring the prompt back), and when
the agent answers, the session moves there as the menu moves it, with its data unless "With its data" is unticked (the
agent then asks its owner whether this site may run apps there, as for any new site). Coming back to the tab with the
permission given checks once and says when apksim is ready. "Not now" hides it for 14 days in that browser. Never in an
embedded page (the host page decides what its visitors see: it can read `offerInstall` in `GET /api/beam` and offer it
itself), nor on a share link or the compare page; `?install=0` in the page's address turns it off for that page.
Nothing is sent anywhere but the server and 127.0.0.1, and the page loads nothing from elsewhere. Off by default because
it shows something to visitors without apksim, which `--allow-beam` alone never did, and a self-hosted server may
distribute apksim another way (an internal mirror, a pinned version: `apksim use`). Checked by
`scripts/beam-onboard-check.py` (Chrome).

### Sound

`/ws?audio=stream` (the page's "Sound" box) asks for the app's sound (issue 532). The instance's AudioTracks, which
play on the Mac's output (`ShadowSimAudioTrack`), and the sound of its MediaPlayers (`SoundOut`) are also copied by `AudioTap` while a session listens (the
instance's `audiowatch` control connection; nothing is copied otherwise, and a slow tab loses chunks, never the app's
output) and sent to that tab alone as text messages `u PRESENTED_US TRACK RATE CHANNELS BASE64`: 16-bit little-endian
PCM, at most 20 ms each, per AudioTrack. `PRESENTED_US` is epoch microseconds, the clock of the screen frames' header:
when the chunk's first sample is expected to play (written, plus what the track still had queued). The page plays a chunk
at that time on its own clock plus 120 ms (chunks within 30 ms of following one another are joined sample to sample),
so a lost chunk leaves its gap and one that arrives after its time is dropped, never played late
(`window.apksimAudio()` counts chunks, drops and resyncs). The copy is taken at the volume the track plays at,
its own (`AudioTrack.setVolume`) times its stream's (`setStreamVolume`, `adjustStreamVolume`, volume keys), so a
ducked, faded or turned-down track is quieter in the tab too. Browsers start sound only after a click or tap, so the
"Sound" box is that gesture: the page resumes its `AudioContext` when it is ticked. The `i` message says `"audio":
"stream"` when the session can stream it (a Mac's or the Linux image's instance), else `"off"` (`--audio off`). `audio stream off|on` stops and starts the
copying without touching the app, and `on` also starts it in a session that did not ask at its start; `audio mute` still decides what the Mac plays, and the stream carries the sound either way. Viewers
of a shared session never get sound.

PCM is about 1.9 Mbit/s for 44.1 kHz stereo as the tab gets it (Base64), which a real link shares with the video.
`/ws?audiocodec=opus` (the page asks whenever WebCodecs' `AudioDecoder.isConfigSupported` accepts Opus, mono and
stereo at 48 kHz; `?audiocodec=pcm` in the page's address keeps PCM) takes it as Opus instead: text messages
`o PRESENTED_US TRACK 48000 CHANNELS BASE64`, one 20 ms Opus packet each (RFC 6716, no container), asked
at 96 kbit/s VBR for stereo (64 for mono): as the tab gets it (Base64 and the line's fields) about 140 kbit/s from the
Linux image's libopus and about 105 from a Mac, whose AudioToolbox encoder stays under the rate asked. `PRESENTED_US` is the packet's first decoded sample's time,
on the same clock as `u` messages, so the page plays a decoded packet exactly as a PCM chunk (the same delay, joins,
resyncs and drops). The instance encodes on its own thread, resampling a track that is not at 48 kHz (44.1 kHz,
22.05 kHz...) first: on the Mac with AudioToolbox's Opus encoder, in the Linux image with libopus (`libopus0`). A
track of more than two channels, and every track of an instance with no encoder, still comes as `u` messages, so a page
that asks takes both kinds; one that does not ask never gets `o`. A page whose decoder fails sends `audio codec pcm`
and goes on with PCM (`audio codec opus` turns it back); a reloaded page that rejoins says again what it takes.
`window.apksimAudio()` counts `packets`, `decoded` and `decodeErrors` beside the chunks, and names the `codec` it
played. Opus adds about 30 ms before a packet leaves (the 20 ms frame filling, and the encoder's 6.5 ms lookahead),
taken from the page's 120 ms margin, not added to when the sound plays. The end of a sound waits in a partial frame:
it goes padded with silence as soon as the track pauses, stops or is flushed (ahead of its time: a player stops its
track once it has written the last samples), and otherwise once the track has written nothing for 25 ms and what it
wrote has played 40 ms ago, at most about 67 ms after its time, so a link of 40 ms each way still leaves it within the
120. With `--engine art`, the mixer copies sound in 10 ms blocks. While more samples are queued it can catch up
after a late wake without the encoder putting silence in the middle of a clip. The page still drops late packets.
It keeps a decoder per track for at most 30 s of silence (16 at most), and closes them all when its socket closes
or the app restarts its process.

Not done: a per-session switch for viewers, a beam session in a tab (the agent's route is not checked), sound in
compare mode's panes, and a seekable resync beyond dropping late chunks. `scripts/audio-tap-check.py PORT CLIP.aac`
(an instance), `scripts/serve-audio-check.py URL APP_ID` (a running serve: PCM and Opus, the test app's Settings >
Media clip, the packets decoded with libopus; CI runs it against the Linux image) and `scripts/audio-page-check.py URL`
(Chrome: what the page plays, PCM and Opus; by hand) check it.

On Linux (issue 545) a track has no sound device: `VirtualOut` is its output, a clock that moves the playback head at the
track's rate from `play()`, takes writes into the track's buffer and makes a blocking write wait for room, so a
player paced by the track (ExoPlayer's audio sink) sees the Mac's timing, listener or not, and nothing is played
locally. `AudioTap` copies the writes as on the Mac, so pages change nothing. Running instances only (test runs keep
Robolectric's AudioTrack); `--audio off` keeps it too; `-Dapksim.virtualAudio=true` uses it on a Mac, without CoreAudio. The
image's MediaCodec has AAC and MP3 decoders (libavcodec, issue 548: docs/linux-docker.md "Audio"), so a player's compressed audio is
decoded and reaches the tap as on the Mac; an image built with `--build-arg AUDIO_DECODERS=` (empty) has none, and only PCM
an app writes itself (WAV, say) reaches it.

### Not in scope (yet)

- A mix of viewers' hearing the sound, the tab's microphone, the Mac's own camera (an app launch option `--camera fake` gives a session the test pattern, and a tab may
  send `camera pattern` or `camera off`; never `camera image`, which names a host file), `sysfs /sys/PATH VALUE` and `sysfs clear /sys/PATH` (a hardware state file under `/sys`: a plain path, a value of at most 128 characters), the soft keyboard (a hardware keyboard counts as connected, as in the Mac window), two-finger
  gestures from the browser, pickers that open a file (`pick`; a folder or a place to save a file is chosen in the app's own screen, on the instance's /sdcard), multiple tabs sharing one session.
- A pool of more than one warm standby (one per apksim folder today, refilled ~2 s after each launch: a second
  session within that time launches cold).
- Other video codecs (AV1) and sending only the changed region of a JPEG frame.

## How it is built

- `dev.apksim.serve.Serve` (in `apksim.jar`, run by the launcher's `serve` subcommand on a plain JVM, no
  Robolectric): an HTTP/1.1 server with WebSocket (RFC 6455) written on `java.net` sockets, one virtual thread per
  connection. `serve.html` (a resource in the jar) is the whole page: no external scripts, styles or fonts.
- `Session`: starts `apksim` as a child process, reads `[apksim] control port N` from its stderr (the rest goes to
  `STATE/serve/logs/<session>.log`), opens two control connections (commands, pipelined; and the stream), and
  relays both ways.
- In the instance: `FrameStream` (raster thread → latest frame → encoder thread → each subscriber; one H.264
  encoder shared by every H.264 subscriber, `dev.apksim.video.H264Encoder`: `native/h264enc.m` on the Mac,
  `native/linux/h264enc_linux.c` in the image, which opens libopenh264 with `dlopen`), `Control` serves
  each connection on its own thread (before: one client at a time), and the `stream` and `redraw` commands. `stats`
  reports the PID and data slot.
- Clock: the tab sends `t <its time>` and serve answers with its own, so the tab can put frame times on its clock.
- Uploads: stored by content hash, so the same APK uploaded twice shares apksim's per-APK caches (translated
  classes, extracted libraries). No quota beyond `--max-upload` per file: a server open to many people needs its own
  disk limit.

## Checking it

`scripts/serve-check.py URL [--token FILE] [--upload APK]` drives a running server as a tab does (WebSocket, frame
acknowledgements, the same commands) with the test app: it checks the token, a cross-origin WebSocket, a refused
command, the upload limits, then taps the FAB, drags, scrolls, types, switches tabs, turns on dark mode and rotates,
checking that frames follow each, and that closing the tab ends the session. It also checks `/api/health` without the
token, a chunked upload, and that URL adds with a disallowed launch option or a non-http URL are refused; with
`--allow-origin ORIGIN` (one the server allows) that origin's WebSocket and framing and the embedded token link; URL may
include a path (`http://host:port/sim` for `--base-path` or a proxy's prefix); with
`--add-url URL [--add-options JSON]` it runs the session on that APK, added with `POST /api/apps`. It checks that custom
`--device` values outside the rules are refused and `/api/devices`; with `--device-size NAME=WxH@density` (as the server
was started) that a session on NAME shows that many pixels, that switching to the tablet and back resizes it, and that a
spelled-out size or unknown name is refused; with `--app-default-size WXxHY` (pixels, on an app whose launch options have
`--device`) that a session naming no device shows it. Then a second tab
asks for H.264 (`--h264 required|optional|skip`; CI requires it): the first frame is a keyframe with SPS, PPS and IDR,
a drag gives delta frames only, a `key` request on a still screen brings a keyframe, a tab that stops acknowledging
gets at most its window (two on a fast link, up to `--in-flight` on a slow one), and once it acknowledges again the stream resumes at a keyframe. It prints the numbers
below.
`scripts/ci-smoke.sh` runs it against the Linux image with a token on a non-loopback bind, as CI does.
`scripts/share-check.py URL [--token FILE] [--viewers 200] [--server-max N] [--stall]` checks shared sessions against a
server started with `--allow-share`: the link's rules (a wrong key, another session's key, another Origin, an ended
session; no token needed, nothing else opened), one viewer (the still screen at once, the tab's frames byte for byte,
every input and command refused, the count told, a hidden tab not freezing it), then `--viewers` at once, a few of them
slow: each must get a first frame, a keyframe first, a chain with a keyframe after anything it missed, and the stream's
frame rate, while the tab keeps its own. The viewers are `scripts/share-swarm.java` (a thread each, on the build's JDK:
a thousand) or, with `--swarm python`, the script's own processes (CI: 40 against the Linux image). `--server-max N`
checks the place past `--max-viewers`, `--stall` that a viewer acknowledging nothing is dropped after 30 s,
`--server-pid PID` reports serve's CPU, `--off` that a server without the option shares nothing.
`scripts/kept-check.py URL --state DIR [--token FILE]` checks kept sessions against a server started with
`--keep-max N --max 2` or more (DIR is its state folder, where it looks at the running app's data slot): a key's
pushed files and /sdcard are there for the next session on that key and not for another key, a key in use gives `busy`
or `409`, a reopened session's change is kept in turn, a restart on the same key starts on the last change, and
`DELETE` forgets it. `--exec "docker exec NAME"` reads the slot inside a container; `ci-smoke.sh` runs it against the
Linux image.

## Measured (2026-11-05, test app, phone 822x1782)

Mac: M4 Pro, 12 cores, the server and the client on the same machine. Linux: the image on Colima (4 CPUs, 8 GB, x86-64
under Rosetta), the client on the Mac through the published port.

| | Mac | Linux image |
|---|---|---|
| Session start to first frame in the tab | 0.26-0.45 s (warm standby, 5 runs) | 6.3-9.9 s (cold launch; a plain cold launch in the image: 11.4 s) |
| Tap to the next frame received | 24-26 ms | 44-61 ms |
| Frame presented to received (clocks matched) | 5-6 ms | 7-10 ms |
| JPEG encode, quality 80 | 4.1-4.4 ms (tablet 2560x1600: ~12 ms) | 5.5-6.8 ms |
| Frame size | 40 KB (list), 74 KB median over a session, 99 KB (Shader tab) | the same |
| Stream rate, endless animation (Shader tab) | 118-120 fps | 1-2 fps: the shader runs on the CPU there, the app's own rate |
| Stream rate while dragging (one move every ~11 ms) | 85-89 fps | 70-79 fps |
| Memory per session (resident) | 370-620 MB | 680-770 MB (2026-11-15, at the end of the check: 679-686 MB; the arm64 image, native: 499-519 MB; idle: docs/linux-docker.md "Memory") |
| The server itself, idle | 86 MB | 92 MB (the container) |

- Each frame is sent only when the screen changed: a still screen costs nothing after its first frame.
- Four sessions started at once on the Mac: the one that took the standby showed its first frame after 0.9 s, the
  three cold ones after 2.7-2.8 s, each ~400 MB; the stream kept 77-104 fps on the Shader tab in all four.
- Bandwidth: ~3-5 MB/s while scrolling, up to ~12 MB/s on a full-screen animation at 120 fps. On a slow link the
  acknowledgements hold the server back to what the tab draws, so the tab sees fewer, current frames rather than a
  growing delay.

### H.264 against JPEG (2026-11-07, Mac, test app, phone 822x1782, `--bitrate 4000`)

`serve-check.py`'s two tabs on one server, and the page itself in a Chromium tab (WebCodecs, hardware decoding):

| | JPEG (quality 80) | H.264 |
|---|---|---|
| Dragging the list (one move every ~8 ms) | 3.1 MB/s, 82 fps | 0.08 MB/s, 72 fps |
| Shader tab (full-screen noise, 120 fps) | 11.3 MB/s, 96 KB a frame | 0.50 MB/s, ~4 KB a frame |
| Average frame over a session | 72 KB | 3.5 KB (the first keyframe ~10-40 KB) |
| Encode, phone | 3.7 ms | 5.3-5.6 ms (VideoToolbox, waited for) |
| Encode, tablet 2560x1600 | ~12 ms | ~6 ms |
| Page in Chromium, Shader tab | | 120 fps drawn, frame presented → on screen 7 ms |

- 40x less while scrolling, 20x less on the animation. Text and edges on still screens come out as sharp as JPEG's
  (41.7 dB PSNR against a screenshot after a scroll, with the two sharpening passes); fine noise at 120 fps is
  visibly blockier at 4 Mbps (`--bitrate` raises it).
- VideoToolbox's encode is waited for on the encoder thread, ~2 ms longer than JPEG on a phone screen, which costs
  some frames while dragging (72 against 82 fps); on a tablet screen it is half JPEG's time.
- Linux: OpenH264 in software (the image). From CI's run of the check (x86-64 image on a GitHub runner, 2026-11-08),
  with the encoder's first settings (its screen-content preset): dragging 3.1 MB/s, 75 fps with JPEG, against 0.07
  MB/s, 51 fps with H.264; encode 17 ms median (JPEG 8 ms). The Shader tab runs on the CPU there (a few frames a
  second), so it says nothing about the stream.
- Linux since 2026-12-15 (the camera preset, the budget following the time between frames, a vectorized conversion;
  docs/internals/serve-and-beam.md "Linux encoder"), the arm64 image on Colima (4 CPUs for the container), the check
  twice against 0.92.0's image, interleaved: H.264 encode 10.5-10.8 → 2.4-2.6 ms median, drag 82-83 → 78-81 fps (the
  check's drag moves every ~11 ms: the app's rate, not the encoder's), 0.11 → 0.17-0.18 MB/s; the Shader tab's
  9 fps 0.05 → 0.22 MB/s (frames 110 ms apart get 3x the share). On recorded phone frames (the test app's lists, six
  screens switched, a dense synthetic feed, 4000 kbps): a frame encoded in 1.6-2.5 ms instead of 9-12 (a new screen
  6 instead of 24-53), the BGRA to I420 conversion 0.24 instead of 1.44 ms, still screens settling up to 5 dB sharper
  (luma PSNR: the test app's lists 52.9 and 50.2 dB against 47.6 and 45.1; after a new screen 42.2 against 38.4), the
  dense feed scrolling at 4.2 Mbps and 36.6 dB (was 3.2 Mbps, 35.1 dB at 60 fps, and 5.4 Mbps at 120 fps). Before,
  `--bitrate` above 4000 changed little on Linux; now 6000 settles a new screen at 47.2 dB.
- The latency figures in the tab (and the check) compare the instance's clock with the tab's after matching them
  over the WebSocket (the quickest of a few round trips), so they hold across machines.
