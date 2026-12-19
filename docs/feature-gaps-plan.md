# Plan: prioritized feature, conformance, and DX gaps (2026-12-14)

Not started: this is a prioritized backlog of high-value gaps to work on alongside [gaps-plan.md](gaps-plan.md)
(which covers launch speed, memory, HWUI on the GPU, Flutter, failing apps, WebView, and engine-level CI/agent items).
Nothing here changes the core architecture (HotSpot, the DEX translator, real AOSP framework code, Robolectric
shadows), and every item obeys the same speed and memory discipline: zero cost when off, and no regression against
`startup-gate` or idle footprint.

## Priority summary

| Priority | Item | Effort | Depends on | Why it ranks here |
|---|---|---|---|---|
| **P0** | 1. Visual & frame-by-frame conformance against the emulator | 1–2 weeks | — | Objective rendering/motion oracle before and during Track B (HWUI on GPU) |
| **P0** | 2. Agent ergonomics: `what-happened`, visible cursor, write leases | 1 week | — | High multiplier for `apksim mcp` and shared human+agent sessions; low risk |
| **P1** | 3. Rendering & streaming telemetry: fallback counters, shader prewarm, `serve` playout buffer | 1 week | — (prewarm pairs with Track B) | Directly attacks remaining 120 Hz stragglers and remote-stream cadence |
| **P1** | 4. "Go live from here" on recordings in `apksim serve` / trace viewer | 1–2 weeks | — | Connects `apksim replay` and `apksim serve` (both already built) into one flagship workflow |
| **P1** | 5. Pre-flight APK compatibility scanner (`apksim compat APK`) | 3–5 days | — | Tells users and agents what will work or fail before launch; complements E3 |
| **P2** | 6. Native Maestro YAML flow runner | 1–2 weeks | — | Opens `apksim`'s CI speed to teams with Maestro suites instead of Espresso/UiAutomator |
| **P3** | 7. Declarative framed store screenshot pipeline | 2–3 days | — | Small polish layer over `scripts/snapshot.py` and `docs/skins.md` |

---

## P0: Build first

### 1. Visual and frame-by-frame conformance against the emulator
Today, [conformance.md](conformance.md) compares behavioral AndroidX `androidTest` pass/fail against an API 36
emulator, and `scripts/snapshot.py` compares `apksim` builds against earlier `apksim` builds. Neither checks whether
`apksim`'s rendered pixels, text metrics, or animation curves actually match an Android device—a gap that becomes
critical as HWUI moves to a GPU pipeline (Track B in [gaps-plan.md](gaps-plan.md)).

- **Paired visual checkpoints:** Run a fixed set of test-app screens in light and dark mode on both `apksim` and the
  API 36 emulator (`scripts/both.py`'s setup) at matching size/density. Grade each checkpoint with two metrics so
  opaque bugs cannot hide behind fewer differing pixels:
  - percentage of pixels exceeding a per-channel threshold (≤1% budget; 0-px tolerance on text regions, 1-px AA
    tolerance on graphics), and
  - mean per-channel error across the region.
- **Paired semantic + lifetime checks:** Alongside pixels, compare accessibility tree geometry/labels and verify
  repeated screen open/close cycles do not leak views, bitmaps, or listeners (catching run-loop idle/cleanup bugs
  that identical screenshots miss).
- **Frame-by-frame motion checks:** For a small set of transitions (sheet, dialog, fling, tab switch), step `apksim`
  at matched presentation timestamps against frame-locked emulator captures and grade each frame.
- **Discipline:** Budgets can only tighten; any temporary staged bar carries a written reason; results record the
  commit they were measured at.
- **Check:** Local script (needs the emulator, not in CI) writing a diff report, plus a unit check in `ci-smoke.sh`
  for the comparator and budget enforcement. Zero runtime overhead in normal launches.

### 2. Agent ergonomics: `what-happened`, visible cursor, and write leases
`apksim mcp` ([mcp.md](mcp.md)) already gives agents compact diff-based node answers (`~ e1`), auto-settle, and
`inspect`. Three additions close the remaining friction when agents work alongside humans or other agents:

- **Semantic event feed (`what-happened` / `events`):** A small ring buffer of high-level events—toasts, dialogs and
  alerts, IME show/hide, activity/screen transitions, permission prompts, failed network requests, and uncaught
  exceptions—exposed over `--control` and `apksim mcp`. Agents get immediate cause-and-effect after an action without
  parsing raw `logcat` or diffing the entire node tree.
- **Visible agent cursor and touch indicator:** Optional overlay (`--agent-cursor` or `mode cursor on`, default on
  for MCP windowed runs and recordings) that draws where scripted taps/swipes land and depresses on touch. Makes
  debugging "why did that tap miss?" immediate in live windows and `.apkrec` replays.
- **Per-instance write leases (`claim`):** On `--control` / `ctl.py`, allow concurrent read commands (`nodes`, `shot`,
  `inspect`, `activity`, `what-happened`) while gating mutating commands (`tap`, `type`, `swipe`, `device`) behind an
  expiring client lease (e.g., 10 min idle timeout, `--force` to take over). Prevents two agents or an agent and a
  human from stepping on each other on a shared instance.
- **Budget & check:** Zero cost when off; `mcp-check.py` and a control-channel test verify lease enforcement,
  `what-happened` entries, and cursor toggle without changing app behavior (`observer-gate.py`).

---

## P1: High leverage

### 3. Rendering and streaming telemetry: fallback counters, shader prewarm, and `serve` playout buffer
Directly targets the remaining 9–12 ms frame stragglers noted in [open-work.md](internals/open-work.md) and smoother
browser streaming in [serve.md](serve.md):

- **Fast-path rejection counters by reason:** Count every per-frame fallback from Metal/GPU paths back to CPU (e.g.,
  AGSL `uniform shader` non-image inputs, `View.setRenderEffect`, chained/blur effects, uncached bitmaps) and surface
  them in `frames` / `shaders` / `stats`. Ensures a GPU fast path or cache that silently stops engaging is caught
  immediately instead of hidden in averages.
- **Metal pipeline precompilation from recorded flows:** Record the exact Metal/AGSL pipeline descriptors hit during
  training or real app flows and precompile them during standby/boot rather than on first draw, eliminating first-visit
  shader stalls without bloating boot with synthetic pipelines. Pairs directly with Track B in
  [gaps-plan.md](gaps-plan.md).
- **Adaptive playout buffer in `apksim serve`:** Network jitter causes bursty frame delivery in browser tabs. During
  active motion, buffer incoming frames by `min_RTT + p95_jitter` (capped at 50 ms) to present at steady cadence; when
  idle, bypass the buffer so tap feedback pays zero extra latency.
- **Check:** Interleaved A/B frame-cadence measurements on the test app's Shader tab and a simulated-jitter `serve`
  check; fallback counters verified in `selftest`.

### 4. "Go live from here" on recordings in `apksim serve` and the trace viewer
`apksim` already has both halves of this workflow separately: `apksim replay` ([replay.md](replay.md)) restores a
`.apkrec` checkpoint, replays recorded input and HAR network responses, and leaves the app live; `apksim serve`
([serve.md](serve.md)) streams live sessions in a browser; and [trace-viewer.md](trace-viewer.md) scrubs `.apkrec`
bundles statically.

- **Connect them:** When viewing a `.apkrec` hosted by `apksim serve` (for example from a PR preview or bug report),
  provide a **"Take control / Go live from here"** action at any scrubbed timestamp.
- **How it works:** `serve` boots an instance in the background from the bundle's nearest checkpoint, replays inputs
  and recorded HAR responses headlessly up to the chosen timestamp, and swaps the live interactive stream into the
  viewer's tab—switching to live or recorded network as configured.
- **Safety & limits:** Gated behind `--allow-rec` / existing `serve` token and `--max` session limits; respects
  redacted fields in recordings.
- **Check:** End-to-end `serve` test scrubbing a `.apkrec` to mid-journey, taking control, and sending a live tap that
  mutates state from that exact point.

### 5. Pre-flight APK compatibility scanner (`apksim compat APK`)
Track E3 in [gaps-plan.md](gaps-plan.md) adds a runtime service report after running an app. Users and coding agents
also benefit from a fast, zero-launch static check that predicts what will work or fail before starting the app.

- **What it inspects:** Without booting the JVM runtime, scan the APK's `AndroidManifest.xml`, DEX class/method
  references, and `lib/` `.so` files (reusing `apksim inspect`, `scripts/so-imports.py`, and `scripts/stub-census.tsv`)
  to report:
  - ABI match and 16 KB page-alignment status for native libraries, plus any missing bionic/EGL/GLES/OpenSL imports;
  - references to unsupported or partial surfaces (Play Services, WebView, Cronet, Ktor CIO, bundled SQLite,
    biometrics/camera/BLE stand-ins, split-APK hints);
  - a concise JSON and terminal summary distinguishing **supported**, **stand-in / partial**, and **likely blocker**
    items, with actionable flags (e.g., `--move-shared-data`, `--permissions grant`).
- **Check:** Runs in <1 s on a large APK; tested in `ci-smoke.sh` against the test app and `loader-fixture` /
  `bitmap-fixture`.

---

## P2: Ecosystem reach

### 6. Native Maestro YAML flow runner
`apksim` is fast for AndroidX instrumented tests (`--instrument`) and recorded journeys, and supports Maestro
indirectly over `--adb`, which pays adb round-trip and UiAutomator overhead on every step. Many mobile teams author
E2E flows in Maestro YAML instead of Espresso/UiAutomator.

- **Direct driver:** Add a lightweight runner (e.g. `scripts/maestro.py` / `apksim maestro FLOW.yaml APK`) that parses
  common Maestro YAML verbs (`launchApp`, `tapOn`, `inputText`, `assertVisible`, `assertNotVisible`, `scroll`,
  `swipe`, `back`, `extendedWaitUntil`, `runFlow`, `--env` interpolation) and executes them directly over `--control`
  using `nodes` + `settle`.
- **Outputs:** JUnit XML, per-step failure bundles (screenshot + node tree + `what-happened`), and optional `.apkrec`
  recording on failure.
- **Scope:** Clearly report unsupported Maestro verbs up front (`--list-compat`) rather than failing silently mid-run.
- **Check:** Run a small `.maestro` suite against the test app in `ci-smoke.sh`.

---

## P3: Nice to have

### 7. Declarative framed store screenshot pipeline
`scripts/snapshot.py` already captures screens across a device, locale, appearance, and font-scale matrix, and
[skins.md](skins.md) already renders device frames. Adding a small declarative YAML/JSON spec to capture named
screens, apply a device skin, and composite captioned Play Store marketing frames (headless, deterministic, CI-ready)
turns existing primitives into an automated store-asset pipeline with minimal new code.

---

## Suggested order

1. **Now, in parallel:** Item 1 (visual/motion conformance harness) and Item 2 (`what-happened`, visible cursor, write
   leases), plus Item 5 (`apksim compat`, small and self-contained).
2. **Next (alongside Track B in `gaps-plan.md`):** Item 3 (fallback counters first, then shader prewarm with GPU
   HWUI, and `serve` playout buffer) and Item 4 ("Go live from here" in `serve`).
3. **After core gaps settle:** Item 6 (native Maestro runner) and Item 7 (framed store screenshots).
