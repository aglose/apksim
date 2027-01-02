# Native code: the ELF loader, the bionic shim, the window

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Standalone DEX interpreter

The [JNI path](../art-jni.md) of the ART engine selects one ABI per VM. `Main.chooseNative` chooses a `GuestNatives.Mode`
once per launch, including instrumentation. `OFF` keeps libraries out (`--no-native`, or no ARM64 library by default).
An APK with ARM64 libraries gets `ARM64` inside the sandbox on an Apple silicon Mac, where `HostArm` runs them on the
processor when it can. Elsewhere, for replay or with `--translate-arm64`, it gets `INTERPRET`. Both use `ArmRuntime`
even if the APK also has a matching host JNI build. Only `--allow-native` without `--translate-arm64` gives
`ALLOW_HOST`, where `GuestNatives.enable` looks for a host build or a Linux library first. A fresh guest after an app
restart reuses the mode. Declared processes receive the original native options and choose for themselves.
The rest of this section is about the interpreter. `ArmElf` streams ELF segments into `ArmMemory`, resolves dependencies and
relocations, installs static TLS and runs constructors. `ArmCpu` and `ArmSimd` decode AArch64 in place.
`ArmJni` maps guest table calls to DEX objects and callbacks. `ArmLibc` handles selected Bionic calls.
Guest addresses never become host pointers. The interpreter handles guest file descriptors, file
status after unlink, local socket pairs, a subset of pthread synchronization and NEON shift-accumulate
instructions. A translated bundled SQLite driver executed opens, prepares and steps on macOS.
Guest sockets follow the network options. Loopback within the VM still works offline. EGL contexts are on the GPU
where ANGLE is (rendering.md "ART on the GPU").

In the interpreter, `ArmSyscalls` passes the calling guest TID into `ArmSync` for PI locks. Private keys
use the guest address. Shared keys use the backing and offset so different mappings contend. A contended
unlock installs the next owner before waking it. Waiters check for a departed owner while parked. There
is no host priority donation or cross-VM handoff. `WAIT_REQUEUE_PI` and `CMP_REQUEUE_PI` move a waiter
from the condition to the target lock under the same monitor. One deadline covers both queues.
`ArmPiRequeueTest` checks shared aliases, timeouts, FIFO order and owner exit. The sample's shared
round still needs `fork`.

`ArmRuntime` releases the attachment after TLS and signal cleanup. Only a joinable pthread retains
its result. The first 256 detached interpreted pthreads use platform threads when slots are available.
On JDK 21+ additional ones use virtual threads with stable guest TIDs. They can park without tying
up a carrier. To let another virtual pthread break a spin loop, the overflow CPU yields at the first
dispatch check after 65,536 instructions. It checks after each translated region, which can itself
run about a million instructions. Platform CPUs keep the usual 1,000-region batch. The single-carrier
test starts two more pthreads behind 600 parked ones and needs the second to stop the first.
The yield is best effort. Multiple runnable loops on the same carrier can still delay other work.
Guest Java loops, pinned host calls and separately dispatched signal handlers can monopolize a carrier.
Overflow workers' per-thread CPU clocks read zero. New unshared EGL contexts use software. Binding an existing GPU context
fails with `EGL_BAD_ACCESS` and sharing one fails with `EGL_BAD_ALLOC` because the native context
belongs to one OS thread. `ArmDetachedTest` checks a busy group, 600 simultaneous pthreads, the combined cap of
1,024 and the Java 17 fallback. Platform workers and timers still share a limit of 512.

`ArmDns` handles a single IN address question. Localhost and unmapped .invalid names stay in the VM.
A bounded executor uses `GuestNet.addresses` for external A, AAAA and address-only ANY queries.
Closing the descriptor discards late replies. A running JDK lookup may still complete. `ArmDnsTest`
checks readiness, cancellation, mapped addresses, malformed questions and the offline policy.
`ArmMemory` tracks the anonymous pages beyond the last file page of each ELF segment for
`MADV_DONTNEED`, including rollback on load failure.

`ArmFiles` keeps console output on the open description, so a saved stderr survives `dup2` onto a pipe.
C streams use the same descriptor lookup as raw writes. Android logging stays separate. `ArtProc` uses
the open node for rename and deletion, and one pipe identity for both ends. The ID syscalls reuse the
guest's Bionic checks. An invalid `ppoll` timespec fails before waiting, even if a descriptor is ready.
`sigaltstack` validates flags and the ARM64 minimum of 5,120 bytes before writing the previous state,
including when the caller reuses one structure. `ArmRuntime.State.signalTop` selects the alternate
stack on first entry and preserves the interrupted pointer on nested delivery. While active, the
stack reports `SS_ONSTACK` and changes fail with `EPERM`. Bionic's fortified `sendto` puts the buffer size before the flags. `ArmCRuntimeTest`, `ArmLibcTest`,
`ArmElfTest` and the sample's `NativeLoaderTest` cover these paths.

`ArmSignals` starts Java threads with SIGQUIT, SIGUSR1 and SIGPIPE blocked. Pthreads inherit
their creator's mask. The first standard signal keeps its siginfo. Thread-directed real-time
signals queue per number. Synchronous waits consume the selected events without running their
handlers. An ignored signal outside the wait set does not interrupt the wait. An exit releases
undelivered entries from the guest's 8,192-event quota. No host signal mask changes.
`ArmSignalsTest` checks inheritance, coalescing, timeouts and delivery order.

`ArmSignalFd` is signalfd over those same queues. A descriptor is a set and `O_NONBLOCK`, shared by its duplicates,
and holds no signals. Reads and polls look at the calling thread's queue, found by its TLS because a handler can run
on another host thread. So `sigtimedwait` can still take what a descriptor shows, and closing one loses nothing.
`ArmSignals.send` wakes the looper's monitor after it lets go of the inbox's lock (the order is looper, then inbox).
Different from Linux: a signal the thread does not block goes to its handler and never to the descriptor, and a read
goes on after a handler where Linux can answer EINTR. `ALooper_addFd` works for a thread that polls, not on the main
looper. `fstat` and `/proc/self/fd` do not know the descriptor. Natively run libraries do not have it: their
signals are in `bionic_signals.c`, their descriptors here. Checked with `ArmSignalFdTest` and
`NativeLoaderTest.signalfdReadsBlockedSignals`.

`ArmSockets` implements local Unix pairs and batched datagrams in the interpreter. `ArmUnix` holds
the open file behind each `SCM_RIGHTS` entry until receipt or discard, so closing the sender's number
does not affect the recipient. Received numbers get their own close-on-exec flags. Release unread
entries outside the looper monitor. `ArmUnixTest` checks these lifetimes and the two `NativeLoaderTest`
cases exercise transfer and batching through JNI. There is no cycle collector for sockets held only
by each other's messages. A bound socket held only in a message loses its name until receipt.
Inotify watches stay active during transfer. Epoll sets in transit lose a closed number's watch
even if another number still names the open file. A full receiving table reports `MSG_CTRUNC`,
including when 1,024 signal descriptors are already open.
Closing a Java wrapper drains unread rights outside the looper monitor so a waiting reader sees EOF.

`ArmStreams.popen` uses the same in-memory `GuestProgram` parser as the Java process API. Only
`r` and `re` are accepted. The writer is closed before returning the read pipe. `pclose` returns
the saved wait status. `ArmPosix` keeps the C search table and group record in guest memory.
A half-full table adds a larger block so `hsearch` entry pointers remain valid until `hdestroy`.
`ArmCRuntimeTest` covers the stream, close-on-exec, command refusal and table lifetime.

`ArmSystemFiles` delegates maps and smaps to `ArtProc`, which combines the ELF ranges with
`ArmMaps` reservations. Snapshots include guest protections, file offsets and inodes. Shared
writable file views occupy whole 64 KiB table entries. A fixed replacement needs an aligned base
and exclusive space through its final entry. Only a whole view can be replaced or unmapped.
`GuestFiles` pins the backing array while any translated view is live. Below 1 MiB the first view
reserves up to twice the current file size, capped at 1 MiB. Shrinking or outgrowing that backing
fails until the last unmap. `ArmElfTest` checks growth from 32 to 64 KiB, file reads after writes
through both views, the unused tail and an adjacent reservation. In smaps an inaccessible reservation
has its virtual size and zero estimated resident pages.
`ArmLibcTest` checks a large reservation and a moved read-only mapping. The interpreter implements
`process_vm_readv` and `process_vm_writev` only between buffers in its own guest arrays. A fault
after an accessible page returns the number of bytes copied. The host execution path has no new
memory access. `ArmCRuntimeTest` covers inaccessible pages, directions and foreign IDs.

Translated `ASharedMemory` and Java's `SharedMemory` use the same `Descriptors.SharedRegion` array.
`ArmMemory.mapShared` gives each `MAP_SHARED` view its own guest pages. A page keeps the region's protection
mask at map time for `mprotect`, even after close. The array may begin before the view, so accesses use
the checked path with the array offset. No fixed placement or partial unmap for these views.
Checked by `ArmLibcTest` (offset aliases and page protection) and `NativeLoaderTest`'s three shared memory tests.

`ArmRaw` reads the two array offsets once with `Field.getLong`. JDK 25 widened the fields from int
to long. Binding either field type directly broke the jar when run on the other JDK. The ARM64 fixture
passed on Windows with 22 and 25 as either the compiler or the runtime.

`TMPDIR` starts at the guest's cache, as does `java.io.tmpdir`. Changing the variable leaves the property alone.
`ArmFiles` counts a `mkstemps` suffix in bytes, uses exclusive creation and passes through `mkostemp` flags.
Guest files have no internal holes. Seeking data or a hole at or past EOF gives ENXIO.
Checked with `GuestFilesTest`, `ArmCRuntimeTest` and the sample's file transfer and errno tests.

The interpreter's `getdents64` and `readdir` include both dot entries. They take inode and type
from guest metadata without opening files or following links. Entries synthesized outside the tree
can have `DT_UNKNOWN`. The four character devices supply Linux poll masks, with only read readiness
on `/dev/random`. The twelve xattr calls (also system calls 5–16) share `GuestOs` checks and the
guest NIO store. A regular file descriptor keeps the attributes of an unlinked file.
`fallocate` (also system call 47) and `posix_fallocate` check and grow the file under the write lock.
`KEEP_SIZE` charges guest quota through the requested end and increases the block count without
changing EOF. No hole punching or range moves. Data slots save xattrs. Reservations expire when the guest exits.
A secondary process cannot set reservations or read or change xattrs through the file protocol.
Checked with `ArmCRuntimeTest` and the sample's `extendedAttributesAreLinuxs`, `roomIsSetAsideForAFile`,
`rawFileCallsAnswerAsTheKernel` and `characterDevicesPollAsOnLinux`.

`ArmWalk` uses `GuestFiles` for `fts_*`, `ftw`, `nftw` and `glob`. The guest reads Android LP64 structures
and supplies the comparator and callbacks. The walk keeps each parent entry through its second visit and updates
all live entries when their shared path buffer moves. A walk that changes directory sets the base of relative
native file calls in this VM and restores it on close. A chain of short names passed to `mkdirat` can make a
directory key up to 16,384 characters long, even though a single name passed to a system call must fit in PATH_MAX.
The guest has one device. Checked with the sample's `ftsWalksAsAndroids`, `ftsListsAFolderOfTheDevice` and
`nftwAndFtwWalkAsAndroids`. `ArmLibcTest` checks glob separately because the sample's combined test also calls
`popen`, which the engine refuses. No alternate glob directory functions, tilde or nested brace expansion.

When ARM64 translation is active, `GuestFiles` lists the built-in libraries under `/system/lib64`.
`ArmElf.systemStub` gives dependency readers an ELF header, program headers and a SONAME. The linker resolves
the name directly. There is no executable code in those files. For direct imports, `ArmRuntime` supplies null
cells for absent media format keys and OpenSL and OpenMAX interface IDs. The optional NDK media constructors
in `missingImport` return null with ENOSYS. These fallbacks stay invisible to `dlsym` (`ArmNativeLibsTest`).

`GuestFiles` exposes the selected ABI's direct `.so` entries under `ApplicationInfo.nativeLibraryDir`.
`ArmApkLibraries` uses `ApkIndex.mapEntry` on first read, with a 256 MiB limit per library and
1 GiB total. Stored entries need no extraction on Unix. Unlike a device with
`extractNativeLibs=false`, ART also lists uncompressed entries in this folder. This provides an
openable path for an unwinder. For a library in a split, `GuestFiles` also records the APK entry path returned by
`findLibrary`. The interpreter and host bridge report that path in `dladdr`, `dl_iterate_phdr` and `/proc/self/maps`.
The exact entry path opens the same read-only library node as the extracted path. Offsets are relative to the
library. `HostArm` registers the names before loading any module. `SplitPackageTest` loads a library found only in a split. Child libraries keep their own loader paths. The files are read-only and outside
the data slot. In both ARM64 modes, maps and smaps give file-backed pages the guest path, inode
and page offset. Whole zero-fill pages are anonymous. Checked by `GuestFilesTest` and the sample's
unwinder copy, library path and proc tests. The unwinder fixture's signal loop is x86-64 only.

The installed APK can be over 2 GiB, so a guest file's size and every place in one are `long`: `GuestFiles.Node.size`
and `Cursor`, and with them `File.length`, streams, channels, `android.system.Os`, native `fstat`, `lseek`, `pread` and
`mmap`, media sources and the file protocol between an app's processes. Files the app writes stay within the 1 GiB
quota, so a write past it fails with ENOSPC and the arrays that hold small files keep `int` indexes. Reading a whole
file over 2 GiB into one array is an IOException, and `FileChannel.map` of over 2 GiB an IllegalArgumentException
before anything is copied. Before, `install` failed on such an APK and left its folder without
`base.apk` and `lib` (issue 1804). `GuestFilesTest` checks it with a sparse APK whose entries and directory start past
2 GiB, `DescriptorStatusTest` a place past an int's range in another process's file. `DexFile` and a class loader
given the APK's path still refuse one over 64 MiB (`GuestDex`), and ZIP64 is not read (`ApkIndex`).

For the APK's own libraries, `ArmElf.loadFile` looks up an exact filename first. A bare `dlopen` or
`DT_NEEDED` may also use the first loaded image with that SONAME. Neither a path nor a Java load
aliases a different APK entry by SONAME. `RTLD_NOLOAD` stops before opening the ZIP, and a versioned
name that is missing from the ZIP needs a preload by filename. Relocations search earlier global
libraries in the same namespace before the load's breadth-first group. A handle still sees its own
group. `RTLD_NEXT` looks past the caller in the global list, then in its dependencies. Libraries
linked with `-z global` and app libraries opened with `RTLD_GLOBAL` enter that list. The child's
file lookup stays in `GuestDexNative`. Checked with the sample's SONAME, scope and OnLoad fixtures.

`ArmJni` follows the UTF rules of `jnistrings.h` below, including a terminating zero for an empty
UTF region. Bounds errors leave a pending guest exception and the buffer untouched.
`ArmStrings` uses strict UTF-8 for libc, with eight-byte conversion states for partial input or
the remaining UTF-16 surrogate. The implicit states occupy TLS bytes 216–255 after the thread's
`struct tm`. `__get_h_errno` uses the int after `errno` in the interpreter. Native execution keeps
the shim's resolver error. `ArmJniTest`, `ArmCRuntimeTest` and the sample's UTF and libc fixtures
cover these calls, GNU `strerror_r` truncation, regex errors and Android's `pathconf` numbers.

The interpreter keeps Android's C locale in guest memory. `ArmTime` uses bionic's `nl_item` numbers
and English names for `nl_langinfo`, `strftime` and the date and 24-hour fields of `strptime`.
`ArmStrings` compares wide strings by code point, folds case one character at a time and approximates
column widths for common East Asian and emoji blocks. `ArmLibc` supplies the signal name and text
tables and uses the same guest lookup for `dlvsym` as for `dlsym` (the version is ignored).

`ArmFormat` reads a byte or a four-byte character at a time from the format. A wide call measures
width, precision and `%n` in code points. A narrow printf's `%ls` stops before a partial UTF-8
character. `ArmStreams` keeps a wide scanf's delimiter in the guest stream even across buffer
fills. `freopen` replaces the guest descriptor and buffer at the same FILE address. Checked by
`ArmCRuntimeTest` and the sample's locale, scanf and variadic fixtures. `ArmZlib.bindFile` keeps
gzip handles out of `ArmLibc.pure` so they always use guest descriptors. The JDK gzip streams
wrap a regular guest file's cursor. The descriptor owns the cursor across duplicates. The
`exec` family reports guest lookup errors for explicit paths and never starts a process.

`ArmMath` rounds Android's binary128 `lroundl` and `llroundl` directly from Q0. For `sqrtl`,
the integer square root and its remainder decide the last bit, even for subnormals.
`fesetround`, `nearbyint`, `rint`, FRINTI and FRINTX share the CPU's FPCR. FPSR records
invalid and inexact results of `sqrtl` and inexact integer rounding where requested.
Other floating-point arithmetic still uses Java rounding. Checked with `ArmCpuTest`,
`ArmCRuntimeTest` and the sample's numbers fixture.

`native/artmetal.m` (`libartmetal.dylib`, built by `build-native.sh`) is the ART engine's Metal renderer, called through
`java.lang.foreign`. `native/vulkanprobe.c` is in no build: `scripts/art-vulkan-probe.sh` compiles it. The Mac sandbox enforces
`--no-network` for host JNI too. Outside it, `Main` refuses host JNI with `--no-network`. Worker shutdown frees the thread's stack and TLS.

`ArmWindow` keeps a native producer's requested buffer size separate from the consumer's. A zero pair
restores the surface dimensions. The lock reports the chosen format and stride. On post, `GuestSurface`
scales a fixed buffer to the current size and treats RGBX as opaque. A producer following the surface
still loses a frame if it resized during drawing. `ArmLibcTest` checks sizes, format reset, pixels,
invalid requests, lock exclusion and guest memory after release. Translated ARM64 EGL shares the software display with Java GLES.
It supports windows and pbuffers, without a hardware display or arbitrary GPU extensions.

During idle trim, `ArmMemory` releases full pages read from immutable files. Writable subpages keep
the entire page resident, even after protection changes back to read-only. To let workers finish an
in-flight read, the page table gets a new entry with the same backing and protection while existing
readers keep the old array. For a read-only segment of at least four pages, `ArmElf.Source` uses
the APK directly for stored entries and a single read-only mapping from `Apk.readEntry` for deflated
ones. The temporary file uses delete-on-close. The mapping outlives the ZIP stream and supplies
later segments too. `ArmElfTest` checks reload after APK deletion, partial tails, private changes
and concurrent reads.

At 96 MiB of committed guest pages, trim also starts one `ArmIdle` worker. On a large native heap
the cold private pages can be much larger than the code. The worker takes a 64 KiB snapshot, deflates
it outside the memory lock, then checks the mapping and every byte again before replacing the array.
Each visit takes the memory monitor and tries the exclusive side of the native call lock without
waiting. Native entries hold its shared side, including nested calls, except while parked in a futex
or polling wait where no array is in use. Keep every new entry under that lock or the memory monitor.
A busy guest can keep the worker out. It gives up after 30 s of waiting or when the guest closes.
A compressed page still counts against the guest limit. `ArmElfTest` checks active calls, concurrent
changes, cross-page reads, partial discards and freeing a compressed allocation.

On the host JNI path, `GuestNatives`
creates a class loader per VM, parented to the platform loader. Its copy of `GuestNatives.Load` calls
`System.load` so that JNI looks up the right loader. `NativeClass` emits JNI declarations, forwarding
methods and guest constructors. Guest app code stays in DEX. Each forwarder
uses a typed method handle to re-enter the interpreter, preserving return values and Java exceptions. What comes out of a
native method or `JNI_OnLoad` is the app's exception, whatever its type: the library may have made it, and a platform method
may throw `UnsupportedOperationException` as Android's does. Only a call back into Java that the engine cannot answer is not.
It is marked (`GuestStack.failed`, launch.md), so it ends the run and the app cannot catch it, unless the native code clears it (`NativeTest`).
`run_onload` clears it too, on the Linux ELF bridge: a `JNI_OnLoad` that returns `JNI_ERR` gives an `UnsatisfiedLinkError` in its place.
Looking up a peer class leaves the guest's static initializer untouched. Native `<clinit>` and `<init>`
declarations (issue 1855) are emitted on the peer as `$apksim$clinit` and `$apksim$init` because HotSpot
rejects `ACC_NATIVE` on `<clinit>` and verified `<init>`, and `target` looks them up under those names.
Native calls cache a method handle
and marshal raw DEX words through the interpreter's primitive conversions. The receiver and its peer hold
each other directly so a JNI global reference keeps the guest alive, without a VM-wide map that could
invoke guest equals or hashCode. Guest fields stay off the peer.

On Linux `scripts/build-art-elf.sh` builds `work/art-elf.so` from the Docker loader sources with
`APKSIM_STANDALONE_ART`. In that build `nativeLoad` skips bindings to the default framework's classes and
its class-lookup hooks; `nativeInstallInitHook` installs a once-per-process `RegisterNatives` wrapper
(pinning its bridge copy with `RTLD_NODELETE`) that only rewrites `"<clinit>"` and `"<init>"` to
`"$apksim$clinit"` and `"$apksim$init"`. The interpreter's separate `dev.apksim.ElfLoader` has the same
binary name to match the existing JNI entry points and lives only on the standalone class path.
The bridge and ABI directory are private copies per loader. The loader binds exports before `JNI_OnLoad`
(including `Java_...__0003cclinit_0003e` and `_0003cinit_0003e`),
dependencies first, recording which modules have already been bound. The existing Linux ABI supports
direct JNI function pointers. Windows and macOS take host builds on this path.

For #1455, the standalone loader records the Java main thread's Linux TID when native support is enabled.
It passes that ID to the private bridge before loading the first APK library, even when a worker does
the load. The guest sees the PID for this thread through Bionic gettid, pthread_gettid_np and the
syscall wrapper for SYS_gettid. Other threads keep their Linux IDs. This leaves the host kernel,
inlined system calls and host JNI libraries untouched. The standalone bridge also exposes
`ro.build.version.sdk` for NDK headers that inline the API level lookup (#1366).
Interpreted ARM64 code gets every other property from the guest's `android.os.SystemProperties` (`ArmLibc.property`, #1672), so it
reads what Java does; the host JNI path has only the API level and the codename.
Run `python3 scripts/art-issues.py --native --case NativeIds` after rebuilding both the jar and the bridge.

### The ART engine: ARM64 libraries on the processor

`libartelf.dylib` is this directory's ELF loader and bionic shim built with `APKSIM_ART_BRIDGE` and without the parts that
belong to the default engine (its JNI bridge, windows, GL, assets, audio). `artbridge.c` joins it to the engine's Java:

- **One implementation of Android, two processors.** `ArmRuntime.answer`, `ArmJni`, `ArmLibc`, `ArmWindow` and the rest are
  the interpreter's, and answer a natively run library too. JNIEnv, JavaVM and every import the engine serves are assembly stubs that
  save the AAPCS64 argument registers in a `Frame` and call `HostArm.enter(index, frame)`. `ArmMemory` then reads and
  writes real addresses (`ArmRaw`'s address accessors). It refuses only the first 64 KB, as null with an offset.
- **Who serves an import** (`HostImports.of`): memory, strings, maths, malloc, pthread, semaphores, clocks, signals and `dl*`
  are bionic's (a call to Java for each would cost more than it does, and TLS and setjmp must be native). Whatever else `ArmLibc` binds
  is the engine's, so files, sockets, looper, windows and identity are the guest's. The remainder is bionic's, or missing.
- **A stub may be on a stack the JVM does not know:** a coroutine's, one the app gave a thread, or the small one a raw `svc`
  runs on. HotSpot checks sp against the thread's stack, so `on_java_stack` moves to the thread's own: below the sp
  the `svc` came from, or else half way down. Threads that a library starts get 512 KB more than it asked for.
- **Threads** attach as daemons at their first call and detach in a key destructor. Thread ids count down from 2^22, Linux's
  limit, in both ways (`GuestThreads.tidOf`; on Linux they are the kernel's): a PI futex keeps its owner in 30 bits.
- **Signals:** `bionic_signals.c` remembers handlers and answers `sigaction`, as in the default engine. HotSpot's own are the ones installed.
  Native ARM64 uses that same library for `sigpending`, `sigwait`, `sigwaitinfo`, `sigtimedwait` and their 64 forms. The
  interpreter has its own queue and cannot see a signal that native `raise` or `pthread_kill` left pending.
- **Shared mappings** of guest files are `ArmMemory.Alias`: the Java array, a native copy and a snapshot, merged by
  `sync()` at each call boundary. Only bytes that differ from the snapshot move, so both sides can write to one page.
  All of a mapping is read then, so unmapping or protecting a part of one succeeds and changes nothing (`in_shared`).
- **Memory the engine allocates is zeroed**, as the interpreter's is: its strings and structures leave out their last zeros.
- **Each VM has its own copy** of the dylib and a class loader for it, since the loader's tables are static. The copies
  are in a temporary folder of the launch. A closed VM's copy stays loaded, with its thread keys (a process has about 500). When
  fewer than 160 are left, after some 110 small apps, `start0` refuses and later apps of the process are interpreted.

`HostArm.prepare` decides before any code runs. It extracts the libraries and asks `elf_refuses` about each: the page layout,
with a dry run of `--move-shared-data` on a scratch copy, and a Go build ID. One refusal and the whole app is interpreted, with
the reason in the log. `--translate-arm64` and `--network replay` never get here. With `--no-network` a library may
still run on the processor inside the Mac sandbox. Outside it, an offline launch uses the interpreter.

The way is a property of the VM, so a check can hold both to the same answers: `NativeWay.enable` in the Java tests
follows `-Dapksim.art.test.native=true` and fails if the libraries ran the other way.

Checked on an Apple silicon Mac: `HostArmTest` (JNI both ways, two VMs, shared arrays and parts of them, bad addresses, apps until the thread keys run out), the native and input fixtures, the
sample's loader, descriptor, bitmap and EGL tests (`art-guest-check.py --native-arm64`), a Flutter app and two release apps
of the corpus. In one run each on a busy Mac the Flutter app's first frame took 5.8 s natively and 20 s interpreted.

Not done: Go, the app's own signal handlers, `MADV_DONTNEED` on .bss, unmapping a closed VM's libraries, mixing the two ways in one app.

### ARM64 libraries loaded by a child DEX loader

With offline ARM64 interpretation (`--translate-arm64 --no-network`), a guest DEX loader can
also load ARM64 libraries from the guest filesystem. `DexLinks` keeps the caller for
`System` and `Runtime` load calls from a child. `GuestDexNative` looks up a library in
that loader's path or accepts a guest absolute path. An archive member must be an
exact `lib/arm64-v8a/libNAME.so` entry. For an archive outside the DEX path, `findLibrary`
checks the member with the same bounded reader without adding the archive's classes. Both files and archives use only guest storage,
with a 64 MiB input limit. There is no host JNI fallback for the child.

The ARM interpreter shares the VM's memory budget across namespaces. The linker
identifies a guest file by its guest inode and, for a ZIP, its entry. A second loader
must have its own copy. Dependencies and export searches stay in the same namespace.
Each nested JNI call and `JNI_OnLoad` saves and restores the current namespace, so
`FindClass` uses the defining loader even when a callback calls into another plugin.
Registrations use the guest's loader-specific descriptors. `GuestDexTest` uses the
ARM64 sensor fixture to exercise the dependency constructor, callbacks, registration,
a second copy and refusals. `DexLoadingTest` also checks native directory lookups,
APK members, repeated loads, nested calls and path-sensitive `dlopen` with RTLD_NOLOAD.

A child's dependency cannot fall back to an application-private library or import
the application's global ELF group. Native libraries stay mapped for the VM's lifetime.

### ARM64 loopers and native frames

`ArmLooper` gives a Java looper its native handle on first use. A pthread without one needs
`ALooper_prepare`. Pipe, socket-pair, eventfd and timerfd callbacks run on the owning Java
queue or in `ALooper_pollOnce`. Each registration checks readiness again at dispatch and a
zero return removes only that registration. Closing or replacing an fd cancels queued work.
When a worker exits, its Java queue stops receiving callbacks. An acquired native looper
keeps its registrations until removal, close or final release. Flutter removes its timer
after joining the worker during activity recreation (Sossoldi, checked by ArmLibcTest).
Guest network sockets and inotify still need an explicit native poll. On a HandlerThread,
`ALooper_pollOnce` can deliver them even though its Java queue cannot (`ArmLibcTest`).

`ArmChoreographer` uses the same looper handle. Each frame takes the callbacks due on the
guest's monotonic clock before calling out, so a callback can post for the next frame. Java
uptime can skip ahead in tests, so a Java tick checks the native deadline again. A polling
pthread waits for that deadline alongside its fds. There is one display mode and one timeline.
`NativeLoaderTest` checks a pthread, the main thread and a HandlerThread. `ArmLibcTest`
covers cancellation, duplicate timer descriptors and a Java looper inside a native poll.

### NativeActivity in the standalone interpreter

`Apk.read` accepts a no-DEX package declaring `android:hasCode="false"` and
`android.app.NativeActivity`. It uses the same ARM64 selection as an app with DEX code.
`NativeActivity` uses the activity's `android.app.lib_name` and `android.app.func_name`
metadata (defaults `main` and `ANativeActivity_onCreate`). The 80-byte NDK struct,
128-byte callback table, paths, asset manager and saved-state buffers live in guest memory.
The activity uses a global guest JNI reference until destruction. No host pointer crosses
the boundary. The content rectangle follows the display. Activity aliases can override the library
and entry point independently. Missing metadata keys inherit from the target before using NDK defaults. Each visible window posts software or EGL frames through `GuestSurface` (rendering.md).

When the library registers an input-queue creation callback, `NativeActivity` supplies an `ArmInput.Queue`
at first layout. It survives Home and is disposed after the queue destruction callback, before onDestroy.
`PhoneWindow.Decor` copies keys, touches and generic motion into it. `ArmLooper.Signal` keeps a guest
eventfd readable until the last dequeue. A main callback runs on the existing message queue.
`ALooper_wake` on the main looper wakes both the Java control loop and a waiting guest pollOnce.
A worker
can poll the queue and a command pipe together, by identifier or callback. An event stays allocated
until finishEvent or disposal. Unhandled keys go back to the activity. There is no IME pre-dispatch
or batched history. At 1024 queued or unfinished events further input goes to normal Java dispatch.

`NativeActivityTest` first checks refusal with libraries disabled, then runs the no-DEX fixture
through `NativeWay`. It checks startup fields, low-memory and configuration calls back
through JNI, content and focus, a recreation with three saved bytes and the final finish.

## Code notes
- `ElfLoader`, `Natives`: load the APK's arm64 `.so` files through `native/`.
- `ApplicationInfo.nativeLibraryDir` (and `nativeLibraryRootDir`) is the folder the libraries are extracted to
  (`ShadowSimPackageParser` for the launch's own APK, `ElfLoader.libraryDir`), extracted when the package is parsed,
  before the Application exists. Robolectric left it null: SoLoader (React Native) makes a `File` of it in
  `Application.onCreate` and threw a NullPointerException. A device leaves it empty when the APK keeps its libraries
  uncompressed; a full folder only lets SoLoader find them by path, and its `System.load(path)` of one reaches `ElfLoader` by
  file name. The cache folder is named for the APK's contents (`ApkCache.key`), so `lib/.extracted`, written once every
  library is out, makes a later launch one stat (extracting cost the test app's cold launch 2-4 ms on the main thread);
  a library missing from a marked folder is extracted again, once a process. `System.mapLibraryName` in app code is
  `Natives.mapLibraryName`, `libNAME.so` as on Android (the JDK's gives `libNAME.dylib`; SoLoader looked for that).
- The first relocation pass records whether the library has IRELATIVE entries. Their resolvers run after
  executable pages have been patched and protected, before constructors. Only this second pass filters by type.
  The first still calls `apply_rela` directly for packed, regular and PLT entries (checked in the Mac build).
  On a Mac an IRELATIVE slot sharing a 16 KB page with code cannot be written at that point.
  The loader refuses that layout. `scripts/native-irelative-check.sh` tests two resolvers, a packed build
  and the refusal. The negative case builds at -O0 and checks the relocation with llvm-readelf.
  NDK 29 at -O2 folded its call to a constant. Named IFUNC imports are outside this path.
- On the Mac, `protect_read_only` removes write access from pages used only by read-only LOADs. A failed `mprotect`
  goes through the same cleanup as an executable protection failure, before `publish_map`, resolvers or constructors.
  `native-irelative-check.sh` links `refuseprotect.c` into the test runner as a dylib to refuse that call, check the
  list for `/proc/self/maps` stayed empty and load the same library again.
  Before publication the loader records the VM objects of anonymous copies and privately patched file mappings so a remapped page
  does not inherit the file offset of the code it replaced (storage-and-device.md, "maps").
- **Where an import is looked up** (`import_scope`, `resolve` in `elfloader.c`): as bionic does it, in the global group (the libraries
  loaded so far that were linked with `-z global`, DF_1_GLOBAL, the oldest first; for a plugin's library the app's too, as bionic's `create_namespace` gives
  a new namespace its parent's `get_shared_group`), then in the local group of the library whose load brought this one (it and its DT_NEEDED
  libraries, theirs and so on, breadth first; its own group when the app loads it itself), then in the shim. A load ends at the loader's own libraries, as at a
  namespace's: one of the app's that a plugin's library needs is looked up for as if the app had loaded it, and gets nothing of the plugin's.
  Before, the newest definition in any loaded library won: a Swift library asks for jemalloc's `sdallocx` with a weak
  import, React Native's `libreactnative.so`, which it does not need, has a variable of that name, and the call jumped into its .bss (SIGBUS).
  So a weak import that the group and the shim lack is NULL, as in bionic. Bionic refuses a library with any other such import; here it
  is still bound to what the app's other libraries have by that name (a variable too, when nothing says it is called), and else to a stub. What the library calls
  (its `R_JUMP_SLOT`s, `note_calls`) is never bound to a variable, and neither is its address, which is how it asks whether to call. Bionic's lookup
  does not ask for a symbol's type (`is_symbol_global_and_defined`), so there both are bound and the call jumps into the data. The same for an import whose type is a function's, which the linker writes when it saw the definition. This is all that is promised: a library that
  only takes the address, to call through a pointer, of a name its linker did not see (`NOTYPE`) can still get a variable's, as in bionic. The file has the same relocation
  and symbol for a weak variable, which has to be found. **The rule about calls, and not the lookup order, is what fixed the app that showed this**: its `libappmodules.so` needs both
  libraries, so the variable is in the group, and with bionic's order alone the app still crashed. The rule is a difference from bionic on purpose.
  What is said of bionic here was read in its linker's source, not run on a device. Different from it: a reference to a symbol the library itself defines is always its own (bionic lets the group's earlier
  libraries take it), the system's libraries come after the whole group and not at their place in it, libraries of the group that load later than this one are
  not seen (loading is one by one; bionic maps them all first), nor are those that only such a one needs, even when the app has loaded them before (R needs A and B, B needs P,
  P is loaded: while A is relocated B is not there to lead to P, so A's weak import of P's is NULL), a plugin's library also finds
  the app's `-z global` libraries that were loaded after its loader's first (bionic copies the group when it makes the namespace) but not those the app opened with `dlopen(RTLD_GLOBAL)` (`get_shared_group` gives a
  loader's namespace these too, so a plugin's weak import of a symbol of one is NULL here and found on a device), and `dlsym(RTLD_DEFAULT)` still searches every
  library. `scopefixture.c` / `NativeLoaderTest.importsAreLookedUpInWhatTheLibraryNeeds`, `aLoadsLibrariesFindEachOther`,
  `aStrongImportFallsBackToTheAppsOtherLibraries`, `aCallIsNeverBoundToAVariable`, `anAddressAloneMayBeAVariables`,
  `DexLoadingTest.anAppsLibraryAPluginNeedsIsNotGivenThePlugins`, `aPluginsLibraryFindsTheAppsGlobalGroup`.
- **Libraries of a loader the app made** (a `DexClassLoader`'s library path, "Code loaded at run time" in
  translator-and-caches.md): each such loader has a number (`ElfLoader.SPACES`, `Module.space`; 0 is the app's own), as
  Android's linker keeps a namespace for each. Its libraries are told apart by file and not by name, so a plugin may
  have a `libfoo.so` beside the app's; what one needs (`DT_NEEDED`, `dlopen` by name) is its loader's first
  and then the app's (`needed_by`), and so is what its `dlsym` finds (`elf_find_visible`). Its imports are looked up as the item above says: the app's libraries outside its group answer only when
  they are of the global group, or last, for an import that is not weak. Nothing of a plugin's answers for the app. Its classes'
  natives are bound in that loader, and `FindClass` in its `JNI_OnLoad` asks that loader (next item).
  A file one living loader has open is refused to another with ART's words, "Shared library … already opened by
  ClassLoader …". A library inside an archive (`plugin.apk!/lib/ABI/libfoo.so`) must be stored, as on a device, and is
  copied with its neighbours to the process's scratch folder. Nothing is unloaded. Checked by `DexLoadingTest` on
  `pluginfixture.c`.
- **`FindClass` and `NewObjectArray` are ART's, not HotSpot's** (`jniclasses.h`, in both bridges): HotSpot's initialize
  the class, ART's leave it as it is. `FindClass` (`s_find_class`, `ElfLoader.findFromNative`) asks the loader of the
  class whose native method calls. In `JNI_OnLoad` that is the library's loader, but for a native method `JNI_OnLoad`
  reaches through Java, which gets its own class's; a thread the library attached, with no Java method running, gets the
  app's (a device's system loader finds only the framework there). `java/...` names and callers of the boot loader
  (nearly all of the JDK's natives, whose libraries share the JNI table) get HotSpot's `FindClass`. So does a name
  `findFromNative` does not find, which leaves HotSpot's NoClassDefFoundError where ART leaves the loader's
  ClassNotFoundException; should HotSpot find it after all, it initializes it. `NewObjectArray` is `Array.newInstance`.
  Why (issue 1131): React Native's merged library registers each part's natives in a native method
  (`OpenSourceMergedSoMapping`), called in `NativeArray`'s or `NativeMap`'s initializer under `staticInit`'s lock. Two
  threads in the two initializers waited for each other; or the lookup of `ReadableNativeMap` initialized it inside
  `NativeMap`'s initializer, and another thread could then make a `WritableNativeMap`, whose natives were not registered
  yet (`UnsatisfiedLinkError: initHybrid`). PR 1109 had fixed the lookups in `JNI_OnLoad` only.
  Cost, in a loop in a native method on an M-series Mac (JDK 24, C1 only as apps run, medians of 21 interleaved rounds):
  `FindClass` of a loaded class 0.12 -> 1.1 us, on an attached thread 0.11 -> 2.0, a missing one 4.1 -> 8.8, about 6
  before the JIT has compiled it; `NewObjectArray` of four 0.07 -> 0.18.
  Both (along with `criticalnative.h`, which `RegisterNatives` calls, `hwbuffer.c`, `atrace.c` and `devicepaths.c`, which can also run on a thread whose `JNIEnv` was
  swapped by an ELF library) use the `jvalue[]` (`*A`) JNI calls rather than variadic `Call*Method`, so an ELF library
  that wraps `JNIEnv->functions` with an Android-compiled forwarding table never receives host-ABI varargs. Not done:
  `expatparser.c`, whose calls are variadic still: a library that leaves its table on a thread which then parses with SAX.
  Not done: HotSpot's `FromReflectedMethod` and `FromReflectedField` initialize the class too, and ART's do not; the IDs
  would have to be looked for by name and signature in what JVMTI lists for the class. Checked by `NativeLoaderTest.findClassFromANativeMethodDoesNotInitialize`,
  `aNativeMethodsArrayDoesNotInitializeItsClass`, `forwardedJniTableAvoidsVariadicCalls`,
  `findClassDoesNotWaitForAnotherThreadsInitializer` and
  `aSubclassIsNotUsableWhileItsBaseRegistersItsNatives` (`onloadfixture.c`), and `DexLoadingTest`'s
  `aLoadersLibraryPathIsLookedIn` and `aNativeMethodCalledByJniOnLoadFindsItsOwnLoadersClasses` (`pluginfixture.c`).
- **`java.io.FileDescriptor.descriptor` in JNI** (`jnifields.h`, in both bridges): ART stores the native descriptor in
  a private `int descriptor` field, whereas OpenJDK stores it in `int fd`. `s_get_field_id` wraps `table->GetFieldID`
  and, when `sig` is `"I"`, `name` is `"descriptor"`, and `cls` is `java/io/FileDescriptor` (exact `IsSameObject` match
  against a global ref cached at install time; `FileDescriptor` is `final`), delegates to HotSpot's `GetFieldID(env,
  cls, "fd", "I")`. Every other lookup checks only `sig[0] == 'I' && sig[1] == '\0'` before falling through. Because
  the returned `jfieldID` is HotSpot's real `fd` field ID, `GetIntField`, `SetIntField`, `ToReflectedField` and
  `FromReflectedField` work natively on any thread (including attached native threads) without further interception.
  Other `FileDescriptor` fields on ART (`ownerId`, `releaseLock`, `NO_OWNER`) have no OpenJDK counterpart and still
  throw `NoSuchFieldError`. Checked by `fdfieldfixture.c` (`libfdfieldfixture.so`) / `FileDescriptorFieldTest`.
- **JNI's UTF calls are ART's for the APK's libraries** (`jnistrings.h`, in both bridges; issue 1694): JNI's text is modified
  UTF-8, where a character above U+FFFF is two surrogates of three bytes each. That is all HotSpot knows; ART
  (`art/runtime/jni/jni_internal.cc`) also reads the four bytes of standard UTF-8, and `GetStringUTFChars`,
  `GetStringUTFLength` and `GetStringUTFRegion` write those four for a pair (a surrogate alone keeps its three bytes, U+0000 its
  `C0 80`). Expo's modules lost every emoji both ways: they give `NewStringUTF` standard UTF-8 (`FrontendConverter.cpp`), of
  which HotSpot made U+00F0 and three more chars, and they hand what `GetStringUTFChars` returned (`JNIToJSIConverter.h`) to
  JavaScript as UTF-8, which HotSpot's six bytes are not. fbjni's `make_jstring` and `toStdString` convert by themselves and
  were right.
  `NewStringUTF` with bytes that are no UTF-8 is ART's too: the first byte alone says how long a character is, later ones are not
  checked, and one the end cuts off is a `?`. `NewStringUTF(NULL)` and `GetStringUTFChars(NULL)` are NULL; the other two end
  the process, as on a device. Not done: CheckJNI, which ends a debuggable app's process on a device at such bytes.
  `ThrowNew` takes the same text (issue 1711), as ART makes the message with `NewStringUTF`. Text the two read differently is
  read as ART reads it and handed to HotSpot's `ThrowNew` in modified UTF-8, so the constructor, a NULL message and an
  exception already pending are HotSpot's as before. So is the return code: 0 also where the type has no constructor of a
  String, for which ART returns JNI_ERR (both throw NoSuchMethodError). Not done: an abstract type, at which HotSpot's
  `ThrowNew` crashes with any text; ART throws InstantiationException.
  The host's libraries share the table and keep HotSpot's answers (the JDK's `Class.forName` gives the JVM a class name by
  `GetStringUTFRegion`). Who calls (`jni_guest_call`) is asked only for a string in which the two differ, as a tail call takes
  a stack walk on Linux. That walk sees the app's native method on top for a host library the method called too, so such a
  library gets ART's answers there and HotSpot's on the Mac. apksim's own code that passes on the app's text (`assets.c`,
  `atrace.c`, `nativeactivity.c`) therefore calls `app_new_string` and `app_string_chars` (`jniutf.h`), ART's on both. `GetStringUTFRegion` never lets HotSpot write such text for the app: the buffer may have the room
  `GetStringUTFLength` said, which is ART's.
  Cost on an M-series Mac, best of 15 rounds, HotSpot's -> ours in ns, for 11 ASCII letters / 1000 CJK characters:
  `NewStringUTF` 91 -> 98 / 2930 -> 3340, `GetStringUTFChars` 59 -> 58 / 1410 -> 1480, `GetStringUTFRegion` 32 -> 38 /
  1060 -> 1210, `GetStringUTFLength` 36 -> 61 / 420 -> 800 (one more call for the length, and a look at the chars if it differs).
  Checked by `utffixture.c` (`libloaderfixture.so`) / `NativeLoaderTest.jniTextHasFourByteCharacters`,
  `jniTextInATailCallHasFourByteCharacters`, `jniTextThatIsNoUtf8IsReadAsArtReadsIt`, `thrownMessagesHaveFourByteCharacters`,
  `thrownMessagesThatAreNoUtf8AreReadAsArtReadsThem` and `theHostsJniTextIsUnchanged`, and
  `assetsReadThroughLibandroid` opens and lists an asset with an emoji in its name.
- `System.load(path)` from the app's own code loads the file there when it is a library of this machine's and not one of
  the extracted ones; anything else is looked up in the APK by its file name, as all paths were before.
- A native library calling `load` or `loadLibrary` on System or Runtime, or `System.mapLibraryName`, through JNI uses the same `Natives` entry
  points as translated Java. `jniload.h` and both JNI bridges cover the variadic, V and A forms, including tail calls
  (on macOS via the entry trampoline return address `jt_return`, on Linux by recording ELF-registered `(weak class, name,
  signature)` entries in `RegisterNatives`/`UnregisterNatives` without preparing or initializing the class and resolving
  the topmost Java frame via JVMTI `GetStackTrace` only on the load/map fallback). Calls from the host keep the original
  JNI functions. `NativeLoaderTest.javaSymbolsInDtNeededDependenciesAreBound` and `rebindingDependencyDoesNotOverwriteRegisterNatives`
  check the Android .so name and repeat loads by name and extracted path, including tail calls from both exported `Java_*`
  natives and a fresh class registered in `JNI_OnLoad`.
- Android system library path (`ElfLoader.installSystemLibraryPath`): before `DexPathList` initializes, apksim prepends
  `$cacheRoot/syslib-<abi>` (560-byte 64-bit `ET_DYN` ELF placeholders with zero `DT_NEEDED` entries for the NDK's
  `is_system_lib` libraries) ahead of host entries on `java.library.path` (so Linux hosts' own `libz.so`/`libc.so` are
  not found first) and strips HotSpot's trailing `.` so loaders walking `systemNativeLibraryDirectories` do not mistake
  the working directory (`work/cache/<apk>/lib/`) for a system library folder. Both `ElfLoader` and `s_dlopen` resolve
  paths inside that folder directly to `&system_library` without mapping stub code pages; `System.load` only uses the
  system-library fallback for paths inside the placeholder or Android system library folders (missing or unusable files
  in app directories still throw `UnsatisfiedLinkError`). Bare `dlopen` and `System.loadLibrary` probes for
  unimplemented NDK libraries (`libvulkan.so`, `libaaudio.so`, etc.) still fail, though loading those libraries by their
  placeholder path returns a handle with no functions (`NativeLoaderTest.systemLibrariesAreFoundOnClassLoaderPathAndLoadAsSystem`).
- `JNI_OnLoad` runs at a library's first `System.load`/`loadLibrary`, even when it is already in the process as another
  library's DT_NEEDED (`Module.jni_onload`), as ART keeps its own list of libraries loaded from Java. Before it
  ran only for a library not loaded yet: libfbjni, which React Native's libreactnative needs and `HybridData` then loads,
  never registered its natives (`UnsatisfiedLinkError: NativeRunnable.run()` on the JS thread). `onloadfixture.c` /
  `NativeLoaderTest.jniOnLoadRunsForALibraryFirstLoadedAsADependency`; the parent library there has a `JNI_OnLoad` of its
  own, or its load would run the child's (next item) and the test would prove nothing.
- **Whose `JNI_OnLoad`** (issue 1135): the library's own, else the first one among its DT_NEEDED libraries, breadth first
  (`elf_find_in_group`). ART's `JavaVMExt::LoadNativeLibrary` calls `dlsym(handle, "JNI_OnLoad")` once for each library
  on that list, and bionic's `dlsym` with a handle walks the library and then its dependencies (`dlsym_handle_lookup_impl`,
  `walk_dependencies_tree`; the system's libraries are in another namespace and are skipped, and are not modules here). So
  a dependency's can run several times: for each library without one that Java loads, and for the dependency itself.
  apksim looked in the opened library alone, so a Swift app made with Skip never got its bridge: its Java loads
  `libHowdySkip.so`, which has none, and `libSkipBridge.so` under it has. `onloaddepsfixture.c` /
  `NativeLoaderTest.jniOnLoadOfADependencyRunsForALibraryWithout` counts them. `JNI_OnUnload` is looked for the same way on a
  device, when a class loader was collected; nothing is unloaded here, so it never runs. HowdySkip 1.8.13 (Skip's public sample app) ended with
  SIGTRAP as it loaded; with this and `<fts.h>` (below) it runs on a Mac: its three tabs, editing an item, saving to a file and reading it back after `restart`. Its libraries still
  lack `AChoreographer_*`, `pthread_mutex_timedlock`, `sigsuspend`, `clone`, `execvpe` and `posix_spawnattr_setflags`, none of which was called. Not done: ART's list is by path
  as it was given, apksim's by file, so two spellings of one path run it once here and twice there.
- **What `JNI_OnLoad` returns** (`run_onload`, `native/jniclasses.h`, for both hosts): `JNI_ERR`, or a version other than
  1.2, 1.4 and 1.6, throws UnsatisfiedLinkError with ART's words, in place of an exception the function left, and every
  later load of the library throws without running it again (ART's `JavaVMExt::LoadNativeLibrary` and `JVM_NativeLoad`).
  Before, the load succeeded, so an app with a fallback for a library that says no called into one that never set itself
  up. An exception left with a good version reaches the caller and the library counts as loaded, there as here.
  `onloadresultfixture.c` / `NativeLoaderTest.aJniOnLoadThatFailsFailsTheLoad`. The words name the library, ART's its path.
- **The lock around a load** is a device's: `ElfLoader.load` and `loadFile` hold one lock while `JNI_OnLoad` runs, so a
  `JNI_OnLoad` that waits for a thread which itself calls `System.loadLibrary` never returns. It does not on a device
  either: libcore's `Runtime.load0` and `loadLibrary0` are `synchronized` on the one `Runtime` (read for Android 10 to
  16). `dlopen` on that other thread works on both: the ELF loader's own lock is let go before `JNI_OnLoad`.
- **`longjmp` to another stack** (Linux): the app's `longjmp` is glibc's `_longjmp` by name (`unchecked_longjmp`,
  `linux/bionic_linux.c`). Built with FORTIFY, as the image's gcc does by default, `<setjmp.h>` made it `__longjmp_chk`, which
  ended the process ("longjmp causes uninitialized stack frame") when a coroutine library jumped to a stack at a lower address.
  Bionic has no such check. ART's `work/art-elf.so` is built from the same file and had the fault too. `NativeLoaderTest.longjmpReachesAnotherStack`.
- `dlsym(RTLD_NEXT, name)` (bionic's handle -1) finds the next definition after the calling library, never its own
  (issue 875): `s_dlsym` takes the caller from its return address and `elf_find_next` searches the libraries loaded
  after it (ahead of it in the newest-first `modules` list; the nearest wins), then its local group past it (its
  DT_NEEDED libraries and theirs, breadth first, from `Module.dynamic`), then the shim and the host. Bionic does the
  same: the RTLD_GLOBAL libraries after the caller, then the caller's local group after it. A library that needs the
  caller (directly or not) is skipped in the first part: bionic creates a library ahead of its dependencies, so it is
  never "after" them, and a chain of interposers (A needs B needs C, each forwarding) would otherwise go from B back to
  A forever. The search holds `load_lock` (a module is published before it is relocated, and one that fails to load is
  freed), and a local group is cut at 256 libraries (a symbol only its tail defines goes to the shim). Before, RTLD_NEXT was
  RTLD_DEFAULT, so an interposer (a library defining `__cxa_throw` or `malloc` that forwards to the real one) got its
  own function back and recursed until the stack overflowed. What is not done: apksim has no RTLD_LOCAL, so a library
  loaded after the caller is searched even when it was not opened RTLD_GLOBAL (a device skips it); the local group
  starts at the caller, not at the library that was opened (a device also searches the caller's siblings after it);
  a library loaded before the caller that it does not need is skipped (as on a device, where it is RTLD_LOCAL).
  `onloadfixture.c` (the parent forwards to the child's definition, to the grandchild's, and to the first of two
  libraries it opens RTLD_GLOBAL afterwards, ahead of the child's; and a parent-child-grandchild chain of interposers,
  123, which looped before the parent was skipped) and `loaderfixture.c`'s `getpagesize` (forwards to
  the C library's) / `NativeLoaderTest.rtldNextSkipsTheCallersOwnDefinition`: the first answered -1 (its own
  definition) before, 107 after.
- On arm64 the loader gives the module a read-only page just after its image (after any moved data). Each
  `mrs xN, tpidr_el0` becomes an `adrp` of that page, with a process-wide random stack guard at +0x28. The Mac used
  Darwin's TPIDRRO_EL0, whose slot read zero here and belongs to the host. Like arm64 Linux, the Mac now returns
  TLSDESC offsets relative to the module page and saves all SIMD registers in the resolver. TLS variables themselves
  still use a pthread key per module, made at the first use under a lock of its own: under the loader's, a constructor
  that waited for a thread using one never returned (`waits_for_tls` in `loaderfixture.c`). Other bionic slots and using the raw thread pointer as an identity are unsupported,
  but in a library that makes its own system calls (the section below).
  `NativeLoaderTest.stackGuardIsStableOnEveryThread` also checks for a zero guard. A failed check in an APK still
  aborts, with the calling library and offset on the Mac. `__memchr_chk` (both hosts, checked by `bionicExtras`)
  checks the buffer size before calling memchr. Issue 866: a local arm64 harness loading React Native 0.87.1, Hermes
  and Quick MD5 3.0.9 returned the right digest for `abc` before and after, with the missing import warnings gone
  after. The reported app's abort was not reproduced.
- Issue 848: writable LOADs are copied into anonymous pages even when the file offset is unaligned. A synthetic
  library with the three reported LOADs, RELATIVE relocations and a table at 0x785d8c0 passed 30,000 indexed
  reads and the .bss check locally. `NativeLoaderTest.relocatedStringsOnNativeThread` covers a smaller table after
  RELRO and a multi-page .bss. No segment mapping change. For a SIGBUS, compare the instruction and fault addresses
  in the launcher summary (host.md).
- `__fwrite_chk` (FORTIFY's fwrite, React Native's glog): `fwrite`, aborting as bionic does when the write would read
  past the caller's buffer. Was a stub returning 0.
- Exported `Java_*` functions are registered by `ElfLoader.bindJavaSymbols` (JNI's by-name lookup cannot see ELF
  symbols), walking the loaded library's transitive `DT_NEEDED` local group (`elf_local_group` / `nativeLocalGroup`)
  in reverse breadth-first order before `JNI_OnLoad` (`nativeOnLoad`) runs, so the loaded library's exports win over
  its dependencies' and explicit `RegisterNatives` in `JNI_OnLoad` still wins over `Java_*`, matching ART's
  `FindNativeMethod` (which calls bionic `dlsym(handle)` on each library loaded in the class loader; React Native's
  `libappmodules.so` links codegen `.so` libraries via `DT_NEEDED` whose `Java_*` methods are called without an
  explicit `System.loadLibrary`). Bound module handles are tracked per `ClassLoader` (`ElfLoader.BOUND`) so a later
  load of a dependent library skips already-bound dependencies, avoiding repeated reflection and keeping
  `RegisterNatives` bindings from an earlier `JNI_OnLoad` intact. `dlsym(handle, name)` in `bionic_common.c` likewise
  searches `handle`'s local group (`elf_find_in_group`) before falling back to `elf_find_visible`. `depjavafixture.c` /
  `NativeLoaderTest.javaSymbolsInDtNeededDependenciesAreBound`, `rebindingDependencyDoesNotOverwriteRegisterNatives`,
  and `pluginfixture.c` / `DexLoadingTest` check direct and transitive `DT_NEEDED` `Java_*` exports, precedence,
  `RegisterNatives` preservation, `dlsym(handle)` against a newer conflicting global library, and plugin class loaders. An overload's long name (`Java_cls_method__SIG`) is matched by mangling each native method's argument
  descriptor as JNI does: `/` `_`, `_` `_1`, `;` `_2`, `[` `_3`, and every other character but ASCII letters and
  digits `_0xxxx` (lowercase hex). Before, only the first four were escaped, so an overload whose signature named a
  nested class (`Outer$Inner`, `_00024` in the symbol) or any other such character was never bound
  (UnsatisfiedLinkError at its first call; issue 813). `loaderfixture.c` `overloaded` /
  `NativeLoaderTest.overloadedNativesWithANestedClassInTheSignatureAreBound`. JNI's own table is HotSpot's apart from the
  varargs slots, RegisterNatives (`jnibridge.c`), FindClass and NewObjectArray (`jniclasses.h`), GetFieldID (`jnifields.h`), the UTF calls and ThrowNew (`jnistrings.h`), and the library-load / ClassLoader.loadClass hooks (`jniload.h`, `jninames.h`), so
  `IsAssignableFrom(clazz1, clazz2)` is HotSpot's, and right: "can clazz1 be cast to clazz2", as ART's `c2->IsAssignableFrom(c1)` (issue 812 read it the other way round);
  `loaderfixture.c` `assignable` / `NativeLoaderTest.isAssignableFromFollowsTheJniSpec` pins it.
- On the Mac every registered ELF method enters through `jnibridge.c`'s `jt_common`, including those with all
  arguments in registers (a direct call without a spill). This gives a tail branch to a JNI varargs slot a known
  return address, `jt_return`. Checking only for an address in the ELF arena missed these calls: clang had already
  restored HotSpot's return address, and HotSpot read the stack as a jobject instead of the argument register
  (issue 814, SIGBUS in VtableBlob). The 16,384 entry stubs are shared by target and stack layout across repeated
  registrations. As before, signatures with more than 48 stack arguments bypass adaptation. All three JNI forms of `CallObjectMethod` and of
  `CallNonvirtualObjectMethod` (issue 1097) for `ClassLoader.loadClass(String)` and `loadClass(String, boolean)` go
  through `jninames.h` to `JniNames`: slash-separated names and array descriptors for any loader, without initializing
  the class (translator-and-caches.md "Class names with slashes"). A call that is not virtual runs ClassLoader's own
  method and skips the loader's override, as in JNI. Any other name keeps HotSpot's call, but for the virtual
  `loadClass(String)`, which is always `JniNames.load`'s. `jnibridge_linux.c` includes the same file and puts it in
  those six slots of HotSpot's JNI table (libwebrtc asks for `[I` before it calls
  any Java `VideoEncoder`, and aborts without it); the A forms take the arguments from the jvalues, the second only for the overload that has one.
  An ARM64 split APK failed before its first frame when this path sent a slashed class name to HotSpot.
  `NativeLoaderTest.tailCallFromNativeToClassLoader` (the arm64
  fixture ends in `br x4`) and `nativeEntryRebuildsStackArguments` cover both entry paths.
- On the default engine, the same six JNI calls from ELF code for `Class.getClassLoader()` go through
  `AppLoader.of`, just like translated DEX. Once an app loader exists, an APK class defined by the system
  loader reports the app loader, so `findLibrary` sees the APK's native libraries. Other classes keep their
  defining loader. JNI calls to `Proxy.newProxyInstance` go through `AppLoader.newProxyInstance` so the
  reported loader works even for a non-public app interface. `NativeLoaderTest` checks both calls and
  `DexLoadingTest.jniKeepsThePluginsDefiningLoader` checks a class defined by a plugin.
- Stack overflows in ELF code (issue 876; Mac only). ELF code called from Java runs on the calling thread's own stack,
  not one apksim maps: a Java thread's (2 MB, the launcher's `-Xss2m`, unless the app's `Thread` asked for another
  size; HotSpot keeps its lowest 48 KB unreadable as its red, yellow and reserved zones), or for a thread the library
  starts itself with `pthread_create`, the size it asks for (1 MB by default, as bionic's). Code that ran past the guard
  faulted with its stack pointer inside it, the kernel had no room for the signal frame of HotSpot's handler, and the
  process ended with SIGILL (132), no report and no `[apksim] exit` line (macOS's crash report: "Could not determine
  thread index for stack guard region"). Now `jt_common` gives a thread an alternate signal stack (256 KB with an
  unreadable page below, freed by a TSD destructor at the thread's exit) on its first call into ELF code (a check of a
  thread-local flag through Darwin's TLV getter, which keeps every register but x0, x16 and x17; no change measured in
  `bench.py --warm`), `nativeLoad` does so for the thread running initializers and `JNI_OnLoad`, and `bionic.c`'s
  `thread_start` for threads ELF code starts; HotSpot's SIGSEGV and SIGBUS handlers get `SA_ONSTACK` (a thread without
  an alternate stack still takes them on its own). HotSpot then does what it does for a JNI library anywhere: the
  yellow zone lets native code go on, the red zone is a fatal error (stdout: "An irrecoverable stack overflow has
  occurred") with its report, and `--crash-summary` (and `Crash.hsErrReason`) word it `native crash: stack overflow
  (SIGBUS) in lib/arm64-v8a/NAME.so+0xOFFSET` when the fault is within 64 KB of the report's `sp` and in the guard
  pages at the low end of its `Stack: [LOW,HIGH]` (below LOW + 128 KB, above LOW - 64 KB). `scripts/native-overflow-check.sh`
  (ci.yml's `mac-native`)
  runs `NativeLoaderTest.nativeStackOverflowIsReported` (`-e nativeStackOverflow java|native`, skipped otherwise:
  `loaderfixture.c` `overflowStack` recurses with 4 KB frames) on a Java thread and on a library thread; both ended 132
  before. Not covered: a thread apksim's own native code starts and runs ELF callbacks on (they take no alternate
  stack), and Linux (no trampolines there; not changed or checked).
- **`@CriticalNative`** (`native/criticalnative.h`, `linux/criticalthunk.h`): ART calls such a method's function without JNIEnv* and the
  class. HotSpot has no such call, so the function took those two for its first arguments: MapLibre's `allocate(size)` in StreetComplete
  65.1 was asked for a JNIEnv* of bytes ("cannot allocate 4100 bytes of native memory"). The annotation is one of the DEX file's
  that the translator drops, as reflection does not give it, so `AppClasses.criticalNatives` reads it there when a library
  registers natives of the class (`RegisterNatives` or an exported `Java_...` name): one upcall for each registration, which ends at a
  search of the DEX file's types when the app has no such method. Then the call goes through code that drops the two and moves the
  others down: on Linux a few instructions made for the method (a jump, or a small frame when arguments stay on the stack), on the Mac the
  trampoline that rebuilds stack arguments. On ART these calls are the quickest there are; here they are
  not. On Linux they cost those few instructions more than another native method's. On the Mac each takes the trampoline's longer path,
  which saves and restores the argument registers, where a method whose arguments all fit in registers jumps straight to its function.
  A method ART would not allow (not static, or with an object) is called as it was. One whose call cannot be made is refused, as its
  function would take JNIEnv* and the class for its arguments: `RegisterNatives` returns JNI_ERR with an `UnsatisfiedLinkError` that
  says why, also in the log, and registers none of the array; one bound by its exported name stays without a function, so calling it
  throws. That is for want of memory, and on the Mac also for more than 48 arguments on the stack (55 ints) or of trampolines. Tests: `criticalfixture.c` /
  `NativeLoaderTest.criticalNativesGetTheirArgumentsAlone` and `aCriticalNativeThatCannotBeCalledIsRefused`;
  `scripts/critical-thunk-check.sh` for both architectures of Linux, also with each allocation failing.
  Not done: classes of an instrumentation installed over adb (`LiveInstrumentation`), an array whose functions are all outside the
  app's libraries (libc's, or code made at run time), whose class is not asked about, and natives registered without a
  signature that matches the DEX file's, which fail anyway.
- **A native `<clinit>`** (issue 1836): protectors leave static initializers native in the DEX file and register them in
  `JNI_OnLoad`. HotSpot has no native `<clinit>`, so the translated one calls `$apksim$clinit` (translator-and-caches.md "Code
  notes"), and both bridges give HotSpot that name for it (`hotspot_name` in `native/criticalnative.h`). Before, `RegisterNatives`
  refused it. An exported `Java_..._0003cclinit_0003e` or `..._0003cinit_0003e` is bound too:
  `ElfLoader.nativeMethods` reads these two from the DEX file, as reflection does not list them. ART's ARM64 interpreter took all
  of these already; with `--allow-native`, code run on the processor does not have them (`GuestNatives.findClass`). Tests: `initfixture.c` /
  `DexLoadingTest.nativeInitializersRun` on both engines (ART needs `--translate-arm64 --no-network`), `scripts/critical-thunk-check.sh`
  for the name on Linux. The Mac's bridge was not built for this change.
- `ioctl` (Mac only; Linux has glibc's) translates Linux request numbers: TIOCOUTQ/SIOCOUTQ
  (0x5411, SO_NWRITE on sockets and host TIOCOUTQ on other descriptors, checked on TCP and a pseudo-terminal by `tiocoutq.c`), FIONBIO, FIONREAD, FIOASYNC, and FIOCLEX/
  FIONCLEX as `fcntl(F_SETFD)` without reading the third argument, which those two do not take (libuv's `uv__cloexec`
  leaves a stale value there: issue 829, a SIGSEGV in `net_ioctl`, which copied an interface name from it before even
  looking at the request). `net_ioctl` handles only SIOCGIFFLAGS, SIOCGIFINDEX and SIOCGIFMTU and answers ENOTTY for
  anything else without touching the argument. `syscall(SYS_ioctl)` goes the same way. `loaderfixture.c` `ioctl` /
  `NativeLoaderTest.ioctlCloexecIgnoresItsThirdArgument`.
- Bionic-only names a large libuv-based library imports (issue 829; Mac and Linux): `__fgets_chk`, `__fread_chk`,
  `__memchr_chk`, `__pread_chk`, `__pwrite_chk`, `__readlink_chk` and `__strncpy_chk2`, which abort as bionic does
  when the call would go past the compiler's buffer size and otherwise make the call (glibc's own `__fgets_chk` and
  `__fread_chk` take their arguments in another order, so Linux must not find them by name); `__assert2` (assert: logs
  bionic's `F/libc: file:line: function: assertion "x" failed`, then aborts); `__get_h_errno` (the host's h_errno:
  macOS's global, glibc's per-thread one); libandroid's `ATrace_beginSection`, `endSection`, `isEnabled` (false),
  `begin`/`endAsyncSection` and `setCounter` as no-ops. `loaderfixture.c` `bionicExtras` /
  `NativeLoaderTest.bionicFortifyHErrnoAndATraceWork`.
- `simwindow.m`: Cocoa window and IOSurface present, input queue, Cmd+V paste, `wshot` self-capture.
- `threadqos.c`: the main, drawing and VM threads' priority, with a window or headless (`ThreadQos`, launch.md
  "Launches on a busy machine").
- `hwuipatch.c`: methods of the HWUI that Robolectric ships, replaced in their vtables (`HwuiPatch`, rendering.md
  "What HWUI's CPU pipeline drew again").
- `elfloader.c`, `bionic*.c`, `jnibridge.c`: the Android ELF loader, bionic→libSystem shim, and a JNI table wrapper
  for the AAPCS-vs-Apple varargs difference (chosen by caller address).
- `bionic.c` also has `timerfd_create`/`timerfd_settime` (Mac only, Linux has glibc's: a pipe fed by a thread per
  timer, freed when ELF code calls `close` on it (`net_close`; not `dup2` over it); expirations are added up and written as one 8-byte count while the pipe
  is empty (asked again once the thread is not between taking the old count back and sending the sum: a read at the
  moment of an expiry said EAGAIN with ten counts pending, 5 of 75 runs of `NativeLoaderTest.timerfdCountsLikeLinux`
  before, none of 100 after; only for an fd marked as a timer, so other fds' EAGAINs take no lock), and `timerfd_settime` clears a count not yet read; no `timerfd_gettime`, no epoll) and a SIGABRT handler
  that logs `[apksim] exit 134: native abort: MESSAGE` (the message from `android_set_abort_message`, a C++ uncaught
  exception's text): before, a native abort ended the process with nothing after the library's own line (issue 477).
  Mac only (Linux has no such line yet). It replaces the JVM's own SIGABRT disposition, so a JVM-internal abort prints it too.
- Unnamed POSIX semaphores (issue 848): `sem_init`, `sem_destroy`, `sem_post`, `sem_wait`, `sem_trywait`,
  `sem_timedwait` (a CLOCK_REALTIME deadline), `sem_timedwait_monotonic_np`, `sem_clockwait` (realtime or monotonic)
  and `sem_getvalue`. Bionic's `sem_t` is 16 bytes and only int-aligned, so it holds a pointer (`shell_of`, as for
  mutexes) to state made by `sem_init`, or with a count of 0 at first use for one left all zeros, and freed by
  `sem_destroy`. On the Mac that state is an atomic count (minus the waiters when below zero) and a Mach semaphore
  that a post wakes a waiter through, with no lock, so `sem_post` stays async-signal-safe as POSIX requires (a
  mutex would deadlock a handler that posts while its thread holds it); a timed-out waiter gives back its advance
  count unless a post already claimed it. macOS's `sem_init` answers -1
  ENOSYS, and `bionic_lookup` fell through to it, so a library that takes `sem_init` as infallible (as it is on
  Android) had every `sem_wait` return at once. The reported app handed a pointer to a request on its stack to an
  event-loop thread and waited on a semaphore; the other thread read the request after the caller had returned and
  used a garbage id as an index (SIGSEGV). Timed waits are relative waits measured on the deadline's clock, an
  available count is taken even past the deadline, an invalid deadline is EINVAL only when the call would block, a
  post past bionic's SEM_VALUE_MAX (0x3fffffff) is EOVERFLOW, as bionic. No wait returns EINTR: bionic does when a
  signal handler interrupts one (apps targeting API 24 and up), so callers already retry; the shim retries a Mach
  wait a signal aborted.
  On Linux the state is a glibc `sem_t` (whose 64-bit atomic would fault at 4 mod 8 on arm64, as condition variables
  did); the shim checks bionic's SEM_VALUE_MAX before `sem_post` (glibc allows INT_MAX) and tries the count before a
  timed wait (glibc checks the deadline first). Named semaphores fail as bionic's: `sem_open` NULL with ENOSYS, `sem_close` EINVAL, `sem_unlink` ENOENT
  (macOS's and glibc's would hand back a `sem_t` the calls above cannot take). Not done: process-shared semaphores
  across processes (`pshared` is ignored; there is one process). `loaderfixture.c` `sem` /
  `NativeLoaderTest.semaphoresBlockUntilPostedAtFourModEight`, which fails before the fix with `sem_init failed: errno 38`.
- `setpriority` answers 0 and changes nothing on the Mac: macOS refuses a Linux tid with ESRCH, and Flutter's engine logs a
  failure for each thread it sets a priority on. On Linux it is the kernel's, but a raise a container's process may not make (EACCES, EPERM), which
  Android lets an app do, is 0 and changes nothing too. `loaderfixture.c` `priority` / `NativeLoaderTest.setpriorityOnOwnThreadsSucceeds`.
- `madvise(MADV_DONTNEED)` on Linux leaves the pages alone that hold bytes of a loaded library's file: on a device they come from the file again, here they
  are an anonymous copy (`load_segment`), which the kernel would leave zeroed. Dart's debug VM does it to the snapshot in `libflutter.so`'s data once it
  has read it, so every Flutter debug build aborted as it started. A library's `.bss` past those pages is zeroed, as on a device (an allocator with a static
  arena counts on it). Not as on a device: `.data` the library has written to keeps what was written. macOS keeps the contents of any memory, `.bss` and
  the heap too. `loaderfixture.c` `dontNeed`, `dontNeedZeroes` / `NativeLoaderTest.aLibrarysConstantsOutlastMadvise`, `aLibrarysUninitialisedDataIsZeroAfterMadvise`.
- `bionic_events.c` (Mac only; Linux has glibc's), what Dart's event handler (every Flutter app aborted at `pipe2`,
  `eventhandler_linux.cc: Pipe creation failed`) and Rust's mio need: `pipe2` (O_CLOEXEC, O_NONBLOCK; other flags
  EINVAL); `eventfd` (EFD_SEMAPHORE, EFD_NONBLOCK, EFD_CLOEXEC), a counter kept here behind one end of a socket pair
  that is sent a byte at every write adding to it (an edge for edge-triggered epoll each time, as on Linux: mio's
  waker writes without reading) and drained when it goes back to zero, so poll, epoll and ALooper see it readable
  exactly while it is not, and always writable (a pipe's read end never polls writable); ELF code's `read`, `write`, `__read_chk` and `__write_chk` check
  a byte per fd (`efd_mark`) and, for an eventfd, read or add to the counter (8 bytes or EINVAL, 2^64-1 EINVAL,
  overflow EAGAIN or a wait); `epoll_create`/`create1`/`ctl`/`wait`/`pwait` on a kqueue: EVFILT_READ for EPOLLIN or a
  socket's EPOLLRDHUP (EPOLLRDHUP alone: NOTE_LOWAT at INT32_MAX, so only end of stream fires; events no filter
  stands for, such as 0, are taken and report nothing), EVFILT_WRITE for
  EPOLLOUT, udata the caller's epoll_data; EPOLLET is EV_CLEAR, EPOLLONESHOT EV_DISPATCH (the fd's other knote is
  disabled once one fires, until EPOLL_CTL_MOD); the two filters' results for one fd merged into one event, at most
  `maxevents` knotes read per wait so no edge-triggered event is dropped; a pipe with no writer is EPOLLHUP, with no
  reader EPOLLERR, a socket's end of stream EPOLLIN | EPOLLRDHUP; EEXIST, ENOENT, EBADF, EINVAL (the epoll fd itself)
  and EPERM (regular files and folders) as Linux. `net_close` (every close of ELF code) frees an eventfd or epoll
  instance and forgets a closed fd in every instance, and so does `dup2` or `dup3` over one. A descriptor below 0 is in no table:
  Flutter's file code closes AT_FDCWD (-100) as it starts, which wrote a zero byte 796 bytes before each instance's table of
  watched descriptors, in whatever the heap had there (LocalSend: 5 of 43 launches ended in a SIGSEGV, in three different
  libraries; 0 of 55 since. Guard Malloc, `DYLD_INSERT_LIBRARIES=/usr/lib/libgmalloc.dylib`, stops at the write itself). The zero byte is the 5th of an 8-byte word, so a pointer
  that lay there lost bits 32 to 39: the rare crashes at GPU start-up at addresses with their upper half gone. 340 launches of the Flutter fixture's release
  build, with the check and without it by turns, three at a time: 0 of 170 failed with it (under 1.8% at 95%); 7 of 170 without (p = 0.007), and in 6 of the 7
  the fault address was the very word the write had changed, that byte cleared (in CoreFoundation five times, once in the JVM's class dictionary); the
  seventh had a class name cut short. The debug build, with the check: 0 of 300 (under 1.0%).
  A duplicate of an epoll descriptor (`dup`, `dup2`, `dup3`, `fcntl` F_DUPFD) is the same instance (`events_duplicated`): Rust's tokio
  registers through one, and its runtime could not be made. Not done: an eventfd or watched fd `dup`ed (the copy is a plain
  socket, and epoll does not follow it), EPOLLPRI, EPOLLEXCLUSIVE and EPOLLWAKEUP (ignored), the signal mask of
  `epoll_pwait` (not looked at, as `ppoll`'s), EPOLLHUP for an fd registered without EPOLLIN. `loaderfixture.c` `pipe2`,
  `eventfd`, `epoll`, `closebadfd` / `NativeLoaderTest.pipe2TakesLinuxFlags`, `eventfdCountsLikeLinux`, `epollLevelEdgeAndOneShot`,
  `closeOfANegativeDescriptorWritesNothing`; `libcfixture.c` `asyncRuntime` / `anAsyncRuntimesPollerAndWakersAreBuilt`.
- `bionic_inotify.c` (Mac only; Linux has glibc's): `inotify_init`/`init1`/`add_watch`/`rm_watch`, which Dart's `Directory.watch` and other file watchers use. The
  fd is one end of a socket pair, as an eventfd's, so poll, epoll, ALooper and FIONREAD see it; the events are Linux's bytes in it, whole ones per `read` (EINVAL for a
  buffer too small). One thread (`apksim-inotify`, started by the first watch) has a kqueue with a knote on each watched folder and each file in it, looks at a folder again when it changed and
  says what came, went and moved (a pair with one cookie, also between two watched folders of an instance; what had the new name is told first, so a log's rotation comes in its order: `gone`), IN_ISDIR, IN_ONESHOT, IN_MASK_ADD, IN_ONLYDIR, and IN_IGNORED at a watch's end. kqueue does not tell of a close: a file that was written to is looked for among this process's
  descriptors until none has it open for writing, and that is IN_CLOSE_WRITE. Four things under load made a file's story wrong now and then, each traced: a file is born a moment before
  its folder lists it, so one that a look just missed seemed older than that look, hence moved in (now the time it was added to the folder, ATTR_CMN_ADDEDTIME, must differ from its birth's);
  NOTE_ATTRIB also comes for a mapped read's access time and for the `com.apple.provenance` macOS gives a new file (IN_ATTRIB needs a new ctime that is not that attribute's); a file is there before
  the `open()` that makes it has a descriptor (an empty new one is asked about 20 ms later); and a write or close can be seen before its knote's event (IN_MODIFY is then said first, once). A file cut shorter has only a changed attribute for kqueue: its size says it was modified. A file whose name does not lead
  to it is looked for by its descriptor (F_GETPATH), not only in the names just read, which a rename meanwhile can leave out. IN_Q_OVERFLOW comes as soon as an event is lost, in the room kept for it, since there may be no later event. *Not done*: IN_OPEN, IN_ACCESS and IN_CLOSE_NOWRITE never come; changes in quick succession can be
  told as one (a file made and deleted between two looks is not told at all; two files that swap names are told as two moves); a `truncate` by path is followed by an IN_CLOSE_WRITE, which Linux does not send; writes to a file by another
  process are closed at once as far as IN_CLOSE_WRITE goes; at most 4,096 watched files and folders in the process have a descriptor (`MAX_FILES`), and past that a file is followed by name only: its writes, closes and changed attributes are not told; so is a symlink or a pipe always, and one moved to another watched folder is an IN_DELETE there and an IN_MOVED_TO here, not a pair; a `dup` of the fd is a plain socket. `inotifyfixture.c` / `InotifyTest`; an earlier version of the same source as a program (`-DMAIN`) passed on a Linux 6.8 kernel, 3 of 3 runs.
- System properties (`bionic_common.c`, both hosts): `ro.build.version.sdk` is "37", as `android_get_device_api_level`
  says, and `ro.build.version.codename` is "REL", through `__system_property_get`, `_find`, `_read` and `_read_callback`.
  So is each property `--prop` or `setprop` set, from before the app's libraries load and as it changes (`SysProps.attachNative`, adb.md "System properties"); a value over 91 bytes (`ro.` only)
  comes whole from `_read_callback`, and from the others as bionic's "Must use __system_property_read_callback() to read". The properties of the `Build` fields (`ro.build.display.id`, `ro.product.model`..., the table in `SysProps`)
  have what Java's fields have, `--build`'s values too, as the first library loads and again when `DeviceIdentity` has set the fields (`SysProps.buildToNative`, issue 1672): Dart's
  `Platform.operatingSystemVersion` is `ro.build.display.id` and throws when there is none. A field that is "unknown" has no property. The ABI ones are the host's, or `--build`'s, from the first library on. Every other name is absent ("" and NULL), which the readers take. The level was absent too but for a Mac with `APKSIM_AAUDIO=1`, and a library that cannot read it may
  refuse to go on: MapLibre's `JNI_OnLoad` logged "cannot read the Android API level" and registered no methods. The
  NDK's `__builtin_available` reads both: with no level it takes 10000, and with no codename a preview, so either one
  missing makes it say yes to every version. Still absent: the serial and what no `Build` field has. `check_properties` in
  `loaderfixture.c`; `propfixture.c` (`DeviceIdentityTest`, `LogTagTest`, `prop-check.py`) for the ones that are set and the `Build` fields'.
- Also for Flutter (Mac only): `sched_setaffinity` succeeds and changes nothing,
  `sched_getaffinity` gives every CPU, `__sched_cpucount` (CPU_COUNT) counts them, `pthread_getschedparam` gives
  SCHED_OTHER (Linux's 0) at 0; `__openat_2`, `lseek64`, `malloc_usable_size` (`malloc_size`), and `__gnu_strerror_r`
  (Mac and Linux, issue 801: translates Android errno with `a2d_errno` on macOS, unlike host `strerror` fallthrough,
  and falls back to `Unknown error N`).
  `loaderfixture.c` `properties`, `priority`, `libcNames`. What `_FORTIFY_SOURCE` makes of ordinary calls, each with the buffer's size last and an abort past it: `__poll_chk`,
  `__ppoll_chk`, `__pread64_chk`, `__pwrite64_chk`, `__readlinkat_chk`, `__recvfrom_chk`, `__sendto_chk`, `__mempcpy_chk`, `__memrchr_chk`, `__getcwd_chk`, `__umask_chk` (`__stpncpy_chk2` is still missing); and `ppoll`, whose
  wait is rounded up to a whole millisecond and whose signal mask is ignored (Linux: only those glibc lacks). `fortifyfixture.c` / `NativeLoaderTest.fortifiedCallsAreThere`. And the app-scoped environment (`getenv`, `setenv`, `unsetenv`, `putenv`, `clearenv`, `environ`, in `bionic_common.c` for Mac and Linux, shared with Java's `OsEnv` once `ElfLoader` attaches) starts with a device's `PATH` and `ANDROID_ROOT` (`/system`), `ANDROID_DATA` (`/data`) and `ANDROID_STORAGE` (`/storage`), which init gives every app (Skia opens `$ANDROID_ROOT/fonts/...` with no fallback), without reading or mutating the host process's live `environ`; only `TZ` is passed on to the host, whose `localtime` and `mktime` read it there (when one of these functions changes it, not when `environ` itself is assigned). As in bionic, `environ` is the environment whoever made the array (one that native code assigned is copied at the next change), and no string or array is freed. Not done: what native code starts with `system`, `popen`, `execv`, `execvp`, `execl` or `execlp` gets the host's environment, not the app's changes (`execve` and `posix_spawn` with `environ` do, so a shell started that way looks for its commands in the device's folders, which the host lacks).
  The fonts themselves and `/proc/self/exe`, which the Dart VM reads as it starts, are storage-and-device.md's.
  `libcfixture.c` `deviceFiles` / `NativeLoaderTest.aDevicesEnvironmentAndSystemFilesAreThere`, `envfixture.c` / `OsEnvTest`.
- `assets.c` (Mac and Linux): libandroid's asset calls, through the app's own Java AssetManager
  (`dev.apksim.NativeAssets`), so native code sees the assets the app's Java code sees: `AAssetManager_fromJava` (one
  pointer per Java AssetManager, held by a weak reference so native code does not keep it alive), `AAssetManager_open` (the asset read whole into memory of
  ours, whatever the mode: what a device does for a compressed asset with ACCESS_BUFFER; NULL for a missing asset or a
  folder), `AAsset_getBuffer`, `read`, `seek`/`seek64` (Android's `handleSeek`: before the start or past the end is -1),
  `getLength`/`64`, `getRemainingLength`/`64`, `isAllocated` (always 1), `close`; `AAsset_openFileDescriptor`/`64` a
  dup of the APK's descriptor with the stored asset's start and length (`AssetManager.openFd`), -1 for a compressed one
  as on a device; `AAssetManager_openDir` and `AAssetDir_getNextFileName`/`rewind`/`close` (files only, no subfolders;
  a missing folder is an empty one). Only open, openDir and openFileDescriptor call Java; a thread the JVM never saw is
  attached as a daemon at its first call and detached when it ends. Before, every Flutter app crashed in `libflutter.so` when
  `AAssetManager_open` gave the stub's -1 as a pointer (it reads `flutter_assets/FontManifest.json` and
  `NativeAssetsManifest.json` this way). Not done: nothing is mapped or streamed, whatever the mode: an open holds the
  asset in the Java heap (read whole) and then in native memory, so a very large one (a game's pack file) can fail to
  open where a device streams it; `AAssetManager_fromJava`'s small structs are never freed. `loaderfixture.c` `assets` (the test app's `loader-fixture/`
  assets, on the test's thread and a native one) / `NativeLoaderTest.assetsReadThroughLibandroid`.
- **The native census** (`scripts/native-census.tsv`, `scripts/native-census.py`): what an import or a `dlsym` gets when
  no library of the APK has the name. One row per symbol of the NDK's libc, libm, libdl, liblog, libz, libandroid, EGL,
  GLES and libjnigraphics, with a status for the Mac and for Linux (`ARM64/X86_64` where the two differ): `shim` (a table
  of `native/`), `host-same` (the host's function behaves as Android's: reviewed), `host-differs` (the host has the name
  with another struct, constant or meaning; the note says which) and `missing`. Libraries nothing here implements have
  one row each. Only `host-same` names are taken from the host (`native/native_census.h`, a sorted table made from the
  census, in `bionic_lookup`). Every other name without a shim is a missing import: its typed stub, the load line, the
  crash summary, and for `dlsym` NULL with a `dlerror` and no line on stderr. Before, `bionic_lookup` ended in
  `dlsym(RTLD_DEFAULT)`, so whatever macOS, the JVM or Robolectric's library exported was bound without a word: `sem_init`
  (issue 848), `glGetString` (811), `ANativeWindow_fromSurface` (899, a crash in libandroid_runtime; now
  "Native EGL" below). On the
  Mac a `host-same` name comes from libSystem, libz, libc++ or libiconv by handle, since RTLD_DEFAULT answered from
  another library with a copy (`open_memstream` from CoreImage, `reallocarray` from libcrypto). On Linux it is
  RTLD_DEFAULT, where `libdevicepaths.so` is in front, then the image's libz and libstdc++.
  - *A row's status*: run `--compare mac`, and `--compare arm64|x86_64 --headers DIR` with an Ubuntu 24.04
    /usr/include (the packages `libc6-dev`, `linux-libc-dev`, `zlib1g-dev` of each architecture, unpacked). It compiles the
    NDK's headers and the host's (one that is not there or does not compile fails it) and writes what differs of the prototype, of the structs it
    reaches (size, offsets) and of the constants that belong to the function into `differs`. `host-same` needs either
    nothing there or a note on why it does not matter, and an empty column says nothing about behaviour: read the function,
    and ask what it does in another locale, as another user and with a NULL or a literal. `glob` was `host-same` on Linux,
    where its struct, flags and results are others: --compare left out every name beginning with `gl`, meant for GL's. In doubt it is
    `host-differs`; shim it when an app wants it (`scripts/corpus.py --imports-only`). `declared nowhere` is a symbol no
    header has (compiler and C++ runtime names).
  - *The check* (no arguments; CI quick check, needs no NDK) fails on an NDK symbol without a row (with the census's NDK
    installed; CI has none, and sees only a missing variadic one), a status or a note that is missing, a name in a shim's table that the
    census does not call `shim` and the reverse, a variadic or `va_list` function that is `host-same` on the Mac (macOS
    reads those from the stack), and a stale `native_census.h`. After a change to a shim's table: set the row's status,
    then `scripts/native-census.py --update`. After a new NDK: `gen-ndk-returns.py`, then `--update`, which adds the new
    symbols as `unclassified`.
  - *Off switch*, for one release: `--jvm -Dapksim.nativeFallthrough=true` (read at each load, warm launches too) binds
    what the census refuses to whatever the process has, as before (but no `gl*` on the Mac: issue 811). The load line
    names the imports it would change, and the switch. `native-stubs-check.py` and a run of `native-loader-check.sh` test
    it. Remove it (ElfLoader, `native_fallthrough`, the
    launcher's list) after that.
  - *Functions added with it* (`bionic_libc.c`, both hosts; `hostfixture.c`): `strerror` and `strerror_r` (error numbers;
    glibc's symbol is the GNU one), `strtold`, `strtold_l`, `wcstold` (Android's long double is an IEEE quad in a vector
    register, with a double's precision on the Mac), `lroundl`/`llroundl`, `sqrtl` (bit-exact IEEE-754 binary128 in
    integer arithmetic on the Mac, `sqrtf128` on x86_64 Linux, host `sqrtl` on arm64 Linux; needed by libraries such as
    ML Kit's `libbarhopper_v3.so`), `ilogb`, `fegetround`/`fesetround`, `pathconf`, `localeconv`, `isatty` (never), regex, `fnmatch`,
    `basename`/`dirname` (Linux), `glob` (above; macOS's `gl_matchc` is an int), `nl_langinfo`
    (other item numbers; its stub's NULL crashed the usual `strcmp(nl_langinfo(CODESET), "UTF-8")`), `getpwuid`, `getgrgid`
    and their kin (the app's user and group, not the Mac's or the image's), `gethostname` (Mac: "localhost"), and every stdio function that
    takes a `FILE`, for code that has `stdin` as `&__sF[0]` (`fgets` read through it as a FILE), including `fgetpos`,
    `fgetpos64`, `fsetpos` and `fsetpos64` on both hosts through `ftello`/`fseeko` (Android's `fpos_t`/`fpos64_t` are
    8-byte `off_t`, whereas glibc's are 16-byte structs; checked by `fposfixture.c` / `FposTest`). The Mac's
    `sendfile`, `accept4`, `getnameinfo`, `getifaddrs`, `mkostemp`, `lseek`'s SEEK_DATA and SEEK_HOLE, and a few names macOS lacks
    (`ftruncate64`, `pread64`, `pwrite64`, `preadv64`, `pwritev64`, `memalign`, `getrandom`, `eventfd_read`). An app's `fclose` or `freopen` of a standard stream
    leaves the process's own open. `hsearch` (macOS's `hdestroy` frees the app's keys), `popen` and `fopen` with "e"
    (macOS refuses it, or ignores it), `get_crc_table` (64-bit entries there), `strchrnul` (macOS 15.4), `syslog` on Linux.
  - *Locale* (`bionic_wchar.c`, both hosts): the process's is the user's. In a UTF-8 one macOS's `isalpha(0xe9)` and
    `isspace(0xa0)` are true for a byte, in "C" its `towupper` and `wcwidth` know ASCII only; `strcoll`, `glob` and `strftime`
    sort and name days in the user's language. Byte classes are ASCII here, wide ones Unicode's, the order `strcmp`'s, the
    names English, and the `*_l` functions ignore their locale, as bionic's do (glibc's crash on `LC_GLOBAL_LOCALE`).
    The legacy ELF data symbol `_ctype_` stores a pointer to the byte classification table. An older GNU C++ runtime
    dereferences that symbol during stream parsing. `native-stubs-check.py` reads it the same way and checks the masks.
    `MB_CUR_MAX` is 4. Not done: `%ls` and `%s` of the wide formats on Linux.
  - *Static mutex initialisers on x86_64 Linux*: `PTHREAD_RECURSIVE_MUTEX_INITIALIZER_NP` has the type in glibc's lock
    word, so the first lock waited for ever. `host_mutex` (`bionic_linux.c`) moves it to where glibc has it.
  - *A stub's answer*: `sbrk` and `shmat` fail with `(void *)-1`, not NULL (`gen-ndk-returns.py`).
  - *Cost*: the binary search stands in for dlsym's walk of every loaded image for a name nobody has: all of libluanti's
    757 imports take 1.0 ms against 1.7, libmpv's 574 0.65 against 1.45, and libwebrtc's 238 the same as before (0.2).
  - *Corpus* (16 apps, December 2026): the names bound before and refused now are `ANativeWindow_*` (9 apps link it),
    `setitimer` (Luanti's Lua profiler: its signal would end the process, no handler being installed) and `__libc_init` (WireGuard's
    command-line programs). Each app's 12 s on the Mac ended as before.
  - *Not done*: `glob` with `GLOB_ALTDIRFUNC` on the Mac (the app's `readdir` gives Android's structs: it fails with ENOSYS); `%Lf` of an x86_64 app prints
    the x87's number on Linux; the rest of the long double functions on the Mac (`fmodl`, `sinl`, ...) and x86_64 Linux are refused.
- **Flutter** (on an Apple Silicon Mac and in the Linux image: "On Linux" below; the figures are the Mac's): the engine in the APK runs, and draws with Impeller on GLES ("Native
  EGL" below), a plugin's textures and Android views among its own ("External textures"). The corpus's four (LocalSend, Trudido, TU Expense, Sossoldi) reach their first screen, and a tap changes it
  (screenshots looked at, 2026-12-21).
  - *Without a GLES library* `elf_load` refuses `libflutter.so`, if it has a DT_NEEDED on `libEGL.so`, before its constructors run (issue
    845), as Impeller goes on with a NULL config after EGL failed (SIGSEGV). One line says what is missing (`nativegl_problem`: none on this Mac and `apksim gles install`, `--gles off`, or the folder and dyld's
    reason, without its list of paths) and is the UnsatisfiedLinkError's text too: Flutter's ReLinker catches that and blames the ABI ("Could not find
    'libflutter.so'. Looked for: [armeabi-v7a]"), an uncaught exception, exit 10. The exit line, the log's last, says the real reason again (`ElfLoader.refusal`, for any library an uncaught exception names that did not load earlier), and the other engine is not suggested then (`ElfLoader.notApksims`). Any other library that lacks it gets the same
    line as it loads, before its missing imports, and again at its end if it crashes or aborts after a call that failed for it (host.md "Fatal signals"). One that imports none and asks `dlsym` (SDL) gets NULL, and the line then (`gles_symbol`). `scripts/gles-check.py --launch` has the cases.
  - *Start-up* ("ANGLE's shaders" below; an M4 Pro under a load of about 10 from other work and, for the warm ones, 7; medians of 5 interleaved headless launches, 3 for the warm
    ones, in ms from the command to the first frame native code posted, `native-frame` in the log; "before" is `-Dapksim.shaderCache=false`; a build without the change
    gave Trudido 3.9 s and Sossoldi 3.1):

    | App | Cold, before | Cold, no cache yet | Cold | Warm, before | Warm |
    |---|---|---|---|---|---|
    | fixture | 911 | 703 | 674 | 523 | 169 |
    | Trudido | 3560 | 773 | 774 | 3083 | 319 |
    | Sossoldi | 3433 | 813 | 762 | 2567 | 304 |
    | TU Expense | 3650 | 821 | 808 | 2962 | 311 |
    | LocalSend | 3699 | 1157 | 1017 | 3383 | 564 |

    "No cache yet" had macOS's own cache of GPU pipelines from earlier launches: a Mac that never ran the app was not measured.
    Of what is left in a cold launch 500-650 ms are the framework's, as in any app. In Trudido's 300 ms after that, translating its 130 shaders to Metal's
    language is 53 ms of the raster thread and creating the display 30-45; LocalSend's main thread is idle for most of them (`sample`). ANGLE and its
    display made ahead, from the moment the APK is known, saved 1-6 ms of 165-300 in 7 warm pairs per app: not kept.
  - *Text*: letters come as keys, which `TextInputPlugin` gives its text field while `InputMethodManager.isAcceptingText()` is true and the
    view was asked for a connection (robolectric-overrides.md "The served view"), and what no key types is committed, in order (control-commands.md, `Host.sendChar`). `flutter-check.py`
    `text`, `text_editing`, `text_pasted`, `text_replayed`: plain, password, multi-line and digits-only fields, caret, selection, Backspace and Delete, Enter, accents, CJK, an
    emoji. Typed into TU Expense's search field and LocalSend's Send > Text dialog too (screenshots looked at, 2026-12-21).
  - *Semantics*: the first `nodes`, `tap-text`, `ui` or `wait until` turns accessibility on in the app and waits for the tree (control-commands.md, `LateTrees`).
    LocalSend's journey (`scripts/journeys/localsend/send.json`) passes by its labels.
  - *Pace*: a frame crosses the main ALooper three or four times (the engine's tasks are a timerfd there), begins at an AChoreographer callback and ends in
    `eglSwapBuffers`; each of the three has to be quick and on Host's grid (`alooper.c` below, "Native EGL", host.md `NativeVsync`). Frames on pace (`frames`: at most 9.5 ms after the one before), before and after, three interleaved
    runs each on an M-series Mac at load 4-18: LocalSend's list dragged 64-86% and 96-97%, Trudido 66-85% and 90-99%, the fixture's list 84-90% and 94-96%, its animation 67-72% and 99%
    (120.0 fps, p95 9.0-9.2 ms).
    What is left per frame is mostly the read back in `eglSwapBuffers`: 2.3 ms at the median on LocalSend.
  - *On Linux* (2026-12-22, the arm64 image under Colima, Mesa on the CPU): `flutter-check.py` passes on the release fixture but for what it skips there: `text_pasted`
    needs a JDK, and `smooth_start` had 4 to 8 frames over 100 ms (the worst 410-660 ms of the raster thread, among the first, with no shaders kept yet). An animation
    held 120 fps in three runs, and a drag of the list in two (p90 8.3 ms; 16.7 in the third, the Mac busy). The corpus's four reach their first screens (screenshots looked at; `native-frame` 1.2-2.0 s).
    The fixture's debug build starts, draws and takes taps; hot reload was not tried there. Its x86_64 build passes the same cases in an amd64 container under Rosetta.
    Curves have jagged edges: Impeller asks for four samples and there is one ("Native EGL").
  - *Not done*: Vulkan: the engine asks `dlopen` for `libvulkan.so`, gets NULL and draws with GLES; TU Expense's llama.cpp
    plugin imports six `vk*` functions, which the app never calls (open-work.md).
  - *Debug builds* (Dart's JIT; `flutter run`, `flutter attach`, hot reload and hot restart: adb.md "Installing another build of the running app", checked by `scripts/flutter-run-check.py`). The engine starts Dart's VM with `--no_write_protect_code`,
    code pages writable and executable at once, and macOS refuses those: "mmap failed: 13 (Permission denied)", exit 134. The VM can also flip its
    pages between the two (its engines for Apple's systems do), but the engine takes no VM flag from outside but those on its own list, and ends the
    process at this one. So `dart_write_protect` (`elfloader.c`, `libflutter.so` only) changes two of the engine's constants in this process's copy:
    `--no_write_protect_code` becomes a flag the VM does not know (which the engine tells it to ignore), and `--background_compilation`, the VM's default
    anyway, `--write-protect-code`. The VM's own name for that flag is the end of the second string, so it is renamed too, which is harmless: the VM turns
    `-` into `_` before it looks a flag up, so nothing finds the hyphenated name, and the flag keeps its default. An engine without both strings that has the VM's compiler service (`kernel-service`, only in debug engines) gets a line that
    names its Dart version and what will happen, and is started as it is. `scripts/flutter-engine-strings.py VERSION|FILE...` asks Google's published engines (MD5 as the server
    says): the debug ones of 13 Flutter versions, 3.13.9 to 3.52.0-0.2.pre (Dart 3.1.5 to 3.15 beta), have both strings once; two profile and five release engines have no
    `--no_write_protect_code` and are not touched. A debug engine reads `CTR_EL0` too, 1 to 15 times (`raw_patch_cache_type` below). Only 3.50.4 was run.
- `elfloader.c` logs, once per library as it loads, the imports nothing implements (neither another loaded library,
  the shim nor a `host-same` row of the census): `[apksim] lib/arm64-v8a/NAME.so: N imports have no implementation: a, b, c` (names
  counted once each, the list cut at ~400 characters with `(list cut)`, weak imports left out), and after it those the
  host has but not as Android's, with the switch that binds them. Before (issue 523) the
  line named the symbol only, without its library, and every relocation of it. Of the test app's fixtures only
  `libmissingfixture.so` prints one.
- `bionic_common.c` (Mac and Linux) `missing_stub`: the stub each such import gets. A call logs `native code called
  unsupported function: NAME` (the first 20 of a name) and fails as that function does: 0 for one returning a pointer,
  a handle, an unsigned value, a bool or a GL or EGL value, 38 (ENOSYS) for `pthread_*`, `posix_*` and others that
  return an error number, 0.0 in d0 for all, else -1 with errno ENOSYS; a variable (`SL_IID_*`, `AMEDIAFORMAT_KEY_*`)
  reads as NULL. The kinds are `native/ndk_returns.h`, a sorted table `scripts/gen-ndk-returns.py` makes from the NDK's
  headers and stub libraries (rerun it for a new NDK; names whose failure is the default are not in it, and an
  undeclared `gl*`/`egl*` name is 0, and `UNDECLARED_POINTERS` there has the names no header declares that return a pointer, `__memrchr_chk` say). Stubs also zero what callers read unasked: one value of `glGetIntegerv` and its kin, the
  names of `glGen*`, `eglInitialize`'s version, `eglChooseConfig`'s count (`outs`). `eglGetError` is EGL_NOT_INITIALIZED
  once after a failed EGL stub, then EGL_SUCCESS, so a loop until EGL_SUCCESS ends. A `gl*` stub calls the real function instead on a
  thread with a context of a real GLES current, Java's or native code's, and an `egl*` one where there is a GLES library (rendering.md "GLES", "Native EGL" below). One slot per name, 1024 for the process; names past them
  share a stub per kind that still logs, without the name or the zeroing. Before, every stub returned -1 (a pointer an
  app read through: issue 897, `glGetStringi` then `strlen`; a `while (glGetError())` without end), each importing
  library took a slot of its own, and past the last (512 then) the import was NULL. Checks: `scripts/native-stubs-check.py` (the
  library loaded in Python; first in `native-loader-check.sh`), `missingfixture.c` / `NativeLoaderTest.missingImportsFailAsTheFunctionDoes`.
- `DT_SONAME` (`elfloader.c`, `bionic_common.c`, `scripts/so-imports.py`, `scripts/compat.py`): APKs only package
  `*.so` files under `lib/<abi>/`, while cross-compiled libraries can embed a versioned `DT_SONAME` (e.g.
  `libfoo.so` with `DT_SONAME` `libfoo.so.1`) referenced by another library's `DT_NEEDED` or `dlopen`. `elfloader.c`
  saves `DT_SONAME` on `Module.soname`, and `loaded_in` matches bare names (`DT_NEEDED`, bare `dlopen`, `needed_by`,
  `local_group`) against already-loaded libraries by filename first and then `DT_SONAME` (picking the first-loaded
  module on duplicates, matching bionic). On-disk search stays strictly by filename (no directory scan by `DT_SONAME`,
  so missing preloads still fail as on Android). Path loads (`load_in` and `dlopen` with `/`, in both app and plugin
  spaces, including under `RTLD_NOLOAD`) deduplicate by `(dev, ino)` or load path via `loaded_file_in`/`elf_loaded_file`
  and never match by `DT_SONAME`. `compat.py` and `so-imports.py` include packaged `DT_SONAME`s in the set of available ABI
  libraries so `apksim compat` does not misreport them as missing dependencies. `sonamefixture.c` /
  `NativeLoaderTest.dtNeededAndDlopenMatchLoadedLibrariesBySoname`, `DexLoadingTest.aPluginsPathDlopenDistinguishesDirectories`,
  and `scripts/compat-check.py` check these paths.
- `dlopen` (`bionic_common.c`) fails for a library that is not there: NULL, with bionic's message in `dlerror`. In
  order: for bare names, a loaded library matching that filename or `DT_SONAME`; for paths containing `/`, a loaded
  library matching that file's `(dev, ino)` or load path; the APK's own; a handle for the NDK's public libraries (`is_system_lib`; by
  name, or under /system or /apex), whose `dlsym` finds the shim's and host's functions ahead of an app library's of the
  same name. `RTLD_NOLOAD` (4) loads nothing. Libraries nothing here implements a function of
  (`elf_system_lib`: Vulkan, AAudio by default, OpenSL ES, OpenMAX AL, NNAPI, media, camera2, AMidi, binder, ICU, sync)
  are NULL to dlopen, with a line on stderr, since an app that probes for one has another path, and still
  load as a DT_NEEDED, with stubs (the APK's own copy first). Before, every name gave a handle. EGL and GLES keep
  theirs (`dlsym` finds `glGetString` and `eglGetCurrentContext`, and the other `gl*` functions once Java has a real context: rendering.md "GLES"; with native EGL every function the library has). `libcfixture.c` `dlopen`,
  `unimplemented`.
- On macOS, `APKSIM_AAUDIO=1` exposes `libaaudio.so` so Oboe can
  open a shared output callback stream. `native/aaudio.c` adapts mono/stereo PCM16 or float blocks to the default
  AudioUnit output, with the unit muted. The first non-silent block is logged before volume control. This path
  needs an output device. Recording, blocking writes and OpenSL ES are unsupported. The launcher sends
  `apksim.aaudio` on every Mac launch. ElfLoader sets the native flag before loading a library so the app gets
  its own setting even when the standby process inherited a different environment.
- Structs and numbers that differ on the Mac, reached by name before (`bionic_sys.c`, `bionic_wchar.c`; `libcfixture.c`
  has guard bytes after each struct): `uname` (1280 bytes there, 390 here: Luanti 5.18.1 of the corpus ended with "stack
  corruption detected"; it gets further now and stops at EGL) answers as `adb shell uname -a`; `statfs`/`statvfs` and
  the f and 64 forms (2168 against 120, from the host's statfs, so through `devicepaths.c`); `gettimeofday` and
  `getrusage` (macOS's tv_usec is an int, so the upper half of Android's was garbage; ru_maxrss in kB); `tcgetattr` and
  `tcsetattr` (ENOTTY, as for any descriptor of an app; Linux too); `getrlimit`, `setrlimit`, `prlimit` (resource
  numbers, RLIM_INFINITY). The Mac copies limit pairs through the kernel so an inaccessible input or a read-only
  output returns EFAULT instead of crashing the process. `limits.c` covers the plain and 64-bit entry points, including
  buffers straddling a protected page. An invalid soft limit leaves even an aliased output untouched. Also supported are
  `msync` (MS_SYNC is macOS's MS_KILLPAGES); the `*at` calls (AT_FDCWD, AT_REMOVEDIR and the
  other flags, UTIME_NOW and UTIME_OMIT); `sysconf`'s `_SC_PAGE_SIZE`, `_SC_OPEN_MAX`, `_SC_CHILD_MAX`. The multibyte functions (`mbrtowc` and the rest, also `<uchar.h>`) are apksim's own
  on both hosts, always UTF-8: macOS's mbstate_t is 128 bytes against 8, and both hosts convert by the process's locale.
  `kill`, `raise` and `pthread_kill` translate signal numbers (SIGUSR1 was SIGBUS); one the app has a handler for is
  dropped, since handlers are never installed (but SIGSEGV's and SIGBUS's in a library like Go's, below), unless it is a fatal one. `tgkill` does the same on Linux; on the Mac,
  which has no thread for a Linux tid, it checks the number and sends nothing, so a library that ends the process this
  way runs on. Blocked signals are "Signals", below. `sigaltstack` keeps what the library sets and
  changes nothing: the thread's stack is the JVM's (issue 876). Not done: `android.system.Os.uname()` (null: no shadow).
- Variadic functions on the Mac: every one the NDK declares, and every one taking a `va_list`, has an entry in
  `bionic.c` (`dprintf`, `asprintf`, the wide printf and scanf families, `err.h`, `execl*`, zlib's `gzprintf`, the log
  buffers), else it would be libSystem's, which reads its arguments from the stack. `scripts/native-census.py`
  (CI quick check) fails when one that `scripts/ndk-variadics.tsv` names is `host-same` on the Mac; `clone`, `error` and
  `error_at_line` are `missing`, macOS has none. Wide formats go through UTF-8 (`a_format`'s `wide`), strings are formatted by apksim (`%ls` by the host's locale
  ended in a negative length, `%.*s` read up to the NUL), and `fprintf` has no 4 KB limit any more. The scanf family passes on as many pointers as the
  format has (`scan_pointers`; `libcfixture.c` `scans`): a UUID parser's 17 were cut to 12, and `vfscanf` stored the rest wherever the stack said. macOS's scanf ends at
  `%m` and `%b`, storing nothing, and reads only the `0` of a `0b` number for `%i`; Android's reads all three. `ptrace` is 0 for PTRACE_TRACEME (macOS's 0 is PT_TRACE_ME, which
  stops the process at signals) and EPERM otherwise; on Linux PTRACE_TRACEME is 0 too, in the app's process only (the
  launcher would be its tracer and the first signal would stop it), and the rest is the kernel's. `%ls` of other than ASCII on Linux is glibc's, by the process's locale.
- The processors' files (issue 1045, Mac only): ONNX Runtime 1.22 ended the process as its library loaded. Its static
  initializer asks cpuinfo (XNNPACK's and PyTorch's too) about the processors and logs a failure before any logger exists;
  that throws, and nothing catches it. cpuinfo gives up without `/sys/devices/system/cpu/possible` and `present`, and then
  without `/proc/cpuinfo`: each alone still ended it. `libdevicepaths` answers for both now (storage-and-device.md
  "The processors' files"). Checked with ONNX Runtime 1.22.0 (1.22.2 is not on Maven Central) in a throwaway app that runs a
  matrix product on XNNPACK: exit 134 before, the right answer after. The missing imports of the
  same log were not the cause (with them stubbed it runs), and are there now:
  - `sched_getcpu` and the getcpu system call (the processor macOS names, below sysconf's count); `lroundl`, `llroundl`
    (x86_64 Linux too: a long double is an IEEE quad); `nftw`, `ftw` and their 64 forms on both hosts (the callback gets
    bionic's `struct stat`, and bionic's FTW_ numbers, where glibc has others).
  - `fts_open`, `fts_read`, `fts_children`, `fts_set` and `fts_close` on both hosts (`bionic_fts.c`, issue 1135): the app
    reads `FTS`, `FTSENT` and the `struct stat` in it, and the hosts have others by those names, so it is bionic's own
    `fts.c` (OpenBSD's, BSD licence, THIRD-PARTY-NOTICES.md) over the host's `opendir`, `readdir` and `fstatat`, which map device
    paths: `fts_path` and `fts_accpath` stay the paths the app gave. Swift's Foundation lists
    `/system/etc/security/cacerts` with it and got ENOSYS. As on a device, a walk without `FTS_NOCHDIR` or `FTS_LOGICAL` changes
    the process's working folder until `fts_close`, the JVM's too. A folder mapped inside a mapped one is listed as it is on
    the host. Checked against bionic's `fts.c`, both compiled for the Mac: 8,000 walks of random trees with random options, `fts_set`
    and `fts_children` between the reads and folders that cannot be read (`FTS_AGAIN` for files only: on a followed link
    bionic's uses freed memory) gave the same
    entries, errors and working folders. `ftsfixture.c` / `NativeLoaderTest.ftsWalksAsAndroids`, `ftsListsAFolderOfTheDevice`; it also
    runs as a program against a host's own `<fts.h>`.
  - `process_vm_readv` and `process_vm_writev`, and their system calls 270 and 271, for the process's own memory (another
    process: EPERM). libunwind asks this way whether an address can be read: EFAULT, not a fault. Newer ones, and Abseil,
    ask `rt_sigprocmask` with a `how` of ~0: EFAULT for an address that cannot be read, else EINVAL.
  - `processorfixture.c` / `NativeLoaderTest.theProcessorsFilesAreThere`, `javaReadsTheSameProcessors`, `theProcessorsFilesCannotBeChanged`,
    `theKernelsFilesAreThere` (the files of `/proc` and `/sys` any app may read on a device, and libraries do: add the next one that turns up missing),
    `aLibraryCanAskWhetherAnAddressIsReadable`, `nftwAndFtwWalkAsAndroids`; `numbersAndLongDoublesAreAndroids` for `lroundl`.
  - Not done: `getauxval(AT_HWCAP)` is still 0, so a library that asks it (cpuinfo on arm64) sees no optional CPU
    features. On macOS arm64, `host-same` functions such as `strtol` now sync cached `__errno()` pointers via the
    `bionic.c` trampoline (see "Cached `__errno()` pointers on macOS arm64" below); explicit shims also report errno
    directly (`REPORTED` in `bionic_net.c`, `socketErrno` in `libcfixture.c`: `socket`, `socketpair`, `close`,
    `bind`, `connect`, `accept`, `accept4`, `getsockname`, `getpeername`, `send`, `sendto`, `sendmsg`, `recv`, `recvfrom`,
    `recvmsg`, `setsockopt`, `getsockopt`, `poll`, the interface `ioctl`s, `read` and `write`, plus `readv`, `writev`,
    `pread`, `pwrite`, `preadv`, `pwritev` and their 64-bit aliases in `ioerrno.c`). BoringSSL clears errno before
    every operation, so Cronet took EINPROGRESS for connected and EAGAIN for end of stream.
- A Mac stream receive can leave the source address untouched and give a length of zero. In that case
  `received_address` returns length zero without reading the family from a previous datagram. `recvaddr.c` checks
  both `recvfrom` and `recvmsg` after UDP, plus a datagram with space for one address byte.
- Small imports the Expo report of issue 1058 named (`bionic_net.c`, `bionic_common.c`, `bionic_sys.c`), each a stub before:
  - `recvmmsg` and `sendmmsg` (QUIC: react-native-quick-crypto; Mac only), as the kernel's over the shim's `recvmsg` and
    `sendmsg`, so addresses, flags, timestamps and `network offline` are theirs, message by message. The answer is how many were done; an error
    is -1 only when it was the first message's. `MSG_WAITFORONE` waits for one; the time limit is looked at after each datagram and
    what is left of it written back (a call waiting for the next datagram waits on, there too); an error the socket held comes
    first; `sendmmsg` takes 1024 at most and stops after a stream took part of a message. Both set errno where a caller in a
    loop keeps a pointer to it. The emulated netlink socket answers both. Also raw (243, 269). Not done: an error after the first datagram is lost (Linux gives it to the next
    call), and ancillary data is dropped on sending, as `sendmsg` does.
  - `__libc_current_sigrtmin` and `sigrtmax` (`SIGRTMIN`: Sentry's NDK library): 42 and 64, both hosts. Bionic keeps 32 to 41
    (the NDK 29's libc.a, API 36; 41 is the first in NDK 27's); glibc's own answers 34. Such a signal is like any other here: a handler is remembered and never
    run, sending one that has a handler and is not blocked does nothing (0), and without one is EINVAL on the Mac, where a device ends the
    process. So a library that asks another thread for its stack by signal waits until it gives up.
  - The twelve `xattr` calls (Mac; raw 5 to 16 too): macOS's have more arguments and other flags, so they were refused. What
    an app may on a device: `user.` names on files and folders; `trusted.`, `security.` and names without a namespace fail as the
    kernel answers an app. Kept on the host's file by the same name, so Java's (`FileAttributes`, robolectric-overrides.md) and these agree;
    the host's own attributes are not listed, and apksim's (`user.apksim.*`, MediaStore's mark on a pushed file) are not there for the app;
    on Linux, where the kernel's calls answer, native code still sees that mark. Not done: names above macOS's 127 bytes (ENAMETOOLONG; Linux takes 255), f2fs's
    limit of about 4 KB for a file's attributes, SELinux's own `security.selinux` (a device lists it).
  - `hostfixture.c` `messages` and `attributes`, `libcfixture.c` `signals` / `NativeLoaderTest.recvmmsgAndSendmmsgTakeSeveralDatagrams`,
    `extendedAttributesAreLinuxs`, `apksimsMarkOnAPushedFileIsNotTheApps`, `signalNumbersAreLinuxs`. Not compared with a device or an emulator.
  - Character-device `poll` / `ppoll` (`bionic_net.c` `net_poll`, Mac only): macOS returns `POLLNVAL` on `/dev/null`,
    `/dev/zero`, `/dev/random` and `/dev/urandom`, breaking callers such as OpenSSL's `RAND_poll`. When `poll` reports
    `POLLNVAL`, `chrdev_ready_events` checks cached `st_rdev` values and synthesizes Linux's `DEFAULT_POLLMASK`
    (`POLLIN | POLLOUT | POLLRDNORM | POLLWRNORM`) for `/dev/null`, `/dev/zero` and `/dev/urandom`, and `random_poll`
    (`POLLIN | POLLRDNORM`) for `/dev/random`; if every ready count came from unready character-device requests with a
    non-zero timeout, `net_poll` retries the remaining descriptors with those entries masked to `-1`. Normal socket/pipe
    polls take no `fstat` overhead. Checked by `hostfixture.c` `charDevices` /
    `NativeLoaderTest.characterDevicesPollAsOnLinux` on Mac and Linux arm64.
  - `AF_UNIX` `SCM_RIGHTS` (`bionic_net.c`, Mac only): `net_sendmsg` and `net_recvmsg` translate Android
    `SOL_SOCKET`/`SCM_RIGHTS` control messages (up to `A_SCM_MAX_FD = 253` descriptors, applying `MSG_CMSG_CLOEXEC`,
    closing truncated or unrequested descriptors on non-`MSG_PEEK` `recvmsg` even when `msg_control` is `NULL`/0, and
    setting `MSG_CTRUNC`). Checked by `hostfixture.c` `unixRights` / `NativeLoaderTest.unixRightsTransferDescriptors`
    on Mac and Linux arm64. Not done: `recvmsg(MSG_PEEK)` cannot materialize descriptors on macOS (macOS zeroes them,
    so the shim reports `MSG_CTRUNC` without returning or closing descriptors while keeping them queued for the real
    `recvmsg`); `recv`/`recvfrom`/`read` on a Unix socket with pending `SCM_RIGHTS` do not close discarded descriptors
    on macOS as Linux does; and other ancillary control types besides `SCM_RIGHTS` and `SO_TIMESTAMP` are ignored.
  - `libandroid.so` multinetwork DNS (`bionic_net.c`, `-lresolv`, Mac only): `android_getaddrinfofornetwork` delegates
    to `net_getaddrinfo`; `android_res_nquery`, `android_res_nsend`, `android_res_nresult`, and `android_res_cancel`
    run `dns_query(3)` on a detached `apksim-dns` worker over an `AF_UNIX` `SOCK_STREAM` socketpair (`FD_CLOEXEC`,
    `SO_NOSIGPIPE`), setting the DNS header's `QR` bit on synthesized `/etc/hosts` answers, honoring `net_offline`
    (`-ENETUNREACH`), and setting `*rcode` before returning `-EMSGSIZE` when `anslen` is smaller than the reply
    (matching AOSP's `resNetworkResult`). When `dns_query` returns `< 0` (macOS sets `h_errno=NO_DATA` for NXDOMAIN,
    NODATA, and SERVFAIL alike), the worker queries the wire reply via `res_nsend` first: any non-NXDOMAIN reply (such
    as NOERROR/NODATA for an existing TXT-only name, or a live answer) passes straight through, and no reply (including
    SERVFAIL, where macOS's `res_nsend` returns `-1`) returns `-EIO` without consulting `getaddrinfo`, so a temporary
    resolver failure never turns into a cacheable empty NOERROR or NXDOMAIN reply. Only when `res_nsend` returns
    NXDOMAIN does it check `getaddrinfo` for `/etc/hosts` or split-DNS names: if `getaddrinfo` finds an address of the
    asked family (`A`, `AAAA`, or `ANY`), the worker returns `-EIO` rather than an empty NOERROR reply; if the name
    exists without that record type it synthesizes NOERROR/NODATA (`rcode=0`, zero answers); otherwise it keeps
    `res_nsend`'s NXDOMAIN (`rcode=3`). Checked offline by `dnsfallback.c` in `native-loader-check.sh` (faking
    `dns_query`, `res_nsend`, and `getaddrinfo` across NXDOMAIN, NODATA, SERVFAIL, no-reply with cached IPv4 across
    `A`/`TXT`/`SRV`/`HTTPS`/`AAAA`, failed `/etc/hosts` address lookups, and `-EMSGSIZE` `*rcode`) and live by
    `hostfixture.c` `multinetworkDns` /
    `NativeLoaderTest.multinetworkDnsQueriesResolveThroughLibandroid` (Mac; skipped under apksim on Linux where
    `libandroid` multinetwork DNS is not shimmed yet). Not done: per-network routing (`net_handle_t` and `flags` are
    ignored), preserving EDNS options/header flags in `android_res_nsend` (rebuilt from name, class and type), and
    Linux `libandroid` multinetwork DNS.
- `alooper.c` (Mac and Linux): the NDK's `ALooper_*` (prepare, forThread, acquire, release, addFd, removeFd,
  pollOnce, pollAll, wake), which native SDKs run their event loops on (issue 477: Mapbox's common library ended the
  app at `ALooper_prepare`). Watched fds are polled with poll(2), level-triggered as epoll is, with Android's
  `Looper::pollOnce` results: idents for fds without a callback (`ALOOPER_PREPARE_ALLOW_NON_CALLBACKS`), callbacks
  unregistered when they return 0, `ALOOPER_POLL_WAKE` for `ALooper_wake`, and an fd added from another thread
  watched at once. A thread with a Java Looper (the main thread, a HandlerThread) gets one backed by it, found by
  `forThread` without `prepare`, as on a device: an `apksim-alooper` thread polls its fds and posts an asynchronous
  message to that Looper (`NativeLoopers`) that runs the ready callbacks there, then waits for it before polling
  again (a message a test reset dropped is posted again after a second; a looper that quit stops its watcher). An fd
  closed without `removeFd` is forgotten, as epoll forgets it. `ALooper_pollOnce` on a Java-backed looper's own
  thread also works, beside the watcher (unusual on a device). The main thread's message also wakes Host's loop
  (host.md), so it runs at once while the screen animates. Not done: `ALooper_addFd` of an epoll fd, `AInputQueue`.
  `NativeLoaderTest`'s looper tests check a native thread (timerfd, idents, wake), the main thread and a HandlerThread;
  `scripts/native-pace-check.py` how soon a callback runs in a running instance (a test run has no frame loop).
  - `AChoreographer` (getInstance; postFrameCallback, 64 and the delayed ones; postVsyncCallback with one frame timeline;
    refresh rate callbacks): one per thread with a looper. The main thread's callbacks run at Host's vsync, after its frame (`NativeVsync`); another
    thread's at the next line of the same grid, which its own `ALooper_pollOnce` or, for a Java looper, the watcher waits for; in a test run the main
    thread's too, as no frame loop runs there. A thread Java has not seen is attached once, until it ends, to ask for that line and for the rate,
    or to post to the main thread's (attached and detached for each post before: 28-134 us, now 1-2). When frames follow a display (the window's, a viewer's) the line is that
    display's vsync, and one before the 120 Hz budget is skipped, as `Host.vsyncFrameAt` does (`next_vsync`, `NativeVsync.step`): it stepped by 1/120 s whatever the display, and a native
    thread got 120 callbacks a second on a 60 Hz display, half of them off its vsyncs, and 240 on a 240 Hz one (`choreographer-check.sh`). Frame times are CLOCK_MONOTONIC. A Flutter engine that does not find these uses Java's
    Choreographer, whose frame times are on the app's clock: each vsync looked 38 hours late to it (`flutter-check.py`'s `vsync_clock`), now 0-2 ms.
    A refresh rate callback is called once, as the display has one mode. Checked by three `NativeLoaderTest`s (`choreographer` in `loaderfixture.c`: a native
    thread, the main thread, a HandlerThread), `native-pace-check.py` and `flutter-check.py`; not compared with a device. Not done: `ASurfaceControl` and
    choosing among timelines. Java's own `Choreographer` on a HandlerThread runs unpaced in a test run without `--realtime-clock`.
- `nativeactivity.c` (Mac and Linux): `android.app.NativeActivity`'s framework natives via `ShadowSimNativeActivity`
  and `NativeActivityBridge`. `loadNativeCode` loads the path `findLibrary` returns through `ElfLoader.loadFile`
  (the app's own space, its module handle now returned by the loader) and calls `elf_find_in_group` for the
  metadata-selected entry point (default `ANativeActivity_onCreate`) in that module and its DT_NEEDED group. The
  framework's `classLoader`/`ldLibraryPath` arguments are not used: the library is loaded in the app's own
  class-loader space, so a library or NativeActivity subclass from another loader is not covered.
  `ElfLoader.loadFile` runs `JNI_OnLoad` here inside `super.onCreate`, where a device's framework `loadNativeCode`
  only opens the library and looks up the entry point. The native side fills an `ANativeActivity` (AOSP layout:
  callback table, VM/env, global ref to the activity, owned
  internal/external/OBB paths, SDK, `AAssetManager_fromJava`) and calls the entry point with the saved state.
  Lifecycle natives call the app's callback
  pointers; `onSaveInstanceState` copies the returned buffer into a `byte[]` and frees it; content rect passes an
  `ARect`; `unloadNativeCode` calls `onDestroy`, deletes the refs and frees the state (libraries are never dlclosed);
  `getDlError` returns and clears the thread-local error, and Java-side loader errors are kept in the shadow field.
  For a window taken with `Window.takeSurface`, `ShadowSimViewRootImpl` supplies a Surface during relayout
  (rendering.md, `TakenSurface`). ViewRootImpl calls the framework's `SurfaceHolder.Callback2` on the main thread.
  `onSurfaceCreatedNative` takes a reference through nativegl.c's `ANativeWindow_fromSurface` and holds it through
  `onNativeWindowDestroyed`. A change for the same surface delivers `onNativeWindowResized`, including the first
  change after creation. A replacement ends the old window before announcing the new one. Redraw uses the current
  window. An app thread may hold its own reference across a stop, but even fixed-size buffers cannot be locked
  after the queue closes. ViewRootImpl reuses its Java Surface for the next queue, so a taken window keeps only
  its original SurfaceTexture. `ANativeWindow_toSurface` gives each caller a separately releasable wrapper of
  that texture (null once closed). The wrapper's shadow holds the texture until release or collection. With
  only the weak handle table, a collection after the last native release let `fromSurface` mistake it for a
  Surface with no target and lock a 1x1 buffer. The texture remembers it belonged to a window after detach,
  without keeping the view. `fromSurface` finds the same window while held and a disconnected queue after
  Home, even if only the wrapper survived. Other kinds of Surface still use the Java object's identity.
  The five `ANativeActivity_*` helpers share nativegl.c's attachment for native threads. They take a reference to
  the live activity under a mutex, release the mutex before calling Java, and post finish, window format, window
  flags (add and remove as a mask) or show/hide IME to the main looper. Queued work checks NativeActivity's
  own mDestroyed field, even when the app's subclass declares a field of the same name.
  `AInputQueue` callbacks remain no-ops (`KnownGaps.note`), and Vulkan remains missing (`AConfiguration_*` works via `aconfig.c`).
  Fixture `testapks/nativeactivity-fixture` and `scripts/nativeactivity-check.py` check load, create, window callback
  order and thread, posted pixels across Home and rotation, Surface round trips, late posts and swaps, all five helpers,
  the main lifecycle, focus, content-rect, configuration, low-memory, saved state across a recreate, and the
  `getDlError` message (issue 1144). `apksim compat` reports enabled NativeActivity activities and aliases
  targeting one as a partial `native-activity` finding (a launcher one is worded as such), with the limits above.
- JNA and libffi (PR 830; an app using JNA with Rust UniFFI and SQLCipher reaches its welcome screen): JNA picks its
  library from `System.getProperty`, so the translator sends app code's calls of it from `com.sun.jna.*` classes to
  `AppProperties` (`os.name` Linux, `os.arch` aarch64 or x86_64 for the APK's ABI, `java.vm.name` Dalvik, and others
  as a device reports them), and `Platform.isAndroid()` loads the APK's `libjnidispatch.so`; other app code
  (Objenesis, Mockito) keeps the host's values, but for `java.runtime.name`: that is `Android Runtime` for all app code
  other than Byte Buddy, Mockito and Objenesis (`getHostProperty`). libGDX tells Android by it, and looked for the
  desktop's `libgdxarm64.dylib` instead of the APK's `libgdx.so`; R8 renames its classes, so its package cannot be
  listed. `os.name` stays the Mac's for them. `ElfLoader`'s demangling finds an overload's `__` separator from the
  right and skips `__0`/`__1`/`__2` (a method name starting with an escaped character:
  `Java_com_sun_jna_Native__1getPointer` is `Native._getPointer`). On the Mac, `bionic.c`'s `mmap` answers a refused
  RWX anonymous mapping with EACCES (macOS gives EINVAL/ENOMEM; libffi falls back to dual-mapped closures only on
  EACCES), and gives libffi's dual mapping (an RX then an RW `MAP_SHARED` mapping of one unlinked temporary file,
  which macOS refuses RX) an anonymous RW region with an RX alias made by `mach_vm_remap`, handed out as the RW half
  when that mapping is asked for (at most 64 RX halves waiting for theirs). `elfloader.c` redirects NDK compiler-rt's
  `__aarch64_sync_cache_range` and `__clear_cache` to `sys_icache_invalidate`: they read `CTR_EL0`, which macOS traps
  at EL0 (SIGILL after libffi writes a trampoline). Those are found by name, and a stripped library's copy has none (nor has code of
  its own that flushes, as V8's, Dart's or libffi's): so on the Mac every `mrs xN, ctr_el0` in a library's code is replaced as it loads
  (`raw_patch_cache_type`, one instruction for one, found by the scan that looks for `svc`) by a move of 0x0004000400040004 to xN:
  lines of 64 bytes, which every arm64 processor's are at least (a smaller step than Apple's 128 only flushes a line
  twice), and neither IDC nor DIC, so both caches are always flushed. `codefixture.c` / `NativeLoaderTest.theCacheLineSizesCanBeRead` and
  `codeWrittenAgainRunsAsLastWritten` (a function written over 2,000 times and run each time); both end the
  process without it. Not done: the instruction in code a library writes at run time.
- `crashnotes.c` (Mac and Linux): what a native crash's summary says besides the signal: a library's unimplemented
  imports, the last of them called, on macOS W^X / `mprotect` code-page events (`elf-wx`, issue 1289), and on macOS the line for a library's own system call (host.md "Fatal signals").
- Active code-page `mprotect` guard on macOS (`bionic.c` `s_mprotect`, `resumes_in`; issue 1289): on Apple
  Silicon's 16 KB pages, a library that rounds a target address to `sysconf(_SC_PAGESIZE)` and calls
  `mprotect(..., PROT_READ | PROT_WRITE)` (without `PROT_EXEC`) can sweep in the calling thread's own executing code
  page, causing an immediate `SIGBUS` on return from `mprotect`. `s_mprotect` checks the one address the
  call returns to: its direct caller, or the library code that made a `syscall()` or raw `svc` (`elf_caller`). Callers
  further up the stack are not checked: a helper may unlock its caller's page, write to it and lock it again. If that
  address falls in the page-aligned range and `PROT_EXEC` is being cleared, it refuses with `EACCES` (keeping the page
  executable), logs a one-time diagnostic naming the library and range, and records it in `elf-wx` (`crash_note_wx_self`).
  Legitimate W↔X toggling on non-active pages (`codefixture.c` `rewritten_code`, Dart JIT, V8) still succeeds; if
  `mprotect` removes `PROT_EXEC` from another executable `PT_LOAD` range (`elf_is_code_range`) of a loaded module,
  `crash_note_wx_strip` tracks it (and `crash_note_wx_restore` clears it when `PROT_EXEC` is restored), and RWX
  refusals (`warn_rwx_refused_once`) name the calling library and record `crash_note_wx_rwx` so `--crash-summary` links
  both to any subsequent crash. `codefixture.c` `mprotect_self_code` / `NativeLoaderTest.mprotectDoesNotStripExecuteFromActiveCodePages`
  and `CrashCheck` (`scripts/check-crash.sh`).
- `jnigraphics.c` (Mac and Linux): libjnigraphics' `AndroidBitmap_*` for ELF code, through `NativeBitmaps` (see "Video").
- `aconfig.c` (Mac and Linux): all 50 libandroid `<android/configuration.h>` (`AConfiguration_*`) symbols exported by
  NDK `libandroid.so` (`new`, `delete`, `copy`, `fromAssetManager`, `diff`, `match`, `isBetterThan`, and all
  getter/setter pairs including `getScreenRound` and API 34 `get`/`setGrammaticalGender`; `AConfiguration_setScreenRound`
  is declared in the NDK header without an export in `libandroid.map.txt` and is absent from `libandroid.so` and the
  census). `AConfiguration_fromAssetManager` reads the Java `AssetManager`'s active `ResTable_config` under the
  `AssetManager`'s lock (including BCP-47 `localeScript`, `localeVariant`, `localeNumberingSystem`, and
  `localeScriptWasComputed`, plus per-`AssetManager` grammatical gender stored on `CppAssetManager2` by apksim's
  `ShadowArscAssetManager14`) via `assets.c` / `dev.apksim.NativeAssets` (including from native pthreads via daemon
  attach), and resets to zeroed `ACONFIGURATION_*_ANY` defaults when `am` is NULL or detached. `AConfiguration_isBetterThan`
  follows AOSP's `configuration.cpp` direction (`base->isBetterThan(*test, requested)`, answering whether `base` is better
  than `test`). Locale matching and ranking in `match` / `isBetterThan` are an approximation that compares language,
  explicit script, country, variant, and numbering system directly without AOSP's CLDR likely-script or region-distance
  tables. On ART, `ArmConfiguration` handles the same exports in guest memory for both interpreted ARM64 and
  Apple silicon processor execution. `ArmAssets` assigns each manager its own handle. `ArtConfiguration.snapshot`
  packs its resource scope into the same 28 words as the default engine, including on a native worker thread.
  The optional Linux ELF loader uses `aconfig.c` and a loader-local AssetManager peer for this query. Test with
  `scripts/build-art-elf.sh` and `python3 scripts/art-jni-check.py --compose` on Linux with the debug APK built. This is a manual check outside CI.
  `aconfigfixture.c` / `NativeConfigurationTest` cover the exports, overrides, locale and color precedence.
- `atrace.c` (Mac and Linux): libandroid's `<android/trace.h>` (`ATrace_isEnabled`, `ATrace_beginSection`, `ATrace_endSection`, `ATrace_beginAsyncSection`, `ATrace_endAsyncSection`, `ATrace_setCounter`), through `NativeTrace` into `PerfettoTracer`; `ATrace_isEnabled` is a single atomic load when tracing is off.
- `sharedmem.c` (Mac and Linux), "Shared memory" (issue 1173): the NDK's `ASharedMemory_create`, `getSize`, `setProt` and
  `dupFromJava`, all four missing imports before. A region is an unlinked file in the scratch folder (`Storage.scratch`, which
  `ElfLoader.nativeSetScratch` hands over: a beamed instance may write nowhere else, and has no `APKSIM_SCRATCH`), as Robolectric's
  `android.os.SharedMemory` is a file. The file's permission bits hold the rest: 063x says that it is a region, and the last
  three are what its maps may still do (r, w, x). So there is no table to keep right: a duplicate, a Parcel's copy, a number
  used again and a region that Java made (`ShadowSimSharedMemory`, which marks and reads the same bits through the descriptor)
  all give the same answer, and nothing has to be handed over when the native library loads. The rules are ashmem's driver's:
  `setProt` only takes away (EINVAL for giving back), a map that asks for more than is left is EPERM and one longer than the
  region EINVAL, maps made before keep what they had, and `mprotect` cannot give a later map what the region lost (EACCES;
  on Linux only for writing to a shared map: the kernel allows it for a private one, and PROT_EXEC for any, where a device does not). A region mapped by Java's `Os.mmap` (`OsMemory`) is refused as above when the map asks
  for more than is left, but native `mprotect` can still make a read-only map of it writable, also after the region lost PROT_WRITE.
  - `mmap` asks `sharedmem_limit` for every map of a descriptor (one `fstat`; none for anonymous memory). On Linux `mmap`
    was the host's own and is a shim now. What a later `mprotect` may do: on the Mac the map's maximum protection
    (`mach_vm_protect`), on Linux a map of a region that lost PROT_WRITE is made from a descriptor open for reading only.
  - `fcntl(F_GET_SEALS)` (1034; `sharedmem_seals`, `s_fcntl` on both hosts, `linux_syscall` on the Mac and `s_syscall` on
    Linux, and Java's `OsFiles.fcntl` through `ShadowSimSharedMemory.seals`) answers `F_SEAL_SHRINK | F_SEAL_GROW` (0x06)
    for a region and adds `F_SEAL_FUTURE_WRITE` (0x16) once PROT_WRITE is gone, as Android's memfd-backed regions do
    (Chromium's `PlatformSharedMemoryRegion` checks the seals of every handle it creates or receives). On Linux `fcntl` was
    `host-same` and is a shim now so regular-file regions answer before glibc's `fcntl` reaches the kernel (which still
    answers for real memfds and fails with EINVAL/EBADF for other files); on the Mac another open descriptor fails with
    EINVAL and a closed one with EBADF. Not done: `F_ADD_SEALS` on a region (callers use `ASharedMemory_setProt` or
    `SharedMemory.setProtect`), and a raw `fcntl` system call (`svc`) on Linux.
  - The Mac's `mprotect` and `access` got shims for their errno alone: code built against bionic may ask `__errno` for its
    address before a call and read there after it (as "socketErrno" checks), which a host's own function does not write to.
    The same goes for `mkdir`, `rmdir`, `unlink`, `rename`, `link`, `symlink` and `readlink`. Their plain names now
    report errors as their `*at` counterparts do. `patherrno.c` keeps one pointer across all seven and checks
    ENOTEMPTY (66 on the Mac, 39 on Android). Other `host-same` libc/POSIX calls are covered on macOS arm64 by the
    `bionic.c` errno-sync trampoline.
  - Errors: size 0 is -22 (not -1 with an errno), `getSize` of anything else is 0, `dupFromJava` of NULL, another class or a closed
    one is -1. `setProt` of a descriptor that is no region is -1 with ENOTTY, where a device ends the process.
  - Not done: a PROT_EXEC map of a region on the Mac is separate memory (macOS refuses to run a shared file's pages; the
    dual mapping above), `/dev/ashmem` and its ioctls, `memfd_create` on the Mac (ENOSYS: with one, libffi and other JITs would take another way
    through `mmap`, which needs a check of its own), a raw `mmap` system call on Linux (the kernel answers it, and knows no regions).
  - Tests: `sharedfixture.c` / `NativeLoaderTest.sharedMemoryIsAndroids`, `sharedMemoryGoesBetweenJavaAndNativeCode`, both also in beam's sandbox
    (`native-loader-check.sh`). The rules are from
    AOSP's sources (android16-release's sharedmem.cpp, the kernel's ashmem.c), not compared with a device.
- `bionic_common.c` (Mac and Linux), the end of a thread: `pthread_cleanup_push` and `pthread_cleanup_pop` compile to calls of
  `__pthread_cleanup_push` and `__pthread_cleanup_pop` on Android, which neither host has, so a library that uses them had
  missing imports. The handlers are kept by thread, and `pthread_exit`, a shim for that, runs those still pushed, the last first,
  before the host's ends the thread and its keys' destructors run. Android cannot cancel a thread, so nothing else runs them.
  On Linux it then goes back to where the thread began (`leave_thread`), as glibc's would unwind the stack and run C++ destructors, which Android's does not, once libgcc knows the app's frames ("The rest of the unwinder"). `thrd_exit` and `thrd_create` are shims there for the same;
  the Mac has no `<threads.h>`, and they stay missing. A thread that Java or glibc (a timer's) made still ends by glibc's, which can crash in C++ code once the frames are known.
  Not done: `__cxa_thread_atexit_impl` is a stub on both hosts, so the destructors of an app's C++ `thread_local` objects never run, however the thread ends.
  `pthread_gettid_np` was missing too: another thread's `gettid`, from its clock on Linux and by `apksim_thread_id_of`
  (`devicepaths.c`) on the Mac, where the main thread's is the process's; -1 for none.
  `threadendfixture.c` / `NativeLoaderTest.aThreadRunsWhatItPushedAsItEnds`, `anotherThreadsNumberIsItsGettid`.
- `bionic_signals.c` (Mac and Linux), "Signals" (issue 1174): masks, pending signals, `sigqueue`, `pthread_sigqueue`, `sigtimedwait`,
  `sigwaitinfo`, `sigwait`, `sigpending` and `signalfd` (and their 64 forms). Before, a mask that was set read back as empty, a
  blocked signal ended the process and the rest were missing imports. All of it is kept beside the host's signals, which are HotSpot's: no
  handler is installed, no mask of the host's changes and none of its signals is waited for (`native-stubs-check.py` compares the
  host's mask before and after). So a thread that blocks everything still stops at safepoints and reports a crash.
  - *Masks* are each thread's own. A thread starts with its maker's (`pthread_create`, a shim on x86_64 Linux too now) or, made by
    Java or first seen here, with what ART blocks: SIGPIPE, SIGQUIT and SIGUSR1. SIGKILL, SIGSTOP and bionic's 32 to 41 are never in one.
  - *To a thread* (`raise`, `pthread_kill`, `tgkill`, `pthread_sigqueue`): blocked or waited for there, the signal is pending on
    it; else what it was before (above). On the Mac `tgkill` finds a thread only once it has used one of these calls or was made by
    `pthread_create`. A signal that ART's mask blocks, for a thread not known here, is lost.
  - *To the process* (`kill`, `sigqueue` with its own pid): a thread that waits for it gets it. Else SIGQUIT and those that end
    the process (SIGABRT, SIGSEGV, SIGTERM...) go to the host as before, also when the sender blocks them: another thread takes them on a device.
    Any other that the sender blocks is pending until it takes or unblocks it; on a device one of ART's
    threads, which block none, would take it at once. SIGUSR1 does nothing (ART collects garbage).
  - A standard signal is pending once, real-time ones queue with their values (8192 in all, then EAGAIN), the lowest number first.
    Unblocked, one is dropped if it has a handler, as no handler ever runs, and else meets its default action.
  - `signalfd` is a pipe that a blocked signal of its set is written into, so `read`, `poll`, `epoll` and `ALooper_addFd` need nothing
    new. What is unread there still counts as pending (the size of the pipe's content, which its writing end can tell). Each record is known by the queue it came from (a thread's or
    the process's), so a standard signal is pending once in each. A thread that waits comes before a descriptor. Closed descriptors are
    found, and the records that were read counted, whenever a signal is written or one of these calls asks. Different from Linux: any
    thread reads any thread's signals from it; of two descriptors for one signal only the newest gets it; `sigtimedwait` cannot take back what is in it, and
    closing it loses that; it holds 512 signals, and those after them go in as the app makes room, by whatever way it reads:
    a thread writes them (`refill`; a burst once left its rest pending until another signal came). It starts when a signal finds no room, and ends once
    there is room and all are in, or the descriptor is closed.
    So a read that does not wait can find it empty for a moment (EAGAIN) with the rest still to come, which makes it readable again.
    A forked child starts with nothing pending, as on Linux, and a descriptor from before the fork reads each one's own signals: the child
    puts a new, empty pipe in its place, by all its numbers (`own_pipe`; once they shared it, and a signal of the child's reached the parent). An `O_PATH` handle of the descriptor is none of them, and stays as it was. An
    `epoll` from before the fork still watches the parent's, as Linux's does (on a Mac it is a kqueue, which a child does not get). Different from Linux: a new set given to the descriptor is only for the process that gives it;
    in such an `epoll` the child's `EPOLL_CTL_MOD` and `DEL` of the descriptor answer ENOENT, where Linux's change the parent's entry; and
    a child goes on sharing the parent's pipe if it has no descriptors left for one, or cannot replace every number (one above a limit lowered since: `dup2` refuses it), as half of them would read another pipe than the rest. A `read` of less than 128 bytes takes part of a record where Linux says EINVAL.
  - *Alternate stacks* (`SA_ONSTACK`): HotSpot unblocks `SIGPIPE` and `SIGXFSZ` and catches them in user space without
    `SA_ONSTACK`, solely to ignore them and return. A Go `c-shared` or `gomobile` library gives each thread a 32 KB
    `sigaltstack`, unblocks signals with a raw `rt_sigprocmask` system call, and calls bionic's `sigaction` (through
    `runtime/cgo`'s `x_cgo_sigaction`) with `SA_ONSTACK`; Rust and C libraries ignore `SIGPIPE` with `SIG_IGN`. Without
    `SA_ONSTACK` on HotSpot's handler, a broken-pipe or reset-socket `write` on a 2-4 KB goroutine stack pushed ~3 KB of
    `rt_sigframe` and `javaSignalHandler` frames below the goroutine's stack base into the adjacent goroutine stack in
    Go's `stackpool` (SIGSEGV or `fatal error: traceback did not unwind completely`). When `sigaction`/`sigaction64` sets
    `SA_ONSTACK` or `SIG_IGN`, or `signal`/`bsd_signal` sets `SIG_IGN`, for `SIGPIPE` or `SIGXFSZ`, `use_alt_stack` adds
    `SA_ONSTACK` to any handler the host already has installed for that signal (a no-op on threads with `SS_DISABLE`; on
    the Mac it runs on `jt_alt_install`'s 256 KB stack, and raw `rt_sigaction` goes through `sigaction` too). Other
    signals (such as `SIGSEGV`, `SIGBUS`, `SIGFPE` and `SIGILL`) are left alone so HotSpot's own fault handlers are not
    moved onto a library's small alternate stack.
  - System calls: the Mac's `syscall()` and raw `svc` go here too (74, 137, 138, 240 besides those of before). On Linux
    `syscall()` is a shim for these alone, which keeps a library's `rt_sigprocmask` from the JVM's thread; a raw `svc` (Go's) is still the kernel's
    there, and does change the host's mask. A `how` there is none of, by which libunwind asks whether memory can be read, is answered as before.
  - Not done: handlers do not run; `sigaction` zeroes `oldact`, so a library that only queries `sigaction(s, NULL, &old)`
    before adding `SA_ONSTACK` (as Go's `initsig` does in `c-shared` mode for signals it leaves to the host, such as
    `SIGXFSZ`) leaves `SIGXFSZ`'s host handler without `SA_ONSTACK`; a signal from outside (the kernel's SIGCHLD, a timer's, another process's) is never seen; the masks of `ppoll`,
    `pselect` and `epoll_pwait` (on Linux the kernel's, for the length of the call); EINTR; `sigsuspend` (it returns after a handler, so it is refused, on Linux too now) and
    the old BSD calls (`sigblock`, `sigpause`...); `killpg`.
  - Tests: `signalfixture.c` / `NativeLoaderTest.signalMasksAreKeptByThread`, `aBlockedSignalWaitsUntilItIsTaken`, `signalfdReadsBlockedSignals`, `aForkedChildHasNoSignalsOfItsParents` (Linux only; on a Mac `signalfork.c`, from `native-loader-check.sh`),
    `aSignalToTheProcessWaitsForItsSender`, `javaRunsOnAThreadThatBlocksEverySignal`; `native-stubs-check.py` (`signal_altstack`) and
    `rawfixture.c` `pipeStack` / `NativeLoaderTest.sigpipeUsesTheAlternateSignalStack`. Written from the kernel's and ART's sources, not compared with a device.

## Libraries that make their own system calls

Go's runtime (WireGuard's `libwg-go.so`, gomobile's `libgojni.so`) does without the C library: it makes Linux system calls
with `svc #0` and keeps its current goroutine at `[TPIDR_EL0 + 16]` (bionic's TLS_SLOT_APP). Neither is an import, so the
shim never saw them. `native/rawsyscalls.c` rewrites both as a library loads that has an `svc #0` in its code (arm64
only), Go's or not (a crash reporter with system calls of its own, say); other libraries load as before.

What was traced (wireguard and syncup of the corpus, at 94dcb265). WireGuard did not hang, it crashed, one cause behind another:
- SIGBUS at its first store to the thread block, the read-only page every `mrs xN, tpidr_el0` got; then SIGSYS at the
  first of 40 `svc #0`. `setresuid` and `setresgid`, the imports it lacks, were not reached.
- Go asks `/proc/self/auxv` for the page size and, without one, tries `mincore` on unaligned addresses until one is
  accepted. macOS accepts any, so it took 4 KB and its `mmap`s were refused ("cannot map pages in arena address space").
- gomobile `dup3`s a pipe over 1 and 2 and logs what it reads there. The log here *is* 2: the pipe filled itself and the
  main thread waited in `write` for ever (syncup, on both hosts).
- Go recovers from a nil dereference through its SIGSEGV handler (`fmt` prints `<nil>` that way); HotSpot's took the fault
  and ended the process (syncup).

How it works:
- Each site becomes a branch to a thunk of its own (20 instructions). Small images keep these after the image.
  From 128 MiB the first half uses space before the image and the second half uses space after it. Both
  branches must still fit. Counting and patching use the same split inside a section. Nothing is written once
  executable. `scripts/native-far-check.sh` calls sites more than 128 MiB apart and checks early signal registration and reset.
  `elf_module_for` includes the front bank so a raw call through it can recover its owner. `mrs` gives this thread's block, made at its first use (`raw_first_use`), with the stack guard in
  its slot; the module's TLSDESC offsets count from it. The block is found through a pthread key on the Mac (its value is at
  the thread pointer; asked at start, not assumed) and through `librawslot.so` on Linux (`native/linux/rawslot.c`: one
  initial-exec pointer; in `libelfloader.so`, with its 9 KB of thread buffers, it kept that library from loading in some
  apps, "cannot allocate memory in static TLS block").
- On the Mac `svc` saves every register, as the kernel does, and runs `linux_syscall` on a 128 KB stack of the thread's (a goroutine's
  has a few hundred bytes left). `linux_syscall` maps arm64 Linux's numbers to the shim's functions (`calls[]`), so a raw `openat`
  and an imported one are the same code; results are negative error numbers and errno is not touched. An unknown number
  is said once and gets ENOSYS. bionic's `syscall()` goes the same way now, which had five numbers before.
- On Linux the kernel answers, but for `dup3` over 1 or 2 in this process (a child Go clones does get it) and, while the Linux main-thread TID swap is active (storage-and-device.md `/proc` `task`), TID-bearing syscalls (`gettid`, `set_tid_address`, `tkill`, `tgkill`, `rt_tgsigqueueinfo`, `timer_create` with `SIGEV_THREAD_ID`, `fcntl` `F_SETOWN_EX`/`F_GETOWN_EX` with `F_OWNER_TID`, `perf_event_open`, `sched_*`, `setpriority`/`getpriority`, `ioprio_*`, `ptrace`, `wait4`, `waitid`, and `clock_gettime`/`clock_getres`/`clock_nanosleep`/`timer_create` on a thread's CPU clock), `/proc` `openat`/`readlinkat`, and PI `futex` operations (`bionic_linux_futex`), dispatched via `raw_linux_svc` / `raw_linux_dispatch` without touching `errno` or other registers. `raw_linux_svc` saves its register frame on the stack (`Block`'s stack for the outer call, below the current `sp` when `Block.in_call` is already set) so a signal handler interrupting a raw call may invoke raw syscalls safely.
  A handler on the alternate signal stack stays there as well, even when it interrupted no raw call (issue 1625): the kernel looks at `sp` alone, so once that was on `Block`'s stack the next `SA_ONSTACK` signal
  started its handler at the top of the alternate stack, over the frames of the first. `raw_linux_svc` asks `sigaltstack` before each outer call it answers (one more system call for these; the others still go straight to the kernel).
  `/proc`'s `openat` and `readlinkat` take some 20 KB of stack here, more than many an alternate stack has (a handler that read `/proc/self/task` with 16 KB ended the process when its signal came during a raw call), so a handler's run on
  the lower 48 KB of the block's stack with every signal blocked (`proc_call`); one without `SA_ONSTACK` that interrupted a raw call is on that stack already and goes on below its own frames. `threadidfixture.c` `signalStack` / `aHandlersRawCallKeepsTheSignalStack`.
- `dup2`/`dup3` over 1 or 2 are answered and not done, whoever asks (`bionic_keeps_output`, both hosts).
- `setresuid`/`setresgid` (and raw) take -1 or the app's own id for each, and give EPERM for another, as the kernel does
  for a process without privileges; the host's ids are never changed. `getresuid`/`getresgid`, `setfsuid`/`setfsgid`, `dup3` and a `mincore` that
  refuses unaligned addresses are the shim's too; `/proc/self/auxv` has the page size, 16384.
- A SIGSEGV or SIGBUS handler such a library sets (Mac) goes in front of HotSpot's: it is called only for a fault whose pc is in that library,
  on the stack it gave `sigaltstack`, with Linux's siginfo and context, whose registers are put back. Every other fault
  goes to HotSpot, and nothing is installed until a library asks. On Linux a raw `rt_sigaction` reaches the kernel: its
  handler is the process's, in front of HotSpot's, and passes on what is not its own (Go's `c-shared` and `gomobile`
  builds link `runtime/cgo` instead and call bionic's `sigaction`, above).
- `exit_group` (Go's `os.Exit(N)`) on the Mac prints `[apksim] exit N: native code ended the process ...` and ends at
  once, without the JVM's shutdown.

Checked by `rawfixture.c` / `NativeLoaderTest` (`setresuid...`, `aSystemCall...`, `everyThread...`, `raw...`, `loggingGoesOn...`,
`aFault...`): the first eight failed on 94dcb265's library, all nine pass on the Mac; in the arm64 and amd64 images all but the fault one, skipped there. Not compared with a device or an emulator yet.
WireGuard draws its first frame and names its Go backend's version in Settings, on the Mac and in the arm64 image; syncup runs its
daemon on the Mac. In the image its screen shows an error: a raw `openat("/storage/emulated/0/...")` reaches the kernel without
`devicepaths.c`, which only the C library's calls go through. Reading a 25 MB library's code for sites takes under 2 ms once in
memory, and loading read all of it before too (for `mrs`).

Not done: a WireGuard tunnel on macOS (`VpnService` on Linux Docker is supported with `--cap-add=NET_ADMIN --device /dev/net/tun`, see `docs/linux-docker.md` and `docs/internals/network.md`). On the Mac: Go's SIGURG preemption (a goroutine that loops without
calls is not interrupted) and its profiler's timers; child processes (`clone` is ENOSYS) and a raw thread `exit`; futex
operations other than WAIT, WAKE, their BITSET forms (Rust's thread parking, whose deadline is absolute: answered with ENOSYS, each idle
tokio worker kept a core busy; the bits are not looked at, a wake reaches every waiter; `libcfixture.c` `futex`) and the PI locks (next section), so
REQUEUE, CMP_REQUEUE and WAKE_OP; inotify, netlink (Go lists no network interfaces, as on Android 11 and
later); a bad pointer is a crash where the kernel says EFAULT. `svc` with another number than 0, or in code made at run time, still ends with
SIGSYS (host.md "Fatal signals"; `gaps-fixture`). A 4 KB-aligned library of this kind under `--move-shared-data` was not tried. On x86_64 Linux nothing is rewritten (next section).

### Libraries that check their own code
A library that compares its code in memory with a checksum from its build, or with its file, finds a difference (issue 1301) and may take it for tampering. Code that protects
itself does this. On a device the linker writes relocations into data only; here, on arm64, the loader also changes these instructions in memory, never in the file:

| In the library's code | becomes | in |
|---|---|---|
| `svc #0` | a branch to its thunk | a library that has one, both hosts (`raw_patch`) |
| `mrs xN, tpidr_el0` | a branch to its thunk | a library with an `svc #0`, both hosts (`raw_patch`) |
| `mrs xN, tpidr_el0` | an `adrp` of the module's page | every other library, both hosts (`patch_thread_pointer`) |
| `mrs xN, ctr_el0` | a `mov` of the line sizes | every library, Mac (`raw_patch_cache_type`) |
| the first 16 bytes of `__clear_cache` and `__aarch64_sync_cache_range` | a jump to `sys_icache_invalidate` | a library with these symbols, Mac (`patch_clear_cache`) |

`--move-shared-data` (Mac, only when asked for) also changes the instructions that refer to the data it moves. On x86_64 Linux none of this is done.

- *What it looks like*: whatever the library does about tampering. The issue's ends the process with a system call of its own, which on the Mac reads
  `[apksim] exit 127: native code ended the process (the exit_group system call)`; the number is the library's. Another may crash on purpose or refuse to work, and nothing in the log names the check.
- *Why the code is not left as it is*: the Mac has no Linux kernel to answer the call. macOS takes the number of an `svc` from x16, where Linux has it in x8, so the call either is another one of macOS's or ends in
  SIGSYS: a SIGSYS handler would miss the first kind. The thread pointer has no trap to answer at all: the instruction reads the host's own (Linux) or not bionic's (Mac), and the stack guard would come from there.
- *Checked* on a Mac and an API 37 emulator with two small libraries, with and without an `svc #0`, that print their own instructions: each row above changes here and none there (of the last row, `__clear_cache` alone was run).
  The issue's app ends as quoted here and goes on there. arm64 Linux was read from the code, not run.
- *Not done*: showing such a library its original bytes. A read of its own code is an ordinary load, which nothing here sees. For one app's library, compare its file with memory at the sites above before looking for another cause.

### Go on x86_64 Linux
`bionic_is_go_asking` (`linux/bionic_linux.c`), for a library that defines runtime/cgo's `x_cgo_inittls`. Status (React Native, with a gomobile library) crashed at the library's first call, then hung.
- *The slot*: Go takes TLS_SLOT_APP, `%fs:0x10`, if `dlsym` finds `android_get_device_api_level`; glibc has a pointer to the thread there. Told that the function is missing, Go makes a pthread key and looks for its value in the 384 words from `%fs:0`, as it does before Android 10. glibc has its first 32 keys there and the rest elsewhere, so
  four are kept from the start for that (Go is told the same in every library, and each takes one).
- *The log*: gomobile puts its pipe over 1 and 2 with a `syscall` that `bionic_keeps_output` does not see. The log goes to a copy of stderr made when Go first asks, before the pipe. So does what the loader and the shim say themselves (`bionic_log_fd`): functions and libraries with no implementation, and what comes ahead of an abort (assertions, FORTIFY, `android_set_abort_message`), as the process may end before Go reads its pipe. A process with no Go library logs to stderr as before.
- `gofixture.c` / `NativeLoaderTest.goGetsAThreadSlotOfItsOwnOnX86` and `loggingGoesOnWithGosPipeOverStderrOnX86`. Not done: file descriptors 1 and 2 themselves stay
  gomobile's, so what apksim, the JVM or a test run prints on them once its library is loaded comes out through Go's reader as `GoLog` lines on stderr, and the last of it can be lost at the end (arm64 intercepts `dup3` in `raw_linux_svc` / `raw_linux_dispatch`), the JVM's own crash report too; a process that starts itself again in place (`nativeExec`, host.md) keeps the two, whose reader is gone by then, so it prints nothing; and another library than Go's that puts a pipe over 2 by its own `syscall`.

### Futexes that know their owner
`FUTEX_LOCK_PI`, `FUTEX_LOCK_PI2`, `FUTEX_TRYLOCK_PI` and `FUTEX_UNLOCK_PI` (`rawsyscalls.c` on macOS, issue 1166; `linux/bionic_linux.c`'s `bionic_linux_futex` on Linux while the main-thread TID swap is active), for `syscall()` and a library's own `svc`.
libdispatch, under every Swift app, has them for its internal locks: free, a thread puts its `gettid` in the word and takes it out without a call; the first
time two threads met at one, `FUTEX_LOCK_PI` answered ENOSYS and libdispatch ended the process (SIGTRAP in `_dispatch_unfair_lock_lock_slow`). On Linux, when the Android main thread's tid is swapped with `pid`, kernel PI futexes would write the real kernel tid into the word and fail `EPERM` on unlock after a userspace fast-path acquire, so the userspace handler serves every thread of the process while the swap is active (without the swap, Linux asks the kernel).
- The rules are those of the kernel's `kernel/futex/pi.c` (read in v6.12): a waiter sets `FUTEX_WAITERS` in the word, so that the owner's own compare-and-swap fails
  and it calls `FUTEX_UNLOCK_PI`, which puts the longest waiter's tid in the word (with `FUTEX_WAITERS`, always) and wakes only that one. EDEADLK for a lock one has,
  EPERM for leaving one that is another's, ESRCH for an owner that is no thread of the process, EINVAL when somebody wrote over the word while others waited, EAGAIN from a refused try
  (which sets `FUTEX_WAITERS` too). `FUTEX_LOCK_PI`'s deadline is absolute on CLOCK_REALTIME, `FUTEX_LOCK_PI2`'s on CLOCK_MONOTONIC unless `FUTEX_CLOCK_REALTIME` is there.
- The waiters are in 64 hash buckets (under `os_unfair_lock` on macOS, `pthread_mutex_t` on Linux), each waiter asleep on a word of its own stack. On Linux that is for those with `FUTEX_PRIVATE_FLAG`.
- *On Linux without `FUTEX_PRIVATE_FLAG`* (issue 1625) the word may be in memory that other processes have too, whose waiters no queue of this one can hold: one waiting in another process was never woken, and an owner there was
  taken for a thread that had ended (ESRCH). `pi_lock_shared` sleeps in the kernel on the word itself (`FUTEX_WAIT`), so the kernel finds the waiters of every process and of every mapping of the memory (before, `/proc/self/maps` was read
  for that at each call). Who leaves the lock empties the word and wakes one; a waiter sets `FUTEX_WAITERS` before it sleeps or gives up, and has it in the word when it takes the lock after a sleep, so that its unlock is a call and
  wakes the next. The owner is looked for among all processes' threads (`pi_lives_anywhere`; one that has ended and was not waited for yet, state Z, is gone). *An owner that has ended* leaves
  the lock to who waits, and in the kernel (`exit_pi_state_list`) that is done as it exits, so one that comes later stands behind that waiter as behind any owner: ETIMEDOUT at its deadline, EAGAIN for `FUTEX_TRYLOCK_PI`, and no ESRCH should that waiter end too (in the moment before the waiter has run the kernel says EINVAL, which is not copied). Here the lock is taken by the first
  waiter that finds out, so the late one asks who sleeps on the word (`pi_asleep`: a `FUTEX_CMP_REQUEUE` of no wakes and all moves from the word to itself, which answers the sleepers of every process and disturbs none): with somebody there it wakes the first, which takes the lock, and stands behind it (after a second in which nobody took it, it does); with nobody, ESRCH.
  If `FUTEX_WAITERS` was in the word and nobody sleeps, the waiter may be awake just now, between two sleeps, so it looks again each 5 ms for 250 ms (or until its deadline; `FUTEX_TRYLOCK_PI` at once says ESRCH), and an owner that is another by then makes it a waiter. Left: a waiter kept from running for
  more than those 250 ms, or at all while a `FUTEX_TRYLOCK_PI` asks, is not seen, and the late one gets ESRCH where the kernel has a new owner; nothing in the word says that such a waiter is there. It takes no lock of the process, so it works in a forked child, whichever locks other
  threads had at the fork. A child uses it for shared words, where its parent's main thread has the app's number, and the kernel for private ones. What differs from the kernel: the one that waited longest is woken first, but another thread may
  be faster, and the word is 0 in between.
- *`FUTEX_WAIT_REQUEUE_PI` and `FUTEX_CMP_REQUEUE_PI`* (Linux with the swap, issue 1625; ENOSYS on macOS), a condition variable's, reached the kernel, which put its own numbers in the lock's word and kept its waiters where the unlock above did not
  look. `FUTEX_CMP_REQUEUE_PI` is the kernel's `FUTEX_CMP_REQUEUE` that wakes all it would have moved, and each takes the lock as above before its call returns, until the call's deadline: more threads wake than need to, to wait again.
  In the kernel the moved ones stand in line for the lock from the requeue on, so an owner that ends before they have run leaves it to them: `pi_wait_requeue` takes the lock as one that waited already (with `FUTEX_OWNER_DIED`), for private futexes and shared ones, where it gave them ESRCH. Until they have run nobody else sees them: one that comes for that owner's lock in this time gets ESRCH, private or shared (at once, unless `FUTEX_WAITERS` was in the word, which the requeue here does not set and the kernel's does). Not checked: that
  both sides name the same second futex (EINVAL in the kernel).
- An owner that ends with the lock: the kernel hands it on with `FUTEX_OWNER_DIED` as the thread exits. Here the longest waiter looks twice a second whether the owner is still there
  (`proc_pidinfo` on macOS, `tgkill` with signal 0 on Linux), so it gets the lock up to half a second later. A private lock's late caller finds that waiter in the queue and stands behind it. Robust lists stay ignored (`set_robust_list`): with nobody waiting the word keeps the dead thread's tid, and the next one gets ESRCH.
- Not done: priority inheritance itself (the waiters queue in the order they came); on macOS a word in memory shared with another process, and `FUTEX_WAIT_REQUEUE_PI` and `FUTEX_CMP_REQUEUE_PI`; on Linux a lock shared with a program apksim does not run (one the app started: its waiters are the kernel's own), a private one between a process and its `clone(CLONE_VM)` child without `CLONE_THREAD` (the child's waits are the kernel's, the parent's queue does not know them), and a signal's handler that asks for a private one while its own thread is in such a call (it may wait for the queue's lock for good);
  and EDEADLK for a circle of locks: two threads that each wait for the other's stay asleep (or until their deadline), where the kernel follows the owners and refuses the second.
- `futexfixture.c` / `NativeLoaderTest.piFutexesKeepTheirOwnerInTheWord`, `aPiFutexIsHandedToTheThreadThatWaits`, `contendedPiFutexesLetOneThreadIn` (12 threads, 3 locks), `sharedPiFutexesMatchAcrossAliasedMappings` (Linux), and `rawfixture.c` / `rawPiFutexesAgreeWithMainThreadTid`; `threadidfixture.c` / `aPiFutexIsHeldAcrossProcesses` (a child that waits, is waited for and ends with the lock; 4 threads and 3 children in turns), `aRequeuedWaiterHasThePiFutex`, `aPiFutexOutlivesItsOwners` (one that comes when the owner has ended and another waits: its deadline, and the lock from a waiter that ends with it; an owner that ends right after it moved a waiter, private and shared). The last file's checks also pass as a static bionic program on a Linux 6.8 kernel, which answers there itself. Not run: an app with libdispatch.

### Realm
realm-java 10.19.0 (issue 1179) opens a database, writes, reads, watches for changes from another thread and encrypts, on the Mac. Two things stopped it:
- `FindClass("io/realm/internal/core/NativeRealmAny")` in its `JNI_OnLoad` answered NULL up to 0.102.0, and Realm asserts on that. The class was found; HotSpot's `FindClass` then ran its static initializer, which calls
  a native method of the library (`nativeGetFinalizerPtr`), bound only once `JNI_OnLoad` is done: UnsatisfiedLinkError, in an ExceptionInInitializerError nobody printed. ART's `FindClass` initializes nothing, and nor does ours since #1109.
  Since #1192 the library's `Java_*` functions are bound before its `JNI_OnLoad` too, so a class that is initialized there (by GetStaticMethodID, say) can call them.
  The types of a class's native methods come from `getDeclaredMethods()`, which throws when any method of it names a class the app lacks: then from the DEX file (`ElfLoader.nativeMethods`, `MissingFixture`).
- `posix_fallocate` had no implementation on the Mac. It, `posix_fallocate64`, `fallocate` and `fallocate64` (`bionic_sys.c` `set_aside`, and system call 47) set room aside past the end of what the file has with macOS's
  F_PREALLOCATE, then lengthen the file (not with `FALLOC_FL_KEEP_SIZE`) by a 0 at its new end, and answer as Linux's `vfs_fallocate` does (EBADF, EINVAL, ESPIPE, ENODEV, EFBIG, ENOSPC). `ftruncate` for that cut off what another thread wrote past the end meanwhile. Not done: filling holes inside a file, and the modes that
  punch or move (EOPNOTSUPP). In the Linux image they are glibc's. `libcfixture.c` `room` / `NativeLoaderTest.roomIsSetAsideForAFile`.

## C++ exceptions through a library without an unwinder
Bionic's libc exports `_Unwind_Resume`, and a library linked without the NDK's unwinder imports it (React Native's `libreanimated.so`): what it runs once it has cleaned up after an exception that passes through it. It was a missing import, whose stub returns into code that is not there.
The host's libgcc cannot go on with it: `libc++_shared.so`'s `__gxx_personality_v0` reads its own unwinder's frames, and that unwinder is hidden. On x86_64 Linux `bionic_unwind_resume` catches the exception with the functions of the C++ library that this one links and jumps to its `__cxa_rethrow_primary_exception` from the same frame, so the
search goes on from there. One reference to the last exception of each thread is kept until the next one, as the rethrow does not return, so its destructor runs then, or never if the thread ends first. An exception that is not C++'s, or no `libc++_shared.so`: a line that names the library and says which, and abort.
`unwindfixture.cpp` / `NativeLoaderTest.exceptionsPassThroughALibraryWithoutAnUnwinder`: 100 exceptions, rethrown ones among them, 300 cleanups. Not done: arm64, on both hosts (the import is missing there as before).

### The rest of the unwinder
Bionic's libc has all of `_Unwind_*`, and a Rust or C++ library linked without its own calls it to throw, to clean up or to walk its stack. They were missing imports. On x86_64 Linux they are libgcc's, whose structs and registers' numbers are the
same. It finds a function's frame description only in libraries that glibc loaded, so each of the app's gives its `.eh_frame` to `__register_frame_info` before the first walk after it was loaded (`know_modules`; nothing at load, and nothing in a process that never walks).
`know_modules` holds signals back on its thread while it has its lock, but for the faults the JVM needs: a handler that asks the unwinder there (only one set by a library's own `rt_sigaction`, as Go's are, ever runs) would wait for its own thread.
`_Unwind_Resume` goes on with libgcc's for an exception that this unwinder raised, which a list of the last 16 on each thread tells, and as above for one of a library's own unwinder. The last also compares the exception's kind, as a caught one's memory may be another's by then.
- *Other unwinders.* From the first walk on libgcc can read the app's frames in every unwind of the process. glibc's `pthread_exit` is one, which then ran C++ frames' handlers with a context they cannot read (SIGSEGV): so `pthread_exit` no longer unwinds (`leave_thread`, above).
  And the functions that ask about a frame (`_Unwind_GetIP` and the others) also get LLVM's contexts, from a C++ exception that passes a C function with a cleanup whose personality imports them: those are told by their first word, a table in one of the app's libraries, and answered with 0 as the missing
  import was, so that function's cleanup is passed over (it runs on a device), and so is a `catch` of a C++ library whose personality is its own but not its unwinder.
- *Tests*: `unwinderfixture.c`, `unwindfixture.cpp` / `NativeLoaderTest.theUnwinderOfAndroidsLibcWalksAndCleansUp`: a walk that finds the function that asked for it, a function of a library loaded after that walk, a forced unwind whose cleanup starts another, an exception that nobody catches, then a thread that ends in C++ code and a C++ exception through C. `aSignalHandlerMayAskTheUnwinderWhileItLearnsOfALibrary`: a thread sends signals during the first call after each of 20 loads; without the held signals it hung in 5 of 5 runs.
- *Not done*: arm64, on both hosts; `_Unwind_Find_FDE` and `__register_frame`; an exception of this unwinder that passes a C++ function with a `catch` or a destructor whose personality has an unwinder of its own, which would read its context as LLVM's: `libc++_shared.so`'s functions, those of every library of the app that links it, and those of one with the NDK's C++ runtime linked in; a library whose frames' records do not end with an empty one, or whose table is not of the version every linker writes, is passed over, so a walk ends there. The first walk after a load takes memory, so one from a handler that interrupts
  `malloc` can hang. So can a handler's walk that interrupts libgcc's own first look at a library, when it sorts that library's functions with a lock held.

## Native EGL
`native/nativegl.c` and `NativeWindows` (Apple Silicon Macs): `libEGL.so`, `libGLESv2.so` and `libandroid.so`'s `ANativeWindow_*` for an APK's own
native code (issues 899 and 1010), which makes its context and draws into a view with no Java GL: a Flutter engine, a game, a video player.

- *The library* is ANGLE (GLES on Metal), the one Java's GLES has (`Gl.libraryDir`): `-Dapksim.gles.dir` or `APKSIM_GLES_DIR`, `work/runtime/gles`,
  `~/.apksim-versions/gles` (`apksim gles install`), the Android SDK emulator's (`ANDROID_HOME`, `ANDROID_SDK_ROOT`, else the usual folder). On Linux it is the system's `libEGL.so.1` and `libGLESv2.so.2` unless `apksim.gles.dir` names
  a folder or an Android SDK with its emulator is there, whose ANGLE nobody has tried with native code on Linux (the image has no SDK): in the image libglvnd's, with Mesa (llvmpipe: the CPU draws) behind them ("On Linux" below). The launcher passes these as `apksim.gles.dir`,
  `apksim.gles.installed` and `apksim.gles.sdk` on every launch, as a standby has the environment of an earlier one. The installed one goes ahead of the SDK's: it is the build apksim was tested with. `--gles on` is not needed, `--gles off` turns it off.
- *A release carries none* (the owner's decision). `apksim gles install` (`scripts/gles.sh`) fetches Google's build: two files of the Android emulator's package, by range (4.2 of 420 MB, about a second), from offsets pinned in the script
  with each file's SHA-256, so it needs only curl and gzip: a new Mac has no Python or unzip it can count on. It shows source, size and both licences (ANGLE's BSD, and the SDK's, as the package is Google's SDK) and
  goes on only when somebody types `yes` in a terminal, or with `--accept-licence`, for the user's own CI. Nothing accepts for the user: without a terminal it stops. It goes beside `apksim use`'s releases, which no app's sandbox may write (one pinned from before the command does not look there: `install` and `status` say so); `apksim beam`'s sandbox, which may not
  read the home folder, reads those two files (and the SDK's or `APKSIM_GLES_DIR`'s two) and nothing beside them. Before, a beamed Flutter app was refused its library (`file system sandbox blocked open()`).
  A new pin: `scripts/gles-pin.py URL` prints the lines, once it has checked Google's signature on both files, which their hashes then stand for. Run `flutter-check.py`'s images and fonts cases at least five times with that build first: with Electron 43's newer ANGLE 5 of 5 runs failed there, with the
  pinned one none, while `NativeEglTest` passed with both: one thread waits for the GPU with our GL lock held (`glTexSubImage2D`, `glReadPixels`) while the other, which has work it has not flushed, waits for the lock, for 4 to 8 s. So apksim does not look for ANGLE in other apps' folders; `APKSIM_GLES_DIR` is there for who wants to try one.
  macOS has an ANGLE too, WebKit's private `libANGLE-shared.dylib` (in the dyld cache only, so `dlopen` finds it and a file test does not), whose names are `EGL_*` and `GL_*`. Through a renaming shim on macOS 26.1 it drew the Flutter fixture, with the same stall in 2 of 5 runs. Once that is fixed it could be the last fallback, with nothing to
  download; Apple may rename it with any update. Not done: that; a server or proxy that sends no ranges is refused, not given the whole package.
  `scripts/gles-check.py` (quick checks) has the installer against its own server, and compares the script's search with `Gl.libraryDir`.
- *One path for every call*. An import of a GL or EGL name is bound to its `missing_stub` (`nativegl_binds`, in `resolve`), and `dlsym` and
  `eglGetProcAddress` give the same stub (`gles_symbol`). At a call the stub asks `gles_target` (jnigraphics.c), the one place that says what answers: for `gl*` the
  library, if a real context is current on the thread, whoever made it (ANGLE crashes on a thread that never used EGL); for `egl*` the library, loaded now
  if it was not. It then calls through `gles_enter`, with the ABI's table (`gles_abi.h`) and the lock (rendering.md "GLES"). The names an app needs another answer for
  are functions in `nativegl.c` (`overrides`): displays, configs, window surfaces, make-current, swap, errors. `lacking` there lists the NDK's 99 names ANGLE does
  not have, which stay missing imports (on Linux also what `libGLESv2` does not export: OpenGL ES 1); `so-imports.py` reads it, so `compat` and the corpus baseline know them.
- *Nothing until it is used*: the folder is looked for when a library that imports GL or EGL is loaded, and ANGLE is loaded (13 ms) at the first EGL
  call, or with `libflutter.so`. For an app with other native libraries it costs 0.07-0.14 ms once (looking up `NativeWindows`), for one without any nothing. The test app maps no ANGLE.
- *Windows*: an `ANativeWindow` is a counted handle on a Java `Surface`, with the size of its view, its fixed size or `setBuffersGeometry`'s, and the format of the SurfaceView's holder (RGB_565 unless it was given one) or of its ImageReader until `setBuffersGeometry` or an EGL surface on it (its config's) sets another.
  One Surface is one window while a reference is held (`NativeWindows.open`, `Window.id`): the same pointer, and a size or format set through one reference is the other's, until the last EGL surface on it has ended (AOSP's `Surface::disconnect`; a device has one EGL surface on a window at most,
  here a second may be made while the first one's frame is still being shown). One thread at a time has its software buffer, from `ANativeWindow_lock` to the end of `unlockAndPost`.
  `ANativeWindow_lock` gives memory of ours (RGBA, RGBX, 565) and `unlockAndPost` a picture to the view (`VideoSurfaces`, as a decoded video frame), so `shot`, recordings
  and streams have it. No GLES library is needed for these. The picture is one that nobody reads (rendering.md "Window surfaces").
  A disconnected queue has size zero. `unlockAndPost` checks before converting even a buffer locked while live,
  and `eglSwapBuffers` before reading back even a still-current pbuffer (`EGL_BAD_SURFACE`). Both also check
  `NativeWindows.post`'s result in case the queue closed since, including while waiting for a vsync.
  Java's `eglGetCurrentSurface` and the NDK's both use `window_handle` to recover the native window from
  the driver's pbuffer. Both APIs hold the same counted reference through `swap_window`, so Java can deliver
  a native window's frame too. When the app bound a different read surface, `read_frame` temporarily
  binds the draw pbuffer for reading and restores the original read surface before posting. A failure of
  either bind aborts the swap with the driver's error. A Java destroy unlinks the window and drops its reference as the NDK does
  (rendering.md, "Window surfaces").
- *A read pbuffer destroyed while current* must survive that temporary bind. Otherwise the driver frees it
  when the swap changes to the draw pbuffer and rejects the restore. For a split binding drawing to a native
  window, `bind_buffers` records the read handle under the shared GL lock. `destroy_buffer` defers the driver's
  destroy even when another thread asks. A second destroy or an app bind using that handle fails with
  `EGL_BAD_SURFACE`. A successful app rebind, `eglReleaseThread` or thread exit finishes the destroy. The last
  `eglTerminate` clears the handles and leaves disposal to the driver. Each thread that used such a binding
  keeps one record until exit. Java's calls use the same functions through `nativegl_java_binding`.
  This covers native draw windows. Java-created draw windows have their own readback in `EglWindow`, and
  other operations on the retired pbuffer, such as a query before unbinding, still reach the driver.
- *Opaque means opaque*: an RGBX buffer, and any frame for an opaque SurfaceView or TextureView (the default for both), is handed over with its alpha
  set to 255 (`covers`), as players leave X at 0 and a game may clear to alpha 0. `Bitmap.setHasAlpha(false)` alone did not do: the pixels were copied
  with the alpha they had. It is done in the loop that turns the frame over, which takes no longer for it (0.24 ms for 822x1782).
- *A window surface is a pbuffer* of the window's size. `eglSwapBuffers` reads it back (`glReadPixels`, the context's state left as it was), turns it over, queues it
  and takes the window's new size, if it has one. Surfaces and windows are counted, as a surface can be destroyed while another thread swaps it. The last user destroys the pbuffer (unless the display ended first): a swap that
  takes the window's new size after `eglDestroySurface` has put a new one there, which leaked, and destroyed the old one twice (EGL_BAD_SURFACE after a swap that succeeded).
- *One picture per vsync*: a window holds the picture shown and one queued, and each of Host's vsyncs shows the queued one (`NativeWindows.latch`), as a device's BufferQueue does. A swap
  whose window still has one queued waits for that vsync (two frames at most, never on the main thread, not at swap interval 0; a test run shows each at once). Before, a swap slept to a
  frame clock of its own, and two pictures that fell between two of Host's frames were one shown and one lost. It costs up to a frame of latency.
  A queued picture that a Canvas, Java's EGL or a codec has since drawn over is not shown (`VideoSurfaces.turn`): those publish at once, and it would come after them.
  Only a view's window has vsyncs: a swap to an ImageReader or to a SurfaceTexture no view shows returns once its frame is in their queue (media.md "Video"), as a device's never waits for the display there.
- *What differs from ANGLE's own answer*: one display (ANGLE's Metal one), whose users are counted as by Android's libEGL (`gles_initialize`, `gles_terminate` in jnigraphics.c, for Java's EGL14 too, on both hosts):
  only the last `eglTerminate` reaches the library, and it frees the contexts and window surfaces that are left (a thread that ends lets go of its context first, by a pthread key older than ANGLE's, `thread_ended`: ANGLE on a Mac hears nothing of it, and does not end a display with a context current;
  the destructors of an app's own keys come after, and their GL calls answer as with no context);
  `EGL_RECORDABLE_ANDROID` and `EGL_FRAMEBUFFER_TARGET_ANDROID` hold for every config; `EGL_NATIVE_VISUAL_ID` is the window format; a
  context's priority is ignored. The emulator's ANGLE loses what is drawn after an invalidate, and a multisampled framebuffer's contents once another is bound: `msaaresolve.c`
  takes the place of those calls, for Java's GLES too (rendering.md "The emulator's ANGLE").
- *ANGLE's shaders* are kept between launches (`native/glcache.m`, `libglcache`, loaded with ANGLE). ANGLE writes each shader as Metal source and Metal compiles it as the program
  links, 15-60 ms each, one after another, under the GL lock: 130 for a Flutter engine, before its first frame (older engines) or beside it (the IO thread; the raster thread then waited
  for the lock, 160-560 ms in the first frames). macOS keeps what it compiled by its source, but ANGLE writes the structs in an order that follows its pointers, so 2 of 80
  sources were the same in two launches of the fixture.
  - *The cache*: `newLibraryWithSource` of the Metal device is replaced for calls from ANGLE's library (by the caller's address: an app's AGSL may say `START_ANGLE`). The key is the source without the order of its structs and the numbers of
    their padding, and the options; the value the compiled library, written with `-[_MTLLibrary serializeToURL:error:]` (not public; without it nothing is kept) and read with
    `newLibraryWithData` (22 ms for 304). `cache/shaders/<ANGLE's UUID and the macOS build>/<package>.pack` (~1 MB an app, 16 MB at most, 128 MB in all, 30 days unused) is replaced by rename,
    under a lock, with what other processes saved since; each entry has a CRC. A miss asks the other apps' packs: 68-77 of an app's ~80 were another's, where the engines were of
    like age, so a rebuilt APK or a second Flutter app starts as a second launch does. `-Dapksim.shaderCache=false` turns it off (also for a warm launch). A beamed instance has none.
  - *The first launch* compiles side by side: ANGLE gets a stand-in for the library, and waits when it wants a function of it, at the first draw with the program. The library waited
    for goes first. macOS compiles two sources at a time for a process, whatever is asked of it (79 sources: 2.9 s one by one, 1.5 s with 2, 4, 8 or 12 at once, with
    `shouldMaximizeConcurrentCompilation` too). So a source Metal refuses no longer fails `glLinkProgram`: a line in the log, and the draws with it fail (not met in an app; the check has the stand-in's half).
  - *Tried*: `EGL_ANDROID_blob_cache` works in this ANGLE (65 programs found of 65) and alone makes second launches as fast (0.8-1.1 s), as it keeps the Metal source and macOS's
    own cache then finds it. It does nothing for the first launch, for another app or for a second instance (macOS gives each running process of a program a cache file of its own), and on top of
    this one it saves no time: `glCompileShader` translates again all the same. This ANGLE has no switch for cached Metal libraries or parallel compiling.
  - One line a launch says what it did: `[apksim] GL shaders: 130 from the cache (1 of them another app's), 2 compiled in 40 ms`. `scripts/gl-cache-check.sh` (in
    `native-loader-check.sh`) and `flutter-check.py`'s `shader_cache` and `smooth_start` check it.
  - It outlasts the display: a recreated activity's engine ends it with the last `eglTerminate` and starts it again, and the fixture's first screen was the same to the byte before and after, in warm launches with
    an empty pack, a full one and no cache (2026-12-22).
  - Java's GLES (`gl/`, test runs) does not start it: a process with no native EGL keeps nothing. Where native EGL has started it, Java's later compiles go through it too, as both use one ANGLE library.
  - *Not done*: the pipelines Metal builds from the libraries are left to macOS's cache.
- *No Java call under the GL lock*, nor under nativegl.c's own (which is taken inside it): a collection may wait for a Java thread that holds or wants it.
- *On Linux* (`nativegl.c` is the same code but for these):
  - The display is EGL's surfaceless one (`EGL_PLATFORM_SURFACELESS_MESA`), whatever `EGL_PLATFORM` says: no display server, and pbuffers are all it has. Its configs say so, so
    a window's config is asked for as a pbuffer's (EGL_WINDOW_BIT, which is also what EGL takes when no surface type is given), and `eglGetConfigAttrib` says both.
  - *One sample only*: Mesa 25.2.8 has multisampled pbuffer configs and cannot draw into them: the picture is black, `glReadPixels` is GL_INVALID_OPERATION, and
    `glInvalidateFramebuffer` or `glDiscardFramebufferEXT` crashes (SIGSEGV in Mesa). `eglChooseConfig` and `eglGetConfigs` leave them out, so Impeller, which asks for four
    samples first, takes one, as on a device without them. With one sample both calls work.
  - Mesa takes calls from any thread, so an app's GL calls take no lock; `gles_lock` is there for the display's own bookkeeping. Without it a swap beside another thread's last `eglTerminate` hung.
  - Mesa keeps its compiled shaders itself: the launcher points `MESA_SHADER_CACHE_DIR` at `cache/shaders` in apksim's folder (2 MB for the fixture), so a volume for the
    cache keeps them. A second launch adds none (`flutter-check.py` `shader_cache`).
  - Mesa's driver (LLVM with it) is mapped at the first EGL display. The test app maps none without `--gles on`.
- *Checks*: `NativeEglTest` (`eglfixture.c`; in `native-loader-check.sh`, skipped with a line where a Mac has no library; in the Linux image it runs with the suite, and a missing EGL fails it): a pbuffer, a program, ten and eleven arguments,
  window frames in a TextureView, an odd fixed size, alpha 0 in an opaque view, software buffers (RGBA and RGBX), a render thread, two users of the display, what the last one leaves, Java's window as native code ends it, a picture still being read, a pending exception of the app's, one window for one Surface (its size and format, two EGL surfaces on it, four threads), 200 surfaces destroyed about a swap that resizes them and the display ended about a swap 100 times (each goes on, for 30 s at most, until more than 20 and more than 10 swaps were met: on a busy computer few are), a window asked for with four samples, multisampled and invalidated framebuffers (they failed before `msaaresolve.c` with the emulator's ANGLE). `scripts/native-gl-check.py` (by hand): the test app's
  `apksim://nativegl` in a running instance, its pixels, 120 frames a second, a rotation, back and again, and a view that native code and a Canvas draw in one turn. `native-stubs-check.py` has the stubs' side.
- *Not done*: multisampling on Linux (a multisampled renderbuffer behind the window's surface would do). Java's EGL14 there still hands out Mesa's multisampled pbuffer configs. The frame is read back on the thread that swaps, and on a Mac there is one lock for all contexts, so an engine's IO thread waits for its raster thread. Android's native fences, window colour spaces. A pbuffer's EGL_WIDTH is 0 until something is drawn into it
  (ANGLE's; a window's is right). Frames for an ImageReader's Surface, a lone SurfaceTexture's (media.md "Video") and an encoder's arrive, with `eglPresentationTimeANDROID`'s time (media.md "Encoders"; `MediaCodecsTest`). If Java chose stand-in handles before the first native GL import, use `--gles on` from launch (rendering.md "GLES (offscreen)"). Not compared with a device.

## External textures
How a device's engine shows a camera, a video or an Android view: the producer's buffer is a texture of the target `GL_TEXTURE_EXTERNAL_OES`, sampled
with a `samplerExternalOES`. ANGLE's Metal back end has neither, nor Android's EGLImages; Mesa has the target, for buffers of the kernel's. `native/externaltex.c` (for native code and Java's
GLES alike) has them on `GL_TEXTURE_2D`, on both hosts, and `native/hwbuffer.c` has `AHardwareBuffer_*` on `GraphicFrame` (media.md "Video").
- *Where*: `gles_function` (jnigraphics.c), `Gl.handle` and `nativegl.c`'s `override_lookup` ask it first (`externaltex_function`, `externaltex_egl`). A context that never
  names the target has its calls passed on, whatever they are.
- *Shaders*: `glShaderSource` turns `samplerExternalOES` into `sampler2D` and leaves out the extension's directives, keeping the line numbers. `glGetActiveUniform`
  still says SAMPLER_EXTERNAL_OES, `glGetString` and `glGetStringi` list the extensions, each once (Mesa lists some itself). Which uniforms are external is read from the source without its comments (arrays, and a
  type named by `#define NAME samplerExternalOES`, too). Where the source has an `#if`, the compiler says whether it comes to the declaration: a copy with an unknown type there
  must fail to compile (`reached`). Before, an app with one source for both kinds of texture (`#ifdef USE_OES`) had the video's texture in its 2D program.
- *Two bindings a unit*: on a device each unit has a 2D and an external texture bound at once, and Skia, which counts on it, does not bind again. Both are kept for a
  unit that has had an external one: `aim` binds the one a texture call names, `settle` the one the program samples, before a draw (a call that ANGLE adds under a name of its own needs a row in
  the table too). The notes are kept by context, whose
  address the library may give to the next one, so they go with it: at `eglDestroyContext`, and for all of them at the last `eglTerminate`, which frees the EGLImages that are left too
  (`externaltex_display_end`). Those of shaders and programs are kept by the group of contexts that share (`externaltex_context`, at each `eglCreateContext`), and go with its last one:
  the same number is another program in a context that shares nothing.
- *Contents are copied* when a device would bind the buffer: `glEGLImageTargetTexture2DOES` on an EGLImage of an AHardwareBuffer (`eglGetNativeClientBufferANDROID`,
  `eglCreateImageKHR` or `eglCreateImage`), and `SurfaceTexture.updateTexImage`. A blue-first frame is uploaded as it is (`GL_BGRA_EXT`) or turned.
  An EGLImage keeps its buffer, whose memory may go with the last reference: `eglDestroyImage` waits for an upload from it on another thread (`images_lock`).
- *Errors*: an EGLImage of no buffer is EGL_BAD_PARAMETER; a format with no texture here (YUV, depth) is GL_INVALID_OPERATION, with one line in the log, and the texture keeps its contents.
- *Flutter*: `SurfaceProducer` (an ImageReader's hardware buffers), `SurfaceTexture`, `AndroidView` (its view drawn with `lockHardwareCanvas` into one of them) and hybrid
  composition (`FlutterImageView`: the engine's own frames through an ImageReader, `Bitmap.wrapHardwareBuffer`) draw and take taps. A minute of the fixture's texture screens, 30 frames a second, left the
  footprint where it was (378 and 455 MB).
- *Checks*: `NativeEglTest` (`eglfixture.c`: `external`, `externalPrograms`, `surfaceTexture`, and a frame through Java's GLES), whose steps each failed with the part of `externaltex.c` they are about switched off; `flutter-check.py`'s
  `texture_surfacetexture`, `texture_producer`, `platformview` and `hybridview`, of which none passed before.
- *Not done*: sharing memory with the GPU (an IOSurface): each frame is copied once or twice on the CPU. A texture does not follow a buffer that is written to after it was bound.
  Rendering into a buffer through its EGLImage; YUV buffers; the external samplers of a program from `glProgramBinary`, or of a type made by any other macro (both sample the unit's 2D texture), and their type from
  `glGetActiveUniformsiv`; `AHardwareBuffer_sendHandleToUnixSocket`;
  `AndroidBitmap_getHardwareBuffer`.

## An APK for another CPU

An arm64-only APK on x86_64 Linux (or the reverse) starts, and fails at its first `System.loadLibrary`. That error used to say only that
the library "is not in the APK", helpers hid it, and the last line suggested droidsim. `ElfLoader.otherAbiOnly` now
adds which ABIs the APK has the library for, and what to use instead. It opens the APK (its splits, and the ABI splits `Splits` left out) at the first library that is in no folder of this ABI (so also for an app that probes for an optional one as it starts), and
takes no lock: `refusal` asks on the crashing thread while another may hold the class's in a JNI_OnLoad.
- Said when it happens, once a run (`KnownGaps.note`, so the lines after the exit and a native crash's summary have it too), as the app may catch the error.
- On the exit line (`refusal`) when the crash names such a library, even one the app never asked for (SoLoader finds no file and throws), or is HotSpot's
  error for a native method of the app's (not the framework's) without a body after such a failure. A library refused for another reason keeps its own (`refused` and `absent` are apart). Any other crash, another library that does not load too, is not blamed on it.
- `EngineHint` is silent, by the message (`OTHER_ABI`): Main and Host have a copy of the classes each. Not checked: whether droidsim translates ARM code on x86_64.
- Checked by `check-exit-statuses.sh` 9 (Mac), `split-fixture-check.sh` and ci-smoke's `crash-abi` (an arm64-only APK in the amd64 image).
  Not done: a library that native code itself `dlopen`s, whose `dlerror` is the plain one.

## Checking an APK before launch

`--json` has `schema`, a `verdict` (the worst finding's status) and `fallbacks` codes on each likely blocker (`compat.py` `FALLBACKS`: a new
level-2 check needs a row); `--check` exits 3 on one. The verdict is no more than the findings: the test app is a "likely blocker" on a Mac
for one fixture library it never needs to start.

On a Mac `scripts/compat.py` asks `gles.sh` for the OpenGL ES library a launch would use and says so for Flutter and any library that imports `egl*` (`glesLibrary` in `--json`);
`vk*` imports are a finding of their own. It estimates HostOs.apkAbi from Python's machine architecture (a translated Python may
differ from the JVM). `so-imports.py` reads the loader's `is_system_lib` list from elfloader.c. Every other
DT_NEEDED name must appear in this ABI's directory or the referring library cannot load. The scanner
also shares the import check with `corpus.py`, and reads the shim's names by following `bionic_lookup` to the
`*_lookup` functions it asks and the tables they walk (a new table or lookup needs no change there). An APK library's definitions count even if it might load
later. Missing functions are partial findings because the loader can substitute stubs until called. The
1024 stub slots are process-wide, one per name (later names share stubs), and the scan cannot predict their use. Weak imports may stay null.
Strong imports need another library, a shim entry or a `host-same` row of scripts/native-census.tsv: what the loader binds,
whatever machine the scan runs on. Never load the APK's libraries. Desktop GL exports cannot supply Android GL. The
`glGetString` exception is jnigraphics_lookup's. The scanner checks PT_LOAD alignment and also mirrors
`code_page_conflict` for a 16 KB host, including the GNU RELRO exception. Only overlapping writable data
outside RELRO needs the move on Mac. The test app has both cases in loader-fixture. The scan cannot predict whether
rewriting a particular reference will succeed or whether a missing import will be called.

## Rules
- macOS (16 KB pages) never makes a page writable and executable at once: `mprotect`/`mmap` refuse RWX, and MAP_JIT
  memory is writable or executable per thread, never both (checked: a thread executing a MAP_JIT page it may write
  faults). A 4 KB-aligned `.so` (an NDK before r27) has 16 KB pages holding the end of its code and what lld put
  after it, RELRO first: `elfloader.c` makes such pages read+execute once relocated, which a device's linker does to
  RELRO anyway. Writable `.data`/`.bss` on a page with code (`code_page_conflict`: a RELRO under ~12 KB, as in
  libevent's in a Flipper debug build, or `-z norelro`) is refused by default before anything is mapped: a catchable
  UnsatisfiedLinkError naming the APK entry, the rebuild (16 KB pages) and the switch. `--move-shared-data`
  (`-Dapksim.moveSharedData`, warm launches too; ElfLoader hands it to the native side before each load) moves it
  instead (`plan_data_move`): from its 4 KB page to the end of the image, the file's bytes are copied to pages after
  the image, a multiple of 16 KB on, so low 12 bits stay; the code's adrp (and adr/ldr-literal, if still within 1 MB)
  of moved pages is repointed (`patch_moved_refs`, executable sections only); relocations, symbol lookups and the
  dynamic section go through `at()`; dl_iterate_phdr's view follows the move (program headers, the dynamic section's
  address entries, moved symbols' st_value, then read as they are: `symbols_moved`); .eh_frame's PC-relative
  personality and LSDA pointers and each LSDA's type-table entries (typed catches) are repointed (`move_eh_frame`,
  `move_lsda`). What cannot be repointed (code after the moved data, an adr/ldr out of reach, an unwind pointer it
  cannot rewrite) refuses the library; a failed load gives its range back. A line on stderr names each moved library.
  Opt-in only because references with no relocation and no recognisable instruction cannot all be found: clang's
  relative lookup tables (offsets from a table in .rodata to globals), other link-time offsets in data, address
  differences folded into immediates, a one-past-the-end pointer at the moved boundary, data words in code that look
  like adrp. Each review of the move found another class. `--skip-library NAME` makes the app's
  `System.loadLibrary(NAME)` throw without trying (`ElfLoader.skipped`; not DT_NEEDED or dlopen). Every loader error
  names the library's APK entry (`lib/arm64-v8a/NAME.so`) (issue 137).
- Standalone JIT engines on Apple Silicon (#1457): native libraries that allocate JIT code pages via `mmap` +
  `mprotect(PROT_READ | PROT_WRITE | PROT_EXEC)` (for example, standalone V8 builds separate from WebView) receive
  `EACCES` on Apple Silicon macOS and can abort in their page allocator (V8's `CHECK_EQ(ENOMEM, errno)`), while
  `bionic.c`'s `warn_rwx_refused_once` logs the refusal once. Starting V8 `--jitless` in the app avoids RWX allocations,
  though builds without a Wasm interpreter omit `globalThis.WebAssembly` and can break embedder code that expects it.
  Keep V8-specific hooks out of `elfloader.c`: treat this as a documented Apple Silicon W^X limitation (Linux hosts do
  not have this restriction) unless a generic mechanism is found.
- A `.so`'s code pages are mapped from the extracted file (`elfloader.c` `load_segment`), not copied, so pages nothing
  patches stay clean (a large app's WebRTC library: 6.1 of 10.9 MB). macOS refuses `mmap(PROT_EXEC)` of a file but
  allows `mprotect` to read+execute of a private file mapping; if refused, the range is copied as before. Never rewrite
  an extracted `.so` in place (ElfLoader renames a new file over it).
- Nothing may change the process locale once the JVM runs threads: macOS's `setlocale` swaps the global locale under
  any thread in `vsnprintf` (a JIT compiler thread crashed in `localeconv_l` while a standby booted, under load). The
  launcher sets `LC_NUMERIC=en_US.UTF-8` on macOS, the value libandroid_runtime's `JNI_OnLoad` sets, so its
  `setlocale` changes nothing. Check new native libraries for `setlocale` imports (`nm -u`).

### Cached `__errno()` pointers on macOS arm64

Bionic's `<errno.h>` declares `int *__errno(void)` with `__attribute__((__const__))`, so Clang caches `&t_errno` in a
register across libc calls (`*ep = 0; strtol(...); if (*ep == ERANGE) ...`). Functions bound directly from macOS
`libSystem` (`host-same` symbols such as `strtol`, `strtod`, `fopen`, `dup`, `readdir`) and shims that do not call
`bionic_set_errno` read and write Darwin's thread-local `errno` without touching `t_errno`. On macOS arm64
`bionic_lookup` wraps executable libc/POSIX function targets in 8-byte trampolines (`_esync_table`, `ESYNC_MAX = 4096`)
that sync `t_errno` to Darwin's `errno` on entry, tail-jump with `sp` and all register/floating-point arguments intact,
and translate any non-zero Darwin `errno` change back to `t_errno` on return (restoring Darwin's `errno` if the target
internally cleared it to 0 while `t_errno` was non-zero, so a later uncached `__errno()` read does not overwrite
`t_errno`).
The per-thread return stack (`ESYNC_DEPTH = 64`) reserves slots before writing and copies before releasing for
async-signal safety, and records caller `sp` so frames abandoned by `longjmp`/`siglongjmp` or unwinding on the main
stack are pruned on both entry and return (`esync_leave(caller_sp)` drops abandoned inner frames before returning from
an outer wrapped call, while leaving `sigaltstack` and tail-call frames intact).
Non-errno NDK handle/graphics/audio lookups, data symbols (including `__TEXT,__const` such as `in6addr_loopback`,
filtered via Mach-O section instruction flags), `libsystem_m` (math functions never set `errno` on macOS) and math
shims (`sincos`, `sincosf`, `fegetround`, `fesetround`, `ilogb`, `ilogbf`, `lroundl`/`llroundl`, `sqrtl`),
C++/unwinder/thread/callback/non-returning/return-address-reading/signal-handler symbols (skipped by both name and
resolved target pointer via `esync_skip_ptr`, so aliases such as `sigaction64`, `nftw64`, `ftw64`, `__register_atfork`
and `llroundl`, as well as `backtrace*`, stay unwrapped), hot zlib compression, and hot string/allocator symbols are
not wrapped. Checked by `cachederrno.c` in `scripts/native-loader-check.sh` and `libcfixture.c` `check_socket_errno`
(both Mac and Linux).
In a wrapped shim `__builtin_return_address(0)` is `_esync_ret`, not the library's code: one that asks who called it, as
`s_mmap` and `s_mprotect` do for the refusal of issue 1289, goes through `behind_esync`
(`NativeLoaderTest.mprotectDoesNotStripExecuteFromActiveCodePages`). Not done: a crash inside a wrapped libc function has
`_esync_ret` in its native frames where the library's function was, so the crash summary may not name that library.

### ART guest limits and thread clocks

The ARM64 interpreter shares one resource-limit table between getrlimit, prlimit and proc. Portable
thread IDs fit the signed Linux clock encoding. CPU time can be queried for another live guest thread.
Pipe owner metadata follows duplicate descriptors. The scheduler answers refer to the guest only.
For SIGEV_NONE, `ArmTime` computes expiry on query. Armed SIGEV_THREAD_ID timers share a worker
that sleeps until the next deadline (at least 1 ms). `ArmSignals` delivers to the original guest thread.
Reusing its TID does not move a timer to its successor. A pipe with O_ASYNC and F_OWNER_TID can
notify a guest thread when data arrives. Pending signals of the same number can coalesce.
No SIGEV_THREAD callbacks or process-wide dispatch.
Checked with `ArmLibcTest`, `ArmSignalsTest`, `ThreadTest`, `ProcFilesTest` and `NativeLoaderTest`.

`ArmSync` reads bit 1 of the first word of a condition variable for CLOCK_MONOTONIC, including
static initializers. `ArmThreads` also uses the guest's clock for monotonic and explicit-clock
semaphore waits. On `pthread_exit`, the thread runs its cleanup handlers in reverse order while
their guest stack frames are still there. Key destructors follow. Checked with the condition,
semaphore and thread-exit cases of `NativeLoaderTest`.

A stack supplied with `pthread_attr_setstack` stays in guest memory. Only TLS belongs to the
interpreter in that case. `ArmLibcTest` checks the initial stack pointer and that the caller can
free the stack after joining. `threadAttributesReachTheThread` also starts 600 simultaneous detached
threads. It passes on JDK 21+ and exceeds the 512-worker limit on Java 17.
