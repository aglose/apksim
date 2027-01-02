#!/usr/bin/env python3
"""Expand a JSON device profile into launcher options, one per line (the launcher's `--device-profile FILE.json`).

  scripts/device-profile-args.py FILE.json

A profile is a JSON object; every key is optional:
  device       a preset (phone, tablet, wear, auto, ...), "WxH[@density]" in dp, or "WxHpx@Ndpi"
  size, density  the display in pixels and dpi, as `wm size` and `wm density` print them: "size": [1080, 2340]
  kind         phone|foldable|tablet|desktop|tv|watch, where the size alone would give another
  locale, timezone, fontScale, clock
  night        true/false (--appearance dark/light); "appearance": "dark"|"light" says the same
  refreshRate  the frame rate cap, 1-120 (--max-fps)
  sensors      {"light": 300, "proximity": "near", "accel": "0:0:9.81"} (--sensor)
  location     [lat, lng] or "lat,lng" (--location)
  build        {"MODEL": "...", "VERSION.RELEASE": "..."} (--build)
  features     ["android.hardware.nfc", "android.hardware.telephony=false"] or {"NAME": true|false} (--feature)
  settings     {"global:KEY": "value"} (--setting)
  permissions  "grant-all"-style value of --permissions
An unknown key or a bad value exits 2 with a message on stderr, so a typo in a shared file is not silently ignored.
"""
import json
import os
import re
import sys

KINDS = {"phone", "foldable", "tablet", "desktop", "tv", "watch"}
KEYS = {"device", "size", "density", "kind", "locale", "timezone", "fontScale", "clock", "night", "appearance",
        "refreshRate", "sensors", "location", "build", "features", "settings", "permissions", "comment"}


def die(msg):
    print(f"device profile: {msg}", file=sys.stderr)
    sys.exit(2)


def text(v, what):
    if isinstance(v, bool) or not isinstance(v, (str, int, float)):
        die(f"{what} must be a string or number")
    s = str(v)
    if "\n" in s or "\r" in s or "\0" in s:
        die(f"{what} has a line break")
    return s


def expand(p):
    if not isinstance(p, dict):
        die("the file must hold a JSON object")
    for k in p:
        if k not in KEYS:
            die(f"unknown key {k!r} (known: {', '.join(sorted(KEYS - {'comment'}))})")
    out = []
    if os.environ.get("APKSIM_PROFILE_NO_DEVICE"):
        # A default profile under a command line that names the device (or a skin, whose device it is): keep its device out.
        p = {k: v for k, v in p.items() if k not in ("device", "size", "density", "kind")}
    size, density = p.get("size"), p.get("density")
    if "device" in p and (size is not None or density is not None):
        die("device and size/density say the same thing: give one")
    if size is not None or density is not None:
        if size is None or density is None:
            die("size and density go together")
        if not (isinstance(size, list) and len(size) == 2 and all(isinstance(n, int) and not isinstance(n, bool) and n > 0 for n in size)):
            die('size is [width, height] in pixels, e.g. [1080, 2340]')
        if isinstance(density, bool) or not isinstance(density, (int, float)) or not 120 <= density <= 640:
            die("density is dpi, 120-640, e.g. 420")
        out += ["--device", f"{size[0]}x{size[1]}px@{density:.4f}".rstrip("0").rstrip(".") + "dpi"]
    elif "device" in p:
        out += ["--device", text(p["device"], "device")]
    if "kind" in p:
        if p["kind"] not in KINDS:
            die(f"kind is one of {', '.join(sorted(KINDS))}")
        out += ["--device-kind", p["kind"]]
    if "locale" in p:
        out += ["--locale", text(p["locale"], "locale")]
    if "timezone" in p:
        out += ["--timezone", text(p["timezone"], "timezone")]
    if "fontScale" in p:
        out += ["--font-scale", text(p["fontScale"], "fontScale")]
    if "clock" in p:
        out += ["--clock", text(p["clock"], "clock")]
    if "night" in p and "appearance" in p:
        die("night and appearance say the same thing: give one")
    if "night" in p:
        if not isinstance(p["night"], bool):
            die("night is true or false")
        out += ["--appearance", "dark" if p["night"] else "light"]
    if "appearance" in p:
        if p["appearance"] not in ("dark", "light"):
            die("appearance is dark or light")
        out += ["--appearance", p["appearance"]]
    if "refreshRate" in p:
        r = p["refreshRate"]
        if isinstance(r, bool) or not isinstance(r, (int, float)) or r != int(r) or not 1 <= r <= 120:
            die("refreshRate is a whole number, 1-120")
        out += ["--max-fps", str(int(r))]
    for name, v in (p.get("sensors") or {}).items():
        if not re.fullmatch(r"[a-z-]+", name):
            die(f"sensor name {name!r}")
        out += ["--sensor", f"{name}={text(v, 'sensor ' + name)}"]
    if "location" in p:
        loc = p["location"]
        if isinstance(loc, list) and len(loc) == 2 and all(isinstance(n, (int, float)) and not isinstance(n, bool) for n in loc):
            loc = f"{loc[0]:.7f},{loc[1]:.7f}"
        if not isinstance(loc, str) or not re.fullmatch(r"-?\d+(\.\d+)?,\s*-?\d+(\.\d+)?", loc):
            die('location is [latitude, longitude] or "lat,lng"')
        out += ["--location", loc.replace(" ", "")]
    for k, v in (p.get("build") or {}).items():
        if not re.fullmatch(r"[A-Za-z0-9_.]+", str(k)):
            die(f"build field {k!r}")
        out += ["--build", f"{k}={text(v, 'build ' + k)}"]
    feats = p.get("features") or []
    if isinstance(feats, dict):
        feats = [n if v is True else f"{n}=false" for n, v in feats.items()]
    for f in feats:
        out += ["--feature", text(f, "feature")]
    for k, v in (p.get("settings") or {}).items():
        if not re.fullmatch(r"(global|secure|system):[^=\n\r]+", k):
            die(f"setting {k!r} is global|secure|system:KEY")
        out += ["--setting", f"{k}={text(v, 'setting ' + k)}"]
    if "permissions" in p:
        out += ["--permissions", text(p["permissions"], "permissions")]
    return out


def main():
    if len(sys.argv) != 2:
        die("usage: device-profile-args.py FILE.json")
    try:
        with open(sys.argv[1]) as f:
            p = json.load(f)
    except OSError as e:
        die(f"cannot read {sys.argv[1]}: {e.strerror}")
    except ValueError as e:
        die(f"{sys.argv[1]} is not JSON: {e}")
    out = expand(p)
    if out:
        print("\n".join(out))


if __name__ == "__main__":
    main()
