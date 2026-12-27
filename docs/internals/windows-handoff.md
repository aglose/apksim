# Windows x64 and ART handoff

The [Windows runtime](https://github.com/aglose/apksim/tree/windows/native-runtime) and
[optional DEX interpreter](https://github.com/aglose/apksim/tree/art/runtime-windows-integration)
are separate branches. Both were compared against `f90c8faa`. The Windows implementation is
[`1f695d19`](https://github.com/aglose/apksim/commit/1f695d19749debe094092b27fcd7f529bb77c086).
The latest ART revision tested here is
[`e1055b76`](https://github.com/aglose/apksim/commit/e1055b766fcbd263a661b31b0b40343dc417b09b).

## Which engine to use

For LocalSend and Bluesky, use the full Windows package with `apksim.ps1 native --gles on`,
a trusted APK with x86_64 libraries, Git for Windows and a Windows x64 JDK 24. This runs in the
Windows JVM without WSL, Docker or an Android emulator. The native route has the user's host
permissions. The separate Windows Sandbox route disables networking and cannot test the LAN.
The unprefixed Windows launcher still uses Docker.

See [build and package notes](releases-and-linux.md#windows-x64-package) and
[Windows launch and test commands](../windows.md). The `windows-native` workflow builds the DLLs
and tests the extracted package. The full build needs ANGLE, the codecs, matching FFmpeg sources
and notices. Keep third-party APKs, private app data and generated archives out of Git.

## What was verified

The Windows tests used Temurin 24.0.2+12 under Wine. The first Windows build, based on
`218cc95b`, passed 115 Linux quick checks. Its packaged tests exercised JNI and GLES, the
desktop window, rotation, adb, instrumentation and H.264, HEVC, AAC and MP3 decoding.
LocalSend 1.19.1 ran Flutter with Impeller. Bluesky 1.139.1 ran React Native with Hermes
and reached the sign-in form. No authenticated session was tested.

Two separate Debian VMs on one host ran the Windows build under Wine on an isolated Ethernet
LAN. Both discovered the other app via multicast. Each sent a different file through the picker
and accepted the other app's offer over HTTPS. Each original matched its received copy after
extracting the two results disks following shutdown.

| Transfer | Bytes | SHA-256 of both copies |
| --- | ---: | --- |
| A to B | 131,101 | `ebb21bedde5700a3906d2084f77e9a63d1eee202a1fd54317906c0c131524219` |
| B to A | 1,048,613 | `39206b56b4d330907c12e6773b9c67e0ec44d0ffab5f8122e95a3d85a1c3451e` |

The original upload stalled because the Windows JDK stored a valid handle while the descriptor
number was -1. The sender could display Finished even with no saved bytes. See `Descriptors.take`,
`ElfLoader.detachWindowsFile` and `nativeDetachFile` in `native/windows/bridge.c`. Duplicating the
handle and transferring ownership to a binary CRT descriptor preserves the file position.
The [two-machine check](../windows.md#check-discovery-and-transfers-between-two-machines) requires
the discovered peer, completion on both sides and exact bytes in Download. Run on a trusted LAN.
One registration timed out and recovered automatically. Media indexing and cache cleanup logged warnings.

## Checks after updating the Windows branch to main

At `1f695d19` the runtime JAR and Windows JNI DLL rebuilt. The Linux quick suite passed
124/124 checks. All 43 PowerShell argument cases passed under Linux after correcting
path separators in the wrapper. The route checks used stand-ins for WSL and the Android SDK
and checked the Windows Sandbox configuration. No Windows Sandbox guest was started here.

The rebuilt archive contained 534 files, including the bridge, ANGLE and codecs. Its SHA-256 was
`ec1777d2c103992da3e96e336de3130b682c07f69e6cdc45027048bd25c0f160`.

**Partial upload on the earlier ZIP.** In a second setup with two isolated network namespaces, Wine
and a virtual Ethernet pair, the packaged `--lan-peer` exercise ran alongside the regression suite.
Both APKs discovered each other. A to B passed. B to A stalled after acceptance. The sender's
150-second completion check timed out. The receiver logged `Expected 1048613 bytes, received 114437`
and then reported completion. The independent comparison rejected the truncated file. This was
a partial upload, distinct from the original invalid descriptor. The 114,437 saved bytes exactly
matched the start of the source file. Both TCP queues were empty when sampled during the stall.

A second run with fresh profiles after the quick suite finished again passed discovery and
A to B. B to A stopped at exactly the same offset. Both truncated files had SHA-256
`af99a3a92cffa80a128ea3cbfa75e7d951529ac19407e4ac4778076aaa6371c1`.
The earlier two-VM pass does not establish reliability for this revision.

The sender hit backpressure between two polls that both reported a writable socket. After a
short write or EAGAIN, the Windows bridge now rearms EPOLLOUT for each edge-triggered watch.
The loader fixture fills and drains a TCP send buffer between polls and expects one new event.

On Windows 10, Flutter also passed AT_FDCWD to close. The bridge now returns EBADF before
the Windows CRT can terminate the JVM. LocalSend's UUID generator uses the Android random
devices, which now read from BCryptGenRandom. With these fixes, the extracted package opened
LocalSend Settings and passed byte comparisons for HTTPS loopback transfers in both directions.
The Windows run used ANGLE without the optional codec DLLs.

The packaged desktop test exercised JNI, GLES and four instrumentation cases. During concurrent
checks, AAC decoded 45 frames but the timing assertion failed when 1.02 seconds of PCM took
1.42 seconds. Rerunning the suite on its own passed the desktop, rotation, adb, JNI,
GLES, instrumentation, H.264, HEVC, AAC and MP3 checks. Wine had no physical audio device.
Check playback timing on Windows.

## ART results and next work

The optional `--engine art` interpreter also runs on HotSpot. It has its own guest APIs and JNI
loader. On Windows it selects host JNI DLLs or interprets ARM64. The direct Android ELF path in
`GuestNatives.java` is Linux-only. The Windows runtime's descriptor fix does not cover ART's
guest descriptors. Its Android connectivity service currently reports an offline device.

At `e1055b76`, the Linux standalone checks passed. On the Windows JVM under Wine the ARM64 fixture
rendered a frame and LocalSend's isolated native test passed 1,000 rounds with 5,008 calls. All
three app launches below stopped before rendering a frame. The listed call is the first observed failure.

| App | First failing call |
| --- | --- |
| ARM64 LocalSend 1.19.1 in software rendering mode | `java.nio.ByteBuffer.limit(int)` returning `java.nio.Buffer` in `Lz3/c;.run`, also reproduced on Linux |
| x86_64 LocalSend 1.19.1 | `java.io.File.listFiles(FilenameFilter)` during Flutter JNI loading |
| Bluesky 1.139.1 with ARM64 selected | `android.os.StrictMode.allowThreadDiskWrites()` during SoLoader initialization |

The earlier `9ba81482` ARM64 LocalSend launch stopped at `HashMap.put`. After testing
`e1055b76`, the ART branch advanced to
[`57031f9e`](https://github.com/aglose/apksim/blob/57031f9e2876cbaab1265845a898fc07ac463e1e/docs/art-jni.md).
That branch reports a blank LocalSend surface on Linux even though the framework logged a frame.
The Windows results above predate those commits. Recheck the new tip with a non-blank frame
assertion before debugging the older failures. On the ART branch run `scripts/art-check.py` and use `scripts/art-arm64-apks.py`
with `--require-start` to distinguish native calls from app startup. No ART transfer was verified.

### Handoff order

1. Resolve the overlap in `apksim.ps1`, `docs/windows.md` and the native, rendering and
   scripts-docs-ci pages in `docs/internals`. Keep both launch paths explicit. Package
   `work/art.jar` and `art/jvm.options` if shipping the optional interpreter.
2. Get a non-blank first frame, then add or connect the appropriate JNI loader, guest file picker,
   descriptor ownership, network interfaces and socket operations. Preserve the offline mode.
3. Repeat discovery and both transfers with the selected engine verified in its logs.
   Test on two real Windows machines with Windows Firewall and multicast, including Wi-Fi.
   Check physical GPU acceleration, audio output and Windows Sandbox on a Windows desktop.
