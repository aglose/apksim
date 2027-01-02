---
paths:
  - "apksim/runtime/**"
  - "apksim/testapks/**"
---

# Rules for `apksim/runtime/` and the test APKs

The reasons and measurements are in the "Rules" sections of docs/internals: host.md, launch.md, rendering.md,
translator-and-caches.md.

- **The clock:** Robolectric's looper clock has 1 ms resolution and drops fractions, so advance by whole ms. Only Host's
  loop moves the clock in a running instance. Vsync grid lines come from `lineAtOrBefore`/`lineAfter`: an inexact inverse
  once spun a core.
- **Code that runs for every app** (startup, shadows) references only JDK and framework types, not a class that
  references a library an APK may lack (org.webrtc, OkHttp): such APKs then fail to start with NoClassDefFoundError.
  `apksim/scripts/train.sh` trains on the test app, where that shows as a failed stage.
- **The class path is `apksim/work/runtime/lib`, not `apksim/work/lib`:** `apksim/scripts/build.sh` moves the runtime's own Guava (and its
  annotations) and Bouncy Castle under `apksim.relocated.`, so the copy an app brings is the one its code gets. Import
  Guava by that name, and put `apksim/work/runtime/lib/*.jar` on the class path of a script that runs apksim code.
- **Warm launches:** a system property read while a standby booted is ignored by the launch it becomes; only the `-D`
  switches listed in the launcher are honoured, read after the hand-off. A standby's JVM also fixed its directory at
  start: resolve paths from commands with `Storage.absolute`, not `Path.toAbsolutePath`.
- **A beamed instance** may start only `env`, `java`, `jspawnhelper`, `/bin/cp` and `apksim-jsengine`, and no other Mac app (docs/beam.md
  "The beam sandbox"). Anything else an instance runs fails there, and CI does not run Beam: `apksim/scripts/beam-check.py`.
- **Threads:** name every thread apksim starts `apksim-...` (`Crashes` takes any other for the app's). One that a person's
  eyes wait for (it draws or presents frames) calls `ThreadQos.ui()` as it starts.
- **Free native-backed objects eagerly** (Bitmap pixels, renderers, Metal textures): HotSpot does not count native memory
  towards collecting, as ART does. A RenderNode whose last parent goes away loses its display list.
- Keep the young generation small (`-Xmn24m` for apps, `-Xmn64m` for test runs): 256 MB gave 12-50 ms pauses mid-scroll.
- Measure 120 fps on interactions or the test app's Shader tab: some apps step their shader clocks at 30 Hz on purpose.
- **An observer does not change what it observes** (bundles, movies, the flight recorder, coverage, the network tap):
  `apksim/scripts/observer-gate.py` in CI compares a suite with and without them.
- **Translator changes** leave `apksim/scripts/translate-all.java`'s output identical unless they mean to change the bytecode. A
  newly miscompiled shape goes into `apksim/testapks/translator-fixture` first, failing before the fix
  (`apksim/scripts/check-translator.sh`), and through `apksim/scripts/corpus.py`, whose nightly job fails for a finding
  `apksim/scripts/corpus-baseline.json` lacks.
- `apksim/runtime/src/main/java/org/robolectric/` holds apksim's copies of Robolectric classes, ahead of Robolectric's on the
  class path: re-apply the changes at every upgrade (robolectric-overrides.md). A changed shadow needs
  `apksim/scripts/stub-census.sh --update`, and a new subsystem stand-in a row in `apksim/scripts/subsystem-audit.py`'s table.
- `apksim/runtime/stubs/` are compile-only org.webrtc signatures: give a stub field no initializer, because javac inlines it.
- The build targets Java 22 (`--release 22`: `gl/` uses the foreign function API). `apksim/scripts/build.sh` renames the new jar into
  place, so running instances keep their classes.
