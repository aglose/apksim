---
description: "apksim mcp is an MCP server that lets AI coding agents launch an Android APK, tap and type by element ref or text, read screen diffs and take screenshots."
title: "MCP server for Android apps"
---

<div class="page-hero" markdown>

# apksim mcp: drive Android apps from AI agents

<p class="sim-lead">Expose a Model Context Protocol (MCP) server over stdio so AI coding agents can launch APKs, interact with UI elements by ref or text, inspect compact screen diffs, take screenshots, and save flight recordings.</p>

<div class="sim-pills">
<span class="sim-pill">~18 tokens per action</span>
<span class="sim-pill">Ref-based UI diffs</span>
<span class="sim-pill">Sandboxed &amp; allow-listed</span>
<span class="sim-pill">Zero extra dependencies</span>
</div>

</div>

## Setup

Add `apksim mcp` to your agent's MCP configuration (e.g. Claude Code `.mcp.json` or Claude Desktop):

```json
{
  "mcpServers": {
    "apksim": {
      "command": "apksim",
      "args": ["mcp", "--apps", "/path/to/apks", "--out", "/path/to/out"]
    }
  }
}
```

### CLI flags

```bash
apksim mcp --apps DIR [--apps DIR]... [--out DIR] [--max 2] [--window]
```

| Flag | Default | What it does |
|---|---|---|
| `--apps DIR` | *(required)* | Folder(s) the agent is allowed to launch APKs from (repeatable) |
| `--out DIR` | `<state>/mcp-out` | Folder where saved screenshots and `.apkrec` recordings are written |
| `--max N` | `2` | Maximum concurrent running instances |
| `--window` | off (headless) | Allow a launch with `window: true` to join the [Mac menu bar canvas](simulator-window.md#canvas). Choose it there to watch. Set `APKSIM_WINDOW=nofocus` on the server to show standalone windows immediately without taking focus. |

## Tools

| Tool | What it does |
|---|---|
| `launch` | Launch an APK from `--apps` (`apk`, `options`, `window`, `fresh`, `record`) and return the first screen |
| `instances`, `quit` | List running instances or stop one (`instance` is optional when only one runs) |
| `state` | Read the activity, settle result, UI revision and visible node refs in one call. Optionally include bounds, a screenshot and recent events. Not available with `--engine art` |
| `tap` | Tap by element `ref` (`e3`), by `text` (exact or substring), by `selector` (`resId=fab`, `desc=Rename role=Button`: test tag, resource id, text, role, state), or by `x, y` coordinates |
| `type`, `key`, `swipe`, `back`, `open_url` | Enter text (optionally tapping a target first), send keys, scroll by direction or coordinates, navigate back, or open deep links |
| `device` | Switch `appearance`, `locale`, `fontscale`, `rotate`, `network`, `permission`, `timezone`, `animscale`, `bluetooth`, `device`, `lock`/`unlock`, `home`/`resume`, or `recreate` |
| `steps` | Run up to 50 input actions in one call and see the trace through the first failure |
| `nodes` | Read the current accessibility tree, optionally filtered by `text` or a `selector` (each match with its tag, role and actions), or with `bounds` |
| `inspect` | Read the [UI hierarchy](ui-inspection.md) for layout questions: an outline of views and Compose layout nodes (`tree`, narrowed by `under`, `depth`, `text`), one node's details (`node`), the node at a point (`at`), composables' names and file:line (`names`), recomposition counts (`recompositions`) |
| `screenshot` | Capture a PNG (default 640 px long side; `0` for full resolution) on demand |
| `logcat`, `activity` | Read recent app logs (with optional `filter`/`lines`) or the foreground activity |
| `events` | Read recent activity, screen, dialog, toast, keyboard, permission, network failure and exception events. Pass `next` as `since` on the next read |
| `cursor` | Show scripted touches in the Mac window (`value` of `on` or `off`, omit for status). On by default for windowed MCP launches |
| `claim` | Reserve writes for ten idle minutes while others keep reading. Use `action` of `acquire` (default), `status`, `release` or `force` to take over |
| `record` | Control the [flight recorder](flight-recorder.md) (`start`, `stop`, `status`, `save` to `--out`) |
| `checkpoint`, `checkpoints` | Save activity state and app data or list saved IDs in this session (default engine only) |
| `restore`, `drop_checkpoint` | Start an independent headless branch or discard a saved ID (default engine only) |

### Try a second path

Call `checkpoint` on the running instance. If the reply says `checkpoint c1 from a1`, call
`restore` with `{"checkpoint":"c1"}` to open a new instance. Use its new ID and node refs.
The original keeps running. You can restore the same ID again after freeing an instance slot.
Use `drop_checkpoint` with the same argument when finished.

Capture stops and resumes the activity. Restore reconstructs Android saved state and files in
a new process. Unsaved memory and individual permission grants may be lost. HTTP replay has
no recorded responses. Keep test data private. The server holds up to eight checkpoints,
each at most 64 MiB, until dropped or the session ends.

### Read the screen in one call

After a failed step, call `state` with `{}` to see the top activity and up to 30 visible nodes.
You can pass the returned refs to `tap` or `type`. Call `nodes` for the complete list or for
labels longer than 160 characters.

To see where the controls are and what happened since event 12, pass these arguments to `state`.

```json
{"instance":"a1","bounds":true,"screenshot":true,"since":12}
```

Bounds use device pixels. The optional PNG is at most 640 pixels on its long side. The server
discards the temporary file. With `since`, the reply includes the last five events after that
number. Use `next` for the following read or call `events` with the original `since` to see earlier entries.
Screen text, images and events can contain private app data.

The server waits up to 500 ms for the screen to settle, then reads the activity, nodes and
requested pixels in sequence. If the reply says `changed during capture`, check your target
again before tapping. An animation can advance the UI revision between reads.

### Compact diff responses

For `tap`, `type`, `key`, `swipe` and `back`, use `until` to wait for a selector (for example, `text=Loading absent`) and `read` to include the nodes matching another selector. All actions in `steps` share one call timeout.

By default, `apksim mcp` waits for `settle`, compares the accessibility tree, and returns **only what changed** (`+` added, `-` removed, `~` changed) rather than dumping the entire hierarchy:

```text
tap 734,1486 ok | MainActivity
~ e1 "FAB clicks: 0" -> "FAB clicks: 1"
```

Element refs (`e1`, `e2`, ...) stay stable while an element remains on screen, and clickable containers holding a single label are collapsed into one concise line — cutting token usage by 80%+ compared to full UI dumps.

## Safety &amp; sandboxing

<div class="beam-security" markdown>
<div class="beam-sec-col" markdown>
<div class="sim-card-label">Strict isolation</div>

- **Allow-listed options only:** `--no-sandbox`, `--jvm`, `--adb`, `--control-bind`, and arbitrary host file options are refused.
- **Scoped paths:** APKs load only from `--apps`, and saved artifacts write only into `--out` with sanitized filenames.
- **Isolated data slots:** launches use `--data-slots mcp` with `--fresh` by default. Each restore gets its own replay slot.
</div>
<div class="beam-sec-col" markdown>
<div class="sim-card-label">Credential protection</div>

- **No autofill or passwords:** launches force `--no-autofill` and offer no password-retrieval tools.
- **Private typing:** `type` never echoes typed arguments into server logs and replies only with a character count.
- **Bounded calls:** tool calls enforce `--call-timeout` (60 s) and `--launch-timeout` (150 s) so hung apps never stall an agent.
</div>
</div>
