# Metal and MetalKit in software

What an app gets from `import Metal` and `import MetalKit` here, how it works, what it costs, what is guessed and what is missing. There is no
graphics processor in the container, so this is one: a device that runs its commands on the machine's own processor.

## When an app gets a device

`MTLCreateSystemDefaultDevice()` gives one to every app. `--ios-metal off` takes it away, for a look at what an app does on hardware without Metal. Only when an
app asks for a function of a compiled library is that function read, and what it needs that is missing here is an error of the library and a gap with the names of both.
A function of a kind that is not known is listed and refused in the same way.

The device says it is `apksim software renderer`, of the families Apple 1 and 2 and Common 1, so that apps ask for nothing newer: no ray tracing, no
mesh or tile shaders, no Metal 4 (whose classes work all the same for an app that does not ask), no capture (`MTLCaptureErrorNotSupported`). Buffers are at
most 256 MB, textures 16384 wide, samples 1, 2 or 4. Asking for more ends the app, as the validation of a device that is not Apple's newest does.

## The parts

| File | What it is |
|---|---|
| `gpu.h` | the interface of the engine: plain C, nothing of Objective-C, tested on Linux itself by `tests/metal/run.sh` |
| `gpu_format.c`, `gpu_sample.c` | pixel formats, vertex formats, textures, samplers |
| `gpu_run.c` | programs and their executor |
| `gpu_draw.c` | vertices, triangles, lines, points, depth, stencil, blending, several samples, resolving, mipmaps; and groups of threads |
| `gpu_msl.c` | the Metal Shading Language, from text to a program |
| `gpu_llvm.c` | LLVM's bitcode, from a module to a program |
| `gpu_air.c` | compiled libraries (`.metallib`): the container, and what compiled shaders call |
| `MTLDevice.m`, `MTLDescriptors.m`, `MTLCommands.m`, `MTLShaders.m` | the framework: resources, descriptors, encoders, pipelines and reflection |
| `gpu_blocks.c` | blocks of BC, ETC2 and EAC; those of ASTC and PVRTC are in `runtime/blocks.c` |
| `MTLIndirect.m`, `MTLMore.m` | indirect command buffers; samples of the time, residency sets, binary archives, files that are loaded |
| `MTL4.m` | Metal 4 |
| `MPS.m` | MetalPerformanceShaders |
| `CAMetalLayer.m`, `CAMetalDisplayLink.m`, `CVMetalTexture.m`, `MetalKit.m` | drawables and the way into the runner's picture, textures over pixel buffers, `MTKView`, `MTKTextureLoader` |
| `Effects.m` | SwiftUI's shaders over the pixels of a layer |

**A program** is a list of simple operations on columns. A column has one 32-bit value for every lane: every vertex, pixel or thread of a batch. An
operation does the same to all lanes, so that its loop becomes vector instructions of this processor. Lanes that go different ways are kept apart
by the number of the block that each wants next, and the lowest block runs first, so that they meet again. There is no machine code made at run time
and no library for it: LLVM's own would be 50 MB or more in the image, and the whole engine here is 0.4 MB. What an operation costs is about
one indirect jump for 64 lanes, not for each.

**Memory** that a shader reaches is checked: outside of the buffers of the app, a read gives 0 and a write is dropped, and a gap says so once. Pieces of memory may
overlap, as buffers without a copy do; each is taken away by its address and its length. Textures and samplers are numbers for a shader (handles), which hold a kind and a
place in a list: a number that an app made up, or one of a sampler where a texture is wanted, gives nothing.

**What shaders may not do**, whoever made them. `apxg_finish` checks each program before it may run: that every column, block, text, texture operation and sampler it names is there, that
blocks are whole, and that no input or result has more numbers than its attribute allows. At most 32766 blocks, 2 million operations, a million columns, 65536 lanes at once, 1 MB of
variables for a thread and for a group. `apxg_patience`, 5 seconds, is what one batch of lanes may take, and what the translation of one program may; a draw or a dispatch whose batches are each a
bit faster than that ends after 60. Its command buffer fails with `MTLCommandBufferErrorTimeout`.

**Commands** are kept as blocks and run on a queue of their own, in the order in which the buffers were enqueued, with their handlers, errors and
events. A buffer waits 10 seconds for an event at most. What a command mentions is retained until it has run.

**Presenting**: a `CAMetalLayer` has up to three textures. When the command buffer that presents one has run, its pixels become the layer's
contents, at most 60 times a second. `nextDrawable` waits one second and gives nil then, as documented.

## Shaders

*As text*: `gpu_msl.c` is written from Apple's published specification of the language. It has the preprocessor, scalars, vectors, matrices, structs,
arrays, pointers, references, functions, templates' uses in the library (`texture2d<float>`), function constants, argument buffers, atomics, barriers
and threadgroup memory, and the mathematics, geometry, integer, texture and derivative functions. A global `constexpr sampler` can
use parentheses for its settings. Inside `[[ ]]` the commas between attributes may be left out, as SPIRV-Cross writes them
(`[[user(locn1) flat]]`). Parameters of functions that are not shaders may have default values, except references. A struct with `__attribute__((packed))` before its name or after the closing brace has byte alignment
and no padding between members. The member types keep their own sizes. A struct may request a stronger alignment with
`alignas` up to 16 bytes. A helper function can have one type parameter, deduced from `T`, `T&` or `T*`. At each call
the compiler matches the signature with a placeholder, then reads it and the body with the inferred type. An ordinary
overload wins on equal conversions. Generated helpers may place `__attribute__((always_inline))` or `noinline` before
the return type. Both are hints here because all calls expand in place. Each invocation starts with a copy of its
buffer pointer so advancing the pointer cannot affect the next batch on that worker. The `indirectIndices` test
dispatches nine groups to exercise reuse. Explicit template arguments, multiple type
parameters, class and entry-point templates, lambdas, tessellation, mesh, tile and ray tracing, imageblocks,
`long` atomics and printing are outside this subset.
What it does not know is a compile error with its line, as
`MTLLibraryErrorCompileFailure`, and a gap.

The [MoltenVK 1.2.7 command shaders](https://github.com/KhronosGroup/MoltenVK/blob/v1.2.7/MoltenVK/MoltenVK/Commands/MVKCommandPipelineStateFactoryShaderSource.h)
use the same helper for 16- and 32-bit indices. They also use address-qualified `auto&` and `auto*`, advance a buffer pointer
and pass a local array to a helper taking `thread void*`. Shaders can prepare the standard Metal indirect draw, indexed
draw, patch and dispatch records in memory. The ability to prepare a record does not imply that its command can run.
Reference files (Apache 2.0, SHA-256, read only):
`MVKCommandPipelineStateFactoryShaderSource.h` `00e84cdc5c6e173739c34eb281d659508fd8105edc8d1a3b503abcd972556818`,
[`MVKDXTnCodec.def`](https://github.com/KhronosGroup/MoltenVK/blob/v1.2.7/MoltenVK/MoltenVK/Utility/MVKDXTnCodec.def)
`f98375b2c950320719f8e9a2a9b332eae15530ba38949e12d0717d53e34fa834`.

*Compiled*: a `.metallib` holds LLVM's bitcode in a container of Apple's. The bitcode is LLVM's published format, and `gpu_llvm.c` reads it, wherever
in a file it stands: types with and without typed pointers, constants, global tables, functions, metadata, and all instructions that code for such a
processor has. Calls are put in place, the blocks are put into the order that the executor wants, and phis become copies. What it refuses it
names: 64-bit floating point, integers of odd widths above 32 bits, vectors of addresses, indirect calls, recursion. Variables outside of functions are constants, or
memory of a group of threads. A module may compute some of its constants from others before anything runs (function constants): that is done for each program, and the code
behind a condition that is known then is left out, so that what it calls does not matter.
It is checked against clang: 24 functions, compiled at four levels for a phone's processor, have to give on 64 lanes what the same functions
give when they are compiled for this machine, and hundreds of damaged files have to end in an answer.

What Apple adds to LLVM is not published: the container, which metadata say what an argument is, what the functions are called that sample a texture or
take a sine. It is **learnt only from files that our own Xcode builds made of our own shaders** (`swift/fixtures`), and `gpu_air.c` has it. Known, from those that
Xcode 16.4 and 26.3 made for iOS 15 and 17 (`CheckEffects` by 27.2 too), which do not differ in what is called:

- the list of functions in the container, with name, kind and place of the module, one module for each function;
- the metadata of vertex, fragment, compute and visible functions: what each argument and each part of the result is, with types and names, from which reflection,
  argument encoders and pipelines are made; early tests and the largest group of threads. For iOS 15 the kind of memory is not said, and is taken from the type; of a
  pointer in an argument buffer it is not known then, and told as device memory (GUESS);
- function constants, those that follow from others, and arguments that are only there with one;
- samplers in the text of a shader, 64 bits each. Clamping to zero and to a transparent border are the same number there, and so here;
- the methods of textures: `sample` with level, bias, gradients, offset and least level, `sample_compare`, `gather`, `read`, `write`, sizes; atomics and barriers;
- how names are made: `air.`, `fast_` or not, a function of the language's library, and types (`air.fast_clamp.v2f32`, `air.clamp.s.i32`). So the name leads to the
  function that `gpu_msl.c` has for shaders from text. A name that leads nowhere is a gap with that name.

GUESS, as no fixture has them: arrays of cubes, of 1D textures and of textures with several samples, and gradients of cubes, called in the form of the others.

**Not known**, refused by name: functions for tiles, meshes, tessellation and rays, `simd_` and `quad_` functions, `[[barycentric_coord]]`, `[[stage_in]]` of
compute functions. What is compiled for iOS 11 and 12 (as Flutter's own shaders are) calls `sample` in an older form: without a least level, and
the pixel comes without the flag that says whether it is in memory. `ShaderOld11` showed it, whose libraries Xcode's compiler made for iOS 11, 12, 13 and 14; the version of the language alone
(`ShaderOld`, `ShaderOld21`) does not change the calls.

An app that `build.py` makes here has the text of its shaders in `default.metallib`, as Apple's compiler is not there; a library that does not start as a
compiled one is taken for text.

## SwiftUI's shaders

`colorEffect`, `distortionEffect`, `layerEffect` (on a view and in a `visualEffect`), a `Shader` as a style and `Shader.compile(as:)`. SwiftUI describes the
effect (`swift/SwiftUI/Draw/Shader.swift`), `Effects.m` finds the function, and QuartzCore's renderer gives it the pixels of the layer and all in it
(`ApxPictureFilter`). The function runs for the middle of each pixel, with the place in points, and colours premultiplied in sRGB's own curve. A
layer comes as Xcode's functions take it: the texture, two columns and an origin that lead from points to it, and the box that a place is kept in.
From the documentation: the arguments in front, what `maxSampleOffset` allows, and that a layer is sampled with a mixture of neighbours.

UNDOCUMENTED here: that an effect also runs for clear pixels of the view's rectangle; that a shader cannot give more colour than alpha (such light is cut);
that arguments jump when they change in an animation; what is
outside of the screen or of a clip around the view is clear for `layer.sample`. `dithersColor` is a gap. A shader that is not there, or whose
arguments do not fit, leaves the view as it is and a style clear, with a gap.

## What it costs an app

Metal and MetalKit are a library of their own, `build/Metal.dylib` (1 MB). The runner loads it when an app imports one of its symbols, or somebody asks for one by
name (`dlsym`, a class in a storyboard, SwiftUI for its first shader), and not because the app links it, as many Swift apps do that have no use for it
(`metal_wanted` in `runtime/macho.c`). `ApksimKit.dylib` has the 10.90 MB again that it had before.

Twelve launches with one library and with two in turn, under emulation: the start is the same within the noise, and so is almost the resident
memory: a small Swift app 63.3 and 63.2 MB (0.16 MB less of it written to), an app of UIKit without a window 37.7 and 37.9, Todo 110.8 and 110.9. The 0.6 MB that an
earlier measurement gave to Metal were not seen again.

**A full screen** (1179 x 2556, one triangle, `SPEED=1 tests/metal/run.sh`, the best of five, on a machine that others used too):

| Shader | x86-64, one thread | four | arm64 under QEMU, one thread | four |
|---|---|---|---|---|
| one colour | 111 ms | 55 ms | 1.3 s | 0.7 s |
| a gradient | 129 ms | 67 ms | 1.6 s | 0.8 s |
| `sin`, `exp`, `smoothstep` | 159 ms | 80 ms | 2.6 s | 1.3 s |
| a texture, linear | 340 ms | 173 ms | 4.2 s | 2.2 s |
| Mandelbrot, up to 64 rounds | 818 ms | 421 ms | 7.5 s | 2.6 s |

So 5 to 20 pictures a second of full screens on a machine without emulation, and one in a second or more with it. No arm64 machine was there to measure on. This is for tests, which want the right
picture, not a fast one.

**What makes it cheaper**, always with the same bytes as the long way, which `tests/metal/ways.c` compares on 2400 random scenes: a fragment function that gives one colour runs once, and
what it does to a byte that is there is kept in a table; squares of pixels that are all inside are found by one comparison; samples that hold the same are blended, compared and resolved
once; depth that a draw does not change is compared before the function runs, and only then; what the stencil does with a value is kept until another one comes; the usual blend and pictures of four bytes have loops of their own.
Both blend paths round the source and destination products before adding them. On arm64 a fused multiply-add in just one path
can move a channel across a byte boundary. One thing is our choice: a
place within 1/512 of the middle of a pixel is that pixel alone, so that a picture drawn at its own size reads one pixel and not four. For a page of 786 x 1704 with four samples, depth and stencil,
on one thread (native, and under QEMU after the first of these steps and after all):

| | before | now | QEMU, first steps | QEMU, now |
|---|---|---|---|---|
| draw, one colour | 268 ms | about 32 ms | 382 ms | 191 ms |
| draw, a picture | 325 ms | 71 ms | 1715 ms | 863 ms |
| resolve | 51 ms | 3 ms | 93 ms | 10 ms |
| clear of depth and stencil | 14 ms | 4 ms | 5 ms | 5 ms |
| fill of the stencil alone | 64 ms | 27 ms | 699 ms | 321 ms |

Measured and not kept: running what is the same for all pixels (loads from buffers, sums of them) once for each draw. Flutter's shaders have little of it, and its frames took as long as before.

## Metal 4

A command buffer of Metal 4 is a coat around one of the older kind, which is made at each `beginCommandBuffer` and goes to the queue at `commit`. The encoders are the older
ones as well and know what is new: a draw or a dispatch takes what the argument table has at that moment, addresses are checked when the work runs, and one compute encoder also copies.
A pass that is suspended and resumed is not stored and loaded between. Barriers and fences do nothing, as all work runs in order. The compiler makes pipelines on a queue of its own.
Not there: tensors and machine learning, acceleration structures, tiles and meshes, linked functions and dynamic libraries, archives, sparse mappings, pools of texture views.

## MetalPerformanceShaders

Filters for images run in C on the queue of the command buffer: scaling (bilinear, Lanczos), blur by Gauss, box and tent, convolution, Sobel, Laplace, median, least and greatest of an
area, dilation, erosion, thresholds, conversion, arithmetic, sums, histograms, statistics, reductions, pyramids. And products of matrices in float and half. A Gaussian blur is the
exact sum, so its cost grows with sigma. Not there: `MPSImage` and neural networks, rays, keyed archives of filters, and another colour space in a conversion, which is a gap.

## Guessed (UNDOCUMENTED)

- Descriptors of indirect command buffers inherit the pipeline state by default and not the buffers. A sample that was not taken is `MTLCounterErrorValue`; the samples of the vertex and the
  fragment stage are both those of the whole pass. A binary archive is a file of our own kind. `containsAllocation:` counts what was committed.
- `copyStatusToBuffer:` writes the status of the commands before it, also after one that failed or was cancelled. `MTLBufferLayoutStrideDynamic` is the same number as `MTLAttributeStrideStatic`.
- Metal 4: which error a table that is too large gives; invalidated entries of a counter heap are 0; `stages` of a compute encoder says what it can do.
- MetalPerformanceShaders: mirrored edges with and without the pixel at the edge; Lanczos of three lobes, widened to shrink; weights of a convolution are not turned round; Sobel is the length of both
  differences; the order of arithmetic is scale, operation, bias, limits; the layout of a histogram is colour by colour; `rowBytes` a multiple of 16; a median larger than `maxKernelDiameter` works too.
- A fresh or reset render pipeline descriptor has a mutable, empty vertex descriptor. Assigning a descriptor copies it.
  [MoltenVK 1.2.7's command factory](https://github.com/KhronosGroup/MoltenVK/blob/v1.2.7/MoltenVK/MoltenVK/Commands/MVKCommandResourceFactory.mm)
  configures the default descriptor in place for blits and clears (Apache 2.0, SHA-256
  `4e3485f64b772a87df698ff4f61ee8106985a63efab8935f3aeb85e383ac2671`).
- The texts of `MTLCommandBufferEncoderInfoErrorKey`, of the options and errors of `MTKTextureLoader`, and of the keys of `CVMetalTextureCache`.
- The domain and the code of a pipeline's error (`AGXMetalSoftware`, 3), and what errors say: a device's come from its driver.
- That `MTKTextureLoader` gives `rgba8Unorm`, or `rgba8Unorm_srgb` when the option for sRGB is not given.
- That a `CAMetalLayer` is opaque from the start. `presentsWithTransaction` changes nothing, and `colorspace` is kept and not used.
- That a command buffer makes the IOSurfaces of its textures busy from its commit until it is done. A completed handler runs on a queue of its own, one after the other; a
  scheduled handler runs before the work.
- `gpuAddress` is the address in this process, `gpuResourceID` a small number. An argument buffer is laid out as the C struct would be, 8 bytes for each resource.
- Halves are calculated as floats and rounded when they are stored.
- The numbers of the enumerations are from the reference of .NET for iOS (learn.microsoft.com), which prints them; Apple's pages have only the names.
  `swift/fixtures/MetalNumbers` compares them, and the sizes of the structures, with those of Xcode: built by 16.4, 26.3 and 27.2 all agree.

## Missing, and said when an app meets it

What compiled shaders lack (above); files of the kind
PVR, KTX, ASTC and DDS in `MTKTextureLoader`; `MTKMesh` and everything of Model I/O; tile, mesh and
object functions (and draws of patches in an indirect command buffer), ray tracing, linked functions and dynamic libraries, sparse textures and heaps, rasterization rate maps, the least level of a texture view,
compressed files of an `MTLIOCommandQueue`, a stage-in region that does not begin at 0, textures shared with other processes, kernels of Core Image in Metal's language, `CAEDRMetadata` (not available).
A texture in blocks that lies over memory of the app cannot be read by a shader.

## Checks

- `tests/metal/run.sh`: the engine on this machine, a few seconds (`SANITIZE=1` for the address and undefined behaviour checks, `ROUNDS=20000` for
  more damaged files). `safe.c` has what files, texts and programs that are wrong must not do, `fuzz.c` changes compiled libraries and texts at random places and runs what is still
  accepted (with `SANITIZE=1`, 600 rounds; `FUZZ=1 FUZZ_SEED=n` does the round n again).
  The Linux CI job `hostile-files` runs the default suite, including a byte comparison after a shader
  reads and writes four consecutive seven-byte packed records in device memory. `indirectIndices` checks two index
  widths in one kernel, nested deductions, address-qualified references, buffer layouts and array conversion.
  The language tests reject mismatched index types, recursion, leaked type parameters and invalid alignments.
- With `XCODE_FIXTURES` set to a folder of packages that Xcode made, `tests/metal/run.sh` uses Python's zipfile to extract the libraries
  and fails when it finds none. It runs their compiled functions: every library of the Shader... apps, for two systems each and those of ShaderOld11 for iOS 11 to 14, against what `gpu_msl.c` makes of the same text, on the same random numbers and pictures, with several values of the function constants: results, memory, pictures,
  discarded pixels and reflection have to be the same. Effects are compared with sums in C. Then hundreds of damaged copies. It says so when there are none.
- `swift/fixtures/CheckEffects` and `CheckShaderArguments`: each kind of effect and of argument, by the colours in the runner's picture. Packages of Xcode's in
  `build/swift-fixtures` go through the same check.
- `apps/CheckMetal`: the framework from Objective-C: that every method of its protocols is there, descriptors (including a pipeline built
  by setting vertex attributes directly on a new descriptor and its defaults after reset), resources, order, events, errors,
  drawing, computing, textures from pictures, and the pixels of an `MTKView` and of a `CAMetalLayer` in the runner's picture.
- `apps/CheckMetalMore`: textures in blocks, indirect command buffers, times, residency sets, archives, file loading, every filter of MetalPerformanceShaders, Metal 4 and
  the display link of a layer, by their numbers and pixels.
- `swift/fixtures/CheckShaders`: the same from Swift, with 23 shaders compared against sums in Swift. Built here it takes the shaders' text along.
- The packages of Xcode's in `build/swift-fixtures`: CheckShaders, MetalNumbers and the Shader... apps, by 16.4, 26.3 and 27.2.
- Published apps, with the runner's sandbox: CasaNative and WizardChat did not ask for a shader on their first pages.
  Delta needs the OpenGL plugin. RetroArch 1.22.2 uses Vulkan via MoltenVK 1.2.7. Its command library needs helper
  templates, its first blit configures the default vertex descriptor, and its generated shaders use inlining hints.
  With these changes RetroArch rendered its menu and quit with status 0. No game was tested.
  See the published app results in `swift/SwiftUI/DESIGN.md` for end-to-end coverage.
- `swift/fixtures/CheckFlutter`: a small Flutter app in Release, by Flutter's own tool on a Mac: buttons, a text field, a slider, a dialog, an animation, a picture's pixels, a list, a second page.
- klit (Flutter, a published app): it starts, draws its pages by Impeller, and answers touches and typing: its tabs, its search field with the cursor and what is typed, the box of
  suggestions, icons, text and the blurred bar were seen in the runner's pictures. There is no network in the container, so it has no content. Under emulation a frame takes from half a second to two
  and a half, by the size of what is blurred; Flutter waits one second for a picture to draw into and then leaves the frame out ("Waited 1.0 seconds for a drawable"). `nodes` stays empty: Flutter sends the
  root of its tree and nothing in it. CheckFlutter, our own app, gives its whole tree by the same way, and an app that wraps itself in `ExcludeSemantics` sends just such a root (tried with
  `flutter test`), so klit probably hides its own; it was not looked into. About one start in seven ended in a fault of QEMU itself (`QEMU internal SIGSEGV`).
