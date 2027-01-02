#!/usr/bin/env python3
"""Writes the device-difference probe's list of SDK getters (docs/conformance.md "Device-difference probe").

  scripts/gen-probe-sweep.py [--sdk android.jar] [--check]

Reads the public SDK's android.jar (the stub jar: no hidden member is in it) with javap and writes
testapks/composeapp/probe/src/shared/kotlin/dev/apksim/probe/SweepList.kt:
  - SERVICES: the value of every public Context.*_SERVICE constant;
  - MANAGERS: every public class that may be a system service (a *Manager and the few with other names), for
    Context.getSystemServiceName, which knows services whose constants are not in the SDK;
  - MEMBERS: per class, its public, non-static getters without arguments (get*, is*, has*, can*, are*, supports*,
    should*, areX...), which Sweep.kt calls on each service and on the objects an app goes on to (OBJECTS below: a Display, a
    Configuration, NetworkCapabilities...), and their public fields for the classes an app reads those of (FIELDS).
A class's own members only: Sweep.kt walks the object's superclasses and interfaces.
--check writes nothing and exits 1 when the committed file differs. Run it again when compileSdk changes, then
regenerate the table (scripts/gen-device-probe.py). What is left out because it blocks or changes state is in Sweep.kt (SKIP).
"""
import argparse, pathlib, os, re, subprocess, sys, zipfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "testapks/composeapp/probe/src/shared/kotlin/dev/apksim/probe/SweepList.kt"
GETTER = re.compile(r"(get|is|has|can|are|supports|should)[A-Z0-9]\w*$")

# System services whose class is not called *Manager.
SERVICE_CLASSES = ["android.app.job.JobScheduler", "android.content.ClipboardManager", "android.content.pm.CrossProfileApps",
                   "android.content.pm.LauncherApps", "android.media.MediaRouter", "android.os.Vibrator",
                   "android.view.LayoutInflater"]
# *Manager classes that are not system services.
NOT_SERVICES = re.compile(r"android\.(app\.(Fragment|Loader|LocalActivity)Manager|webkit\..*|transition\..*|preference\..*|"
                          r"view\.ViewManager|os\.TestLooperManager|content\.(pm\.PackageManager|res\.AssetManager)|.*\.Test\w+Manager)$")
# The objects Sweep.kt reaches from the services and the context.
OBJECTS = """
android.app.Activity android.app.ActivityManager$RunningAppProcessInfo android.app.Notification$Builder android.app.NotificationManager$Policy
android.bluetooth.BluetoothAdapter android.content.ContentResolver android.content.Context android.content.ContextWrapper
android.content.pm.ApplicationInfo android.content.pm.ConfigurationInfo android.content.pm.InstallSourceInfo android.content.pm.PackageInfo
android.content.pm.PackageItemInfo android.content.pm.PackageManager android.content.pm.SigningInfo android.content.pm.ActivityInfo
android.content.pm.ComponentInfo android.content.pm.PackageInstaller
android.content.res.AssetManager android.content.res.Configuration android.content.res.Resources android.graphics.Insets
android.hardware.Sensor android.hardware.display.DeviceProductInfo android.hardware.biometrics.BiometricManager$Strings
android.location.LocationManager android.location.provider.ProviderProperties android.media.AudioDeviceInfo android.net.ConnectivityManager android.net.DhcpInfo
android.net.LinkProperties android.net.Network android.net.NetworkCapabilities android.net.NetworkInfo android.net.wifi.WifiInfo
android.os.Bundle android.os.LocaleList android.os.PowerManager$WakeLock android.os.StatFs android.os.UserHandle android.os.storage.StorageVolume
android.telephony.ServiceState android.telephony.SignalStrength
android.util.DisplayMetrics android.view.Display android.view.Display$HdrCapabilities android.view.Display$Mode
android.view.DisplayCutout android.view.DisplayShape android.view.InputDevice android.view.KeyCharacterMap android.view.ViewConfiguration android.view.Window android.view.WindowInsets
android.view.WindowInsetsController android.view.WindowManager$LayoutParams android.view.WindowMetrics android.view.inputmethod.InputMethodInfo
android.view.accessibility.CaptioningManager$CaptionStyle android.webkit.WebSettings
""".split()
# Classes whose public instance fields are read as well.
FIELDS = set("""
android.app.ActivityManager$MemoryInfo android.app.ActivityManager$RunningAppProcessInfo android.content.pm.ApplicationInfo
android.content.pm.ConfigurationInfo android.content.pm.PackageInfo android.content.pm.PackageItemInfo android.content.pm.ActivityInfo android.content.pm.ComponentInfo
android.content.res.Configuration android.net.DhcpInfo android.util.DisplayMetrics android.app.NotificationManager$Policy
android.view.WindowManager$LayoutParams android.view.accessibility.CaptioningManager$CaptionStyle
""".split())
# Classes whose static getters are read.
STATICS = """
android.app.ActivityManager android.app.Application android.bluetooth.BluetoothAdapter android.graphics.Typeface android.media.AudioManager
android.media.MediaRecorder android.media.audiofx.AudioEffect android.media.audiofx.Visualizer android.net.Proxy android.net.TrafficStats
android.os.Build android.os.Debug android.os.Environment android.os.LocaleList android.os.Process android.os.UserManager
android.provider.Settings android.telephony.SmsManager android.telephony.SubscriptionManager android.text.format.DateFormat
android.view.InputDevice android.view.ViewConfiguration android.webkit.CookieManager android.webkit.WebView
""".split()


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sdk")
    ap.add_argument("--check", action="store_true")
    a = ap.parse_args()
    sdk = a.sdk or os.path.join(os.environ.get("ANDROID_HOME", os.path.expanduser("~/Library/Android/sdk")), "platforms/android-37.0/android.jar")
    jdk = os.environ.get("JAVA_HOME") or (ROOT / "work/jdk.path").read_text().strip()

    names = [n[:-6].replace("/", ".") for n in zipfile.ZipFile(sdk).namelist() if n.endswith(".class")]
    managers = sorted({n for n in names if re.match(r"android\.[\w.]+Manager$", n) and not NOT_SERVICES.match(n)} | set(SERVICE_CLASSES) & set(names))
    wanted = sorted(set(managers) | (set(OBJECTS) | FIELDS) & set(names))
    absent = (set(OBJECTS) | FIELDS | set(STATICS) | set(SERVICE_CLASSES)) - set(names)
    if absent:
        raise SystemExit("not in %s: %s" % (sdk, " ".join(sorted(absent))))
    text = subprocess.run([jdk + "/bin/javap", "-public", "-constants", "-cp", sdk] + sorted(set(wanted) | set(STATICS) | {"android.content.Context"}),
                          check=True, capture_output=True, text=True).stdout

    members, statics, services, cls = {}, {}, [], None
    for line in text.splitlines():
        m = re.match(r"public (?:\w+ )*(?:class|interface) ([\w.$]+)", line)
        if m:
            cls = m.group(1)
            continue
        m = re.match(r"  public (.*?)([\w$]+)(\(\))?(?: throws [\w., $]+)?(?: = (.*))?;$", line)
        if not m or cls is None:
            continue
        mods, name, call, const = m.groups()
        static = "static " in mods
        if cls == "android.content.Context" and const and name.endswith("_SERVICE") and const.startswith('"'):
            services.append(const.strip('"'))
        if call and GETTER.match(name) and not re.search(r"\bvoid $", mods):
            if static and cls in STATICS:
                statics.setdefault(cls, set()).add(name)
            elif not static and cls in wanted:
                members.setdefault(cls, set()).add(name)
        elif not call and "(" not in line and not static and cls in FIELDS:
            members.setdefault(cls, set()).add("." + name)

    def array(name, doc, lines):
        return "  /** %s */\n  val %s = arrayOf(\n%s  )\n" % (doc, name, "".join('    "%s",\n' % l.replace("$", "\\$") for l in lines))

    def wrap(d):
        return ["%s %s" % (c, " ".join(sorted(d[c]))) for c in sorted(d)]

    out = ("package dev.apksim.probe\n\n"
           "// Written by scripts/gen-probe-sweep.py from the public SDK (%s); do not edit.\n"
           "internal object SweepList {\n" % pathlib.Path(sdk).parent.name
           + array("SERVICES", "The values of Context's public *_SERVICE constants.", sorted(set(services)))
           + array("MANAGERS", "Public classes Context.getSystemServiceName is asked about.", managers)
           + array("MEMBERS", "CLASS MEMBER...: getters without arguments, and fields (a leading dot).", wrap(members))
           + array("STATICS", "CLASS GETTER...: static getters without arguments.", wrap(statics)) + "}\n")
    count = "%d services, %d manager classes, %d members of %d classes, %d static getters" % (
        len(set(services)), len(managers), sum(map(len, members.values())), len(members), sum(map(len, statics.values())))
    if a.check:
        if not OUT.exists() or OUT.read_text() != out:
            print("%s is not what %s gives: run scripts/gen-probe-sweep.py" % (OUT.name, sdk))
            sys.exit(1)
        print("%s is current: %s" % (OUT.name, count))
        return
    OUT.write_text(out)
    print("%s: %s" % (OUT.relative_to(ROOT), count))


main()
