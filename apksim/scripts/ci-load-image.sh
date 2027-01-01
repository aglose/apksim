#!/bin/bash
# Puts the image a CI job checks in this machine's Docker, under two names:
#   apksim:shipped  the image as released: a container's first launch translates the APK's classes.
#   apksim:ci       the same with the test APKs' classes translated already, as a machine that ran the app before has
#                   them. Every container starts from the image, so without this each of a leg's ~50 launches spends 6 CPU
#                   seconds on the same translation, which class-cache-fill-check.sh and dex-cache-check.sh cover.
#   scripts/ci-load-image.sh [--shipped] [--testapp] --artifact NAME   that artifact of this workflow run (image.tar.zst and
#                   classes.tar.zst, which docker-build.sh --save and --classes wrote), read into Docker as it downloads
#                   (ci-fetch-artifact.py; GH_TOKEN)
#   scripts/ci-load-image.sh [--shipped] DIR               the two files, already here
#   scripts/ci-load-image.sh [--shipped] --image IMAGE     an image that is here already (a release's, pulled): its classes
#                   are translated now, from the test APKs under testapks/composeapp
# --shipped makes only the first. --testapp fetches the `testapp` artifact into testapks/composeapp meanwhile: before it, in
# a step of its own, it took 2 to 40 s.
set -euo pipefail
usage="usage: ci-load-image.sh [--shipped] [--testapp] --artifact NAME | DIR | --image IMAGE"
SHIPPED_ONLY="" WANT_TESTAPP="" IMAGE="" testapp="" cid=""
cleanup() {
  local rc=$?
  trap - EXIT INT TERM
  if [[ -n "$testapp" ]]; then
    kill "$testapp" 2>/dev/null || true
    wait "$testapp" 2>/dev/null || true
    testapp=""
  fi
  if [[ -n "$cid" ]]; then
    docker rm -f "$cid" >/dev/null 2>&1 || true
    cid=""
  fi
  exit "$rc"
}
wait_testapp() {
  [[ -z "$testapp" ]] && return 0
  local rc=0
  wait "$testapp" || rc=$?
  testapp=""
  return "$rc"
}
while [[ $# -gt 0 ]]; do
  case "$1" in
    --shipped) SHIPPED_ONLY=1; shift ;;
    --testapp) WANT_TESTAPP=1; shift ;;
    *) break ;;
  esac
done
case "${1:?$usage}" in
  --artifact) NAME="${2:?$usage}"; file() { "$(dirname "$0")/ci-fetch-artifact.py" "$NAME" "$1"; } ;;
  --image) IMAGE="${2:?$usage}" ;;
  *) DIR="$1"; file() { cat "$DIR/$1"; } ;;
esac
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ -n "$WANT_TESTAPP" ]]; then
  "$(dirname "$0")/ci-fetch-artifact.py" testapp --into "$(dirname "$0")/../testapks/composeapp" & testapp=$!
fi
command -v zstd >/dev/null || { sudo apt-get update -q && sudo apt-get install -y -q zstd; }
if [[ -z "$IMAGE" ]]; then
  loaded="$(file image.tar.zst | zstd -dc | docker load)"  # "Loaded image: NAME"
  IMAGE="$(sed -n 's/^Loaded image: //p' <<<"$loaded")"
  [[ -n "$IMAGE" ]] || { echo "ci-load-image.sh: no image was loaded: $loaded" >&2; exit 1; }
  classes() { file classes.tar.zst | zstd -dc; }
else
  classes() {  # as the Dockerfile's `ci-classes`
    local apks rc=0
    apks="$(mktemp -d)"
    # shellcheck disable=SC2064  # expand now: `apks` is local and unset by EXIT
    trap "rm -rf $(printf %q "$apks")" EXIT
    "$(dirname "$0")/ci-class-apks.sh" "$apks" || { rc=$?; rm -rf "$apks"; return "$rc"; }
    docker run --rm -v "$apks:/apks:ro" --entrypoint bash apksim:shipped -c '
      for apk in /apks/*.apk; do
        case "$apk" in *-androidTest.apk) continue ;; esac
        test="${apk%.apk}-androidTest.apk"; [ -e "$test" ] || test=
        APKSIM_STANDBY=0 apksim --prepare "$apk" $test >&2 || exit 1
      done
      tar -C /opt/apksim/work/cache -cf - classes' || { rc=$?; rm -rf "$apks"; return "$rc"; }
    rm -rf "$apks"
  }
fi
docker tag "$IMAGE" apksim:shipped
if [[ -n "$SHIPPED_ONLY" ]]; then
  wait_testapp
  exit 0
fi
cid="$(docker create apksim:shipped)"
classes | docker cp - "$cid:/opt/apksim/work/cache/"
docker commit "$cid" apksim:ci >/dev/null
docker rm "$cid" >/dev/null
cid=""
docker run --rm --entrypoint bash apksim:ci -c '
  n=$(ls /opt/apksim/work/cache/classes/*/*.pack 2>/dev/null | wc -l)
  echo "apksim:ci: $n class packs"; [ "$n" -gt 0 ]'
wait_testapp
