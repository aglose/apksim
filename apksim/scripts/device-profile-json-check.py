#!/usr/bin/env python3
"""JSON device profiles and the user's default profile (`--device-profile FILE.json`, ~/.config/apksim/device.json):

    scripts/device-profile-json-check.py [APK]   (default: the test app's debug APK; needs a built runtime)

Part 1 (no JVM): scripts/device-profile-args.py turns a profile into launcher options, and a typo or a bad value exits 2.
Part 2 (headless launches): a profile's display, locale, night mode, font scale, sensor and location reach the app;
$APKSIM_DEVICE_PROFILE is the team default and an option on the command line beats it; the `wear` and `auto` presets
give a round watch and a car-mode head unit with the automotive feature.
"""
import json
import os
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LAUNCHER = os.environ.get("APKSIM_LAUNCHER", os.path.join(ROOT, "apksim"))
ARGS = [a for a in sys.argv[1:] if not a.startswith("--")]
APK = ARGS[0] if ARGS else os.path.join(ROOT, "testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk")
PORT = 7461
OK = True


def check(c, what):
    global OK
    OK &= bool(c)
    print(("ok   " if c else "FAIL ") + what, flush=True)


def args_of(profile, d):
    p = os.path.join(d, "p.json")
    with open(p, "w") as f:
        json.dump(profile, f)
    r = subprocess.run([sys.executable, "-I", os.path.join(ROOT, "scripts/device-profile-args.py"), p], capture_output=True, text=True)
    return r.returncode, r.stdout.split("\n")[:-1] if r.stdout else [], r.stderr


def drive(*cmds):
    r = subprocess.run([sys.executable, os.path.join(ROOT, "scripts/drive.py"), str(PORT), *cmds], capture_output=True, text=True, timeout=120)
    return r.stdout


def launch(env_extra, *opts):
    env = dict(os.environ, APKSIM_STANDBY="0", **env_extra)
    log = tempfile.NamedTemporaryFile(suffix=".log", delete=False)
    p = subprocess.Popen([LAUNCHER, "--headless", "--control", str(PORT), *opts, APK], env=env, stdout=log, stderr=subprocess.STDOUT)
    return p


def run(env_extra, *opts, cmds=("wait 4000", "config", "location", "sensor")):
    p = launch(env_extra, *opts)
    try:
        out = drive(*cmds)
    finally:
        subprocess.run([sys.executable, os.path.join(ROOT, "scripts/drive.py"), str(PORT), "quit"], capture_output=True, timeout=60)
        try:
            p.wait(timeout=30)
        except subprocess.TimeoutExpired:
            p.kill()
    return out


with tempfile.TemporaryDirectory() as d:
    rc, out, err = args_of({"size": [1080, 1920], "density": 240, "locale": "fr-FR", "night": True, "fontScale": 1.3,
                            "refreshRate": 60, "sensors": {"light": 300}, "location": [51.5007, -0.1246],
                            "features": ["android.hardware.nfc", "android.hardware.telephony=false"],
                            "settings": {"global:foo": "bar"}, "build": {"MODEL": "TeamPhone"}}, d)
    check(rc == 0 and out == ["--device", "1080x1920px@240dpi", "--locale", "fr-FR", "--font-scale", "1.3", "--appearance", "dark",
                              "--max-fps", "60", "--sensor", "light=300", "--location", "51.5007000,-0.1246000", "--build", "MODEL=TeamPhone",
                              "--feature", "android.hardware.nfc", "--feature", "android.hardware.telephony=false",
                              "--setting", "global:foo=bar"], f"a profile expands to launcher options ({rc} {out})")
    rc, out, err = args_of({"nigth": True}, d)
    check(rc == 2 and "unknown key" in err, "a misspelt key is refused, not ignored")
    rc, out, err = args_of({"size": [1080, 1920]}, d)
    check(rc == 2 and "go together" in err, "size without density is refused")
    rc, out, err = args_of({"refreshRate": 240}, d)
    check(rc == 2 and "1-120" in err, "a refresh rate over 120 is refused")
    rc, out, err = args_of({"location": "here"}, d)
    check(rc == 2, "a bad location is refused")
    rc, out, err = args_of({"build": {"X=1\n--no-sandbox\n--build\nY": "z"}}, d)
    check(rc == 2, "a build key with a line break cannot add launcher options")
    rc, out, err = args_of({"settings": {"global:a\n--jvm\n-Dx": "z"}}, d)
    check(rc == 2, "a setting key with a line break cannot add launcher options")
    rc, out, err = args_of({"location": [1e-05, 2.5]}, d)
    check(rc == 0 and out == ["--location", "0.0000100,2.5000000"], "a small coordinate is not written in exponent form")
    rc, out, err = args_of({}, d)
    check(rc == 0 and out == [], "an empty profile expands to nothing")
    os.environ["APKSIM_PROFILE_NO_DEVICE"] = "1"
    rc, out, err = args_of({"device": "tablet", "kind": "tv", "locale": "fr-FR"}, d)
    del os.environ["APKSIM_PROFILE_NO_DEVICE"]
    check(rc == 0 and out == ["--locale", "fr-FR"], "a default profile's device is left out under a command line that names one")

    if "--converter-only" in sys.argv:
        sys.exit(0 if OK else 1)
    prof = os.path.join(d, "team.json")
    with open(prof, "w") as f:
        json.dump({"size": [1080, 1920], "density": 240, "locale": "fr-FR", "night": True, "fontScale": 1.3,
                   "sensors": {"light": 300}, "location": [51.5007, -0.1246]}, f)
    out = run({}, "--device-profile", prof)
    check("1080, 1920" in out and "240dpi" in out and "[fr_FR]" in out and " night " in out and out.startswith("config -> app {1.3"), "--device-profile FILE.json: display, locale, night, font scale")
    check("location -> 51.500700, -0.124600" in out, "the profile's location is the device's")
    check("light: 300" in out or "light 300" in out, "the profile's sensor value reaches the sensor")
    # The team default: its options come first, so the command line wins.
    out = run({"APKSIM_DEVICE_PROFILE": prof}, "--locale", "de-DE")
    check("[de_DE]" in out and "240dpi" in out and " night " in out, "$APKSIM_DEVICE_PROFILE is the default and an option on the command line beats it")
    out = run({"APKSIM_DEVICE_PROFILE": ""})
    check("[fr_FR]" not in out and " night " not in out, "an empty $APKSIM_DEVICE_PROFILE means no default")
    home = os.path.join(d, "home")
    os.makedirs(home + "/.config/apksim")
    os.replace(prof, home + "/.config/apksim/device.json")
    out = run({"HOME": home}, "--font-scale", "1.0")
    check("[fr_FR]" in out and "app {1.0" in out, "~/.config/apksim/device.json is read when it exists")

out = run({}, "--device", "wear")
check("isScreenRound=true" in out and " watch" in out, "the wear preset is a round watch")
out = run({}, "--device", "auto")
check(" car" in out or "car " in out, "the auto preset is in car mode")
if subprocess.run(["which", "adb"], capture_output=True).returncode == 0:
    p = launch({}, "--device", "auto", "--adb", "5599")
    try:
        drive("wait 4000")
        subprocess.run(["adb", "connect", "localhost:5599"], capture_output=True, timeout=30)
        feats = subprocess.run(["adb", "-s", "localhost:5599", "shell", "pm", "list", "features"], capture_output=True, text=True, timeout=60).stdout
        subprocess.run(["adb", "disconnect", "localhost:5599"], capture_output=True, timeout=30)
    finally:
        drive("quit")
        p.wait(timeout=30)
    check("feature:android.hardware.type.automotive" in feats, "the auto preset has the automotive feature")
sys.exit(0 if OK else 1)
