# App corpus and journeys

Of the first 171 issues, 77 were found by a real app and 2 by the project's own tests. The translator crashed three
times on one shape (a super call to a default method: issues 275, 299, 522), each time found by an app at run time as an
`IncompatibleClassChangeError` or `NoSuchMethodError`; missing native symbols were found the same way. The corpus finds
such things without running anything: 50 open-source APKs (`scripts/corpus.json`: name, URL, SHA-256, no APK is
committed) are fetched, translated and checked statically. The launch run starts each one. Reviewed journeys check specific tasks in separate fresh installs.

```
scripts/corpus.py [--list FILE] [--cache DIR] [--only NAME[,NAME]] [--json OUT] [--imports-only]
                  [--fail-on-new BASELINE] [--update-baseline BASELINE] [--report REPORT.json] [--selftest]
```

What each app is known to show is committed, and CI's nightly and weekly jobs fail for anything beyond it ("The
baseline" below).

Needs `scripts/build.sh` (work/apksim.jar, work/runtime/lib) first. Downloads (curl, a generic user agent) go to
`work/corpus/NAME/SHA256.apk` (https only, 300 MB at most per file; each app's `urls` are tried in order, F-Droid's `/repo/`
then `/archive/`, where a superseded build moves, and a mirror when listed), are checked against the list and are only ever read as ZIP and DEX files, never
installed or launched. The 50 pinned downloads total about 1.1 GB. Downloads retry transient
HTTP failures twice. The launch job reuses hash-verified builds from the previous list and saves the cache
after a complete launch collection.

## What it checks

1. **Translate failures**: `scripts/link-check.java` translates every class with the same `ClassTranslator` calls as
   `translate-all.java` (app-wide hierarchy across the DEX files, first file winning, and the framework's and JDK's
   interfaces as the live translator knows them); a class it throws on is listed.
2. **Link errors**: every invoke instruction of the translated output is resolved as HotSpot resolves it when it first
   runs (JVMS 5.4.3.3 and 5.4.3.4, and invokespecial's rules: a direct superinterface only, an `ACC_SUPER` selection
   from the direct superclass up), against apksim.jar (what translated code calls into), the android-all jar, every
   other jar of the runtime's class path (`work/runtime/lib`) and the JDK, then the app's own classes: the order of
   apksim's one class path, where an APK class a runtime jar also has is never loaded. Until the check used the whole
   class path it missed a Media3 player's `NoSuchMethodError` on its own Guava's `Joiner` (the runtime's Guava
   answered; it is relocated now: docs/internals/translator-and-caches.md "The runtime's libraries"); resolving
   Robolectric's instrumentation interface also completes lookups that ended unresolved before, so framework calls
   newer than the jar's API level now show as `no-such-method`. Kinds: `icce-owner-kind` (Methodref naming an interface or the reverse),
   `icce-indirect-super` (invokespecial of an interface that is not a direct superinterface: issues 275, 299, 522),
   `icce-static`, `no-such-method`, `abstract-special`, `special-not-super`, `illegal-access` (private, package,
   protected). A class or hierarchy the platform lacks is counted as unresolved, never an error (Play services and the
   like). An APK class that the platform has too (D8 and R8 put stubs of newer framework classes in an app) is skipped:
   the platform's loader answers first. Those a runtime jar other than the framework's answers for are counted per jar
   as `hidden by runtime` (the table's last column, `hiddenByRuntime` in the JSON, and a finding for `--fail-on-new`):
   the app's own copy of that library never runs. Not checked: fields, class accessibility, invokedynamic, signature-polymorphic
   calls.
3. **Missing native imports**: for the arm64 libraries, symbols no library of the APK defines (`so-imports.py`'s reader;
   weak ones are left out, as the loader leaves them null), no table of the shim answers (whatever `bionic_lookup` asks,
   read by following it: `native/bionic_common.c`, `bionic_signals.c`, `bionic_libc.c`, `bionic_fts.c`, `bionic_wchar.c`, `jnigraphics.c`, `assets.c`, `alooper.c` and `sharedmem.c` on both,
   with `bionic.c`, `bionic_sys.c`, `bionic_net.c` and `bionic_events.c` on the Mac and `native/linux/bionic_linux.c` on
   Linux) and the loader does not take it from the host (it takes only the
   `host-same` rows of `scripts/native-census.tsv`, whatever else the host exports: internals/native.md "The native census").
   The loader binds such an import to a stub that logs when it is called
   and fails as that function does (`bionic_common.c` `missing_stub`), so a symbol here matters at run time only if the app reaches it.
   The answer is the same on any machine but differs per target OS, so the baseline keeps one per OS: the nightly
   `corpus` job runs against the APKs' arm64 libraries with Linux's, and `mac-imports` runs this check alone with the Mac's
   (`--imports-only`, which reads the APKs, the census and `native/*.c` and needs no build; `--os darwin|linux` picks the
   target). A library whose symbol count cannot be read (neither DT_HASH nor DT_GNU_HASH) or
   that does not parse is an `unreadable libs` finding (the table's last column), not a clean one.

Output: one table (APK, classes, translate failures, link errors, missing imports, unreadable libs, hidden by runtime), the first findings and
the missing imports by how many apps want them (what to add to the shim next; GL and EGL as one line); `--json` writes
everything (per app: counts, every finding with class, method and instruction, unresolved owners, per library missing
symbols; a finding list is capped at 200,000 per app and `linkErrorsTruncated` says when it was). Exit 0 whatever was found, 1 on a tool error (no build, a download or hash failure, the Java tool failing),
3 when `--fail-on-new` finds something the baseline (or a previous `--json` file of the same OS) lacks.

## Time static compatibility reports

Measure `apksim compat` on the same pinned APKs without installing them. This needs only
Python 3 and a source checkout. The default is to use the local corpus cache. Add `--fetch` to
download missing APKs. Use `--only markor,opencalculator` for a smaller run.

```bash
python3 scripts/compat-bench.py --runs 3 --json work/compat-times.json
```

For a before-and-after comparison, add `--baseline /path/to/old/checkout/scripts/compat.py`.
Use a trusted checkout with the same host setup. The script runs the old and new scanners in
alternating order, each in its own Python process. The new scanner also runs twice per round
with a fresh report cache. `cold` disables the report cache, `fill` creates the entry and `hit`
reads it back. No run flushes the operating system's file cache.

The JSON records APK hashes, per-phase timings and wall time including Python startup.
The script checks every complete report and the exit code for `--check`. Missing inputs,
changed findings or an unexpected cache status leave an error on that APK, suppress the
summary and exit 1. Only use a report with `complete` true and no errors.

### Results on macOS arm64, 2026-12-31

In three rounds on all 50 APKs, every report matched the
[earlier scanner](https://github.com/aglose/apksim/tree/62acb6a783b513c4c82706f0695c781981035e8e)
including its verdict, fallbacks, library rows and framework defaults. This is a source
checkout with Python 3.11.6 on a shared machine. Each number is the median of the 50
per-app medians, in milliseconds.

| Scan | Wall time | Manifest | DEX | Native libraries |
| --- | ---: | ---: | ---: | ---: |
| Earlier scanner | 363.3 | — | — | — |
| Cold | 218.8 | 0.43 | 18.01 | 150.91 |
| Fill | 221.9 | 0.43 | 17.29 | 147.62 |
| Hit | 52.7 | 0 | 0 | 0 |

Cold scans were faster on 42 of 50 apps. A hit was faster than a cold scan on 48 of 50.
Native checks dominated in this checkout. They now derive loader symbols only for the
selected ABI. Releases already ship the precomputed tables, so expect different times there.
The scanner also reads each manifest once and shares DEX type names across checks. A cache
hit still pays for process startup, checking the APK hash and looking up the host configuration.
Phase medians exclude those costs and need not add up to the wall time.

## The baseline

`scripts/corpus-baseline.json` has each app's known findings (code findings, the same on every OS, and missing imports
per OS), `scripts/corpus-run-baseline.json` each app's known state in the launch run (`fail` < `frame+exit` < `ok`) with
the line it failed with. `.github/workflows/corpus.yml` compares with them: the nightly `corpus` and `mac-imports` jobs
go red for a finding that is not there (`NEW`), the weekly `launch` job for an app below its state there twice in a row
(`DROPPED`; it is launched again first) or not there by its APK's hash (`NOT IN THE BASELINE`). What is known stays green, what is gone is printed (`FIXED`, `UP`) and stays
green too. The report is uploaded whatever happened, and a red job says which it was: its last step ("New findings",
"Apps that dropped") for a finding, an earlier one for a tool error (a build, a download, a hash).

A red job is a regression to fix, or a finding to accept. To accept one, or to tighten the baseline after a fix, take
the run's reports and commit what changes, saying why:

```
gh run download RUN_ID    # corpus-report, corpus-mac-imports, corpus-run-report
scripts/corpus.py --report corpus-report/corpus.json --update-baseline scripts/corpus-baseline.json
scripts/corpus.py --report corpus-mac-imports/imports.json --update-baseline scripts/corpus-baseline.json
scripts/corpus-run.py --report corpus-run-report/corpus-run.json --update-baseline scripts/corpus-run-baseline.json
```

`scripts/corpus.py --imports-only --os darwin --update-baseline scripts/corpus-baseline.json` does the second directly. An
update rewrites only the apps and checks that ran. The two `--selftest`s (CI's quick checks) fail when an APK of
`corpus.json` is missing from their baseline or was replaced since (`--stale-ok`, in the workflow whose report updates it, only says so). Baselines as of 2026-12-19: Linux from that day's
nightly and the first launch run, the imports of both from the census.

## Proof the link check catches the 522 shape

`corpus.py --selftest` (also run by ci.yml's `build` job, a few seconds, no download) runs it on
`testapks/translator-fixture` as built (0 link errors in `fixture.dex`, `fixture-d8-debug.dex`, `multidex`), then with
the translator's hierarchy knowledge taken away (`-Dlinkcheck.hierarchy=none`: no super-call retargeting, the
translator before #275 and #299; `single`: each class sees only its own DEX file, before #522), where it must report
at least one `icce-indirect-super` (any other error would not do): 2 in each of the first two
fixtures (`SuperCall$Impl`, `SuperCall2$Impl`) and 1 in `multidex` (`MultiImpl$Impl`, the 522 shape).

The same check also links `elided-init.dex`. Its calls name constructors removed from the class but still
resolvable on Android. `scripts/check-translator.sh` runs them and checks the fields the parent initialized.

## Adding an app

The launch baseline cannot be made on a Mac (its section is the image's, `linux-arm64`): a new app goes in with the
offline baselines from the `corpus` and `mac-imports` jobs and the launch one from a `launch` run on the branch, and
the `--selftest` fails until each has it. Look for additional coverage such as an app that loads DEX at run time
(`DexClassLoader`, the `vm` kind's likeliest source), Cordova or Capacitor (needs a WebView), libGDX, Qt or Unity.
Choose one with a stack the list lacks (the launch run then says whether it draws), a URL that stays valid for that exact build (F-Droid moves a superseded build from `/repo/` to `/archive/`: list both
in `urls`, `/repo/` first; one APK per ABI where the app splits, take the arm64 one) and a licence that allows reading it. Download it once, `shasum -a 256`, add the
entry, dispatch the workflow on the branch (`gh workflow run corpus.yml --ref BRANCH`; it goes red for the new app) and
take its findings into the baseline (above). The cache is keyed by hash.

## The launch run

The [public dashboard](https://apksim.dev/compatibility/) uses scheduled main results and complete main runs after catalog changes.
See [the dashboard guide](compatibility-plan.md) for import rules, history and local checks.

```
scripts/corpus-run.py [--only NAME[,NAME]] [--seconds 15] [--apksim "CMD"] [--json OUT] [--markdown OUT]
                      [--fail-on-drop BASELINE] [--update-baseline BASELINE] [--report REPORT.json [--host HOST]] [--selftest]
```

Each APK is fetched as above and launched cold (`APKSIM_STANDBY=0`, `--headless --no-network`) for 15 s, its output
read as it comes. The result is `ok` (a first frame, and the process still running at 15 s; its time is recorded),
`frame+exit` (a first frame, then the process ended inside the window), `fail` (no first frame) or `skipped` (not
fetched). A failure records one line: the launcher's `exit N: ...` line, the exception under a `FATAL EXCEPTION`, or the
first output line naming an error, and a process that died of a signal (no `exit` line of the launcher's own) says which.
By default it runs this checkout's `./apksim` on the Mac; `--apksim "docker run --rm --init -v {dir}:/work IMAGE"` runs
the image (each APK is linked into a folder of its own, mounted at `{dir}`, and launched as `/work/app.apk`), which is
what CI does. A first frame says the app drew once, not that it works: the point is the failure's first line, which kind it is
("Failure kinds" below), and which apps went from `fail` to `ok` between two weeks. Each row also lists the framework natives nobody answers that the app
called (`gaps` in the JSON, a list under the table in the markdown: internals/robolectric-overrides.md), from the
`[apksim] gaps:` line of its exit or, for an app stopped at the end of its 15 s, of its shutdown
(`-Dapksim.gapsAtExit=true`, which also prints more than the usual eight and leaves the launch as it is: on a Mac,
where the work folder stays, a second run still gets each app's own startup cache, which the Docker job never has). Exit 0, 1 when the tool itself failed or an APK could not be fetched, 3 when
`--fail-on-drop` found an app below its baseline twice, or one the host's section of the baseline lacks (the weekly
job's is `linux-arm64`, the only one committed; a Mac needs an `--update-baseline` run of its own first).
`--selftest` (no download, no launch) checks how the script reads a launch's output.

`.github/workflows/corpus.yml`'s `launch` job runs it weekly (Sunday), on catalog changes to main and by hand, in the linux/arm64 image on an arm64
runner (the apps ship arm64-v8a libraries: an x86_64 image would load none of them), writes the table
to the job summary, keeps the JSON as `corpus-run-report` and fails when an app dropped below its state in the baseline. Not a required check; a hand dispatch runs the nightly jobs too (its `only` input narrows all). Times from a shared
runner are for comparing one week with the next, not with a Mac's.

### App journeys

After the launch check, CI runs [reviewed tasks](https://github.com/aglose/apksim/tree/main/apksim/scripts/journeys)
on pinned APKs. The results are advisory. A journey starts independently even if the launch check failed.
Each attempt gets a fresh headless Linux arm64 container, no network or autofill, a phone in `en-US`,
and read-only mounts for its verified APK and JSON. No app data survives between attempts.

[OpenCalc on macOS and Linux](../apksim/scripts/journeys/opencalculator/README.md) shows two attempts
per host with matching APK and journey hashes, plus a deliberately failing assertion on the Mac.

To contribute, copy [the calculator example](../apksim/scripts/journeys/opencalculator/multiply.json) to
`scripts/journeys/APP/TASK.json`. Use the exact corpus name, a lowercase task slug and a short title.
Use only synthetic data. Number steps from 1, up to 16. Tap a single exact `text`, `desc` or `id`,
`type` text, go `back` or use `home-resume` to check that the top activity stops, returns and draws a new
frame. The final step needs an `expect` list. Each list holds one to four checks, all of which must pass.

- A string matches exact visible text. Choose a result that would be missing if the action failed.
  Avoid a label already on screen. For a round trip, check the destination before going back.
- `{"desc": "File"}` matches an exact visible accessibility description. Preserve line breaks in tab
  labels as `\n`, as in [LocalSend](../apksim/scripts/journeys/localsend/send.json).
- For a game without accessible controls, check its specific render view after `home-resume`, as in
  [Mindustry](../apksim/scripts/journeys/mindustry/resume.json). `{"view": "fully.qualified.Class"}` matches an
  exact view class with visible bounds in a reachable window. This checks the view hierarchy only.
  A frame can still be blank and gameplay remains untested.

Avoid localized dates, coordinates, arbitrary commands, credentials and recording bundles. If apksim
cannot reach a screen, verify the targets on the pinned APK on Android and describe the starting state
and any permission prompts in the PR. Keep the failing step so a future fix is measurable.

```bash
python3 scripts/corpus_journeys.py --check
# Use an arm64 image built from this checkout, as in the launch job.
python3 scripts/corpus_journeys.py --image apksim:corpus --only opencalculator
```

The second command fetches and verifies the APK. It exits nonzero unless both attempts pass.
To debug one attempt, run `scripts/journey.py` in the image with the APK and task mounted, using
`--start launch --apk /work/app.apk --timeout 5 --xml /tmp/task.xml -- --no-network --device phone --locale en-US`
after the JSON path. Inspect JUnit and the adjacent app log privately. Change the expected text locally
to an impossible value, confirm the right step fails, then restore and rerun. Give both outcomes and
any Android comparison in the PR. A device comparison is optional and must be identified separately.

Each attempt has a 100-second wall limit, 4 GiB of memory and a limit of 512 processes and threads. The first failed step ends that attempt and later steps are
skipped. Missing or inconsistent JUnit, including startup failures, yields **Blocked**. Different outcomes
or different failed steps yield **Mixed**. CI uses `--report out/corpus-run.json` to attach both outcomes
atomically after each task. Journey failures leave the launch comparison unchanged. If collection
stops early, completed pairs remain in the report and unfinished tasks provide no evidence. See [the dashboard guide](compatibility-plan.md) for publication rules.

### Time the same interactions on both engines

From a built macOS or Linux checkout, select public APKs you trust. The command downloads and verifies the pinned builds
using the usual corpus cache and runs every reviewed journey for those apps locally. Build the experimental
interpreter with `scripts/build-art.sh` first, or pass `--engine apksim` to run only the default engine.
Use `--engine art` for just the interpreter.

```bash
python3 scripts/interaction-bench.py --only opencalculator,markor --engine both --runs 3 --json work/interactions.json
```

Each attempt uses a fresh state directory, a new process, a headless phone in en-US and no network, saved
defaults or autofill. The engine order reverses each round. The app has a 100-second limit and the whole attempt,
including launch, has 120 seconds. Each target or check gets five seconds by default (`--timeout`).
A separate negative control adds an impossible text check to the final step in a temporary copy,
replacing the fourth check if all four slots are taken.
Only that specific failure counts as detection. A missing target, a crash or a false pass invalidates the timing.

The JSON report records APK and journey hashes, host, available launcher, driver and JAR hashes, outcomes
and the first failed step. `step_ms` includes target lookup, action, settling and assertions. Skipped steps
after a failure have zero duration. `wall_ms` includes startup and shutdown. A driver timeout gives
`driver_exit` 124. The runner sums each regular run’s step times and reports their median in `median_ms`.
It stays null unless every run passed and the control was detected.
Check `complete` before comparing reports saved during a run. Exit 1 means at least one result was unverified.
The report omits app logs and screen text.

This measures the time a script spends completing a particular task. It includes waiting for the UI to settle.
For a separate Android reference see the [OpenCalc comparison](device-parity.md).

### Failure kinds

Every `fail` and `frame+exit` row has a `kind`, the answer to whose problem it is, read from its failure line (and, for
a crash, the `Caused by:` lines of its trace under `FATAL EXCEPTION` (not other traces of the log), the root cause first: a wrapper such as `Unable to start activity`
names the framework whatever failed under it). The first rule that fits decides:

| kind | what it is | lines that give it |
|---|---|---|
| `native` | the process was ended by a signal or an abort, or native code did not load or run | `killed by SIGSEGV/SIGBUS/SIGABRT/SIGSYS`, `native abort`, `exit 134/139` and the other signal codes (not 137, SIGKILL: an OOM kill), `UnsatisfiedLinkError`, `dlopen`/`dlsym`, an ELF's `imports have no implementation`, a library that is not found (`Could not find 'libflutter.so'`), EGL and GLES |
| `vm` | the translator, the JVM or its class loading: what ART would do differently | `VerifyError`, `ClassFormatError`, `LinkageError`, `IncompatibleClassChangeError` and a missing class, method or field that is not android's (`NoClassDefFoundError`, `ClassNotFoundException`, `NoSuchMethodError`, `NoSuchFieldException`), `IllegalAccessException`, `InaccessibleObjectException`, the translator's own errors |
| `framework` | an Android service, class, resource or Robolectric shadow behaves or is missing | an exception naming `android.*`, `com.android.*`, `libcore.*` or `org.robolectric.*` (a package that merely contains `android`, such as `com.google.android`, is not), including a missing class or method of those; `SecurityException`, `InflateException`, `Resources$NotFoundException`, `Unable to start activity`, a missing provider, WebView, `UnsupportedOperationException`, not implemented |
| `other` | a timeout (`no first frame in 15 s`), a line that says nothing (`exit 10: uncaught exception`), an exception with no such name | |

It is a reading of text, not a proof: a line naming nothing is `other`, and a wrapper with a misleading cause can land in the
wrong row, so read the failure line before counting on a kind. The table, the JSON (`kind` per app, and `kinds` for
the counts), the markdown (a `kind` column and a last line `failures by kind: vm N, framework N, native N, other N`)
and `corpus-run-baseline.json` (`kind` beside `detail`) carry it. A change of kind with the same state is printed as
`ANOTHER KIND` and stays green, like `UP`; `--update-baseline` takes it. The classifier's own proof is `--selftest`
(representative lines of each kind, the cause that decides, the counts, and that each committed failure has a kind: after a
rule changes, `--report REPORT.json --reclassify --update-baseline` takes the kinds again from the failure lines).

The count is the figure the plan for the gaps (`docs/gaps-plan.md`, pull request 772, not on main yet) waits for before asking again whether apksim should run ART: a steady share of
`vm` among the failures (a class that will not translate or verify, reflection or class loading that differs from a
device's), against the framework's and native code's. The first run's (2026-12-19, 6 failures of 16): `native` 6 (four
Flutter apps that do not find `libflutter.so` for the ABI the process reports, and two Go libraries failing in
`runtime/cgo`), `vm` 0, `framework` 0, `other` 0. The offline half's link errors (`corpus.py`) are the VM's by
construction and counted there, not here.

### Result in CI (apksim b7835ba1, linux/arm64 image, 2026-12-19, the first run: the baseline)

Ten `ok` (markor, wikipedia, homeassistant, florisboard, jitsi, gramophone, mpv, fossify-gallery, demodulate, luanti),
syncup `frame+exit` and five `fail`. The four Flutter apps stop in FlutterLoader (`Could not find 'libflutter.so'. Looked
for: [armeabi-v7a], but only found: [arm64-v8a]`), another failure than the Mac's; wireguard and syncup in Go's runtime
(`runtime/cgo: inittls: failed to dlopen main program`; both run since 2026-12-20, below).

### Result (apksim 194bdb33, macOS, 2026-12-13, `--seconds 15`)

| APK | stack | result | what happened |
|---|---|---|---|
| markor | plain Views | ok, first frame 3.4 s | |
| wikipedia | Views + Kotlin, R8 | ok, 3.1 s | |
| homeassistant | Kotlin + Compose, R8 | ok, 2.4 s | |
| florisboard | Compose, Rust library | ok, 3.6 s | |
| gramophone | Media3 | ok, 2.8 s | (crashed on the runtime's Guava before relocation, D1) |
| mpv | libmpv, FFmpeg | ok, 1.8 s | |
| fossify-gallery | Views, image codecs | ok, 2.2 s | |
| localsend | Flutter | fail | At the time of this run (before the native EGL diagnostic in issue 845), SIGSEGV in `libflutter.so`: Impeller calls `eglCreatePbufferSurface` with a NULL config, as `eglGetDisplay`/`eglInitialize` are stubs (C2; after `pipe2`, eventfd and epoll, C1, and libandroid's asset calls, which read `flutter_assets`, landed) |
| trudido | Flutter | fail | the same crash |
| tu-expense | Flutter | fail | the same crash |
| sossoldi | Flutter | fail | the same crash |
| jitsi | React Native, WebRTC | ok, 0.8 s | its home screen (room name, recent list), and its Settings tab when tapped (below) |
| demodulate | React Native | ok, 0.9 s | its consent dialog over the Favorites tab; the dialog dismisses, the Search tab lists stations from radio-browser.info and plays one (MP3 stream, track title shown); the Settings tab draws with its SVG icons (below) |
| syncup | React Native | frame+exit | first frame at 1.0 s, then killed by SIGSYS as its JavaScript loads `libgojni.so`, a Go library (runs since 2026-12-20, below) |
| wireguard | Go library | fail | killed about 1 s in, in `libwg-go.so` (first frame since 2026-12-20, below) |
| luanti | native C++ on GLES | fail | killed by SIGABRT (`native abort`); one run drew a first frame at 1.9 s before the abort, so it is not stable |

Ten of sixteen reach a first frame (times are one run each, with the machine not idle), no Flutter app yet. Since 2026-12-21 the four Flutter apps reach
their first screen on a Mac with ANGLE, and a tap changes it (looked at by hand, not a `corpus-run.py` result; native.md "Flutter"). In the Linux image
too since 2026-12-22 (`corpus-run.py`: four `ok`, first frames 1.5-2.5 s), where Luanti's menu now draws as well.

The React Native rows (2026-12-13, after the fixes below; each found by launching the app, then traced): all three
stopped in `Application.onCreate`, two in `SoLoader.init` on a null `ApplicationInfo.nativeLibraryDir`. Then, in
order: SoLoader names libraries with `System.mapLibraryName` (the JDK's `.dylib`); libfbjni, loaded first as
libreactnative's dependency, never had its `JNI_OnLoad` run when SoLoader loaded it again (`UnsatisfiedLinkError:
NativeRunnable.run()` on the JS thread); Hermes read its bundle through libandroid's asset calls (since added, #786);
tapping a dialog's button hit the view managers' `icce-indirect-super` below. native.md and translator-and-caches.md
say how each is handled. What stops each now:

- **demodulate, Settings tab** (fixed 2026-12-13): `IllegalAccessException` from React Native's prop setter
  (`ViewManagersPropertyCache`) calling `Method.invoke` on a public method of react-native-svg's `VirtualViewManager$c`,
  a class that is not public. ART checks only the member's access for a public member; the JDK checks the class's too.
  App code's reflective calls now follow ART's rule (translator-and-caches.md "Reflective access"). The tab draws;
  its "Audio effects" row starts `DISPLAY_AUDIO_EFFECT_CONTROL_PANEL`, which nothing answers (`no activity for
  Intent`, as on a phone without an equalizer app), so it does nothing; no crash found on the four tabs or playing a
  station.
- **syncup and wireguard, Go libraries** (fixed 2026-12-20): Go's runtime makes Linux system calls itself (`svc #0`, 40
  sites in each library) and keeps data at the thread pointer. Both are rewritten as the library loads now (native.md
  "Libraries that make their own system calls"). On a Mac wireguard reaches its tunnel list (first frame 1.1 s) and
  syncup its status screen with its daemon running (0.9 s); in the linux/arm64 image wireguard does too, and syncup stays up with an
  error on its screen (a system call of its own does not see /storage/emulated/0 there).
  `corpus-run-baseline.json` still has their old results until the weekly run's report is taken over.

## Findings (apksim at the time of writing, macOS, 2026-11-18; the six rows from trudido down, and the Flutter rows' missing imports after C1 and libandroid's asset calls: December 2026)

| APK | stack | classes | translate failures | link errors | missing imports |
|---|---|---|---|---|---|
| markor | plain Views, 2 DEX | 8,986 | 0 | 2 | no native libraries |
| wikipedia | Views + Kotlin, R8, 3 DEX | 13,092 | 0 | 0 | 52 in 3 libraries |
| homeassistant | Kotlin + Compose, R8, 9 DEX | 50,377 | 0 | 5 | 11 in 1 |
| florisboard | Compose, Rust library | 6,217 | 0 | 0 | 5 in 1 |
| localsend | Flutter | 3,022 | 0 | 0 | 39 in 2 |
| jitsi | React Native, WebRTC | 9,686 | 0 | 55 | 71 in 6 |
| gramophone | Media3 | 5,545 | 0 | 0 | 1 in 1 |
| wireguard | Go library | 2,099 | 0 | 0 | 3 in 2 (2 in 2 since `setresuid`, `setresgid`) |
| mpv | libmpv, FFmpeg | 1,293 | 0 | 0 | 74 in 4 |
| fossify-gallery | Views, image codecs | 7,237 | 0 | 0 | 13 in 2 |
| trudido | Flutter | 4,194 | 0 | 0 | 33 in 1 |
| tu-expense | Flutter | 2,002 | 0 | 0 | 47 in 5 |
| sossoldi | Flutter | 4,435 | 0 | 0 | 33 in 1 |
| demodulate | React Native | 7,375 | 0 | 43 | 16 in 5 |
| syncup | React Native | 27,429 | 0 | 5 | 42 in 13 |
| luanti | native C++ on GLES | 4,559 | 0 | 0 | 42 in 1 |

Link errors:

- **jitsi, 55 `icce-indirect-super`** (0 since 2026-12-13: the translator now gives such a class the interface as a direct
  superinterface, translator-and-caches.md "Super calls to an interface's default"; what follows is the finding as it was): the shape of issue 522 again, in a variant the translator leaves on purpose.
  `RNCWebViewManager.removeAllViews` (and 51 more React Native view managers: `com.facebook.react.*`,
  `com.horcrux.svg.*`, `com.swmansion.*`, `com.th3rdwave.*`) do an `invokespecial` on `com.facebook.react.uimanager.M`
  (R8's name for `IViewGroupManager`), which they reach only through the superclass `ViewGroupManager implements M`;
  `ViewGroupManager` itself declares `removeAllViews`. `MethodTranslator.superclassReaching` returns null when a class on
  the way declares the method ("would run its own override, not expressible"), so the call keeps its interface owner and
  HotSpot refuses it. ART's invoke-super naming an interface runs that interface's default (`FindVirtualMethodForInterfaceSuper`
  on it), not the superclass's override (this note once read it the other way; the overrides are Kotlin's bridges to the
  same default, so here both would do the same). It is reached: demodulate crashed with it when a dialog closed. Also `AwakeTimeSinceBootClock.now()` (`i2.b.now()` through
  its direct interface `i2.c`, which redeclares it) and `ReactInstanceManagerHolder$1.getModule` (`f3.D`, through
  `ReactPackageAdapter`). Whether each is reached at run time was not checked (it would need the app launched).
- **markor 2, homeassistant 4 `no-such-method`**: `androidx.window` calls `WindowExtensions.getActivityEmbeddingComponent`,
  `getWindowAreaComponent`, `WindowLayoutComponent.getSupportedWindowFeatures` and `getCurrentWindowLayoutInfo`. apksim.jar's
  stand-in for the device's window extensions is at vendor API level 2 (layout component only), and these methods belong to
  later levels; the library checks the level before calling (`Safe...ComponentProvider`, `isEmbeddingAvailable`), so this
  is a known gap rather than a crash. It does mean an app that gates on the level reads a lower one than a current phone.
- **homeassistant 1 `abstract-special`**: `CronetEngineBase.newBidirectionalStreamBuilder` calls the superclass's abstract
  method of the same signature (AbstractMethodError if reached; the bundled Cronet's own code, probably a path nothing takes).

- **demodulate 43 `icce-indirect-super`** (0 since, as jitsi's), **syncup 5 `no-such-method`**: demodulate is the jitsi
  shape again (`AwakeTimeSinceBootClock.now`, `RootViewManager.removeAllViews`: React Native view managers); syncup's are
  markor's `androidx.window` calls and one in its bundled Brotli decoder.

Since the check resolves against the runtime's whole class path (2026-12-12; the table above is from before):
wikipedia 10, homeassistant 24 and gramophone 2 link errors, the new ones all framework methods newer than API 36
(`MediaStore.trashFile`, `SSLSockets.setEchConfigList`, accessibility and input-method additions) that the apps call
behind SDK checks, and a `hidden by runtime` column: with the runtime's Guava relocated, only `javax.inject` (six
types identical in every copy) still answers for app classes, in homeassistant (6) and jitsi (1). Against the jars
before relocation the same run found Guava hiding app classes in six of the ten apps (homeassistant 1,888, gramophone
116, wikipedia 88, jitsi 9, fossify-gallery 8, markor 1) and 379 Guava link errors in gramophone alone, its crash
among them.

Missing imports, by group (each library listed in the JSON):

- Bionic names with no macOS equivalent: `lseek64`, `ftruncate64`, `pread64`, `pwrite64`, `__assert2`,
  `__gnu_strerror_r`, `__write_chk`, `__fwrite_chk` (shimmed since, React Native's glog calls it), `__strncpy_chk2`, `__sched_cpucount`, `sched_getaffinity`,
  `sched_setaffinity`, `eventfd_read`, `eventfd_write`, `setresuid`, `setresgid`, `malloc_usable_size`, `memalign`,
  `android_dlopen_ext`, `__system_property_find`/`_read` (Mac shim only). These are plain shim gaps; most of them (`lseek64`
  in 9 libraries) are cheap to add to `native/bionic.c`.
- The NDK's platform libraries (`ANativeWindow_*`, the assets and EGL since done on the Mac: native.md): `ANativeWindow_*`, `AAssetManager_*`/`AAsset_*`, `eglGetDisplay` and the rest of EGL,
  `AMediaCodec_*` (libavcodec's Android hardware path), OpenSL ES (`SL_IID_*`, libmpv), `ATrace_*`. Each is a feature
  (a window surface, the asset manager, native media), not a one-line shim.
- libjsctooling's `JS*` (55 JavaScriptCore symbols, jitsi's React Native engine option; Hermes is the default and needs
  only `lseek64`, `__write_chk`).

Run-time follow-ups the static check cannot do: whether any of the above is reached, and everything about an app's own
start-up (the Application, providers, resources).
