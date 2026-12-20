# A public compatibility dashboard for apksim

**Proposal.** The [corpus jobs](../.github/workflows/corpus.yml) and [journey runner](../scripts/journey.py)
exist today. The public page, report importer and recurring app journeys below are proposed work.

Someone searching for an app should find the exact build tested, what worked on their host, where the
test stopped and how to help. A developer should be able to reproduce the row or pick up its next test.
Start with one static page at `apksim.dev/compatibility/` and a downloadable JSON file. Keep this
independent of the runtime. No accounts, telemetry, APK uploads or plugin installation are needed.

## What readers see

- Show the tested host and CPU, run date in UTC, apksim commit and a link to the workflow run above
  the table. Say when the source is main. Never imply a release was tested from a nearby main commit.
- Start with Linux arm64. A Mac import scan cannot establish a Mac launch. Show other hosts only with
  their own evidence. For an absent combination, say **No run recorded**.
- Search by app or stack. Filter by launch outcome, failure kind and whether a journey needs a contributor.
  Keep row links shareable. Show the sample size and counts for the selected host, with skipped and mixed
  results separate. Never extrapolate a percentage to all Android apps or a whole toolkit.
- Each row has the public app name, stack, launch result, named journeys and next action. Expand for APK
  hash and source, test conditions, outcome of each attempt if known, last comparison with Android and
  related issue. Offer **Report a difference** and **Propose a journey**. Link to existing issues first.
- Use text as well as color. A plain HTML table, dates, results and contribution links must work without
  JavaScript. Enhance with keyboard-accessible filters, a visible result count and a reset action.

### What counts as evidence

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

1. **Collect.** The existing weekly `launch` job uploads `corpus-run-report/corpus-run.json` for 30 days.
   It compares against [expected outcomes](../scripts/corpus-run-baseline.json). A green check can contain
   known failures. A red check can contain a complete, important regression. Use the observed JSON and
   the matching [app list](../scripts/corpus.json) at the run commit. Never render the baseline as live data.
2. **Validate.** For the first version a maintainer selects a full scheduled run of `corpus.yml` from
   upstream main. Record run ID, attempt, full head SHA, job and generation time. Check the report's
   abbreviated `apksim` SHA against that commit, `host` against the job and `seconds` against 15.
   Require one row per expected name and SHA-256, with no extras, duplicates or unknown outcomes.
   Reject truncated reports, runs older than the last import, subsets and reports from forks or other branches. Accept a complete regression even if the
   final comparison failed. A failed build, fetch error or incomplete retry must leave the previous
   snapshot in place. Show skipped apps in a separate collection notice with a link to the failed run.
3. **Reduce.** A small Python importer writes a versioned, deterministic public snapshot. Allow only
   reviewed metadata and typed fields. Derive source links from vetted metadata and run links from
   numeric IDs. Drop `detail`, logs, crash text, paths, screenshots, recordings, raw `gaps` and issue
   bodies. Escape displayed text. Never execute commands or load markup from reports.
4. **Publish.** Initially review each generated snapshot in a small PR. A reviewer regenerates it from
   the run before merging. Keep snapshots outside the web root, for example under
   `docs/compatibility/runs/`. Generate `website/root/compatibility/index.html` and `results.json` from
   those files during the site build, before the root copy. The [site build](../scripts/docs-site.py)
   already copies that directory during `--all-versions`. Add a separate check for generated pages and
   data, since the documentation nav check does not cover them. Deploy with the existing docs workflow.
   Every site rebuild must reproduce the last reviewed snapshot without fetching a CI artifact.
5. **Refresh.** Print the test date and the date the data becomes stale (14 days later) in HTML.
   Use the browser clock to highlight overdue results even if no new deploy happens. Compare only matching hosts, APK hashes, configuration and test
   revisions. A changed build starts a new series. Keep prior results accessible by run. Roll back a
   bad import by reverting its snapshot PR. After two reviewed refreshes, consider automating PR creation
   from trusted scheduled runs. Keep publication review separate from APK execution.

### Proposed public data contract

| Scope | Fields |
|---|---|
| Snapshot | `schemaVersion`, `runId`, `attempt`, `commit`, `generatedUtc`, `host`, `seconds`, `configuration`, `apps[]` |
| App | `id`, `displayName`, `stack`, `apkSha256`, `sourceUrl`, optional `version`, `launch`, `journeys[]`, `issueNumbers[]` |
| Launch | `result`, optional `rerun`, optional `kind` for the retained failure. Preserve the two raw outcomes, derive the display label. |
| Journey | `id`, `revision`, `configuration`, `simulations[]`, `outcome`, optional `failedStep`, optional Android comparison with API, device type, date, result and evidence link |

Use the app ID from the corpus and the digest as build identity. Version names and issue links need
reviewed metadata if missing. Leave unknowns empty. Only attach journeys from the same run and
configuration or show their own provenance separately. Reject unknown schema versions.

## From a community report to a recurring test

1. A contributor [describes one task](../CONTRIBUTING.md#show-one-journey) with synthetic inputs.
   A maintainer checks for duplicates and records the app, host and assertion in the issue. Agree on
   a volunteer and a small first deliverable. A volunteer can hand off by posting the last passing
   step, next command and outstanding question. No one owns exclusive access to an app.
2. Reproduce against the pinned build. Record the Android result when available. Reduce a runtime
   discrepancy to a fixture and link its fix. A missing Android reference stays visible.
3. Reuse [journey steps](replay.md#recording-to-journey-a-test-that-targets-nodes) with stable selectors,
   synthetic data and an end assertion. Keep checkpoints and recordings out of git. Review the allowed
   actions and inputs before CI runs them. For a local check with a prepared journey and APK, run

   ```bash
   python3 scripts/journey.py journey.json --start launch --apk app.apk --xml results.xml -- --no-network
   ```

   Demonstrate a real failure by changing the expected result locally, then restore it. Check repeated
   clean starts. Report differing outcomes. Never turn a timing failure into a pass with an unconditional retry.
4. Add reviewed checks to an advisory weekly job with isolated test data, bounded time and no publishing
   credentials. Map JUnit assertions, start errors and skipped steps separately. Document how to rerun one
   journey. A maintainer reviews flaky cases and build changes before updating any expected result.

## First contributions and acceptance tests

| Work item | Done when |
|---|---|
| Importer and fixtures | A synthetic complete report yields deterministic JSON. Wrong hashes, partial runs, duplicates, untrusted origins and private log markers are caught. A valid red run survives. |
| Static page | A reader can find a failing app, see both outcomes of a mixed run and get to the right issue. Test narrow widths, keyboard, scripts disabled, empty filters and stale data. |
| Publishing | A clean all-versions build contains the page and JSON once at the root. A later docs-only build preserves them. No release is relabeled. |
| Markor, plain Views | Propose saving and reopening a synthetic note. Verify the saved body, including after leaving the editor. |
| Jitsi, React Native | Propose opening Settings offline, checking a stable setting and returning to the home screen. No call or account needed for this target. |
| Fossify Gallery, media | Propose opening a seeded synthetic image and verifying its identity. Document media indexing and permission setup or record the blocker. |
| Mac coverage | Run the same launch contract on a dedicated Mac runner. A Linux success and Mac failure must remain separate and searchable. |

These journey ideas still need testing. Start with the importer and page in parallel
with manual journey reports. Add the first automated journey once its setup is repeatable. Track
coverage by **distinct pinned builds with a checked journey**, regressions reproduced and fixed,
and the age of the last complete run. Review the milestones after two refreshes before adding more infrastructure.
