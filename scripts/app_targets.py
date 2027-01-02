#!/usr/bin/env python3
"""Shared target classification, launcher resolution, and option sets for Android (apksim) and iOS (ipasim)."""
from __future__ import annotations

import os
import urllib.parse

ANDROID_EXTS = (".apk", ".apks", ".xapk", ".apkm")
IOS_EXTS = (".ipa", ".app", ".app.zip")

SHARED_FLAGS = {"--headless", "--fresh", "--no-network", "--exit-after-first-frame"}
SHARED_VALUES = {
    "--appearance",
    "--locale",
    "--timezone",
    "--location",
    "--max-fps",
    "--permissions",
    "--biometrics",
    "--timeout",
    "--window",
    "--control-bind",
    "--control-token-file",
}
IOS_VALUES = {
    "--ios-backend",
    "--ios-profile",
    "--ios-keep",
    "--ios-device",
    "--ios-udid",
    "--ios-device-set",
    "--ios-net-proxy",
    "--ios-ca-cert",
}
BOTH_ANDROID_FLAGS = {
    "--no-sandbox",
    "--no-autofill",
    "--soft-keyboard",
    "--no-relaunch-on-exit",
    "--no-activity",
    "--float-on-top",
    "--netrc",
    "--move-shared-data",
}
BOTH_ANDROID_VALUES = {
    "--adb",
    "--device",
    "--activity",
    "--font-scale",
    "--engine",
    "--data-slots",
    "--network-profile",
    "--network-host",
    "--prop",
    "--setting",
    "--build",
    "--feature",
    "--debug",
    "--jvm",
    "--peer",
    "--rec",
    "--ui-inspect",
    "--status-bar",
    "--nav-bar",
    "--bluetooth",
    "--camera",
    "--video",
    "--audio",
    "--clock",
    "--anim-scale",
    "--serial",
    "--wifi",
    "--cellular",
    "--wifi-signal",
    "--sdcard-file",
    "--data-file",
}


def classify_target(path: str, *, inspect_dir: bool = False, allow_url: bool = False) -> str | None:
    """Return 'android', 'ios', or None based on target extension (and optionally bundle directory or URL)."""
    low = path.rstrip("/").lower()
    if allow_url and (low.startswith("http://") or low.startswith("https://")):
        url_path = urllib.parse.urlsplit(path).path.rstrip("/").lower()
        if any(url_path.endswith(ext) for ext in IOS_EXTS):
            return "ios"
        return "android"
    if any(low.endswith(ext) for ext in IOS_EXTS):
        return "ios"
    if any(low.endswith(ext) for ext in ANDROID_EXTS):
        return "android"
    if inspect_dir and os.path.isdir(path):
        if os.path.isfile(os.path.join(path, "Info.plist")):
            return "ios"
        try:
            names = os.listdir(path)
        except OSError:
            return None
        has_apk = any(n.lower().endswith(".apk") and os.path.isfile(os.path.join(path, n)) for n in names)
        has_app = any(n.lower().endswith(".app") and os.path.isdir(os.path.join(path, n)) for n in names)
        if has_apk and not has_app:
            return "android"
        if has_app and not has_apk:
            return "ios"
    return None


def find_android_launcher(repo_root: str, env: dict[str, str] | None = None, *, allow_shared_env: bool = False) -> str:
    """Locate the Android apksim launcher inside a checkout (or from explicit env override)."""
    environ = os.environ if env is None else env
    override = environ.get("APKSIM_ANDROID_LAUNCHER") or (environ.get("APKSIM_LAUNCHER") if allow_shared_env else None)
    if override:
        return override
    for rel in (("apksim", "apksim"), ("bin", "apksim"), ("apksim",)):
        candidate = os.path.join(repo_root, *rel)
        if os.path.isfile(candidate):
            return os.path.realpath(candidate)
    return os.path.join(repo_root, "apksim", "apksim")


def find_ios_launcher(repo_root: str, env: dict[str, str] | None = None, *, allow_shared_env: bool = False) -> str:
    """Locate the iOS ipasim launcher inside a checkout (or from explicit env override)."""
    environ = os.environ if env is None else env
    override = environ.get("APKSIM_IOS_LAUNCHER") or (environ.get("APKSIM_LAUNCHER") if allow_shared_env else None)
    if override:
        return override
    for rel in (("ipasim", "ipasim"), ("bin", "ipasim")):
        candidate = os.path.join(repo_root, *rel)
        if os.path.isfile(candidate):
            return os.path.realpath(candidate)
    return os.path.join(repo_root, "ipasim", "ipasim")
