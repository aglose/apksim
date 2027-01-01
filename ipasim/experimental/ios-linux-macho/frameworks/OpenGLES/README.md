# OpenGL ES over Mesa

`runtime/gles.c` opens Mesa's `libOSMesa.so.8`, a software renderer, when an app makes its first `EAGLContext`. The library is **not in the
image** but in the plugin `opengl` ([PLUGINS.md](../../PLUGINS.md)): without it `EAGLContext` answers nil, as on a device that lacks the version asked for, with the gap
`OpenGL ES (the plugin "opengl" is not there: PLUGINS.md)`. An app that only links the framework opens nothing and pays nothing.

## What it costs, and why it is not in the image

Ubuntu 24.04, arm64 (`noble-updates`), December 2026:

| Package | to fetch | on disk |
|---|---|---|
| `libosmesa6` 25.1.7 | 3.3 MB | 14.6 MB |
| `libllvm20`, which it needs to compile shaders | 29.3 MB | 135.8 MB |
| `libdrm2`, `libxml2`, `libicu74`, `libedit2`, `libbsd0` | 11.7 MB | 39 MB |
| together | 44 MB | 187 MB |

The plugin holds the first two, 47 MB to fetch and 152 MB on disk, and in place of the last row 6 KB of our own (`plugins/opengl/unused.c`): LLVM is
linked with libxml2 (and so with 36 MB of ICU) for the manifests of Windows programs and with libedit for its tools' command line, Mesa with libdrm for
graphics cards, and drawing in memory calls none of it. The Dockerfile puts the stand-ins in their place with patchelf; Mesa's and LLVM's own code
is Ubuntu's, unchanged.

That is still two fifths of the size of the image, for the few apps that draw with OpenGL ES. EGL without a surface is larger (`mesa-libgallium` 46 MB
and the libraries of X11, Wayland and GBM, besides LLVM). A Mesa built without LLVM would be small, and its other renderer needs
more than 4 seconds where this one needs 0.05 (600 x 400 pixels, emulated processor). What would make it smaller is a Mesa linked with an LLVM of the arm64
back end alone, without its other targets, tools and debugging formats: by estimate a third of the size. It was not built, as LLVM would have to be
compiled for it, an hour and more, and again for each update.

An image that has Ubuntu's `libosmesa6` installed works as before: without the plugin the runner asks the system for `libOSMesa.so.8`.

Mesa is under the MIT licence and LLVM under Apache 2.0 with LLVM's exception; nothing of them is in this repository. The names, values and
signatures of `sdk/include/OpenGLES/ES2` and `ES3` are made from the Khronos registry's headers (MIT licence, notice in the files).

A process has about 60 MB more with the library open and 100 MB with a context. The first use of each shader compiles it, which on an
emulated processor takes seconds (`GALLIVM_PERF=no_opt` in the runner's environment makes that shorter and the drawing half as slow again). No time was taken on a real
arm64 machine.

## What is there

- `EAGLContext` for versions 2 and 3, share groups, contexts on several threads; `CAEAGLLayer` with its three colour formats. Presenting
  reads the renderbuffer back into a picture that becomes the layer's contents.
- The functions of OpenGL ES 3.0 and those of the extensions in `ES2/glext.h`, 330 in all, and shaders in GLSL ES 1.00 and 3.00.
- `GLKView` with depth, stencil, four samples and `snapshot`, and `GLKViewController`.
- GLKit's `GLKBaseEffect`, `GLKReflectionMapEffect` and `GLKSkyboxEffect`, whose shaders are written for what is switched on and follow the formulas of
  OpenGL ES 1.1, and `GLKTextureLoader` for pictures, cube maps and PVR files (PVRTC, ETC and RGBA8; no atlases, no depth, not turned over). Without the plugin
  GLKit's mathematics and the properties of effects work; `prepareToDraw` does nothing and the loader fails with `GLKTextureLoaderErrorInvalidEAGLContext`.
- `CVOpenGLESTextureCache`: a texture gets a **copy** of the pixel buffer. What is drawn into the texture through a framebuffer is written to the buffer
  by `glFlush` and `glFinish` (which each read such a texture back as long as its framebuffer is bound); without one of them it is not there. What is written to
  the buffer after the texture was made does not reach the texture: an app has to ask the cache for another one, as most do for each picture.

OSMesa has contexts of desktop OpenGL 3.3 only. `gles.c` holds what differs: shaders without a `#version`, formats in BGRA and unsized
floats, what the context says of itself, the older extensions, and four functions with several arguments on the stack, which Darwin packs
and Linux does not.

## What is not

- OpenGL ES 1 (gap `EAGLContext: OpenGL ES 1 is not available`), ASTC blocks of the HDR kind (magenta, with a gap; other ASTC textures and PVRTC are decoded to RGBA8 before Mesa gets them, `runtime/blocks.c`), shaders
  of 3.1.
- `presentRenderbuffer:atTime:` and `afterMinimumDuration:` present at once. The contents of a renderbuffer stay after it was presented,
  also without retained backing.
- Framebuffer 0 is a small buffer that nobody sees; on a device there is none, and drawing to it is an error.
- A program whose attributes leave place 0 unused may draw nothing, as in desktop OpenGL's older profile. Not looked into.
- What a shader is allowed to do beyond OpenGL ES's limits (sizes, precision) is Mesa's to say, so an app that works here may still fail on a phone.

UNDOCUMENTED, so guessed: the texts of `kEAGL...` constants, the errors of the texture cache, and that a `GLKView` whose
`enableSetNeedsDisplay` is NO does not draw when it appears. In GLKit: the numbers of the loader's errors and the enumerations; the colours of a new effect's lights
(white), material and constant colour; that vertices without a colour are white; that a texture named 0 is left out; that normals are made one long; that a sky box looks up the
cube map by the scene's own directions; that an answer without a queue comes on the main one. The documentation says that fog is on to begin with; here it
is off, as otherwise every app that does not know of it would draw nothing but fog.

## How it was checked

`apps/CheckOpenGLES` reads pixels: version 2 over a layer with depth, a BGRA texture and vertices in the app's memory; version 3 in a `GLKView`
with instances, a vertex array, a uniform block and four samples; blits, array textures, half floats, share groups on a queue, the
older way to resolve samples, a pixel buffer's texture, a controller's frames, and GLKit's effects against the formulas and its loader's textures, texel by texel, in both versions. Where the library is missing it checks the refusal
only, and says so; `APKSIM_TEST_OPENGLES=1` makes it insist. CI does both on arm64: the image as it is, and with the plugin that its job
`plugin-opengl` builds. Under emulation it is the refusal alone.
