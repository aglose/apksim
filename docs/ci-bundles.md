# Linking failed tests to their diagnostics from a CI dashboard

A failed test's evidence (screen, UI tree, log, thread dump, recording, repro command) is a failure bundle
(`instrument.py --bundles DIR`, see the instrumented tests page). On a sharded run those are
spread over many jobs. This page is the workflow that gets every shard's bundles up even when its tests failed, the
index that a dashboard links through, and what to do about secrets, permissions and expiry.

## Reusing output directories

Give each job empty directories for `instrument.py --bundles`, `--record-dir` and `--coverage`. Bundles and movies can
share one directory. Keep `--xml`, `--test-outputs` and other files outside those directories. With a container, each
`--bundles-local`, `--record-local` or `--coverage-local` path must name the same directory on the host.

A completed run, even one with test failures, marks each recognized nonempty output directory with `.apksim-instrument`.
The next run can clear and reuse those directories if the artifacts and output types are unchanged. If the runner
leaves partial output, another job holds the directory, or a folder contains older, edited or unrecognized files, it
refuses reuse before starting tests (exit 2). Even a change to a file's permissions or extended attributes can trigger
this check. Choose fresh directories and keep the old evidence for inspection.
On persistent CI workers, use a unique path per job so an upload after a refused run cannot pick up old evidence.

The runner leaves regular `.DS_Store` files at the root and in class folders in place. A `.DS_Store` inside a
test's bundle prevents reuse because the runtime empties the bundle on capture. If that is the only change,
moving the file outside the bundle restores reuse. Unfinished coverage writes
(`.cov.*.tmp`) stay on disk and contribute no counts. Links never qualify for these exceptions.

With `--suites`, each suite has its own directory and receipt. The top-level `index.html` carries its own
receipt in an HTML comment. A rerun needs the original, unchanged page or a free name, a directory that
supports locking and, for a new page, support for hard links. A suite that leaves no report gets no link
to its previous evidence.

## The index

`instrument.py --bundles DIR` writes `DIR/index.json` beside `index.html` (name the machine with `--shard-label NAME`;
the default is `shard-I` with `--shard I`, else `all`). One entry per failed test, and per test with a bundle:

```json
{"schema": "apksim.bundle-index/1", "shard": "shard-0",
 "totals": {"tests": 412, "failed": 1, "indexed": 1},
 "tests": [{"test": "com.example.CheckoutTest#totalShowsTax", "class": "com.example.CheckoutTest",
   "method": "totalShowsTax", "shard": "shard-0", "attempt": 1, "status": "failed", "kind": "assertion",
   "message": "java.lang.AssertionError: Expected 1 node, found 0", "partial": false, "missing": [],
   "bundle": "com.example.CheckoutTest/totalShowsTax-1a2b3c4d",
   "files": {"screen": "com.example.CheckoutTest/totalShowsTax-1a2b3c4d/screen.png",
             "ui_tree": ".../nodes.txt", "windows": ".../windows.txt", "log": ".../logcat.txt",
             "threads": ".../threads.txt", "looper": ".../looper.txt", "failure": ".../failure.txt",
             "repro": ".../repro.sh", "recording": "com.example.CheckoutTest/totalShowsTax-1a2b3c4d.mp4"}}]}
```

- **Key**: `test` + `shard` + `attempt` (`--retry-isolated`: attempt 2 is the first retry; a retry that passes leaves no
  entry, one that fails keeps the last attempt's bundle).
- `kind`: `assertion` (the test failed), `process-died` (apksim's process ended without a result), `timeout`
  (`--test-timeout` or the test's watchdog), `not-run` (its process died before it started).
- **Partial evidence**: a test whose process died has `failure.txt` and `process.txt` (exit status, stderr tail) and
  perhaps `threads.txt` from the watchdog, but no screen or tree. The entry then has `"partial": true` and `missing` names
  what the dashboard should not link (`screen`, `ui_tree`, `log`, `threads`, `failure`). Every path is relative to `DIR`.

`scripts/bundle-index.py ROOT [--base-url URL] [--expect N] [--public]` merges the shards' folders
(`ROOT/<shard folder>/index.json`) into `ROOT/index.json`: paths gain the shard's folder, `--base-url` adds a `urls` map
(`URL/<path>`, percent-encoded), a shard with no `index.json` is listed in `shards` and `problems` and fails the exit status
(as does `--expect N` when fewer than N sent one), so a dashboard never looks complete when it is not. `ROOT/summary.md` is
a table of the failures with links (for a job summary). Run `scripts/bundle-index-check.py` for both an assertion failure
(full evidence) and a process crash (partial) turned into links: it needs no apksim.

## A workflow that keeps the evidence when tests fail (GitHub Actions)

```yaml
jobs:
  tests:
    strategy: { fail-fast: false, matrix: { shard: [0, 1, 2, 3] } }   # fail-fast off: one shard's failure must not cancel the rest
    runs-on: ubuntu-latest
    steps:
      # ... build or download the image, app.apk and test.apk ...
      - name: Run shard
        run: |
          python3 scripts/instrument.py --apksim "docker run --rm -v $PWD/out:/work apksim:ci" app.apk test.apk \
            --isolate --shards 4 --shard ${{ matrix.shard }} --xml out/junit-${{ matrix.shard }}.xml \
            --bundles bundles --bundles-local out/bundles --record failed --record-dir bundles --record-local out/bundles \
            -- --bundles-redact 'Bearer [A-Za-z0-9._-]+' --bundles-redact 'password=\S+'
      - uses: actions/upload-artifact@v4
        if: always()                    # the step above fails when a test does: upload anyway (also when it was cancelled)
        with:
          name: bundles-${{ matrix.shard }}
          path: out/bundles
          if-no-files-found: warn
          retention-days: 7
  index:
    needs: tests
    if: always()                        # runs after failed or cancelled shards, which is when it matters
    runs-on: ubuntu-latest
    permissions: { contents: read, actions: read }
    steps:
      - uses: actions/checkout@v4
      - uses: actions/download-artifact@v4
        with: { pattern: 'bundles-*', path: all }       # one folder per shard: all/bundles-0, all/bundles-1, ...
      - name: Merge the indexes
        # the job summary of a public repository is public: it gets the --public one (no messages, no file links);
        # all/summary.md, with both, is uploaded as a private artifact
        run: |
          rc=0
          python3 scripts/bundle-index.py all --expect 4 || rc=$?
          python3 scripts/bundle-index.py all --expect 4 --public --summary "$GITHUB_STEP_SUMMARY" || true
          exit $rc
      - uses: actions/upload-artifact@v4
        if: always()
        with:
          name: bundle-index
          path: |
            all/index.json
            all/summary.md
          retention-days: 7
```

A dashboard reads the `bundle-index` artifact (or the same file from your artifact store), finds the failed test by
`test` + `shard` + `attempt`, and links each `files` entry (`all/index.json` and `all/summary.md`, which have messages and file names, go to the private artifact; only the `--public` summary goes to the job summary). With GitHub's own artifact pages a file lives inside the shard's
zip, so link to the shard's artifact and give the path within it; with an object store (upload the `all` folder to
`BASE/<run id>/`) `--base-url` makes every file a direct link. Other CIs: any system that keeps a folder per shard
whatever the test step's status (GitLab `artifacts: when: always`, Jenkins `post { always { archiveArtifacts } }`) works the same.

## Redaction, permissions, expiry

- **What a bundle holds**: the screen and UI tree as the app drew them (names, addresses, tokens shown on screen), the
  test's log lines, thread stacks, settings and the launch command. Treat a bundle like the app's own logs.
- **Redaction**: `-- --bundles-redact REGEX` (repeatable) replaces matches in every text file, in `process.txt`, in
  `index.html`'s previews and in `index.json`'s `message`. It cannot reach `screen.png` or recordings: keep secrets off the
  screen in tests (test accounts, fake data) rather than rely on it.
- **Permissions**: upload bundles only as private artifacts of the CI system (readable by people with repository access),
  with the least token the upload needs. Pull requests from forks get no secrets and often no artifact write: have such
  runs upload nothing, or run the tests in a job that a maintainer starts.
- **Expiry**: set `retention-days` as short as the work needs (7 above); a dashboard link to an expired artifact must say
  so, not 404 silently. The index is small: keep it longer than the bundles if history matters.
- **Public places** (a PR comment, a public status page): link only to the run, never to files. `bundle-index.py --public`
  writes a summary with test names, shard, attempt, how it ended and whether the evidence is complete, without messages
  (a message is a line of the failure, which can hold on-screen text) or links. Do not paste screenshots, trees or logs.

Not done: a hosted dashboard (the index is the contract); a bundle for a shard whose job was killed before it ran
`instrument.py`'s end (nothing wrote an index: the merge names it).
