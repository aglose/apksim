# apksim serve, apksim beam and the MCP server

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## apksim serve (APKs in a browser tab)
`./apksim serve [--port 8080] [--bind ADDR] [--token FILE] [--max 4] [--idle 600] [--apps DIR|FILE]... [--max-upload MB] [--allow-share]`:
an HTTP server whose page (one self-contained file) runs a listed or uploaded APK per tab and streams it; docs/serve.md
is the spec, the security model and the measurements. Each tab is an ordinary launch (`--headless --fresh --control
auto`, warm when the standby is ready: on the Mac by default, on Linux with `--warm-standby 1`, issue 561; headless, so a focused field's caret is drawn but does not blink: `Snapshot.steadyCaret`; serve passes no `-Dapksim.caretBlink`), read from its stderr (`[apksim] control port N`;
the rest goes to `STATE/serve/logs/<session>.log`). Serve opens two control connections: commands, pipelined, and
`stream ... bars` (the system bars drawn into the frames, as the Mac window draws them: `StreamBars`, issue 738),
after which `FrameStream` sends each presented frame that differs from the last as a JPEG (Android's encoder,
on its own thread; `redraw` makes the Host draw one for a new subscriber), or as VP9 / H.264 when the tab asked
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
one reused when the pixels and size are the same, dropped when an H.264 frame went out meanwhile or the subscriber is
behind). Outside the chain everywhere: `Session.readFrames` queues it only when the tab asked (`tabStill`, set again by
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
none for a stream that did not ask; ci-smoke's app part), `serve-check.py`'s `check_still` and its no-still assertion,
`share-check.py` (a viewer that asks gets one, one that did not none), `scripts/still-page-check.py URL` (Chrome: the
canvas == `shot`; Mac, not CI). Not done: JPEG streams (no flag byte; a JPEG page could take a PNG by its magic), and
`viewport`'s k = 2 is kept (a still is at the encoded size: with the canvas shown at half size or less in device
pixels, the pixels it drops are not on screen anyway).
Serve relays frames with at most two in flight per tab (the page acknowledges each one decoded and shows it at its
next display refresh, from a queue of at most two, pacing the instance to that display with `vsync`; with H.264 a tab that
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
that touches files, ports or the JVM). Behind a reverse proxy (issue 143): `--trust-proxy` takes X-Forwarded-Host/-Proto
from a loopback peer as the browser's (Origin is checked against them, and the loopback Host check is skipped),
`--public-origin URL` accepts that origin as serve's own and prints links with it, `--base-path /sim` serves everything
under a prefix (a proxy that strips it works too); the page builds every URL relative to its folder, and the token
redirect is relative. WebSocket pings go to every session every 20 s.
`--allow-beam` (docs/beam.md): the page offers "On this Mac" when the visitor runs `apksim beam`, which runs the app in
the beam sandbox and streams it into the same canvas; the server hands the page a signed ticket (`BeamTicket`) with
which the agent downloads the APK itself (`GET /api/beam/apk`, no token), the tab relaying it when that fails. A move
to the Mac "With its data" sends `handoff` on the server's socket: the app quits, its slot is packed, and the agent
downloads it with a ticket (`GET /api/beam/data`) into the slot the app starts in there.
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
`scripts/tabfiles-check.py URL --token FILE` checks the serve routes.
The app's `android.util.Log` in a session's log (issue 554): a tab's `logcat on|off` (or `/ws?logcat=1`) is passed on as the control command, on `apksim beam` always and on serve with `--allow-logcat` (`Session.logcatAllowed`; the `i` message's `logcat`). `setprop log.tag.TAG LEVEL` (adb shell, a tab's full shell) sets the level `Log.isLoggable` answers for that tag (`LogTags.ShadowSimLog`, liblog's order: `log.tag.TAG`, `persist.log.tag.TAG`, `log.tag`, `persist.log.tag`; a value not starting with a level letter is passed over; S silences); only `isLoggable` changes, every line is still written (Robolectric's `ShadowLog.setLoggable` would also drop lines, so it is not used); native liblog's `__android_log_is_loggable` does not read them.
A session's log and why it ended (issue 418, docs/serve.md "When a session ends badly"): `GET /beam/sessions/ID/log?key=KEY`
on the agent is serve's `/api/sessions/ID/log` for the page that started the session (its `Origin` and its `f KEY`; `Session.writeLogAccess`
keeps both in `beam/logs/ID.access` for after the session), and before `x TEXT` a tab gets `e {"reason":"crash|exit|idle|busy|no-app|error|other",
"text","exception"}` (`Crash.endJson`, the reason passed to `Session.stop(reason, why)`); `beam-check.py` and `serve-check.py --crash-app` check them.
Shell commands (issue 397, docs/serve.md "Shell commands"): a tab's `shell ID LINE` runs an adb shell line in its
session without an adb device (`Session.shellCommand` → the instance's `tabshell`, on a control connection of its own, at
most four at once), answered `a {"id","status","out"}`: `am start`, `am broadcast`, `settings get|put` and `cat` of one file in the app's own files/cache folders (issue 408) for the app's own
package, anything else status 126; `--no-shell` turns it off; the `i` message says `"shell": "off|limited|full"`. On
`apksim beam` with the owner's `apksim beam config allow-adb on` (read again at every start and command), a start with
`"adb": true` gets the whole adb shell and an adb device on loopback (`--adb auto`, through the agent's `--beam-adb` launch marker, never saved
with a kept session) whose port the tab hears as `d {"adb": PORT}`. The page has an "adb shell" card and
`window.apksimShell(LINE)`. `scripts/tabshell-check.py URL [--token FILE] [--off]` (CI: `ci-smoke.sh`),
`scripts/shell-page-check.py URL` (the card, in Chrome), `scripts/beam-check.py APK --only adb` (the beam side, with the
`adb` client when there is one). AdbServer now closes a connection whose packet header is not adb's (the command's
complement in its last word), so a browser's request to the port is never read as a command.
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
viewer and N at once (`scripts/share-swarm.java`, a thread each, or `--swarm python`; CI: 40 in `ci-smoke.sh`); a frame's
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
`scripts/serve-check.py URL [--token FILE]` drives it as a tab would and prints first-frame time, latency, fps and
memory; `ci-smoke.sh` runs it against the image. Measured 2026-11-05 (test app): Mac first frame 0.26-0.45 s warm,
tap to frame ~25 ms, Shader tab streamed at 120 fps (4 ms encode, ~100 KB a frame), 370-620 MB resident per session;
Linux image (Rosetta) first frame 6-10 s cold, tap to frame 44-61 ms, ~700 MB a session. The page's latency figures
match the tab's clock to the server's (`t` messages), so frame times compare across machines.

### Linux encoders (`native/linux/vp9enc_linux.c`, `native/linux/h264enc_linux.c`)

- **VP9 (`native/linux/vp9enc_linux.c` → `libvp9enc.so`, default when the browser supports VP9 in `--codec auto`)**: BSD-licensed `libvpx` (`libvpx9` in the public Apache-2.0 image), opened at run time via `dlopen` + `pthread_once`. Profile 0 (4:2:0, BT.709 limited range), `VP9E_CONTENT_SCREEN`, `VP8E_SET_CPUUSED = 9`, `VP9E_SET_ROW_MT = 1`, `VP9E_SET_TILE_COLUMNS = 2` (for `w >= 512`), up to 4 threads, `VPX_KF_DISABLED` (keyframes only on `forceKey`), live `nativeSetBitrate` via `vpx_codec_enc_config_set`. Checked at image build time by `native/linux/vp9enc_check.c`. On 30 scrolling 822x1782 phone frames on arm64 (Colima): 2.52–2.65 ms p50, 15.2–17.1 KB/frame, 40.5 / 43.2 dB Y-PSNR at 4 / 12 Mbps (+13.6 to +15.6 dB over OpenH264 at 1/3 the bytes).

H.264 (`native/linux/h264enc_linux.c`) is dispatched through an internal backend vtable (`native/linux/h264enc_backend.h`), selected by `APKSIM_H264_ENCODER`
(`auto`, `x264`, `openh264`; default `auto`):
- **Opt-in `libx264`** (`native/linux/h264enc_x264.c`, compiled only with `--build-arg ENABLE_X264=1` in `docker/Dockerfile`, GPL so kept out of the public image, opened at run time with `dlopen`): High Profile (CABAC, 8x8 transform), `superfast` + `zerolatency` (`b_vfr_input = 0`, `i_scenecut_threshold = 0`, sliced multi-threading up to 4 threads), CRF 20 with VBV maxrate = `kbps`, live `x264_encoder_reconfig` for adaptive bitrate. On 30 scrolling 822x1782 phone frames on arm64 (Colima): 1.36–1.40 ms p50, 13–17 KB/frame, 35.1 / 42.3 dB Y-PSNR at 4 / 12 Mbps (vs OpenH264's 3.59 ms, 43–45 KB, 26.9 / 27.5 dB); on `h264enc_bench --selftest`: motion 0.30 ms p50, 1.01 Mbps, 43.17 dB (min 42.02) vs OpenH264's 0.36 ms, 1.56 Mbps, 40.23 dB (min 35.83).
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

Run it on frames of your own: `h264enc_bench SEQ WIDTH HEIGHT KBPS [--csv]` (a line per frame: raw BGRA file, present
time in ms, 1 for a keyframe, a tag), built against libopenh264-dev and libavcodec (any FFmpeg), for example in a
container with those packages: `gcc -O3 -I$JAVA_HOME/include -I$JAVA_HOME/include/linux -o h264enc_bench
native/linux/h264enc_bench.c -lavcodec -lavutil -ldl -lm -lpthread` (the Dockerfile links the build stage's static
FFmpeg instead). It exits 1 on a stream `FrameStream` cannot use (a keyframe asked for and not given, one not asked
for, a frame that does not decode at once), after printing its table. Settings to compare come from the environment
(`USAGE`, `RC`, `CPLX`, `MINQP`, `THREADS`/`SLICES`, `MAXBR`... in `benchTune`). The image's build runs
`h264enc_bench --selftest` (synthetic frames; scripts-docs-ci.md lists the build-stage checks).

## MCP server
`apksim mcp --apps DIR [--out DIR]` (`scripts/mcp.py`, stdlib Python, protocol 2026-07-28 and the handshake revisions): tools to launch and drive instances over `--control`; each action answers with the node changes since the last answer. Allow-listed launch options, output folder only, `--no-autofill`. docs/mcp.md; `scripts/mcp-check.py` checks it.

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
  new instance, and with its tab gone the stream and watchers are closed again as `tabLeftDetached` does (read from
  the code, not run: no check drives a detached session's restart).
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
- `FrameStream`: the screen as JPEG or H.264 frames for `apksim serve` (see "apksim serve"; H.264 is
  `video/H264Encoder`: VideoToolbox in `native/h264enc.m`, OpenH264 opened at run time in
  `native/linux/h264enc_linux.c`, `libh264enc`). On the Mac it opens a low-latency session, or an ordinary one when
  that does not open or fails its first frame: a macOS VM's paravirtualized encoder opens a low-latency session and
  then fails every frame (-12908), which used to leave the stream on JPEG there. `Control` serves each connection
  on its own thread, so one can stream while another drives.
- `TabShell`: `tabshell limited|full BASE64`, an `adb shell` line a browser tab sent (`apksim serve` and `beam`,
  issue 397; docs/serve.md "Shell commands", docs/beam.md "adb commands in a session"), run by `AdbShell.runForTab` on
  the control connection's own thread (the shell's commands wait for Host's loop) and answered `ok STATUS BASE64`.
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
