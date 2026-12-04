#!/bin/bash
# Waits until this workflow run has the artifact NAME, so that a job can start before the job that uploads it ends:
# release.yml's image and package jobs build the runtime while `apks` builds the test app, then wait here for it
# (a job's `needs` would start them only after `apks`, ~1.5 min later).
# Fails when JOB, the job that uploads NAME, ends without it, or after TIMEOUT seconds (default 1800).
# Needs GH_TOKEN (actions: read); GitHub Actions sets GITHUB_REPOSITORY and GITHUB_RUN_ID.
# Usage: scripts/ci-wait-artifact.sh NAME JOB [TIMEOUT]
set -euo pipefail
usage="usage: ci-wait-artifact.sh NAME JOB [TIMEOUT]"
NAME="${1:?$usage}" JOB="${2:?$usage}" LIMIT="${3:-1800}"
RUN="repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
# A failed API call (GitHub has the odd 5xx) counts as "not yet": the next round asks again.
have() { [ "$(gh api "$RUN/artifacts?name=$NAME" --jq '[.artifacts[] | select(.expired | not)] | length' 2>/dev/null || echo 0)" -gt 0 ]; }
done_ok=0
while ! have; do
  state="$(gh api "$RUN/jobs?filter=latest&per_page=100" --jq ".jobs[] | select(.name == \"$JOB\") | \"\(.status) \(.conclusion)\"" || echo unknown)"
  case "$state" in
    "completed success")
      # It uploads as its last step: give the listing a moment, then give up.
      done_ok=$((done_ok + 1))
      [ "$done_ok" -lt 3 ] || { echo "ci-wait-artifact.sh: $JOB succeeded without uploading $NAME" >&2; exit 1; } ;;
    completed*) echo "ci-wait-artifact.sh: $JOB ended ($state) without $NAME" >&2; exit 1 ;;
    "") echo "ci-wait-artifact.sh: this run has no job $JOB" >&2; exit 1 ;;
  esac
  [ "$SECONDS" -lt "$LIMIT" ] || { echo "ci-wait-artifact.sh: no $NAME after $LIMIT s" >&2; exit 1; }
  sleep 10
done
echo "$NAME is ready (waited $SECONDS s)"
