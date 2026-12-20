#!/bin/bash
# Checks filling an APK pair's caches ahead (apksim --prepare, Prepare.java, docs/parallel.md "A machine's first run") and
# the packs test processes share (ClassCache): two fills at once translate once and both exit 0; a third does nothing;
# the app is not run; a test run after it translates nothing; a damaged pack is filled again; and of test processes that
# start together on an empty cache, none loses what another saved.
#   scripts/class-cache-fill-check.sh STATE APP.apk TEST.apk APKSIM
# STATE is a state folder whose cache/classes it moves aside and puts back (in the Linux image /opt/apksim/work, with
# APKSIM=apksim); on a Mac use a new folder: scripts/class-cache-fill-check.sh "$(mktemp -d)" app.apk test.apk ./apksim
set -euo pipefail
STATE="$1" APP="$2" TEST="$3" APKSIM="$4"
CLASSES="$STATE/cache/classes"
[[ "$(uname -s)" == Darwin || ! -f /opt/apksim/work/apksim.jar ]] && export APKSIM_HOME="$STATE"
export APKSIM_STANDBY=0
OUT="$(mktemp -d)"
KEPT=""
mkdir -p "$STATE/cache"
if [[ -d "$CLASSES" ]]; then KEPT="$CLASSES.before-fill-check"; rm -rf "$KEPT"; mv "$CLASSES" "$KEPT"; fi
cleanup() { if [[ -n "$KEPT" ]]; then rm -rf "$CLASSES"; mv "$KEPT" "$CLASSES"; fi; rm -rf "$OUT"; }
trap cleanup EXIT
fail() { echo "FAILED: $*" >&2; tail -n 20 "$OUT"/*.log >&2; exit 1; }
saved() { cat "$@" | sed -n 's/^\[apksim\] saved \([0-9]*\) translated classes.*/\1/p' | awk '{ n += $1 } END { print n + 0 }'; }

echo "== two fills at once, on an empty cache"
ls -d "$STATE"/cache/data/* > "$OUT/data.before" 2>/dev/null || true
"$APKSIM" --prepare "$APP" "$TEST" > "$OUT/p1.log" 2>&1 & P1=$!
"$APKSIM" --prepare --instrument "$TEST" "$APP" > "$OUT/p2.log" 2>&1 & P2=$!
wait $P1 || fail "the first fill's status"
wait $P2 || fail "the second fill's status"
[[ "$(cat "$OUT"/p[12].log | grep -c 'prepare: [0-9]* classes of')" -ge 1 ]] || fail "neither fill said what it translated"
DEX="$(python3 -c 'import re, sys, zipfile
print(sum(bool(re.fullmatch(r"classes\d*\.dex", n)) for a in sys.argv[1:] for n in zipfile.ZipFile(a).namelist()))' "$APP" "$TEST")"
PACKS="$(find "$CLASSES" -name '*.pack' | wc -l | tr -d ' ')"
[[ "$PACKS" -gt 0 && "$PACKS" -le "$DEX" ]] || fail "$PACKS packs for $DEX DEX files"  # (the same DEX file in both APKs: one pack)
ls -d "$STATE"/cache/data/* > "$OUT/data.after" 2>/dev/null || true
cmp -s "$OUT/data.before" "$OUT/data.after" || fail "a fill made app data"
sum() { find "$CLASSES" -name '*.pack' -exec cksum {} + | sort; }
sum > "$OUT/sum1"

echo "== a fill with nothing to do"
"$APKSIM" --prepare "$APP" "$TEST" > "$OUT/p3.log" 2>&1 || fail "its status"
grep -q 'prepare: .* filled already' "$OUT/p3.log" || fail "it did not find the caches filled"
sum | cmp -s - "$OUT/sum1" || fail "it wrote the packs again"

echo "== tests on the filled caches"
"$APKSIM" --instrument "$TEST" -e class dev.apksim.composeapp.HomeScreenTest "$APP" > "$OUT/t1.log" 2>&1 || fail "the tests"
grep -q 'INSTRUMENTATION_CODE: -1' "$OUT/t1.log" || fail "the test run did not end"
[[ "$(saved "$OUT/t1.log")" == 0 ]] || fail "the tests translated $(saved "$OUT/t1.log") classes"

echo "== a pack cut short is filled again"
P="$(find "$CLASSES" -name '*.pack' -size +100k | sort | head -1)"
head -c 50000 "$P" > "$P.cut"; mv -f "$P.cut" "$P"
"$APKSIM" --prepare "$APP" "$TEST" > "$OUT/p4.log" 2>&1 || fail "its status"
grep -q 'ignoring damaged class cache' "$OUT/p4.log" || fail "the damaged pack was not noticed"
grep -q 'prepare: [0-9]* classes of 1 of' "$OUT/p4.log" || fail "one pack should have been filled"

echo "== four test processes together on an empty cache keep what each translated"
rm -rf "$CLASSES"
both() {
  local n=0 pids=()
  for c in HomeScreenTest EspressoTest conformance.RoomConformanceTest NativeBitmapTest; do
    "$APKSIM" --instrument "$TEST" -e class "dev.apksim.composeapp.$c" "$APP" > "$OUT/$1$n.log" 2>&1 & pids+=($!); n=$((n + 1))
  done
  for p in "${pids[@]}"; do wait "$p" || fail "a test process"; done
}
both a
FIRST="$(saved "$OUT"/a?.log)"
both b
AGAIN="$(saved "$OUT"/b?.log)"
[[ "$FIRST" -gt 1000 ]] || fail "the first run saved $FIRST classes"
# (A few may be new: timing decides some of what an app loads.)
[[ "$AGAIN" -lt $((FIRST / 50)) ]] || fail "the second run translated $AGAIN classes again (the first: $FIRST)"
echo "class cache fill check ok: $PACKS packs; first run $FIRST classes, the same tests again $AGAIN"
