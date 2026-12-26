---
description: "Measured launch times, idle memory and frame rates for apksim on an Apple Silicon Mac beside the stock Android emulator, and how to profile your own app."
title: "Performance: launch time, memory, frame rate"
---

<div class="page-hero" markdown>

# Performance: launch time, memory and frame rate

<p class="sim-lead">Benchmarked on an Apple Silicon M4 Pro (24 GB) using <code>scripts/bench.py</code> — median of 5 runs from pressing Enter to the app's first rendered frame.</p>

</div>

<div class="stat-strip">
<div class="stat-card">
<div class="stat-value">0.20 s</div>
<div class="stat-label">Warm first frame</div>
<div class="stat-note">Small Compose app (0.36 s large R8 app)</div>
</div>
<div class="stat-card">
<div class="stat-value">10 ms</div>
<div class="stat-label">Window open</div>
<div class="stat-note">Handed off to a pre-booted standby JVM</div>
</div>
<div class="stat-card">
<div class="stat-value">~70 MB</div>
<div class="stat-label">Idle footprint</div>
<div class="stat-note">vs. 3–4 GB for one Android emulator VM</div>
</div>
<div class="stat-card">
<div class="stat-value">117–120 fps</div>
<div class="stat-label">Display vsync</div>
<div class="stat-note">Normal UI, AGSL shaders, and sheet animations</div>
</div>
</div>

## Launch time &amp; memory

| Target | Window open | Warm first frame | Cold first frame | Idle memory |
|---|---|---|---|---|
| **apksim** — small Compose app | 0.01 s | 0.20 s | 1.15 s | ~70 MB |
| **apksim** — large app (R8 release, 12 MB DEX, SQLite & WebRTC) | 0.01 s | 0.36 s | 1.5 s | ~185–245 MB |
| **apksim** — large app (179 MB debug APK) | 0.01 s | 0.48 s | 1.6 s | — |
| **Stock emulator** — Quick Boot snapshot | — | — | 8.3–9.0 s | 3–4 GB |
| **Stock emulator** — full boot | — | — | 18 s | 3.3–4 GB |

- **Warm launch** (default): the launcher hands the APK to a background standby JVM that has already booted the Android framework — similar to Android's zygote.
- **Cold launch** (`APKSIM_STANDBY=0`, `--debug`, or `--instrument`): starts a fresh JVM from the trained AOT cache.
- **Per-APK startup cache:** after an APK's first cold launch, apksim builds a second AOT cache for that APK in the background (`cache/cds/`), holding its startup classes, so later cold launches map them from shared file pages, with less private memory and a faster first frame. These training launches use temporary app data separate from your saved slots. `--debug`, `--jvm` and warm launches do not use it, and test runs use one of their own only when `APKSIM_TEST_AOT` asked for it; `APKSIM_APK_AOT=0` turns it off.
- **A busy Mac:** the Android main thread, the HWUI render thread and the JVM's VM thread run at a foreground app's priority, headless too (not on Linux, in `--instrument` runs or with `-Dapksim.noBoost=true`). With 24 busy processes on 12 cores, the test app's warm first frame took 428 ms, where it took 1442 ms before; a Wikipedia client's took about 1.15 s, where it took 3.9 s. The quiet times were 359 ms and 0.99 s, measured with other builds running. Measure it with `scripts/bench.py N APK --warm --headless --load cores,2x`.
- **Apps the cache was not trained on:** the seven corpus apps that reach a first frame launch warm in 150–520 ms (a Wikipedia client 480 ms, down from 1.0 s; a keyboard app 239 ms, down from 771 ms).
- **Memory:** since 0.92.0 a warm test app holds about 70 MB idle and its waiting standby about 45 MB (113 MB combined, down from 215 MB in 0.91.0 and 354 MB in 0.88.0); a cold one idles at 58 MB, down from 123 MB (`bench.py 5 --mem`, after the idle trim). Much of it came from loading less: system services, binder interfaces and Bouncy Castle load on first use, and only the active language's framework resources are parsed. A standby unused for 10 minutes quits while less than a quarter of the Mac's memory is left. Native allocations are reported to the collector, so a list that makes a bitmap per row peaked near 0.5 GB where it reached 2.6–8.5 GB before. CI fails a pull request that raises the idle footprint by more than about 5%.
- **Memory in use:** 0.96.0 holds about a third less while an app draws. The test app's animated shader screen went from 273 to 187 MB, its bitmap screen from 190 to 128 MB, and the peak during a cold launch from 152 to 112 MB, at the same 120 fps (medians of six interleaved headless rounds). Its smaller Java heap made warm launches slower; 0.97.0 takes that back for a few megabytes: against 0.96.0 a warm launch is about 15 ms faster for the test app and 45 ms for a large app, and those screens hold 3 to 6 MB more.
- **Linux container (arm64):** ~330 MB resident idle; 4,107 device tests finish in 8.3 min in Docker vs. 4.7 min on Mac and ~19 min on two CI emulators.

Launch time and memory measured against droidsim, the preview simulator in Google's Android CLI, are on [apksim vs. Google's droidsim](apksim-vs-droidsim.md#side-by-side).

## Why it stays fast &amp; lean

<div class="sim-cards" markdown>
<div class="sim-card" markdown>
<div class="sim-card-label">Startup</div>
**AOT cache + standby JVM**

The JVM AOT cache stores the Android framework ahead of time, framework calls bind directly to shadows, and a standby JVM pre-boots in the background so your next launch starts in ~10 ms.
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Rendering</div>
**120 Hz Metal &amp; VideoToolbox**

Frames pace to the display's vsync. AGSL shaders and Compose layer effects run on Metal compute, scaled bitmaps are cached via native CPU bilinear resampling (avoiding Metal initialisation for bitmap-only screens), and H.264/HEVC/VP9 decode on VideoToolbox. HWUI rasterises on one CPU core (~6–7 ms on heavy full-screen frames; occasional misses land at 9–12 ms rather than dropping).
</div>
<div class="sim-card" markdown>
<div class="sim-card-label">Memory</div>
**Shared pages &amp; idle heap trim**

The AOT cache maps at a fixed address so ~60 MB of read-only metadata stays shared across processes, resource tables are memory-mapped, framework services load on first use, unused Java heap pages return to the OS after 3 seconds idle (and freed Tenured tail pages after full collections during active use), and Metal shader pools release on idle.
</div>
</div>

## Profiling your own app

- **Startup breakdown:** pass `--jvm -Dapksim.timing=verbose` to print per-stage launch timings.
- **Frame cost:** send `frames`, `fps`, or `shaders` over the [control channel](automation.md) to inspect frame-interval percentiles, per-stage draw cost, and GPU vs. CPU shader execution.
- **Scale headless fleets:** cap frame rate with `--max-fps 30` (or disable decoding with `--video blank` / `--audio mute`) when running dozens of instances in parallel. See [Parallel runs](parallel.md).
