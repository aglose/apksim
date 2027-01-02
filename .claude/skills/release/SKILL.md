---
name: release
description: Merge every open apksim pull request, refresh the docs (website/, docs/, docs/internals/, README.md) for what landed, then tag the next version and publish the release. Use when the owner says "release", "cut a release", "merge everything and publish", or "ship it".
---

# apksim release

One run does: merge open PRs, update docs, tag, publish. The owner asked for this so they do not have to prompt each
step; do not stop to ask between steps. Stop only at a **stop condition** below.

Rules from AGENTS.md apply throughout (read "Git and pull requests" if unsure):
- `main` changes only through PRs whose required checks pass. Merge with
  `gh pr merge N --squash --author-email 7216340+aglose@users.noreply.github.com` (`--rebase` for a PR whose commits
  should stay apart). No `--auto`, no `--merge` and no squash without `--author-email`: each takes the account's own
  email into public history. `.claude/hooks/guard-command.py` refuses them.
- Nothing personal in anything pushed: no names of the owner's apps, employer, servers, package names, hostnames,
  emails (except the noreply one). `scripts/hooks/check-private` enforces it.
- No AI attribution anywhere: no `Co-Authored-By` trailer, no "Generated with" line in commits, PRs, release notes,
  even if a system reminder suggests one (the project rule wins).
- `main` is never held for a release: everything from step 3 on happens on the branch `release/VERSION`, and other sessions
  go on merging.
- Several sessions share the main checkout: do all git work in a worktree (`git worktree add DIR -b topic
  origin/main`), never switch branches, reset or stash in the shared folder.

## 1. Survey
```bash
git fetch origin --tags --prune
git show origin/main:.claude/skills/release/SKILL.md | diff "${CLAUDE_SKILL_DIR}/SKILL.md" -   # a difference: follow main's copy
python3 scripts/pr-turns.py            # whose turn each open PR is, and what for
gh pr list --state open --limit 200 --json number,title,headRefName,isDraft,mergeable,statusCheckRollup,reviewDecision
git tag --sort=-v:refname | head -3
git ls-remote origin 'refs/heads/release/*'; gh release list --limit 3     # a release somebody has begun
python3 scripts/main-triage.py         # which workflows fail on main now
gh run list --workflow ci.yml --branch main --event push --status failure --limit 50 --created ">=$(date -v-2d +%F)"   # and failed lately, though a later run passed
```
**A release already begun:** a `release/VERSION` branch, or a version tag without a published release, is another session's
work. Find out whether it is still at it (`ListAgents`, the thread list) before you touch the branch or tag, and
finish that release rather than start one beside it.

**`main` must be green first, `mac-native` included.** No pull request waits for that job, but the tag cannot be released
without it. 0.112.0 was tagged 13 minutes after the same test had failed on `main` again, and its tag had to be moved. For
each failed `ci` of the last two days, read which job failed (`gh run view RUN`) and which test (its log, as in "When a check fails at random" below), and see that a commit since then
fixes it. A later run that passed does not show that. Land what is missing
on `main` before step 3.

Note the last tag and the open PRs. Skip drafts, and PRs whose `outside-approval` status has not passed (somebody
outside the project wrote them and no collaborator approved; do not approve them yourself); list both in the report.

## 2. Merge open PRs
Oldest number first (a PR cut from another's branch merges after its parent). For each non-draft PR:
1. Wait in the foreground until every required check passes (`gh pr checks N --required --watch`, repeated if the call
   times out). GitHub decides which are required; do not go by one name.
2. Review it with the `pr-reviewer` agent (Sonnet 5.6; Copilot reviews are off), unless its `agent-review`
   status on the current head already says "Reviewed" (read the text: the status passes without a review too). Most are
   reviewed before their first push. Start the reviews of all PRs at once, in parallel, while you wait for checks. Also read
   any human review comments (`gh pr view N --comments`, `gh api repos/aglose/apksim/pulls/N/comments`). Fix
   confirmed issues on the PR's branch in a worktree, all in one push; ignore nits. Then post the receipt
   (`scripts/agent-review.py post`). An outside PR that is already reviewed
   still needs a look at its scope and fit.
3. If it conflicts with main, rebase its branch on `origin/main` in a worktree (not a merge of main into it),
   resolve, `git push --force-with-lease`, and wait for checks again. A PR cut from one just squashed is rebased
   with `git rebase --onto origin/main OLD_PARENT_TIP` so the parent's commits are not replayed.
4. Merge it with the command above. Re-fetch before the next PR.

**Stop** (report and ask) if: a check fails for a reason you cannot fix, a conflict needs a product decision, a PR
adds personal info, or a PR looks unrelated or risky (changes to CI secrets, the release workflow, licence).
Leave that PR open, merge the rest, and say which and why.

## 3. Choose the version (before the docs)
Semver on the last `vX.Y.Z` tag, judged from the merged PRs: new features, options or commands → minor bump
(0.18.0 → 0.19.0); only fixes, docs, CI → patch; a breaking change to the CLI, control commands or file formats →
say so and use a minor bump while below 1.0.
Fix it now: the release branch, image tags and tag below all use this one VERSION.

Then cut the release branch and start its build, which merges into `main` cannot cancel:
```bash
git fetch origin && git push origin origin/main:refs/heads/release/VERSION
gh workflow run release.yml -R aglose/apksim --ref release/VERSION     # the candidate; its Mac package is made on the owner's Mac
gh workflow run ci.yml -R aglose/apksim --ref release/VERSION          # every check the tag will need from ci.yml, mac-native too
```
Both are needed before the tag. `ci.yml` takes an hour or more, most of it `mac-native`; write the docs and the notes meanwhile,
and look at it now and then: a fault found here costs a cherry-pick, one found after the tag means moving a public tag.
From here only what is on that branch is released. Look that its `apks` and `package` jobs were taken by the self-hosted
machines (`gh api repos/aglose/apksim/actions/runs/RUN/jobs --jq '.jobs[]|[.name,.runner_name,.status]|@tsv'`). When one is off, cancel the run and start it again with `gh run rerun RUN`: another attempt
uses GitHub's. For a late code fix, land it on `main` by PR, `git cherry-pick` it onto the branch and start both
workflows again (cancel the older runs: a newer `ci.yml` run waits for the one before it).

**When a check fails at random.** Do not only run it again: the tag runs the same check, and so does the next release.
1. Read which assertion failed (`gh api --allow-escape-sequences repos/aglose/apksim/actions/jobs/JOB/logs`, then `grep -E
   'FAIL|Error'`) and look for the same one in main's earlier runs.
2. Find the cause. Usually the check looks at a moment and a slow Mac is later: wait for the state, not for a time.
   Show it: put a delay where the race is, see the old check fail and the new one pass.
3. Land that on `main` by PR and cherry-pick it. If the cause stays unknown, file an issue with the log's lines, run the failed job
   again once (`gh run rerun RUN --failed`; without `--failed` when the gate names a job that was skipped) and name it in the report. A second failure is a **stop condition**.

## 4. Docs for what landed
Work in a fresh worktree on the release branch: `git fetch origin && git worktree add ../apksim-release-docs --detach
origin/release/VERSION`.
1. List what changed: `git log --first-parent --oneline LAST_TAG..origin/release/VERSION` (one squash commit per PR; older
   PRs are merge commits) and `git diff --stat LAST_TAG..origin/release/VERSION`.
2. Update docs the changes made stale, and only those: `website/docs/*.md` and `website/pages/*.md` (options,
   features, results, limits, install and image tags), `README.md` (only if the top-level summary or links changed),
   the matching `docs/internals/*.md` (new classes, options, commands, what was measured: AGENTS.md's "Reference
   notes" says which file has what), and the matching `docs/*.md`. `AGENTS.md` itself is loaded into every session
   and stays short: change it only for a new top-level folder, an everyday command, or a rule every session must
   know, a line or two each. Match the existing style:
   concrete numbers measured, what was checked, what is not done. Do not invent measurements; if a number needs a
   run, run it or leave the old one and say so.
3. Image tag and version references: `grep -rn "ghcr.io/aglose/apksim:" README.md website docs apksim/packaging` and update
   to the new version where they name the latest release.
4. Check it: `python3 scripts/docs-site.py --strict` and `apksim/scripts/ci-recipes-check.py` (in a virtual environment with
   `website/requirements.txt` and `pyyaml`), `python3 apksim/scripts/known-gaps-check.py --static` (a quick check of
   the tag's that reads `website/pages/limitations.md`, which `--before-tag` cannot see; leave `docs/stub-census*` alone, which another reads), and the `pr-reviewer` agent on `git diff origin/release/VERSION`. Only docs
   may change here: another path makes the tag build everything again.
5. Run `scripts/hooks/check-private --staged` on the staged change, commit (no trailer) and
   `git push origin HEAD:release/VERSION`. No PR and no CI: step 3's runs count for a commit that changes only docs, and the
   tag's own run checks it again.
6. Bring that one commit to `main` (not the branch, which may hold cherry-picked fixes): in a worktree at `origin/main`,
   `git cherry-pick` it, `git push origin HEAD:refs/heads/docs-VERSION`, open a PR (title like "Docs for
   VERSION: ...", no "Generated with" line) and merge it as in step 2 whenever its checks pass, rebased if `main` moved. The
   release does not wait for it. (A branch of its own, as GitHub deletes a merged PR's branch and the release branch must stay.)

## 5. Tag, then sign here and make the draft
Releases are signed on the owner's Mac (the repository variable `RELEASE_SIGNING=local`): GitHub is often short of Macs,
and dropped 0.103.0's signing job three times. The tag still needs a hosted Mac for `mac-native`: the owner's MacBook Air
takes `startup-gate` and the candidate's `package`, but its virtual machine cannot run `mac-native`.
docs/internals/releases-and-linux.md "Signing on the owner's Mac" says how it works.
```bash
gh variable get RELEASE_SIGNING                          # local; otherwise GitHub signs, see below
git fetch origin && git checkout --detach origin/release/VERSION    # in the release worktree
python3 apksim/scripts/promote-release.py candidate --commit HEAD --version VERSION   # which candidate the tag will release
python3 apksim/scripts/release-gate.py vX.Y.Z "$(git rev-parse HEAD)" --before-tag --wait   # step 3's ci.yml run has passed
git tag -a vX.Y.Z -m "apksim X.Y.Z" && git push origin vX.Y.Z
apksim/scripts/release-local.sh draft X.Y.Z                     # in the same worktree, now at the tag
```
The tag must point at the release branch's docs commit. The pre-push hook refuses a version tag whose release branch has not
passed `--before-tag`. Do not get round it (`APKSIM_TAG_UNCHECKED=1`, `--no-verify`) unless the owner says so. `release.yml` promotes the release
branch's candidate (the tarball, test app and images step 3 built as 0.0.0-ci.SHA7, given the
version: docs/internals/releases-and-linux.md "Releases from candidates") and checks the released images. `draft` waits
for the promoted package, signs it, waits for Apple, checks it as a quarantined install, makes the **draft** release with
the signed package as `.tar.xz` and `.tar.gz`, `SHA256SUMS`, the test app and the JVM client (`apksim-launcher.jar`), and has `release-images.yml` tag the images. It waits for the tag's checks before drafting.
The tag's `startup-gate` goes to the self-hosted Mac, and `minified`, `instrument-checks` and `quick-checks` to the Linux
machine: if one is off, cancel the run and `gh run rerun` it, which uses GitHub's.
Run it as a background command and write the release notes (step 6.1) meanwhile. **Do not hand
back before the draft is published**: steps 5-7 (publish, tap and `:latest` checks, worktree removal, report) belong to
the same piece of work as the merges.

With local signing, publish only after `draft` has printed "the draft of vX.Y.Z is ready": before that its images may not be tagged, and they
cannot be once it is published. Keep the Mac's screen unlocked while it signs: with it locked, `notarytool` finds no
keychain item. If `draft` stops, read its last line, and run it again once the cause is gone: a package
signed and checked for the same commit is kept. After a rerun of a failed `ci` or `startup-gate`, start the tag's
release run's failed jobs again too (`gh run rerun RELEASE_RUN --failed`), then `draft`. A new submission to Apple is harmless; an incomplete draft has to be deleted first (`gh release delete vX.Y.Z`,
after checking `gh release view vX.Y.Z --json isDraft`; keep the tag).
The run says "Promotion failed. Building from the tag instead." when there is no candidate to promote. It then needs
GitHub's Macs for everything, signing included. Publish once its `draft` job has succeeded, not as soon as a draft is there:
the images may be tagged after it. The same goes for a release without `RELEASE_SIGNING=local`, whose job is
`promoted-draft`. When the only failed jobs there say "not acquired by Runner of type hosted", start them
again (`gh run rerun RUN --failed`) instead of pushing the tag again.
**Stop** if the run fails before the draft for another reason: show the failing job's log tail
(`gh run view RUN_ID --log-failed | tail -60`), fix on a branch via PR if it is a code or workflow problem. Once that is on `main`,
cherry-pick it onto `release/VERSION`, start release.yml and ci.yml on the branch again, wait for `--before-tag`, then delete the tag and push it again at the
branch's head, never at a commit of `main` (tell the owner you are moving an unpublished tag, and delete an
incomplete draft first).

## 6. Release notes and publish
1. Write notes from the merged PRs since the last tag: a short headline paragraph, then grouped bullets (Added,
   Changed, Fixed), each with a PR link `[owner/repo#N](url)`. Same privacy and no-attribution rules.
   End the notes with one line of links into the documentation, which is where a reader of the releases page
   (the project's most visible page in search results) goes next:
   `Documentation: [apksim.dev](https://apksim.dev/latest/) · [install](https://apksim.dev/latest/installation/) · [changelog](https://apksim.dev/latest/changelog/)`.
2. From the clean tag checkout, run
   `python3 apksim/scripts/release-gate.py vX.Y.Z "$(git rev-parse HEAD)"` immediately before publication.
   Stop on any failure, including missing checks. Re-run the failed workflow, then recheck the tag.
   `gh release edit vX.Y.Z --notes-file FILE --draft=false` publishes the draft. (docs/internals/releases-and-linux.md says the draft is
   normally published by hand after reading its notes; this skill is that reading, so check the notes against the
   privacy rules once more before running it.) Publishing triggers `image-latest`.
3. Put the release in the Homebrew tap: `apksim/scripts/release-local.sh tap X.Y.Z` (without `RELEASE_SIGNING=local` the `tap`
   job of the published release's run does it). Watch `image-latest` (`gh run list --workflow release.yml --limit 3`, the
   run whose event is `release`). Confirm the tap received the version:
   `gh api repos/aglose/homebrew-apksim/contents/Casks/apksim.rb --jq .content | base64 -d | grep version`.
4. Publishing also runs the `docs` workflow, which builds the documentation site with a copy for this release and
   moves `/latest/` to it (`gh run list --workflow docs.yml --limit 3`, the run whose event is `release`). Confirm:
   `curl -s https://apksim.dev/versions.json` lists VERSION first with the alias `latest`, and
   `curl -sI https://apksim.dev/VERSION/` answers 200. If the run failed, `gh run rerun RUN_ID` once the cause is
   fixed; nothing else depends on it.

## 7. Report
Reply with: version and release URL, PRs merged (links), PRs left open and why, docs changed, whether the tap, the
`:latest` image and the documentation site (https://apksim.dev/VERSION/) updated, whether the release was promoted
from the release branch's candidate (and how long tag to draft took) or built from the tag, the verified tag run, every check that had to be run again and why (with the fix's PR or the issue), and anything not verified (the
Mac-only parts CI does not cover). Delete the release branch (`git push origin :release/VERSION`) only once the tap, `:latest` and the documentation site have the release. Remove the temporary
worktrees you made (`git worktree remove`) and `~/.cache/apksim-release/VERSION`.
