# apksim mcp: driving instances from an AI agent

`apksim mcp` is a [Model Context Protocol](https://modelcontextprotocol.io) server over stdio. An agent launches an
APK, taps, types and swipes, and reads the screen as a short list of nodes; every action answers with what changed
since the last answer, not the whole tree. It is `scripts/mcp.py` (Python standard library only, shipped with
releases), started by the launcher's `mcp` subcommand. It drives each instance through its `--control` channel, the
way `scripts/drive.py` does. A JVM implementation beside `serve/` would add nothing: the server speaks JSON over a pipe
and a local socket, needs no apksim classes, and a script ships and changes without a rebuild.

## Starting it

```
apksim mcp --apps DIR [--apps DIR]... [--out DIR] [--max 2] [--window]
```

- `--apps`: folders APKs may be launched from (required; `launch` refuses any other path).
- `--out` holds recordings and screenshots kept with `save`. It defaults to `<state>/mcp-out`.
  The server stages each screenshot in a private folder under the state folder and removes it after reading.
  When the state path contains spaces, as it does on an installed Mac, it uses the system temporary
  folder instead. The control command for screenshots requires a path without spaces.
- `--max`: instances at once (2). `--window` lets `launch` with `window: true` join the Mac menu bar canvas (headless otherwise). Choose the instance from the stack icon to watch it. Set `APKSIM_WINDOW=nofocus` on the server for standalone windows that appear immediately without taking focus.

Client configuration (Claude Code `.mcp.json`; Claude Desktop and others take the same `command`/`args`):

```json
{"mcpServers": {"apksim": {"command": "apksim", "args": ["mcp", "--apps", "/path/to/apks", "--out", "/path/to/out"]}}}
```

## Protocol

Revision **2026-07-28** (read from the published specification): stateless, every request carries
`_meta."io.modelcontextprotocol/protocolVersion"`, `server/discover`, results carry `resultType`, `tools/list` carries
`ttlMs` and `cacheScope`; a request for another version gets `UnsupportedProtocolVersionError` (-32022) naming the
supported ones. The handshake revisions 2025-11-25 and 2025-06-18 work too (`initialize`, `ping`), told apart by the
first request. Only tools are offered.

## Tools

| Tool | What it does |
|---|---|
| `launch` | Option values cannot start with `--`. Start an Android APK or iOS bundle (`.ipa`, `.app`, `.app.zip` on macOS from a source checkout) (`apk`, `options`, `window`, `fresh` (default `true`, or `false` with `--ios-udid`), `record`). Answers with the first screen. |
| `instances`, `quit` | List, stop. `instance` is optional while only one runs. |
| `state` | Read the activity, settle result, UI revision and up to 30 visible nodes in one call. Optional `bounds`, `screenshot` and recent events with `since`. Not with `--engine art`. |
| `tap` | By `ref` (`e3`), `text` (exact, else substring), a unique `selector`, or `x`,`y`. Multiple text matches return their refs. Use `count` or `sequence` for several taps with one screen diff. |
| `type`, `key`, `swipe`, `back`, `open_url` | `type` may tap a `ref`/`tap_text`/`selector` first. `swipe` by `direction` or coordinates (sent as `drag`: it scrolls the distance, no fling). |
| `steps` | Run up to 50 actions on one instance in order. Return the trace through the first failure. |
| `device` | `appearance`, `locale`, `fontscale`, `rotate`, `network`, `permission`, plus `timezone`, `animscale`, `bluetooth`, `biometrics`, `device`, `lock`, `unlock`, `home`, `resume`, `recreate`, `process-death`. Values are matched against a pattern per setting. |
| `nodes` | The screen, filtered by `text`; `bounds` adds coordinates. With `selector`: its matches, a line each: ref (or `@l,t,r,b` for a node `nodes` folds away), label, `#tag`, role, actions. |
| `inspect` | The UI hierarchy for layout questions, views and Compose layout nodes together (docs/ui-inspection.md). `action` `tree` (default): an outline, a line a node (`id`, composable or class, `#resource-id` or test tag, text, bounds, state, `(File.kt:line)` or the layout XML, recompositions), at most `max_lines` (150), narrowed by `under` (an id), `depth`, `text`; `node`: everything about one `id` as JSON; `at`: the node at `x`,`y` and its path; `names` `on`/`off`: composables' names and call sites (on composes the screen again); `recompositions` `on`/`off`/`reset`. |
| `screenshot` | An image, long side 640 px unless `max_size` says otherwise (0: full size). Only when called. |
| `logcat`, `activity` | Tail of the app's log (`filter`, `lines`), top activity. |
| `events` | Recent events, optionally after `since` (a sequence number). |
| `cursor` | Show scripted touches in a Mac window. Set `value` to `on` or `off`, or omit for status. |
| `claim` | Reserve writes for this MCP instance. Choose `action` from `acquire` (default), `status`, `release` or `force`. |
| `checkpoint` | Save the instance's activity stack and app data. Returns an ID such as `c1`. |
| `checkpoints` | List saved IDs, source instances and APK names in this server session. |
| `restore` | Pass `checkpoint` to launch an independent headless branch. Returns the new instance and its nodes. |
| `drop_checkpoint` | Forget a saved ID. Running instances keep their own state. |
| `record` | `start`/`stop`/`status` of the flight recorder; `save` writes a `.apkrec` into `--out` (`docs/flight-recorder.md`; the replay lane plays it). |

### Branch from the same screen

On the default engine, use `checkpoint` once you reach a screen worth revisiting. The server can
restore the same checkpoint several times, even after you quit the original instance.
For example, with a running `a1` and the default two-instance limit, send these tool calls in order.
Use the IDs in the replies.

```json
{"tool":"checkpoint","arguments":{"instance":"a1"}}
{"tool":"restore","arguments":{"checkpoint":"c1"}}
{"tool":"state","arguments":{"instance":"a2"}}
{"tool":"quit","arguments":{"instance":"a2"}}
{"tool":"restore","arguments":{"checkpoint":"c1"}}
{"tool":"drop_checkpoint","arguments":{"checkpoint":"c1"}}
```

The two restores each start at `c1` in their own data slot. You can drive `a1` and the new branch
independently. Use the branch's own node refs. Each restore needs a free place under `--max` and
the same APK at its original path under `--apps`. The server checks its SHA-256 against the launch-time hash. A failed restore
leaves the source running and the checkpoint available to retry.

`checkpoint` uses the [flight recorder](flight-recorder.md#checkpoints) without changing which
channels are on. **The app sees a stop and resume.** SQLite, files, settings, the recorded device
configuration and activity saved state carry over to the extent that Android and
[replay](replay.md) can restore them. An app may discard unsaved edits or refresh content on resume.

If an app sets the same text again during the synchronous resume callbacks, the default
engine keeps the selection in the focused activity `EditText` when the new buffer
starts at offset zero. This applies to the source and to a branch where Android restored
the field and selection. Later updates posted by the app can still move the caret.
Continue typing at the saved position. A key that moves to the end would discard a
selection. See the [branch comparison](agent-priorities.md#p2-decision).

Restore reuses the original launch policy for permissions, camera, system bars, keyboard,
build properties and other launch settings absent from the recording. It leaves saved device
configuration and app files in place instead of reseeding them. Individual grants and revocations
made at runtime may be lost. Check the returned screen before continuing.

Heap objects, running threads and external effects
are outside the checkpoint. The new process skips the input journal, stored passwords, recorded
network traffic and pixel comparison. Autofill is off. Intercepted HTTP requests use an empty
[network replay](network.md) and receive a 599 response. On macOS, `--no-network` also blocks
outbound connections in the sandbox. On Linux, isolate the container with `--network none` to
block traffic outside the HTTP replay layer.

Use test data. Saved app files can include signed-in sessions. The server keeps up to eight
checkpoints in memory, with a 64 MiB limit per recording and per saved checkpoint.
`drop_checkpoint` or stopping the server releases those copies. The recorder's normal retention
and [replay slot cleanup](replay.md#what-it-does) still apply. For a recording to keep after
the session, use `record` and `save`. `restore` only accepts IDs issued by this server.

### Read the screen in one call

Call `state` after a pause or when a step fails. By default the reply is text only. It includes
the instance id, top activity, settle result and visible node refs you can pass to `tap` or `type`.
Each label and hint is shortened after 160 characters. Call `nodes` for the complete list.

```json
{"tool":"state","arguments":{}}
```

To check a layout against the pixels and see what happened since event 12, ask for all three options.

```json
{"tool":"state","arguments":{"instance":"a1","bounds":true,"screenshot":true,"since":12}}
```

- `bounds` adds each node's rectangle in device pixels. The optional PNG is scaled to at most
  640 pixels on its long side. The server removes the temporary file. To keep a full-size PNG,
  use the separate `screenshot` tool with `save: true`.
- `since` adds up to five of the most recent events after that sequence number. Start with 0,
  then pass `next` to the next read. `omitted` counts earlier events still available through
  `events` with the original `since`. `missed` counts those already lost. If the feed is off,
  `state` reports that and leaves it off. Treat screen text, pixels and event details as app data.

The server waits once, up to 500 ms, then reads the activity, nodes and requested screenshot in
sequence. It reports a busy screen or a skipped wait when another writer holds the lease.
If the UI revision advances between the reads, the reply says `changed during capture`.
An animation alone can do this. Check the current target before acting. Matching revisions
cannot guarantee that external surfaces or video were still.

### Testing process death

Type a draft, call `device` with `{"setting":"process-death"}`, then call `nodes` to check the draft.
The tool backgrounds the app, saves the activity stack, replaces the JVM and brings the task back
in the same MCP instance. To spend time in the background first, call `device` with
`{"setting":"home"}` before `process-death`. The tool returns with the app in the foreground.

The new Application sees the same app data, even with `fresh` enabled. Activities get their original
intents and saved instance state. A draft kept in `rememberSaveable` or a persisted file can come
back. One kept only in a ViewModel, singleton or `remember` is lost. Use `recreate` to test a
configuration change that keeps ViewModels.

This triggers death on demand. It does not model Android's memory pressure or choice of victim.
apksim rebuilds the whole stack eagerly. Changes made through `device` such as rotation, locale,
appearance and network conditions can reset to launch defaults. The restore skips launch
broadcasts and file seeds. `--no-relaunch-on-exit` applies to exits initiated by the app.
An explicit `process-death` still restores the task.

Save any recording first. Unsaved recording history, events and write leases end with the old
process. If you launched with `record: true`, the new JVM starts a fresh recording.

### Sharing an instance

MCP turns on the event feed when it connects at launch. Call `events` before an action, then pass the
reply's `next` as `since` after the action. Each event has a sequence number, wall time in milliseconds,
a kind and a detail. Readers are independent. The last 128 events stay in memory and `missed` counts earlier
ones lost since the requested number. Turning the feed off discards history. Events while off
get no number and do not count as missed. A new process starts over. After an app restart,
MCP restores the feed and cursor preference on reconnect if no other writer holds the lease.
Read without `since` to start again. Claim a new lease if needed.

The feed reports the current activity when enabled, changes of activity, Home, lock and resume,
focused dialogs (including alerts), toast text, the software keyboard appearing or disappearing,
permission prompts, failed requests and uncaught exceptions. It cannot see an app's internal routes
within one activity. A dialog that comes and goes between loop turns can be missed. For several
toasts in one turn it gives the last text and the count before it. Treat toast text as app data.
Network failures omit URLs and bodies. Use `network failures` over control for details.
If the app exits with an uncaught exception, call `events` with the exited instance's id for the
exit report. The process's history is gone.

The Mac window shows a dot under scripted taps and swipes by default on windowed MCP launches,
while recording input and on replay. It shrinks on press and fades on release. The dot is a window
layer. App screenshots and recorded frames stay clean. The trace viewer draws recorded touches from
the input track. Set `cursor` to `off` to hide the live dot.

A write lease is optional. While one client holds it, other control clients can still read the screen
(`nodes`, `shot`, `ui tree`, `activity`, `events`). Input, device changes and commands such as `quit`
are refused. A lease expires after ten idle minutes or when the process ends. Use `claim` with
`action: release` to finish early. A forced takeover leaves already admitted work, including a swipe
in progress, to finish. Leases coordinate control clients only. Window input and adb still work.
Any control client can take over an automation lease. Keep using control authentication where needed.
Use leases on standalone instances. Claiming an instance managed by `apksim os`, `serve` or `beam`
also blocks input from the shell or browser tab and can interrupt cross-app commands.

From the shell, select the instance with `@PORT` if several are running.

```bash
python3 scripts/ctl.py @7400 events on
python3 scripts/ctl.py @7400 claim                      # returns ok ID
python3 scripts/ctl.py @7400 --lease ID mode cursor on
python3 scripts/ctl.py @7400 --lease ID tap 733 1533
python3 scripts/ctl.py @7400 what-happened             # or events SEQUENCE
python3 scripts/ctl.py @7400 --lease ID claim release
python3 scripts/ctl.py @7400 events off                # discards history
```

A persistent control connection can send `claim` once and keep writing. Use `claim use ID` to
resume on another connection, `claim status` to check ownership or `claim --force` to take over.

### Take control from an agent

In the default engine’s Mac window with `--control`, open **Device** to see who holds control.
Choose **Take Control** to pause control clients while you use the app. Wait for **Control: This Mac**
before typing. Choose **Return to Shared Control** when finished. A displaced agent with a write
lease must claim again. The remote user in a browser session can take control from automation
too. Neither an agent’s forced claim nor a browser takeover can displace a Mac hold.

Taking or returning human control cancels queued script input, including the rest of a string
being typed, and interrupts an active drag. Keys already delivered to the app stay delivered.
External adb clients can keep sending commands. The handoff clears the shared queue, including
pending adb input and commands waiting for input to finish. A running shell script can submit
more input later. Work sent to another process cannot be recalled.

A browser uses `claim human` on a persistent control socket. It receives `ok` after the handoff
and can send `claim release` or disconnect to give control back. `claim source` reports `free`,
`owned`, `busy` or `mac` without renewing the lease. These are control protocol commands.
The MCP `claim` tool remains an automation client.

### Disambiguating repeated actions after screen changes

When several rows share an accessibility label (such as the three `Rename` icons on ComposeApp's Trips screen),
a broad selector is refused without changing the app:

```json
{"tool": "tap", "arguments": {"selector": "desc=Rename"}}
```

```text
error: 3 nodes match desc=Rename:
  e4 "Rename" #rename-0 View [click]
  e8 "Rename" #rename-1 View [click]
  e12 "Rename" #rename-2 View [click]
```

After navigating away and back (or rotating), do not reuse earlier `eN` refs or fixed coordinates. Re-query the
current screen with `nodes` and target the row by its unique tag:

```json
{"tool": "nodes", "arguments": {"selector": "desc=Rename"}}
{"tool": "tap", "arguments": {"selector": "desc=Rename resId=rename-1"}}
```

The second call renames only the second row while leaving the others unchanged.

### Several taps with one wait

For a double tap or a stepper, pass `count` (1–10, default 1). The server finds the target once and taps
the same point each time. For controls that fade away, pass a `sequence` of 1–50 targets instead.
Each target is a `ref`, a `text`, or a pair of integer coordinates. The server looks up a `ref` or `text` just
before tapping it, once the previous tap has been handled and drawn (it waits 500 ms at most), so the first tap
can reveal or move the next button. Coordinates are tapped without that wait.

```json
{"tool":"tap","arguments":{"selector":"resId=fab","count":2}}
{"tool":"tap","arguments":{"sequence":[{"x":400,"y":600},{"text":"Pause"}],"delay_ms":200}}
```

`delay_ms` (0–1000, default 100) applies only between taps. Android takes two taps for a double tap when the
second starts 40 to 300 ms after the first ends, so keep the default for one. The server waits for idle or
`until` once, then returns the overall change and any `read` matches. Use `steps` when each tap needs its own wait.
All taps share one `--call-timeout`. A malformed list sends no taps. If a target disappears or time
runs out partway through, check the confirmed tap count and the current screen before retrying.

### Typing multiple lines

On the test app's Trips tab, enter two lines in the note field with one call.

```json
{"tool":"type","arguments":{"tap_text":"Trip note","text":"Train  09:30\nCafé at noon"}}
```

`type` preserves spaces and presses Enter for each `\n`, including blank lines. Use this in a multiline field.
In a single-line field Enter can submit the form or move focus before the next line. Tabs, carriage returns
and other ASCII control characters below space are refused before tapping. The call waits once after typing.

With the default runtime, an already focused editor keeps its cursor and selection. To replace its
contents, use `clear`. Omit the target to use the focused editor. Use empty text to clear it without typing.

```json
{"tool":"type","arguments":{"selector":"field=true","clear":true,"text":"Updated note"}}
```

On the default runtime, reads, waits and clearing require more than four pixels of width and height
inside the display and every scrolling ancestor. A field reference expires when its UI id or hint changes,
even if the value stays the same.

The call fails before typing if the target is not editable, focus landed on a different editor,
or the editor refused the accessibility set-text action. If another window has keyboard focus, the
editor underneath stays unchanged. Replacement waits for earlier queued input, even
when an earlier `until` was already true. If clearing or typing moves focus, the tool stops before sending
another character or Enter and reports an error. The clear and any text already typed remain in effect.
Check the field before retrying. The optional ART engine and iOS runners omit `clear` (on iOS, `clear: true` is refused before tapping).

### Waiting for a change

On `tap`, `type`, `key`, `swipe` and `back`, give `until` a selector to wait for a matching visible node
even while other parts of the screen animate. Append `absent` to wait for it to disappear or
`present` to make the default explicit. Use `text=...` in the selector for a specific value.
With `until`, `timeout_ms` defaults to 5000 (0–60000). An optional `read` selector adds matching visible nodes
from the first 50 visible matches after the wait. It also works with the default idle wait.

For example, call `steps` with these arguments to open Trips and read its rename controls.

```json
{"steps":[
  {"action":"tap","text":"Trips","until":"text=Italian vacation"},
  {"action":"tap","text":"Italian vacation","until":"desc=Rename","read":"desc=Rename"}
]}
```

Each step reports its wait time and result. The whole list shares one `--call-timeout`.
If a wait fails, the action already ran. The error includes the trace so far and a screen
excerpt when the instance still answers. Check the screen before retrying.

### What an answer looks like

```
tap 734,1486 ok | MainActivity
~ e1 "FAB clicks: 0" -> "FAB clicks: 1"
```

By default the server waits for `settle`, reads the screen, and lists `+` added, `-` removed and `~` changed
nodes against the last answer. A reference (`e1`) stays with a node of the same kind and id while it is on screen
(the same text, or the same place with other text). The answer lists changed, then added, then removed nodes. After 30 changes it points to `nodes` for the full list. A node line is
`ref "label" click|field`.

On the default runtime, bounds and tap centres stay inside the display and enclosing scroll areas.
Strips at most four pixels wide or high are omitted. A row with a single label and decorative
children gets one ref. Short captions belonging to a clickable list row can share that row's line.
You can still tap the row by the exact text of any caption.
A nested switch, checkbox or editor keeps its own ref, even if it repeats
the row's label. An unlabelled control can show its resource name or test tag as `#name`.

Before acting on a ref, MCP checks the live screen again. A tap follows a matching label that moved
and reports the old and new coordinates. If a label changed between calls, identical rows moved,
or another clickable control appeared over the target, MCP refuses the input. The error can name
the new control or show up to three new labels. Call `nodes` for fresh refs. For lists that can
reorder, prefer a unique test tag. Identical rows can swap places without changing the screen dump.

### Selectors

`selector` is the instance's `ui find` (docs/internals/control-commands.md): `KEY=VALUE` words, all of which a node
must meet. MCP automatically adds `visible=true` to match only visible nodes. Omit `visible` from your selectors.
Keys: `text` (the whole text, any case), `textContains`, `desc` (content description), `resId` or
`testTag` (a View's resource id, whole or after `:id/`, or a Compose test tag, with testTagsAsResourceId on or off),
`role` (`Button`, `TextView`, `Tab`...: the role description, else the class name), `clickable`, `enabled`, `field`
(`true`/`false`). `desc=Rename resId=rename-1` is the second of three icons labelled "Rename". A `tap` or `type`
whose selector matches several nodes taps none: the error lists each match, so a narrower selector or a ref follows.

## Safety

- The Android sandbox stays on: Android instances are ordinary launches. `launch` options come from an allow-list (the options of
  `serve`'s catalogue less some it lacks, plus `--appearance`, `--locale`, `--font-scale`, `--permissions`; the
  per-option list is `scripts/launch-options.tsv`); `--jvm`,
  `--adb`, `--control-bind`, file options and the rest are refused. No raw control commands pass through (`shot FILE`,
  `record`, `rec save FILE` write paths); every tool builds its own command from validated values. iOS launches through
  `ipasim/ipasim` (source checkout on macOS) do not run inside Android's `sandbox-exec` profile — see
  [Driving iOS apps](#driving-ios-apps) below before pointing `--apps` at iOS bundles.
- Files: the APK is read from `--apps`. Saved screenshots and recordings go under `--out` with
  names checked against `[A-Za-z0-9._-]`. A checkpoint uses temporary recording storage. Restore
  passes a private temporary copy to replay and removes it and its report after launch.
- No credentials: instances start with `--no-autofill`, so `Autofill` never runs or reads its file, and the server
  has no tool for passwords. Sign-ins are the owner's. The instructions sent to the agent say so.
- Typed text is not logged: the server prints no tool arguments, and `type` answers with a character count. (The app
  may show the text in a field, which the next answer then reports.)
- Launches use `--data-slots mcp` with `--fresh` by default. Restores use isolated replay slots.

## Bounds and what is refused

- Sandbox: every Android instance is an ordinary launch, so the launcher's `sandbox-exec` profile applies; the server has no way
  to pass `--no-sandbox`, `--jvm`, `--adb` or `--control-bind`. iOS bundles (source checkout only, via `ipasim/ipasim`)
  are not wrapped in `sandbox-exec`, and UIKitForMac strips the app's App Sandbox entitlement so it runs with the
  current user's files and network; only allow trusted development builds in `--apps`. The only host path a call names is the APK or iOS bundle (a file or `.app` under
  `--apps` after symlinks are resolved). Screenshot and recording names are made by the server (a recording's optional
  name is checked against `[A-Za-z0-9._-]`) and written through descriptors opened at start. `--camera` takes `off` or
  `fake` only (no image path), `--sdcard-file` and `--data-file` only inline contents, and `open_url` refuses `file:`, `content:` and
  `intent:` links.
- Time: a tool call answers within `--call-timeout` seconds (60, or `--launch-timeout` for `launch` and `restore`, 150), as an `isError`
  result that says what to try. Each wait on an instance is cut to what is left of that bound; a control connection that
  times out is dropped, so a late answer cannot be read as the next command's, and the next call opens a new one. A
  launch that fails or times out stops its process. `scripts/mcp-check.py` runs the server against a stand-in launcher
  whose instance never answers, and one that answers everything but taps.

## Check

`python3 scripts/mcp-state-check.py` checks state reads with a stand-in screen, including a change
during capture, a busy writer, bounded output, screenshot cleanup and the next tap by ref.

`scripts/mcp-check.py` (Mac; `APKSIM_STANDBY=0` while others share the machine) speaks both protocol eras to the server
and runs the journey: tap the FAB and read the count from the change, rename a trip, dark appearance, screenshot, save a
recording and check it is a zip, plus the refusals. The branch check restores the same checkpoint
twice, checks saved and transient state and keeps the two branches independent after the source exits.
The Linux image ships the server from 0.103.0 on.

Measured on the test app (2026-11-10, Mac, headless):

| | bytes | ~tokens |
|---|---|---|
| `tools/list` (15 tools) | 6,048 | ~1,500 once per session |
| `launch` answer (Home) | 287 | ~70 |
| `tap` on the FAB | 70 | ~18 |
| rename a trip (tap a row) | 74 | ~19 |
| `nodes` of the Trips tab, with bounds | 395 | ~100 |
| `screenshot` at 640 px (PNG, scaled in memory) | 20,992 base64 | an image |

A typical action answer is 18% of the Trips screen's full dump, and the gap grows with the screen: the dump scales with
what is on screen, the answer with what changed.

### Measure a change to the server

Run `APKSIM_STANDBY=0 python3 scripts/mcp-check.py --bench --apk APP.apk` with the ComposeApp debug APK.
Use the same APK and host for both runs. This mode runs a separate journey. Each step prints two tab-separated
rows, one for the action and one for a full `nodes` read of the resulting screen. It checks the screen before
moving on, including that a swipe showed new items and the About dialog opened.

The columns give the screen, tool, node lines delivered (including removals, excluding changes past the
answer limit), UTF-8 bytes of the whole text reply, control commands and wall time in milliseconds.
Timing covers the server's tool handler and its waits, excluding JSON-RPC and stdio. Shader animates
continuously, so its calls can spend most of their time waiting for `settle`.

One run on Linux x86_64 with the 0.107.0 image and test APK, using the server at 1911ef81.
The counter tap by coordinate returned one change in 70 bytes and took five commands. Reading
the whole screen returned 49 rows in 902 bytes and took three commands. After the swipe the
reply stopped at 30 changes (619 bytes), while the full list had 68 rows (1,202 bytes).
Opening About returned six changes in 297 bytes. With only three rows in the dialog, a full
read was smaller at 203 bytes. Compare both kinds of reply when changing the server.

On macOS with the same debug APK before and after tree pruning (baseline `9ea1631bc`), a full
Home read went from 49 rows and 902 bytes to 32 rows and 851 bytes. After scrolling, the list
went from 68 rows and 1,202 bytes to 40 rows and 1,057 bytes. The dialog stayed at three rows
and 203 bytes. Grouping captions saves more lines than bytes. The first 30 rows of Home now
include more of the screen, so the launch reply grew from 593 to 839 bytes.

Each full read took two control commands instead of three. A coordinate tap went from five
to three, a text tap from six to four, and focusing and typing the note from eight to six.
An already focused editor also saves a tap and a settle.

## Driving iOS apps

From a source checkout on macOS (packaged releases do not ship `ipasim/`), `launch` also accepts `.ipa`, `.app`
directory bundles, and `.app.zip` archives inside `--apps` and runs them through `ipasim/ipasim` with an isolated
`APKSIM_HOME` under `<state>/mcp-ios` (so MCP's `--fresh` does not clear manual `ipasim/work/state` data).
**No sandbox on iOS:** iOS launches do not run inside Android's `sandbox-exec` profile — UIKitForMac strips the
app's App Sandbox entitlement (`codesign.m`) and runs with the current user's files and network, and CoreSimulator
uses Apple's Simulator runtime with network access. Only place trusted development builds in `--apps`.

Supported launch options for iOS targets are `--ios-backend` (`auto`, `coresim`, `uikitmac`), `--ios-profile`
(`diet`, `full`), `--ios-keep`, `--ios-device`, `--ios-udid`, `--appearance`, `--locale`, `--timezone`, `--location`,
`--max-fps`, `--permissions`, and `--biometrics`. When `--ios-udid` is set, `fresh` defaults to `false` so existing
simulator app data is preserved unless `fresh: true` is requested explicitly. iOS instances use flat `nodes` output
with selector filtering (`resId`/`testTag`, `text`, `textContains`, `desc`, `role`, `clickable`, `field`, `enabled`),
`biometrics` and iOS presets on `device`, and plain `type` input. Android-only tools and options (`inspect`,
`record`, `checkpoint`, `until`, and `type` with `clear: true`) return a tool error on iOS before acting.

## Using the optional interpreter

Run `./apksim mcp --engine art --apps DIR` on macOS or Linux for a directory of trusted
APKs. The owner selects the engine when starting the server. The guest runs offline and
clients cannot load host plugins or native code. Discover supported calls with `tools/list`.
These include launching an app, interacting with nodes, typing, taking screenshots,
changing display settings, inspecting a tree, point or node, and branching with `checkpoint`,
`checkpoints`, `restore` and `drop_checkpoint`. ART checkpoints store a versioned
`checkpoint/art-state.bin` (activity intents, `onSaveInstanceState` Bundles, device settings,
files, SharedPreferences and SQLite databases) and restore each branch offline into isolated
storage without a heap snapshot; unsupported cases (empty stack, background/locked, active touch,
multi-process, NativeActivity, unmarshallable Parcel values, active SQLite transactions, or
changed APKs) are refused explicitly. Cursor, claims, events, `state`, `record`, Compose names
and recomposition counts remain unavailable. See [ART](art.md) for the isolation limits before
using this mode.
