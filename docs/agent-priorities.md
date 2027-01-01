# Priorities after comparing apksim with BloodSim

Give an agent two things first. Let it try an alternative from a known screen without destroying
the original run. Give it a way to prove that it completed a real task before reporting a time.

[BloodSim at aef6c8f](https://github.com/rfaturriza/bloodsim/tree/aef6c8fbf5d1e27287d9ccfd25215580f090ab1e)
makes [rewind](https://github.com/rfaturriza/bloodsim/blob/aef6c8fbf5d1e27287d9ccfd25215580f090ab1e/packages/aosp-bridge/bridge.blood#L759-L849)
easy to reach. In the comparison, a small counter responded quickly, but different counts could
produce identical screenshots and an intentionally failing test could come back green. Those
observations concern that build and those fixtures. They explain why this plan checks outcomes,
keeps a negative control and treats pixel fidelity as a separate question. See also BloodSim's
[testing limits](https://github.com/rfaturriza/bloodsim/blob/aef6c8fbf5d1e27287d9ccfd25215580f090ab1e/docs/TESTING-LIMITATIONS.md).

## P0 · Branch a live session

**Available on the default engine.** Take a [checkpoint through MCP](mcp.md#branch-from-the-same-screen),
then restore its ID twice to explore different paths. Each branch gets a separate headless process
and data slot. A checkpoint lasts for the server session. Drop it when finished.

- Acceptance test — save a counter, change it, restore the old value and confirm the source kept
  its newer value. Quit the source and fork again. A second test renames a SQLite row, forks
  and reopens the source list to check that branch writes stayed local. Refuse a changed APK,
  a deleted ID or a launch beyond the instance limit. Run
  [mcp-check.py](../apksim/scripts/mcp-check.py) and [mcp-state-check.py](../apksim/scripts/mcp-state-check.py).
- Fidelity boundary — capture invokes lifecycle callbacks. Files and Android saved state can
  survive. Unsaved memory, running threads and outside effects cannot be rewound. A restored
  branch uses empty HTTP replay. See [replay limits](replay.md) before using an online task.
- Remaining work — ART records the activity names but lacks a compatible saved-state reader.
  Keep these tools out of ART discovery until it passes the same branch tests ([#1773](https://github.com/aglose/apksim/issues/1773)).

## P0 · Measure completed tasks

**Available on both engines.** Use the [interaction benchmark](corpus.md#time-the-same-interactions-on-both-engines)
with the same pinned apps and reviewed journeys. Run on a built checkout with both engines.

```sh
python3 scripts/interaction-bench.py --only opencalculator,markor --engine both --runs 3 --json work/interactions.json
```

A Mac arm64 verification run on 2026-12-31 produced the following results. Each row also ran
one extra copy with a deliberately wrong final assertion. Times are medians of the five step
durations summed per run, including UI waits. The host was shared. Use these as a smoke test.
They do not establish a speed ranking or a regression threshold.

| Journey and observed result | Engine | Passed | Wrong assertion caught | Median |
| --- | --- | --- | --- | --- |
| OpenCalc, 7 × 6 → 42 → 42+ | default | 3/3 | yes | 3216 ms |
| OpenCalc, 7 × 6 → 42 → 42+ | ART | 3/3 | yes | 1645 ms |
| Markor, setup guide → QuickNote → storage prompt | default | 3/3 | yes | 3088 ms |
| Markor, setup guide → QuickNote → storage prompt | ART | 3/3 | yes | 3454 ms |

- Accept a time only with matching step IDs, a complete passing series and the precise expected
  failure on the control. Keep blocked tasks and failed steps visible. Compare only like APK,
  journey and runner hashes under equivalent host conditions.
- These tests cover arithmetic and onboarding. They say nothing about editing a note, general app
  compatibility or JUnit discovery inside an instrumentation APK. Keep the normal instrumentation
  checks alongside the journey tests.
- **Still open for Android parity.** The [device comparison](device-parity.md) with `--capture` on
  the default engine showed 42 on screen both times the control asked for 43. Compare those
  screenshots with the same step on Android, including the result and key placement.
  The [API 36 emulator run](../apksim/scripts/journeys/opencalculator/README.md) checked the task.
  No matching Android screenshot pair or physical-device result is claimed here. Collect a
  corresponding Markor reference before extending that claim to onboarding.

## P1 · Make the workflow easier to adopt

1. **Human takeover.** Show who owns input in the Mac and browser controls. Test a handoff
   while a client is typing, a disconnect and an explicit return of control. No queued tap
   may land after the handoff.
2. **Faster compatibility answers.** Profile manifest, DEX and native-library checks separately
   on the pinned corpus. Publish cold and cached times. Keep the same findings on every APK.
3. **First useful screen.** On clean macOS, Linux and Windows installs, record bytes downloaded,
   prerequisites and time through the first successful action. Measure the local Windows ART
   route and the Docker route separately. Remove the largest measured obstacle first.

## P2 decision

**Keep Android saved state for general branching.** OpenCalc exposed a cursor reset that
could be fixed around the checkpoint callbacks. The small DEX experiment below models
the lost state. It cannot run either APK or restore an Android process.

### What changed at capture

Previously, after tapping **7** and **×** in OpenCalc and taking a checkpoint, the field
still said `7×`. The next digit went to the start. Both `67×` and `87×` failed at **=**.
In three trials all six restores failed. Each matched the original screen *after*
capture. The original had also lost the caret position.

The initial before and after screenshots differed in 1,176 pixels, all in two caret positions.
Waiting two seconds with the app open and then continuing produced 42 twice. Going Home
and resuming after the same interval without a checkpoint reproduced the shift twice.
A trace showed `MainActivity.onResume` setting the same text again. Android initialized
the new buffer with its caret at zero.

Capture now remembers the focused editor's selection across that cycle. Replay reads
the range Android just restored before resuming the activity. In both cases the engine
reapplies it only if the same editor still has focus, its buffer changed, the text is
identical and the new selection is collapsed at zero. A middle selection stays a middle
selection. No extra key or change to the recording format is needed. Normal Home and
resume still run the app's own behavior.

### Repeat the comparison

Use a built Mac checkout with the default engine. The runner fetches the two SHA-256
pinned APKs if needed. Use a new output directory for each invocation.

```sh
python3 scripts/rollback-bench.py --runs 3 --out work/rollback
```

The benchmark tests both paths from each checkpoint and reverses the order on alternate
rounds. Fresh launches repeat the inputs to reach the same point. OpenCalc must show the
right expression, answer and trailing plus sign in the **editor**. Each check also rejects
a wrong value, such as 43 for 42. Markor starts at **To-Do** and either advances through
**QuickNote** to the storage prompt or swipes back to **Share -> Markor**. Each step checks
the expected label and rejects the previous one.

`results.json` separates `complete` from `matched`. A failed fresh control prevents a
complete report. A diverging continuation exits nonzero. Inspect the screenshots
alongside the assertions. The PNG column counts entire sequences byte-identical to
the corresponding fresh run, including the starting screen. A pixel change alone
does not establish a task failure.

On macOS arm64, 2026-12-31, three rounds with the cursor fix gave these results.

| App and route | Task passed | Same PNG sequence | Ready | Idle footprint |
| --- | ---: | ---: | ---: | ---: |
| OpenCalc, repeat prefix | 6/6 | 6/6 | 3.81 s | 108.5 MiB |
| OpenCalc, restore | 6/6 | 6/6 | 2.76 s | 106.0 MiB |
| Markor, repeat prefix | 6/6 | 6/6 | 3.84 s | 154.5 MiB |
| Markor, restore | 6/6 | 6/6 | 2.31 s | 128.5 MiB |

For each app, the source also passed all three continuations after capture. Its
screenshots immediately before and after each checkpoint were identical.

For a fresh run, ready time includes launch, prefix actions and a label check after
each action. For a restore it covers restoring the checkpoint. Times and footprints
are medians. Footprint comes from `stats` after 3.2 seconds idle. The host was shared
and busy. These samples do not establish a speed ranking.

### How much state does the interpreter need?

The [test-only DEX experiment](../apksim/art/test/dev/apksim/art/RollbackTest.java) runs a
three-cell editor on the existing ART interpreter. Each branch owns five integers,
one per glyph plus the insertion point and a logical clock that advances once per key.
The snapshot is taken between calls. Guest code has no Android objects, running stacks
or external writes. It accepts only the array, arithmetic and forward-branch operations
used by the fixture. Calls, including thread creation, native bridges, I/O and host
clock access, are rejected before execution.

Three rounds in both orders produced 42 and 56 with the expected editor values and
9×5 test rasters. The model deliberately omits the caret from its raster. In contrast,
OpenCalc draws the caret. Resetting the model's cursor broke both continuations.
The same verifier rejected a wrong answer with correct pixels and wrong pixels with
a correct answer. The interpreter fixture also rejected unsupported instructions.
To repeat the optional allocation measurement with a JDK and a built ART jar, run

```sh
javac --release 17 -encoding UTF-8 -cp work/art.jar -d work/rollback-test art/test/dev/apksim/art/RollbackTest.java
java -Djava.awt.headless=true -cp work/art.jar:work/rollback-test dev.apksim.art.RollbackTest --measure
```

The 20-byte payload took 32 allocated bytes to save and 40 to restore on JDK 24.
Two runs gave median save/restore times of 19.3/7.9 ns and 7.6/33.9 ns across nine
batches of 32,768 copies after five warmups. These numbers exclude the VM,
instruction execution, rendering and all Android state. There is no like-for-like P0 timing or memory comparison because the
model cannot run the public tasks. Revisit a larger interpreter experiment if more
tasks lose state that callers cannot reconstruct.
Require the same public journeys and wrong-answer controls before using it for apps.
