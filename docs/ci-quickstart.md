# Set up fast Android tests in CI

Start with one runner and the APKs your project already builds. Keep your current checks while you verify
that apksim runs the same tests. The examples run headless on Linux or Apple Silicon.

## Give this to your coding agent

> Set up aglose/apksim in this app following https://raw.githubusercontent.com/aglose/apksim/main/docs/skills/apksim-ci/SKILL.md.
> Inspect our build and CI, pin a compatible release, and benchmark our actual test APKs on the target runner.
> Keep the fastest schedule that preserves test coverage and outcomes. Show the before and after times for
> the build and tests separately, and leave a command I can rerun.

An agent can read the [standalone instructions](skills/apksim-ci/SKILL.md) directly. To reuse them, copy the
`apksim-ci` folder into the app's `.agents/skills/` or `.claude/skills/` directory. For a pinned copy, replace
`main` in the URL with your release tag, including the leading `v`.

## Choose a GitHub Actions recipe

| Workload | Copy into the app's `.github/workflows/` | What it does |
|---|---|---|
| One app and its androidTest APK | [device-tests.yml](examples/device-tests.yml) | Build and test in one Linux job. Enable **benchmark** on a manual run to compare worker counts. |
| Multiple suites or a Mac runner | [parallel-tests.yml](examples/parallel-tests.yml) | Build once on Linux, then run on Linux x86 or Arm, a hosted Mac or a trusted self-hosted Mac. |

1. Choose a [release](https://github.com/aglose/apksim/releases) containing the recipe. Copy it from that
   tag and match the app's JDK, Gradle tasks, variants and APK paths. Use the same version for the runner.
   If a library instruments itself, supply its test APK twice. For one suite on a Mac, remove the library
   task, copy and suite line from the second recipe.
2. Once the workflow is on the default branch, select **Actions → Run workflow** and enter the version
   without the leading `v`. The hosted Mac job installs it. A persistent Mac needs the same version
   [installed](../install.sh) for its runner account and the `apksim-mac` label.
3. Check the JUnit results against the existing job. Read only `results/junit.xml` or the combined
   `results/all.xml` for the gate. The other XML files are individual suites or benchmark repeats.
   Keep failure bundles private if screenshots or logs contain sensitive data.
4. To run on pull requests, pin the version in the job and replace references to manual inputs (including
   runner, benchmark and cache keys) before changing the trigger. Run untrusted code on disposable hosts.

## Tune the schedule

Start with `--workers auto` on a single suite. For multiple APKs, use one
[manifest](parallel.md#several-suites-in-one-run) so the processes share a CPU and memory budget.
For example, use this `suites.txt` if the library needs to preserve its original test order:

```text
journeys: app.apk test.apk --workers auto
library: library.apk library.apk --shards 1
```

Both recipes keep previous test durations across jobs. Confirm that the next worker run says it used the
suite's last times. A fresh runner with no timing history still runs the full suite.

- **Compare results first.** Check names, counts, skips, retries and failures on identical APKs.
  Preserve per-test isolation where required. Try a single process for a suite that fails when reordered.
- **Measure on the intended machine.** The optional benchmark compares one process, four workers and
  automatic sizing over three rounds. It excludes failed runs, retries and schedules whose tests or
  outcomes differ from the first schedule. Read `times.md`, then check the XML in `rounds/`. Benchmark runs
  ignore remembered times. Confirm the winner with three ordinary runs that reuse them.
- **Read the last lines of the test log.** When CPU or memory is tight, try fewer processes. When one long
  test determines the finish time, investigate its waits before paying for more machines.
  See [measuring a machine](parallel.md#measuring-a-machine) for custom comparisons.

For other CI systems, use the [Mac and Docker commands](parallel.md#runner-recipes). Keep the exit code of
`instrument.py` and upload reports even on failure.
