# Verifying a network-dependent bug fix in CI

A bug that depends on what a server said is hard to check twice: the server changes, and the fixed build and the
broken one may not even get the same answer. This recipe replays one recording, with its recorded responses and
nothing else, on the base APK and on the pull request's APK, and checks one thing you chose: the bug shows on the
base and is gone on the PR. It is [bug-to-pr.md](bug-to-pr.md)'s `verify` step with `--hermetic`, plus a place to
keep the recording safely.

## What you need

- A recording (`.apkrec`) of the bug made on the base build with the screen and network channels (`--rec all`).
  Record it against a **sanitized fixture**: a test account on a staging server, or a local fixture server reached
  through `--network-host NAME=127.0.0.1:PORT`, never a real person's data.
- The base APK and the pull request's APK, signed with the same key.

## The command

```bash
scripts/pr-evidence.py verify bug.apkrec --base app-base.apk --new app-pr.apk \
    --out evidence/verify --hermetic
```

Both builds replay the same recorded user actions side by side. Every request is answered by the engine from the
recording (`--network replay`; nothing leaves the process), so CI needs no network access at all and may run with
it blocked. `--hermetic` makes the run refuse to guess:

| Status | Meaning | Exit |
|---|---|---|
| **PASS** | the base shows the recorded behaviour and the new build does not | 0 |
| **FAIL** | the base showed the recorded behaviour and the new build still does, or crashes | 1 |
| **BASELINE NOT REPRODUCED** | the base build does not show what was recorded: nothing can be said about the change; fix the recording or its launch options, this is not a failed fix | 1 |
| **INCONCLUSIVE** | a request had no recorded answer (the recording is incomplete for this build, or it is too big to store), or the recording has no network channel; the replay is not a comparison | 2 |
| **NOT RUN** | a replay could not run (another signing key, no finished report) | 2 |

An unmatched request is answered `599` and listed; it is never sent to a live service. Treat INCONCLUSIVE as a
failed job that asks for a better recording, and BASELINE NOT REPRODUCED as a separate result in the report, not a
red mark against the change.

## Choosing the observable

The verdict is "the screens differ first at step N". Pick the recording so that the one thing that differs is the
failure: it ends where the bug shows (an error banner, an empty list, a crash). A recording that ends in a crash
passes when the base crashes and the new build plays the steps to the end. Anything else on screen that is real
time (a clock with seconds) differs on every replay and will hide or fake the result: avoid it in the recording.

## GitHub Actions sketch

```yaml
verify-bug:
  runs-on: ubuntu-latest
  steps:
    - uses: actions/checkout@v4
    - name: Fetch the recording and the base APK
      run: ./fetch-evidence.sh            # your own: from a private artifact store, never from the repository
    - name: Replay on both builds, no network
      run: |
        docker run --rm --network none -v "$PWD:/w" -w /w --entrypoint pr-evidence.py \
          ghcr.io/aglose/apksim:latest verify bug.apkrec --base base.apk --new pr.apk \
          --out evidence/verify --hermetic
    - name: Publish the verdict
      if: always()
      run: cat evidence/verify/verdict.md >> "$GITHUB_STEP_SUMMARY"
```

`--network none` gives the job proof that nothing can be contacted; the replay does not need it. Adjust the image
name and how the files arrive to your setup.

## What is published, and what is not

`verdict.md` is for a pull request page: it lists the requests, status and the first differing step. It strips query
strings and credentials from URLs, and replaces path segments that look like identifiers or tokens with `…`. It
shows no response bodies or headers. The pictures (`evidence/verify/new/points/`) are screenshots of the replayed
app: look at them before you publish them.

## Handling recordings safely

- A recording holds the app's request and response bodies, its data folder at the checkpoint, and screenshots. Treat
  it like a credential file: it does not go into the repository, a public artifact or a comment.
- `--network record` redacts `Authorization`, `Cookie`, `Set-Cookie` and the headers `--network-redact` names, but not
  bodies. Record only against fixtures whose bodies hold nothing real.
- Keep recordings in private storage with the same access as the repository's secrets; upload only `verdict.md` and
  pictures you have looked at.
- A recording is tied to the build it was made on; re-record when the app's requests change, or the run becomes
  INCONCLUSIVE.

Hosted evidence, the screen walk and the pull request comment (`run`, `comment`) are in [bug-to-pr.md](bug-to-pr.md).
