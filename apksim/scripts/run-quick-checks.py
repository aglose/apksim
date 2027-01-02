#!/usr/bin/env python3
"""Runs CI's fast, image-free checks in parallel across CPU cores.

Usage: run-quick-checks.py [-j N] | --self-test
Each check is self-contained (ephemeral ports, temp dirs). Prints one timing line per check
in list order, then the end of each failed check's output, after the failing lines from the part
before it, and exits 1 if any check fails.
"""
import argparse, concurrent.futures, os, re, subprocess, sys, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEBUG_APK = "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
MINIFIED_APK = "testapks/composeapp/app/build/outputs/apk/minified/app-minified.apk"

# Ordered roughly slowest-first so the parallel pool finishes with minimal tail latency.
CHECKS = [
    ("Test-run CPU gate self-test", [sys.executable, "scripts/test-cpu-gate.py", "--self-test"]),
    ("throughput.py check", [sys.executable, "scripts/throughput-check.py"]),
    ("Main failure triage", [sys.executable, "../scripts/main-triage-check.py"]),
    ("PR selection and pilot", [sys.executable, "scripts/ci-pr-check.py"]),
    ("Every image check has a CI leg", ["scripts/ci-leg.sh", "--check"]),
    ("What a change makes CI run", ["scripts/ci-changes-check.sh"]),
    ("Diff privacy checks", [sys.executable, "scripts/check-private-check.py"]),
    ("The Flutter fixture's build in CI", ["scripts/ci-flutter-apk.sh", "--check"]),
    ("Flutter run output", [sys.executable, "scripts/flutter-run-output-check.py"]),
    ("Fork Mac routing", [sys.executable, "scripts/check-fork-routing.py"]),
    ("Self-hosted runner hook check", [sys.executable, "scripts/runner-hook-check.py"]),
    ("Test suites file check", [sys.executable, "scripts/suites-check.py"]),
    ("network tap check", ["scripts/check-net-tap.sh"]),
    ("Crash recordings on interrupted threads", [sys.executable, "scripts/crash-capture-check.py"]),
    ("Linux TUN VpnService check", ["scripts/check-linux-vpn.sh"]),
    ("h2 check", ["scripts/check-h2-tunnel.sh"]),
    ("Heap trim check", ["scripts/check-heap-trim.sh"]),
    ("Incremental native build check", [sys.executable, "scripts/build-native-check.py"]),
    ("device inspector check", ["scripts/check-device-proxy.sh", f"{DEBUG_APK}=yes"]),
    ("device inspector check, overlapping runs", ["scripts/check-proxy-watchdogs.sh"]),
    ("adb sync SEND", ["scripts/check-adb-push.sh"]),
    ("adb shell grep", ["scripts/check-adb-grep.sh"]),
    ("apksim avd", ["scripts/check-avd.sh"]),
    ("Subsystem audit", [sys.executable, "scripts/subsystem-audit-check.py"]),
    ("Crash reports and the questions after a crash", [sys.executable, "scripts/crash-offer-check.py"]),
    ("Known gaps", [sys.executable, "scripts/known-gaps-check.py", "--static"]),
    ("Checkpoint continuation benchmark", [sys.executable, "scripts/rollback-bench-check.py"]),
    ("interaction benchmarks", [sys.executable, "scripts/interaction-bench-check.py"]),
    ("journey.py check", [sys.executable, "scripts/journey-start-check.py"]),
    ("Smoke reports", [sys.executable, "scripts/smoke-check.py"]),
    ("Android journey comparison", [sys.executable, "scripts/device-parity-check.py"]),
    ("Offline layout inspector", [sys.executable, "scripts/layout-check.py"]),
    ("MCP screen state", [sys.executable, "scripts/mcp-state-check.py"]),
    ("iOS visual parity harness checks", [sys.executable, "../ipasim/scripts/ios-parity-unit-check.py"]),
    ("Unified appsim CLI dispatcher", [sys.executable, "../scripts/appsim-cli-check.py"]),
    ("Paired Android and iOS launcher", [sys.executable, "../scripts/launch-both-check.py"]),
    ("iOS launcher option checks", [sys.executable, "../ipasim/scripts/ios-launcher-check.py"]),
    ("iOS Xcode test command checks", [sys.executable, "../ipasim/scripts/ios-xctest-check.py"]),
    ("Corpus selftest", ["bash", "-c", f"{sys.executable} scripts/corpus.py --selftest && {sys.executable} scripts/corpus-run.py --selftest"]),
    ("page proxy check", ["scripts/check-page-proxy.sh"]),
    ("tab relay check", ["scripts/check-tab-relay.sh"]),
    ("network fetch check", ["scripts/check-net-fetch.sh"]),
    ("network trust check", ["scripts/check-net-trust.sh"]),
    ("Standalone DEX interpreter", ["bash", "-c", 'scripts/build-art.sh && "$1" scripts/art-check.py', "art", sys.executable]),
    ("Translator check", ["scripts/check-translator.sh"]),
    ("Stub census check", ["scripts/stub-census.sh"]),
    ("Mapped resource tables check", ["scripts/check-mapped-resources.sh", DEBUG_APK]),
    ("Affected-test DEX source map", [sys.executable, "scripts/affected-map-check.py"]),
    ("Affected-test CI planner check", [sys.executable, "scripts/affected-ci-check.py"]),
    ("Class cache key check", [sys.executable, "scripts/class-cache-key-check.py"]),
    ("Library fixture check", ["scripts/library-fixture-check.sh"]),
    ("JVM client check", ["scripts/client-check.sh", "--no-launch"]),
    ("Call-site check", ["scripts/check-call-sites.sh"]),
    ("Compat-table check", ["scripts/check-compat-table.sh"]),
    ("HWUI patch library check", [sys.executable, "scripts/hwui-patch-check.py"]),
    ("Class-cache siblings check", ["scripts/check-class-cache-siblings.sh"]),
    ("Class-cache hints check", ["scripts/check-class-cache-hints.sh"]),
    # In CI the minified leg checks the APK's profile (scripts/ci-smoke.sh): these do not wait for the minified build.
    ("Baseline profile check", ["scripts/check-baseline-profile.sh"] + [MINIFIED_APK] * os.path.isfile(os.path.join(ROOT, MINIFIED_APK))),
    ("Upload digest check", ["scripts/check-upload-digest.sh"]),
    ("Beam build retention", [sys.executable, "scripts/beam-retention-check.py"]),
    ("Media probe check", ["scripts/check-media-probe.sh"]),
    ("Skin store check", ["scripts/check-skins.sh"]),
    ("Download credentials check", ["scripts/check-download-auth.sh"]),
    ("Credential fixture ownership", [sys.executable, "scripts/credentials-device-check.py"]),
    ("Ranged APK entry reuse check", ["scripts/check-range-reuse.sh"]),
    ("Asset listing check", ["scripts/check-asset-list.sh"]),
    ("Mapped ZIP and class path check", ["scripts/check-mapped-zip.sh"]),
    ("journey check", ["scripts/check-journey.sh"]),
    ("relaunch.sh check", ["scripts/check-relaunch.sh"]),
    ("instrument runners check", ["scripts/check-instrument-runners.sh"]),
    ("picker types check", ["scripts/check-picker-types.sh"]),
    ("Links an app opens outside itself", ["scripts/check-host-links.sh"]),
    ("Resource id guard check", ["scripts/check-resource-ids.sh"]),
    ("Clipped accessibility bounds check", ["scripts/check-clipped-bounds.sh"]),
    ("locale settle with no slot", ["scripts/check-launch-locale.sh", "--settle-missing-slot"]),
    ("Data slot namespaces", [sys.executable, "scripts/check-data-slots.py"]),
    ("Launch selection check", ["scripts/launch-priority-check.sh"]),
    ("Handoff retry in the tab", ["node", "scripts/handoff-retry-check.cjs"]),
    ("Session report isolation and Beam recording route", ["node", "scripts/report-isolation-check.cjs"]),
    ("Handoff restore check", ["scripts/check-handoff-restore.sh"]),
    ("Replay of ART's recordings", ["scripts/check-replay-art.sh"]),
    ("Beam restart recordings check", ["scripts/check-beam-restart-recordings.sh"]),
    ("serve pacing check", ["scripts/check-pacer.sh"]),
    ("App times of the window's touches", ["scripts/check-window-times.sh"]),
    ("@CriticalNative calls on Linux", ["scripts/critical-thunk-check.sh"]),
    ("AChoreographer on displays of other rates", ["scripts/choreographer-check.sh"]),
    ("GitHub issue claims", ["node", "--test", "../scripts/issue-claims-check.mjs"]),
    ("Browser frame playout under simulated jitter", ["node", "scripts/playout-check.cjs"]),
    ("serve adaptive bitrate check", ["scripts/check-bitrate.sh"]),
    ("control channel gate check", ["scripts/check-control-auth.sh"]),
    ("control failures are marked", [sys.executable, "scripts/check-control-failures.py"]),
    ("control clients do not echo typed text", [sys.executable, "scripts/control-echo-check.py"]),
    ("ctl.py erases only the selected package", [sys.executable, "scripts/ctl-erase-check.py"]),
    ("AndroidKeyStore entry API check", ["scripts/check-simkeystore.sh"]),
    ("virtual audio output check", ["scripts/check-virtual-out.sh"]),
    ("Opus packet check", ["scripts/check-opus-tap.sh"]),
    ("crash report check", ["scripts/check-crash.sh"]),
    ("forward link check", ["scripts/check-forward-link.sh"]),
    ("serve ttl check", ["scripts/check-ttl.sh"]),
    ("kept session data", ["scripts/check-kept-store.sh"]),
    ("Beam filtered forget", [sys.executable, "scripts/beam-forget-check.py"]),
    ("inspector rule patterns", ["scripts/check-inspector-rules.sh"]),
    ("network host allow list", ["scripts/check-host-allow.sh"]),
    ("device cat check", ["scripts/check-device-cat.sh"]),
    ("replay match check", ["scripts/check-replay-match.sh"]),
    ("HAR save check", ["scripts/check-har-save.sh"]),
    ("Recording driver isolation", [sys.executable, "scripts/recording-isolation-check.py"]),
    ("Recording bisect output", [sys.executable, "scripts/bisect-rec-output-check.py"]),
    ("recording passwords check", ["scripts/check-secrets.sh"]),
    ("Pinned releases (apksim use)", ["scripts/check-use.sh"]),
    ("Homebrew cask rendering", [sys.executable, "scripts/check-homebrew-cask.py"]),
    ("The OpenGL ES library (apksim gles)", [sys.executable, "scripts/gles-check.py"]),
    ("First-use benchmark and installer", [sys.executable, "scripts/first-use-check.py"]),
    ("State folders of an installed release", ["scripts/check-state-folders.sh"]),
    ("State migration and retries", ["scripts/check-migrate-state.sh"]),
    ("Temporary directory cleanup", [sys.executable, "scripts/check-temp-cleanup.py"]),
    ("GNU tools first in PATH", ["scripts/check-gnu-tools.sh"]),
    ("APK training data slots", [sys.executable, "scripts/check-apk-training.py"]),
    ("Exit statuses of training", ["scripts/check-train-status.sh"]),
    ("Saved launch options", ["scripts/check-launch-config.sh"]),
    ("Snapshot worker state", [sys.executable, "scripts/snapshot-state-check.py"]),
    ("visual-diff.py check", [sys.executable, "scripts/visual-diff-check.py"]),
    ("ci-fetch-artifact.py check", [sys.executable, "scripts/ci-fetch-artifact.py", "--self-test"]),
    ("ci-load-image.sh check", [sys.executable, "scripts/ci-load-image-check.py"]),
    ("replay-adb.py check", [sys.executable, "scripts/replay-adb-check.py"]),
    ("maestro.py with the app stopped", [sys.executable, "scripts/maestro-link-check.py"]),
    ("maestro.py translated classes", [sys.executable, "scripts/maestro-classes-check.py"]),
    ("apksim maestro passes the startup cache", [sys.executable, "scripts/maestro-launcher-check.py"]),
    ("Maestro driver versions", ["scripts/check-maestro-driver.sh"]),
    ("crawl-check.py local slot preparation", [sys.executable, "scripts/crawl-driver-check.py"]),
    ("crawl.py replay check", [sys.executable, "scripts/crawl-replay-check.py"]),
    ("crawl-select.py and --diff-seed check", [sys.executable, "scripts/crawl-select-check.py"]),
    ("crawl.py --diff-seed gone screens", [sys.executable, "scripts/crawl-diff-seed-check.py"]),
    ("app map check", [sys.executable, "scripts/appmap-check.py"]),
    ("crawl.py cleanup", [sys.executable, "scripts/crawl-cleanup-check.py"]),
    ("crawl.py data comparison", [sys.executable, "scripts/crawl-data-check.py"]),
    ("crawl.py screen ids", [sys.executable, "scripts/crawl-ids-check.py"]),
    ("crawl.py --freeze-network recording", [sys.executable, "scripts/crawl-freeze-check.py"]),
    ("droidsim engine, without the Android CLI", [sys.executable, "scripts/droidsim-engine-check.py", "--offline", DEBUG_APK]),
    ("Claude Code hooks", [sys.executable, "scripts/check-claude-hooks.py"]),
    ("Scripts the image and the release ship", [sys.executable, "scripts/check-shipped-scripts.py"]),
    ("Licence notices", ["bash", "-c", f"{sys.executable} scripts/notices.py --self-test && {sys.executable} scripts/notices.py --artifacts work/runtime"]),
    ("Launch options", [sys.executable, "scripts/check-launch-options.py"]),
    ("multiapp nodes parsers", ["scripts/multiapp-check.sh", "--parse-check"]),
    ("Headless cross-app routing", [sys.executable, "scripts/headless-os-routing-check.py"]),
    ("Native census", [sys.executable, "scripts/native-census.py"]),
    ("Bundle index", [sys.executable, "scripts/bundle-index-check.py"]),
    ("Coverage of changed lines", [sys.executable, "scripts/coverage-diff-check.py"]),
    ("Device profile converter", [sys.executable, "scripts/device-profile-json-check.py", "--converter-only"]),
    ("Release gate", [sys.executable, "scripts/release-gate-check.py"]),
    ("Release promotion", [sys.executable, "scripts/promote-release-check.py"]),
    ("serve-audio-check self-test", [sys.executable, "scripts/serve-audio-check.py", "--self-test"]),
    ("What a failed quick check prints", [sys.executable, "scripts/run-quick-checks.py", "--self-test"]),
    ("Approval of outside pull requests", [sys.executable, "../scripts/outside-approval.py", "--self-test"]),
    ("Deferred ART issues", [sys.executable, "../scripts/art-followups-check.py"]),
    ("Pull requests cover ART", [sys.executable, "../scripts/art-support.py", "--self-test"]),
    ("Agent reviews of pull requests", [sys.executable, "../scripts/agent-review.py", "--self-test"]),
    ("Whose turn a pull request is", [sys.executable, "../scripts/pr-turns.py", "--self-test"]),
    ("Merging documentation pull requests", [sys.executable, "../scripts/pr-merge-docs.py", "--self-test"]),
    ("Root scripts allowlist", [sys.executable, "scripts/check-root-scripts.py"]),
]


def run_one(item):
    name, cmd = item
    t0 = time.monotonic()
    env = dict(os.environ, APKSIM_STANDBY="0", PYTHONUNBUFFERED="1")  # unbuffered: a traceback comes after what was printed before it
    r = subprocess.run(cmd, cwd=ROOT, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    return name, r.returncode, time.monotonic() - t0, r.stdout


TAIL = 4000  # characters of a failed check's output that are printed as they are
BEFORE = 3  # lines printed before a failing one: often what the check's program logged about it
AFTER = 20  # indented lines printed after it: what was seen instead, or a stack
MOST = 40  # failing lines printed from the part before the tail
LONGEST = 500  # characters of one of those lines
FAILING = re.compile(r"\b(FAIL(S|ED|URE)?|WRONG|Traceback|AssertionError|Exception in thread)\b")
PASSED = re.compile(r"\s*(ok|PASS)\b")  # such a line may name a failure it tested


def report(out):
    """What to print of a failed check's output: its end, and the failing lines from the part that leaves out."""
    if len(out) <= TAIL:
        return out
    start = len(out) - TAIL
    # A line that the cut goes through counts as left out, so that it is printed whole if it failed.
    lines = out[:start].split("\n")
    if lines[-1]:
        lines[-1] += out[start:].split("\n", 1)[0]
    else:
        lines.pop()
    failing = [i for i, line in enumerate(lines) if FAILING.search(line) and not PASSED.match(line)]
    keep = set()
    for i in failing[:MOST]:
        end = i + 1
        while end < len(lines) and lines[end][:1] in (" ", "\t") and not PASSED.match(lines[end]):
            end += 1
        keep.update(range(max(0, i - BEFORE), min(end, i + 1 + AFTER)))
        if "Traceback" in lines[i] and end < len(lines):
            keep.add(end)  # the exception itself
    text, last = [], -1
    for i in sorted(keep):
        if i > last + 1:
            text.append("...")
        text.append(lines[i] if len(lines[i]) <= LONGEST else lines[i][:LONGEST] + "...")
        last = i
    if len(failing) > MOST:
        text.append(f"... and {len(failing) - MOST} more failing lines")
    if not failing:
        text.append("(none)")
    return "\n".join([f"--- failing lines before the last {TAIL} characters:", *text, f"--- the last {TAIL} characters:", out[start:]])


def self_test():
    bad = []

    def check(ok, what):
        print(("ok   " if ok else "FAIL ") + what)
        if not ok:
            bad.append(what)

    passing = "".join(f"ok   step {i}\n" for i in range(1000))
    check(report("FAIL a\nok   b\n") == "FAIL a\nok   b\n", "a short output is printed as it is")
    got = report("one\ntwo\nthree\nfour\nFAIL early: 502\n" + passing + "FAIL late\n")
    head, tail = got.split(f"--- the last {TAIL} characters:\n")
    check(head.split("\n")[1:-1] == ["...", "two", "three", "four", "FAIL early: 502"], "an early failure, with the lines before it")
    check(len(tail) == TAIL and tail.endswith("ok   step 999\nFAIL late\n"), "the end follows, as it was")
    check(got.count("FAIL late") == 1, "a failure in the end is printed once")
    got = report("FAIL a\nFAIL b\n" + passing).split("\n")
    check(got[1:3] == ["FAIL a", "FAIL b"] and got[3].startswith("---"), "neighbours' lines are not repeated")
    got = report("ok   a server that FAILED is retried\n" + passing)
    check("(none)" in got and "retried" not in got, "a line that passed is not a failing one")
    got = report("x\n" * 100 + "FAIL cut " + "y" * 50 + "\n" + "z" * (TAIL - 21) + "\n")
    check("FAIL cut " + "y" * 50 + "\n" in got, "a failing line that the cut goes through is printed whole")
    got = report("".join(f"FAIL {i}\n" for i in range(MOST + 5)) + passing)
    check(f"FAIL {MOST - 1}\n" in got and f"FAIL {MOST}\n" not in got and "and 5 more failing lines" in got, "many failures are counted, not printed")
    got = report("ok   a\nFAIL b\n     seen c\n  ok d\n" + passing)
    check("FAIL b\n     seen c\n---" in got, "the indented lines after a failure, up to one that passed")
    got = report("Traceback (most recent call last):\n" + '  File "x"\n' * 50 + "KeyError: 'the cause'\n" + passing)
    check(got.count('File "x"') == AFTER and "...\nKeyError: 'the cause'\n---" in got, "a long traceback, with its exception")
    got = report("FAIL " + "w" * 900 + "\n" + passing)
    check("w" * (LONGEST - 5) + "...\n" in got and "w" * LONGEST not in got, "a long line is shortened")
    whole = "FAIL first\n" + "z" * (TAIL - 12) + "\n"
    check(len(whole) == TAIL and report(whole) == whole, f"an output of {TAIL} characters is printed as it is")
    check(report("ok   a\n" + whole).count("FAIL first") == 1, "a failure right after the cut is printed once")
    for line in ("FAIL: x", "FAILS x", "FAILURE x", "FAILED: x", "3 FAILED", "Traceback (most recent call last):", "AssertionError: x", "WRONG x",
                 'Exception in thread "main" x'):
        check(line in report(line + "\n" + passing), f"failing: {line}")
    sys.exit(1 if bad else 0)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--self-test", action="store_true", help="check what is printed of a failed check, and run none")
    ap.add_argument("-j", type=int, default=min(4, os.cpu_count() or 4))
    a = ap.parse_args()
    if a.self_test:
        self_test()
    t_start = time.monotonic()
    failed = []
    with concurrent.futures.ThreadPoolExecutor(max_workers=max(1, a.j)) as ex:
        for name, rc, secs, out in ex.map(run_one, CHECKS):
            status = "ok  " if rc == 0 else f"FAIL ({rc})"
            print(f"{status:10s} {secs:5.1f}s  {name}", flush=True)
            if rc != 0:
                failed.append((name, rc, out))
    total = time.monotonic() - t_start
    print(f"\n{len(CHECKS) - len(failed)}/{len(CHECKS)} quick checks passed in {total:.1f}s ({a.j} workers)", flush=True)
    for name, rc, out in failed:
        print(f"\n=== FAIL: {name} (exit {rc}) ===\n{report(out)}", file=sys.stderr)
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
