#!/bin/bash
# Checks the install, process and component facts of an app with "everything in its manifest" (testapks/manifest-fixture)
# in a running instance: <meta-data> on the application (issue 896), components in other processes, a provider with two
# authorities, an AppComponentFactory that injects every constructor and an activity it makes again on recreate(), an
# <activity-alias>, launchers of different priority. The app logs each fact, recreates itself and finishes; the facts are
# compared with testapks/manifest-fixture/expected.txt, what a device gives. Three times: as it is, with the process the
# application itself names, and without its back flag (targetSdk 36's default). Then the same facts in a test run
# (--instrument manifest-fixture-test.apk), whose first class
# reads the run's arguments in its @ClassRule and @BeforeClass, under plain AndroidJUnitRunner (issue 1311), and once
# more with a provider that cannot be made twice. Needs scripts/build.sh (no Android SDK: the APKs are committed).
#   scripts/manifest-fixture-check.sh                                                      the Mac (a built checkout)
#   APKSIM="docker run ... -v DIR:/work IMAGE" OUTDIR=DIR scripts/manifest-fixture-check.sh  the Linux image
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/testapks/manifest-fixture"
OUT="${OUTDIR:-$(mktemp -d)}"
[[ -n "${OUTDIR:-}" ]] || trap 'rm -rf "$OUT"' EXIT
mkdir -p "$OUT"
fail=0
DEVICE=phone
check() {  # NAME PROCESS [EXPECT_SED [GOT_SED]]: what changes in expected.txt for this variant, and what to leave out of the app's facts (ERE)
  local code=0 log="$OUT/$1.log" expect="${3:-s/^//}" got="${4:-s/^//}"
  cp "$SRC/$1.apk" "$OUT/"
  if [[ -n "${APKSIM:-}" ]]; then APKSIM_LOGCAT=1 $APKSIM --device "$DEVICE" --timeout 60 "$1.apk" > "$log" 2>&1 || code=$?
  else APKSIM_LOGCAT=1 "$ROOT/apksim" --headless --fresh --device "$DEVICE" --timeout 60 "$OUT/$1.apk" > "$log" 2>&1 || code=$?; fi
  if ! diff <(grep -v '^#' "$SRC/expected.txt" | sed "s/{process}/$2/g" | sed -E "$expect" | sort) \
      <(sed -n 's/^I\/manifestfixture: //p' "$log" | sed -E "$got" | sort) > "$OUT/$1.diff"; then
    echo "FAIL $1 (exit $code): < what a device gives, > what the app saw:"; grep '^[<>]' "$OUT/$1.diff"
    grep -m 3 -A 12 "FATAL EXCEPTION" "$log" || true
    fail=1
  elif [[ "$code" != 0 ]]; then
    echo "FAIL $1 saw the right facts and then ended with exit $code:"; tail -5 "$log"; fail=1
  else
    echo "ok   $1: $(grep -c '^I/manifestfixture: ' "$log") facts as a device gives them"
  fi
}
check manifest-fixture dev.apksim.manifestfixture
check manifest-fixture-process dev.apksim.manifestfixture:app
# Without the application's flag, targetSdk 36 turns it on (the application's own fact). The activities without a flag of
# their own (LowLauncher, OtherActivity) are left out: whether a device gives them the application's value is not
# settled (ParsedActivityUtils; apksim gives false). Main, Alias and ResourceBack say their own, as above.
check manifest-fixture-default-back dev.apksim.manifestfixture \
  's/^backInvoked\.application=false$/backInvoked.application=true/;/^backInvoked\.(LowLauncher|OtherActivity)=/d' \
  '/^backInvoked\.(LowLauncher|OtherActivity)=/d'
# On a television the LEANBACK_LAUNCHER activity starts, not the LAUNCHER one beside it.
DEVICE=tv check manifest-fixture-tv dev.apksim.manifestfixture \
  's/^launch intent=.*/launch intent=.LowLauncher/;s/^launchers=.*/launchers=.LowLauncher -1;/'
# One activity for both is started as each device's launcher does.
started() { grep -q "^I/manifestfixture.start: {android.intent.category.$2}" "$OUT/$1.log" || { echo "FAIL $1 on a $DEVICE was not started as $2"; fail=1; }; }
started manifest-fixture LAUNCHER
check manifest-fixture-phone-tv dev.apksim.manifestfixture
started manifest-fixture-phone-tv LAUNCHER
DEVICE=tv
check manifest-fixture-phone-tv dev.apksim.manifestfixture
started manifest-fixture-phone-tv LEANBACK_LAUNCHER
DEVICE=phone
code=0 log="$OUT/manifest-fixture-test.log"
cp "$SRC/manifest-fixture-test.apk" "$OUT/"
if [[ -n "${APKSIM:-}" ]]; then $APKSIM --instrument manifest-fixture-test.apk -e fixture given manifest-fixture.apk > "$log" 2>&1 || code=$?
else "$ROOT/apksim" --headless --instrument "$OUT/manifest-fixture-test.apk" -e fixture given "$OUT/manifest-fixture.apk" > "$log" 2>&1 || code=$?; fi
if [[ "$code" == 0 ]] && grep -q "^OK (5 tests)" "$log"; then echo "ok   manifest-fixture-test: the same facts in a test run, and the run's arguments in a class's fixtures"
else echo "FAIL manifest-fixture-test (exit $code):"; grep -E "AssertionError|ComparisonFailure|Exception|^Tests run" "$log" | head -8 || tail -5 "$log"; fail=1; fi
# A provider whose constructor fails when a test process makes it again fails the run: only an onCreate that refuses a second
# install is let go (InstallState.installProviders). With the run's arguments as above, so nothing else fails it.
code=0 log="$OUT/manifest-fixture-again.log" again="--jvm -Dfixture.refuseAgain=true"
if [[ -n "${APKSIM:-}" ]]; then $APKSIM $again --instrument manifest-fixture-test.apk -e fixture given manifest-fixture.apk > "$log" 2>&1 || code=$?
else "$ROOT/apksim" --headless $again --instrument "$OUT/manifest-fixture-test.apk" -e fixture given "$OUT/manifest-fixture.apk" > "$log" 2>&1 || code=$?; fi
if [[ "$code" != 0 ]] && grep -q "TwoNames failed at the app's start (install 2 in this process)" "$log"; then
  echo "ok   a provider's constructor that fails the second time fails the test run"
else echo "FAIL a provider's constructor failed the second time and the run ended with exit $code:"; grep -E "TwoNames|^Tests run|^OK" "$log" | head -5 || tail -5 "$log"; fail=1; fi
exit $fail
