# Flight recorder, replay, the trace viewer and coverage

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Code notes
- `FlightRecorder`, `rec/` (`Rec`, `Ring`, `Db`): the flight recorder (`--rec CHANNELS`, `rec` command,
  docs/flight-recorder.md). Rings of the last N seconds (input at `Host.dispatch`, device commands at
  `runCommand`, logcat, net through the network tap (`Net.capture`: passive, see "Network"), SQLite through
  translator hooks to `rec.Db`, screen frames from the raster thread), checkpoints (stack intents + saved state, a
  clone of the data folder), and `rec save` to a `.apkrec` zip; a crash saves one by itself (`Crashes.terminate`).
  A zero-second save selects the newest checkpoint. The MCP server uses this after a manual checkpoint
  with no need to turn channels on. A positive window can pick an earlier checkpoint for replay.
  `FlightRecorder.EditorSelection` holds the focused activity EditText and its range in memory
  across the checkpoint callbacks. Replay captures it after Android restores the top activity's
  instance state and before resume. Both check focus in the same decor after `Host.arrange`
  (replay can still be waiting for attachment). An unchanged string in a replacement Editable
  with both offsets at zero gets its old range back. A same-buffer move, changed text, another
  focused field and password fields are excluded. No extra text goes into the recording.
  The replay path for restarting a task skips this repair. See `scripts/rollback-bench.py`
  and the `apksim://edittext` cases in `scripts/mcp-check.py`.
  A checkpoint cycles the visible activities through onStop/onStart as a quick Home and back would: the one way
  recording shows in the app, so one nobody asked for by name is taken only with the app at rest
  (`FlightRecorder.atRest`: no input for 1.5 s, fewer than 5 frames drawn, or video/camera/WebRTC pictures published, in them, no request under way as far as
  the tap knows: `Net.busy`), however long that takes (`rec` says what a due one waits for; only the first has a
  limit, 15 s, since without one nothing can be replayed), or just before the first input after the interval
  (`beforeInput`, from `FlightRecorder.input`); a second after an input, as before, it landed in the middle of
  what the input started (issue 320: a dropped screen load, a player stuck after its first picture). It ends in
  `Host.arrange`, as every stack change does. `rec-check.py` checks when they come.
  `Host.clearEditor` ends the current typing run and records only `clear-text` after ACTION_SET_TEXT
  succeeds for `clear-text`, `replace64` or the helper. Replay uses the focused editor, since ids change
  across processes. The replacement's events go through normal input recording at dispatch. The keys test
  in `replay-check.py` checks ordering behind queued text, stale ids, invalid UTF-8, the journal and replay.
  `scripts/replay-adb.py BUNDLE -s SERIAL --yes` plays a bundle on a device over adb (the checkpoint's data, /sdcard
  and Settings put back, its display set, `input.jsonl` at its recorded offsets; the network is live; issue 192).
  Only `--dry-run` works without `--yes`. Check before calling adb, even without data.zip (installation,
  force-stop, device settings and input still apply). Before replacing app data, use a fresh backup directory
  and check the pull against the device's folders and file sizes, or use `adb shell -T` for run-as tar's status
  and check both end blocks after the padded last member. apksim's own adb device exposes the slot directly
  without find, chown or restorecon. The backup excludes shared files and Settings. No automatic rollback.
  Refuse `--capture` on apksim before install or force-stop. `AdbShell.screenrecord` waits for a time
  limit or disconnect and its shell lacks PID expansion, kill, stat and rmdir. A disconnect gives no
  confirmation of a finished movie. Try each display reset, capture and logcat independently on exit.
  Publish a log only after a successful dump and local write. `replay-adb-check.py` exercises these
  failures and per-run staging with a stand-in adb.
  The device path has only been run against apksim's own adb device, not a phone or emulator. Serve and beam give the instance `--rec-crash-id RID` (and serve `--rec-crash-dir`): a crash's bundle is then written as `RID.apkrec` in the session's recordings folder (a beam instance: its out folder's `rec/`, `BeamSandbox.recDir`), `Session.claimCrashBundle` makes it one of the session's recordings once the instance has gone, and the tab's end message carries `"rec":"RID"` (issue 516; `serve-check.py --crash-app ID --crash-rec`, by hand: not in CI; the beam side not run).
- `ArtCheckpoint` (`art/src/dev/apksim/art/ArtCheckpoint.java`), `--restore-checkpoint FILE`: ART's versioned
  saved-state format (`checkpoint/art-state.bin`, magic `ARTC`, version 1, CRC32C) written alongside
  default-compatible `checkpoint/state.bin` (activity names with `-1` lengths, keeping `scripts/check-replay-art.sh`
  working) and `checkpoint/data.zip`. Manual checkpoints (`rec checkpoint now`) cycle visible activities through
  `onPause`/`onStop`/`onSaveInstanceState` and back up, flush in-memory SharedPreferences, snapshot `GuestFiles`
  (`saveLive` with `Database.withAllLiveSnapshots` WAL truncation outside `GuestFiles`'s monitor) and persistent `DeviceSettings`, and refuse unsupported
  cases explicitly (empty stack, behind home/locked, touch down, multi-process, instrumentation, NativeActivity/embedded
  activities, unmarshallable Parcel values, or active SQLite transactions). `Parcels` also serializes `Widget.Saved`
  inside `BaseSavedState`/`AbsSavedState` so EditText and other platform widget state round-trips across VMs.
  `--restore-checkpoint` (ART only; refused on the default engine and beam, cold launch with a single-file read rule
  in `scripts/art-sandbox.sh`, rejected alongside `--data-slots`, `--fresh`, `--activity`, file/setting seeds or
  `--instrument`) validates package, APK SHA-256, format version and checksum, restores device configuration and
  isolated storage before `Application.onCreate`, and rebuilds the activity stack bottom-first without non-configuration
  retained state. Checked by `ArtCheckpointTest`, `ToolingParityTest`, `mcp-state-check.py`, and `art-automation-check.py`.
- `ReplayPlan`, `Replay`: `apksim replay BUNDLE` (docs/replay.md): the checkpoint's slot, device and stack, `input.jsonl` fed to
  the Host loop at its offsets (a journal of ART's too, which has `wall` for `w` and no `type`: `scripts/check-replay-art.sh`), the HAR answering, frames compared; exit 0/3 (diverged)/10; `scripts/replay-check.py`. `report.json`'s `requests`
  (`Net.replayReport`, `Recording.report`) says what happened to each request: every HAR entry with how often it was
  asked for and how it matched (`exact`, `redacted-input`, `loose-query: NAMES`, `connect-failed`), the unmatched ones
  in order with the closest entry and what differs, and stderr's last line counts them ("N of M recorded requests
  asked again, K unmatched"). A session with a typed sign-in replays as recorded (docs/replay.md "A session with a
  sign-in"): the recorder keeps left-out characters in memory (`FlightRecorder.LeftOut`) and a save writes the
  requests that carried them with as many `x` (`Recording.scrub`, `_apksimRedactedInput`; any request with that method
  and URL also matches such an entry whatever its body). The left-out runs are never dropped for age (a request that
  carried one can be newer than the window), only past 64; a key with Ctrl or Meta ends a run and adds nothing; `Secrets` (`apksim rec secrets`, docs/replay.md "Passwords in a recording"): a run in a password field has a name
  (`"secret": "s1"` on its events, `secretDelete` on a Delete within it); a save seals the values (X25519, HKDF, AES-GCM, JDK providers by name) to
  `~/.apksim-secrets/public.key` (the launcher's `-Dapksim.rec.seal`; not with `--no-autofill`) in `STATE/secrets/ID.sealed`; `ReplayPlan.passwords` opens them outside the sandbox
  (Keychain through `security`, the key on its stdin, or `APKSIM_SECRETS_KEY_FILE`) and prints them as its first line, which the launcher puts on descriptor 9 (`--replay-secrets 9`, a pipe,
  cold launch; not a here-string, which bash 3.2 writes to the temp folder; Java's own warnings go to standard error there (`-Xlog`), as one on standard output was taken for that first line and the launch ended in an empty `unknown option`: `replay-check.py`'s replay without `--control` runs with such a line, asked for with `JAVA_TOOL_OPTIONS`; what Java printed the one time CI failed so is not known); `Replay` types the run's final text over its events, only into a password field, and `NetEngine.blanked` makes the request that is matched, logged and reported. `scripts/check-secrets.sh` (CI), `scripts/replay-check.py --secrets` (by hand); an unmatched request that differs only in query values names `--network-ignore-query NAME`, and
  `apksim replay --loose` (`--network-loose`) answers it from the closest such entry, marked in the report.
  `scripts/bisect-rec.py BUNDLE BUILD...`: the first build whose replay diverges, an HTML report (`bisect-rec-check.py`).
  `bisect-rec-check.py APP.apk [OUT | --out-parent DIR]` used to clear OUT even for a missing APK. It checks
  inputs before creating output and rejects symlinks and paths like `missing/../link` before resolving them.
  An explicit OUT must be new or empty and separate from the inputs. Otherwise each run gets a fresh `run-*`
  directory under `work/bisect-check` or DIR, so an earlier recording can be reused. `ci-smoke.sh` passes
  `--out-parent "$OUT/bisect"` so the same smoke folder works on a retry. `bisect-rec-output-check.py`
  (CI quick checks) tests refusals, staging and reruns with stand-ins for recording, Docker and the bisect.
  `apksim replay --journey` writes journey.json (taps resolved to nodes: `Journey`), run by `scripts/journey.py` (JUnit XML; `journey-start-check.py`: its start and steps' timing, against a stand-in apksim; `check-journey.sh`: `JourneyCheck`, which texts it may expect and how taps and presses become steps, on a stand-in screen).
  Handwritten `expect` entries may match `desc` via `nodes` or a visible `view` class via `ui tree`.
  `home-resume` checks `stack` before and after Home and requires the original class resumed and `stats`
  frames advancing. `compatibility-check.py` covers hidden views, offscreen descriptions, changed activities
  and a stalled frame counter. The recorder still generates text assertions only.
- `apksim replay --until-ms N` takes a prefix of the journal through `checkpoint.wall + N`, inclusive,
  the trace viewer's clock (`w`). Input runs at its original uptime offsets (`t`). Between events,
  `ReplayPlan` interpolates uptime between the closest samples, using the checkpoint and save as
  endpoints. For old bundles without a save uptime it adds the elapsed wall time after the last event.
  It checks the range and journal timestamps before unpacking. `Replay` compares once at the cutoff,
  before sending `CANCEL` at the last touch position. The usual quiet wait would let timers run past
  the chosen moment. The option belongs to the replay subcommand, outside the launcher's option table.
- `serve/TraceView`, `resources/dev/apksim/serve/trace-viewer.html`: `apksim rec view [FILE]`, the static trace viewer for
  `.apkrec` and zipped failure bundles (docs/trace-viewer.md; `scripts/trace-viewer-check.py`, `--update-csp` after editing its script).
- `ReplayPlan.hosted` shares the CLI's clock, device and cutoff calculation. It takes the catalog APK
  only after matching the package and SHA-256. It checks the checkpoint's launch device with the same
  predicate as journal commands before unpacking state. `deviceSpec` uses the actual size when it differs
  from the preset name. Extraction is limited by entry name and size. Hosted replay skips the password store, autofill,
  AVI and pixel comparisons. `liveAtCutoff` switches the network after collecting the replay report.
- `--record-profile FILE` (`dex/MethodCounts`, `ProfileRecorder`, docs/baseline-profile.md): a Baseline Profile of
  what ran. `ClassTranslator.addCount` starts each method that has code with an increment of
  `MethodCounts.counts[DexFile.countBase + method index]`, one array for all DEX files in lookup order: no field,
  table or call per class, so classes keep their members, and the names written come from the DEX file by that index.
  The start's end is a copy of the array (`mark`, at the first frame and at `Activity.reportFullyDrawn`, or
  at `profile startup`, after which reportFullyDrawn changes nothing). The slots
  hold for one set of DEX files, hence the class cache's key part (`cacheKey`, a hash of the DEX keys) and no reuse by
  content. `AppClasses.translate` notes each class the app asks for; load-ahead and the per-APK AOT cache are off
  while recording, or classes nobody asked for would count. Files are written on every way out (`Standby.halt`,
  `haltNow`, `relaunch`, a shutdown hook for `System.exit`); after the app's own restart the next process merges what
  is there. The last save gives the exit status (`exiting`: 1 for 0 if it failed); whether the files can be written is
  tried by the launcher, before anything starts, and again in `launch`, inside the sandbox. A launch that never got to
  the app writes nothing, so the files of the one before stay. Launches cold (the launcher's warm list does not have it; the
  sandbox opens the two files and FILE.apksim-tmp). Test APKs get no counters (`countBase` -1), and `--instrument` is refused.
  `scripts/baseline-profile-check.py` (CI).
- `--coverage DIR` (`dex/Coverage`, `CoverageDump`, `scripts/coverage.py`): hits per method and line of `--instrument` runs, JaCoCo XML, LCOV and HTML. `coverage-diff.py` compares the merged report with a PR (scripts-docs-ci.md, docs/coverage.md). Where the counters may not go: translator-and-caches.md.
- Perfetto tracing (`trace/PerfettoTracer`, `trace/PerfettoWriter`, `trace/ShadowSimTrace`, `trace/ShadowSimPerfettoTrace`, `NativeTrace`, `native/atrace.c`, `scripts/perfetto-check.py`): emits standard `.perfetto-trace` protobufs (`TracePacket` with `TrackDescriptor`, `TrackEvent` slices/instants/counters/flows/annotations, `PerfSample` + `InternedData` callstacks) viewable in `ui.perfetto.dev` and `trace_processor`. Captures `android.os.Trace`, API 37 `com.android.internal.dev.perfetto.sdk.PerfettoTrace` / `PerfettoTrackEventExtra`, native `ATrace_*`, `Host`/`HwRenderer` frame/vsync spans, and optional runnable-thread stack samples (`apksim-trace-sampler`, separate cap and stack interning so samples never starve slices). Triggered via `--trace FILE [--trace-samples]` (flushed in `Standby.halt`/`haltNow`/`relaunch` across quit, crash, watchdog, and `System.exit`; refused with `--instrument`), control `trace [status | start [FILE] [--samples [MS]] | stop [FILE]]` (host-owned in `Watchdog`), or `adb shell perfetto` / `atrace`. Fast-off via a single volatile boolean (`PerfettoTracer.enabled`) and native atomic (`atrace_on`) when inactive; test runs (`--instrument`) keep Robolectric's `ShadowTrace`.
