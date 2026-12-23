# Performance plan: memory, launch time, run time (2026-11-09)

What to change next to make an instance smaller, faster to start and cheaper to run, ordered by measured payoff per
effort. Everything under "Baseline" was measured for this plan; expected gains are estimates until each step's A/B
says otherwise (AGENTS.md: interleave runs, the machine is noisy). Nothing here is built yet.

## Baseline

Test app (debug build), M4 Pro (12 cores), `--headless`, JDK 24.0.1, main at `e382d13`, class cache warm.

**Cold launch** (`APKSIM_STANDBY=0`, `-Dapksim.timing=verbose`): first frame at 1.69-1.85 s over the session, runs
made back to back within ~30 ms of each other. One of them:

| Stage | Ends at | Takes | What is in it |
|---|---|---|---|
| JVM start (AOT cache) | 96 ms | 96 | |
| APK cache entry, manifest, DEX index | 213 | 117 | manifest 53 |
| Runner and injector | 283 | 70 | |
| Sandbox and test environment made | 565 | 280 | `BouncyCastleProvider.<init>` ~180 |
| Native runtime loaded | 870 | 305 | dlopen and JNI registration ~160, system font map ~115 |
| Application state | 1,235 | 365 | package, resources (a 17 MB table inflated), Application |
| Install state (providers, permissions) | 1,310 | 75 | |
| Host, renderer, controls | 1,412 | 100 | |
| Activity resumed | 1,625 | 215 | app code, interpreted |
| First frame | 1,830 | 205 | first Compose traversal, interpreted |

`-Dapksim.profile=true` (wall-clock samples of the main threads, 270 over the launch, so shares are rough): **24% under
`MethodHandleNatives.linkCallSite`**, i.e. linking Robolectric's `invokedynamic` call sites (of those 66 samples: 24
in `cleanStackTraces`, 34 spinning LambdaForm classes); 10% in `BouncyCastleProvider.<init>`; 7% in
`Typeface`'s system font map. GC: 8 young collections, 104 ms of pauses in all, the longest 20 ms.

**Warm launch** (from a standby, with the sampler on): hand-off 4 ms, framework ready 81, activity resumed 147, first
frame 323. 17% of the samples are still `linkCallSite` (call sites the warm-up never reached), 12% class loading
(`AppClasses.translate`, `loadClass`); the rest is the app's own start, interpreted.

**Test process** (`--instrument`, one class of 4 trivial tests): 1.55 s before the first test starts, 1.64 s wall and
2.25 CPU-seconds in all (3.9-4.9 CPU-seconds with C2, so stopping at C1 is right). A trivial test costs 5-6 ms and
its setup 12-16 ms, so the per-test floor is not a lever; the per-process start is. The suite's 157 tests: 24 s.

**Memory, one idle instance: 353-381 MB footprint** (`footprint PID`; 450-476 MB resident).

| Part | MB | Notes |
|---|---|---|
| Java heap, old generation | 84-91 | all live: a full GC frees nothing |
| Java heap, young generation | 64 | `-Xmn64m`, written once and dirty for good |
| AOT cache pages the process writes | 69 | class metadata it links and resolves |
| Metaspace and class space | 37 | 3,634 hidden classes (LambdaForms) hold 11.4 MB of it |
| JIT code cache | 28 | |
| malloc | 75-95 | 51 live: JVM 31, Bitmaps 7.8, a surface buffer 5.9, zlib streams 4 |

What the 94 MB of live heap is (class histogram and a heap dump):

| Holder | MB |
|---|---|
| The framework's `resources.arsc`, inflated into one `byte[]` (`Asset$_CompressedAsset.mBuf`) | 17.5 |
| Zip central directories of 37 open jars (`ZipFile$Source.cen`), mostly the framework jar's 76,761 entries | 9.9 |
| Method handles, LambdaForms, MemberNames, MethodTypes, 5,679 `MethodCallSite`s | ~10 |
| Strings (204,574) | 8.1 |
| `java.lang.reflect.Method` (50,780, kept by shadow lookups) | 4.5 |

**A standby: 364 MB**, for up to an hour after the last launch. One app open is therefore ~740 MB.

**Idle CPU: 2.4-4.8% of a core.** Host's loop turns every 2 ms (`IDLE_POLL_NANOS`) whether or not anything is due.

**Frames** (`fps`, per frame): a fling 1.9 ms looper, 0.4 record, 1.95 raster; the Shader tab 0.9 looper, 0.8 record,
1.8 raster at 120 fps. Nothing new was found here beyond AGENTS.md's "Open work".

## Done (2026-11-09)

- **Step 0, in part:** `stats` reports `footprintMb` (`Footprint`: proc_pid_rusage's physical footprint, VmRSS on
  Linux; matches `footprint PID`) and `cpuMs`; `bench.py --mem` prints the instance's footprint 5 s after its first
  frame and, warm, the standby's. Measured: cold 369 MB, warm instance 404 MB, standby 372 MB.
- **A1:** `Main` initializes `AndroidTestEnvironment` (its BouncyCastleProvider) on a thread of its own at the start of
  a cold launch (`-Dapksim.initAhead=false` turns it off). Six interleaved pairs: first frame 2,080 → 1,985 ms mean,
  the test environment set up ~100 ms sooner; less than the 180 ms the provider costs, as the two threads compete
  for class loading. A one-class test run: 1.63 → 1.50 s wall, the same CPU.
- **C3:** the screenshot bitmap is made for each shot and recycled after it. The suite (157 tests) passes.
- **D1:** when nothing is wanted (no frame, input in the last 100 ms, queued script, drag, `settle` or command), Host
  sleeps in Robolectric's `ShadowPausedLooper.poll` until the next main-queue message is due, at most 40 ms (under the
  50 ms stall limit, so the clock keeps the time slept). A post to the main queue from any thread ends it, as do
  control commands (`Control.submit`) and window input (`apksim-input-wait`, woken by `simwindow.m`'s queue);
  `-Dapksim.idleSleep=false` keeps the 2 ms poll. Measured side by side with nothing attached, 30 s windows: headless
  0.21-0.41 s of CPU against 0.45-0.60 s, windowed 0.81 against 1.24 s. A command reaches an idle loop in 1.3 ms;
  window resizes reach a frame no later; `timer-check.py` drift -131 ms in 60 s (the old loop: -223 ms);
  `overlay-input-check.py`, `settle`, `serve-check.py` (tap to frame 30 ms, Shader tab 120 fps) and the suite pass.
  Not near zero, as hoped: what is left is the JVM's own threads and Robolectric waking every background looper (the
  ConnectivityThread) at each clock step, ~25 a second now. The earlier 2.4-4.8% baseline included the JIT's
  warm-up; settled, the 2 ms poll was ~1.5-2%.

- **B1:** `org.robolectric.internal.bytecode.InvokeDynamicSupport` and `ShadowInvalidator` in apksim.jar, ahead of
  Robolectric's: each framework call site is bound straight to its shadow or original method, with no SwitchPoint guard,
  fallback or per-site `catchException`; an invalidation (a test with other shadows) resets that class's sites to a
  fallback that binds again at their next call, which is when Robolectric's guard would have. Stack traces are cleaned
  by Robolectric's rules where apksim reports them (`StackTraces`: crashes, test failures before any listener hears
  them, bundles), and a crash's logged trace is identical to before. `-Dapksim.directCallSites=false` is Robolectric's
  binding, `-Dapksim.cleanStackTraces=true` keeps its per-site cleaning. Measured (`bench.py 4 --mem`, two interleaved
  rounds; cold six interleaved runs with timing marks):

  | | Robolectric's | Direct |
  |---|---|---|
  | Cold first frame | 1,906-1,950 ms | 1,610-1,673 ms |
  | Warm first frame | 326-339 ms | 264-265 ms |
  | Footprint, cold instance 5 s after first frame | 387-388 MB | 345-354 MB |
  | Footprint, warm instance | 428-436 MB | 384 MB |
  | Standby | 372-391 MB | 340-356 MB |
  | Test app suite (157 tests) | 24.0 s, 16.8 s user CPU | 21.2 s, 11.0 s user CPU |
  | Main thread per fling frame | 1.85 / 1.21 ms | 1.39 / 0.79 ms |

  Per-site cleaning alone was ~145 ms of the cold launch (direct with cleaning: 1,696 ms). What changed for the app: an
  exception it catches and prints itself (`e.printStackTrace()`, `Log.e(tag, msg, e)`) now shows framework methods as a
  trampoline frame plus a `$$robo$$` one, as live thread dumps always did. Suite, `bundle-check.py`, crash traces from
  a configuration change and a posted Runnable (identical under both bindings) checked; the Linux image only in CI.

- **A5:** the slow install state was Conscrypt. OkHttp's Android platform asks `Conscrypt.isAvailable()` from AndroidX
  Startup's initializer, before Application.onCreate, and on a cold launch that extracted and loaded Conscrypt's native
  library on the main thread (~200 ms; a standby's warm-up already loads it). It now loads on a thread of its own as
  the first test environment is set up (`SimRunner.conscryptAhead`). Not from `Main`: Conscrypt reads
  `android.os.Build`, which then initialized outside the sandbox and broke the launch. Cold first frame 1,229 → 1,115
  ms (5 interleaved pairs); a one-class test run 1.64 → 0.90 s.
- **C4 (in part) and D2:** a standby quits when the Mac reports memory pressure (`Footprint.pressure`:
  `kern.memorystatus_vm_pressure_level` through the foreign function API), and the next launch is cold. A running
  instance under pressure drops `GpuBitmaps`' copies and sources not drawn in the current frame and collects at once;
  once the screen has been still for 2 s and its footprint has grown by `-Dapksim.idleGcMB` (256) since the last
  check, it collects then rather than mid-scroll (`Host.Memory`). Checked with a 24 MB threshold: a 58 ms collection
  after the bitmaps screen. Not done: standbys' idle time following use, and why two of another checkout's standbys
  outlived their hour (their build predates main).
- **Step 0 (rest):** `-Dapksim.profile=true` prints its report at the end of a test run too. `FastNativeLoader` marks
  `native-dlopen`, `native-static-init` and `native-fonts` under `-Dapksim.timing=verbose`. The startup gate's cold and
  footprint budgets are not done: the gate runs on a Mac CI runner, and moving its anchor is the owner's call
  (docs/startup-gate.md).

**Where a cold launch stands now** (test app, `-Dapksim.timing=verbose`): JVM 96 ms, APK indexed ~215, native runtime
loaded ~470 (dlopen 47, deferred static initializers 52, fonts 33), framework ready ~830, first frame ~1,115.
`bench.py 4 --mem`: cold 1,146 ms, warm 198 ms, instance 350 MB cold and 386 MB warm, standby 350 MB.

## Memory, 2026-11-14: an idle instance 332 → 191 MB

Asked from first principles: of what an instance holds, what holds nothing? Measured on the test app, cold, headless,
idle (`footprint`, `vmmap`, NMT, `heap`, a heap dump), M4 Pro, JDK 24.0.1:

| Part of 332 MB | MB | Holds |
|---|---|---|
| AOT cache pages, private | 71 | 33 the process writes as it links classes; **38 only because the cache was moved** |
| Java heap, young | 64 | **nothing between collections**: written once, dirty for good |
| Java heap, old | 80 | live (framework `resources.arsc` 16.7, jar indexes 9.2, strings, `Method`s) |
| malloc | 70-100 | 43 live (JVM 25, a surface buffer 7.5, zlib 3.5); **the rest freed and kept** |
| Metaspace, JIT code, stacks, the rest | ~50 | live |

Three changes, each for one of the bold rows:

- **The AOT cache mapped where it was built for.** The JDK moves the cache to a random address in every process
  (`ArchiveRelocationMode=1`) and rewrites each pointer, which makes all 96 MB of it private. With
  `-XX:ArchiveRelocationMode=0` it is mapped at the address it was built for and its 60 MB read-only region stays
  clean file pages, shared by every instance and standby. The earlier try of that flag (below, "the 69 MB did not
  move") failed for a reason not seen then: the default address, 32 GB, lies where macOS spreads malloc's regions and
  where the heap goes, so the mapping failed in most launches (`-Xlog:cds`: "Failed to reserve spaces", 2 of 3) and
  the JVM moved the cache anyway. `train.sh` now builds it for 16 TB on macOS (`-XX:SharedBaseAddress`), where nothing
  else is placed: 64 of 64 launches (headless, `--no-network`, `--no-sandbox`, a window; macOS 26.1) mapped it there.
  332 → 288 MB (4 interleaved pairs), and the ~12 ms of rewriting goes. The price is the random placement of the JVM's
  class metadata, so beamed instances (a site's APK) keep the JDK's default, and so does Linux until it is measured.
- **The heap's unused pages given back while idle** (`HeapTrim`, `native/heaptrim.c`; docs/internals/launch.md has how). After 3 s
  of a still screen, and in a standby once warmed up, the end of a collection replaces the free part of every heap
  space with fresh pages. 288 → 226 MB (the median of four; malloc's swing put single runs between 223 and 270). The young generation's size is unchanged while the app runs, so collections
  are as rare and short as before; what it costs is a page fault per 16 KB as eden is written again.
- **macOS's malloc in its space-efficient mode** (`MallocSpaceEfficient=1`, the launcher). By default it keeps freed
  memory dirty and counted against the process for good: a C program that allocates and frees 100 MB keeps 98 MB of
  footprint (macOS 26.1; blocks of 16 KB and more; half of it for small ones), 40 s later too, and
  `malloc_zone_pressure_relief` returns none of it (so an
  idle-time call to it, tried first, did nothing). For an instance that is the JIT's compile arenas (37 MB pooled 2 s
  after a launch) and every buffer a busy screen frees. In the space-efficient mode the same program keeps 1 MB.
  The variable is not in malloc's man page; an OS that stopped honouring it would behave as before.
  226 → 192 MB idle (four interleaved runs each), and the run-to-run swing of malloc's share (47-100 MB) is gone.

`bench.py 4 --mem`, test app, in two sessions (the Mac quiet, then busy: absolute figures move ~25 MB with its
state, the differences do not):

| | Before (2026-11-09) | Quiet | Busy: trim and malloc mode off | Busy: on |
|---|---|---|---|---|
| Cold instance, 5 s after its first frame | 350 MB | 191 MB | | 214 MB |
| Warm instance | 386 MB | 244 MB | 371 MB | 270 MB |
| Standby | 350 MB | 189 MB | 296 MB | 226 MB |
| One app open (warm instance and its standby) | ~740 MB | ~430 MB | | ~500 MB |

The "off" column still has the cache mapped in place (a standby takes no JVM option): the three changes off together,
cold, in that busy session were 355 MB against 214 (three interleaved pairs).

A large R8 app idle at its first screen, three interleaved pairs with the three changes switched off and on in one
build: 357 → 208 MB. While screens draw, the malloc mode alone (`--device tablet`, three interleaved runs):
`apksim://bitmaps` 432 → 354 MB, with the video 481 → 397, `apksim://video` 592 → 497.

What it costs, measured the same way (medians of three interleaved runs; default malloc against space-efficient):

| | Default | Space-efficient |
|---|---|---|
| Cold first frame | 1,082 ms | 1,098 ms |
| Fling: looper / record / raster per frame | 0.51 / 0.11 / 1.17 ms | 0.49 / 0.11 / 1.22 ms |
| Shader tab: raster, fps, CPU | 1.80 ms, 120.0, 38.6% | 1.80 ms, 120.1, 39.6% |
| Tablet bitmaps: raster, fps, CPU | 2.74 ms, 120, 42.0% | 2.69 ms, 120, 41.3% |
| 1080p60 video: raster, fps, CPU | 1.98 ms, 60.0, 37.2% | 2.02 ms, 59.9, 37.3% |

Warm first frame, headless, interleaved rounds: 296 ms with both the trim and the malloc mode, 288 without the trim,
288 with the default malloc, 294 with neither (24 launches each); the trim alone again, 316 against 313 ms (36 each).
No difference at this noise: a trimmed standby's eden costs its page faults again, a few ms at most. The test app's
suite passes (389 of 389 that run); `scripts/check-heap-trim.sh` (CI) holds it to checksums on a small heap; 90 s of random input with the trim after 0.3 s of stillness (54 trims, 155
collections, 92 of them full) left the app running and its heap intact.

Not done, with what was found:
- **The framework's `resources.arsc` off the heap (16.7 MB, C1/E4 below)** was nearer than it looked: of Robolectric's
  resource classes only `ResourceString.decodeString` asks a `ByteBuffer` for its array, and the table becomes a
  buffer in one place (`CppApkAssets.LoadImpl`: `ByteBuffer.wrap` of the asset's bytes). Done since: "Resources
  mapped" below.
- **A full collection when idle after use:** after the Shader tab and `apksim://bitmaps`, back on a still screen, one
  frees 17 MB (Bitmap pixels whose objects reached the old generation). The 256 MB threshold stands.
- **The AOT cache's 33 MB written region** is dirty from the start because JDK 24 loads every archived class at
  startup; nearly all of them are ones a launch uses.

### Memory in the Linux image

The same three questions in the image (2026-11-15; Colima, 4 CPUs, 8 GB, kernel 6.8, glibc 2.39, Temurin 24.0.2; the
arm64 image native, the amd64 one under Rosetta, whose translator adds 160-180 MB to every figure; a real x86-64
host is not measured). The test app headless with `--control`, a warm class cache on a volume, read from
`/proc/PID/smaps` 40 s after the first frame (settling work, the class cache's save among it, refills eden once after
the first trim). All of it was measured before the resource tables were mapped ("Resources mapped", below), which
takes ~17 MB more off each heap. Linux has no single footprint figure: resident memory (RSS, what `stats` shows there) counts file
pages that are shared and reclaimable, so each row also has the private anonymous part, which is the process's alone.

Idle, by part (arm64, MB resident):

| Part | Before | Now | |
|---|---|---|---|
| Java heap | 136 | 86 | the heap trim (`madvise`); the old generation is ~85 either way |
| AOT cache | 92: 67 anonymous, 26 file | 92: 28 anonymous, 64 file | mapped in place: the read-only region is no longer rewritten |
| malloc (glibc's arenas) | 72 | 40 | `-XX:TrimNativeHeapInterval=5000`; NMT's count of the JVM's own malloc is 24-28 |
| Metaspace, JIT code, stacks | 47 | 47 | |
| DEX files and fonts (mapped), libraries | 65 | 65 | file pages |

Medians of three interleaved runs each (two on amd64), RSS with the private anonymous part in brackets:

| MB | Before #384 | With #384's heap trim | Now: cache in place, malloc trimmed |
|---|---|---|---|
| arm64, idle | 413 (324) | 365 (276) | 330 (203) |
| arm64, Shader tab running | 475 (385) | 460 (370) | 412 (284) |
| arm64, idle again 30 s later | 476 (386) | 410 (320) | 361 (233) |
| amd64 (Rosetta), idle | 595 (501) | 544 (452) | 492 (362) |
| amd64, Shader tab running | 680 (572) | 633 (540) | 572 (441) |
| amd64, idle again 30 s later | 689 (577) | 583 (490) | 535 (404) |

- **The heap trim** works there as built: an idle instance is 48-51 MB smaller for it on either architecture (one
  trim's own line: `young, 29 ms, footprint 465 -> 412 MB`), and `scripts/check-heap-trim.sh` passes in a Linux JDK
  container on both (objects checksummed through 220-420 young and 115-420 full collections).
- **The cache in place.** The JDK's default address, 32 GB, is free on Linux (the JVM puts the Java heap below it,
  here below 4 GB, and the kernel everything else near the top of the address space): with
  `-XX:ArchiveRelocationMode=0`, 40 of 40 launches of the arm64 image and 20 of 20 of the amd64 one mapped it there
  (`-Xlog:cds`: no "alternative address"), so `train.sh` keeps the default there; so did CI's real runners (x86-64
  `ubuntu-26.04` and `ubuntu-24.04-arm`; `ci-smoke.sh` prints where each run's first launch mapped it). A machine
  with a large heap was the open question, and what it found was worse and older than the address: the JVM's default
  maximum heap is a quarter of the machine's memory, and past ~30 GB (128 GB of memory and up) it turns compressed
  pointers off, which the cache was built with, so it refused the cache altogether ("CDS will be disabled"), on the
  Mac as on Linux, before this change as after: a cold first frame of 3.6 s on a simulated 128 GB Mac
  (`-XX:MaxRAM=128g`), 2.3 s in the arm64 image at 256 GB. The launcher now passes `-XX:+UseCompressedOops`, which
  makes the JVM cap that default at ~30 GB instead; then the cache maps (in place, in the image: the heap ends below
  32 GB) and the first frame is 1.7 s on that Mac and 1.19 s in the image. Smaller machines keep their heap (2 GB of
  8, 6 GB of 24). An `--jvm -Xmx` of 32 GB or more still turns compressed pointers off (with the JVM's warning "Max
  heap size too large for Compressed Oops") and loses the cache; 31 GB keeps it.
  Mapping the cache in place does not make an instance's RSS smaller, as on the Mac it made the footprint smaller: 38-40 MB
  move from private anonymous memory to clean file pages (arm64 idle: 244 → 206 MB anonymous at 332 MB resident
  both ways). What that buys shows with several processes: four instances in one container hold 957 MB in all (PSS)
  against 1,085 MB with the cache moved, 32 MB less each, and under memory pressure the file pages can be dropped,
  the rewritten ones only swapped. The launch time is the same (below). The launcher now sets the flag on Linux
  too, `apksim serve`'s sessions included (as on the Mac); it gives up the random placement of the JVM's class
  metadata, and `APKSIM_AOT_RELOCATE=1` keeps the JDK's relocation where that matters more than the memory (a server
  whose sessions run uploaded APKs with native code).
- **glibc's malloc** keeps freed memory as macOS's does, in each thread's arena: 52-84 MB resident in arenas after a
  launch against 24-28 MB the JVM counts as its own, and `jcmd System.trim_native_heap` (`malloc_trim`) returned 17
  and 33 MB of it. `-XX:TrimNativeHeapInterval` has the JVM make that call on a thread of its own:

  | arm64, RSS MB (medians of 3) | No trim | Idle-only `malloc_trim` | Every 1 s | Every 5 s | Every 30 s |
  |---|---|---|---|---|---|
  | Idle | 370 | 356 | 333 | 333 | 336 |
  | Shader tab running | 456 | 456 | 412 | 412 | 427 |
  | Idle again 30 s later | 407 | 372 | 360 | 368 | 372 |
  | Fling: frames drawn, p95 / p99 interval | 2,151, 13.5 / 16.5 ms | 2,165, 13.5 / 16.2 | 2,104, 12.8 / 15.7 | 2,157, 13.3 / 16.1 | 2,124, 13.3 / 15.9 |
  | One trim | | 1-3 ms | 0.7-1 ms, at most 15 | 1-2 ms, at most 8 | 6-20 ms |

  The launcher passes 5 s on Linux: the memory of 1 s with a fifth of its calls, and trims short enough not to show
  (30 s returns 25 MB and more in one call of up to 20 ms). No interval cost frames beyond the noise (a run draws
  2,070-2,170 frames whatever the setting). "Idle-only" was a `malloc_trim` in `HeapTrim` beside the heap's, tried
  and dropped: it misses what is freed after the screen went still (the JIT's last compiles) and everything a busy
  screen frees. `MALLOC_ARENA_MAX=2` changed nothing (365 MB against 367). On amd64 the periodic trim is worth more,
  544 → 492 MB idle with the cache in place (three runs each): Rosetta's translator allocates too.

What it costs, arm64 unless said (medians; fling: 20 swipes on the Home list, ~2,150 frames a run):

| | Before #384 | With #384's heap trim | Now |
|---|---|---|---|
| Fling: fps, p95 / p99 frame interval | 118.9, 14.9 / 17.7 ms | 118.8, 14.7 / 17.6 ms | 118.7, 14.9 / 18.1 ms |
| Fling: looper / raster per frame | 1.39 / 1.94 ms | 1.39 / 2.01 ms | 1.35 / 1.99 ms |
| amd64 fling: fps, p95 / p99 | 117.6, 15.0 / 20.0 ms | 117.6, 14.9 / 18.6 ms | 117.2, 15.0 / 19.3 ms |

Cold first frame, arm64, medians of 14 interleaved launches each in one container (warm class cache): the cache in
place and no trim, measured twice, 1,188 and 1,191 ms; the cache in place and the 5 s trim, 1,140 ms; the cache moved
and no trim, 1,132 ms. Single launches ran from about 1,050 to 1,300-1,440 ms in each, so the medians' 50 ms is
run-to-run drift (a trim that first runs after 5 s cannot speed up a 1.1 s launch): neither setting makes a launch
slower, and the ~10 ms the Mac saves by not rewriting the cache does not show here. The Shader tab says
nothing about frames in the image: its shader runs on the CPU, 3 frames a second.

The test app's suite passes in both images built from this (392 of the 392 that run; 61 s on arm64, 82 s on amd64),
and so do `scripts/ci-smoke.sh`'s `app`, `device` and `serve` parts on arm64 and `app` and `serve` on amd64. A serve
session at the end of `serve-check.py`, on the Shader tab with its stream encoding: 499-519 MB resident on arm64,
679-686 MB on amd64 under Rosetta (680-770 MB there on 2026-11-05, with a smaller test app).

CI's own runs of this change, on real hosts (Linux `ubuntu-26.04` x86-64 and `ubuntu-24.04-arm` runners): the cache
mapped at its requested address on both; the serve session at the end of `serve-check.py` held 545 and 523 MB on
x86-64 (main the same day: 593 and 619) and 544 and 546 MB on arm64 (main: 596 and 606); the suite took 62.5 s on
x86-64 (main: 64.2) and 69.8 s on arm64 (main: 69.5). The macOS startup gate passed with this launcher.

What the periodic malloc trim costs where memory churns, the test app on arm64, three interleaved runs each, trim
against `--jvm -XX:TrimNativeHeapInterval=0` (CPU from `stats` cpuMs, 20-30 s windows):

| | Resident MB, trim / none | CPU, trim / none | Frames, trim / none |
|---|---|---|---|
| Idle | 343 / 379 | 2.3-2.9% / 2.3-2.8% | |
| `apksim://video` (1080p60 H.264, libavcodec) | 534 / 540 | 47-50% / 48-49% | 59.8 fps, 1 dropped / 59.9, 0-1 dropped |
| `apksim://bitmaps` (a bitmap redrawn every frame) | 546 / 573 | 103-105% / 102-103% | 73.5-74.5 / 73.6-77.4 fps |

The bitmaps screen is CPU-bound in the image (13 ms of raster a frame), and its frame rate varies run to run as much
with the trim as without. Four idle instances in one container: 961-962 MB in all (PSS) with
the trim, 1,067 MB without it (the arenas 164-169 MB against 274).

A large R8 app (the owner's: SQLite, WebRTC, 28 AGSL shaders), at its sign-in screen and the screens that open
without signing in, medians of three interleaved runs on arm64 (two on amd64), RSS with the private part in brackets:

| MB | Before #384 | With #384's heap trim | Now |
|---|---|---|---|
| arm64, idle at its first screen | 432 (352) | 379 (299) | 351 (233) |
| arm64, its weather screen open (CPU shaders) | 485 (404) | 464 (382) | 440 (320) |
| arm64, a list screen after five flings | 505 (423) | 490 (408) | 462 (342) |
| arm64, idle 30 s after closing the weather screen | 491 (409) | 447 (366) | 401 (281) |
| amd64 (Rosetta), idle at its first screen | 605 (524) | 562 (480) | 507 (387) |
| amd64, its weather screen open | 688 (598) | 657 (571) | 590 (467) |
| amd64, idle 30 s after closing it | 679 (593) | 624 (540) | 556 (434) |

Its screens draw at ~3 fps in the image (their shaders run on the CPU), so frames say nothing there; it ran through
every step in all 15 runs.

Both flags this adds exist, with the same meaning, on JDK 24, 25, 26 and 27 (early access): a JDK upgrade does not
turn either into an unknown option, which would stop every launch.

## Resources mapped, 2026-11-14: the resource tables off the heap

The largest object in an idle instance's heap was the framework's `resources.arsc`, inflated from the framework jar
into one 16.66 MB `byte[]` in every instance and standby; the app's own table was a second array (0.72 MB for the test
app, 0.6-1 MB for a large app's R8 and debug builds). Both are mapped files now (`MappedResources`; docs/internals/robolectric-overrides.md has how): the framework's is
inflated once into `STATE/cache/framework/`, named by its CRC and length, and an APK's stored table is mapped where
it lies in the APK. Two of Robolectric's classes are copied to do it: `CppApkAssets`, whose `LoadImpl` is the one
place a table becomes a buffer, and `ResourceString`, whose `decodeString` was the one reader that asked the buffer
for its array (checked with javap over `org/robolectric/res/android` and the `ShadowArsc*` shadows; the writers in
`ResourceTypes` build new buffers, none writes a table's).

A heap dump of an idle instance (test app, cold, headless, `--no-sandbox`, `jcmd GC.heap_dump`), the switch on and off:

| | Tables in arrays | Mapped |
|---|---|---|
| Largest primitive arrays | byte[] 16.66 MB, 7.45, 0.81 | byte[] 7.45 MB, 0.81, 0.51 |
| All `byte[]` | 35.5 MB | 18.1 MB |
| Heap used (`stats`) | 80 MB | 63 MB |

`vmmap` of that instance shows the framework's table as a 16.7 MB mapping of which 2.7 MB are resident, the app's as
736 KB with 368 KB resident; both clean file pages, shared, none of it in the footprint.

`bench.py 4 --mem`, test app, three rounds with `APKSIM_MAPPED_RESOURCES=0` and without, interleaved (standbys
stopped between them: a standby keeps the environment it was started with). The Mac was
busy and short of memory throughout (a VM and an emulator beside it, memory pressure at "warn"), so absolute times are
~0.5 s over a quiet machine's and standbys kept quitting; the footprints differ by the same amount in every round:

| | Tables in arrays | Mapped |
|---|---|---|
| Cold instance, 5 s after its first frame | 214, 216, 219 MB | 194, 196, 196 MB |
| Warm instance | 262, 266, 264 MB | 244, 244, 249 MB |
| Standby (6 interleaved pairs, read as each became ready) | 218 MB (210-227) | 202 MB (188-209) |
| Cold first frame (14 alternating pairs, medians) | 1,728 ms | 1,670 ms |
| Warm first frame (the three rounds) | 324, 355, 316 ms | 326, 322 ms (the third round's standbys quit) |

In the one round where both standbys stayed up to be read by `bench.py`, they were 189 and 172 MB. A cold launch no
longer inflates 17 MB (mapping the two tables takes 1.1 and 0.4 ms); the first launch after the framework jar changes
inflates and writes the file once, ~70 ms. A warm launch does neither: the framework's table is loaded in the standby.

A large app (2026-11-15; R8 and debug builds, the Mac at normal memory pressure; its own tables are 0.6 and 1.0 MB,
stored): a heap dump of the R8 build idle at its first screen loses the 16.66 MB array (all `byte[]` 34.9 → 18.7 MB).
`bench.py 3 --mem`, three rounds (R8) and two (debug), interleaved, standbys stopped between them:

| | R8, arrays | R8, mapped | Debug, arrays | Debug, mapped |
|---|---|---|---|---|
| Cold instance | 202, 209, 202 MB | 188, 192, 185 MB | 249, 249 MB | 232, 229 MB |
| Warm instance | 251, 248, 249 MB | 243, 238, 230 MB | 293, 295 MB | 276, 276 MB |
| Standby | 191, 189, 190 MB | 177, 175, 171 MB | 190, 191 MB | 174, 173 MB |

Warm first frames, standbys started each way and alternated (6 pairs of 3 launches): R8 254 → 259 ms, debug 375 →
384, the test app 226 → 230 (medians). Two more runs of that with every stage's mark showed the gap already at the
hand-off, before any resource is read, and of either sign (debug +6 ms there and -4 ms at the first frame; R8 -6 and
-8): one standby against another, not the tables. Cold first frames were within each round's spread.

Its screens, an instance with the tables mapped beside one with them in arrays, in 32 combinations (phone and tablet,
light and dark, en-US, de-DE, ja-JP, ar-EG, font scale 1.0 and 1.3), without a sign-in: the sign-in screen's pixels
identical in all 32, its and the apps sheet's accessibility trees identical in all 64. Fitness, Atlas, Weather and
the locked Finance screen never settle (shaders that animate for good), so their trees were compared too, and
differed in 40 of 128; two instances both mapping the tables differed in 43 of 128, the same screens one step
apart in time, so that comparison measures timing, not resources.

The Linux image (amd64 under Rosetta, CI's build of this change): the framework's table is in `cache/framework` from
training and mapped from there; with a volume over `work/cache` the first run inflates it into the volume. An idle
test-app instance, two rounds each way: private memory (`RssAnon`) 598, 580 → 571, 563 MB, file pages (`RssFile`) up
4 MB, the table's pages, shared and evictable.

What was compared, the switch off against on:
- `scripts/check-mapped-resources.sh` (CI): every string of the framework table's value pool (173,826, of which
  129,608 are not ASCII) and of the test app's and its test APK's, decoded from the mapped table and from an array:
  the same. A deflated copy of the app's table too, and `decodeString` on direct and read-only buffers for UTF-8,
  CESU-8 (surrogates encoded one by one) and UTF-16 strings.
- The test app's screenshot specs with three more locales: 5 screens on phone and tablet, light and dark, en-US, de-DE,
  ja-JP, zh-CN and ar-EG, font scale 1.0 and 1.3: 200 captures taken with the tables in arrays as goldens, 200 of 200
  identical with them mapped (each combination is applied with configuration changes in a running instance).
- The test app's suite: 389 passed of the 389 that run (82 skipped by their own assumptions, 2 ignored).
- `scripts/beam-check.py`: 289 of 289, the new sandbox probes among them (under memory pressure the warm-launch check
  fails on the branch before this change too: standbys give way then).

Not done:
- A table mapped from the APK follows the file: an APK rewritten in place under a running instance was already fatal
  to it through the mapped DEX files, and now its resources go with it.
- A beamed instance writes nothing into the shared cache, so it maps the framework's table only once another launch
  (training is one) has left it there; its sandbox may read that folder (`scripts/beam-check.py` has the probes).
- The framework jar's zip index (C5) is still ~9 MB of heap, a quarter of it resource entries.
- Old tables in `cache/framework` are not removed: 17 MB for each framework jar a state folder has seen.
- In a test run each table is mapped once a process (Robolectric keeps its `ApkAssets`): the test app's 473 tests in
  one process map three, the framework's, the app's and the test APK's.

## Found not to work as planned

- **C1 (map `resources.arsc`):** Robolectric's binary resources code holds the table as a `byte[]` from end to end
  (`FileMap.getDataPtr`, `Asset.getBuffer`, `ResTable`, four `ShadowArsc*` shadows), so it cannot be mapped without
  replacing all of them. Its NATIVE resources mode (`-Drobolectric.resourcesMode=NATIVE`) would read a stored table
  through the real AssetManager2, but this runtime's native library does not register `ApkAssets`' natives: the test
  app ends at once with `UnsatisfiedLinkError: ApkAssets.nativeLoad`. Doing C1 means a native runtime built with the
  resources natives, then a stored copy of the framework's resources, and the fidelity check that switching every
  app's resource implementation needs. Moved to the bets (E4). (Wrong about the chain: the `byte[]` holders are how
  the table is read in, not how it is used. Past `CppApkAssets.LoadImpl` everything reads a `ByteBuffer` through its
  accessors but one method, so two class copies were enough: "Resources mapped".)

## Step 0: make the numbers one command

Each step below needs the same four figures before and after. Today they took `footprint`, `jcmd` and a one-off heap
dump parser.
- `stats` gains the process's physical footprint (`proc_pid_rusage`, what `footprint` prints) and the count of linked
  call sites; `scripts/bench.py` prints footprint at first frame + 5 s beside its times, for an instance and its standby.
- `-Dapksim.profile=true` reports in test runs too (`Sampler.report` only runs under `--exit-after-first-frame` now).
- The startup gate (docs/startup-gate.md) gets a cold budget beside its warm one, and a footprint budget.

## A. Cold boot: 1.83 s towards ~1.1 s

Cold is every test process, every launch in the Linux image, and the first launch after a build. All of this is
main-thread work with eleven cores idle.

**A1. BouncyCastle off the critical path (~180 ms, 10%).** `AndroidTestEnvironment`'s static initializer runs `new
BouncyCastleProvider()`, which loads and configures every algorithm, interpreted. A thread started at the top of
`Main` builds the provider while the APK is indexed and the runner is made (it has ~280 ms before the class
initializes); the initializer then takes that instance. Either a small ASM patch of that initializer in
`prepare-runtime.sh`, or our own copy of the class ahead on the class path as `FailOnTimeout` is. Check: the
"sandbox" stage, `KeyStores`' BKS path, `NetworkReplayTest`.

**A2. The system font map from a file (~100 ms).** `Typeface.loadPreinstalledSystemFontMap()` opens all 236 font files
(450 FreeType faces, coverage bitsets) on every cold start. Android's zygote does it once and hands apps a serialized
map; the framework jar and the native runtime have both halves (`Typeface.serializeFontMap`,
`deserializeFontMap(ByteBuffer, Map)`, `nativeReadTypefaces`). Write the map once into `work/runtime` (keyed by the
fonts folder), map it and deserialize in `FastNativeLoader`. Check: a text-heavy snapshot spec is pixel-identical
(`scripts/snapshot.py`), emoji and a CJK locale included. Fallback if the native half is missing in this runtime: a
fonts.xml with the families of the common scripts first and the rest loaded on demand.

**A3. Native runtime load beside the sandbox (~150 ms).** `System.load` of libandroid_runtime and its JNI
registration (~160 ms) wait until `setUpApplicationState`, after 280 ms of sandbox work that does not need them, and
both could overlap APK indexing. Start them on a thread at `Main`. Risk: the natives cache per-thread state at first
use (AGENTS.md: JniConstants on a worker aborted); trace what `JNI_OnLoad` binds to its thread before moving it, and
keep the deferred static initializers on the main thread.

**A4. The framework's resources mapped, not inflated (~40 ms, 17.5 MB of heap: see C1).** Done with C1.

**A5. Explain the first test's install state.** In a test run the first real test's install-state step takes
280-310 ms against 75 ms in a normal launch of the same app. Not traced yet; sample it (step 0) before guessing.

## B. Robolectric's dispatch, flattened (the largest single item)

Every framework method is a trampoline: `invokedynamic`, bound at first call by `InvokeDynamicSupport` to a chain of
method handles (a SwitchPoint guard so shadows can change between test configurations, a `guardWithCatch` that only
strips `$$robo$$` frames from stack traces, then the shadow or the original). apksim has one fixed set of shadows per
process and never re-binds. Cost today: 24% of a cold launch and 17% of a warm one in linking, 3,634 generated
classes, ~10 MB of heap, and until C2 inlines a path, three extra interpreter frames on every framework call. Test
runs stop at C1, which inlines such chains poorly, so they pay for it throughout.

**B1. Our own `InvokeDynamicSupport` ahead on the class path (days).** Same bootstrap signatures; binds each site once
to a `ConstantCallSite`: straight to the original when `findShadowMethodHandle` finds no shadow, else to the shadow
with the class test Robolectric needs, no SwitchPoint, no catch wrapper. Stack traces are cleaned where they are
printed instead (`Crashes`, `Bundles`, Instrument's failure output). Estimate: 150-250 ms off a cold launch, 20-40 ms
off a warm one, 15-25 MB. Check: the whole test app suite, `ci-smoke.sh`, the startup gate, and the large app's
suites (docs/ci-testbed.md) for CPU-seconds, which is where C1 should show it.

**B2. Rewrite the framework jar at setup (1-2 weeks, after B1 proves the decision function).** For each trampoline
whose method no shadow implements, replace the `invokedynamic` with a direct call of the `$$robo$$` body, decided by
running Robolectric's own lookup offline against apksim's shadow list, so it cannot disagree with it. Classes the
optional shadows touch (`ShadowRealSleep`, `--realtime-clock`, `--snapshot`) keep their trampolines. That removes the
bootstrap call itself for most sites, in every process, and makes those methods plain code for the AOT cache, the
interpreter and C1. The jar's instrumentation version goes into the runtime hash.

## C. Memory: ~375 MB towards ~300 MB an instance

**C1. Map the framework's `resources.arsc` (17.5 MB).** Extract it once in `prepare-runtime.sh` and give Robolectric's
asset code a mapped buffer in place of the inflated array (the heap dump shows the tables read through a `ByteBuffer`
wrapped around it; whether every reader takes a mapped one is the first thing to check). The app's
own table (stored, 0.5 MB here) the same way, from the APK mapping `AppClasses` already has.
Alternative worth one try: Robolectric's native resources mode, which `FlatSandboxBuilder.build` is already handed.
Done (2026-11-14, "Resources mapped"): the table is inflated once into the state folder's cache, by content, rather
than in `prepare-runtime.sh`, so existing checkouts, worktrees with a copied `work/runtime` and installed releases get
it without another setup step.

**C2. B's share: 15-25 MB** (generated classes, method handles, `Method` objects).

**C3. The screenshot bitmap on demand (5.9 MB phone, 16.4 MB tablet).** `Host.run` allocates a display-sized Bitmap
that only `shot`, `--shot` and `screencap` read. Allocate it there. `resizeDisplay` allocates another on every resize.

**C4. Standbys give way.** A standby is a cache of 364 MB. It should quit on the system's memory-pressure warning (a
dispatch source in `libstandby`), and its idle time should follow use (an hour after an interactive launch, minutes
after `--exit-after-first-frame` or a fleet). An instance under pressure drops `GpuBitmaps`' two 96 MB caches and
collects. First, though: while measuring, two standbys of another checkout were found waiting on one socket, both 36
hours old and each using ~1% of a core. The one-hour limit and one-per-socket rule did not hold for them; not
investigated (their build may be older than main).

**C5. The framework jar's index (~2 of the 9.9 MB).** A quarter of its 76,761 entries are resources; with C1 they can
live in a file of their own, off the class path. Which class entries the AOT cache makes unnecessary cannot be known,
so those stay. Low priority.

**C6. Young generation for fleets.** `-Xmn32m` frees 32 MB an instance and cost ~30 ms of a cold launch here (17
collections against 8, 123 against 104 ms of pauses). Not as the default before a fling A/B (`-Xlog:gc`), but
`fleet.py` and `serve` instances could take it now through `--jvm`.

## D. Run time

**D1. An idle loop that sleeps (idle CPU to ~0).** Between frames Host should park until the next thing that can
happen: the earliest main-queue message, or a wake from input (`simwindow.m`'s queue), `Control.QUEUE`, a post from
another thread (it needs a hook where the main queue is woken; find it in Robolectric's paused looper first, since
without one a worker's post would wait out the park), or a vsync request. The per-turn ticks (`Autofill`, `SlotDevice`, `TimeTick`, `SystemBars`) become deadlines in that wait. Keep
the 2 ms poll behind a switch for A/B. Check: `timer-check.py` (clock drift), `overlay-input-check.py`, input latency
in `serve-check.py`, and 32 idle instances in `fleet.py`.

**D2. Collect when idle, not mid-scroll.** HotSpot does not count native memory, so Bitmaps and display lists pile up
until a ~150 ms full collection lands wherever it lands (docs/plan.md, step 2). When no frame or input has happened
for 2 s and the old generation or malloc has grown past a threshold since the last one, run it then.

**D3. Class bytes without copies (small).** A cached class goes pack → `byte[]` → stream → the JDK's `byte[]` →
`defineClass`. An input stream that is `ByteBuffered` lets the loader define straight from the mapped pack.

**D4. Frames.** Unchanged from AGENTS.md: effect layers on a second thread or one renderer when an app's busy screens
need it. B shortens first frames (interpreted traversals), not steady ones.

## E. Bets, each behind a spike

**E1. App classes the JVM can archive.** Translated classes carry no stack map frames, so the AOT cache holds the
framework only and JDK 25's record mode rejects them. The translator already knows every register's type at each
block start; emitting frames from that (reference merges are the hard part) would let a per-APK cache hold the app's
classes, and on JDK 25 and later their profiles, so the app's start-up code stops being interpreted: the part of a
warm launch that is left. It also needs the classes in a jar on the class path (the `apksim:` source is not
archivable), hence a cold start or a standby per APK. Spike: frames for one DEX file, verified with
`-XX:+BytecodeVerificationRemote`, then one APK's cache on JDK 25 and the test app's launch and suite times.

**E2. A standby prepared for the last APK** (docs/internals/launch.md "Warm launches", "Not tried"): its classes defined, and with E1 its cache.
Worth it only if E1's spike shows the gain, since it doubles standby memory unless C4 is in.

**E4. Robolectric's NATIVE resources mode** (C1's way through): build the native runtime with `ApkAssets` and
`AssetManager` natives, keep the framework's `resources.arsc` stored so AssetManager2 maps it, and compare every
screen the snapshot specs cover in both modes. 17.5 MB an instance and the table's parse at each cold start.
The memory is had without it now ("Resources mapped"); what would be left for it is the table's parse (`LoadedArsc`
in Java) and the real AssetManager2's lookups.

**E3. A standby for test runs and for Linux.** A C1 standby that `instrument.py` hands shards and reruns to would take
most of the 1.55 s off each test process; Linux needs the hand-off without `sandbox-exec`. After A and B, when the
remaining cold cost is known.

Measured for issue 205 (2026-11-10, after A and B; `-Dapksim.timing=verbose` now prints each mark's process CPU): a
one-test process of the test app reaches its first test's setup at ~0.8 s and ~1.3 CPU-seconds. Of that, what does not
depend on the app (JVM, sandbox, native runtime) is ~0.52 s and ~0.92 CPU-seconds; the rest is the runner probe, the
app's classes and its Application. A standby would take at most that ~0.5 s of wall time off each process and no CPU:
its boot runs once per test all the same, since each test needs a fresh JVM for its statics. On the CI Macs of the
issue, CPU-bound at `-j 4`, that is little, so E3 is not done; it pays only where cores sit idle. What did pay:

- **Bouncy Castle in the AOT cache:** the JVM's AOT cache skips every class of a signed jar, and bcprov (~670 classes,
  loaded by `AndroidTestEnvironment` in every process) is signed. `gradle deps` now strips the signature files (OpenJDK
  does not require JCE providers to be signed). One-test process, 8 interleaved runs: 1.71 → 1.64 CPU-seconds, 1.49 →
  1.43 s. The suite (208 tests, `--isolate -j 4`, 3 interleaved runs, medians): 63.6 → 62.1 s, 374 → 364 CPU-seconds.
- **@Ignore'd tests without a process** (`instrument.py --isolate`, `-e apksimListIgnored true`): each one saved ~1 s
  here and 2.5-16.6 s on the issue's CI.

Still spun at run time in every test process: ~1,100 `LambdaForm$MH` hidden classes, most likely the method handle
adaptations B1's direct binding still builds (`filterArguments`, `asType`; not traced), which the JDK 24 AOT cache does
not keep. B2 would remove most of the call sites they serve.

## Measured for this plan and dropped

- **A2 (the font map from a file):** measured inside a launch, `loadPreinstalledSystemFontMap` takes 34 ms, not the ~115
  ms the sampler suggested; `serializeFontMap` then `deserializeFontMap` would bring it to 0.5 ms (33 typefaces from
  408 KB). ~33 ms of a cold launch only (a standby has it), against a risk to every app's text rendering; not done.
- **A3 (native runtime on a thread):** what is left of the native load is ~100 ms (dlopen and the deferred static
  initializers), and libandroid_runtime's JNI_OnLoad looks up static fields and methods, which initializes framework
  classes: off the main thread before the sandbox is set up, that is the trap the Conscrypt attempt fell into. Not done.
- **D3 (class bytes without a copy):** the copy is ~8 MB for the test app's ~2,800 classes, a millisecond or two of
  memcpy. Not worth a custom class source. Done after all on 2026-12-23
  (`MappedClass`): with the 24 MB young generation the copies cost collections, 5 a warm launch before and 3 after
  (99 MB allocated before, 58 MB after).
- **C5 (the framework jar's index):** ~2 MB, and moving resources off the class path touches Robolectric's resource
  loading. Not done.
- **C6 (a smaller young generation for fleets):** stays an option (`--jvm -Xmn32m`, cold launches), as measured above.

- **An AOT cache trained on a test run** (issue 205, idea 2): trained on two of the test app's test classes instead of a
  launch, a one-test process of another class took 1.56 s and 1.85 CPU-seconds against 1.58 and 1.86 with the launch's
  cache (6 interleaved runs; 2.39 and 2.75 with none). The launch's cache already holds the framework, Robolectric and
  JUnit; what a test run adds is the app's and test APK's own classes, which come from DEX through `AppClasses` and
  could not be archived then. Done since, with those classes in it: "A test process's start" below.
- `-XX:ArchiveRelocationMode=0`: the 69 MB of written AOT cache pages and the launch time did not move. (Because the
  cache could not be mapped at its default address and was moved all the same: see "Memory, 2026-11-14".)
- A smaller initial heap with tight free ratios (`-Xms96m`, `MaxHeapFreeRatio=25`): same launch time, same
  footprint. The old generation is all live, so there is nothing to give back; shrink the live set instead (C1, C2).
- A full GC after start-up: frees nothing (91 MB before and after).
- Per-test overhead in test runs: 5-6 ms for a trivial test. The cost is per process.

## A test process's start, 2026-12-20: -15% CPU with a process per test

Where a one-test process's CPU goes (macOS, M4 Pro, JDK 24, C1 only, trained cache; HotSpot's own counters and
per-thread CPU), for a test that only reads the target context and a Compose one that clicks a button. The same tests
late in a warm process take 0.006 and 0.084 CPU-s.

| CPU-s | plain test | Compose test |
|---|---|---|
| whole process, before | 0.97-1.00 | 1.40-1.46 |
| defining the classes of the last launch ahead (`loadAhead`) | 0.19 | 0.16 |
| the rest | 0.78 | 1.30 |
| of it, before the test starts (JVM, framework, sandbox, probe) | 0.63 | 0.62 |
| main thread, boot included | 0.24 | 0.61 |
| C1 | 0.20 | 0.32 (4,600 compilations) |
| app classes found, defined and linked | 0.05 | 0.17 (4,851 classes) |
| class initialization, the framework's included | 0.28 | 0.37 |
| GC | 0.025 | 0.04 |

(The parts overlap: class loading and initialization are mostly on the main thread.) So loading the app's classes, what
an archive can take away, is 13% of a cold Compose test. The rest is running code for the first time: interpreting it,
compiling it, and the framework's static state.

**Done:**

- *No load-ahead in test runs.* It defines what the APK's last launch used, ~4,300-4,900 classes, where the plain test
  uses ~800. -11 to -20% of a process's CPU, the same wall time. A checkout where the app was never launched normally
  (a fresh CI machine) has no such list and paid nothing.
- *A startup cache per pair of APKs* (launch.md "Per-APK AOT cache"), from the classes the first processes loaded.

7 interleaved runs of one-test processes (the third column is a whole class of view tests), median CPU-s and wall:

| | plain | Compose | `ViewsUpgradeTest` |
|---|---|---|---|
| before | 0.97, 0.55 s | 1.40, 1.30 s | 2.07, 1.83 s |
| no load-ahead | 0.73, 0.54 s | 1.24, 1.37 s | 1.85, 1.84 s |
| and the pair's cache | 0.65, 0.53 s | 1.15, 1.32 s | 1.74, 1.81 s |
| resident memory, before / after | 290 / 214 MB | 319 / 311 MB | 367 / 308 MB |

Suites with `--isolate -j 4`, interleaved, load 5-33: the test app's conformance tests (157 processes, 3 rounds) took
234 CPU-s before, 200 without load-ahead and 176 with the cache too (-25% in all), and 45, 45 and 39 s; its whole suite
with `--group-size 10` (~165 processes, 2 rounds) 275 before and 233 without load-ahead (-15%), and in one round with a
cache 221 against 233. A large app's dependency-graph test (5 runs, no launch list there): 0.86 CPU-s without the cache
and 0.72 with it (-16%), 0.71 and 0.58 s.

**The cache is not built unless asked for** (`APKSIM_TEST_AOT=N`). On its own it is worth 5-16%, mostly under the 15%
this work asked of it, and a suite is over before it pays: the whole suite, 885 processes with `--isolate -j 8` on a Mac busy
with other work (load 40-60, one run each), took 1,144 CPU-s while building its cache, 1,105 without one and 1,007 in the run
after it (whose first ~45 s still had none). The build shares the cores the suite fills, at background priority: 131 s
there, 13-20 s on a free Mac. Every run gave the same result for each of the 887 tests. The first processes of a suite in its own order are also much alike
(the first 49 were all plain tests, and a cache of their classes had none of Compose's): a list is kept per test class.

**Measured and not kept:** an archive of every class any sampled test used (13.8k) was no better than of those one process in
twenty did; recording with many tests no better than with one (1.14 against 1.12 CPU-s), though one test beats a
recording that only boots (1.18); C1's thresholds doubled changed nothing, five times up cost 2-5% and 25 times up
20-25%; a 96 MB young generation changed nothing.

**Newer JDKs:** JDK 25 keeps method profiles in the cache (JEP 515), which help C2 decide, and test runs stop at C1. A
JDK 25.0.4 that was on the Mac took 0.88 and 1.46 CPU-s with its own framework cache and no pair's (building one failed:
it refuses classes the JDK 24 recording accepts), so nothing is gained by moving now. Compiled code in the cache (JEP
544, in JDK 28, due March 2027) is what would reach the part that is left, C1 and interpretation: measure it when it ships.

## Order

| Step | Size | Expected | Needs | Status |
|---|---|---|---|---|
| 0 Numbers in `stats`, `bench.py`, the gate | small | - | - | done but the gate's budgets (owner's call) |
| A1 BouncyCastle | small | -180 ms cold | - | done: -95 ms cold, -110 ms a test process |
| C3 Screenshot bitmap on demand | small | -6 to -16 MB | - | done |
| C1/A4 Resources mapped | small-medium | -17.5 MB, -40 ms cold | - | done: -17.4 MB of heap, -8 to -22 MB footprint (instances and standbys, the test app and a large app), launches not slower ("Resources mapped") |
| D1 Idle loop | medium | idle CPU ~0 | - | done: idle CPU -40 to -55%, not ~0 |
| B1 Constant call sites | medium | -150 to -250 ms cold, -15 to -25 MB | - | done: -290 ms cold, -65 ms warm, -35 to -50 MB, -34% suite CPU |
| A2 Font map | medium | -100 ms cold | B1 first (both touch start-up; measure apart) | done (2026-11-22): cached serialized map (~35 ms saved; 6/6 multi-locale pixel-identical; `-Dapksim.cachedFontMap=false`) |
| C4 Standbys give way, D2 idle GC | small each | 364 MB back under pressure; no mid-scroll stall | - | done (standby idle time by use left) |
| A3 Native load on a thread | medium, risky | -150 ms cold | A1, A2 | dropped: ~100 ms left, initializes classes outside the sandbox |
| B2 Jar rewrite | large | the rest of linking | B1 | done (2026-11-22): `FrameworkFlattener` flattens 297,642 / 306,820 (97%) `invokedynamic`, 7,024 `<clinit>`, 30,915 `$$robo$init` |
| E1 spike, then E2/E3 | large | app start-up no longer interpreted | B2 | not started: spikes of weeks each |
| A5 Install state in test runs | small | - | - | done: Conscrypt ahead, -115 ms cold, a test process 0.90 s |
| E4 Native resources mode | large | the table's parse at a cold start | a native runtime rebuild | not started; its memory came from C1 instead |
| Memory: cache in place, idle heap trim, malloc mode | medium | - | - | done: idle instance 350 → 191-214 MB, standby 350 → 189-226 MB; the Linux image idle 413 → 330 MB resident, 324 → 203 MB private (arm64) |
| Load-time sprint (B2 + DEX + URL overlap + C1 cold) | large | >=50% end-to-end | B1 | done (2026-11-22): 52.5 MB Home Assistant end-to-end 3,659 → 1,782 ms cold (-51.3%) / 1,590-1,650 ms warm (-55%); local cold 2,584 → 1,377 ms (-46.7%); idle footprint 195 → 151-153 MB (-42 MB) |

A1, C3, D1 and C1 are done. B1, A2 and A3 all change the cold path and should
land one at a time so the gate attributes each. Together, before the bets: cold ~1.83 → ~1.1-1.2 s, a test process
~1.55 → ~0.9 s before its first test, warm ~0.32 → ~0.27 s, an idle instance ~375 → ~300 MB, idle CPU near zero.

## Load-time optimizations, 2026-11-22: >50% end-to-end reduction on large APKs

Benchmarked on **Home Assistant Companion Android `2026.11.1`** (52.5 MB APK, 9 Deflated DEX / 68.4 MB uncompressed,
50,377 total classes, 5,808 translated for first frame, Compose + Hilt), M4 Pro, JDK 24.0.1:

| Scenario | Before | After | Change |
|---|---:|---:|---:|
| End-to-end GitHub URL — cold first-ever (`APKSIM_STANDBY=0`, fresh 52.5 MB DL + empty caches) | 3,659 ms | 1,782 ms | -51.3% |
| End-to-end GitHub URL — warm standby first-ever (default macOS `apksim <url>`, fresh DL + empty caches) | 3,659 ms | 1,590–1,650 ms | -54.9% to -56.5% |
| End-to-end GitHub URL — warm standby cached | 1,587 ms | 309–332 ms | -79% to -80% |
| Local cold first-ever (`APKSIM_STANDBY=0`, empty caches) | 2,584 ms (exit 3,713 ms) | 1,377 ms (exit 2,097 ms) | -46.7% (exit -43.5%) |
| Local cold cached (`APKSIM_STANDBY=0`) | 1,587 ms | 874 ms | -44.9% |
| Pure DEX translation (`translate-all.java`, 50,377 classes) | 2,467 ms | 1,966 ms | -20.3% |
| AOT training (`scripts/train.sh --headless`) | 10.46 s (110.6 MB) | 7.98 s (101.3 MB) | -24.6% (-9.3 MB) |
| Idle footprint (`composeapp`, 5 s after first frame) | 194–196 MB | 151–153 MB | -42 MB (-22%) |
| 120 fps (`composeapp` fling / GPU shader) | 117.2 / 120.0 fps | 117.2 / 119.9 fps | Identical (-26–42% CPU) |

What landed:
- **B2 offline framework jar flattening (`FrameworkFlattener`):** `scripts/build.sh` builds `work/runtime/android-all-flat.jar` (stamp-cached; `APKSIM_FLAT_FRAMEWORK=0` restores the stock jar), flattening 297,642 / 306,820 (97.0%) non-native unshadowed `invokedynamic` trampolines, 7,024 `<clinit>` trampolines, and 30,915 unshadowed-hierarchy `$$robo$init()` sites, and dropping `res/` from the classpath jar. `package-release.sh` and `docker/Dockerfile` strip duplicate `*.class` entries from `android-all-instrumented-*.jar` (+5.0 MB release tarball, -1.8 MB installed once `app.aot` is built).
- **C1 on cold launches after B2:** with 97% of framework `invokedynamic` chains flattened, `-XX:TieredStopAtLevel=1` on cold launches matches C2's 120 fps on flings and GPU shaders while saving ~200–350 ms cold boot, 26–55% CPU, and ~30–40 MB memory. Standbys keep full C2; `--jvm -XX:TieredStopAtLevel=4` opts back in.
- **Direct streaming DEX peephole & parallel DEX pipeline:** eliminated ASM `MethodNode` on normal launches (`computeParamAliases` + `StoreElideVisitor`), parallel off-heap direct-to-direct zlib DEX inflation with async background disk writes, lock-free per-class `inFlight` coordination, manifest-seeded + dependency-guided speculative pre-translation (cleared in `AppClasses.onFirstFrame()`), and parallelized `ClassCache.flush` hashing.
- **Parallel cold pre-init, binary AXML, cached font map & AOT:** direct binary `Axml.parse` visitor in `AppInfo` and `InstallState.frameworkProtection()`, concurrent cold pre-init threads (`AndroidTestEnvironment` + `SimKeyStore`, `SimRunner`/`Host` runner, metadata, `CppApkAssets.preload` for framework + app `resources.arsc`), serialized system font map cache stamped by `fonts.xml` + native dylib (`-Dapksim.cachedFontMap=false`; 6/6 multi-locale pixel-identical), and `train.sh` recording with `-Dapksim.classCache=false` + C1 so translator/ASM classes archive in `app.aot`.
- **Fast `ApkDownloader` + zero-reset overlapped URL launch:** `apksim <url>` supports `--header` / `--netrc` (headers handed over in a file Main deletes, never JVM arguments), uses native `/usr/bin/curl` HTTP/2 (or pure-Java 6-stream parallel ranged HTTP with `-Dapksim.noCurl=true`), sends every caller header and netrc credential to the first origin only (redirects followed hop by hop), LRU-caps `cache/downloads/` at 512 MB, and boots sandbox + `FastNativeLoader` inside `Host`'s `SimTestEnvironment.setUpApplicationState` while downloading.

## Test processes, 2026-12-20

How test processes (`--instrument`) share a machine: their JVM options, scheduling priority and exit. M4 Pro (8
performance and 4 efficiency cores), JDK 24, the test app; other sessions were working on the Mac, so arms were
interleaved and judged by CPU-seconds and instructions retired (`/usr/bin/time -l`), which the load moves least.

**Kept: no `System.gc()` when a configuration change recreates an activity** (`ActivityController`; running instances
have had none since #495, test runs kept Robolectric's). Each is a full stop-the-world collection, 90-340 ms late in a
long run. The test app's suite but seven slow classes, one process, 4 interleaved runs each:

| | CPU-s | instructions | wall | peak footprint |
|---|---|---|---|---|
| with the collection | 23.4-24.2 | 270-272 G | 27.3, 27.6 s | 1.22 GB |
| without | 20.8-21.0 | 234 G | 24.7, 24.8 s | 1.37-1.38 GB |

(Two holds of the lock, two runs of an arm in each; the walls are each hold's median.) The default build, after the
change, against `-Dapksim.recreateGc=true`: 22.1 against 25.6 CPU-s (medians of 2). It costs ~150 MB of peak memory in
a process that runs a whole suite. It matters less the shorter the process: `--shards 4`, whole suite, 38.9 against
39.3 CPU-s and 30.5 against 30.7 s (3 rounds), with 2.44 against 2.33 GB resident together. It also depends on how many
tests recreate an activity: the 31 upgrade and conformance classes (393 tests) in one process, 3 interleaved rounds,
took 144.0-145.2 G instructions against 153.5-156.0 G (7% fewer) and 16.0-17.8 against 17.4-20.6 CPU-s, and peaked at
712-723 against 598-609 MB; the wall, 36.8-38.2 against 38.1-45.7 s, is mostly waiting in these tests.

**Kept: a test run ends with `_exit`, not through the JVM's exit** (`Standby.leave`, `native/standby.c`). As it ends,
HotSpot gives threads that are in native code 30 tries of 10 ms to stop, and a looper waiting for messages never does
(`ConnectivityThread`, an app's HandlerThread): the process slept ~0.4 s after everything it had to write was written.
A small Java program shows the same: 17 ms from `halt` to gone, 441 ms with a thread blocked in a native read.
In groups of 10, whole suite, 81 processes did: 33 s of slot time a run, 0.0-0.2 s now. Nine classes (73
tests), `-j 4`, 4 interleaved rounds under a load of 27-105:

| | wall by round, before | wall by round, after | instructions, all rounds |
|---|---|---|---|
| `--isolate` | 44.7, 16.2, 15.4, 62.3 s | 36.9, 13.8, 13.0, 56.6 s | 2,980 and 2,978 G |
| `--isolate --group-size 10` | 15.6, 6.3, 5.3, 8.2 s | 6.2, 4.6, 4.1, 5.9 s | 708 and 706 G |

It is a wait, so it saves no work, only time on a slot; CPU-seconds were the same or a little higher (the other
processes run closer together). The whole suite in groups of 10 was too noisy to show it: after against before, 42.8
and 102.1, 42.5 and 49.5, 64.2 and 58.8, 60.6 and 50.8 s. Lost with the JVM's exit: exit handlers of native libraries (a
device kills the process, so they do not run there either), the JVM's performance data file (the next JVM to start
deletes it) and what the JVM prints or writes at the end, so the launcher keeps the JVM's exit
(`-Dapksim.quickExit=false`) for a run that records or creates a startup cache (`ApkAot`'s: with `_exit` JDK 24's
configuration had none of its 7,731 lines of resolved constants, and nothing would have said so) and for options of that kind (`-Xlog*`, `-XX:+Print*`, `-XX:+CITime`, `-XX:AOT*`, `-XX:+PerfDataSaveToFile`, `-XX:+DumpPerfMapAtExit`, JFR, agents),
given with `--jvm`, by apksim's own options (`--debug`, whose debugger is told that the program ended) or in
`JAVA_TOOL_OPTIONS`, `JDK_JAVA_OPTIONS` and `_JAVA_OPTIONS`. An explicit `--jvm -Dapksim.quickExit=` decides.
Workers (`--workers`) end with `_exit` as well, and so does a worker or pooled process that was given no test.
`scripts/exit-check.py` checks which exit a run takes. Not timed on Linux, where the same source is built.

Every test of the suite has the same result as with an unchanged build: in one process, with `--shards 4` and with
`--isolate -j 4 --group-size 10` (887 tests).

**Not kept.** JVM options, against a test run's (`-XX:TieredStopAtLevel=1 -XX:CICompilerCount=1 -Xmn64m -Xms80m
-XX:MetaspaceSize=32m -XX:ReservedCodeCacheSize=64m`), a process of one class (4 tests, ~3 CPU-s, 4-7 runs an arm)
unless it says otherwise:

- `-XX:MetaspaceSize=128m -XX:ReservedCodeCacheSize=240m` (no collections for a full Metaspace or code cache; a long
  run has 4 of them, ~0.6 s in all): 0.5-4% fewer instructions, and no difference in CPU-seconds beyond the spread in a
  process per test or groups of 10, at `-j 4` and `-j 8` (3-5 rounds), nor in one long process (25.8 against 25.9
  CPU-s, +100 MB). `-XX:SweeperThreshold=30 -XX:MetaspaceSize=64m`, which keeps the code cache's size, with the change
  above: 20.5-20.7 against 20.9-21.0 CPU-s in one long process for 220 MB more resident, and nothing in groups of 10
  (8 rounds).
- The young generation: `-Xmn32m` saves ~28 MB a process and no CPU; `-Xmn96m` and `-Xmn128m` save none either (also not in
  one long process) and take 23-66 MB more.
- Compiling less: `-XX:CompileThresholdScaling=2`, `5` and `10` took 3.37, 3.51 and 3.71 CPU-s against 3.26, and 2.6, 3.0 and
  3.3 s against 2.5: the interpreter costs more than C1 does. `0.5`: more instructions (19.6 against 18.9 G).
- `-XX:C1MaxInlineLevel=0` and `1`, `-XX:C1MaxInlineSize=15`, `-XX:-UseLoopInvariantCodeMotion`,
  `-XX:TieredCompileTaskTimeout=5`, `-XX:CICompilerCount=2`, `-XX:Tier3LoadFeedback=1`, `-XX:-UsePerfData`,
  `-XX:SoftRefLRUPolicyMSPerMB=1000`, `MallocSpaceEfficient=0`: all within the spread.
- Pool processes at a lower priority until they get a test: slower (test-pool.md, with Linux's rules).
