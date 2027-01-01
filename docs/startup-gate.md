# Startup gate

Launch time is apksim's first goal (a warm launch's first frame in ~0.22 s for the test app), and nothing else in CI
would notice it creeping back up. The `startup-gate` job, in a workflow of its own
(`.github/workflows/startup-gate.yml`), times launches of pull requests and pushes to main on an Apple Silicon runner and
fails when startup gets slower than its budget. One
that changes nothing a packaged Mac launch is built from (only docs, the test app, `docker/`, `native/linux/`, CI's
check scripts or Python tools: the `gate-changes` job decides) skips it, which counts as passed. On main a run is
finished, and the newest push meanwhile is measured after it.
The same job then holds memory: the test app's idle footprint, and its standby's, against a second anchor ("Memory"
below). What a test run costs in CPU has a gate of its own, on the Linux runners: [test-cpu-gate.md](test-cpu-gate.md).

## What it measures

`scripts/startup-gate.py` launches one APK with two apksim installs and times each launch from the launcher's start
(`APKSIM_T0`) to the app's first frame, as `scripts/bench.py` does:

- **warm first frame**: the launch handed to a standby (the normal case on a Mac; `handoff` must be in its marks, or
  the launch is counted as failed rather than as a slow warm one),
- **cold first frame**: `APKSIM_STANDBY=0`, a new JVM with the AOT cache.

Both headless and with `--no-network`. The two installs are:

- **the anchor**: a published release, named in `scripts/startup-gate.json` (`anchor`), downloaded from GitHub
  Releases and checked against its `SHA256SUMS`;
- **this commit**, built (`scripts/setup.sh --no-train`) and packaged (`scripts/package-release.sh` with
  `APKSIM_PACKAGE_DIR_ONLY=1` so the gate skips tarring and untarring) as a release would be. If Gradle gets HTTP 429
  fetching dependencies, setup retries after 20 and 60 seconds before failing.

Both are trained the same way (the anchor while this commit builds, at a low priority), on the same APK (`apksim --train --headless APK`,
each with its own `APKSIM_HOME`), and both launch the anchor's own test app (`apksim-testapp-VERSION.apk` from the same release), so the
APK never changes under the numbers: only the runtime does. Fresh APFS clones (`cp -Rc`) of the two trained homes are
saved right after training so the memory gate below runs on untouched homes without re-downloading or re-training when
`scripts/footprint-gate.json` pins the same anchor release.

## Why against an anchor, and why it is reliable

A hosted runner's speed varies by tens of percent from one job to the next (other tenants, a different host), so an
absolute budget in milliseconds would either fail at random or allow large regressions. Inside one job the two installs
see the same machine, so the gate judges only how they compare:

- Rounds of four launches (anchor and this commit, warm and cold) in a shuffled order, so a slow stretch of the
  machine hits both sides alike. Before each launch every standby of both installs must be ready: a warm launch is
  followed by the next standby booting, seconds of CPU that would otherwise slow whichever launch came next. Then the
  machine must be at least 80% idle over 0.3 s (up to 5 s of waiting); each launch's record keeps the figure
  (`cpu-idle-before` in the JSON).
- One launch of each kind per side first, not counted (the class cache for the APK, the first standby), both sides at
  once. There were two, one after the other: in the logs of 64 jobs the second was already as fast as its job's median, on
  both sides.
- Medians, not means: one stalled launch moves a median by one place.
- A metric is **over budget** when this commit's median exceeds `anchor median × (1 + max_slower) + slack_ms` **and** a
  one-sided Mann-Whitney test gives p < `alpha` (0.05): slower, and not by chance.
- Rounds come in batches of `runs`, and each batch is judged on its own launches, never pooled with earlier ones: a
  metric fails when **two** batches are over budget. A batch over its limit (significant or not) is followed by
  another, at most three in all, so a slow stretch of the machine during one batch does not fail the job, and a fresh
  batch within budget clears it. A median still over its limit after three batches without a second significant one is
  reported as inconclusive and does not fail the job. (On a machine overloaded about 30 times over, load average 100,
  a 50 ms regression, +28-43% warm, stayed inconclusive this way. Pooling the batches or pairing each round's two
  launches did not separate it either: the machine's speed changed by 2x between batches. A hosted runner running
  only this job is far from that.)
- A batch ends early once the answer is clear, and only when it is a pass: a metric is accepted when its launches so far
  are within the budget with p below that of the last `accept` step whose round it has reached (the same test, the other
  way round: this commit's launches against the anchor's raised to the budget). At three launches a side the first step
  takes every one of this commit's below every raised one of the anchor's. Late in a batch less certainty is enough, as
  the batch's end passes on the median alone. A kind of launch whose metrics are all accepted is not measured any more. A commit clearly over its budget is not accepted this way and gets every round of two batches.
  Nor is anything once a launch has failed, which leaves no time to compare: one that fails now and then meets every
  round. Resampling the launches of 64 earlier jobs, the share of runs that fail stayed within 3 points of what it was
  with every round at each slowdown tried (+10 to +30%; at +15% warm, 42.9% of runs against 45.0). A run without one
  needed about 11 of 20 rounds warm and 3 cold (3 of 8 for memory), and 14 to 20% of runs all 20; with one step for the
  whole batch (from round 5, p < 0.05) about 40% did.
- A gated metric no launch printed (a mark that needs `-Dapksim.timing=verbose`, a typo) ends the run with exit 2
  rather than passing unchecked.
- A standby that dies while booting is started again and reported; it is a crash to look into, not a startup time.
  Dead means its slot's `.pid` names no live process; an empty `.pid` is a claim being written (the launcher's own
  rule) until it is a minute old.

Why a fixed anchor and not the pull request's merge base: comparing with the merge base catches a single large
regression but lets startup creep up by a few percent per pull request for ever. Against a fixed anchor the budget is
for the total, so creep adds up until it fails, and moving the anchor is a decision someone makes in a pull request.

On GitHub's `macos-15` runner (3 cores, 2026-11-06, PR #53, this commit identical to the anchor, 12 rounds): warm
774 against 714 ms (-7.8%), cold 3124 against 3300 ms (+5.6%), passed. Launches there are ~3.5 times slower than on the
development Mac and spread more: ±16% warm, ±11% cold (half the interquartile range), from launch to launch rather
than drifting (pairing each round's two launches left it at ±18% and ±10%). Hence the idle wait, and batches of 20
rounds judged at p < 0.05: two batches must agree, so false failures stay rare at that level. Simulated by resampling
that run's 24 launches of each kind (both sides) (500 runs of the gate's whole decision per cell), the share of runs that fail:

| change | warm | cold |
|---|---:|---:|
| none | 0% | 0% |
| +5% | 1.4% | 0.2% |
| +10% (the budget) | 7.6% | 11% |
| +15% | 43% | 60% |
| +20% | 76% | 90% |
| +30% | 99% | 99% |

(At p < 0.01 with 16 rounds, +20% warm failed only 34% of the time.) So a single pull request has to cost about a
fifth of the launch time to be caught every time; smaller slowdowns add up against the fixed anchor until they are.

Measured on the development Mac (2026-11-05), 10 rounds, this commit identical to the anchor: warm 216 against 222 ms (+3%),
cold 1272 against 1278 ms (+0.4%), each ± 3-4% (half the interquartile range). With a 50 ms `Thread.sleep` added to
`Main` it failed on the first batch and again on the second (warm 236 against 296 ms, +25%, p < 0.001), with the
machine under heavy load from other builds (load average 5-37) part of the time. Under the heaviest load the spread
grew to ±115 ms and the first batch was not significant, which is what the extra batches are for.

## Budgets and moving the anchor

`scripts/startup-gate.json`:

```jsonc
{
  "anchor": "v0.90.0",        // the release measured against
  "runs": 20,                 // rounds per batch
  "alpha": 0.05,              // per batch; two batches must be over budget
  // from these rounds on, a metric this surely within its budget is done
  "accept": [{"from": 3, "p": 0.05}, {"from": 12, "p": 0.10}, {"from": 16, "p": 0.20}],
  "metrics": {"warm first frame": {"mode": "warm", "mark": "first-frame", "max_slower": 0.10, "slack_ms": 15}, ...}
}
```

`mark` is any `[apksim] NAME N ms` line a launch prints (`-Dapksim.timing=verbose` adds finer ones), so a stage such
as `activity-resumed` can be gated too. `"gate": false` reports a metric without failing on it.

- **Startup got faster** (the report says so): once that is in a release, set `anchor` to it in a pull request. The
  budget then holds the gain.
- **A slower startup is wanted** (a feature that costs time at launch): raise `max_slower` or `slack_ms` in the same
  pull request and say why in its description. A release with it can then become the anchor, and the budget goes back.
- **A new anchor fails to download or launch**: the job needs the release's `apksim-VERSION-macos-arm64.tar.gz`,
  `apksim-testapp-VERSION.apk` and `SHA256SUMS`, and every other file that `SHA256SUMS` lists (since the JVM client was added,
  `apksim-launcher.jar`), as the job checks the whole list but for the `.tar.xz`, which holds what the `.tar.gz` does.

## Memory

After the startup gate, the job runs `startup-gate.py` again with `scripts/footprint-gate.json`: the same rounds,
batches and decision, on a third kind of launch (`memory`). Each is a warm launch held still for 6 s past its first
frame, which is past the instance's idle trim (3 s of a still screen, `HeapTrim`), then quit. Three figures in MB, from
macOS's `footprint PID` (dirty and compressed memory, what Activity Monitor and memory pressure count):

- **idle footprint**: the instance, at the end of the 6 s (gated);
- **standby footprint**: the standby that took the launch, read just before it did (what the next one costs while it
  waits: an instance starts it 1 s after its first frame; reported, not gated);
- **with standby**: their sum, what one app open costs on a Mac (gated).

In a round the anchor and this commit are launched at the same time, unlike the timed launches: most of a memory launch
is holding still, a footprint does not grow because another instance idles beside it, and both see the same memory
pressure. Two sides with one state folder (a build against itself) share a standby, so they still take turns.
The one uncounted launch per side is held still too: what runs after the first frame fills the class cache as well, and
when the uncounted launches quit at the first frame, round 1 read 159 MB idle for the anchor against 128 in every later round.

```jsonc
{
  "anchor": "v0.90.0",        // the release measured against (can move independently of startup-gate.json)
  "runs": 8,                  // rounds per batch
  "alpha": 0.05,
  "accept": [{"from": 3, "p": 0.05}],
  "metrics": {"idle footprint": {"mode": "memory", "mark": "idle footprint", "unit": "MB", "max_larger": 0.05,
                                 "slack_mb": 2}, ...}
}
```

A metric is over budget when this commit's median exceeds `anchor median × (1 + max_larger) + slack_mb` with p <
`alpha`, in two batches, as for times. Both sides launch the memory anchor's test app, each trained on it in a state
folder of its own. Why an anchor of its own: originally the startup anchor (v0.11.0) predated the cache mapped in place,
the heap trims and malloc's space-efficient mode, and was twice as large (390 MB idle against 198 for the test app,
2026-12-12), so 5% of it would hold nothing; keeping the two anchors separate lets either move on its own. Move it the
same way: a release that is smaller by more than the budget becomes the anchor in a pull request; a pull request that
needs more memory raises `max_larger` and says why.

Footprints move far less than launch times: on the development Mac (2026-12-12, this branch packaged against v0.88.0,
8 rounds, the machine busy with other sessions) idle 205 against 205 MB (±1-2, half the interquartile range),
standby 146 against 147, with standby 352 against 352; 2 min 50 s with the warm-up. Each launch's record keeps the
memory pressure level (`memory-pressure` in the JSON): above normal, standbys quit and instances collect at once, so
a run under pressure measures something else, and the report says how many launches had it. With 16 MB kept alive
after the first frame on purpose (the same day, the machine busier, load average 25), it failed on two batches: idle
205 against 223 MB (+7.5% and +8.8%, p < 0.001 each), with standby +4.1% and +5.5% (the second just at its limit).

To compare by hand: `scripts/bench.py N APK --warm --mem` (an instance's footprint 5 s after its first frame, and the
standby's), and `footprint -v PID` / `vmmap --summary PID` for what grew (malloc, the heap's `VM_ALLOCATE`, the AOT
cache's written pages as `mapped file`).

## A self-hosted Mac

### One reviewed pull request job

For a same-repository PR on an occasional Mac, leave `STARTUP_GATE_RUNNER` and `PACKAGE_RUNNER` unset. Review the exact head commit's diff against `main`,
including the workflow. GitHub runs the workflow and checks out the merge of that head with the base for the
PR event. The reservation below is the operator's approval to run one job on the Mac. It is separate from
GitHub's workflow approvals and PR reviews.

1. Start a [just-in-time runner](https://docs.github.com/en/rest/actions/self-hosted-runners#generate-configuration-for-a-just-in-time-runner-for-a-repository)
   in a fresh VM with a unique label and the hook described below.
2. Once it is listening, set one repository variable to that label (plain text). Use
   `MAC_STARTUP_GATE_<head SHA>_<run>_<attempt>` for `startup-gate` or `MAC_NATIVE_<head SHA>_<run>_<attempt>`
   for `mac-native`. Use the full PR head SHA. For the first attempt, use `NEW_1` after the SHA and set the
   variable **before opening the PR or pushing the reviewed update**. GitHub can route `startup-gate` within
   seconds. For a retry, use the numeric workflow run ID (the `startup-gate` workflow's, or `ci`'s for `mac-native`) and
   next attempt number before requesting the rerun.
3. Delete the variable when the job starts or the reservation expires. The normal path filters can skip the job.
   Discard the VM after one job. If the runner disappears, remove the variable, cancel any run still waiting for
   that runner and rerun the job on GitHub.

The first attempt has no run ID when reserved. While the variable exists, another first attempt at the same
head SHA can match it, including a reopened PR. A stale variable can leave a job waiting for a runner that
has already gone away. A new SHA or a different attempt needs its own reservation.

These variables only route same-repository pull requests. Because a PR can change the routing, install a trusted job-started
hook outside the checkout. Before any step, check the PR event, both repositories, head and base branches,
workflow, job, head SHA, attempt and expiry against the local approval. For retries also pin the run ID.
Reject mismatches by stopping the worker as in `scripts/runner-job-started.sh`. That script alone is for the
persistent setting and does not check an individual approval. Keep the host's files, credentials and clipboard
out of the guest.

### Reviewed fork jobs

After reviewing the full head SHA against `main`, including workflows, actions and build scripts, record
the decision on the Mac before releasing held CI runs. The Mac can also recognize the repository owner's
current approving review of that exact commit. A push needs a new review. Permission to run workflows
on GitHub, a familiar contributor and the `outside-approval` status alone do not authorize a Mac job.

The Mac watches for the three routing jobs below. On the first attempt and on retries it can reserve
a separate runner for each job of a reviewed head. A routing job gives it a minute to respond, in
parallel with the build or change detection. Without a matching reservation the job uses GitHub's
Mac. Already queued jobs keep their runner selection. A rerun uses the workflow from the original run,
so an older workflow needs a fresh PR event to pick up these changes.

The reservation is a temporary, public repository label, unattached to any issue or PR. Its name is the
prefix below followed by `<PR number>-<run ID>-<attempt>`. Its description is the full lowercase head
SHA, a hyphen and a unique runner label (`reviewed-` and 32 random lowercase hex digits). The Mac
keeps the decision separately. A label only routes the job.

| Workflow | Rerun this job | Mac job | Label prefix |
| --- | --- | --- | --- |
| `startup-gate.yml` | `route-startup-gate` | `startup-gate` | `mac-startup-gate-` |
| `release.yml` | `route-package` | `package` | `mac-package-` |
| `ci.yml` | `route-mac-native` | `mac-native` | `mac-native-` |

A canceled Mac job that never acquired a GitHub runner retries through the routing job when it was
the only failed non-gate job. To ask for a reservation by hand, rerun the routing job. Rerunning
the Mac job alone ignores an old reservation.

The Mac verifies the open PR, reviewed SHA, fork, branch, target, workflow, job, run and attempt
before connecting a just-in-time runner. Install the trusted hook and expiring job approval outside
the checkout. Reject missing data and mismatches by stopping the worker before any step. Run one
job at a time, in a fresh non-admin guest without host mounts, credentials or clipboard. Discard
the VM and remove its registration after the job. The persistent hook still refuses forks.

If the Mac disappears after routing, deleting the label alone leaves a job waiting. Cancel the run
and rerun failed jobs to use GitHub's Mac. The new attempt ignores the old output.

### Persistent runner

GitHub's `macos-15` runners are sometimes all taken, and the job then waits for one, for an hour or more. The
repository variable `STARTUP_GATE_RUNNER` sends the job to a self-hosted Apple Silicon Mac instead:

```bash
gh variable set STARTUP_GATE_RUNNER --body '["self-hosted","macOS","ARM64"]'   # use the Mac
gh variable delete STARTUP_GATE_RUNNER                                         # back to macos-15
```

GitHub has no fallback: with the variable set and the Mac asleep, off or its runner stopped, the job waits for it
(up to a day). Delete the variable before closing the Mac, or start a waiting job again after deleting it. On `main`,
cancel the waiting run too (`gh run cancel RUN`): the runs of later pushes wait for it to end, a new push does not cancel it.

`PACKAGE_RUNNER` (the same kind of value) does so for `release.yml`'s `package`, the other Mac job a pull request must
pass, on pull requests from this repository's own branches, and for the first attempt of a release branch's candidate
(internals/releases-and-linux.md "Release branches"). What `main` and a tag package is still built on GitHub's machine.

```bash
gh variable set PACKAGE_RUNNER --body '["self-hosted","macOS","ARM64"]'   # after the Mac has the current hook (below)
gh variable delete PACKAGE_RUNNER                                         # back to macos-15
```

A Mac that starts a runner only when a job waits has to look for `package` of `release.yml` too, not for `startup-gate`
alone, or the job waits for a runner that never comes: change that before setting the variable.

Delete both variables before closing the Mac: a waiting `package` holds `release-checks`. A runner takes one job at a
time, so with both set the two jobs wait for each other, and for other pull requests'. Do not run a second runner on the
same Mac: it would disturb the gate's timings. There `package` takes the runtime's
libraries from CI's cache: a Mac that is a new virtual machine for each job has none, and Maven Central answers 429 (Too
Many Requests) after a few downloads of the 430 MB.

The repository is public, so a pull request's code is anyone's code, its workflow files included. `startup-gate.yml` sends the
job to the persistent runner only for pushes, manual runs and pull requests from this repository's own branches, but that is only
routing: a fork's pull request runs the fork's workflows, which could name the runner's labels in any job. A personal
account's repository has no runner groups to restrict a runner to a workflow, so the Mac enforces it itself, outside
anything a pull request can change: `scripts/runner-job-started.sh`, installed as the runner's job-started hook, fails
every job before its first step unless it is this repository's `startup-gate` (`startup-gate.yml`'s, or `ci.yml`'s, where
the job was before) for a push, a manual run, or
a pull request whose head branch is in this repository (read from GitHub's event payload, which a fork cannot change), or
`release.yml`'s `package` for such a pull request or a manual run on a branch `release/X.Y.Z`. The last makes what people
download, so a Mac that takes it must give each job a new virtual machine. `scripts/runner-hook-check.py`, a quick check of CI's, holds that list.
The runner runs the hook as a step of the job, and a failed step only fails the job: a later step with `if: always()`
or `failure()` would still run. So the hook does not just exit non-zero: it kills the job's `Runner.Worker`, and the
runner reports the job failed before any of its steps have run. Keep "Require approval for all external
contributors" on (Settings → Actions → General) as well, and read a fork's workflow changes before approving a run.

Setting the Mac up, once:

- A standard (not admin) macOS user of its own for the runner, holding none of the owner's files, keys or notes: a job
  runs as that user. Its session must stay logged in (fast user switching) for the runner's LaunchAgent to run.
- As that user: Settings → Actions → Runners → New self-hosted runner → macOS, ARM64, and follow its commands
  (`config.sh` with the registration token it shows; the default labels are the ones above), but do not run `run.sh`
  or start the service yet: a runner that is up takes any job queued for its labels, and without the hook nothing
  refuses one.
- The job-started hook: copy `scripts/runner-job-started.sh` outside the runner's folder
  (`~/actions-runner-hooks/job-started.sh`; a job must not be able to rewrite it) and add
  `ACTIONS_RUNNER_HOOK_JOB_STARTED=/Users/USER/actions-runner-hooks/job-started.sh` to the runner's `.env`.
  Copy it again whenever the script changes in the repository. (A copy made before `startup-gate.yml` existed knows only
  `ci.yml` and refuses every run now; the script since takes both. One made before `PACKAGE_RUNNER` existed refuses
  `package`: copy the script first, then set the variable.)
- Only then `./svc.sh install` and `./svc.sh start`. A job's log starts with "self-hosted runner hook: ... allowed";
  a refused one ends right there, failed. After changing `.env` later, restart it (`./svc.sh stop`, `./svc.sh start`).
- Check the hook once on the real runner before setting the variable: push a scratch branch with a workflow that
  targets the Mac from a job the hook must refuse, with a step that would run after a failure, e.g.
  `.github/workflows/hook-check.yml`:
  `on: push` / `jobs: probe: runs-on: [self-hosted, macOS, ARM64]` / `steps: - if: always()` /
  `run: touch /tmp/hook-check-ran`. The job must end failed after "refusing this job ... ending the job", with no
  `/tmp/hook-check-ran` on the Mac, and the runner must show Idle again (Settings → Actions → Runners). Then delete
  the branch and run the gate by hand on main (`gh workflow run startup-gate.yml`, with the variable set for that run) to see
  `startup-gate` allowed.
- The job needs the Xcode command-line tools (system-wide), `python3`, `gh` and `zstd` on the runner's
  `PATH` (`config.sh` records the `PATH` it was run with in `.path`: include `/opt/homebrew/bin`). Without `zstd` the
  job does not find the libraries in Actions' cache and fetches them from Maven Central, which turns a Mac away that asks
  for them job after job (HTTP 429).
- On power, the Mac must not sleep: System Settings → Battery → Options → "Prevent automatic sleeping on power adapter
  when the display is off". The job holds it awake itself while it runs (`caffeinate`), but a sleeping Mac never
  picks a job up.

What changes on the Mac: Spotlight is left alone (on `macos-15` the job turns indexing off), and its standbys are
stopped at the end even when the run is cancelled. It uses its own installs and `APKSIM_HOME`s under the runner's
temporary folder, so it neither sees nor stops anyone's own instances or standbys. Launches there are ~3.5 times
faster than on `macos-15`, so the job takes a fraction of the time; other heavy work on the Mac (emulators, builds)
makes batches noisier, which the gate turns into extra batches or an inconclusive result rather than a false failure.

## Running it locally

```bash
gh release download v0.90.0 -D /tmp/anchor -p 'apksim-0.90.0-macos-arm64.tar.gz' -p 'apksim-testapp-0.90.0.apk'
tar -xzf /tmp/anchor/apksim-0.90.0-macos-arm64.tar.gz -C /tmp/anchor
APKSIM_STANDBY=0 APKSIM_HOME=/tmp/anchor/state /tmp/anchor/apksim-0.90.0-macos-arm64/apksim --train --headless \
  /tmp/anchor/apksim-testapp-0.90.0.apk
python3 scripts/startup-gate.py --base /tmp/anchor/apksim-0.90.0-macos-arm64 --base-home /tmp/anchor/state \
  --head . --apk /tmp/anchor/apksim-testapp-0.90.0.apk
```

`--head .` measures this checkout as it is (after `scripts/build.sh` and `scripts/train.sh --headless APK`, the
benchmark APK, as CI trains); a source checkout and a
packaged release can differ by a few percent (the release's jlink'ed JDK), so for numbers that compare with CI's,
package it first as the job does. Close other heavy work first: the gate tolerates noise by measuring longer, not by
ignoring it. `--json FILE` keeps every launch's marks, batch by batch; `--runs N` overrides the rounds.
`startup-gate.py --self-test` checks the decision rules on synthetic numbers (CI runs it first).
The memory gate is the same command with `--config scripts/footprint-gate.json`, `--base` the memory anchor (its
release and test app, trained on that APK) and `--apk` that test app.
