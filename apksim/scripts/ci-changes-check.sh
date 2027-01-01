#!/bin/bash
# Checks scripts/ci-changes.sh, which decides what CI skips: for a file of each kind, exactly the outputs that must not be
# `false`. A kind of file CI treats in its own way gets a line here.
set -euo pipefail
cd "$(dirname "$0")/.."
failed=0
want() {  # want "FILE..." "OUTPUT[=VALUE]...": those outputs and no others, for a pull request that changes the files
  local got
  # shellcheck disable=SC2086  # words
  got="$(printf '%s\n' $1 | GITHUB_OUTPUT=/dev/null scripts/ci-changes.sh --files | sed -n '/=false$/d; s/=true$//; p' | tr '\n' ' ')"
  [[ "${got% }" == "$2" ]] || { echo "FAIL $1: ${got% }, expected $2" >&2; failed=1; }
}
exists() { local f; for f in "$@"; do [[ -e "$f" ]] || { echo "FAIL no file $f: this check is out of date" >&2; failed=1; }; done; }

want "docs/linux-docker.md README.md website/mkdocs.yml" ""
want "apksim/runtime/src/main/java/dev/apksim/serve/Serve.java" "code startup"
want "apksim/scripts/startup-gate.json" "code startup"
want "runtime/src/main/java/dev/apksim/serve/Serve.java" "code startup"
want "docs/linux-docker.md runtime/src/main/java/dev/apksim/serve/Serve.java" "code startup"
want "runtime/src/main/java/dev/apksim/dex/ClassTranslator.java" "code startup affected cpu"
want "native/jnibridge.c" "code startup arm64 loader flutter"
for f in native/{artbridge,elfloader,bionic,rawsyscalls,crashnotes}.c native/altstack.h; do  # ART's native bridge too
  exists "$f"
  want "$f" "code startup arm64 loader flutter package"
done
want "scripts/native-tmpfile-check.c" "code loader"
want "scripts/native-maps-check.c" "code loader"
# The Mac package's jars, which the startup gate launches from.
exists scripts/store-jars.py scripts/store-jars-check.py
want "scripts/store-jars.py" "code startup package"
want "scripts/store-jars-check.py" "code package"
# Cross-engine checks and the installed Mac package.
for f in art/src/runtime-sources.args art/src/dev/apksim/art/Main.java art/res/dev/apksim/art/kit.dex art/kit/build.sh art/jvm.options scripts/{art-jdk,art-sandbox,build-art,build-native}.sh \
         runtime/src/main/java/dev/apksim/{BinderLink,SharedSurface,plugin/PortablePlugin,webview/{BrowserProvider,NativeBrowser,PageScripts}}.java; do
  exists "$f"
  want "$f" "code startup loader package"
done
# Check each shared source separately. Other jobs (for example Flutter) vary by source.
while IFS= read -r f; do
  exists "$f"
  selected="$(printf '%s\n' "$f" | GITHUB_OUTPUT=/dev/null scripts/ci-changes.sh --files)"
  if ! grep -qx 'loader=true' <<<"$selected" || ! grep -qx 'package=true' <<<"$selected"; then
    echo "FAIL $f: a shared ART source must select loader and package"
    failed=1
  fi
done < art/src/runtime-sources.args
want "scripts/art-os-check.py" "code loader"
want "scripts/art-serve-check.py" "code loader"
want "runtime/src/main/java/dev/apksim/FrameStream.java" "code startup loader package"
want "runtime/src/main/java/dev/apksim/video/AudioTap.java" "code startup loader flutter package"
want "art/res/dev/apksim/art/boot.txt" "code loader package"
want "runtime/src/main/java/dev/apksim/video/Mp4.java" "code startup loader flutter package"
want "native/webview.m" "code startup arm64 loader package"
for f in testapks/{arm64-fixture/arm64-fixture,keyboard-fixture/keyboard-fixture}.apk; do
  exists "$f"
  want "$f" "code loader package"
done
want "testapks/nativeinput-fixture/nativeinput-fixture.apk" "code loader package"
want "testapks/process-fixture/process-fixture.apk" "code loader"
want "testapks/sound-fixture/res/raw/webm.webm" "code loader"
want "testapks/legacy-camera-fixture/legacy-camera-fixture.apk" "code loader"
want "testapks/java-core-fixture/java-core.dex" "code loader"
want "testapks/java-core-fixture/src/fixture/Net.java" "code loader"
want "testapks/launch-priority/res/values/bools.xml" "code loader"
for f in testapks/framework-activity/{AndroidManifest.xml,build.sh,framework-activity.apk,res/values/styles.xml}; do
  exists "$f"
  want "$f" "code loader"
done
want "testapks/manifest-fixture/expected.txt" "code loader"
want "scripts/portable-pilot-check.py" "code loader"
want "testapks/portable-fixture/build.gradle.kts" "code loader"
want "testapks/split-fixture/split-fixture.apks" "code loader"
want "experimental/portable/Measure.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/PortableRuntimeRegistry.java" "code startup loader"
for f in scripts/art{_plugin_check,-automation-check,-issues,-check,-processes-check,-sandbox-check}.py; do
  exists "$f"
  want "$f" "code loader"
done
for f in scripts/{art-guest-check.py,art-release-check.py,art-ready.py,art_jdk.py,maestro.py,ArtMaestro.java,mcp.py}; do
  exists "$f"
  want "$f" "code loader package"
done
# Ask the suite for its classes without running them. Check the declaring files, since
# BuildOverridesTest shares DeviceIdentityTest.kt and BleAdvertisingTest shares BleTest.kt.
guest_files="$(python3 -B - <<'PYTHON'
import re, runpy, sys
from pathlib import Path
from types import SimpleNamespace

sys.path.insert(0, "scripts")
guest = runpy.run_path("scripts/art-guest-check.py")
classes = set()
guest["suite"](SimpleNamespace(descriptors=True, graphics=True, native_arm64=True, webview=True, online_webview=True),
               lambda group, methods, **options: classes.update(methods))
sources = {}
for path in Path("testapks/composeapp/app/src/androidTest/kotlin").rglob("*.kt"):
    text = path.read_text(encoding="utf-8")
    package = re.search(r"^package ([\w.]+)", text, re.M)
    if package:
        for name in re.findall(r"^class (\w+)\b", text, re.M):
            sources[package[1] + "." + name] = path
for path in sorted({sources[guest["PACKAGE"] + name] for name in classes}):
    print(path)
PYTHON
)"
while read -r f; do
  case "${f##*/}" in
    CaFolderTest.kt|ClassicBluetoothTest.kt|DescriptorOwnershipTest.kt|DexLoadingTest.kt|GlesTest.kt|HomeScreenTest.kt|InotifyTest.kt|InstrumentationInputTest.kt|MediaCodecsTest.kt|MediaFilesTest.kt|NativeBitmapTest.kt|NativeEglTest.kt|NativeLoaderTest.kt|NativeLogTest.kt|NetworkReplayTest.kt|NoSimTelephonyTest.kt|OsDescriptorsTest.kt|OsEnvTest.kt|OsFilesTest.kt|OsMemoryTest.kt|PdfDocumentTest.kt|PermissionGuardsTest.kt|ProcFilesTest.kt|SensorsTest.kt)
      want "$f" "code loader affected package" ;;
    *) want "$f" "code affected package" ;;
  esac
done <<<"$guest_files"
want "testapks/composeapp/app/src/main/kotlin/dev/apksim/composeapp/LinkedSandboxActivity.kt" "code loader app"
want "native/linux/bionic_linux.c" "code arm64 flutter"
want "runtime/src/main/java/dev/apksim/Libc.java" "code startup arm64 loader flutter"
want "runtime/src/main/java/dev/apksim/LinuxVpn.java" "code startup arm64"
want "runtime/src/main/java/dev/apksim/OsMemory.java" "code startup loader flutter"
want "runtime/src/main/java/dev/apksim/OsEnv.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/ParcelBuffer.java" "code startup loader"
want "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/OsEnvTest.kt" "code loader affected package"
want "runtime/src/main/java/dev/apksim/SysProps.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/ShadowSimPdfDocument.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/ShadowSimPdfWriter.java" "code startup loader"
want "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/PdfRendererTest.kt" "code loader affected"
want "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/LogTagTest.kt" "code loader affected"
want "testapks/composeapp/app/src/main/kotlin/dev/apksim/composeapp/Settings.kt" "code app"
# `affected` runs every device test, and instrument.py with all it imports.
want "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/AlarmTimeZoneTest.kt" "code affected"
# The test app's fixtures that load a library of their own: native-loader-check.sh runs their tests.
for f in $(grep -lE 'System\.load(Library)?\(' testapks/composeapp/app/src/main/kotlin/dev/apksim/composeapp/*Fixture*.kt); do
  want "$f" "code loader app"
done
for m in instrument subsystem-audit $(sed -n 's/^import \([a-z]*\)$/\1/p' scripts/instrument.py); do
  [[ -e "scripts/$m.py" ]] || continue  # Python's own
  got="$(GITHUB_OUTPUT=/dev/null scripts/ci-changes.sh --files <<<"scripts/$m.py")"
  [[ "$got" == *affected=true* ]] || { echo "FAIL scripts/$m.py, which instrument.py or suitetimes.py loads, does not run affected" >&2; failed=1; }
done
# service-plugin-check.sh runs in the Mac's native job.
want "runtime/src/main/java/dev/apksim/ServicePlugins.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/ExternalBinders.java" "code startup loader"
want "runtime/src/main/java/dev/apksim/plugin/PluginContext.java" "code startup loader package"
want "scripts/service-plugin/Screens.java" "code startup loader"
want "testapks/result-fixture/Client.java testapks/result-fixture/test/OutsideTest.java" "code loader"
want "scripts/share-check.py" "code"
want "scripts/crash-capture/CrashCapture.java" "code"
want "scripts/crash-capture/CrashCapture.java runtime/src/main/java/dev/apksim/Crashes.java" "code startup loader"
want "wear-tile-host/build.gradle.kts scripts/build-tile-host.sh" "code"
want "build.gradle.kts" "code startup arm64 cpu flutter"
# The Flutter fixture, the script that builds its APKs, and what its check reaches: input and frames, surfaces, not a Mac's GPU code.
want "testapks/flutter-fixture/lib/main.dart" "code arm64 flutter"
want "testapks/flutter-fixture/build.sh" "code arm64 flutter"
want "scripts/ci-flutter-apk.sh scripts/flutter-check.py" "code arm64 flutter"
want "runtime/src/main/java/dev/apksim/Host.java" "code startup flutter"
want "runtime/src/main/java/dev/apksim/video/ShadowSimSurface.java" "code startup loader flutter"
# VideoToolbox returns pictures in decode order. Only the Mac runs the batch path.
for f in runtime/src/main/java/dev/apksim/video/{Frames,MediaFacts,MediaInput,ShadowSimMediaMetadataRetriever,VideoToolbox}.java; do
  exists "$f"
  want "$f" "code startup loader flutter"
done
want "testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/MediaFilesTest.kt" "code loader affected package"
# (The commands its cases use: `open`, `rotate`, `fontscale`, `clipboard`, `keyboard`; `ui tree`.)
want "runtime/src/main/java/dev/apksim/DeviceControls.java" "code startup flutter"
want "runtime/src/main/java/dev/apksim/Control.java" "code startup flutter"
# (`ui find`, `viewtree` and the windows beside the app's.)
want "runtime/src/main/java/dev/apksim/Selector.java" "code startup flutter"
want "runtime/src/main/java/dev/apksim/ViewTree.java" "code startup flutter"
want "native/gpushader.m" "code startup arm64 loader"
# The release images: how they are made, not a script more in them (docker/scripts.list), which is no document either.
want "docker/Dockerfile" "code arm64 cpu flutter image"
want "docker/scripts.list" "code"
want "docker/playground/check.py" "code"
want "scripts/ci-load-image.sh" "code arm64 flutter image"
want "scripts/package-linux.sh scripts/package-linux-check.sh" "code image"
want ".github/actions/linux-build/action.yml" "code arm64 flutter image"
want ".github/workflows/release.yml" "code image package"
want "scripts/crawl.py" "code package"
# The licence list and texts are compared with the jars, and ship; the tables written from them are a document, which
# the `changes` job compares.
want "THIRD-PARTY-NOTICES.md" ""
want "licenses/fonts.txt" "code package"
want "licenses/components.tsv scripts/notices.py" "code package"
want "scripts/appmap.py scripts/appmap.html" "code package"
want "scripts/layout.html" "code package"
want "scripts/smoke.py" "code package"
want "scripts/device-parity.py" "code"
want "scripts/layout.py" "code package"
want "packaging/homebrew/apksim.rb" "code package"
# The JVM client is a release file, built with the package.
want "client/src/main/java/dev/apksim/client/ApksimLaunch.java" "code startup package"
want "scripts/build-client.sh" "code startup package"
want "scripts/client-check.sh" "code package"
want "client/examples/LiveView.java" "code startup"
want "scripts/shipped-scripts-check.sh" "code package"
# `apksim compat` reads the libraries of the machine's own architecture, and is all an arm64 image is needed for.
want "scripts/compat-stubs.tsv" "code startup image=compat package"
want "scripts/compat-stubs.tsv docker/Dockerfile" "code startup arm64 cpu flutter image package"
want "scripts/compat.py runtime/src/main/java/dev/apksim/serve/Serve.java" "code startup image=compat package"
# The workflows: the Mac's gate for its own, not for ci.yml.
want ".github/workflows/ci.yml" "code loader affected flutter"
want ".github/workflows/startup-gate.yml" "code startup"
want ".github/workflows/main-commits.yml" "code"
want "scripts/startup-gate.json" "code startup"
exists scripts/crash-capture/CrashCapture.java runtime/src/main/java/dev/apksim/Crashes.java
exists testapks/flutter-fixture/lib/main.dart testapks/flutter-fixture/build.sh scripts/ci-flutter-apk.sh scripts/flutter-check.py native/gpushader.m \
  runtime/src/main/java/dev/apksim/{Host,DeviceControls,Control,video/ShadowSimSurface}.java
exists docker/Dockerfile docker/scripts.list docker/playground/check.py scripts/ci-load-image.sh scripts/compat-stubs.tsv native/elfloader.c \
  ../.github/workflows/startup-gate.yml ../.github/workflows/main-commits.yml scripts/shipped-scripts-check.sh ../.github/actions/linux-build/action.yml scripts/share-check.py scripts/startup-gate.json \
  testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/CameraLeftOpenTest.kt testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/GlesTest.kt
# A diff that cannot be read, and a run by hand: everything.
all="$(GITHUB_OUTPUT=/dev/null scripts/ci-changes.sh workflow_dispatch refs/heads/x "" "" | grep -vc '=true$' || true)"
[[ "$all" == 0 ]] || { echo "FAIL a manual run leaves something out" >&2; failed=1; }
# Every file the image is said to ship is there.
while read -r f; do exists "scripts/$f"; done < <(grep -v '^#' docker/scripts.list)
[[ "$failed" == 0 ]] && echo "ci-changes.sh: ok"
exit "$failed"
