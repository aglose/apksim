# JNI in the optional DEX interpreter

On the [ART engine](art.md) an APK's ARM64 libraries load without an option, as on a phone and on the default engine. On an
Apple silicon Mac they run on the processor, inside [the sandbox](art.md#the-mac-sandbox), which denies your home folder and
apksim's files. Everywhere else, and with `--no-sandbox` or `--network replay`, the engine interprets them, which gives them
no access to the computer. Three options change that:

- `--no-native` keeps an APK's libraries out. An app can catch `UnsatisfiedLinkError` and use its Java implementation.
- `--translate-arm64` interprets the libraries on a Mac too.
- `--allow-native` runs them on the processor with `--no-sandbox` too, and loads [host JNI builds](#host-builds-on-windows-macos-and-linux)
  from the APK. Use it for a trusted APK only: such code can read or change host files, use the network, start processes and crash the whole
  simulator. The in-memory guest filesystem does not constrain it.

`--no-network` holds for native code in the sandbox. Without the sandbox the launcher refuses `--allow-native` with it, unless
you also pass `--translate-arm64`, which keeps all APK libraries in the interpreter even when a host build is present.

The app can list and read its ABI's shared libraries in `ApplicationInfo.nativeLibraryDir`,
including libraries stored uncompressed in the APK. A device can leave this directory empty
for uncompressed libraries. The guest files are read-only and use no app storage quota.
The directory supports up to 256 MiB per library and 1 GiB in total.

An APK's own ARM64 libraries run in one of two ways:

| | Runs the code | Access to the host | Where |
|---|---|---|---|
| [Natively](#arm64-android-libraries-on-an-apple-silicon-mac) | The Mac's processor | Your account's, inside the sandbox | Apple silicon Macs, the default there |
| [Interpreted](#arm64-android-libraries-in-the-interpreter) | The engine, in Java | None | macOS, Linux amd64 and Windows x64 |

ARM64 libraries can use the NDK's `AConfiguration_*` functions to read the configuration of a particular
asset manager, including the locale, density, layout direction and grammatical gender of an override context.
Matching compares explicit locale fields. It does not use Android's full likely-script and region-distance tables.

## ARM64 Android libraries on an Apple silicon Mac

With `--engine art`, an APK's `lib/arm64-v8a` libraries run on the Mac's processor. The default engine's ELF
loader and Bionic layer map and link them. JNI, the app's files, sockets, windows, input, assets and OpenGL ES remain the
engine's own, so an app sees the same guest files and screen in both ways.

```bash
# From apksim/ in a source checkout (or use the installed `apksim` command)
./apksim --engine art --move-shared-data --headless --control 7400 app.apk
```

The startup log names the way, and why:

- `running ARM64 Android libraries natively, with this account's access to the host, inside the sandbox`
- `interpreting ARM64 Android libraries: REASON`

The engine checks every library before it runs any. One that cannot run natively leaves the **whole app** to the interpreter,
because libraries call each other. The reasons are:

- **A library made for 4 KB pages** with writable data on a page of its code. macOS has 16 KB pages, which cannot be writable
  and executable. `--move-shared-data` moves that data. A few libraries cannot be moved, and the log says which.
- **Go code**, whose runtime needs signal handlers of its own.
- An installation without `runtime/libartelf.dylib`, or a library the loader cannot read.

A library named in `--skip-library` does not count. `stats` shows `arm64Native=1`, and `arm64Instructions` stays 0.

What to know about native code:

- **It is not isolated from the engine.** It can call macOS directly. On a Mac [the sandbox](art.md#the-mac-sandbox) is what
  confines it, so your home folder and apksim's files stay closed to it. With `--no-sandbox` nothing does. For an unfamiliar
  library use `--translate-arm64 --no-network`, which gives its code no way to the host.
- **A bad memory access ends the process** with a native stack trace. The app's own signal handlers do not run, so an app
  that recovers from `SIGSEGV` needs `--translate-arm64`.
- `madvise(MADV_DONTNEED)` leaves a library's static data as it was.
- Files mapped as shared are copied between native memory and the guest's file at each call into the engine. Large mappings
  make those calls slower.
- Libraries stay mapped until the process ends.
- Hardware OpenGL ES is not there in either way.

## ARM64 Android libraries in the interpreter

Build the interpreter with JDK 17 or later. It includes an experimental AArch64 interpreter written
in Java, which also translates hot code to JVM classes. It runs Android ELF code from `lib/arm64-v8a/` without QEMU, a separate ELF bridge, a
Windows DLL or an APK rebuild. Use only APKs you trust.

```bash
scripts/build-art.sh
./apksim --engine art --headless --control 7400 app.apk
```

```powershell
# Run from the apksim subdirectory of the repository.
.\scripts\build-art.ps1
..\apksim.ps1 --engine art --headless --control 7400 app.apk
```

On Linux and Windows an APK with ARM64 libraries takes this path. A Mac takes it for the reasons above. With `--allow-native`
a matching host JNI build comes first, and on Linux x86-64 the APK's x86-64 directory. Without that option,
ART ignores both even when the APK also contains ARM64 libraries. Add `--translate-arm64` to select ARM64
for such a mixed APK. For example, to capture the first frame offline on a Mac, run

```bash
./apksim --engine art --headless --translate-arm64 --no-network \
  --shot first.png --exit-after-first-frame app.apk
```

The VM chooses one ABI for the whole process. Its startup log says
`interpreting ARM64 Android libraries`, with a reason where the Mac could have run them. Check `stats` for actual execution. `arm64Calls` counts JNI
calls, `arm64Instructions` counts execution steps including bridge traps, and `arm64Bytes` counts
live guest mappings. Those mappings are already included in heap and process memory.

The engine maps ELF segments from the APK, resolves dependencies and relocations, and executes constructors and
`JNI_OnLoad`. If a library is packaged as `libfoo.so` but declares the SONAME `libfoo.so.1`, load
`libfoo.so` before a library that needs `libfoo.so.1`. A bare name can match an already loaded SONAME.
The interpreter looks for an exact filename in the APK and honors `RTLD_NOLOAD`.

JNI string calls accept both standard and modified UTF-8. As on Android, a surrogate pair comes
back as four bytes, an embedded NUL as two. The C library's `mbrtoc16` and `c16rtomb` keep the
other half of a pair across calls in the conversion state. Wide printf and scanf calls count
Unicode code points and use UTF-8 for files. Collation follows the C locale, with English day
and month names. Column widths are approximate for some Unicode characters. `strptime` handles
common date and 24-hour time fields, without time zones.

Dependency scanners can read the names of built-in libraries from ELF headers under `/system/lib64`.
Some unavailable NDK media constructors return null, and optional media keys and interface IDs can be null.
Other missing function imports stop the app when called, and the message names the function. Read-only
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
  A timer or an asynchronous pipe can signal a specific guest thread. Blocked standard signals
  coalesce. Thread-directed real-time signals queue in order. A guest can inspect pending signals
  and wait for a signal with or without a timeout. `signalfd` and `signalfd64` read blocked signals,
  also through `poll`, `select` and `epoll`. A thread sees its own signals in the descriptor. The main
  looper cannot watch one. There is no process-wide delivery or SIGEV_THREAD callback.
  Condition variables and semaphores support realtime and monotonic deadlines. Threads can use
  an app-supplied guest stack (16 KiB to 8 MiB) and run cleanup handlers on `pthread_exit`.
  An `SA_ONSTACK` handler uses the registered alternate stack. A nested handler continues below
  the interrupted stack pointer. A thread cannot replace an alternate stack while using it.
  The interpreter supports PI futex lock, trylock, unlock and requeue within one VM, including
  shared aliases. Waiters acquire in FIFO order. Host priorities do not change. There is no
  cross-process locking. On JDK 21 and later, detached interpreted pthreads beyond 256 or the available
  platform slots use virtual threads. These report zero per-thread CPU time and create new unshared
  EGL contexts in software. They cannot bind or share an existing GPU context.
  Busy ARM64 loops periodically yield to other virtual threads. Scheduling is best effort.
  Competing loops, Java code, pinned host calls and signal handlers can still delay them indefinitely.
  The guest allows up to 1,024 workers and timers combined, including at most 512 platform workers and timers.
  The `android_res_*` functions can resolve a single address question through a pollable guest
  descriptor. Network selection, resolver flags and general DNS packet forwarding are unavailable.
  `MADV_DONTNEED` clears whole anonymous pages of a library's `.bss` and preserves its file pages.
  Libraries can redirect standard descriptors with `dup2`. Android log messages still go to the
  simulator log. Raw calls to change user and group IDs only accept the guest's own identity
  or the leave-unchanged value where allowed.
  Guest `/proc/self/maps` includes anonymous and file mappings. A library can copy between its
  own accessible guest buffers. These operations do not read any other process. Fixed shared
  writable file views need 64 KiB alignment and must be replaced or unmapped as a whole. While
  such views are live, shrinking the file or growing it beyond its backing capacity fails.
  Read-only `popen` accepts the same limited guest commands as `Runtime.exec`. A command can
  take up to 4 KiB and its output up to 64 KiB. There is no host shell or child process.
  Native and Java workers share the [512-thread limit](art.md).
  `TMPDIR` names the app's private cache. `mkostemp` honors append and close-on-exec flags.
  For a regular guest file, `SEEK_DATA` sees data through the last byte and `SEEK_HOLE` finds EOF.
  `gzopen` reads and writes regular guest files, including `gzprintf` and `gzvprintf`.
  Gzip seeking and descriptor adoption are unavailable. Long double square root and rounding
  to a long use all 113 bits of precision. Parsing long doubles still uses double precision.
  `fts`, `ftw`, `nftw` and `glob` walk guest storage. Glob supports wildcards and simple brace alternatives.
  It lacks tilde expansion and alternate directory functions.
  Native `user.*` extended attributes share the guest file's values with Android's `Os` calls.
  `fallocate` can extend files or reserve guest space with `FALLOC_FL_KEEP_SIZE`. Reservations last for the
  guest's lifetime. Extended attributes survive guest restarts and saves to a named data slot. There are no other processes or terminals.
- **Bad accesses**: a handler for `SIGSEGV` runs with the exact registers and can go on elsewhere, which Go needs for a
  nil pointer. Without one the app ends with a native stack trace, as on a phone. Java code cannot catch it.
- **Sockets** between threads of the app stay inside the VM, also with `--no-network`, and so does a Java `Socket` to a
  loopback port on which native code listens. Other connections need the network.
  `socketpair` makes Unix domain pairs of streams, datagrams or `SOCK_SEQPACKET`. `sendmsg` over a Unix socket can
  carry up to 253 descriptors of any kind (`SCM_RIGHTS`) and the app's own credentials. `sendmmsg` and `recvmmsg` move
  several messages a call. A `NETLINK_ROUTE` socket lists the loopback addresses and answers no other question.
  Two sockets that only messages to each other still hold are not closed.
- **libandroid**: loopers, assets, `ANativeWindow_lock` on surfaces, bitmaps, hardware buffers in memory, and the Choreographer.
  `ASharedMemory` and Java's `SharedMemory` share bytes through guest descriptors. A protection change limits new
  shared mappings. Earlier mappings keep their access. Map without `MAP_FIXED` and unmap the whole view at once.
  Native frame callbacks and callbacks for pipes, socket pairs, eventfds and timerfds run
  on the main looper, a HandlerThread or a native thread calling `ALooper_pollOnce`.
  Vsync callbacks report one frame timeline. Network sockets and inotify require native polling.
  Software producers can request fixed-size RGBA_8888 or RGBX_8888 buffers with
  `ANativeWindow_setBuffersGeometry`. Posting scales the image to the surface. Setting both dimensions
  to zero restores the surface size.

The limit is 384 MiB of guest memory per VM.

### Libraries from a child DEX loader

For an app that loads an APK or DEX from its private files, use
`--translate-arm64 --no-network`. The interpreter resolves the child's library
search path inside guest storage. It reads ARM64 libraries from private files or from the
`lib/arm64-v8a` entries of a guest APK. A library APK can be separate from the DEX path,
including for an in-memory loader. It contributes no classes. No guest path goes to a host dynamic loader. The
interpreter limits an archive or library to 64 MiB. The loader owns its JNI registrations
and dependency lookup. The same file cannot be loaded by a second class loader.

The Compose sample tests include two loaders with the same class names, nested callbacks
from JNI_OnLoad, and a lookup of an already loaded library. After building both sample APKs, run
`python3 scripts/art-guest-check.py --offline-child-only` to check all eight cases in this mode.
The full suite keeps its default launch policy and reports those refusals separately.
Hidden shared-library APIs,
dependencies on the app's private libraries and process-wide ELF symbol groups are gaps.

### Flutter, React Native and Go

- **Flutter** apps run, with real text, taps, text fields, dialogs and recreation. The engine starts them with software
  rendering, which launches faster and takes less memory: `--enable-impeller=false --enable-software-rendering`. With `--renderer metal`
  and ANGLE ([Metal](art.md#metal)) it draws with Skia on OpenGL ES. Impeller stays off, because ANGLE lacks the extension it smooths edges with.
- **React Native** apps run with Hermes, Fabric, Reanimated, Yoga and Expo modules. A bundle of plain JavaScript instead of
  Hermes bytecode is slow to start: with 11 MB, a video conference app takes 12 seconds to its first screen on an idle M-series Mac, and longer on a busy one. JavaScriptCore is untested.
- **Go** libraries run, goroutines, garbage collector and HTTP server included.
- **OpenGL ES** runs on the Mac's GPU when ANGLE is installed ([Metal](art.md#metal)), for ARM64 code too. Otherwise software OpenGL ES supports EGL window surfaces on `ANativeWindow` and pbuffers.
  Java EGL14 and translated native EGL share handles and current bindings. The ES 2 and ES 3
  subset draws textured and colored triangles with depth, culling and blending.
  [Rendering limits](art.md) include the shader subset and missing framebuffer objects.
  GPU-dependent libraries can still fail. Vulkan has no driver.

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
must already be available to the host. The Android ARM64 libraries of an APK need no such build, as described above.

```powershell
# Run from the apksim subdirectory of the repository.
.\scripts\build-art.ps1
..\apksim.ps1 --engine art --allow-native --headless --control 7400 app.apk
```

## Supported calls on the host JNI path

- Static and instance native methods can take and return Java primitives, strings, arrays and guest
  objects whose types the peer loader can name. The interpreter preserves a receiver's identity for
  calls on the same declaring class.
- The JVM supplies JNI operations on these values. The library can export JNI `Java_*` functions or call
  `RegisterNatives` from `JNI_OnLoad`. On Linux with `work/art-elf.so`, native `<clinit>` and `<init>`
  methods also bind through both exported names and `RegisterNatives` (host JNI builds loaded without
  `work/art-elf.so` do not rewrite `"<clinit>"` or `"<init>"` in HotSpot). A native exception reaches guest code.
- With `FindClass`, `GetStaticMethodID` and `CallStatic*Method`, a library can call an ordinary DEX
  method, including one in a class without native declarations and an interface method. Instance methods
  work on the receiver passed to a native call. Looking up the class alone leaves the DEX initializer
  untouched.
- The peer class exposes guest constructors and abstract interface methods. `NewObject` runs the guest
  constructor. Guest fields, including a Kotlin `INSTANCE`, stay off the peer, so `GetFieldID` fails
  with `NoSuchFieldError`.
- The loader looks up a library by name inside this APK. A guest cannot request an arbitrary host file
  through `System.load`. Host JNI runs with the permissions of the simulator process.
- Callbacks from native-created threads, Android framework JNI and hardware graphics remain unsupported.
  A library relying on these can fail to initialize or crash. An app requiring them may still run on
  the default engine.

## Host JNI checks

After building, `python3 scripts/art-jni-check.py` compiles a small host library using the JDK headers and
a C compiler. It runs the checked-in gaps fixture's DEX with this library, including duplicate loads, two
independent VMs, a thrown exception, refusal when disabled, and native `<clinit>` / `<init>` checks (with
exported symbols, `RegisterNatives` in `JNI_OnLoad` and later, and the checked-in `libinitfixture.so` when
`work/art-elf.so` is built on Linux). `JNI_OnLoad` also looks up an interface
method and an app exception constructor on the gaps fixture. An existing local ComposeApp build adds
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

On an Apple silicon Mac, `python3 scripts/art-arm64-check.py --cycles 200` runs the fixture both ways and checks that the
native run interpreted no instruction. It checks that a mixed APK uses ARM64 by default, that an offline launch with
`--allow-native --no-sandbox` is refused and that a missing loader falls back to interpretation.
`python3 scripts/art-guest-check.py --native-arm64` runs the sample's native tests on the processor, among them its loader tests
that the engine supports. `scripts/art-sandbox-check.py` has an Android library ask macOS's kernel itself for files outside
the sandbox.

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
