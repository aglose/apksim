# apksim serve, apksim beam and the MCP server

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## apksim serve (APKs in a browser tab)
The browser UI lives in `serve.html` in the runtime resources. It stays self-contained, including the inline
copy of `website/assets/logo.svg`. Its device controls sit next to the screen on wide displays and below it
at 760 px and narrower. Keep the Start and Stop buttons together when the header wraps. Check normal, view-only
and embedded pages when changing the layout, including `controls=0`. The image in the README and on the site
comes from the running page (scripts-docs-ci.md).

`./apksim serve [--port 8080] [--bind ADDR] [--token FILE] [--max 4] [--idle 600] [--apps DIR|FILE]... [--max-upload MB] [--allow-share]`:
an HTTP server whose page (one self-contained file) runs a listed or uploaded APK per tab and streams it; docs/serve.md
is the spec, the security model and the measurements. Each tab is an ordinary launch (`--headless --fresh --control
auto`, warm when the standby is ready: by default on the Mac and Linux, `--warm-standby 0` off, issue 561; serve refills it, none while the sessions are at `--max`, launch.md "Warm launches"; headless, so a focused field's caret is drawn but does not blink: `Snapshot.steadyCaret`; serve passes no `-Dapksim.caretBlink`), read from its stderr (`[apksim] control port N`;
the rest goes to `STATE/serve/logs/<session>.log`). Serve opens two control connections: commands, pipelined, and
`stream ... bars` (the system bars drawn into the frames, as the Mac window draws them: `StreamBars`, issue 738),
after which `FrameStream` sends each presented frame that differs from the last as a JPEG (Android's encoder,
on its own thread; `redraw` makes the Host draw one for a new subscriber, or, for an app in the background, which draws nothing, gives it the placeholder the window shows, `FrameStream.placeholder`; `FrameStream.hidden` drops every other frame meanwhile, such as the black one a `shot` draws after the idle trim; the last subscriber to go takes the buffers and the encoder thread with it, so the next never starts with an old frame: `client-check.sh`), or as VP9 / H.264 when the tab asked
(`codec=vp9,h264` or `codec=h264`, sent by the page after probing WebCodecs `VideoDecoder.isConfigSupported` for `vp09.00.41.08` and `avc1.640033`) and the instance has a matching encoder (`VideoEncoder`: `Vp9Encoder` via `libvp9enc.so` on Linux, `H264Encoder` via VideoToolbox on macOS or OpenH264/x264 in the image; "Linux encoder" below), answered `c vp9`/`c h264`/`c jpeg`: no reordering, keyframes only at the start, a size change or a `key`
request, and a still screen encoded twice more to sharpen it; `--bitrate` (4000 kbps, pinned when given; otherwise `serve`
adapts between 1000 and 16000 kbps with `serve.BitrateAdaptor` via `bitrate KBPS` on the stream connection, updating
VideoToolbox's `AverageBitRate`, `libvpx`'s `vpx_codec_enc_config_set`, or OpenH264's `ENCODER_OPTION_MAX_BITRATE`/`ENCODER_OPTION_BITRATE` in place without
reopening or forcing a keyframe; `scripts/check-bitrate.sh` in CI; `s` stats `bitrateKbps`), `--codec auto|vp9|h264|jpeg` pins or disables video.
With `still=1` (the page asks when it decodes H.264 and has `createImageBitmap`; `?still=0` off) serve asks the stream
`... h264 KBPS still bars`, and after the second refinement `FrameStream.Stills` sends the same pixels once more as a
PNG flagged 2 at offset 20 (a lossless 4:4:4 picture of the settled screen, cropped to the video's even size and
sent with its header, so an odd-sized screen does not resize the page's canvas twice per settle; its own thread, nice
10 on Linux, which ends once no subscriber asks and nothing is pending and is started again by the next `post`; a job
that throws, an OutOfMemoryError in `Bitmap.createBitmap` say, loses that still only and is logged once; the previous
one reused when the pixels and size are the same, dropped when an H.264 frame went out meanwhile or the subscriber waits for a
keyframe, and sent once what is queued has gone: dropped while the last refinement still waited for a busy machine to
send it, no other came; with the sender held back 50 ms `share-check.py` failed so every time). Outside the chain everywhere: `Session.readFrames` queues it only when the tab asked (`tabStill`, set again by
a rejoin's `still` param, under the session's lock once the hold's token matched) and nothing waits, else puts it aside
(`asideStill`, queued by `acked` once nothing waits: a still dropped there leaves the screen at its H.264 version until
the next change), a newer frame removes it, its ack skips the pacer and the ack round trips (`flying`'s third value;
acks are not matched to frames, so a still's ack that comes before an earlier video frame's takes that frame's entry:
the counts stay right and the pacer sees one sample early, left as is), it is not in `framesSent` or the frame interval (`stillsSent`, `stillsDropped` in `s`);
`Viewers.Viewer.offerStill` only to a viewer that asked (put aside likewise), never setting or clearing `needKey`; serve.html's `onStill`
and compare.html's `stillFrame` draw it only if no video frame came meanwhile, once the decoder is empty or, past
`STILL_WAIT_MS` (150), at once, the frames still in the decoder (all older: `seq <= stillSeq`) then not drawn when
they come out, never touching the decoder or `needKey`; `apksimStats()` has `stillsIn`, `stillsDropped`,
`stillsFailed` (logged) and `stillsWaited`. An early run of `still-page-check.py` failed once in eight (the still
page's canvas at its H.264 version, 44.7 dB): with these counters, 37 runs later (12 before the wait's cap, 25 after)
all passed with no still dropped, failed or waiting on the decoder, so the decoder never held a frame there. The likely
cause was the check, which read the canvas a fixed 3 s after the first still: the test app's first screen changes
again ~0.5 s after it settles (a second still follows), and on a busy machine the read could fall between that
change's video and its still (the H.264 page read 44.73 dB once and 44.07 dB otherwise: two states). It now waits until
the page's counts and canvas have not changed for 1.5 s. Formats measured (docs/serve.md "Stream"): PNG beat Skia's lossless WebP in size at the same
speed; lossy WebP is 4:2:0. Checks: `scripts/still-frame-check.py PORT` (an instance: PNG == `shot`, deltas after,
none for a stream that did not ask; ci-smoke's app part), `serve-check.py`'s `check_still` (after a still at most as many
keyframes as the server counted drops, `keyDrops`, since a busy machine's tab can fall behind: issue 1870) and its no-still assertion,
`share-check.py` (a viewer that asks gets one, one that did not none), `scripts/still-page-check.py URL` (Chrome: the
canvas == `shot`; Mac, not CI). Not done: JPEG streams (no flag byte; a JPEG page could take a PNG by its magic), and
`viewport`'s k = 2 is kept (a still is at the encoded size: with the canvas shown at half size or less in device
pixels, the pixels it drops are not on screen anyway).

The page's decoded queue (`present`, `presentTick`) uses the original server timestamps so clock offset
updates cannot change the spacing. From four consecutive pictures at most 64 ms apart with at most
100 ms between decodes, `playoutDue` targets the best ping RTT plus p95 jitter, capped at 50 ms.
The target rises by at most 2 ms per frame. Applying the whole budget on frame four left five
empty refreshes in a row at 100 Hz and 90 ms RTT. A smaller budget takes effect immediately.
At sample four and every eighth sample it sorts up to 48 recent decode times minus source times.
The minimum includes any clock difference and serves as the floor. Jitter is p95 minus that floor.
A picture is due at its source time plus floor plus target, at most 50 ms after decode.
The next refresh draws it. Pictures waiting for a future deadline do not count as a backlog.
Overdue pictures can be skipped. An idle restart or still PNG supersedes buffered video. A hidden tab
keeps just the newest frame. Closing a session releases its pictures. The cap of eight covers six 120 Hz intervals plus two frames across a
refresh boundary. `?playout=0` keeps the two-frame queue. The page still measures vsync phase at decode.

`scripts/playout-check.cjs` feeds the page's frame handlers a 100 Hz stream with an extra 24 ms of
delay every eighth frame and in-order delivery. Of 130 refreshes after warm-up, 16 had no new frame
with playout off, zero with it on (10 and 90 ms RTT, JPEG, H.264 and VP9, simulated decoders).
The smooth 90 ms case checks the first 500 ms after startup, a timestamp jump and idle. It fills
to 50 ms without missing two consecutive refreshes. A 60 Hz display with a 120 Hz source checks
the eight-frame cap and skips overdue frames.

Two interleaved five-second Shader runs with the test app and `beam-parity.py` (Mac window, then
local Chrome H.264 with `?playout=0`, then the default) showed a new frame on 97/99%, 92/98% and
98/98% of refreshes respectively. Median present-to-drawn times in Chrome were 19.9/12.0 ms off
and 20.3/13.0 ms on. In a separate headless Chrome run with the RTT estimate forced to 90 ms,
the H.264 queue peaked at eight pictures and the tab sustained 60 fps at the 50 ms delay cap.
These short local samples do not measure wide-area performance.

On a Mac with the test app, `still-page-check.py` in headless Chrome matched the settled PNG to
`shot` pixel for pixel and got video and another still after tapping. `viewport-page-check.py --codec jpeg`
checked resizing and touch coordinates.

Serve relays frames with a window in flight per tab sized from the ping round trip and the app's frame interval, up to
`--in-flight` and 1 MB (`Session.window`, `mayFly`; the page acknowledges each one decoded and shows it at a
display refresh, pacing the instance to that display with `vsync`; with H.264 a tab that
falls behind drops to the next keyframe, which serve asks for; when that repeats, the tab decoding slower than the app
draws, serve sends the instance `pace MS` and `FrameStream` encodes at most one new frame per MS, the newest, so the
stream stays a delta chain at the tab's rate instead of freezing on keyframes: `serve.Pacer`, issue 232, checked on a
simulated clock by `scripts/check-pacer.sh` (CI) and end to end by `serve-check.py`'s slow tab (Mac only: the Linux
image's CPU shader is too slow to outrun a tab; a tab acking nothing for 2 s is stalled, not slow: its drops set no pace and its first late ack resets it, issue 401); `s` stats `keyDrops`, `paceMs`, `busyMs`, `tabFrameMs`), and passes on only input and device commands
(`Session.check`): never `shot`, `record`, `pick` or anything else that reads or writes files. Loopback by default;
another `--bind` needs `--token`; WebSocket upgrades and POSTs from another Origin are refused, and on loopback a
non-loopback `Host` header (DNS rebinding). Instances are never given `--adb` or `--control-bind`. A session ends when
its tab closes, after `--idle` seconds without input, or when the app exits; its data slot is then emptied. Instances
run with `--no-autofill` (never the owner's saved sign-ins) and `--data-slots serve` (`Storage.dataDir`: slots
`serve-N`, so `--fresh` never empties an ordinary launch's `default`), and the control log shows typed text only as its
length.
A tab that sends `hold` before reloading gets a one-time token, and its session outlives the closed socket for
`--rejoin-grace` seconds (15; 0 off) until `/ws?rejoin=ID&hold=TOKEN` takes it back with the app still running (issue
529, docs/serve.md "Rejoining after a reload"; `Session.awaitRejoin`/`rejoin`, `Serve.rejoinSocket`; the agent's
route also wants the session's origin and key; serve.html's `window.apksimHold()` and `tryRejoin`; `serve-check.py
--rejoin`, `beam-check.py --only rejoin`). `/api/health` needs no token (503 with the reason when a session could not start). `--allow-origin ORIGIN` lets a
trusted page frame it (`/?embed=1&app=ID&token=...`: screen and device controls only, the token kept in memory and sent
as `?token=`, since a cross-site frame gets no SameSite cookie) and open its WebSockets. `POST /api/apps {"url",
"headers", "options"}` downloads an APK in the background (adds of one URL and headers share a fetch in progress and
reuse a finished one for 5 minutes: `Catalog.sources`, keyed by a hash, issue 162) and answers its id at once (`GET /api/apps/ID` for its state, with the build's `sha256` once ready; a POST with a known `"sha256"` is answered `ready` without a fetch, the hash being the authorisation rather than the URL and headers);
a session opened on it meanwhile shows `p downloading N%`); uploads may be chunked; catalog lines take ` -- ` launch
options. Apps' launch options are limited to `Catalog.LAUNCH_OPTIONS` (activity, Build fields, settings...: nothing
that touches files, ports or the JVM). The beam agent also refuses those in `Catalog.SERVE_ONLY` (`--prop`, issue 1627: a debug build may take its backend's address
from a property, which a page changes only with `--network-host` and an address the Mac's owner allowed) and leaves them out of `/beam/hello`. Behind a reverse proxy (issue 143): `--trust-proxy` takes X-Forwarded-Host/-Proto
from a loopback peer as the browser's (Origin is checked against them, and the loopback Host check is skipped),
`--public-origin URL` accepts that origin as serve's own and prints links with it, `--base-path /sim` serves everything
under a prefix (a proxy that strips it works too); the page builds every URL relative to its folder, and the token
redirect is relative. WebSocket pings go to every session every 20 s.
`--allow-beam` (docs/beam.md): the page offers "On this Mac" when the visitor runs `apksim beam`, which runs the app in
the beam sandbox and streams it into the same canvas; the server hands the page a signed ticket (`BeamTicket`) with
which the agent downloads the APK itself (`GET /api/beam/apk`, no token), the tab relaying it when that fails. A move
to the Mac "With its data" sends `handoff` on the server's socket: the app quits, its slot is packed, and the agent
downloads it with a ticket (`GET /api/beam/data`) into the slot the app starts in there.
If the move fails, `Serve.restoreSeed` handles `/ws?restore=TICKET` after registration and before `Session.prepareKept`.
A claim per pack leaves other starts free while `Catalog.file` resolves the APK (a configured URL has no path)
and the pack unpacks. A failed restore leaves the pack for retry within the original ticket lifetime. The session
takes the seed under its stop lock when the pack is removed. A later launch failure still ends that session as usual.
In `serve.html`, only a fallback socket's `e` with reason `busy` before `i` offers a manual retry. `offerRestore` keeps
the request in memory for that app and start generation. For ticket expiry the socket measures the server's offset
from `Date.now()` on its fastest valid sync. It keeps the latest ping's wall time and ignores a round trip over a
second or one where the clocks disagree by 50 ms or more. Before a usable reply it assumes local time. At fallback
the page also records the remaining lifetime on the monotonic clock. A refusal or click must beat both original
deadlines since the monotonic clock can pause during sleep, the wall clock can go back and timers can run late.
Clock skew and network delay can still affect the estimate. The server checks the ticket itself. A disconnect
alone cannot tell if the server took the data.
`--offer-install` (with `--allow-beam`, off by default; `Serve.offerInstall`, `/api/beam`'s `offerInstall`): the page's
"Run it on your Mac" card (`getMac`, `getMacArm` from the first `draw` of a server session, `getMacFound` through the
menu's `onchange` and `moveSession`) shows a Mac visitor with no agent the README's install commands and waits for the
agent to answer, then moves the session there with its data (docs/beam.md "Getting apksim from the page";
`scripts/beam-onboard-check.py`). Continue claims a token (`getMacClaim`) and turns its button off before its first
await, since the browser's prompt can keep `beamHello(true)` pending for as long as the visitor takes; each later step
goes on only while that token is current, and Not now or the menu drop it (`getMacWait(false)`), so neither a double
click nor a change of mind meanwhile moves the session or starts a wait. The 20 s timer asks the permission again
before it shows the card (a refusal since the page loaded turns the offer off). `beamHello(true)`'s own overlay ("Allow
this site...") is replaced by the one it covered (Stopped and its Start again, the Home screen) once the browser
answers, unless something else replaced it meanwhile. The menu's "On this Mac" with no agent answering now leaves a server session as it is
(it used to move it to a new server session), and serve.html's `[hidden] { display: none !important }` keeps hidden
cards and rows hidden (a `.card` or `.row`'s `display: flex` used to show them).
Files in and recordings out (issue 187, docs/serve.md): `POST /api/sessions/ID/files?path=PATH` writes the body into the
running app's storage (`--max-push MB` a file, default 16; 64 MB a session); the server reads the upload and sends the
instance `devpush` (`TabFiles`), so no host path is named. With `--allow-rec` (off by default: a recording holds the
app's network calls and logs) a tab may send `rec on|off [CHANNEL...]`, `rec checkpoint now` and `rec save [SECONDS]`,
never a file name: the server writes `STATE/serve/logs/rec-ID/RID.apkrec`, kept a week with the logs, and `GET
/api/sessions/ID/recordings/RID` streams it. `apksim beam` has the same routes under `/beam/sessions/ID/...` with the
page's `Origin` and a per-session `key`, recording always allowed; those were not run when this landed.
`scripts/tabfiles-check.py URL --token FILE` checks the serve routes. On a beam app restart (`Session.restartLocked`),
`keepBeamRecordings()` copies saved recordings out of the outgoing `beam/out/<pid>/rec` into `keptRecDir()` before
`beamCaches()` moves and discards the old PID tree (refusing symlinked parent/rec directories and files, and waiting on
any concurrent `copyOut` for the same recording via `Session.copying` so an in-flight GET finishes before the source is
removed; clean restarts do not call `claimCrashBundle()`); `scripts/check-beam-restart-recordings.sh` checks it.

The report's link opens `GET /trace?app=APP&session=ID&rec=RID`. On **Go live from here** the viewer
passes the ids, network choice and checkpoint offset to the server page once in this tab's sessionStorage.
A copied address cannot repeat the replay. `Serve.upgraded` looks up the same file as a download and
admits the session under `--max` before `Session.prepareReplay` extracts anything. `seedFrom` gives it
a private ks slot. The journal accepts the tab's command list and the specs of named device sizes.
`awaitReplay` waits for the instance's `replay` answer before opening the frame stream. Acks, clock samples,
viewport updates and holds still work. App input, file pushes and inspector connections wait for handoff
(the tab must retry refused requests). The first connection uses JPEG so decoder fallback cannot start a
second replay. Busy answers retry while the old session releases its place.

`Session.tick` allows the launch timeout for setup, then the selected offset plus the launch timeout
for replay once control connects. Only one status request waits for the app at a time. Closing the tab
releases that wait. The normal idle timer starts at handoff. Normal exit removes the unpacked plan and
data. `Serve.dropUnusedSeeds` sweeps abandoned `logs/replay-sID` folders at startup and hourly, taking
the same lock as `createReplayDir` so other servers sharing this state folder keep their active replays.

The app's `android.util.Log` in a session's log (issue 554): a tab's `logcat on|off` (or `/ws?logcat=1`) is passed on as the control command, on `apksim beam` always and on serve with `--allow-logcat` (`Session.logcatAllowed`; the `i` message's `logcat`). `setprop log.tag.TAG LEVEL` (adb shell, a tab's full shell) sets the level `Log.isLoggable` answers for that tag (`LogTags.ShadowSimLog`, liblog's order: `log.tag.TAG`, `persist.log.tag.TAG`, `log.tag`, `persist.log.tag`; a value not starting with a level letter is passed over; S silences); only `isLoggable` changes, every line is still written (Robolectric's `ShadowLog.setLoggable` would also drop lines, so it is not used); native liblog's `__android_log_is_loggable` does not read them.
A session's log and why it ended (issue 418, docs/serve.md "When a session ends badly"): `GET /beam/sessions/ID/log?key=KEY`
on the agent is serve's `/api/sessions/ID/log` for the page that started the session (its `Origin` and its `f KEY`; `Session.writeLogAccess`
keeps both in `beam/logs/ID.access` for after the session), and before `x TEXT` a tab gets `e {"reason":"crash|exit|idle|busy|no-app|error|other",
"text","exception"}` (`Crash.endJson`, the reason passed to `Session.stop(reason, why)`); `beam-check.py` and `serve-check.py --crash-app` check them.
Shell commands (issue 397, docs/serve.md "Shell commands"): a tab's `shell ID LINE` runs an adb shell line in its
session without an adb device (`Session.shellCommand` → the instance's `tabshell`, on a control connection of its own, at
most four at once), answered `a {"id","status","out"}`, and `"truncated": true` when the output was cut: `am start`, `am broadcast`, `settings get|put` and `cat` of one file in the app's own files/cache folders (issue 408) for the app's own
package, anything else status 126; `--no-shell` turns it off; the `i` message says `"shell": "off|limited|full"`. On
`apksim beam` with the owner's `apksim beam config allow-adb on` (read again at every start and command), a start with
`"adb": true` gets the whole adb shell and an adb device on loopback (`--adb auto`, through the agent's `--beam-adb` launch marker, never saved
with a kept session) whose port the tab hears as `d {"adb": PORT}`. The page has an "adb shell" card and
`window.apksimShell(LINE)`. `scripts/tabshell-check.py URL [--token FILE] [--off]` (CI: `ci-smoke.sh`),
`scripts/shell-page-check.py URL` (the card, in Chrome), `scripts/beam-check.py APK --only adb` (the beam side, with the
`adb` client when there is one). AdbServer now closes a connection whose packet header is not adb's (the command's
complement in its last word), so a browser's request to the port is never read as a command.
Input ownership (docs/serve.md "Take control from automation"). The page asks for `input status`
when it gets stats. `Session.inputOwner` sends `claim source` on the same socket as the tab's writes.
A take or release goes first so the page only enables input after Host has dealt with the change.
The page drops pending wheel, pointer and text composition work. A held or detached session reuses
the control connection, so `nextTab` queues release before any new tab can write. This also covers
a tab closing while its claim is in flight. The shell uses a separate control connection, so
the tab disables the card and rejects shell calls until input is shared. Viewers have their own read-only protocol. See
`scripts/shell-page-check.py`, `serve-check.py --rejoin-only` and `share-check.py`.

Shared sessions (docs/serve.md "Shared sessions"): with `--allow-share` (off by default) a session's tab is told a key
(`i`'s `share`) and its link `/?join=ID&key=KEY` lets others watch, view only, without the server's token (the page and
`/ws?join=` only; `Serve.joinTarget`, `joinSocket`); `--max-viewers N` (100) a session. `serve/Viewers`: every frame
`Session.readFrames` reads is handed to the viewers too (the same bytes: no second encode or instance stream), by a
few shard threads, never the tab's reader thread (waking a viewer's sender is ~7 us: a thousand viewers at 120 fps took
that thread and the tab's frame rate); each viewer has its own queue, window of 4 frames in flight and sender thread,
drops to the next keyframe when 8 behind (asked of the instance at most once a second for all), and is dropped after
30 s without an ack. A viewer may send only `ack`, `key` and `t`. The tab's `maxfps` under 30 (a hidden tab's 1) is
held back while anyone watches. Viewers' sockets give their place among the 128 connections back once joined.
`scripts/share-check.py URL [--token FILE] [--viewers N] [--server-max N] [--stall] [--off]` checks the rules, one
viewer and N at once. The two-second check that refused input leaves the picture still starts clear of the
server's minute boundary (`t` clock offset). The status-bar clock alone can send four frames, including the two
refinements and a still, exceeding the check's limit of three. The swarm (`scripts/share-swarm.java`, a thread each, or `--swarm python`; CI: 40 in `ci-smoke.sh`) checks frame delivery. A frame's
time is not its order (a picture sent again on request carries the time it was sent), so the chain check orders frames
by the viewer that got the most. Measured on one Mac, viewers included: 300 at 120 fps with serve at 1.7 cores, 1,000 at
60-113 fps and 4 Gbit/s with serve at 3.9 cores, the check's own Python tab being what fell behind. The switch: `POST /api/share?allow=on|off`
(token; `GET` for the state) turns sharing on or off while the server runs (`Serve.setShare`; every non-beam session has
a `Viewers` whether or not the server shares): on, each running tab hears `d {"share": KEY}`; off, viewers are dropped
("sharing was turned off"), tabs hear `d {"share": ""}` and each session takes a new key, so old links stay dead
(share-check.py turns it both ways; `--no-switch` leaves a server others watch alone). Not done: revoking
one link, handing control over, a JPEG side stream, viewers through an HTTPS proxy. On two cloud sandboxes (server in
the Linux image, viewers on the other, ~1 Gbit/s): 1,500 viewers passed at the image's 9 fps (510 Mbit/s); 2,000 failed
with the link nearly full (0.82-0.89 Gbit/s).
Kept sessions (issue 221, docs/serve.md "Kept sessions"): with `--keep-max N` (0 by default, off) and `--keep-days N`
(14), `/ws?keep=KEY` runs the app in a seed slot (`ks<hex>-0`, which beam's sweep never takes) of the server's naming and, when the session ends, packs
it with SlotPack into `STATE/serve/kept/<HMAC of KEY under the token>/<package>/` (`KeptStore`); the next session with
that key on the same package starts on it (`reopened`, or `copied` for another build with the same signer, `refused`
for another signer), told to the tab as `d {"kept":...}`. One session per key (`busy`, or `keepBusy=refuse`: 409);
`GET`/`DELETE /api/kept/KEY`. `scripts/kept-check.py URL --state DIR` checks it.
Only absent `meta.properties` means no commit. `KeptStore` reads it once per package per sweep, validating the
pack, build identity and both timestamps before removing stray files or expiring data. A failed read skips that
package in the listing and sweep and blocks replacement. Even with a restored seed, `Session.prepareKept`
checks the destination record before launch so it can report `failed` and disable saving without losing the seed.
`SlotPack` propagates directory open failures except for a missing optional
`.device` or a confirmed link below the slot or at the device path. `scripts/check-kept-store.sh` exercises
failures, orphan cleanup and retention in temporary folders without a server.
`scripts/serve-check.py URL [--token FILE]` drives it as a tab would and prints first-frame time, latency, fps and
memory; `ci-smoke.sh` runs it against the image. Measured 2026-11-05 (test app): Mac first frame 0.26-0.45 s warm,
tap to frame ~25 ms, Shader tab streamed at 120 fps (4 ms encode, ~100 KB a frame), 370-620 MB resident per session;
Linux image (Rosetta) first frame 6-10 s cold, tap to frame 44-61 ms, ~700 MB a session. The page's latency figures
match the tab's clock to the server's (`t` messages), so frame times compare across machines.

### Linux encoders (`native/linux/vp9enc_linux.c`, `native/linux/h264enc_linux.c`)

- **VP9 (`native/linux/vp9enc_linux.c` → `libvp9enc.so`, default when the browser supports VP9 in `--codec auto`)**: BSD-licensed `libvpx` (`libvpx9` in the public Apache-2.0 image), opened at run time via `dlopen` + `pthread_once`. Profile 0 (4:2:0, BT.709 limited range), `VP9E_CONTENT_SCREEN`, `VP8E_SET_CPUUSED = 9`, `VP9E_SET_ROW_MT = 1`, `VP9E_SET_TILE_COLUMNS = 2` (for `w >= 512`), up to 4 threads, `VPX_KF_DISABLED` (keyframes only on `forceKey`), live `nativeSetBitrate` via `vpx_codec_enc_config_set`. Checked at image build time by `native/linux/vp9enc_check.c`. On 30 scrolling 822x1782 phone frames on arm64 (Colima): 2.52–2.65 ms p50, 15.2–17.1 KB/frame, 40.5 / 43.2 dB Y-PSNR at 4 / 12 Mbps (+13.6 to +15.6 dB over OpenH264 at 1/3 the bytes).

H.264 (`native/linux/h264enc_linux.c`) is dispatched through an internal backend vtable (`native/linux/h264enc_backend.h`), selected by `APKSIM_H264_ENCODER`
(`auto`, `x264`, `openh264`; default `auto`):
- **Opt-in `libx264`** (`native/linux/h264enc_x264.c`, compiled only with `--build-arg ENABLE_X264=1` in `docker/Dockerfile`, GPL so kept out of the public image, opened at run time with `dlopen`): High Profile (CABAC, 8x8 transform), `superfast` + `zerolatency` (`b_vfr_input = 0`, `i_scenecut_threshold = 0`, sliced multi-threading up to 4 threads), CRF 20 with VBV maxrate = `kbps`, live `x264_encoder_reconfig` for adaptive bitrate. On 30 scrolling 822x1782 phone frames on arm64 (Colima): 1.36–1.40 ms p50, 13–17 KB/frame, 35.1 / 42.3 dB Y-PSNR at 4 / 12 Mbps (vs OpenH264's 3.59 ms, 43–45 KB, 26.9 / 27.5 dB); on `h264enc_bench --selftest`, at 1000 kbps then: motion 0.30 ms p50, 1.01 Mbps, 43.17 dB (min 42.02) vs OpenH264's 0.36 ms, 1.56 Mbps, 40.23 dB (min 35.83).
- **OpenH264** (default in the public Apache-2.0 image): OpenH264 2.4 (Ubuntu's `libopenh264-7`, Constrained Baseline only), one thread, one slice, `RC_BITRATE_MODE`, no
frame skipping, keyframes only when asked. Three things changed after measuring it (2026-12-15) with
`native/linux/h264enc_bench.c`, which compiles the encoder in, drives it as `FrameStream` does (present times as
they come, a new viewer's keyframe, the two refinements 120 and 240 ms after the last frame, a `key` on a still
screen) and decodes every access unit with libavcodec (PSNR of luma against the source's I420, the codec's own loss;
RGB PSNR is capped near 44 dB on a phone screen by 4:2:0 itself):
- `CAMERA_VIDEO_REAL_TIME`, not `SCREEN_CONTENT_REAL_TIME`, with background and scene-change detection off. The
  screen preset took 9-12 ms a phone frame on arm64 (8-17 under Rosetta), and 24 ms (p50) to 53 ms (p95) on a frame
  that shows a new screen, which it turns into an unasked IDR and encodes twice; the camera preset takes 1.6-2.5 ms,
  6-12 ms on a new screen, with no unasked keyframes. Its quality for the bits is about the same in motion (on a dense
  synthetic feed of photo-like pictures and text, 1 dB lower at the same rate) and better on UI screens.
- The target follows the real time between frames (`setRate`): OpenH264 budgets bitrate / frame rate per frame, the
  rate at most 60 (a higher one is clamped: 120 gave the same bytes as 60), while the stream sends 0-120 frames a
  second. So the target is `--bitrate` times the smoothed gap over 1/60 s (each gap counted up to 100 ms), between 0.5
  and 3: at 120 fps the stream stays near `--bitrate` (the old setting sent 5.4 Mbps at 4000 on the dense feed at 120
  fps, 7.9 on the Shader tab's frames), and the first frames after a pause (a new screen, the refinements) get up to
  3x the share, which is most of the sharpness gained. The first frame counts as after 33 ms, which lowers the
  starting quantizer. `--bitrate` now also does something above 4000: the old setting's quantizer floor (screen preset,
  above 24) held the dense feed at ~3 Mbps whatever it was set to (2.8-3.2 Mbps at 4000-12000).
- BGRA to I420 in two loops per row pair that GCC vectorizes at -O3 (the image builds `libh264enc.so` with -O3):
  0.24 ms a phone frame on arm64, 0.62 under Rosetta, against 1.44 and 1.72 for the per-block loop, with the same
  output (the build checks it against the reference). It runs inside `GetPrimitiveArrayCritical`; the instance's GC is
  SerialGC, where a collection waits for a critical section to end, now 0.24 ms.

The peak rate (`iMaxBitrate` and the layer's) is set at 6x `--bitrate` so that `SetOption(BITRATE)` takes setRate's
targets (3x at most). OpenH264 clamps it to the level's (level 5.1's 288 Mbps, which is also what an unset peak
becomes), so at beam's default 20000 and `--bitrate`'s 100000 it opens with the same SPS level and keyframe as with
no peak set (368x640, 822x1782 and 1644x3564 at 500-100000 kbps; the level follows the rate as before, e.g. 4.2 at
822x1782 up to 50000 and 5.0 at 100000, within the 5.1 the page checks for). Should a version refuse the peak,
`nativeOpen` opens again without it; `--selftest` opens a phone-size encoder at 20000 and 100000 and decodes its
keyframe.

Test movies (`--record-format mp4`, `Mp4Recorder`) use the same encoder at a fixed 15 fps (`kbps` = w*h*fps/8000,
2746 at 822x1782), so setRate gives them 3x the 60 fps share, which is their own rate's 0.75x where they had 0.25x:
on a 15 s recorder-like sequence (the Home and Settings scrolls and the dense feed, each 2 s still, 2 s moving, 2 s
still, a keyframe every 2 s) the movie grew 2.3x (1.05 → 2.42 MB, 0.56 → 1.29 Mbps, still under its 2.7 Mbps), luma
PSNR moving 36.4 → 39.5 dB, a new screen settling 37.2 → 44.8, still frames 36.3 → 35.8 (on the dense feed one
second sat 3 dB lower after a 146 KB frame drained the budget), encode p50 2.5-8.7 → 1.6-2.0 ms. Kept: the movies
are sharper and stay under the rate the recorder asks for, as VideoToolbox's do on the Mac.

Measured (arm64 image's build stage on Colima, 6 CPUs; phone 822x1782; `--bitrate 4000`; encode p50/p95; "settled":
luma PSNR of the second refinement; frames: the test app's Home list and Settings scrolled by a held touch, `shot`
after each step; six screens switched once a second; a synthetic feed of 1/f-noise pictures and Roboto text slid at
960 and 2400 px/s; the Shader tab's frames):

| Sequence | Encode, old → new (ms) | Rate (Mbps) | Motion PSNR-Y (dB) | Settled (dB) |
|---|---|---|---|---|
| Home list, 6 px a frame at 120 fps | 9.2/9.8 → 1.6/1.9 | 1.23 → 1.76 | 49.2 → 62.2 | 47.6 → 52.9 |
| Settings, 8 px a frame at 60 fps | 8.7/9.5 → 1.8/3.0 | 0.47 → 1.72 | 45.4 → 58.1 | 45.1 → 50.2 |
| A new screen (12 switches) | 23.5/53.4 → 6.0/11.9 (39 → 72 KB a frame) | | | 38.4 → 42.2 |
| Dense feed, 960 px/s at 60 fps | 9.9/11.1 → 2.2/2.8 | 3.24 → 4.17 | 35.1 → 36.6 | 34.6 → 36.8 |
| Dense feed, 960 px/s at 120 fps | 9.8/11.0 → 2.2/2.5 | 5.38 → 4.22 | 35.8 → 35.6 | 34.8 → 36.2 |
| Dense feed, 2400 px/s at 60 fps | 11.9/13.2 → 2.3/2.9 | 3.73 → 4.70 | 31.8 → 35.3 | 32.2 → 35.5 |
| Shader tab frames at 120 fps | 5.3/5.7 → 3.8/6.3 | 7.88 → 7.32 | 42.9 → 41.8 | 43.9 → 44.0 |

Under Rosetta (linux/amd64 on the same Mac) the bytes and PSNR are identical and the times 8.2-17.4 ms → 2.8-3.5 ms
(Shader frames 9.1 → 6.2). A fresh encoder's first keyframe: 43.7 → 45.8 dB on Home (14 → 16 KB), 42.9 → 44.6 on
Settings (29 → 33 KB); a keyframe asked for on a still Settings screen 43.6 → 51.4 dB (32 → 51 KB). At other rates
(new, settled after a new screen / dense feed at 60 fps): 2000 37.7 dB / 1.9 Mbps 32.3 dB; 6000 47.2 / 6.2 Mbps
39.6; 8000 48.1 / 8.6 Mbps 42.5 (old: 37.2, 39.2 and 39.7 dB settled, the feed 2.0-3.1 Mbps). Heavy motion overshoots
more as the rate rises (the 2400 px/s feed: 4.7 Mbps at 4000, 7.9 at 6000, 12.1 at 8000; the Shader frames 11.2 and
14.7), as the old setting already did on the Shader frames; UI screens use 1-2 Mbps at any of them.

Tried and not kept (same frames, 4000 kbps unless said):
- `RC_TIMESTAMP_MODE` (the plan's first idea for the frame-rate mismatch): refinements no better or worse (dense feed
  settled 33.3 against 34.6 dB) and over the rate on fast motion (5.9 Mbps at 2400 px/s; camera preset 6.9).
  `RC_QUALITY_MODE`: up to 1.8 dB lower at the same bytes. `RC_BUFFERBASED_MODE`: no rate control (keyframes 214-643 KB,
  the dense feed at 10-18 Mbps once the quantizer floor is lowered).
- `HIGH_COMPLEXITY` or `MEDIUM`: no better (screen preset 0.2 dB lower, 5-10% slower; camera preset +0.3 dB, 20%
  slower on the Shader frames). Adaptive quantization and background detection: the screen preset turns both off
  itself (OpenH264 logs it); in the camera preset adaptive quantization changed nothing, and turning background
  detection off gave 0.8-2 dB (for up to 20% more bits on fast motion). Long-term reference, `iMaxSpatialBitrate` 3x or 4x, a frame rate of 120: the same bytes and
  PSNR. A frame rate of 30: the camera preset then sends twice the rate at 60 fps.
- `iMinQp` 16 with the screen preset: +0.5-2.2 dB settled, and `--bitrate` then scales; with the gap-scaled target
  (up to 6x) a new screen settles at 42.2 dB, as with the camera preset's 3x, at 4-5x its encode time.
- Two or four threads with as many slices (screen preset): 9.1 → 7.3 or 7.0 ms (Rosetta 12.6 → 8.6 or 8.3), 1.4 dB
  lower settled (slices); not needed at 2 ms.
- `RATE_MAX` 6: a new screen 1.3 dB sharper for 90 KB frames instead of 72 (a slow link waits for each); 2: 49 KB,
  40.1 dB, and the fast feed further over the rate (5.9 Mbps). Starting at 50 ms instead of 33 (with 6): +3 dB more on
  new screens, heavy motion 5-21% further over the rate.
- libyuv or swscale for the conversion: not needed once the C loops vectorize.

`libopenh264.so.8` (OpenH264 2.6 and 2.7, Debian 13's) has larger structs than `.so.7`, so the backend keeps the size of a layer
for each soname (`OH264_LIBS`). A new soname needs its row there: compare `SLayerBSInfo`, `SFrameBSInfo`, `SSourcePicture` and
`SEncParamExt` in its `codec_app_def.h` first.

Run it on frames of your own: `h264enc_bench SEQ WIDTH HEIGHT KBPS [--csv]` (a line per frame: raw BGRA file, present
time in ms, 1 for a keyframe, a tag), built against libopenh264-dev and libavcodec (any FFmpeg), for example in a
container with those packages: `gcc -O3 -I$JAVA_HOME/include -I$JAVA_HOME/include/linux -o h264enc_bench
native/linux/h264enc_bench.c -lavcodec -lavutil -ldl -lm -lpthread` (the Dockerfile links the build stage's static
FFmpeg instead). It exits 1 on a stream `FrameStream` cannot use (a keyframe asked for and not given, one not asked
for, a frame that does not decode at once), after printing its table. Settings to compare come from the environment
(`USAGE`, `RC`, `CPLX`, `MINQP`, `THREADS`/`SLICES`, `MAXBR`... in `benchTune`). The image's build runs
`h264enc_bench --selftest` (synthetic frames; scripts-docs-ci.md lists the build-stage checks).

### Internet links and warm standbys on Linux (Phase 3 measurements, 2026-12-16)

Measured on Colima (Apple Silicon, Linux 6.8 aarch64 VM, 6 CPUs, 8 GB RAM) on the test app (`app-debug.apk`, phone
822x1782) to decide Track 3B (WebRTC/WebTransport vs WebSocket/TCP) and Track 3C (`--warm-standby` default on Linux)
of `docs/linux-stream-quality-plan.md`.

#### Track 3B: WebSocket (TCP) stream over impaired links (`scripts/netem-check.py`)

**Method.** Two containers on a dedicated Docker bridge network (`--cap-add=NET_ADMIN`, `iproute2` added on top of the
`linux/arm64` image): `apksim serve` in one, a client reusing `scripts/serve-check.py`'s `WS`/`Session` in the other.
Shaped with kernel `tc qdisc replace dev eth0 root netem` (`delay RTT/2` and symmetric per-direction `loss L%` on both
containers' `eth0`, plus `rate CAP` on server egress; `limit 1000` packets). Shaping `eth0` leaves loopback
`serve <-> instance` sockets untouched. Each cell opens a fresh WebSocket session (`still=0`), synchronizes clocks with
five `t` messages (verified offset `-2.0..+3.1 ms`; measured RTT 20.6-26.6 / 80.8-87.8 / 150.4-155.3 ms), runs a 5 s
continuous alternating 120 Hz drag on the Home list (~110-115 fps unshaped), then switches to the Shader tab (~9-10 fps
on Linux CPU Skia) for 3.5 s. Full grid: 3 RTTs (20, 80, 150 ms) x 5 losses (0, 0.5, 1, 2, 5%) x 3 caps (none, 10,
3 Mbps) x 2 codecs (`vp9`, `h264`) x 2 modes (adaptive default vs pinned `--bitrate 4000`) = 180 cells. The grid was run with
`--symmetric-loss` (loss on both containers' `eth0`); without it the script shapes loss on the downlink only.

**Adaptive bitrate (default) — VP9 vs H.264, `cap=none` and `cap=3 Mbps`** (`cap=10 Mbps` tracks `cap=none` within
run-to-run noise because VP9 drag uses 0.03-0.14 MB/s and H.264 drag 0.04-0.24 MB/s; "Stall" is the longest gap
between delivered frames during the phase; `KD` is `keyDrops`; `Pace` is pace change count and max `paceMs`; `BR` is
final `bitrateKbps`):

| Codec | Cap | RTT | Loss | Drag fps | Drag p50/p95/p99 (ms) | Drag stall | KD | Pace (max) | BR | Drag KB/s | Sh fps | Sh p95 | Sh stall | Sh KD | Sh KB/s |
|---|---|---:|---:|---:|---|---:|---:|---|---:|---:|---:|---:|---:|---:|---:|
| vp9 | none | 20 | 0.0% | 96.9 | 15/17/22 | 53 | 0 | 0 (0) | 12000k | 139 | 9.7 | 23 | 131 | 0 | 115 |
| vp9 | none | 20 | 0.5% | 92.4 | 16/19/35 | 56 | 0 | 0 (0) | 12000k | 130 | 10.0 | 46 | 131 | 0 | 125 |
| vp9 | none | 20 | 1.0% | 88.8 | 14/26/48 | 49 | 1 | 0 (0) | 4000k | 131 | 9.7 | 165 | 359 | 0 | 100 |
| vp9 | none | 20 | 2.0% | 73.8 | 16/52/162 | 198 | 2 | 1 (27) | 4000k | 125 | 10.2 | 75 | 225 | 0 | 76 |
| vp9 | none | 20 | 5.0% | 55.9 | 23/71/223 | 210 | 2 | 1 (20) | 1000k | 103 | 9.4 | 86 | 232 | 0 | 21 |
| vp9 | none | 80 | 0.0% | 39.4 | 50/58/115 | 105 | 2 | 1 (24) | 1500k | 80 | 9.7 | 52 | 142 | 0 | 30 |
| vp9 | none | 80 | 0.5% | 26.2 | 52/75/132 | 115 | 2 | 1 (37) | 1500k | 66 | 10.0 | 56 | 134 | 0 | 31 |
| vp9 | none | 80 | 1.0% | 32.4 | 47/66/143 | 126 | 2 | 1 (24) | 1500k | 68 | 10.0 | 52 | 165 | 0 | 31 |
| vp9 | none | 80 | 2.0% | 20.2 | 51/142/188 | 180 | 2 | 1 (43) | 1500k | 51 | 8.9 | 360 | 435 | 1 | 33 |
| vp9 | none | 80 | 5.0% | 10.6 | 124/236/259 | 314 | 2 | 1 (100) | 1500k | 31 | 8.7 | 292 | 708 | 1 | 33 |
| vp9 | none | 150 | 0.0% | 26.6 | 85/96/176 | 196 | 2 | 1 (35) | 1500k | 64 | 10.0 | 86 | 134 | 0 | 31 |
| vp9 | none | 150 | 0.5% | 28.8 | 84/146/253 | 242 | 3 | 2 (37) | 1000k | 72 | 10.0 | 84 | 129 | 0 | 23 |
| vp9 | none | 150 | 1.0% | 30.5 | 88/227/364 | 299 | 3 | 2 (32) | 1000k | 69 | 9.7 | 255 | 372 | 0 | 24 |
| vp9 | none | 150 | 2.0% | 16.4 | 140/329/353 | 265 | 2 | 1 (56) | 1500k | 41 | 9.7 | 217 | 300 | 0 | 29 |
| vp9 | none | 150 | 5.0% | 10.4 | 264/585/672 | 602 | 8 | 6 (112) | 1000k | 52 | 7.7 | 510 | 845 | 1 | 23 |
| vp9 | 3M | 20 | 0.0% | 93.9 | 18/27/46 | 55 | 1 | 0 (0) | 4000k | 136 | 9.7 | 90 | 147 | 0 | 95 |
| vp9 | 3M | 20 | 1.0% | 88.9 | 18/42/68 | 59 | 1 | 0 (0) | 4000k | 129 | 10.0 | 115 | 174 | 0 | 103 |
| vp9 | 3M | 20 | 2.0% | 40.8 | 25/71/117 | 96 | 2 | 1 (22) | 1500k | 80 | 10.0 | 34 | 122 | 0 | 31 |
| vp9 | 3M | 20 | 5.0% | 36.0 | 28/191/376 | 341 | 5 | 4 (34) | 1000k | 86 | 10.0 | 133 | 231 | 0 | 24 |
| vp9 | 3M | 80 | 0.0% | 39.2 | 56/81/113 | 115 | 2 | 1 (24) | 1500k | 76 | 10.0 | 64 | 125 | 0 | 31 |
| vp9 | 3M | 80 | 1.0% | 26.0 | 56/94/141 | 122 | 2 | 1 (33) | 1500k | 64 | 10.0 | 64 | 125 | 0 | 31 |
| vp9 | 3M | 80 | 2.0% | 27.0 | 60/228/272 | 272 | 4 | 2 (30) | 1000k | 65 | 10.3 | 122 | 235 | 0 | 24 |
| vp9 | 3M | 80 | 5.0% | 10.4 | 115/331/412 | 386 | 2 | 1 (98) | 1500k | 33 | 8.2 | 409 | 705 | 3 | 36 |
| vp9 | 3M | 150 | 0.0% | 31.0 | 90/144/233 | 191 | 2 | 1 (30) | 1500k | 68 | 10.3 | 98 | 122 | 0 | 31 |
| vp9 | 3M | 150 | 1.0% | 22.8 | 100/446/580 | 576 | 6 | 3 (51) | 1000k | 66 | 10.3 | 99 | 156 | 0 | 25 |
| vp9 | 3M | 150 | 2.0% | 20.2 | 102/266/315 | 226 | 3 | 2 (45) | 1000k | 60 | 10.0 | 281 | 361 | 0 | 23 |
| vp9 | 3M | 150 | 5.0% | 2.8 | 579/2249/3605 | 2398 | 4 | 3 (79) | 1000k | 19 | 5.4 | 726 | 581 | 2 | 19 |
| h264 | none | 20 | 0.0% | 98.0 | 15/17/22 | 53 | 0 | 0 (0) | 12000k | 238 | 10.0 | 25 | 140 | 0 | 599 |
| h264 | none | 20 | 2.0% | 67.3 | 23/61/86 | 124 | 2 | 1 (9) | 1000k | 140 | 8.3 | 35 | 270 | 0 | 40 |
| h264 | none | 80 | 0.0% | 36.7 | 53/71/110 | 154 | 2 | 1 (24) | 1500k | 150 | 8.8 | 57 | 197 | 0 | 70 |
| h264 | none | 80 | 2.0% | 24.5 | 59/148/192 | 178 | 2 | 1 (33) | 1500k | 120 | 9.7 | 167 | 294 | 0 | 70 |
| h264 | none | 80 | 5.0% | 12.4 | 133/507/557 | 530 | 6 | 4 (104) | 1000k | 60 | 8.2 | 494 | 357 | 1 | 40 |
| h264 | none | 150 | 0.0% | 37.0 | 84/96/196 | 199 | 2 | 1 (25) | 1500k | 110 | 9.7 | 83 | 129 | 0 | 70 |
| h264 | none | 150 | 2.0% | 20.2 | 127/250/313 | 358 | 6 | 4 (57) | 1000k | 90 | 9.1 | 356 | 440 | 0 | 50 |
| h264 | none | 150 | 5.0% | 9.2 | 216/598/654 | 516 | 3 | 2 (106) | 1000k | 50 | 5.7 | 3611 | 1101 | 15 | 40 |
| h264 | 3M | 20 | 0.0% | 48.8 | 31/97/115 | 89 | 2 | 1 (17) | 1500k | 151 | 9.7 | 51 | 130 | 0 | 78 |
| h264 | 3M | 80 | 0.0% | 26.4 | 63/96/120 | 134 | 2 | 1 (36) | 1500k | 113 | 8.6 | 101 | 166 | 0 | 60 |
| h264 | 3M | 80 | 2.0% | 17.2 | 98/267/362 | 299 | 3 | 2 (54) | 1000k | 90 | 9.4 | 227 | 197 | 0 | 46 |
| h264 | 3M | 80 | 5.0% | 5.2 | 301/666/828 | 666 | 3 | 2 (250) | 1000k | 36 | 7.0 | 262 | 473 | 0 | 31 |
| h264 | 3M | 150 | 0.0% | 20.8 | 103/146/220 | 249 | 2 | 1 (45) | 1500k | 116 | 7.7 | 219 | 277 | 0 | 63 |
| h264 | 3M | 150 | 2.0% | 12.3 | 131/313/419 | 646 | 2 | 1 (55) | 1500k | 85 | 8.5 | 513 | 494 | 4 | 44 |
| h264 | 3M | 150 | 5.0% | 5.5 | 550/743/769 | 572 | 5 | 3 (199) | 1000k | 41 | 7.1 | 819 | 736 | 6 | 45 |

**Adaptive vs pinned (`--bitrate 4000`) across all 45 cells** (counting cells with `p95 > 250 ms` or `stall > 500 ms`):

| Mode & codec | Drag bad cells (/45) | Shader bad cells (/45) | Drag median fps / p95 / stall | Shader median fps / p95 |
|---|---:|---:|---|---|
| Adaptive VP9 (default) | 9 | 8 | 30.5 fps / 108 ms / 191 ms | 10.0 fps / 88 ms |
| Pinned 4M VP9 | 13 | 14 | 31.1 fps / 163 ms / 204 ms | 8.8 fps / 141 ms |
| Adaptive H.264 | 15 | 12 | 28.0 fps / 148 ms / 199 ms | 9.4 fps / 134 ms |
| Pinned 4M H.264 | 13 | 22 | 27.2 fps / 159 ms / 187 ms | 9.4 fps / 231 ms |

- **VP9 + adaptive bitrate is already a major resilience win**: VP9 emits 2-3x fewer bytes/frame than OpenH264 (fewer TCP
  segments per frame -> lower per-frame loss probability), and adaptive bitrate cuts bad Shader cells roughly in half
  (8 vs 14 on VP9; 12 vs 22 on H.264, where pinned 4M H.264 collapsed to 0.7-2.0 fps and 2.5-4.3 s p95 on 80-150 ms /
  2-5% loss).
- **Where default adaptive VP9 crosses `p95 > 250 ms` or `stall > 500 ms`**:
  - 20 ms RTT: **never** (even at 5% symmetric loss and 3 Mbps cap, drag p95 <= 191 ms, stall <= 341 ms).
  - 80 ms RTT: clean through **2% symmetric loss** across all caps; degrades at **5% loss** (p95 236-522 ms, stall 314-514 ms).
  - 150 ms RTT: clean through **1% symmetric loss** uncapped/10M (p95 227-235 ms), crosses at **2% loss** (p95 247-329 ms)
    and badly at **5% loss** (p95 585-606 ms, stall 595-602 ms); under a **3 Mbps cap**, crosses at **0.5-1% loss**
    (p95 271-446 ms) and stalls 2.4 s at 5% loss.
- **Uplink `ack` HOL blocking** (150 ms RTT, 2% loss, `cap=none`): downlink-only 2% loss vs symmetric 2% loss — VP9 drag
  33.0 fps / 179 ms p95 / 227 ms stall vs 12.1 fps / 574 ms p95 / 420 ms stall (H.264: 23.8 fps / 208 ms vs 10.0 fps /
  351 ms). Losing an uplink TCP segment carrying WebSocket `ack` stalls the entire `inFlight` window for a full RTT.

**Root cause of the 0%-loss 80-150 ms collapse & interleaved A/B WebSocket-path tuning.** Even at **0% loss and
unlimited bandwidth**, 80-150 ms RTT collapsed drag FPS from ~97-115 fps down to 27-40 fps (`keyDrops=2`, `paceMs=24-35`,
bitrate slashed 4000 -> 1500 kbps). Three interactions in `Session.java` and `Pacer.java` caused it:
1. `Session.frameIntervalMs` starts at `100 ms` and decays at `0.1` EMA per frame (~25 frames to reach 8.3 ms), so on a
   still->drag transition `window()` stays at 2-4 frames while the app emits at 115 fps; `waiting` hits `MAX_WAITING=3`
   (~25 ms) twice, firing `dropToKey`, `Pacer` (using `ackRttMs / window` while `window` was tiny), and `BitrateAdaptor`
   (-2 rungs).
2. Default `--in-flight 8` caps `window()` below 120 fps BDP on 80-150 ms links (`ceil(150/8.3)+1 = 19` frames). Raising
   `--in-flight` to 24 **alone** (2 interleaved rounds) did nothing at 0% loss (`39.2/39.6 -> 39.8/39.7` at 80 ms,
   `37.6/32.6 -> 32.9/37.6` at 150 ms) because `frameIntervalMs` EMA still starved `window()` at drag start.
3. `Pacer.fastEase` compares raw `now - sentNanos` (which includes full network RTT) against `paceMs`, so it can never
   release a pace below `1.15 * RTT` (92 ms at 80 ms RTT, 173 ms at 150 ms RTT); once set, a transient stall pins the
   stream at 25-40 fps for 8-128 s.

Measured A/B with a local prototype of the changes below (the WebSocket-tuning pull request that followed shipped them,
with two corrections: see "What shipped" after the table) (2 interleaved rounds, VP9 adaptive, symmetric loss, `Session.frameIntervalMs` initialized to `16.7 ms`
with downward EMA `0.5`, `MAX_WAITING = 6`, `Pacer.fastEase` subtracting `linkMs`, plus `--in-flight 24`; plus a 1-round
isolation pass with `--in-flight 8`):

| Cap | RTT | Loss | Baseline (IF=8) fps | Tuned + IF=24 fps | Tuned + IF=8 fps | Base p95 (ms) | Tuned+IF24 p95 | Base KD | Tuned+IF24 KD | Base BR | Tuned+IF24 BR |
|---|---:|---:|---|---|---|---|---|---|---|---|---|
| none | 80 | 0.0% | 39.4 / 39.3 | **96.3 / 97.4** | 93.4 | 58 / 60 | **44 / 44** | 2 / 2 | **0 / 0** | 1500k | **12000k** |
| none | 80 | 1.0% | 20.8 / 33.0 | **70.1 / 71.7** | 44.0 | 91 / 128 | **88 / 47** | 2 / 3 | **0 / 0** | 1500/1000k | **8000/12000k** |
| none | 80 | 2.0% | 17.8 / 31.4 | **45.6 / 46.9** | 42.1 | 234 / 107 | **152 / 173** | 4 / 3 | **0 / 0** | 1000k | **6000/4000k** |
| none | 150 | 0.0% | 34.6 / 26.8 | **94.1 / 94.5** | 43.8 | 122 / 99 | **81 / 80** | 2 / 2 | **0 / 0** | 1500k | **12000k** |
| none | 150 | 1.0% | 20.2 / 24.8 | 22.0 / 34.1 | 34.6 | 259 / 134 | 422 / 251 | 2 / 2 | 0 / 1 | 1500k | 6000/2500k |
| none | 150 | 2.0% | 19.2 / 24.4 | **54.5 / 25.9** | 29.9 | 273 / 273 | 165 / 375 | 4 / 3 | 1 / 0 | 1000k | 2500k |
| 3M | 80 | 0.0% | 38.8 / 38.9 | **93.6 / 94.9** | — | 76 / 76 | **50 / 51** | 2 / 2 | **0 / 0** | 1500k | **12000k** |
| 3M | 80 | 1.0% | 26.8 / 19.2 | **50.7 / 61.5** | — | 158 / 119 | 268 / 130 | 5 / 2 | 2 / 1 | 1000/1500k | 1000/2500k |
| 3M | 80 | 2.0% | 19.4 / 27.0 | **35.6 / 53.4** | — | 228 / 165 | 209 / 176 | 3 / 4 | 0 / 2 | 1000k | 4000/1000k |
| 3M | 150 | 0.0% | 36.4 / 31.5 | **93.8 / 92.6** | — | 163 / 150 | **88 / 102** | 2 / 2 | **0 / 0** | 1500k | **12000k** |
| 3M | 150 | 1.0% | 9.0 / 18.2 | **54.4 / 60.5** | — | 346 / 217 | 259 / 216 | 2 / 3 | 4 / 2 | 1500/1000k | 1000k |
| 3M | 150 | 2.0% | 14.4 / 17.6 | **25.4 / 35.4** | — | 402 / 482 | **327 / 260** | 3 / 6 | **0 / 0** | 1000k | 2500k |

**What shipped** (`Session`, `Pacer`, `Serve`): `frameIntervalMs` starts at 16.7 ms and moves 0.3 of the way to each
gap, both ways; `MAX_WAITING = 6`; `--in-flight` defaults to 24; `Pacer.fastEase` takes an ack's latency less the
link's round trip (the quickest ping), floored at the link's round trip per `--in-flight` frames. Measured again on the
arm64 image with `tc netem`, 0% loss: 80-150 ms went from 27-40 to 92-108 fps with no drops to a keyframe, and a 20 ms
link did not change. The two corrections to the prototype, each found by that run:

- The prototype's EMA followed a shorter gap at 0.5 and a longer one at 0.1. That settles low (120 Hz frames 5 and
  12 ms apart: ~6 ms), so the window grew past what the link needs (19 -> 24 at 150 ms) and a slow tab (30 ms a frame)
  queued 17 frames, its decode p95 172 -> 458 ms. Symmetric 0.3: 12 queued, p95 287 ms, the 80/150 ms gains kept
  (96 fps, no drops, 12000 kbps).
- With no floor, a paced link whose window is the limit (round trip / `--in-flight` over ~8 ms: `--in-flight 4` at
  200 ms, the default 24 at 300 ms) acks a round trip plus ~1 ms, so the quick-ack easing dropped the pace to 0 at every
  trial (1, 2, 4, 8, 16 s) and each overflowed into a drop to a keyframe and a bit rate cut (keyDrops 2 -> 5, 1500 ->
  1000 kbps). Floored at a round trip per `--in-flight` frames (6.25 ms at 150 ms / 24: still no pace): keyDrops 2,
  1500-2500 kbps. `PacerCheck` covers both links.

**A late ack at a session's start (issue 1807).** CI's drag on the slow link (`--ack-delay 200`, `--in-flight 4`) gave 10
frames once, where it gives 15-19, and its stats (window 4, pace 58 ms, 2 drops to a keyframe) were those of a run that
passes. Two things lose frames and leave such stats, both tried in the x86_64 image:
- A pace too slow. The tab's busy time was a plain mean, and a settled screen has sent a tab about six frames when a drag
  begins: one ack 800 ms late made it 133 ms, so the drag's second drop asked for 154 ms a frame where the link carries
  one per 50 (9 frames). The pace eased to 58 after a second, before the check read it. `Pacer.busyMs` now leaves out the
  longest of its samples (17-19 frames with the same late ack); `PacerCheck.oneLateAck`.
- A pause: the container held for 0.35 s in the drag gave 10-11 frames and CI's very stats. CPU load alone
  did not (never under 13 in 69 drags with 2-8 busy loops on the server's two cores).

Which it was in CI is not known: its log had the frames' count only. `serve-check.py` now prints every frame's gap and
age on a slow link (`print_drag`), and reads the stats before the finger lifts. Read there, with either process held 0.35 s:
- A long gap before a keyframe (`K`) is the frames the server dropped until it: 90-260 ms in runs that pass.
- One longer than a round trip before any other frame is a pause: of the instance when it is between frames drawn
  (409-413 ms), of the server when only the arrivals have it (364-386 ms, the frames drawn at most 159 ms apart).
- Even gaps over the link's 50 ms are a pace.

A rejoin also clears the round trips and the frame interval (a tab moving from a 20 ms link to a 150 ms one kept the
20 ms ping for seconds), and a pong whose echoed time is negative or over 60 s is ignored. Still open: on a 3 Mbit/s cap
at 80-150 ms, a drag that no longer drops lets `BitrateAdaptor` climb to 12000 kbps, and the Shader tab then bursts
~4.2 Mbit/s into the 3 Mbit/s link (H.264 Shader p95 84 -> 876 ms). The 1 MB byte budget bounds memory and backlog,
not delay: at 3 Mbit/s it is 2.7 s of queue.

- **Track 3B conclusion:** **Do not build WebRTC/WebTransport yet.** Ship the ~8-line `Session`/`Pacer` tuning + higher
  default `--in-flight` (16-24; `TCP_NODELAY` is already on in `Serve.java:1076`). That alone fixes the 80-150 ms
  zero-loss collapse (+2.4-2.7x fps, zero `keyDrops`, latency down to propagation delay) and lifts 80 ms / 1-2% loss to
  46-72 fps with zero keyframe drops. WebRTC (UDP + NACK/FEC + GCC) would only materially improve links at **>=150 ms
  RTT with >=1-2% symmetric loss** (or 80 ms / 5% loss), where TCP RTOs still produce 300-725 ms stalls despite `kd=0`.
  Even on WebRTC, a VP9/H.264 delta chain still waits 1 RTT (150 ms) for NACK recovery unless FEC (15-25% overhead) or
  LTR/PLI is added, while introducing a native/Go sidecar, ICE/TURN infrastructure, and a second browser decode path.

#### Track 3C: Warm-launch standbys on Linux (`scripts/standby-linux-bench.py`)

**Interleaved cold vs warm standby first frame (warm APK cache) & idle footprint** (`linux/arm64` native on
`apksim:neon-p3`, 7 interleaved pairs; `linux/amd64` under Rosetta on `ghcr.io/aglose/apksim:latest` / 0.92.1 — building
a fresh amd64 image hit an active Ubuntu `archive.ubuntu.com`/`security.ubuntu.com` mirror-sync 404/size-mismatch, and
`Standby.java`/`apksim` are unchanged since 0.92.1 — 5 interleaved pairs):

| Platform | Cold client first frame med (min-max) | Warm standby first frame med (min-max) | Speedup | Standby ready after health OK / refill med | `serve` idle cgroup | `serve` + standby cgroup (peak) | Standby delta cgroup / `RssAnon` / `VmRSS` | Standby 30 s idle CPU |
|---|---|---|---|---|---|---|---|---|
| `linux/arm64` (native, 7 pairs) | 516 ms (506-539) | **222 ms** (214-239) | **2.3x (-294 ms)** | 607 ms / 832 ms (816-843) | 38.8 MB | 94.7 MB (160.0 MB) | **+55.9 MB** / 47.1 MB / 138.2 MB | **0.20%** (0.77 s boot CPU) |
| `linux/amd64` (Rosetta, 5 pairs) | 1689 ms (1663-1968) | **697 ms** (682-792) | **2.4x (-992 ms)** | 1719 ms / 1833 ms (1826-1848) | 84.9 MB | 190.0 MB (244.8 MB) | **+105.1 MB** / 105.2 MB / 186.7 MB | **0.40%** (2.03 s boot CPU) |

Note: idle standby anonymous memory on `linux/arm64` is now **47.1 MB** (+55.9 MB container cgroup after the 5.5 s
`HeapTrim.trimMalloc()`), ~3x smaller than the earlier ~175-190 MB figure in `docs/serve.md` (the follow-up pull
request that turns the Linux standby on updates it). "Standby ready after health OK" is timed from `serve` answering
its health check, so the standby's full boot is somewhat longer; refill is timed from the warm session's first frame
and includes closing that session.

**Concurrent sessions in one container (`linux/arm64`, `--max 4`, warm APK cache):**

| Scenario | Cold (`--warm-standby 0`) | Warm (`--warm-standby 1`) | Notes |
|---|---|---|---|
| Staggered 4 sessions (3.5 s apart) | S1-S4: 488 / 449 / 449 / 493 ms; cgroup 1148 MB (peak 1712 MB) | S1-S4: **240 / 207 / 206 / 208 ms**; cgroup 1109 MB (peak 1267 MB) | Every session hits refilled standby; 5th idle standby remains alive after S4 fills `--max 4`. |
| Simultaneous burst of 4 sessions (quiet run) | [724, 757, 761, 770 ms]; cgroup 1064 MB (peak 1345 MB) | **[430, 698, 711, 723 ms]**; cgroup 1122 MB (peak 1462 MB) | On a busier run burst warm was [643, 1015, 1019, 1036] vs cold [858, 865, 883, 925]: S1 always wins; S2-S4 can contend slightly with S1's refill when CPU is tight. |
| Tight memory `--memory 1g`, `--warm-standby 1` | — | S1-S3 ok (227 / 231 / 222 ms, 886 MB, 3 inst + standby); S4 triggers kernel OOM-kill of 1 earlier instance (882 MB, 3 inst) | 1 GiB cannot fit 4 concurrent sessions regardless of standby (~250-300 MB/session). |
| Tight memory `--memory 1536m`, `--warm-standby 1` | — | S1-S4 all healthy (**278 / 276 / 262 / 235 ms**, 1171 MB, 4 inst + standby, 0 OOMs) | 1.5 GiB comfortably fits 4 sessions + `serve` + 1 standby on arm64. |

**First-session time in a fresh container with cache volume mounts (`linux/arm64`, 3 runs each, `--warm off`; the
`work/cache:ro` row is one run of each, since both fail):**

| Cache mount | Cold (`--warm-standby 0`) med (min-max) | Warm (`--warm-standby 1`) med (min-max) | Notes |
|---|---|---|---|
| None (`cold-cache`, built-in `framework` only) | 919 ms (918-949) | **500 ms** (495-502) | Test app's class translation is ~200 ms on arm64 (minutes on a ~200 MB APK). |
| `/opt/apksim/work/cache:ro` | **crashes** (exit 1) | **hangs** (120 s timeout) | Fails at `ApkCache.take(ApkCache.java:145)` (`apk-cache.lock: Read-only file system`; `Storage.dataDir` also writes `cache/data/`); warm standby hangs because `Main` throws without calling `Standby.halt()`. |
| `/opt/apksim/work/cache/classes:ro` | 669 ms (654-896) | **301 ms** (294-322) | **Works read-only**: `ClassCache` tolerates a read-only classes dir while `cache/data` and `apk-cache.lock` stay writable in the container overlay. |
| `/opt/apksim/work/cache` (`:rw`) | 626 ms (553-661) | **288 ms** (285-315) | Within ~13 ms of `classes:ro`. |

- **Track 3C conclusion:** **Turn `--warm-standby 1` on by default for `apksim serve` on Linux** (`Serve.standbys()`).
  At +56 MB cgroup (+47 MB anon) on arm64 and +105 MB on amd64 with 0.2-0.4% idle CPU, it cuts session first frame by
  2.3-2.4x (516 -> 222 ms arm64, 1689 -> 697 ms amd64; 919 -> 301 ms fresh container with `classes:ro`), already has a
  cgroup memory-shortage bailout (`Footprint.memoryShort()`), and fits 4 concurrent sessions + standby inside 1.5 GiB on
  arm64. Two follow-up guardrails are worth pairing with the default flip: (1) skip refilling the standby when
  `sessions.size() >= max` so a full container does not keep an unreachable extra standby; (2) for shared read-only
  pre-warmed caches across pods, mount `/opt/apksim/work/cache/classes:ro` (not `/opt/apksim/work/cache:ro`), or make
  `ApkCache` lock/data paths separate from the read-only cache root.
- **Done since:** the default is on (`Serve.standbys`), serve refills the standby itself and starts none at `--max`
  (`APKSIM_STANDBY_REFILL`), and a read-only cache root stops a launch with one line naming the `classes:ro` mount
  instead of hanging a warm launch (`Main` ends any launch that throws; launch.md "Warm launches").

### Opus (`video/OpusTap`, `video/OpusEncoder`, `video/Resampler`; `native/opusenc.m`, `native/linux/opusenc_linux.c`)

A tab whose browser decodes Opus (`AudioDecoder.isConfigSupported({codec: "opus", sampleRate: 48000,
numberOfChannels: 1 and 2})`) adds `audiocodec=opus` to its `/ws` query (a list, as `codec=` is; only `opus` means
anything). `Session` keeps it (`audioOpus`) and opens the instance's tap with `audiowatch opus`; `audio codec opus|pcm`
from the tab becomes a `codec opus|pcm` line on that connection, and a rejoining tab's own `audiocodec` is applied the
same way (`Session.audioCodecTab`), so an older page that reloads into a session gets PCM. The instance answers `ok
audiowatch` either way (old serves read only that) and sends `o PRESENTED_US TRACK 48000 CHANNELS BASE64` lines for
the listeners that asked, of the tracks whose channel count (mono or stereo) opened an encoder and gave a packet
(`OpusEncoder.works()`, both probed once per process); everything else stays `u`. `Session` relays both
(`AUDIO_CHUNK`, `OPUS_PACKET` patterns), `o` only while its `audioOpus` is set: a packet the instance encoded before it
read `codec pcm` (a switch, or a rejoining page that asks for no Opus) is dropped there, not sent to a page that cannot
play it. The `audiowatch` request line is written before the socket is published, and it and every `stream`/`codec`
line go out under one lock (`audioLock`), so a switch never reaches the instance ahead of the request. Text lines, not binary WebSocket messages: the audio path is line-based end to end (`audiowatch`, the
relay, the page's `onText`), an old page ignores an unknown text kind, and Base64 costs ~32 kbit/s at these rates.
A kind of its own, not a codec field in `u`: a page that only knows `u` would read the packet as PCM.

On the instance, `AudioTap.offer` (the app's audio thread) copies each write's samples into one queue that all tracks
share (1000 chunks counted; a chunk past that is dropped, as PCM lines are, but a track's release or end never is, so
one track's burst cannot cost another its release) for one thread, `apksim-audio-opus` (`OpusTap`), which keeps a `Stream`
per track: `Resampler` to 48 kHz when the track runs at another rate (Opus takes 8/12/16/24/48 kHz, and an
AudioTrack is often 44.1 or 22.05), 20 ms frames, `OpusEncoder.encode`. A packet's time is its stream's base plus its
first sample's offset at 48 kHz, minus the encoder's lookahead (312 samples, 6.5 ms, with both encoders), so its
first decoded sample is where the PCM's would be. Times: the stream follows its chunks' times while each is within
30 ms of where the stream has got to (what the page's join tolerates); past that (a pause, a flush, the Mac's output
clock jumping) the base is set again from the chunk, the samples going on unchanged, and the page then joins or
resyncs as it does PCM. An end of a sound waits in a partial frame, so a stream ends (the resampler's tail, the
partial frame padded with silence, then a frame of silence when the sound's last samples are still in the encoder's
lookahead: more than 648 in the padded frame, or a sound ending on a frame boundary; without it a sound lost its last
6.5 ms, which came out ahead of the track's next sound) when the track pauses, stops or is flushed
(`ShadowSimAudioTrack` → `AudioTap.ended` → `OpusTap.end`; ExoPlayer stops its track after its last write, so the
test app's clip ends 150-240 ms ahead of its time), and otherwise once the track has written nothing for 25 ms and
what it wrote has played 40 ms ago (`END_US`; the thread's poll wakes when that is due). A track with a write in the
queue has not gone quiet (`WAITING`, writes queued per track): while another track's encoder held the thread for 100 ms, a
stream was ended although its next write was queued, so two 10 ms writes of one packet went out as two half-silent ones.
Such a write still starts a stream of its own when it was made after the sound had ended (its time over 30 ms past the
last sample's, and the end due when it was made, `Chunk.at`); a track with nothing queued ends on time however much the
others have waiting. ART's mixer feeds the same `OpusTap`, so this holds for both
engines. Until 2026-12 a partial
frame waited until its first sample was 80 ms past its time: the end of every sound reached the tab 86-109 ms after
its time (`serve-audio-check.py`, 4 runs on a Mac), so with 40 ms each way (`--link-delay 40`) 2 of 152 packets came
after the page's 120 ms in each run; now an end waits at most about 67 ms (20 of frame, 40, the lookahead), and
any packet came at most 34-58 ms after its time on a Mac (8 runs; 93-110 with `--link-delay 40`, none late) and 50-80
in the arm64 image (3 runs; 89-95 with the delay, none late): the rest is a frame filling across write bursts that
came late. Why 40 and not less: on the Mac a playing ExoPlayer
track writes in bursts up to 340 ms apart, and of 223 gaps between bursts 35 came after the time the last burst's
samples end, by 14 ms median and 35 at most (the burst's own time moving by as much: CoreAudio's pending count had run
out); 20 ms put silence inside the clip in 2 of 3 runs, 40 in none of 9. A write later than 30 ms past that would
start the page's line again anyway (`JOIN_US`), and in the arm64 image (Colima) that is common: ExoPlayer writes every
250 ms there, and of 116 gaps between its writes 42 came after the virtual output had played what it had, 17 of them by
40-147 ms (an underrun of the track itself, which a PCM page hears as a resync too); each such stream ends padded, so `serve-audio-check.py`
excuses silence at a break only when a parallel raw-PCM `audiowatch` on the same instance shows a matching track gap (> 3 ms, matched within 10 ms on start and 15 ms on end/duration, consumed 1-to-1; issue 947; the short underruns `OpusTap` joined since the stream's start are taken out first, `stream_lag`: they leave its last sound up to 30 ms earlier than the track's, which once failed the check on an 89 ms break; where late writes add up to over 30 ms `OpusTap` moves the times of the playing stream, and the lag is still counted from that stream's start, or the last of those writes counts twice), falling back to gaps over 30 ms only when the control port is unreachable. A format change ends the stream; a released track, or one silent for
30 s, has its encoder closed, and the release is sent only once the track's writers have returned
(`native_release` waits for them first), with a chunk still queued behind it dropped, so no encoder opens again for a
released track. A stream whose encoding fails (`encode` < 0 throws) is closed and dropped (the track's next chunk opens
another; reported once per process), and `offer` starts the thread again if it has died, so one failure does not
silence the tab for the rest of the process. `OpusEncoder.close` may come twice and `encode` after it answers -3 (the
handle is zeroed under the encoder's lock).

The page (`serve.html`) keeps an `AudioDecoder` per track and closes one silent for 30 s, the least recently used past
16, and all of them when the socket their packets came on closes or the app restarts its process (its tracks are
numbered from 1 again); a decoder's output or error is used only while it is still its track's.

`Resampler`: windowed sinc (Blackman), 32 taps each side at the lower rate (64 at 44.1 kHz), cutoff at 90% of the
lower Nyquist, unity DC gain; output j is centred exactly on input position j*rate/48000, so the timeline is the
same at both rates and only the last 32 input samples wait (`drain` at a stream's end). Rational ratios up to 4096
phases use a table per phase, made once per rate (each sound starts a stream, and 44.1 kHz's table is 160 phases of 64
taps), others compute their taps per output. On a tone at 1, 5 and 15 kHz from 8, 11.025, 16,
22.05, 24, 32, 44.1, 88.2 and 96 kHz (and 44056 Hz, which computes its taps): SINAD 92-99 dB, amplitude 1.0000, phase
error under 0.01 µs, exactly ceil(n*48000/rate) outputs; 2-6 ms of CPU per second of stereo (34 ms at 44056 Hz).

Encoders: OPUS_APPLICATION_AUDIO, VBR, complexity 10, 20 ms frames, 96 kbit/s for stereo and 64 for mono. On the Mac
AudioToolbox's encoder (`kAudioFormatOpus` through an AudioConverter, one packet per 960-frame call; it has no
application or complexity setting and its VBR stays under the target: 42-72 kbit/s on a noisy mix asked 64-128, 75
on a pure tone and 58 on the speech and music mix below asked 96); on Linux libopus 1.4 (`libopus0`, opened with dlopen, `libaudioenc.so` exports only
its JNI functions; `opusenc_check.c` in the build stage). Measured with `opusenc_check --bench FILE` (arm64 image's
build stage, Colima; a 1 kHz / 1.5 kHz stereo tone at 0.3 of full scale, and 19.6 s of `say` speech then a synthetic
music mix):

| Application, frame | 64 kbit/s: tone SINAD, CPU per s (tone / mix) | 96 | 128 |
|---|---|---|---|
| AUDIO, 20 ms | 29.5 dB, 2.8 / 4.4 ms | 38.8 dB, 3.2 / 5.2 ms | 44.6 dB, 3.4 / 5.8 ms |
| AUDIO, 10 ms | 30.1 dB, 3.8 / 4.9 ms | 41.2 dB, 3.3 / 5.8 ms | 46.6 dB, 4.8 / 6.5 ms |
| RESTRICTED_LOWDELAY, 20 ms | 29.5 dB, 2.7 / 4.4 ms | 38.8 dB, 3.2 / 5.2 ms | 43.3 dB, 3.4 / 5.8 ms |
| RESTRICTED_LOWDELAY, 10 ms | 30.2 dB, 2.8 / 4.6 ms | 41.2 dB, 3.1 / 5.6 ms | 46.6 dB, 4.1 / 6.1 ms |

The bit rates hold the target within 1% on both. At these rates libopus codes CELT either way, so the application
changes nothing measurable but the lookahead (2.5 against 6.5 ms), which the page's fixed delay does not see (the
packet's time takes it out); AUDIO keeps SILK and hybrid for speech, and the Mac has only it. 10 ms frames buy ~2 dB
on a tone and 10 ms of lead for twice the messages (100 a second, each with its Base64 and line overhead); the lead
lost is mostly the track's write bursts, not the frame. Mono 64 kbit/s: 49.8 dB. The whole path (resampling 44.1
kHz, framing, encoding), on the mix: 7.4-9.0 ms of CPU per second of audio in the arm64 image, 7.8-8.2 on the Mac
(5.4-6.8 and 5.7-6.1 from 48 kHz), under 1% of a core.

End to end (`serve-audio-check.py`, `audio-page-check.py`; the test app's Settings > Media clip, a 440 Hz tone at
-24 dBFS, 44.1 kHz stereo AAC played by ExoPlayer; the app's own decode is 36.2 dB SINAD):

| | PCM | Opus, Mac | Opus, arm64 image |
|---|---|---|---|
| As the tab gets it | 1903 kbit/s | 103-110 kbit/s | 142 kbit/s |
| Decoded tone: pitch, level, SINAD | 440.0 Hz, -24.07 dBFS, 36.2 dB | 440.0 Hz, -24.05, 36.5-36.7 dB | 440.0 Hz, -24.07, 35.7 dB |
| Message ahead of its time at the tab, p10 / p50 | Mac 41 / 152 ms, image 16 / 128 | 6 / 114 ms | -25 / 73 ms |
| In Chrome, scheduled ahead of the audio clock, min / p10 / p50 | Mac 100 / 176 / 281, image 96 / 137 / 234 | 27 / 132 / 248 | 29 / 127 / 246 |

Muted tracks (the media screen's samples play at volume 0) cost 13.6 kbit/s as Opus against PCM's 1.9 Mbit/s of
zeros. A message's lead shrinks by 30-55 ms with Opus (the frame filling across write bursts, the lookahead); the page
plays both 120 ms after their time, so sound stays where it was against the picture and nothing was dropped late in
these runs (the minimum, 27-29 ms of the 120 left, was the end of the clip, sent padded 80 ms past its time; with
the end sent when the track stops, 76-85 ms on a Mac, the clip's 3.04 s played joined end to end). The PCM
and Opus pages resync as often (1-3 times in 3 s on both): the tracks' times themselves jump by 30-75 ms now and then
(the Mac's output clock, the image's virtual one), not the encoding. Not done: Opus to viewers, AudioToolbox's
bit rate (it undershoots), and lowering the page's 120 ms delay where Opus and the link would allow it.

Checks: `opusenc_check` in the image's build stage (encodes a tone, decodes it back with libopus: pitch, level, SINAD,
the TOC byte, the bit rate on noise; and must fail with `OPUSENC_MIN_SNR=99`); `scripts/check-opus-tap.sh` (CI quick
checks, `OpusTapCheck`: the resampler and a `Stream` with a stand-in encoder, so packet times, joins, jumps and the
padded end are checked without a codec, then the thread with stand-ins and `OpusEncoder` where it loads); `serve-audio-check.py --opus required` in ci-smoke's serve leg (decoded in
the container); `audio-page-check.py` by hand in Chrome.

## MCP server
For both engines, launch option values cannot start with `--`. The launcher reads configuration
flags before parsing option values, so `Server.t_launch` rejects these before spawning the process.
`events`, `cursor` and `claim` use the instance's control connection (control-commands.md "Shared control and agent feedback").
On reconnect the server tries to resume its lease and restores the feed and last cursor preference
unless another writer has claimed the instance. An expired lease or one lost to an app restart
is reported to the caller and never reclaimed automatically (`mcp-check.py`, `apksim://exit?kind=restart`).
A fatal app exception closes the socket, so `events` with an explicit
instance id reports exit 10 from the child process after it ends.
`apksim mcp --apps DIR [--out DIR]` (`scripts/mcp.py`, stdlib Python, protocol 2026-07-28 and the handshake revisions): tools to launch and drive instances over `--control`; each action answers with the node changes since the last answer. Allow-listed launch options, output folder only, `--no-autofill`. With both the server's `--window` and the tool's `window: true`, the launch follows the normal Mac window default (canvas, overridable with `APKSIM_WINDOW`). Otherwise it is headless. docs/mcp.md; `scripts/mcp-check.py` checks it.
The default runtime answers `ui-tree mcp` with activity, display and nodes together (#1419 A1/A5). The fast crawler
format flattens newlines, so the MCP variant uses JSON and skips the settle cache to see current focus and overlays.
`parse_tree` intersects scroll ancestors on a depth stack, then folds a single passive label into its control
unless another control is nested inside. A short clickable row can combine two to four passive, untagged
TextView captions, keeping each as an exact text alias and keeping separate refs for any nested controls.
A selector uses the same walk and clips before counting its matches.
A raw point uses the previous activity for its diff and makes no pre-action read. ART keeps its flat format.
`Tree.update` and `Server.resolve` (#1419 A2) keep the ids of both the label and its folded tap box.
An editor's identity also includes its UI id, hint and description, even when a value hides the hint.
Between answers, `resolve` requires the exact label and kind. It checks repeated matches against their
previous centres and refuses new clickable or editable nodes at the tap point. The accessibility walk has no
z-order, so this can refuse a tap even if the new control is underneath. `mcp-check.py` swaps two
Rename icons, drops a row and adds an overlapping button between the two reads.
`Server.finish_action` (#838) sends `wait until` in place of the final settle when asked, then updates refs and
runs an optional `ui find` for `read`. `t_steps` calls only the five input tools, keeps the same instance and
deadline and stops on the first error. The check counts taps across a timeout and stalls a fake instance in a wait.
`t_tap` (#1419 A4) resolves a repeated point once, or validates a whole `sequence` and resolves each target
just before its tap. It checks `left()` before each delay and calls `finish_action` once, so intermediate lookups
leave the reference tree intact for the final diff. `tap` answers when its events are queued, so before a `ref` or
`text` after the first tap `drawn` sends `settle 500 32 50 tree 100`: without it the lookup read the old screen, and a label
that moves was tapped at its old place. `tree` ends the wait on a screen that keeps animating. A failed tap stops the
loop and reports how many were confirmed.
`t_type` (#1419 A3) validates text before tapping and skips the focus tap and settle for a focused editor.
`clear` passes the live target's UI id when given, to `clear-text` for empty text or `replace64` for a
replacement. Host binds the whole replacement to the editor it clears, even without a target. Ordinary
typing still sends `key ENTER` for each LF and `type64` for each nonempty line. Both preserve spaces and
Unicode. Errors omit the payload even if the instance echoes it. `mcp-check.py` checks multiline notes,
focus changes on clear, a letter and Enter, and immediate replacement after an already satisfied wait.

`t_state` waits once with `drawn` (up to 500 ms). A busy screen or a lease that blocks the wait
still allows a read. It brackets the tree (`ui-tree mcp`, which has the activity too) and the optional `shot` with `ui rev`. The
revision can change on any frame, so report a change and leave a retry to the caller. Scale the
PNG after the second revision read. A supplied `since` reads the existing event ring and returns
the last five entries, with `omitted` separate from the ring's `missed`. Update the same reference
tree that actions use only after the reads succeed, including nodes beyond the 30 shown.
ART has no `ui rev` and no events, so `art_tools` leaves `state` out.
`capture_png` also serves `screenshot`. The app writes into the server's scratch folder, `mcp-tmp/PID` in the
state folder, which ART's sandbox allows too. It is read through `Dir` and the file is removed before scaling, even if the
command fails; the folder goes when the server ends. The default engine's `shot` takes one word, and an installed Mac's
state path has a space (`Application Support`), where every `screenshot` failed: there the scratch folder is a private one in the system
temp folder. Only `screenshot` with `save` copies the original PNG to the output folder.
`scripts/mcp-state-check.py` checks this with a stand-in. `scripts/mcp-check.py` requests a
combined read on the test app.

## Code notes
- **An app's restart in a session** (issue 658, docs/restart.md "In a browser tab"; the instance's side is host.md
  "An app's restart"): every instance is launched with `APKSIM_RELAUNCH=session`, so a restarting app prints
  `[apksim] restart: ...; the session launches it again` and exits. `Session.readLog` notes the line and when (`restartAsked`;
  the app can print it too: it counts only for an exit within 3 s of it, so an app that printed it earlier cannot turn
  its window's close or a crash into a relaunch), and `exited` then calls `restart` (one at a time, `restartLock`,
  held to the end of its launch) instead of `explainExit`, unless the session is ending, handing off, on a real device, or its app carries
  `--no-relaunch-on-exit`. `restart`: the guard (a fourth within 60 s stops the session), `d {"restart": N}` to the
  tab, owed replies answered with an error and `controlOut` cleared (so `send` queues into `early` until the new
  control connection), the old sockets closed, a wait for the old JVM (a warm launch's is not the child that exited)
  and a beamed one's caches moved, then `launch(instanceCommand(apk), "slot=NAME", false)`: the command is built again
  from the session's options as they are now, and the launcher passes the slot on. `start` was split for this into
  `instanceCommand` (the command line) and `launch` (process, log reader, control port, connections, watchers, the
  frame reader, which now belongs to one instance and stream: `readFrames(Process, Socket)`). `port`, `exitHandled`,
  `restartAsked` and `slotSeen` are per launch; `dataDir` stays the first launch's (the slot is pinned), `pid`,
  `instancePid`, `adbPort` and `firstFrameMillis` are the running instance's. Lock order: `exitLock`, then the
  session. Checked by `scripts/restart-check.py` (serve, and beam on a Mac) and in ci-smoke's serve leg. Not done: the
  session does not replay what the tab set over the socket (inspector rules, logcat, sysfs), a handoff asked for
  during a restart is refused (`h {"error"}`). A detached beam session (issue 334) gets `window front` again for the
  new instance, and with its tab gone the stream and watchers are closed again as `tabLeftDetached` does
  (`beam-check.py --only attach`).
- **A detached session taken back by a tab** (docs/beam.md "Out of the tab and back"): `Serve.attachStart` (`/beam/start`
  with `attach`, a one-use `Beam.Kind.ATTACH` grant that names the session) and `attachSocket` (`/ws?attach=`), then
  `Session.attach` and `openAttached`. The tab thread never ends while the session is detached: `nextTab` closes the
  leaving tab's connections (`closeTab`) and waits there (`awaitingTab`) for `rejoined`, the field a reload's rejoin
  uses too; `takeTab` is the part both share (socket, frame window, pace). `openTab`/`closeTab` were split out of
  `launch`: stream, netwatch, fwdwatch, relaywatch, hostwatch, audiowatch, opened and closed under `restartLock`, so that an
  app's restart and a tab's coming or going never both open them. `closeTab` clears each field, and a reader whose
  socket is not the field's drops what it had buffered: a closed connection's last lines are not the next tab's.
  `hostwatch` is closed with the tab since then: left open, the instance handed a sign-in link to a tab that was not there.
  - `detached` stays true until the new tab says `attach` (`attached`), which the page does as it presents a decoded frame
    (`sock.claim` in serve.html). The first `ack` was taken for that at first, and a browser that could not decode the
    video, which acknowledges the frame all the same, then ended the app: the window gone, its fallback closed the socket
    of a session that was the tab's. Deciding that and sending `window hide` are one step under `windowLock`, as is a restart's `window front`: without it an app that restarted just as a tab
    attached had its window shown again beside the tab (the check found it).
  - `streamEnded` takes the stream it was for, and for a session the window has lets go of the tab (`dropTab`), not the app.
  - A tab hidden by the very window it opened asks for `maxfps 1`, which the instance applied to the window: `windowFps`
    holds the tab's rate back while the window has the session, and is sent again after a `maxfps` that raced `detach`.
  - An app that restarts with no tab there gets no tab connections (`launch`): opened and closed again, as before, a tab
    attaching in between kept the last tab's codec and sound.
  - `awaitSocketDone` waits for `told`, not `ended`: the connection's thread closes the socket as it returns, and the
    reason the session ended (`e`, `x`) is sent after the instance has gone. A rejoined tab lost it too.
  - `Beam.allowedAttach` is not `allowed` with another text: that one's "Always Allow" trusts the site for every start.
- `serve/`: `apksim serve` itself (`Serve`, `Session`, `Catalog`, `Http`, `WebSocket`; `Beam`: `apksim beam`, the
  loopback agent that runs a browser session's app on the visitor's Mac, docs/beam.md, with the sites its owner
  allowed, the consent dialog (`/beam/hello`'s `asking` while it is up, issue 178) and the addresses it may download a
  build a page names from (`apksim beam config allow-download`, a start's `source`, issue 177); `SharedDataLibs`: the agent adds
  `--move-shared-data` itself for a build with a 4 KB-aligned library macOS cannot map as it is (issue 171); `BeamSandbox` (in `dev.apksim`): a beamed instance's
  sandbox (`apksim beam config allow-loopback PORTS` opens named loopback ports in its profile, issue 428; `LoopbackPorts`), its own standbys (`b`; `~TAG` for the environment variables of `BeamEnv`, `apksim beam config env`, issue 743) and caches per build, docs/beam.md "The beam sandbox"; `BeamStore`: what the agent
  keeps and for how long, builds held `keep-days` after their last session, sessions kept on request, `apksim beam
  saved|run|to-device|forget|config|sweep|status`, and a saved session reopened from its site's tab on a copy written back when
  it ends, or a newer build of the same app started on a copy (`/beam/start`'s `saved`/`dataFrom`, `GET /beam/saved`,
  issue 181; `ApkSigners`: the same key, as Android requires of an update), and the flight recorder channels a beam
  session starts with (`apksim beam config rec input|all|off|CHANNELS`, `input` by default; an app's own `--rec`
  wins), and the agent's session limit (`apksim beam config max N`, 1-64, also written by `beam install --max N`; default 4, an explicit `apksim beam --max N` wins; `/beam/hello` says `max`, issue 569); `DeviceHandoff`: `apksim beam to-device ID [-s SERIAL] [--data] [--settings KEYS|all] [--install
  replace|skip] [--yes] [--dry-run]`, a saved session carried on to an adb device (the build compared by hash and
  signer, the device's data backed up before the slot is written through `run-as`, settings without identity keys, an
  undo script; docs/beam.md "Moving a session to a device", issue 191; no real device has run it yet); `DeviceTarget`, `DeviceBridge`: device sessions (issue 626, docs/beam.md "Device sessions"), a real adb device as a session's screen and input where the owner allows it (`apksim beam config devices on`, hello's `devices`, `GET /beam/devices`, a start's `device`/`uninstall` and its `need: "uninstall"`), the device mirrored and driven through scrcpy's server (`brew install scrcpy`) by a bridge JVM that serves the instance's control and frame-stream protocol, so `Session` relays it unchanged; `scripts/beam-device-session-check.py APK [--serial SERIAL]`; the network inspector on a device session (issue 707, docs/beam.md "The inspector on a device"; `apksim beam config devices-inspect on`, a device start's `"inspect": true`): the bridge runs `net/DeviceProxy`, a TLS-terminating forward proxy in front of the network engine with `Inspector.everyHost` set (every host answered by the engine, so rows, rules and HTTP/2 are the simulated session's code), and points the device's `http_proxy` at it through `adb reverse`; `net/DeviceCa` (the per-Mac CA and its leaf certificates, DER written by hand: the bridge runs on apksim.jar alone, no Bouncy Castle), `UserCaTrust` (whether a build trusts user CAs, from its manifest and network security config), `DeviceOwners` (which connections are the session app's, by uid from the device's `/proc/net/tcp`; the others are carried and never listed), `DeviceProxyGuard` (the setting's way back on every end: a marker file before the device is touched, the bridge's own end, the agent's `recover` every 5 s and `apksim beam device-proxy`, a watchdog shell loop left on the device). A device left with a dead proxy has no network, so a change to any of it keeps `scripts/check-device-proxy.sh` passing (CI quick checks: `DeviceProxyCheck`; `DeviceProxyGuardCheck` against `scripts/standin-adb.sh`, a stand-in `adb` whose `settings` follow Android's rule that only a put of `http_proxy` changes the proxy in force; `UserCaTrustCheck` on the test app, whose debug-overrides trust user CAs). Not run on a real device or emulator yet; `VersionSwitch` (issue 768, docs/beam.md "Switching the version from a page"): `POST`/`GET /beam/version`, the owner's `switch-version` setting, and the gate that keeps a session from starting on an agent about to end (`Serve.starting` and `switching`, `Beam.starting`, all looked at under the `sessions` lock), `scripts/beam-version-check.py`; `BeamLaunchd`: `apksim beam install|uninstall`, launchd starting the agent
  when a page asks, `--launchd` taking the socket on stdin; `SlotPack`: a session's data slot and `.device` folder
  zipped by the server (`handoff`) and unpacked by the agent into a `bm<12 hex>-0` slot, docs/beam.md phase 5; the page is
  `resources/dev/apksim/serve/serve.html`). Runs on a plain JVM with only apksim.jar: no Robolectric or Android there.
- `BeamStore.sweep` (agent and `beam sweep`) expires saved sessions before `sweepBuilds` reads the remaining
  holds. `beam forget --all --builds` calls `sweepBuilds` directly after the filtered pass. Calling the full sweep
  here used to erase unrelated saves due for expiry even when the command reported zero matches.
- **Hashing uploads** (2026-12-03): the agent hashes every build a page sends (SHA-256, as it is received:
  `Catalog.store`) and reads its v2/v3 signers, which digests the whole APK again (`ApkSigners`: SHA-256 of each 1 MB
  chunk, then of the chunks' digests), for the build's identity and its siblings' caches (`Serve.beamSiblings`). The
  JVM of `apksim serve` and `beam` ran C1 only (`TieredStopAtLevel=1`, as the launcher's other tools do), and C1 has no
  SHA-256 intrinsics: a 180 MB APK took ~0.83 s a pass. It now runs full tiered compilation (~0.09 s a pass; ~4 MB more
  idle), and `ApkSigners.digestChunks` digests the chunks on this thread and up to 7 helpers (one per 4 chunks, fewer
  than the cores). Even with the intrinsics, hashing in the loop that copies an upload to disk ran at about the speed
  a page sends over loopback: `Catalog.TrailingDigest` hashes on a thread of its own that reads back what has been
  written (the page cache), so the two overlap (a 182 MB build's start 0.12 -> 0.09 s, a 69 MB one's ~0.01 s less);
  `scripts/check-upload-digest.sh` (CI quick checks) checks the stored name against the bytes sent for sizes around
  its buffers and odd read sizes, a refused SHA-256, and that a failed upload leaves no part file and no thread. `scripts/beam-bench.py` measures a page's start to the first frame in the tab, with an agent of its
  own (`--mode new|same|sibling`); A B B A against 0.82, one run each, the share that is not the instance's own first
  frame (`total - own-ff`): a 69 MB R8 app's new build 0.13-0.14 s (main 0.67-0.73), a second build of it 0.08 s
  (0.63-0.64); a 182 MB debug build's new build 0.20-0.21 s (1.64-1.65), a second build 0.16-0.31 s (1.64); the test
  app's second build 0.05 s (0.16). The bench's second build is the first with one asset added, its DEX files the
  same, so its classes come from the first build's packs by name: a rebuild after a code change looks them up by
  content (not timed). docs/beam.md "Measurements to keep" has the totals.
- `BeamStore.scanSaved` lists readable saves even when it cannot list or read them all. Only `<12 lowercase hex>.json`
  can be a save. Its id must match and its build hash must be usable, including for records predating signer
  lists and labels. `savedBuilds` requires a complete scan before any build or cache removal. On failure the agent
  logs the skipped sweep and retries as usual. The CLI exits 1. See `scripts/beam-retention-check.py`.
- `FrameStream`: the screen as JPEG or H.264 frames for `apksim serve` (see "apksim serve"; H.264 is
  `video/H264Encoder`: VideoToolbox in `native/h264enc.m`, OpenH264 opened at run time in
  `native/linux/h264enc_linux.c`, `libh264enc`). On the Mac it opens a low-latency session, or an ordinary one when
  that does not open, or fails or skips its first frame (only a failure keeps later encoders off low latency): a macOS VM's paravirtualized encoder opens a low-latency session and
  then fails every frame (-12908), which used to leave the stream on JPEG there. The low-latency encoder also skips frames to stay
  within its bit rate (no sample, `kVTEncodeInfo_FrameDropped`): `encode` then returns an empty array, and `FrameStream`
  keeps the encoder and encodes the frame again 50 ms later if no newer one comes. Taken for a failure, as it was, each
  skip opened an encoder, whose first keyframe made it skip the next frame: after a bit rate cut a slow tab got only
  keyframes, about 30 a second, and often no pace, as a stream of keyframes never makes `Session` drop. After 1 s of
  nothing but skips a new encoder does start, so that a low `--bitrate` cannot
  leave an old picture up. A skipped refinement is tried again for up to 3 s, and the still frame follows it. `Control` serves each connection
  on its own thread, so one can stream while another drives.
- `TabShell`: `tabshell limited|full BASE64`, an `adb shell` line a browser tab sent (`apksim serve` and `beam`,
  issue 397; docs/serve.md "Shell commands", docs/beam.md "adb commands in a session"), run by `AdbShell.runForTab` on
  the control connection's own thread (the shell's commands wait for Host's loop) and answered `ok STATUS BASE64`, and ` truncated` when the output was cut.
  `limited`: one command, only `am start`, `am broadcast` and `settings get|put` and `cat` of one file in the app's own folders (issue 408) for the app's own package
  (`TabShell.refusal`; anything else is status 126); `full` (a beamed session that asked for adb while its Mac's owner allows
  it, `allow-adb on`, read at each use): the whole shell, nothing streaming, a minute at most. Only the server sends it: it is not a command a tab may type.
- `TabFiles`: `devpush DEVICE_PATH BASE64`, a file a browser tab sent (`apksim serve` and `beam`, issue 187), written
  where `adb push` could write it (the app's `files/`, `cache/`, `shared_prefs/`, `databases/`, `/sdcard`,
  `/data/local/tmp`) and moved into place whole. Only the server sends it: it is not a command a tab may type.
- `net/TabRelay`, `RelaySocket`, `RelayConnection`: the beam tab relay (issue 276, docs/beam.md "The tab relay"): with
  `--tab-relay` (the agent adds it for a start with `"relay": true`, protocol 3), plain-HTTP requests to
  `page.apksim.invalid` are carried to the browser tab as `y ID {json}` text messages and answered by it. In-JVM (the
  beam sandbox denies loopback): `SocketFactory.createSocket()` in app code goes to `Net.createSocket`, which returns a
  `RelaySocket` while the relay is on (the factory's own socket for any other address), `URL.openConnection` a
  `RelayConnection`; the instance's `relaywatch` control connection is the link to `Session`. `scripts/check-tab-relay.sh` (CI).

## Branching in local MCP

On both engines, `checkpoint` asks for a manual checkpoint, saves a zero-second window and
checks that the recorder selected the same ID. The server keeps up to eight bundles (64 MiB each).
A restore checks the allowed APK path and compares its digest with the one taken at launch.
The server reuses validated launch settings that the recorder lacks, excluding file and
Settings seeds, and starts a fresh headless instance under the live instance cap.
The checkpoint remains available after the source quits. `drop_checkpoint` forgets the server copy.
See [the tool sequence](../mcp.md#branch-from-the-same-screen).

On the default engine, the server keeps activity state, data and the manifest needed by `apksim replay`,
replaces the HAR with an empty one, drops journal input, and removes the temporary replay file and
report after launch. On ART, the server keeps only `manifest.json` and the versioned
`checkpoint/art-state.bin` (`artStateVersion: 1`, `ARTC` v1) and launches `--engine art --no-network
--headless --no-autofill --control auto --restore-checkpoint FILE` into isolated per-branch storage
(without reusing `--data-slots`).

## Local MCP with ART

The server owner opts in with `apksim mcp --engine art --apps DIR`. The launcher forces offline
guest networking. The client cannot select another engine, pass plugins or opt into native code.
`art_tools` filters discovery and the handlers also check requests: `checkpoint`, `checkpoints`,
`restore` and `drop_checkpoint` are exposed alongside interactive tools, while `state`, cursor,
write claims, event history, `record` and Compose internals remain unavailable. The server still
uses a separate control token and a private output directory. ART takes the remainder of `shot`
and `rec save SECONDS` as its path, so screenshots and checkpoint saves also work under
`Library/Application Support`. The default engine still requires a shot path without whitespace.

## Local MCP with iOS

From a source checkout on macOS, `scripts/mcp.py` dispatches `.ipa`, `.app` directory bundles, and `.app.zip` targets
to `ipasim/ipasim` (or `APKSIM_IOS_LAUNCHER`). `IOS_LAUNCH_OPTIONS` is kept separate from Android's `LAUNCH_OPTIONS`
so `check-launch-options.py` continues checking Android independently. When `--ios-udid` is set, `fresh` defaults to
`false` to avoid wiping app data on an external simulator unless explicitly requested. iOS instances skip Android's
`claim`/`events`/`ui rev` handshake, parse flat `nodes` output (with `UIButton` + child label deduplication and
client-side `match_flat_selector`), use plain `type`/`key` input, accept `biometrics` and iOS device presets on
`device`, and return tool errors for Android-only operations (`clear: true`, `inspect`, `record`, `checkpoint`).
`scripts/mcp-state-check.py` covers iOS dispatch, flat selectors, fallbacks, and error handling without a simulator.

## `apksim serve --engine art`

A session's instance is the same for `Session` on both engines: one control port, the same commands, the same watch
connections. What makes them so is shared source, compiled into both jars (`scripts/build-art.sh` lists it), not a copy:
- `FrameStream` (`stream`) paces, encodes and sends frames. An `Engine` gives it the pictures: `StreamEngine` for the default
  engine (Host, Android's own encoders), `ScreenStream` for ART. ART's draws the system bars in Java2D over the app's
  frame, shows a placeholder at Home and on the lock screen, and takes the navigation buttons' touches. H.264 comes from
  `libh264enc`, JPEG from the JDK's encoder, which takes 15 ms a phone frame where the default engine's takes 4: about 60 fps in a
  tab without H.264, 120 with it.
- `AudioTap` and `OpusTap` (`audiowatch`). ART's mixer gives each track's own samples as it takes them, 10 ms at a time.
  While more samples are queued, `OpusTap` gives the mixer up to the page's 120 ms to catch up (`BUFFERED_US`). The usual
  40 ms wait put a padded packet in the middle of a playing clip when the mixer woke late. With the mixer held for 80 ms
  after its first packet, packet three was timed 21 ms after the first instead of 40. `OpusTapCheck` uses a simulated clock
  to check the wait and the return to 40 ms once the queue drains. A pause, stop or flush still ends the stream at once.
  One playing of a loaded clip is a track of its own, released at its end.
- `HostLinks` (`hostwatch`): `Launches` offers a web link that no activity of the app takes. The app stays in front.
  With nobody watching, ART shows its "no app for this" prompt as before; it cannot open the Mac's browser from its sandbox.
- `GuestInspector` (`netwatch`) is ART's own, with the default engine's lines and rules. A watcher that stops reading for
  600 rows is closed. An app that starts again in the process keeps its watchers, rules and exchanges (`adopt`). A forward
  rule goes through the shared `ForwardSend`, so its target never sees the headers recordings redact and its redirects are
  the app's to follow. A control line may be 32 MB (a set of rules with bodies); 64 KB until a client has shown its token.
- `CommandLog`: the instance logs the commands it ran, which a rejoined tab and the log readers go by.
`SignIn` is ART's `autofill`: it fills what a tab sends (`autofill fill`), not a saved sign-in file.
An uncaught exception is logged as Android logs it (`FATAL EXCEPTION`, `Process:`), which is how a session knows a crash.
A shader's colors stay in one buffer from frame to frame: a new one each time (5.8 MB) took the instance to 1.1 GB.

`scripts/art-serve-check.py` (Mac, in `mac-native`) runs the default engine's own serve checks against it: links, skins, the inspector,
sound, stream. Not done: a warm standby for the next session.

## `apksim beam --engine art`

The running agent alone chooses ART. `Catalog.SERVE_ONLY` still refuses a page's `--engine`, and a catalog entry's
engine stays on the server. Only loopback pages can ask. The prompt offers one launch because an offline grant must
not give the site an online launch later. Uploads and cache hits use the same origin and single-use grants as before.
`/beam/hello` and the session's `i` report `engine: art`. Unsupported starts are refused before asking or taking data.

The launcher skips both engines' standbys and reaches the same beam profile and fail-closed checks as a default launch.
It also denies all outbound connections and access to slots, build caches and output. The tab's control and stream
connections come in. ART announces the control port after Application.onCreate, so `Session` verifies its listener
against the cold child's PID before connecting. It ignores slot and process-restart log markers. ART restarts its
guest in-process. Its slot images cannot be exchanged with beam's directories, so no slot is opened, saved or moved.
The app has no window or native libraries. No recorder, shell (ART has no limited shell), device bridge, inspector
or relay. `scripts/beam-check.py testapks/keyboard-fixture/keyboard-fixture.apk --only art` checks the local protocol,
input, launch isolation, sandbox refusals and cleanup.
