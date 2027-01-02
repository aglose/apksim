# iOS runner wire protocol, CLI contract and archive classification

This reference covers the transport shared by the iOS runners. The contributor preview uses
`./ipasim` on macOS and the container entry point on Linux. References to server and browser
clients describe the wire format. This checkout does not connect the runners to Android's server.

---

## 1. Process startup, discovery and stderr announcements

### Stderr lines
Runners write structured lifecycle lines to **stderr** (flushed immediately after each line):

- **Control port (required for `--control auto` / `--control 0`, recommended for all `--control` launches):**
  ```
  [apksim] control port <PORT>
  ```
  `Session.readLog` matches `\[apksim\] control port (\d+)` and blocks startup until this line appears. Emit it as soon as the control `ServerSocket` / listening socket is bound and accepting connections, before waiting on slow app startup.
- **Data slot (optional, for `Session` slot tracking):**
  ```
  [apksim] data slot <PATH> pid <PID>
  ```
- **Exit reason (recommended on normal or error exit):**
  ```
  [apksim] exit <CODE>: <REASON>
  ```

### Instance discovery (`scripts/ctl.py`)
When `APKSIM_STATE` (or `--state DIR`) is provided, the runner creates `<STATE>/tmp/<PID>/` (mode `0700`) and writes:

- `<STATE>/tmp/<PID>/control.port` — decimal port number `<PORT>\n`
- `<STATE>/tmp/<PID>/launch.info` — `key=value` lines:
  ```
  apk=<resolved bundle path>
  device=<device name>
  owner=<owner label>
  platform=ios
  backend=<coresim|uikitmac|linux|mock>
  bundleId=<CFBundleIdentifier>
  ```
Remove `<STATE>/tmp/<PID>/` on clean exit.

---

## 2. Control TCP channel (`--control`)

- **Transport:** IPv4 loopback (`127.0.0.1` by default, or `--control-bind ADDR`), TCP with `TCP_NODELAY` enabled.
- **Concurrency:** Accept multiple simultaneous connections (one thread/dispatch queue per connection) so binary `stream` subscribers run concurrently with command connections (`Session` opens at least two connections: one pipelined command socket and one `stream` socket).
- **HTTP/CSRF guard & authentication (`Control.admit`):**
  1. Inspect the first line of every new connection.
  2. If it matches an HTTP request line (`^\s*\S+\s+\S+\s+HTTP/\d.*`), close the connection immediately without sending any bytes.
  3. If `--control-token-file FILE` was configured (token = file contents stripped; minimum 16 bytes, no whitespace; without such a file, also with an empty path, the server does not start):
     - The first line MUST be `auth <TOKEN>` (constant-time byte comparison).
     - On match: reply `ok\n` and proceed to the command loop.
     - On mismatch: reply `error: this control channel wants \`auth TOKEN\` first (--control-token-file)\n` and close.
  4. Without a token file: if the first line is `auth` or starts with `auth `, reply `ok\n` and continue; otherwise dispatch the first line directly as a command.
- **Line framing:**
  - UTF-8, `\n`-terminated (strip optional `\r`).
  - Commands are whitespace-delimited tokens (except payload commands like `type TEXT`, `tap-text TEXT`, `clipboard set TEXT`, `quit WHY...` which take the remainder of the line).
  - A path is the remainder of its line too (`shot`, `viewtree`, `export-data`, `import-data`, `pick`, `camera image`,
    `network ca`), as the state folder of an installed release has a space in it (`~/Library/Application Support/apksim`).
  - **Every command produces exactly one `\n`-terminated reply line**, in strict FIFO order on pipelined connections. Any internal `\r`/`\n` in a reply MUST be collapsed to `; ` (`Control.oneLine`).
  - Errors reply `error: <reason>` and keep the connection open.
  - A command line holds at most 256 KB (`APKSIM_MAX_LINE_LEN`). A longer one is dropped up to its newline and answered
    `error: command line longer than 262144 bytes`; as a connection's first line it closes the connection without a reply.
  - Unknown commands reply `unknown command: <verb>`.

---

## 3. Binary `stream` protocol (exact `FrameStream.java` contract)

Sending a `stream` command switches that TCP connection permanently from line-oriented commands into a binary frame stream until EOF or error.

### 3.1 Request line & handshake
Request syntax:
```
stream [QUALITY] [CODEC [KBPS] [still]] [bars]
```

Exact token parsing order (matching `Control.java` lines 80–88):
1. If `args.length > 1` and the last token is `bars`: set `bars = true` and pop the last token. (On iOS, simulator/UIKit status bars are already rendered in the framebuffer; accept `bars` without error.)
2. If remaining `args.length > 4` and the last token is `still`: set `still = true` and pop the last token. (`still` applies to video codecs only.)
3. Remaining tokens:
   - `args[1]` (optional): JPEG `QUALITY` (`10..100`, default `80`).
   - `args[2]` (optional): `CODEC` — comma-separated preference list (e.g. `h264`, `vp9,h264`, `jpeg`). Pick the first codec supported by this runner; fall back to `jpeg`. (macOS iOS runners support `h264` via VideoToolbox and `jpeg`; Linux mock runner supports `jpeg` and optional synthetic `h264`.)
   - `args[3]` (optional): `KBPS` — initial target video bitrate in kbps (`100..100000`, default `4000`).

Handshake reply (single ASCII `\n`-terminated line, flushed before any binary bytes):
- If `CODEC` was omitted: `ok stream\n` (stream sends JPEG).
- If `CODEC` was supplied: `ok stream <chosen>\n` where `<chosen>` is `h264`, `vp9`, or `jpeg`.
- On fatal setup error: `error: <reason>\n` and close.

`Session.readFrames` waits for this `\n`-terminated reply before switching the socket to binary reads and before sending control lines (`viewport`, `key`, `pace`, `bitrate`) on the stream socket.

Upon subscribing, immediately trigger a frame capture/encode so a new subscriber on a static screen receives a first frame (video: keyframe) promptly.

### 3.2 Binary frame packet layout (server → client, big-endian)
Every frame packet consists of a 4-byte length prefix followed by a 20-byte header and variable payload. All integers are **signed big-endian** (network byte order):

| Wire offset | Payload offset (`frame[]`) | Size | Type | Field |
|---:|---:|---:|---|---|
| 0 | — | 4 | `int32` BE | `length` = `20 + payload.length` (valid range: `20 .. 67108864` / 64 MiB) |
| 4 | 0 | 4 | `int32` BE | `headerW` = encoded frame width, or `encodedW \| (deviceW << 16)` when viewport-scaled |
| 8 | 4 | 4 | `int32` BE | `headerH` = encoded frame height, or `encodedH \| (deviceH << 16)` when viewport-scaled |
| 12 | 8 | 8 | `int64` BE | `presentMicros` = Unix epoch timestamp in microseconds (`sec * 1_000_000 + usec`) |
| 20 | 16 | 4 | `int32` BE | `encodeMicros` = encode duration in microseconds |
| 24 | 20 | `length - 20` | bytes | `payload` (codec-specific, see below) |

### 3.3 Payload formats & frame flags
- **`jpeg`:** Raw JPEG bytes start directly at `frame[20..]` (no flag byte).
- **`h264`:**
  - `frame[20]` = 1-byte flag:
    - `1` — **Keyframe (IDR):** followed by an Annex B H.264 access unit (`00 00 00 01` start-code delimited SPS, PPS, and IDR slice NALUs; no B-frames / no reordering; Constrained Baseline or High profile, level <= 5.1).
    - `0` — **Delta frame (P-frame):** followed by an Annex B H.264 access unit.
    - `2` — **Lossless settled still (PNG):** ONLY sent when the subscriber requested `still`. Followed by an opaque RGB PNG (`\x89PNG\r\n\x1a\n...`) at the video encoder's even dimensions (`encodedW & ~1`, `encodedH & ~1`) with the same `headerW`/`headerH` as the preceding video frame. Emitted once motion stops and refinements complete (~240 ms after last visual change), and suppressed if a newer frame arrived or the subscriber waits for a keyframe. It is never queued with video: one still per subscriber waits until the queued frames have been sent, and a newer video frame, an overflow or the end of the connection voids it. The kept still and the one waiting to be encoded are freed when the last subscriber that asked for stills goes, unless another has come since.
- **`vp9`:** Same 1-byte flag at `frame[20]` (`1` keyframe, `0` interframe, `2` PNG still if requested) followed by raw VP9 frame or PNG bytes.

### 3.4 Viewport downscaling (`headerW` / `headerH` packing)
- When a subscriber sends `viewport W H` (`0 0` resets to full resolution), compute whole factor:
  ```
  k = min(16, floor(1.05 / min(viewW / deviceW, viewH / deviceH)))
  ```
- If `k >= 2` and `deviceW / k >= 2` and `deviceH / k >= 2`:
  - `encodedW = (deviceW / k) & ~1`, `encodedH = (deviceH / k) & ~1`
  - `headerW = encodedW | (deviceW << 16)`
  - `headerH = encodedH | (deviceH << 16)`
- Otherwise (`k < 2`, or any subscriber has no viewport): encode at full size and leave the upper 16 bits `0`.
- Input coordinates (`tap`, `touch`, `swipe`, `drag`, `pinch`) ALWAYS remain in full `deviceW x deviceH` device pixels regardless of viewport scaling.

### 3.5 Client → server lines on an active `stream` connection
ASCII `\n`-terminated lines read concurrently by the server's stream reader thread:
- `key` *(video only)* — force next encoded frame to be a keyframe (even if pixels are unchanged).
- `pace MS` *(video only)* — encode at most one new frame per `MS` milliseconds (`0..1000`; `0` disables pacing).
- `bitrate KBPS` *(video only)* — dynamically update target bitrate (`100..100000`; `0` resets to initial `KBPS`) in place without forcing a keyframe when supported.
- `viewport W H` *(all codecs)* — set viewer size in device pixels (`0..16384`; `0 0` = full size) and emit a frame at the new size (keyframe for video).
- Socket EOF closes the subscription and tears down the encoder once no video subscribers remain.

### 3.6 Duplicate suppression & refinements
- Identical consecutive frames are not re-encoded or re-sent unless a new subscriber needs its first frame, `key` was requested, or `redraw` was received.
- For `h264`, after motion stops, re-encode the settled frame up to 2 times (at ~120 ms intervals) to sharpen detail, then emit the flag-`2` PNG still if any subscriber requested `still`.

---

## 4. Control commands & replies for iOS runners

All coordinates are in full device pixels (`deviceW x deviceH`, origin top-left).

### Lifecycle, status & streaming helpers
| Command | Reply | Notes |
|---|---|---|
| `ping` | `pong` | Liveness check |
| `stats` | `frames=<N> heapUsedMb=<N> footprintMb=<N> cpuMs=<N> [renderMs=<MS> p50Ms=<MS> p95Ms=<MS> maxMs=<MS>] pid=<PID> data=<DIR> width=<W> height=<H> platform=ios backend=<NAME> bundleId=<ID>` | `Session.onStats` parses `pid=` and `heapUsedMb=` from space-separated `key=value` pairs; `linux` includes recent frame-time percentiles |
| `frametimes [reset]` | `count=<N> p50Ms=<MS> p95Ms=<MS> maxMs=<MS> meanMs=<MS> fps=<N>` (or `ok` on `reset`) | Rolling window (up to 256 frames) of CPU frame render durations; `linux` only (`APKSIM_FRAME_TRACE=<ms>` logs slow frames to stderr) |
| `display` | `<W>x<H> @<SCALE>x` | Current screen pixel dimensions and scale factor |
| `redraw` | `ok` | Forces immediate capture/send for active `stream` subscribers |
| `settle [MAX_MS] [QUIET_MS] [HORIZON_MS]` | `settled` or `error: not settled ...` | Waits for animations and the run loop to settle. Linux waits for graphics work for half of `MAX_MS`, up to five seconds. After that, identical frames count as quiet. If work stays queued, each probe must confirm identical pixels for five times `QUIET_MS`, with no one-shot timer due within `HORIZON_MS`. A resize or a changed pixel resets the wait. |
| `restart [URL]` | `ok` | Relaunches the iOS app (optionally opening `URL`). Connections and streams stay open and the data slot, device settings and commands already sent are kept (not `animscale` and the clipboard): the Linux runner replaces its own process and hands them over (`apksim_server_handover`), and answers once the new one has drawn. `uikitmac` cannot, as the app shares its process: it answers an error (`crawl.py` then quits it and launches it again, with `--no-network` for a sweep's offline case) |
| `counts` | `bodies=<N> measured=<N> placed=<N> turns=<N> preferences=<N> commits=<N> layouts=<N> displays=<N> texts=<N> symbols=<N> pictures=<N> catalogs=<N> blurs=<N> frames=<N>` | How often each kind of work was done since the start (`runtime/apx.h` says what each is). `linux` only |
| `profile start [MS]`, `profile stop FILE` | `ok`, `ok <N> samples` | Where the main thread is every `MS` (10) milliseconds, as folded stacks for a flame graph; a function of the app's is only `app`. `linux` only |
| `gaps` | `none`, or names joined with `; ` | What the app used and the runner does not implement. `linux` only |
| `plugins` | `none`, or for each `id=ID capability=NAME form=library\|helper api=N open=yes\|no path=PATH`, joined with `; ` | The plugins that this launch was given, and whether the app has made use of one yet. `linux` only |
| `quit [fast \| WHY...]` | `ok` | Cleanly stops app & runner; exits 0 |
| `kill [WHY...]` | `ok` | As `quit`, but the app is not told (no `applicationWillTerminate`), as when a UI test terminates it. Linux runner only |

### Input synthesis
| Command | Reply | Notes |
|---|---|---|
| `tap X Y` | `ok` | Single tap at `(X, Y)` |
| `touch down\|move\|up\|cancel X Y` | `ok` | Low-level pointer events sent by `serve`/`beam` browser tabs |
| `swipe X1 Y1 X2 Y2 [MS]` | `ok` | Default `300` ms; releases with fling velocity |
| `drag X1 Y1 X2 Y2 [MS]` | `ok` | Default `300` ms; holds briefly before lift (no fling) |
| `pinch CX CY FROM TO [MS]` | `ok` | Two-finger pinch centered at `(CX, CY)` |
| `wheel X Y AMOUNT` | `ok` | Scroll/wheel gesture at `(X, Y)` |
| `type TEXT` | `ok` | Types UTF-8 text into focused field (logged by length only) |
| `paste` | `ok` | Types the pasteboard's text into the focused field. `uikitmac` and `linux` |
| `key NAME [COUNT] [ctrl\|shift\|alt\|meta]` | `ok` | Hardware key (`ENTER`, `DEL`, `TAB`, `ESCAPE`, `SPACE`, `A`..`Z`, `0`..`9`; `DPAD_*` on `coresim` only) |
| `home` | `ok` | iOS Home button / gesture. A Mac app's window has no Home, so `uikitmac` tells the app only: `home`, `lock`, `unlock` and `resume` call the methods of the scene delegates (or the application delegate) and post the notifications, while the window stays visible and `applicationState` active |
| `lock` / `unlock` | `ok` | Lock/unlock screen. On `coresim`, `unlock`, `home` and `resume` dismiss the lock screen, and answer an error when it stays |
| `back` | `ok` | Best-effort iOS back-edge swipe (or `ok` no-op if unsupported) |
| `resume` | `ok` | Bring app back to foreground |

### Screenshots & UI hierarchy
| Command | Reply | Notes |
|---|---|---|
| `shot [--display] FILE.png` | `ok` | Captures current screen as PNG to `FILE.png` (never exposed to browser tabs) |
| `viewtree [FILE]` | `<tree>` or `ok, N lines in <PATH>` | Indented `UIWindow`/`UIView` or accessibility dump (`; `-joined inline; lines in `FILE`) |
| `nodes [tree] [all] [ids]` | `<nodes>` | Accessibility nodes (`[l,t,r,b]`, `text="..."`, `desc="..."`, `id="..."`, `role="..."`, `actions="..."`; `nodes tree` separates records with `\x1e`) |
| `activity` | `<CLASS>` or `none` | Class of the view controller on top (presented, navigation top, selected tab); `none` without a window. `crawl.py` makes its screen ids from it. `coresim` asks its injected shim: `none` once the app has ended, `unknown command: activity` when the app runs and the shim does not answer |
| `tap-text TEXT` | `tapped X,Y` or `not found: TEXT` | Finds first matching node and taps its center |

### Device, simulator & network controls
| Command | Reply | Notes |
|---|---|---|
| `appearance [dark\|light\|toggle]` | `ok` (or `dark`/`light`) | Dark/light interface style |
| `pencil tap [X Y]` / `pencil squeeze [began\|changed\|ended\|cancelled] [X Y]` | `ok` | Linux: a double tap on the pencil or a squeeze of it, with its tip over `(X, Y)` when there is one |
| `pencil prefers tap\|squeeze ACTION`, `pencil only on\|off`, `pencil hover on\|off` | `ok` | Linux: the user's settings of the pencil. ACTION: `ignore`, `eraser`, `previous`, `palette`, `ink`, `contextual`, `shortcut` |
| `band X1 Y1 X2 Y2 [shift] [command] [option] [control]` | `ok` | Linux: a pointer drags a band over a view with a `UIBandSelectionInteraction` |
| `hinge DEGREES\|off` | `ok` | Linux: the device has a hinge, open by so much (180: flat), or none, as at first. Between 1° and 179° the fold is an active reserved region of the views across the middle of the longer side |
| `dictate TEXT[\|OTHER...]`, `dictate fail` | `ok` or `error: ...` | Linux: somebody has said this, or something that was not understood, to the text with the focus |
| `suggest reply TEXT`, `suggest photos [who=A,B] [what=A] [where=A] [when=A]` | `ok` or `error: ...` | Linux: the keyboard gives the text with the focus a suggestion |
| `voiceover [on\|off]` | `ok` (or the state) | Says to the app that VoiceOver runs; nobody speaks. Apps that draw their own screen, as Flutter's, tell what is on it only then, and `nodes` and `tap-text` find it. Flutter's do so from the first `nodes`, `viewtree` or `tap-text` on, without this command: the first of them waits for it, 5 s at most. On the Linux runner for iOS only |
| `voiceover elements\|focused\|next\|previous\|focus TEXT\|activate\|action NAME\|increment\|decrement\|scroll up\|down\|left\|right\|next\|previous\|zoom in\|out\|escape\|magic-tap` | the words of the element, `end`, `none`, `ok`, `unhandled` or an error; for `elements` a JSON array | Moves a reader's cursor through the screen, or acts on the element under it. Needs `voiceover on`. On the Linux runner for iOS only |
| `voiceover drag SOURCE > PLACE` | `ok` or `not found: ...` | Drags from one place to another, by the names of their `UIAccessibilityLocationDescriptor`s, or by the words of an element that names no places. Needs `voiceover on`. On the Linux runner for iOS only |
| `xcui tree\|system` | JSON: `[type, identifier, label, value, placeholder, x, y, width, height, flags, number, [children]]`, and of a slider its place from 0 to 1 | What a UI test sees of the app, or of the system's alerts. `type` is the number of an `XCUIElementType`, the frame is in points, `flags` adds 1 for enabled, 2 for selected, 4 for a typing target or its ancestors, 8 for content behind a modal view, 16 for the keyboard responder itself, 32 for an accessibility element, 64 for clipping children to bounds and 128 for a logical keyboard element without pixels. Rows of a table that are out of sight are there too. On the Linux runner for iOS only, as all of `xcui`, which `--xcuitest` uses |
| `xcui hittable N`, `xcui hit N` | `yes` or `no`; `X Y`, `X Y covered`, `key N`, `keys`, `away` or `gone` | Of the element with that number in the last tree: whether a touch reaches it, and where, after it was scrolled to |
| `xcui key N` | `ok` or `error: ...` | Tap a software key by its number in the last tree. A change of keyboard focus invalidates that number. |
| `xcui tap X Y [TAPS] [FINGERS] [MS]`, `xcui drag X1 Y1 X2 Y2 PRESS MS HOLD`, `xcui twist X Y RADIANS MS`, `xcui type TEXT`, `xcui wheel N VALUE` | `ok` or `error: ...` | Gestures in points, and text, percent-encoded, a character at a time into what has the focus. They answer when they are over |
| `xcui state\|screen\|scale`, `xcui orientation [NAME]`, `xcui at X Y` | `foreground\|background BUNDLE-ID`, the size in points, the scale, the orientation, `ok`, `key N` or `keys` | The app, its screen, and whether the keyboard is at a point |
| `screenshot [FILE.pdf]` | `ok, ...` | Linux runner: the user takes a screenshot. The app hears of it, and a delegate of `UIScreenshotService` is asked for a PDF of everything; the log says what it gave, and it is written to FILE. For a picture of the screen use `shot` |
| `motion on\|none\|tilt ROLL PITCH YAW\|shake X Y Z\|steps N\|altitude METRES\|activity NAME` | `ok` or `error: ...` | Linux runner: what the phone's sensors tell Core Motion. Angles in degrees, forces in g. Until one is given, and after `none`, the phone has no sensors |
| `motion headphones on\|off` | `ok` | Linux runner: headphones that tell how the head is held (as `tilt` says) and what their wearer does (`activity`) are put on or taken away |
| `fontscale NUMBER` | `ok` | Linux maps a positive multiplier of 17-point Body to the nearest Dynamic Type category. Read it back with `text-size`. The shared device aliases `phone` and `tablet` select iPhone 16 and iPad. |
| `diff GOLDEN ACTUAL [MAP [DELTA]]` | `size WxH pixels=N total=N maxDelta=N changed=N` | Linux compares two PNGs up to 8192 pixels per side in RGBA. A pixel counts if any channel differs by more than DELTA (0–255, default 0). The optional PNG map shows those in red and smaller changes in amber. A size mismatch reports both sizes and no map. |
| `text-size [SIZE]` | `ok` (or the size) | The user's text size (Dynamic Type), by the names of `simctl ui DEVICE content_size`: `large` is the default, `accessibility-extra-extra-extra-large` the largest. On the Linux runner for iOS only |
| `locale LOCALE` | `ok` | e.g. `en-US`, `fr-FR`: the language and the region's formats. An app reads them when it starts: on `coresim` with `restart`, on `uikitmac` with the next launch on the same data slot |
| `timezone [ZONE]` | `ok` (or current IANA zone) | e.g. `America/New_York`. On `coresim` an app gets its zone when it starts (`TZ` in its environment): while it runs the reply is an error and `restart` applies the change |
| `clock` | `2026-01-01T09:41:00Z (real)`, `(set)` or `(frozen)`; with `.250` before the `Z` when there are milliseconds | Linux runner: the date that the app sees. Every form of the command answers so |
| `clock INSTANT`, `clock freeze [INSTANT]`, `clock run`, `clock advance DURATION`, `clock real` | as `clock`, or `error: usage: ...` | Linux runner: sets it and lets it run on, stops it, lets it go on, moves it by `90s`, `1h30m`, `2d` or `500ms` (a bare number is milliseconds), or takes the machine's again. INSTANT is ISO 8601 with `Z` or an offset, or milliseconds since 1970. What was due by then has been told of the change when the answer comes. The uptime never moves. `restart` keeps it |
| `location LAT LNG\|none` | `ok` | Simulated GPS coordinates |
| `map JSON\|none` | `ok` or `error: ...` | Linux runner: the places and routes that MapKit, and `CLGeocoder`, find: `{"places": [...], "routes": [...]}`; a part that is left out stays as it is. A place: `name`, `latitude`, `longitude`, and if wanted `category` (`cafe`, `gasStation`), `kind` (`poi`, `address`, `physical`, `territory`), `street`, `city`, `state`, `postalCode`, `country`, `countryCode`, `phone`, `url`, `timeZone`, `id`, `lookAround`. A route: `points` (`[[LAT, LNG], ...]`) or `steps` (`instructions`, `notice`, `points`), and if wanted `name`, `transport` (`automobile`, `walking`, `transit`, `cycling`), `distance` in metres, `time` in seconds, `tolls`, `highways`, `notices`; it is found when it begins and ends within 500 m of what is asked for. Until something is said, searches and directions end with an error. `--map` takes the same at launch |
| `open URL` | `ok` | Opens deep link / universal link in the running app. `uikitmac` hands it to the app's scene delegate, else to its application delegate, and answers an error when neither takes it; it never leaves it to macOS, which would open a browser or another app |
| `intent [list]`, `intent NAME [KEY=VALUE ...]`, `intent result` | names \| `started` \| how it went | Only the Linux runner, for an app with App Intents: lists the app's intents, runs one with values for its parameters (what is missing is asked for on the screen), and says `none`, `running`, `ok ...` or `failed: ...` |
| `control [list]`, `control KIND [on\|off]`, `control page [off]`, `control result` | kinds \| `started` \| `ok` \| how it went | Only the Linux runner, for an app with WidgetKit's controls in its own program: lists them, presses one, shows them all on a page |
| `permission allow\|deny\|grant NAME\|revoke NAME\|reset [NAME]` | `ok` | App privacy permissions. `uikitmac`: `location`, `camera`, `microphone`, `notifications` or `all`, any other name is an error; `coresim`: the names `simctl privacy` has; the Linux runner: also `photos`, `contacts`, `calendar`, `reminders`, `tracking`, `motion`, `speech`, `local-network`, `health`, `home`, `bluetooth`, `wallet` (to add passes without a question), and `photos-add` and `calendar-add` for the right to add only |
| `biometrics enroll\|unenroll\|match\|nomatch\|cancel` | `ok` | Face ID / Touch ID simulation. `cancel` is an error on `coresim`: a simulator has a match and a non-match only |
| `bluetooth on\|off\|unauthorized\|unsupported\|status` (`ble`), `push JSON\|KEY=VALUE\|TITLE BODY`, `pick FILE\|cancel`, `camera pattern\|image PATH\|off\|status`, `sensor accel\|gyro\|steps\|shake`, `health steps\|heart-rate\|energy\|distance\|grant\|deny` | `ok`, the status or `error: ...` | `uikitmac` only (ios.md, "service hooks"), but for `health`, `bluetooth` and `push voip`, which the Linux runner has in its own way (below) |
| `bluetooth on\|off\|resetting\|unsupported\|status` (`ble`), `bluetooth add JSON\|remove [DEVICE]\|drop DEVICE\|rssi DEVICE N\|value DEVICE UUID [HEX\|text:…]\|fail DEVICE UUID N` | `ok`, the status, the value or `error: ...` | Linux runner: the radio and the devices around it. DEVICE is a name or an id. A device: `name`, `id`, `rssi`, `connectable`, `refuses`, `connected`, `advertise`, `manufacturer`, `serviceData`, `txPower` and `services`, each with `uuid`, `primary`, `includes` and `characteristics` (`uuid`, `properties`, `value`, `error`, `descriptors`, and `replies`: what other characteristics become when this one is written, `{"HEX"\|"*": {UUID: value}}`). Values are hexadecimal or `text:…`. `drop` loses the connection, `fail` answers each access with that ATT error until N is 0 |
| `bluetooth central services\|read UUID\|write UUID HEX\|subscribe UUID\|unsubscribe UUID\|received` | what is offered, `ok`, or what the central got | Linux runner: a central at the app's `CBPeripheralManager` |
| `gamepad connect [extended\|micro\|xbox\|elite\|dualshock\|dualsense [NAME]]\|disconnect [N]\|use N\|list`, `gamepad set ELEMENT VALUE [Y]\|press ELEMENT\|motion JSON\|battery LEVEL STATE`, `gamepad keyboard connect\|disconnect\|press KEY\|down KEY\|up KEY`, `gamepad mouse connect\|disconnect\|move DX DY\|scroll X Y\|press BUTTON\|down BUTTON\|up BUTTON` | `ok`, the list or `error: ...` | Linux runner: game controllers. Elements by their names (`ButtonA`, `LeftThumbstick`) or short ones (`a`, `r2`, `dpad`); they act on the pad that `use` chose, else on the last one |
| `watch status\|pair\|unpair\|install\|uninstall\|reach\|unreach\|complication on\|off\|switch`, `watch message JSON\|ask JSON\|data TEXT\|context JSON\|userinfo JSON\|file NAME TEXT`, `watch received\|reply N JSON\|fail N` | `ok`, the status, what the watch got, or `error: ...` | Linux runner: a watch and its app. `received` empties the list; a message that waits for an answer is `message?N`, for `reply N` or `fail N` |
| `nfc on\|off\|status\|tag JSON\|read\|remove` | `ok`, the status, what is on the tag, or `error: ...` | Linux runner: the tag at the phone: `type` (`mifare`, `iso7816`, `iso15693`, `felica`), `id`, `ndef` (hexadecimal, or records with `uri`, `text` and `language`, or `format`, `type`, `id` and `payload`), `writable`, `capacity`, `blocks`, `aid`, `family`, `historicalBytes`, `systemCode`, `pmm`, and `answers` to commands: `{"HEX"\|"*": "HEX"}` |
| `call list\|answer\|end\|hold on\|off [N]\|mute on\|off [N]\|group [N]\|ungroup [N]\|phone NUMBER\|reset\|dtmf DIGITS [N]\|timeout SECONDS\|dnd on\|off\|block HANDLE\|unblock HANDLE\|directory list\|enable [ID]\|disable [ID]`, `push voip JSON` | `ok`, the list or `error: ...` | Linux runner: what a person does in the phone's call screen (N is the place in the list; `phone` lets a cellular call ring, `reset` ends the app's calls with `providerDidReset`), and a VoIP push of PushKit |
| `gamecenter status\|signin NAME\|signout\|friend add\|remove NAME\|define JSON\|score BOARD NAME SCORE [CONTEXT]\|scores BOARD\|achievements\|saves\|save NAME TEXT`, `gamecenter restrict underage\|multiplayer\|communication on\|off`, `gamecenter challenge NAME BOARD [SCORE]`, `gamecenter invite NAME`, `gamecenter match status\|join\|leave\|send\|received\|nearby\|gone ...`, `gamecenter turn list\|invite\|offer\|play\|join\|save\|quit\|decline\|end\|remind\|open\|want-quit\|exchange\|reply\|cancel-exchange ...` | `ok`, the list or `error: ...` | Linux runner: the player, the friends, what a server would define (`define`: leaderboards and achievements), and what other players do in matches |
| `media [N] state\|play\|pause\|seek SECONDS\|volume 0..1\|mute on\|mute off` | `N paused\|waiting\|playing PLACE/LENGTH rate R FILE` or `error: ...` | Linux runner: the app's `AVPlayer`s. `media` alone lists all, separated by `; `. Without a number the others act on the one that was started last. The app sees a change of rate or a seek as if it had asked for it, so `media pause` and `media seek 3.5` make a screenshot of a film repeatable |
| `audio [state]\|connect KIND\|disconnect KIND\|microphone on\|off\|interrupt [REASON]\|resume [no]\|volume 0..1\|other on\|mix\|off` | `CATEGORY MODE active\|inactive\|interrupted in PORTS out PORTS volume V [muted] [other on\|other mix]` or `error: ...` | Linux runner: the app's `AVAudioSession`. KIND: `headphones`, `headset`, `usb`, `car`, `hdmi`, `airplay`, `bluetooth`; REASON: `other` (a call; the default), `mic-muted`, `route`, `background`, `suspended`. Routes follow the category, its options and what is plugged in; the app gets the notifications of a device. An interruption stops `AVAudioPlayer`s, but not an `AVPlayer` or an `AVAudioEngine` by itself, and until `resume` only a session that mixes can be activated. `other` is another app that plays. `microphone on` gives the phone microphones to choose from: nothing can be recorded with them. `volume` is only what the app reads |
| `spotlight reindex [ID...]`, `spotlight import FILE` | `ok` or `error: ...` | Linux runner: asks the app to index its things again (the delegate of its default index, or else its index extension), and its import extension what is in a file, which is then found by its path. FILE: absolute, or from the app's container |
| `health status\|add TYPE VALUE [UNIT] [START [END]]\|workout ACTIVITY START END [KCAL [METERS]]\|ecg [BPM [CLASSIFICATION]]\|set NAME VALUE\|clear` | `ok`, the status or `error: ...` | Samples in the Health store of the Linux runner, beside the shortcuts above, e.g. `health add SleepAnalysis 3 -28800 0`: types by their documented names, dates as ISO 8601 or seconds from now. `--health` takes the same at launch |
| `health record [dstu2\|r4] JSON`, `health medication NAME [KEY=VALUE ...]`, `health dose NAME KEY=VALUE ...` | `ok` or `error: ...` | Linux runner: a clinical record (a FHIR resource), a medication and a dose of it (`frameworks/System/HealthKit/README.md`) |
| `wallet cards`, `wallet add ID`, `wallet code configure\|info [LAST]\|sign AMOUNT CURRENCY MERCHANT` | JSON, `ok` or `error: ...` | Linux runner: asks the app's extensions as Wallet does: which cards a bank's offers, for the request that adds one (no card is added, and the certificates are random bytes), and what the one for payment codes answers |
| `clipboard [set TEXT]` | `ok` or `<text>` | Reads or sets `UIPasteboard` (single-line sanitized) |
| `rotate left\|right\|portrait\|landscape` | `ok` or `error: ...` | Device orientation. `coresim` cannot rotate its simulator: only `portrait` is `ok` there |
| `device NAME\|WxH[@SCALE]` | `ok` or `error: ...` | Device size/profile, on `uikitmac`. A simulator is the device it was launched as: `coresim` answers `ok` to that one's name and to the name it was asked for (`iphone-se`), and an error to any other (`--ios-device` chooses it) |
| `size WxH` | `ok` or `error: ...` | Display size in points, on `uikitmac`; `coresim` answers an error |
| `window front\|hide\|show\|background\|minimize` | `ok` or `error: ...` | Window visibility (`beam` detach uses `window front`) |
| `maxfps N` | `ok` | Cap capture/stream rate (`1..120`) |
| `vsync PERIOD_US SHIFT_US\|off` | `ok` | Remote display pacing hint |
| `animscale N` | `ok` | Animation speed scale, `0` for (nearly) none. It is set on the app's windows of the moment: not on one opened later, nor after `restart`. On `coresim` the injected shim sets it, and the reply is an error when that does not answer |
| `logcat on\|off` | `ok` | Streams app logs (`NSLog`/unified log) to stderr |
| `network [status\|online\|offline\|proxy HOST:PORT\|proxy off]` | `ok`, the status or `error: ...` | What a runner applies itself. The conditions (`3g`, `lossy`, `latency MS`, `bandwidth KBPS`, `failures`, ...) are `StandaloneProxy`'s: `apksim serve` hands every `network` command to it when a session has one, and a runner answers an error to them. On `coresim`, `offline` and `proxy` need the hooks an app gets at launch when a network option is given; without them the reply is an error and `restart` applies the change |

### Container data handoff (server / beam / CLI only — never allowed from browser tabs)
| Command | Reply | Notes |
|---|---|---|
| `export-data PATH` | `ok <BYTES>` | Packs the app's data container (`Documents/`, `Library/` excluding transient caches, `tmp/`) into a ZIP archive at `PATH` (atomic temp-file write + rename; omits symlinks escaping container) |
| `import-data PATH` | `ok` | Validates ZIP entries against zip-slip (`..`, absolute paths, symlink escapes), and replaces the app's `Documents/`, `Library/` and `tmp/` with those in `PATH`; an archive with none of the three at its top is refused. They are copied in full first and then swapped by rename: after an `error: ...` the app has its old data. `coresim` ends the app before it and launches it after. `uikitmac` replaces the folders under the running app, which keeps what it has read and the files it has open: quit it, then launch it again on the same data slot. The Linux runner replaces them under the running app too, and what its frameworks keep in memory with them: user defaults, cookies, the keychain, permissions and notifications (`tell_stores` in `runtime/main.c`). What the app itself has read, it keeps until `restart`. `serve` sends none to a runner that started its app in the slot the data is in |

---

## 5. CLI flags, launcher dispatch and environment variables

### Recognized iOS bundle targets
Both `./ipasim [options] TARGET` and `./ipasim compat [--json] TARGET` recognize:
- `*.ipa` (ZIP containing `Payload/<Name>.app/`)
- `*.app` (directory bundle containing `Info.plist`)
- `*.app.zip` (ZIP containing `<Name>.app/` at root or one folder deep)

### Source launcher flags
| Flag | Values | Default | Purpose |
|---|---|---|---|
| `--ios-backend` | `auto\|coresim\|uikitmac` | `auto` | Backend selection: `auto` inspects Mach-O (`simulator` → `coresim`, unencrypted arm64 `device` on Apple Silicon → `uikitmac`) |
| `--ios-profile` | `diet\|full` | `diet` | CoreSimulator service profile (`diet` boots without the background services an app does not need; `full` is the untouched simulator; no-op for `uikitmac`) |
| `--ios-keep` | `LIST` | *(unset)* | Groups of services that `diet` leaves on (`photos,store`, `all`, ...; an unknown name ends the run with the list of names). No-op for `uikitmac` |
| `--ios-device` | `NAME` | *(iPhone default)* | CoreSimulator device type or window preset (e.g. `iPhone 16 Pro`, `iPad Air`). `coresim` takes the newest device type that has every word of the name (`iphone-pro`, `ipad-mini`), and warns when none has |

### The Linux runner's own option
`./ipasim` and `./ipasim compat` do not take this one; it is given to `apksim-ios-linux` itself.

| Flag | Values | Default | Purpose |
|---|---|---|---|
| `--ios-version` | `X.Y[.Z]` | *(17.0, or the app's `MinimumOSVersion` when that is newer)* | The version of iOS that the app is told, so that it takes its `if #available` ways for a newer system. The runner stays like iOS 17.0, and what the app then uses of the newer one is a gap when it is missing. Ends with 2 for something else than a version or for one older than the app's `MinimumOSVersion` |

The macOS launcher uses `APKSIM_HOME` for state, defaulting to `work/state` inside the iOS project.
The Linux executable accepts `--plugin` for trusted local plugins. See [the plugin guide](../../experimental/ios-linux-macho/PLUGINS.md).

### Internal `uikitmac` shim environment variables
Because the wrapped iOS binary parses its own `argv`, `apksim-ios-uikitmac` passes configuration to `libapksim_ios_shim.dylib` (loaded via `DYLD_INSERT_LIBRARIES`) through environment variables:
- `APKSIM_IOS_SHIM=1` (gate so the dylib constructor activates only when launched by `apksim-ios-uikitmac`)
- `APKSIM_IOS_CONTROL` (`auto` or port number), `APKSIM_IOS_CONTROL_BIND`, `APKSIM_IOS_CONTROL_TOKEN_FILE`
- `APKSIM_IOS_STATE_DIR`, `APKSIM_IOS_DATA_DIR`, `APKSIM_IOS_BUNDLE_ID`, `APKSIM_IOS_APP_PATH`
- `APKSIM_IOS_NET_PROXY` (`HOST:PORT`), `APKSIM_IOS_CA_CERT` (PEM path)
- `APKSIM_IOS_HEADLESS` (`1`/`0`), `APKSIM_IOS_WINDOW`, `APKSIM_IOS_DEVICE`, `APKSIM_IOS_APPEARANCE`, `APKSIM_IOS_LOCALE`, `APKSIM_IOS_TIMEZONE`, `APKSIM_IOS_MAX_FPS`, `APKSIM_IOS_SHOT`, `APKSIM_IOS_EXIT_AFTER_FIRST_FRAME`

---

## 6. Archive inspection & backend classification contract

Used by `scripts/ios_archive.py` and `native/ios/common/ios_archive.m`:

1. **Bundle discovery & zip-slip security:**
   - `.app`: directory containing `Info.plist`.
   - `.ipa`: ZIP containing `Payload/<Name>.app/Info.plist`.
   - `.app.zip`: ZIP containing `<Name>.app/Info.plist` at top-level or one directory deep.
   - Reject any ZIP entry with absolute path (`/` or `\`), NUL byte, `..` path component, or symlink whose target is absolute or escapes the bundle root.
2. **`Info.plist` metadata (XML and `bplist00` binary plist):**
   - `CFBundleIdentifier` (`bundleId`), `CFBundleDisplayName` / `CFBundleName` (`displayName`), `CFBundleShortVersionString` (`version`), `CFBundleVersion` (`buildVersion`), `CFBundleExecutable` (`executable`), `MinimumOSVersion` (`minOsVersion`), `DTPlatformName` (`dtPlatformName`), `UIDeviceFamily` (`deviceFamilies`).
3. **Mach-O header inspection (`<App>.app/<CFBundleExecutable>`):**
   - Supports thin 64-bit (`0xfeedfacf` / `0xcffaedfe`), thin 32-bit (`0xfeedface` / `0xcefaedfe`), universal FAT (`0xcafebabe` / `0xbebafeca`, guarding `nfat_arch <= 64` against Java class files), and FAT64 (`0xcafebabf` / `0xbfbafeca`).
   - Architectures: `arm64` (`0x0100000c`), `x86_64` (`0x01000007`), `armv7` (`0x0000000c`), `i386` (`0x00000007`).
   - Platform: `LC_BUILD_VERSION` (`0x32`: `2` = `device` / `PLATFORM_IOS`, `7` = `simulator` / `PLATFORM_IOSSIMULATOR`, `6` = `maccatalyst`, `1` = `macos`), falling back to `LC_VERSION_MIN_IPHONEOS` (`0x25`) + architecture / `DTPlatformName`.
   - FairPlay encryption: `LC_ENCRYPTION_INFO` (`0x21`) / `LC_ENCRYPTION_INFO_64` (`0x2c`): `cryptid != 0` sets `encrypted = true`.
4. **Classification (`recommendedBackend`):**
   - `encrypted == true` → `unsupported` ("FairPlay-encrypted App Store binary (`cryptid != 0`)").
   - Unencrypted with any `simulator` slice → `coresim`.
   - Unencrypted `device` with `arm64` slice → `uikitmac` (Apple Silicon macOS single-process UIKitForMac).
   - Otherwise → `unsupported` with a specific reason (e.g. 32-bit only, missing `arm64` slice, non-iOS platform).
