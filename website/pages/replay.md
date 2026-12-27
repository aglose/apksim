---
description: "Replay a recorded Android app session deterministically, bisect a folder of APKs to find the build that broke, export a journey test or replay on a device."
title: "Replay recorded Android sessions and bisect builds"
---

<div class="page-hero" markdown>

# Replay, bisect &amp; journeys

<p class="sim-lead">Turn any <code>.apkrec</code> flight recording into a deterministic reproduction, an automated build bisect, a reusable UI journey test, or a verification run on a physical Android device.</p>

<div class="sim-pills">
<span class="sim-pill">Deterministic checkpoint restore</span>
<span class="sim-pill">Offline HAR playback</span>
<span class="sim-pill">Automated git-bisect for APKs</span>
<span class="sim-pill">Zero-code journey tests</span>
</div>

</div>

## Four workflows from one recording

<div class="sim-cards sim-cards--2" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Reproduce</div>
**Replay in apksim (`apksim replay`)**

Restores the checkpoint's activity stack, app data, device config, and wall clock, replays inputs at recorded offsets against the recorded HAR, and reports the first frame that diverges.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Pinpoint regressions</div>
**Bisect builds (`bisect-rec.py`)**

Binary-searches an ordered folder of APKs (`O(log N)` replays) to find the exact first build that diverges or crashes, producing a self-contained HTML report with side-by-side frames.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Turn bugs into tests</div>
**Record-to-journey (`--journey`)**

Converts taps into element-targeted steps (text, content description, or resource ID / Compose `testTag`) with automatic screen expectations, runnable across devices via `journey.py` with JUnit XML.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Cross-check hardware</div>
**Replay on a real device (`replay-adb.py`)**

Replay a recording over `adb` on a disposable test device to distinguish app bugs from simulator differences. The backup covers app data only.
</div>
</div>

## Commands

=== "Replay a bundle"

    ```bash
    # Replay in a window with recorded network answers
    apksim replay session.apkrec

    # Headless check (for CI or scripts)
    apksim replay --headless session.apkrec; echo $?

    # Replay against a newer build (same signing key)
    apksim replay --apk app-new.apk session.apkrec

    # Keep the app open after replay so you can inspect or continue interactively
    apksim replay --control auto session.apkrec
    ```

=== "Bisect a regression"

    ```bash
    # Binary-search a folder of APKs sorted oldest to newest
    scripts/bisect-rec.py session.apkrec builds/

    # Run inside the Linux Docker image
    scripts/bisect-rec.py session.apkrec --builds builds.txt --image ghcr.io/aglose/apksim:latest
    ```

=== "Convert to a journey test"

    ```bash
    # 1. Generate journey.json with node-based targets and expected texts
    apksim replay --journey --headless --out out session.apkrec

    # 2. Run on any build or device form factor and emit JUnit XML
    scripts/journey.py out/journey.json --apk app-new.apk --xml results.xml -- --device tablet
    ```

=== "Replay a sign-in"

    ```bash
    # Once, before recording: keep typed passwords apart from the recordings, sealed
    apksim rec secrets on          # off | list | forget ID|all

    # Types the kept password, on this machine
    apksim replay session.apkrec

    # Another account's: s1=VALUE lines, named as the bundle's manifest names them
    apksim replay --secrets test.properties session.apkrec
    ```

=== "Replay on a physical device"

    ```bash
    # Preview the plan first
    scripts/replay-adb.py session.apkrec -s SERIAL --dry-run

    # Run only on a disposable test device
    scripts/replay-adb.py session.apkrec -s SERIAL --yes
    ```

    Use `--dry-run` if the device has anything you need to keep. A live replay can overwrite shared files under
    `/sdcard` and change or delete Settings values. Neither is backed up or restored afterward. By default the
    script saves the app's own data before replacing it. Without a data archive, it skips that backup and
    replacement, but it can still change settings and send input. The network is live.

Recognized password input is omitted from `input.jsonl` and matched values are redacted from recorded request bodies and URLs, so by default a replay types `x` for each character. Checkpoints still capture raw saved instance state (`checkpoint/state.bin`, which can hold a password field's text) and app data (`checkpoint/data.zip`), alongside screen frames, logs, and response bodies, so treat signed-in recordings as private ([privacy limits](https://github.com/aglose/apksim/blob/main/docs/flight-recorder.md#privacy)). With `apksim rec secrets on` kept passwords are stored outside the bundle, encrypted for a key in your login Keychain that apps cannot read, and only a replay on your machine types them. Apps run outside `apksim beam` share one sandbox, so use a test account where you can ([details](https://github.com/aglose/apksim/blob/main/docs/replay.md#passwords-in-a-recording)).

## Options &amp; exit codes

Pass replay options before the bundle path, and any standard `apksim` launch flags (`--headless`, `--control auto`, `--device`, `--network-trust`) after them:

| Option | What it does |
|---|---|
| `--apk FILE` | Replay on another APK signed by the same certificate |
| `--live-network` | Hit the real network instead of answering from the bundle's HAR |
| `--out DIR` | Write `report.json`, recorded/replayed frames, and diff images into `DIR` |
| `--compare all\|end\|none` | Compare frames before every gesture (`all`, default), only at the end (`end`), or never (`none`) |
| `--until-ms N` | Replay through N milliseconds after the checkpoint. Add `--control auto` to take over there. |
| `--threshold N` | Max differing pixels (or fraction `< 1`) before marking a point diverged |
| `--secrets store\|off\|FILE` | Type the kept passwords (the default when the recording answers), `x` instead of them, or another account's |
| `--journey` | Also write `journey.json` with element-targeted steps and assertions |

| Exit code | Meaning |
|---|---|
| `0` | Every comparison point matched |
| `3` | Screen diverged (see `report.json` and `points/NN-diff.png`) |
| `10` | App crashed during replay |
| `2` | Cannot replay (missing checkpoint, different signer, or missing activity) |

<p class="spec-note">For full details on divergence thresholds, fling handling, and journey step syntax, see <a href="https://github.com/aglose/apksim/blob/main/docs/replay.md">docs/replay.md on GitHub</a>.</p>
