# Rendering: HWUI, AGSL on Metal, GPU bitmaps, GLES

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Optional DEX interpreter

`SoftwareEgl` owns context and surface lifetimes on both renderers. On macOS with JDK 22+
`Angle` can draw into an ANGLE Metal pbuffer and read it back on swap. `gles.txt` describes
function arguments for Java and translated ARM64 callers. The launcher grants the sandbox
read access to the two selected libraries. An explicit library directory skips warm handoff.
`GlesTest` compares ten scenes, including two attributes sharing a buffer at different offsets, with software when ANGLE is available. Run it with the
argument `open` in a fresh JVM to check fallback without loading ANGLE. The `renderer` command
reads a published status string while ANGLE initializes. Waiting for its initialization lock on
the app thread tripped the five-second watchdog in a packaged GL frame fixture.

Validate a swap under the display lock before waiting for GPU readback. The current binding
keeps the pixels alive while the lock is released. Destroying the surface during that wait
lets the admitted swap post once, skips resizing and rebinding it, and rejects the next swap
with `EGL_BAD_SURFACE`. Reading back before validation lost a frame and made the concurrent
destroy case in `NativeEglTest` depend on scheduling.

The attached `WinRoot` also implements AttachedSurfaceControl. Rotation hints update before layout
callbacks read the new dimensions. A non-modal panel watching outside touches gets one event on
the initial press, even for a hole in its custom region.
WindowsTest covers attachment, transform listeners, input token lifetime and touch regions.
SurfaceMovieTest checks child clipping. The software compositor declines arbitrary layer transactions.

`PhoneWindow` measures a floating window's frame and content with MATCH_PARENT. A wrapping
window still measures them with AT_MOST. An exact height gives the content the space below
the title, including after a resize. Replacing the background also replaces its padding.
Before, a 400 by 300 dialog with a plain background kept the theme's 32 px inset and a
one-line button was only 38 px tall. The window got the tap at its centre but the button
missed it. `WindowsTest` changes the background and height after show. `WindowsUpgradeTest`
checks positions, pixels, outside touches and passing touches through a non-touchable window.

`Drawing.beginDraw` clears the current draw request before `computeScroll`. Clearing it
in `Widget.draw` lost a request made by the callback for the next frame and stopped a
number wheel after one step of its animation. `MovieFramesTest` checks both a full and
a partial traversal with and without recording. `ViewsUpgradeTest` checks the wheel,
Home and End in a list, the live region in an accessibility node and a soft hyphen at a
line break. `TextLayouts` measures the hyphen `PaintText` draws, including the fallback
to a hyphen-minus when the font lacks U+2010.

`GuestGraphics` connects View drawing to guest DEX callbacks. `GuestCanvas` supplies a Java2D software
canvas translated into view coordinates, including during a custom group's `super.dispatchDraw`.
TextureView uses a premultiplied ARGB buffer and calls the app's surface listener after layout, on resize,
post and detach. The first draw and screenshots rasterize immediately. Headless traversal keeps drawing commands
without allocating a window-sized raster per view. ObjectAnimator advances float properties from the framework clock.
The software path approximates elevation and normal blur masks with three moving averages on the shape's
alpha. It has no hardware RenderNode display lists or hardware layer effects. Y rotation uses orthographic
projection. A view with overlapping content, a layer or an effect fades as one image.
Otherwise `Drawing.paint` modulates each draw and restores the inherited alpha before the
next sibling. Read `hasOverlappingRendering` during traversal so playback needs no guest call.

`GuestCanvas` records a custom View or ViewGroup's `onDraw` commands during traversal.
`Windows.content` uses the command and bitmap limits of `MovieFrames` separately from test movies.
`PixelCopy` used to invoke `onDraw` again for clean children, exposing changes nobody had
invalidated. Window rasterization now plays those commands under the current transform.
A bitmap draw still runs the callback. Detach drops the list. Platform widgets with their
own drawing, oversized lists, nested child drawing in `onDraw` and drawables asking for
another frame use live drawing. Mutable bitmap and shader sources can still change.
`RenderingUpgradeTest` checks sibling invalidation, transform-only updates and both alpha
paths. `DrawingTest` covers repeated path stamps and an animated vector without a callback.

During dry traversal `GuestCanvas.nested` starts each view with its own viewport and scroll.
An ancestor clip used to make `getClipBounds` and `quickReject` omit content that could scroll
into sight without another `onDraw`. Playback applies ancestor clips and transforms.
`fade` records a relative alpha factor and restore reinstates the previous one, so a
non-overlapping child fades per draw even through a Picture or RenderNode. `MovieFramesTest`
checks a scrolled chart, an initially hidden chart, overlapping draws and an opaque sibling.

`GraphicsTest` in `scripts/art-check.py` launches the unmodified shadow and picture fixtures. It checks
pixels of all twelve cards, movement and reversal at fixed times, matching path and round rectangle
shadows, and a texture's colors before and after ticks, scrolling, removal, resize and bitmap capture.
It also drives dialog and keyboard steps. The tests use the fixture's software drawing branches.
The default engine's HWUI and partial-frame checks below remain separate.

`DeviceStateTest` checks that an activity and its dialogs share an activity token and each decor has
a distinct window token. Panels need the latter. A dialog may request the keyboard through its decor
before it opens. The request takes effect when its editor gains window focus. `Overlay` keeps a separate
parent for views in transition and propagates attachment with the host. A missing numeric animator
property logs a warning. Changing the name, target class or value type requires a fresh lookup.

### ART bitmap formats and color spaces

On ART, `Bitmaps.Pixels` stores premultiplied channels in the bitmap's color space. A Java2D
fill or image copy would bypass the destination format. `GuestCanvas` routes those draws
through coverage and blending for RGB_565, ALPHA_8, RGBA_F16 and wide targets. Quantize
565 and masks after each blend so the next draw sees the stored value. `Tones` converts
between RGB primaries without clipping the intermediate sRGB color. `getColor` reads the
bitmap's space and `getPixel` returns sRGB.

F16 keeps four half words per pixel alongside the eight-bit raster once it needs the extra
precision. Solid SRC and SRC_OVER draws use the half words directly, as do raw buffer and
JNI transfers, copies, crops and nearest-neighbor scaling. Bitmap sampling, other blend
modes and the GPU still use eight-bit channels. `BitmapTest` checks the raw words, negative
and extended values, sRGB red in Display P3, and ImageDecoder's opacity results.
`ArmNativeLibsTest` writes through a pixel lock. The bitmap precision, wide-gamut and
ImageDecoder cases in `RenderingUpgradeTest` exercise the same paths through an APK.

### Software ES 2 and 3

The ART engine reports ES 3.0 and accepts ES 2 and 3 contexts. Each side of a surface is limited to 4096 pixels.
Java EGL10 and EGL14 offer RGBA first and RGBX second. A caller taking one match keeps RGBA.
Choosers such as libGDX's can scan for exactly 8, 8, 8 and 0 bits. Both configs report 24 depth bits,
eight stencil bits and zero conformant bits. RGBX reports a 24-bit color buffer, so a request for
32 bits or for alpha excludes it. Surfaces and contexts retain their config ID across window resizes.
Both use the same RGBA storage, including alpha for readback and blending. `ArmGl` enumerates
only the backing RGBA config, even on a count-only query. `GraphicsTest` checks the Java filters
and IDs, `ArmNativeLibsTest` the native counts and `GlesTest.configsWithAndWithoutAlphaAreOffered`
the RGBX pbuffer and resized window.
`SoftwareEgl` keeps per-thread bindings. Java EGL14 and `ArmGl` use the same display and
exported IDs. Destroying an object drops its native reference, and the last terminate clears
the remaining exports except the display. EGL10 has its own display but shares the thread's error.
Its current-object queries wrap native and EGL14 bindings so a swap goes to the original display.
On that display, EGL10's no-context and no-surface handles translate to their EGL14 equivalents for unbinding.
A window surface retains its native window. The last disconnect restores its default geometry.
`--gles off` (`GuestGraphics.gles`) makes `eglGetDisplay` answer no display and no error, for Java and `ArmGl` alike. Everything
else then fails with `EGL_BAD_DISPLAY` or its Java stand-in.

`SoftwareTriangles` resolves a fragment program's terms once per draw (`Fragment`: which are constant, uniform, interpolated
or sampled) and hoists the edge equations out of the pixel loop. Rows of a triangle covering more than 32,768 pixels are
shared between the common pool's threads. Each row depends only on its own, so the picture is the same (`largeTriangles` in
`GraphicsTest`). A draw that samples its own target stays on one thread. A full window of 822x1782, best of 12 draws, M-series Mac:

| | Before | After | After, one thread |
|---|---:|---:|---:|
| Texture with blending | 179 ms | 14.5 ms | 77 ms |
| Vertex colors with depth | 50 ms | 4.5 ms | 22 ms |
| One color | 14.5 ms | 0.9 ms | 3.9 ms |

The output matched the old code's in 4,000 random draws (programs, blending, depth, stencil, culling, masks, perspective).
These contexts are what Linux, Windows, a Mac without ANGLE and `--renderer software` have. On the GPU: "ART on the GPU".

Window surfaces can post to a TextureView, standalone SurfaceTexture, ImageReader or ANativeWindow through `GuestSurface`.
The recordable window config matches even when the app omits the surface type. Java
`EGLExt.eglPresentationTimeANDROID` sets the window's timestamp in nanoseconds until changed.
Swaps deliver outside the display lock. `Textures` converts reader planes to RGBA, opaque RGBX,
RGB565 or NV21 for YUV_420_888 and snapshots the latest standalone texture frame. `updateTexImage` latches that
frame and timestamp on the attached context, with a vertical flip in the texture matrix.
Releasing a Surface, whatever it was made of, only lets go of its producer (issues 1768 and 1786, below). A texture ends
its producers when it is released, a view when it loses its surface and an ImageReader when it is closed.
A resize retires a locked canvas's buffer. Unlock discards that frame and the next lock uses the new size.
Unlock after the app released the Surface throws IllegalStateException. A local Parcel holds the
SurfaceTexture in its object table so each read can make an independent producer. A returned Surface
can be released on write. Reading into an existing Surface lets go of its previous producer.
Any other Surface (an ImageReader's, a SurfaceView's, a codec's input) has no texture to make a producer of: its copies
share the `GuestSurface`, and `release` on any of them only lets go of it (issue #1768: it ended the producer for all).
So does the release of a Surface no parcel has carried (issue 1786: that ended its producer, and with it a player's, a
codec's or a camera's picture). On a device it drops the Java object's reference to the native Surface, and who draws has
one of its own to the buffer queue (android-16.0.0_r1: `nativeRelease` in android_view_Surface.cpp,
`setVideoSurface` in android_media_MediaPlayer.cpp). A Surface that has let go has no producer: `lockCanvas`,
`unlockCanvasAndPost`, `setFrameRate` and `clearFrameRate` throw IllegalStateException.
- *A view's*: `Surfaces.Surface` keeps one `GuestSurface.Holder` (with one `SurfaceHolder` and one `Surface` object for
  the view's life) and allocates a fresh `GuestSurface` each time the surface comes up (issue 1830). Leaving its window,
  hiding the view or hiding its window ends that `GuestSurface` permanently and detaches `Surface.data`, so a codec,
  `MediaPlayer` (via `setSurface` or `setDisplay`), `MediaSync`, camera, `HardwareRenderer`, `ImageWriter`, EGL surface,
  `ANativeWindow` or parceled copy holding the earlier surface cannot draw into the next one. Resizing or changing format
  while valid keeps the same `GuestSurface` and reattaches `Surface.data` if the app had released it; until then the
  holder's `lockCanvas` gives null. `ImageWriter.producer` returns a fresh empty `Surface` when given an invalid one, and
  `Camera.Session` caches null outputs, so producers attached while the view has no surface do not latch onto a later one.
- *A canvas*: the lock is the `GuestSurface`'s, so a Surface that lets go while it holds a canvas drops that frame and
  the lock, and the others can draw. Not compared with a device, where the queue may stay connected. The app can draw on that canvas
  still; its unlock throws. With Metal its frame ends then, or when the canvas is garbage (`GpuFrame.endWith`): an open frame keeps its memory and
  the kept coverage of all the others (`GpuTest`, with a stand-in for the GPU).
- *Lifetime*: nothing counts references. What draws holds the `GuestSurface`, and a texture's list of its producers, for
  resizes and its end, is weak: one that nothing holds goes with the collector. A camera session lets go of its outputs when it closes.
  The `GuestSurface` has its consumer, so a codec that is still configured keeps an ImageReader that the app dropped; the default engine's does not.
- *What draws into one*: `ImageWriter`, `HardwareRenderer`, `MediaCodec`, `MediaPlayer`, `MediaSync`, `MediaRecorder`'s
  input, both camera APIs, EGL and `ANativeWindow` keep the producer they were given, so they go on when the app's own Surface lets go.
  Not done: when the consumer ends, a codec's frames go nowhere and it runs on, where a device's reports a fatal error (`queueToOutputSurface` in CCodecBufferChannel.cpp).
  New code that keeps a Surface does the same (`ImageWriter.producer` in the kit, else the `GuestSurface`), and does not
  read the `data` of the app's Surface again later: that is null by then.
- *Checks*: `SurfaceMovieTest` (the view, recreated surfaces across hide/detach/window-hide, the lock, the writer, the renderer, the players, `PixelCopy`, and that no producer stays), `GraphicsTest` (recreated EGL window), `ArmLibcTest` (recreated `ANativeWindow`) and `CameraTest` (recreated legacy/Camera2 preview).
This does not transfer a buffer queue to another process. `SurfaceProducerTest` covers these lifetimes.
An opaque TextureView reads the raw RGB channels even when the producer wrote zero alpha.

`ImageReader` exposes a PRIVATE frame as an RGBA hardware buffer with no CPU planes. Closing the
reader invalidates its acquired images. Each Java `HardwareBuffer` wrapper has an independent lifetime.
`HardwareBuffers` and `ArmBitmaps` share the guest allocation across JNI. Wrapping a sampled,
unprotected buffer in a bitmap takes an immutable copy. A native EGL image retains the buffer until
destroyed or the last display user terminates. `glEGLImageTargetTexture2DOES` snapshots the pixels
at bind time. Subsequent writes need a new bind. The copy accepts unprotected RGBA8, RGBX8, RGB8
and RGB565 up to 4096 pixels per side. Binding YUV gives `GL_INVALID_OPERATION` and preserves
the previous texture.

`ShaderDirectives` handles object macros and simple conditions on integers and defined names.
`SimpleShader` parses a subset of GLSL ES 1.00 and 3.00. Positions may be multiplied by mat4 uniforms.
The single vec2 texture coordinate can be scaled, offset and transformed by a mat4. Fragment colors
are sums of products of literals, uniforms, interpolated colors and texture samples. The parser caps
expressions at 64 terms including additions. Sampler arrays have up to 16 entries with constant indices.
`glGetActiveUniform` reports each array once. Its elements have consecutive locations. A draw selects
the 2D or external binding from each sampler's type and rejects conflicting types on one texture unit.
For Java and translated ARM64, `glGetActiveAttrib` enumerates the linked vertex inputs in declaration
order, independently of their bound locations. The software subset accepts vec2, vec3 and vec4 inputs
of size one. Like `glGetActiveUniform`, it reserves a byte for the terminator when space permits.
With no current context the ARM call leaves the caller's buffers untouched, even without ANGLE
(`NativeLoaderTest.missingImportsFailAsTheFunctionDoes`, `ArmNativeLibsTest`, `GraphicsTest`).
Unsupported expressions fail compilation. `SoftwareTriangles` keeps programs, buffers and textures
in a share group and vertex array state per context. It clips triangles,
strips and fans against six planes in homogeneous coordinates, divides by w and tests pixel
centers with a half-open edge rule. Depth, culling, blending, scissor and color masks apply
to the same top-down ARGB storage as clears and readback.

`GlFramebuffers` keeps separate read and draw bindings. Color renderbuffers have independent
RGBA8 surfaces per sample. A depth attachment supplies a separate plane for each. Clears,
scissoring and depth tests affect those planes. A nearest color blit averages the samples without
discarding them. The software path supports level-zero RGBA8 array layers for blits. Front and back stencil
operations use each sample's own value. An RGBA8 2D attachment shares the texture storage,
including one-level immutable storage. Framebuffer invalidation is a hint. Filtered blits remain
unsupported. `GlesTest` checks a second resolve after a depth-tested draw, and the native
fixture uploads a layer and scales it into the default framebuffer.

Array attachments identify the texture object and layer. Redefining an array replaces its storage.
An attached layer outside the new range makes the framebuffer incomplete until restored. Deletion
detaches the object from the bound read and draw framebuffers. Other framebuffers retain it through
name reuse. `GraphicsTest` checks replacement, removal, restoration and a blit from a retained layer.
`ArmGl` copies pixels to guest memory only when the read succeeds. `ArmNativeLibsTest` checks that
incomplete and multisampled framebuffers leave the destination intact and that an earlier GL error
does not prevent a later read.

`GraphicsTest` checks the Java bindings, clipping, readback, indexed textured draws, invalid
attributes, blending, depth, stencil, mixed samplers and texture release. `ArmJniTest` runs
`ArmNativeLibsTest` against the native entry points, including a pbuffer, a shared Java context,
a native window and an EGL image that outlives its caller's buffer reference.
`scripts/art-guest-check.py --graphics` runs the sample's Java and translated ARM64 checks headless.
The full classes skip eight checks on ART. Four in `GlesTest` require a Robolectric fingerprint.
Four in `NativeEglTest` look for an `apksim.*` property, which the guest JVM does not inherit.
`NativeActivityTest` also launches all four aliases of the no-DEX window fixture in the ARM64
interpreter. `Win.traverse` supplies the activity's measured size before focus. Each start gets
a new `GuestSurface` and a counted `ArmWindow` handle held through the destroy callback before stop.
The old surface stays disconnected through retained handles and independent Java wrappers.
The test reads pixels after software posts and swaps with a separate read pbuffer destroyed
from another thread, then checks the reverse direction across native EGL and EGL14.
The sample's `GlesTest.drawsATriangleIntoAPbuffer` needs `--allow-native --translate-arm64 --no-network`
on ART because it also reads the GL version from the APK's JNI library.

### ART on the GPU

`--renderer auto|metal|software` (`Gpu.choose`; user page: docs/art.md "Metal"). Needs a Mac, a JDK 22 or newer (`art/ffm`, called through
`java.lang.foreign`) and not `software`. The software canvas and `SoftwareTriangles` stay as fallback and as the reference of the tests.

**Canvas and AGSL.** `GuestCanvas` records into a `GpuFrame`, whose command list `native/artmetal.m` runs on `libartmetal.dylib`. `GpuCode` writes
the Metal programs, AGSL's included. In `auto` a window starts in software, since opening Metal would delay the first frame. After
eight more slow frames (over 6 ms) than quick ones while somebody watches, Metal is made ready on a thread and the window moves.
Thread CPU ms per frame at 822x1782, software and Metal, on a busy M4 Pro (`GpuBench`):

| | Software | Metal |
|---|---:|---:|
| Solid shapes | 10.4 | 2.3 |
| List | 48.8 | 12.8 |
| Faded layer | 70.6 | 2.6 |
| Photo | 44.9 | 2.1 |
| Gradient | 69.1 | 2.1 |
| Blurred list | 239 | 3.1 (GPU 16.6) |
| Graphics fixture | 13.5 | 6.2 |
| Compose app | 12.8 | 8.9 |

It is not better everywhere: the Compose app's median wall time was worse on Metal in that run (62.5 against 42.6 ms), and first frames were
slower in single busy runs (compose 3233 against 2960 ms, graphics fixture 1391 against 915). That is why `auto` waits.

**OpenGL ES.** `SoftwareEgl` keeps EGL for both kinds: handles, windows, pacing, errors. A context is on ANGLE (`Context.gpu`, `Gles`,
`art/ffm/Angle.java`) or in software, and so is its whole share group. `gles.txt` lists the 252 functions with a rule for each pointer; Java's
and ARM64's calls go through the same table. The library never sees an address of the guest: data is copied each way, a mapped buffer is a
copy, client arrays are copied at each draw. A surface is a pbuffer that a swap reads back, top row first. One lock covers all calls.

- This ANGLE has no robust access. Index buffers are checked here against the arrays' length; the range of a vertex *buffer* is not.
- Its pbuffers have no size until a first full draw, which lost scissored clears: an internal context clears each new one.
- External textures are 2D ones, with the shaders rewritten as `native/externaltex.c` does it: `#ifdef GL_OES_EGL_image_external`
  holds, and comments, macros, arrays and branches that are not compiled are told apart. The extension list is an allow list.
- `Angle.bindFramebuffer` and `hint` do what `native/msaaresolve.c` does for the emulator's ANGLE build, which loses multisampled
  framebuffers ("The emulator's ANGLE"). `GlesTest` (`declarations`, `multisampled`) has both, and so does the guest suite's "Java and ARM graphics".
  CI's Macs have no ANGLE and run all of these in software only, so run `art-check.py` with `APKSIM_TEST_ART_METAL=1` and that group on a Mac
  that has it after a change to `Angle`. The six of its 39 tests that failed here for want of these two passed in CI.
- Contexts are always ES 3.0, so an app that asked for 2 reads "OpenGL ES 3.0.0 (ANGLE ...)".
- ANGLE detaches a deleted texture by name, so with a reused name the older attachment goes too.
- Not translated: the types in `glGetActiveUniformsiv`, and external textures as framebuffer attachments.
- ANGLE is not in the release. `Gles.library` looks where `scripts/gles.sh` does.

Median ms of a frame at 822x1782 with the copy back (`GlesBench`, busy M4 Pro). At most 0.054% of pixels differed by more than 3 of 255,
and in `GlesTest`'s nine scenes none differed by more than 2. The footprint stayed at 259-263 MB over 1200 frames.

| | Software | GPU |
|---|---:|---:|
| Clear | 1.9 | 7.4 |
| Full-screen texture | 59.4 | 7.9 |
| Eight blended layers | 792 | 7.9 |
| 20,000 triangles | 704 | 38.7 |
| 300 draws | 674 | 22.5 |

The copy back is the floor of about 7 ms. Not done: handing the IOSurface to the window without it.

**Flutter** (`SoftwareEngines`). Skia draws right on ANGLE. Impeller's OpenGL ES backend starts too, but thin lines come out stippled: it
smooths edges only with `EXT_multisampled_render_to_texture`, which this ANGLE lacks. Three interleaved pairs in the sandbox, an animated
fixture: 2.4-2.8 frames a second in software and 3.6-4.4 on the GPU (the translated ARM64 code is the limit), first frame 1.9-2.8 s and
2.6-3.7 s, footprint 163-169 and 401-403 MB. So `auto` keeps software and `metal` takes the GPU. If ANGLE fails after Flutter has started
that way, Flutter gets a software context, which was not tried.

**Failures** for tests: `-Dapksim.art.gpuFail=open|compile|memory|submit` and `-Dapksim.art.glesFail=open|context|surface|lost`.
`-Dapksim.art.renderer=AUTO` gives the engine's unit tests the GPU; they are in software otherwise.
Checked headless only: no window was opened on Metal, and OpenGL ES was not tried on a warm standby.

### Vulkan for the ART engine

Feasible, not built. `scripts/art-vulkan-probe.sh` loads a Vulkan library directly, without a window, draws a triangle at 822x1782 and
reads it back. The emulator's two both drew it right on an M4 Pro (busy, outside the sandbox):

| | Vulkan | Device extensions | Ready | A frame |
|---|---|---:|---:|---:|
| MoltenVK | 1.1.323 | 128 | 595 ms | 0.39 ms |
| KosmicKrisp | 1.3.348 | 94 | 1603 ms | 0.47 ms |

Neither has geometry shaders or wide lines. Both have ETC2, ASTC and robust buffer access. So the driver is there, and the work is the bridge:

- **Structs.** Vulkan 1.1 has 165 functions and 176 structs, 121 of them with pointers, plus `pNext` chains; 1.3 has 215 functions. Guest pages are
  Java arrays (`ArmMemory`), so each struct must be copied deeply, both ways, by a table made from `vk.xml`. `gles.txt`'s approach
  carries over, its size does not.
- **Mapped memory.** Apps keep buffers mapped and write to them while the GPU reads. That needs guest pages that are native memory, or a
  copy of every mapped range at each submit and fence. This decides the design, so try it first.
- **Windows.** `VK_KHR_android_surface` and swapchains over `ANativeWindow`, and `AHardwareBuffer` import for video and camera.

Until then `ArmGl` answers `vkCreateInstance` with `VK_ERROR_INCOMPATIBLE_DRIVER`, which apps with an OpenGL ES path take as "use that".

### ART frame timing

`Framework`, `Loopers` and `FrameCallbacks` schedule in nanoseconds on the same monotonic clock
as guest System.nanoTime and ARM64 CLOCK_MONOTONIC. Ordinary Handler deadlines stay in uptime
milliseconds. The display reports 120 Hz even when `--max-fps` or `maxfps` caps redraws.
Rate changes reschedule pending Choreographer and animator ticks. Traversal follows the same
grid as Choreographer, and always follows a frame's callbacks, also when the draw before came late.
Waiting for instrumentation idle processes due work without forcing another
draw in the same frame. A held pre-draw waits for
the next frame. Interactive control can still redraw immediately. Only watched EGL windows
wait for the swap interval, outside the EGL lock. `FramePacingTest` and `LooperTest` exercise
the scheduling grid with a test clock. `-Dapksim.art.benchFrames=true` also samples live throughput.
`ArmNativeLibsTest` compares timestamps across Java, ARM64 and Choreographer.

On Windows with HotSpot 17–23, an 8 ms queue poll or park can take 15.6 ms. For waits
under 40 ms, `Pacing` uses steps of 1–9 ms with the finer timer of `Object.wait` (the main
loop) or `Thread.sleep` (EGL swaps and idle traversal). `Control.WindowsQueue` wakes the
main loop on both put and offer. It checks for queued work under the monitor before waiting
so an arrival between poll and wait cannot be lost. Long waits still block on the queue.
On Windows 10 x64, JDK 22, three alternating headless launches per build of `shadow-fixture`
gave 64.8 then 120.0 fps and p95 intervals of 15.6 then 9.0 ms (medians, `frames` after
700 ms then again after 3 s). These are guest UI frames. JDK 25 already kept pace.

## Code notes
- The host draws into its own surface. An ordinary hardware window has no valid ViewRootImpl surface on which to
  submit its frame commit callbacks. Before each main-looper hardware window's `dispatchOnDraw`,
  take its one-shot list on the main thread (matching `ViewRootImpl.performDraw()` calling
  `captureFrameCommitCallbacks()` before `draw()`). A pending callback forces a raster even in
  lazy mode, `flushRaster` passes `hw.takeCommits(roots)` so already-captured traversal commits
  are not orphaned when a screenshot flushes a recorded frame, and `takeCommits` delivers every
  captured list even if a dialog dismissed before `Host.render`. The raster thread posts the
  batch to the front of the main queue after `syncAndDraw()` (even when `acquireNextImage()`
  returns `null` on a still screen). `scripts/frame-order-check.sh` taps Commit, Late and
  OnDraw on `apksim://frame-order`: Commit registers a second callback and invalidates
  (`draw, commit, draw, next`); Late registers in a message after the traversal recorded a draw
  (`draw, message, draw, commit`); OnDraw registers inside `ViewTreeObserver.OnDrawListener.onDraw`
  and invalidates after 100 ms (`ondraw, draw, draw, commit`). Instrumentation-only draws do not
  use this path.
- `HwRenderer`: Android's real HWUI pipeline (CPU Skia). A window ViewRootImpl did not make hardware accelerated
  (no FLAG_HARDWARE_ACCELERATED: every window of an app targeting API 13 or lower, `android:hardwareAccelerated="false"`)
  has no ThreadedRenderer, so `updateDisplayListIfDirty` records nothing for it and it drew blank; `displayList`
  records it with `View.draw` into a node of its own while it is dirty (the views keep their software path, the canvas
  records), and HWUI draws it with the rest. Test app: `apksim://software` (`SoftwareWindowActivity`,
  `scripts/software-window-check.py`, in `ci-smoke.sh`). Dimming is one layer, drawn just under the top-most drawn window with `FLAG_DIM_BEHIND` at its `dimAmount`, as the window manager's Dimmer keeps it (issue 507). `syncAndDraw` runs on its own thread; the main thread
  waits only for HWUI's sync (the `FrameDrawingCallback`), so recording overlaps raster.
- `Window.takeSurface` (NativeActivity, issue 1144) leaves layout to the framework and drawing to the app.
  `TakenSurface` transfers a Surface backed by a fresh SurfaceTexture into the root's Surface, registers the
  decor with `VideoSurfaces` and publishes the relayout size and format before the callbacks. The software
  window node draws the latest picture in place of the decor, clearing dirty flags as View.draw would.
  Hiding or destroying the surface detaches its entry and releases the texture. See native.md for ownership
  and `scripts/nativeactivity-check.py` for pixels from native code.
- `SharedSurface` (`surfacewatch NAME`, `native/sharedsurface.m`): after `SimWindow.present`, the frame is copied into a free surface of a ring of four IOSurfaces whose Mach rights went to a host on the same Mac; the host's client is `native/surfaceclient.m`. The raster thread only copies and queues: a writer thread sends. A surface is reused only after the host's `r SEQ` and while no process has it in use; otherwise the frame is dropped and the writer asks for the screen again after 8 ms, backing off to 250 ms, until a surface is free. A watch the instance ends (host not reading, ring refused) closes its connection. docs/shared-surfaces.md.
- `SharedFrames` (`framewatch FILE`): the same after it, with a mapped file of four buffers in place of the IOSurfaces, so it runs on Linux and a JVM host needs no native code (`ApksimInstance.rawFrames`). No other process can hold a buffer unseen, so a dropped frame is asked for again at the next release, not on a timer. The file is written with zeros before it is mapped: a full disk is then an error that ends the watch, not a fault in the copy. The home and lock screens go to it too (`DeviceControls.streamHidden`), which `surfacewatch` does not get. docs/shared-frames.md. While the app is hidden only the home or lock screen goes to a watch (`placeholder`, `hidden`; `FrameStream` has the same): a `shot` then draws a black frame once the idle trim has taken the surface, which `client-check.sh` checks reaches neither. Not done: the Mac window, `surfacewatch` and the flight recorder still take that frame.
- `gpu/`: AGSL → Metal. `AgslTranslator` puts uniforms and functions in one MSL struct. `TrackedRuntimeShader`
  renders on the GPU one frame ahead (`submit`/`collect`) and is drawn as a BitmapShader; a shader not drawn for a
  second has its frame collected by `sweep` (each one left behind mid-animation held a full-size Metal texture for
  good: the owner's app grew ~16 MB per visit to a shader screen). One shader drawn at several places in a frame (a
  shared RuntimeShader whose uniforms change between cards) gets a slot per draw site, keyed by the RenderNode and
  its draw's order in the frame, each with two bitmaps (HWUI may still be drawing the last frame's); past 32 draw sites
  of one shader in a window, and in test runs past 32 draws (nothing moves slots on), HWUI's CPU shader
  draws the rest. The slots are free again at each recording of a window (`TrackedRuntimeShader.recording`), not at each
  frame: a window is recorded in its traversal, and `fast-drag` runs ~40 of those before a frame, `lazyRaster` any
  number; each took a new slot, waiting for the GPU, and then the CPU drew (`gpu-check.py --metal`). A software Canvas (`Canvas(bitmap)`) draws at once and shares one bitmap per shader; a Picture's canvas,
  which records for later, goes to the CPU. A node that does not clip to its bounds is not clipped to them (a glow past
  a card's edge), but a clip the app set inside it still bounds the shaded area (a clip that contains the node's
  bounds, mapped back through the canvas matrix, counts as none); strokes are padded by half their width times the miter limit or sqrt(2) for square caps.
  Self-test `shared+bleed shaders` (three unclipped cards of one shader): mean 0.144 max 2 against HWUI's CPU, the
  bleed edges' sampling. `uniform shader` inputs
  become textures (`AgslChild`: bilinear, transparent outside, as Skia samples an effect's input).
  `GpuRenderNode` (Compose's graphicsLayer nodes) runs `createRuntimeShaderEffect(shader, "content")` on Metal:
  the app's drawing goes into a separate content node, which `HwRenderer.draw` (`beforeSync`, before HWUI syncs)
  rasterizes every frame with its own HardwareRenderer, uploads, shades, and records into the layer as a bitmap.
  Anything it cannot do goes to HWUI's CPU effect as before. `-Dapksim.cpuLayerEffects=true` turns it off for A/B
  runs; `-Dapksim.effectSelfTest=true` compares it with HWUI's CPU result at startup (log: mean diff under 0.12),
  alone and inside a parent as scaled, rotated and nested layers. `shaders` reports `rasters` (open content
  rasters) and `discards`. Memory freed only at GC: HotSpot does not count native memory (Bitmap pixels, renderers)
  towards collecting as ART does, so free native-backed objects eagerly where the code knows they are done.
  `GpuBitmaps`: every `drawBitmap` recorded into a RenderNode (`ShadowGpuRecordingCanvas`, a shadow of
  BaseRecordingCanvas and RecordingCanvas: framework Views such as ImageView and BitmapDrawable backgrounds, Compose's
  drawImage, app code; the src/dst Rect(F), x/y and Matrix overloads) that scales a filtered bitmap onto whole device
  pixels (canvas and Matrix scale+translate only) gets a copy already that size, resampled once on the CPU
  (`GpuNative.resampleCpu`, bilinear in float matching Skia; Metal in 0.95 and earlier), which HWUI then blits 1:1; Skia's CPU bilinear was most of a map screen's frame, and of a 2560x1600
  tablet screen with a full-screen background (raster ~36 → ~2.3 ms, test app `apksim://bitmaps`). Copies are cached
  (32 MB, LRU), as are uploaded originals (their own 32 MB). The keys use Skia's process-wide generation ID so
  the cache never holds an app's Bitmap. Copies are made for every size asked for in the frame a bitmap is first drawn (a View records its
  background once and HWUI redraws that recording every frame, so it is never asked for twice), then only for a
  size asked for again within 8 frames, so zooms and per-frame content (video) stay on the CPU after their first
  frame. Keep a first copy for two more frames (a tile can alternate between two rounded widths), then retain
  just its key through frame 120. Another request for it earns the usual 120 frames of caching, even if the View
  records only occasionally. Display lists still hold the pixels they draw. `gpu-check.py --metal APP.apk`
  checks for identical screenshots across ten redraws of `apksim://bitmaps?animate=0`, then forces those Views
  to record again with `debug layout` and checks that the remade copies stay cached.
  sRGB ARGB_8888 only (other colour spaces and configs stay HWUI's, counted under `config`). A draw off whole pixels is left to HWUI, except a big one (256K device pixels or more: a full-width
  CENTER_CROP header, 1782 x 1002.4) which is snapped to the pixel grid, edges moving half a pixel at most and the size by under 0.2% (for the clipped CENTER_CROP case maxDelta 4 of 255
  against HWUI's own sampling; an unclipped fractional edge becomes a hard one; raster 8.3 → 2.2 ms on `apksim://bitmaps?header=1` in landscape, issue 491;
  `-Dapksim.gpuBitmapsSnap=false` keeps them HWUI's). `-Dapksim.gpuBitmaps=false` turns it off; `shaders` shows
  hits and why draws went to HWUI (`small`, `config` by Bitmap.Config, `new`, `budget`, `unaligned`). Metal targets
  are linear (buffer-backed, pooled): reading back a tiled texture made the CPU untile it, ~3 ms per full screen.
- `gpushader.m` & `AgslCpuCompiler`: Metal compute pipelines (`MTLComputeCommandEncoder`, `apksim_kernel`) are the
  default for translated AGSL, writing packed BGRA straight to shared `MTLBuffer`s (`POOL_MAX = 4`, avoiding
  `MTLRenderCommandEncoder`'s ~115 MB Apple Silicon TBDR parameter buffer; ~77-80 ms first shader draw, `nativeTrimPools()`
  releases pools and sets `queue = nil` on idle to drop Metal graphics memory to 0 B). Opt-in `-Dapksim.agslCpu=true`
  on Apple Silicon macOS (outside `apksim beam`) instead compiles the APK's AGSL shader text to native code via
  `clang++` (`AgslTranslator.translateCpu` produces a zero-header 4-wide NEON C++20 `.cpp` file compiled to a `.dylib`
  in the process's private temp directory, unlinked immediately after `dlopen`, with output discarded unless
  `-Dapksim.agslCpu.log=true` so the 10 s `waitFor` timeout covers the whole call; the token filter is a syntax guard,
  not a security boundary). That trades ~310-730 ms on first shader draw (macOS `dlopen` syspolicyd scan on a fresh dylib) for
  **0 B** Metal AGX driver memory (~95 MB lower active shader footprint). `collectView`/`releaseHandle` expose zero-copy
  buffer views to `TrackedRuntimeShader` and `GpuRenderNode` (no persistent 4.5 MB scratch `DirectByteBuffer`s);
  `TrackedRuntimeShader$Slot` double-buffers lazily (only allocating `bitmaps[1]` when `HwRenderer` is still
  rasterizing the prior frame) and drops stale/idle bitmap references for GC.
  `GpuBitmaps.scaled` uses `GpuNative.resampleCpu` (CPU bilinear matching Skia/Metal texel centers) so bitmap-only and
  video screens never initialize Metal's ~76 MB AGX driver context or upload `SOURCES` textures (budget 32 MB), and
  drops its direct scratch buffers via `DirectBuffers.free` (`Unsafe.invokeCleaner`, guarded by `SCRATCH_LOCK`) after 2
  idle frames. `ShadowSimMediaCodec$Decoder` uses a 2-bitmap pool, sizes default input buffers from `w * h`, drops
  pooled bitmap references without recycling in `close()` (so attached views keep their last published frame), and frees
  `rgba` and `input` via `DirectBuffers.free` under per-buffer locks.
- `gl/`: GLES20/30 and EGL14 on a real GLES (ANGLE) for offscreen rendering in test runs (see "GLES").

## What HWUI's CPU pipeline drew again

Robolectric's HWUI redraws the whole screen for every frame (open-work.md "Partial (damage-rect) redraw"), so what a still
part of the screen costs is paid as long as anything on it moves. Three costs were an earlier frame's work done again.
`HwuiPatch` (`native/hwuipatch.c`, `libhwuipatch`, macOS) takes them away by replacing entries of the library's C++
vtables, each found by the function it points to. `-Dapksim.hwui=stock` leaves the library as it is.

- **The layer queue.** `CanvasContext` queues each hardware layer whose content changed, and the pipeline draws the queued
  layers before the frame. `SkiaOpenGLPipeline::draw` and `SkiaVulkanPipeline::draw` then clear the queue;
  `SkiaCpuPipeline::draw` does not (hwui-gpu-spike.md "Two bugs in the shipped library"), so a layer that changed once was
  drawn again in every later frame, and its RenderNode stayed alive. The replacement for `renderLayersImpl`, the one method
  that reads the queue, calls it and clears the queue, as `SkiaPipeline::renderLayers` does. A layer whose content changes in
  each frame is still drawn in each.
- **Blurred masks.** Skia keeps the blur of a rectangle or a round rectangle (`SkMaskCache`), but `Canvas.drawPath` with a
  `BlurMaskFilter` is rasterized to a mask and blurred every time, also when the path is a round rectangle. That is how
  React Native draws `boxShadow` with rounded corners. The blur depends on the mask's coverage, the filter and the matrix
  without its translation, so the replacement for `SkBlurMaskFilterImpl::filterMask` keeps its result by those (128 bits of
  hash for the coverage) and answers with a copy. A mask is stored the second time it is seen, so a shadow that changes in
  each frame costs no memory; at most 16 MB and 128 masks are kept, and one that no frame asked for in 2 s goes when another
  is stored. `shaders` ends with the counts (`blurred masks: 2258 kept, 0 computed, 1034 KB`).
- **All but a TextureView's new picture** (an animation in OpenGL, a small video). The view records a bitmap of its own
  (`PictureFrames`), and the next picture is copied into it between two frames, so HWUI sees no change and the frame
  repaints only where the last whole frame showed the bitmap. `HwRenderer` marks such a frame by recording a node of one
  pixel; if HWUI's damage is more than that pixel, something else changed too and the whole screen is drawn as always.
  So it is into a buffer that does not have the last frame, after a trim or a resize: the rectangle is given only for the
  reader that drew the frame before, and HWUI takes all of a new surface for damaged besides.
  A view that blurs what is behind it has the whole page in a layer, and so the picture. That layer is left with the old
  picture while nothing the screen shows of it depends on the picture (the filter's own bounds say how far it reaches), and
  is drawn again before the next whole frame. When it does show it, or the picture went through an effect, a group's alpha
  or any other surface, the view is drawn as before for 30 pictures, then this is tried again. So is one that is scaled or
  has a transform, always: the GPU may scale it, into a copy (GpuBitmaps). `shaders` has
  `frames of a picture alone: N, screen buffers: M` (M: the first frame into each buffer is whole, whatever came with it). The pictures of a view that is not shown take the usual way: `invalidate()` does
  nothing for a view that is not visible, where damaging its parent drew a frame of the window for each. An antialiased edge of something over the picture that crosses its border can differ from
  a whole redraw by rounding (up to 10 of 255 in about 70 pixels, seen on one screen), as Skia cuts the shape at the clip.

The root of a window is recorded again only when it was invalidated (`HwRenderer.displayList`), as `ThreadedRenderer` does;
it was in every frame, which damaged the whole window.

`scripts/shadow-check.py` (testapks/shadow-fixture) compares both with stock HWUI: the same pixels, no blur computed on a
still screen, no layer drawn again. `scripts/picture-check.py` (testapks/picture-fixture) takes 118 steps with stock HWUI
and without (scrolling, blurs, layers, effects, windows, the keyboard, dark mode, rotation, a buffer given back when idle): the same pixels after each,
the picture repainted alone where it may be (a step whose pictures came to a new buffer, as on a busy machine where the screen stood still for seconds between two steps, is taken once more), and no frame for the pictures of a view that is not visible. The fields the blur reads (the filter's sigma, style and matrix flag at 12, 16 and 20,
`SkMask`'s) were read in the shipped library's `filterMask`, so only that build is patched, known by its `LC_UUID`. With
another, HWUI stays as shipped and a line says `HWUI is not patched as expected`; `scripts/hwui-patch-check.py` (a quick
check) fails when Robolectric brings one. More than 128 different path shadows on one screen push each other out, and
none is kept.

Not done: Linux, whose library has no symbol table to find the names in. What is left of a path's shadow is its rasterizing, a clip
around the card in some toolkits, and the blend. Elevation shadows are not blurred masks and cost what they did.

## GPU fallbacks and shader profiles

`GpuFallbacks` counts one decision to use HWUI per rejected paint draw, filtered bitmap scale or
effect installation, plus a GPU layer giving up at sync. A display list played again without being
recorded makes no new decision. Empty draws, unfiltered and 1:1 blits and the disabled bitmap path
never try to scale. A shader that never compiled counts on each use. Reusing a GPU result is a hit.
`ShadowGpuRenderEffect` tags blur and chain effects on the effect itself, so an unused one adds nothing.
`ShadowGpuRenderNode` counts changes on plain nodes (including View.setRenderEffect) as `layerPlainNode`.
`GpuRenderNode` counts its own changes, including a CPU effect pending a new recording (`layerWaiting`).
The existing bitmap report groups source upload failures and source budget misses with the copy budget.
The new counts split out `bitmapSource` and `bitmapBudget`. Totals and affected frames include
deliberate CPU choices, such as small icons (`bitmapSmall`), waiting for a repeated size or content
(`bitmapNew`), and `shaderDisabled` on Linux. Use the reasons and frame times together to spot regressions.

Only a rejection takes the counter lock. After beforeSync, one volatile read tells whether there was
work to count for that frame. `frames` reports the interval, `shaders` the totals and `stats` their sum.
Decisions made between syncs (including offscreen draws on workers) count toward the next sync in
the interval. A read before that sync gets the reasons but no affected frame. `selftest gpu` records
a gradient input and a small scale, sets blur and chain effects and a View effect, and checks the counts.
The test's own decisions are visible in the reports.

On Mac, `--jvm -Dapksim.prewarmShaders=record` saves the AGSL sources with positive GPU runs on
normal Host exit. Closing the window and `quit` save the profile. `quit fast` bypasses Host.exit,
and crashes and nonzero exits skip the save. `ShaderProfile` replaces `metal-shaders-v1` in the APK cache atomically (last writer
wins). Most runs first, ties by source, at most 32 programs, 65535 modified UTF-8 bytes each and
256 KiB total. No uniforms, input textures or native code. The source determines the descriptor
(entry points, math mode and BGRA format fixed in gpushader.m). With `=true`, Host validates the
sources as RuntimeShaders and runs this build's translator and compiler before starting the first
activity. A miss compiles on demand as usual. No profile work by default, on Linux or in snapshot mode.

Test app, headless Mac, cold JVM, interleaved three-second Shader tab samples (2026-12-19).
Three runs on the parent averaged 120.0–120.1 fps, p95 10.4–11.8 ms. Three with counters averaged
119.6–120.0 fps, p95 11.2–11.6 ms. Four with the one recorded pipeline prewarmed averaged
120.0 fps, p95 10.3–11.2 ms. Warming took 25–26 ms before the first activity. From sending the tap
to observing a GPU run via `shaders`, 53–67 ms warmed and 70–117 ms on demand. Small samples on a
busy machine, including control and scheduling delays. No claim of a steady-state speedup.

## PDF pages
`PdfRenderer` and `PdfRendererPreV` both go through the framework's `PdfProcessor` to `PdfDocumentProxy`, whose natives are
a device's `libpdfclient` over pdfium. No shadow covered them, so `createFromFd` answered null and `PdfRenderer`'s
constructor ended in a NullPointerException in `PdfProcessor.create` for every file (issue 1695).

On a Mac `ShadowSimPdfDocument` answers them with `native/pdf.m` (`libpdf.dylib`, loaded at the first document), over the
system's PDFKit. The framework's own Java does the rest: the exceptions, the default transform, closing.
- **Opening:** the descriptor is the document's (the framework detaches it). The file is read whole, where a device reads as
  it goes. PDFKit refuses it: `PDF_ERROR`, an IOException. Still locked after the password, if any: `REQUIRES_PASSWORD`, a
  SecurityException.
- **Sizes** are the crop box inside the media box, turned by `/Rotate` (whole quarters: 45 is 0,
  as in pdfium, where PDFKit takes 90), in whole points cut off as libpdfclient's are: A4 is
  595 by 841. The edges are floats, as pdfium's: a box from 18.72 to 518.72 is 499 wide. An empty media box is US Letter,
  612 by 792: PDFKit shows nothing of such a page, so Core Graphics draws it, without its annotations. An empty crop box counts as none. A transform is for those whole points, so the page is stretched to them, as pdfium does.
- **Drawing** goes over what the bitmap holds, with no paper of its own. The pixels are copied out and back
  (`NativeBitmaps` says why).
- **Annotations** follow libpdfclient's `Page::Render` and `AnnotHider`: text, free text, highlight and stamp when
  `RenderParams` asks (`Page.render` with a mode asks for none), a form's fields when the framework asks, never links,
  shapes or ink, and only fields for print.

On ART `PdfRenderer`, `PdfRendererPreV` and their parameters are the kit's (`PdfFile` has what both share) and `PdfPages` calls the
same `libpdf.dylib` on macOS, so both engines draw a page alike. A guest's file is no file of the process, so its bytes go over, and a page is
drawn on the bitmap's own pixels. A document the app forgets to close is freed when it is collected.

On 64-bit Windows the ART backend is `art/ffm/WindowsPdf.java`, loaded reflectively so a JDK 17 build can
still run. One daemon in a COM multithreaded apartment owns the WinRT streams, documents and pages,
including releases from the cleaner. The document registry caps input at 64 MiB per file, 256 MiB and
256 documents in total. It renders a transparent page through Windows.Data.Pdf, then clips and applies
the requested affine transform over the bitmap's premultiplied pixels. Raster size is limited to 8192 per
side, 16,777,216 pixels and 80 MiB encoded. Windows picks annotation visibility and exposes no form type
or print scaling preference through this API. The standalone adapter matched 12 of 15 page geometries
on Windows 10 x64. Degenerate crop boxes and odd rotations can differ.

Checked on macOS: `PdfRendererTest`, on PDFs it writes (needs `-e pdf true` in apksim, `mac-native` in CI), also
in the beam sandbox. 400 documents opened, drawn and closed in one process left its memory level; a 7-page document's page at
twice its size took 4-10 ms, the first ~70 ms. The behaviour is from AOSP's sources, not compared with an emulator.

Not done:
- The Linux image has no PDF library (issue 1710): the shadow is not registered there and the constructor still ends in that
  NullPointerException.
- `PdfDocumentProxy`'s other natives (issue 1709): a page's text, search, selection, links, image descriptions, annotations, objects
  and form fields (API 35 and later), and `write`. They answer null or false, and `gaps` lists them; most of them end in
  a NullPointerException in the framework. `grep 'graphics.pdf' docs/stub-census.tsv | grep unshadowed` lists them.
- `PdfEditor` (issue 1709), other natives altogether.
- Glyph edges differ from pdfium's, so a PDF page is no golden image to share with a device.

### Writing a PDF
`PdfDocument`'s natives keep a page as an SkPicture and write the file with Skia's PDF backend. Nothing covered them: the
handle was 0, which the framework takes for a closed document, so `startPage` threw "document is closed!" (issue 1708).

Robolectric's native runtime is built without that backend (no `SkPDF` string in the library), so `ShadowSimPdfWriter` writes
the file in Java, with each page as one deflated RGB image, 2 pixels to a point (144 dpi), on white. The framework's own Java
does the exceptions and the list of pages.
- **The page's canvas** is a recording, as a device's: `Picture`'s native canvas, of the content rect's size. So its size, clip
  and matrix are in points from the content's corner, and `setMatrix` too. `nativeStartPage` calls `Picture.nativeBeginRecording`
  itself, because the canvas `Picture.beginRecording` makes and the framework's `PdfCanvas` would both free it.
- **Writing** plays the recording into a bitmap of 512 rows at a time: a page can be as tall as a whole scrolled screen. `writeTo` can be called
  again, also after more pages.
- **What is drawn** is what the framework's canvas records: a shader, path or paint as it is at the draw, but a bitmap shares
  its pixels with the app's until `writeTo`, in `Picture` too (`Bitmap::makeImage` in hwui does not copy them). So a scratch bitmap drawn, changed and drawn
  again shows its last content in both places. That is the platform's own native code, but it was not compared with a device.
- **A finished page's canvas** has native canvas 0 (`Page.finish`), and a draw on it ended the process with a SIGSEGV, as the same
  Java must on a device.
  `ShadowSimPage` points it at a canvas without a bitmap, so the draw is ignored.
- An `IOException` of the app's stream comes out of `writeTo`, as it declares (not compared with a device).

ART's `PdfDocument` (`art/kit`) writes the same form of file, but draws into the page's bitmap at once: a bitmap the app changes later stays as
it was drawn. The bitmap's scale and the content's offset were part of the canvas's matrix, so `getMatrix` showed them and `setMatrix` lost them;
`GuestCanvas.startHere` now makes them its base transform. (Recording a `Picture` first, as the other runtime does, was tried: ART's
recordings refer to the app's bitmaps and shaders, so a changed shader was lost too, and they have no density.) The same test found
a fault of every ART recording (`Picture`, `RenderNode`): a `scale` after a `setMatrix` also changed the matrix the recording had kept.
A late draw goes into the finished page's bitmap, which is no longer read.

Checked on Linux on both engines: `PdfDocumentTest`, which follows the file's own table to the pages, as no library there reads a PDF (with `-e pdf true`,
in `mac-native`, `PdfRenderer` reads them; on ART `art-guest-check.py` runs it); poppler shows a page of text, emoji, a gradient, a layer, a shadow, a picture and a view
from both alike. An A4 page and one of 1080 by 5000 points took 446 ms to write in the default runtime, one run.

Not done:
- Text is no text in the file: a reader cannot select or search it, and it gets coarse at high zoom. That needs a PDF backend: Skia built
  with SkPDF in the native runtime, or on a Mac a page's operations drawn again through Core Graphics' PDF context.
- A device's page has no paper, so one rendered over a colored bitmap shows the color; here it is white.

## GLES (offscreen)
`dev.apksim.gl`: android.opengl.GLES20/GLES30/EGL14 on a real GLES 3 in test runs, with `--gles on`, or when
native code has requested GL before Java's first GL call. That last case lets an app pass EGL14 handles to a
native render thread in a plain launch. `NativeWindows.glesDir` signals the request without loading the driver.
`Gl.on` keeps its first decision for the process so handles already handed out keep their meaning.
Use `--gles on` if Java calls GL first and the app loads its native library later. `--gles off` disables both paths.
The library is ANGLE on Metal (native.md "Native EGL": where it
is looked for, `apksim gles install`; `-Dapksim.gles.dir` to choose), the system's libEGL/libGLESv2 on Linux (the image has
Mesa's llvmpipe with `EGL_PLATFORM=surfaceless`: pbuffers, no display server), called through the JDK's foreign function API (hence `--release 22`). `ShadowSimGLES20/30` are generated by
`scripts/gen-gles-shadows.py` from the framework jar's signatures, mapping Java to C as Android's bindings do
(array+offset and Buffer arguments are pointers, an int where another overload has a Buffer is a buffer-object
offset, GLsizeiptr widened to 64 bits); `ShadowSimEGL14` is by hand, and a window surface is a pbuffer of its size
(EGL has no window here; "Window surfaces" below says how its frames reach the view). So `eglChooseConfig` asks the real EGL for pbuffer configs where the app asked
for window ones or named no surface type (EGL's default is windows), and drops `EGL_RECORDABLE_ANDROID`: Mesa's
surfaceless platform has no window configs, and WebRTC's `EglBase.create()` threw "Unable to find any matching EGL
config" in every journey that showed a live camera. On a Mac `eglGetDisplay` asks for ANGLE's Metal display
(`eglGetPlatformDisplayEXT`): the default one is desktop OpenGL (CGL), which remembers the threads its one context is
current on by the thread's address and is never told that a thread ended, so a new thread at an old address was taken to
have the context and its `eglCreatePbufferSurface` wrote through freed memory (`rx::PbufferSurfaceCGL::initialize` in
the crash report). ExoPlayer's placeholder surface has a thread per player, and a suite of players died at a random
one; `GlesTest` makes pbuffers on 180 threads in turn.
ANGLE's Metal display has a race of its own: its sampler states (`rx::mtl::StateCache::getSamplerState`) are in an unlocked
map that all its contexts share, and a context's first `glClear` puts one there. Two threads doing so at once freed
the empty map's static table ("pointer being freed was not allocated", signal 6) or wrote past the new one (SIGSEGV): `GlesTest` died so
once in 116 runs of the suite, less than half a second after its process first used GL. So on a Mac `Gl.call` makes one call at a time (a lock), but waits
without it: `glFinish` and `glClientWaitSync` flush under the lock and then wait outside it (the flush can use those maps
too). Measured 2026-12-20 with three threads that clear at once on a new display, through `Gl`, 60 rounds a process, old and new interleaved:
22 of 500 processes died before, 0 of 500 after. In C, with GuardMalloc (`DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib`), one round a process: 38 of 100 without a
lock around `glClear`, 0 of 100 with it. `scripts/check-gles-race.sh` (by hand, on a Mac) runs the first of these. The lock is native (`gl_lock`, jnigraphics.c), as
native code's GL calls take it too (below). Outside it: native `glGetString`, which only reads strings ANGLE made with the context. Not done: `eglWaitClient` and `eglWaitGL` keep the lock, for as long as ANGLE waits in them (not measured); `glReadPixels` holds the lock while it waits for the GPU, so other GL threads wait too,
and so does a `glFlush` (also the one before `glFinish`) after a `glWaitSync` on a fence whose context has not flushed it: ANGLE gives up on that after 5 s,
with or without the lock, but with it an unrelated context's `glClear` waits those 5 s too (without it, it returned at once). On Linux Mesa is called without a lock.
macOS stops writing a program's crash reports when there are many of them (that run's abort left none): what it found is then only in the unified log
(`/usr/bin/log show --predicate 'process == "ReportCrash"'`: "ASI found", "Log limit exceeded").
Without a library the shadows fall back to Robolectric's stand-ins.
**GL from the app's native code** (issues 811 and 897; a context native code makes itself: native.md "Native EGL", the same path):
a context that Java's EGL makes current is current in ANGLE or Mesa for the thread, so native code there can call the same library. `ShadowSimEGL14` tells `jnigraphics.c` at each successful
make-current (`Gl.current`: `glGetString`'s and `eglGetProcAddress`'s addresses) and clears it on unbind or release. A stand-in context of Java's, or its unbinding, leaves
one that native code made current alone.
- *Which functions*: every `gl*` one the library has, extensions too, by import, by `dlsym` and by native
  `eglGetProcAddress` (which `dlsym` finds too). An import is bound when its library loads, perhaps before Java has touched GL, so it stays a
  `missing_stub` (native.md): on a thread with a real context the stub calls the library's function (looked up at
  its first call, `gles_target`), on any other it fails as before. `dlsym` and `eglGetProcAddress` give that stub once a real
  context has been current, else NULL; with native EGL (native.md) at any time, loading the library for the first. Linux's libEGL is libglvnd's, whose `eglGetProcAddress` answers any `gl*` name with a
  function that does nothing: there a name must be one `libGLESv2` exports (OpenGL ES 3.2) or end as an extension's does
  (`gles_function`). A vendor function Mesa lacks is still found and does nothing, without a log line or zeroed results, so
  the extension list decides, as EGL's specification has it. Nothing is loaded or looked up for an app that makes no GL call.
- *Arguments on a Mac* (`gles_enter`): Apple's convention wants a GLboolean extended to an int, where Android's leaves the rest
  of the register as it was, and packs stack arguments, where Android gives each eight bytes (`glTexSubImage3D`'s eleven,
  `glBlitFramebuffer`'s ten). `native/gles_abi.h` lists the functions this is about, from the NDK's headers
  (`scripts/gen-ndk-returns.py`).
- *The lock on a Mac* is Java's and native code's together, with the exceptions for `glFinish` and `glClientWaitSync` on both sides, for native code `eglWaitClient`, `eglWaitGL` and `eglClientWaitSync`, and for Java’s `eglClientWaitSync` without a flush. A
  native call waits 2 s for it and then goes ahead: inside `GetPrimitiveArrayCritical` it holds off the garbage
  collection that the lock's holder, in Java, may be waiting for.
- *With the stand-in* (Java chose it first, `--gles off`, or no library) native code gets no extensions, no error and NULL (with native EGL, functions that need a context of its own), as Java does, and a
  labelled `glGetString(GL_VERSION)`. macOS's desktop GL entry points assume a CGL context and crashed: `bionic_lookup`
  never binds them.
- *Checks*: `GlesTest` (`glesfixture.c`: version, extensions and errors against Java's, a draw with calls of each shape on a pbuffer,
  into a TextureView's window, three threads at once, unbinding, a thread without a context, a name no library has); `native-stubs-check.py` (arguments and the lock, against a pretend
  library, also where there is no GLES); the issue's app, built from its source: 93 extensions with `--gles on`, 0 and NULL without.
- *Not done*: OpenGL ES 1's
  functions (ANGLE has them in another library, untried; Linux's `libGLESv2` has none); on a Mac, an extension function the NDK's headers lack (ANGLE's own) with a byte or packed stack
  arguments. Not compared with a device.
The legacy `javax.microedition.khronos.egl.EGL10` (`EGLContext.getEGL()`) works too (issue 574): apksim.jar carries its
own `com.google.android.gles_jni.EGLImpl` and `EGLContextImpl` ahead of the framework's (that jar's EGLImpl is not
instrumented, so its natives cannot be shadowed, and its class initializer, like GLImpl's, called one nothing
implements: touching EGL10 ended the app). EGLImpl is EGL10 over `android.opengl.EGL14`, so a real EGL where
`ShadowSimEGL14` has one and Robolectric's stand-ins otherwise; a window surface is EGL14's pbuffer (sized from the
view, ImageReader or SurfaceTexture's default buffer size). `EGLContext.getGL()`, and so the `GL10` a GLSurfaceView hands its renderer, is apksim's
`GLImpl`, generated by `gen-gles-shadows.py` from the five GL10/GL11 interfaces: the 74 methods GLES20 has with the same signature go there
(libGDX reads its version from it before anything else, and ended with a NullPointerException while it was null), and the 176
that are OpenGL ES 1's own do nothing and log `called unimplemented OpenGL ES API`, once each. Not done: pixmap surfaces, `eglCopyBuffers`. `GlesTest`
renders through it.
GLSurfaceView (issue 898) runs its own code on `ShadowSimSurfaceView`'s surface in running instances: the GL thread makes
its context when the surface comes up, and the renderer's three callbacks run, through onPause and onResume. With the stand-in
the view stays blank. With real GL, ANGLE or Mesa draws and the view shows it (next section).
- `eglSwapBuffers` of a window a view shows (a SurfaceHolder, or the Surface or SurfaceTexture of a SurfaceView or
  TextureView) waits for the display (`awaitDisplay`, the instance's `--max-fps`): a pbuffer's returns at once, so a
  view in its default continuous mode would keep a core busy. A video encoder's, an ImageReader's or a lone
  SurfaceTexture's does not wait.
- The stand-in's configs answer `eglGetConfigAttrib` with what `eglChooseConfig` was asked for, and as a device's do about
  the surface type, ES versions, id and buffer size (`standInAttribute`). On a real EGL a pbuffer config says it draws
  into windows too, as it does here. A context without a
  client version is made (GLSurfaceView's defaults for both failed: "No config chosen", then a NullPointerException).
- A config chosen for an alpha size of exactly 0 says it has none. ANGLE's all have alpha, and GLSurfaceView's default
  chooser takes only one without.
- Asked for no alpha size, `eglChooseConfig` lists configs with and without alpha, as a device does: where all of the
  library's that match have it (ANGLE's), each comes once more after them, said to have none. Its handle is the library's
  with a bit set (`OPAQUE`), taken off again before the library sees it. libGDX's chooser asks for 4 bits a colour, then
  looks for exactly 8, 8, 8 and 0, so libGDX games with the default configuration ended on a Mac with "mEglConfig not
  initialized" (Antimine). `GlesTest.configsWithAndWithoutAlphaAreOffered`, which fails without this on a Mac only
  (`native-loader-check.sh`), as Mesa has configs without alpha itself.
  - The added configs come last, so whoever takes the first gets the library's as before; EGL sorts a smaller buffer first.
  - Not done: the surface keeps its alpha, so `glReadPixels` and destination-alpha blending see what was written (a window
    shows opaque); native EGL (`nativegl.c`), where a game engine gets the library's list alone; RGB 565 configs, which
    ANGLE on Metal does not list; a number of its own for the added config (`EGL_CONFIG_ID` is that of the one with alpha);
    an app that passes such a config's `getNativeHandle()` to native code; and the stand-in without a GLES library, where
    these games still end the same way.
- Test runs keep Robolectric's SurfaceHolder, so there no surface comes up and the renderer is not called.
- Not done: OpenGL ES 1's own functions, so a renderer that draws with the matrix stack and vertex arrays runs but shows only what it clears.
`scripts/replaced-class-check.sh`.

### The emulator's ANGLE

`native/msaaresolve.c` (Apple Silicon Macs; issue 1141: Rive's views stayed blank) works around two bugs of the ANGLE that the Android
SDK's emulator ships (2.1.1, git hash fbf66f49c7cc, in 37.1.11, 37.3.10 and the beta 37.4.5). Seen in the Metal passes it makes and in the pixels; its source at that hash is not public:
- *After an invalidate* the next render pass does not store the attachments that were named: what is drawn is gone for a resolve, for a
  draw that samples the texture and, for depth, for the depth test of a later pass, multisampled or not (`glReadPixels` still had the colour). So `glInvalidateFramebuffer`,
  `glInvalidateSubFramebuffer` and `glDiscardFramebufferEXT` get no attachments. An invalidate is a hint, so an app sees no difference. A
  call with a wrong attachment goes on as it is, for its error. Depth and stencil too: passed on, a framebuffer whose depth was invalidated, cleared and
  drawn had lost it once another framebuffer had been drawn into. Leaving them out costs little: a 2000x2000 frame that invalidates them at its end took 110 to 122 µs, against 100 to 116 with them passed on, and at 4x 900 µs either way.
- *Another framebuffer bound for drawing* loses a multisampled one's samples, depth and stencil: the pass is not stored, and the next one there
  loads nothing, so drawing on starts from nothing. Every resolve does that, as its target is bound, but it needs no `glBlitFramebuffer`. So `glBindFramebuffer` makes a
  `glFlush` before it leaves a multisampled framebuffer (then the pass is stored) and attaches the same renderbuffers again when it comes to one
  (then the next pass loads them).
- *Where*: `gles_function` (native code) and `Gl.handle` (Java) ask `msaaresolve_function` for what takes the place of the library's function, once per name; all other
  names never reach it. Nothing is noted between calls: the wrapper asks the library what is bound and attached, so contexts, threads and
  shared renderbuffers need no care.
- *Only for that library*, by the hash in `GL_VERSION`. A test of the behaviour would need a context of its own and work for the GPU in each process that
  resolves. If another build has the bugs, the two tests below fail with it. A newer ANGLE (Electron's, `APKSIM_GLES_DIR`) passes them without this.
- *What it costs* (M4 Pro, a busy machine): an invalidate 80 ns (26 before), a `glBindFramebuffer` 0.2 µs (0.02 before), 0.5 µs of a multisampled one. The flush sends a
  command buffer, and storing the samples is work for the GPU that the library left out: a 2000x2000 frame at 4x took 900 µs, 225 without this (and wrong), 630 with the newer ANGLE. With another library one branch.
- *Tried and not enough*: toggling `glReadBuffer` or `glDrawBuffers` in the place of attaching again; skipping the
  invalidates of multisampled framebuffers only (Rive's tessellation texture is invalidated too, and both views stayed nearly blank); a flush and attaching
  again around `glBlitFramebuffer`, which misses a framebuffer that is left for another with no resolve, and one of two that share a renderbuffer.
- *Checks*: `aMultisampledFramebufferKeepsWhatIsDrawn` in `NativeEglTest` (`eglfixture.c`) and `GlesTest`; without any one of the parts (the invalidates, those of depth
  alone, the flush, attaching again, `Gl.handle`) one of them fails. `native-loader-check.sh` runs both, so CI's `mac-native` does, and prints which ANGLE that Mac has; the image's run of `GlesTest` is on Mesa. Rive 11.10.0's
  sample, two views: as many pixels that are not 0 in every frame as with the newer ANGLE, also after home and resume, `recreate`, a rotation, lock and unlock.
- *Not done*: a multisampled framebuffer still loses what it had when it stays bound while another context (or none) is made current on its thread, and a renderbuffer
  when it is detached from it, or it is deleted, while it is bound. A multisampled default framebuffer (an EGL config with samples) loses it when another is
  bound, as for a resolve: its attachments cannot be attached again. The first resolve is right. A renderbuffer deleted while it is attached to a framebuffer that is not bound is not
  attached again, and if a new renderbuffer has got its name, that one is attached in its place.
- With Electron's ANGLE, contexts of several threads whose calls alternate block for ever in Metal's `waitUntilCompleted` or draw nothing, also in a program without apksim:
  `NativeEglTest.multisampledFramebuffersOnSeveralThreads` fails with it and `GlesTest.nativeCodeDrawsInTheContextJavaMadeCurrent` hangs.

### Window surfaces

`video.EglWindow` (issue 900): an EGL window surface on a TextureView or SurfaceView (the view, its holder, its Surface or its
SurfaceTexture; `EGL14`, `EGL10` and GLSurfaceView all end in `ShadowSimEGL14`). After a successful `eglSwapBuffers`,
`swapped(HANDLE)` reads the pbuffer with `glReadPixels` on the thread that swapped and publishes a Bitmap through `VideoSurfaces`,
so the view, `shot`, recordings and the browser stream have it. The handle and the current context are all it needs, so another
way to swap (a library's own `eglSwapBuffers`) can end there too. Windows native code makes itself are shown by `nativegl.c` instead (native.md "Native EGL").
- *Size*: the texture's buffer size (`setDefaultBufferSize`, `setFixedSize`), else the view's. When that changed, the first swap
  after it makes a pbuffer of the new size current, as a device's window takes it with its next buffer. The app keeps its handle:
  that is the first pbuffer's, which lives until `eglDestroySurface` so that no other surface gets its address.
- *Its size before the first draw*: ANGLE on Metal makes a pbuffer's pixels with the first draw or read. Until then it is 0 by 0,
  for `eglQuerySurface`, for a new context's viewport and for a scissored `glClear`, which draws nothing. `makePixels`
  reads a pixel of each window's pbuffer as it is made. An app's own pbuffers (`eglCreatePbufferSurface`) still start that way.
- *Pixels*: GL's rows start at the bottom. The colours go in as they are, premultiplied, as a device composites them. Alpha is
  made opaque for an opaque view (`TextureView.setOpaque`; a SurfaceView until `SurfaceHolder.setFormat` asks for alpha) and for a
  config chosen with an alpha size of 0.
- *The app's GL state* is put back: the read framebuffer, its read buffer, the pack buffer and the pack parameters, and the read
  surface when it is not the draw surface. The context's version is read from `GL_VERSION`: asking an ES 2 context for
  `GL_MAJOR_VERSION` would leave the app a GL error. The thread keeps its context throughout, a resize only changes the
  surface under it, so `Gl.current` needs no telling; `makePixels`' context is current on a thread of its own only. Each GL
  call takes the lock on a Mac by itself (`Gl.call`), so other threads' calls go in between.
- *Native drawing*: what a library draws in the context Java made current goes into the same pbuffer, so the view shows it after
  Java's `eglSwapBuffers`: seen on a Mac with a GLSurfaceView whose renderer draws in C, and with a TextureView, also after a resize
  and with the library's own framebuffer left bound. When the native thread itself calls `eglSwapBuffers`,
  `nativegl.c` calls the same `EglWindow.beforeSwap` and, on success, `swapped` on that thread. The first Java window
  registers those callbacks. Its first pbuffer remains the app's handle through resizes. Native binds and queries
  resolve the current pbuffer, and `eglGetCurrentSurface` translates it back. In the other direction, EGL14
  (also EGL10) asks `Gl.windowHandle` for the native window behind a current pbuffer. A bind or query resolves
  that handle back to its pbuffer, while a swap or destroy goes to the window's owner in `nativegl.c`.
  For a native draw window with a separate read pbuffer, the driver's destroy waits until the app
  releases the binding. `Gl.Native.replacement` routes Java's bind, destroy and thread release through
  the same bookkeeping as native EGL (native.md, "Native EGL").
  Neither lock is held across Java calls.
- *Taken windows* (issue 1144): after Home the pbuffer may still be current, but the original queue is gone.
  A new `eglCreateWindowSurface` on a retained wrapper returns `EGL_NO_SURFACE` and sets `EGL_BAD_NATIVE_WINDOW`
  before a pbuffer can be allocated. The 1x1 default is only for a standalone texture. On a Java window
  `beforeSwap` checks after pacing and `swapped` checks again after readback. Both return `EGL_NO_SURFACE`
  on detach. EGL14 lets the driver report `EGL_BAD_SURFACE` for that handle and native EGL sets the same error
  for a Java handle. A shim failure clears any older driver error when it happens. Even an extension
  that needs no driver of its own (`eglGetNativeClientBufferANDROID`) resolves the EGL functions on
  failure, since Java may have used the library before native EGL did. At `eglGetError`, a driver
  failure therefore came later. `nativegl.c`'s `take_error` consumes both on that thread and reports only
  the latest failure, whichever of EGL14, EGL10 or native EGL asks first.
- *eglTerminate* closes the display's windows only when its last user leaves (native.md: the count is Java's and native code's
  together), whichever side that is (`e_terminate`, `NativeWindows.displayEnded`). `GlesTest.aViewsWindowOutlivesAnotherUsersEglTerminate`,
  `NativeEglTest.javasWindowGoesWithTheDisplayNativeCodeEnds`.
- *The pictures* are four in rotation (`PicturePool`, native code's windows too), under `VideoSurfaces`' pins (media.md): one that a view or a display list still reads is passed
  over, or replaced when all are read. One replaced or resized is recycled after its last reader, as all are when the window is
  destroyed; the last one stays until its view goes.
- *Every frame is read*, none dropped to save time: an app that draws on demand would lose its last one. Swaps are paced to the
  display before that (above): the grid of swaps goes on unless one came a whole interval late, so a sleep that ends a few ms
  late (3-7 ms on a busy Mac) does not add up. With a restart at 4 ms a view that draws all the time had 48 frames a second
  at a cap of 60.
- *While nothing shows the screen* (`Host.unseen`: `-Dapksim.lazyRaster=true`, also enabled by ordinary `crawl.py` walks,
  headless with no stream, framewatch, recording or shared surface) a view's frame is kept and not read. `keep` copies it at the swap into a texture of the app's context, on the
  GPU (`glCopyTexSubImage2D`), with the read framebuffer, read buffer and texture binding put back. On EGL 1.5 the producer
  inserts a fence after the copy and flushes it. A later swap by the same producer drops the superseded fence without
  waiting. The reader waits for the newest fence before attaching the texture, then releases the fence even if the read
  failed. A different producer sharing the texture also waits before overwriting it. A direct read of the window between
  copies replaces the picture but leaves the fence in place, since it does not touch the texture. Without fence support, or if fence
  creation fails, the producer calls `glFinish` instead. The window's
  own buffer stays as it is, so an app that draws over its last frame (`EGL_SWAP_BEHAVIOR` `EGL_BUFFER_PRESERVED`) sees no
  difference; two buffers swapped in turn would not do for it. What wants the view's picture (`VideoSurfaces.picture` and
  `withPicture`: `TextureView.getBitmap`, a software draw, and `readAll` before any frame that is drawn) has the last frame
  read then (`latest`). A read by the app still leaves the recorded view due for a redraw before the screen is shown.
  Only a deferred swap sets the flag that asks `readAll` to visit the surfaces. Readers of one surface take turns fetching
  and installing its bitmap. The window pins it before letting go of its lock, so closing the window cannot recycle it
  before the view takes that pin or drops it. The read runs in a context of the window's own, which shares the app's
  textures, on a thread of its own, so the
  app's thread and context are not needed. That context lives until the window closes, so the last frame outlives the
  app's context; a window that closes, or whose display may end (`on`, before an `eglTerminate`), has it read first
  (`settle`). The texture's name is one no `glGenTextures` gives out, so another context that swaps the window has it
  only if it shares it (`glIsTexture` on every swap, as handles can be reused), and gets one of its own otherwise.
  Before closing or changing share groups the reader deletes the old texture in its own context. If the first read
  fails, the producer deletes it while still current, as the reader may not have a context. The first frame kept is read at once: if that
  fails, or the context is OpenGL ES 1, or the buffer is multisampled, or binding the texture failed, the
  window's frames are read at each swap as before (`readEach`). `stats` says what became of the frames
  (`glFrames=READ/KEPT/LATER`: read at their swap, kept, and of those read later) and how many frames HWUI drew (`drawn=`);
  `scripts/kept-frame-check.py` (testapks/glframe-fixture) asks for the picture each way there is: `shot`, `adb screencap`,
  a stream, `record start` and `adb screenrecord`, the last two of which had no frames on such a screen (`MjpegRecorder`
  takes presented frames too, and `Host.deferRaster` did not ask for it). Measured on an M-series Mac, a TextureView about 230 px square
  on a 1080 by 2400 screen, drawn 110-120 times a second from JavaScript: 51% of a core with every frame read and drawn,
  18% so (15% in a quiet minute), of which the app's own threads are a third.
- *The main thread* is told once of the frames that came since it last heard (`VideoSurfaces.publish`, for video and the camera
  too): the view shows the latest. The post goes through a Handler of apksim's own. An app can clear its view's
  (`View.getHandler`), and with a post lost there the view heard of no later frame.
- *Test runs*: a TextureView shows its frames. A SurfaceView or GLSurfaceView does not: no surface comes up there, so
  Robolectric's SurfaceHolder tells its callbacks nothing and its `getSurface()` is never valid (nor null, media.md).
  Swaps are paced there too, because an idle wait (`waitForIdleSync`) ends only when the main thread has nothing due. With an unpaced thread drawing into a 200 by 200 view and 4 ms of the app's own work for each frame it
  went on for thousands of frames. A screen whose frame takes longer than the display's (8 ms) can still hold it up:
  `--max-fps 30` leaves more room.
- A surface whose view is gone is not read. After `eglDestroySurface` the view keeps its last picture.
- Checked by `EglPictureActivity` and `GlActivity` of `replaced-class-fixture` (`scripts/replaced-class-check.sh`, `--gles on`), and
  in a test run by `ReplacedClassesTest.anIdleWaitEndsWhileAViewIsDrawnAllTheTime` and `GlesTest` (`aViewShowsWhatNativeCodeDraws`,
  `aPictureBeingReadIsNotDrawnInto`).
- An encoder's Surface (MediaCodec's, MediaRecorder's) has its frames read the same way, opaque and with the time `eglPresentationTimeANDROID` gave
  (media.md "Encoders"). Its swaps wait for the encoder, not for the display.
- An `ImageReader`'s Surface and a standalone `SurfaceTexture`'s (passed directly or via `new Surface(st)`, EGL14 or EGL10; issue 1146) resolve through `SurfaceTarget`: their pbuffers take the consumer's buffer size (or 1x1 when unset on a `SurfaceTexture`, resizing after the next swap on `setDefaultBufferSize`), do not pace to the display, and deliver flipped/converted `GraphicFrame`s outside `EglWindow`'s monitor with `eglPresentationTimeANDROID` timestamps and listener callbacks (`GlesTest.javaEglDrawsIntoAnImageReader`, `javaEglDrawsIntoAStandaloneSurfaceTexture`).
- Not done: surfaces of a `TextureView.setSurfaceTexture`.

### Visible GLES and native EGL plan

[Roadmap and acceptance tests](../public-roadmap.md#visible-gles-and-native-egl). Proposed steps,
keeping the existing HWUI pipeline and loading graphics libraries only when needed. Steps 2 and 3 are done for
native code, with a readback of its own (native.md "Native EGL").

1. **Present a window frame** (issue 900): done for Java's `eglSwapBuffers`, whoever drew, with a readback at each swap ("Window surfaces").
2. **Share surface ownership** (issue 899). Give `ANativeWindow_fromSurface` a reference-counted
   handle with dimensions, format, stride and buffer geometry. Exercise lock and unlock-and-post
   without EGL first. Bound the buffers in flight, release them after the last reader and reject
   stale posts after detach. Stress resize, context loss and teardown alongside video playback.
3. **Expose EGL to APK libraries.** GLES calls in a context Java made current are done (issue 897, "GL from
   the app's native code"). Route the EGL imports through the same backend as Java. Adapt window configs
   and swaps, and tell `jnigraphics.c` of a context that native code makes current. Trace
   `eglCreateImageKHR` and `eglDestroyImageKHR` when an app uses EGL images. Run the
   existing offscreen, WebRTC and concurrent context checks on the applicable hosts.
4. **Measure presentation separately.** The [HWUI experiment](hwui-gpu-spike.md) measured
   9–11 ms for ANGLE readback in a different workload. Measure the new path against the 8.33 ms
   budget at 120 Hz. Probe the shipped ANGLE for `EGL_ANGLE_iosurface_client_buffer`, then compare
   synchronized IOSurface buffers and Metal composition with readback. Check capture parity,
   p95 frame intervals, missed presentations and idle and peak memory. Retain a headless Mesa
   path. Check unrelated launches and UI suites against the same build without the change.
5. **Validate Flutter release APKs.** LocalSend, Trudido, Sossoldi and TU Expense reach their first screen on a Mac and in the Linux image and
   take a tap (native.md "Flutter", which lists what is missing). `flutter-check.py` exercises text, scrolling and
   accessibility on `testapks/flutter-fixture`, and LocalSend's journey passes. Next: animations and scrolling at 120 Hz,
   then the other three pinned journeys.

## Rules
- **Native memory counts towards collection** (`NativeMemory`, running instances on macOS via `phys_footprint` and on
  Linux via `RssAnon` from `/proc/self/status` plus `HeapTrim.trimMalloc()`, from 2 s after the
  first frame). HotSpot never counts a Bitmap's pixels or HWUI's buffers, which a Cleaner frees only once the Java object
  is collected: flinging the test app's `apksim://bitmaps?list=1` (a new 720x400 bitmap per bound row) reached 8.5 GB
  and stayed at 6.2 GB idle, since a scroll allocates too little Java heap to fill the 64 MB young generation. Its
  shadow of `VMRuntime` gets what `NativeAllocationRegistry` reports (every allocation of 300 KB or more, every 384th
  smaller one) and reads the footprint, at most every 5 ms; past `-Dapksim.nativeGcMB` (64; 0 off; cold launches
  only, a standby reads it at boot) above what the last collection left, a thread `apksim-native-gc` runs a young
  collection (HeapTrim's eden fill), and a full one (at most every 2 s) when the young one freed under a quarter of
  that or what young ones leave has added up to twice it. A collection that frees nothing doubles the threshold (up to
  8 times). On a Mac with the default settings, if a young collection returns at least half the allowance,
  try the next one at 32 MB of growth. If that one frees little, go back to 64 MB without triggering a full
  collection on that account. The limit on accumulated growth since a full collection stays at 128 MB.
  An explicit `nativeGcMB` or Linux keeps the original policy. `HeapTrimCheck` exercises both policies.
  25 flings, two interleaved pairs (2026-12-12, cold, headless): peak 521-559 MB against 2.6-5.0 GB, idle
  after 476-512 MB against 4.8-7.3 GB, 113 fps average and p95 13.2-13.3 ms against 97-102 fps and 18-21.5 ms (the
  footprint without it is what slows frames: page faults and memory pressure). The full collections show as single
  frames of up to ~70 ms; an app that legitimately grows by 64 MB and more after its first frame (data, a picture
  cache) pays up to four of them (+64, +128, +256, +512 MB) until the threshold has doubled past its growth. `-Dapksim.nativeGc.log=true` prints each collection.
  With the shorter cache lifetime, eden return and earlier collections (2026-12-26, M4 Pro, five interleaved
  pairs against `ee445fba9`, macOS pressure warning then normal), median extra footprint while scrolling fell
  from 51 to 24 MB. Each cold headless launch opened `apksim://bitmaps?list=1` and waited 5.3 s for the idle
  trim. Subtract that run's settled `stats` footprint from its median `phys_footprint` (sampled every ~5 ms during
  25 `swipe 400 1570 400 260 105`, five `stats` reads 60 ms apart after each swipe), then take the median of
  those differences. Total scrolling footprint 137 → 113 MB, peak 213 → 166 MB, scaled cache at the last swipe
  31 → 11 MB, 112 → 116 fps. Warm idle on the home screen stayed at 88 MB (three pairs, 6 s, pressure warning).
- Some apps step their shader clocks at 30 Hz on purpose (the owner's does): idle shader screens at 30-60 fps can be
  by design. Measure 120 fps on interactions or the test app's Shader tab.
- A RenderNode whose last parent goes away (removed from every renderer's tree, or its renderer destroyed) loses its
  display list in HWUI and draws nothing until recorded again. `GpuRenderNode` closes a content raster only a frame
  after the content is drawn in the screen's tree again; destroying a HardwareRenderer also deletes the display lists
  of everything it draws, so it empties its root first.

## ART instrumentation screenshots

Fixed-size native EGL buffers carry the requested geometry through the swap. GuestSurface
scales them to a non-texture consumer with nearest-neighbour sampling. SurfaceTexture
receives the drawn size. A frame from before a default-size window resize still drops.
ArmNativeLibsTest exercises the native producer, a geometry reset and the next frame.

On the standalone engine, HardwareRenderer.setDrawingEnabled(false) keeps layout running
while Win.traverse defers drawing and frame commit callbacks. Re-enabling it wakes the
main thread. UiAutomation.takeScreenshot renders the windows there, handing the guest
its own frame buffer. It declines the whole capture if a shown window has FLAG_SECURE.
FrameworkTest checks the callback, pixel contents and secure case. An app's HardwareRenderer
(`SurfaceRenderer`) plays its RenderNode into the Surface's hardware canvas buffer on syncAndDraw
and submits its commit callback after the post. There is no separate presentation thread or vsync
scheduling. `SurfaceProducerTest` checks a recorded node's pixels through an ImageReader.

### ART property animation timing

ART's `ValueAnimator` reads the guest animation scale for its duration, start delay, play time and reverse position.
The public duration stays in animation time. A scale of zero finishes on the next frame. `DeviceStateTest` checks
zero, half and double duration. Live duration-scale listener callbacks are still missing.

## ART canvas transforms

GuestCanvas transforms a shadow offset as a vector and scales its blur by the square root
of the absolute affine determinant. Under perspective it projects the shape's center, its
offset and two unit steps, so moving a tilted view down the screen cannot turn its shadow
upwards. A single offset and radius approximate the transform across the shape.
DrawingTest compares the pixels of two tilted cards 1200 pixels apart.
Flattened Picture commands keep their replay boundaries so an inner setMatrix is relative
to the inner origin. Canvas.drawPicture saves and restores canvas state around playback.
Picture.draw(canvas) still plays directly on the supplied canvas.
