#!/bin/bash
# ci.yml's `visual-diff` job (docs/visual-diff.md): the test app's screens in the Linux image, on main and on a pull
# request, with the same spec: same screens, devices, locales, font scales and appearances, a fixed clock and time zone,
# `--snapshot`'s deterministic drawing.
#   scripts/ci-visual-diff.sh record IMAGE DIR              main: draws the goldens into DIR, with the app and spec they
#                                                           are of, for the pull requests after it (Actions' cache)
#   scripts/ci-visual-diff.sh compare IMAGE DIR MAIN_IMAGE  a pull request: draws them against DIR's, then reports into
#                                                           visual-diff/ and the job summary
# When the pull request changes the spec, DIR's pictures are of another one: main's app is then drawn again with the pull
# request's, in MAIN_IMAGE, so that a change to the spec is not read as a regression. With no DIR (main has drawn none
# yet) every capture is reported as missing.
set -euo pipefail
cd "$(dirname "$0")/.."
SPEC=testapks/composeapp/snapshots/ci.json
APK=testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk
MODE="$1" IMAGE="$2" DIR="$3" MAIN_IMAGE="${4:-}"
record() {  # record IMAGE: DIR/app.apk's screens as DIR/spec.json says; 1 is a capture that failed, reported later as missing
  local rc=0
  rm -rf "$DIR/goldens" && mkdir -p "$DIR/goldens"
  docker run --rm -v "$PWD/$DIR:/work" --entrypoint snapshot.py "$1" spec.json --apk app.apk --goldens goldens --update \
    --out /tmp/record > "$DIR/record.log" 2>&1 || rc=$?  # (in the container: files it writes here are root's)
  [[ "$rc" -le 1 ]] || { cat "$DIR/record.log"; return 1; }
  tail -3 "$DIR/record.log"
}
case "$MODE" in
  record)
    mkdir -p "$DIR"
    cp "$APK" "$DIR/app.apk"
    cp "$SPEC" "$DIR/spec.json"
    record "$IMAGE" ;;
  compare)
    if [[ ! -f "$DIR/spec.json" ]]; then
      echo "::notice::main has drawn no goldens yet: every capture will be reported as having no baseline"
    elif ! cmp -s "$SPEC" "$DIR/spec.json"; then
      echo "the pull request changes $SPEC: drawing main's app with it"
      cp "$SPEC" "$DIR/spec.json"
      docker pull -q "$MAIN_IMAGE"
      record "$MAIN_IMAGE"
    fi
    rm -rf cand && mkdir -p cand/baseline
    if [[ -d "$DIR/goldens" ]]; then cp -R "$DIR/goldens/." cand/baseline/; fi
    cp "$APK" cand/app.apk
    cp "$SPEC" cand/spec.json
    rc=0  # 1 is a capture that differs, which the report below is for
    docker run --rm -v "$PWD/cand:/work" --entrypoint snapshot.py "$IMAGE" spec.json --apk app.apk --goldens baseline --out run \
      > cand/run.log 2>&1 || rc=$?
    [[ "$rc" -le 1 ]] || { cat cand/run.log; exit 1; }
    tail -3 cand/run.log
    rc=0
    python3 scripts/visual-diff.py report cand/run --out visual-diff --title "Visual diff against main" \
      ${VISUAL_DIFF_THRESHOLD:+--fail-threshold "$VISUAL_DIFF_THRESHOLD"} > /dev/null || rc=$?
    { echo "Pictures: the \`visual-diff\` artifact of [this run](${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-})."
      echo; sed 's/(changes\/[^)]*)/(#)/g' visual-diff/report.md; } >> "${GITHUB_STEP_SUMMARY:-/dev/stdout}"
    exit "$rc" ;;
  *) echo "ci-visual-diff.sh: record or compare, not '$MODE'" >&2; exit 2 ;;
esac
