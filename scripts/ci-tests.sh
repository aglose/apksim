#!/bin/bash
# The test app's androidTest suite in the Linux image, every way CI runs it (scripts/ci-leg.sh: the legs `app`, `suites`,
# `options` and `tools`), in lanes side by side: a test process waits more than it computes (0.8 of a core), so one after
# another they left the runner idle.
#   scripts/ci-tests.sh IMAGE PART...
# observer  a suite with bundles, movies and the recorder against one without: alone, as it compares times
# suites    the whole suite in one process, and in 3 shards with two tests that end theirs (-e crashOnPurpose), which must
#           agree; the test workers (--workers); and focused runs with an option each (Health Connect, cameras, device
#           identity, folds...)
# options   the suite with --realtime-clock, which fails on a machine with no core to spare, beside runs of one process at a
#           time (UiAutomator's engine, a test that hangs, killed, listeners, granted permissions, target 28, failure
#           bundles, the pre-warmed pool, exit-check)
# tools     the flake hunter
# From anywhere, with the `testapp` artifact's APKs in place. JUnit XML, lane logs and bundles go to tests/ in the repository.
# IMAGE may hold the test app's classes translated ahead (scripts/ci-load-image.sh); SHIPPED_IMAGE (default IMAGE) is then
# the image as released, which the whole suite in one process runs on.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
IMAGE="$1"
shift
SHIPPED_IMAGE="${SHIPPED_IMAGE:-$IMAGE}"
APKS=testapks/composeapp/app
mkdir -p tests
OUT="$PWD/tests"
. scripts/ci-lanes.sh
cp $APKS/build/outputs/apk/debug/app-debug.apk tests/app.apk
cp $APKS/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk tests/test.apk
INST="docker run --rm -v $PWD/tests:/work $IMAGE"

# --- suites

suite_whole() {
  python3 scripts/instrument.py --apksim "docker run --rm -v $PWD/tests:/work $SHIPPED_IMAGE" app.apk test.apk \
    --xml tests/junit.xml -e timezone America/New_York -- --timezone America/New_York --test-outputs /work/outputs
  # The runner's listener (RecordingListener) wrote through Test Storage after each test's teardown.
  test -s "tests/outputs/googletest/test_outputfiles/listener/dev.apksim.composeapp.RunnerListenersTest#theRunnersListenerHearsTheTest.txt"
  test -s "tests/outputs/googletest/test_outputfiles/listener-started/dev.apksim.composeapp.RunnerListenersTest#theRunnersListenerHearsTheTest.txt"
  test -s tests/outputs/googletest/test_outputfiles/storage-check/out.txt
  # Opening a missing file to read made nothing.
  test ! -e tests/outputs/googletest/test_outputfiles/never-written
}
# Split over 3 processes at once (-e numShards/shardIndex), with ProcessDeathTest's two tests that end theirs (a halt, the
# Timeout watchdog): instrument.py must report those two failed and still run every other test, in new processes.
suite_sharded() {
  local status=0
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk --xml tests/junit-sharded.xml --shards 3 \
    -e timezone America/New_York -e crashOnPurpose true -- --timezone America/New_York || status=$?
  test "$status" = 1
}
suite_run_time_code() {  # code loaded at run time is translated once: two launches
  scripts/dex-cache-check.sh tests/app.apk tests/test.apk tests/dex-cache "$SHIPPED_IMAGE"
}
suite_workers() {  # --workers: two crashes on purpose, recycling, a replay
  mkdir -p tests-workers
  cp tests/app.apk tests/test.apk tests-workers/
  python3 scripts/workers-check.py app.apk test.apk --apksim "docker run --rm -v $PWD/tests-workers:/work $IMAGE" \
    --local tests-workers
}
suite_sharded_then_code() { suite_sharded; suite_run_time_code; }
suite_workers_then_modes() { suite_workers; modes_device; }
observer() {  # alone, so that --time-factor 3 compares uncontended runs
  local p=dev.apksim.composeapp
  local classes=$p.MainActivityTest,$p.conformance.ComposeUiConformanceTest,$p.conformance.EspressoConformanceTest,$p.UiAutomatorTest,$p.DialogFocusTest,$p.PopupTouchTest,$p.CoveredWindowsTest,$p.WindowDrawTest,$p.ComposeEspressoIdleTest,$p.conformance.RotationConformanceTest,$p.StackWindowsTest,$p.conformance.Material3ConformanceTest,$p.conformance.ComposeFoundationConformanceTest,$p.FailureBundleTest,$p.FailureBundleEspressoTest,$p.FailureBundleAfterTest,$p.FailureBundleExpectedTest,$p.FailureBundleHandledTest
  python3 scripts/observer-gate.py app.apk test.apk /work/observer-gate --time-factor 3 --min-tests 60 \
    --apksim "$INST" --local tests/observer-gate \
    -- -e timezone America/New_York -e failOnPurpose true -e class "$classes" -- --timezone America/New_York
}
suites() {
  run_lanes "whole::suite_whole" "sharded-code::suite_sharded_then_code" "workers-modes::suite_workers_then_modes"
  # In shards: every test once, the same results but for the two.
  python3 - tests/junit.xml tests/junit-sharded.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
def cases(f):
    return [(c.get("classname"), c.get("name"), c.find("failure") is not None) for c in ET.parse(f).iter("testcase")]
whole, sharded = cases(sys.argv[1]), cases(sys.argv[2])
crash = {"b_haltsTheProcess", "d_ignoresInterruptsPastItsTimeout"}
failed = {n for c, n, f in sharded if f and c.endswith(".ProcessDeathTest")}
assert failed == crash, f"failed: {sorted(failed)}"
rest = lambda cs: sorted(x for x in cs if x[1] not in crash)
assert len({x[:2] for x in sharded}) == len(sharded), "a test ran twice"
differ = {x[:2] for x in sharded} ^ {x[:2] for x in whole}
assert not differ, f"tests differ: {differ}"
assert rest(sharded) == rest(whole), f"results differ: {set(rest(sharded)) ^ set(rest(whole))}"
print(f"{len(sharded)} tests in 3 shards, as in one process but for those that end theirs: {sorted(crash)}")
EOF
}

# --- options

realtime_suite() {  # the clock following real time (opt-in), which RealTimeClockTest needs. Six shards mostly wait: 1.5 cores
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --shards 6 --xml tests/junit-realtime.xml -e timezone America/New_York -e realtimeClock true \
    -- --timezone America/New_York --realtime-clock
}

# ProcessDeathTest's hanging test has nothing in the process to end it: --test-timeout must kill the container (not just
# the docker client: none with this run's label may be left), report that test timed out with its stack, and run the one
# after it.
realtime_hang() {
  local status=0 label="apksim-ci-hang=$$"
  python3 scripts/instrument.py --apksim "docker run --rm --label $label -v $PWD/tests:/work $IMAGE" app.apk test.apk \
    --xml tests/junit-hang.xml -e class dev.apksim.composeapp.ProcessDeathTest -e hangOnPurpose true \
    --test-timeout 30 || status=$?
  test "$status" = 1
  test -z "$(docker ps -q --filter "label=$label")"
  python3 - tests/junit-hang.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
cases = {c.get("name"): c.find("failure") for c in ET.parse(sys.argv[1]).iter("testcase")}
failed = sorted(n for n, f in cases.items() if f is not None)
assert failed == ["f_hangsWithNoTimeout"], f"failed: {failed}"
text = cases["f_hangsWithNoTimeout"].text
assert "timed out after 30 s" in text and "ProcessDeathTest.f_hangsWithNoTimeout(" in text, text
assert "g_runsAfterTheHang" in cases, f"tests: {sorted(cases)}"
print(f"{len(cases)} tests, the hang killed and reported: {failed}")
EOF
}

# A name of -e class that matches no test is one failed test beside the known ones, in one process (Instrument.run) and in
# test workers (TestWorker).
unmatched_names() {
  local workers status report
  for workers in "" "--workers 1"; do
    status=0
    report=tests/junit-unmatched.xml
    if [[ -n "$workers" ]]; then report=tests/junit-unmatched-worker.xml; fi
    rm -f "$report"
    # shellcheck disable=SC2086  # (no option, or two words)
    python3 scripts/instrument.py --apksim "$INST" app.apk test.apk $workers \
      --xml "$report" -e class dev.apksim.composeapp.JavaxXmlTest,no.such.Test || status=$?
    test "$status" = 1
  done
  python3 - tests/junit-unmatched.xml tests/junit-unmatched-worker.xml <<'EOF'
import sys, xml.etree.ElementTree as ET

def known(path):
    cases = list(ET.parse(path).iter("testcase"))
    failed = [c.get("classname") for c in cases if c.find("failure") is not None]
    assert failed == ["no.such.Test"] and len(cases) > 1, f"{path}: {len(cases)} tests, failed: {failed}"
    passed = [c for c in cases if c.find("failure") is None]
    assert all(c.get("classname") == "dev.apksim.composeapp.JavaxXmlTest" and
               c.find("error") is None and c.find("skipped") is None for c in passed), path
    return sorted(c.get("name") for c in passed)

direct, worker = map(known, sys.argv[1:])
assert direct == worker, (direct, worker)
print(f"{len(direct)} known tests and one unknown name in both runs")
EOF
}

modes_runner() {
  unmatched_names
  # -e annotation and notAnnotation, in the one process and in test workers (which filter for themselves): of
  # IgnoredTest's three tests, the @Ignore'd one is left out.
  local mode
  for mode in one workers; do
    python3 scripts/instrument.py --apksim "$INST" app.apk test.apk --xml tests/junit-annotation-$mode.xml \
      $([ $mode = workers ] && echo --workers 1) -e class dev.apksim.composeapp.IgnoredTest \
      -e annotation org.junit.Test -e notAnnotation org.junit.Ignore
    python3 - tests/junit-annotation-$mode.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
ran = sorted(c.get("name") for c in ET.parse(sys.argv[1]).iter("testcase"))
assert ran == ["runs", "skippedByAnAssumption"], f"-e annotation ran: {ran}"
EOF
  done
  # Runner listeners (-e listener)
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-listeners.xml -e class dev.apksim.composeapp.RunnerListenersTest \
    -e listener androidx.test.internal.runner.listener.SuiteAssignmentPrinter
  status=0
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-badlistener.xml -e class dev.apksim.composeapp.RunnerListenersTest \
    -e listener does.not.Exist || status=$?
  test "$status" = 1
  # The arguments that runner passes on, in the @ClassRule and @BeforeClass of a run's first class, and what its onCreate
  # writes, there and in the first test: a run of its own.
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-class-fixtures.xml -e runnerState given \
    -e class dev.apksim.composeapp.ClassFixtureArgumentsTest
  # What a plain run skips: runtime permissions granted at install (--grant-permissions), and leaks of the
  # app's own code counted across tests (systemLimits=strict), which must still refuse nothing the Application
  # registered.
  p=dev.apksim.composeapp
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-granted.xml --grant-permissions -e permissions grant -e limits strict \
    -e class $p.InstallPermissionsTest,$p.LeakedCallbacksTest,$p.LeakedAppCallbacksTest,$p.ApplicationCallbacksTest,$p.ApplicationCallbacksInATestTest \
    -- --jvm -Dapksim.systemLimits=strict
  # Both must have run (an assumption would skip them silently).
  python3 -c "
import xml.etree.ElementTree as ET
ran = {t.get('name') for t in ET.parse('tests/junit-granted.xml').iter('testcase')
       if t.find('skipped') is None and t.get('classname', '').rsplit('.', 1)[-1] in ('InstallPermissionsTest', 'LeakedAppCallbacksTest')}
assert {'runtimePermissionsAreWithAGrantingInstall', 't3_theThirdIsRefused'} <= ran, ran"
  # Target 28
  python3 scripts/instrument.py --apksim "docker run --rm -v $PWD/tests28:/work $IMAGE" app.apk test.apk \
    --xml tests28/junit.xml -e expectTarget 28 \
    -e class dev.apksim.composeapp.Target28Test,dev.apksim.composeapp.BleTest,dev.apksim.composeapp.BluetoothTest,dev.apksim.composeapp.ClassicBluetoothTest,dev.apksim.composeapp.InstallPermissionsTest,dev.apksim.composeapp.SharedLibrariesTest
  python3 -c "
import xml.etree.ElementTree as ET
c = [t for t in ET.parse('tests28/junit.xml').iter('testcase') if 'Target28Test' in t.get('classname', '') and t.find('skipped') is None]
assert len(c) >= 3, c
print(len(c), 'Target28Test cases ran')"
  # Device-difference probe: a test run, and a running instance of the probe app
  cp testapks/composeapp/probe/build/outputs/apk/debug/probe-debug.apk tests/probe.apk
  python3 scripts/device-probe-check.py app.apk test.apk probe.apk --apksim "$INST"
  # Network replay
  status=0
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-network.xml -e class dev.apksim.composeapp.NetworkReplayTest -e networkReplay true \
    -e unmatchedOnPurpose true -- --network replay /work/greeting.har || status=$?
  test "$status" = 1
  python3 - tests/junit-network.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
cases = {c.get("name"): c.find("failure") for c in ET.parse(sys.argv[1]).iter("testcase")}
failed = sorted(n for n, f in cases.items() if f is not None)
assert len(cases) == 7, f"tests: {sorted(cases)}"
assert failed == ["z_anUnmatchedRequestLeftUnclearedFailsItsTest"], f"failed: {failed}"
assert "POST https://api.apksim.test/v1/elsewhere" in cases[failed[0]].text, cases[failed[0]].text
print(f"{len(cases)} network replay tests, failed as meant: {failed}")
EOF
}

modes_uiautomator() {
  # --uia engine (both clocks)
  classes=dev.apksim.composeapp.UiAutomatorTest,dev.apksim.composeapp.conformance.UiAutomatorConformanceTest,dev.apksim.composeapp.UiaEngineTest,dev.apksim.composeapp.ToastListenerTest
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-uia-engine.xml -e class "$classes" -e uiaEngine true -- --uia engine
  python3 scripts/ci-no-skips.py tests/junit-uia-engine.xml 26
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-uia-engine-realtime.xml -e class "$classes" -e uiaEngine true -e realtimeClock true \
    -- --uia engine --realtime-clock
  python3 scripts/ci-no-skips.py tests/junit-uia-engine-realtime.xml 26
  # Repeated queries must still run a pending change, on either clock.
  local probe=dev.apksim.composeapp.UiaAdaptiveTest
  local adaptive=$probe,dev.apksim.composeapp.UiaEngineTest
  # Share only these two processes' cache. The second must load the first one's profile.
  local cache
  cache=$(mktemp -d "$PWD/tests/uia-cache.XXXXXX")
  local with_cache="docker run --rm -v $PWD/tests:/work -v $cache:/opt/apksim/work/cache $IMAGE"
  python3 scripts/instrument.py --apksim "$with_cache" app.apk test.apk \
    --xml tests/junit-uia-adaptive.xml -e class "$adaptive" -e uiaEngine true -e uiaAdaptive true -e uiaPollMethod true \
    -- --uia adaptive --jvm "-Dapksim.uia.pollMethod=$probe#retry"
  python3 scripts/ci-no-skips.py tests/junit-uia-adaptive.xml 9
  python3 scripts/instrument.py --apksim "$with_cache" app.apk test.apk \
    --xml tests/junit-uia-profile.xml -e class "$probe#repeatedQueriesStillRunDelayedWork" \
    -e uiaAdaptive true -e uiaExpectProfile true -- --uia adaptive
  python3 scripts/ci-no-skips.py tests/junit-uia-profile.xml 1
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-uia-adaptive-realtime.xml -e class "$adaptive" -e uiaEngine true -e uiaAdaptive true -e realtimeClock true \
    -- --uia adaptive --realtime-clock
  python3 scripts/ci-no-skips.py tests/junit-uia-adaptive-realtime.xml 9
  # --start-activities (without the cases that StartActivityTest and LifecycleOrderTest say need ART)
  order=dev.apksim.composeapp.LifecycleOrderTest
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-start.xml -e startActivities true \
    -e class dev.apksim.composeapp.StartActivityTest,dev.apksim.composeapp.FinishTaskTest,dev.apksim.composeapp.NavigateUpTest,dev.apksim.composeapp.StackWindowsTest,dev.apksim.composeapp.LeftOpenActivityTest,dev.apksim.composeapp.ActivityMonitorWaitTest,$order \
    -e notClass "dev.apksim.composeapp.StartActivityTest#theNextMatchingActivityAnswersForItsCaller,$order#finishInOnActivityResult,$order#finishOfTheWholeTaskAfterARotation,$order#aNewIntentForAnAppBehindTheHomeScreen,$order#aStartOverAnAppBehindTheHomeScreen,$order#finishActivityOfTheOldOne,$order#finishActivityOfWhatTheOldOneStarted,$order#finishAffinityCancelsTheResultOfOneBelow,$order#finishAffinityTellsNoneThatEndsOfItsResult" \
    -- --start-activities
  python3 scripts/ci-no-skips.py tests/junit-start.xml 97
  up=dev.apksim.composeapp.upgrade
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-upgrade-start.xml -e startActivities true \
    -e class "$up.LifecycleUpgradeTest#oneActivityOverAnotherInterleavesAsDocumented,$up.LifecycleUpgradeTest#aSingleTaskActivityIsReusedFromAbove,$up.AppUiAutomatorUpgradeTest#theAccountScreenCoversTheSignedInOneUntilBack" \
    -- --start-activities
  python3 scripts/ci-no-skips.py tests/junit-upgrade-start.xml 3
}

modes_device() {
  # Health Connect seeded
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-health.xml -e class dev.apksim.composeapp.HealthConnectTest -e healthSeed week -- --health week
  python3 scripts/ci-no-skips.py tests/junit-health.xml 20
  # Simulated camera
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-camera-fake.xml -e class dev.apksim.composeapp.CameraTest,dev.apksim.composeapp.CameraLeftOpenTest \
    -e camera fake -- --camera fake
  python3 scripts/ci-no-skips.py tests/junit-camera-fake.xml 25
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-camera-off.xml -e camera off \
    -e class dev.apksim.composeapp.CameraTest#theCameraFeaturesFollowTheOption,dev.apksim.composeapp.CameraTest#aCameraAppIsThereOnlyWithACamera,dev.apksim.composeapp.CameraTest#cameraManagerListsABackAndAFrontCameraOrNone,dev.apksim.composeapp.CameraTest#legacyCamerasFollowTheOptionAndNeedPermission \
    -- --camera off
  python3 scripts/ci-no-skips.py tests/junit-camera-off.xml 4
  # Inline mocks with a space in the state folder's path, as in a Mac's "Application Support" (JvmAgent's jar is there)
  mkdir -p "tests/state folder"
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-mocks-space.xml -e class dev.apksim.composeapp.MockkTest \
    -- --jvm "-Djava.io.tmpdir=/work/state folder"
  python3 scripts/ci-no-skips.py tests/junit-mocks-space.xml 10
  # Simulated microphone
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-mic.xml -e mic synthetic \
    -e class dev.apksim.composeapp.MicrophoneTest,dev.apksim.composeapp.AudioRecordProbeTest#syntheticMicrophoneEndToEndAcceptance \
    -- --mic synthetic
  python3 scripts/ci-no-skips.py tests/junit-mic.xml 11
  # Enrolled fingerprint
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-biometrics.xml -e biometrics enrolled \
    -e class dev.apksim.composeapp.BiometricsTest#anEnrolledFingerprintMeansASecureLock,dev.apksim.composeapp.BiometricsTest#theConfirmCredentialIntentOfASecureLockCanBeStarted,dev.apksim.composeapp.BiometricsTest#identityCheckIsNotActive,dev.apksim.composeapp.BiometricsTest#aPromptForIdentityCheckAloneIsRefused \
    -- --biometrics enrolled
  python3 scripts/ci-no-skips.py tests/junit-biometrics.xml 4
  # Device identity & settings
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-identity.xml -e class dev.apksim.composeapp.DeviceIdentityTest,dev.apksim.composeapp.SlotStateTest \
    -e serial R5CT20ABCDE -e feature android.hardware.camera.any -e model SimPhone9 \
    -e absentFeature android.hardware.fingerprint -e bluetooth off -e settingSeed seeded \
    -e animSeed 0.5 -e fontSeed 1.3 -e prop "http://127.0.0.1:8080/?a=1,b" -e display TEST.123 \
    -- --serial R5CT20ABCDE --feature android.hardware.camera.any --build MODEL=SimPhone9 --build DISPLAY=TEST.123 \
    --feature android.hardware.fingerprint=false --bluetooth off \
    --setting global:apksim_slot_seed=seeded --setting global:animator_duration_scale=0.5 \
    --setting system:font_scale=1.15 --setting system:font_scale=1.3 \
    --prop debug.apksim.launch=first --prop "debug.apksim.launch=http://127.0.0.1:8080/?a=1,b" \
    --prop "ro.apksim.long=$(printf 'x%.0s' {1..200})" --prop ro.product.brand=PropBrand --prop ro.product.model=PropModel \
    --prop debug.apksim.cleared=gone --prop debug.apksim.cleared=
  python3 - tests/junit-identity.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
cases = list(ET.parse(sys.argv[1]).iter("testcase"))
skipped = [c.get("name") for c in cases if c.find("skipped") is not None]
assert len(cases) == 13 and not skipped, f"tests: {[c.get('name') for c in cases]}, skipped {skipped}"
print(f"{len(cases)} device identity and setting tests")
EOF
  # Radios at launch
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-radios.xml -e radios launch \
    -e class dev.apksim.composeapp.RadiosTest#y_theLaunchOptionsSetTheRadios \
    -- --cellular on --wifi-signal level:1
  python3 scripts/ci-no-skips.py tests/junit-radios.xml 1
  # Folding devices
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-fold-open.xml -e class dev.apksim.composeapp.FoldTest -e fold open -- --device pixel-10-pro-fold
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-fold-closed.xml -e class dev.apksim.composeapp.FoldTest -e fold closed -- --device pixel-10-pro-fold --fold closed
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-fold-flip.xml -e class dev.apksim.composeapp.FoldTest -e fold open -e foldDevice galaxy-z-flip7 -- --device galaxy-z-flip7
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-fold-trifold.xml -e class dev.apksim.composeapp.FoldTest -e fold open -e foldDevice galaxy-z-trifold -- --device galaxy-z-trifold
  python3 - tests/junit-fold-open.xml tests/junit-fold-closed.xml tests/junit-fold-flip.xml tests/junit-fold-trifold.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
for f, want in zip(sys.argv[1:], (2, 1, 2, 2)):
    cases = list(ET.parse(f).iter("testcase"))
    ran = [c for c in cases if c.find("skipped") is None]
    assert len(ran) == want, f"{f}: {len(ran)} tests ran, expected {want}"
print("fold tests ran open and closed")
EOF
  # A watch's square display
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-square.xml -e class dev.apksim.composeapp.DisplayDetailsTest#aSquareDisplayStartsUpright -- --device watch
  python3 scripts/ci-no-skips.py tests/junit-square.xml 1
  # A cutout from the launch on
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-cutout.xml -e class dev.apksim.composeapp.DisplayDetailsTest#theCutoutIsTheOneSimulated -e cutout hole -- --cutout hole
  python3 scripts/ci-no-skips.py tests/junit-cutout.xml 1
  # A tablet's wide one
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-wide.xml -e class dev.apksim.composeapp.DisplayDetailsTest#aWideDisplayStartsUpright,dev.apksim.composeapp.DisplayDetailsTest#aGrammaticalGenderLeavesTheDisplay -- --device tablet
  python3 scripts/ci-no-skips.py tests/junit-wide.xml 2
  # AI glasses' own screen, which is dark
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-glasses.xml -e class dev.apksim.composeapp.NightModeTest -e device glasses -- --device glasses
  python3 scripts/ci-no-skips.py tests/junit-glasses.xml 2
  # Animation scale
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-animscale.xml -e class dev.apksim.composeapp.AnimScaleOptionTest -e animScale 0 -- --anim-scale 0
  python3 - tests/junit-animscale.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
cases = list(ET.parse(sys.argv[1]).iter("testcase"))
bad = [c.get("name") for c in cases if c.find("skipped") is not None or c.find("failure") is not None]
assert len(cases) == 2 and not bad, f"tests: {[c.get('name') for c in cases]}, skipped or failed {bad}"
print(f"{len(cases)} animation scale tests")
EOF
  # A wall clock that stands still
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-frozen-clock.xml -e class dev.apksim.composeapp.FrozenClockTest -e frozenClock 2024-05-01T12:00:00Z \
    -- --clock 2024-05-01T12:00:00Z,frozen
  python3 scripts/ci-no-skips.py tests/junit-frozen-clock.xml 1
  # Only a proxy to the outside, no network interface: the app still has a Wi-Fi (HostNetworks.proxied)
  python3 scripts/instrument.py --apksim "docker run --rm --network none -v $PWD/tests:/work $IMAGE" app.apk test.apk \
    --xml tests/junit-proxy-only.xml -e class dev.apksim.composeapp.SystemSourcesTest \
    -- --jvm -Dhttps.proxyHost=127.0.0.1 --jvm -Dhttps.proxyPort=9
  # The same with a recording as the only source of answers
  echo '{"log":{"version":"1.2","creator":{"name":"ci","version":"1"},"entries":[]}}' > tests/empty.har
  python3 scripts/instrument.py --apksim "docker run --rm --network none -v $PWD/tests:/work $IMAGE" app.apk test.apk \
    --xml tests/junit-replay-only.xml -e class dev.apksim.composeapp.SystemSourcesTest -- --network replay /work/empty.har
  # A network that is not called eth0 (HostNetworks.install): a computer's Wi-Fi beside a second one and a card whose
  # cable leads nowhere, a modem's point-to-point link (its address a /32, as such a link's is) under a VPN and beside a
  # virtual machine's tap, a Wi-Fi and a tap that no default route leaves by, and a laptop without a network but Docker's
  # bridge, which a recording answers.
  # A container of its own holds the interfaces, and the tests share its network.
  local link shown replay
  for link in wlp2s0 ppp0 wlan1 tap0 docker0; do
    shown=$link replay=
    case $link in
      wlp2s0) shown=wlp2s0,enp9s0,wlan1 ;;
      ppp0) shown=ppp0,tun0 ;;
      docker0) shown=wlan0 replay="-- --network replay /work/empty.har" ;;
    esac
    docker rm -f "apksim-ci-$link" >/dev/null 2>&1 || true
    docker run -d --rm --init --name "apksim-ci-$link" --network none --dns 10.7.0.1 --cap-add NET_ADMIN --device /dev/net/tun \
      --entrypoint python3 "$IMAGE" -c '
import fcntl, struct, subprocess, sys, time
link, held, TUN, TAP = sys.argv[1], [], 0x1001, 0x1002  # a TUN is point to point
def add(name, address, flags, metric=None):
    held.append(open("/dev/net/tun", "r+b", buffering=0))
    fcntl.ioctl(held[-1], 0x400454CA, struct.pack("16sH", name.encode(), flags))  # TUNSETIFF
    for c in (f"addr add {address} dev {name}", f"link set {name} up", metric and f"route add default dev {name} metric {metric}"):
        if c: subprocess.run(["ip", *c.split()], check=True)
if link == "wlp2s0":
    add("enp9s0", "10.9.0.2/24", TAP)
    add("wlan1", "10.8.0.2/24", TAP)
    add(link, "10.7.0.2/24", TAP, 600)
elif link == "ppp0":
    add("tap0", "10.9.0.2/24", TAP)
    add("tun0", "10.8.0.2/24", TUN, 50)
    add(link, "10.7.0.2/32", TUN, 100)
else:
    if link == "wlan1":
        add("tap0", "10.9.0.2/24", TAP)
    add(link, "10.7.0.2/24", TAP)
print("ready", flush=True)
time.sleep(600)' "$link" >/dev/null
    for _ in $(seq 50); do docker logs "apksim-ci-$link" 2>&1 | grep -q ready && break; sleep 0.2; done
    # shellcheck disable=SC2086  # (no option, or four words)
    python3 scripts/instrument.py --apksim "docker run --rm --network container:apksim-ci-$link -v $PWD/tests:/work $IMAGE" app.apk test.apk \
      --xml "tests/junit-link-$link.xml" -e link "$shown" \
      -e class dev.apksim.composeapp.SystemSourcesTest,dev.apksim.composeapp.NetworkDetailsTest $replay
    docker rm -f "apksim-ci-$link" >/dev/null
  done
  # WebView pages on Linux (WebKitGTK): lifecycle, JS, @JavascriptInterface, cookies, navigation, input, tree, dialogs, files, intercept, localhost
  local wvp=dev.apksim.composeapp
  python3 scripts/instrument.py --apksim "docker run --rm --init -v $PWD/tests:/work $IMAGE" app.apk test.apk \
    --xml tests/junit-webview.xml -e webview true \
    -e class $wvp.WebViewPageTest,$wvp.WebViewProviderTest,$wvp.WebViewNavigationTest,$wvp.WebViewInputTest,$wvp.WebViewTreeTest,$wvp.WebViewDialogsTest \
    -- --no-network
  python3 scripts/instrument.py --apksim "docker run --rm --init -v $PWD/tests:/work $IMAGE" app.apk test.apk \
    --xml tests/junit-webview-web.xml -e webview true \
    -e class $wvp.WebViewFilesTest,$wvp.WebViewInterceptTest,$wvp.WebViewLocalhostTest,$wvp.WebViewMessageListenerTest \
    -e notClass $wvp.WebViewFilesTest#aProvidersVideoPlays,$wvp.WebViewInterceptTest#aVideoIsTheAppsToo,$wvp.WebViewInterceptTest#aPartTheAppSaysItself,$wvp.WebViewLocalhostTest#aVideoSeeks
  python3 - tests/junit-webview.xml tests/junit-webview-web.xml <<'EOF'
import sys, xml.etree.ElementTree as ET
total_ran = total_all = 0
for f, min_ran in zip(sys.argv[1:], (117, 51)):
    cases = list(ET.parse(f).iter("testcase"))
    ran = [c for c in cases if c.find("skipped") is None]
    failed = [c.get("name") for c in cases if c.find("failure") is not None]
    assert not failed and len(ran) >= min_ran, f"{f}: ran {len(ran)} of {len(cases)}, failed {failed}"
    total_ran += len(ran)
    total_all += len(cases)
print(f"{total_ran} webview tests passed ({total_all} total)")
EOF
  # The stand-in without pages, as `apksim beam` and images without WebKitGTK have it: what androidx.webkit asks answers there too
  python3 scripts/instrument.py --apksim "$INST" app.apk test.apk \
    --xml tests/junit-webview-standin.xml -e class $wvp.WebViewProviderTest -- --jvm -Dapksim.webview=false
  python3 scripts/ci-no-skips.py tests/junit-webview-standin.xml 10
}

# instrument.py's tools, in working folders of their own.

tools_pool() {
  local pool=0
  python3 scripts/pool-check.py app.apk test.apk -j 1 --apksim "docker run --rm -v $PWD/tests-pool:/work $IMAGE" \
    --local tests-pool || pool=$?  # (both run: a failing pool-check does not hide exit-check's result)
  python3 scripts/exit-check.py app.apk test.apk --apksim "docker run --rm -v $PWD/tests-pool:/work $IMAGE"
  return $pool
}
tools_flake_hunter() {
  python3 scripts/flake-hunt-check.py app.apk test.apk -n 1 --perturb suite,shuffle,isolate,realtime \
    --apksim "docker run --rm -v $PWD/tests-flake:/work $IMAGE" --local tests-flake
}
tools_bundles() {
  python3 scripts/bundle-check.py app.apk test.apk bundle-check --apksim "$INST" --local tests
}
options() {
  mkdir -p tests28
  cp $APKS/build-t28/outputs/apk/debug/app-t28-debug.apk tests28/app.apk
  cp $APKS/build-t28/outputs/apk/androidTest/debug/app-t28-debug-androidTest.apk tests28/test.apk
  cp $APKS/src/androidTest/network/greeting.har tests/greeting.har
  mkdir -p tests-pool
  cp tests/app.apk tests/test.apk tests-pool/
  # The suite on real time mostly waits, and needs a core to spare: beside it two lanes of one process at a time (pool-check
  # with -j 1, for the same reason).
  run_lanes "realtime::realtime_suite" "hang-runner::options_hang_then_runner" "uiautomator-bundles-pool::options_uiautomator_bundles_pool"
}
tools() {
  mkdir -p tests-flake
  cp tests/app.apk tests/test.apk tests-flake/
  run_lanes "flake-hunter::tools_flake_hunter"
}
options_hang_then_runner() { realtime_hang; modes_runner; }
options_uiautomator_bundles_pool() { modes_uiautomator; tools_bundles; tools_pool; }

for part in "$@"; do
  case "$part" in
    observer|suites|options|tools) "$part" ;;
    *) echo "ci-tests.sh: no part '$part' (observer, suites, options, tools)" >&2; exit 2 ;;
  esac
done
echo "test runs passed (parts: $*)"
