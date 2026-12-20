#!/bin/bash
# Code an app loads at run time is translated once, not once a launch (ClassCache.atRunTime): two launches of the same
# DexLoadingTest tests on one state folder, where the first translates the plugin's classes and the second none, with
# the same results. One of the tests replaces a class of the app from a file put ahead of it (a hot fix), which must hold
# on the second launch too, when the class is among those the launch would load ahead (ReplacedClasses). And a run that
# loads no code opens no cache for it.
#   scripts/dex-cache-check.sh APP.apk TEST.apk OUT [IMAGE]
# Without IMAGE: ./apksim on this Mac. With IMAGE: the Linux image, a container per launch, the cache on a volume in OUT.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$1" TEST="$2" OUT="$(mkdir -p "$3" && cd "$3" && pwd)" IMAGE="${4:-}"
T=dev.apksim.composeapp
CODE="$T.DexLoadingTest#dexClassLoaderLoadsAnApk,$T.DexLoadingTest#filesPutFirstReplaceClasses"
rm -rf "$OUT/apks" "$OUT/state"
mkdir -p "$OUT/apks" "$OUT/state/cache"
cp "$APP" "$OUT/apks/app.apk"
cp "$TEST" "$OUT/apks/test.apk"
fail() { echo "FAILED: $*" >&2; exit 1; }
# run LOG CLASSES: a test run of its own process, which must pass; prints its "code loaded at run time" line.
run() {
  local log="$OUT/$1.log"
  if [[ -z "$IMAGE" ]]; then
    (cd "$OUT/apks" && APKSIM_HOME="$OUT/state" APKSIM_STANDBY=0 "$ROOT/apksim" --headless --instrument test.apk -e class "$2" app.apk) > "$log" 2>&1 || true
  else
    docker run --rm -v "$OUT/apks:/work" -v "$OUT/state/cache:/opt/apksim/work/cache" "$IMAGE" --instrument test.apk -e class "$2" app.apk > "$log" 2>&1 || true
  fi
  grep -q '^OK (' "$log" || { grep -E '^INSTRUMENTATION_STATUS: stack=|^Tests run|Error' "$log" | head -8 >&2; tail -5 "$log" >&2; fail "$1: the tests did not pass"; }
  sed -n 's/^\[apksim\] code loaded at run time: //p' "$log"
}
FIRST="$(run first "$CODE")"
[[ "$FIRST" =~ ^([0-9]+)\ classes\ translated ]] && (( BASH_REMATCH[1] > 0 )) || fail "the first launch translated nothing: '$FIRST'"
N="${BASH_REMATCH[1]}"
SECOND="$(run second "$CODE")"
[[ "$SECOND" =~ ^0\ classes\ translated,\ ([0-9]+)\ from ]] && (( BASH_REMATCH[1] >= N )) || fail "the second launch: '$SECOND' (the first: '$FIRST')"
NONE="$(run none "$T.LogTagTest")"
[[ -z "$NONE" ]] || fail "a run that loads no code says: '$NONE'"
echo "ok: first launch: $FIRST; second: $SECOND"
