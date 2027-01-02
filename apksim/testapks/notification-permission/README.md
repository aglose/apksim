# Notification permission on a fresh install

[Issue #1016](https://github.com/aglose/apksim/issues/1016) asks how one app behaves across runtime
versions. This fixture targets 33, supports API 26 and later, and uses one ordinary notification
on a default-importance channel. It has no network permission. It reads the initial state **before**
creating the channel. On API 33 and newer it requests `POST_NOTIFICATIONS` and posts after the
callback, including on denial. On older versions it skips the request and posts directly.

## Measured on 2026-12-26

apksim 0.107.0, macOS arm64, headless phone, en-US, `--permissions ask`. Both runs started with
permission denied and `areNotificationsEnabled() == false`. The headless control channel reported
a pending request in both cases. No graphical dialog was observed in this mode.

| Runtime | Answer | Callback | Enabled before post | Active after settling | Simulator listing |
| --- | --- | --- | --- | --- | --- |
| apksim API 37 | Allow | granted | true | yes | 1 × Probe 1016 |
| apksim API 37 | Deny | denied | false | no | none |
| Android API 32 | No request in code | Untested | — | — | — |
| Android API 33 | Allow | Untested | — | — | — |
| Android API 33 | Deny | Untested | — | — | — |

`notify()` returned normally in both measured runs. After settling, the app checks for its
notification ID and the simulator's `notifications` command lists titles from the same
`getActiveNotifications()` data. An empty list shows that no post remained active. It does
not establish when the post was dropped. Android parity and the device dialog remain unverified.

## Repeat on a Mac

From the checkout root, use JDK 17, Android SDK platform 34 and build-tools 34.0.0, Python 3 and zip.
The build reads the local SDK and writes a new unsigned APK. Two local builds with javac 17.0.11
had SHA-256 `9f761cff2467a357a35f72bfa0945929a37a1892f3306e1b2517aed56c180c6d`.
Set `APKSIM_ROOT` to the directory containing the unpacked Mac release's launcher.

```bash
dir=$(mktemp -d)
probe=testapks/notification-permission
bash "$probe/build.sh" "$dir/probe.apk"
python3 "$probe/check.py" "$dir/probe.apk" --root "${APKSIM_ROOT:?Set APKSIM_ROOT to the unpacked release}"
```

For a built source checkout, omit the `--root` option and its value. Each run uses separate temporary state,
a fresh launch, no network or autofill, no standby and an automatic control port.

## Android comparison still needed

Use one signed copy for **all** comparisons, including a fresh apksim run. Record its SHA-256
separately because signing changes the bytes. On each clean API 32 and 33 device, record the
runtime, target, initial permission and enabled state. Tap **Run probe** once, record whether
a dialog appears and answer it if offered. After the screen reports the callback and post,
tap **Check delivery** and compare the active flag with the notification shade. Repeat on
a clean API 33 device for the other answer. Keep the target fixed throughout. This comparison
alone cannot establish what would change for a different target SDK.
