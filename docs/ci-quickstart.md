# Set up fast Android tests in CI

Start with one runner and the APKs your project already builds. Keep your current checks while you verify
that apksim runs the same tests. The examples run headless on Linux or Apple Silicon.

To check a build before running a suite, [launch it on several devices](smoke.md) and require a visible
element. To decide whether the same tests passed on Android and apksim, [compare the two JUnit reports](conformance.md#compare-saved-test-results-in-ci).
To see how the same task behaves on a dedicated Android phone, [compare the OpenCalc journey](device-parity.md).

## Give this to your coding agent

> Set up aglose/apksim in this app following https://raw.githubusercontent.com/aglose/apksim/main/docs/skills/apksim-ci/SKILL.md.
> Inspect our build and CI, pin a compatible release, and benchmark our actual test APKs on the target runner.
> Keep the fastest schedule that preserves test coverage and outcomes. Show the before and after times for
> the build and tests separately, and leave a command I can rerun.

An agent can read the [standalone instructions](skills/apksim-ci/SKILL.md) directly. To reuse them, copy the
`apksim-ci` folder into the app's `.agents/skills/` or `.claude/skills/` directory. For a pinned copy, replace
`main` in the URL with your release tag, including the leading `v`.

## Framework and CI platform recipes

For agent-ready recipes covering **Jetpack Compose / KMP**, **Flutter**, and **React Native / Expo** across
**GitHub Actions**, **GitLab CI**, **CircleCI**, **Bitrise**, **Codemagic**, **Buildkite**, and
**Azure Pipelines**, point your agent at [docs/recipes/README.md](recipes/README.md):

| Framework | Recipe | CI platforms | Recipe |
|---|---|---|---|
| Jetpack Compose, Android Views & KMP | [compose.md](recipes/compose.md) | GitHub Actions | [github-actions.md](recipes/github-actions.md) |
| Flutter | [flutter.md](recipes/flutter.md) | GitLab CI | [gitlab-ci.md](recipes/gitlab-ci.md) |
| React Native & Expo | [react-native.md](recipes/react-native.md) | CircleCI | [circleci.md](recipes/circleci.md) |
| | | Bitrise, Codemagic, Buildkite, Azure & generic | [other-ci.md](recipes/other-ci.md) |

## Choose a GitHub Actions recipe

| Workload | Copy into the app's `.github/workflows/` | What it does |
|---|---|---|
| One app and its androidTest APK | [device-tests.yml](examples/device-tests.yml) | Build and test in one Linux job. Enable **benchmark** on a manual run to compare worker counts. |
| Multiple suites or a Mac runner | [parallel-tests.yml](examples/parallel-tests.yml) | Build once on Linux, then run on Linux x86 or Arm, a hosted Mac or a trusted self-hosted Mac. |

1. Choose a [release](https://github.com/aglose/apksim/releases) containing this guide and `throughput.py`.
   Copy the workflow from that release tag and match the app's JDK, Gradle tasks, variants and APK paths.
   Use the same version for the runner. Releases through 0.99.0 predate the packaged benchmark.
   If a library instruments itself, supply its test APK twice. For one suite on a Mac, remove the library
   task, copy and suite line from the second recipe.
2. Once the workflow is on the default branch, select **Actions → Run workflow** and enter the version
   without the leading `v`. The hosted Mac job installs it. A persistent Mac needs the same version
   [installed](../install.sh) for its runner account and the `apksim-mac` label.
3. Start with a green reference run. Both recipes default to one process per suite. If your project requires
   isolation, preserve it when adapting the recipes. Check the JUnit results against the existing job. Read only `results/junit.xml` or the combined
   `results/all.xml` for the gate. The other XML files are individual suites or benchmark repeats.
   Keep failure bundles private if screenshots or logs contain sensitive data.
4. To run on pull requests, pin the version in the job and replace references to manual inputs (including
   runner, schedule, benchmark and cache keys) before changing the trigger. Run untrusted code on disposable hosts.

## Tune the schedule

**One suite.** Run `reference` with **benchmark** enabled. Try `verify-auto` or `verify-4` with the benchmark
off. This runs the reference and compares it with one fresh worker run and three repeats that reuse timings.
A different test order can change skips even when every run exits successfully. After verification, choose
`workers-auto` or `workers-4` for routine runs. Stick to `reference` if it wins or neither candidate matches.

**Multiple suites.** For multiple APKs, use one
[manifest](parallel.md#several-suites-in-one-run) so the processes share a CPU and memory budget.
For example, use this `suites.txt` if the library needs to preserve its original test order:

```text
journeys: app.apk test.apk --workers auto
library: library.apk library.apk --shards 1
```

Keep the original manifest for the reference run. Change one suite at a time, then follow the
[confirmation steps](skills/apksim-ci/SKILL.md#verify-the-ci-schedule) on the full manifest.

Both recipes can keep previous test durations across jobs. Confirm that the next worker run says it used the
suite's last times. A fresh runner with no timing history still runs the full suite.

- **Compare results first.** Check names, counts, skips, retries and failures on identical APKs.
  Preserve per-test isolation where required. Try a single process for a suite that fails when reordered.
- **Measure on the intended machine.** The optional benchmark compares one process, four workers and
  automatic sizing over three rounds. It excludes failed runs, retries and schedules whose tests or
  outcomes differ from the first schedule. Read `times.md`, then check the XML in `rounds/`. Benchmark runs
  ignore remembered times. Verify the winner with timings enabled before adopting it.
- **Read the last lines of the test log.** When CPU or memory is tight, try fewer processes. When one long
  test determines the finish time, investigate its waits before paying for more machines.
  See [measuring a machine](parallel.md#measuring-a-machine) for custom comparisons.
- **UiAutomator and polling-heavy suites.** Releases from `0.109.0` on offer opt-in `-- --uia adaptive`
  (`classic` remains the default) to shorten repeated UiAutomator stability checks and, with
  `--realtime-clock`, wake quiet polls; see [the Compose CI recipe](recipes/compose.md#adaptive-uiautomator-waits)
  and [the UiAutomator engine notes](uiautomator-engine.md#adaptive-waits) for benchmarking and XML verification
  steps before enabling it in CI.

For other CI systems, use the [Mac and Docker commands](parallel.md#runner-recipes). Keep the exit code of
`instrument.py` and upload reports even on failure.
