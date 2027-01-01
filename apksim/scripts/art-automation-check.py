#!/usr/bin/env python3
"""Exercise both public test runners and ART's offline MCP server. On Windows check the local ART runner only."""
import argparse
import base64
import gzip
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

APP = Path("testapks/manifest-fixture/manifest-fixture.apk")
TEST = APP.with_name("manifest-fixture-test.apk")
KEYBOARD = Path("testapks/keyboard-fixture/keyboard-fixture.apk")


def suite(engine, folder, *options, app=APP, test=TEST, count=5, launch=("--no-network",)):
    if test == TEST:
        options = (*options, "-e", "fixture", "given")
    xml = folder / "results.xml"
    xml.unlink(missing_ok=True)
    runner = [sys.executable, "scripts/instrument.py"] if os.name == "nt" else ["./apksim", "instrument"]
    cmd = [*runner, "--engine", engine, "--timings", "off", "--xml", xml,
           *options, app, test, "--", *launch, "--headless", "--timeout", "90"]
    env = os.environ.copy()
    if engine == "art":
        # A default for ordinary interactive launches must not break automation on the optional engine.
        (folder / "defaults.conf").write_text("--max-fps 30\n")
        env["APKSIM_CONFIG_DIR"] = str(folder)
        env.pop("APKSIM_NO_DEFAULTS", None)
    subprocess.run(cmd, check=True, timeout=120, env=env)
    cases = ET.parse(xml).findall(".//testcase")
    ids = {(case.get("classname"), case.get("name")) for case in cases}
    if len(cases) != count or len(ids) != count or any(c.find(tag) is not None for c in cases for tag in ("failure", "error", "skipped")):
        raise AssertionError(xml.read_text()[-2000:])
    return ids


def dependencies(folder, expected):
    package = "dev/apksim/manifestfixture/"
    rule = package + "ClassRuleArgumentsTest"
    facts = package + "InstallFactsTest"
    path = folder / "deps.json.gz"
    baseline = None
    for options in ((), ("--isolate", "-j", "2", "--reap-early", "2", "--exit-marks"),
                    ("--shards", "2", "-j", "1"), ("--workers", "1", "--recycle-tests", "2")):
        path.unlink(missing_ok=True)
        if suite("art", folder, *options, "--record-deps", path) != expected:
            raise AssertionError("recording changed the test results")
        with gzip.open(path, "rt", encoding="utf-8") as stream:
            doc = json.load(stream)
        hits = {name: {doc["classes"][i] for i in indices} for name, indices in doc["tests"].items()}
        if set(hits) != {"#".join(pair) for pair in expected} or doc["packages"] != ["dev/apksim/"]:
            raise AssertionError(("wrong dependency map", options, hits))
        for name, classes in hits.items():
            owner = name.split("#")[0].replace(".", "/")
            other = facts if owner == rule else rule
            if owner not in classes or other in classes or package + "App" not in classes:
                raise AssertionError(("cross-test attribution", name, classes))
            if owner == rule and rule + "$1" not in classes:
                raise AssertionError(("missing class fixture", name, classes))
        if baseline is not None and hits != baseline:
            raise AssertionError(("workers or shards changed the dependency map", hits, baseline))
        baseline = hits
    selected = suite("art", folder, "--affected-by", path, "--changed",
                     "testapks/manifest-fixture/test/src/" + rule + ".java", "--shards", "1", count=1)
    if selected != {pair for pair in expected if pair[0] == rule.replace("/", ".")}:
        raise AssertionError(("wrong affected tests", selected))


def compose(folder, apks, native):
    app = apks / "debug/app-debug.apk"
    test = apks / "androidTest/debug/app-debug-androidTest.apk"
    package = "dev.apksim.composeapp."
    selected = {(package + name, method) for name, method in (
        ("BluetoothTest", "a_theAdapterIsOnWithAScannerAsOnAnEmulator"),
        ("BluetoothTest", "b_pmListsTheDevicesFeatures"),
        ("BluetoothTest", "c_svcSwitchesTheAdapterWithStateBroadcasts"),
        ("PermissionGuardsTest", "bluetoothAdapterGettersNeedConnectOrScan"),
        ("MediaFilesTest", "anExtractorGivesAnMp4sTracksAndSamples"),
        ("MediaFilesTest", "aSourceThatIsNotThereThrows"),
        ("MediaFilesTest", "countsAndLengthsAFileCannotHoldAreNotBelieved"),
        ("MediaFilesTest", "whatAMuxerWritesComesBackAsItWentIn"),
        ("SensorsTest", "zz_aFastMainLooperListenerThatRedrawsDoesNotHangEspresso"),
        ("NoSimTelephonyTest", "noSimAnswersAreConsistentAndNonNull"),
        ("PermissionGuardsTest", "telephonyAnswersFollowReadPhoneState"),
        ("PermissionGuardsTest", "line1NumberFollowsReadPhoneNumbers"),
        ("PermissionGuardsTest", "overlappingTelephonyCallsDoNotLeakAGrant"),
        ("PermissionGuardsTest", "networkTypesAcceptReadBasicPhoneState"),
        ("PermissionGuardsTest", "phoneAccountFollowsReadPhoneNumbersFromTarget31"),
        ("HomeScreenTest", "searchNarrowsTheList"),
        ("HomeScreenTest", "aPlaceOpensItsPageAndBackReturns"),
        ("InstrumentationInputTest", "backKeyPassesOverAHiddenDialog"),
        ("UiAutomatorTest", "findsByTextAndClicksByDescription"),
        ("UiAutomatorTest", "rotationTurnsTheDisplayAndTheApp"))}
    selector = ",".join(sorted(cls + "#" + method for cls, method in selected))
    for engine in ("apksim", "art"):
        ids = suite(engine, folder, "-e", "class", selector, app=app, test=test, count=len(selected))
        if ids != selected:
            raise AssertionError((engine, "unexpected Compose test identities", ids))
        # This one method reads the network captured by Application.onCreate. It makes no request.
        # networkReplay lets it through the suite's @Before guard. No HAR is read during this test.
        offline = (package + "NetworkReplayTest", "startsOfflineWhenTheProfileSaysSo")
        ids = suite(engine, folder, "-e", "class", "#".join(offline), "-e", "networkProfile", "offline",
                    "-e", "networkReplay", "true", app=app, test=test, count=1, launch=("--network-profile", "offline"))
        if ids != {offline}:
            raise AssertionError((engine, "unexpected offline test identity", ids))
        replay = {(package + "NetworkReplayTest", method) for method in (
            "okHttpGetsTheRecordedAnswer", "httpUrlConnectionGetsTheRecordedAnswer",
            "offlineFailsLookupsAndTakesTheNetworkAway", "p_aTestStartsOnline",
            "anUnmatchedRequestIsAnswered599AndListed")}
        recording = Path("testapks/composeapp/app/src/androidTest/network/greeting.har").resolve()
        ids = suite(engine, folder, "-e", "class", ",".join(sorted("#".join(x) for x in replay)),
                    "-e", "networkReplay", "true", app=app, test=test, count=len(replay),
                    launch=("--network", "replay", recording))
        if ids != replay:
            raise AssertionError((engine, "unexpected replay test identities", ids))
    print(f"{len(selected) + len(replay) + 1} AndroidX tests passed on both runtimes, including Bluetooth, media and replay")

    if os.getenv("APKSIM_ART_FFMPEG"):
        frames = {(package + "MediaFilesTest", method) for method in (
            "indexedPicturesAreInPresentationOrder", "indexedPicturesAcrossAKeyFrameMatchSeparateReads",
            "aRetrieverReadsAMoviesFactsAndAPicture")}
        ids = suite("art", folder, "-e", "class", ",".join(sorted("#".join(x) for x in frames)),
                    app=app, test=test, count=len(frames))
        if ids != frames:
            raise AssertionError(("unexpected video test identities", ids))
        print(f"{len(frames)} video frame tests passed on ART")

    if native:
        # The triangle test also checks GL_VERSION through the sample APK's own ARM64 JNI library.
        gles = {(package + "GlesTest", method) for method in (
            "drawsATriangleIntoAPbuffer", "egl10RendersIntoAWindowSurfaceOfASurfaceTexture",
            "theDisplayGoesWithItsLastUser", "threadsThatComeAndGoEachGetAPbuffer")}
        ids = suite("art", folder, "-e", "class", ",".join(sorted("#".join(x) for x in gles)),
                    app=app, test=test, count=len(gles), launch=("--no-network", "--allow-native", "--translate-arm64"))
        if ids != gles:
            raise AssertionError(("unexpected GLES test identities", ids))
        print(f"{len(gles)} software GLES tests passed on ART")


def mcp(folder):
    requests = [
        ("list", {}),
        ("launch", {"apk": str(KEYBOARD), "options": ["--plugin", "not-allowed.jar"]}),
        ("launch", {"apk": str(KEYBOARD)}),
        ("type", {"text": "tést 入"}),
        ("nodes", {"selector": "field=true textContains=tést"}),
        ("inspect", {"action": "tree"}),
        ("inspect", {"action": "at", "x": 45, "y": 150}),
        ("screenshot", {}),
        ("device", {"setting": "rotate", "value": "landscape"}),
        ("screenshot", {"max_size": 0}),
        ("device", {"setting": "appearance", "value": "dark"}),
        ("device", {"setting": "locale", "value": "fr-FR"}),
        ("device", {"setting": "fontscale", "value": "1.3"}),
        ("device", {"setting": "device", "value": "tablet"}),
        ("device", {"setting": "location", "value": "51.5 -0.12"}),
        ("device", {"setting": "location", "value": "none"}),
        ("quit", {}),
        ("launch", {"apk": str(KEYBOARD), "options": ["--locale", "--no-defaults"]}),
    ]
    data = "".join(json.dumps({"jsonrpc": "2.0", "id": i, "method": "tools/list" if i == 1 else "tools/call",
                               "params": {"name": name, "arguments": args}}) + "\n"
                   for i, (name, args) in enumerate(requests, 1))
    # The installed Mac state folder is under Library/Application Support.
    state = folder / "Application Support" / "apksim"
    state.mkdir(parents=True, exist_ok=True)
    # Both the request batch (with long checkout paths) and the first reply can exceed a
    # pipe's capacity. Feed the requests from a file so the parent only has to drain stdout.
    with tempfile.TemporaryFile(dir=folder, mode="w+", encoding="utf-8") as requests_file:
        requests_file.write(data)
        requests_file.seek(0)
        run = subprocess.run(["./apksim", "mcp", "--engine", "art", "--apps", KEYBOARD.parent],
                             env=dict(os.environ, APKSIM_HOME=str(state)), text=True, stdin=requests_file,
                             stdout=subprocess.PIPE, timeout=90, check=True)
    replies = [json.loads(row) for row in run.stdout.splitlines()]
    if len(replies) != len(requests):
        raise AssertionError("missing MCP replies")
    for i, reply in enumerate(replies, 1):
        if reply["id"] != i or reply.get("error") or bool(reply["result"].get("isError")) != (i in (2, len(requests))):
            raise AssertionError((i, str(reply)[:300]))
    tools = {tool["name"] for tool in replies[0]["result"]["tools"]}
    if not {"launch", "inspect", "device"} <= tools or tools & {
            "claim", "events", "cursor", "record", "checkpoint", "checkpoints", "restore", "drop_checkpoint"}:
        raise AssertionError(tools)
    for i, expected in [(2, "not allowed"), (3, "not checked"), (5, "tést 入"), (6, "EditText"), (7, "path:"),
                        (len(requests), "bad value for --locale")]:
        msg = replies[i-1]["result"]["content"][0]["text"]
        if expected not in msg:
            raise AssertionError((i, msg[:300]))
    for i, dimensions in [(8, None), (10, (1782, 822))]:
        image = base64.b64decode(replies[i-1]["result"]["content"][0]["data"], validate=True)
        size = tuple(int.from_bytes(image[j:j+4], "big") for j in (16, 20))
        if image[:8] != b"\x89PNG\r\n\x1a\n" or dimensions and size != dimensions:
            raise AssertionError((i, size))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--compose-apks", type=Path, help="also run AndroidX tests from the sample app's outputs/apk")
    parser.add_argument("--allow-native", action="store_true",
                        help="also run ART's GLES tests with the trusted sample APK's ARM64 JNI code")
    args = parser.parse_args()
    if args.allow_native and not args.compose_apks:
        parser.error("--allow-native requires --compose-apks")
    if os.name == "nt" and args.compose_apks:
        parser.error("--compose-apks compares both engines and requires Unix")
    with tempfile.TemporaryDirectory(dir=Path("work").resolve()) as tmp:
        folder = Path(tmp)
        expected = suite("art" if os.name == "nt" else "apksim", folder)
        dependencies(folder, expected)
        for opts in ((), ("--isolate", "-j", "1"), ("--shards", "2", "-j", "1")):
            if expected != suite("art", folder, *opts):
                raise AssertionError("runners disagree on test identities")
        for worker in ((), ("--workers", "1", "--recycle-tests", "1")):
            suite("art", folder, *worker, "-e", "class", "dev.apksim.manifestfixture.ClassRuleArgumentsTest",
                  "-e", "checkDevice", "true", count=1, launch=("--no-network", "--timezone", "Asia/Tokyo",
                  "--clock", "2024-01-01T00:00:00Z", "--anim-scale", "0.5", "--broadcast", "dev.apksim.TEST"))
        if args.compose_apks:
            compose(folder, args.compose_apks, args.allow_native)
        if os.name != "nt":
            mcp(folder)
    print("Android test identities, isolated runs, sharding and " + ("workers" if os.name == "nt" else "offline MCP") + " passed")
