# A public compatibility dashboard for apksim

The [dashboard](https://apksim.dev/compatibility/) reports Linux arm64 launches and offline app journeys from main. Each row links to the pinned app list, an issue search and a contribution form. Search by app or
stack, filter by launch, suspected cause or journey outcome, and expand a row to copy its link. The counts
at the top describe the full sample. Filtering changes the count over the rows. The evidence and links
remain readable without JavaScript.

The first 50 pinned apps each have an automated journey. These range from creating a habit and starting
a game wave to checking that a game surface returns after Home. Apps that cannot start still get two
attempts and can report **Blocked**. Passing one task tells us only about those steps on that build and host.
Android comparisons and Mac journey results remain separate work. Newly listed apps
appear as **Pending** on the latest page until a complete run includes them. Counts and downloadable
run history describe measured builds only.

## What counts as evidence

| Display | Evidence | Limit |
|---|---|---|
| Launched | `ok` in the cold, headless, offline 15-second check | Drew a frame and still running at the deadline. Even a blank screen can qualify. |
| Exited after frame | `frame+exit` | A process exit alone cannot tell us why. |
| No frame | `fail` | May be a timeout. Show the runner's suspected kind only as a hint. |
| Skipped | `skipped` | No launch evidence. A fetch error is a collection problem. |
| Mixed | `result` and `rerun` differ | Show both. The runner keeps the better result and stores the other as `rerun`. Their order is unknown. |
| Journey passed or failed | A named assertion ran on the stated build and host | Show the first failed step. A blocked start or missing fixture is **Blocked**, an absent check **Untested**. |
| Compared with Android | Same build, starting state, steps and assertion on a named device or emulator and API level | Show match or difference, date and linked evidence for this journey only. |

Mark required simulations and workarounds alongside each journey, including failures. Keep a default
run separate. A passing journey and a failing one can coexist. Community observations are linked,
dated reports until reproduced in the project checks. Static findings belong in diagnostics only.

## How a report reaches the site

1. **Collect.** The weekly and catalog-triggered `launch` job uploads `corpus-run-report/corpus-run.json` for 30 days.
   It compares against [expected outcomes](../apksim/scripts/corpus-run-baseline.json). A green check can contain
   known failures. A red check can contain a complete, important regression. Use the observed JSON and
   the matching [app list](../apksim/scripts/corpus.json) at the run commit. Never render the baseline as live data.
2. **Validate.** [The importer](../apksim/scripts/compatibility.py) accepts completed upstream
   main schedule and push runs of `corpus.yml`. It checks the launch job and artifact, run attempt, time, commit, host,
   15-second test window and the exact set of names and hashes against the app list at the tested commit.
   A failed final regression comparison is valid evidence. A partial run, skipped app, incomplete retry or
   failed collector cannot replace a complete snapshot. Older reports missing the failure kind use the
   runner's classifier on the failure line alone. Treat it as a hint.
3. **Reduce.** [Results JSON](https://apksim.dev/compatibility/results.json) has `schemaVersion: 1`
   and `runs`, newest first. Each has `run`, `attempt`, full `apksim` commit, `generated` UTC, `host`,
   `seconds` and `apps`. Rows retain `name`, `stack`, `sha256`, `result`, `firstFrameMs` (nullable),
   optional `kind`, `displayName`, `rerun` and `journeys`. Each journey carries an ID, title, spec SHA-256,
   step count and two ordered attempts with a result and optional failed step number. The importer
   verifies the spec at the run commit and derives the title and step count from it. Logs, crash details, recordings and raw gap output stay out.
4. **Publish.** [The docs workflow](../.github/workflows/docs.yml) refreshes on Mondays at 08:23 UTC,
   after the main catalog job completes, on main site builds and at release. Its read-only import step merges complete reports with the
   last published JSON and retains eight runs. A later complete attempt replaces an earlier one.
   Comparisons use the preceding run only for the same app hash. The Firebase deploy step publishes the
   same static tree as the versioned docs. No publishing key goes to the importer or APK runner.
5. **Recover.** The first deployment starts with a [sanitized snapshot](../website/compatibility/seed.json)
   of [run 50615968103](https://github.com/aglose/apksim/actions/runs/50615968103). Later deployments
   revalidate the live history against git. If Actions is unavailable, the build keeps the previous
   dashboard or uses the verified seed on first deployment. Invalid history stops a normal deploy.
   To recover, dispatch the docs workflow on main with `rebuild_history` checked. This deliberately
   drops history beyond the seed and unexpired reports. Preview with `--refresh --rebuild-history`
   locally first. A failed Actions fetch stops recovery. When the latest evidence is
   14 days old the page flags it in the browser. Check the corpus and docs workflow logs for missing
   reports. After fixing a collection failure, rerun the scheduled job and dispatch the docs workflow.
   A manual corpus run is diagnostic only.

## Local checks

```bash
python3 scripts/compatibility-check.py
python3 scripts/compatibility.py
python3 scripts/compatibility.py --refresh --out work/compatibility-live
```

The first command tests temporary output. The second builds `work/compatibility/` offline.
The third needs a full checkout, curl and a signed-in GitHub CLI with Actions read access. It writes a
local preview and never deploys. A full `scripts/docs-site.py --strict --all-versions` build includes the
seed at `work/site/tree/compatibility/`. A manual `--all-versions --deploy` refreshes first.

## Turn a community report into a check

1. A contributor [describes one task](../CONTRIBUTING.md#show-one-journey) with synthetic inputs.
   A maintainer checks for duplicates and records the app, host and assertion in the issue. Agree on
   one small first deliverable. [Claim that issue](../CONTRIBUTING.md#claim-an-issue) and release it
   when handing off. Other tasks for the same app remain available.
2. Reproduce against the pinned build. Record the Android result when available. Reduce a runtime
   discrepancy to a fixture and link its fix. A missing Android reference stays visible.
3. Follow [the journey checklist](corpus.md#app-journeys). Use exact visible outcomes with a fresh
   start, then run twice and demonstrate a failing assertion. Include the first difference in the PR.
4. After review and merge, the main job measures the task independently of launch. The public row
   links to its exact JSON and shows both attempts. Mixed attempts need investigation.

## First contributions and acceptance tests

| Work item | Done when |
|---|---|
| Importer and fixtures | A synthetic complete report yields deterministic JSON. Wrong hashes, partial runs, duplicates, untrusted origins and private log markers are caught. A valid red run survives. |
| Static page | A reader can find a failing app, see both outcomes of a mixed run and get to the right issue. Test narrow widths, keyboard, scripts disabled, empty filters and stale data. |
| Publishing | A clean all-versions build contains the page and JSON once at the root. A later docs-only build preserves them. No release is relabeled. |
| Markor, plain Views | Propose saving and reopening a synthetic note. Verify the saved body, including after leaving the editor. |
| Jitsi, React Native | The automated task checks Settings, returns home and types a synthetic room name without joining a call. |
| Fossify Gallery, media | Propose opening a seeded synthetic image and verifying its identity. Document media indexing and permission setup or record the blocker. |
| Mac coverage | Run the same launch contract on a dedicated Mac runner. A Linux success and Mac failure must remain separate and searchable. |

Track
coverage by **distinct pinned builds with a checked journey**, regressions reproduced and fixed,
and the age of the last complete run. Review the milestones after two refreshes before adding more infrastructure.
