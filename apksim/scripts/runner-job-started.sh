#!/bin/bash
# A self-hosted runner's job-started hook (docs/startup-gate.md, "A self-hosted Mac"): it runs on the runner before
# every job's own steps, outside anything a pull request can change.
# The repository is public, and a fork's pull request may rewrite .github/workflows itself, so the `runs-on` condition
# in a workflow is not what keeps forks off the machine: this is. On a Mac it lets through only two jobs of this repository:
# - startup-gate, for a push, a manual run, or a pull request whose head branch is in this repository. The job was in
#   ci.yml before it had startup-gate.yml, and a run made then can still be started again: both pass;
# - release.yml's package, for such a pull request or a manual run on a branch release/X.Y.Z (a release's candidate, which
#   only somebody who can write to the repository starts). People download what that run packages, so a Mac that takes it
#   must give each job a new virtual machine: one that keeps what other branches' jobs left has no place in a release.
# On Linux: ci.yml's minified, instrument-checks and quick-checks for such a pull request or a pushed tag vX.Y.Z, and release.yml's apks for that
# or such a manual run. A release's test app comes from it, so that machine too must be new for each job.
# On a Linux machine with a file `image-jobs` beside this script, instead of those: ci.yml's linux and linux-minified, for such
# a pull request. They use Docker, which makes a job root there: a virtual machine of their own, new for each job, whose
# host keeps it off the network. A file and not a variable, which a workflow's `env` could set. The hook cannot tell a leg of `linux`
# from another: which ones come is the workflow's choice.
#
# Exiting non-zero is not enough: the runner runs the hook as a step of the job, and a failed step only fails the job,
# so a later step with `if: always()` or `failure()` (or an action's `pre-if`) still runs (actions/runner,
# JobExtension.cs and StepsRunner.cs). A refused job's Runner.Worker is killed instead, so nothing after the hook runs;
# the runner reports the job failed and takes the next one.
#
# Install before the runner first starts: copy it outside the runner's work folder (the job must not be able to rewrite
# it), e.g. to ~/actions-runner-hooks/job-started.sh, and add to the runner's .env (restart the runner after a change):
#   ACTIONS_RUNNER_HOOK_JOB_STARTED=/Users/RUNNER_USER/actions-runner-hooks/job-started.sh
# (on Linux the path starts with /home)
set -u

refuse() {
  echo "self-hosted runner hook: refusing this job: $*" >&2
  local pid=$$ parent target=
  while parent=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' ') && [ -n "$parent" ] && [ "$parent" -gt 1 ]; do
    case "$(ps -o comm= -p "$parent")" in *Runner.Worker) target=$parent; break ;; esac
    pid=$parent
  done
  # No Runner.Worker above the hook (run by hand, or a runner that names it otherwise): end the hook's parent.
  [ -n "$target" ] || target=$PPID
  echo "self-hosted runner hook: ending the job (killing process $target)" >&2
  kill -KILL "$target"
  sleep 5  # the worker is gone long before this
  exit 1
}

[ -n "${GITHUB_REPOSITORY:-}" ] || refuse "GITHUB_REPOSITORY is not set"
[ -r "${GITHUB_EVENT_PATH:-}" ] || refuse "no event payload (GITHUB_EVENT_PATH)"
workflows="$GITHUB_REPOSITORY/.github/workflows"
system="$(uname -s)"
if [ -e "$(dirname "$0")/image-jobs" ]; then system="$system-image"; fi
case "$system:${GITHUB_JOB:-}:${GITHUB_WORKFLOW_REF:-}" in
  "Darwin:startup-gate:$workflows/startup-gate.yml@"* | "Darwin:startup-gate:$workflows/ci.yml@"*) ;;
  "Darwin:package:$workflows/release.yml@"* | "Linux:apks:$workflows/release.yml@"* | \
  "Linux:minified:$workflows/ci.yml@"* | "Linux:instrument-checks:$workflows/ci.yml@"* | "Linux:quick-checks:$workflows/ci.yml@"*)
    case "${GITHUB_EVENT_NAME:-}:$GITHUB_JOB" in
      pull_request:* | workflow_dispatch:package | workflow_dispatch:apks | \
      push:minified | push:instrument-checks | push:quick-checks) ;;
      *) refuse "$GITHUB_JOB does not run here for '${GITHUB_EVENT_NAME:-}'" ;;
    esac ;;
  "Linux-image:linux:$workflows/ci.yml@"* | "Linux-image:linux-minified:$workflows/ci.yml@"*)
    [ "${GITHUB_EVENT_NAME:-}" = pull_request ] || refuse "$GITHUB_JOB does not run here for '${GITHUB_EVENT_NAME:-}'" ;;
  *) refuse "job '${GITHUB_JOB:-}' of '${GITHUB_WORKFLOW_REF:-}' is not one of this machine's" ;;
esac

# The event payload is GitHub's, not the workflow's: a fork cannot change who the head repository is.
/usr/bin/python3 -I - "$GITHUB_EVENT_PATH" "$GITHUB_REPOSITORY" "${GITHUB_EVENT_NAME:-}" "$GITHUB_JOB" <<'EOF' || refuse "(the reason is above)"
import json, re, sys
path, repo, event, job = sys.argv[1:]
payload = json.load(open(path))
def refuse(why):
    print(f"self-hosted runner hook: {why}", file=sys.stderr)
    sys.exit(1)
if payload.get("repository", {}).get("full_name") != repo:
    refuse("the event is not this repository's")
if job in ("package", "apks") and event == "workflow_dispatch" and not re.fullmatch(
        r"refs/heads/release/[0-9]+\.[0-9]+\.[0-9]+", payload.get("ref") or ""):
    refuse(f"{job} by hand is for a branch release/X.Y.Z, not {payload.get('ref')}")
if job in ("minified", "instrument-checks", "quick-checks") and event == "push" and not re.fullmatch(
        r"refs/tags/v[0-9]+\.[0-9]+\.[0-9]+", payload.get("ref") or ""):
    refuse(f"{job} of a push is for a tag vX.Y.Z, not {payload.get('ref')}")
if event in ("push", "workflow_dispatch"):
    sys.exit(0)
if event == "pull_request":
    head = ((payload.get("pull_request") or {}).get("head") or {}).get("repo") or {}
    if head.get("full_name") == repo:
        sys.exit(0)
    refuse(f"the pull request's head is in {head.get('full_name') or 'a deleted repository'}, not {repo}")
refuse(f"event '{event}' is not push, workflow_dispatch or pull_request")
EOF
echo "self-hosted runner hook: $GITHUB_EVENT_NAME of $GITHUB_REPOSITORY, $GITHUB_JOB: allowed"
