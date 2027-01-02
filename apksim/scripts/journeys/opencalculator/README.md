# OpenCalc build 53 on macOS and Linux

To repeat this task with exact text checks and negative controls, use the
[Android comparison runner](../../../docs/device-parity.md). Keep physical and emulator results separate.

[Issue #1027](https://github.com/aglose/apksim/issues/1027) compares the same [five steps](multiply.json)
on each host. Start with fresh app data, an empty expression, a phone in English (en-US), no
autofill and no network. Tap **7**, **×**, **6** and check for `7×6`. Tap **=** and check for
`42`. Tap **+** and check for `42+`. Each check requires exact visible text.

| Host and apksim revision | Date (UTC) | Attempt 1 | Attempt 2 | First failed step |
| --- | --- | --- | --- | --- |
| macOS 27.3 arm64, [0.107.0](https://github.com/aglose/apksim/releases/tag/v0.107.0) | 2026-12-26 | 5/5 passed | 5/5 passed | None |
| Linux arm64, [50e4a03a](https://github.com/aglose/apksim/commit/50e4a03adb72482de76ec6734b690c9c555ae57f) | 2026-12-20 | 5/5 passed | 5/5 passed | None |
| Android emulator, API 36 (Google APIs, arm64), comparison runner | 2026-12-30 | 5/5 passed | 5/5 passed | None |
| Android phone | — | Not run | Not run | — |

The Linux results come from [run 50687616505, attempt 1](https://github.com/aglose/apksim/actions/runs/50687616505/attempts/1)
in the [published history](https://apksim.dev/compatibility/results.json). Both host runs used the
same APK, journey and journey runner. The simulator revisions and launch settings differ.
On macOS each run used a fresh state directory and set the JVM's active processor count to two.
On Linux each run used a fresh 4 GiB container without that JVM option. The result applies only to
this task. For an Android reference, use the comparison runner, or record the API level and repeat by
hand from fresh data twice, including the first failed step and observed text for each failure.

## Reproduce the Mac runs

Use the [pinned APK](../../corpus.json) and an unpacked Mac release in a disposable directory.
Set `APK` to the APK path and `APKSIM_ROOT` to the unpacked directory. From the source checkout
verify both hashes before running.

- APK SHA-256 `2642613868a8a80f0ce963a4863bc153e7281b97b3bbdf36ca92a99dded7134a`
- Journey SHA-256 `645a45cbcabc0bf3bff13118e41c2f578711ffe5e3242aed054afdd3525f2a1b`

```bash
task=scripts/journeys/opencalculator/multiply.json
: "${APK:?Set APK to the pinned APK}" "${APKSIM_ROOT:?Set APKSIM_ROOT to the unpacked release}"
shasum -a 256 "$APK" "$task"
out=$(mktemp -d) || exit 1
git show 65d7a178125c35f86f8cb6164b6058c4c1cd8b43:scripts/journey.py > "$out/journey.py" || exit 1
cp -n "$out/journey.py" "$APKSIM_ROOT/scripts/"
cmp "$out/journey.py" "$APKSIM_ROOT/scripts/journey.py" || exit 1
export APKSIM_NO_TRAIN=1 APKSIM_NO_PIN=1 APKSIM_NO_DEFAULTS=1 APKSIM_STANDBY=0 APKSIM_APK_AOT=0
for n in 1 2; do
  APKSIM_HOME="$out/state-$n" python3 "$APKSIM_ROOT/scripts/journey.py" "$task" \
    --start launch --apk "$APK" --timeout 5 --xml "$out/$n.xml" -- \
    --no-network --device phone --locale en-US --jvm -XX:ActiveProcessorCount=2
done
```

The launcher is selected relative to the runner. The release omits `journey.py`, so use the
[runner from the tested checkout](https://github.com/aglose/apksim/blob/65d7a178125c35f86f8cb6164b6058c4c1cd8b43/scripts/journey.py).
For a negative control, change only step 4's expectation to `43` in a temporary copy of the task.
On macOS steps 1–3 passed, step 4 reported `42` on screen and step 5 was skipped. The pinned
journey remained unchanged.
