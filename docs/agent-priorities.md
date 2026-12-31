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
  [mcp-check.py](../scripts/mcp-check.py) and [mcp-state-check.py](../scripts/mcp-state-check.py).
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
  The [API 36 emulator run](../scripts/journeys/opencalculator/README.md) checked the task.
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

## P2 · Decide whether exact rollback is worth building

Only start an interpreter prototype if a real journey repeatedly loses state after P0 restore.
Restrict the first experiment to managed code with controlled clocks, no native threads and
no external writes. Repeat both branches and compare state, rendered output, time and memory
with P0. Reject unsupported cases explicitly. Keep the existing Android framework path for
general use unless the experiment also clears the same public tasks and negative controls.
