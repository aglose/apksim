#!/usr/bin/env python3
"""Writes testapks/composeapp/device-probe-api37.tsv from a device's runs of the device-difference probe.

  scripts/gen-device-probe.py -s SERIAL APP.apk TEST.apk PROBE.apk [--runs N] [--reboot] [--save DIR] [-o OUT]
  scripts/gen-device-probe.py --from FILE... [-o OUT]

Each run installs the packages afresh (the test pair without runtime permissions, the probe app with all of its, `-g`),
runs DeviceProbeTest with `am instrument` (context `test`) and the :probe app (contexts `app` and `activity`), and
uninstalls them. --runs (3) runs must agree, with --reboot the last of them after a reboot: a key whose value is not the same in every run is
named and nothing is written. Leave it out of the probe then (Sweep.kt's SKIP, with the reason) or normalise it, and run
again: the table is what a device of this API level always says.
--save DIR keeps each run's lines (DIR/run-N.txt); --from reads such files instead of asking adb.

One line per value: KEY, CONTEXTS (`all`, or those of test, app and activity that have this value), VALUE, tab separated
and sorted, so a regeneration diffs cleanly. Values are classes (`>0`, `non-null`, `1..100`, a boolean, a framework
class's name, `EXCEPTION:ClassName`), never text: anything else is refused, so nothing that identifies a machine, a user
or a network gets into the repository.
Use an idle emulator on AC power, its screen on and unlocked: `battery.charging`, `power.*` depend on it. The AVD needs `hw.mainKeys=no` in
its config.ini: without the line (an AVD made by hand) the emulator has hardware navigation keys, so no navigation bar, as no phone
today, and the insets and ViewConfiguration.hasPermanentMenuKey say so. A device without a navigation bar is refused.
"""
import argparse, pathlib, re, subprocess, sys, time

import device_probe as dp

# A short word or a small number, a range, a class name: nothing that can hold an address, a name or an identifier.
VALUE = re.compile(r"-?\d{1,4}|[<>]-?\d{1,3}|-?\d{1,3}\.\.-?\d{1,3}|EXCEPTION:\w{1,60}|[A-Za-z][A-Za-z0-9_-]{0,39}|android(\.\w{1,40}){1,8}|(com\.android|dalvik|java)(\.\w{1,40}){1,8}")
HEX = re.compile(r"[0-9A-Fa-f]{12,}")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("apks", nargs="*", metavar="APP.apk TEST.apk PROBE.apk")
    ap.add_argument("-s", "--serial")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--reboot", action="store_true")
    ap.add_argument("--save")
    ap.add_argument("--from", dest="src", nargs="+")
    ap.add_argument("-o", "--out", default=str(dp.TABLE))
    a = ap.parse_args()

    def adb(*args, check=True):
        return subprocess.run(["adb"] + (["-s", a.serial] if a.serial else []) + list(args), check=check, capture_output=True, text=True).stdout

    def ready():
        adb("wait-for-device")
        while adb("shell", "getprop", "sys.boot_completed", check=False).strip() != "1":
            time.sleep(1)

    def navigation_bar():
        if not re.search(r"InsetsSource\b.*type=navigationBars", adb("shell", "dumpsys", "window", "displays")):
            raise SystemExit("the device has no navigation bar: set hw.mainKeys=no in the AVD's config.ini and start it again")

    def package(apk):
        out = subprocess.run(["unzip", "-p", apk, "AndroidManifest.xml"], check=True, capture_output=True).stdout
        for name in ("dev.apksim.composeapp.test", "dev.apksim.composeapp", dp.PROBE_APP):
            if name.encode("utf-16le") in out or name.encode() in out:
                return name
        raise SystemExit("%s is not one of the test app's APKs" % apk)

    def run(app, test, probe):
        for p in (package(test), package(app), package(probe)):
            adb("uninstall", p, check=False)
        adb("install", app), adb("install", test), adb("install", "-g", probe)
        adb("shell", "input keyevent KEYCODE_WAKEUP; wm dismiss-keyguard")
        ins = re.search(r"instrumentation:(dev\.apksim\.composeapp[^ ]*) ", adb("shell", "pm", "list", "instrumentation"))
        text = adb("shell", "am", "instrument", "-w", "-r", "-e", "class", dp.TEST_CLASS, "-e", "deviceProbe", "true", ins.group(1))
        adb("shell", "am", "start", "-W", "-n", dp.PROBE_APP + "/.MainActivity")
        for _ in range(180):
            out = adb("shell", "run-as", dp.PROBE_APP, "cat", "files/probe.txt", check=False)
            if "probe.done=" in out:
                break
            time.sleep(1)
        else:
            raise SystemExit("the probe app wrote no values in 180 s: adb logcat -d | grep AndroidRuntime")
        for p in (package(test), package(app), package(probe)):
            adb("uninstall", p, check=False)
        return text + "\n" + out

    texts = []
    if a.src:
        texts = [pathlib.Path(f).read_text() for f in a.src]
    else:
        if len(a.apks) != 3:
            ap.error("APP.apk, TEST.apk and PROBE.apk are required (or --from)")
        ready()
        navigation_bar()
        for i in range(a.runs):
            if a.reboot and i == a.runs - 1:
                adb("reboot")
                time.sleep(5)
                ready()
                time.sleep(60)  # the services that start after boot_completed: Wi-Fi, the SIM, the keyboard
            texts.append(run(*a.apks))
            if a.save:
                d = pathlib.Path(a.save)
                d.mkdir(parents=True, exist_ok=True)
                (d / ("run-%d.txt" % (i + 1))).write_text(texts[-1])
            print("run %d: %d values" % (i + 1, len(dp.parse(texts[-1]))), file=sys.stderr)
    runs = [dp.parse(t) for t in texts]
    for i, r in enumerate(runs, 1):
        for c in dp.CONTEXTS:
            if sum(k[1] == c for k in r) < 100:
                raise SystemExit("run %d: no %s values: did the probe run? output tail:\n%s" % (i, c, texts[i - 1][-1500:]))
    keys = set().union(*runs)
    bad = sorted({"%s=%s" % (k[0], r[k]) for r in runs for k in r if not VALUE.fullmatch(r[k]) or HEX.search(r[k])})
    if bad:
        raise SystemExit("values that are not a class of value (they may identify a machine, a user or a network):\n  " + "\n  ".join(bad))
    unsteady = sorted(k for k in keys if len({r.get(k, "<missing>") for r in runs}) > 1)
    if unsteady:
        print("%d values are not the same in every run: skip (Sweep.kt SKIP) or normalise them. Nothing written." % len(unsteady))
        for k in unsteady:
            print("  %-9s %-60s %s" % (k[1], k[0], "  ".join(r.get(k, "<missing>") for r in runs)))
        sys.exit(1)
    lines = dp.merged(runs[0])
    with open(a.out, "w") as f:
        f.write("# KEY\tCONTEXTS\tVALUE. Generated by scripts/gen-device-probe.py from the device-difference probe's runs on an API 37 emulator; do not edit.\n")
        for key, cs, v in lines:
            f.write("%s\t%s\t%s\n" % (key, dp.context_field(cs), v))
    print("%s: %d values (%s) on %d lines, the same in %d runs" % (
        a.out, len(keys), ", ".join("%s %d" % (c, sum(k[1] == c for k in keys)) for c in dp.CONTEXTS), len(lines), len(runs)))


main()
