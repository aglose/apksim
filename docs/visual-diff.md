# Visual diffs on pull requests

`.github/workflows/visual-diff.yml` draws the test app's screens on the **default branch** and on the **pull request**
with the same spec, and publishes what changed: for each capture that differs, the baseline, the candidate and a
difference map. It builds on [screenshot tests](snapshots.md) (`scripts/snapshot.py`) and adds no second comparison.

## How it works

1. `baseline` job: checks out `origin/<default branch>` (`scripts/visual-diff.py default-branch` reads origin's HEAD,
   else `main`, else `master`, so repositories on either work), builds it and the Linux image, and records goldens
   from it with `snapshot.py --update`. They are an artifact for one day, never committed.
2. `candidate` job: builds the pull request the same way and runs `snapshot.py` against those goldens.
3. `visual-diff.py report` turns the run into `report.md` (also the job summary) and `summary.json`, and gathers
   `changes/SCREEN/COMBINATION-{baseline,candidate,diff}.png`. The `visual-diff` artifact holds only that, plus the
   run's full HTML report.

Both revisions run in the image with the same spec (the pull request's, so a change to the spec is not a regression): the same screens, devices, locales,
font scales and appearances (`matrix`), a fixed `clock` and `timezone`, and `--snapshot`'s deterministic drawing
(CPU only, no blinking carets, animations off). Captures are told apart:

| | meaning | fails a threshold |
|---|---|---|
| regression | the candidate draws something else than the default branch | yes |
| missing | the default branch has no picture (a new screen or combination, or one it could not draw): nothing compared | only with `--fail-on-missing` |
| error | the candidate could not capture it (a step failed, never settled) | yes |

If the default branch has no spec yet (the pull request adds it), every capture is reported as missing.

## Rollout

- **Reporting only (default).** The job always passes unless the capture itself broke; read the summary.
- **A failure threshold.** Set the repository variable `VISUAL_DIFF_THRESHOLD` to a number of captures: the job fails
  when more regressed or errored (`0`: any). Locally: `visual-diff.py report RUN --out DIR --fail-threshold N`.
  Per-screen leeway stays in the spec's `tolerance`.
- **Updating goldens needs a reviewer.** The baseline is never committed. Goldens a team keeps in the repository
  (`snapshot.py --update`, in the image, see "Where goldens must be made" in snapshots.md) change only in a pull
  request carrying the `goldens-approved` label: `visual-diff.py guard` fails the job otherwise. The folder is
  `VISUAL_DIFF_GOLDENS` (default `testapks/composeapp/snapshots/goldens`).

Notes: the job is only a gate if `visual-diff` is added to the branch ruleset's required checks, and the pull request
carries its own copy of the workflow. Labelling re-runs it. `--fail-on-missing` has no variable. Cross-runner pixel
determinism (two jobs, maybe different CPUs) is not measured: keep the threshold off, or set a `tolerance.delta` in the
spec, until it is.

## What was checked

- `scripts/visual-diff-check.py` (CI quick checks): an unchanged run, a layout change, a missing baseline, the
  threshold, `main`, `master` and a custom origin HEAD, and the goldens guard, on a stand-in run.
- `scripts/ci-smoke.sh` (the replay leg) runs the report on the real snapshot runs it already makes: the unchanged
  rerun reports no change and passes a threshold of 0; the spec whose home screen differs reports exactly the home
  captures as regressions and fails it.
- Not run on a Mac: the workflow runs in the Linux image only, and Mac goldens are not comparable byte for byte.
