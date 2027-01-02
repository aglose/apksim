# Compare the OpenCalc journey with Android

Run one [five-step task](../apksim/scripts/journeys/opencalculator/multiply.json) twice on apksim and twice on
a dedicated Android phone. Each side also runs two negative controls. You can collect the two reports
on separate machines and compare them offline.

Every run starts with fresh app data. The driver finds each key by exact visible text. It taps 7, × and 6,
checks for `7×6`, taps =, checks for `42`, then taps + and checks for `42+`. The negative control requires
`43` at step four. It succeeds only if that assertion fails there with `42` still on screen. The control
ends before tapping +. Ambiguous keys fail the step.

## Prepare the input

Use Python 3 in a checkout with the [pinned OpenCalc build](../apksim/scripts/corpus.json).
The runner accepts only [OpenCalc build 53](https://f-droid.org/repo/com.darkempire78.opencalculator_53.apk)
and the matching journey. It stages a private copy of the APK and checks both SHA-256 values before
contacting adb or starting an app.

| Input | SHA-256 |
|---|---|
| OpenCalc 53 | `2642613868a8a80f0ce963a4863bc153e7281b97b3bbdf36ca92a99dded7134a` |
| multiply.json | `645a45cbcabc0bf3bff13118e41c2f578711ffe5e3242aed054afdd3525f2a1b` |

## Collect the apksim evidence

On a built Mac checkout run

```bash
python3 scripts/device-parity.py apksim OpenCalc.apk --out run-sim
```

Each launch uses a fresh temporary state folder, the phone profile and en-US, with no autofill or saved
launch defaults. For Linux use an image compatible with your checkout, with container networking disabled.
From the checkout root, set `IMAGE` to the image tag and put the APK in the working directory.

```bash
mkdir -p work/parity
docker run --rm --network none --entrypoint python3 \
  -v "$PWD/scripts:/opt/apksim/scripts:ro" -v "$PWD/OpenCalc.apk:/work/OpenCalc.apk:ro" \
  -v "$PWD/work/parity:/results" "$IMAGE" /opt/apksim/scripts/device-parity.py \
  apksim /work/OpenCalc.apk --out /results/run-sim
```

The Docker example writes `work/parity/run-sim/evidence.json`. Use that path in the comparison below.
On a Linux host the container's root user owns the folder. Take it over first with
`sudo chown -R "$(id -u):$(id -g)" work/parity`.

## Collect the Android evidence

**Use only a dedicated, disposable test device.** The command installs, opens, taps and uninstalls
OpenCalc four times. Use a recent Android SDK Platform Tools release, a single user (user 0), a USB
connection with debugging authorized, English (United States), an unlocked portrait phone and no
network or backup restore. Close other windows and leave the device idle. The tool checks the
user and system locale. You control the device's connectivity, rotation and backup settings.

```bash
adb devices -l
python3 scripts/device-parity.py android OpenCalc.apk --serial "$SERIAL" --yes --out run-android
```

Set `SERIAL` to the exact device serial from the listing. The runner rechecks the serial and transport ID
before each adb command. It refuses a pre-existing package or retained data across users and requests
an install without replacement.
It checks the installed APK's SHA-256 and path, reads the active window with UI Automator and checks
the focused package again before sending a tap. It never clears an existing installation. If the
package moves, its hash changes or the device disconnects, cleanup can leave OpenCalc installed.
Inspect the device before retrying. Avoid using the device or running another installer during a run.
A focus change between the check and Android dispatching a tap can affect another window.

A USB transport reported by adb identifies a phone for this check. Emulators reporting QEMU or an
emulator serial are labelled separately. The script refuses apksim's own adb endpoint. An emulator
comparison needs `--allow-emulator` on the **compare** command. Treat that result as emulator evidence only.

## Compare and diagnose

```bash
python3 scripts/device-parity.py compare run-sim/evidence.json run-android/evidence.json --out comparison
```

Choose a fresh output folder for every invocation. The two collection commands each write
`evidence.json` with the input hashes, host platform and architecture, target kind, reported API level
and the outcome of each step in order. Exit 0 means that side met all four checks.
Exit 1 means a step or control failed. A single side always leaves parity unassessed.

Open `comparison/comparison.md` for both sets of runs and links to any local captures. Keep the
evidence and captures together. These links can include local folder names. The machine-readable
`comparison.json` has the reference kind and the failed case, step number and reason for each failed run. Exit 0 requires both sides to pass both repetitions and both controls.
Exit 1 indicates a failure on either side. Omitting the Android file or supplying an emulator without
opting in gives `unassessed` and exit 2. Setup failures, invalid reports, mismatched pins and unconfirmed
cleanup also exit 2 and can leave no report. Only compare trusted evidence. The files carry no signature.
A pass covers this task and these builds alone.

By default the reports omit serial numbers, screen text outside the fixed expectations and device logs.
Add `--capture` when collecting a side to save local PNGs for failed checks and the deliberate step-four
failures. apksim also writes [interactive layouts](ui-inspection.md#save-an-interactive-layout).
Look beside the evidence for the case name, for example `negative-1.png`. Device screenshots can include
notifications or other private information. Inspect artifacts before sharing them.

The [offline regression checks](../apksim/scripts/device-parity-check.py) use a stand-in adb.
The [existing reference notes](../apksim/scripts/journeys/opencalculator/README.md) list completed host runs.
