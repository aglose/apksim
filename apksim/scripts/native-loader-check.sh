#!/bin/bash
# The Mac's ELF loader and bionic shim (native/, ElfLoader) on the test app's fixture libraries: NativeLoaderTest and
# NativeBitmapTest as they are, with DexLoadingTest (libraries of a class loader the app made), ProcFilesTest (/proc,
# which on a Mac is all native/devicepaths.c's), CaFolderTest (the system's certificates as files), TimeZoneFileTest (its time zones), InotifyTest and
# NativeLogTest (liblog's lines in logcat), the loader tests again with --move-shared-data, --skip-library and
# -Dapksim.nativeFallthrough=true, which they need for the rest, two of them in French, three in beam's sandbox, NativeEglTest and some of GlesTest (which
# need a GLES library on this Mac), the cache of ANGLE's shaders (gl-cache-check.sh), and native code that overflows its stack
# (native-overflow-check.sh); first the stubs (native-stubs-check.py)
# and /proc/self/maps after private writes and in signal handlers (native-maps-check.c). Between the runs every test must have run: one
# that is skipped in all of them fails the check, but for NativeEglTest's with no GLES library. The Linux image runs
# the same classes in ci.yml's `suites` leg, on Linux's shim; this is ci.yml's `mac-native` job.
#   scripts/native-loader-check.sh [APP.apk TEST.apk]   (default: the test app's debug build and its androidTest APK)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ "$(uname -s)" == Darwin ]] || { echo "native-loader-check.sh: the Mac's loader, on a Mac only" >&2; exit 1; }
OUTS="$ROOT/testapks/composeapp/app/build/outputs/apk"
APP="${1:-$OUTS/debug/app-debug.apk}" TEST="${2:-$OUTS/androidTest/debug/app-debug-androidTest.apk}"
OUT="${NATIVE_CHECK_OUT:-$ROOT/work/native-check}"
rm -rf "$OUT" && mkdir -p "$OUT"
LOADER=dev.apksim.composeapp.NativeLoaderTest
export APKSIM_STANDBY=0
fail=0
run() {  # NAME CLASSES [instrument.py options] -- [apksim options]
  local name="$1" classes="$2"; shift 2
  echo "== $name"
  python3 "$ROOT/scripts/instrument.py" "$APP" "$TEST" --xml "$OUT/$name.xml" -e class "$classes" "$@" || fail=1
}
echo "== receive source addresses"
clang -O2 "$ROOT/testapks/loader-fixture/recvaddr.c" -o "$OUT/recvaddr"
"$OUT/recvaddr" "$ROOT/work/runtime/libelfloader.dylib" || fail=1
echo "== multinetwork DNS fallback"
clang -O2 -Wall -Werror "$ROOT/testapks/loader-fixture/dnsfallback.c" -lresolv -o "$OUT/dnsfallback"
"$OUT/dnsfallback" || fail=1
echo "== tmpfile and thread signal masks"
clang -O2 "$ROOT/scripts/native-tmpfile-check.c" -o "$OUT/tmpfile-check"
APKSIM_TMPFILE_DIR="$OUT" DYLD_INSERT_LIBRARIES="$ROOT/work/runtime/libdevicepaths.dylib" "$OUT/tmpfile-check" || fail=1
echo "== /proc/self/maps after private writes and in signal handlers"
( source "$ROOT/scripts/jdk.sh"; clang -O2 -Wall -Werror -Wno-unused-function -I"$JDK/include" -I"$JDK/include/darwin" "$ROOT/scripts/native-maps-check.c" -o "$OUT/maps-check" ) &&
  mkdir "$OUT/maps" && "$OUT/maps-check" "$OUT/maps" || fail=1
echo "== path errors"
clang -O2 "$ROOT/testapks/loader-fixture/patherrno.c" -o "$OUT/patherrno"
mkdir "$OUT/patherrno-dir"
"$OUT/patherrno" "$ROOT/work/runtime/libelfloader.dylib" "$OUT/patherrno-dir" || fail=1
echo "== cached errno across host-same libc"
clang -O2 -Wall -Werror "$ROOT/testapks/loader-fixture/cachederrno.c" -o "$OUT/cachederrno"
"$OUT/cachederrno" "$ROOT/work/runtime/libelfloader.dylib" "$OUT/patherrno-dir" || fail=1
echo "== a signalfd after a fork"
clang -O2 -Wall -Werror "$ROOT/testapks/loader-fixture/signalfork.c" -o "$OUT/signalfork"
"$OUT/signalfork" "$ROOT/work/runtime/libelfloader.dylib" || fail=1
echo "== stubs and the census"
python3 "$ROOT/scripts/native-stubs-check.py" > "$OUT/stubs.txt" || { grep -v '^ok: ' "$OUT/stubs.txt" || true; fail=1; }
run default "$LOADER,dev.apksim.composeapp.NativeBitmapTest,dev.apksim.composeapp.NativeConfigurationTest,dev.apksim.composeapp.DexLoadingTest,dev.apksim.composeapp.ProcFilesTest,dev.apksim.composeapp.CaFolderTest,dev.apksim.composeapp.TimeZoneFileTest,dev.apksim.composeapp.InotifyTest,dev.apksim.composeapp.NativeLogTest,dev.apksim.composeapp.FposTest"
"$ROOT/scripts/native-far-check.sh" || fail=1
echo "== resource limit buffers"
clang -O2 "$ROOT/testapks/loader-fixture/limits.c" -o "$OUT/limits"
"$OUT/limits" "$ROOT/work/runtime/libelfloader.dylib" || fail=1
run moved "$LOADER" -- --move-shared-data
"$ROOT/scripts/native-irelative-check.sh" || fail=1
# In the sandbox of `apksim beam`, where a region's file can be made in the scratch folder alone. What the test app's
# listener writes goes to a folder named as a beamed app's data slot, which may be written too.
SLOT="${APKSIM_HOME:-$ROOT/work}/cache/data/native-check"
APKSIM_BEAM_SANDBOX=1 run beam "$LOADER#sharedMemoryIsAndroids,$LOADER#sharedMemoryGoesBetweenJavaAndNativeCode,$LOADER#aNativeRegionIsASharedMemory" -- --test-outputs "$SLOT/beam-0"
rm -rf "$SLOT"
# In a user's language, whose names of days and order of letters are not Android's.
LC_ALL=fr_FR.UTF-8 run french "$LOADER#localeFunctionsAreAndroids,$LOADER#globAndOtherHostFunctionsAreAndroids"
run skipped "$LOADER#aSkippedLibraryIsALinkErrorNamingItsEntry" -e skipLibrary true -- --skip-library pagefixtureskipped
run fallthrough "$LOADER#theFallthroughSwitchBindsTheHostsFunctions" -- --jvm -Dapksim.nativeFallthrough=true
clang -O2 "$ROOT/testapks/loader-fixture/tiocoutq.c" -o "$OUT/tiocoutq"
"$OUT/tiocoutq" "$ROOT/work/runtime/libelfloader.dylib" || fail=1
# Descriptors that go between Java and native code: who closes them, and ART's FileDescriptor.descriptor field.
run descriptors "dev.apksim.composeapp.DescriptorOwnershipTest,dev.apksim.composeapp.FileDescriptorFieldTest"
# Os.chown, fchmod and the extended attributes, which on a Mac are the JDK's over macOS's own (FileAttributes).
FRAMEWORK=dev.apksim.composeapp.FrameworkNativesTest
run attributes "$FRAMEWORK#chownTakesOnlyTheAppsOwnIds,$FRAMEWORK#fchmodAppliesTheMode,$FRAMEWORK#extendedAttributesAreKeptWithTheFile,$FRAMEWORK#apksimsMarkOnAPushedFileIsNotTheApps"
clang -O2 "$ROOT/testapks/loader-fixture/ioerrno.c" -o "$OUT/ioerrno"
"$OUT/ioerrno" "$ROOT/work/runtime/libelfloader.dylib" || fail=1
# android.system.Os on files, memory, descriptors and environment: a Mac's error numbers, flags and structs in Linux's (Libc, OsFiles, OsMemory, OsEnv).
OS=dev.apksim.composeapp
run os "$OS.OsFilesTest,$OS.OsMemoryTest,$OS.OsDescriptorsTest,$OS.OsEnvTest"
run properties "$OS.LogTagTest#setpropReachesNativeCode"  # bionic_common.c's, as SysProps.java sets them
APKSIM_DEVICE_PATHS=0 run fstat "$OS.OsFilesTest#fstatTellsOfTheOpenFile"  # without devicepaths.c's /proc
run statvfs "$OS.OsFilesTest#statvfsTellsOfTheFileSystem" -- --jvm -Dapksim.beamSandbox=true  # as StatFs hides the disk
# Native EGL and windows, on ANGLE (dev.apksim.gl.Gl.libraryDir's folders).
# With some GlesTest cases, two of which say nothing on Linux, whose run of that class has another library: what
# msaaresolve.c works around in Java's calls, and configs without alpha.
GLES="$("$ROOT/scripts/gles.sh" "$ROOT" dir || true)"
GLES_TESTS="dev.apksim.composeapp.GlesTest#aMultisampledFramebufferKeepsWhatIsDrawn,dev.apksim.composeapp.GlesTest#javaEglDrawsIntoAnImageReader,dev.apksim.composeapp.GlesTest#javaEglDrawsIntoAStandaloneSurfaceTexture,dev.apksim.composeapp.GlesTest#egl10RendersIntoAWindowSurfaceOfASurfaceTexture,dev.apksim.composeapp.GlesTest#configsWithAndWithoutAlphaAreOffered"
run egl "dev.apksim.composeapp.NativeEglTest${GLES:+,$GLES_TESTS}"
echo "native EGL: ${GLES:-no GLES library on this Mac, so NativeEglTest was skipped}"
if [[ -n "$GLES" ]]; then  # msaaresolve.c does its work for one build only, whose hash it has
  build="$(LC_ALL=C grep -aoE '[0-9][0-9.]* git hash: [0-9a-f]+' "$GLES/libGLESv2.dylib" | sort -u || true)"
  broken="$(sed -n 's/^#define BROKEN "\(.*\)"$/\1/p' "$ROOT/native/msaaresolve.c")"
  echo "ANGLE ${build:-of an unknown build}: $([[ -n "$broken" && "$build" == *"$broken"* ]] && echo "the one msaaresolve.c is for" || echo "not the one msaaresolve.c is for, so its tests say nothing of it")"
fi
"$ROOT/scripts/mixed-egl-check.sh" || fail=1
echo "== ANGLE's shaders kept between launches"
"$ROOT/scripts/gl-cache-check.sh" || fail=1
echo "== stack overflow"
"$ROOT/scripts/native-overflow-check.sh" "$APP" "$TEST" || fail=1
python3 - "$OUT" "$GLES" <<'EOF' || fail=1
import glob, sys
import xml.etree.ElementTree as ET
cases = [c for f in glob.glob(sys.argv[1] + "/*.xml") for c in ET.parse(f).iter("testcase")]
name = lambda c: c.get("classname").split(".")[-1] + "." + c.get("name")
ran = {name(c) for c in cases if c.find("skipped") is None}
never = {name(c) for c in cases} - ran - {
    "NativeLoaderTest.nativeStackOverflowIsReported",  # native-overflow-check.sh's
    "NativeLoaderTest.aLibrarysUninitialisedDataIsZeroAfterMadvise",  # Linux only: macOS zeroes no memory for MADV_DONTNEED
    "NativeLoaderTest.timerCreateAndFcntlSetownExDeliverToMainThread",  # Linux only: tests Linux timer_create(SIGEV_THREAD_ID) and fcntl(F_SETOWN_EX) TID swap
    "NativeLoaderTest.rawSyscallDispatcherIsReentrantAcrossSignals",  # Linux only: tests Linux arm64 raw_linux_svc reentrancy across signals
    "NativeLoaderTest.sharedPiFutexesMatchAcrossAliasedMappings",  # Linux only: macOS futex_pi keys by virtual address
    "NativeLoaderTest.aForkedChildHasNoSignalsOfItsParents",  # Linux only: a fork takes a library's name from /proc/self/maps on macOS
    # Linux only: the numbers of threads that the image swaps, and what macOS has not (fork's child, ptrace, shared PI futexes, a thread's CPU clock)
    "NativeLoaderTest.aForkedChildReachesItsParentsMainThread",
    "NativeLoaderTest.aPiFutexIsHeldAcrossProcesses",
    "NativeLoaderTest.aRequeuedWaiterHasThePiFutex",
    "NativeLoaderTest.aPiFutexOutlivesItsOwners",
    "NativeLoaderTest.procCallsOfOnesOwnFindTheMainThread",
    "NativeLoaderTest.aThreadsCpuClockIsMadeFromItsNumber",
    "NativeLoaderTest.aHandlersRawCallKeepsTheSignalStack",
}
if not sys.argv[2]:
    never = {n for n in never if not n.startswith("NativeEglTest.")}
assert len(ran) >= 40 and not never, f"{len(ran)} tests ran; skipped in every run: {sorted(never)}"
print(f"{len(ran)} loader, bitmap, run-time code, /proc, certificate, time zone, inotify, Os and log tests ran on the Mac")
EOF
exit $fail
