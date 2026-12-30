# Smoke tests across APKs and devices

Use `apksim smoke` to find out which builds open on each screen size. It needs Python 3 and one or more trusted local
APKs. It starts a fresh process for every combination and writes screenshots, logs and a report. There is no spec
file to prepare and no reference image to approve. It checks the default engine. For the ART engine see
[its readiness check](art-ready.md).

```bash
apksim smoke debug/app.apk release/app.apk --out first-run
apksim smoke app.apk --devices phone,foldable,tablet --expect 'text=Trips' --layout --out navigation
```

Open `navigation/report.html`. Select **Inspect layout** on a card to see the screenshot beside its View and Compose
hierarchy. Search for the missing label or select its position to inspect overlapping nodes. The layout is a
[self-contained file](ui-inspection.md#save-an-interactive-layout). Keep the rest of the directory together for
the summary's relative links.

## Decide what a pass means

- With no expectation, a pass means the app drew a frame, produced a screenshot, had a resumed activity when
  checked and exited cleanly on request. An empty screen or a sign-in prompt can meet those conditions.
- `--expect 'testTag=checkout'` also requires a matching element on screen within five seconds. It uses the
  [selector syntax](ui-inspection.md#commands) of `wait until`. Visibility is implicit. Use one condition that
  makes sense for every build and device in the run. Multiple matches are allowed.
- Each run asks for up to 2.5 seconds of settling before checking the condition. A busy UI gets a note in
  the report and can still pass. The element and the screenshot are read in sequence. A changing screen can
  show different content by the time the image is saved.
- A failed condition still saves the screen if the app responds. A crash or timeout can leave only the log.
  After a native crash it ends with the signal, the library and the first frames. The JVM's full report goes with the
  run's app data.
  The rest of the matrix continues. For a full task like adding a note and reopening it, use a
  [journey](replay.md) or [instrumented test](ci-quickstart.md). Use [snapshot tests](snapshots.md)
  to compare exact pixels against goldens.

## Options

| Option | Behavior |
|---|---|
| `--devices LIST` | Comma-separated device names or sizes, default `phone,tablet`. Each is set before launch. |
| `-j N` | Run at most N instances together, default 2. Use 1 to keep memory use down. |
| `--timeout SEC` | Wall-clock limit per combination from launch through shutdown, default 60, range 1–180. |
| `--expect SELECTOR` | Require a visible element, for example `'textContains=Sign in'` or `'resId=title enabled=true'`. |
| `--layout` | Save an interactive HTML layout with each screenshot. A change of UI revision adds a warning. |
| `--out DIR` | Create a new directory. Existing destinations are refused. Defaults to a unique directory under `smoke/` in apksim's state folder. |
| `--no-network` | On a Mac, limit the app to loopback. For the Linux image use Docker's `--network none`. |

The runner copies each APK once into temporary storage while computing its SHA-256. Each combination gets fresh
app data, headless mode, UTC, zero animation scale and no autofill. It skips saved launch options and the default
device profile. Processes in the run share disposable caches and can use an existing framework startup cache.
The runner removes the copies and temporary state at the end. **Apps can access the network by default.**
Review the output before sharing it. Logs can include the selector, app output and paths. Layouts include offscreen
text. Use synthetic data and avoid secrets.

## CI

Run a release that includes the command. Mount a writable directory and choose an explicit output directory in it
so the report survives container exit.

```bash
docker run --rm --network none -v "$PWD:/work" ghcr.io/aglose/apksim:VERSION \
  smoke app.apk --devices phone,tablet --expect 'text=Trips' --layout --out checks
```

Exit 0 means every combination passed. Exit 1 means at least one failed, including an unrecognized device,
a rejected selector or a requested layout that could not be captured. Exit 2 means invalid arguments or a
setup or report-writing error. Read the process status and collect the directory even on failure.

`results.json` has `schemaVersion: 1`, `total`, `failed`, wall time `elapsedMs` and `results` in input order.
Each row records its index, APK basename and SHA-256, device, status, elapsed time, log, and the image and
layout paths when available. The index keeps builds with identical filenames apart. A failure adds `failure`.
`exitCode` is the child process status when available. The nullable booleans `settled` and `matched` distinguish
a negative answer from a check that never ran. A layout's `changed` flag compares UI revisions. `readyMs`
measures the wait until the runner observed a drawn frame over the control socket. For startup benchmarks use
[the dedicated measurement tools](https://apksim.dev/latest/performance/).
