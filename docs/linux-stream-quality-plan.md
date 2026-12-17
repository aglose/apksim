# Plan: Linux Docker stream quality for zero-install web onboarding (draft, 2026-12-13)

Status (2026-12-16): Phase 1 (1A #843, 1B #844) and Phase 2 (2B #846, 2A #849 + VP9 multi-codec) are done; the Phase 3 work selected after measurement has landed. Hosted deployment and validation on real user links remain to be confirmed.

**Goal:** make `apksim serve` running in the Linux Docker image look and feel close to a local `apksim beam` session on a Mac, so first-time users trying an app in a browser get crisp text, smooth motion, and instant startup without having to install the CLI first—and can then graduate to `apksim beam` (via `handoff` + `SlotPack`) when they want local 120 fps / adb.

## Why Linux Docker currently trails `apksim beam`

1. **5× lower default bitrate:** `Serve.java` defaults to `bitrateKbps = 4000` for `serve`, versus `BEAM_KBPS = 20_000` for `beam` (`runtime/src/main/java/dev/apksim/serve/Serve.java`), with no dynamic bitrate adaptation.
2. **OpenH264 Constrained Baseline vs. VideoToolbox High Profile:** `native/h264enc.m` encodes H.264 High Profile (`kVTProfileLevel_H264_High_AutoLevel`, CABAC, 8×8 transform, hardware RDO). `native/linux/h264enc_linux.c` uses software `libopenh264-7`, which only encodes Constrained Baseline (CAVLC, weaker motion estimation and rate control).
3. **Variable-frame-rate mismatch in `h264enc_linux.c`:** `h264enc_linux.c` configures `iRCMode = RC_BITRATE_MODE` with `fMaxFrameRate = 60` and `l->fFrameRate = 60`, even though `FrameStream` only encodes changed frames (VFR) and passes real timestamps (`pic.uiTimeStamp = micros / 1000`). OpenH264 budgets each frame as `bitrate / 60` (~8 KB at 4 Mbps) even during slow interactions or the two still-screen refinement passes (`FrameStream.REFINE_MS = 120`), starving keyframes and text sharpness.
4. **Slow single-threaded CPU encode and scalar YUV conversion:** `iMultipleThreadIdc = 1` (~17 ms median encode on x86_64 CI vs. ~5 ms on Mac VideoToolbox, `docs/serve.md`), and `toI420()` converts BGRA→I420 in a scalar C loop *inside* `GetPrimitiveArrayCritical`, blocking JVM GC during conversion.
5. **4:2:0 chroma subsampling + limited range:** softens 1 px colored UI text, icons, and thin borders—especially visible under Baseline OpenH264 at 4 Mbps.
6. **Transport, audio, startup, and CPU rendering gaps:**
   - WebSocket over TCP has head-of-line blocking on real internet links, triggering `Session.java` `dropToKey` and `Pacer` throttling.
   - Streamed audio is uncompressed Base64 16-bit PCM (~2 Mbps, `docs/serve.md`), competing with video.
   - `--warm-standby` defaulted to `0` on Linux (`Serve.java`), so cold onboarding sessions paid 1.1–10 s to first frame instead of ~0.35 s. Now on by default (Track 3C, PR 856: 516 → 222 ms arm64, 1689 → 697 ms amd64, test app, warm cache).
   - AGSL shaders, Compose `graphicsLayer` effects, and `GpuBitmaps` run on CPU Skia on Linux, limiting heavy screens to 1–10 fps before encoding even starts.
   - `viewport W H` (`FrameStream.target`) falls back to `k = 2` (2×2 box-average half resolution) whenever an embedded onboarding canvas renders below ~50% of device pixels.

## Quality and latency targets

Measure before/after with interleaved runs on the Linux Docker image (`linux/arm64` native and `linux/amd64`) using `scripts/serve-check.py` plus a new visual-quality check (PSNR/SSIM of settled UI text + scrolling frames against a `shot` PNG):

| Metric | Current Linux Docker baseline | Target (after Phase 1) | Target (after Phase 2) |
|---|---|---|---|
| Settled text / UI screen PSNR vs. `shot` | ~34–38 dB (4:2:0 Baseline) | **Lossless (∞ dB)** or ≥ 48 dB (4:4:4 still) | Lossless / 4:4:4 |
| Scrolling / drag encode time (phone 822×1782) | ~17 ms median | **≤ 8 ms** | **≤ 4–6 ms** (x264/VP9/HW) |
| Drag stream rate (phone) | ~51 fps | **≥ 60–75 fps** | **≥ 80–120 fps** |
| First frame in onboarding container | 1.1–10 s (cold) | **≤ 0.4 s** (the standby, on by default, + warm cache) | ≤ 0.4 s |
| Image size & license compliance (public image) | 565 MB, Apache 2.0 / BSD / LGPL | Keep public image GPL-free; ≤ +20 MB | GPL encoders opt-in / SaaS-only |

---

## Phase 1: Quick wins (no infra changes, highest visual ROI)

Split into two small, independent PRs so each can be built and verified in a single short session.

### 1A. Fix OpenH264 encoding, rate control, and YUV conversion on Linux
**Status: done (#843).** What was built differs from the list below, which is kept as the plan was written. OpenH264 now uses its camera preset (scene-change and background detection off) instead of screen content. The screen preset took 9-12 ms a phone frame, held the rate near 2-3 Mbps whatever `--bitrate` said, and sent IDRs nobody asked for. The camera preset takes 1.6-2.5 ms (about 3 ms on amd64 under Rosetta), and a new screen takes 6 ms instead of 24-53. Each frame's budget follows the measured gap between frames (0.5-3x `--bitrate`). The layer peak is set at open to 6x, because `ENCODER_OPTION_MAX_BITRATE` does not raise it; if the encoder refuses it, it reopens without one. BGRA->I420 is vectorized at -O3: 0.24 ms instead of 1.44, with identical output. `native/linux/h264enc_bench.c` replays recorded frames, and its self-test runs in the image's build stage. At 4000 kbps, luma PSNR settles at 52.9/50.2 dB on the test app's lists (was 47.6/45.1) and at 42.2 dB after a new screen (was 38.4). End to end, the median encode on the arm64 image fell from about 10.6 to 2.5 ms. The plan's `RC_TIMESTAMP_MODE`, HIGH complexity, AQ, LTR, threads, and libyuv/swscale were measured and rejected; the numbers are in docs/internals/serve-and-beam.md "Linux encoder". `--bitrate` stays at 4000. Linux test movies (`Mp4Recorder`, same encoder) are now about 2.3x larger and sharper while moving.

**Files:** `native/linux/h264enc_linux.c`, `docker/Dockerfile`, `runtime/src/main/java/dev/apksim/serve/Serve.java` (optional default or docs)

1. **Fix VFR rate control in `h264enc_linux.c`:**
   - Switch `p.iRCMode` from `RC_BITRATE_MODE` to `RC_TIMESTAMP_MODE` (or benchmark `RC_QUALITY_MODE` / `RC_BUFFERBASED_MODE` with `p.iMinQp = 16`, `p.iMaxQp = 34`) so `pic.uiTimeStamp` drives bit allocation instead of a fixed 1/60 s budget.
   - Set `p.iComplexityMode = HIGH_COMPLEXITY`, `p.bEnableAdaptiveQuant = true`, `p.bEnableBackgroundDetection = true`, `p.bEnableLongTermReference = true`, `p.bEnableSceneChangeDetect = true`, and widen `l->iMaxSpatialBitrate = kbps * 3000` (or `4000`) for clean keyframes and scrolls.
   - Verify with OpenH264 that `ForceIntraFrame` keyframes and `FrameStream` refinement passes now actually improve PSNR on still text.
2. **Speed up BGRA→I420 conversion and remove GC pinning:**
   - Replace the scalar `toI420` loop inside `GetPrimitiveArrayCritical` with SIMD conversion: either link `libswscale` (already compiled in `docker/Dockerfile`'s build stage with private symbols) or `libyuv` (`libyuv-dev`, BSD-3-Clause), copying out of the Java array (or converting row chunks) so GC is not pinned across a full frame.
3. **Test multi-threaded encoding:**
   - Benchmark `p.iMultipleThreadIdc = 2` and `4` (with `SM_FIXEDSLCNUM_SLICE` or `SM_AUTO_SLICE` as required by OpenH264) against `1` for encode latency vs. compression efficiency on 2–4 CPU containers.
   - Keep `iMultipleThreadIdc` bounded (e.g., `min(4, cores/2)`) so multi-session containers don't thrash threads.
4. **Bitrate headroom:**
   - Keep `--bitrate` configurable; evaluate raising the default for `serve` (e.g., 6000–8000 kbps) or documenting recommended onboarding flags (`--bitrate 10000`; the standby is on by default).

**Verification:**
- Build Linux image (`scripts/docker-build.sh`), run `scripts/serve-check.py --h264 required` and compare encode ms, fps, frame KB, and settled-frame PSNR vs. `shot` PNG before/after.
- Verify no new exported symbols or GPL dependencies (`ldd` / `nm`).

---

### 1B. Crisp RGB still-frame "settle" upgrade
**Status: done (#844).** A page that decodes H.264 asks with `still=1` (`?still=0` turns it off), and serve sends `stream Q h264 KBPS still bars`. After the second refinement of a settled screen, `FrameStream.Stills` sends the same pixels, cropped to the video's even size, as an opaque PNG flagged 2. It is encoded on its own thread (nice 10 on Linux) and dropped if an H.264 frame went out meanwhile. It is never queued behind video, never touches `dropToKey`/`needKey`, and stays out of the pacer. The page draws it only when no newer video frame came (waiting at most 150 ms for a decoder that holds an older frame). PNG, not WebP: Skia's lossless WebP was larger on every screen (Home/Settings/Trips 128/113/91 KB as PNG against 160/142/148 KB), and lossy WebP is 4:2:0. Encoding takes 24-45 ms on the Mac and 31-45 ms in the arm64 image. The settled screen equals `shot` pixel for pixel on the Mac and on Linux; H.264 alone gave 42-50 dB (VideoToolbox) and 38-39 dB (OpenH264) at 4 Mbps. `viewport` k=2 is unchanged: it applies only at half size or less. Checks: `scripts/still-frame-check.py` (in ci-smoke), serve-check's `check_still`, share-check, and `scripts/still-page-check.py` (Chrome, run by hand). Not done: stills on JPEG streams.

**Files:** `runtime/src/main/java/dev/apksim/FrameStream.java`, `runtime/src/main/java/dev/apksim/Control.java`, `runtime/src/main/java/dev/apksim/serve/Session.java`, `runtime/src/main/java/dev/apksim/serve/Viewers.java`, `runtime/src/main/resources/dev/apksim/serve/serve.html`, `runtime/src/main/resources/dev/apksim/serve/compare.html`

**Idea:** Keep H.264 for motion/scrolling, and ~120 ms after the screen stops changing (replacing or following `REFINES` in `FrameStream`), send **one full-RGB 4:4:4 still frame** (lossless WebP or high-Q WebP / PNG) so settled UI text, icons, and colored 1 px lines snap to exact native-window sharpness.

1. **Wire protocol (backwards-compatible):**
   - Client opts in via `/ws?...&codec=h264&still=webp` (or negotiated automatically by `serve.html`/`compare.html`; omitted by older clients and existing scripts unless requested).
   - `Control.java` / `FrameStream.serve` accepts an optional `still` token on the `stream` command.
   - Reuse the existing flag byte at offset 20 of H.264 frames (`FrameStream.java:466`):
     - `0` = H.264 delta
     - `1` = H.264 keyframe (IDR + SPS/PPS)
     - `2` = still-frame WebP image (`Bitmap.CompressFormat.WEBP_LOSSLESS` or `WEBP_LOSSY` Q95; benchmark size and encode time in Robolectric's Skia on Linux, fallback to PNG if needed).
2. **DPB & flow-control safety:**
   - In `Session.java`: a `flag == 2` frame is **independent of the H.264 delta chain**. Dropping it when a tab is behind or when a new motion frame arrives must never set `dropToKey` or ask for an H.264 keyframe.
   - In `Viewers.java`: strip `flag == 2` frames for viewers that did not opt into `still`, and never let a dropped `flag == 2` frame trigger a viewer keyframe request.
3. **Browser rendering (`serve.html`, `compare.html`):**
   - In `onVideo`, when `flag === 2`, decode via `createImageBitmap(new Blob([data], { type: "image/webp" }))` and draw through `present(...)` **without** passing it to `VideoDecoder` or touching `needKey`.
   - Guard against out-of-order races: stamp each frame with a monotonic sequence number so an async `createImageBitmap` never overwrites a newer H.264 motion frame that arrived while WebP was decoding.
4. **Viewport downscaling safeguard for embedded onboarding:**
   - Check how embedded onboarding frames behave with `FrameStream.target` (`k = 2` at ≤ 50% scale). Consider raising the threshold or allowing `?viewport=full` (sends `viewport 0 0`) so small onboarding panes never degrade text with a 2×2 box filter.

**Verification:**
- Unit/integration check in `scripts/serve-check.py` (or a dedicated `scripts/still-frame-check.py`): verify `flag == 2` arrives after settle, PSNR against `shot` is ∞ (lossless) or ≥ 48 dB, motion resumes smoothly with H.264 deltas (no extra IDR), and legacy clients without `still` never receive `flag == 2`.
- Confirm `scripts/share-check.py` and `scripts/check-pacer.sh` remain green.

---

## Phase 2: Next-generation Linux encoder + adaptive bitrate (smooth high-quality motion)

Once Phase 1 makes still screens razor-sharp, Phase 2 upgrades motion, scrolling, and animations to match `beam`.

### 2A. Pluggable Linux encoder backends in `libh264enc.so` (or `libvideoenc.so`)
**Status: done (#849 + VP9 multi-codec PR).** H.264 backend vtable (`native/linux/h264enc_backend.h`) + opt-in `libx264` High Profile (`native/linux/h264enc_x264.c`, `--build-arg ENABLE_X264=1`, `APKSIM_H264_ENCODER=auto|x264|openh264`), plus BSD `libvpx` VP9 (`native/linux/vp9enc_linux.c`, `libvp9enc.so`, `Vp9Encoder`, `VideoEncoder`) in the public image with WebCodecs multi-codec negotiation (`codec=vp9,h264` → `c vp9`/`c h264`/`c jpeg`, `--codec auto|vp9|h264|jpeg`). Hardware NVENC/VA-API and AV1 remain future options if needed.

Refactor `native/linux/h264enc_linux.c` behind a tiny internal vtable (`open / encode / reconfigureBitrate / close`) so the best available encoder is chosen at runtime via `dlopen` (or `--encoder auto|nvenc|vaapi|x264|vp9|av1|openh264`):

1. **Hardware encoding (best for hosted GPU nodes — VideoToolbox parity):**
   - **NVENC** (`libnvidia-encode.so.1` via `dlopen`, zero build-time proprietary SDK redistribution required if headers are minimal/loaded dynamically, or via FFmpeg) and **VA-API** (`libva.so.2`, MIT) for Intel QSV / AMD GPUs.
   - Target: H.264 High / HEVC / AV1 in **2–4 ms**, 60–120 fps, minimal CPU per session.
2. **High-quality software encoders (for CPU-only Docker containers):**
   - **Public Apache-2.0 image (BSD/MIT only):**
     - **VP9 (`libvpx`, BSD-3-Clause)** — supports **Profile 1 (4:4:4 chroma)** + CQ mode + multi-threaded tile/row encoding, hardware-decoded by Chrome/Safari/Firefox via WebCodecs.
     - **AV1 (`libaom` realtime with `AOM_TUNE_CONTENT = AOM_CONTENT_SCREEN`, BSD-2-Clause, or `SVT-AV1`)** — built-in Screen Content Coding (Palette Mode + Intra Block Copy) excels at mobile UI scrolling at low bitrates. Benchmark encode ms on 2–4 cores before making default.
   - **Self-hosted / SaaS image opt-in (`--build-arg ENABLE_X264=1`):**
     - **`libx264`** (`High` or `High 4:4:4`, `-preset superfast`, `-tune zerolatency`, CRF 18–22 + VBV maxrate). Kept strictly **out** of the public Apache-2.0 image because `libx264` is GPL, while cleanly usable in private server-side SaaS deployments.
3. **WebCodecs multi-codec negotiation (`serve.html`, `Session.java`, `Control.java`):**
   - Page probes `VideoDecoder.isConfigSupported` for `av01`, `vp09`, `avc1` (High & 4:4:4) and sends its ranked list (e.g., `codecs=vp9-444,h264-444,av1,h264`).
   - Instance picks the best encoder it has that the browser decodes and answers `c <codec>` (keeping `c h264` / `c jpeg` compatibility).

### 2B. Adaptive bitrate & dynamic quality (CRF + VBV)
**Status: live + adaptive bitrate done; CRF/CQ + VBV stays for Phase 2A's encoders.** Added `H264Encoder.setBitrate(int kbps)` (`nativeSetBitrate` in `native/h264enc.m` and `native/linux/h264enc_linux.c`, updating bitrate in place with no keyframe), the `bitrate KBPS` stream control line in `FrameStream`, and `dev.apksim.serve.BitrateAdaptor` (ladder 1000..16000 kbps, active on `serve` when `--bitrate` is not pinned; tested by `scripts/check-bitrate.sh` in CI; reported as `bitrateKbps` in `s` stats).

**Files:** `runtime/src/main/java/dev/apksim/serve/Session.java`, `runtime/src/main/java/dev/apksim/serve/Pacer.java`, `runtime/src/main/java/dev/apksim/FrameStream.java`, `native/h264enc.m`, `native/linux/h264enc_linux.c`

- Add a `bitrate KBPS` stream control line (just like `pace MS` and `viewport W H`) that updates the encoder's target/maxrate live without closing/reopening the session.
- Drive it from `Session`'s existing `pingRttMs`, `ackRttMs`, `inFlightBytes`, and `Pacer` events:
  - Fast links (low RTT, zero `keyDrops`): ramp up to **12–20 Mbps** (matching `beam`).
  - Congested links: reduce bitrate first *before* `Pacer` slashes FPS, so motion stays smooth and responsive instead of stuttering.
- Prefer CRF/CQ + VBV maxrate where supported so static/simple screens naturally use <500 kbps without wasting egress bandwidth.

---

## Phase 3: Internet transport, Opus audio, and Linux GPU rendering

Larger architectural tracks—only pursue as needed once Phase 1 & 2 are measured in production onboarding.

### 3A. Opus audio streaming (`libopus`, BSD-3-Clause)
**Status.** Shipped in #852. Browsers that can decode Opus request it. Other browsers keep PCM.

- Replace Base64 16-bit PCM (`u PRESENTED_US ...`, ~2 Mbps) with Opus (~48–96 kbps) decoded in the browser via WebCodecs `AudioDecoder` (falling back to PCM if unsupported).
- Prevents enabling sound from saturating user links and starving video frames.

### 3B. WebRTC / WebTransport media path for internet users
**Status.** Measured in #854. #855 tuned the WebSocket window and pacer. WebRTC/WebTransport is deferred pending evidence from production links. At 150 ms RTT with 1–2% loss, TCP can still stall for hundreds of milliseconds (docs/internals/serve-and-beam.md, “Internet links and warm standbys on Linux”).

- Over lossy public internet connections, WebSocket (TCP) head-of-line blocking stalls frames and triggers `dropToKey`.
- Add an optional **WebRTC** (or **WebTransport**) transport for the video/audio stream (e.g., via a lightweight Go/Pion or C++ `libdatachannel` sidecar, or native bridge) with GCC congestion control and NACK/PLI recovery, while keeping WebSocket for control/input and local `beam`.

### 3C. Linux GPU rendering & ARM64 deployment
**Status.** Measured in #854. #856 enables a warm standby by default for Linux `serve` when memory permits. The arm64 test app reached first frame in 222 ms with a warm cache. This does not establish hosted cold-start times. Native ARM64 deployment and GPU acceleration are separate work.

- Deploy hosted onboarding pods on **native `linux/arm64`** (Graviton/Ampere) rather than x86_64 emulation, with the default warm standby and a shared read-only pre-warmed class cache (`/opt/apksim/work/cache/classes:ro`; the rest of `work/cache` must stay writable).
- For shader/bitmap-heavy showcase apps, investigate Linux GPU acceleration for `AgslTranslator`, `GpuRenderNode`, and `GpuBitmaps` (or align with `docs/gaps-plan.md` Track B if HWUI moves to a GPU pipeline).

### 3D. Seamless onboarding-to-`beam` handoff UX
**Status.** Shipped in #853. Enable `--allow-beam --offer-install` to show eligible Mac visitors the install commands and offer to move their session with its data. Installation still requires the visitor to run the commands.

- Keep the existing `handoff` + `SlotPack` transfer prominent in the web onboarding UI: once a user experiences an instant, crisp cloud session and wants local 120 fps / adb / offline use, offer a one-click "Continue on your Mac with `apksim beam`" flow that preserves their app state.

---

## Bookkeeping & constraints (per `AGENTS.md`)

- **Licensing:** keep the public Apache-2.0 image free of GPL libraries (`THIRD-PARTY-NOTICES.md`); document any new BSD/MIT libraries (`libyuv`, `libvpx`, `libaom`, `libopus`, `libva`) there.
- **Launch options:** any new CLI flag (`--encoder`, `--still`, etc.) gets a row in `scripts/launch-options.tsv` (`check-launch-options.py`).
- **Docs site:** if this plan is committed, add `linux-stream-quality-plan.md` to `DOCS_HIDDEN` in `scripts/docs-site.py`, and update `docs/serve.md`, `docs/linux-docker.md`, and `docs/internals/serve-and-beam.md` as each phase lands.
- **Observer & CI gates:** keep `scripts/ci-smoke.sh`, `scripts/check-pacer.sh`, `scripts/serve-check.py`, `scripts/share-check.py`, and `scripts/startup-gate` green; every Java change requires `scripts/build.sh && scripts/train.sh`.
- **Worktrees & review:** build each phase on a branch in its own worktree and run the `pr-reviewer` pass before merging.
