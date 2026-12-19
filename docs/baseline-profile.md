# Baseline Profiles without an emulator

`--record-profile FILE` records which methods and classes of an app run, and writes them as a [Baseline
Profile](https://developer.android.com/topic/performance/baselineprofiles/overview) in ART's human-readable form, the
`baseline-prof.txt` the Android Gradle plugin compiles into a release. It takes the place of an emulator or a phone
running Macrobenchmark's `BaselineProfileRule`.

```bash
./apksim --headless --fresh --control 7400 --build FINGERPRINT=google/shiba/shiba:16/BP2A.250605.031/1:user/release-keys \
  --record-profile baseline-prof.txt --record-startup-profile startup-prof.txt app-nonMinifiedRelease.apk &
python3 scripts/drive.py 7400 'settle 20000' 'tap-text Trips' 'wait 1500' 'swipe 411 1300 411 500 60' 'wait 1500' quit
python3 scripts/baseline-profile.py check app-nonMinifiedRelease.apk baseline-prof.txt startup-prof.txt
cp baseline-prof.txt startup-prof.txt app/src/release/generated/baselineProfiles/      # where androidx's plugin puts them
```

- **Record a release build that R8 has not touched.** A profile names methods, and the Android Gradle plugin puts the
  names through R8's mapping when it builds the minified release. androidx's `androidx.baselineprofile` plugin makes
  such a build for this (`nonMinifiedRelease`); a build type of your own with `isMinifyEnabled = false` does as well.
  A debug build has other code (Compose's live literals, the debug source set), and a minified one gives rules with
  R8's names.
- The journey is whatever you drive: taps by hand in the window, `drive.py` over the [control port](#commands), `adb
  shell input`, a recorded journey (`journey.py JOURNEY.json --apk APP.apk -- --record-profile FILE`). Cover the start
  and the screens people open first.
- The files are written when the instance ends, however it ends (quit, the window closed, `System.exit`, a crash), and
  on `profile save`. A new launch starts them again; an app that restarts its own process goes on with them. A file that
  cannot be written stops the launch with exit 2; one that fails at the end turns an exit status of 0 into 1.
- Several journeys: record each to a file of its own, then `baseline-profile.py merge baseline-prof.txt one.txt
  two.txt`.
- `--build FINGERPRINT=...` with any real device's value: Compose's lazy lists prefetch nothing while
  `Build.FINGERPRINT` is `robolectric`, as it is here by default, and the profile then lacks the prefetching code.
- Give the app its network, sign-in and permissions (`--permissions all`) as on the emulator, or the profile holds its
  error paths.

## What the rules say

| | Meaning here |
|---|---|
| `S` | The method ran in the app's start: from the launch to the first `Activity.reportFullyDrawn` (androidx's `ReportDrawnWhen` and `FullyDrawnReporter` call it), or to the first frame if the app has not called it by the end of the recording, or called it earlier |
| `P` | It ran after the start |
| `H` | It ran in the start, or at least 1000 times in the recording (`--profile-hot N`) |
| a class | The start loaded it |

Only the app's own DEX files are named, libraries included; the framework's methods do not belong in an app's profile,
and abstract and native methods have no code to compile. The names are the DEX file's: apksim counts by the method's
index in it, so what its translator adds or splits never shows. `--record-startup-profile FILE` writes the rules of
the start alone (every method with `S`, and the classes), which R8 uses to lay out the DEX files.

How this differs from the profile a device writes:

- **`H`.** ART has no count of calls. Its JIT samples interpreted methods, calls and loop turns both, and its profile
  saver calls a method hot once the JIT has warmed to it. apksim counts every call exactly (two threads at once may
  lose one) and no loops, so a method called once that loops for long is not `H` here unless the start ran it. `H`
  matters most of the three: installing an app with its profile compiles the `H` methods, while `S` and `P` alone only
  order the code. In the emulator's profile measured below every method of the start was hot too, hence the first half
  of the rule. For the rest 1000 came nearest to its number: 613 methods hot that the start did not run where the
  emulator had 582. They are not the same methods (168 are in both), and a lower number compiles more.
- **`S`.** On a device the profile saver decides by its own timing when the start is over; here it is the frame or the
  call above, so a slow machine does not change it. `profile startup` ends it where you say, whatever the
  app reports later: after a sign-in, for example.
- **`P`.** The emulator's profile has `P` on every method, those only the start ran included. Here such a method is
  `HS`.
- **Iterations.** `BaselineProfileRule` repeats the journey until the profile is stable, with the app's data kept
  between. A recording is one run.
- **What apksim does not have** is not in the profile: Google Play services, downloadable fonts (so EmojiCompat's
  processing), and code that stands in for a view's GL surface (WebRTC's `EglRenderer`).

## Commands

`profile` (over `--control`, or `adb shell apksim profile`) answers what is recorded so far. `profile save` writes the
files now. `profile startup` ends the app's start at this moment, in place of the app's own end; give it again to
move it. `profile counts FILE` writes every method that ran with how often it did, in the start and in all: what to look
at before choosing `--profile-hot`.

`scripts/baseline-profile.py check APK PROFILE...` looks every rule up in the APK's DEX files, with a reader of its
own. `compare A B [--apk APK]` says how much of one profile another has, by flag and package.

## Measured against an emulator's profile

A large Compose app (a 152 MB release build with R8 off, 54,132 rules made by `BaselineProfileRule` on an API 34
emulator in CI) at the commit that profile was made from, driven through the same journey: sign in against a fake
server, live WebRTC video, the home list scrolled, a second section opened and scrolled.

| The emulator's rules | apksim has |
|---|---:|
| Classes (8,169) | 7,880 (96.5%) |
| Methods (45,963) | 44,161 (96.1%) |
| of them hot and in the start (21,926) | 21,429 (97.7%) |
| hot after the start (582) | 574 (98.6%; 514-576 over the five, 88-99%) |
| others (23,455) | 22,158 (94.5%) |

The table is the best of five recordings. None of the emulator's rules named a method the APK did not have, and none of
apksim's 47,075 methods and 8,664 classes did. Of the methods both have, the emulator calls 21,429 `S` and apksim
22,270; 21,368 are the same. Over the five the methods covered were 94.7-96.1%: some runs' video fell back to another
player for a moment, whose ~400 methods then appear. Without `--build FINGERPRINT` about 80 methods of list prefetching are missing.

What was missing (1,802 methods): the app's own code and its string lookups (422; what those screens show depends on
the hour, the weather and the server's data, though not every one was traced), WorkManager running a job (379;
apksim's `jobs` listed none, and why the emulator had one was not traced), Play services (229), media playback paths
(172), EmojiCompat and its downloadable font (134), WebRTC's GL renderer (100), and 366 in small groups. apksim had
2,914 methods the emulator's lacks, half of them in the start: DataStore's protobuf code and Firebase's start-up among
them.

Accepted by the tools: the SDK's `profgen bin` compiles another of the five, and `profgen dumpProfile` reads back the
same 55,667 rules. The Android Gradle plugin, given the test app's recording in `src/minified/baselineProfiles/`, put it
through R8 (11,979 methods under their new names) and packaged `assets/dexopt/baseline.prof`; R8 took
`startup-prof.txt` too.
Not checked: installing such a build on a phone and timing it, and a profile recorded in the Linux image against one
from a Mac.

## Cost

Off, nothing is counted: the translator writes the same bytes (all 34,839 classes of the test app hash the same with
and without this feature's code). On, each method starts with one increment of an array, the launch is always a cold
one, and classes load only as the app asks for them. First frame, cold, six interleaved pairs on a busy Mac: the test
app 681-790 ms plain and 796-883 ms recording, the large app 829-1050 and 999-1174 ms. The app's classes have no added
members, so its own reflection sees what it always does. `--record-profile` does not work with `--instrument`.

`scripts/baseline-profile-check.py APP.apk` checks all of this on the test app (CI: `ci-smoke.sh`, in the image).
