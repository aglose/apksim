#!/bin/bash
# One of ci.yml's `linux` legs: which checks share a runner. Each leg is a set of parts of scripts/ci-smoke.sh and
# scripts/ci-tests.sh, side by side where they do not compare times, and packed so that every leg takes about as long as
# the others (docs/internals/scripts-docs-ci.md "How long a pull request waits"). Every part must be in a leg:
# `scripts/ci-leg.sh --check` (a quick check) says which is not, and compares the legs with ci.yml's.
#   scripts/ci-leg.sh LEG [IMAGE]     a leg of `leg` below; IMAGE defaults to apksim:ci
# The `testapp` artifact's APKs must be in place, adb on the PATH, and SHIPPED_IMAGE the image without filled caches.
# `flutter` needs the `flutter-fixture` artifact in work/flutter-fixture too (testapks/flutter-fixture/build.sh release).
set -euo pipefail
cd "$(dirname "$0")/.."
APKS=testapks/composeapp
smoke() {  # smoke PART...: ci-smoke.sh's parts, their files in smoke/ (the first PART's name)
  SMOKE_PARTS="$*" scripts/ci-smoke.sh "$IMAGE" $APKS/app/build/outputs/apk/debug/app-debug.apk "smoke/$1" \
    $APKS/uiserver/build/outputs/apk/debug/uiserver-debug.apk
}
tests() { scripts/ci-tests.sh "$IMAGE" "$@"; }  # tests PART...: ci-tests.sh's
tools() { tests tools; }
device() { smoke device; }
sweep() { CRAWL_PARALLEL=4 smoke sweep; }
bisect() { smoke bisect; }
minified() { smoke minified; }
wear() { smoke wear; }
leg() {
  case "$1" in
    app) smoke app; tests observer ;;
    timing) smoke timing ;;
    serve) smoke serve ;;
    replay) smoke replay ;;
    crawl) CRAWL_PARALLEL=4 smoke crawl evidence ;;
    sweep) run_lanes sweep::sweep bisect::bisect ;;
    suites) tests suites ;;
    options) tests options ;;
    tools) run_lanes tools::tools device::device ;;
    minified) run_lanes minified::minified wear::wear; smoke share ;;  # share: alone, after them
    flutter) smoke flutter ;;
    *) echo "ci-leg.sh: no leg '$1'" >&2; exit 2 ;;
  esac
}

if [[ "${1:-}" == --check ]]; then
  # What the legs reach, by running each with `smoke` and `tests` saying what they were asked for.
  legs="$(declare -f leg | sed -nE 's/^ +([a-z]+)\)$/\1/p' | sort)" missing=0
  covered="$(
    smoke() { printf '%s\n' "$@"; }
    tests() { printf '%s\n' "$@"; }
    run_lanes() { local lane; for lane in "$@"; do ${lane#*::}; done; }
    for l in $legs; do leg "$l"; done | sort -u)"
  parts="$(grep -E '^if part [a-z]+( \|\| part [a-z]+)*; then$' scripts/ci-smoke.sh | grep -oE 'part [a-z]+' | cut -d' ' -f2)
    $(sed -nE 's/^    ([a-z|]+)\) "\$part".*/\1/p' scripts/ci-tests.sh | tr '|' ' ')"
  for p in $parts; do
    grep -qx "$p" <<<"$covered" || { echo "ci-leg.sh: no leg runs the part '$p' of ci-smoke.sh or ci-tests.sh" >&2; missing=1; }
  done
  # The `linux` job's matrix, and the leg a job of its own names (`linux-minified`, `linux-flutter`).
  ci_legs="$({
    grep -qF 'leg: ${{ fromJSON(needs.build.outputs.legs) }}' ../.github/workflows/ci.yml && python3 scripts/ci-pr.py all
    sed -nE 's/^ +scripts\/ci-leg\.sh ([a-z]+)([[:space:]].*)?$/\1/p' ../.github/workflows/ci.yml
  } | sort)"
  [[ -n "$legs" && "$ci_legs" == "$legs" ]] \
    || { echo "ci-leg.sh: ci.yml runs the legs" $ci_legs "but there are" $legs >&2; missing=1; }
  # All `linux-arm64` legs need `flutter-apk`: in `linux-flutter`'s queue it would hold them for other pull requests' turns.
  queue() { sed -nE "/^  $1:\$/,/^    steps:\$/s/^ +group: *(.*)\$/\1/p" ../.github/workflows/ci.yml; }
  [[ -n "$(queue linux-arm64)" && -z "$(queue flutter-apk)" ]] \
    || { echo "ci-leg.sh: in ci.yml linux-arm64 must have a queue, and flutter-apk, which its legs need, none" >&2; missing=1; }
  # shellcheck disable=SC2086  # words
  [[ "$missing" == 0 ]] && echo "every part has a leg:" $parts
  exit "$missing"
fi
LEG="${1:?usage: scripts/ci-leg.sh LEG [IMAGE]}" IMAGE="${2:-apksim:ci}"
export SMOKE_MINIFIED=required SMOKE_WEAR=required SMOKE_FLUTTER=required SMOKE_WEBRTC=required GAPS_CHECK=strict
OUT=smoke; mkdir -p "$OUT"
rm -f "$OUT"/*/.lane-*-done
. scripts/ci-lanes.sh  # run_lanes
leg "$LEG"
