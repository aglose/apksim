# JNI in the optional DEX interpreter

The [standalone interpreter](art.md) leaves APK native code disabled by default. An app can catch
`UnsatisfiedLinkError` and use its Java implementation. To run native code, pass **both** `--engine art`
and `--allow-native` for a trusted APK. Host JNI code can read or change host files, use the network, start
processes and crash the whole simulator. The in-memory guest filesystem does not constrain host JNI.
On a Mac it stays inside [the sandbox](art.md#the-mac-sandbox), which denies your home folder and apksim's files.
The launcher refuses `--allow-native` with `--no-network` unless you also specify `--translate-arm64`.
That flag keeps all APK libraries in the interpreter, even when a host build is present.

## ARM64 Android libraries on macOS, Linux amd64 and Windows x64

Build the interpreter with JDK 17 or later. It includes an experimental AArch64 interpreter written
in Java, which also translates hot code to JVM classes. It runs Android ELF code from `lib/arm64-v8a/` without QEMU, a separate ELF bridge, a
Windows DLL or an APK rebuild. Use only APKs you trust.

```bash
scripts/build-art.sh
./apksim --engine art --allow-native --headless --control 7400 app.apk
```

```powershell
.\scripts\build-art.ps1
.\apksim.ps1 --engine art --allow-native --headless --control 7400 app.apk
```

On macOS and on x64 Linux and Windows, an APK with ARM64 libraries automatically takes this path when it has
no matching host JNI build or usable host ABI directory. Linux prefers the x86-64 directory when
present. Pass `--translate-arm64` alongside `--allow-native` to select ARM64 explicitly, including
for a mixed APK. For example, to capture the first frame offline on a Mac, run

```bash
./apksim --engine art --headless --allow-native --translate-arm64 --no-network \
  --shot first.png --exit-after-first-frame app.apk
```

The VM chooses one ABI for the whole process. Its startup log says
`interpreting ARM64 Android libraries`. Check `stats` for actual execution. `arm64Calls` counts JNI
calls, `arm64Instructions` counts execution steps including bridge traps, and `arm64Bytes` counts
live guest mappings. Those mappings are already included in heap and process memory.

The engine maps ELF segments from the APK, resolves dependencies and relocations, and executes constructors and
`JNI_OnLoad`. An import that apksim lacks stops the app only when it is called, and the message names it. Read-only
pages of large library segments and system fonts are read on demand. For compressed libraries with
such segments the engine first inflates the library into a temporary file, up to 256 MiB per library.
When the app goes quiet, the engine can release those pages and read them again on demand. On large native heaps a background
worker also compresses private pages in memory. Reading or writing one restores it on demand.
Shared buffers stay resident. The guest's allocation limit is unchanged.

- **Instructions**: all of ARMv8.0, with NEON, the AES and SHA extensions and the common atomics. `scripts/art-arm64-diff.py`
  compares every instruction shape in an APK's libraries with an Apple silicon CPU. SVE is not there.
- **Speed**: cold code is interpreted. Each instruction is decoded once, and what was decoded is dropped when the app goes
  quiet. Code that has run 3,000 times is translated to JVM classes on another thread, and the app changes over to a class once
  the JVM has compiled it. On an M-series Mac that is about 750 million ARM instructions a second in an app, 1.3 billion in a small loop.
  Translated functions call each other directly. A 4 KiB page of interpreted code keeps 2 KiB of branch counts at the
  default threshold. Counts saturate while translation is pending, and only translations and direct calls need entry
  slots, allocated in groups of 32. Thresholds of 32,767 and above use 32-bit counts.
  Memory is fastest in whole 64 KiB pages: malloc's blocks over 8 KiB, windows and
  large assets begin a page of their own.
  `-Dapksim.art.arm64.translateAfter=N` changes the number, and 0 interprets everything.
  The first tap in a Flutter app takes about 0.35 to 0.6 s to show on an M-series Mac, and later ones 0.1 to 0.2 s. The first one
  runs new code, and Skia draws the ripple's shader without a GPU, in 150 to 330 million instructions.
- **C library**: memory, strings, stdio, formats, math, time, threads, mutexes, condition variables, semaphores, barriers, TLS,
  `epoll`, `poll`, `select`, timers, event and memory files, `mmap`, `dlopen`, signals between threads, zlib, and system calls made
  directly with `svc`. Guest pointers address memory of the VM only, and no system call reaches the host's kernel.
  `inotify` and extended attributes answer with an error, and there are no other processes or terminals.
- **Bad accesses**: a handler for `SIGSEGV` runs with the exact registers and can go on elsewhere, which Go needs for a
  nil pointer. Without one the app ends with a native stack trace, as on a phone. Java code cannot catch it.
- **Sockets** between threads of the app stay inside the VM, also with `--no-network`, and so does a Java `Socket` to a
  loopback port on which native code listens. Other connections need the network.
- **libandroid**: loopers, assets, `ANativeWindow_lock` on surfaces, bitmaps, hardware buffers in memory, and the Choreographer.
  Software producers can request fixed-size RGBA_8888 or RGBX_8888 buffers with
  `ANativeWindow_setBuffersGeometry`. Posting scales the image to the surface. Setting both dimensions
  to zero restores the surface size.

The limit is 384 MiB of guest memory per VM.

### Libraries from a child DEX loader

For an app that loads an APK or DEX from its private files, use all three options
`--allow-native --translate-arm64 --no-network`. The interpreter resolves the child's library
search path inside guest storage. It reads ARM64 libraries from private files or from the
`lib/arm64-v8a` entries of a guest APK. No guest path goes to a host dynamic loader. The
interpreter limits an archive or library to 64 MiB. The loader owns its JNI registrations
and dependency lookup. The same file cannot be loaded by a second class loader.

The Compose sample tests include two loaders with the same class names, nested callbacks
from JNI_OnLoad, and a lookup of an already loaded library. Hidden shared-library APIs,
dependencies on the app's private libraries and process-wide ELF symbol groups are gaps.

### Flutter, React Native and Go

- **Flutter** apps run, with real text, taps, text fields, dialogs and recreation. The engine starts them with software
  rendering, because there is no GPU for native code: `--enable-impeller=false --enable-software-rendering`.
- **React Native** apps run with Hermes, Fabric, Reanimated, Yoga and Expo modules. A bundle of plain JavaScript instead of
  Hermes bytecode is slow to start: with 11 MB, a video conference app takes 12 seconds to its first screen on an idle M-series Mac, and longer on a busy one. JavaScriptCore is untested.
- **Go** libraries run, goroutines, garbage collector and HTTP server included.
- **No GPU**: `eglGetDisplay` returns `EGL_NO_DISPLAY`, and `vkCreateInstance` finds no driver, as on a device whose GPU
  driver did not load. Code with a software path uses it. Maps and animations that only draw with OpenGL ES (MapLibre, Rive),
  `GLSurfaceView` and WebRTC video stay empty. They need a software OpenGL ES 2: a GLSL ES compiler, a triangle
  rasterizer with depth, stencil and blending, textures and framebuffers, and EGL surfaces on `ANativeWindow`. None of it exists yet.

Measured on an M-series Mac with other work running: first frame and idle footprint after an interaction and two recreations.

| App | First frame | Footprint | Default engine's |
|---|---|---|---|
| Flutter budget app | 1.3 s | 156 to 159 MiB | 235 MiB |
| Flutter gallery | 1.1 to 2.0 s | 221 to 230 MiB | 250 MiB |
| LocalSend (Flutter) | 2.5 to 6.6 s | 202 MiB | 311 MiB |
| React Native radio app | 0.4 s | 166 to 181 MiB | 199 MiB |
| React Native app with a Go daemon | 0.5 s | 230 MiB | 266 MiB |
| React Native video conference app, plain JavaScript | 0.4 to 0.5 s | 298 to 310 MiB | 345 MiB |

## Same-architecture Android shared libraries on Linux

On a Linux host with a JDK 17+ and a C compiler, build the optional ELF loader once alongside the jar.

```bash
scripts/build-art.sh
scripts/build-art-elf.sh
./apksim --engine art --allow-native --headless --control 7400 app.apk
```

The bridge uses apksim's ELF loader and Bionic compatibility code. An x86-64 JVM takes
`lib/x86_64/libNAME.so`, an arm64 JVM takes `lib/arm64-v8a/libNAME.so`. The bridge resolves dependencies in
the same ABI directory. Without `work/art-elf.so` an APK library must already be loadable by the host linker.
This generally excludes Android libraries that depend on Bionic.

The first request for an Android library with the bridge extracts that ABI's shared objects to a private
temporary directory. Allow disk space for them. The limit is 256 MiB per library and 1 GiB for the directory.
The engine maps the code into the Java process. Its resident memory contributes to `stats`'s
`footprintMb`, outside `heapUsedMb`.

## Host builds on Windows, macOS and Linux

An app with its own JNI code can include a host build under `assets/apksim/jni/`. For example,
`System.loadLibrary("mathdemo")` looks for the file below. On Linux this asset takes precedence over
the Android library. Use `arm64` in place of `x86_64` or vice versa to match the JVM's architecture.

| Host | APK entry |
|---|---|
| Windows x64 | `assets/apksim/jni/windows-x86_64/mathdemo.dll` |
| Apple Silicon | `assets/apksim/jni/macos-arm64/libmathdemo.dylib` |
| Linux x86-64 | `assets/apksim/jni/linux-x86_64/libmathdemo.so` |

Use the host's JNI headers and linker. Only the selected host asset is extracted, so its dependencies
must already be available to the host. Windows x64 and macOS can also interpret Android ARM64 libraries as described above.

```powershell
.\scripts\build-art.ps1
.\apksim.ps1 --engine art --allow-native --headless --control 7400 app.apk
```

## Supported calls on the host JNI path

- Static and instance native methods can take and return Java primitives, strings and arrays of those
  types. The interpreter preserves a receiver's identity for calls on the same declaring class.
- The JVM supplies JNI operations on these values. The library can export JNI `Java_*` functions or call
  `RegisterNatives` from `JNI_OnLoad`. A native exception reaches guest code.
- With `FindClass`, `GetStaticMethodID` and `CallStatic*Method`, a library can call an ordinary DEX
  method, including one in a class without native declarations. Instance methods work on the receiver
  passed to a native call. The same restrictions on parameter and return types apply in both directions.
  Looking up the class alone leaves the DEX initializer untouched.
- The loader looks up a library by name inside this APK. A guest cannot request an arbitrary host file
  through `System.load`. Host JNI runs with the permissions of the simulator process.
- The JVM classes the library sees contain native declarations and forwarding methods. Guest fields,
  class inheritance, object construction by JNI, callbacks from native-created threads, Android framework
  JNI and hardware graphics are unsupported.
  A library relying on these can fail to initialize or crash. An app requiring them may still run on
  the default engine.

## Host JNI checks

After building, `python3 scripts/art-jni-check.py` compiles a small host library using the JDK headers and
a C compiler. It runs the checked-in gaps fixture's DEX with this library, including duplicate loads, two
independent VMs, a thrown exception and refusal when disabled. An existing local ComposeApp build adds
instance method checks. The test library calls the activity's own `say(String)` during `JNI_OnLoad`.

On Linux, after building the ELF bridge and the repository's ComposeApp debug APK, run
`python3 scripts/art-jni-check.py --compose` to also exercise that **unmodified APK's own Android libraries**.
On Linux x86-64 the file fixture opened, read, wrote and closed a temporary file. A second fixture verified
that loading a dependent library preserved an earlier explicit native registration. Five Android libraries
exercised dependency lookup and callbacks into the APK's Kotlin code. A late registration test called
back during class initialization, then repeated the lookup and registration 127 more times and checked
the resulting method each time. Builds with the optional `onloadresult` libraries also test retries after
a rejected `JNI_OnLoad` result. These checks exercise individual classes in isolation.

## ARM64 checks and measurements

```bash
python3 scripts/art-arm64-check.py --compare 3 --cycles 500
python3 scripts/art-arm64-apks.py --fetch --rounds 1000
```

The first command needs Linux x86-64, a C compiler, JDK headers and a working default engine.
It compares the same DEX with the same two C libraries compiled for each architecture. The check
requires at least a 50% reduction in median idle RSS, checks the on-screen result after every
recreation, and fails on guest mapping growth or more than 32 MiB of idle process growth.
For a Windows run use `python scripts/art-arm64-check.py --windows powershell --cycles 500`
without the Linux comparison.

On Linux amd64 with JDK 24, the three-pair median was **72 MiB** for ART with ARM64 translation
and **176 MiB** for the default engine with x86-64 libraries, a **59.1% reduction**. Over 500
recreations, the two-worker fixture made 16,533 JNI calls and executed 2,602,247 ARM64 steps.
Live guest mappings stayed at 337,828 bytes. Idle process RSS went from 72 to 76 MiB after cooldown.
Windows x64 Java 17 and 25 under Wine 10 also passed 500 recreations. A native Windows x64 run with JDK 22 also passed 500 recreations. Live guest mappings
stayed at 337,828 bytes and the idle working set went from 68 to 72 MiB in that run.
The Windows workflow exercises the fixture on
Windows with both PowerShell launchers.

The second command downloads three public releases from GitHub to `work/arm-corpus/` and
checks their pinned SHA-256 digests. Omit `--fetch` for cached runs. The script first maps and
relocates all 18 ARM64 libraries with placeholder imports. It then executes selected functions
with the real interpreter and checks outputs in separate JVMs. The final stage attempts a normal
headless app launch. Use `--launch-rounds 3 --require-start` to require three cold launches and a
non-blank PNG from each app. A single-color screenshot fails even if the framework logs a frame. The strict run also exercises the Gallery media permission flow
and the Clock alarm tab through the controller whenever those apps reach a frame. Each attempt prints exit statistics, including attempts stopped by
unsupported operations. These samples measure the process at exit and can differ from idle memory.

| Release | Translated code checked over 1,000 rounds | App startup |
|---|---|---|
| Fossify Gallery 1.14.3, ARM64 only | Brightness, contrast, AndroidX conics and 400 Brotli decompressions | Media permission flow reaches the search field on Linux |
| Fossify Clock 1.6.0, ARM64 selected | AndroidX conic conversion | Displays the current time and changes tabs on Linux |
| LocalSend 1.19.1, ARM64 only | Dart JNI reference round trips and 4,000 atomic increments across four threads | Draws its interface, changes tabs and survives recreation |

Gallery and Clock use their own DEX bindings. LocalSend uses its DEX for Dart JNI and calls
the DataStore JNI exports directly because its release omits those DEX declarations. All three
kept the same live guest bytes after a warm-up. A second Linux run with `--rounds 10000` completed
90,012 JNI calls across the three APKs, including warm-up, plus 4,000 measured Brotli decompressions.
The live mappings after each test matched the warm-up exactly. The process RSS samples at the
end of these native tests were 63 MiB for Gallery, 59 MiB for Clock and 63 MiB for LocalSend.
On Linux amd64, Gallery and Clock each produced first frames on three consecutive cold launches.
These tests exercise the APK's actual views. They do not establish Gallery thumbnail display,
alarm delivery, stopwatch timing or LocalSend transfers.
The pinned Gallery and Clock builds passed their interaction checks on both hosts. The fixture's
idle savings cannot be extrapolated to these releases. See the Windows wrapper workflow for the
manual, read-only Windows x64 run with the `release_apks` input.

With the repository's debug ComposeApp and JDK 22+ SQLite support, `scripts/art-check.py` also
runs the Compose UI suite with ARM64 selected. It calls the APK's JNI methods for dependency
lookup, Kotlin callbacks, registration during class initialization and a file-backed shared
counter in the guest filesystem.
